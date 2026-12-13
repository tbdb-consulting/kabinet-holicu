-- Zkušební firma: data, na kterých projdou zapisující testy holiče (13. 12. 2026).
-- 1) Zkušební holič 1 nemá křeslo v sobotu, aby se sobotní nabídka kolegy nekryla s jeho křeslem (převzetí nabídky).
-- 2) V neděli prvního zveřejněného týdne nemá zákazníky, aby šlo křeslo nabídnout kolegům.
do $$
declare d text; a1 text := $a$(1, 1, '{5,6}', 9, 17, 'smena')$a$; b1 text := $b$(1, 1, '{6}', 9, 17, 'smena')$b$;
  a2 text := $a$and not (s.holic_id = h[6] and s.kreslo_id = k[2] and s.tyden_od = w0 + 7)$a$;
  b2 text := $b$and not (s.holic_id = h[6] and s.kreslo_id = k[2] and s.tyden_od = w0 + 7)
     and not (s.holic_id = h[1] and s.den = 6 and s.tyden_od = w0 + 7)$b$;
begin
  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'aplikace' and p.proname = 'zk_napln';
  if position(a1 in d) = 0 or position(a2 in d) = 0 then raise exception 'zk_napln: nenalezeno místo'; end if;
  execute replace(replace(d, a1, b1), a2, b2);
end $$;
