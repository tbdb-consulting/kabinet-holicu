-- Přání holičů z dotazníku podle firmy (Keksa 10. 12. 2026): místo „jen pro Kabinet“ vrací odpovědi holičů zvolené firmy.
-- Odpověď bez přiřazeného holiče patří Kabinetu. Kabinetu se výstup nemění.
do $$ declare d text; n text;
begin
  d := pg_get_functiondef('public.prehled_prani_holicu()'::regprocedure);
  n := replace(replace(d, ' perform aplikace.jen_kabinet();', ''), 'where lower(d.jmeno) not in (''zkouška'', ''zkouska'')', 'where lower(d.jmeno) not in (''zkouška'', ''zkouska'')
      and case when d.holic_id is null then aplikace.firma_ted() = 1 else aplikace.vidim_holice(d.holic_id) end');
  if n = d or position('vidim_holice' in n) = 0 or position('jen_kabinet' in n) > 0 then raise exception 'prehled_prani_holicu: místo nenalezeno'; end if;
  execute n;
end $$;
