// Pomůcka k jednorázovému přihlášení testovacího profilu: hlídá schránku Windows.
// Jakmile uživatel zkopíruje adresu přihlašovacího odkazu z e-mailu, otevře ji v už běžícím testovacím okně (prihlas.js).
// Odkaz se nikam nevypisuje ani neukládá.
const { execFileSync } = require('child_process');
const cekej = ms => new Promise(r => setTimeout(r, ms));
const PORT = 9333, VZOR = /^https:\/\/[a-z0-9]+\.supabase\.co\/auth\/v1\/verify\?\S+$/;
(async () => {
  const l = await (await fetch(`http://127.0.0.1:${PORT}/json/list`)).json(), p = l.find(x => x.type === 'page');
  const ws = new WebSocket(p.webSocketDebuggerUrl); await new Promise(r => ws.onopen = r);
  let id = 0; const m = new Map(); ws.onmessage = e => { const d = JSON.parse(e.data); if (m.has(d.id)) { m.get(d.id)(d); m.delete(d.id); } };
  const c = (method, params = {}) => new Promise(r => { const i = ++id; m.set(i, r); ws.send(JSON.stringify({ id: i, method, params })); });
  const js = async v => (await c('Runtime.evaluate', { expression: v, returnByValue: true })).result?.result?.value;
  const konec = Date.now() + 9 * 60 * 1000; let pouzito = '';
  while (Date.now() < konec) {
    await cekej(1500);
    if (await js("typeof JA!=='undefined'&&JA.stav==='ok'&&!!JA.role")) { const kdo = await js("JA.role+' / '+JA.jmeno"); await cekej(2000); await c('Browser.close'); console.log('PRIHLASENO: ' + kdo); return setTimeout(() => process.exit(0), 800); }
    let s = ''; try { s = execFileSync('powershell', ['-NoProfile', '-Command', 'Get-Clipboard -Raw'], { encoding: 'utf8', windowsHide: true }).trim(); } catch (e) {}
    if (VZOR.test(s) && s !== pouzito) { pouzito = s; console.log('Odkaz ze schránky otevírám v testovacím okně.'); await c('Page.navigate', { url: s }); await cekej(4000); }
  }
  console.log('NEPRIHLASENO (vypršel čas, ve schránce se odkaz neobjevil)'); process.exit(0);
})().catch(e => { console.error('CHYBA', e.message); process.exit(1); });
