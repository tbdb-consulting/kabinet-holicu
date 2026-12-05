-- K4 (Keksa 5. 12. 2026, cílový model entit): Rozhodnutí o nájmu ukládá jen to, co se dohodlo – hodiny směn týdně (mimo fix),
-- složení směn, dohodnutou částku, dnešní nájem, přání holiče, stav, poznámku a zdroj. Způsob (fix / směny), hodiny fixu, paušál
-- a cena hodiny se počítají z fixních bloků a z ceníku platného v den „platí od“. Fixní blok = jeden řádek na úsek (křeslo, den, od, do).
-- Kontrola: pohled vrací vypočtenou částku a rozdíl proti dohodnuté.

-- 1) záloha toho, co se ruší
insert into aplikace.zmena (kdo, oblast, klic, pred, po)
select 'Claude (K4 – rozhodnutí jen ukládaná pole, 5. 12. 2026)', 'najem_rozhodnuti', 'zrušené sloupce a tabulka najem_rozhodnuti_kreslo',
       jsonb_build_object(
         'rozhodnuti', (select jsonb_agg(jsonb_build_object('id', r.id, 'zpusob', r.zpusob, 'hodin_tyden', r.hodin_tyden, 'hodin_smeny_tyden', r.hodin_smeny_tyden,
                                                            'cena_hodiny', r.cena_hodiny, 'pausal', r.pausal) order by r.id) from analytika.najem_rozhodnuti r),
         'kresla', (select jsonb_agg(to_jsonb(k) order by k.id) from analytika.najem_rozhodnuti_kreslo k)),
       null;

-- 2) ceník platný k danému dni (z nastavení aplikace)
create or replace function analytika.cenik(p_den date)
returns table(cena_hodiny numeric, pausal_fix numeric, hodin_fix numeric)
language sql stable set search_path = '' as $$
  select coalesce(nullif(n.data->>'blokPevna', '')::numeric, 60),
         coalesce(nullif(n.data->>'vyhrCena', '')::numeric, 12200),
         coalesce(nullif(n.data->>'vyhrDen', '')::numeric, 10) * 5
    from (select 1) x
    left join lateral (select s.data from aplikace.nastaveni s
                        order by (s.plati_od <= coalesce(p_den, current_date)) desc,
                                 case when s.plati_od <= coalesce(p_den, current_date) then s.plati_od end desc, s.plati_od
                        limit 1) n on true
$$;
comment on function analytika.cenik(date) is 'cena hodiny směny, paušál plného fixu a hodiny plného fixu týdně platné k danému dni (aplikace.nastaveni; bez verze 60 / 12 200 / 50)';

-- 3) fixní blok po řádcích
create table analytika.fixni_blok (
  id bigint generated always as identity primary key,
  rozhodnuti_id bigint not null references analytika.najem_rozhodnuti(id) on delete cascade,
  kreslo_id int not null references analytika.kreslo(id),
  den smallint not null check (den between 0 and 4),
  hod_od smallint not null,
  hod_do smallint not null,
  check (hod_od >= 7 and hod_do <= 22 and hod_od < hod_do),
  unique (rozhodnuti_id, kreslo_id, den, hod_od)
);
alter table analytika.fixni_blok enable row level security;
create index fixni_blok_kreslo on analytika.fixni_blok (kreslo_id, den);
comment on table analytika.fixni_blok is 'fixní blok holiče: jeden řádek na úsek (rozhodnutí, křeslo, den 0–4 = Po–Pá, od–do v celých hodinách)';

create or replace function analytika.fixni_blok_kontrola() returns trigger
language plpgsql set search_path = '' as $$
declare v_holic int; k record;
begin
  select r.holic_id into v_holic from analytika.najem_rozhodnuti r where r.id = new.rozhodnuti_id;
  -- tentýž holič nemůže být ve stejný čas na dvou místech
  for k in select b.* from analytika.fixni_blok b
            where b.rozhodnuti_id = new.rozhodnuti_id and b.id is distinct from new.id and b.den = new.den
              and b.hod_od < new.hod_do and new.hod_od < b.hod_do loop
    raise exception 'Fixní blok se překrývá s jiným fixním blokem téhož rozhodnutí (den %, %–%).', k.den, k.hod_od, k.hod_do;
  end loop;
  -- dva holiči na jednom křesle jen bez překryvu časů (porovnává se s posledním rozhodnutím každého holiče)
  for k in select h.zobrazene, b.den, b.hod_od, b.hod_do
             from analytika.fixni_blok b
             join analytika.najem_rozhodnuti r on r.id = b.rozhodnuti_id
             join analytika.holic h on h.id = r.holic_id
            where b.kreslo_id = new.kreslo_id and b.den = new.den and b.hod_od < new.hod_do and new.hod_od < b.hod_do
              and r.holic_id <> v_holic
              and r.id = (select r2.id from analytika.najem_rozhodnuti r2 where r2.holic_id = r.holic_id order by r2.rozhodnuto desc, r2.id desc limit 1) loop
    raise exception 'Křeslo: fixní blok (den %, %–%) se překrývá s fixním blokem holiče % (%–%).', new.den, new.hod_od, new.hod_do, k.zobrazene, k.hod_od, k.hod_do;
  end loop;
  return new;
end $$;
create trigger fixni_blok_kontrola before insert or update on analytika.fixni_blok
  for each row execute function analytika.fixni_blok_kontrola();

insert into analytika.fixni_blok (rozhodnuti_id, kreslo_id, den, hod_od, hod_do)
select o.rozhodnuti_id, k.id, (u->>0)::int, (u->>1)::int, (u->>2)::int
  from analytika.najem_rozhodnuti_kreslo o
  join analytika.kreslo k on k.kod = o.kreslo_kod
  cross join lateral jsonb_array_elements(o.okno) u
 where jsonb_typeof(o.okno) = 'array'
 order by o.rozhodnuti_id, o.poradi, (u->>0)::int, (u->>1)::int;

-- poznámka u křesla v rozhodnutí se přesouvá do poznámky rozhodnutí
update analytika.najem_rozhodnuti r
   set poznamka = concat_ws(' · ', r.poznamka, 'Fix: ' || o.poznamka)
  from analytika.najem_rozhodnuti_kreslo o
 where o.rozhodnuti_id = r.id and nullif(btrim(o.poznamka), '') is not null;

-- 4) rozhodnutí: hodiny směn týdně jedním sloupcem, počítaná pole pryč
drop view analytika.v_najem_rozhodnuti_posledni;
alter table analytika.najem_rozhodnuti rename column hodin_smeny_tyden to hodin_smen_tyden;
update analytika.najem_rozhodnuti set hodin_smen_tyden = case when zpusob = 'smeny' then coalesce(hodin_tyden, 0) else coalesce(hodin_smen_tyden, 0) end;
alter table analytika.najem_rozhodnuti alter column hodin_smen_tyden set default 0, alter column hodin_smen_tyden set not null;
alter table analytika.najem_rozhodnuti drop column zpusob, drop column hodin_tyden, drop column cena_hodiny, drop column pausal;
comment on column analytika.najem_rozhodnuti.hodin_smen_tyden is 'povinné směny týdně v hodinách – jen směny mimo fixní bloky';
comment on table analytika.najem_rozhodnuti is 'rozhodnutí o nájmu holiče: ukládá se jen dohodnuté (hodiny a složení směn, částka, dnešní nájem, přání, stav); způsob, hodiny fixu, paušál a cena hodiny počítá pohled v_najem_rozhodnuti';

drop trigger najem_kreslo_kontrola on analytika.najem_rozhodnuti_kreslo;
drop function analytika.najem_kreslo_kontrola();
drop table analytika.najem_rozhodnuti_kreslo;

-- 5) pohledy s počítanými poli (názvy sloupců jako dosud, aby se funkce nad nimi neměnily)
create view analytika.v_najem_rozhodnuti with (security_invoker = true) as
select h.jmeno, r.id, r.holic_id, r.rozhodnuto, r.plati_od,
       case when f.hodin > 0 then 'vyhradni' else 'smeny' end as zpusob,
       round(case when f.hodin > 0 then f.hodin else r.hodin_smen_tyden end, 1) as hodin_tyden,
       case when f.hodin > 0 and r.hodin_smen_tyden > 0 then round(r.hodin_smen_tyden, 1) end as hodin_smeny_tyden,
       r.smeny,
       case when f.hodin > 0 and r.hodin_smen_tyden = 0 then null else round(c.cena_hodiny, 2) end as cena_hodiny,
       p.pausal,
       r.castka_mesic, r.dnes_mesic, r.prani_hodin_tyden, r.prani_text, r.prani_vyjit, r.stav, r.poznamka, r.zdroj, r.vytvoreno,
       round(case when f.hodin > 0 then f.hodin else r.hodin_smen_tyden end * 4.33) as hodin_mesic,
       r.castka_mesic - r.dnes_mesic as rozdil_mesic,
       f.kresla,
       r.hodin_smen_tyden,
       coalesce(f.hodin, 0) as hodin_fixu_tyden,
       v.vypocet_mesic,
       r.castka_mesic - v.vypocet_mesic as rozdil_vypoctu
  from analytika.najem_rozhodnuti r
  join analytika.holic h on h.id = r.holic_id
  cross join lateral analytika.cenik(r.plati_od) c
  left join lateral (
    select sum(x.hodin) as hodin,
           jsonb_agg(jsonb_build_object('poradi', x.poradi, 'kod', x.kod, 'okno', x.okno) order by x.poradi) as kresla
      from (select row_number() over (order by min(b.id)) as poradi, k.kod, sum(b.hod_do - b.hod_od)::numeric as hodin,
                   jsonb_agg(jsonb_build_array(b.den, b.hod_od, b.hod_do) order by b.den, b.hod_od) as okno
              from analytika.fixni_blok b join analytika.kreslo k on k.id = b.kreslo_id
             where b.rozhodnuti_id = r.id group by k.kod) x) f on true
  cross join lateral (select case when f.hodin > 0 then round(ceil(round(c.pausal_fix * f.hodin / c.hodin_fix, 2) / 10) * 10, 2) end as pausal) p
  cross join lateral (select coalesce(p.pausal, 0) + round(ceil(round(r.hodin_smen_tyden * 4.33 * c.cena_hodiny, 2) / 10) * 10, 2) as vypocet_mesic) v;
comment on view analytika.v_najem_rozhodnuti is 'rozhodnutí o nájmu s počítanými poli: způsob, hodiny fixu, paušál, cena hodiny, vypočtená částka a rozdíl proti dohodnuté';

create view analytika.v_najem_rozhodnuti_posledni with (security_invoker = true) as
select distinct on (v.holic_id) v.* from analytika.v_najem_rozhodnuti v order by v.holic_id, v.rozhodnuto desc, v.id desc;

-- 6) čtení pro aplikaci a kontrolu
create or replace function public.app_najem_rozhodnuti() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  return coalesce((select jsonb_agg(jsonb_build_object(
      'id', r.id, 'jmeno', r.jmeno, 'zpusob', r.zpusob, 'hodin_tyden', r.hodin_tyden, 'hodin_smeny_tyden', r.hodin_smeny_tyden, 'smeny', r.smeny,
      'cena_hodiny', r.cena_hodiny, 'pausal', r.pausal, 'castka_mesic', r.castka_mesic, 'dnes_mesic', r.dnes_mesic,
      'stav', r.stav, 'plati_od', r.plati_od, 'rozhodnuto', r.rozhodnuto, 'poznamka', r.poznamka,
      'vypocet_mesic', r.vypocet_mesic,
      'posledni', exists (select 1 from analytika.v_najem_rozhodnuti_posledni v where v.id = r.id),
      'kresla', coalesce(r.kresla, '[]'::jsonb))
    order by r.jmeno, r.rozhodnuto, r.id)
    from analytika.v_najem_rozhodnuti r), '[]'::jsonb);
end $$;

create or replace function public.prehled_kontrola_fixu() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  return jsonb_build_object(
    'kdy', now(),
    'rozhodnuti', (select coalesce(jsonb_agg(jsonb_build_object(
                     'jmeno', h.zobrazene, 'zpusob', r.zpusob, 'hodin_tyden', r.hodin_tyden,
                     'hodin_smeny_tyden', r.hodin_smeny_tyden, 'plati_od', r.plati_od, 'kresla', coalesce(r.kresla, '[]'::jsonb),
                     'smeny', r.smeny, 'hodin_smen_tyden', r.hodin_smen_tyden, 'pausal', r.pausal, 'cena_hodiny', r.cena_hodiny,
                     'castka_mesic', r.castka_mesic, 'vypocet_mesic', r.vypocet_mesic)
                   order by h.zobrazene), '[]')
                   from analytika.v_najem_rozhodnuti_posledni r
                   join analytika.holic h on h.id = r.holic_id and h.aktivni),
    'osoby', (select coalesce(jsonb_agg(jsonb_build_object('jmeno', o.jmeno, 'pevne', o.data->'pevne') order by o.jmeno), '[]')
                from aplikace.osoba o where jsonb_typeof(o.data->'pevne') = 'array' and jsonb_array_length(o.data->'pevne') > 0),
    'kresla', '[]'::jsonb,   -- křesla už v nastavení nejsou (K2), klíč zůstává kvůli starší verzi stránky
    'tydny', (select coalesce(jsonb_agg(jsonb_build_object('od', t.od, 'stav', t.stav, 'smeny', t.smeny) order by t.od), '[]')
                from aplikace.tyden t where t.stav <> 'navrh' and jsonb_typeof(t.smeny) = 'array' and t.od >= current_date - 7));
end $$;
