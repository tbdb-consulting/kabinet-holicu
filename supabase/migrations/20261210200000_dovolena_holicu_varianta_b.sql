-- Dovolená holičů, varianta B (Keksa 10. 12. 2026: „Postav B“, zkušebně): každý holič má na rok počet hodin, které smí zrušit
-- z rezervovaného křesla a nájem se mu za ně vrátí. Nárok nastavuje majitel každému holiči; výchozí = průměr odstříhaných hodin
-- za měsíc z posledních 3 měsíců historie rezervací. PRACOVNÍ (nerozhodnuto): lhůta 7 dní předem, fix a výhradní křeslo se počítají
-- stejně jako u předaného křesla, nevyčerpané hodiny se nepřevádějí, poměrná část při nástupu se neřeší. Zatím jen zkušebním holičům.

create table if not exists aplikace.dovolena_narok (
  holic_id int not null references analytika.holic(id), rok int not null, hodin int not null check (hodin between 0 and 2000),
  kdo text default aplikace.kdo(), kdy timestamptz not null default now(), primary key (holic_id, rok));
alter table aplikace.dovolena_narok enable row level security;
comment on table aplikace.dovolena_narok is 'Ručně nastavený roční nárok hodin dovolené holiče (zrušení křesla s vrácením nájmu). Bez řádku platí výchozí hodnota z aplikace.dovolena_vychozi.';

alter table analytika.firma add column if not exists dovolena_dni_predem int not null default 7;
comment on column analytika.firma.dovolena_dni_predem is 'Kolik dní předem musí holič zrušit křeslo z dovolené (PRACOVNÍ hodnota 7).';

alter table aplikace.smena_pohyb drop constraint smena_pohyb_druh_check;
alter table aplikace.smena_pohyb add constraint smena_pohyb_druh_check check (druh = any (array['uvolneno', 'vraceno', 'prevzato', 'vzato_volne', 'dovolena']));

-- Výchozí nárok: průměr odstříhaných hodin za měsíc z posledních 3 měsíců historie (91 dní před posledním dnem historie).
create or replace function aplikace.dovolena_vychozi(p_hid int)
returns jsonb language sql stable security definer set search_path to '' as $$
  with m as (select max(zacatek)::date d from analytika.rezervace_hist),
  s as (select coalesce(sum(extract(epoch from (r.konec - r.zacatek)) / 3600.0), 0) hod
          from analytika.rezervace_hist r join analytika.holic h on lower(h.jmeno) = lower(r.holic_zdroj), m
         where h.id = p_hid and r.zacatek::date > m.d - 91 and coalesce(r.dostavil, '') <> 'Nedostavil se')
  select jsonb_build_object('hodin', round(s.hod / 3.0)::int, 'odstrihano', round(s.hod)::int, 'od', m.d - 90, 'do', m.d) from s, m
$$;
create or replace function aplikace.dovolena_narok_hodin(p_hid int, p_rok int)
returns int language sql stable security definer set search_path to '' as $$
  select coalesce((select hodin from aplikace.dovolena_narok where holic_id = p_hid and rok = p_rok), (aplikace.dovolena_vychozi(p_hid)->>'hodin')::int, 0)
$$;
create or replace function aplikace.dovolena_cerpano(p_hid int, p_rok int)
returns int language sql stable security definer set search_path to '' as $$
  select coalesce(sum(hod_do - hod_od), 0)::int from aplikace.smena_pohyb where druh = 'dovolena' and od_holic_id = p_hid and extract(year from tyden_od + den)::int = p_rok
$$;
revoke all on function aplikace.dovolena_vychozi(int), aplikace.dovolena_narok_hodin(int, int), aplikace.dovolena_cerpano(int, int) from public, anon, authenticated;

-- Předpis nájmu: hodiny zrušené z dovolené se odečtou stejně jako předané křeslo.
do $$ declare d text := pg_get_functiondef('aplikace.predpis_vypocet(date)'::regprocedure); a text := $a$from p where druh = 'prevzato' and od_holic_id is not null$a$;
begin
  if position(a in d) = 0 then raise exception 'predpis_vypocet: hledaný text chybí'; end if;
  execute replace(d, a, $b$from p where druh in ('prevzato', 'dovolena') and od_holic_id is not null$b$);
end $$;

-- Holič: stav dovolené
create or replace function public.app_dovolena(p_rok int default null)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare ja int := analytika.muj_holic(); r int := coalesce(p_rok, extract(year from now() at time zone 'Europe/Prague')::int); n int; c int;
begin
  if auth.uid() is null or ja is null then return jsonb_build_object('smi', false); end if;
  n := aplikace.dovolena_narok_hodin(ja, r); c := aplikace.dovolena_cerpano(ja, r);
  return jsonb_build_object('smi', (select h.zkusebni and h.aktivni from analytika.holic h where h.id = ja), 'rok', r, 'narok', n, 'cerpano', c, 'zbyva', greatest(n - c, 0),
    'dalsi_rok', jsonb_build_object('rok', r + 1, 'zbyva', greatest(aplikace.dovolena_narok_hodin(ja, r + 1) - aplikace.dovolena_cerpano(ja, r + 1), 0)),
    'dni_predem', (select f.dovolena_dni_predem from analytika.firma f where f.id = aplikace.firma_holice(ja)));
end $$;

-- Holič: zrušit rezervované křeslo (nebo jeho část) z dovolené
create or replace function public.app_dovolena_zrus(p_smena_id bigint, p_od int default null, p_do int default null)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare ja int := analytika.muj_holic(); s aplikace.smena; a int; b int; r int; n int; c int; dni int; d date;
begin
  if auth.uid() is null or ja is null then raise exception 'Nejsi přihlášený jako holič.' using errcode = '42501'; end if;
  if not exists (select 1 from analytika.holic h where h.id = ja and h.aktivni and h.zkusebni) then raise exception 'Zrušení z dovolené se zatím jen zkouší.'; end if;
  select * into s from aplikace.smena where id = p_smena_id for update;
  if not found or s.holic_id <> ja then raise exception 'Tohle není tvoje rezervované křeslo.'; end if;
  if not exists (select 1 from aplikace.tyden t where t.od = s.tyden_od and t.firma_id = s.firma_id and t.stav = 'zverejneno') then raise exception 'Týden není zveřejněný.'; end if;
  a := coalesce(p_od, s.hod_od); b := coalesce(p_do, s.hod_do);
  if a < s.hod_od or b > s.hod_do or a >= b then raise exception 'Čas musí být uvnitř rezervovaného křesla.'; end if;
  select f.dovolena_dni_predem into dni from analytika.firma f where f.id = s.firma_id;
  if aplikace.smena_zacatek(s.tyden_od, s.den, a) <= now() + make_interval(days => dni) then raise exception 'Z dovolené jde zrušit jen křeslo, které začíná nejdřív za % dní.', dni; end if;
  d := s.tyden_od + s.den; r := extract(year from d)::int;
  n := aplikace.dovolena_narok_hodin(ja, r); c := aplikace.dovolena_cerpano(ja, r);
  if c + (b - a) > n then raise exception 'Na rok % ti zbývá % h dovolené, tohle je % h.', r, greatest(n - c, 0), b - a; end if;
  if exists (select 1 from aplikace.rezervace_strihu q where q.holic_id = ja and q.zruseno is null and q.zacatek < d + make_interval(hours => b) and q.konec > d + make_interval(hours => a)) then
    raise exception 'Na ty hodiny máš objednané zákazníky. Nejdřív jim termín zruš nebo přesuň.'; end if;
  delete from aplikace.smena where id = s.id;
  if s.hod_od < a then insert into aplikace.smena (tyden_od, kreslo_id, holic_id, den, hod_od, hod_do, druh, rucne) values (s.tyden_od, s.kreslo_id, s.holic_id, s.den, s.hod_od, a, s.druh, s.rucne); end if;
  if b < s.hod_do then insert into aplikace.smena (tyden_od, kreslo_id, holic_id, den, hod_od, hod_do, druh, rucne) values (s.tyden_od, s.kreslo_id, s.holic_id, s.den, b, s.hod_do, s.druh, s.rucne); end if;
  perform aplikace.smena_spoj(s.tyden_od, s.kreslo_id, s.den);
  insert into aplikace.smena_pohyb (druh, tyden_od, kreslo_id, den, hod_od, hod_do, od_holic_id, byl_fix, firma_id) values ('dovolena', s.tyden_od, s.kreslo_id, s.den, a, b, ja, s.druh = 'fix', s.firma_id);
  return jsonb_build_object('hodin', b - a, 'rok', r, 'zbyva', greatest(n - c - (b - a), 0));
end $$;

-- Správa: přehled a nastavení nároku
create or replace function public.app_dovolena_prehled(p_rok int default null)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare r int := coalesce(p_rok, extract(year from now() at time zone 'Europe/Prague')::int); f int := aplikace.firma_ted();
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  return jsonb_build_object('rok', r, 'dni_predem', (select dovolena_dni_predem from analytika.firma where id = f),
    'holici', (select coalesce(jsonb_agg(jsonb_build_object('id', h.id, 'jmeno', h.zobrazene, 'zkusebni', h.zkusebni, 'narok', aplikace.dovolena_narok_hodin(h.id, r),
                 'rucne', exists (select 1 from aplikace.dovolena_narok n where n.holic_id = h.id and n.rok = r), 'vychozi', aplikace.dovolena_vychozi(h.id),
                 'cerpano', aplikace.dovolena_cerpano(h.id, r)) order by h.zkusebni, h.zobrazene), '[]'::jsonb)
                 from analytika.holic h where h.aktivni and aplikace.firma_holice(h.id) = f and aplikace.vidim_holice(h.id)));
end $$;
create or replace function public.app_dovolena_nastav(p_holic_id int, p_rok int, p_hodin int default null)
returns void language plpgsql security definer set search_path to '' as $$
declare stare int;
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  if not exists (select 1 from analytika.holic h where h.id = p_holic_id and h.aktivni) or not aplikace.vidim_holice(p_holic_id) or aplikace.firma_holice(p_holic_id) <> aplikace.firma_ted() then raise exception 'Holič nenalezen.'; end if;
  if p_rok is null or p_rok < 2026 or p_rok > 2100 then raise exception 'Neplatný rok.'; end if;
  if p_hodin is not null and (p_hodin < 0 or p_hodin > 2000) then raise exception 'Počet hodin musí být mezi 0 a 2000.'; end if;
  select hodin into stare from aplikace.dovolena_narok where holic_id = p_holic_id and rok = p_rok;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'dovolena', p_holic_id || '/' || p_rok, to_jsonb(stare), to_jsonb(p_hodin));
  if p_hodin is null then delete from aplikace.dovolena_narok where holic_id = p_holic_id and rok = p_rok;
  else insert into aplikace.dovolena_narok (holic_id, rok, hodin) values (p_holic_id, p_rok, p_hodin)
         on conflict (holic_id, rok) do update set hodin = excluded.hodin, kdo = aplikace.kdo(), kdy = now(); end if;
end $$;
revoke all on function public.app_dovolena(int), public.app_dovolena_zrus(bigint, int, int), public.app_dovolena_prehled(int), public.app_dovolena_nastav(int, int, int) from public, anon;
grant execute on function public.app_dovolena(int), public.app_dovolena_zrus(bigint, int, int), public.app_dovolena_prehled(int), public.app_dovolena_nastav(int, int, int) to authenticated;
