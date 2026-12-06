-- Role zkušebního holiče (id 47) po dobu testů správy. Spouští se po částech podle potřeby.
-- a) zapnout správu (před sadami sprava:a–d)
insert into analytika.opravneni (email, role, holic_id, poznamka)
select h.email, 'admin', h.id, 'DOČASNĚ – automatické testy' from analytika.holic h
 where h.id = 47 and not exists (select 1 from analytika.opravneni o where o.holic_id = 47);
-- b) provozní (před sadou sprava:o)
-- update analytika.opravneni set role = 'odpovedny' where holic_id = 47 and poznamka like 'DOČASNĚ%';
-- c) vypnout (před sadami holic:*)
-- delete from analytika.opravneni where holic_id = 47 and poznamka like 'DOČASNĚ%';
