// Testy na skutečném telefonu (Android, kabel, zapnuté ladění přes USB) – jedním příkazem: node telefon.js
// Počká na telefon, přesměruje port, otevře v Chromu telefonu testovací web, pozná přihlášený zkušební účet a pustí všechny
// kontrolní (nezapisující) skupiny, které k němu patří. Snímky a souhrn uloží do KH_VEN.
// KH_WEB = adresa aplikace (výchozí testovací web /test/), KH_CEKAT = kolik minut čekat na telefon a na přihlášení (výchozí 30),
// KH_ROLE = čekat, až bude přihlášený účet s touto rolí (holic | majitel | odpovedny),
// KH_TEL_EMAIL = e-mail zkušebního účtu pro předvyplnění přihlášení, když v telefonu nikdo přihlášený není (do repozitáře ho nepsat).
const { execFileSync, spawnSync } = require('child_process');
const fs = require('fs'), path = require('path');
const PORT = 9335, WEB = process.env.KH_WEB || 'https://tbdb-consulting.github.io/kabinet-holicu/test/index.html';
const MIN = +process.env.KH_CEKAT || 30, VEN = process.env.KH_VEN || path.join(process.env.TEMP || '.', 'kabinet-telefon');
const cekej = ms => new Promise(r => setTimeout(r, ms));
const adb = (...a) => { try { return execFileSync('adb', a, { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] }).trim(); } catch (e) { return 'CHYBA ' + String(e.stderr || e.message).trim(); } };
const zarizeni = () => adb('devices').split(/\r?\n/).slice(1).map(l => l.trim().split(/\s+/)).filter(x => x.length === 2);
const karty = async () => { try { return await (await fetch(`http://127.0.0.1:${PORT}/json/list`)).json(); } catch (e) { return null; } };
async function vKarte(ws, vyraz) {   // jeden dotaz do karty aplikace
  const s = new WebSocket(ws); await new Promise((ok, ch) => { s.onopen = ok; s.onerror = () => ch(new Error('karta se nepřipojila')); });
  const r = await new Promise(ok => { s.onmessage = ev => { const m = JSON.parse(ev.data); if (m.id === 1) ok(m.result); }; s.send(JSON.stringify({ id: 1, method: 'Runtime.evaluate', params: { expression: vyraz, returnByValue: true } })); });
  s.close(); return r && r.result ? r.result.value : null;
}
(async () => {
  console.log('Čekám na telefon (kabel, ladění přes USB povolené)…');
  let z = [], konec = Date.now() + MIN * 60000, hlaseno = '';
  while (Date.now() < konec) { z = zarizeni(); const st = z.map(x => x[1]).join(',');
    if (z.length === 1 && z[0][1] === 'device') break;
    if (st !== hlaseno) { hlaseno = st; if (st.includes('unauthorized')) console.log('Telefon je připojený, ale čeká na povolení: na telefonu potvrď „Povolit ladění přes USB“.'); if (z.length > 1) console.log('Je připojeno víc zařízení – nech jen jedno.'); }
    await cekej(3000); }
  if (!(z.length === 1 && z[0][1] === 'device')) { console.error('STOP: telefon se do ' + MIN + ' minut nepřipojil.'); process.exit(2); }
  console.log('Telefon připojen: ' + adb('shell', 'getprop', 'ro.product.model') + ', Android ' + adb('shell', 'getprop', 'ro.build.version.release'));
  adb('shell', 'input', 'keyevent', 'KEYCODE_WAKEUP'); adb('shell', 'svc', 'power', 'stayon', 'usb');
  const otevri = u => adb('shell', 'am', 'start', '-a', 'android.intent.action.VIEW', '-n', 'com.android.chrome/com.google.android.apps.chrome.Main', '-d', u);
  console.log(otevri(WEB).split(/\r?\n/)[0]);
  let k = null;
  for (let i = 0; i < 20 && !k; i++) { await cekej(1500); const f = adb('forward', 'tcp:' + PORT, 'localabstract:chrome_devtools_remote'); if (f.startsWith('CHYBA')) continue;
    const l = await karty(); k = l && l.find(t => t.type === 'page' && t.url.includes('kabinet-holicu')); }
  if (!k) { console.error('STOP: v Chromu telefonu jsem nenašel kartu s aplikací. Je telefon odemčený a Chrome otevřený?'); process.exit(2); }
  let odpojeno = false;
  // kdo je přihlášený; když nikdo, otevře se přihlášení s předvyplněným e-mailem a čeká se na kliknutí na odkaz z e-mailu
  const kdoJe = async () => { let l = await karty(); if (!l) { adb('forward', 'tcp:' + PORT, 'localabstract:chrome_devtools_remote'); l = await karty(); }   // po odpojení kabelu se přesměrování ztratí
    if (!l && !odpojeno) { odpojeno = true; console.log('Telefon teď nevidím (kabel, odemčení, Chrome otevřený?) – čekám dál.'); } if (l) odpojeno = false; const kk = l && l.find(t => t.type === 'page' && t.url.includes('kabinet-holicu')); if (!kk) return null;
    try { return JSON.parse(await vKarte(kk.webSocketDebuggerUrl, "typeof JA==='undefined'||JA.stav==='nacitam'?'null':JSON.stringify({stav:JA.stav,role:JA.role||null,holic:JA.holic_id||null,firma:JA.firma&&JA.firma.id||null,zk:!!(JA.firma&&JA.firma.zkusebni),verze:(document.querySelector('#verze')||{}).textContent||''})")); } catch (e) { return null; } };
  let kdo = null, vyzva = false, vyzva2 = false; konec = Date.now() + MIN * 60000;
  while (Date.now() < konec) { kdo = await kdoJe();
    if (kdo && kdo.stav === 'ok' && (!process.env.KH_ROLE || kdo.role === process.env.KH_ROLE)) break;
    if (kdo && kdo.stav === 'ok') { if (!vyzva) { vyzva = true; console.log('Přihlášený účet má roli ' + kdo.role + ', čekám na roli ' + process.env.KH_ROLE + ' (odhlas se a přihlas druhý účet).'); } await cekej(4000); continue; }
    if (kdo && !vyzva2) { vyzva2 = true;
      if (process.env.KH_TEL_EMAIL) otevri(WEB.replace(/index\.html$/, '') + '#domu~prihlas=' + process.env.KH_TEL_EMAIL + '~jako=zkušební účet pro testy');
      console.log('V telefonu není nikdo přihlášený. Přihlas zkušební účet (odkaz z e-mailu otevři v Chromu telefonu); čekám.'); }
    await cekej(4000); }
  if (!kdo || kdo.stav !== 'ok') { console.error('STOP: v telefonu není přihlášený žádný účet.'); process.exit(3); }
  console.log('Přihlášen: ' + JSON.stringify(kdo));
  // skupiny podle účtu – jen kontrolní; mimo zkušební firmy užší výběr (viz CLAUDE.md, Testy)
  let plan;
  if (kdo.role === 'holic') plan = [['holic', 'x']];
  else if (kdo.role === 'majitel') plan = [['sprava', 'k'], ['sprava', 'n'], ['sprava', 'p'], ['sprava', 'u']];
  else if (kdo.role === 'odpovedny') plan = [['sprava', 'o']].concat(kdo.holic ? [['sprava', 's']] : []);
  else { console.error('STOP: pro roli ' + kdo.role + ' nemám sadu pro telefon.'); process.exit(3); }
  if (process.env.KH_SKUPINY) plan = process.env.KH_SKUPINY.split(',').map(x => x.trim().split(':'));
  fs.mkdirSync(VEN, { recursive: true });
  const souhrn = [];
  for (const [sada, sk] of plan) {
    console.log('\n=== ' + sada + ':' + sk + ' ===');
    const r = spawnSync(process.execPath, [path.join(__dirname, 'spust.js'), sada + ':' + sk], { encoding: 'utf8',
      env: Object.assign({}, process.env, { KH_TELEFON: String(PORT), KH_WEB: WEB, KH_VEN: VEN, KH_PRIPONA: 'telefon-' + sada + '-' + sk, KH_MISTNI: '' }) });
    const vyst = (r.stdout || '') + (r.stderr || ''); process.stdout.write(vyst);
    souhrn.push({ skupina: sada + ':' + sk, kod: r.status, radek: (vyst.trim().split(/\r?\n/).filter(l => /^Sada |^STOP/.test(l)).pop() || '').replace(/ Výstup:.*/, ''),
      neproslo: vyst.split(/\r?\n/).filter(l => /^XX /.test(l)) });
  }
  adb('shell', 'svc', 'power', 'stayon', 'false');
  fs.writeFileSync(path.join(VEN, 'souhrn-telefon.json'), JSON.stringify({ kdy: new Date().toISOString(), web: WEB, telefon: adb('shell', 'getprop', 'ro.product.model'), ucet: { role: kdo.role, firma: kdo.firma, verze: kdo.verze }, souhrn }, null, 1));
  console.log('\nSOUHRN (' + kdo.verze.trim() + ', role ' + kdo.role + ')'); souhrn.forEach(s => { console.log(s.skupina + ': ' + (s.radek || 'kód ' + s.kod)); s.neproslo.forEach(l => console.log('   ' + l)); });
  console.log('Snímky: ' + VEN);
})();
