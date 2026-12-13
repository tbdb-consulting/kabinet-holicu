-- Zkušební firma: zveřejněné týdny T0–T4 (dřív T0–T3), schválený T5. Testy potřebují zveřejněné křeslo dost daleko dopředu (dovolená, uvolnění).
do $do$
declare d text;
begin
  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'aplikace' and p.proname = 'zk_napln';
  if position($t$when i = 4 then 'schvaleno'$t$ in d) = 0 or position('generate_series(-1, 4) i' in d) = 0 or position('case when i < 4 then' in d) = 0 then raise exception 'zk_napln: nenalezeno místo'; end if;
  d := replace(d, $t$when i = 4 then 'schvaleno'$t$, $t$when i = 5 then 'schvaleno'$t$);
  d := replace(d, 'generate_series(-1, 4) i', 'generate_series(-1, 5) i');
  d := replace(d, 'case when i < 4 then', 'case when i < 5 then');
  execute d;
end $do$;
