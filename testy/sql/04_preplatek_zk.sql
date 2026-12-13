-- Zkušební firma, před sadou holic:d (přeplatek): platba zkušebnímu holiči 1 vyšší než jakýkoli předpis.
insert into aplikace.platba (holic_id, firma_id, datum, castka, vs, zprava, zdroj, kdo)
select h.id, h.firma_id, current_date, 500000, h.vs, 'zkušební přeplatek', 'rucne', 'automatické testy'
  from analytika.holic h where h.id = 60 and h.zkusebni and h.firma_id = 5;
