-- Rozhodnutí o nájmu holičů (Keksa 4. 12. 2026, schůzka s Tomem):
-- jeden řádek = co se pro holiče dohodlo k danému dni (výhradní křeslo za paušál, nebo povinné směny za cenu hodiny).
-- Nová dohoda = nový řádek s novým datem „rozhodnuto“; platná je poslední (pohled v_najem_rozhodnuti_posledni).
-- Jen struktura – data se vkládají mimo repozitář (repozitář je veřejný).

create table if not exists analytika.najem_rozhodnuti (
  id                bigint generated always as identity primary key,
  holic_id          integer not null references analytika.holic(id),
  rozhodnuto        date    not null,                       -- den schůzky / rozhodnutí
  plati_od          date    not null,                       -- od kdy nový nájem platí
  zpusob            text    not null check (zpusob in ('vyhradni','smeny')),
  kreslo_kod        text,                                   -- OP1…OP6, Z1…Z4 (u výhradního, když je známé)
  okno              jsonb,                                  -- výhradní časy [[den 0=Po…4=Pá, od, do], …]
  hodin_tyden       numeric(5,1),                           -- výhradní nebo povinně rezervované hodiny týdně
  smeny             jsonb,                                  -- povinné směny týdně, např. {"3": 2, "4": 3}
  cena_hodiny       numeric(8,2),                           -- Kč za hodinu ve směně (u směn)
  pausal            numeric(10,2),                          -- Kč měsíčně za výhradní křeslo
  castka_mesic      numeric(10,2),                          -- dohodnutá platba měsíčně (paušál, nebo hodiny × cena, nahoru na 10 Kč)
  dnes_mesic        numeric(10,2),                          -- dnešní nájem měsíčně (pro srovnání)
  prani_hodin_tyden numeric(5,1),                           -- přání z dotazníku, hodiny týdně
  prani_text        text,                                   -- přání slovy, např. „8× 3 h týdně“
  prani_vyjit       text check (prani_vyjit in ('ano','castecne','ne')),
  stav              text    not null default 'ano' check (stav in ('ano','upravit','ne')),
  poznamka          text,
  zdroj             text,
  vytvoreno         timestamptz not null default now(),
  unique (holic_id, rozhodnuto)
);

-- společné body schůzky (cíl, pravidla, cena hodiny…)
create table if not exists analytika.najem_rozhodnuti_bod (
  id         bigint generated always as identity primary key,
  rozhodnuto date    not null,
  poradi     integer not null,
  text       text    not null,
  stav       text    not null default 'ano' check (stav in ('ano','upravit','ne')),
  poznamka   text,
  vytvoreno  timestamptz not null default now(),
  unique (rozhodnuto, poradi)
);

alter table analytika.najem_rozhodnuti enable row level security;
alter table analytika.najem_rozhodnuti_bod enable row level security;

-- poslední rozhodnutí u každého holiče, se jménem a hodinami měsíčně
create or replace view analytika.v_najem_rozhodnuti_posledni with (security_invoker = true) as
select distinct on (r.holic_id)
  h.jmeno, r.*, round(r.hodin_tyden * 4.33) as hodin_mesic,
  r.castka_mesic - r.dnes_mesic as rozdil_mesic
from analytika.najem_rozhodnuti r join analytika.holic h on h.id = r.holic_id
order by r.holic_id, r.rozhodnuto desc, r.id desc;
