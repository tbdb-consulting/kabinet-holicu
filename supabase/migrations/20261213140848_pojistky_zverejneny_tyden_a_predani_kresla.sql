-- Pojistky u zveřejněného týdne (Keksa 13. 12. 2026, části A a B):
-- A) app_stav_tydne: zveřejněný týden jde vrátit do úprav jen, dokud se v něm nic nestalo
--    (žádný pohyb křesla, žádná otevřená nabídka, žádný objednaný zákazník na křesle; zkušební střihy se nepočítají).
-- B) app_uvolni a app_prevezmi: křeslo nejde nabídnout ani převzít, je-li v těch hodinách objednaný zákazník
--    (zkušební střih se počítá jen u zkušebního holiče).
-- Úprava platného znění funkcí nahrazením pasáží; když se místo nenajde, migrace skončí chybou.
do $do$
declare d text; a text; b text;
begin
  -- A
  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'app_stav_tydne';
  a := $t$declare stary text; stare jsonb; n int; f int := aplikace.firma_ted();$t$;
  if position(a in d) = 0 then raise exception 'app_stav_tydne: nenalezena deklarace'; end if;
  d := replace(d, a, $t$declare stary text; stare jsonb; n int; f int := aplikace.firma_ted(); np int; nn int; nz int;$t$);
  a := $t$  if p_stav in ('schvaleno', 'navrh') then
    stare := aplikace.smeny_tydne(p_od);$t$;
  if position(a in d) = 0 then raise exception 'app_stav_tydne: nenalezeno místo pro pojistku'; end if;
  b := $t$  if stary = 'zverejneno' and p_stav in ('schvaleno', 'navrh') then
    select count(*) into np from aplikace.smena_pohyb p where p.tyden_od = p_od and p.firma_id = f;
    select count(*) into nn from aplikace.uvolneni u join aplikace.smena s on s.id = u.smena_id where s.tyden_od = p_od and s.firma_id = f;
    select count(*) into nz from aplikace.rezervace_strihu r
      where r.zruseno is null and not r.zkusebni and exists (select 1 from aplikace.smena s
        where s.tyden_od = p_od and s.firma_id = f and s.holic_id = r.holic_id
          and r.zacatek < (s.tyden_od + s.den)::timestamp + make_interval(hours => s.hod_do)
          and r.konec > (s.tyden_od + s.den)::timestamp + make_interval(hours => s.hod_od));
    if np + nn + nz > 0 then
      raise exception 'Tenhle týden už žije, vrátit do úprav ho nejde (objednaní zákazníci: %, změny křesel po zveřejnění: %, otevřené nabídky křesel: %). Jednotlivá křesla změň kliknutím v rozpisu.', nz, np, nn;
    end if;
  end if;
$t$;
  execute replace(d, a, b || a);

  -- B: nabídnutí křesla
  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'app_uvolni';
  a := $t$  if p_komu is not null then$t$;
  if position(a in d) = 0 then raise exception 'app_uvolni: nenalezeno místo pro pojistku'; end if;
  b := $t$  if exists (select 1 from aplikace.rezervace_strihu r join analytika.holic h on h.id = r.holic_id
      where r.holic_id = ja and r.zruseno is null and (not r.zkusebni or h.zkusebni)
        and r.zacatek < (s.tyden_od + s.den)::timestamp + make_interval(hours => b)
        and r.konec > (s.tyden_od + s.den)::timestamp + make_interval(hours => a)) then
    raise exception 'V těch hodinách máš objednaného zákazníka. Nejdřív jeho termín zruš nebo přesuň, pak křeslo nabídni.';
  end if;
$t$;
  execute replace(d, a, b || a);

  -- B: převzetí křesla
  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'app_prevezmi';
  a := $t$  delete from aplikace.smena where id = s.id;$t$;
  if position(a in d) = 0 then raise exception 'app_prevezmi: nenalezeno místo pro pojistku'; end if;
  b := $t$  if exists (select 1 from aplikace.rezervace_strihu r join analytika.holic h on h.id = r.holic_id
      where r.holic_id = s.holic_id and r.zruseno is null and (not r.zkusebni or h.zkusebni)
        and r.zacatek < (s.tyden_od + s.den)::timestamp + make_interval(hours => b)
        and r.konec > (s.tyden_od + s.den)::timestamp + make_interval(hours => a)) then
    raise exception 'V těch hodinách má kolega objednaného zákazníka, křeslo teď převzít nejde. Ať nejdřív jeho termín zruší nebo přesune.';
  end if;
$t$;
  execute replace(d, a, b || a);
end $do$;
