// Stránka pro zákazníka (web/termin/) – kontrolní průchod objednáním bez odeslání. Nic nezapisuje: na „Objednat“ se nekliká a odeslání je ve stránce vypnuté.
//   node zakaznik.js            místní Chrome v šířce telefonu
//   KH_TELEFON=9335 node zakaznik.js   Chrome ve skutečném telefonu (viz telefon.js; karta s aplikací musí být otevřená, po testu se do ní vrátí)
// KH_WEB = adresa aplikace (výchozí testovací web /test/), KH_VEN = složka snímků, KH_DOTAZ = dotaz stránky (výchozí ?zk=1 = zkušební režim Kabinetu).
const fs = require('fs'), path = require('path');
const { spust, cekej } = require('./cdp.js');
const WEB = process.env.KH_WEB || 'https://tbdb-consulting.github.io/kabinet-holicu/test/index.html';
const KOREN = WEB.replace(/index\.html$/, ''), TERMIN = KOREN + 'termin/', DOTAZ = process.env.KH_DOTAZ || '?zk=1';
const TEL = +process.env.KH_TELEFON || 0, VEN = path.join(process.env.KH_VEN || path.join(process.env.TEMP || '.', 'kabinet-testy'), 'zakaznik' + (TEL ? '-telefon' : ''));
(async () => {
  const P = await spust({ profil: 'C:/Projekty TBDB/_kabinet_test_profil_anonym', port: 9334, pripoj: TEL, karta: 'kabinet-holicu' });
  await P.velikost(390, 844, true); fs.mkdirSync(VEN, { recursive: true });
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
      await over("document.querySelectorAll('#druh button').length>=2", 'první otázka je druh střihu'); await velka('#druh'); await siroke(); await snimek('druh-strihu');
      await P.klik('#druh [data-druh="pansky"]');
      await over("document.querySelectorAll('#rezim button').length===2", 'po druhu střihu se ptá, podle čeho vybírat'); await snimek('podle-ceho');
      await P.klik('#rezim [data-rezim="holic"]');
      const maH = await P.js("return document.querySelectorAll('#holici button').length");
      if (!maH) pozn('není žádný holič s volným termínem – výběr holiče se nekontroloval');
      else {
        await over("[...document.querySelectorAll('#holici button')].every(b=>b.textContent.trim().length>1)", 'holiči jsou tlačítka se jménem (' + maH + ')'); await velka('#holici'); await siroke(); await snimek('holici');
        await over("S.data.holici.every(h=>!h.skryt)&&[...document.querySelectorAll('#holici button')].every(b=>S.data.holici.some(h=>String(h.id)===b.dataset.hid))", 'nabízejí se jen holiči, které vrátila databáze');
        await P.klik('#holici button');
        await over("document.querySelectorAll('#dny button').length>0", 'po výběru holiče jsou vidět dny'); await snimek('dny');
        await P.klik('#dny button');
        await over("document.querySelectorAll('#casy button').length>0", 'po výběru dne jsou vidět časy'); await velka('#casy'); await siroke(); await snimek('casy');
        await P.klik('#casy button');
        await over("document.querySelectorAll('#sluzby button').length>0", 'po výběru času jsou vidět služby');
        await P.klik('#sluzby button');
        await over("['jmeno','prijmeni','email','telefon','predv','souhlas','objednej','souhrn','gdpr'].every(i=>!!document.getElementById(i))", 'formulář má jméno, příjmení, e-mail, telefon s předvolbou, souhlas, souhrn a Objednat');
        await over("!/Kč/.test(document.querySelector('#souhrn').textContent)&&document.querySelector('#souhrn').textContent.includes(document.querySelector('#holici .vyb').textContent.trim())", 'souhrn říká holiče a neuvádí cenu');
        await over("[...document.querySelectorAll('#obsah input.p,#obsah select.p')].filter(e=>e.offsetParent).every(e=>parseFloat(getComputedStyle(e).fontSize)>=16)", 'pole mají písmo aspoň 16 px (telefon stránku nepřiblíží)');
        await siroke(); await snimek('formular');
        await over("!S.posilam&&!S.hotovo", 'nic se neodeslalo');
      }
      pripad = 'VER-TERMIN-02 termín bez výběru holiče';
      await otevri(DOTAZ); await P.klik('#druh [data-druh="pansky"]'); await P.klik('#rezim [data-rezim="termin"]');
      if (await P.js("return !!document.querySelector('#firmy')")) { await over("document.querySelectorAll('#firmy button').length>=2&&!!document.querySelector('#firmy [data-fa=\"vse\"]')", 'ptá se, kam chce zákazník přijít, a nabízí i „Je mi to jedno“'); await siroke(); await snimek('kam-prijit');
        await P.klik('#firmy button'); await P.cekejNa("!!document.querySelector('#dny')||!!document.querySelector('#zadneBez')||!!document.querySelector('#zadne')", 20000, 'termíny firmy'); }
      await over("!!document.querySelector('#dny')||!!document.querySelector('#zadneBez')||!!document.querySelector('#zadne')", 'ukáže dny, nebo řekne, že volný termín bez výběru holiče není');
      await over("!document.querySelector('#holici')", 'holiče si zákazník nevybírá'); await siroke(); await snimek('bez-holice');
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
