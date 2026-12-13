# Testovací případy se snímky

Opakovatelné testy aplikace v Chromu (Chrome DevTools Protocol, čistý Node 22+, nic se neinstaluje).
Každý krok se vyfotí; ze snímků se skládá zpráva `zprava.html` a později video.

- `pripady.json` – seznam všech 110 případů (číslo, kroky, očekávání).
- `sady/anonym.js`, `sady/holic.js`, `sady/sprava.js` – případy jako skripty; `sql/db_testy.sql` a `sql/db_testy2.sql` – databázové případy (blok se celý vrátí). `sql/db_testy3_firmy.sql` – oddělení firem (pokusný majitel a holič franšízy nesmí vidět ani měnit Kabinet; správně `"chyby": []`). Skupina `sprava:f` přepne adminovi firmu na franšízu a vrátí ji.
- `spust.js <sada>[:skupina]` – spustí sadu, snímky a `vysledek.json` uloží do složky `KH_VEN` (MIMO repozitář – na snímcích jsou skutečná data).
- `zprava.js` – složí `zprava.html`.
- `video.js` – ze snímků složí videa po procesech s titulkem u každého kroku (potřebuje ffmpeg; výstup `KH_VEN/video`).
- `prihlas.js` + `prihlas-schranka.js` – jednorázové přihlášení zkušebního účtu do testovacího profilu (`KH_PROFIL`, výchozí `C:/Projekty TBDB/_kabinet_test_profil`).

## Pořadí celého běhu na ostré databázi

Zkušební holič má `analytika.holic.id = 47`; zkušební týden je poslední týden plánu (`KH_TYDEN`, výchozí 2027-01-18).

1. `node spust.js anonym`
2. `node spust.js holic:a` (a znovu s `KH_JAZYK=en`)
3. `sql/90_role.sql` část a) → `node spust.js sprava:a` → `node spust.js sprava:v` (cena, název křesla a barva holiče – změní a vrátí) → `node spust.js sprava:b` (schválí a zveřejní zkušební týden)
4. `sql/02_kolega_a_fix.sql`, `sql/90_role.sql` část c) → `node spust.js holic:b`, pak `KH_JAZYK=en node spust.js holic:b2`
5. `sql/90_role.sql` část a) → `node spust.js sprava:c`
6. `sql/90_role.sql` část c) → `holic:c` → `sql/04_preplatek.sql` → `holic:d` → `sql/05_bez_uctu.sql` → `holic:e` (vše cs i en)
7. `sql/90_role.sql` část a) + b) → `node spust.js sprava:o`; zpět na admin → `node spust.js sprava:d` (zruší předpisy, týden vrátí do návrhu)
   Samostatně jde stav týdne projít skupinou `sprava:u` (schválit, zveřejnit, uzavřít a znovu otevřít, vrátit do návrhu).
8. role `majitel` → `KH_PRIPONA=majitel node spust.js sprava:a`; správa na telefonu: `KH_PRIPONA=mobil KH_ZARIZENI=mobil node spust.js sprava:a`
9. `sql/99_uklid.sql`, `sql/db_testy.sql`, `sql/db_testy2.sql`, `node zprava.js`, `node video.js`

Pohled holiče: `node spust.js sprava:p` (role admin nebo majitel).
Stav oznámení z banky: `node spust.js sprava:k` (nic nemění; klíč pro skript test nevytváří).

Skutečný telefon (Android, kabel, zapnuté ladění přes USB): `adb forward tcp:9335 localabstract:chrome_devtools_remote`, v Chromu telefonu otevřít aplikaci a přihlásit zkušební účet, pak `KH_TELEFON=9335 KH_PRIPONA=telefon node spust.js holic:a` (velikost okna se nemění, prohlížeč se nezavírá).

Změny před nasazením: `KH_MISTNI=<složka web>` bere soubory aplikace z disku místo ze živého webu.

Kódy případů: `KDO-OBLAST-ČÍSLO-DRUH` (`HOL` holič, `MAJ` majitel, `PRO` provozní, `ADM` admin, `VER` nepřihlášený; `read` jen čte, `write_nosave` zapíše a vrátí, `write_and_save` zapíše a změna zůstane). Původní kód je v poli `puvodni`; `KH_PRIPADY` bere nový i původní.

Nespouští se A8 (úprava rozhodnutí o nájmu nemá obrazovku; pravidla ověřují A8a–A8c v databázi), P5 a P6 (ručně).
