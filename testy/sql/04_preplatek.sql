-- Před sadou holic:d (přeplatek): zkušební platba vyšší než předpis.
insert into aplikace.platba (holic_id, datum, castka, vs, zprava, zdroj, kdo)
select 47, current_date, 2000, vs, 'zkušební přeplatek', 'rucne', 'automatické testy' from analytika.holic where id = 47;
