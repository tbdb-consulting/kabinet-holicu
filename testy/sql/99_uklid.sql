-- Po testech: vrátit vše do původního stavu (týden do návrhu a předpisy ruší už sada sprava:d přes aplikaci).
delete from analytika.opravneni where holic_id = 47 and poznamka like 'DOČASNĚ%';                 -- dočasná role správy
update analytika.holic set aktivni = false where email = 'testovaci.kolega@test.invalid';         -- zkušební kolega se vypíná, nemaže
update analytika.holic set jazyk = 'cs' where id = 47;
delete from aplikace.platba where holic_id = 47 and zprava like 'zkušební%';                       -- jen zkušební platby
update aplikace.platebni_udaje set iban = null, prijemce = null where iban = 'CZ6508000000192000145399';   -- jen vzorový účet z testu
-- přání zkušebního holiče: jako poslední znovu uložit původní záznam (nic se nemaže)
insert into public.dotaznik_hodiny (jmeno, user_id, email, odeslano, data, holic_id)
select jmeno, user_id, email, now(), data, holic_id from public.dotaznik_hodiny where id = 2 and holic_id = 47;
-- kontrola: všude 0 / návrh
select (select count(*) from aplikace.smena) smeny, (select count(*) from aplikace.uvolneni) nabidky, (select count(*) from aplikace.smena_pohyb) pohyby,
       (select count(*) from aplikace.platba) platby, (select count(*) from aplikace.predpis) predpisy, (select string_agg(distinct stav, ',') from aplikace.tyden) stavy_tydnu;
