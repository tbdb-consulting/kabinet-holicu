-- Jména ze schémat patří do sloupce nazev (Keksa 2. 12. 2026), samostatný sloupec jmeno_schema se ruší.
-- Data se plní mimo repozitář (repo je veřejné).
alter table analytika.kreslo drop column if exists jmeno_schema;
comment on column analytika.kreslo.nazev is 'Název křesla, jak se mu v provozovně říká (Old Place místo, Zverimex holič) – podle schémat provozoven';
