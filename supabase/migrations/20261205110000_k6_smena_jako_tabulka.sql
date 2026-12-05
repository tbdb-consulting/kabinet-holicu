-- K6 (Keksa 5. 12. 2026, cílový model entit): směna jako řádek tabulky místo pole JSON u týdne.
-- Jeden řádek = holič na křesle v jednom dni od–do (směna 3, 4, 5 h nebo fixní blok). Převzetí části směny (K8) = rozdělení řádku.
-- Řádky vznikají schválením týdne, vrácením do úprav se mažou (obsah jde do aplikace.zmena). Obrazovka Moje týdny čte zveřejněné týdny.

create extension if not exists btree_gist with schema extensions;

-- záloha dosavadního obsahu sloupce smeny
insert into aplikace.zmena (kdo, oblast, klic, pred, po)
select 'K6 (Claude)', 'tyden_smeny', t.od::text, jsonb_build_object('stav', t.stav, 'smeny', t.smeny), null
  from aplikace.tyden t where t.smeny is not null;

create table aplikace.smena (
  id bigint generated always as identity primary key,
  tyden_od date not null references aplikace.tyden (od) on delete cascade,
  kreslo_id int not null references analytika.kreslo (id),
  holic_id int not null references analytika.holic (id),
  den smallint not null check (den between 0 and 6),          -- 0 = pondělí
  hod_od smallint not null,
  hod_do smallint not null,
  druh text not null default 'smena' check (druh in ('smena', 'fix')),   -- fix = fixní blok z rozhodnutí o nájmu
  rucne boolean not null default false,                        -- ruční úprava majitele
  vytvoreno timestamptz not null default now(),
  check (hod_od >= 0 and hod_do <= 24 and hod_od < hod_do),
  constraint smena_bez_prekryvu exclude using gist (tyden_od with =, kreslo_id with =, den with =, int4range(hod_od::int, hod_do::int) with &&)
);
create index smena_holic on aplikace.smena (holic_id, tyden_od);
alter table aplikace.smena enable row level security;
revoke all on aplikace.smena from anon, authenticated;
comment on table aplikace.smena is 'Směny a fixní bloky schváleného týdne po řádcích (K6). Čte a zapisuje se jen přes funkce app_*.';

-- převod schválených týdnů (týden v návrhu se počítá vždy znovu, jeho starý obsah je jen v záloze)
insert into aplikace.smena (tyden_od, kreslo_id, holic_id, den, hod_od, hod_do, druh, rucne)
select t.od, k.id, h.id, (s->>'d')::int, (s->>'a')::int, (s->>'b')::int,
       case when coalesce((s->>'vyhr')::boolean, false) then 'fix' else 'smena' end, coalesce((s->>'rucne')::boolean, false)
  from aplikace.tyden t
  cross join lateral jsonb_array_elements(t.smeny) s
  join analytika.kreslo k on k.kod = s->>'kod' and k.aktivni
  join analytika.holic h on h.zobrazene = s->>'j' and h.aktivni
 where t.stav <> 'navrh' and jsonb_typeof(t.smeny) = 'array';

alter table aplikace.tyden drop column smeny;

-- směny týdne ve tvaru, který web používal dosud (prov, kod, d, a, b, j, vyhr, rucne), navíc číslo holiče
create or replace function aplikace.smeny_tydne(p_od date) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(
           jsonb_build_object('prov', case k.provozovna_id when 1 then 'OP' else 'ZV' end, 'kod', k.kod, 'd', s.den, 'a', s.hod_od, 'b', s.hod_do,
                              'j', h.zobrazene, 'hid', s.holic_id)
           || case when s.druh = 'fix' then jsonb_build_object('vyhr', true) else '{}'::jsonb end
           || case when s.rucne then jsonb_build_object('rucne', true) else '{}'::jsonb end
           order by k.provozovna_id, k.poradi, s.den, s.hod_od), '[]'::jsonb)
    from aplikace.smena s
    join analytika.kreslo k on k.id = s.kreslo_id
    join analytika.holic h on h.id = s.holic_id
   where s.tyden_od = p_od;
$$;
revoke all on function aplikace.smeny_tydne(date) from public, anon, authenticated;

create or replace function public.app_tydny() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare z date; pr record;
begin
  perform analytika.over_pristup(array['admin', 'majitel', 'odpovedny']);
  perform aplikace.doplnit_tydny();
  z := aplikace.prvni_tyden();
  select * into pr from aplikace.plan_param((now() at time zone 'Europe/Prague')::date);
  return jsonb_build_object(
    'prvni', z, 'tydnu', pr.tydnu, 'genDen', pr.gen_den, 'genCas', to_char(pr.gen_cas, 'HH24:MI'),
    'tydny', (select coalesce(jsonb_agg(to_jsonb(t) || jsonb_build_object('smeny', case when t.stav <> 'navrh' then aplikace.smeny_tydne(t.od) end) order by t.od), '[]')
                from aplikace.tyden t where t.od >= z));
end $$;

-- schválení zapíše směny po řádcích, vrácení do úprav je smaže (původní řádky do aplikace.zmena)
create or replace function public.app_stav_tydne(p_od date, p_stav text, p_smeny jsonb default null) returns void
language plpgsql security definer set search_path = '' as $$
declare stary text; stare jsonb; n int;
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  if p_stav not in ('navrh', 'schvaleno', 'zverejneno', 'vyuctovano') then raise exception 'Neznámý stav.'; end if;
  select t.stav into stary from aplikace.tyden t where t.od = p_od;
  if stary is null then raise exception 'Týden % v plánu není.', p_od; end if;
  if p_stav = 'schvaleno' and (p_smeny is null or jsonb_typeof(p_smeny) <> 'array' or length(p_smeny::text) > 200000) then raise exception 'Ke schválení chybí rozpis.'; end if;
  if p_stav = 'zverejneno' and stary is distinct from 'schvaleno' then raise exception 'Zveřejnit jde jen schválený týden.'; end if;
  if p_stav in ('schvaleno', 'navrh') then
    stare := aplikace.smeny_tydne(p_od);
    if jsonb_array_length(stare) > 0 then
      insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'smeny', p_od::text, stare, case when p_stav = 'schvaleno' then p_smeny end);
    end if;
    delete from aplikace.smena where tyden_od = p_od;
  end if;
  if p_stav = 'schvaleno' then
    begin
      insert into aplikace.smena (tyden_od, kreslo_id, holic_id, den, hod_od, hod_do, druh, rucne)
      select p_od, k.id, h.id, (s->>'d')::int, (s->>'a')::int, (s->>'b')::int,
             case when coalesce((s->>'vyhr')::boolean, false) then 'fix' else 'smena' end, coalesce((s->>'rucne')::boolean, false)
        from jsonb_array_elements(p_smeny) s
        join analytika.kreslo k on k.kod = s->>'kod' and k.aktivni
        join analytika.holic h on h.aktivni and case when s ? 'hid' and jsonb_typeof(s->'hid') = 'number' then h.id = (s->>'hid')::int else h.zobrazene = s->>'j' end;
      get diagnostics n = row_count;
    exception when exclusion_violation then
      raise exception 'Na jednom křesle se dvě směny překrývají – oprav rozpis a schval znovu.';
    end;
    if n <> jsonb_array_length(p_smeny) then
      raise exception 'V rozpisu je směna s neznámým křeslem nebo holičem (% z % uloženo).', n, jsonb_array_length(p_smeny);
    end if;
  end if;
  update aplikace.tyden set stav = p_stav, zmeneno = now(), kdo = aplikace.kdo(),
    schvalil = case when p_stav = 'schvaleno' then aplikace.kdo() when p_stav = 'navrh' then null else schvalil end,
    schvaleno = case when p_stav = 'schvaleno' then now() when p_stav = 'navrh' then null else schvaleno end,
    zverejnil = case when p_stav = 'zverejneno' then aplikace.kdo() when p_stav = 'navrh' then null else zverejnil end,
    zverejneno = case when p_stav = 'zverejneno' then now() when p_stav = 'navrh' then null else zverejneno end
  where od = p_od;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'stav', p_od::text, to_jsonb(stary), to_jsonb(p_stav));
end $$;

-- Kontrola fixu: schválené týdny ze stejné tabulky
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
    'osoby', '[]'::jsonb,    -- fixní bloky u osoby zrušeny (K5), klíč zůstává kvůli starší verzi stránky
    'kresla', '[]'::jsonb,   -- křesla už v nastavení nejsou (K2), klíč zůstává kvůli starší verzi stránky
    'tydny', (select coalesce(jsonb_agg(jsonb_build_object('od', t.od, 'stav', t.stav, 'smeny', aplikace.smeny_tydne(t.od)) order by t.od), '[]')
                from aplikace.tyden t where t.stav <> 'navrh' and t.od >= current_date - 7
                 and exists (select 1 from aplikace.smena s where s.tyden_od = t.od)));
end $$;

-- Moje týdny: holič vidí své směny ve zveřejněných týdnech; admin a majitel si můžou vybrat holiče (náhled toho, co holič uvidí)
drop function if exists public.app_moje_tydny();
create or replace function public.app_moje_tydny(p_holic_id int default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare hid int; j text; vse boolean; v jsonb;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  vse := coalesce(analytika.moje_role(), '') in ('admin', 'majitel');
  hid := case when vse then p_holic_id else analytika.muj_holic() end;
  if not vse and hid is null then raise exception 'Nejsi přihlášený jako holič.' using errcode = '42501'; end if;
  select h.zobrazene into j from analytika.holic h where h.id = hid and h.aktivni;
  if hid is not null and j is null then raise exception 'Holič nenalezen.' using errcode = '42501'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('od', t.od, 'stav', t.stav, 'smeny',
           (select coalesce(jsonb_agg(jsonb_build_object('kod', k.kod, 'nazev', k.nazev, 'prov', case k.provozovna_id when 1 then 'OP' else 'ZV' end,
                                                         'd', s.den, 'a', s.hod_od, 'b', s.hod_do, 'fix', s.druh = 'fix') order by s.den, s.hod_od), '[]')
              from aplikace.smena s join analytika.kreslo k on k.id = s.kreslo_id
             where s.tyden_od = t.od and s.holic_id = hid)) order by t.od), '[]') into v
    from aplikace.tyden t where hid is not null and t.od >= aplikace.prvni_tyden() and t.stav in ('zverejneno', 'vyuctovano');
  return jsonb_build_object('jmeno', j, 'holic_id', hid, 'tydny', coalesce(v, '[]'::jsonb),
    'holici', case when vse then (select jsonb_agg(jsonb_build_object('id', h.id, 'jmeno', h.zobrazene) order by h.zobrazene) from analytika.holic h where h.aktivni) end);
end $$;
revoke all on function public.app_moje_tydny(int) from public, anon;
grant execute on function public.app_moje_tydny(int) to authenticated;
