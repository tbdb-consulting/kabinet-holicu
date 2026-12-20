// Stránka pro zákazníka (web/termin/) – kontrolní průchod objednáním bez odeslání. Nic nezapisuje: na „Objednat“ se nekliká a odeslání je ve stránce vypnuté.
//   node zakaznik.js            místní Chrome v šířce telefonu
//   KH_TELEFON=9335 node zakaznik.js   Chrome ve skutečném telefonu (viz telefon.js; karta s aplikací musí být otevřená, po testu se do ní vrátí)
// KH_MISTNI = složka web, ze které se místo testovacího webu podstrčí místní soubory.
// KH_WEB = adresa aplikace (výchozí testovací web /test/), KH_VEN = složka snímků, KH_DOTAZ = dotaz stránky (výchozí ?zk=1 = zkušební režim Kabinetu).
const fs = require('fs'), path = require('path');
const { spust, cekej } = require('./cdp.js');
const WEB = process.env.KH_WEB || 'https://tbdb-consulting.github.io/kabinet-holicu/test/index.html';
const KOREN = WEB.replace(/index\.html$/, ''), TERMIN = KOREN + 'termin/', DOTAZ = process.env.KH_DOTAZ || '?zk=1';
const TEL = +process.env.KH_TELEFON || 0, VEN = path.join(process.env.KH_VEN || path.join(process.env.TEMP || '.', 'kabinet-testy'), 'zakaznik' + (TEL ? '-telefon' : ''));
(async () => {
  const P = await spust({ profil: 'C:/Projekty TBDB/_kabinet_test_profil_anonym', port: 9334, pripoj: TEL, karta: 'kabinet-holicu' });
  await P.velikost(390, 844, true); fs.mkdirSync(VEN, { recursive: true });
  if (process.env.KH_MISTNI && !TEL) { const M = process.env.KH_MISTNI, kp = new URL(KOREN).pathname, TYPY = { html: 'text/html; charset=utf-8', js: 'text/javascript; charset=utf-8', css: 'text/css; charset=utf-8', json: 'application/json', svg: 'image/svg+xml', png: 'image/png', woff2: 'font/woff2', webp: 'image/webp' };
    P.na('Fetch.requestPaused', async p => { try { let rel = decodeURIComponent(new URL(p.request.url).pathname.slice(kp.length)); if (!rel || rel.endsWith('/')) rel += 'index.html'; const s = path.join(M, rel);
      if (rel.includes('..') || !fs.existsSync(s)) return await P.cdp('Fetch.continueRequest', { requestId: p.requestId });
      await P.cdp('Fetch.fulfillRequest', { requestId: p.requestId, responseCode: 200, responseHeaders: [{ name: 'Content-Type', value: TYPY[rel.split('.').pop()] || 'application/octet-stream' }, { name: 'Cache-Control', value: 'no-store' }], body: fs.readFileSync(s).toString('base64') }); } catch (e) { try { await P.cdp('Fetch.continueRequest', { requestId: p.requestId }); } catch (_) {} } });
    await P.cdp('Fetch.enable', { patterns: [{ urlPattern: KOREN + '*' }] }); }
  const vysl = []; let n = 0, pripad = '';
  const over = async (podm, popis) => { let ok = false; try { ok = await P.js('return !!(' + podm + ')'); } catch (e) { popis += ' (' + e.message + ')'; } vysl.push({ pripad, popis, ok }); console.log((ok ? 'OK  ' : 'XX  ') + pripad + ' – ' + popis); };
  const pozn = t => { vysl.push({ pripad, popis: t, ok: null }); console.log('--  ' + pripad + ' – ' + t); };
  const snimek = async nazev => { await cekej(250); await P.snimek(path.join(VEN, String(++n).padStart(2, '0') + '_' + nazev + '.png'), { cela: true }); };
  const otevri = async q => { await P.jdi('about:blank'); await P.jdi(TERMIN + q + (q.includes('?') ? '&' : '?') + 'x=' + Date.now());
    await P.cekejNa("document.querySelector('#obsah')&&document.querySelector('#obsah').children.length>0&&!/Načítám/.test(document.querySelector('#obsah').textContent)", 30000, 'načtení stránky zákazníka');
    await P.js("window.objednej=async()=>{};return 1"); };   // pojistka: i kdyby se na Objednat kliklo, nic se neodešle
  const siroke = () => over("document.documentElement.scrollWidth<=window.innerWidth+2", 'nic nepřetéká do strany');
  const velka = sel => over("[...document.querySelectorAll('" + sel + " button')].every(b=>b.getBoundingClientRect().height>=40)", 'tlačítka jsou vysoká aspoň 40 px');
  try {
    pripad = 'VER-TERMIN-01 objednání u konkrétního holiče';
    await otevri(DOTAZ);
    if (await P.js("return !!document.querySelector('#pauza')")) { pozn('objednávání je pozastavené – stránka ukazuje vzkaz, kroky objednání se nekontrolovaly'); await snimek('pozastaveno'); }
    else if (await P.js("return !!document.querySelector('#vypnuto')")) { pozn('objednávání přes web není pro tuhle firmu spuštěné – kroky se nekontrolovaly'); await snimek('vypnuto'); }
    else {
      await over("!!document.querySelector('#zk')", 'stránka je ve zkušebním režimu');
      const jedna = (id, co) => over("['druh','rezim','holici','firmy','volne','sluzby'].filter(i=>document.getElementById(i)).join()==='" + id + "'", 'na obrazovce je jen ' + co);
      await over("document.querySelectorAll('#druh button').length>=2", 'první obrazovka je druh střihu'); await jedna('druh', 'výběr střihu'); await velka('#druh'); await siroke(); await snimek('druh-strihu');
      await P.klik('#druh [data-druh="pansky"]');
      await over("document.querySelectorAll('#rezim button').length===2", 'po druhu střihu se ptá, podle čeho vybírat'); await jedna('rezim', 'otázka, podle čeho vybírat'); await snimek('podle-ceho');
      await P.klik('#rezim [data-rezim="holic"]');
      const maH = await P.js("return document.querySelectorAll('#holici button').length");
      if (!maH) pozn('není žádný holič s volným termínem – výběr holiče se nekontroloval');
      else {
        await over("[...document.querySelectorAll('#holici button')].every(b=>b.textContent.trim().length>1)", 'holiči jsou tlačítka se jménem (' + maH + ')'); await jedna('holici', 'výběr holiče'); await velka('#holici'); await siroke(); await snimek('holici');
        await over("S.data.holici.every(h=>!h.skryt)&&[...document.querySelectorAll('#holici button')].every(b=>S.data.holici.some(h=>String(h.id)===b.dataset.hid))", 'nabízejí se jen holiči, které vrátila databáze');
        await P.klik('#holici button');
        await over("document.querySelectorAll('#volne .nden').length>0&&document.querySelectorAll('#volne .nden').length<=3", 'po výběru holiče jsou vidět nejvýš tři dny'); await jedna('volne', 'výběr termínu');
        await over("[...document.querySelectorAll('#volne .nden')].every(d=>{const n=d.nextElementSibling;return n&&n.matches('.ncas')&&n.dataset.cas.slice(0,10)===d.dataset.den})&&[...document.querySelectorAll('#volne .ncas')].every(b=>b.getBoundingClientRect().width>300)", 'pod každým dnem jsou jeho časy, každý na šířku obrazovky'); await velka('#volne'); await siroke(); await snimek('terminy');
        if (await P.js("return !!document.getElementById('dalsiDny')")) { const pred = await P.js("return document.querySelectorAll('#volne .nden').length"); await P.klik('#dalsiDny'); await over("document.querySelectorAll('#volne .nden').length>" + pred + "&&!document.getElementById('dalsiDny')", 'tlačítko ukáže další dny'); }
        const cas = await P.js("return document.querySelector('#volne .ncas').dataset.cas");
        await P.klik('#volne .ncas');
        await over("document.querySelectorAll('#sluzby button').length>0", 'po výběru času je nová obrazovka se službami'); await jedna('sluzby', 'služba a údaje');
        await over("document.querySelector('#vybrano').textContent.includes('" + cas.slice(11) + "')", 'nahoře je vybraný termín');
        await P.klik('#sluzby button');
        await over("['jmeno','prijmeni','email','telefon','predv','souhlas','objednej','souhrn','gdpr'].every(i=>!!document.getElementById(i))", 'formulář má jméno, příjmení, e-mail, telefon s předvolbou, souhlas, souhrn a Objednat');
        await over("!/Kč/.test(document.querySelector('#souhrn').textContent)&&document.querySelector('#souhrn').textContent.includes(S.data.holici.find(h=>h.id===O.hid).jmeno)", 'souhrn říká holiče a neuvádí cenu');
        await over("[...document.querySelectorAll('#obsah input.p,#obsah select.p')].filter(e=>e.offsetParent).every(e=>parseFloat(getComputedStyle(e).fontSize)>=16)", 'pole mají písmo aspoň 16 px (telefon stránku nepřiblíží)');
        await siroke(); await snimek('formular');
        await P.klik('[data-zpet]'); await over("!!document.getElementById('volne')&&!document.getElementById('sluzby')", 'Zpět vrátí na termíny');
        await P.klik('[data-zpet]'); await over("!!document.getElementById('holici')", 'další Zpět vrátí na výběr holiče');
        await over("!S.posilam&&!S.hotovo", 'nic se neodeslalo');
      }
      pripad = 'VER-TERMIN-02 termín bez výběru holiče';
      await otevri(DOTAZ); await P.klik('#druh [data-druh="pansky"]'); await P.klik('#rezim [data-rezim="termin"]');
      if (await P.js("return !!document.querySelector('#firmy')")) { await over("document.querySelectorAll('#firmy button').length>=2&&!!document.querySelector('#firmy [data-fa=\"vse\"]')", 'ptá se, kam chce zákazník přijít, a nabízí i „Je mi to jedno“'); await jedna('firmy', 'otázka, kam přijít'); await siroke(); await snimek('kam-prijit');
        await P.klik('#firmy button'); await P.cekejNa("!!document.querySelector('#volne')||!!document.querySelector('#zadne')", 20000, 'termíny firmy'); }
      await over("document.querySelectorAll('#volne .ncas').length>0||!!document.querySelector('#zadneBez')||!!document.querySelector('#zadne')", 'ukáže termíny po dnech, nebo řekne, že volný termín bez výběru holiče není');
      await over("!document.querySelector('#holici')", 'holiče si zákazník nevybírá'); await siroke(); await snimek('bez-holice');
      pripad = 'VER-TERMIN-04 holič vybraný na webu';
      const hz = await P.js("const h=S.data.holici.find(x=>x.pansky!==x.damsky&&!x.trainee&&x.volne.length);return h?h.id:0");
      if (!hz) pozn('není holič jen s jedním druhem střihu – přeskočení obrazovky střihu se nekontrolovalo');
      else { await otevri(DOTAZ + '&f=kabinet&h=' + hz); await over("!!document.getElementById('volne')&&!document.getElementById('druh')", 'holič s jedním druhem střihu: obrazovka střihu se přeskočí a jsou vidět termíny'); await over("!document.querySelector('[data-zpet]')&&!!document.querySelector('[data-odemkni]')", 'není kam jít zpět, jde jen Vybrat jinak'); await siroke(); await snimek('holic-z-webu'); }
    }
    pripad = 'VER-TERMIN-03 neplatný odkaz';
    await otevri('?s=neplatny-odkaz-test');
    await over("!!document.querySelector('#neplatna')||/neplat|nenašli|není platn/i.test(document.querySelector('#obsah').textContent)", 'neplatný odkaz na termín skončí srozumitelnou větou'); await over("!document.querySelector('#objednej')", 'a nenabízí objednání'); await siroke(); await snimek('neplatny-odkaz');
    if (P.chyby.length) { pripad = 'chyby ve stránce'; P.chyby.forEach(c => { vysl.push({ pripad, popis: c, ok: false }); console.log('XX  chyba JS: ' + c); }); }
  } catch (e) { vysl.push({ pripad, popis: 'Běh skončil chybou: ' + e.message, ok: false }); console.log('XX  ' + pripad + ' – ' + e.message); try { await snimek('chyba'); } catch (x) {} }
  if (TEL) { try { await P.jdi(WEB); } catch (e) {} }   // telefon vrátit do aplikace
  await P.konec();
  const ok = vysl.filter(v => v.ok === true).length, zle = vysl.filter(v => v.ok === false).length;
  fs.writeFileSync(path.join(VEN, 'vysledek-zakaznik.json'), JSON.stringify({ kdy: new Date().toISOString(), web: TERMIN + DOTAZ, telefon: !!TEL, vysl }, null, 1));
  console.log('Stránka zákazníka: ' + ok + ' kontrol prošlo, ' + zle + ' neprošlo. Výstup: ' + VEN); process.exit(zle ? 1 : 0);
})();
