-- Změna křesla mimo plánování (Keksa 12. 12. 2026): provozní, majitel a admin smí ve schváleném a zveřejněném týdnu
-- křeslo holiči přidělit, odebrat nebo přesunout. Platí hned, holič dostane zprávu od aplikace (jen u zveřejněného týdne).
-- Odebrané hodiny se v předpisu odečtou jako předané křeslo, přidělené se přičtou jako křeslo navíc, přesun u téhož holiče se neprojeví.
-- Jen budoucí hodiny; objednaný zákazník v odebíraných hodinách změnu zastaví; fixní blok jde měnit stejně, jen pro ten týden.

alter table aplikace.smena_pohyb add column if not exists akce text, add column if not exists poznamka text,
  add column if not exists na_kreslo_id integer references analytika.kreslo(id), add column if not exists na_den smallint, add column if not exists na_hod_od smallint;
alter table aplikace.smena_pohyb drop constraint smena_pohyb_druh_check;
alter table aplikace.smena_pohyb add constraint smena_pohyb_druh_check check (druh = any (array['uvolneno', 'vraceno', 'prevzato', 'vzato_volne', 'dovolena', 'sprava']));
alter table aplikace.smena_pohyb add constraint smena_pohyb_akce_check check ((druh = 'sprava') = (akce is not null) and (akce is null or akce in ('pridel', 'odeber', 'presun')));

-- co okno Změna křesla potřebuje: holiči a křesla zvolené firmy (bez e-mailů)
create or replace function public.app_kreslo_zmena_volby()
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare f int;
begin
  perform analytika.over_pristup(array['admin', 'majitel', 'odpovedny']);
  f := aplikace.firma_ted();
  return jsonb_build_object(
    'holici', (select coalesce(jsonb_agg(jsonb_build_object('id', h.id, 'jmeno', h.zobrazene) order by h.zobrazene), '[]'::jsonb)
                 from analytika.holic h where h.aktivni and (h.firma_id = f or f = any(coalesce(h.dalsi_firmy, '{}')))),
    'kresla', (select coalesce(jsonb_agg(jsonb_build_object('kod', k.kod, 'od', aplikace.prov_od(k.provozovna_id), 'do', aplikace.prov_do(k.provozovna_id)) order by k.kod), '[]'::jsonb)
                 from analytika.kreslo k where k.aktivni and aplikace.firma_kresla(k.id) = f));
end $$;
revoke all on function public.app_kreslo_zmena_volby() from public, anon;
grant execute on function public.app_kreslo_zmena_volby() to authenticated;

create or replace function public.app_kreslo_zmena(p_tyden date, p_akce text, p_kod text, p_den integer, p_od integer, p_do integer,
  p_holic integer default null, p_na_kod text default null, p_na_den integer default null, p_na_od integer default null, p_poznamka text default null)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare f int; st text; k analytika.kreslo; k2 analytika.kreslo; s aplikace.smena; cil int; nd int; na int; nb int; d date;
  pozn text := nullif(left(btrim(coalesce(p_poznamka, '')), 300), ''); kdo text; dny text[] := array['pondělí', 'úterý', 'středa', 'čtvrtek', 'pátek', 'sobota', 'neděle'];
  kdy1 text; kdy2 text; dov text;
begin
  perform analytika.over_pristup(array['admin', 'majitel', 'odpovedny']);
  f := aplikace.firma_ted();
  if p_akce is null or p_akce not in ('pridel', 'odeber', 'presun') then raise exception 'Neznámá změna.'; end if;
  select t.stav into st from aplikace.tyden t where t.od = p_tyden and t.firma_id = f;
  if st is null or st not in ('schvaleno', 'zverejneno') then raise exception 'Takhle jde měnit jen schválený nebo zveřejněný týden. Návrh se upravuje přímo v rozpisu.'; end if;
  select * into k from analytika.kreslo x where x.kod = p_kod and x.aktivni and aplikace.firma_kresla(x.id) = f;
  if not found then raise exception 'Neznámé křeslo.'; end if;
  if p_den is null or p_den not between 0 and 6 or p_od is null or p_do is null or p_od >= p_do then raise exception 'Vyber den a hodiny.'; end if;
  if aplikace.smena_zacatek(p_tyden, p_den, p_od) <= now() then raise exception 'Měnit jde jen hodiny, které ještě nezačaly.'; end if;
  kdo := coalesce(aplikace.uzivatel_jmeno(lower(auth.jwt() ->> 'email')), 'správa');
  dov := case when pozn is not null then ' Poznámka: ' || pozn else '' end;
  kdy1 := dny[p_den + 1] || ' ' || to_char(p_tyden + p_den, 'FMDD. FMMM. YYYY') || ' ' || p_od || ':00–' || p_do || ':00, křeslo ' || k.kod;

  if p_akce = 'pridel' then
    if p_holic is null or not exists (select 1 from analytika.holic h where h.id = p_holic and h.aktivni and (h.firma_id = f or f = any(coalesce(h.dalsi_firmy, '{}')))) then raise exception 'Vyber holiče.'; end if;
    if p_od < aplikace.prov_od(k.provozovna_id) or p_do > aplikace.prov_do(k.provozovna_id) then raise exception 'Křeslo jde přidělit jen v otevírací době provozovny.'; end if;
    if aplikace.ma_smenu(p_holic, p_tyden, p_den, p_od, p_do) then raise exception 'Holič má v tu dobu už jiné křeslo.'; end if;
    begin
      insert into aplikace.smena (tyden_od, kreslo_id, holic_id, den, hod_od, hod_do, druh, rucne) values (p_tyden, k.id, p_holic, p_den, p_od, p_do, 'smena', true);
    exception when exclusion_violation then raise exception 'Tyhle hodiny na křesle nejsou volné.';
    end;
    perform aplikace.smena_spoj(p_tyden, k.id, p_den);
    insert into aplikace.smena_pohyb (druh, akce, tyden_od, kreslo_id, den, hod_od, hod_do, komu_holic_id, poznamka) values ('sprava', 'pridel', p_tyden, k.id, p_den, p_od, p_do, p_holic, pozn);
    if st = 'zverejneno' then perform aplikace.oznam_holici(p_holic, 'Máš nové křeslo: ' || kdy1 || '. Zapsal(a) ho ' || kdo || '.' || dov); end if;
    return jsonb_build_object('akce', 'pridel', 'hodin', p_do - p_od);
  end if;

  -- odebrání a přesun vycházejí z křesla, které někdo má a které vybrané hodiny celé pokrývá
  select * into s from aplikace.smena x where x.tyden_od = p_tyden and x.kreslo_id = k.id and x.den = p_den and x.hod_od <= p_od and x.hod_do >= p_do for update;
  if not found then raise exception 'V těch hodinách na křesle nikdo není, nebo hodiny patří víc holičům. Vyber hodiny jednoho holiče.'; end if;
  d := p_tyden + p_den;
  if p_akce = 'presun' then
    cil := coalesce(p_holic, s.holic_id); nd := coalesce(p_na_den, p_den); na := coalesce(p_na_od, p_od); nb := na + (p_do - p_od);
    select * into k2 from analytika.kreslo x where x.kod = coalesce(p_na_kod, p_kod) and x.aktivni and aplikace.firma_kresla(x.id) = f;
    if not found then raise exception 'Neznámé cílové křeslo.'; end if;
    if k2.id = k.id and nd = p_den and na = p_od and cil = s.holic_id then raise exception 'Nic se nemění – vyber jiné křeslo, den, hodinu nebo holiče.'; end if;
    if nd not between 0 and 6 or na < aplikace.prov_od(k2.provozovna_id) or nb > aplikace.prov_do(k2.provozovna_id) then raise exception 'Cílové hodiny jsou mimo otevírací dobu provozovny.'; end if;
    if aplikace.smena_zacatek(p_tyden, nd, na) <= now() then raise exception 'Přesunout jde jen na hodiny, které ještě nezačaly.'; end if;
    if not exists (select 1 from analytika.holic h where h.id = cil and h.aktivni and (h.firma_id = f or f = any(coalesce(h.dalsi_firmy, '{}')))) then raise exception 'Vyber holiče.'; end if;
  end if;
  -- objednaný zákazník: nevadí jen tehdy, když holič i čas zůstávají a mění se pouze křeslo
  if not (p_akce = 'presun' and cil = s.holic_id and nd = p_den and na = p_od)
     and exists (select 1 from aplikace.rezervace_strihu q where q.holic_id = s.holic_id and q.zruseno is null and q.zacatek < d + make_interval(hours => p_do) and q.konec > d + make_interval(hours => p_od)) then
    raise exception 'Holič má na ty hodiny objednané zákazníky. Nejdřív jim musí termín zrušit nebo přesunout.';
  end if;
  delete from aplikace.uvolneni u where u.smena_id = s.id;
  delete from aplikace.smena where id = s.id;
  if s.hod_od < p_od then insert into aplikace.smena (tyden_od, kreslo_id, holic_id, den, hod_od, hod_do, druh, rucne) values (s.tyden_od, s.kreslo_id, s.holic_id, s.den, s.hod_od, p_od, s.druh, s.rucne); end if;
  if p_do < s.hod_do then insert into aplikace.smena (tyden_od, kreslo_id, holic_id, den, hod_od, hod_do, druh, rucne) values (s.tyden_od, s.kreslo_id, s.holic_id, s.den, p_do, s.hod_do, s.druh, s.rucne); end if;

  if p_akce = 'odeber' then
    perform aplikace.smena_spoj(p_tyden, k.id, p_den);
    insert into aplikace.smena_pohyb (druh, akce, tyden_od, kreslo_id, den, hod_od, hod_do, od_holic_id, byl_fix, poznamka) values ('sprava', 'odeber', p_tyden, k.id, p_den, p_od, p_do, s.holic_id, s.druh = 'fix', pozn);
    if st = 'zverejneno' then perform aplikace.oznam_holici(s.holic_id, 'Křeslo ti bylo odebráno: ' || kdy1 || '. Zapsal(a) to ' || kdo || '.' || dov); end if;
    return jsonb_build_object('akce', 'odeber', 'hodin', p_do - p_od);
  end if;

  if aplikace.ma_smenu(cil, p_tyden, nd, na, nb) then raise exception 'Holič má v cílovou dobu už jiné křeslo.'; end if;
  begin
    insert into aplikace.smena (tyden_od, kreslo_id, holic_id, den, hod_od, hod_do, druh, rucne) values (p_tyden, k2.id, cil, nd, na, nb, 'smena', true);
  exception when exclusion_violation then raise exception 'Cílové hodiny na křesle nejsou volné.';
  end;
  perform aplikace.smena_spoj(p_tyden, k.id, p_den); perform aplikace.smena_spoj(p_tyden, k2.id, nd);
  insert into aplikace.smena_pohyb (druh, akce, tyden_od, kreslo_id, den, hod_od, hod_do, od_holic_id, komu_holic_id, byl_fix, poznamka, na_kreslo_id, na_den, na_hod_od)
    values ('sprava', 'presun', p_tyden, k.id, p_den, p_od, p_do, s.holic_id, cil, s.druh = 'fix', pozn, k2.id, nd, na);
  if st = 'zverejneno' then
    kdy2 := dny[nd + 1] || ' ' || to_char(p_tyden + nd, 'FMDD. FMMM. YYYY') || ' ' || na || ':00–' || nb || ':00, křeslo ' || k2.kod;
    if cil = s.holic_id then perform aplikace.oznam_holici(cil, 'Tvoje křeslo se přesunulo: z ' || kdy1 || ' na ' || kdy2 || '. Zapsal(a) to ' || kdo || '.' || dov);
    else
      perform aplikace.oznam_holici(s.holic_id, 'Křeslo ti bylo odebráno: ' || kdy1 || '. Zapsal(a) to ' || kdo || '.' || dov);
      perform aplikace.oznam_holici(cil, 'Máš nové křeslo: ' || kdy2 || '. Zapsal(a) ho ' || kdo || '.' || dov);
    end if;
  end if;
  return jsonb_build_object('akce', 'presun', 'hodin', p_do - p_od);
end $$;
revoke all on function public.app_kreslo_zmena(date, text, text, integer, integer, integer, integer, text, integer, integer, text) from public, anon;
grant execute on function public.app_kreslo_zmena(date, text, text, integer, integer, integer, integer, text, integer, integer, text) to authenticated;

-- předpis nájmu a seznam pohybů znají nový druh
do $$
declare d text; a1 text := 'where druh in (''prevzato'', ''vzato_volne'') and komu_holic_id is not null'; a2 text := 'where druh in (''prevzato'', ''dovolena'') and od_holic_id is not null';
  b1 text := '''od'', h1.zobrazene, ''komu'', h2.zobrazene, ''fix'', p.byl_fix)';
begin
  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'aplikace' and p.proname = 'predpis_vypocet';
  if position(a1 in d) = 0 or position(a2 in d) = 0 then raise exception 'predpis_vypocet: místo nenalezeno'; end if;
  d := replace(d, a1, 'where druh in (''prevzato'', ''vzato_volne'', ''sprava'') and komu_holic_id is not null and komu_holic_id is distinct from od_holic_id');
  d := replace(d, a2, 'where druh in (''prevzato'', ''dovolena'', ''sprava'') and od_holic_id is not null and od_holic_id is distinct from komu_holic_id');
  execute d;
  d := pg_get_functiondef('public.app_pohyby_smen(integer)'::regprocedure);
  if position(b1 in d) = 0 then raise exception 'app_pohyby_smen: místo nenalezeno'; end if;
  d := replace(d, b1, '''od'', h1.zobrazene, ''komu'', h2.zobrazene, ''fix'', p.byl_fix, ''akce'', p.akce, ''pozn'', p.poznamka, ''na_kod'', (select kk.kod from analytika.kreslo kk where kk.id = p.na_kreslo_id), ''na_d'', p.na_den, ''na_a'', p.na_hod_od, ''zapsal'', case when p.druh = ''sprava'' then aplikace.uzivatel_jmeno(p.kdo) end)');
  execute d;
end $$;
