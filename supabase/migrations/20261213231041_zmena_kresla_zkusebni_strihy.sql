-- Okno Změna křesla (public.app_kreslo_zmena): objednaný zákazník zastaví změnu stejně jako v app_uvolni a app_prevezmi –
-- zkušební střih se počítá jen u zkušebního holiče (Keksa 14. 12. 2026). Mění se jediná podmínka, zbytek funkce zůstává.
do $$
declare d text; stare text := 'exists (select 1 from aplikace.rezervace_strihu q where q.holic_id = s.holic_id and q.zruseno is null and q.zacatek';
  nove text := 'exists (select 1 from aplikace.rezervace_strihu q join analytika.holic qh on qh.id = q.holic_id where q.holic_id = s.holic_id and q.zruseno is null and (not q.zkusebni or qh.zkusebni) and q.zacatek';
begin
  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'app_kreslo_zmena';
  if d is null then raise exception 'Funkce app_kreslo_zmena nenalezena.'; end if;
  if position(nove in d) > 0 then return; end if;
  if (length(d) - length(replace(d, stare, ''))) / length(stare) <> 1 then raise exception 'Podmínka na objednané zákazníky není ve funkci právě jednou.'; end if;
  execute replace(d, stare, nove);
end $$;
