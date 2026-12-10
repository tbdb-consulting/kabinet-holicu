-- Oprava z testu oddělení firem: uživatel bez holiče (majitel franšízy) dostával v app_ja i provozovny Kabinetu,
-- protože firma neexistujícího holiče se brala jako firma 1. Provozovny se berou jen z aplikace.moje_firmy().
do $$ declare d text; n text;
begin
  d := pg_get_functiondef('public.app_ja()'::regprocedure);
  n := replace(d, 'where p.firma_id = any(aplikace.moje_firmy()) or p.firma_id = aplikace.firma_holice(hid)),', 'where p.firma_id = any(aplikace.moje_firmy())),');
  if n = d then raise exception 'app_ja: místo jsem nenašel'; end if;
  execute n;
end $$;
