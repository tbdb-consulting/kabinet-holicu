-- Křesla: jméno, které je u křesla napsané ve schématu provozovny (Keksa 2. 12. 2026, fotky Podklady\Kabinet … schéma.jpeg).
-- Old Place = názvy míst (u okna, u dveří…), Zverimex = jména holičů. Data se plní mimo repozitář (repo je veřejné).
alter table analytika.kreslo add column if not exists jmeno_schema text;
comment on column analytika.kreslo.jmeno_schema is 'Jméno u křesla ve schématu provozovny (místo nebo holič), přepsané z fotky';
