-- Příjmení zákazníka vidí holič v Můj den a v Moji zákazníci (Keksa 11. 12. 2026). Kalendář v telefonu dál jen křestní jméno.
do $do$ declare d text; a text; begin
  a := $a$'telefon', z.telefon, 'zkusebni', r.zkusebni,$a$;
  select pg_get_functiondef('public.app_moje_strihy(integer)'::regprocedure) into d;
  if position('''prijmeni''' in d) = 0 then
    if position(a in d) = 0 then raise exception 'app_moje_strihy: místo nenalezeno'; end if;
    execute replace(d, a, $b$'telefon', z.telefon, 'prijmeni', z.prijmeni, 'zkusebni', r.zkusebni,$b$);
  end if;
  a := $a$jsonb_build_object('jmeno', split_part(btrim(z.jmeno), ' ', 1), 'zkusebni', z.zkusebni,$a$;
  select pg_get_functiondef('public.app_moji_zakaznici(integer, integer)'::regprocedure) into d;
  if position('''prijmeni''' in d) = 0 then
    if position(a in d) = 0 then raise exception 'app_moji_zakaznici: místo nenalezeno'; end if;
    execute replace(d, a, $b$jsonb_build_object('jmeno', split_part(btrim(z.jmeno), ' ', 1), 'prijmeni', z.prijmeni, 'zkusebni', z.zkusebni,$b$);
  end if;
end $do$;
