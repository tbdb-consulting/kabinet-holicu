// Jednorázové přihlášení zkušebního účtu do profilu, ve kterém běží testy.
// Otevře okno Chromu s aplikací; přihlásíš se odkazem z e-mailu (odkaz vlož do TOHOTO okna). Po přihlášení se okno samo zavře.
const { spust, cekej } = require('./cdp.js');
const PROFIL = process.env.KH_PROFIL || 'C:/Projekty TBDB/_kabinet_test_profil';
const WEB = process.env.KH_WEB || 'https://tbdb-consulting.github.io/kabinet-holicu/index.html';
(async () => {
  const P = await spust({ profil: PROFIL, okno: true });
  await P.jdi(WEB);
  const do_ = Date.now() + 40 * 60 * 1000; let kdo = null;
  while (Date.now() < do_ && !kdo) { await cekej(1500);
    try { kdo = await P.js("return typeof JA!=='undefined'&&JA.stav==='ok'&&JA.role?JA.role+' / '+(JA.jmeno||''):null"); } catch (e) {} }
  await cekej(1500); await P.konec();
  console.log(kdo ? 'PRIHLASENO: ' + kdo : 'NEPRIHLASENO (vypršel čas)');
})().catch(e => { console.error('CHYBA', e.message); process.exit(1); });
