-- Zkušební firma (Keksa 13. 12. 2026): firma jen pro testy aplikace. Příznak analytika.firma.zkusebni;
-- v seznamu všech firem (app_ja → firmy_vse, používá ho okno zprávy) ji vidí jen admin a její vlastní lidé.
-- Samotná firma, provozovna, křesla a holiči jsou data, ne schéma: testy/sql/zkusebni_firma.sql.
alter table analytika.firma add column if not exists zkusebni boolean not null default false;
update analytika.firma set zkusebni = true where nazev = 'Zkušební firma';
do $do$
declare d text; a text;
begin
  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'app_ja';
  a := $t$'firmy_vse', (select jsonb_agg(jsonb_build_object('id', f.id, 'nazev', f.nazev) order by f.id) from analytika.firma f));$t$;
  if position(a in d) = 0 then raise exception 'app_ja: nenalezeno místo'; end if;
  execute replace(d, a, $t$'firmy_vse', (select jsonb_agg(jsonb_build_object('id', f.id, 'nazev', f.nazev) order by f.id) from analytika.firma f
                    where not f.zkusebni or analytika.moje_role() = 'admin' or f.id = any(aplikace.moje_firmy())));$t$);
end $do$;
