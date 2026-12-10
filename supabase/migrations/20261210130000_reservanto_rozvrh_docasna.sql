-- DOČASNÉ pomocné tabulky (Keksa 10. 12. 2026): snímek kalendáře Reservanta po hodinách, aby šlo zjistit, co se nabízí zákazníkům bez výběru holiče.
-- Bez údajů o zákaznících. Smazat, až nebudou potřeba.
create table if not exists analytika.reservanto_zdroj_docasna (zdroj_id int primary key, jmeno text not null, zamereni text not null);
create table if not exists analytika.reservanto_rozvrh_docasna (
  zdroj_id int not null references analytika.reservanto_zdroj_docasna, den date not null, hodina int not null check (hodina between 7 and 21),
  stav text not null check (stav in ('volno_k_objednani', 'rezervace_pansky', 'rezervace_damsky', 'rezervace_jina', 'blok', 'mimo_dobu')),
  nacteno timestamptz not null default now(), primary key (zdroj_id, den, hodina));
comment on table analytika.reservanto_rozvrh_docasna is 'DOČASNÉ. Snímek kalendáře Reservanta z 10. 12. 2026 (10. 12. 2026 – 16. 1. 2027), jen dny, kde má holič aspoň jednu rezervaci nebo hodinu k objednání. Den, který tu holič nemá, má celý zablokovaný.';
alter table analytika.reservanto_zdroj_docasna enable row level security;
alter table analytika.reservanto_rozvrh_docasna enable row level security;
