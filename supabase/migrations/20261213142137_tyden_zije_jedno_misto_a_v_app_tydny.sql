-- „Týden žije“ na jednom místě (Keksa 13. 12. 2026): aplikace.tyden_zije počítá, co brání vrácení zveřejněného týdne
-- do úprav. Používá ji app_stav_tydne (pojistka) i app_tydny (web podle ní tlačítko Vrátit do úprav předem vypne).
create or replace function aplikace.tyden_zije(p_od date, p_firma int) returns jsonb
language sql stable security definer set search_path to '' as $f$
  select jsonb_build_object(
    'pohyby', (select count(*) from aplikace.smena_pohyb p where p.tyden_od = p_od and p.firma_id = p_firma),
    'nabidky', (select count(*) from aplikace.uvolneni u join aplikace.smena s on s.id = u.smena_id where s.tyden_od = p_od and s.firma_id = p_firma),
    'zakaznici', (select count(*) from aplikace.rezervace_strihu r
      where r.zruseno is null and not r.zkusebni and exists (select 1 from aplikace.smena s
        where s.tyden_od = p_od and s.firma_id = p_firma and s.holic_id = r.holic_id
          and r.zacatek < (s.tyden_od + s.den)::timestamp + make_interval(hours => s.hod_do)
          and r.konec > (s.tyden_od + s.den)::timestamp + make_interval(hours => s.hod_od))));
$f$;
revoke all on function aplikace.tyden_zije(date, int) from public, anon, authenticated;

do $do$
declare d text; a text; b text;
begin
  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'app_stav_tydne';
  a := $t$    select count(*) into np from aplikace.smena_pohyb p where p.tyden_od = p_od and p.firma_id = f;
    select count(*) into nn from aplikace.uvolneni u join aplikace.smena s on s.id = u.smena_id where s.tyden_od = p_od and s.firma_id = f;
    select count(*) into nz from aplikace.rezervace_strihu r
      where r.zruseno is null and not r.zkusebni and exists (select 1 from aplikace.smena s
        where s.tyden_od = p_od and s.firma_id = f and s.holic_id = r.holic_id
          and r.zacatek < (s.tyden_od + s.den)::timestamp + make_interval(hours => s.hod_do)
          and r.konec > (s.tyden_od + s.den)::timestamp + make_interval(hours => s.hod_od));
$t$;
  if position(a in d) = 0 then raise exception 'app_stav_tydne: nenalezena pojistka'; end if;
  b := $t$    select (z->>'pohyby')::int, (z->>'nabidky')::int, (z->>'zakaznici')::int into np, nn, nz from aplikace.tyden_zije(p_od, f) z;
$t$;
  execute replace(d, a, b);

  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'app_tydny';
  a := $t$jsonb_build_object('smeny', case when t.stav <> 'navrh' then aplikace.smeny_tydne(t.od) end)$t$;
  if position(a in d) = 0 then raise exception 'app_tydny: nenalezeno místo'; end if;
  b := $t$jsonb_build_object('smeny', case when t.stav <> 'navrh' then aplikace.smeny_tydne(t.od) end, 'zije', case when t.stav = 'zverejneno' then aplikace.tyden_zije(t.od, t.firma_id) end)$t$;
  execute replace(d, a, b);
end $do$;
