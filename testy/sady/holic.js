// Pohled holiče na šířku telefonu (česky i anglicky: KH_JAZYK=en). Přihlášený je zkušební holič.
// Skupiny podle stavu dat:  a = nic není zveřejněno;  b = týden zveřejněn, kolega nabízí směny (sql/02);
//                           c = vystavený předpis, účet a částečná platba;  d = přeplatek;  e = bez čísla účtu.
const fr = (t, vyraz) => t.P.js(`return document.querySelector('#praniRam').contentWindow.eval(${JSON.stringify(vyraz)})`);
const frKlik = async (t, sel) => { await t.P.js(`const d=document.querySelector('#praniRam').contentDocument,e=d.querySelector(${JSON.stringify(sel)});
  if(!e)throw new Error('Ve formuláři přání chybí '+${JSON.stringify(sel)});e.scrollIntoView({block:'center'});e.click();return 1`); await t.cekej(200); };
const praniOtevri = async t => { await t.tab('tydny'); await t.tab('prani');
  await t.P.cekejNa(`(()=>{try{return document.querySelector('#praniRam').contentWindow.eval("A.stav==='ok'&&!!document.querySelector('button.b')")}catch(e){return false}})()`, 30000, 'načtení formuláře přání');
  await t.cekej(900); };
const bunka = async (t, d, h, v) => { for (let i = 0; i < 4; i++) { if (await fr(t, `G()[${d}][${h}-H0]`) === v) return; await frKlik(t, `button[data-b="${d}-${h}"]`); }
  if (await fr(t, `G()[${d}][${h}-H0]`) !== v) throw new Error(`Buňku ${d}-${h} se nepodařilo nastavit na ${v}`); };
const hodiny = (t, d) => fr(t, `[...document.querySelectorAll('button[data-b^="${d}-"]')].map(b=>+b.dataset.b.split('-')[1])`);
const praniPlatne = async t => {   // doplní povinné části, aby šel formulář uložit
  for (let i = 0; i < 70; i++) { const h = await fr(t, 'S.hodin'); if (h === 15) break; await frKlik(t, `button[data-hod="${h < 15 ? 1 : -1}"]`); }
  await frKlik(t, 'button[data-dl="0-3"]'); await frKlik(t, 'button[data-dl="0-5"]'); await frKlik(t, 'button[data-akce="pondeli"]');
  await frKlik(t, 'button[data-dny="rovno"]');
  if (!(await fr(t, 'S.jedno||S.kresla.length>0'))) await frKlik(t, 'button[data-kr]');
};
const praniUloz = async t => {
  await t.krok('Uložit přání', async () => { await frKlik(t, 'button[data-akce="odeslat"]');
    await t.P.cekejNa(`document.querySelector('#praniRam').contentWindow.eval("S.hotovo===true||Object.keys(S.chyby).length>0")`, 20000, 'odpověď po uložení'); await t.nahoru(); });
  if (!(await fr(t, 'S.hotovo===true'))) throw new Error('Přání se neuložila: ' + JSON.stringify(await fr(t, 'S.chyby')));
};

const volneNacti = async t => { await t.tab('volne'); await t.P.cekejNa("!!document.querySelector('[data-akce=vsZnovu]')", 20000, 'první načtení volných křesel'); await t.P.klik('[data-akce="vsZnovu"]'); await t.P.cekejNa("VS.stav==='ok'&&VS.data", 20000, 'načtení volných směn'); await t.cekej(300); await t.P.js('window.__ti=0;return 1'); await otevriTyden(t); };
// první zveřejněný týden nemusí být „tento týden“ (ten je vidět rovnou); další týdny jsou schované pod dlaždicí
const otevriTyden = async t => { await t.P.js("const od=(VS.data.tydny[window.__ti||0]||{}).od,b=od&&document.querySelector('[data-vstyd=\"'+od+'\"]');if(b&&!b.classList.contains('akt')&&!b.classList.contains('on'))b.click();return 1"); await t.cekej(300); };
// domovská provozovna = ta, kde mám nejvíc hodin; jiná = kterákoli další provozovna firmy
const domaProv = D => { const n = {}; D.moje.forEach(s => n[s.prov] = (n[s.prov] || 0) + s.b - s.a); return Object.keys(n).sort((a, b) => n[b] - n[a])[0] || (D.volne[0] || {}).prov; };
const jinaProv = D => [...new Set(D.volne.map(x => x.prov))].find(p => p !== domaProv(D));
const tyden = t => t.P.js('return VS.data.tydny[window.__ti||0]||null');
// Příští týden je celý v budoucnu: testy, které potřebují volný úsek nebo nabídku kolegy, berou ten (tento týden ke konci už nic nenabízí; 17. 12. 2026)
const pristiTyden = async t => { await t.P.js('window.__ti=VS.data.tydny.length>1?1:0;return 1'); await otevriTyden(t); };
const kryje = (D, d, a, b) => D.moje.some(s => s.d === d && s.a < b && a < s.b);
// volný čas křesla: první úsek dané délky, který se nekryje s mými směnami
const najdiVolno = (D, { dny, prov, delka, okno = [7, 22] }) => { for (const d of dny) for (let i = 0; i < D.volne.length; i++) { const x = D.volne[i];
  if (x.d !== d || (prov && x.prov !== prov)) continue;
  for (let a = Math.max(x.a, okno[0]); a + delka <= Math.min(x.b, okno[1]); a++) if (!kryje(D, d, a, a + delka)) return { i, x, a, b: a + delka }; } return null; };
const poAkci = async (t, alertuPred) => { for (let i = 0; i < 80; i++) { await t.cekej(250);
  const al = t.dialogy().filter(d => d.typ === 'alert'); if (al.length > alertuPred) { await t.cekej(1500); return { chyba: al[al.length - 1].text }; }
  if (await t.P.js("return VS.stav==='ok'&&!!VS.zprava")) { await otevriTyden(t); return { ok: true }; } } throw new Error('Akce se nedokončila.'); };
const alertu = t => t.dialogy().filter(d => d.typ === 'alert').length;
const vezmiVolno = async (t, v, popis) => {
  const D = await tyden(t);
  await t.P.js(`const b=document.querySelector('[data-vsden2$="|${v.x.d}"]');if(b&&!b.classList.contains('akt'))b.click();return 1`); await t.cekej(300);
  await t.krok('Matice volných křesel vybraného dne', () => t.ukaz(`[data-vsb="${D.od}|${v.x.d}|${v.x.kreslo_id}|${v.a}"]`));
  for (let h = v.a; h < v.b; h++) { await t.P.klik(`[data-vsb="${D.od}|${v.x.d}|${v.x.kreslo_id}|${h}"]`); await t.cekej(150); }
  await t.krok(`Vybraný čas ${v.a}–${v.b} na křesle ${v.x.kod}`, () => t.ukaz('[data-akce="vsBeru"]'));
  const n = alertu(t); let r;
  await t.krok(popis, async () => { await t.P.klik('[data-akce="vsBeru"]'); r = await poAkci(t, n); await t.nahoru(); });
  return r;
};
const uvolni = async (t, s, { od, doo, komu } = {}) => {
  await t.krok('Dialog Uvolnit směnu', async () => { await t.ukaz(`[data-vsuvolnit$="|${s.id}"]`); await t.P.klik(`[data-vsuvolnit$="|${s.id}"]`); });
  if (od != null) { await t.P.vypln('#vsUod', od); await t.P.vypln('#vsUdo', doo); }
  if (komu === 'vsem') await t.P.klik('[data-akce="vsVsichni"]');
  if (komu === 'dva') { await t.P.klik('[data-akce="vsNikdo"]'); await t.P.js("[...document.querySelectorAll('.vsUk')].slice(0,2).forEach(c=>c.checked=true);return 1"); }
  if (od != null || komu === 'dva') await t.krok('Vyplněný dialog');
  const n = alertu(t); let r;
  await t.krok('Nabídnout', async () => { await t.P.klik('[data-akce="vsNabidni"], #volNab'); r = await poAkci(t, n); await t.ukaz(`[data-vszpet]`); });
  if (r.chyba) throw new Error('Uvolnění odmítnuto: ' + r.chyba);
};
const vratNabidku = async (t, popis = 'Vzít zpět') => { const n = alertu(t);
  await t.krok(popis, async () => { await t.ukaz('[data-vszpet]'); await t.P.klik('[data-vszpet]'); const r = await poAkci(t, n); if (r.chyba) throw new Error(r.chyba); await t.nahoru(); }); };
const mojeSmena = (D, min = 1) => D.moje.filter(s => !s.nab && !s.fix && s.b - s.a >= min).sort((p, q) => (q.b - q.a) - (p.b - p.a))[0];

const najemNacti = async t => { await t.tab('najemh'); await t.P.klik('[data-akce="nhZnovu"]'); await t.P.cekejNa("NH.stav==='ok'&&NH.data", 20000, 'načtení nájmu'); await t.cekej(900); };
const ZB = '((+NH.data.predepsano||0)-(+NH.data.zaplaceno||0))';

const pripady = [
  { id: 'HOL-PRIHLASENI-01-read', puvodni: 'P4', nazev: 'Holič po přihlášení odkazem vidí Moje týdny a v hlavičce své jméno', async kroky(t) {
    await t.tab('tydny'); await t.P.cekejNa("MOJE.stav==='ok'", 20000, 'načtení mých týdnů');
    await t.krok('Aplikace po přihlášení: Moje týdny, v hlavičce jméno');
    await t.over("JA.stav==='ok'&&role==='holic'&&tab==='tydny'", 'otevřené Moje týdny');
    await t.over("document.querySelector('#kdoJsem').textContent.includes(JA.jmeno)&&!!JA.jmeno", 'v hlavičce je jméno holiče');
  } },
  { id: 'HOL-TYDNY-05-read', puvodni: 'H5', nazev: 'Holič bez rezervovaných křesel vidí v Mých týdnech vysvětlení místo prázdné stránky', async kroky(t) {
    await t.tab('tydny'); await t.P.klik('[data-akce="mojeZnovu"]'); await t.P.cekejNa("MOJE.stav==='ok'", 20000, 'načtení');
    await t.krok('Moje týdny bez zveřejněného týdne');
    await t.over("MOJE.data.tydny.every(x=>!x.smeny.length)", 'holič nemá žádnou směnu');
    await t.over("/Zatím není zveřejněný|No week has been published|nemáš žádné rezervované křeslo|no reserved chair this week/.test(document.querySelector('#obsah').textContent)", 'srozumitelná hláška');
  } },
  { id: 'HOL-NAJEM-01-read', puvodni: 'N1', nazev: 'Holič bez předpisu vidí, že zatím žádný předpis nemá', async kroky(t) {
    await najemNacti(t); await t.krok('Nájem bez předpisu', null, { cela: true });
    await t.over("(+NH.data.predepsano||0)===0&&NH.data.predpisy.length===0", 'předepsáno 0, žádný předpis');
    await t.over("/Zatím tu nic není|Nothing here yet|Zatím tu žádný předpis|No bill yet/.test(document.querySelector('#obsah').textContent)", 'text „zatím žádný předpis“');
  } },
  { id: 'HOL-PRANI-01-read', puvodni: 'R1', nazev: 'Holič otevře přání a formulář má předvyplněný', async kroky(t) {
    await praniOtevri(t); await t.krok('Přání – začátek formuláře');
    await t.krok('Přání – celý formulář', null, { cela: true });
    await t.over(`document.querySelector('#praniRam').contentDocument.querySelectorAll('button.b').length===60`, 'mřížka pondělí až pátek 8–20 (60 polí)');
    await t.over(`document.querySelector('#praniRam').contentWindow.eval("typeof S.hodin==='number'")`, 'hodiny týdně jsou předvyplněné');
  } },
  { id: 'HOL-PRANI-02-write_and_save', puvodni: 'R2', nazev: 'Holič vyplní hodiny týdně a mřížku přání a po znovuotevření je najde uložené', async kroky(t) {
    await praniOtevri(t); await praniPlatne(t);
    await t.krok('Hodin týdně: 15', () => t.P.js(`document.querySelector('#praniRam').contentDocument.querySelector('button[data-hod]').scrollIntoView({block:'center'});return 1`));
    if (await fr(t, 'S.stridani')) await frKlik(t, 'button[data-tyden="S"]');
    const [p1, p2] = await hodiny(t, 0), u1 = (await hodiny(t, 1)).pop();
    await bunka(t, 0, p1, 1); await bunka(t, 0, p2, 2); await bunka(t, 1, u1, 3);
    await t.krok(`Mřížka: Po ${p1} určitě, Po ${p2} spíše, Út ${u1} nemůžu`, () => t.P.js(`document.querySelector('#praniRam').contentDocument.querySelector('button[data-b="0-${p2}"]').scrollIntoView({block:'center'});return 1`));
    await praniUloz(t);
    await praniOtevri(t);
    await t.krok('Po znovuotevření', () => t.P.js(`document.querySelector('#praniRam').contentDocument.querySelector('button[data-b="0-${p2}"]').scrollIntoView({block:'center'});return 1`));
    if (!(await fr(t, `S.hodin===15&&S.mriz.S[0][${p1}-H0]===1&&S.mriz.S[0][${p2}-H0]===2&&S.mriz.S[1][${u1}-H0]===3`))) throw new Error('Po znovuotevření hodnoty nesedí.');
    t.poznamka('po znovuotevření jsou hodnoty stejné');
  } },
  { id: 'HOL-PRANI-03-write_and_save', puvodni: 'R3', nazev: 'Holič vyplní sudý a lichý týden zvlášť a oba se uloží', async kroky(t) {
    await praniOtevri(t); await praniPlatne(t);
    if (!(await fr(t, 'S.stridani'))) await frKlik(t, 'input[data-akce="stridani"]');
    const s1 = (await hodiny(t, 2))[0];
    await frKlik(t, 'button[data-tyden="S"]'); await bunka(t, 2, s1, 1);
    await frKlik(t, 'button[data-tyden="L"]'); await bunka(t, 2, s1, 3);
    await t.krok(`Lichý týden: St ${s1} nemůžu`, () => t.P.js(`document.querySelector('#praniRam').contentDocument.querySelector('button[data-b="2-${s1}"]').scrollIntoView({block:'center'});return 1`));
    await praniUloz(t);
    await praniOtevri(t);
    await frKlik(t, 'button[data-tyden="L"]');
    await t.krok('Po znovuotevření – lichý týden', () => t.P.js(`document.querySelector('#praniRam').contentDocument.querySelector('button[data-b="2-${s1}"]').scrollIntoView({block:'center'});return 1`));
    if (!(await fr(t, `S.stridani===true&&S.mriz.S[2][${s1}-H0]===1&&S.mriz.L[2][${s1}-H0]===3`))) throw new Error('Sudý a lichý týden se nenačetly zvlášť.');
    t.poznamka('obě sady se uložily a načetly zvlášť');
  } },
  { id: 'HOL-PRANI-04-write_and_save', puvodni: 'R4', nazev: 'Holič nastaví délku v kuse a pořadí křesel a po znovuotevření je najde uložené', async kroky(t) {
    await praniOtevri(t); await praniPlatne(t);
    await frKlik(t, 'button[data-dl="1-4"]'); await frKlik(t, 'button[data-dl="1-8"]');
    await t.krok('Úterý: 4 až 8 hodin v kuse');
    await frKlik(t, 'button[data-dny="min"]');
    if (await fr(t, 'S.jedno')) await frKlik(t, 'button[data-akce="jedno"]');
    for (let i = 0; i < 12 && await fr(t, 'S.kresla.length>0'); i++) await frKlik(t, 'button.kr.on[data-kr]');
    const kr = await t.P.js(`return [...document.querySelector('#praniRam').contentDocument.querySelectorAll('button[data-kr]')].slice(0,2).map(b=>b.dataset.kr)`);
    await frKlik(t, `button[data-kr="${kr[1]}"]`); await frKlik(t, `button[data-kr="${kr[0]}"]`);
    await t.krok(`Pořadí křesel: ${kr[1]}, ${kr[0]}`);
    await praniUloz(t);
    await praniOtevri(t);
    await t.krok('Po znovuotevření', () => t.P.js(`document.querySelector('#praniRam').contentDocument.querySelector('button[data-dl="1-8"]').scrollIntoView({block:'center'});return 1`));
    if (!(await fr(t, `S.delka[1]&&S.delka[1][0]===4&&S.delka[1][1]===8&&S.dny==='min'&&S.kresla[0]==='${kr[1]}'&&S.kresla[1]==='${kr[0]}'`))) throw new Error('Délka v kuse nebo pořadí křesel se nenačetly.');
    t.poznamka('délka v kuse, počet dnů a pořadí křesel se uložily');
  } },
  { id: 'HOL-JAZYK-01-write_nosave', puvodni: 'X1', nazev: 'Holič přepne jazyk, volba přežije nové načtení a přepne zpět', async kroky(t) {
    await t.tab('tydny'); await t.nahoru();
    const j0 = await t.P.js('return jazyk');
    await t.krok('Výchozí jazyk');
    await t.krok('Přepnuto', async () => { await t.P.klik('#jazyk'); await t.cekej(1200); });
    await t.over(`jazyk!=='${j0}'&&document.documentElement.lang===jazyk&&JA.jazyk===jazyk`, 'texty se přepnuly a jazyk se uložil k profilu');
    await t.P.jdi('about:blank'); await t.P.jdi(t.WEB + '?t=' + Date.now()); await t.P.cekejNa("typeof JA!=='undefined'&&JA.stav==='ok'", 30000, 'načtení'); await t.cekej(500);
    await t.over(`jazyk!=='${j0}'`, 'po novém načtení se jazyk obnovil z profilu');
    await t.krok('Přepnuto zpět', async () => { await t.P.klik('#jazyk'); await t.cekej(1200); });
    await t.over(`jazyk==='${j0}'`, 'jazyk je zpět');
  } },
  { id: 'HOL-VZHLED-01-read', puvodni: 'X2', nazev: 'Holiči na šířce telefonu žádná obrazovka nepřetéká do strany', async kroky(t) {
    for (const [k, c] of [['tydny', "MOJE.stav==='ok'"], ['prani', '1'], ['volne', "VS.stav==='ok'"], ['najemh', "NH.stav==='ok'"]]) {
      if (k === 'prani') await praniOtevri(t); else { await t.tab(k); await t.P.cekejNa(c, 20000, 'načtení ' + k); await t.cekej(700); }
      await t.krok('Záložka ' + k + ' na telefonu', null, { cela: true });
      await t.over('document.documentElement.scrollWidth<=window.innerWidth+1', k + ': nic nepřetéká do strany');
      if (k === 'prani') await t.over(`(()=>{const d=document.querySelector('#praniRam').contentDocument.documentElement;return d.scrollWidth<=d.clientWidth+1})()`, 'prani: formulář nepřetéká');
    }
  } },
  { id: 'HOL-NAJEM-07-read', puvodni: 'X16', nazev: 'Holič vidí průběžný nájem měsíce bez předpisu jako předběžnou částku bez QR kódu', async kroky(t) {
    await t.nacti(''); await t.P.cekejNa("JA.stav==='ok'", 20000, 'přihlášení');
    await t.P.js("role='holic';tab='najemh';vykresli();return 1"); await t.P.cekejNa("NH.stav==='ok'", 20000, 'načtení nájmu');
    await t.over("Array.isArray(NH.data.prubezne)", 'databáze posílá průběžný nájem');
    await t.over("!!document.querySelector('#nhPrub')===(NH.data.prubezne.length>0)", 'karta je vidět, jen když je co ukázat');
    // vzorová data jen v paměti prohlížeče (do databáze se nic nezapisuje), po kontrole se načtou skutečná
    await t.P.js("NH.data=Object.assign({},NH.data,{prubezne:[{mesic:'2027-01-01',najem:5200,hodin_navic:3,navic:180,hodin_prevzatych:2,sleva:120,celkem:5260}]});vykresli();return 1");
    await t.over("/Nájem průběžně|Rent so far/.test(document.querySelector('#nhPrub h2').textContent)&&/5[\\s,]?260/.test(document.querySelector('#nhPrub').textContent)", 'karta ukazuje měsíc a předběžnou částku');
    await t.over("/křeslo navíc|extra chair/.test(document.querySelector('#nhPrub').textContent)&&/předané křeslo|chair passed on/.test(document.querySelector('#nhPrub').textContent)&&/zatím vychází|[Pp]reliminary/.test(document.querySelector('#nhPrub').textContent)", 'je vidět křeslo navíc, předané křeslo a slovo předběžně');
    await t.over("!document.querySelector('#nhPrub #nhQr')&&document.documentElement.scrollWidth<=innerWidth+1", 'u průběžného nájmu není QR platba a stránka nepřetéká');
    await t.krok('Nájem průběžně (vzorová data jen v prohlížeči)', () => t.nahoru());
    await t.P.js("NH.stav='';NH.data=null;vykresli();return 1"); await t.P.cekejNa("NH.stav==='ok'", 20000, 'znovunačtení skutečného nájmu');
  } },
  { id: 'HOL-DOTAZ-01-read', puvodni: 'X18', nazev: 'Holič otevře Dotaz k aplikaci, může diktovat a prázdný dotaz neodešle', async kroky(t) {
    await t.nacti(''); await t.P.cekejNa("JA.stav==='ok'", 20000, 'přihlášení'); await t.cekej(600);
    await t.over("!!document.querySelector('#pripKarta [data-akce=\"pripOtevri\"]')", 'na úvodní obrazovce holiče je tlačítko Dotaz k aplikaci');
    await t.P.klik('#pripKarta [data-akce="pripOtevri"]'); await t.cekej(400);
    await t.over("document.querySelector('#dlg').open&&!!document.querySelector('#pripText')&&/na jazyk|come to you/.test(document.querySelector('#pripNap').textContent)", 'otevře se okno s polem na text a s nápovědou, že není třeba přesně formulovat');
    await t.over("!!document.querySelector('#pripMic')===!!(window.SpeechRecognition||window.webkitSpeechRecognition)&&(!!document.querySelector('#pripMic')||!!document.querySelector('#pripBezMic'))", 'je tlačítko diktování, nebo vysvětlení, že ho prohlížeč neumí');
    await t.krok('Okno připomínky', () => t.nahoru());
    await t.P.klik('#dlg [data-akce="pripOdesli"]'); await t.cekej(300);
    await t.over("document.querySelector('#dlg').open&&document.querySelector('#pripStav').textContent.length>5", 'prázdnou připomínku okno neodešle a řekne proč');
    // tři stavy tlačítka Diktovat s napodobeným rozpoznáním řeči (skutečný mikrofon test nemá): čeká → nahrává → klid
    await t.P.js("window.__sr=window.SpeechRecognition;window.__wsr=window.webkitSpeechRecognition;window.SpeechRecognition=window.webkitSpeechRecognition=class{start(){setTimeout(()=>this.onaudiostart&&this.onaudiostart(),1500)}stop(){setTimeout(()=>this.onend&&this.onend(),50)}};return 1");
    await t.P.klik('#dlg [data-akce="pripZavri"]'); await t.cekej(300);
    await t.P.klik('#pripKarta [data-akce="pripOtevri"]'); await t.cekej(400);
    await t.krok('Diktování: mikrofon se připravuje', async () => { await t.P.klik('#pripMic'); }, { pockej: 300 });
    await t.over("(b=>b.classList.contains('ceka')&&!b.classList.contains('on')&&/ještě nemluv|wait/.test(b.textContent)&&getComputedStyle(b).backgroundColor==='rgb(245, 197, 66)')(document.querySelector('#pripMic'))", 'po kliknutí je tlačítko žluté a říká, ať se ještě nemluví');
    await t.krok('Diktování: nahrává', () => t.cekej(1600));
    await t.over("(b=>b.classList.contains('on')&&!b.classList.contains('ceka')&&/Mluv|Speak/.test(b.textContent)&&getComputedStyle(b).backgroundColor==='rgb(198, 40, 40)')(document.querySelector('#pripMic'))", 'jakmile prohlížeč nahrává, tlačítko zčervená a vyzve k mluvení');
    await t.P.klik('#pripMic'); await t.cekej(400);
    await t.over("(b=>!b.classList.contains('on')&&!b.classList.contains('ceka')&&/Diktovat|Dictate/.test(b.textContent))(document.querySelector('#pripMic'))", 'druhé kliknutí diktování zastaví a tlačítko se vrátí do klidu');
    await t.P.js("window.SpeechRecognition=window.__sr;window.webkitSpeechRecognition=window.__wsr;return 1");
    await t.P.js("document.querySelector('#pripText').value='zkouška, neodesílá se';return 1");
    await t.P.klik('#dlg [data-akce="pripZavri"]'); await t.cekej(300);
    await t.over("!document.querySelector('#dlg').open", 'Zrušit okno zavře bez odeslání');
    await t.P.js("tab=role==='holic'?(holicStart()==='domu'?'tydny':'volne'):'zadosti';vykresli();return 1"); await t.cekej(300);
    await t.over("!document.querySelector('#pripKarta')", 'na dalších obrazovkách tlačítko není');
    await t.over("document.documentElement.scrollWidth<=innerWidth+1", 'stránka nepřetéká do šířky');
  } },
  { id: 'HOL-LOG-01-write_and_save', puvodni: 'X20', nazev: 'Aplikace zapisuje, co holič otevřel, a holič se na Historii nedostane', async kroky(t) {
    await t.nacti(''); await t.P.cekejNa("JA.stav==='ok'", 20000, 'přihlášení'); await t.cekej(500);
    await t.over("typeof logPridej==='function'&&SB.__log===true&&(JA.log_zapis===false?LOG.q.length===0:LOG.posl===role+'/'+tab)", 'web si pamatuje naposledy zapsanou obrazovku; při vypnutém logu nic neřadí');
    await t.over("LOG.q.some(x=>x.akce==='otevreni')||LOG.q.length===0", 'otevření aplikace čeká ve frontě, nebo už je odeslané');
    await t.P.js("tab='volne';vykresli();return 1"); await t.cekej(300);
    await t.over("JA.log_zapis===false||JA.log_prohlizeni===false||LOG.q.some(x=>x.akce==='obrazovka'&&x.obrazovka==='holic/volne')", 'přechod na jinou obrazovku se zařadí do fronty');
    await t.P.js("role='majitel';tab='log';vykresli();return 1"); await t.cekej(300);
    await t.over("role==='holic'&&tab!=='log'&&!document.querySelector('#logTab,#logFiltr')", 'holič se na Historii nedostane');
    await t.over("await SB.rpc('app_log_cti').then(r=>!!r.error)", 'databáze holiči log nevydá');
    await t.over("await logOdesli().then(()=>LOG.q.length===0)", 'fronta se odešle do databáze a vyprázdní');
  } },
  { id: 'HOL-ZPRAVY-01-read', puvodni: 'X22', nazev: 'Holič vidí dlaždici Zprávy a zprávu bez adresáta nebo bez textu neodešle', async kroky(t) {
    await t.nacti(''); await t.P.cekejNa("JA.stav==='ok'&&ZP.nove", 20000, 'přihlášení a počet nových zpráv'); await t.cekej(500);
    await t.over("!!document.querySelector('#lista [data-l=\"zpravy\"]')&&!document.querySelector('#domuDl')", 've spodní liště je ikona Zprávy, dlaždice na úvodu už nejsou');
    await t.krok('Dlaždice Zprávy', () => t.nahoru());
    await t.P.klik('#lista [data-l="zpravy"]'); await t.P.cekejNa("tab==='zpravy'&&ZP.stav==='ok'&&!!document.querySelector('#zpPis')", 20000, 'načtení zpráv');
    await t.over("!document.querySelector('#zpKomu')&&!!document.querySelector('#zpSeznam')", 'nejdřív jsou vidět zprávy, formulář až po kliknutí na Napsat zprávu');
    await t.P.klik('#zpPis'); await t.P.cekejNa("!!document.querySelector('#zpNova #zpKomu')&&!document.querySelector('#zpSeznam')", 5000, 'obrazovka nové zprávy');
    await t.over("role==='holic'&&[...document.querySelectorAll('#zpKomu input')].some(o=>/^h[0-9]+$/.test(o.value))&&![...document.querySelectorAll('#zpKomu input')].some(o=>o.value==='vsichni')&&[...document.querySelectorAll('#zpKomu input')].filter(o=>/^h[0-9]+$/.test(o.value)).length>=3&&![...document.querySelectorAll('#zpKomu input')].some(o=>o.value==='h'+JA.holic_id)", 'holič může psát vedení a kolegům, ne všem najednou ani sobě');
    await t.krok('Panel Zprávy');
    await t.P.klik('[data-akce="zpOdesli"]'); await t.cekej(300);
    await t.over("!!document.querySelector('#zpChyba')&&/Vyber|Choose/.test(document.querySelector('#zpChyba').textContent)", 'bez adresáta se zpráva neodešle a panel řekne proč');
    await t.P.js("const s=[...document.querySelectorAll('#zpKomu input')].find(o=>/^h[0-9]+$/.test(o.value));s.checked=true;s.dispatchEvent(new Event('change',{bubbles:true}));return 1");
    await t.P.klik('[data-akce="zpOdesli"]'); await t.cekej(300);
    await t.over("ZP.komu.length===1&&/^h[0-9]+$/.test(ZP.komu[0])&&/napiš|Write/.test(document.querySelector('#zpChyba').textContent)&&document.querySelector('#zpKomu input:checked').value===ZP.komu[0]", 'prázdná zpráva se neodešle, vybraný adresát zůstane');
    await t.over("!!document.querySelector('#zpPisKonec')&&!!document.querySelector('#lista [data-l=\"domu\"]')", 'z psaní vede Zpět na zprávy a lišta dole');
    await t.P.klik('#zpPisKonec'); await t.cekej(200); await t.over("!!document.querySelector('#zpSeznam')&&!document.querySelector('#zpKomu')", 'Zpět na zprávy vrátí seznam');
    // e-mail o nové zprávě zapíná autor zprávy; zaškrtávátko je schované, dokud není připojené odesílání – tady se jen ukáže
    await t.over("!document.querySelector('#zpPosliEmail')", 'zaškrtávátko e-mailu o nové zprávě zatím není vidět');
    await t.P.js("ZP_EMAIL=true;ZP.pise=true;vykresli();return 1"); await t.cekej(300);
    await t.over("!!document.querySelector('#zpPosliEmail')&&!document.querySelector('#zpPosliEmail').checked", 'autor zprávy může zaškrtnout e-mail adresátovi; výchozí je nezaškrtnuto');
    await t.krok('Zprávy: e-mail adresátovi zapíná autor (jen ukázka)', () => t.ukaz('#zpNova'));
    await t.P.js("ZP_EMAIL=false;ZP.pise=false;vykresli();return 1");
  } },
  { id: 'HOL-ZAKAZNICI-01-read', puvodni: 'X38', nazev: 'Holič vidí seznam svých zákazníků se statistikami, filtrem a řazením', async kroky(t) {
    await t.nacti(''); await t.P.cekejNa("JA.stav==='ok'", 20000, 'přihlášení'); await t.cekej(400);
    await t.P.js("role='holic';tab='domu';DOMU.tyden=true;vykresli();return 1"); await t.P.cekejNa("document.querySelectorAll('.zak-s').length>0", 20000, 'statistiky u střihů');
    await t.over("document.querySelectorAll('.smena.zak').length>0&&[...document.querySelectorAll('.smena.zak')].every(e=>!!e.querySelector('.zak-s'))&&[...document.querySelectorAll('.zak-s')].every(x=>x.textContent.includes('u tebe')||x.textContent.includes('with you'))&&!document.querySelector('.zak-s .nap')", 'každá dlaždice střihu v Můj den nese statistiku zákazníka');
    await t.krok('Můj den se statistikou zákazníka', () => t.nahoru());
    await t.P.js("DOMU.tyden=false;tab='ostatni';vykresli();return 1"); await t.cekej(300);
    await t.P.klik('#ostatniDl .dl[data-tab="mojiz"]'); await t.P.cekejNa("tab==='mojiz'&&MZ.stav==='ok'&&!!document.querySelector('#mzKarta')", 20000, 'načtení zákazníků');
    await t.over("document.querySelectorAll('#mzZak .mzz').length>=5&&!!document.querySelector('#mzHledat')&&document.querySelectorAll('#mzRad .vt').length===3&&!document.querySelector('#mzZak table')&&!!document.querySelector('#mzHistNic')&&!document.querySelector('#mzKarta .nap')", 'zákazníci jsou dlaždice s hledáním a třemi způsoby řazení, u zkušebního holiče žádná historie');
    await t.over("(()=>{const i=document.querySelector('#mzHledat'),ev=()=>i.dispatchEvent(new Event('input',{bubbles:true}));i.value='zzzzqq';ev();const sk=[...document.querySelectorAll('#mzZak .mzz')].every(r=>r.hidden);i.value='';ev();const zp=[...document.querySelectorAll('#mzZak .mzz')].every(r=>!r.hidden);document.querySelector('#mzRad [data-r=casto]').click();return sk&&zp&&document.querySelector('#mzRad .vt.vyb').dataset.r==='casto'})()", 'hledání schová dlaždice a řazení se přepne');
    await t.P.js("document.querySelector('#mzZak .mzz').click();return 1"); await t.cekej(200);
    await t.over("document.querySelectorAll('#mzZak .mzz.ot .dz-det').length===1&&!!document.querySelector('#mzZak .mzz.ot [data-akce=stDalsi]')", 'kliknutí dlaždici rozbalí a nabídne Objednat termín');
    await t.over("!/@/.test(document.querySelector('#mzKarta').textContent)&&document.documentElement.scrollWidth<=window.innerWidth+1", 'na obrazovce není žádný e-mail a stránka nepřetéká do šířky');
    await t.krok('Moji zákazníci', () => t.nahoru(), { cela: true });
  } },
  { id: 'HOL-DOVOLENA-01-read', puvodni: 'X39', nazev: 'Holič v okně Volno vidí volno z dovolené se zbývajícími hodinami, nabídku kolegům a zákazníky v těch hodinách', async kroky(t) {
    await t.nacti(''); await t.P.cekejNa("JA.stav==='ok'", 20000, 'přihlášení'); await t.cekej(400);
    await t.P.js("role='holic';tab='volne';VS.stav='';vykresli();return 1"); await t.P.cekejNa("VS.stav==='ok'&&!!VS.dov", 20000, 'načtení křesel a dovolené');
    await t.over("VS.dov.smi===true&&VS.dov.dni_predem>=0&&typeof VS.dov.zbyva==='number'", 'zkušební holič má dovolenou zapnutou a zná zbývající hodiny');
    const ok = await t.P.js("const T=VS.data.tydny;for(let i=T.length-1;i>=0;i--){const s=(T[i].moje||[]).find(x=>!x.nab);if(s&&T[i].od>=isoD(new Date(Date.now()+8*864e5))){vsDialogUvolnit(i,s.id);return true}}return false");
    await t.over(JSON.stringify(ok), 'za víc než týden je rezervované křeslo, u kterého jde otevřít okno Uvolnit');
    await t.cekej(300);
    await t.P.cekejNa("!!VOL.zak||!!VOL.chyba", 15000, 'zákazníci v hodinách křesla');
    await t.over("!!document.querySelector('#dlg[open] #dokVol')&&!!document.querySelector('#volDov')&&!!document.querySelector('#volNab')&&/[0-9]+ h/.test(document.querySelector('#volDovT').textContent)&&document.querySelector('#dokVol').dataset.rok==='2027'&&!/Kč/.test(document.querySelector('#dokVol').textContent)", 'okno Volno nabízí volno z dovolené se zbývajícími hodinami roku 2027 a nabídku kolegům');
    await t.over("!VOL.chyba&&(!!document.querySelector('#volBez')||document.querySelectorAll('#volZak .volZ input:checked').length===document.querySelectorAll('#volZak .volZ').length)", 'zákazníci v těch hodinách mají každý předvybráno, co s nimi (nebo tam žádní nejsou)');
    await t.krok('Okno Volno', () => t.nahoru());
    await t.P.js("document.querySelector('#dlg').close();return 1");
  } },
  { id: 'HOL-DEN-02-read', puvodni: 'X40', nazev: 'Holič při dokončení střihu může zákazníkovi slíbit nabídku termínů e-mailem', async kroky(t) {
    await t.nacti(''); await t.P.cekejNa("JA.stav==='ok'", 20000, 'přihlášení'); await t.cekej(400);
    await t.P.js("role='holic';tab='domu';DOMU.tyden=true;vykresli();return 1"); await t.P.cekejNa("MOJE.stav==='ok'&&(MOJE.strihy||[]).length>0", 20000, 'střihy v Můj den');
    const pred = await t.P.js("const r=await SB.rpc('app_moji_zakaznici',{});return (r.data.zakaznici||[]).filter(z=>z.nabidka).length");
    const sid = await t.P.js("const x=(MOJE.strihy||[]).find(s=>s.stat&&!s.dalsi&&!s.pozdeji&&s.ma_email);if(!x)return 0;predPOtevri(x.id);return x.id");
    await t.over(JSON.stringify(sid > 0), 'je tu střih zákazníka s e-mailem a bez dalšího termínu');
    await t.P.cekejNa("document.querySelector('#dlg').open&&!!document.querySelector('#predPozdeji')", 5000, 'karta Dokončení střihu s druhou volbou');
    await t.over("!!document.querySelector('#predTermin')&&!!document.querySelector('#predPozdeji')&&!!document.querySelector('#predPlatba')&&!document.querySelector('#predPozCeka')", 'karta nabízí Objednat na příště, nabídku e-mailem i platbu');
    await t.krok('Dokončení střihu s volbou nabídky e-mailem', () => t.cekej(200));
    await t.over("[...document.querySelectorAll('#predPozdeji [data-akce=predPoz]')].map(b=>b.dataset.n).join()==='4,5,6,7'", 'pod nadpisem Nechce pevný termín jsou čtyři tlačítka: za 4, 5, 6 a 7 týdnů');
    await t.P.klik('#predPozdeji [data-n="5"]'); await t.P.cekejNa("!!PPL.poz&&!!document.querySelector('#predPozT')", 5000, 'okno nabídky e-mailem');
    await t.over("document.querySelectorAll('#predPozT [data-akce=\"predPozT\"]').length===4&&PPL.poz.tydnu===5&&document.querySelector('#predPozT .hl-tl').dataset.n==='5'&&!document.querySelector('#predPozS')&&!document.querySelector('#predPozE')", 'volby za 4, 5 a 6 týdnů, výchozí 5; zaškrtávátko souhlasu už není a e-mail se nechce, když ho zákazník má');
    await t.over("document.querySelector('#predPozKdyD').textContent===datum(pridejDny(PPL.x.d,35),true)", 'okno řekne den, kdy e-mail odejde (střih + 5 týdnů)');
    await t.P.klik('#predPozT [data-n=\"6\"]'); await t.cekej(200);
    await t.over("PPL.poz.tydnu===6&&document.querySelector('#predPozKdyD').textContent===datum(pridejDny(PPL.x.d,42),true)", 'volba 6 týdnů posune den odeslání');
    await t.P.klik('#predPozJ'); await t.cekej(200);
    await t.P.js("const i=document.querySelector('#predPozN');i.value='8';i.dispatchEvent(new Event('input',{bubbles:true}));return 1"); await t.cekej(200);
    await t.over("PPL.poz.jiny&&PPL.poz.tydnu===8&&document.querySelector('#predPozKdyD').textContent===datum(pridejDny(PPL.x.d,56),true)", 'jiný počet týdnů jde napsat');
    await t.over("document.querySelectorAll('#predPozOk span').length===2&&!!document.querySelector('#predPozSouhlas')&&!!document.querySelector('#dokPoz')&&!PPL.x.pozdeji", 'dlaždice Naplánovat mail / přejít k platbě má dva řádky a pod ní je věta o souhlasu (test na ni neklikne – uložila by nabídku)');
    await t.over("document.documentElement.scrollWidth<=window.innerWidth+1&&document.querySelector('#dlg').getBoundingClientRect().right<=window.innerWidth+1", 'okno nepřetéká do šířky');
    await t.krok('Nabídka termínů e-mailem', () => t.cekej(200));
    await t.P.klik('[data-akce=\"predPZpet\"]'); await t.P.cekejNa("!PPL.poz&&!!document.querySelector('#predPozdeji')", 5000, 'zpět na kartu');
    await t.P.js("document.querySelector('#dlg').close();return 1");
    const po = await t.P.js("const r=await SB.rpc('app_moji_zakaznici',{});return (r.data.zakaznici||[]).filter(z=>z.nabidka).length");
    await t.over(JSON.stringify(po === pred), 'test nic nezapsal: čekajících nabídek je stejně jako před ním');
    await t.over("await SB.rpc('app_nabidky_pozdeji',{}).then(r=>!!r.error)", 'odeslání nabídek holiči databáze nedovolí');
  } },
  { id: 'HOL-KALENDAR-01-read', puvodni: 'X24', nazev: 'Holič vidí tajný odkaz na kalendář a v kalendáři jsou jen křestní jména zákazníků', async kroky(t) {
    await t.nacti(''); await t.P.cekejNa("JA.stav==='ok'", 20000, 'přihlášení'); await t.cekej(400);
    await t.P.js("role='holic';tab='ostatni';vykresli();return 1"); await t.cekej(300);
    await t.P.klik('#ostatniDl .dl[data-tab="mojenast"]'); await t.cekej(300); await t.P.klik('#mnDl [data-k="kal"]'); await t.P.cekejNa("tab==='mojenast'&&KAL.stav==='ok'&&!!document.querySelector('#kalUrl')", 20000, 'načtení odkazu');
    await t.over("(u=>u.startsWith(SB_URL+'/functions/v1/kalendar?t=')&&u.split('?t=')[1].length===64)(document.querySelector('#kalUrl').value)", 'obrazovka ukáže tajný odkaz na kalendář');
    await t.over("document.querySelector('#kalGoogle').href.startsWith('https://calendar.google.com/calendar/r?cid=webcal')&&document.querySelector('#kalJiny').href.startsWith('webcal://')", 'jsou tu tlačítka pro Google kalendář a pro jiný kalendář');
    await t.krok('Kalendář v telefonu', () => t.nahoru(), { cela: true });
    const k = await t.P.js("const r=await fetch(document.querySelector('#kalUrl').value),x=await r.text(),ra=x.split(String.fromCharCode(10)).map(y=>y.trim()),su=ra.filter(y=>y.startsWith('SUMMARY:')&&!y.startsWith('SUMMARY:Křeslo'));return {stav:r.status,typ:r.headers.get('content-type')||'',zacatek:x.slice(0,15),udalosti:ra.filter(y=>y==='BEGIN:VEVENT').length,jmena:su.length,viceslov:su.filter(y=>y.includes(' ')).length,zavinac:ra.some(y=>y.includes('@')&&!y.includes('@kabinet-holicu'))}");
    await t.over(JSON.stringify(k.stav === 200 && k.typ.includes('text/calendar') && k.zacatek === 'BEGIN:VCALENDAR' && k.udalosti >= 20 && k.jmena >= 20), 'adresa vrací kalendář se zkušebními zákazníky Testovacího holiče');
    await t.over(JSON.stringify(k.viceslov === 0 && !k.zavinac), 'u zákazníka je jen křestní jméno, žádný e-mail');
    await t.P.klik('[data-akce="kalKopie"]'); await t.cekej(300);
    await t.over("document.querySelector('#kalHl').textContent.length>5", 'tlačítko Zkopírovat odkaz řekne, jak to dopadlo');
    const z = await t.P.js("try{const r=await fetch(KAL_URL+'c'.repeat(64));return r.status}catch(e){return 0}");
    await t.over(JSON.stringify(z !== 200), 'neplatný odkaz kalendář nevrátí');
  } },
  { id: 'HOL-PRIJMY-01-read', puvodni: 'X27', nazev: 'Holič otevře platbu od zákazníka, složí částku tlačítky a zvolí QR kód nebo hotovost', async kroky(t) {
    const IBAN = 'CZ6508000000192000145399';   // veřejně známý vzorový IBAN, jen do stavu v prohlížeči, neukládá se
    await t.nacti(''); await t.P.cekejNa("JA.stav==='ok'", 20000, 'přihlášení'); await t.cekej(400);
    await t.P.js("DOMU.den=0;DOMU.tyden=false;role='holic';tab='domu';vykresli();return 1");
    await t.P.cekejNa("MOJE.stav==='ok'&&!!document.querySelector('#lista [data-l=\"love\"]')", 20000, 'ikona Love ve spodní liště');
    await t.P.klik('#lista [data-l="love"]'); await t.cekej(300); await t.over("(tab==='prijmy'||tab==='najemh')&&!!document.querySelector('#loveSw [data-tab=\"prijmy\"]')&&!!document.querySelector('#loveSw [data-tab=\"najemh\"]')", 'Love se otevře rovnou s obsahem a přepínačem Příjmy z práce | Nájem');
    await t.P.klik('#loveSw [data-tab="prijmy"]'); await t.P.cekejNa("tab==='prijmy'&&PJ.stav==='ok'&&!!document.querySelector('#pjDnes')", 20000, 'načtení příjmů');
    const pred = await t.P.js("return {plateb:PJ.data.platby.length,zak:PJ.data.zakaznici.length,nezapl:PJ.data.zakaznici.filter(x=>!x.platba).length,ucet:PJ.data.volby.ma_ucet,castky:PJ.data.volby.castky}");
    await t.over("!PJ.data.nahled&&document.querySelectorAll('#pjZak .smena.zak').length>=PJ.data.zakaznici.length", 'jsou vidět dnešní zákazníci');
    await t.over("document.querySelectorAll('#pjZak [data-akce=\"predPz\"]').length===" + pred.nezapl + "&&!document.querySelector('#pjZak [data-akce=\"pjPlat\"]')", 'u každého nezaplaceného zákazníka je tlačítko Evidovat, které vede přes Evidenci');
    await t.over("/Kč|CZK/.test(document.querySelector('#pjSoucet').textContent)", 'nahoře je dnešní součet');
    await t.krok('Příjmy z práce: dnešní zákazníci', () => t.nahoru(), { cela: true });
    await t.P.klik('#pjDnes [data-akce="pjPlat"]'); await t.cekej(300);
    await t.over("!!document.querySelector('#pjPlatba')&&PJ.zpusob==='qr'&&PJ.castka===0", 'otevře se platba, výchozí je QR a částka je prázdná');
    await t.over("document.querySelector('[data-akce=\"pjZapis\"]').disabled&&!document.querySelector('#pjTermin')", 'bez částky nejde zapsat; vypnutá atrapa Další termín v platbě už není');
    await t.over("document.querySelectorAll('#pjPredvolby button').length===" + pred.castky.length, 'tlačítka s částkami podle nastavení holiče');
    await t.P.klik('#pjPredvolby button'); await t.cekej(200); await t.P.klik('#pjKroky [data-k="50"]'); await t.cekej(200); await t.P.klik('#pjKroky [data-k="-10"]'); await t.cekej(200);
    await t.over("PJ.castka===" + (pred.castky[0] + 40) + "&&document.querySelector('#pjCastka').textContent.replace(/[^0-9]/g,'')==='" + (pred.castky[0] + 40) + "'", 'částka jde nastavit tlačítkem a upravit o 50 a 10');
    if (!pred.ucet) await t.over("!!document.querySelector('#pjBezUctu')&&document.querySelector('[data-akce=\"pjZapis\"]').disabled", 'bez nastaveného účtu QR platba zapsat nejde a aplikace řekne proč');
    await t.P.js("PJ.data.volby.iban='" + IBAN + "';vykresli();return 1");
    await t.P.cekejNa("!!document.querySelector('#pjQr svg')", 20000, 'vykreslení QR kódu');
    await t.over("(s=>s.startsWith('SPD*1.0*ACC:" + IBAN + "*AM:" + (pred.castky[0] + 40) + ".00*CC:CZK'))(document.querySelector('#pjQr').dataset.spd)", 'QR kód nese účet holiče a zvolenou částku');
    await t.krok('Platba QR kódem', () => t.ukaz('#pjPlatba'));
    await t.P.klik('#pjZpusob [data-z="hotove"]'); await t.cekej(200);
    await t.over("PJ.zpusob==='hotove'&&!document.querySelector('#pjQr')&&!document.querySelector('[data-akce=\"pjZapis\"]').disabled", 'po přepnutí na hotovost QR zmizí a platbu jde zapsat');
    await t.krok('Platba v hotovosti', () => t.ukaz('#pjPlatba'));
    await t.P.klik('[data-akce="pjZavri"]'); await t.cekej(200); await t.over("!document.querySelector('#pjPlatba')", 'Zpět platbu zavře bez zápisu');
    await t.P.js("document.querySelector('#pjNast').open=true;document.querySelector('#pjIban').value='CZ123';return 1"); await t.P.klik('[data-akce="pjVolby"]'); await t.cekej(300);
    await t.over("document.querySelector('#pjNastCh').textContent.length>5", 'chybný IBAN aplikace odmítne ještě před uložením');
    await t.krok('Nastavení plateb', () => t.ukaz('#pjNast'));
    const po = await t.P.js("const r=await SB.rpc('app_prijmy',{p_holic_id:null});return {plateb:r.data.platby.length,ucet:r.data.volby.ma_ucet,castky:r.data.volby.castky.join()}");
    await t.over(JSON.stringify(po.plateb === pred.plateb && po.ucet === pred.ucet && po.castky === pred.castky.join()), 'test nic nezapsal: platby i nastavení jsou stejné jako před ním');
    if (pred.nezapl) {
      await t.P.js("PJ.stav='';PJ.data=null;DOMU.den=0;DOMU.tyden=false;tab='domu';vykresli();return 1"); await t.P.cekejNa("!!document.querySelector('#domuDen [data-akce=\"predP\"]')", 20000, 'tlačítko Platba u dnešního zákazníka v Můj den');
      const nez = await t.P.js("const r=await SB.rpc('app_prijmy',{p_holic_id:null});const z=(r.data.zakaznici||[]).find(x=>!x.platba);return z?z.id:0");   // dnešní střih, který ještě není zaplacený
      await t.P.js("DOMU.vyber=false;DOMU.otev='" + nez + "';vykresli();return 1"); await t.cekej(200); await t.over("!!document.querySelector('#domuDen .dz.ot [data-akce=\"predP\"]')", 'rozbalená dlaždice dnešního zákazníka má tlačítko Dokončit');
      await t.P.klik('#domuDen [data-akce="predP"][data-id="' + nez + '"]'); await t.P.cekejNa("document.querySelector('#dlg').open&&!!document.querySelector('#predPlatba')", 5000, 'okno Než přejdeš k platbě');
      await t.over("!!document.querySelector('#predKdo')&&(!!document.querySelector('#predKontakt')||!!document.querySelector('#predKontaktOk'))&&(!!document.querySelector('#predTermin')||!!document.querySelector('#predTerminOk'))&&(!document.querySelector('#predKontakt')||(document.querySelector('#predChybi').textContent.length>5&&(!!document.querySelector('#predEmail')||!!document.querySelector('#predTel')))&&(!document.querySelector('#predTel')||(document.querySelector('#predPredv').value==='+420'&&document.querySelector('#predPredv').options[1].value==='+421'&&document.querySelector('#predPredv optgroup').children.length>5&&telCele('+421','0903 123 456')==='+421903123456'&&telCele('+49','0151 234')==='+49151234'&&telCele('+420','+48 600')==='+48600')))", 'okno ukáže kontakt (co chybí, s polem na doplnění), další termín a pokračování k platbě');
      await t.krok('Dokončení střihu', () => t.cekej(200));
      await t.P.klik('#predTermin'); await t.P.cekejNa("!!document.querySelector('#predKal')&&!!PPL.kal&&!!PPL.kal.data", 20000, 'kalendář holiče');
      await t.over("PPL.kal.data.od===PPL.kal.data.cil_tyden&&document.querySelector('#predKalZa').textContent.includes('5')&&!!document.querySelector('#predKalZpet')&&!!document.querySelector('#predKalDal')", 'kalendář se otevře na týdnu 5 týdnů po střihu a má šipky o týden zpět a dál');
      await t.krok('Kalendář za 5 týdnů', () => t.cekej(200));
      const od5 = await t.P.js("return PPL.kal.data.od");
      await t.P.klik('#predKalZpet'); await t.P.cekejNa("!!PPL.kal.data&&PPL.kal.data.od<" + JSON.stringify(od5), 20000, 'o týden zpět');
      await t.over("Math.round((new Date(" + JSON.stringify(od5) + ")-new Date(PPL.kal.data.od))/864e5)===7", 'šipka zpět posune o jeden týden');
      await t.P.js("predPKal(PPL.kal.data.posledni);return 1"); await t.P.cekejNa("!!PPL.kal.data&&PPL.kal.data.zverejneno&&!!document.querySelector('#predKalDny')", 20000, 'poslední zveřejněný týden');
      await t.over("document.querySelectorAll('#predKalDny .pk-den').length===7&&document.querySelectorAll('#predKalDny .pk-h').length>0&&!document.querySelector('#predKalOk')", 'zveřejněný týden ukáže sedm dní a volné hodiny, bez výběru není co rezervovat');
      await t.P.klik('#predKalDny .pk-h'); await t.cekej(300);
      await t.over("!!document.querySelector('#predKalVyber')&&!!document.querySelector('#predKalOk')&&document.querySelectorAll('.pk-h.hl-tl').length===1", 'po výběru hodiny se nabídne Zarezervovat a k platbě (test neklikne)');
      await t.krok('Kalendář týdne s vybranou hodinou', () => t.cekej(200));
      await t.P.klik('[data-akce="predPZpet"]'); await t.P.cekejNa("!!document.querySelector('#predPlatba')", 5000, 'zpět na kartu');
      await t.P.klik('#predPlatba'); await t.P.cekejNa("tab==='prijmy'&&PJ.stav==='ok'&&!document.querySelector('#dlg').open", 20000, 'přechod na příjmy');
      await t.over("!!document.querySelector('#pjPlatba')&&!!PJ.plat&&!!PJ.plat.strih", 'z Můj den se jde rovnou na platbu zákazníka');
      await t.over("+PJ.plat.strih===" + nez + "&&!!document.querySelector('#pjZamer')&&!document.querySelector('#pjZak')&&!document.querySelector('#pjDny')", 'platba je jen pro dokončovaný střih, bez seznamu dne');
      await t.P.klik('[data-akce="pjZavri"]'); await t.cekej(300);
      await t.over("tab==='domu'&&!PJ.plat", 'Zpět z platby vrací na Můj den');
    }
  } },
  { id: 'HOL-DEN-03-read', puvodni: 'X33', nazev: 'Holič při rušení střihu na poslední chvíli může termín nabídnout dalším zákazníkům', async kroky(t) {
    const s = await t.P.js("const r=await SB.rpc('app_moje_strihy',{p_holic_id:null});const d=r.data||[];return {n:d.length,p:d.find(x=>x.posledni&&x.ma_email)||null,d:d.find(x=>!x.posledni&&x.pujde_zrusit)||null}");
    if (!s.p) t.preskoc('Testovací holič teď nemá žádný střih na poslední chvíli.');
    await t.P.js("role='holic';tab='domu';DOMU.den=0;DOMU.tyden=true;MOJE.stav='';vykresli();return 1");
    await t.P.cekejNa("(MOJE.strihy||[]).some(x=>+x.id===" + s.p.id + ")", 20000, 'načtení střihů');
    await t.P.js("stZrusOtevri(" + s.p.id + ");return 1"); await t.cekej(500);
    await t.over("!!document.querySelector('#stDalsi')&&!document.querySelector('#stDalsi').checked", 'u střihu na poslední chvíli jde nabídnout termín dalším zákazníkům; předem zaškrtnuté to není');
    await t.P.klik('#stDalsi'); await t.cekej(200);
    await t.over("ST.z.dalsim===true", 'zaškrtnutí se zapamatuje');
    await t.krok('Zrušení střihu: nabídka dalším zákazníkům', () => t.ukaz('#stDalsiP'));
    await t.P.klik('#dlgObsah [data-akce="zavri"]'); await t.cekej(300);
    if (s.d) { await t.P.js("stZrusOtevri(" + s.d.id + ");return 1"); await t.cekej(500);
      await t.over("!!document.querySelector('#stZrusCo')&&!document.querySelector('#stDalsi')", 'u střihu, který není na poslední chvíli, se nabídka dalším zákazníkům neukazuje');
      await t.P.klik('#dlgObsah [data-akce="zavri"]'); await t.cekej(300); }
    await t.P.js("DOMU.tyden=false;return 1");
    const po = await t.P.js("const r=await SB.rpc('app_moje_strihy',{p_holic_id:null});return r.data.length");
    await t.over(JSON.stringify(po === s.n), 'test žádný střih nezrušil');
  } },
  { id: 'HOL-OZNAMENI-01-read', puvodni: 'X42', nazev: 'Holič otevře Oznámení do telefonu a vidí zapnutí na zařízení, volbu druhů a noční klid', async kroky(t) {
    const d = await t.P.js("const r=await SB.rpc('app_oznameni');return r.data||null");
    if (!d || !d.povoleno) t.preskoc('Oznámení do telefonu nejsou tomuto účtu zapnutá (zatím jen zkušební holiči a admin).');
    await t.P.js("role='holic';tab='ostatni';OZ.stav='';ozNacti();vykresli();return 1");
    await t.P.cekejNa("OZ.stav==='ok'&&!!document.querySelector('#ostatniDl .dl[data-tab=\"mojenast\"]')", 20000, 'dlaždice Moje nastavení');
    await t.P.klik('#ostatniDl .dl[data-tab="mojenast"]'); await t.cekej(300); await t.P.klik('#mnDl [data-k="ozn"]'); await t.cekej(300);
    await t.over("tab==='mojenast'&&!!document.querySelector('#ozKarta')&&!!document.querySelector('#ozVolby')", 'obrazovka má kartu zařízení a kartu voleb');
    await t.over("!!document.querySelector('#ozZapni')||!!document.querySelector('#ozTady')||!!document.querySelector('#ozNeumi')||!!document.querySelector('#ozIos')", 'karta zařízení nabízí zapnutí, ukazuje zapnuto, nebo říká, proč to tady nejde');
    await t.over("!!document.querySelector('#ozZpr')&&!!document.querySelector('#ozKlid')&&document.querySelectorAll('#ozOd option').length===24&&document.querySelectorAll('#ozDo option').length===24", 'jde zvolit zprávy a noční klid po hodinách');
    await t.over("document.querySelector('#ozKarta').textContent.includes('Jméno zákazníka ani text zprávy v něm nejsou')", 'obrazovka říká, že oznámení neobsahuje jméno zákazníka ani text zprávy');
    await t.over("document.documentElement.scrollWidth<=innerWidth+1", 'obrazovka nepřetéká do strany');
    await t.krok('Oznámení do telefonu', () => t.ukaz('#ozKarta'));
    const po = await t.P.js("const r=await SB.rpc('app_oznameni');return JSON.stringify(r.data)");
    await t.over(JSON.stringify(po === JSON.stringify(d)), 'test nastavení nezměnil');
  } },
  { id: 'HOL-DEN-04-read', puvodni: 'X41', nazev: 'Holič u budoucího střihu otevře Změnit termín a vidí svůj kalendář s volnými hodinami', async kroky(t) {
    const s = await t.P.js("const r=await SB.rpc('app_moje_strihy',{p_holic_id:null});const d=(r.data||[]).filter(y=>y.pujde_zrusit&&y.d>isoD(new Date()));return {n:(r.data||[]).length,x:d[0]||null,otisk:JSON.stringify((r.data||[]).map(y=>[y.id,y.d,y.a]))}");
    if (!s.x) t.preskoc('Holič nemá žádný budoucí střih v dalších dnech.');
    await t.P.js("role='holic';tab='domu';DOMU.den=0;DOMU.tyden=false;MOJE.stav='';vykresli();return 1");
    await t.cekej(400); await t.P.cekejNa("MOJE.stav==='ok'&&(MOJE.strihy||[]).some(x=>+x.id===" + s.x.id + ")", 20000, 'načtení střihů');
    await t.P.js("DOMU.vyber=false;DOMU.skok=false;DOMU.den=Math.round((new Date('" + s.x.d + "T00:00')-new Date(isoD(new Date())+'T00:00'))/864e5);DOMU.otev='" + s.x.id + "';vykresli();return 1"); await t.cekej(200);
    await t.over("document.querySelectorAll('#obsah .dz.ot [data-akce=\"stPresun\"]').length===1", 'rozbalená dlaždice budoucího střihu má tlačítko Změnit');
    await t.P.klik('#obsah [data-akce="stPresun"][data-id="' + s.x.id + '"]');
    await t.P.cekejNa("PPL.presun&&PPL.kal&&PPL.kal.data", 15000, 'kalendář holiče');
    await t.over("!!document.querySelector('#presunTed')&&document.querySelector('#predKal').dataset.od<='" + s.x.d + "'&&!document.querySelector('#predKalOk')", 'okno Změnit termín ukazuje současný termín a týden střihu; bez vybrané hodiny není co přesouvat');
    await t.over("!document.querySelector('#dlgObsah [data-akce=\"predPZpet\"]')&&!!document.querySelector('#dlgObsah [data-akce=\"zavri\"]')", 'okno se zavírá, k platbě nevede');
    await t.krok('Změnit termín: kalendář holiče', () => t.ukaz('#predKal'));
    const v = await t.P.js("return document.querySelectorAll('#predKalDny [data-akce=\"predPKalZ\"]').length");
    if (v) { await t.P.klik('#predKalDny [data-akce="predPKalZ"]'); await t.cekej(200);
      await t.over("!!PPL.kal.z&&document.querySelector('#predKalOk').textContent.includes('Přesunout termín')", 'po výběru hodiny se objeví tlačítko Přesunout termín (test na něj neklepne)'); }
    await t.P.klik('#dlgObsah [data-akce="zavri"]'); await t.cekej(300);
    const po = await t.P.js("const r=await SB.rpc('app_moje_strihy',{p_holic_id:null});return JSON.stringify((r.data||[]).map(y=>[y.id,y.d,y.a]))");
    await t.over(JSON.stringify(po === s.otisk), 'test žádný termín nezměnil');
  } },
  { id: 'HOL-DEN-05-read', puvodni: 'X43', nazev: 'Holič projde evidenci střihu od Můj den po platbu a zpět a nikde se mu platba neztratí', async kroky(t) {
    await t.P.js("role='holic';tab='domu';DOMU.den=0;DOMU.tyden=false;DOMU.vyber=false;MOJE.stav='';vykresli();return 1"); await t.P.cekejNa("MOJE.strihyOk&&MOJE.stav==='ok'", 20000, 'načtení střihů'); await t.cekej(400);
    const s0 = await t.P.js("const d=isoD(new Date()),h=new Date().getHours(),a=(MOJE.strihy||[]).filter(x=>x.d===d);const n=a.find(x=>!x.platba&&parseInt(x.a,10)<=h)||a.find(x=>!x.platba);return {n:n?n.id:0,stat:n?!!n.stat:false,zacal:n?parseInt(n.a,10)<=h:false,p:(a.find(x=>x.platba)||{}).id||0}");
    if (!s0.n) t.preskoc('Dnes není žádný nezaplacený střih.');
    await t.P.js("DOMU.otev='" + s0.n + "';vykresli();return 1"); await t.cekej(200);
    if (s0.zacal) await t.over("!!document.querySelector('#domuDen .dz.ot .dz-p.ne')", 'započatý nezaplacený střih má na dlaždici malý symbol $ (nezaplaceno)');
    if (s0.p) { await t.P.js("DOMU.otev='" + s0.p + "';vykresli();return 1"); await t.cekej(200);
      await t.over("!!document.querySelector('#domuDen .dz.ot .dz-p.ok')&&!document.querySelector('#domuDen .dz.ot [data-akce=predP]')&&!!document.querySelector('#domuDen .dz.ot [data-akce=stDalsi]')", 'zaplacený střih má značku zaplaceno, Evidovat už nenabízí a zůstává Další termín');
      await t.P.js("DOMU.otev='" + s0.n + "';vykresli();return 1"); await t.cekej(200); }
    await t.krok('Můj den se značkou platby', () => t.cekej(200));
    await t.P.klik('#domuDen [data-akce="predP"][data-id="' + s0.n + '"]'); await t.P.cekejNa("document.querySelector('#dlg').open&&!!document.querySelector('#predPlatba')", 5000, 'Evidence střihu');
    await t.over("!document.querySelector('[data-akce=predPUloz]')&&(!document.querySelector('#predKontakt')||!!document.querySelector('#predSamo'))&&document.querySelector('#predZavri').dataset.akce==='predPZavri'", 'kontakt nemá tlačítko Uložit (ukládá se sám při pokračování) a Zavřít se ptá na platbu');
    await t.krok('Evidence střihu', () => t.cekej(200));
    await t.P.klik('#predTermin'); await t.P.cekejNa("!!PPL.kal&&(!!PPL.kal.data||!!PPL.kal.chyba)", 20000, 'kalendář');
    await t.over("!!document.querySelector('#predKalBez #predKalPlatba')&&!!document.querySelector('[data-akce=predPZpet]')", 'kalendář má dole Bez termínu k platbě a Zpět');
    await t.krok('Kalendář s tlačítky Bez termínu', () => t.P.js("document.querySelector('#predKalBez').scrollIntoView({block:'end'});return 1"));
    await t.P.js("PPL.kal.z=PPL.kal.z||'2027-01-04T15:00';PPL.kal.uz=[{id:0,t:'pondělí 4. 1. 2027 v 15:00',muj:true}];predPKalDialog();return 1"); await t.cekej(200);
    await t.over("!!document.querySelector('#predUzNechat')&&!!document.querySelector('#predUzPridat')&&!!document.querySelector('#predUzZpet')", 'dotaz na stávající termín má v evidenci i volbu Nechat a k platbě (odpověď databáze je podstrčená)');
    await t.krok('Dotaz: zákazník už termín má, s volbou Nechat a k platbě', () => t.cekej(200));
    await t.P.klik('#predUzNechat'); await t.P.cekejNa("tab==='prijmy'&&PJ.zamer&&!!document.querySelector('#pjPlatba')&&!document.querySelector('#dlg').open", 20000, 'obrazovka Platba');
    await t.over("+PJ.plat.strih===" + s0.n, 'Nechat a k platbě vede na platbu téhož střihu');
    await t.P.klik('[data-akce="pjZavri"]'); await t.P.cekejNa("tab==='domu'&&document.querySelector('#dlg').open&&!!document.querySelector('#dok')&&+PPL.x.id===" + s0.n, 8000, 'návrat na Evidenci');
    await t.over("!!document.querySelector('#predPlatba')", 'Zpět z Platby vrátí na Evidenci téhož střihu, ne do Můj den');
    await t.P.klik('#predZavri'); await t.cekej(300);   // dotaz „Platba není zapsaná. Odejít?“ potvrzuje test sám
    await t.over("!document.querySelector('#dlg').open", 'po potvrzení dotazu se Evidence zavře');
    const po = await t.P.js("const r=await SB.rpc('app_moje_strihy',{p_holic_id:null});return (r.data||[]).filter(x=>x.platba).length+'/'+(r.data||[]).length");
    await t.over(JSON.stringify(typeof po === 'string'), 'test nic nezapsal (zaplacené/všechny: ' + po + ')');
  } },
  { id: 'HOL-DEN-01-read', puvodni: 'X35', nazev: 'Holič u střihu v Můj den otevře Další termín a vidí svůj kalendář s volnými hodinami', async kroky(t) {
    const s = await t.P.js("const r=await SB.rpc('app_moje_strihy',{p_holic_id:null});const ne=new Date();ne.setDate(ne.getDate()+(7-ne.getDay())%7);const d=(r.data||[]).filter(y=>y.d>isoD(new Date())&&y.d<=isoD(ne));return {n:(r.data||[]).length,x:d[0]||null}");
    if (!s.x) t.preskoc('Testovací holič nemá do konce tohoto týdne žádný střih v dalších dnech (Můj den ukazuje jen tento týden; u dnešních je místo tlačítka Další tlačítko Dokončit).');
    await t.P.js("role='holic';tab='domu';DOMU.den=0;DOMU.tyden=true;MOJE.stav='';vykresli();return 1");
    await t.P.cekejNa("(MOJE.strihy||[]).some(x=>+x.id===" + s.x.id + ")", 20000, 'načtení střihů');
    await t.cekej(300);
    await t.P.js("DOMU.vyber=false;DOMU.tyden=false;DOMU.skok=false;DOMU.den=Math.round((new Date('" + s.x.d + "T00:00')-new Date(isoD(new Date())+'T00:00'))/864e5);DOMU.otev='" + s.x.id + "';vykresli();return 1"); await t.cekej(200);
    await t.over("document.querySelectorAll('#obsah .dz.ot [data-akce=\"stDalsi\"]').length>0", 'rozbalená dlaždice střihu v Můj den má tlačítko Další termín');
    await t.over("document.documentElement.scrollWidth<=innerWidth+1", 'tlačítko nerozšiřuje stránku do strany');
    await t.krok('Můj den s tlačítkem Další termín', () => t.ukaz('#obsah .dz.ot'));
    await t.P.klik('#obsah [data-akce="stDalsi"][data-id="' + s.x.id + '"]'); await t.cekej(400);
    await t.P.cekejNa("PPL.dalsi&&PPL.kal&&(PPL.kal.data||PPL.kal.chyba)", 15000, 'kalendář holiče');
    await t.over("!!document.querySelector('#dokKal')&&!!document.querySelector('#predKal')&&!document.querySelector('#predKalOk')&&!document.querySelector('[data-akce=predPZpet]')", 'Další termín otevře stejný kalendář jako Objednat; bez vybrané hodiny není co rezervovat');
    const d = await t.P.js("return {n:document.querySelectorAll('#predKalDny .pk-h').length,zv:PPL.kal.data.zverejneno}");
    if (d.n) { await t.P.klik('#predKalDny .pk-h'); await t.cekej(200);
      await t.over("!!PPL.kal.z&&!!document.querySelector('#predKalOk.dzt.hl')&&!!document.querySelector('#predKalVyber')", 'po výběru hodiny se objeví výrazná dlaždice Zarezervovat (test na ni neklikne)'); }
    else await t.over(JSON.stringify(!d.zv) + "||!document.querySelector('#predKalDny .pk-h')", 'v týdnu není volná hodina nebo týden není zveřejněný');
    await t.over("document.documentElement.scrollWidth<=innerWidth+1&&document.querySelector('#dlg').getBoundingClientRect().right<=innerWidth+1", 'kalendář nepřetéká do šířky');
    await t.krok('Další termín: kalendář holiče', () => t.cekej(200));
    // dotaz u zákazníka, který už termín má (R2a): odpověď databáze je podstrčená jen v prohlížeči, nic se nevolá ani nezapisuje
    await t.P.js("PPL.kal.z=PPL.kal.z||'2027-01-04T15:00';PPL.kal.uz=[{id:0,t:'pondělí 4. 1. 2027 v 15:00',muj:false,holic:'Kolega'}];predPKalDialog();return 1"); await t.cekej(200);
    await t.over("!!document.querySelector('#predUz')&&!!document.querySelector('#predUzPridat')&&!!document.querySelector('#predUzZpet')&&!document.querySelector('#predUzZmen')&&document.querySelector('#predUz').textContent.includes('Kolega')", 'když zákazník už termín má, okno ho ukáže (i u kolegy) a nabídne Přidat další a Zpět; Změnit jen u vlastního budoucího termínu');
    await t.krok('Další termín: zákazník už termín má', () => t.cekej(200));
    await t.P.klik('#predUzZpet'); await t.cekej(200);
    await t.over("!PPL.kal.uz&&!PPL.kal.z&&!document.querySelector('#predUz')&&!!document.querySelector('#predKal')", 'Zpět vrátí kalendář bez vybrané hodiny');
    await t.P.klik('#dlgObsah [data-akce="zavri"]'); await t.cekej(300);
    await t.P.js("DOMU.tyden=false;return 1");
    const po = await t.P.js("const r=await SB.rpc('app_moje_strihy',{p_holic_id:null});return r.data.length");
    await t.over(JSON.stringify(po === s.n), 'test žádný střih nezaložil');
    // holič bez fáze 3 (jen v prohlížeči): zmínka Připravujeme, žádní zákazníci v Můj den
    await t.P.js("window.__c=JSON.stringify(JA.casti);JA.casti.zakaznici={rezim:'vybrani',holici:[]};tab='ostatni';vykresli();return 1"); await t.cekej(300);
    await t.over("!!document.querySelector('#f3Zminka')&&!document.querySelector('#ostatniDl [data-tab=emaily]')", 'bez fáze 3 je v Ostatní zmínka Připravujeme a dlaždice E-maily zákazníkům chybí');
    await t.krok('Ostatní bez fáze 3: zmínka Připravujeme', () => t.ukaz('#f3Zminka'));
    await t.P.js("tab='domu';vykresli();return 1"); await t.cekej(300);
    await t.over("!document.querySelector('#obsah [data-akce=stDalsi]')&&!document.querySelector('#obsah [data-akce=stZrus]')", 'bez fáze 3 nejsou v Můj den tlačítka Další ani zrušení střihu');
    await t.P.js("JA.casti=JSON.parse(window.__c);tab='domu';vykresli();return 1"); await t.cekej(200);
    await t.over("castH('zakaznici')", 'po zkoušce je nastavení zpět');
    await t.over("!!JA.firma&&document.querySelector('#kdoFirma').textContent.includes(JA.firma.nazev)&&!JA.firmy&&!document.querySelector('#firmaSel')", 'holič patří k firmě, její název je v záhlaví; seznam všech firem dostává jen admin');
    await t.krok('Záhlaví s názvem firmy', () => t.nahoru());
  } },
  { id: 'HOL-UVOD-02-read', puvodni: 'X29', nazev: 'Holič projde úvodního průvodce a u odhlášení má volbu jen tady, nebo všude', async kroky(t) {
    await t.nacti(''); await t.P.cekejNa("JA.stav==='ok'", 20000, 'přihlášení'); await t.cekej(400);
    await t.P.js("try{localStorage.removeItem('kh_pruv_holic')}catch(e){};NAP.zap=true;PRUV.otevr=false;PRUV.k=0;role='holic';tab='domu';vykresli();return 1"); await t.cekej(300);
    await t.over("!!document.querySelector('#pruvKarta')&&document.querySelector('#pruvKarta .pruv-t').textContent.split('●').length===2&&document.querySelector('#pruvKarta .pruv-t').textContent.split('○').length===4", 'kdo průvodce ještě neviděl, má ho na úvodní stránce: první krok ze čtyř');
    await t.over("document.querySelectorAll('#lista button').length===5&&!document.querySelector('#dlg').open", 'průvodce nic nezakrývá, lišta je dál k použití');
    await t.krok('Úvodní průvodce holiče, první krok', () => t.nahoru());
    for (let i = 1; i < 4; i++) { await t.P.klik('#pruvKarta [data-akce="pruvKrok"][data-k="1"]'); await t.cekej(200);
      await t.over("PRUV.k===" + i + "&&!!document.querySelector('#pruvKarta [data-tab]')", 'krok ' + (i + 1) + ' má tlačítko Ukázat'); }
    await t.over("!!document.querySelector('#pruvKarta [data-akce=\"pruvKonec\"]')&&!document.querySelector('#pruvKarta [data-akce=\"pruvKrok\"][data-k=\"1\"]')", 'poslední krok končí tlačítkem Hotovo');
    await t.krok('Úvodní průvodce holiče, poslední krok', () => t.nahoru());
    await t.P.klik('#pruvKarta [data-akce="pruvKonec"]'); await t.cekej(200);
    await t.over("!document.querySelector('#pruvKarta')&&!document.querySelector('#pruvStart')&&localStorage.getItem('kh_pruv_holic')==='1'", 'po dokončení průvodce zmizí, na úvodu po něm nic nezůstane');
    await t.P.klik('#lista [data-l="ostatni"]'); await t.cekej(300); await t.P.klik('#ostatniDl .dl[data-tab="mojenast"]'); await t.cekej(300); await t.P.klik('#mnDl [data-k="app"]'); await t.cekej(300); await t.over("!!document.querySelector('#mnApp #pruvStart')", 'průvodce jde znovu spustit z Mého nastavení, část Aplikace'); await t.P.klik('#pruvStart'); await t.cekej(300);
    await t.over("tab==='domu'&&!!document.querySelector('#pruvKarta')&&PRUV.k===0", 'průvodce jde spustit znovu');
    await t.P.klik('#pruvKarta [data-akce="pruvKonec"]'); await t.cekej(200);
    await t.P.js("role='holic';tab='emaily';ST.stav='';vykresli();return 1"); await t.P.cekejNa("ST.stav==='ok'&&!!document.querySelector('#stZak')", 20000, 'zákazníci u e-mailů');
    await t.over("document.querySelectorAll('#stZak .stZakSel').length>=1&&[...document.querySelectorAll('#stZak .stZakSel')].every(e=>e.options.length===3)", 'u každého zákazníka jde zvolit: podle mého nastavení, vždy nabízet, nenabízet');
    await t.over("!document.querySelector('#stZak').textContent.includes('@')", 'e-mail zákazníka se v seznamu neukazuje');
    await t.krok('E-maily zákazníkům: nabídka termínu u zákazníka', () => t.ukaz('#stZak'));
    await t.P.klik('#kdoJsem [data-akce="jaOdhlasit"]'); await t.cekej(300);
    await t.over("!!document.querySelector('#odhlOkno')&&document.querySelectorAll('#odhlOkno [data-akce=\"jaOdhlasitOk\"]').length===2&&document.querySelector('#odhlOkno [data-akce=\"jaOdhlasitOk\"]').dataset.r==='tady'", 'Odhlásit nabídne nejdřív odhlášení jen na tomto zařízení a zvlášť na všech');
    await t.krok('Odhlášení: jen tady, nebo všude', () => t.ukaz('#odhlOkno'));
    await t.P.klik('#odhlOkno [data-akce="zavri"]'); await t.cekej(300);
    await t.over("JA.stav==='ok'&&!document.querySelector('#dlg').open", 'test se neodhlásil');
  } },
  { id: 'HOL-EMAILY-01-read', puvodni: 'X28', nazev: 'Holič vidí nastavení e-mailů zákazníkům, své texty a při rušení střihu nabídku termínů', async kroky(t) {
    await t.nacti(''); await t.P.cekejNa("JA.stav==='ok'", 20000, 'přihlášení'); await t.cekej(400);
    await t.P.js("role='holic';tab='ostatni';vykresli();return 1"); await t.cekej(300);
    await t.P.js("tab='emaily';vykresli();return 1"); await t.P.cekejNa("tab==='emaily'&&ST.stav==='ok'&&!!document.querySelector('#stVolby')", 20000, 'načtení nastavení e-mailů');
    await t.over("!!document.querySelector('#stPripominat')&&!!document.querySelector('#stNabizet')&&['pripomenuti','zruseni','potvrzeni'].every(k=>document.querySelector('#stT_'+k).placeholder.length>20)", 'holič má přepínače a tři vlastní texty s výchozím zněním');
    await t.over("!!document.querySelector('#stZrEmail')&&document.querySelector('#stZrEmail').checked===(ST.data.zruseni_emailem!==false)&&!!document.querySelector('#stZrNab')&&document.querySelector('#stZrNab').checked===(ST.data.zruseni_nabidnout!==false)&&+document.querySelector('#stNabDni').value===+ST.data.nabidka_dni", 'nastavení má i dvě volby pro zrušení zákazníkem: e-mail holiči a nabídka dalším zákazníkům');
    await t.over("/fronty|queued/.test(document.querySelector('#obsah').textContent)", 'obrazovka říká, že odesílání zatím není připojené');
    await t.over("[...document.querySelectorAll('#stDl .dl')].map(b=>b.dataset.k).join()==='pripom,bez,texty,zak,fronta'&&!document.querySelector('#stT_pripomenuti').offsetParent", 'nastavení je rozdělené do pěti dlaždic; texty jsou schované, dokud se neotevřou');
    await t.P.klik('#stDl .dl[data-k="texty"]'); await t.cekej(300); await t.over("!!document.querySelector('#stT_pripomenuti').offsetParent&&!document.querySelector('#stPripominat').offsetParent", 'dlaždice Tvoje texty ukáže texty a schová připomínky');
    await t.P.klik('#stDl .dl[data-k="pripom"]'); await t.cekej(300);
    await t.krok('E-maily zákazníkům: nastavení a texty', () => t.nahoru(), { cela: true });
    const pred = await t.P.js("const r=await SB.rpc('app_moje_strihy',{p_holic_id:null});return {n:r.data.length,s:(r.data.find(x=>x.ma_email&&x.pujde_zrusit)||{}),b:(r.data.find(x=>!x.ma_email&&x.pujde_zrusit)||{})}");
    await t.over(JSON.stringify(!!pred.s.id && !!pred.b.id), 've zkušebních datech je střih zákazníka s e-mailem i bez e-mailu');
    await t.P.js("MOJE.stav='';DOMU.den=0;DOMU.tyden=false;tab='domu';vykresli();return 1"); await t.P.cekejNa("MOJE.stav==='ok'&&MOJE.strihy.length>0", 20000, 'Můj den');
    const dni = await t.P.js("const a=new Date(),b=new Date('" + pred.s.d + "T12:00:00');return Math.round((b-new Date(a.getFullYear(),a.getMonth(),a.getDate(),12))/864e5)");
    await t.P.js("DOMU.den=" + dni + ";vykresli();return 1"); await t.cekej(300);
    await t.P.js("DOMU.vyber=false;DOMU.otev='" + pred.s.id + "';vykresli();return 1"); await t.cekej(200);
    await t.over("!!document.querySelector('#domuDen .dz.ot [data-akce=\"stZrus\"][data-id=\"" + pred.s.id + "\"]')", 'u budoucího zákazníka je v rozbalené dlaždici Můj den tlačítko na zrušení střihu');
    await t.P.klik('#domuDen [data-akce="stZrus"][data-id="' + pred.s.id + '"]');
    await t.P.cekejNa("!!document.querySelector('#stTerminy .stT')", 20000, 'nabídka volných termínů');
    await t.over("document.querySelector('#stNab').checked&&document.querySelectorAll('#stTerminy .stT').length>=3&&document.querySelectorAll('#stTerminy .stT:checked').length===3", 'nabídka nového termínu je zapnutá a první tři termíny jsou zaškrtnuté');
    await t.over("[...document.querySelectorAll('#stTerminy .stT')].every(e=>e.value.slice(0,10)>='" + pred.s.d + "')", 'termíny se nabízejí od dne zrušeného střihu');
    await t.krok('Zrušení střihu: nabídka termínů', () => t.ukaz('#dlgObsah'));
    const od = await t.P.js("const d=new Date('" + pred.s.d + "T12:00:00');d.setDate(d.getDate()+7);const s=isoD(d),e=document.querySelector('#stOd');e.value=s;e.dispatchEvent(new Event('change',{bubbles:true}));return s");
    await t.P.cekejNa("ST.z&&ST.z.od==='" + od + "'&&!!ST.z.terminy&&!!document.querySelector('#stTerminy .stT')", 20000, 'termíny od nového data');
    await t.over("[...document.querySelectorAll('#stTerminy .stT')].every(e=>e.value.slice(0,10)>='" + od + "')", 'po změně data se nabízejí termíny až od data, které zvolil holič');
    await t.P.js("const e=document.querySelector('#stNab');e.checked=false;e.dispatchEvent(new Event('change',{bubbles:true}));return 1"); await t.cekej(300);
    await t.over("!document.querySelector('#stTerminy')&&!!document.querySelector('[data-akce=\"stZrusOk\"]')", 'nabídku jde vypnout, zrušení pak odejde bez termínů');
    await t.P.klik('#dlgObsah [data-akce="zavri"]'); await t.cekej(300);
    await t.P.js("stZrusOtevri(" + pred.b.id + ");return 1"); await t.cekej(300);
    await t.over("!!document.querySelector('#stBezEmailu')&&!document.querySelector('#stNab')", 'u zákazníka bez e-mailu aplikace řekne, že se o zrušení sám nedozví');
    await t.P.klik('#dlgObsah [data-akce="zavri"]'); await t.cekej(300);
    const po = await t.P.js("const r=await SB.rpc('app_moje_strihy',{p_holic_id:null});return r.data.length");
    await t.over(JSON.stringify(po === pred.n), 'test žádný střih nezrušil');
    // stránka pro zákazníka: neplatný odkaz, a vykreslení nabídky z dat vložených jen do prohlížeče
    await t.P.jdi(t.WEB.replace(/index[.]html.*$/, '') + 'termin/?t=' + 'a'.repeat(64)); await t.P.cekejNa("!!document.querySelector('#neplatna')", 20000, 'stránka pro zákazníka s neplatným odkazem');
    await t.over("!document.querySelector('#potvrd')", 'neplatný odkaz nic nenabídne');
    await t.P.js("S.data={stav:'nabidka',holic:'Testovací holič',sluzba:'Střih',puvodni:'středa 9. 12. 2026 v 15:00',terminy:[{z:'2026-12-10T14:00',t:'čtvrtek 10. 12. 2026 v 14:00',volny:true},{z:'2026-12-11T10:00',t:'pátek 11. 12. 2026 v 10:00',volny:false},{z:'2026-12-14T16:00',t:'pondělí 14. 12. 2026 v 16:00',volny:true}]};kresli();return 1");
    await t.over("document.querySelectorAll('#terminy .t').length===3&&document.querySelectorAll('#terminy .t:disabled').length===1&&document.querySelector('#potvrd').disabled", 'zákazník vidí tolik tlačítek, kolik termínů holič nabídl; obsazený nejde vybrat a bez výběru nejde potvrdit');
    await t.P.klik('#terminy .t:not(:disabled)'); await t.cekej(200);
    await t.over("S.vyber==='2026-12-10T14:00'&&!document.querySelector('#potvrd').disabled", 'po výběru termínu jde potvrdit (test nepotvrzuje)');
    await t.krok('Stránka pro zákazníka: výběr termínu (vzorová data jen v prohlížeči)', () => t.nahoru(), { cela: true });
    await t.nacti('');
  } },
  { id: 'HOL-UVOD-01-read', puvodni: 'X13', nazev: 'Holič po otevření aplikace vidí úvodní stránku s dlaždicemi a Můj den bez částek', async kroky(t) {
    await t.nacti(''); await t.P.cekejNa("JA.stav==='ok'", 20000, 'přihlášení po otevření aplikace'); await t.cekej(400);
    if (await t.P.js('return !sprava()')) await t.over("role==='holic'&&tab==='domu'", 'holič po otevření aplikace přistane na úvodní stránce');
    await t.P.js("DOMU.den=0;DOMU.tyden=false;tab='domu';role='holic';vykresli();return 1");
    await t.P.cekejNa("MOJE.stav==='ok'&&document.querySelectorAll('#lista button').length===5", 20000, 'úvodní stránka s lištou pěti ikon');
    await t.krok('Úvodní stránka: Můj den a dlaždice', () => t.nahoru());
    await t.over("tab==='domu'&&document.querySelectorAll('#nav [data-tab]').length===0", 'na úvodní stránce nejsou záložky nahoře');
    await t.over("/Dnes|Today/.test(document.querySelector('#domuDen').textContent)", 'nahoře je dnešek');
    await t.over("!/Kč|CZK/.test(document.querySelector('#obsah').textContent)", 'na úvodní stránce nejsou žádné částky');
    await t.over("document.querySelector('#domuDen [data-akce=\"domuDen\"][data-k=\"-1\"]').disabled", 'do minulosti se nejde');
    await t.P.klik('#domuDen [data-akce="domuDen"][data-k="1"]'); await t.cekej(300);
    await t.over("DOMU.den===1&&/Zítra|Tomorrow/.test(document.querySelector('#domuDen').textContent)", 'tlačítko Další den ukáže zítřek');
    await t.P.klik('#domuDen [data-akce="domuJdi"][data-k="0"]'); await t.cekej(300); await t.over("DOMU.den===0", 'tlačítko Dnes vrátí dnešek');
    await t.P.klik('#domuDen [data-akce="domuTyden"]'); await t.cekej(300);
    await t.over("document.querySelectorAll('#domuDen .domu-d').length===7", 'Celý týden ukáže sedm dní');
    await t.krok('Můj den – celý týden', () => t.nahoru());
    await t.P.klik('#domuDen [data-akce="domuTyden"]'); await t.cekej(300); await t.over("document.querySelectorAll('#domuDen .domu-d').length===1", 'Jen den vrátí jeden den');
    {  // Můj den z dlaždic (13. 12. 2026): den s aspoň jedním střihem – rozbalení a označení; na Zrušit střihy ani SMS se neklepe
      const dd = await t.P.js("const a=new Date(),z=(MOJE.strihy||[]).filter(x=>x.d>=isoD(a)).sort((x,y)=>x.d<y.d?-1:1)[0];if(!z)return null;const b=new Date(z.d+'T12:00:00');return Math.round((b-new Date(a.getFullYear(),a.getMonth(),a.getDate(),12))/864e5)");
      if (dd !== null) {
        await t.P.js("DOMU.den=" + dd + ";DOMU.tyden=false;DOMU.otev=null;DOMU.vyber=false;vykresli();return 1"); await t.cekej(300);
        await t.over("document.querySelectorAll('#domuDen .dz-g .smena.zak.dz').length>0&&!document.querySelector('#domuDen .dz.ot')&&[...document.querySelectorAll('#domuDen .dz-g .smena.zak.dz')].every(e=>e.querySelector('.dz-det').offsetParent===null)", 'den je z dlaždic, podrobnosti jsou schované');
        await t.P.js("document.querySelector('#domuDen .dz-g .smena.zak.dz').click();return 1"); await t.cekej(300);
        await t.over("document.querySelectorAll('#domuDen .dz.ot').length===1&&document.querySelector('#domuDen .dz.ot .dz-det').offsetParent!==null&&!!document.querySelector('#domuDen .dz.ot .zak-s')", 'kliknutí dlaždici rozbalí a ukáže statistiku zákazníka');
        await t.krok('Můj den z dlaždic, jedna rozbalená', () => t.ukaz('#domuDen .dz.ot'));
        await t.P.js("DOMU.menu=true;vykresli();return 1"); await t.cekej(200);   // Označit je od 17. 12. 2026 pod tlačítkem ⋯
        if (await t.P.js("return !!document.querySelector('#dzVyberTl')")) {
          await t.P.klik('#dzVyberTl'); await t.P.js("document.querySelector('#domuDen .dz-g .smena.zak.dz').click();return 1"); await t.cekej(300);
          await t.over("DOMU.vyber&&document.querySelectorAll('#domuDen .dz.sel').length===1&&!document.querySelector('#domuDen .dz.ot')&&/1/.test(document.querySelector('#dzLista b').textContent)", 'Označit: kliknutí dlaždici označí a lišta ukáže počet');
          await t.krok('Označená dlaždice a lišta', () => t.ukaz('#dzLista'));
          await t.P.klik('#dzLista [data-akce="dzVyber"]'); await t.over("!DOMU.vyber&&!document.querySelector('#dzLista')&&!document.querySelector('#domuDen .dz.sel')", 'Hotovo výběr zruší');
        }
        await t.P.js("DOMU.den=0;DOMU.otev=null;vykresli();return 1"); await t.cekej(200);
      }
    }
    // zákazníci v Můj den: zkušební rezervace střihu Testovacího holiče (testy/sql/91_zkusebni_strihy.sql), jen se čtou
    await t.P.js("DOMU.den=7;DOMU.tyden=true;vykresli();return 1"); await t.cekej(300);
    await t.over("MOJE.strihy.length>0&&document.querySelectorAll('#domuDen .domu-z').length>=3&&document.querySelectorAll('#domuDen .domu-z .smena.zak.dz.m').length>=9&&/^[0-9]{1,2}:[0-9][0-9]–[0-9]{1,2}:[0-9][0-9] [^ ]+/.test(document.querySelector('#domuDen .domu-z .smena.zak').title)&&/^[0-9]{1,2}$/.test(document.querySelector('#domuDen .domu-z .smena.zak .dz-c').textContent.trim())", 'příští týden ukazuje u pracovních dnů malé dlaždice zákazníků: hodina a křestní jméno, čas od–do v popisku');
    await t.over("[...document.querySelectorAll('#domuDen .domu-z .smena.zak .dz-j')].every(e=>e.textContent.trim().indexOf(' ')<0)&&!/Kč|CZK|@/.test(document.querySelector('#domuDen').textContent)", 'malá dlaždice týdne má jen křestní jméno, žádný kontakt ani částka');
    await t.krok('Můj den – týden se zákazníky', () => t.nahoru(), { cela: true });
    await t.P.js("DOMU.den=0;DOMU.tyden=false;vykresli();return 1"); await t.cekej(300);
    await t.over("document.querySelector('#obsah').firstElementChild.id==='domuDen'||!!document.querySelector('#pruvKarta')", 'Můj den je první věc na obrazovce');
    await t.P.klik('#lista [data-l="love"]'); await t.cekej(400);
    await t.over("(tab==='prijmy'||tab==='najemh')&&!!document.querySelector('#loveSw')&&document.querySelector('#lista [data-l=\"love\"]').classList.contains('on')", 'Love se otevře rovnou s obsahem, v liště svítí Love');
    await t.krok('Love', () => t.nahoru());
    await t.P.klik('#loveSw [data-tab="najemh"]'); await t.cekej(500); await t.over("tab==='najemh'&&!!document.querySelector('#loveSw .dl.on[data-tab=\"najemh\"]')&&!document.querySelector('#navDomu')", 'přepínač otevře Nájem, tlačítko Domů nahoře už není');
    await t.P.klik('#lista [data-l="domu"]'); await t.cekej(400);
    for (const [k, c] of [['volne', 'volne'], ['love', null], ['zpravy', 'zpravy'], ['ostatni', 'ostatni']]) {
      await t.P.klik(`#lista [data-l="${k}"]`); await t.cekej(500);
      await t.over((c ? `tab==='${c}'` : "(tab==='prijmy'||tab==='najemh')") + `&&document.querySelector('#lista [data-l="${k}"]').classList.contains('on')`, 'ikona v liště otevře obrazovku ' + k + ' a svítí');
      await t.P.klik('#lista [data-l="domu"]'); await t.cekej(400); await t.over("tab==='domu'", 'ikona Můj den vrátí na úvodní stránku');
    }
    await t.P.klik('#lista [data-l="ostatni"]'); await t.cekej(400);
    await t.over("tab==='ostatni'&&!!document.querySelector('#ostatniDl .dl[data-tab=\"prani\"]')&&!!document.querySelector('#ostatniDl [data-akce=\"pripOtevri\"]')&&!document.querySelector('#domuDl')", 'pod Ostatní je Chci stříhat a Dotaz k aplikaci');
    await t.krok('Ostatní', () => t.nahoru());
    await t.P.klik('#ostatniDl [data-akce="pripOtevri"]'); await t.cekej(400);
    await t.over("document.querySelector('#dlg').open&&!!document.querySelector('#pripText')", 'dlaždice Dotaz k aplikaci otevře okno dotazu');
    await t.P.klik('#dlg [data-akce="pripZavri"]'); await t.cekej(300);
    await t.P.klik('#ostatniDl .dl[data-tab="prani"]'); await t.cekej(500);
    await t.over("tab==='prani'&&!!document.querySelector('#navOst')&&!document.querySelector('#navDomu')", 'Chci stříhat se otevře z Ostatní a nahoře je zpět do Ostatní');
    await t.P.klik('#navOst'); await t.cekej(300); await t.over("tab==='ostatni'", 'zpět do Ostatní funguje'); await t.P.klik('#lista [data-l="domu"]'); await t.cekej(400);
    // den se směnou: vzorová data jen v paměti prohlížeče (do databáze se nic nezapisuje), po kontrole se načtou skutečná
    await t.P.js("const pv=(JA.provozovny||[])[0]||{zkratka:'OP',nazev:'Old Place'};window.__pv=pv;const d=isoD(new Date()),[y,m,dd]=d.split('-').map(Number),w=(new Date(y,m-1,dd).getDay()+6)%7,po=pridejDny(d,-w);MOJE.data=Object.assign({},MOJE.data,{tydny:[{od:po,smeny:[{d:w,a:9,b:13,kod:pv.zkratka+'1',nazev:'Velký',prov:pv.zkratka,fix:false}]},{od:pridejDny(po,7),smeny:[{d:2,a:14,b:18,kod:pv.zkratka+'2',nazev:'',prov:pv.zkratka,fix:true}]}]});DOMU.den=0;DOMU.tyden=false;vykresli();return 1");
    await t.over("/9–13/.test(document.querySelector('#domuDen .smena:not(.zak)').textContent)&&document.querySelector('#domuDen .smena:not(.zak)').textContent.includes(__pv.zkratka+'1')&&document.querySelector('#domuDen .smena:not(.zak)').textContent.includes(__pv.nazev)", 'dnešní směna ukazuje čas od–do, křeslo a provozovnu');
    await t.krok('Můj den se směnou (vzorová data jen v prohlížeči)', () => t.nahoru());
    await t.P.klik('#domuDen [data-akce="domuDen"][data-k="1"]'); await t.cekej(300);
    await t.over("!document.querySelector('#domuDen .smena:not(.zak)')&&/14–18/.test(document.querySelector('#domuDalsi').textContent)", 'den bez směny ukáže nejbližší další směnu');
    await t.P.klik('#domuDalsi [data-akce="domuJdi"]'); await t.cekej(300);
    await t.over("/14–18/.test(document.querySelector('#domuDen .smena:not(.zak)').textContent)&&document.querySelector('#domuDen .smena:not(.zak)').textContent.includes(__pv.zkratka+'2')", 'tlačítko Ukázat přejde na den nejbližší směny');
    await t.over("!/Kč|CZK/.test(document.querySelector('#obsah').textContent)", 'ani u směn nejsou částky');
    await t.P.js("DOMU.den=0;MOJE.stav='';MOJE.data=null;vykresli();return 1"); await t.P.cekejNa("MOJE.stav==='ok'", 20000, 'znovunačtení skutečných směn');
    await t.over("document.documentElement.scrollWidth<=innerWidth+1", 'úvodní stránka nepřetéká do šířky');
    await t.over("!/\{[A-Za-z]+\}/.test(document.querySelector('#obsah').textContent)&&typeof RJ('majitel')==='string'", 'v textech nezůstala nedoplněná značka jména role');
    await t.over("JA.role_jmena&&RJ('majitel')===((JA.role_jmena.majitel||{}).kdo||L('majitel','the owner'))&&L('{Majitel}','{Owner}')[0]===L('{Majitel}','{Owner}')[0].toUpperCase()", 'jméno role se bere z databáze, bez něj obecné slovo');
  } },
  { id: 'HOL-PRISTUP-01-read', puvodni: 'X3', nazev: 'Holič se adresou záložky správy do správy nedostane', async kroky(t) {
    await t.nacti('#majitel/predpisy'); await t.cekej(1500);
    await t.krok('Adresa záložky správy otevřená holičem');
    await t.over("role==='holic'&&(tab==='tydny'||tab==='domu')", 'vrátilo ho to na obrazovku holiče');
    await t.over("!document.querySelector('#nav [data-tab=\"rozpis\"]')&&!document.querySelector('#nav [data-tab=\"predpisy\"]')", 'záložky správy nejsou vidět');
  } },

  { id: 'HOL-KRESLA-01-read', puvodni: 'V1', nazev: 'Holič vidí ve Volných křeslech zveřejněný týden, obsazené hodiny se jmény a volná křesla po provozovnách', async kroky(t) {
    await volneNacti(t); await t.krok('Volné směny – začátek');
    await t.krok('Volné směny – celá stránka', null, { cela: true });
    await t.over('VS.data.tydny.length>=1', 'je vidět zveřejněný týden');
    await t.over("document.querySelectorAll('#mtDl [data-vstyd]').length>=6&&document.querySelectorAll('#mtDl .dl.on').length===1", 'nahoře je aspoň šest dlaždic týdnů a jedna je vybraná');
    await t.over("(()=>{const puv=document.querySelector('#mtDl .dl.on').dataset.vstyd,b=document.querySelector('#mtDl .dl:not(.on)'),od=b.dataset.vstyd;b.click();const ok=!!document.querySelector('[data-vskarta=\"'+od+'\"]')&&document.querySelector('#mtDl .dl.on').dataset.vstyd===od;document.querySelector('#mtDl [data-vstyd=\"'+puv+'\"]').click();return ok&&!!document.querySelector('[data-vskarta=\"'+puv+'\"]')})()", 'kliknutí na dlaždici jiného týdne ukáže jeho kartu a zpět původní');
    await t.P.js("if(!document.querySelector('.vs-den')){const od=(VS.data.tydny[0]||{}).od,b=od&&document.querySelector('[data-vstyd=\"'+od+'\"]');if(b&&!b.classList.contains('akt')&&!b.classList.contains('on'))b.click()}return 1"); await t.cekej(300);   // tento týden nemusí být zveřejněný – otevře se první zveřejněný
    await t.over("document.querySelectorAll('.vs-den').length>0&&!document.querySelector('table.vs-m')", 'dny jsou dlaždice a rozvrh je schovaný, dokud se na den neklikne');
    await t.P.js("const b=document.querySelector('.vs-den:not(.nic)')||document.querySelector('.vs-den');b.click();return 1"); await t.cekej(300);
    await t.krok('Rozvrh vybraného dne se jmény', null, { cela: true });
    await t.over("[...document.querySelectorAll('table.vs-m i.vs-b.obs')].some(e=>e.textContent.trim().length>1)", 'u obsazené hodiny je jméno holiče');
    await t.over("document.querySelectorAll('table.vs-m').length>0&&document.querySelectorAll('table.vs-m button.vs-b').length>0", 'volná křesla jsou v matici');
    await t.over("[...document.querySelectorAll('table.vs-m')].every(m=>PROVS().some(p=>p.zkratka===m.dataset.vsprov))", 'matice je zvlášť pro každou provozovnu');
    await t.over("(()=>{const b=document.querySelector('table.vs-m button.vs-b.vol');if(!b)return false;b.click();const ok=!!document.querySelector('table.vs-m button.vs-b.vyb')&&!!document.querySelector('[data-akce=\"vsBeru\"]');document.querySelector('[data-akce=\"vsZrus\"]').click();return ok&&!document.querySelector('table.vs-m button.vs-b.vyb')&&!document.querySelector('[data-akce=\"vsBeru\"]')})()", 'kliknutí hodinu vybere a ukáže Beru vybrané; Zrušit výběr ji vrátí (nic se neukládá)');
  } },
  { id: 'HOL-KRESLA-02-write_and_save', puvodni: 'V8', nazev: 'Holič si vezme volné křeslo ve všední den a najde ho mezi svými rezervacemi', async kroky(t) {
    await volneNacti(t); const D = await tyden(t);
    const v = najdiVolno(D, { dny: [0, 1, 2, 3, 4], prov: domaProv(D), delka: 5, okno: [8, 20] }) || najdiVolno(D, { dny: [0, 1, 2, 3, 4], prov: domaProv(D), delka: 3, okno: [8, 20] });
    if (!v) t.preskoc('Ve zveřejněném týdnu není ve všední den volný úsek aspoň 3 hodiny.');
    const r = await vezmiVolno(t, v, 'Beru – potvrzeno'); if (r.chyba) throw new Error('Odmítnuto: ' + r.chyba);
    await t.over(`VS.data.tydny[0].moje.some(s=>s.d===${v.x.d}&&s.a<=${v.a}&&s.b>=${v.b})`, 'čas je v Mých směnách');
    await t.krok('Moje směny po převzetí', () => t.ukaz('[data-vsuvolnit]'));
  } },
  { id: 'HOL-KRESLA-03-write_and_save', puvodni: 'V9', nazev: 'Holič si vezme volné křeslo v sobotu a najde ho mezi svými rezervacemi', async kroky(t) {
    await volneNacti(t); const D = await tyden(t);
    // odpoledne, aby dopolední nabídka kolegy (HOL-KRESLA-10 a 11) zůstala k převzetí
    const v = najdiVolno(D, { dny: [5], prov: domaProv(D), delka: 3, okno: [14, 22] }) || najdiVolno(D, { dny: [5], prov: domaProv(D), delka: 3, okno: [7, 22] });
    if (!v) t.preskoc('V sobotu není v domovské provozovně volný úsek 3 hodiny (nebo se kryje s mým křeslem).');
    const r = await vezmiVolno(t, v, `Beru sobotu ${v.a}–${v.b}`); if (r.chyba) throw new Error('Odmítnuto: ' + r.chyba);
    await t.over(`VS.data.tydny[0].moje.some(s=>s.d===5&&s.a<=${v.a}&&s.b>=${v.b})`, 'sobotní čas je mezi mými rezervovanými křesly');
  } },
  { id: 'HOL-KRESLA-04-write_and_save', puvodni: 'V16', nazev: 'Holič si vezme volné křeslo v jiné provozovně, než kde má ostatní rezervace', async kroky(t) {
    await volneNacti(t); await pristiTyden(t); const D = await tyden(t);
    const jina = jinaProv(D); if (!jina) t.preskoc('Firma má jen jednu provozovnu.');
    const v = najdiVolno(D, { dny: [0, 1, 2, 3, 4], prov: jina, delka: 3, okno: [7, 22] }) || najdiVolno(D, { dny: [0, 1, 2, 3, 4], prov: jina, delka: 2, okno: [7, 22] });
    if (!v) t.preskoc('V jiné provozovně není ve všední den volný úsek aspoň 2 hodiny.');
    const r = await vezmiVolno(t, v, 'Beru čas ve druhé provozovně'); if (r.chyba) throw new Error('Odmítnuto: ' + r.chyba);
    await t.over(`VS.data.tydny[window.__ti||0].moje.some(s=>s.prov==='${jina}'&&s.d===${v.x.d}&&s.a<=${v.a}&&s.b>=${v.b})`, 'holič má čas i v jiné provozovně');
  } },
  { id: 'HOL-KRESLA-05-write_nosave', puvodni: 'V11', nazev: 'Holič si nemůže vzít křeslo na dobu, kdy už jiné má', async kroky(t) {
    await volneNacti(t); const D = await tyden(t); let v = null;
    for (const s of D.moje) { const i = D.volne.findIndex(x => x.d === s.d && x.a < s.b && s.a < x.b); if (i >= 0) { const x = D.volne[i]; v = { i, x, a: Math.max(x.a, s.a), b: Math.min(x.b, s.b) }; break; } }
    if (!v) t.preskoc('Není volné křeslo ve stejnou dobu jako moje směna.');
    const pred = D.moje.reduce((a, s) => a + s.b - s.a, 0);
    const r = await vezmiVolno(t, v, 'Beru čas, který se kryje s mou směnou');
    if (!r.chyba) throw new Error('Kryjící se čas prošel, měl být odmítnut.');
    t.poznamka('chybová hláška: ' + r.chyba);
    await t.over(`VS.data.tydny[0].moje.reduce((a,s)=>a+s.b-s.a,0)===${pred}`, 'nic se nezapsalo');
  } },
  // Moje týdny jsou od 14. 12. 2026 součást obrazovky Křesla (dlaždice týdnů #mtDl, moje křesla v kartě týdne); testy přepsány 17. 12. 2026
  { id: 'HOL-TYDNY-01-read', puvodni: 'H1', nazev: 'Holič vidí zveřejněný týden se svými rezervovanými křesly: den, čas, křeslo a provozovna', async kroky(t) {
    await volneNacti(t);
    await t.P.js("const x=VS.data.tydny.find(x=>x.moje.length);if(x){const b=document.querySelector('#mtDl [data-vstyd=\"'+x.od+'\"]');if(b&&!b.classList.contains('on'))b.click()}return 1"); await t.cekej(300);
    await t.krok('Křesla – týden s mými křesly'); await t.krok('Křesla – celá stránka', null, { cela: true });
    await t.over('VS.data.tydny.length>=1&&VS.data.tydny.some(x=>x.moje.length>0)', 'zveřejněný týden s křesly holiče');
    await t.over("VS.data.tydny.every(x=>x.moje.every(s=>s.kod&&s.prov&&s.a<s.b))", 'u křesla je den, čas, křeslo a provozovna');
    await t.over("(()=>{const od=document.querySelector('#mtDl .dl.on').dataset.vstyd,x=VS.data.tydny.find(x=>x.od===od);return !!x&&document.querySelectorAll('[data-vskarta] [data-vsuvolnit],[data-vskarta] [data-vszpet]').length===x.moje.length})()", 'každé moje křeslo vybraného týdne je na obrazovce s tlačítkem');
  } },
  { id: 'HOL-TYDNY-02-read', puvodni: 'H2', nazev: 'Holič nevidí týden, který je teprve v návrhu', async kroky(t) {
    await volneNacti(t);
    await t.krok('Vidět je jen zveřejněný týden');
    await t.over("VS.data.tydny.length>=1&&VS.data.tydny.every(x=>!x.stav||['zverejneno','vyuctovano'].includes(x.stav))", 'v datech jsou jen zveřejněné týdny, žádný v návrhu ani jen schválený');
    await t.over("[...document.querySelectorAll('#mtDl [data-vstyd]')].every(b=>VS.data.tydny.some(x=>x.od===b.dataset.vstyd)||/nezveřejněno|not published/.test(b.textContent))", 'dlaždice týdne, který zveřejněný není, to říká');
    const nez = await t.P.js("const b=[...document.querySelectorAll('#mtDl [data-vstyd]')].find(b=>!VS.data.tydny.some(x=>x.od===b.dataset.vstyd));if(!b)return null;b.click();return b.dataset.vstyd");
    if (nez) { await t.cekej(300); await t.over("!document.querySelector('[data-vskarta] .smena')&&!document.querySelector('[data-vskarta] table.vs-m')", 'nezveřejněný týden neukazuje žádná křesla'); await otevriTyden(t); }
    else t.poznamka('Všechny nabízené týdny jsou zveřejněné – karta nezveřejněného týdne se nekontrolovala.');
  } },
  { id: 'HOL-TYDNY-03-read', puvodni: 'H3', nazev: 'Holič vidí u týdne součet hodin svých křesel a kolik z toho jsou fixní bloky, bez částek', async kroky(t) {
    await volneNacti(t);
    if (!(await t.P.js('return VS.data.tydny.some(x=>x.moje.length>0)'))) t.preskoc('Holič nemá ve zveřejněných týdnech žádné křeslo.');
    await t.P.js("const x=VS.data.tydny.find(x=>x.moje.length);const b=document.querySelector('#mtDl [data-vstyd=\"'+x.od+'\"]');if(b&&!b.classList.contains('on'))b.click();return 1"); await t.cekej(300);
    await t.krok('Součet hodin u týdne', () => t.ukaz('#krSoucet'));
    await t.over("(()=>{const od=document.querySelector('#mtDl .dl.on').dataset.vstyd,x=VS.data.tydny.find(x=>x.od===od),h=x.moje.reduce((a,s)=>a+s.b-s.a,0),f=x.moje.filter(s=>s.fix).reduce((a,s)=>a+s.b-s.a,0),e=document.querySelector('#krSoucet').textContent;return e.includes(h+' h')&&(!f||e.includes(f+' h'))&&document.querySelector('#mtDl .dl.on').textContent.includes(h+' h')})()", 'součet hodin sedí v kartě týdne i na jeho dlaždici');
    await t.over("!/Kč|CZK/.test(document.querySelector('[data-vskarta]').textContent)", 'u křesel nejsou částky');
  } },
  { id: 'HOL-TYDNY-04-read', puvodni: 'H4', nazev: 'Holič vidí štítek jen u fixních bloků', async kroky(t) {
    await volneNacti(t);
    if (!(await t.P.js('return VS.data.tydny.some(x=>x.moje.some(s=>s.fix))'))) t.preskoc('Zkušební holič nemá v týdnu fixní blok (připravuje ho sql/02).');
    await t.P.js("const x=VS.data.tydny.find(x=>x.moje.some(s=>s.fix));const b=document.querySelector('#mtDl [data-vstyd=\"'+x.od+'\"]');if(b&&!b.classList.contains('on'))b.click();return 1"); await t.cekej(300);
    await t.krok('Fixní blok se štítkem', () => t.ukaz('.stitek.pev'));
    await t.over("(()=>{const od=document.querySelector('#mtDl .dl.on').dataset.vstyd,x=VS.data.tydny.find(x=>x.od===od);return document.querySelectorAll('[data-vskarta] .smena .stitek.pev').length===x.moje.filter(s=>s.fix).length})()", 'štítek mají jen fixní bloky vybraného týdne');
  } },
  { id: 'HOL-KRESLA-06-write_and_save', puvodni: 'V2', nazev: 'Holič nabídne celé rezervované křeslo všem kolegům', async kroky(t) {
    await volneNacti(t); const s = mojeSmena(await tyden(t)); if (!s) t.preskoc('Nemám žádnou směnu k uvolnění.');
    await uvolni(t, s, { komu: 'vsem' });
    await t.over(`(()=>{const x=VS.data.tydny[0].moje.find(m=>m.id===${s.id});return x&&x.nab&&!x.nab.komu&&x.nab.a===${s.a}&&x.nab.b===${s.b}})()`, 'u směny je „Nabízíš … všem“ a tlačítko Vzít zpět');
  } },
  { id: 'HOL-KRESLA-07-write_and_save', puvodni: 'V5', nazev: 'Holič vezme svou nabídku křesla zpět', async kroky(t) {
    await volneNacti(t); if (!(await t.P.js('return VS.data.tydny[0].moje.some(m=>m.nab)'))) t.preskoc('Žádná moje nabídka není (spusť nejdřív HOL-KRESLA-06-write_and_save).');
    const pred = (await tyden(t)).moje.reduce((a, s) => a + s.b - s.a, 0);
    await t.krok('Směna s nabídkou', () => t.ukaz('[data-vszpet]'));
    await vratNabidku(t);
    await t.over(`VS.data.tydny[0].moje.every(m=>!m.nab)&&VS.data.tydny[0].moje.reduce((a,s)=>a+s.b-s.a,0)===${pred}`, 'nabídka zmizela, směna zůstala celá');
  } },
  { id: 'HOL-KRESLA-08-write_nosave', puvodni: 'V3', nazev: 'Holič nabídne kolegům jen část rezervovaného křesla a nabídku vezme zpět', async kroky(t) {
    await volneNacti(t); const s = mojeSmena(await tyden(t), 3); if (!s) t.preskoc('Nemám směnu aspoň na 3 hodiny.');
    await uvolni(t, s, { od: s.a, doo: s.a + 2 });
    await t.over(`(()=>{const x=VS.data.tydny[0].moje.find(m=>m.nab);return x&&x.nab.a===${s.a}&&x.nab.b===${s.a + 2}})()`, `nabízí se jen úsek ${s.a}–${s.a + 2}`);
    await vratNabidku(t, 'Úklid: vzít zpět');
  } },
  { id: 'HOL-KRESLA-09-write_nosave', puvodni: 'V4', nazev: 'Holič nabídne křeslo jen dvěma vybraným kolegům a nabídku vezme zpět', async kroky(t) {
    await volneNacti(t); const D = await tyden(t), s = mojeSmena(D); if (!s) t.preskoc('Nemám žádnou směnu k uvolnění.');
    if ((await t.P.js('return (VS.data.kolegove||[]).length')) < 3) t.preskoc('Je potřeba aspoň 3 kolegové.');
    await uvolni(t, s, { komu: 'dva' });
    await t.over(`(()=>{const x=VS.data.tydny[0].moje.find(m=>m.nab);return x&&x.nab.komu&&x.nab.komu.length===2})()`, 'nabídka je jen pro dva vybrané kolegy');
    await vratNabidku(t, 'Úklid: vzít zpět');
  } },
  { id: 'HOL-KRESLA-10-write_and_save', puvodni: 'V6', nazev: 'Holič převezme celé křeslo, které nabízí kolega', async kroky(t) {
    await volneNacti(t); await pristiTyden(t); const D = await tyden(t), n = D.nabidky.find(x => x.b - x.a === 3 && !kryje(D, x.d, x.a, x.b)) || D.nabidky.find(x => !kryje(D, x.d, x.a, x.b));
    if (!n) t.preskoc('Žádný kolega nenabízí křeslo na dobu, kdy mám volno.');
    await t.krok('Nabídka kolegy', () => t.ukaz(`[data-vsberu^="${n.id}|"]`));
    const a0 = alertu(t); let r;
    await t.krok('Beru – potvrzeno', async () => { await t.P.klik(`[data-vsberu^="${n.id}|"]`); r = await poAkci(t, a0); await t.nahoru(); });
    if (r.chyba) throw new Error('Odmítnuto: ' + r.chyba);
    if (!t.dialogy().some(d => d.typ === 'confirm' && /\d+ (Kč|CZK)/.test(d.text))) throw new Error('V potvrzení chybí cena navíc.');
    t.poznamka('potvrzení uvádí cenu navíc');
    await t.over(`VS.data.tydny[window.__ti||0].moje.some(s=>s.d===${n.d}&&s.a<=${n.a}&&s.b>=${n.b})&&!VS.data.tydny[window.__ti||0].nabidky.some(x=>x.id===${n.id})`, 'směna je moje a z nabídek zmizela');
    await t.krok('Moje směny po převzetí', () => t.ukaz('[data-vsuvolnit]'));
  } },
  { id: 'HOL-KRESLA-11-write_and_save', puvodni: 'V7', nazev: 'Holič převezme část nabídky kolegy a zbytek se nabízí dál', async kroky(t) {
    await volneNacti(t); await pristiTyden(t); const D = await tyden(t), n = D.nabidky.find(x => x.b - x.a >= 4 && !kryje(D, x.d, x.a, x.a + 2));
    if (!n) t.preskoc('Žádný kolega nenabízí křeslo aspoň na 4 hodiny v době, kdy mám volno.');
    await t.P.vypln(`#vsod-n${n.id}`, n.a); await t.P.vypln(`#vsdo-n${n.id}`, n.a + 2);
    await t.krok(`Z nabídky ${n.a}–${n.b} vybrána část ${n.a}–${n.a + 2}`, () => t.ukaz(`[data-vsberu^="${n.id}|"]`));
    const a0 = alertu(t); let r;
    await t.krok('Beru část – potvrzeno', async () => { await t.P.klik(`[data-vsberu^="${n.id}|"]`); r = await poAkci(t, a0); await t.nahoru(); });
    if (r.chyba) throw new Error('Odmítnuto: ' + r.chyba);
    await t.over(`VS.data.tydny[window.__ti||0].moje.some(s=>s.d===${n.d}&&s.a<=${n.a}&&s.b>=${n.a + 2})`, 'převzatá část je moje');
    await t.over(`VS.data.tydny[window.__ti||0].nabidky.some(x=>x.d===${n.d}&&x.a===${n.a + 2}&&x.b===${n.b})`, 'zbytek zůstal kolegovi a dál se nabízí');
    await t.krok('Zbytek nabídky', () => t.ukaz('[data-vsberu]'));
  } },

  { id: 'HOL-NAJEM-02-read', puvodni: 'N2', nazev: 'Holič vidí vystavený předpis měsíce s částkou a splatností', async kroky(t) {
    await najemNacti(t); await t.krok('Nájem s předpisem'); await t.krok('Nájem – celá stránka', null, { cela: true });
    await t.over('NH.data.predpisy.length>=1&&+NH.data.predepsano>0', 'je vidět předpis měsíce a částka');
    await t.over("/splatnost|due/.test(document.querySelector('#obsah').textContent)", 'u předpisu je splatnost');
  } },
  { id: 'HOL-NAJEM-03-read', puvodni: 'N3', nazev: 'Holič vidí QR kód s účtem, variabilním symbolem a částkou, která zbývá zaplatit', async kroky(t) {
    await najemNacti(t); await t.P.cekejNa("!!document.querySelector('#nhQr svg')", 15000, 'vykreslení QR kódu');
    await t.krok('QR kód a údaje k platbě', () => t.ukaz('#nhQr'));
    await t.over(`(()=>{const s=document.querySelector('#nhQr').dataset.spd;return s.includes('ACC:'+NH.data.udaje.iban)&&s.includes('X-VS:'+NH.data.vs)&&s.includes('AM:'+${ZB}.toFixed(2))&&/MSG:NAJEM [A-Z0-9 ]+ \\d\\d\\/\\d{4}$/.test(s)})()`, 'kód nese účet, variabilní symbol, částku = zbývá zaplatit a zprávu „NAJEM jméno měsíc/rok“');
    await t.over("document.querySelector('#obsah').textContent.includes(NH.data.vs)", 'variabilní symbol je vypsaný vedle kódu');
  } },
  { id: 'HOL-NAJEM-04-read', puvodni: 'N5', nazev: 'Holič po částečné platbě vidí, kolik zbývá zaplatit, a QR kód na zbytek', async kroky(t) {
    await najemNacti(t);
    if (!(await t.P.js(`return +NH.data.zaplaceno>0&&${ZB}>0`))) t.preskoc('Není zapsaná částečná platba (zapisuje ji sprava:c, případ MAJ-PLATBY-09-write_and_save).');
    await t.P.cekejNa("!!document.querySelector('#nhQr svg')", 15000, 'vykreslení QR kódu');
    await t.krok('Zbývá zaplatit po částečné platbě');
    await t.over(`document.querySelector('#nhQr').dataset.spd.includes('AM:'+${ZB}.toFixed(2))&&NH.data.platby.length>=1`, 'zbývá zaplatit = rozdíl, QR je na rozdíl');
    await t.krok('Seznam plateb', () => t.P.js('window.scrollTo(0,document.body.scrollHeight);return 1'));
  } },
  { id: 'HOL-NAJEM-05-read', puvodni: 'N6', nazev: 'Holič s přeplatkem vidí slovo přeplatek a žádný QR kód', async kroky(t) {
    await najemNacti(t);
    if (!(await t.P.js(`return ${ZB}<0`))) t.preskoc('Holič nemá přeplatek (připravuje ho sql/04).');
    await t.krok('Přeplatek');
    await t.over("!document.querySelector('#nhQr')&&/přeplatek|overpaid/.test(document.querySelector('#obsah').textContent)", 'text „přeplatek“ a QR kód se neukazuje');
  } },
  { id: 'HOL-NAJEM-06-read', puvodni: 'N4', nazev: 'Holič s dluhem vidí jen variabilní symbol, když firma nemá vyplněný účet', async kroky(t) {
    await najemNacti(t);
    if (!(await t.P.js(`return ${ZB}>0&&!(NH.data.udaje||{}).iban`))) t.preskoc('Je potřeba dluh a prázdný účet pro platby (připravuje sql/05).');
    await t.krok('Nájem bez čísla účtu');
    await t.over("!document.querySelector('#nhQr')&&document.querySelector('#obsah').textContent.includes(NH.data.vs)", 'QR kód není, je vidět jen variabilní symbol');
  } },
  // Můj den podle Reservanta (17. 12. 2026): den jako osa s ovládáním nahoře, týden jako mřížka; jen čte
  { id: 'HOL-DEN-06-read', puvodni: 'X46', nazev: 'Holič vidí Můj den jako časovou osu s ovládáním nahoře a týden jako mřížku sedmi dnů', async kroky(t) {
    await t.nacti(''); await t.P.cekejNa("JA.stav==='ok'", 20000, 'přihlášení');
    await t.P.js("role='holic';tab='domu';DOMU.den=0;DOMU.tyden=false;DOMU.otev=null;DOMU.vyber=false;DOMU.menu=false;vykresli();return 1"); await t.P.cekejNa("MOJE.strihyNac", 20000, 'střihy'); await t.cekej(500);
    await t.over("document.querySelectorAll('#domuOvl button').length===5&&[...document.querySelectorAll('#domuOvl button')].every(b=>b.getBoundingClientRect().height>=44)", 'nahoře je pět ovládacích tlačítek vysokých aspoň 44 px');
    await t.over("document.querySelector('#domuOvl').getBoundingClientRect().top<(document.querySelector('#domuDen .dz-g')||document.querySelector('#domuDen .domu-d')).getBoundingClientRect().top", 'ovládání je nad obsahem dne');
    const dd = await t.P.js("const a=isoD(new Date()),z=(MOJE.strihy||[]).filter(x=>x.d>=a).sort((x,y)=>x.d<y.d?-1:1)[0];if(!z)return null;const p=s=>{const [y,m,d]=s.split('-').map(Number);return new Date(y,m-1,d)};return Math.round((p(z.d)-p(a))/864e5)");
    if (dd !== null) {
      await t.P.js("DOMU.den=" + dd + ";vykresli();return 1"); await t.cekej(300);
      await t.over("!!document.querySelector('#domuDen .dz-g.osa')&&document.querySelectorAll('#domuDen .dz-g.osa .os-h').length===document.querySelectorAll('#domuDen .dz-g.osa>.dz').length", 'den je osa: u každé dlaždice je vlevo hodina');
      await t.over("[...document.querySelectorAll('#domuDen .dz-g.osa>.dz')].every(e=>e.getBoundingClientRect().height>=56&&e.getBoundingClientRect().width>window.innerWidth*0.55)", 'řádek osy je přes šířku a vysoký aspoň 56 px');
      await t.over("[...document.querySelectorAll('#domuDen .dz.vol .dz-j')].every(e=>/volno|free/.test(e.textContent))", 'hodina na křesle bez zákazníka říká volno');
      await t.krok('Můj den jako časová osa', () => t.nahoru(), { cela: true });
    } else t.poznamka('Holič nemá žádný dnešní ani budoucí střih – osa se zákazníky se nekontrolovala.');
    await t.P.js("DOMU.den=0;vykresli();return 1"); await t.cekej(200);
    await t.over("!document.querySelector('#ulTl')||(document.querySelector('#ulTl').getBoundingClientRect().height>=52&&/Neobjednaný|Walk-in/.test(document.querySelector('#ulTl').textContent))", 'tlačítko Neobjednaný zákazník je velké');
    if (await t.P.js("return !!document.querySelector('#domuMenu')")) { await t.P.klik('#domuMenu'); await t.over("!!document.querySelector('#dzVyberTl')", 'Označit je pod tlačítkem se třemi tečkami'); await t.P.klik('#domuMenu'); }
    await t.P.klik('#domuOvl [data-akce="domuTyden"]'); await t.cekej(300);
    await t.over("document.querySelectorAll('#domuTg .tg-d').length===7&&document.querySelectorAll('#domuTg .tg-d .domu-d').length===7", 'týden je mřížka sedmi dnů vedle sebe');
    await t.over("document.documentElement.scrollWidth<=window.innerWidth+2", 'týden nepřetéká do strany');
    await t.krok('Můj den – týden jako mřížka', () => t.nahoru(), { cela: true });
    await t.P.klik('#domuOvl [data-akce="domuDen"][data-k="7"]'); await t.cekej(300); await t.over("DOMU.den===7&&DOMU.tyden", 'šipka v týdnu posune o týden');
    await t.P.klik('#domuOvl [data-akce="domuJdi"]'); await t.cekej(300); await t.over("DOMU.den===0&&DOMU.tyden", 'Dnes vrátí tento týden a zůstane v týdnu');
    await t.P.klik('#domuOvl [data-akce="domuRezim"]'); await t.cekej(300); await t.over("!DOMU.tyden&&!document.querySelector('#domuTg')", 'Den vrátí pohled na den');
    await t.over("!/Kč|CZK/.test(document.querySelector('#domuDen').textContent)", 'v Můj den nejsou částky');
  } },
];
module.exports = { zarizeni: 'mobil', jazyky: true, pripady,
  skupiny: { x: ['HOL-UVOD-01-read', 'HOL-NAJEM-07-read', 'HOL-DOTAZ-01-read', 'HOL-LOG-01-write_and_save', 'HOL-ZPRAVY-01-read', 'HOL-KALENDAR-01-read', 'HOL-PRIJMY-01-read', 'HOL-EMAILY-01-read', 'HOL-UVOD-02-read', 'HOL-DEN-03-read', 'HOL-DEN-01-read', 'HOL-DEN-05-read', 'HOL-DEN-04-read', 'HOL-OZNAMENI-01-read', 'HOL-ZAKAZNICI-01-read', 'HOL-DOVOLENA-01-read', 'HOL-DEN-02-read', 'HOL-DEN-06-read'], a: ['HOL-PRIHLASENI-01-read', 'HOL-NAJEM-01-read', 'HOL-PRANI-01-read', 'HOL-PRANI-02-write_and_save', 'HOL-PRANI-03-write_and_save', 'HOL-PRANI-04-write_and_save', 'HOL-JAZYK-01-write_nosave', 'HOL-VZHLED-01-read', 'HOL-PRISTUP-01-read'],
    b: ['HOL-KRESLA-01-read', 'HOL-KRESLA-02-write_and_save', 'HOL-KRESLA-03-write_and_save', 'HOL-KRESLA-04-write_and_save', 'HOL-KRESLA-05-write_nosave', 'HOL-TYDNY-01-read', 'HOL-TYDNY-02-read', 'HOL-TYDNY-03-read', 'HOL-TYDNY-04-read', 'HOL-KRESLA-06-write_and_save', 'HOL-KRESLA-07-write_and_save', 'HOL-KRESLA-08-write_nosave', 'HOL-KRESLA-09-write_nosave', 'HOL-KRESLA-11-write_and_save', 'HOL-KRESLA-10-write_and_save'],   // nejdřív část nabídky, potom zbytek celý
    b2: ['HOL-KRESLA-01-read', 'HOL-TYDNY-01-read', 'HOL-TYDNY-03-read', 'HOL-TYDNY-04-read', 'HOL-KRESLA-06-write_and_save', 'HOL-KRESLA-07-write_and_save', 'HOL-KRESLA-08-write_nosave', 'HOL-KRESLA-09-write_nosave', 'HOL-KRESLA-10-write_and_save'],   // druhý jazyk: jen kroky, které po sobě uklidí
    n: ['HOL-TYDNY-05-read'],   // holič bez křesel: účet zkholic3
    c: ['HOL-NAJEM-02-read', 'HOL-NAJEM-03-read', 'HOL-NAJEM-04-read'], d: ['HOL-NAJEM-05-read'], e: ['HOL-NAJEM-06-read'] },
  ocekavam: k => k.stav === 'ok' && k.role === 'holic' ? null : 'Sada holic čeká přihlášeného zkušebního holiče bez role správy (viz sql/90_role.sql).' };
