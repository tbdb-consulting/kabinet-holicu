-- Zkušební firma: data pro zbylé testy (13. 12. 2026).
-- 1) Zkušební holič 3 nemá žádné křeslo (test holiče bez rezervovaných křesel, účet zkholic3).
-- 2) Převzetí nabídky v generátoru dělá holič 1 v sobotu lednového týdne (w0 + 28): v lednu má hodiny navíc pro test předpisu.
-- 3) Holič 2 chce 5 rezervací po 4 h, ale může jen úterý a čtvrtek – v návrhu týdne mu hodiny chybí (test „Nevejde se“).
-- 4) Zkušební holič 6 je zároveň provozní (test provozního, který stříhá, účet zkholic6).
do $$
declare d text;
  r text[][] := array[
    array[$a$(3, 2, '{0,2,4}', 9, 13, 'smena'), $a$, ''],
    array[$a$where x.id = h[3];$a$, $b$where x.id = h[1];$b$],
    array[$a$'holič 3 nemá přihlášený účet'$a$, $b$'holič 1 nemá přihlášený účet'$b$],
    array[$a$s.holic_id = h[6] and s.tyden_od = w0 + 7 and s.den = 6;$a$, $b$s.holic_id = h[6] and s.tyden_od = w0 + 28 and s.den = 5;$b$]];
  i int;
begin
  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'aplikace' and p.proname = 'zk_napln';
  for i in 1..array_length(r, 1) loop
    if position(r[i][1] in d) = 0 then raise exception 'zk_napln: nenalezeno %', r[i][1]; end if;
    d := replace(d, r[i][1], r[i][2]);
  end loop;
  if (select count(*) from regexp_matches(d, 'end loop;', 'g')) <> 1 then raise exception 'zk_napln: čekám jednu smyčku'; end if;
  d := regexp_replace(d, 'end loop;(\s*)select jsonb_build_object',
    'end loop;\1for sid in select id from aplikace.smena where holic_id = h[6] and kreslo_id = k[2] and tyden_od = w0 + 28 and den = 5 loop\1  perform public.app_uvolni(sid, 9, 14, null);\1end loop;\1select jsonb_build_object');
  execute d;

  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'aplikace' and p.proname = 'zk_prani';
  if position($a$(2, '{"4": 2}'$a$ in d) = 0 then raise exception 'zk_prani: nenalezeno'; end if;
  execute replace(d, $a$(2, '{"4": 2}'$a$, $b$(2, '{"4": 5}'$b$);
end $$;

insert into analytika.opravneni (email, role, firma_id, holic_id, poznamka)
select h.email, 'odpovedny', 5, h.id, 'ZKUŠEBNÍ firma – provozní, který stříhá, účet pro testy (13. 12. 2026)'
  from analytika.holic h
 where h.id = 65 and h.zkusebni and h.firma_id = 5
   and not exists (select 1 from analytika.opravneni o where o.holic_id = h.id and o.role = 'odpovedny');
