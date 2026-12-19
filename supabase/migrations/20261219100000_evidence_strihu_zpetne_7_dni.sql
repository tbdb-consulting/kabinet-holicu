-- Evidence střihu zpětně (Keksa 19. 12. 2026): Můj den dostává i střihy za posledních 7 dní,
-- platbu ke střihu jde zapsat jen v den střihu a 7 dní po něm (budoucí den ne). Platba nese den zápisu.
-- Původní znění obou funkcí je v aplikace.zmena, oblast funkce_pred_zmenou.
do $$
declare d text; n text;
begin
  select pg_get_functiondef(p.oid) into d from pg_proc p where p.proname = 'app_moje_strihy' and p.pronamespace = 'public'::regnamespace;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values ('claude', 'funkce_pred_zmenou', 'app_moje_strihy', to_jsonb(d), to_jsonb('evidence zpětně 7 dní'::text));
  n := replace(d, 'r.zacatek >= dnes and r.zacatek < dnes + 42', 'r.zacatek >= dnes - 7 and r.zacatek < dnes + 42');
  if n = d then raise exception 'app_moje_strihy: místo ke změně nenalezeno'; end if;
  execute n;

  select pg_get_functiondef(p.oid) into d from pg_proc p where p.proname = 'app_prijem_zapis' and p.pronamespace = 'public'::regnamespace;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values ('claude', 'funkce_pred_zmenou', 'app_prijem_zapis', to_jsonb(d), to_jsonb('evidence zpětně 7 dní'::text));
  n := replace(d, 'declare hid int; zk boolean := false; nove bigint;', 'declare hid int; zk boolean := false; nove bigint; sd date; dnes date := (now() at time zone ''Europe/Prague'')::date;');
  n := replace(n, 'select r.zkusebni into zk from aplikace.rezervace_strihu r where r.id = p_strih_id and r.holic_id = hid;', 'select r.zkusebni, r.zacatek::date into zk, sd from aplikace.rezervace_strihu r where r.id = p_strih_id and r.holic_id = hid;');
  n := replace(n, 'if exists (select 1 from aplikace.prijem p where p.strih_id = p_strih_id and p.zruseno is null)', E'if sd > dnes then raise exception ''Platbu jde zapsat až v den střihu.''; end if;\n    if sd < dnes - 7 then raise exception ''Platbu jde zapsat nejpozději 7 dní po střihu.''; end if;\n    if exists (select 1 from aplikace.prijem p where p.strih_id = p_strih_id and p.zruseno is null)');
  if n = d or n not like '%sd > dnes%' or n not like '%into zk, sd%' then raise exception 'app_prijem_zapis: místo ke změně nenalezeno'; end if;
  execute n;
end $$;
