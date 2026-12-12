-- Dotazník „Kdy chci stříhat“ i pro holiče franšíz (Keksa 12. 12. 2026):
-- hodiny_nacist vrací zkratku provozovny z databáze (ne jen OP/ZV) a u každého křesla i název provozovny.
do $$
declare d text; n text;
begin
  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname = 'public' and p.proname = 'hodiny_nacist';
  n := replace(d, $a$v_prov := case v_h.provozovna_id when 1 then 'OP' when 2 then 'ZV' end;$a$,
                  $a$v_prov := aplikace.prov_zkratka(v_h.provozovna_id);$a$);
  n := replace(n, $a$jsonb_build_array(k.kod, k.nazev, aplikace.prov_zkratka(k.provozovna_id))$a$,
                  $a$jsonb_build_array(k.kod, k.nazev, aplikace.prov_zkratka(k.provozovna_id), (select pr.nazev from analytika.provozovna pr where pr.id = k.provozovna_id))$a$);
  if n = d or position('pr.nazev' in n) = 0 or position('prov_zkratka(v_h.provozovna_id)' in n) = 0 then
    raise exception 'hodiny_nacist: očekávaný text nenalezen';
  end if;
  execute n;
end $$;
