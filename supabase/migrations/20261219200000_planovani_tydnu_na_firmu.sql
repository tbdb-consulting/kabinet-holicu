-- Plánování týdnů na firmu (Keksa 19. 12. 2026, výběr Otázky\261219_KABINET_generovani_tydne_vyber.md):
-- den a hodina generování zvlášť pro každou firmu, vypínač automatiky, ruční přidání týdne,
-- připomenutí neschváleného týdne zprávou správě po 2 dnech. Nastavuje admin, majitel i provozní.
-- Původní znění plan_param a doplnit_tydny je v aplikace.zmena, oblast funkce_pred_zmenou.
insert into aplikace.zmena (kdo, oblast, klic, pred, po)
select 'claude', 'funkce_pred_zmenou', p.proname, to_jsonb(pg_get_functiondef(p.oid)), to_jsonb('plánování týdnů na firmu'::text)
  from pg_proc p where p.pronamespace = 'aplikace'::regnamespace and p.proname in ('plan_param', 'doplnit_tydny');

create table if not exists aplikace.planovani (
  firma_id integer primary key,
  gen_den integer check (gen_den between 0 and 6),
  gen_cas time,
  auto boolean not null default true,
  pripominat boolean not null default false,
  zmenil text,
  zmeneno timestamptz not null default now());
alter table aplikace.planovani enable row level security;
revoke all on aplikace.planovani from anon, authenticated;
alter table aplikace.tyden add column if not exists pripomenuto timestamptz;

create or replace function aplikace.plan_param_f(p_firma integer, p date, out tydnu integer, out gen_den integer, out gen_cas time, out plan_od date, out auto boolean, out pripominat boolean)
 language sql stable security definer set search_path to ''
as $f$
  select o.tydnu, coalesce(pl.gen_den, o.gen_den), coalesce(pl.gen_cas, o.gen_cas), o.plan_od, coalesce(pl.auto, true), coalesce(pl.pripominat, false)
    from (select least(greatest(coalesce((n.data ->> 'tydnu')::int, 7), 1), 12) as tydnu,
                 least(greatest(coalesce((n.data ->> 'genDen')::int, 4), 0), 6) as gen_den,
                 coalesce(nullif(n.data ->> 'genCas', '')::time, '15:00') as gen_cas,
                 coalesce(nullif(n.data ->> 'planOd', '')::date, '2026-12-07') as plan_od
            from (select 1) x left join lateral (select data from aplikace.nastaveni where firma_id = 1 and plati_od <= p order by plati_od desc limit 1) n on true) o
    left join aplikace.planovani pl on pl.firma_id = p_firma $f$;

-- Dosavadní volání bez firmy teď platí pro firmu přihlášeného (úloha na pozadí: firma 1).
create or replace function aplikace.plan_param(p date, out tydnu integer, out gen_den integer, out gen_cas time, out plan_od date)
 language sql stable
as $f$
  select f.tydnu, f.gen_den, f.gen_cas, f.plan_od from aplikace.plan_param_f(aplikace.firma_ted(), p) f $f$;

create or replace function aplikace.prvni_tyden_f(p_firma integer, p_ted timestamptz default now())
 returns date language plpgsql stable security definer set search_path to ''
as $f$
declare t timestamp := p_ted at time zone 'Europe/Prague'; po date := aplikace.tyden_od(t::date); pr record;
begin
  select * into pr from aplikace.plan_param_f(p_firma, t::date);
  if t >= (po + pr.gen_den) + pr.gen_cas then po := po + 7; end if;
  return greatest(po, aplikace.tyden_od(pr.plan_od));
end $f$;

create or replace function aplikace.doplnit_tydny()
 returns integer language plpgsql security definer set search_path to ''
as $f$
declare f int; pr record; z date; n int; pridano int := 0; t record; dnes date := (now() at time zone 'Europe/Prague')::date;
begin
  for f in select distinct pv.firma_id from analytika.kreslo k join analytika.provozovna pv on pv.id = k.provozovna_id where k.aktivni loop
    select * into pr from aplikace.plan_param_f(f, dnes);
    if pr.auto then
      z := aplikace.prvni_tyden_f(f);
      with nove as (
        insert into aplikace.tyden (firma_id, od, kdo) select f, z + 7 * i, 'plán' from generate_series(0, pr.tydnu - 1) i
        on conflict (firma_id, od) do nothing returning od)
      select count(*) into n from nove;
      pridano := pridano + n;
    end if;
  end loop;
  if pridano > 0 then
    insert into aplikace.zmena (kdo, oblast, klic, po) values ('plán', 'tyden', dnes::text, to_jsonb(pridano));
  end if;
  -- připomenutí: týden čeká na schválení déle než 2 dny (jen firmy, které si to v Plánování týdnů zapnuly)
  for t in select ty.firma_id, ty.od from aplikace.tyden ty join aplikace.planovani pl on pl.firma_id = ty.firma_id and pl.pripominat
            where ty.stav = 'navrh' and ty.pripomenuto is null and ty.pridano < now() - interval '2 days' and ty.od >= aplikace.prvni_tyden_f(ty.firma_id) loop
    insert into aplikace.zprava (od_email, od_role, cil, text, email, firma_id)
    values ('aplikace', 'aplikace', 'sprava', 'Týden ' || to_char(t.od, 'FMDD. FMMM.') || '–' || to_char(t.od + 6, 'FMDD. FMMM. YYYY') || ' čeká na schválení už 2 dny. Otevři Rozpis a schval ho.', false, t.firma_id);
    update aplikace.tyden set pripomenuto = now() where firma_id = t.firma_id and od = t.od;
  end loop;
  return pridano;
end $f$;

create or replace function public.app_planovani()
 returns jsonb language plpgsql security definer set search_path to ''
as $f$
declare f int; pr record; z date; posl date; ted timestamp := now() at time zone 'Europe/Prague'; k timestamp; pl record;
begin
  perform analytika.over_pristup(array['admin', 'majitel', 'odpovedny']);
  f := aplikace.firma_ted();
  select * into pr from aplikace.plan_param_f(f, ted::date);
  z := aplikace.prvni_tyden_f(f);
  select max(t.od) into posl from aplikace.tyden t where t.firma_id = f;
  k := (aplikace.tyden_od(ted::date) + pr.gen_den) + pr.gen_cas;
  if ted >= k then k := k + interval '7 days'; end if;
  select p.zmenil, p.zmeneno, p.firma_id into pl from aplikace.planovani p where p.firma_id = f;
  return jsonb_build_object('firma', f, 'den', pr.gen_den, 'cas', to_char(pr.gen_cas, 'HH24:MI'), 'auto', pr.auto, 'pripominat', case when pl.firma_id is null then true else pr.pripominat end,
    'ulozeno', pl.firma_id is not null, 'tydnu', pr.tydnu, 'prvni', z, 'posledni', posl, 'dalsi', greatest(coalesce(posl + 7, z), z),
    'kdy', to_char(k, 'YYYY-MM-DD"T"HH24:MI'), 'plno', greatest(coalesce(posl + 7, z), z) > z + 77,
    'ceka', (select count(*) from aplikace.tyden t where t.firma_id = f and t.stav = 'navrh' and t.od >= z),
    'zmenil', pl.zmenil, 'zmeneno', pl.zmeneno);
end $f$;

create or replace function public.app_planovani_uloz(p_den integer, p_cas text, p_auto boolean, p_pripominat boolean)
 returns jsonb language plpgsql security definer set search_path to ''
as $f$
declare f int; c time; pred jsonb;
begin
  perform analytika.over_pristup(array['admin', 'majitel', 'odpovedny']);
  f := aplikace.firma_ted();
  if p_den is null or p_den not between 0 and 6 then raise exception 'Vyber den v týdnu.'; end if;
  if p_cas is null or p_cas !~ '^([01]?[0-9]|2[0-3]):[0-5][0-9]$' then raise exception 'Čas napiš jako hodiny a minuty, třeba 15:00.'; end if;
  c := p_cas::time;
  select to_jsonb(p) into pred from aplikace.planovani p where p.firma_id = f;
  insert into aplikace.planovani (firma_id, gen_den, gen_cas, auto, pripominat, zmenil, zmeneno)
  values (f, p_den, c, coalesce(p_auto, true), coalesce(p_pripominat, false), aplikace.kdo(), now())
  on conflict (firma_id) do update set gen_den = excluded.gen_den, gen_cas = excluded.gen_cas, auto = excluded.auto, pripominat = excluded.pripominat, zmenil = excluded.zmenil, zmeneno = now();
  insert into aplikace.zmena (kdo, oblast, klic, pred, po)
  values (aplikace.kdo(), 'planovani', f::text, pred, (select to_jsonb(p) from aplikace.planovani p where p.firma_id = f));
  perform aplikace.doplnit_tydny();
  return public.app_planovani();
end $f$;

create or replace function public.app_tyden_pridej()
 returns date language plpgsql security definer set search_path to ''
as $f$
declare f int; z date; posl date; nove date;
begin
  perform analytika.over_pristup(array['admin', 'majitel', 'odpovedny']);
  f := aplikace.firma_ted();
  z := aplikace.prvni_tyden_f(f);
  select max(t.od) into posl from aplikace.tyden t where t.firma_id = f;
  nove := greatest(coalesce(posl + 7, z), z);
  if nove > z + 77 then raise exception 'Dopředu jde naplánovat nejvýš 12 týdnů.'; end if;
  insert into aplikace.tyden (firma_id, od, kdo) values (f, nove, aplikace.kdo());
  insert into aplikace.zmena (kdo, oblast, klic, po) values (aplikace.kdo(), 'tyden', nove::text, to_jsonb('ručně přidaný týden'::text));
  return nove;
end $f$;

revoke all on function public.app_planovani(), public.app_planovani_uloz(integer, text, boolean, boolean), public.app_tyden_pridej() from public, anon;
grant execute on function public.app_planovani(), public.app_planovani_uloz(integer, text, boolean, boolean), public.app_tyden_pridej() to authenticated;

-- Připomenutí jako jedna zpráva za firmu (nasazeno jako planovani_tydnu_pripominka_jedna_zprava).
create or replace function aplikace.doplnit_tydny()
 returns integer language plpgsql security definer set search_path to ''
as $f$
declare f int; pr record; z date; n int; pridano int := 0; t record; dnes date := (now() at time zone 'Europe/Prague')::date;
begin
  for f in select distinct pv.firma_id from analytika.kreslo k join analytika.provozovna pv on pv.id = k.provozovna_id where k.aktivni loop
    select * into pr from aplikace.plan_param_f(f, dnes);
    if pr.auto then
      z := aplikace.prvni_tyden_f(f);
      with nove as (
        insert into aplikace.tyden (firma_id, od, kdo) select f, z + 7 * i, 'plán' from generate_series(0, pr.tydnu - 1) i
        on conflict (firma_id, od) do nothing returning od)
      select count(*) into n from nove;
      pridano := pridano + n;
    end if;
  end loop;
  if pridano > 0 then
    insert into aplikace.zmena (kdo, oblast, klic, po) values ('plán', 'tyden', dnes::text, to_jsonb(pridano));
  end if;
  for t in select ty.firma_id, min(ty.od) od, count(*) n from aplikace.tyden ty join aplikace.planovani pl on pl.firma_id = ty.firma_id and pl.pripominat
            where ty.stav = 'navrh' and ty.pripomenuto is null and ty.pridano < now() - interval '2 days' and ty.od >= aplikace.prvni_tyden_f(ty.firma_id)
            group by ty.firma_id loop
    insert into aplikace.zprava (od_email, od_role, cil, text, email, firma_id)
    values ('aplikace', 'aplikace', 'sprava', 'Týden ' || to_char(t.od, 'FMDD. FMMM.') || '–' || to_char(t.od + 6, 'FMDD. FMMM. YYYY')
      || case when t.n > 1 then ' a další ' || (t.n - 1) || ' čekají' else ' čeká' end || ' na schválení déle než 2 dny. Otevři Rozpis a schval.', false, t.firma_id);
    update aplikace.tyden ty set pripomenuto = now() where ty.firma_id = t.firma_id and ty.stav = 'navrh' and ty.pripomenuto is null and ty.pridano < now() - interval '2 days';
  end loop;
  return pridano;
end $f$;

-- app_tydny bere den, čas a vypínač firmy přihlášeného a vrací 'auto' (nasazeno jako planovani_tydnu_app_tydny_auto).
insert into aplikace.zmena (kdo, oblast, klic, pred, po)
select 'claude', 'funkce_pred_zmenou', 'app_tydny', to_jsonb(pg_get_functiondef('public.app_tydny'::regproc)), to_jsonb('plánování týdnů: vrací auto'::text);
create or replace function public.app_tydny()
 returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare z date; pr record; f int;
begin
  perform analytika.over_pristup(array['admin', 'majitel', 'odpovedny']);
  perform aplikace.doplnit_tydny();
  f := aplikace.firma_ted();
  z := aplikace.prvni_tyden_f(f);
  select * into pr from aplikace.plan_param_f(f, (now() at time zone 'Europe/Prague')::date);
  return jsonb_build_object(
    'prvni', z, 'tydnu', pr.tydnu, 'genDen', pr.gen_den, 'genCas', to_char(pr.gen_cas, 'HH24:MI'), 'auto', pr.auto,
    'tydny', (select coalesce(jsonb_agg(to_jsonb(t) || jsonb_build_object('smeny', case when t.stav <> 'navrh' then aplikace.smeny_tydne(t.od) end, 'zije', case when t.stav = 'zverejneno' then aplikace.tyden_zije(t.od, t.firma_id) end) order by t.od), '[]')
                from aplikace.tyden t where t.firma_id = f and t.od >= z),
    'neuzavrene', (select coalesce(jsonb_agg(jsonb_build_object('od', t.od,
                      'holicu', (select count(distinct s.holic_id) from aplikace.smena s where s.tyden_od = t.od and s.firma_id = t.firma_id)) order by t.od), '[]')
                from aplikace.tyden t where t.firma_id = f and t.od < z and t.stav = 'zverejneno'));
end $function$;
