-- Uvolněná křesla: akce přímo u nabídky (Keksa 14. 12. 2026, výběr F1). Přehled vrací číslo nabídky; správa smí nabídku zrušit (křeslo zůstane holiči).
do $do$
declare d text; n text;
begin
  d := pg_get_functiondef('public.app_pohyby_smen'::regproc);
  n := replace(d, '''tyden'', s.tyden_od, ''kod'', k.kod,', '''id'', u.id, ''tyden'', s.tyden_od, ''kod'', k.kod,');
  if n = d then raise exception 'app_pohyby_smen: místo pro úpravu nenalezeno'; end if;
  execute n;
end $do$;

create or replace function public.app_uvolneni_zrus_sprava(p_id bigint)
 returns void language plpgsql security definer set search_path to '' as $function$
declare s aplikace.smena; u aplikace.uvolneni; k analytika.kreslo; dny text[] := array['pondělí', 'úterý', 'středa', 'čtvrtek', 'pátek', 'sobota', 'neděle'];
begin
  perform analytika.over_pristup(array['admin', 'majitel', 'odpovedny']);
  select * into u from aplikace.uvolneni where id = p_id for update;
  if not found then raise exception 'Nabídka už neexistuje (někdo ji možná převzal).'; end if;
  select * into s from aplikace.smena where id = u.smena_id;
  if s.firma_id is distinct from aplikace.firma_ted() then raise exception 'Nabídka už neexistuje (někdo ji možná převzal).'; end if;
  select * into k from analytika.kreslo where id = s.kreslo_id;
  delete from aplikace.uvolneni where id = p_id;
  perform aplikace.smena_spoj(s.tyden_od, s.kreslo_id, s.den);
  insert into aplikace.smena_pohyb (druh, tyden_od, kreslo_id, den, hod_od, hod_do, od_holic_id, byl_fix, poznamka)
    values ('vraceno', s.tyden_od, s.kreslo_id, s.den, u.hod_od, u.hod_do, s.holic_id, s.druh = 'fix', 'nabídku zrušila správa');
  perform aplikace.oznam_holici(s.holic_id, 'Tvoje nabídka křesla je zrušená, křeslo zůstává tobě: ' || dny[s.den + 1] || ' ' || to_char(s.tyden_od + s.den, 'FMDD. FMMM.') || ' ' || u.hod_od || '–' || u.hod_do || ' · ' || k.kod || '.', null);
end $function$;
revoke all on function public.app_uvolneni_zrus_sprava(bigint) from public, anon;
grant execute on function public.app_uvolneni_zrus_sprava(bigint) to authenticated;
