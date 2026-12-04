-- Křesla holiče v rozhodnutí o nájmu (Keksa 4. 12. 2026, připomínky k review):
-- u každého holiče jde nastavit primární křeslo (pořadí 1), sekundární (2) a jakákoli další (3, 4 …).
-- Na jednom křesle smí mít výhradní okno víc holičů, jen když se jejich časy nepřekrývají (hlídá trigger).
-- Holič s výhradním oknem může mít navíc povinné směny mimo okno (hodin_smeny_tyden).
-- Jen struktura – data se vkládají mimo repozitář (repozitář je veřejný).

alter table analytika.najem_rozhodnuti
  add column if not exists hodin_smeny_tyden numeric(5,1);   -- povinné směny mimo výhradní okno, hodiny týdně (jen u zpusob = 'vyhradni')

comment on column analytika.najem_rozhodnuti.kreslo_kod is 'Zastaralé od 4. 12. 2026 – křesla jsou v analytika.najem_rozhodnuti_kreslo.';
comment on column analytika.najem_rozhodnuti.okno is 'Zastaralé od 4. 12. 2026 – okna jsou v analytika.najem_rozhodnuti_kreslo.';

create table if not exists analytika.najem_rozhodnuti_kreslo (
  id            bigint generated always as identity primary key,
  rozhodnuti_id bigint  not null references analytika.najem_rozhodnuti(id) on delete cascade,
  poradi        integer not null check (poradi >= 1),          -- 1 = primární, 2 = sekundární, 3 a víc = další
  kreslo_kod    text    not null references analytika.kreslo(kod),
  okno          jsonb,                                         -- výhradní časy na tomto křesle [[den 0=Po…4=Pá, od, do], …]; null = křeslo jen pro směny
  poznamka      text,
  unique (rozhodnuti_id, poradi),
  unique (rozhodnuti_id, kreslo_kod)
);
alter table analytika.najem_rozhodnuti_kreslo enable row level security;
revoke all on analytika.najem_rozhodnuti_kreslo from public, anon, authenticated;

-- kontrola okna: tvar [[den, od, do], …] a žádný překryv s výhradním oknem jiného holiče na stejném křesle
-- (porovnává se jen s posledním rozhodnutím každého holiče)
create or replace function analytika.najem_kreslo_kontrola() returns trigger
language plpgsql set search_path = '' as $$
declare
  u jsonb; k record; d int; a numeric; b numeric; v_holic int;
begin
  if new.okno is null then return new; end if;
  if jsonb_typeof(new.okno) <> 'array' then raise exception 'okno musí být pole úseků [[den, od, do], …]'; end if;
  select r.holic_id into v_holic from analytika.najem_rozhodnuti r where r.id = new.rozhodnuti_id;
  for u in select * from jsonb_array_elements(new.okno) loop
    if jsonb_typeof(u) <> 'array' or jsonb_array_length(u) <> 3 then raise exception 'úsek okna musí být [den, od, do]: %', u; end if;
    d := (u->>0)::int; a := (u->>1)::numeric; b := (u->>2)::numeric;
    if d not between 0 and 4 or a < 7 or b > 22 or a >= b then raise exception 'neplatný úsek okna (den 0–4, 7 ≤ od < do ≤ 22): %', u; end if;
    for k in
      select h.jmeno, x.u2
      from analytika.najem_rozhodnuti_kreslo o
      join analytika.najem_rozhodnuti r on r.id = o.rozhodnuti_id
      join analytika.holic h on h.id = r.holic_id
      cross join lateral jsonb_array_elements(o.okno) x(u2)
      where o.kreslo_kod = new.kreslo_kod and o.okno is not null and o.id is distinct from new.id
        and r.holic_id <> v_holic
        and r.id = (select r2.id from analytika.najem_rozhodnuti r2 where r2.holic_id = r.holic_id order by r2.rozhodnuto desc, r2.id desc limit 1)
        and (x.u2->>0)::int = d and (x.u2->>1)::numeric < b and a < (x.u2->>2)::numeric
    loop
      raise exception 'Křeslo %: úsek % se překrývá s výhradním oknem holiče % (%)', new.kreslo_kod, u, k.jmeno, k.u2;
    end loop;
  end loop;
  return new;
end $$;

drop trigger if exists najem_kreslo_kontrola on analytika.najem_rozhodnuti_kreslo;
create trigger najem_kreslo_kontrola before insert or update on analytika.najem_rozhodnuti_kreslo
  for each row execute function analytika.najem_kreslo_kontrola();

-- dosavadní křeslo a okno z rozhodnutí → primární křeslo
insert into analytika.najem_rozhodnuti_kreslo (rozhodnuti_id, poradi, kreslo_kod, okno)
select r.id, 1, r.kreslo_kod, r.okno from analytika.najem_rozhodnuti r
where r.kreslo_kod is not null
on conflict do nothing;

-- poslední rozhodnutí u každého holiče, se jménem, hodinami měsíčně a křesly podle pořadí
drop view if exists analytika.v_najem_rozhodnuti_posledni;
create view analytika.v_najem_rozhodnuti_posledni with (security_invoker = true) as
select distinct on (r.holic_id)
  h.jmeno, r.id, r.holic_id, r.rozhodnuto, r.plati_od, r.zpusob, r.hodin_tyden, r.hodin_smeny_tyden, r.smeny, r.cena_hodiny,
  r.pausal, r.castka_mesic, r.dnes_mesic, r.prani_hodin_tyden, r.prani_text, r.prani_vyjit, r.stav, r.poznamka, r.zdroj, r.vytvoreno,
  round(r.hodin_tyden * 4.33) as hodin_mesic,
  r.castka_mesic - r.dnes_mesic as rozdil_mesic,
  (select jsonb_agg(jsonb_build_object('poradi', k.poradi, 'kod', k.kreslo_kod, 'okno', k.okno) order by k.poradi)
     from analytika.najem_rozhodnuti_kreslo k where k.rozhodnuti_id = r.id) as kresla
from analytika.najem_rozhodnuti r join analytika.holic h on h.id = r.holic_id
order by r.holic_id, r.rozhodnuto desc, r.id desc;

-- pro aplikaci (Majitel): poslední rozhodnutí všech holičů – zdroj hodin, způsobu nájmu a výhradních oken
create or replace function public.app_najem_rozhodnuti() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  return coalesce((select jsonb_agg(jsonb_build_object(
      'jmeno', v.jmeno, 'zpusob', v.zpusob, 'hodin_tyden', v.hodin_tyden, 'hodin_smeny_tyden', v.hodin_smeny_tyden, 'smeny', v.smeny,
      'cena_hodiny', v.cena_hodiny, 'pausal', v.pausal, 'castka_mesic', v.castka_mesic, 'dnes_mesic', v.dnes_mesic,
      'stav', v.stav, 'plati_od', v.plati_od, 'rozhodnuto', v.rozhodnuto, 'poznamka', v.poznamka, 'kresla', coalesce(v.kresla, '[]'::jsonb))
    order by v.jmeno) from analytika.v_najem_rozhodnuti_posledni v), '[]'::jsonb);
end $$;
revoke all on function public.app_najem_rozhodnuti() from public, anon;
grant execute on function public.app_najem_rozhodnuti() to authenticated;
