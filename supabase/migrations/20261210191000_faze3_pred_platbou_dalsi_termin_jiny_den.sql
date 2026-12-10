-- Další termín u střihu v Můj den = až jiný den než tento střih (druhý střih téhož dne se nepočítá).
do $$ declare d text := pg_get_functiondef('public.app_moje_strihy(integer)'::regprocedure); a text := 's.zruseno is null and s.zacatek > r.zacatek)';
begin
  if position(a in d) = 0 then raise exception 'app_moje_strihy: hledaný text chybí'; end if;
  execute replace(d, a, 's.zruseno is null and s.zacatek::date > r.zacatek::date)');
end $$;
