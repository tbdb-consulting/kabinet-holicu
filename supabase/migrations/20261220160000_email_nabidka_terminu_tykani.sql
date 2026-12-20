-- Slíbená nabídka termínů po střihu (typ nabidka) také tyká (pokyn 20. 12. 2026).
-- Původní znění funkcí se ukládá do aplikace.zmena, oblast funkce_pred_zmenou.
do $m$
declare
  z text[][] := array[
    ['aplikace','strih_vychozi_text','Stačí kliknout na ten, který se vám hodí.','Stačí kliknout na ten, který se ti hodí.'],
    ['aplikace','nabidka_pozdeji_do_fronty','Nehodí se vám žádný? Jiný termín si vyberete tady: ','Nehodí se ti žádný? Jiný termín si vybereš tady: ']];
  d text; puv text; i int;
begin
  for i in 1 .. array_length(z, 1) loop
    select pg_get_functiondef(p.oid) into strict puv from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
     where ns.nspname = z[i][1] and p.proname = z[i][2];
    if position(z[i][3] in puv) = 0 then raise exception 'Text nenalezen: % / %', z[i][2], z[i][3]; end if;
    d := replace(puv, z[i][3], z[i][4]);
    insert into aplikace.zmena (kdo, oblast, klic, pred, po) values ('claude', 'funkce_pred_zmenou', z[i][2], to_jsonb(puv), to_jsonb('e-mail nabídka termínů: tykání'::text));
    execute d;
  end loop;
end $m$;
