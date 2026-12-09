-- Výchozí počet dní od posledního střihu pro nabídku uvolněného termínu je 25 (Keksa 9. 12. 2026).
-- Hodnotu 0 zatím nikdo z webu nastavit nemohl (pole ještě nebylo nasazené), proto se stávající nuly přepisují na 25.
alter table aplikace.strih_volby alter column nabidka_dni set default 25;
update aplikace.strih_volby set nabidka_dni = 25 where nabidka_dni = 0;

do $$ declare d text; n text;
begin
  d := pg_get_functiondef('aplikace.strih_nabidni_dalsim(bigint)'::regprocedure);
  n := replace(d, 'where v.holic_id = r.holic_id), 0) into dni;', 'where v.holic_id = r.holic_id), 25) into dni;');
  if n = d and position('), 25) into dni;' in d) = 0 then raise exception 'strih_nabidni_dalsim: místo pro úpravu jsem nenašel'; end if;
  execute n;
  d := pg_get_functiondef('public.app_strih_volby(boolean,boolean,jsonb)'::regprocedure);
  n := replace(d, 'coalesce(v.nabidka_dni, 0)', 'coalesce(v.nabidka_dni, 25)');
  if n = d and position('coalesce(v.nabidka_dni, 25)' in d) = 0 then raise exception 'app_strih_volby: místo pro úpravu jsem nenašel'; end if;
  execute n;
end $$;
