-- Moji zákazníci jako dlaždice (Keksa 14. 12. 2026, výběr J1): u zákazníka telefon (jen holiči samotnému) a poslední střih, ze kterého jde objednat další termín.
do $do$
declare d text; n text;
begin
  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'public' and p.proname = 'app_moji_zakaznici';
  n := replace(d, '''prijmeni'', z.prijmeni, ''zkusebni'', z.zkusebni,',
    '''prijmeni'', z.prijmeni, ''zkusebni'', z.zkusebni, ''telefon'', case when hid = analytika.muj_holic() then z.telefon end, ''ma_email'', z.email is not null, ''strih_id'', (select r.id from aplikace.rezervace_strihu r where r.zakaznik_id = z.id and r.holic_id = hid and r.zruseno is null order by r.zacatek desc limit 1),');
  if n = d then raise exception 'app_moji_zakaznici: místo pro úpravu nenalezeno'; end if;
  execute n;
end $do$;
