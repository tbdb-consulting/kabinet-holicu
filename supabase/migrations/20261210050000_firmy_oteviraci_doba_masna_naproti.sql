-- Otevírací doba franšíz (Keksa 10. 12. 2026, podle volných termínů v objednávce na webu): Masna 8–20, Kabinet Naproti 7–20.
insert into aplikace.zmena (kdo, oblast, klic, pred, po)
select 'migrace', 'firmy', 'provozovna_otevreno ' || p.id, jsonb_build_object('od', p.otevreno_od, 'do', p.otevreno_do),
       jsonb_build_object('od', case p.nazev when 'Masna' then 8 else 7 end, 'do', 20)
from analytika.provozovna p where p.nazev in ('Masna', 'Kabinet Naproti');
update analytika.provozovna set otevreno_od = 8, otevreno_do = 20 where nazev = 'Masna';
update analytika.provozovna set otevreno_od = 7, otevreno_do = 20 where nazev = 'Kabinet Naproti';
