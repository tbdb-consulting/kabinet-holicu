# Testovací případy se snímky

Opakovatelné testy aplikace v Chromu (Chrome DevTools Protocol, čistý Node 22+, nic se neinstaluje).
Každý krok se vyfotí; ze snímků se skládá zpráva `zprava.html` a později video.

- `pripady.json` – seznam všech 95 případů (číslo, kroky, očekávání).
- `sady/anonym.js`, `sady/holic.js`, `sady/sprava.js` – případy jako skripty; `sql/db_testy.sql` – databázové případy (blok se celý vrátí).
- `spust.js <sada>[:skupina]` – spustí sadu, snímky a `vysledek.json` uloží do složky `KH_VEN` (MIMO repozitář – na snímcích jsou skutečná data).
- `zprava.js` – složí `zprava.html`.
- `prihlas.js` + `prihlas-schranka.js` – jednorázové přihlášení zkušebního účtu do testovacího profilu (`KH_PROFIL`, výchozí `C:/Projekty TBDB/_kabinet_test_profil`).

## Pořadí celého běhu na ostré databázi

Zkušební holič má `analytika.holic.id = 47`; zkušební týden je poslední týden plánu (`KH_TYDEN`, výchozí 2027-01-18).

1. `node spust.js anonym`
2. `node spust.js holic:a` (a znovu s `KH_JAZYK=en`)
3. `sql/90_role.sql` část a) → `node spust.js sprava:a` → `node spust.js sprava:b` (schválí a zveřejní zkušební týden)
4. `sql/02_kolega_a_fix.sql`, `sql/90_role.sql` část c) → `node spust.js holic:b`, pak `KH_JAZYK=en node spust.js holic:b2`
5. `sql/90_role.sql` část a) → `node spust.js sprava:c`
6. `sql/90_role.sql` část c) → `holic:c` → `sql/04_preplatek.sql` → `holic:d` → `sql/05_bez_uctu.sql` → `holic:e` (vše cs i en)
7. `sql/90_role.sql` část a) + b) → `node spust.js sprava:o`; zpět na admin → `node spust.js sprava:d` (zruší předpisy, týden vrátí do návrhu)
8. `sql/99_uklid.sql`, `sql/db_testy.sql`, `node zprava.js`

Nespouští se A4, A5, A8 (na ostrých datech vytvářejí trvalé verze), P5 a P6 (ručně).
