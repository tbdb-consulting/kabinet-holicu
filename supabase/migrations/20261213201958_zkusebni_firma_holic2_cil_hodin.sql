-- Zkušební firma: cíl hodin týdně se v rozpisu bere z rozhodnutí o nájmu (hodin_smen_tyden), ne z dotazníku.
-- Holič 2 má cíl 20 h, ale může jen úterý a čtvrtek po 5 h – v návrhu týdne mu hodiny chybí (test „Nevejde se“).
do $$
declare d text; a text := $a$(2, '{"4": 5}',         8,$a$;
begin
  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'aplikace' and p.proname = 'zk_prani';
  if position(a in d) = 0 then raise exception 'zk_prani: nenalezeno'; end if;
  execute replace(d, a, $b$(2, '{"4": 5}',        20,$b$);
end $$;
