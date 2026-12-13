// Spouštěč testovacích případů se snímkem každého kroku.
//   node spust.js <sada>[:skupina]        např.  node spust.js holic:a   |   node spust.js sprava:c
// Proměnné prostředí: KH_JAZYK=cs|en (jen holič), KH_PRIPADY=HOL-KRESLA-06-write_and_save,V5 (jen vybrané; nový kód nebo původní), KH_VEN=složka výstupu,
//                     KH_PRIPONA=majitel|mobil… (vlastní složka snímků a soubor výsledků), KH_ZARIZENI=mobil|pocitac (přebije zařízení sady),
//                     KH_MISTNI=složka web na disku (soubory aplikace z disku místo ze živého webu), KH_WEB=adresa aplikace, KH_PROFIL=profil Chromu se zkušebním přihlášením.
// Výstup (snímky, vysledek.json) patří MIMO repozitář – na snímcích jsou skutečná data.
const fs = require('fs');
const path = require('path');
const { spust, cekej } = require('./cdp.js');

const WEB = process.env.KH_WEB || 'https://tbdb-consulting.github.io/kabinet-holicu/index.html';
// Účty zkušební firmy (13. 12. 2026): každý má vlastní profil Chromu <základ>_<účet>, přihlášený jednou ručně odkazem z e-mailu.
// Výchozí účet podle sady: holic → zkholic1, sprava → zkmajitel, sprava:o → zkprovozni. KH_UCET=zkholic3|zkholic6|zkframajitel|zkfrbmajitel|zkfraprovozni|zkfrbprovozni (majitelé a provozní zkušebních franšíz A a B) vybere jiný,
// KH_UCET=puvodni vrátí starý společný profil (zkušební holič Kabinetu, role se přehazují přes sql/90_role.sql).
const ZAKLAD = 'C:/Projekty TBDB/_kabinet_test_profil';
const UCTY = { zkmajitel: 9341, zkprovozni: 9342, zkholic1: 9343, zkholic3: 9344, zkholic6: 9345, zkframajitel: 9346, zkfrbmajitel: 9347, zkfraprovozni: 9348, zkfrbprovozni: 9349 };
const [sada0, skupina0] = String(process.argv[2] || '').split(':');
// skupina holic:n = holič bez křesel (zkholic3), sprava:s = provozní, který stříhá (zkholic6), sprava:fr = majitel franšízy A (prázdný přehled uvolněných křesel)
const UCET = process.env.KH_UCET || (sada0 === 'holic' ? (skupina0 === 'n' ? 'zkholic3' : 'zkholic1') : sada0 === 'sprava' ? ({ o: 'zkprovozni', ob: 'zkprovozni', s: 'zkholic6', fr: 'zkframajitel' }[skupina0] || 'zkmajitel') : 'puvodni');
if (UCET !== 'puvodni' && !UCTY[UCET]) { console.error('Neznámý účet ' + UCET + '. Známé: ' + Object.keys(UCTY).join(', ') + ', puvodni'); process.exit(2); }
const PROFIL = process.env.KH_PROFIL || (UCET === 'puvodni' ? ZAKLAD : ZAKLAD + '_' + UCET);
const PORT = UCET === 'puvodni' ? 9333 : UCTY[UCET];
const VEN = process.env.KH_VEN || path.join(process.env.TEMP || '.', 'kabinet-testy');
const JAZYK = process.env.KH_JAZYK === 'en' ? 'en' : 'cs';
const [sada, skupina] = String(process.argv[2] || '').split(':');
if (!sada) { console.error('Použití: node spust.js <sada>[:skupina]'); process.exit(2); }
const S = require('./sady/' + sada + '.js');
const jen = (process.env.KH_PRIPADY || '').split(',').map(x => x.trim()).filter(Boolean);
let ids = skupina ? S.skupiny[skupina] : S.pripady.map(p => p.id);
if (!ids) { console.error('Sada ' + sada + ' nemá skupinu ' + skupina); process.exit(2); }
if (jen.length) ids = ids.filter(i => jen.includes(i) || jen.includes((S.pripady.find(p => p.id === i) || {}).puvodni));   // KH_PRIPADY bere nový kód i původní (např. V2)
const pripady = ids.map(i => S.pripady.find(p => p.id === i) || (() => { throw new Error('Neznámý případ ' + i); })());
const cisty = s => String(s).normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/[^a-zA-Z0-9]+/g, '-').replace(/^-|-$/g, '').toLowerCase().slice(0, 50);
const PRIPONA = process.env.KH_PRIPONA || '';   // např. majitel, mobil – snímky do vlastní složky a výsledky do vysledek-<přípona>.json
const slozka = sada + (S.jazyky ? '-' + JAZYK : '') + (PRIPONA ? '-' + PRIPONA : '');

(async () => {
  // KH_TELEFON=port: Chrome ve skutečném telefonu připojeném kabelem (viz cdp.js); karta s aplikací v něm musí být otevřená
  const P = await spust({ profil: S.anonym ? PROFIL + '_anonym' : PROFIL, port: S.anonym ? 9334 : PORT, pripoj: +process.env.KH_TELEFON || 0, karta: 'kabinet-holicu' });
  // KH_MISTNI=složka web: soubory aplikace se berou z disku místo ze živého webu (zkouška změn před nasazením, přihlášení zůstává)
  if (process.env.KH_MISTNI) { const koren = new URL('.', WEB), TYPY = { html: 'text/html; charset=utf-8', js: 'text/javascript; charset=utf-8', css: 'text/css; charset=utf-8', json: 'application/json', svg: 'image/svg+xml', png: 'image/png' };
    P.na('Fetch.requestPaused', async p => { try { const u = new URL(p.request.url); let rel = decodeURIComponent(u.pathname.slice(koren.pathname.length)); if (!rel || rel.endsWith('/')) rel += 'index.html';
      const f = path.join(process.env.KH_MISTNI, rel); if (rel.includes('..') || !fs.existsSync(f)) return await P.cdp('Fetch.continueRequest', { requestId: p.requestId });
      await P.cdp('Fetch.fulfillRequest', { requestId: p.requestId, responseCode: 200, responseHeaders: [{ name: 'Content-Type', value: TYPY[rel.split('.').pop()] || 'application/octet-stream' }, { name: 'Cache-Control', value: 'no-store' }], body: fs.readFileSync(f).toString('base64') });
    } catch (e) { try { await P.cdp('Fetch.continueRequest', { requestId: p.requestId }); } catch (x) {} } });
    await P.cdp('Fetch.enable', { patterns: [{ urlPattern: koren.href + '*' }] }); console.log('Soubory aplikace beru z ' + process.env.KH_MISTNI); }
  const mobil = (process.env.KH_ZARIZENI || S.zarizeni) === 'mobil';
  await P.velikost(mobil ? 390 : 1440, mobil ? 844 : 900, mobil);
  const nacti = async (hash = '') => {
    await P.jdi('about:blank'); await P.jdi(WEB + '?t=' + Date.now() + hash);
    // jednou zkusit znovu: po nasazení nové verze se první načtení ze živého webu občas nedočká (13. 12. 2026, HOL-LOG-01)
    try { await P.cekejNa("typeof JA!=='undefined'&&JA.stav!=='nacitam'", 30000, 'načtení aplikace'); }
    catch (e) { await P.jdi('about:blank'); await P.jdi(WEB + '?t=' + Date.now() + hash); await P.cekejNa("typeof JA!=='undefined'&&JA.stav!=='nacitam'", 30000, 'načtení aplikace (2. pokus)'); }
    if (await P.js('return jazyk') !== (S.jazyky ? JAZYK : 'cs')) { await P.klik('#jazyk'); await cekej(600); }
  };
  await nacti(S.hash || '');
  const kdo = await P.js("return {stav:JA.stav,role:JA.role||null,holic_id:JA.holic_id||null,firma:JA.firma&&JA.firma.id||null}");
  console.log('Účet ' + UCET + ': ' + JSON.stringify(kdo));
  if (S.ocekavam) { const proc = S.ocekavam(kdo, skupina); if (proc) { await P.konec(); console.error('STOP: ' + proc + ' Teď je ' + JSON.stringify(kdo)); process.exit(3); } }
  const dir = path.join(VEN, slozka); fs.mkdirSync(dir, { recursive: true });
  const vysledky = [];
  for (const pripad of pripady) {
    const v = { id: pripad.id, puvodni: pripad.puvodni || null, nazev: pripad.nazev, sada, skupina: skupina || '', jazyk: S.jazyky ? JAZYK : 'cs', zarizeni: S.zarizeni, kdy: new Date().toISOString(), kroky: [], overeno: [], stav: 'prošel', chyba: null };
    let n = 0; const d0 = P.dialogy.length, c0 = P.chyby.length;
    const t = {
      P, cekej, WEB, JAZYK, nacti, L: (cs, en) => JAZYK === 'en' ? en : cs,
      // jeden krok = akce + snímek obrazovky; cela = snímek celé stránky
      async krok(popis, akce, { cela = false, pockej = 400 } = {}) {
        const dPred = P.dialogy.length;
        if (akce) await akce();
        await cekej(pockej);
        const soubor = `${pripad.id}_${String(++n).padStart(2, '0')}_${cisty(popis)}.png`;
        await P.snimek(path.join(dir, soubor), { cela });
        v.kroky.push({ popis, soubor: slozka + '/' + soubor, okna: P.dialogy.slice(dPred).map(x => x.text) });
      },
      async over(podminka, popis) { const ok = await P.js(`return !!(${podminka})`); if (!ok) throw new Error('Neplatí: ' + popis); v.overeno.push(popis); },
      poznamka(text) { v.overeno.push(text); },
      preskoc(duvod) { const e = new Error(duvod); e.preskoc = true; throw e; },
      dialogy: () => P.dialogy.slice(d0),
      async tab(k) { if (await P.js(`return !!document.querySelector('#nav [data-tab="${k}"]')`)) await P.klik(`#nav [data-tab="${k}"]`);
        else await P.js(`tab='${k}';role=jeHolicTab('${k}')?'holic':'majitel';vykresli();return 1`);   // holič s dlaždicemi nemá záložky v horní liště
        await cekej(350); },
      async ukaz(selektor) { await P.js(`const e=document.querySelector(${JSON.stringify(selektor)});if(e)e.scrollIntoView({block:'center'});return 1`); await cekej(150); },
      async nahoru() { await P.js('window.scrollTo(0,0);return 1'); await cekej(100); },
    };
    try { await pripad.kroky(t); }
    catch (e) {
      v.stav = e.preskoc ? 'přeskočen' : 'selhal'; v.chyba = e.message;
      if (!e.preskoc) try { const soubor = `${pripad.id}_${String(++n).padStart(2, '0')}_chyba.png`; await P.snimek(path.join(dir, soubor)); v.kroky.push({ popis: 'CHYBA: ' + e.message, soubor: slozka + '/' + soubor, okna: P.dialogy.slice(d0).map(x => x.text) }); } catch (x) {}
      try { await P.js("const d=document.querySelector('#dlg');if(d&&d.open)d.close();return 1"); } catch (x) {}
    }
    v.chybyStranky = P.chyby.slice(c0);
    if (v.chybyStranky.length && v.stav === 'prošel') { v.stav = 'selhal'; v.chyba = 'Chyba ve stránce: ' + v.chybyStranky[0]; }
    vysledky.push(v);
    console.log(`${v.stav === 'prošel' ? 'OK ' : v.stav === 'přeskočen' ? '-- ' : 'XX '} ${v.id} ${v.nazev}${v.chyba ? ' — ' + v.chyba : ''}`);
  }
  await P.konec();
  const soub = path.join(VEN, PRIPONA ? 'vysledek-' + PRIPONA + '.json' : 'vysledek.json');
  let vse = []; try { vse = JSON.parse(fs.readFileSync(soub, 'utf8')); } catch (e) {}
  const klic = x => x.sada + '|' + x.jazyk + '|' + x.id;
  const nove = new Set(vysledky.map(klic));
  vse = vse.filter(x => !nove.has(klic(x))).concat(vysledky);
  fs.mkdirSync(VEN, { recursive: true }); fs.writeFileSync(soub, JSON.stringify(vse, null, 1));
  console.log(`Sada ${sada}${skupina ? ':' + skupina : ''} (${JAZYK}): ${vysledky.filter(x => x.stav === 'prošel').length} z ${vysledky.length} prošlo. Výstup: ${VEN}`);
})().catch(e => { console.error('CHYBA', e.message); process.exit(1); });
