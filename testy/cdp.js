// Malý ovladač Chromu přes Chrome DevTools Protocol – bez instalace čehokoli (Node 22+ má WebSocket i fetch).
// Spustí Chrome s vlastním profilem (přihlášení zkušebního účtu zůstává v profilu, ne v repozitáři).
const { spawn } = require('child_process');
const fs = require('fs');
const path = require('path');

const CHROME = process.env.KH_CHROME || 'C:/Program Files/Google/Chrome/Application/chrome.exe';
const cekej = ms => new Promise(r => setTimeout(r, ms));

// pripoj = port už běžícího Chromu (např. Chrome v telefonu přes „adb forward tcp:9335 localabstract:chrome_devtools_remote“):
// nic se nespouští, použije se karta, jejíž adresa obsahuje „karta“; velikost okna se nemění a prohlížeč se na konci nezavírá.
async function spust({ profil, port = 9333, okno = false, pripoj = 0, karta = '' }) {
  if (pripoj) port = pripoj; else fs.mkdirSync(profil, { recursive: true });
  const arg = [`--remote-debugging-port=${port}`, `--user-data-dir=${profil}`, '--no-first-run', '--no-default-browser-check',
    '--disable-features=Translate', '--window-size=1400,1000', '--lang=cs'];
  if (!okno) arg.push('--headless=new', '--hide-scrollbars');
  arg.push('about:blank');
  const proc = pripoj ? { kill() {} } : spawn(CHROME, arg, { stdio: 'ignore', detached: false });
  let info = null;
  for (let i = 0; i < 60 && !info; i++) { await cekej(250); try { info = await (await fetch(`http://127.0.0.1:${port}/json/version`)).json(); } catch (e) {} }
  if (!info) { proc.kill(); throw new Error('Chrome se nespustil (port ' + port + ').'); }
  const seznam = await (await fetch(`http://127.0.0.1:${port}/json/list`)).json();
  const strana = seznam.find(t => t.type === 'page' && (!pripoj || t.url.includes(karta)));
  if (!strana) throw new Error('V připojeném Chromu není otevřená karta s aplikací (' + karta + ').');
  const ws = new WebSocket(strana.webSocketDebuggerUrl);
  await new Promise((ok, ch) => { ws.onopen = ok; ws.onerror = () => ch(new Error('WebSocket se nepřipojil.')); });
  let id = 0; const ceka = new Map(), posl = new Map(), chyby = [];
  ws.onmessage = ev => { const m = JSON.parse(ev.data);
    if (m.id && ceka.has(m.id)) { const { ok, ch } = ceka.get(m.id); ceka.delete(m.id); m.error ? ch(new Error(m.error.message)) : ok(m.result); return; }
    if (m.method === 'Runtime.exceptionThrown') chyby.push(String(m.params.exceptionDetails.exception?.description || m.params.exceptionDetails.text).slice(0, 300));
    if (m.method && m.method !== 'Page.javascriptDialogOpening' && posl.has(m.method)) posl.get(m.method).forEach(f => f(m.params));
    if (m.method === 'Page.javascriptDialogOpening') { (posl.get('dialog') || []).forEach(f => f(m.params)); }
  };
  const cdp = (method, params = {}) => new Promise((ok, ch) => { const i = ++id; ceka.set(i, { ok, ch }); ws.send(JSON.stringify({ id: i, method, params })); });
  await cdp('Page.enable'); await cdp('Runtime.enable');
  // potvrzovací okna (confirm/alert) se potvrzují sama a jejich text se zapisuje
  const dialogy = [];
  posl.set('dialog', [async p => { dialogy.push({ typ: p.type, text: p.message }); try { await cdp('Page.handleJavaScriptDialog', { accept: true }); } catch (e) {} }]);

  const P = {
    cdp, chyby, dialogy, proc,
    na(udalost, f) { posl.set(udalost, (posl.get(udalost) || []).concat(f)); },
    async velikost(sirka, vyska, mobil) {
      if (pripoj) return;   // skutečné zařízení má svou velikost
      await cdp('Emulation.setDeviceMetricsOverride', { width: sirka, height: vyska, deviceScaleFactor: mobil ? 2 : 1, mobile: !!mobil });
      await cdp('Emulation.setTouchEmulationEnabled', { enabled: !!mobil });
    },
    async jdi(url) { await cdp('Page.navigate', { url }); await cekej(600); },
    // výraz se vyhodnotí ve stránce; může být async (await uvnitř)
    async js(vyraz) {
      const r = await cdp('Runtime.evaluate', { expression: `(async()=>{${vyraz}})()`, awaitPromise: true, returnByValue: true, userGesture: true });
      if (r.exceptionDetails) throw new Error(String(r.exceptionDetails.exception?.description || r.exceptionDetails.text).split('\n')[0]);
      return r.result.value;
    },
    async cekejNa(podminka, ms = 15000, popis = podminka) {
      const do_ = Date.now() + ms;
      while (Date.now() < do_) { try { if (await P.js(`return !!(${podminka})`)) return true; } catch (e) {} await cekej(200); }
      throw new Error('Nedočkal jsem se: ' + popis);
    },
    async klik(selektor, text) {
      const ok = await P.js(`const e=[...document.querySelectorAll(${JSON.stringify(selektor)})].find(x=>${text ? `x.innerText.trim().includes(${JSON.stringify(text)})` : 'true'}&&x.offsetParent!==null);
        if(!e)return false;e.scrollIntoView({block:'center'});e.click();return true`);
      if (!ok) throw new Error('Nenašel jsem prvek ' + selektor + (text ? ' s textem „' + text + '“' : ''));
      await cekej(250);
    },
    async vypln(selektor, hodnota) {
      const ok = await P.js(`const e=document.querySelector(${JSON.stringify(selektor)});if(!e)return false;e.scrollIntoView({block:'center'});e.focus();
        const d=Object.getOwnPropertyDescriptor(Object.getPrototypeOf(e),'value');d&&d.set?d.set.call(e,${JSON.stringify(String(hodnota))}):e.value=${JSON.stringify(String(hodnota))};
        e.dispatchEvent(new Event('input',{bubbles:true}));e.dispatchEvent(new Event('change',{bubbles:true}));return true`);
      if (!ok) throw new Error('Nenašel jsem pole ' + selektor);
      await cekej(150);
    },
    async snimek(soubor, { cela = false } = {}) {
      fs.mkdirSync(path.dirname(soubor), { recursive: true });
      const r = await cdp('Page.captureScreenshot', { format: 'png', captureBeyondViewport: cela, fromSurface: true });
      fs.writeFileSync(soubor, Buffer.from(r.data, 'base64'));
    },
    async konec() { if (pripoj) { try { ws.close(); } catch (e) {} return; } try { await cdp('Browser.close'); } catch (e) {} await cekej(400); try { proc.kill(); } catch (e) {} }
  };
  return P;
}
module.exports = { spust, cekej };
