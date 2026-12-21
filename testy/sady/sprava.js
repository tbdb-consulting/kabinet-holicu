// Správa na šířku počítače. Přihlášený je zkušební holič, kterému je po dobu testu přidána role správy (sql/90_role.sql).
// Skupiny:  a = prohlídka a vratné úpravy (nic zveřejněného);  b = schválení a zveřejnění zkušebního týdne;
//           c = po krocích holiče: pohyby směn, účet, předpisy, platby, výpis;  d = vrácení (zrušit předpisy, týden do úprav);
//           o = role „odpovedny“ (provozní).
const fs = require('fs'), path = require('path'), os = require('os');
// Ve zkušební firmě je v návrhu až šestý týden od tohoto (generátor zk_napln: T0–T4 zveřejněné, T5 schválený) – počítá se ode dneška; Kabinet (KH_UCET=puvodni) má pevný týden.
const T6 = (() => { const d = new Date(); d.setDate(d.getDate() - (d.getDay() + 6) % 7 + 42); return d.getFullYear() + '-' + String(d.getMonth() + 1).padStart(2, '0') + '-' + String(d.getDate()).padStart(2, '0'); })();
const TYDEN = process.env.KH_TYDEN || (process.env.KH_UCET === 'puvodni' ? '2027-01-18' : T6);          // zkušební týden, který se schvaluje a zveřejňuje
const MESIC = TYDEN.slice(0, 7) + '-01';
const IBAN = 'CZ6508000000192000145399';                     // veřejně známý vzorový IBAN, žádný skutečný účet zákazníka
const data = t => t.P.cekejNa("typeof REAL!=='undefined'&&!!REAL&&!!DB&&!!DB.ulozeno&&DB.ulozeno.kresla!=null&&D.kresla.length>0", 40000, 'načtení dat správy');
// přepínač Holič / Správa; admin má na úvodu vlastní stránku, na úvod správy se dostane dlaždicí Majitel
const doSpravy = async t => { if (await t.P.js("return !!document.querySelector('#volbaDl [data-r=\"majitel\"]')")) { await t.P.klik('#volbaDl [data-r="majitel"]'); await t.cekej(500); }
  else if (!(await t.P.js("return !!document.querySelector('#navRezim [data-r=\"majitel\"],#listaRezim[data-r=\"majitel\"]')"))) return;   // správce bez křesla přepínač nemá, je rovnou ve správě
  else { await t.P.klik('#navRezim [data-r="majitel"],#listaRezim[data-r="majitel"]'); await t.cekej(500); }
  if (await t.P.js("return !!document.querySelector('#adminJako')")) { await t.P.klik('#adminJako [data-akce="jako"][data-r="majitel"]'); await t.cekej(500); } };
// případ, který dává smysl jen někde (Kabinet, firma s dotazníky, správce, který stříhá, admin) – jinde se přeskočí s důvodem
const jen = async (t, podm, duvod) => { await data(t); if (!(await t.P.js('return !!(' + podm + ')'))) t.preskoc(duvod); };
const KABINET = 'KAB()', MA_HOLICE = 'REAL.holici.length>0', STRIHA = '!!JA.holic_id';
const tab = async (t, k) => { await t.tab(k); await data(t); await t.cekej(500); };
const vyberTyden = async (t, od) => { const i = await t.P.js(`return D.tydny.findIndex(x=>x.od==='${od}')`); if (i < 0) throw new Error('V plánu není týden ' + od);
  await t.P.klik(`.tydny [data-tyden="${i}"]`); await t.cekej(900); };
const stavTydne = t => t.P.js('return (tydenDb()||{}).stav||null');
const alertu = t => t.dialogy().filter(d => d.typ === 'alert').length;
// zámek důležitých nastavení: odemknout tlačítkem Upravit; Nastavení se ukládá až tlačítkem Uložit změny s přehledem bylo → bude
const odemkni = async t => { if (await t.P.js("return !!document.querySelector('[data-akce=\"zamekOdemkni\"]')")) { await t.P.klik('[data-akce="zamekOdemkni"]'); await t.cekej(300); } };
const ulozNast = async t => { await t.cekej(400); await t.P.klik('[data-akce="zamekUloz"]'); await t.P.cekejNa("!!document.querySelector('#zamekPrehled')", 10000, 'přehled bylo → bude');
  await t.P.klik('[data-akce="zamekUlozOk"]'); await t.P.cekejNa('!ZAMEK.nast', 20000, 'uložení nastavení'); await t.cekej(300); };
const ulozeno = async t => { await t.cekej(3500); };          // samočinné uložení ručních úprav
// dlaždice částí obrazovky (Keksa 13. 12. 2026): Předpisy a platby, Nastavení a E-maily ukazují jen vybranou část – test ji otevře klepnutím jako uživatel
const cast = async (t, k) => { await t.P.js(`const b=document.querySelector('[data-akce$="sek"][data-k="${k}"]');if(b&&!b.classList.contains('on'))b.click();return 1`); await t.cekej(300); };
const pp = async (t, mesic, k = 'predpis') => { await tab(t, 'predpisy'); await t.P.cekejNa("PP.stav==='ok'&&PP.data", 20000, 'načtení předpisů');
  await t.cekej(250);   // obrazovka se po načtení ještě překreslí – klik do překreslování by tlačítko nenašel
  for (let i = 0; i < 30 && mesic; i++) { const m = await t.P.js('return PP.mesic'); if (m === mesic) break;
    await t.P.klik(`[data-akce="${m < mesic ? 'ppDal' : 'ppPred'}"]`); await t.P.cekejNa("PP.stav==='ok'&&PP.data", 20000, 'načtení měsíce'); await t.cekej(250); }
  await t.cekej(300); await cast(t, k); };
const ppAkce = async (t, akce) => { const n = alertu(t); await akce();
  for (let i = 0; i < 80; i++) { await t.cekej(250); const al = t.dialogy().filter(d => d.typ === 'alert');
    if (al.length > n) { await t.cekej(1200); return { chyba: al[al.length - 1].text }; }
    if (await t.P.js("return PP.stav==='ok'&&!!PP.zprava")) return { ok: await t.P.js('return PP.zprava') }; } throw new Error('Akce se nedokončila.'); };
const soubor = async (t, jmeno, text) => { const f = path.join(os.tmpdir(), jmeno); fs.writeFileSync(f, text, 'utf8');
  const { root } = await t.P.cdp('DOM.getDocument', { depth: 0 }), { nodeId } = await t.P.cdp('DOM.querySelector', { nodeId: root.nodeId, selector: '#ppCsv' });
  if (!nodeId) throw new Error('Na stránce není pole pro výpis.'); await t.P.cdp('DOM.setFileInputFiles', { files: [f], nodeId }); };
// vymyšlený výpis ve tvaru exportu Air Bank (Historie plateb) – žádná skutečná data
const HLAV = 'Datum provedení;Směr úhrady;Typ úhrady;Měna účtu;Částka v měně účtu;Název protistrany;Číslo účtu protistrany;Variabilní symbol;Zpráva pro příjemce;Číslo karty;Referenční číslo';
const BEH = String(Date.now()), hal = (+BEH.slice(-2)) / 100;
const vypis = vs => [HLAV,
  `05.01.2027;Příchozí;Příchozí úhrada;CZK;50,${BEH.slice(-2)};ZKUSEBNI PLATCE A;1111111111/3030;${vs};zkusebni platba s VS;;${BEH}01`,
  `06.01.2027;Příchozí;Příchozí úhrada;CZK;70,${BEH.slice(-2)};ZKUSEBNI PLATCE B;2222222222/3030;;zkusebni platba bez VS;;${BEH}02`,
  `06.01.2027;Odchozí;Odchozí úhrada;CZK;-30,00;ZKUSEBNI PRIJEMCE;3333333333/3030;;odchozi platba;;${BEH}03`,
  `07.01.2027;Příchozí;Vratka platby kartou;CZK;20,00;OBCHOD;;;vratka na kartu;5555 **** **** 4444;${BEH}04`,
  `07.01.2027;Příchozí;Příchozí úhrada;EUR;15,00;ZKUSEBNI PLATCE C;4444444444/3030;;platba v eurech;;${BEH}05`].join('\r\n') + '\r\n';
const vypisExcel = () => [HLAV, `08.01.2027;Příchozí;Příchozí úhrada;CZK;33,${BEH.slice(-2)};ZKUSEBNI PLATCE D;6666666666/3030;;z Excelu ${BEH.slice(-5)};;1,74549E+11`].join('\r\n') + '\r\n';
const NOVE = new Set();                                       // platby založené tímto během – jen ty se smí mazat
const platby = t => t.P.js('return PP.data.platby.map(b=>({id:b.id,zdroj:b.zdroj,holic_id:b.holic_id||null,castka:+b.castka}))');
const zapamatuj = async (t, pred) => { (await platby(t)).filter(b => !pred.some(p => p.id === b.id)).forEach(b => NOVE.add(b.id)); };

const pripady = [
  { id: 'MAJ-ROZPIS-01-read', puvodni: 'S1', nazev: 'Majitel po otevření správy vidí načtená data, svou roli a stav uložení', async kroky(t) {
    await t.P.jdi('about:blank'); await t.P.jdi(t.WEB + '?t=' + Date.now() + '#majitel/rozpis');
    await t.krok('Hned po otevření: načítám data', null, { pockej: 900 });
    await data(t); await t.krok('Data načtena, rozpis');
    await t.over("!!DB.role&&!!document.querySelector('#dbUlozeno')", 'v pruhu je role a stav uložení');
  } },
  { id: 'MAJ-ROZPIS-02-read', puvodni: 'S2', nazev: 'Majitel vidí rozpis týdne jako mapu křesel všech provozoven firmy', async kroky(t) {
    await tab(t, 'rozpis'); await t.krok('Rozpis – horní část'); await t.krok('Rozpis – celá stránka', null, { cela: true });
    await t.over("document.querySelectorAll('.tydny [data-tyden]').length===7", 'pás 7 týdnů');
    // na telefonu je vidět jeden den a provozovna zavřená o víkendu tabulku nemá – kontrola proto bere pondělí
    await t.over("(()=>{if(TEL&&RZD.d!==0){RZD.d=0;vykresli()}return document.querySelectorAll('table.rozpis-r').length===PROVY().length&&document.querySelectorAll('.seg').length>0})()", 'mapa křesel všech provozoven firmy se směnami');
    // fixní blok má Kabinet a mateřská zkušební firma; zkušební franšízy žádný nemají
    if (await t.P.js("return KAB()||PROVY().length>1||document.querySelectorAll('.seg.vyhr').length>0")) await t.over("document.querySelectorAll('.seg.vyhr').length>0", 'fixní bloky jsou v mapě');
    else t.poznamka('firma nemá žádný fixní blok – kontrola fixních bloků v mapě vynechána');
  } },
  { id: 'MAJ-ROZPIS-03-read', puvodni: 'S3', nazev: 'Majitel přepne týden a rozpis se změní na vybraný, sudý nebo lichý', async kroky(t) {
    await tab(t, 'rozpis'); const od0 = await t.P.js('return TYD().od'), p0 = await t.P.js('return parText(TYD().od)');
    const i = await t.P.js('return D.tyden===1?2:1');
    await t.krok('Jiný týden v pásu', async () => { await t.P.klik(`.tydny [data-tyden="${i}"]`); await t.cekej(900); });
    await t.over(`TYD().od!=='${od0}'&&parText(TYD().od)!==${JSON.stringify(p0)}`, 'rozpis je pro vybraný týden, sudý / lichý se změnil');
    await vyberTyden(t, od0);
  } },
  { id: 'MAJ-ROZPIS-04-read', puvodni: 'S11', nazev: 'Majitel vidí v týdnu se svátkem označené dny a upozornění nad rozpisem', async kroky(t) {
    // týdny se berou z plánu (ten se každý pátek posouvá), ne pevným datem
    await tab(t, 'rozpis');
    const sv = await t.P.js("const s=D.tydny.find(x=>[0,1,2,3,4].some(d=>svatek(x,d)));return s?s.od:null");
    if (!sv) t.preskoc('V plánu teď není týden se státním svátkem ve všední den.');
    await vyberTyden(t, sv);
    await t.krok('Týden se státním svátkem', null, { cela: true });
    await t.over("(()=>{const T=()=>[...document.querySelectorAll('table.rozpis-r')],sv=()=>T().map(x=>[...x.querySelectorAll('th')].filter(h=>/státní svátek|public holiday/i.test(h.textContent)).length);if(!TEL)return T().length===PROVY().length&&sv().every((n,k)=>n>0&&n===DNIP(PROVY()[k]).filter(i=>svatek(TYD(),i)).length);let ok=true,n=0;for(const d of [0,1,2,3,4].filter(i=>svatek(TYD(),i))){n++;RZD.d=d;vykresli();ok=ok&&T().length===PROVY().length&&sv().every(x=>x===1)}return ok&&n>0})()", 'svátky ve všední dny jsou v záhlaví všech provozoven firmy označené jako státní svátek');
    await t.over("/V tomhle týdnu je státní svátek|public holiday/i.test(document.querySelector('#obsah').textContent)", 'nad rozpisem je upozornění se seznamem svátků');
    const bez = await t.P.js("const s=D.tydny.find(x=>![0,1,2,3,4,5,6].some(d=>svatek(x,d)));return s?s.od:null");
    if (!bez) { t.poznamka('v plánu není týden bez svátku – kontrola týdne bez označení vynechána'); return; }
    await vyberTyden(t, bez); await t.krok('Týden bez svátku');
    await t.over("!/státní svátek/.test(document.querySelector('#obsah').textContent)", 'týden bez svátku označení nemá');
  } },
  { id: 'MAJ-ROZPIS-05-read', puvodni: 'S12', nazev: 'Majitel vidí v rozpisu, kterému holiči kolik hodin chybí a proč', async kroky(t) {
    await tab(t, 'rozpis'); await vyberTyden(t, TYDEN);
    await t.krok('Tabulka holičů: komu kolik chybí', () => t.P.js("const h=[...document.querySelectorAll('#obsah h2')].find(x=>/Holiči v rozpisu|Barbers in the schedule/.test(x.textContent));if(h)h.scrollIntoView({block:'start'});return 1"));
    if (!(await t.P.js("return /Chybí|Missing/.test(document.querySelector('#obsah').textContent)"))) t.preskoc('V tomhle týdnu se všem všechno vešlo – není co ukázat.');
    await t.over("/Chybí|Missing/.test(document.querySelector('#obsah').textContent)", 'u holiče je uvedeno, kolik hodin chybí a proč');
  } },
  { id: 'MAJ-ROZPIS-06-write_and_save', puvodni: 'S4', nazev: 'Majitel ručně předá úsek křesla jinému holiči a úprava se uloží', async kroky(t) {
    await jen(t, 'REAL.holici.length>1', 'okno ruční úpravy nabízí jen holiče s vyplněným prvním dotazníkem a ve firmě takoví nejsou');
    await tab(t, 'rozpis'); await vyberTyden(t, TYDEN);
    if (await stavTydne(t) !== 'navrh') t.preskoc('Zkušební týden není v návrhu.');
    const pred = await t.P.js('return (D.upravy||[]).length');
    await t.krok('Dialog směny', async () => { await t.ukaz('.seg:not(.vol):not(.vyhr)'); await t.P.klik('.seg:not(.vol):not(.vyhr)'); });
    const j = await t.P.js("const s=document.querySelector('#segJ'),o=[...s.options].find(o=>o.value&&!o.selected&&/[0-3]$/.test(o.textContent.trim()));if(o){s.value=o.value}return o?o.value:null");
    if (!j) throw new Error('V dialogu není jiný holič na výběr.');
    await t.krok('Vybraný jiný holič');
    await t.krok('Uloženo', async () => { await t.P.klik('[data-segok]'); await t.ukaz('.seg.ruc'); await ulozeno(t); });
    await t.over(`(D.upravy||[]).length===${pred + 1}&&!!document.querySelector('.seg.ruc')`, 'směna má nového holiče a značku ruční úpravy');
    await t.over("!/chyb|error/i.test(document.querySelector('#dbUlozeno').textContent)", 'úprava se uložila do databáze');
  } },
  { id: 'MAJ-ROZPIS-07-write_and_save', puvodni: 'S5', nazev: 'Majitel přiřadí úsek holiči, který v tu dobu nemůže, a úsek je označený oranžově', async kroky(t) {
    await tab(t, 'rozpis'); await vyberTyden(t, TYDEN);
    if (await stavTydne(t) !== 'navrh') t.preskoc('Zkušební týden není v návrhu.');
    const n = await t.P.js("return document.querySelectorAll('.seg').length"); let ok = false;
    for (let i = 0; i < Math.min(n, 40) && !ok; i++) {
      await t.P.js(`document.querySelectorAll('.seg')[${i}].click();return 1`); await t.cekej(200);
      ok = await t.P.js("const s=document.querySelector('#segJ');if(!s)return false;const o=[...s.options].find(o=>o.value&&!o.selected&&/nemůžu|can’t/.test(o.textContent));if(o)s.value=o.value;return !!o");
      if (!ok) await t.P.js("const d=document.querySelector('#dlg');if(d.open)d.close();return 1");
    }
    if (!ok) t.preskoc('V rozpisu není úsek, kde by některý holič měl „nemůžu“.');
    await t.krok('Vybraný holič, který v tu dobu nemůže');
    await t.krok('Po potvrzení dotazu', async () => { await t.P.klik('[data-segok]'); await t.ukaz('.seg.ruc.spat'); await ulozeno(t); });
    if (!t.dialogy().some(d => d.typ === 'confirm' && /nemůže|can’t/.test(d.text))) throw new Error('Chybí dotaz na potvrzení.');
    t.poznamka('aplikace se zeptala na potvrzení');
    await t.over("!!document.querySelector('.seg.ruc.spat')", 'úsek je označený oranžově');
  } },
  { id: 'MAJ-ROZPIS-08-write_and_save', puvodni: 'S6', nazev: 'Majitel zruší ruční úpravy a rozpis je zpět podle plánovače', async kroky(t) {
    await tab(t, 'rozpis'); await vyberTyden(t, TYDEN);
    if (!(await t.P.js('return (D.upravy||[]).length'))) t.preskoc('Žádná ruční úprava není (spusť nejdřív MAJ-ROZPIS-06-write_and_save).');
    await t.krok('Před zrušením', () => t.ukaz('[data-akce="upravyZrus"]'));
    await t.krok('Ruční úpravy zrušeny', async () => { await t.P.klik('[data-akce="upravyZrus"]'); await ulozeno(t); });
    await t.over("(D.upravy||[]).length===0&&!document.querySelector('.seg.ruc')", 'rozpis je zpět podle plánovače');
  } },
  { id: 'MAJ-ROZPIS-09-write_and_save', puvodni: 'S7', nazev: 'Majitel schválí týden v návrhu a rezervace křesel se zapíšou', async kroky(t) {
    await tab(t, 'rozpis'); await vyberTyden(t, TYDEN);
    if (await stavTydne(t) !== 'navrh') t.preskoc('Zkušební týden už není v návrhu.');
    await t.krok('Týden v návrhu', () => t.ukaz('[data-akce="schvalit"]'));
    await t.krok('Schváleno', async () => { await t.P.klik('[data-akce="schvalit"]'); await t.P.cekejNa("(tydenDb()||{}).stav==='schvaleno'", 30000, 'schválení'); await t.ukaz('[data-akce="zverejnit2"]'); });
    await t.over("Array.isArray(tydenDb().smeny)&&tydenDb().smeny.length>0", 'směny týdne se zapsaly');
    // Keksa 12. 12. 2026: schválený týden jde dál ručně upravovat – dřívější kontrola, že je zamčený, už neplatí
    await t.over("!!document.querySelector('[data-akce=\"zverejnit2\"]')", 'schválený týden nabízí zveřejnění');
  } },
  { id: 'MAJ-ROZPIS-10-write_and_save', puvodni: 'S8', nazev: 'Majitel zveřejní schválený týden holičům', async kroky(t) {
    await tab(t, 'rozpis'); await vyberTyden(t, TYDEN);
    if (await stavTydne(t) !== 'schvaleno') t.preskoc('Zkušební týden není schválený.');
    await t.krok('Zveřejněno holičům', async () => { await t.P.klik('[data-akce="zverejnit2"]'); await t.P.cekejNa("(tydenDb()||{}).stav==='zverejneno'", 30000, 'zveřejnění'); await t.ukaz('[data-akce="vratit"]'); });
    await t.krok('Pás týdnů se zveřejněným týdnem', () => t.nahoru());
    await t.over("tydenDb().stav==='zverejneno'", 'stav týdne je „zveřejněný holičům“');
  } },
  { id: 'MAJ-ROZPIS-11-write_nosave', puvodni: 'S15', nazev: 'Majitel uzavře zveřejněný týden a znovu ho otevře', async kroky(t) {
    await tab(t, 'rozpis'); await vyberTyden(t, TYDEN);
    if (await stavTydne(t) !== 'zverejneno') t.preskoc('Zkušební týden není zveřejněný.');
    await t.krok('Zveřejněný týden má tlačítko Uzavřít', () => t.ukaz('[data-akce="uzavrit"]'));
    await t.krok('Uzavřeno', async () => { await t.P.klik('[data-akce="uzavrit"]'); await t.P.cekejNa("(tydenDb()||{}).stav==='vyuctovano'", 30000, 'uzavření'); await t.ukaz('[data-akce="otevrit"]'); });
    if (!t.dialogy().some(d => d.typ === 'confirm' && /Uzavřít týden|Close the week/.test(d.text))) throw new Error('Chybí dotaz na potvrzení.');
    await t.over("!document.querySelector('[data-akce=\"vratit\"]')&&!document.querySelector('[data-akce=\"uzavrit\"]')", 'uzavřený týden nejde vrátit do úprav ani uzavřít podruhé');
    await t.krok('Pás týdnů s uzavřeným týdnem', () => t.nahoru());
    await t.krok('Znovu otevřeno', async () => { await t.P.klik('[data-akce="otevrit"]'); await t.P.cekejNa("(tydenDb()||{}).stav==='zverejneno'", 30000, 'otevření'); await t.ukaz('[data-akce="vratit"]'); });
    await t.over("tydenDb().stav==='zverejneno'&&Array.isArray(tydenDb().smeny)&&tydenDb().smeny.length>0", 'týden je zpět zveřejněný a směny zůstaly');
  } },
  { id: 'MAJ-ROZPIS-12-write_and_save', puvodni: 'S9', nazev: 'Majitel vrátí zveřejněný týden zpět do návrhu', async kroky(t) {
    await tab(t, 'rozpis'); await vyberTyden(t, TYDEN);
    if (await stavTydne(t) === 'navrh') t.preskoc('Zkušební týden je v návrhu.');
    await t.krok('Zveřejněný týden', () => t.ukaz('[data-akce="vratit"]'));
    await t.krok('Vráceno do úprav', async () => { await t.P.klik('[data-akce="vratit"]'); await t.P.cekejNa("(tydenDb()||{}).stav==='navrh'", 30000, 'vrácení'); await t.ukaz('[data-akce="schvalit"]'); });
    await t.over("tydenDb().stav==='navrh'", 'týden je zpět v návrhu');
  } },
  { id: 'PRO-ROZPIS-01-read', puvodni: 'S10', nazev: 'Provozní vidí v rozpisu tlačítko pro schválení týdne', async kroky(t) {
    await tab(t, 'rozpis'); await t.krok('Rozpis očima provozního', null, { cela: true });
    // Keksa 13. 12. 2026: provozní týden schvalovat smí. Do databáze se tu nic neposílá – kontroluje se jen, že tlačítka vidí.
    await t.over("DB.role==='odpovedny'&&!!document.querySelector('[data-akce=\"schvalit\"],[data-akce=\"zverejnit2\"],[data-akce=\"vratit\"]')", 'provozní vidí tlačítko pro stav týdne');
  } },
  { id: 'PRO-ROZPIS-02-read', puvodni: 'S13', nazev: 'Provozní nevidí žádné částky nájmu ani záložky s penězi', async kroky(t) {
    await tab(t, 'rozpis'); await t.krok('Záložky provozního');
    await t.over("(()=>{const z=[...document.querySelectorAll('#nav [data-tab],#parDl [data-tab],#lista [data-tab]')].map(b=>b.dataset.tab).filter(k=>!jeHolicTab(k)||k==='zpravy');return z.join()==='uvod,rozpis,zadosti,zpravy,ostatnip'&&!document.querySelector('#navDomu,#parDl')})()", 'provozní má dole lištu Přehled, Rozpis, Uvolněná, Zprávy, Ostatní; Domů nahoře a dvojice dlaždic už nejsou');
    for (const [k, sel] of [['uvod', '#uvodDl'], ['ostatnip', '#ostatniPDl']]) { await t.P.js(`role='majitel';tab='${k}';vykresli();return 1`); await t.cekej(400);
      await t.over(`(()=>{const z=[...document.querySelectorAll('${sel} [data-tab]')].map(b=>b.dataset.tab);return ${k==='ostatnip'?'z.length===7':'(z.length===4||z.length===5)'}&&z.every(k=>PROV_TABY.includes(k))&&!z.some(k=>['najem','predpisy','prednost','nastaveni','prijmyp','sprava'].includes(k))})()`, 'dlaždice provozního (' + k + ') vedou jen na povolené obrazovky bez peněz'); }
    await tab(t, 'rozpis');
    await t.over("document.querySelectorAll('.seg').length>0&&!/\d\s*(Kč|CZK)/.test(document.querySelector('#obsah').innerText+[...document.querySelectorAll('#obsah [title]')].map(e=>e.title).join(' '))", 'rozpis má směny a nikde v něm není částka v Kč (ani v nápovědě u směn)');
    await t.over("!document.querySelector('#obsah').innerText.includes('Dopad')", 'panel Dopad na nájem chybí');
    // dřív: klik na úsek provoznímu nic neotevřel. Dnes se okno otevírá (provozní týden i schvaluje) – jen se zapíše, co se stalo; nic se neukládá.
    await t.krok('Klik na úsek v rozpisu', async () => { await t.P.klik('.seg'); });
    t.poznamka('okno úpravy úseku se provoznímu ' + (await t.P.js("const d=document.querySelector('#dlg'),o=d.open;if(o)d.close();return o") ? 'otevřelo' : 'neotevřelo'));
    await t.krok('Adresa záložky Nájem a ceník vede na rozpis', async () => { await t.P.js("location.hash='#majitel/najem';return 1"); await t.cekej(600); await t.P.js("role='majitel';tab='najem';vykresli();return 1"); await t.cekej(400); });
    await t.over("tab!=='najem'&&PROV_TABY.includes(tab)", 'na jinou záložku správy se provozní nedostane ani adresou');
    const db = await t.P.js(`const o={};const a=await SB.rpc('app_najem_rozhodnuti');o.rozh=a.error?a.error.message:a.data.length+'/'+a.data.filter(x=>x.castka_mesic!=null||x.dnes_mesic!=null||x.pausal!=null||x.vypocet_mesic!=null||x.poznamka!=null).length;
      const b=await SB.rpc('prehled_prani_holicu');o.prani=b.error?b.error.message:b.data.length+'/'+b.data.filter(x=>x.najem!=null).length;
      for(const [f,p] of [['app_predpisy',{p_mesic:'2027-01-01'}],['prehled_holici_mesic',{p_od:'2026-09-01',p_do:'2026-11-30'}],['prehled_dohody',{}],['app_zmeny',{p_limit:1}],['app_uloz_prednost',{p_holic_id:-1,p_prednost:0}],['app_uloz_upravy_tydne',{p_od:'1999-01-04',p_upravy:[]}]]){const x=await SB.rpc(f,p);o[f]=x.error?'odmítnuto':'POVOLENO'}return o`);
    if (!/^[1-9]\d*\/0$/.test(db.rozh)) throw new Error('Rozhodnutí o nájmu pro provozního: ' + db.rozh + ' (počet / s částkou).');
    if (!/^\d+\/0$/.test(db.prani))   // firma bez prvního dotazníku vrátí 0 řádků; jde o to, že žádný nenese nájem
      throw new Error('Přání holičů pro provozního: ' + db.prani + ' (počet / s nájmem).');
    const povol = Object.keys(db).filter(k => db[k] === 'POVOLENO'); if (povol.length) throw new Error('Databáze provoznímu dovolila: ' + povol.join(', '));
    t.poznamka('databáze: rozhodnutí ' + db.rozh + ' a přání ' + db.prani + ' (počet / s částkou); předpisy, nájem z Reservanta, dohody, historie změn, uložení přednosti a úprav odmítnuty');
  } },
  { id: 'PRO-ROZPIS-03-write_nosave', puvodni: null, nazev: 'Provozní schválí týden v návrhu, zveřejní ho holičům a vrátí zpět do návrhu', async kroky(t) {
    // Keksa 13. 12. 2026: provozní smí týden schválit, zveřejnit i vrátit (práva ROZ10, ROZ11). Jen zkušební firma – v Kabinetu se nepouští.
    if (await t.P.js('return KAB()')) t.preskoc('Zapisuje do rozpisu – běží jen ve zkušební firmě.');
    await tab(t, 'rozpis'); await t.over("DB.role==='odpovedny'", 'test běží pod účtem provozního'); await vyberTyden(t, TYDEN);
    if (await stavTydne(t) !== 'navrh') t.preskoc('Zkušební týden není v návrhu (pusť před skupinou sprava:b, nebo po sprava:d).');
    await t.krok('Provozní: týden v návrhu', () => t.ukaz('[data-akce="schvalit"]'));
    await t.krok('Provozní schválil', async () => { await t.P.klik('[data-akce="schvalit"]'); await t.P.cekejNa("(tydenDb()||{}).stav==='schvaleno'", 30000, 'schválení'); await t.ukaz('[data-akce="zverejnit2"]'); });
    await t.over("Array.isArray(tydenDb().smeny)&&tydenDb().smeny.length>0", 'rezervace křesel se zapsaly');
    await t.over("/schválený|approved/.test((document.querySelector('#tydHotovo')||{}).textContent||'')", 'po schválení je nahoře potvrzení, že holiči týden uvidí až po zveřejnění');
    await t.krok('Provozní zveřejnil', async () => { await t.P.klik('[data-akce="zverejnit2"]'); await t.P.cekejNa("(tydenDb()||{}).stav==='zverejneno'", 30000, 'zveřejnění'); await t.ukaz('[data-akce="vratit"]'); });
    await t.over("tydenDb().stav==='zverejneno'&&!/[0-9] ?(Kč|CZK)/.test(document.querySelector('#obsah').innerText)", 'týden je zveřejněný holičům a provozní přitom nevidí žádnou částku');
    await t.over("/zveřejněný|published/.test((document.querySelector('#tydHotovo')||{}).textContent||'')", 'po zveřejnění je nahoře potvrzení'); await t.krok('Potvrzení po zveřejnění', () => t.ukaz('#tydHotovo'));
    await t.krok('Provozní vrátil do úprav', async () => { await t.P.klik('[data-akce="vratit"]'); await t.P.cekejNa("(tydenDb()||{}).stav==='navrh'", 30000, 'vrácení'); await t.ukaz('[data-akce="schvalit"]'); });
    await t.over("tydenDb().stav==='navrh'", 'týden je zpět v návrhu');
  } },
  { id: 'MAJ-UVOLNENE-01-read', puvodni: 'U1', nazev: 'Majitel vidí prázdný přehled uvolněných křesel s větou, že nikdo nic nenabízí', async kroky(t) {
    await t.tab('zadosti'); await t.P.klik('[data-akce="phZnovu"]'); await t.P.cekejNa("PH.stav==='ok'&&PH.data", 20000, 'načtení'); await t.krok('Uvolněné směny bez pohybů');
    if (await t.P.js('return PH.data.nabidky.length+PH.data.pohyby.length>0')) t.preskoc('přehled není prázdný – firma má nabídky nebo pohyby křesel');
    await t.over('PH.data.nabidky.length===0&&PH.data.pohyby.length===0', '„Teď nikdo nic nenabízí“ a „Zatím nic“');
  } },
  { id: 'MAJ-UVOLNENE-02-read', puvodni: 'U2', nazev: 'Majitel vidí v historii nabídnutí, vzetí zpět a převzetí křesel', async kroky(t) {
    await t.tab('zadosti'); await t.P.klik('[data-akce="phZnovu"]'); await t.P.cekejNa("PH.stav==='ok'&&PH.data", 20000, 'načtení');
    await t.krok('Nabídky a historie'); await t.krok('Celá stránka', null, { cela: true });
    await t.over("['uvolneno','vraceno','prevzato','vzato_volne'].every(d=>PH.data.pohyby.some(x=>x.druh===d))", 'v historii je nabídnutí, vzetí zpět, převzetí i vzetí volného času');
  } },
  { id: 'MAJ-POHLED-02-read', puvodni: 'V15', nazev: 'Majitel vidí Volná křesla za vybraného holiče jen jako náhled s vypnutými tlačítky', async kroky(t) {
    await t.tab('volne'); await t.P.cekejNa("VS.stav==='ok'&&VS.data&&!!document.querySelector('#vsHid')", 20000, 'načtení').catch(async e => { throw new Error(e.message + ' · ' + await t.P.js("return JSON.stringify({tab,role,stav:VS.stav,data:!!VS.data,holici:VS.data&&VS.data.holici&&VS.data.holici.length,nahled:VS.data&&VS.data.nahled,pohled:typeof POHLED!=='undefined'&&POHLED,jako:typeof JAKO!=='undefined'&&JAKO,hid:VS.hid})")); });
    const h = await t.P.js("const s=document.querySelector('#vsHid');const o=[...s.options].find(o=>o.value&&+o.value!==JA.holic_id);return o?o.value:null");
    if (!h) throw new Error('Chybí výběr holiče.');
    await t.krok('Náhled za vybraného holiče', async () => { await t.P.vypln('#vsHid', h); await t.P.cekejNa("VS.stav==='ok'&&VS.data&&VS.data.nahled", 20000, 'náhled'); await t.cekej(400); });
    await t.P.js("if(!document.querySelector('.vs-den')){const od=(VS.data.tydny[0]||{}).od,b=od&&document.querySelector('[data-vstyd=\"'+od+'\"]');if(b&&!b.classList.contains('akt'))b.click()}return 1"); await t.cekej(300);   // tento týden nemusí být zveřejněný – otevře se první zveřejněný
    await t.P.js("const b=document.querySelector('.vs-den:not(.nic)')||document.querySelector('.vs-den');if(b&&!b.classList.contains('akt'))b.click();return 1"); await t.cekej(300);
    await t.over("[...document.querySelectorAll('[data-vsb],[data-vsuvolnit],[data-vsberu],[data-vszpet]')].every(b=>b.disabled)&&document.querySelectorAll('[data-vsb]').length>0", 'tlačítka jsou vypnutá');
    await t.P.vypln('#vsHid', ''); await t.cekej(800);
  } },
  { id: 'MAJ-POHLED-03-read', puvodni: 'R6', nazev: 'Majitel vidí přání vybraného holiče a nemůže je uložit', async kroky(t) {
    await t.tab('prani');
    const F = v => `document.querySelector('#praniRam').contentWindow.eval(${JSON.stringify(v)})`;
    await t.P.cekejNa(`(()=>{try{return ${F("A.stav!=='nacitam'&&!!document.querySelector('#nahled')")}}catch(e){return false}})()`, 30000, 'načtení přání');
    await t.P.js(`const d=document.querySelector('#praniRam').contentDocument,s=d.querySelector('#nahled'),o=[...s.options].filter(o=>o.value)[1];s.value=o.value;s.dispatchEvent(new Event('change',{bubbles:true}));return 1`);
    await t.P.cekejNa(`(()=>{try{return ${F("A.stav==='ok'&&A.d.nahled&&!!document.querySelector('button[data-akce=\"odeslat\"]')")}}catch(e){return false}})()`, 30000, 'náhled přání holiče'); await t.cekej(800);
    await t.krok('Přání vybraného holiče'); await t.krok('Celý formulář', null, { cela: true });
    await t.over(`document.querySelector('#praniRam').contentDocument.querySelector('button[data-akce="odeslat"]').disabled`, 'tlačítko Uložit je vypnuté');
  } },
  { id: 'MAJ-PLATBY-01-read', puvodni: 'F2', nazev: 'Majitel vidí u měsíce bez rozhodnutí o nájmu, že není co předepsat', async kroky(t) {
    // Kabinet: rozhodnutí platí od ledna 2027, prosinec je prázdný. Zkušební firmy: rozhodnutí platí od 1. dne tohoto měsíce, prázdný je měsíc před ním.
    await data(t); const m0 = await t.P.js("if(KAB())return '2026-12-01';const d=new Date();d.setDate(1);d.setMonth(d.getMonth()-1);return d.getFullYear()+'-'+String(d.getMonth()+1).padStart(2,'0')+'-01'");
    await pp(t, m0); await t.krok('Měsíc bez rozhodnutí ' + m0);
    await t.over('PP.data.radky.length===0', 'není co předepsat');
  } },
  { id: 'MAJ-PLATBY-02-read', puvodni: 'F1', nazev: 'Majitel vidí návrh předpisů: tabulku holičů se součtem měsíce', async kroky(t) {
    await pp(t, MESIC); await t.krok('Návrh předpisu'); await t.krok('Celá stránka', null, { cela: true });
    if (await t.P.js('return PP.data.radky.length===0&&!KAB()')) t.preskoc('firma nemá komu předepsat – zkušební holiči se z předpisů vynechávají (aplikace.predpis_vypocet)');
    await t.over("PP.data.radky.length>0&&!PP.data.vystaveno&&(TEL?document.querySelectorAll('#ppHolDl .ppH').length===PP.data.radky.length&&!!document.querySelector('#ppSoucet'):/Celkem za měsíc|Month total/.test(document.querySelector('#obsah').textContent))", 'holiči se součtem měsíce (na telefonu dlaždice), stav návrh');
  } },
  { id: 'MAJ-PLATBY-05-write_nosave', puvodni: 'F9', nazev: 'Majitel zadá chybný IBAN a účet pro platby se nezmění', async kroky(t) {
    await pp(t, MESIC, 'ucet'); const p0 = await t.P.js('return (PP.data.udaje||{}).iban||""');
    await odemkni(t); await t.P.vypln('#ppIban', 'CZ00 0800 0000 1920 0014 5399');
    await t.krok('IBAN se špatnou kontrolní číslicí', () => t.ukaz('#ppIban'));
    let r; await t.krok('Uložit', async () => { r = await ppAkce(t, () => t.P.klik('[data-akce="ppUdaje"]')); });
    if (!r.chyba) throw new Error('Chybný IBAN se uložil.'); t.poznamka('chybová hláška: ' + r.chyba);
    await t.over(`((PP.data.udaje||{}).iban||'')===${JSON.stringify(p0)}`, 'účet se nezměnil');
  } },
  { id: 'MAJ-PLATBY-06-write_and_save', puvodni: 'F8', nazev: 'Majitel uloží účet pro platby: IBAN, příjemce a den splatnosti', async kroky(t) {
    await pp(t, MESIC, 'ucet');
    await odemkni(t); await t.P.vypln('#ppIban', IBAN); await t.P.vypln('#ppPrij', 'Zkušební příjemce'); await t.P.vypln('#ppSpl', 15);
    await t.krok('Vyplněný účet', () => t.ukaz('#ppIban'));
    let r; await t.krok('Uloženo', async () => { r = await ppAkce(t, () => t.P.klik('[data-akce="ppUdaje"]')); await t.ukaz('#ppIban'); });
    if (r.chyba) throw new Error(r.chyba);
    await t.over(`PP.data.udaje.iban==='${IBAN}'&&+PP.data.udaje.splat_den===15`, 'IBAN, příjemce a den splatnosti jsou uložené');
  } },
  { id: 'MAJ-PLATBY-07-write_and_save', puvodni: 'F3', nazev: 'Majitel vystaví předpisy měsíce', async kroky(t) {
    await pp(t, MESIC); if (await t.P.js('return !!PP.data.vystaveno')) t.preskoc('Předpisy už jsou vystavené.');
    let r; await t.krok('Vystaveno', async () => { await t.ukaz('[data-akce="ppVystav"]'); r = await ppAkce(t, () => t.P.klik('[data-akce="ppVystav"]')); await t.nahoru(); });
    if (r.chyba) throw new Error(r.chyba);
    await t.over('!!PP.data.vystaveno', 'stav „vystaveno“');
  } },
  { id: 'MAJ-PLATBY-08-read', puvodni: 'F5', nazev: 'Majitel vidí v předpisu hodiny navíc krát cena hodiny', async kroky(t) {
    await pp(t, MESIC);
    await t.krok('Řádek holiče s hodinami navíc', () => t.P.js("const n=(PP.data.radky.find(x=>+x.hodin_navic>0)||{}).jmeno,r=n&&[...document.querySelectorAll('#obsah tr')].find(x=>x.textContent.includes(n));if(r)r.scrollIntoView({block:'center'});return 1"));
    if (!(await t.P.js('return PP.data.radky.some(x=>+x.hodin_navic>0)'))) t.preskoc('V měsíci nemá žádný holič hodiny navíc.');
    await t.over("PP.data.radky.filter(x=>+x.hodin_navic>0).every(r=>+r.navic===Math.round(+r.hodin_navic*cenaSmeny()))", 'hodiny navíc × cena hodiny');
  } },
  { id: 'MAJ-PLATBY-09-write_and_save', puvodni: 'F10', nazev: 'Majitel zapíše ruční platbu a dluh holiče se o ni sníží', async kroky(t) {
    await pp(t, MESIC, 'platby'); const cil = +process.env.KH_HOLIC || await t.P.js("const r=PP.data.radky.filter(x=>+x.predepsano>0).map(x=>x.holic_id).sort((a,b)=>a-b);return KAB()||!r.length?JA.holic_id:r[0]");
    const pred = await platby(t), dl = `(()=>{const r=PP.data.radky.find(x=>x.holic_id===${cil});return r?(+r.predepsano||0)-(+r.zaplaceno||0):null})()`;
    const d0 = await t.P.js('return ' + dl);
    await t.P.js(`document.querySelector('#ppHol').value='${cil}';return 1`); await t.P.vypln('#ppCas', 100); await t.P.vypln('#ppPoz', 'zkušební platba');
    await t.krok('Vyplněná platba', () => t.ukaz('#ppHol'));
    let r; await t.krok('Platba zapsána', async () => { r = await ppAkce(t, () => t.P.klik('[data-akce="ppPlatba"]')); await t.ukaz('#ppHol'); });
    if (r.chyba) throw new Error(r.chyba); await zapamatuj(t, pred);
    await t.over(`PP.data.platby.some(b=>b.holic_id===${cil}&&+b.castka===100&&b.zdroj!=='vypis')`, 'platba je v seznamu');
    if (d0 != null) await t.over(`${dl}===${d0 - 100}`, 'dluh holiče se snížil o 100 Kč');
  } },
  { id: 'MAJ-PLATBY-10-write_and_save', puvodni: 'F11', nazev: 'Majitel nahraje výpis Air Bank a platby se objeví v seznamu', async kroky(t) {
    await pp(t, MESIC, 'platby'); const pred = await platby(t), vs = await t.P.js("const r=PP.data.radky.find(x=>x.holic_id===JA.holic_id||x.jmeno===JA.jmeno);return r?r.vs:''");
    await t.krok('Pole pro výpis', () => t.ukaz('#ppCsv'));
    let r; await t.krok('Výpis nahrán', async () => { r = await ppAkce(t, () => soubor(t, 'kh_zkusebni_vypis.csv', vypis(vs))); await t.nahoru(); });
    if (r.chyba) throw new Error(r.chyba); await zapamatuj(t, pred); t.poznamka(r.ok);
    if (!/nových 2\b.*spárovaných[^0-9]*1\b.*nahraných 0/.test(r.ok)) throw new Error('Čekal jsem 2 nové platby, z toho 1 spárovanou: ' + r.ok);
    if (!t.dialogy().some(d => d.typ === 'confirm' && /2 příchozích plateb/.test(d.text))) throw new Error('Před nahráním chybí dotaz s počtem plateb.');
    t.poznamka('odchozí platba, vratka na kartu a platba v eurech se přeskočily');
    await t.krok('Platby z výpisu v seznamu', () => t.ukaz('[data-ppsmaz]'));
  } },
  { id: 'MAJ-PLATBY-11-write_nosave', puvodni: 'F12', nazev: 'Majitel nahraje stejný výpis podruhé a žádná platba se nezdvojí', async kroky(t) {
    await pp(t, MESIC, 'platby'); const pred = await platby(t), vs = await t.P.js("const r=PP.data.radky.find(x=>x.holic_id===JA.holic_id||x.jmeno===JA.jmeno);return r?r.vs:''");
    let r; await t.krok('Tentýž výpis znovu', async () => { r = await ppAkce(t, () => soubor(t, 'kh_zkusebni_vypis.csv', vypis(vs))); await t.nahoru(); });
    if (r.chyba) throw new Error(r.chyba); t.poznamka(r.ok);
    if (!/nových 0\b.*nahraných 2/.test(r.ok) || (await platby(t)).length !== pred.length) throw new Error('Stejný výpis přidal platby: ' + r.ok);
  } },
  { id: 'MAJ-PLATBY-12-write_and_save', puvodni: 'F13', nazev: 'Majitel nahraje výpis uložený z Excelu se zkomolenými čísly a platby se načtou', async kroky(t) {
    await pp(t, MESIC, 'platby'); const pred = await platby(t);
    let r; await t.krok('Výpis se zkomolenými čísly', async () => { r = await ppAkce(t, () => soubor(t, 'kh_zkusebni_vypis_excel.csv', vypisExcel())); await t.nahoru(); });
    if (r.chyba) throw new Error(r.chyba); await zapamatuj(t, pred); t.poznamka(r.ok);
    if (!t.dialogy().some(d => d.typ === 'confirm' && /Excelu/.test(d.text))) throw new Error('Chybí upozornění na soubor z Excelu.');
    if (!/nových 1\b/.test(r.ok)) throw new Error('Platba se nenahrála: ' + r.ok);
  } },
  { id: 'MAJ-PLATBY-13-write_nosave', puvodni: 'F14', nazev: 'Majitel nahraje jiný soubor než výpis a aplikace ho odmítne', async kroky(t) {
    await pp(t, MESIC, 'platby'); const pred = (await platby(t)).length, n = alertu(t);
    await t.krok('Soubor bez potřebných sloupců', async () => { await soubor(t, 'kh_neni_vypis.csv', 'jmeno;castka\r\nNekdo;100\r\n'); await t.cekej(1200); });
    const al = t.dialogy().filter(d => d.typ === 'alert'); if (al.length <= n) throw new Error('Chybí hláška.'); t.poznamka('hláška: ' + al.pop().text);
    if ((await platby(t)).length !== pred) throw new Error('Něco se nahrálo.');
  } },
  { id: 'MAJ-PLATBY-14-write_and_save', puvodni: 'F15', nazev: 'Majitel přiřadí nespárovanou platbu holiči', async kroky(t) {
    await pp(t, MESIC, 'platby'); const b = (await platby(t)).find(x => !x.holic_id && NOVE.has(x.id));
    if (!b) t.preskoc('Není nespárovaná platba z tohoto běhu (spusť nejdřív MAJ-PLATBY-10-write_and_save).');
    await t.P.js(`document.querySelector('#ppPr-${b.id}').value=String(JA.holic_id);return 1`);
    await t.krok('Vybraný holič u nespárované platby', () => t.ukaz(`#ppPr-${b.id}`));
    let r; await t.krok('Přiřazeno', async () => { r = await ppAkce(t, () => t.P.klik(`[data-pppr="${b.id}"]`)); await t.ukaz(`[data-ppsmaz="${b.id}"]`); });
    if (r.chyba) throw new Error(r.chyba);
    await t.over(`PP.data.platby.find(x=>x.id===${b.id}).holic_id===JA.holic_id`, 'platba je u holiče');
  } },
  { id: 'MAJ-PLATBY-15-write_and_save', puvodni: 'F16', nazev: 'Majitel smaže platby z výpisu', async kroky(t) {
    await pp(t, MESIC, 'platby'); const moje = (await platby(t)).filter(x => NOVE.has(x.id) && x.zdroj === 'vypis');
    if (!moje.length) t.preskoc('Nejsou platby z výpisu založené tímto během.');
    await t.krok('Před smazáním', () => t.ukaz(`[data-ppsmaz="${moje[0].id}"]`));
    for (const b of moje) { const r = await ppAkce(t, () => t.P.klik(`[data-ppsmaz="${b.id}"]`)); if (r.chyba) throw new Error(r.chyba); }
    await t.krok('Platby z výpisu smazány', () => t.ukaz('#ppCsv'));
    await t.over(`!PP.data.platby.some(x=>[${moje.map(b => b.id)}].includes(x.id))`, 'zkušební platby z výpisu zmizely');
  } },
  { id: 'MAJ-PLATBY-16-write_and_save', puvodni: 'F4', nazev: 'Majitel zruší vystavení předpisů a stav je zpět návrh', async kroky(t) {
    await pp(t, MESIC); if (!(await t.P.js('return !!PP.data.vystaveno'))) t.preskoc('Předpisy nejsou vystavené.');
    let r; await t.krok('Vystavení zrušeno', async () => { r = await ppAkce(t, () => t.P.klik('[data-akce="ppZrus"]')); await t.nahoru(); });
    if (r.chyba) throw new Error(r.chyba);
    await t.over('!PP.data.vystaveno', 'stav je zpět „návrh“');
  } },
  { id: 'MAJ-PREDNOST-01-write_nosave', puvodni: 'A1', nazev: 'Majitel změní přednost holiče, změna se uloží a vrátí ji zpět', async kroky(t) {
    await tab(t, 'prednost'); await t.krok('Přednost');
    const hid = await t.P.js("const e=document.querySelector('select[data-tom][data-hid=\"'+JA.holic_id+'\"]')||document.querySelector('select[data-tom]');return e?e.dataset.hid:null");
    if (!hid) throw new Error('V seznamu není žádný holič.');
    const sel = `select[data-tom][data-hid="${hid}"]`, v0 = +(await t.P.js(`return document.querySelector('${sel}').value`)), v1 = (v0 + 1) % 5, n = alertu(t);
    const zvol = v => t.P.js(`const e=document.querySelector('${sel}');e.value='${v}';e.dispatchEvent(new Event('change',{bubbles:true}));return 1`);
    await t.over(`document.querySelectorAll('${sel} option').length===5&&/Zlatá|Gold/.test(document.querySelector('${sel}').textContent)`, 'přednost má pět pojmenovaných úrovní');
    await t.over(`document.querySelector('${sel}').disabled`, 'přednost je zamčená, dokud se neklikne na Upravit');
    await odemkni(t);
    await t.krok(`Změna přednosti ${v0} → ${v1}`, async () => { await zvol(v1); await t.cekej(2000); await t.ukaz(sel); });
    await t.over(`+REAL.simV.holici.find(x=>x.holic_id===${hid}).prednost===${v1}`, 'změna se uložila hned');
    await t.krok('Vráceno zpět', async () => { await zvol(v0); await t.cekej(2000); await t.ukaz(sel); });
    await t.over(`+(REAL.simV.holici.find(x=>x.holic_id===${hid}).prednost||0)===${v0}`, 'původní hodnota je zpět');
    if (alertu(t) > n) throw new Error('Uložení hlásilo chybu: ' + t.dialogy().pop().text);
  } },
  { id: 'PRO-PREDNOST-01-read', puvodni: 'A2', nazev: 'Provozní nevidí Přednost v nabídce, přes adresu ani ve vysvětlivce', async kroky(t) {
    await tab(t, 'rozpis'); await t.krok('Záložky provozního bez Přednosti');
    await t.over("!document.querySelector('#nav [data-tab=\"prednost\"],#parDl [data-tab=\"prednost\"]')", 'záložka Přednost v nabídce není');
    await t.P.js("location.hash='#majitel/prednost';return 1"); await t.cekej(600); await t.P.js("role='majitel';tab='prednost';vykresli();return 1"); await t.cekej(400);
    await t.over("tab!=='prednost'&&!document.querySelector('[data-tom]')", 'na Přednost se provozní nedostane ani adresou');
    await t.over("!document.querySelector('#obsah .q[data-poj=\"prednost\"]')", 'ani vysvětlivka přednosti se provoznímu neukáže');
  } },
  { id: 'MAJ-NASTAVENI-01-read', puvodni: 'A3', nazev: 'Majitel vidí v Nastavení verzi, cenu hodiny, cíl příjmu a křesla po provozovnách', async kroky(t) {
    await tab(t, 'nastaveni'); await t.krok('Nastavení'); await t.krok('Celá stránka', null, { cela: true });
    await t.over("!!document.querySelector('[data-parc=\"platiOd\"]')&&!!document.querySelector('[data-par=\"blokPevna\"]')&&!!document.querySelector('[data-par=\"prijem\"]')", 'verze, cena hodiny a cíl příjmu');
    await t.over("D.kresla.length>0&&document.querySelectorAll('[data-krn]').length>=D.kresla.length", 'seznam křesel');
    await t.over("[...document.querySelectorAll('#kresla tr.sek[data-krprov]')].map(e=>e.dataset.krprov).join()===PROVY().join()", 'křesla jsou rozdělená po provozovnách');
  } },
  { id: 'MAJ-NASTAVENI-05-write_nosave', puvodni: 'A4', nazev: 'Majitel zvýší cenu hodiny, cena přežije nové načtení a vrátí původní', async kroky(t) {
    await tab(t, 'nastaveni'); await cast(t, 'cena'); const p0 = await t.P.js('return D.blokPevna');
    await t.over("document.querySelector('[data-par=\"blokPevna\"]').disabled", 'cena je zamčená, dokud se neklikne na Upravit');
    await t.krok('Cena hodiny před změnou', async () => { await t.ukaz('[data-par="blokPevna"]'); });
    await t.krok('Cena o korunu vyšší, uloží se tlačítkem', async () => { await odemkni(t); await t.P.vypln('[data-par="blokPevna"]', p0 + 1); await ulozNast(t); await t.ukaz('[data-par="blokPevna"]'); });
    await t.over(`D.blokPevna===${p0 + 1}&&/Uloženo/.test(document.querySelector('#dbUlozeno').textContent)`, 'nová cena je uložená do databáze');
    await t.nacti('#majitel/nastaveni'); await data(t); await cast(t, 'cena');
    await t.krok('Po novém načtení stránky cena drží', async () => { await t.ukaz('[data-par="blokPevna"]'); });
    await t.over(`D.blokPevna===${p0 + 1}`, 'cena přežila nové načtení');
    await t.krok('Vrácení původní ceny', async () => { await odemkni(t); await t.P.vypln('[data-par="blokPevna"]', p0); await ulozNast(t); await t.ukaz('[data-par="blokPevna"]'); });
    await t.nacti('#majitel/nastaveni'); await data(t); await cast(t, 'cena');
    await t.over(`D.blokPevna===${p0}`, 'původní cena je zpět');
  } },
  { id: 'MAJ-NASTAVENI-06-write_nosave', puvodni: 'A5', nazev: 'Majitel přejmenuje křeslo, nový název vidí v rozpisu a vrátí původní', async kroky(t) {
    await tab(t, 'nastaveni'); await cast(t, 'kresla'); const i = await t.P.js('return D.kresla.length-1'), n0 = await t.P.js(`return D.kresla[${i}].nazev`), kod = await t.P.js(`return D.kresla[${i}].kod`), n1 = ((n0 || '') + ' (zkouška)').trim();
    if (/\(zkouška\)/.test(n0 || '') || n1.length > 40) throw new Error('Křeslo ' + kod + ' má název „' + n0 + '“ – zbytek po dřívějším běhu nebo příliš dlouhý název; nejdřív ho vrať v databázi.');   // křeslo bez názvu: databáze mezeru na začátku ořízne
    await t.krok('Křeslo ' + kod + ' před změnou', async () => { await t.ukaz(`[data-krn="${i}"]`); });
    await t.krok('Nový název, uloží se tlačítkem', async () => { await odemkni(t); await t.P.vypln(`[data-krn="${i}"]`, n1); await ulozNast(t); await t.ukaz(`[data-krn="${i}"]`); });
    // Původní název se vrací vždy, i když kontrola uprostřed selže – jinak v ostrých datech zůstane dovětek „(zkouška)“ (stalo se 20. 12. 2026).
    let chyba = null;
    try {
      await t.nacti('#majitel/nastaveni'); await data(t); await cast(t, 'kresla');
      await t.over(`D.kresla[${i}].nazev===${JSON.stringify(n1)}`, 'název přežil nové načtení');
      await tab(t, 'rozpis'); await t.krok('Nový název je vidět v rozpisu', async () => { const je = await t.P.js(`const b=[...document.querySelectorAll('table.rozpis-r td b')].find(b=>b.textContent.trim()===${JSON.stringify(kod)});if(b)b.scrollIntoView({block:'center'});return !!b`); if (!je) t.poznamka('křeslo ' + kod + ' není ve zobrazeném dni Rozpisu – název v rozpisu nezkontrolován'); });
    } catch (e) { chyba = e; }
    await t.nacti('#majitel/nastaveni'); await data(t); await cast(t, 'kresla');
    await t.krok('Vrácení původního názvu', async () => { await odemkni(t); await t.P.vypln(`[data-krn="${i}"]`, n0 || ''); await ulozNast(t); await t.ukaz(`[data-krn="${i}"]`); });
    if (chyba) throw chyba;
    await t.nacti('#majitel/nastaveni'); await data(t); await cast(t, 'kresla');
    await t.over(`(D.kresla[${i}].nazev||'')===${JSON.stringify(n0 || '')}`, 'původní název je zpět');
    t.poznamka('režim křesla se nemění – změna by založila novou verzi režimu pro skutečný provoz');
  } },
  { id: 'MAJ-NASTAVENI-02-read', puvodni: 'A14', nazev: 'Majitel vidí přepínač, že změna nájmu platí jen od 1. dne měsíce', async kroky(t) {
    await tab(t, 'nastaveni'); await cast(t, 'cena'); await t.krok('Přepínač v Nastavení', async () => { await t.ukaz('[data-par="najemOdPrvniho"]'); });
    await t.over("document.querySelector('[data-par=\"najemOdPrvniho\"]').value==='1'", 'výchozí hodnota 1 = změna nájmu jen od 1. dne měsíce');
  } },
  { id: 'MAJ-PREDNOST-02-write_nosave', puvodni: 'A15', nazev: 'Majitel změní barvu holiče, vidí ji v rozpisu a vrátí původní', async kroky(t) {
    await tab(t, 'prednost');
    const hid = await t.P.js("const e=document.querySelector('input[data-barva=\"47\"]')||document.querySelector('input[data-barva]');return e?+e.dataset.barva:0");
    if (!hid) throw new Error('V záložce Přednost není výběr barvy.');
    const sel = `input[data-barva="${hid}"]`, b0 = await t.P.js(`return document.querySelector('${sel}').value`), b1 = b0 === '#33aa77' ? '#7733aa' : '#33aa77';
    const nastav = b => t.P.js(`const e=document.querySelector('${sel}');e.value='${b}';e.dispatchEvent(new Event('change',{bubbles:true}));return 1`);
    const jm = await t.P.js(`return REAL.simV.holici.find(o=>o.holic_id===${hid}).barva`);
    await t.over(`/^#[0-9a-f]{6}$/.test(${JSON.stringify(jm || '')})`, 'holič má navrženou barvu');
    await t.krok('Barvy holičů v záložce Přednost', () => t.ukaz(sel));
    await t.krok('Nová barva, uloží se sama', async () => { await nastav(b1); await t.cekej(2500); await t.ukaz(sel); });
    await t.nacti('#majitel/prednost'); await data(t);
    await t.over(`REAL.simV.holici.find(o=>o.holic_id===${hid}).barva==='${b1}'`, 'barva přežila nové načtení');
    await tab(t, 'rozpis'); await t.krok('Rozpis v barvách holičů', null, { cela: true });
    await t.over("(()=>{const e=[...document.querySelectorAll('.seg:not(.vol)')];return !e.length||e.some(x=>x.style.background)})()", 'úseky v rozpisu mají barvu holiče');
    await tab(t, 'prednost'); await t.krok('Vrácení původní barvy', async () => { await nastav(b0); await t.cekej(2500); await t.ukaz(sel); });
    await t.nacti('#majitel/prednost'); await data(t);
    await t.over(`REAL.simV.holici.find(o=>o.holic_id===${hid}).barva==='${b0}'`, 'původní barva je zpět');
  } },
  { id: 'MAJ-PLATBY-04-read', puvodni: 'F20', nazev: 'Majitel vidí stav oznámení z banky a klíč pro ně smí vytvořit jen admin', async kroky(t) {
    await pp(t, MESIC, 'platby'); await t.P.cekejNa("PP.banka!==undefined", 20000, 'stav oznámení z banky');
    await t.over("!!PP.banka&&typeof PP.banka.klic==='boolean'", 'databáze vrátila stav příjmu oznámení');
    await t.krok('Řádek Oznámení z banky v Platbách', () => t.ukaz('[data-akce="ppKlic"]'));
    await t.over("[...document.querySelectorAll('.smena b')].some(e=>/Oznámení z banky|Bank notices/.test(e.textContent))", 'řádek je vidět');
    await t.over("!!document.querySelector('[data-akce=\"ppKlic\"]')===(JA.role==='admin')", 'klíč pro skript smí vytvořit jen admin');
    await t.over("PP.banka.klic||/není zapnutý|is off/.test(document.body.innerText)", 'bez klíče je napsáno, že příjem není zapnutý');
    const x = await t.P.js("const r=await SB.rpc('app_platby_z_banky',{p_klic:'spatny-klic-spatny-klic-spatny-klic-0000',p_platby:[]});return r.error?'odmítnuto':'POVOLENO'");
    if (x !== 'odmítnuto') throw new Error('Zápis platby se špatným klíčem prošel.');
  } },
  { id: 'MAJ-PLATBY-03-read', puvodni: 'F21', nazev: 'Majitel mění den splatnosti a částku tlačítky plus a minus a nic se samo neuloží', async kroky(t) {
    await pp(t, MESIC, 'ucet');
    const hod = id => t.P.js(`return document.querySelector('#${id}').value`), nastav = (id, v) => t.P.js(`document.querySelector('#${id}').value='${v}';return 1`);
    const klik = async (cil, k, n = 1) => { for (let i = 0; i < n; i++) { await t.P.klik(`[data-akce="krok"][data-cil="${cil}"][data-k="${k}"]`); await t.cekej(120); } };
    await t.over("document.querySelector('#ppSpl').disabled", 'účet pro platby je zamčený, dokud se neklikne na Upravit');
    await odemkni(t);
    const s0 = await hod('ppSpl');
    await nastav('ppSpl', 15); await klik('ppSpl', 1); await t.over("document.querySelector('#ppSpl').value==='16'", 'tlačítko +1 posune den splatnosti z 15 na 16');
    await klik('ppSpl', -1, 2); await t.over("document.querySelector('#ppSpl').value==='14'", 'tlačítko −1 posune den splatnosti zpět');
    await nastav('ppSpl', 28); await klik('ppSpl', 1); await t.over("document.querySelector('#ppSpl').value==='28'", 'den splatnosti nejde nad 28');
    await nastav('ppSpl', 1); await klik('ppSpl', -1); await t.over("document.querySelector('#ppSpl').value==='1'", 'den splatnosti nejde pod 1');
    await nastav('ppSpl', s0);
    await cast(t, 'platby');
    await nastav('ppCas', ''); await klik('ppCas', 1000); await klik('ppCas', 100, 2); await klik('ppCas', 10); await klik('ppCas', 1);
    await t.over("document.querySelector('#ppCas').value==='1211'", 'kroky 1000, 100, 10 a 1 složí částku 1211');
    await t.krok('Částka složená tlačítky', () => t.ukaz('#ppCasKroky'));
    await klik('ppCas', -100); await t.over("document.querySelector('#ppCas').value==='1111'", 'tlačítko −100 částku sníží');
    await t.P.vypln('#ppCas', 250); await klik('ppCas', 10); await t.over("document.querySelector('#ppCas').value==='260'", 'částku jde i napsat a tlačítkem upravit');
    await klik('ppCas', -1000); await t.over("document.querySelector('#ppCas').value==='0'", 'částka nejde pod nulu');
    await t.over("document.documentElement.scrollWidth<=innerWidth+1", 'stránka s tlačítky nepřetéká do šířky');
    await nastav('ppCas', '');
    await t.over(`((PP.data.udaje||{}).splat_den||15)===${+s0||15}`, 'nic se neuložilo – den splatnosti v datech je beze změny');
  } },
  { id: 'MAJ-POHLED-04-read', puvodni: 'X17', nazev: 'Majitel vidí v náhledu za holiče jeho průběžný nájem', async kroky(t) {
    await t.nacti(''); await t.P.cekejNa("JA.stav==='ok'", 20000, 'přihlášení');
    await t.P.js("role='holic';tab='najemh';vykresli();return 1"); await t.P.cekejNa("NH.stav==='ok'", 20000, 'načtení nájmu');
    await t.P.js("const x=(NH.data.holici||[]).find(h=>h.id!==JA.holic_id);NH.hid=x?x.id:null;NH.stav='';NH.data=null;vykresli();return 1"); await t.P.cekejNa("NH.stav==='ok'", 20000, 'načtení nájmu vybraného holiče');
    await t.over("NH.data.nahled===true&&Array.isArray(NH.data.prubezne)", 'správa dostane průběžný nájem vybraného holiče');
    await t.over("!!document.querySelector('#nhPrub')===(NH.data.prubezne.length>0)&&NH.data.prubezne.every(q=>!NH.data.predpisy.some(p=>String(p.mesic)===String(q.mesic)))", 'karta je vidět, když je co ukázat, a jen za měsíce bez předpisu');
    await t.P.js("NH.hid=null;NH.stav='';NH.data=null;return 1");
  } },
  { id: 'MAJ-DOTAZ-01-read', puvodni: 'X19', nazev: 'Majitel otevře Dotaz k aplikaci a prázdný dotaz neodešle', async kroky(t) {
    await t.nacti(''); await t.P.cekejNa("JA.stav==='ok'", 20000, 'přihlášení'); await t.cekej(600); await doSpravy(t); await t.cekej(600);
    await t.over("!!document.querySelector('#pripKarta [data-akce=\"pripOtevri\"]')", 'na úvodní obrazovce správy je tlačítko Dotaz k aplikaci');
    await t.P.klik('#pripKarta [data-akce="pripOtevri"]'); await t.cekej(400);
    await t.over("document.querySelector('#dlg').open&&!!document.querySelector('#pripText')&&/na jazyk|come to you/.test(document.querySelector('#pripNap').textContent)", 'otevře se okno s polem na text a s nápovědou, že není třeba přesně formulovat');
    await t.over("!!document.querySelector('#pripMic')===!!(window.SpeechRecognition||window.webkitSpeechRecognition)&&(!!document.querySelector('#pripMic')||!!document.querySelector('#pripBezMic'))", 'je tlačítko diktování, nebo vysvětlení, že ho prohlížeč neumí');
    await t.krok('Okno připomínky', () => t.nahoru());
    await t.P.klik('#dlg [data-akce="pripOdesli"]'); await t.cekej(300);
    await t.over("document.querySelector('#dlg').open&&document.querySelector('#pripStav').textContent.length>5", 'prázdnou připomínku okno neodešle a řekne proč');
    await t.P.js("document.querySelector('#pripText').value='zkouška, neodesílá se';return 1");
    await t.P.klik('#dlg [data-akce="pripZavri"]'); await t.cekej(300);
    await t.over("!document.querySelector('#dlg').open", 'Zrušit okno zavře bez odeslání');
    await t.P.js("tab=role==='holic'?(holicStart()==='domu'?'tydny':'volne'):'zadosti';vykresli();return 1"); await t.cekej(300);
    await t.over("!document.querySelector('#pripKarta')", 'na dalších obrazovkách tlačítko není');
    await t.over("document.documentElement.scrollWidth<=innerWidth+1", 'stránka nepřetéká do šířky');
  } },
  { id: 'ADM-HISTORIE-01-read', puvodni: 'X21', nazev: 'Admin vidí v Nastavení Historii se souhrnem, filtrem a lidsky pojmenovanými akcemi', async kroky(t) {
    await jen(t, "JA.role==='admin'", 'Testy admina běží jen v Kabinetu pod účtem admina (Keksa 13. 12. 2026) – v Kabinetu je testovací holič č. 47 po dobu testů dočasně admin (testy/sql/90_role.sql).');
    await t.nacti(''); await t.P.cekejNa("JA.stav==='ok'", 20000, 'přihlášení'); await data(t);
    await t.P.js("role='majitel';tab='nastaveni';vykresli();return 1"); await t.cekej(600);
    await t.over("!!document.querySelector('#logOdkaz [data-tab=\"log\"]')", 'admin má v Nastavení odkaz na Historii');
    await t.P.klik('#logOdkaz [data-tab="log"]'); await t.P.cekejNa("LG.stav==='ok'", 20000, 'načtení logu');
    await t.over("tab==='log'&&!!document.querySelector('#logSouhrn')&&!!document.querySelector('#logTab,#logPrazdno')&&!!document.querySelector('#logZapis')&&document.querySelector('#logZapis').checked===(JA.log_zapis!==false)&&!!document.querySelector('#logVypnuto')===(JA.log_zapis===false)", 'Historie ukazuje souhrn a záznamy');
    await t.krok('Historie (log)', () => t.nahoru());
    await t.P.js("document.querySelector('#logUroven').value='1';return 1"); await t.P.klik('#logFiltr [data-akce="logHledej"]'); await t.P.cekejNa("LG.stav==='ok'", 20000, 'filtr');
    await t.over("LG.f.uroven==='1'&&LG.data.radky.every(r=>r.uroven===1)", 'filtr podle úrovně vrací jen změny dat');
    await t.over("[...document.querySelectorAll('#logTab td.lgA')].every(td=>!['.pridat','.zmenit','.smazat','app_'].some(x=>td.textContent.includes(x)))", 'akce jsou pojmenované lidsky, ne názvem z databáze');
    await t.over("logSkupiny([{transakce:5},{transakce:5},{transakce:null},{transakce:6}]).length===3&&logNazevSkupiny([{volani:'app_uvolni'}])!=='app_uvolni'&&logNazev({akce:'predpis.pridat'}).indexOf('predpis')<0", 'řádky jedné události se spojí a pojmenují');
    await t.over("document.documentElement.scrollWidth<=innerWidth+1", 'stránka nepřetéká do šířky');
    await t.P.js("LG.f={uroven:'',holic:'',akce:'',od:'',do:''};LG.stav='';LG.data=null;role='majitel';tab=spravaStart();vykresli();return 1");
  } },
  { id: 'MAJ-ZPRAVY-01-read', puvodni: 'X23', nazev: 'Majitel vidí dlaždici Zprávy, může psát holičům a zprávu bez adresáta neodešle', async kroky(t) {
    await t.nacti(''); await t.P.cekejNa("JA.stav==='ok'&&ZP.nove", 20000, 'přihlášení a počet nových zpráv'); await data(t); await t.cekej(400);
    await doSpravy(t);
    await t.over("tab==='uvod'&&!!document.querySelector('#uvodDl .dl[data-tab=\"zpravy\"]')", 'na úvodní stránce správy je dlaždice Zprávy');
    await t.P.klik('#uvodDl .dl[data-tab="zpravy"]'); await t.P.cekejNa("tab==='zpravy'&&ZP.stav==='ok'&&!!document.querySelector('#zpPis')", 20000, 'načtení zpráv'); await t.P.klik('#zpPis'); await t.P.cekejNa("!!document.querySelector('#zpKomu')", 5000, 'obrazovka nové zprávy');
    await t.over("role==='majitel'&&['vsichni'].every(v=>[...document.querySelectorAll('#zpKomu input')].some(o=>o.value===v))", 'správa zůstane ve správě a může psát všem holičům i vedení');
    await t.krok('Panel Zprávy ve správě');
    await t.P.klik('[data-akce="zpOdesli"]'); await t.cekej(300);
    await t.over("!!document.querySelector('#zpChyba')", 'bez adresáta se zpráva neodešle');
    await t.P.klik('#lista [data-l="uvod"]'); await t.cekej(400);
    await t.over("role==='majitel'&&tab==='uvod'", 'tlačítko zpět vede na úvodní stránku správy');
    await t.P.js("POHLED={id:47,jmeno:'Testovací majitel'};role='holic';tab='zpravy';vykresli();return 1"); await t.cekej(300);
    await t.over("!document.querySelector('#zpKomu')&&/soukromé|private/.test(document.querySelector('#obsah').textContent)", 'v náhledu za holiče se zprávy neukazují');
    await t.P.js("pohledNastav(null);role='majitel';tab='uvod';vykresli();return 1");
  } },
  { id: 'ADM-UVOD-01-read', puvodni: 'X25', nazev: 'Admin se z úvodní stránky podívá jako Majitel, Provozní a Holič a otevře dlaždici Admin', async kroky(t) {
    await t.nacti(''); await t.P.cekejNa("JA.stav==='ok'", 20000, 'přihlášení'); await data(t); await t.cekej(400);
    if ((await t.P.js("return JA.role")) !== 'admin') t.preskoc('Testy admina běží jen v Kabinetu pod účtem admina (Keksa 13. 12. 2026) – v Kabinetu je testovací holič č. 47 po dobu testů dočasně admin (testy/sql/90_role.sql).');
    await t.P.klik('#navRezim [data-r="majitel"],#listaRezim[data-r="majitel"]'); await t.cekej(500);
    await t.over("tab==='uvod'&&document.querySelectorAll('#adminJako .dl').length===3&&document.querySelectorAll('#adminDl .dl').length===1&&!document.querySelector('#uvodDl')", 'úvod admina: tři dlaždice Podívat se jako a dlaždice Admin');
    await t.over("!document.querySelector('#adminStav')&&!document.querySelector('#dbUlozeno')&&!/Kč|CZK/.test(document.querySelector('#obsah').textContent)", 'stav systému ani částky na úvodní stránce nejsou');
    await t.krok('Úvodní stránka admina', () => t.nahoru());
    await t.P.klik('#adminJako [data-akce="jako"][data-r="majitel"]'); await t.cekej(500);
    await t.over("JAKO==='majitel'&&!!document.querySelector('#jakoPruh')&&document.querySelectorAll('#uvodDl .dl').length===4&&!document.querySelector('[data-tab=\"admin\"]')", 'Majitel: pruh pohledu a úvodní stránka majitele bez dlaždice Admin');
    await t.krok('Podívat se jako Majitel', () => t.nahoru());
    await t.P.klik('[data-akce="jakoKonec"]'); await t.cekej(400);
    await t.over("JAKO===null&&tab==='uvod'&&!!document.querySelector('#adminJako')", 'Zpět na úvod admina');
    await t.P.klik('#adminJako [data-akce="jako"][data-r="odpovedny"]'); await data(t); await t.cekej(500);
    await t.over("JAKO==='odpovedny'&&tab==='uvod'&&!!document.querySelector('#uvodDl')&&!!document.querySelector('#jakoPruh')&&!document.querySelector('#nav [data-tab=\"predpisy\"],#nav [data-tab=\"nastaveni\"],#uvodDl [data-tab=\"predpisy\"],#uvodDl [data-tab=\"nastaveni\"]')", 'Provozní: úvod z dlaždic (od 13. 12. 2026), bez Předpisů a Nastavení (Pohled holiče provozní smí od 12. 12. 2026)');
    await t.krok('Podívat se jako Provozní', () => t.nahoru());
    await t.P.klik('[data-akce="jakoKonec"]'); await t.cekej(400);
    await t.P.klik('#adminJako [data-akce="pohled"]'); await t.P.cekejNa("!!document.querySelector('#pohledHid')", 20000, 'seznam holičů');
    await t.krok('Podívat se jako Holič – výběr');
    await t.P.js("document.querySelector('#dlg').close();return 1"); await t.cekej(300);
    await t.P.klik('#adminDl .dl[data-tab="admin"]'); await t.cekej(400);
    await t.over("tab==='admin'&&document.querySelectorAll('#adminStr .dl').length===7&&!!document.querySelector('#adminStav')&&!!document.querySelector('#navDomu')", 'Admin: uživatelé a role, oznámení z banky, historie, dotazy k aplikaci, zkušební fáze 3, firmy a provozovny, převod z Reservanta a stav systému');
    await t.krok('Dlaždice Admin – nastavení systému', null, { cela: true });
    await t.P.klik('#adminStr .dl[data-tab="log"]'); await t.cekej(600);
    await t.over("tab==='log'&&document.querySelector('#navDomu').dataset.tab==='admin'", 'Historie se otevře a zpět vede na Admin');
    await t.P.klik('#navDomu'); await t.cekej(300); await t.P.klik('#navDomu'); await t.cekej(300);
    await t.over("tab==='uvod'&&!!document.querySelector('#adminJako')", 'Domů vrátí na úvod admina');
  } },
  { id: 'MAJ-NASTAVENI-03-read', puvodni: 'X26', nazev: 'Majitel odemkne nastavení, vidí přehled změn bylo → bude a změny zahodí', async kroky(t) {
    await tab(t, 'nastaveni'); const p0 = await t.P.js('return D.blokPevna'), u0 = await t.P.js('return DB.ulozeno.nast');
    await t.over("!!document.querySelector('#zamekPruh [data-akce=\"zamekOdemkni\"]')&&[...document.querySelectorAll('#obsah [data-par],#obsah [data-krn],#obsah [data-krr],#obsah [data-parc]')].every(e=>e.disabled)", 'Nastavení je zamčené, pole jsou jen ke čtení');
    await t.krok('Zamčené nastavení', () => t.nahoru());
    await cast(t, 'kresla'); await t.krok('Křesla po provozovnách', () => t.ukaz('#kresla tr.sek'));
    await cast(t, 'cena'); await odemkni(t);
    await t.over("ZAMEK.nast&&!document.querySelector('[data-par=\"blokPevna\"]').disabled&&!!document.querySelector('[data-akce=\"zamekUloz\"]')", 'po Upravit jdou pole měnit');
    await t.P.vypln('[data-par="blokPevna"]', p0 + 1); await t.cekej(1500);
    await t.over(`D.blokPevna===${p0 + 1}&&DB.ulozeno.nast===${JSON.stringify(u0)}&&/: 1/.test(document.querySelector('#zamekPocet').textContent)`, 'změna čeká, do databáze se sama neuložila');
    await t.krok('Odemčeno, jedna neuložená změna', () => t.nahoru());
    await t.P.js("role='majitel';tab='rozpis';vykresli();return 1"); await t.cekej(400);
    await t.over("tab==='nastaveni'&&ZAMEK.nast", 's neuloženou změnou nejde odejít jinam');
    await t.P.klik('[data-akce="zamekUloz"]'); await t.P.cekejNa("!!document.querySelector('#zamekPrehled')", 10000, 'přehled bylo → bude');
    await t.over(`document.querySelectorAll('#zamekPrehled tr').length===2&&document.querySelector('#zamekPrehled').textContent.includes('${p0}')&&document.querySelector('#zamekPrehled').textContent.includes('${p0 + 1}')&&document.querySelector('#zamekPrehled').textContent.includes('→')`, 'přehled ukazuje bylo → bude');
    await t.krok('Přehled bylo → bude před uložením');
    await t.P.klik('#dlg [data-akce="zavri"]'); await t.cekej(300);
    await t.P.klik('[data-akce="zamekZahod"]'); await t.cekej(500);
    await t.over(`D.blokPevna===${p0}&&!ZAMEK.nast&&DB.ulozeno.nast===${JSON.stringify(u0)}&&document.querySelector('[data-par="blokPevna"]').disabled`, 'Zahodit vrátí původní cenu a znovu zamkne; nic se neuložilo');
    await tab(t, 'prednost');
    await t.over("!!document.querySelector('#zamekPruh')&&[...document.querySelectorAll('select[data-tom]')].every(e=>e.disabled)", 'Přednost je zamčená');
    await t.krok('Zamčená přednost', () => t.nahoru());
  } },
  { id: 'MAJ-NASTAVENI-04-read', puvodni: 'X30', nazev: 'Majitel mění ceny tlačítky, vidí přehled příjmů z práce a změny zahodí', async kroky(t) {
    await tab(t, 'nastaveni'); await cast(t, 'cena'); const p0 = await t.P.js('return D.blokPevna'), v0 = await t.P.js('return D.vyhrCena'), u0 = await t.P.js('return DB.ulozeno.nast');
    await t.over("document.querySelectorAll('[data-akce=\"parKrok\"][data-par=\"blokPevna\"]').length===4&&document.querySelectorAll('[data-akce=\"parKrok\"][data-par=\"vyhrCena\"]').length===4&&[...document.querySelectorAll('[data-akce=\"parKrok\"]')].every(e=>e.disabled)", 'cena hodiny i paušál mají tlačítka; v zamčeném nastavení jsou vypnutá');
    await odemkni(t);
    await t.P.klik('[data-akce="parKrok"][data-par="blokPevna"][data-k="5"]'); await t.cekej(300);
    await cast(t, 'kresla');   // pevná cena výhradního křesla je v části 3. Křesla
    await t.P.klik('[data-akce="parKrok"][data-par="vyhrCena"][data-k="-100"]'); await t.cekej(300);
    await t.over(`D.blokPevna===${p0 + 5}&&D.vyhrCena===${v0 - 100}&&DB.ulozeno.nast===${JSON.stringify(u0)}&&/: 2/.test(document.querySelector('#zamekPocet').textContent)`, 'tlačítka změní cenu hodiny a paušál; do databáze se nic samo neuložilo');
    await t.krok('Ceny tlačítky v odemčeném nastavení', () => t.ukaz('[data-par="blokPevna"]'));
    await t.P.klik('[data-akce="zamekZahod"]'); await t.cekej(500);
    await t.over(`D.blokPevna===${p0}&&D.vyhrCena===${v0}&&!ZAMEK.nast&&DB.ulozeno.nast===${JSON.stringify(u0)}`, 'Zahodit vrátí původní ceny');
    await t.P.js("JAKO=null;role='majitel';tab='sprava';vykresli();return 1"); await t.cekej(300);
    await t.P.klik('#spravaDl .dl[data-tab="prijmyp"]'); await t.P.cekejNa("tab==='prijmyp'&&PRP.stav==='ok'&&!!document.querySelector('#prpKarta')", 20000, 'přehled příjmů z práce');
    await t.over("!!document.querySelector('#prpMesic')&&(!!document.querySelector('#prpTab')||!!document.querySelector('#prpDl')||!!document.querySelector('#prpNic'))&&(!TEL||!!document.querySelector('#prpMes .vt.vyb'))", 'přehled má výběr měsíce (na telefonu dlaždice měsíců) a holiče v tabulce nebo dlaždicích, nebo větu, že v měsíci nic není');
    await t.over("!document.querySelector('#prpKarta').textContent.includes('CZ')||jazyk==='en'", 'v přehledu nejsou čísla účtů');
    await t.krok('Přehled příjmů z práce pro majitele', () => t.nahoru());
    await t.P.js("JAKO=null;role='majitel';tab='admin';vykresli();return 1"); await t.cekej(300);
    if (await t.P.js("return rl()==='admin'")) {
      await t.P.klik('#adminStr .dl[data-tab="dotazy"]'); await t.P.cekejNa("tab==='dotazy'&&DT.stav==='ok'&&!!document.querySelector('#dtKarta')", 20000, 'Dotazy k aplikaci');
      await t.over("!!document.querySelector('#dtPocet')&&(document.querySelectorAll('.dt-d').length>0||!!document.querySelector('#dtNic'))", 'admin vidí dotazy, nebo větu, že žádný není');
      await t.over("!document.querySelector('#obsah').textContent.includes('@')", 'e-mail pisatele se neukazuje');
      await t.krok('Dotazy k aplikaci pro admina', () => t.nahoru());
    }
    await t.P.klik('#kdoJsem [data-akce="jaOdhlasit"]'); await t.cekej(300);
    await t.over("!!document.querySelector('#odhlOkno')&&document.querySelectorAll('#odhlOkno [data-akce=\"jaOdhlasitOk\"]').length===2", 'Odhlásit se ptá: jen tady, nebo na všech zařízeních');
    await t.P.klik('#odhlOkno [data-akce="zavri"]'); await t.cekej(300);
    await t.over("JA.stav==='ok'", 'test se neodhlásil');
  } },
  { id: 'ADM-VZHLED-01-read', puvodni: 'X31', nazev: 'Admin vidí, kdo má nový vzhled, a změnu výběru zahodí', async kroky(t) {
    await t.P.js("JAKO=null;POHLED=null;role='majitel';tab='admin';VZ.data=null;vykresli();return 1"); await t.cekej(300);
    if (!(await t.P.js("return JA.role==='admin'"))) t.preskoc('Testy admina běží jen v Kabinetu pod účtem admina (Keksa 13. 12. 2026) – v Kabinetu je testovací holič č. 47 po dobu testů dočasně admin (testy/sql/90_role.sql).');
    const puv = await t.P.js("return JSON.stringify(JA.casti)");
    await t.over("!!document.querySelector('#vzKarta')&&document.querySelectorAll('#vzKarta .vzSel').length===2&&document.querySelector('#vzKarta [data-akce=\"vzUloz\"]').disabled", 'admin má kartu se dvěma částmi (zákazníky řídí vypínač fáze 3); bez změny nejde uložit');
    await t.krok('Admin: kdo vidí nový vzhled', () => t.ukaz('#vzKarta'));
    await t.P.js("const e=document.querySelector('.vzSel[data-k=\"vzhled\"]');e.value='vybrani';e.dispatchEvent(new Event('change',{bubbles:true}));return 1");
    await t.P.cekejNa("!!VZ.holici&&document.querySelectorAll('.vz-h[data-k=\"vzhled\"] .vzH').length>1", 20000, 'seznam holičů k výběru');
    await t.over("!document.querySelector('#vzKarta [data-akce=\"vzUloz\"]').disabled&&!!document.querySelector('#vzKarta [data-akce=\"vzZahod\"]')", 'po změně jde uložit nebo zahodit');
    await t.krok('Admin: vybraní holiči', () => t.ukaz('#vzKarta'));
    await t.P.klik('#vzKarta [data-akce="vzZahod"]'); await t.cekej(300);
    await t.over("JSON.stringify(JA.casti)===" + JSON.stringify(puv) + "&&document.querySelector('.vzSel[data-k=\"vzhled\"]').value===JA.casti.vzhled.rezim", 'Zahodit vrátí stav z databáze; nic se neuložilo');
    // náhled skutečného holiče s novým vzhledem: nastavení se změní jen v tomto prohlížeči, do databáze nejde
    const h = await t.P.js("return (VZ.holici||[]).find(x=>+x.id!==47)||null"); if (!h) throw new Error('V seznamu není žádný další holič.');
    await t.P.js("JA.casti={vzhled:{rezim:'vsichni',holici:[]},prijmy:{rezim:'test',holici:[]},zakaznici:{rezim:'test',holici:[]}};pohledNastav({id:" + h.id + ",jmeno:" + JSON.stringify(h.jmeno) + "});return 1");
    await t.P.cekejNa("tab==='domu'&&MOJE.stav!==''&&MOJE.stav!=='nacitam'&&!!document.querySelector('#domuDl')", 20000, 'úvodní stránka holiče v náhledu');
    await t.over("!!document.querySelector('#domuDl .dl[data-tab=\"najemh\"]')&&!document.querySelector('#domuDl .dl[data-tab=\"love\"]')", 'bez Příjmů z práce vede dlaždice Love rovnou na Nájem');
    await t.over("!document.querySelector('#domuDen [data-akce=\"stZrus\"]')&&!document.querySelector('#domuDen [data-akce=\"pjOtevri\"]')", 'skutečný holič nemá v Můj den platbu ani zrušení střihu');
    await t.krok('Skutečný holič s novým vzhledem: úvodní stránka', () => t.nahoru());
    for (const k of ['tydny', 'volne', 'najemh', 'ostatni', 'kalendar', 'zpravy']) {
      await t.P.js("role='holic';tab='" + k + "';vykresli();return 1"); await t.cekej(1500);
      await t.over("tab==='" + k + "'&&document.querySelector('#obsah').textContent.trim().length>20", 'obrazovka ' + k + ' se v náhledu vykreslí'); }
    await t.P.js("role='holic';tab='ostatni';vykresli();return 1"); await t.cekej(300);
    await t.over("!document.querySelector('#ostatniDl [data-tab=\"emaily\"]')&&!!document.querySelector('#ostatniDl [data-tab=\"prani\"]')", 'pod Ostatní nejsou E-maily zákazníkům, Chci stříhat ano');
    await t.P.js("role='holic';tab='emaily';vykresli();return 1"); await t.cekej(300);
    await t.over("tab==='domu'", 'na vypnutou obrazovku se nejde dostat ani adresou');
    // všichni ostatní holiči: úvodní stránka a nájem se v náhledu vykreslí bez chyby
    const vsichni = await t.P.js("return (VZ.holici||[]).filter(x=>+x.id!==47).map(x=>x.id)"); const spatne = [];
    for (const id of vsichni) { await t.P.js("pohledNastav({id:" + id + ",jmeno:'holič " + id + "'});return 1");
      try { await t.P.cekejNa("tab==='domu'&&MOJE.stav!==''&&MOJE.stav!=='nacitam'", 20000, 'Můj den holiče ' + id); } catch (e) { spatne.push(id + ' domů nenačteno'); continue; }
      if (await t.P.js("return !document.querySelector('#domuDl')||[...document.querySelectorAll('#obsah .chyba')].some(e=>e.textContent.trim())")) spatne.push(id + ' domů');
      await t.P.js("role='holic';tab='najemh';vykresli();return 1");
      try { await t.P.cekejNa("NH.stav!==''&&NH.stav!=='nacitam'", 20000, 'nájem holiče ' + id); } catch (e) { spatne.push(id + ' nájem nenačten'); continue; }
      if (await t.P.js("return NH.stav==='chyba'||document.querySelector('#obsah').textContent.trim().length<20")) spatne.push(id + ' nájem'); }
    await t.over(JSON.stringify(spatne.length === 0), 'náhled všech ' + vsichni.length + ' dalších holičů: úvodní stránka i nájem se vykreslí bez chyby' + (spatne.length ? ' – NEPROŠLO: ' + spatne.join(', ') : ''));
    await t.P.js("JA.casti=" + puv + ";pohledNastav(null);VZ.data=null;return 1"); await t.cekej(500);
    await t.over("JSON.stringify(JA.casti)===" + JSON.stringify(puv) + "&&!POHLED", 'náhled skončil a nastavení v prohlížeči je zpět');
  } },
  { id: 'MAJ-POHLED-05-read', puvodni: 'X32', nazev: 'Majitel v náhledu za holiče nevidí u nikoho tlačítko Platba ani zrušení střihu', async kroky(t) {
    await t.P.js("JAKO=null;POHLED=null;role='majitel';tab='admin';VZ.data=null;vykresli();return 1"); await t.cekej(300);
    if (!(await t.P.js("return JA.role==='admin'"))) t.preskoc('Testy admina běží jen v Kabinetu pod účtem admina (Keksa 13. 12. 2026) – v Kabinetu je testovací holič č. 47 po dobu testů dočasně admin (testy/sql/90_role.sql).');
    await t.P.js("vzHolici();return 1"); await t.P.cekejNa("!!VZ.holici&&VZ.holici.length>1", 20000, 'seznam holičů');
    const vsichni = await t.P.js("return VZ.holici.filter(x=>+x.id!==47).map(x=>x.id)"); const stav = []; let snimku = 0;
    const zk = await t.P.js("return VZ.holici.filter(x=>/^(Testovací |Zkušební)/.test(x.jmeno)).map(x=>+x.id)");   // zkušební holiči 2–4 (9. 12. 2026): zkušební střihy mají jen oni
    for (const id of vsichni) { await t.P.js("pohledNastav({id:" + id + ",jmeno:'holič " + id + "'});return 1");
      try { await t.P.cekejNa("tab==='domu'&&MOJE.stav!==''&&MOJE.stav!=='nacitam'", 20000, 'Můj den holiče ' + id); } catch (e) { stav.push({ id, chyba: 'nenačteno' }); continue; }
      await t.P.js("DOMU.den=0;DOMU.tyden=true;vykresli();if(!document.querySelector('#obsah .smena.zak')){DOMU.den=7;vykresli()}return 1"); await t.cekej(250);   // zkušební holiči 2–4 mají první střihy až příští týden   // Můj den ukazuje jeden den; zkušební střihy jsou v celém týdnu
      // od webu 20261217g je týden mřížka bez štítku a bez tlačítek – štítek „zkušební data“ a tlačítka jsou jen v zobrazení dne, proto se test přepne i na den se zkušebním střihem
      const x = await t.P.js("const z=(MOJE.strihy||[]).filter(x=>x.zkusebni),po=x=>Math.round((Date.parse(x.d+'T12:00:00')-new Date().setHours(12,0,0,0))/864e5),TL='#obsah [data-akce=\"stZrus\"],#obsah [data-akce=\"pjOtevri\"],#obsah [data-akce=\"predP\"]';const radku=document.querySelectorAll('#obsah .smena.zak').length;let tl=document.querySelectorAll(TL).length,stitek=0;const b=z.filter(x=>po(x)>=0).sort((p,q)=>po(p)-po(q))[0];if(b){DOMU.tyden=false;DOMU.den=po(b);DOMU.otev=null;vykresli();stitek=document.querySelectorAll('#obsah .domu-z .stitek').length;document.querySelectorAll('#obsah .smena.zak.dz').forEach(e=>e.classList.add('ot'));tl+=document.querySelectorAll(TL).length}else stitek=-1;return {strihu:z.length,radku,stitek,tl,chyba:[...document.querySelectorAll('#obsah .chyba')].map(e=>e.textContent.trim()).filter(Boolean).join('; ')}");
      stav.push({ id, ...x });
      if (x.radku && snimku < 2) { snimku++; await t.krok('Zkušební holič v náhledu: Můj den (' + snimku + ')', () => t.nahoru(), { cela: true }); } }
    const se = stav.filter(x => x.strihu > 0);
    await t.over(JSON.stringify(stav.every(x => !x.chyba)), 'náhled všech ' + vsichni.length + ' dalších holičů se načte bez chyby' + (stav.some(x => x.chyba) ? ' – NEPROŠLO: ' + stav.filter(x => x.chyba).map(x => x.id + ' ' + x.chyba).join(', ') : ''));
    // od 12. 12. 2026 mají zkušební střihy všichni holiči (Keksa: majitel a provozní mají vidět Můj den s obsahem) – jen se zapíše, kolik jich je
    await t.over(JSON.stringify(se.length > 0), 'zkušební střihy jsou u ' + se.length + ' holičů (z toho zkušebních ' + se.filter(x => zk.includes(+x.id)).length + ')');
    await t.over(JSON.stringify(se.every(x => x.radku > 0 && x.stitek !== 0)), 'každý z nich vidí v Můj den (celý týden) zákazníky se štítkem zkušební data' + (se.some(x => !(x.radku > 0 && x.stitek !== 0)) ? ' – NEPROŠLO: ' + se.filter(x => !(x.radku > 0 && x.stitek !== 0)).map(x => x.id + ' (' + x.strihu + '/' + x.radku + ')').join(', ') : ''));
    await t.over(JSON.stringify(stav.every(x => !x.tl)), 'v náhledu nikdo nemá tlačítko Platba ani zrušení střihu');
    await t.P.js("DOMU.tyden=false;DOMU.den=0;pohledNastav(null);return 1"); await t.cekej(400);
    await t.over("!POHLED", 'náhled skončil');
  } },
  { id: 'ADM-FIRMY-01-read', puvodni: 'X37', nazev: 'Admin vidí seznam firem s provozovnami a formulář nové franšízy', async kroky(t) {
    await t.P.js("JAKO=null;POHLED=null;role='majitel';tab='admin';vykresli();return 1"); await t.cekej(300);
    if (!(await t.P.js("return JA.role==='admin'"))) t.preskoc('Testy admina běží jen v Kabinetu pod účtem admina (Keksa 13. 12. 2026) – v Kabinetu je testovací holič č. 47 po dobu testů dočasně admin (testy/sql/90_role.sql).');
    await t.over("!!document.querySelector('#adminStr .dl[data-tab=\"fransizy\"]')", 'admin má dlaždici Firmy a provozovny');
    await t.P.klik('#adminStr .dl[data-tab="fransizy"]'); await t.P.cekejNa("tab==='fransizy'&&FR.stav==='ok'&&!!document.querySelector('#frNova')", 20000, 'načtení firem');
    await t.over("FR.data.length>=3&&document.querySelectorAll('[data-frf]').length===FR.data.length&&document.querySelectorAll('.frP').length===FR.data.reduce((a,f)=>a+f.provozovny.length,0)", 'každá firma má kartu a každá provozovna řádek k úpravě');
    await t.over("(()=>{const p=FR.data.flatMap(f=>f.provozovny),m=p.find(x=>x.zkratka==='MA'),n=p.find(x=>x.zkratka==='NA'),z=p.find(x=>x.zkratka==='ZV');return m&&m.od===8&&m.do===20&&m.kresel===3&&n.od===7&&n.do===20&&n.kresel===3&&z.do===20&&+document.querySelector('#frO-'+m.id).value===8&&+document.querySelector('#frD-'+m.id).value===20&&document.querySelector('#frZ-'+m.id).value==='MA'})()", 'Masna 8–20 a Naproti 7–20 se třemi křesly, hodnoty jsou předvyplněné v polích');
    await t.over("['frNazev','frProv','frZk','frAdr','frOd','frDo','frKresel','frMail'].every(i=>!!document.querySelector('#'+i))&&+document.querySelector('#frKresel').value===3&&!!document.querySelector('[data-akce=\"frZaloz\"]')", 'formulář nové franšízy má všechna pole (test nic nezakládá)');
    await t.over("!document.querySelector('#obsah').innerText.includes('@')", 'na obrazovce nejsou e-maily');
    await t.krok('Firmy a provozovny', () => t.nahoru(), { cela: true });
    await t.krok('Formulář nové franšízy', () => t.ukaz('#frNova'));
  } },
  { id: 'ADM-FIRMY-02-write_nosave', puvodni: 'X36', nazev: 'Admin přepne na jinou firmu, vidí jen její data a přepne zpět', async kroky(t) {
    await t.P.js("JAKO=null;POHLED=null;role='majitel';tab='admin';vykresli();return 1"); await t.cekej(300);
    if (!(await t.P.js("return JA.role==='admin'"))) t.preskoc('Testy admina běží jen v Kabinetu pod účtem admina (Keksa 13. 12. 2026) – v Kabinetu je testovací holič č. 47 po dobu testů dočasně admin (testy/sql/90_role.sql).');
    const prepni = async f => { await t.P.js(`const r=await SB.rpc('app_firma_vyber',{p_firma_id:${f}});if(r.error)throw new Error(r.error.message);location.reload();return 1`);
      await t.cekej(2500); await t.P.cekejNa(`typeof JA!=='undefined'&&JA.firma&&JA.firma.id===${f}&&typeof REAL!=='undefined'&&!!REAL&&!!DB&&!!DB.ulozeno&&D.kresla.length>0`, 60000, 'načtení dat firmy ' + f).catch(async e => { throw new Error(e.message + ' · stav: ' + await t.P.js("return JSON.stringify({firma:typeof JA!=='undefined'&&JA.firma,real:typeof REAL!=='undefined'&&!!REAL,chyba:typeof REAL_CHYBA!=='undefined'?REAL_CHYBA:null,db:typeof DB!=='undefined'&&!!DB&&!!DB.ulozeno,kresel:typeof D!=='undefined'&&D.kresla?D.kresla.length:null,role:typeof role!=='undefined'?role:null,tab:typeof tab!=='undefined'?tab:null,hash:location.hash})")); }); await t.cekej(800); };
    if (await t.P.js('return JA.firma.id!==1')) await prepni(1);
    try {
      await prepni(2);
      await t.over("!REAL_CHYBA&&JA.firma.id===2&&+document.querySelector('#firmaSel').value===2", 'po přepnutí se data franšízy načtou bez chyby a v záhlaví je vybraná franšíza');
      await t.over("D.kresla.length===3&&D.kresla.every(k=>k.prov==='MA')&&PROVY().join()==='MA'", 'franšíza má jen svá tři křesla a obrazovky správy pracují jen s její provozovnou');
      await t.over("REAL.holici.every(h=>h.prov==='MA')&&!REAL.holici.some(h=>h.prov==='OP'||h.prov==='ZV')", 'mezi holiči není nikdo z Kabinetu');
      await t.over("(D.tydny||[]).every(x=>!x.db||!(x.db.smeny||[]).some(m=>m.prov==='OP'||m.prov==='ZV'))", 'v týdnech franšízy nejsou směny Kabinetu');
      await t.P.js("role='majitel';tab='admin';vykresli();return 1"); await t.cekej(300);
      await t.over("!document.querySelector('#adminStr [href*=\"prehledy/\"]')&&!document.querySelector('#adminStr [data-tab=\"predpisy\"]')&&!!document.querySelector('#adminStr [data-tab=\"faze3\"]')", 'Admin ve franšíze nenabízí Uživatele a role ani Oznámení z banky');
      await t.krok('Admin ve franšíze', () => t.nahoru());
      await t.P.js("tab='nastaveni';vykresli();return 1"); await t.P.cekejNa("!!document.querySelector('#krPocet')", 20000, 'počet křesel');
      await t.over("document.querySelectorAll('#krPocet [data-krplus]').length===1&&document.querySelector('#krPocet [data-krplus]').dataset.krplus==='MA'&&document.querySelector('#krPocet [data-krminus]').dataset.krminus==='MA3'", 'počet křesel jde měnit jen u provozovny franšízy (test neklikne)');
      await t.krok('Počet křesel franšízy', () => t.ukaz('#krPocet'));
      await t.P.js("tab='predpisy';vykresli();return 1"); await t.P.cekejNa("(PP.stav==='ok'&&!!PP.data&&!!document.querySelector('#ppUcetSpol,#ppUcet'))||PP.stav==='chyba'", 30000, 'předpisy franšízy'); await t.cekej(600);
      await t.over("PP.stav==='ok'&&!!document.querySelector('#ppUcet')&&!document.querySelector('#ppUcetSpol')&&!document.querySelector('#ppBanka')", 'Předpisy franšízy: vlastní účet pro platby (Keksa 13. 12. 2026), bez oznámení z banky');
      await t.over("(PP.data.radky||[]).length===0&&(PP.data.platby||[]).length===0", 'franšíza nevidí předpisy ani platby Kabinetu');
      await t.krok('Předpisy a platby franšízy', () => t.nahoru());
    } catch (e) { await prepni(1).catch(() => {}); throw e; }
    await prepni(1);
    await t.over("JA.firma.id===1&&D.kresla.length===10&&D.kresla.every(k=>k.prov==='OP'||k.prov==='ZV')", 'po návratu je zpět Kabinet holičů s deseti křesly');
    await t.P.js("tab='nastaveni';vykresli();return 1"); await t.P.cekejNa("!!document.querySelector('#krPocet')", 20000, 'počet křesel');
    await t.over("document.querySelectorAll('#krPocet [data-krplus]').length===2&&document.querySelector('#krPocet [data-krminus]')", 'Kabinet má počet křesel u obou provozoven');
  } },
  { id: 'ADM-FAZE3-01-read', puvodni: 'X34', nazev: 'Admin vidí zkušební fázi 3: zkušební čas, zkušební poštu a uvolněné termíny', async kroky(t) {
    await t.P.js("JAKO=null;POHLED=null;role='majitel';tab='admin';vykresli();return 1"); await t.cekej(300);
    if (!(await t.P.js("return JA.role==='admin'"))) t.preskoc('Testy admina běží jen v Kabinetu pod účtem admina (Keksa 13. 12. 2026) – v Kabinetu je testovací holič č. 47 po dobu testů dočasně admin (testy/sql/90_role.sql).');
    await t.over("!!document.querySelector('#adminStr .dl[data-tab=\"faze3\"]')", 'admin má dlaždici Zkušební fáze 3');
    await t.P.klik('#adminStr .dl[data-tab="faze3"]'); await t.P.cekejNa("tab==='faze3'&&F3.stav==='ok'&&!!document.querySelector('#f3Karta')", 20000, 'načtení zkušební fáze 3');
    await t.over("document.querySelectorAll('#f3Posun button').length===7&&!!document.querySelector('[data-akce=\"f3Prip\"]')&&!!document.querySelector('#f3Ted b').textContent.trim()", 'je vidět zkušební čas, sedm tlačítek posunu a spuštění připomenutí');
    await t.over("!!document.querySelector('#f3Nab [data-akce=\"f3Nab\"]')&&!!F3.nab&&Array.isArray(F3.nab.seznam)&&(F3.nab.seznam.length>0||!!document.querySelector('#f3NabNic'))&&!/@/.test(document.querySelector('#f3Nab').textContent)", 'karta Slíbené nabídky termínů má tlačítko odeslání a seznam bez e-mailů (test neklikne)');
    await t.over("F3.data.ostra===false&&!!document.querySelector('#f3Uvol')&&!!document.querySelector('#f3Posta')", 'žádná firma nemá fázi 3 ostře; obrazovka má uvolněné termíny a zkušební poštu');
    // od 13. 12. 2026 jsou v seznamu i zkušební firmy („Zkušební …“, fáze 3 zkušebně); skutečné firmy jsou tři
    await t.over("(()=>{const R=F3.data.firmy.filter(f=>!/^Zkušební/.test(f.nazev));return R.length===3&&R[0].stav==='zkusebne'&&R.slice(1).every(f=>f.stav==='vypnuto')&&F3.data.firmy.filter(f=>/^Zkušební/.test(f.nazev)).every(f=>f.stav!=='ostre')&&document.querySelectorAll('#f3Firmy [data-akce=\"f3Stav\"]').length===3*F3.data.firmy.length&&document.querySelectorAll('#f3Firmy .f3K').length===4})()", 'fáze 3 po firmách: tři skutečné firmy (první zkušebně, franšízy vypnuto), zkušební firmy nikde ostře, kontrolní seznam o čtyřech bodech (test nic nepřepíná)');
    await t.over("!VZ_CASTI().some(c=>c[0]==='zakaznici')", 'přepínač vzhledu už část zákazníků nenabízí');
    await t.over("JA.firmy.filter(f=>!/^Zkušební/.test(f.nazev)).length===3&&document.querySelectorAll('#firmaSel option').length===JA.firmy.length&&+document.querySelector('#firmaSel').value===JA.firma.id&&JA.firma.id===1", 'admin má v záhlaví přepínač firem (tři skutečné a zkušební), vybraný je Kabinet holičů (test nepřepíná)');
    await t.over("(()=>{const fr=F3.data.firmy.filter(f=>!/^Zkušební/.test(f.nazev)).slice(1).map(f=>String(f.id)),c=[...document.querySelectorAll('#f3Firmy .f3S')].filter(c=>fr.includes(c.dataset.f));return c.length===2&&c.every(c=>!c.checked)})()", 'u obou skutečných franšíz je vypnuté zaškrtnutí, že majitel Kabinetu smí vidět jejich data');
    await t.over("document.querySelectorAll('#f3Posta details').length===F3.data.posta.length", 'každý e-mail ve zkušební poště jde rozbalit');
    await t.krok('Zkušební fáze 3', () => t.nahoru(), { cela: true });
    await t.over("!!document.querySelector('#navDomu')", 'zpět vede tlačítko na Admin');
    // profil holiče: další firma (jen čtení, nic se nezaškrtává)
    await t.P.js("tab='prednost';vykresli();return 1"); await t.P.cekejNa("!!document.querySelector('select[data-tom]')", 20000, 'tabulka Osobní přednost');
    await t.over("!!document.querySelector('#thFirmy')&&document.querySelectorAll('.hDF').length%document.querySelectorAll('select[data-tom]').length===0&&document.querySelectorAll('.hDF').length>=2*document.querySelectorAll('select[data-tom]').length&&document.querySelectorAll('.hDF:checked').length===1&&[...document.querySelectorAll('.hDF')].every(c=>!c.disabled)", 'u každého holiče jsou zaškrtávátka dvou dalších firem, zaškrtnuté je jedno (holič Naproti stříhá i v Kabinetu) a admin je smí měnit');
    await t.krok('Osobní přednost se sloupcem Stříhá i ve firmě', () => t.ukaz('#thFirmy'));
  } },
  { id: 'MAJ-UVOD-01-read', puvodni: 'X14', nazev: 'Majitel, který stříhá, přepíná mezi pohledem holiče a úvodní stránkou správy s dlaždicemi', async kroky(t) {
    await jen(t, STRIHA, 'případ čeká správce, který zároveň stříhá (má přepínač Holič / Správa)');
    await t.P.js("try{localStorage.removeItem('kh_rezim')}catch(e){}return 1"); await t.nacti(''); await t.P.cekejNa("JA.stav==='ok'", 20000, 'přihlášení'); await data(t); await t.cekej(400);
    await t.over("tab==='volba'&&[...document.querySelectorAll('#volbaDl .dl')].map(b=>b.dataset.r).join()==='holic,majitel'&&!document.querySelector('#navRezim')", 'správce, který stříhá, začíná na úvodu se dvěma dlaždicemi: Holič a jeho role');
    await t.krok('Po otevření: pohled holiče s přepínačem', () => t.nahoru());
    await doSpravy(t);
    await t.over("role==='majitel'&&tab==='uvod'&&[4,5].includes(document.querySelectorAll('#uvodDl .dl').length)&&document.querySelectorAll('#lista [data-l]').length===5&&!!document.querySelector('#lista [data-l=sprava]')", 'přepínač otevře přehled majitele se čtyřmi dlaždicemi (pátá přibude, když skončený týden není uzavřený) a lištou s položkou Správa');
    await t.over("!/Kč|CZK/.test(document.querySelector('#obsah').textContent)", 'na úvodní stránce správy nejsou částky');
    await t.krok('Úvodní stránka správy', () => t.nahoru());
    await t.P.klik('#uvodDl .dl[data-tab="rozpis"]'); await data(t); await t.cekej(500);
    await t.over("tab==='rozpis'&&!!document.querySelector('#lista [data-l=zadosti]')&&!document.querySelector('#navDomu')&&!document.querySelector('#parDl')", 'Rozpis má pod nadpisem dlaždici Uvolněná křesla a nahoře tlačítko Domů');
    await t.P.klik('#lista [data-l="zadosti"]'); await t.cekej(600); await t.over("tab==='zadosti'", 'Uvolněné směny jsou pod Rozpisem');
    await t.P.klik('#lista [data-l="uvod"]'); await t.cekej(400); await t.over("tab==='uvod'", 'Přehled v liště vrátí na úvodní stránku správy');
    await t.P.klik('#lista [data-l="sprava"]'); await t.cekej(400);
    await t.over("tab==='sprava'&&document.querySelectorAll('#spravaDl .dl').length===(KAB()?13:12)&&document.querySelectorAll('#spravaDl .sk-n').length===3", 'pod Správou je třináct dlaždic ve třech skupinách (franšíza dvanáct – bez Návratnosti zákazníků)');
    await t.krok('Dlaždice Správa', () => t.nahoru());
    const kab = await t.P.js('return KAB()');   // Návratnost zákazníků má jen Kabinet
    for (const k of ['predpisy', 'nastaveni', 'simulace', 'zajem', 'navrat', 'dovolena'].filter(k => kab || k !== 'navrat')) {
      await t.P.klik(`#spravaDl .dl[data-tab="${k}"]`); await t.cekej(700);
      await t.over(`tab==='${k}'&&!!document.querySelector('#navDomu[data-tab="sprava"]')`, 'dlaždice otevře obrazovku ' + k);
      if (k === 'nastaveni') await t.over("!!document.querySelector('#parDl [data-tab=\"prednost\"]')&&!!document.querySelector('#nastDl')", 'Nastavení začíná dlaždicemi částí, Přednost je dlaždice vedle');
      if (k === 'navrat') { await t.P.cekejNa("NV.stav==='ok'&&!!document.querySelector('#nvTab')", 20000, 'návratnost se načte'); await t.over("document.querySelectorAll('#nvSouhrn tr').length===13&&!document.querySelector('#nvKarta .nap')&&!/Kč|bod/.test(document.querySelector('#nvDop').textContent)&&document.querySelectorAll('#nvTab tbody tr').length>10&&document.querySelectorAll('#nvNovi tbody tr').length===12&&!!document.querySelector('#nvOdesli')&&document.querySelectorAll('#nvOdesliH tbody tr').length>3&&document.querySelectorAll('#nvDop p').length>=5&&document.querySelectorAll('#nvTab .nvF').length===10&&document.documentElement.scrollWidth<=innerWidth+1", 'Návratnost má souhrn, tabulku po holičích a nepřetéká'); await t.over("(()=>{const q=s=>document.querySelector(s),i=q('#nvTab .nvF[data-col=\"1\"]'),ev=()=>i.dispatchEvent(new Event('input',{bubbles:true}));i.value='999999';ev();const sk=[...document.querySelectorAll('#nvTab tbody tr')].every(r=>r.style.display==='none');i.value='';ev();q('#nvTab th[data-nvs=\"1\"]').click();const r=[...document.querySelectorAll('#nvTab tbody tr')].map(x=>+x.children[1].dataset.v);return sk&&r[0]>=r[1]&&r[1]>=r[2]})()", 'filtr schová řádky a klik na nadpis seřadí'); await t.krok('Návratnost zákazníků', () => t.nahoru()); }
      if (k === 'dovolena') { await t.P.cekejNa("DV.stav==='ok'&&!!document.querySelector('#dvTab')", 20000, 'dovolená se načte'); await t.over("(()=>{const r=[...document.querySelectorAll('#dvTab tbody tr[data-hid]')],n=[...document.querySelectorAll('#dvTab .dvNap')];return r.length>=3&&n.length===r.length&&r.every(x=>!!x.querySelector('.dvH')&&!!x.querySelector('[data-akce=dvUloz]'))&&n.every(x=>/(Výchozí|Default) [0-9]+ (hodin|hours) = .*[0-9]+ (odstříhaných hodin|hours of cuts) ÷ 3/.test(x.textContent))&&!!document.querySelector('#dvRok')&&!/Kč|@/.test(document.querySelector('#dvKarta').textContent)&&document.querySelector('#dvKarta').scrollWidth<=innerWidth&&(!TEL||document.querySelectorAll('#dvDl .dvD').length===r.length)})()", 'Dovolená holičů: každý holič má pole hodin, Uložit a nápovědu, jak výchozí hodnota vznikla; bez částek a e-mailů'); await t.krok('Dovolená holičů', () => t.nahoru(), { cela: true }); }
      if (k === 'predpisy') await t.over("!!document.querySelector('#parDl [data-tab=\"najem\"]')", 'Předpisy začínají dlaždicemi s čísly, Nájem a ceník je dlaždice vedle');
      await t.P.klik('#navDomu'); await t.cekej(400); await t.over("tab==='sprava'", 'zpět na Správu');
    }
    await t.P.klik('#spravaDl a.dl[href="#majitel/holici/kresla"]'); await t.cekej(900); await t.over("tab==='holici'&&pohledHK==='kresla'", 'dlaždice Křesla otevře karty křesel');
    await t.P.klik('#navDomu'); await t.cekej(400);
    await t.P.klik('#spravaDl a.dl[href="#majitel/holici/vsichni"]'); await t.cekej(900); await t.over("tab==='holici'&&pohledHK==='holici'", 'dlaždice Holiči otevře karty holičů');
    await t.P.klik('#navDomu'); await t.cekej(400);
    await t.over("document.documentElement.scrollWidth<=innerWidth+1", 'stránka s dlaždicemi nepřetéká do šířky');
    await t.over("!/\{[A-Za-z]+\}/.test(document.querySelector('#obsah').textContent)&&typeof RJ('majitel')==='string'", 'v textech nezůstala nedoplněná značka jména role');
    await t.P.klik('#listaRezim[data-r="holic"]'); await t.cekej(500); await t.over("role==='holic'&&tab==='domu'", 'přepínač vrátí do pohledu holiče');
  } },
  { id: 'PRO-UVOD-01-read', puvodni: 'X15', nazev: 'Provozní, který stříhá, přepíná mezi pohledem holiče a úvodem provozního z dlaždic', async kroky(t) {
    await jen(t, STRIHA, 'případ čeká správce, který zároveň stříhá (má přepínač Holič / Správa)');
    await t.P.js("try{localStorage.removeItem('kh_rezim')}catch(e){}return 1"); await t.nacti(''); await t.P.cekejNa("JA.stav==='ok'", 20000, 'přihlášení'); await data(t); await t.cekej(400);
    await t.over("tab==='volba'&&document.querySelectorAll('#volbaDl .dl').length===2&&/Provozní|Manager/.test(document.querySelector('#volbaDl [data-r=majitel]').textContent)", 'provozní začíná na úvodu se dvěma dlaždicemi: Holič a Provozní');
    await t.P.klik('#volbaDl [data-r="majitel"]'); await data(t); await t.cekej(500);
    await t.over("role==='majitel'&&tab==='uvod'&&[...document.querySelectorAll('#uvodDl .dl')].map(b=>b.dataset.tab).join()==='rozpis,zadosti,zpravy,rozpis'&&!document.querySelector('#spravaDl,[data-tab=\"prednost\"]')&&document.querySelectorAll('#lista button').length===6&&document.querySelector('#listaRezim').dataset.r==='holic'&&!document.querySelector('#navRezim')", 'přepne se na přehled provozního: stav týdnů, uvolněná křesla, zprávy a tento týden; přepnutí na Holiče je šestá ikona lišty');
    await t.P.klik('#lista [data-l="ostatnip"]'); await t.cekej(400);
    await t.over("tab==='ostatnip'&&[...document.querySelectorAll('#ostatniPDl .dl')].map(b=>b.dataset.tab).filter(Boolean).join()==='uzivatele,pranizm,planovani,simulace,holici,zajem,spusteni'", 'Ostatní: Uživatelé, Přání holičů, Plánování týdnů, Simulace, Holiči a křesla, Zájem o křeslo, Příprava na spuštění');
    await t.P.klik('#ostatniPDl .dl[data-tab="zajem"]'); await t.cekej(500);
    await t.over("tab==='zajem'&&!document.querySelector('#navDomu')&&!!document.querySelector('#navOst')&&!!document.querySelector('#telPozn')", 'z obrazovky pod Ostatní vede zpět Ostatní a je tu věta o počítači');
    await t.P.klik('#lista [data-l="rozpis"]'); await data(t); await t.cekej(500);
    await t.over("tab==='rozpis'&&!!document.querySelector('#tydStav [data-akce]')&&document.querySelectorAll('#tydStav .dzt').length<=1&&(innerWidth>700||(document.querySelectorAll('#rzDny .vt').length===(typeof DNI==='function'?DNI().length:5)&&[...document.querySelectorAll('.rozpis-r.tel')].every(x=>x.querySelectorAll('tr:first-child th').length===2)&&!!document.querySelector('.rz-lep #tydStav')))&&document.documentElement.scrollWidth<=innerWidth+1", 'Rozpis má jednu hlavní dlaždici stavu týdne, na telefonu dny jako dlaždice a jeden den; stránka nepřetéká');
    await t.krok('Provozní po přepnutí', () => t.nahoru());
    await t.P.js("role='majitel';tab='sprava';vykresli();return 1"); await t.cekej(400); await t.over("tab!=='sprava'", 'na dlaždice správy se provozní nedostane');
    await t.P.klik('#listaRezim[data-r="holic"]'); await t.cekej(500); await t.over("role==='holic'&&tab==='domu'", 'přepínač vrátí do pohledu holiče');
  } },
  { id: 'MAJ-NAPOVEDA-01-read', puvodni: 'X11', nazev: 'Majitel vidí pruh Co teď, dlouhé texty pod Víc informací a nápovědy jde vypnout', async kroky(t) {
    const cisto = () => t.P.js("localStorage.removeItem('kh_nap');localStorage.removeItem('kh_nap_n');NAP.zap=true;NAP.n={};NAP.posl='';NAP.velky={};NAP.otevr={};return 1");
    await cisto(); await tab(t, 'predpisy'); await t.P.cekejNa("PP.stav==='ok'&&!!document.querySelector('#napPruh')", 20000, 'pruh nápovědy v Předpisech');
    await t.krok('Pruh „Co teď“ v Předpisech a platbách', () => t.nahoru());
    await t.over("document.querySelectorAll('#obsah details.vic').length>0&&[...document.querySelectorAll('#obsah p.mala')].every(p=>p.closest('details')||p.textContent.trim().length<=170||p.querySelector('button,input,select,textarea,a'))", 'dlouhé texty jsou schované pod „Víc informací“');
    await t.P.js("const d=document.querySelector('#obsah details.vic');d.open=true;d.dispatchEvent(new Event('toggle'));return 1"); await t.cekej(200);
    await t.krok('Rozbalené „Víc informací“', () => t.ukaz('#obsah details.vic'));
    await t.P.js("vykresli();return 1"); await t.over("document.querySelector('#obsah details.vic').open", 'rozbalení přežije překreslení obrazovky');
    await tab(t, 'rozpis'); await t.P.cekejNa("!!document.querySelector('#napPruh [data-tab=\"zadosti\"]')", 20000, 'pruh v Rozpisu s tlačítkem dál');
    await t.krok('Pruh v Rozpisu s tlačítkem „kam dál“', () => t.nahoru());
    await t.P.klik('#napPruh [data-tab="zadosti"]'); await t.cekej(600); await t.over("tab==='zadosti'&&!!document.querySelector('#napPruh')", 'tlačítko v pruhu přepne na Uvolněné směny');
    for (const k of ['tydny', 'prani', 'volne', 'najemh', 'prednost', 'nastaveni', 'najem', 'simulace', 'holici', 'zajem']) { await tab(t, k); await t.cekej(300); await t.over("!!document.querySelector('#napPruh .nap-t')&&document.querySelector('#napPruh .nap-t').textContent.length>20", 'pruh je na obrazovce ' + k); }
    await tab(t, 'tydny'); await t.krok('Pruh na obrazovce holiče Moje týdny', () => t.nahoru());
    await t.over("document.documentElement.scrollWidth<=innerWidth+1", 'stránka s pruhem nepřetéká do šířky');
    await t.P.klik('[data-akce="napVyp"]'); await t.cekej(400);
    await t.over("!document.querySelector('#napPruh')&&!!document.querySelector('[data-akce=\"napZap\"]')&&localStorage.getItem('kh_nap')==='0'", 'po vypnutí pruh zmizí a zůstane tlačítko na zapnutí');
    await t.krok('Vypnuté nápovědy', () => t.nahoru());
    await t.P.klik('[data-akce="napZap"]'); await t.cekej(400); await t.over("!!document.querySelector('#napPruh')", 'zapnutí pruh vrátí');
    await t.P.js("NAP.n[tab]=9;NAP.posl='';vykresli();return 1"); await t.over("document.querySelector('#napPruh').classList.contains('maly')&&!!document.querySelector('[data-akce=\"napVelky\"]')", 'po víc než 5 návštěvách je pruh zmenšený na řádek');
    await t.krok('Zmenšený pruh po opakovaných návštěvách', () => t.nahoru());
    await t.P.klik('[data-akce="napVelky"]'); await t.cekej(400); await t.over("!document.querySelector('#napPruh').classList.contains('maly')", 'otazník vrátí celý pruh');
    await cisto();
  } },
  { id: 'MAJ-NAPOVEDA-02-read', puvodni: 'X12', nazev: 'Majitel vidí otazníky u pojmů a na prázdné obrazovce tlačítko kam dál', async kroky(t) {
    const cisto = () => t.P.js("localStorage.removeItem('kh_nap');localStorage.removeItem('kh_nap_n');NAP.zap=true;NAP.n={};NAP.posl='';NAP.velky={};NAP.otevr={};return 1");
    await cisto(); await tab(t, 'predpisy'); await t.P.cekejNa("PP.stav==='ok'&&document.querySelectorAll('#obsah .q').length>0", 20000, 'otazníky v Předpisech');
    await t.over("(()=>{const q=[...document.querySelectorAll('#obsah .q')],k=q.map(x=>x.dataset.poj);return new Set(k).size===k.length&&q.every(x=>!x.parentElement.closest('button,a,label,select,summary,.nap'))})()", 'každý pojem má na obrazovce nejvýš jeden otazník a žádný není uvnitř tlačítka');
    await t.P.js("document.querySelector('#obsah .q').scrollIntoView({block:'center'});return 1"); await t.cekej(500);   // dlaždice nahoře posunuly otazník ke spodnímu okraji; posun stránky bublinu zavírá
    await t.P.klik('#obsah .q'); await t.cekej(300);
    await t.over("(()=>{const d=document.querySelector('#napBub');if(!d)return false;const r=d.getBoundingClientRect();return d.textContent.length>25&&r.left>=0&&r.right<=innerWidth+1&&r.top>=0&&r.bottom<=innerHeight+1})()", 'ťuknutí na otazník ukáže větu vysvětlení, celou na obrazovce');
    await t.krok('Otazník u pojmu s vysvětlením');
    await t.P.js("document.querySelector('#obsah h2,#obsah h1,#obsah').click();return 1"); await t.cekej(200); await t.over("!document.querySelector('#napBub')", 'ťuknutí jinam vysvětlení zavře');
    await t.over("document.documentElement.scrollWidth<=innerWidth+1", 'stránka s otazníky nepřetéká do šířky');
    const striha = await t.P.js('return !!JA.holic_id');   // obrazovky holiče má jen správce, který sám stříhá
    for (const k of ['rozpis', 'prednost', 'nastaveni', 'najemh', 'volne', 'prani'].filter(k => striha || !['najemh', 'volne', 'prani'].includes(k))) { await tab(t, k); await t.cekej(400); await t.over("document.querySelectorAll('#obsah .q').length>0", 'otazníky jsou na obrazovce ' + k); const pr = await t.P.js("const q=[...document.querySelectorAll('#obsah .q')];const s0=document.documentElement.scrollWidth;q.forEach(x=>x.style.display='none');const s1=document.documentElement.scrollWidth;q.forEach(x=>x.style.display='');return s0-s1"); if (pr > 0) throw new Error('Otazníky rozšířily stránku ' + k + ' o ' + pr + ' px.'); }
    await tab(t, 'zadosti'); await t.cekej(600);
    const pz = await t.P.js("return document.querySelectorAll('#obsah .pz [data-tab=\"rozpis\"]').length");
    if (pz) { await t.krok('Prázdná obrazovka s tlačítkem', () => t.ukaz('#obsah .pz')); await t.P.klik('#obsah .pz [data-tab="rozpis"]'); await t.cekej(600); await t.over("tab==='rozpis'", 'tlačítko na prázdné obrazovce přepne na Rozpis'); }
    else t.poznamka('v Uvolněných směnách už jsou pohyby – prázdná obrazovka se neukázala');
    await tab(t, 'tydny'); await t.cekej(600);
    const pt = await t.P.js("return document.querySelectorAll('#obsah .pz [data-tab=\"prani\"]').length");
    if (pt) { await t.krok('Prázdné Moje týdny s tlačítkem', () => t.nahoru()); await t.P.klik('#obsah .pz [data-tab="prani"]'); await t.cekej(600); await t.over("tab==='prani'", 'tlačítko v prázdných Mých týdnech přepne na Přání'); await tab(t, 'tydny'); await t.cekej(400); }
    else t.poznamka('holič má zveřejněný týden – prázdné Moje týdny se neukázaly');
    await t.P.klik('[data-akce="napVyp"]'); await t.cekej(400);
    await t.over("!document.querySelector('#obsah .q')&&!document.querySelector('#obsah .pz')", 'po vypnutí nápověd zmizí otazníky i návod na prázdné obrazovce');
    await t.P.klik('[data-akce="napZap"]'); await t.cekej(400); await t.over("!!document.querySelector('#napPruh')", 'zapnutí nápovědy vrátí');
    await cisto();
  } },
  { id: 'MAJ-POHLED-01-read', puvodni: 'X10', nazev: 'Majitel se jedním tlačítkem podívá na obrazovky vybraného holiče a vrátí se do správy', async kroky(t) {
    await tab(t, 'rozpis'); await t.krok('Tlačítko Pohled holiče v záhlaví', () => t.nahoru());
    await t.P.klik('[data-akce="pohled"]'); await t.P.cekejNa("!!document.querySelector('#pohledHid')", 20000, 'seznam holičů');
    const hid = await t.P.js("const o=[...document.querySelectorAll('#pohledHid [data-id]')].find(o=>o.dataset.id!=='47')||document.querySelector('#pohledHid [data-id]');return +o.dataset.id");
    await t.krok('Výběr holiče');
    await t.P.klik(`#pohledHid [data-id="${hid}"]`); await t.P.cekejNa(`MOJE.stav==='ok'&&MOJE.data&&MOJE.data.holic_id===${hid}`, 20000, 'Moje týdny holiče');
    await t.krok('Moje týdny očima holiče', null, { cela: true });
    await t.over("!!document.querySelector('#pohledPruh')&&document.querySelectorAll('#nav [data-tab]').length>=4&&!document.querySelector('#nav [data-tab=\"rozpis\"]')&&!document.querySelector('#nav [data-tab=\"nastaveni\"]')&&!document.querySelector('#mojeHid')&&!document.querySelector('[data-akce=\"pohled\"]:not(.tl)')", 'pruh pohledu, jen záložky holiče, žádný další výběr');
    await t.tab('volne'); await t.P.cekejNa(`VS.data&&VS.data.holic_id===${hid}`, 20000, 'Volné směny holiče');
    await t.krok('Volné směny očima holiče');
    await t.P.js("const b=document.querySelector('.vs-den:not(.nic)')||document.querySelector('.vs-den');if(b&&!b.classList.contains('akt'))b.click();return 1"); await t.cekej(300);
    await t.over("VS.data.nahled===true&&!document.querySelector('#vsHid')&&[...document.querySelectorAll('[data-vsb],[data-vsberu],[data-vsuvolnit]')].every(e=>e.disabled)", 'jen náhled – brát ani uvolňovat nejde');
    await t.tab('najemh'); await t.P.cekejNa(`NH.stav==='ok'&&NH.data&&NH.data.holic_id===${hid}`, 20000, 'Nájem holiče');
    await t.krok('Nájem očima holiče');
    await t.tab('prani'); await t.krok('Přání – v náhledu se formulář neotvírá');
    await t.over("!document.querySelector('#praniRam')", 'formulář přání se v náhledu neotevře');
    await t.krok('Zpět do správy', async () => { await t.P.klik('[data-akce="pohledKonec"]'); await data(t); await t.cekej(500); });
    await t.over("!document.querySelector('#pohledPruh')&&role==='majitel'&&(tab==='rozpis'||tab==='uvod')", 'správa je zpět');
  } },
  { id: 'MAJ-HISTORIE-01-read', puvodni: 'A6', nazev: 'Majitel vidí historii změn: kdy, kdo, co', async kroky(t) {
    await tab(t, 'nastaveni'); await cast(t, 'verze');
    await t.krok('Historie změn', async () => { await t.P.klik('[data-akce="zmeny"]'); await t.P.cekejNa("!!document.querySelector('#zmenyTab table')", 20000, 'historie'); await t.ukaz('#zmenyTab'); });
    await t.over("document.querySelectorAll('#zmenyTab tr').length>1", 'tabulka kdy, kdo, co');
  } },
  { id: 'MAJ-NAJEM-01-read', puvodni: 'A7', nazev: 'Majitel vidí rozhodnutí o nájmu po holičích a přepne na ceník', async kroky(t) {
    await jen(t, MA_HOLICE, 'tabulka nájmu se staví z prvního dotazníku a ve firmě ho nikdo nevyplnil');
    await tab(t, 'najem'); await t.cekej(2500); await t.krok('Nájem – rozhodnutí'); await t.krok('Celá stránka', null, { cela: true });
    await t.over("document.querySelectorAll('#obsah table tr').length>5", 'tabulka holičů s nájmem');
    await t.krok('Ceník', async () => { await t.P.js("location.hash='#majitel/najem/cenik';return 1"); await t.cekej(1500); });
    await t.over("tab==='najem'&&NJ.sub==='cenik'", 'přepnuto na ceník');
    await t.P.js("NJ.sub=null;location.hash='#majitel/najem';return 1");
  } },
  { id: 'MAJ-SIMULACE-01-read', puvodni: 'A9', nazev: 'Majitel otevře simulaci s mapou křesel a seznamem holičů bez chyby', async kroky(t) {
    await tab(t, 'simulace'); await t.cekej(3000); await t.krok('Simulace směn'); await t.krok('Celá stránka', null, { cela: true });
    await t.over("document.querySelectorAll('#obsah table').length>0&&!document.querySelector('#obsah .chyba')", 'mapa křesel a seznam holičů bez chyby');
  } },
  { id: 'MAJ-HOLICI-01-read', puvodni: 'A10', nazev: 'Majitel otevře kartu holiče bez chyby', async kroky(t) {
    await jen(t, MA_HOLICE, 'karty holičů se staví z prvního dotazníku a ve firmě ho nikdo nevyplnil');
    await tab(t, 'holici'); await t.P.js("location.hash='#majitel/holici/vsichni';return 1"); await t.cekej(800);
    const j = await t.P.js("const a=[...document.querySelectorAll('#hkHolDl a.dl')].map(a=>decodeURIComponent(a.getAttribute('href').split('/').pop())).find(v=>v&&v!=='vsichni');return a||null");
    if (!j) throw new Error('Chybí výběr holiče.');
    await t.krok('Karta holiče', async () => { await t.P.klik(`#hkHolDl a.dl[href="#majitel/holici/${encodeURIComponent(j)}"]`); await t.cekej(1500); await t.nahoru(); });
    await t.krok('Celá karta', null, { cela: true });
    await t.over(`kartaJ===${JSON.stringify(j)}&&!document.querySelector('#obsah .chyba')`, 'karta se otevřela bez chyby');
  } },
  { id: 'MAJ-HOLICI-02-read', puvodni: 'A11', nazev: 'Majitel vidí souhrn všech holičů a křesel', async kroky(t) {
    await jen(t, MA_HOLICE, 'karty holičů se staví z prvního dotazníku a ve firmě ho nikdo nevyplnil');
    await tab(t, 'holici');
    await t.krok('Všichni holiči', async () => { await t.P.js("location.hash='#majitel/holici/vsichni';return 1"); await t.cekej(1500); }, { cela: true });
    await t.over("kartaJ==='*'&&(TEL?!!document.querySelector('#hkHolDl'):document.querySelectorAll('#obsah table').length>0)", 'souhrn všech holičů');
    await t.krok('Křesla', async () => { await t.P.js("location.hash='#majitel/holici/kresla';return 1"); await t.cekej(1500); }, { cela: true });
    await t.over("pohledHK==='kresla'&&document.querySelectorAll('#hkKrDl a.dl').length===D.kresla.length+1", 'souhrn křesel');
  } },
  { id: 'MAJ-HOLICI-03-read', puvodni: 'A12', nazev: 'Majitel otevře adresou s kotvou rovnou křesla nebo kartu jednoho křesla', async kroky(t) {
    await t.nacti('#majitel/holici/kresla'); await data(t); await t.cekej(1200);
    await t.krok('Adresa s kotvou na křesla');
    await t.over("tab==='holici'&&pohledHK==='kresla'", 'otevřela se rovnou křesla');
    const k = await t.P.js("const a=[...document.querySelectorAll('#hkKrDl a.dl')].map(a=>a.getAttribute('href')).find(h=>h.includes('/kreslo-'));return a?decodeURIComponent(a.split('/kreslo-')[1]):null");
    await t.nacti('#majitel/holici/kreslo-' + encodeURIComponent(k)); await data(t); await t.cekej(1200);
    await t.krok('Adresa s kotvou na jedno křeslo');
    await t.over(`pohledHK==='kresla'&&kartaK===${JSON.stringify(k)}`, 'otevřela se karta toho křesla');
  } },
  { id: 'MAJ-HOLICI-04-read', puvodni: 'A13', nazev: 'Majitel vidí mapu zájmu o křesla a přepne provozovnu', async kroky(t) {
    await tab(t, 'zajem'); await t.cekej(1200); await t.krok('Zájem o křeslo'); await t.krok('Celá stránka', null, { cela: true });
    const v = await t.P.js("const s=document.querySelector('select[data-fprov]');if(!s)return null;const o=[...s.options].find(o=>!o.selected);return o?o.value:null");
    if (v == null) throw new Error('Chybí filtr provozovny.');
    await t.krok('Jiná provozovna', async () => { await t.P.vypln('select[data-fprov]', v); await t.cekej(1000); });
    await t.over(`FPROV===${JSON.stringify(v)}&&document.querySelectorAll('#obsah table').length>0`, 'mapa se přepnula na vybranou provozovnu');
    await t.P.js("const s=document.querySelector('select[data-fprov]');s.value=s.options[0].value;s.dispatchEvent(new Event('change',{bubbles:true}));return 1");
  } },
  { id: 'MAJ-STRANKA-01-read', puvodni: 'X5', nazev: 'Majiteli po obnovení stránky zůstane otevřená stejná záložka', async kroky(t) {
    await pp(t, null); const h = await t.P.js('return location.hash');
    await t.nacti(h); await data(t); await t.cekej(800); await t.krok('Po obnovení stránky');
    await t.over("role==='majitel'&&tab==='predpisy'", 'otevřená je stejná záložka');
  } },
  { id: 'MAJ-STRANKA-02-read', puvodni: 'X4', nazev: 'Majitel bez připojení vidí hlášku a tlačítko Zkusit znovu', async kroky(t) {
    await pp(t, null); await t.P.cdp('Network.enable');
    try {
      await t.P.cdp('Network.emulateNetworkConditions', { offline: true, latency: 0, downloadThroughput: -1, uploadThroughput: -1 });
      await t.krok('Bez připojení', async () => { await t.P.klik('[data-akce="ppDal"]'); await t.P.cekejNa("PP.stav==='chyba'", 20000, 'chybový stav'); });
      await t.over("!!document.querySelector('#obsah .chyba')&&!!document.querySelector('[data-akce=\"ppZnovu\"]')&&!document.querySelector('#obsah table')", 'hláška a tlačítko Zkusit znovu, žádná data');
    } finally { await t.P.cdp('Network.emulateNetworkConditions', { offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1 }); }
    await t.krok('Po obnovení připojení', async () => { await t.P.klik('[data-akce="ppZnovu"]'); await t.P.cekejNa("PP.stav==='ok'&&PP.data", 20000, 'načtení'); });
  } },
  { id: 'PRO-PRANI-01-read', puvodni: 'X42', nazev: 'Provozní otevře Změněná přání a vidí buď holiče se změnou, nebo větu, že se nic nezměnilo', async kroky(t) {
    await t.P.js("role='majitel';tab='pranizm';PZ.stav='';PZ.data=null;vykresli();return 1"); await t.P.cekejNa("PZ.stav==='ok'&&(!!document.querySelector('#pzNic')||!!document.querySelector('#pzZm .pzz'))", 20000, 'načtení změněných přání');
    await t.over("tab==='pranizm'&&document.querySelectorAll('#pzZm .pzz').length===PZ.data.zmeny.length&&document.querySelectorAll('.pz-leg .pz-h').length===5&&!/Kč|CZK/.test(document.querySelector('#obsah').textContent)", 'počet dlaždic odpovídá datům, je tu legenda barev a žádná částka');
    await t.P.js("const d=document.querySelector('#pzZm .pzz');if(d)d.click();return 1"); await t.cekej(300);
    await t.over("!PZ.data.zmeny.length||(!!document.querySelector('#pzZm .pzz.ot [data-akce=pzVideno]')&&!!document.querySelector('#pzZm .pzz.ot .pz-dop'))", 'rozbalený holič má dopad na rozpis a Beru na vědomí');
    await t.krok('Změněná přání holičů', () => t.nahoru(), { cela: true });
  } },
  // Skrýt holiče pro zákazníky a texty e-mailů za firmu (17. 12. 2026); jen čte – dotaz před skrytím se odmítne a texty se neukládají
  { id: 'MAJ-UZIVATELE-02-read', puvodni: 'X47', nazev: 'Majitel vidí u holiče Skrýt holiče pro zákazníky s vysvětlením a v Nastavení texty e-mailů za firmu', async kroky(t) {
    await t.nacti(''); await t.P.cekejNa("JA.stav==='ok'", 20000, 'přihlášení');
    await jen(t, "rl()==='majitel'||rl()==='admin'", 'skrýt holiče smí jen majitel a admin');
    await t.P.js("window.__cf=window.confirm;window.confirm=()=>false;role='majitel';tab='uzivatele';vykresli();return 1"); await t.P.cekejNa("!!document.querySelector('.dz[data-uz]')", 20000, 'seznam uživatelů');
    await t.P.js("const d=[...document.querySelectorAll('.dz[data-uz]')].find(e=>/holič|barber/.test(e.textContent)&&!/vypnut|switched off/.test(e.textContent))||document.querySelector('.dz[data-uz]');d.click();return 1"); await t.cekej(500);
    await t.over("!!document.querySelector('[data-akce=uzSkryt]')&&document.querySelector('.uz-skr .mala').textContent.length>60", 'v kartě holiče je tlačítko Skrýt holiče pro zákazníky a pod ním vysvětlení');
    await t.krok('Karta holiče s tlačítkem Skrýt holiče pro zákazníky', () => t.ukaz('[data-akce=uzSkryt]'));
    await t.P.js("document.querySelector('[data-akce=uzSkryt]').click();return 1"); await t.cekej(400);
    await t.over("!UZ.posilam&&!UZ.zprava", 'po odmítnutí dotazu se nic neodešle');
    await t.P.js("window.confirm=window.__cf;tab='nastaveni';NSEK='texty';vykresli();return 1"); await t.P.cekejNa("document.querySelectorAll('#ftKarta textarea').length===4", 20000, 'texty e-mailů za firmu');
    await t.over("[...document.querySelectorAll('#ftKarta textarea')].every(e=>!e.disabled&&e.placeholder.length>10)&&!!document.querySelector('#ftUloz')", 'čtyři pole s výchozím textem jdou psát a je tu Uložit texty');
    await t.over("document.documentElement.scrollWidth<=window.innerWidth+2", 'karta textů nepřetéká do strany');
    await t.krok('Texty e-mailů za firmu', () => t.ukaz('#ftKarta'));
    await t.P.js("NSEK='';tab='uvod';vykresli();return 1");
  } },
];
module.exports = { zarizeni: 'pocitac', hash: '#majitel/rozpis', pripady,
  skupiny: { a: ['MAJ-ROZPIS-01-read', 'MAJ-ROZPIS-02-read', 'MAJ-ROZPIS-03-read', 'MAJ-ROZPIS-04-read', 'MAJ-ROZPIS-05-read', 'MAJ-ROZPIS-06-write_and_save', 'MAJ-ROZPIS-07-write_and_save', 'MAJ-ROZPIS-08-write_and_save', 'MAJ-PLATBY-01-read', 'MAJ-PLATBY-02-read', 'MAJ-PLATBY-05-write_nosave', 'MAJ-PREDNOST-01-write_nosave', 'MAJ-NASTAVENI-01-read', 'MAJ-HISTORIE-01-read', 'MAJ-NAJEM-01-read', 'MAJ-SIMULACE-01-read', 'MAJ-HOLICI-01-read', 'MAJ-HOLICI-02-read', 'MAJ-HOLICI-03-read', 'MAJ-HOLICI-04-read', 'MAJ-STRANKA-01-read', 'MAJ-STRANKA-02-read', 'MAJ-POHLED-03-read'],
    ob: ['PRO-ROZPIS-03-write_nosave'],
    b: ['MAJ-ROZPIS-09-write_and_save', 'MAJ-ROZPIS-10-write_and_save', 'MAJ-ROZPIS-11-write_nosave'], c: ['MAJ-UVOLNENE-02-read', 'MAJ-POHLED-02-read', 'MAJ-PLATBY-06-write_and_save', 'MAJ-PLATBY-07-write_and_save', 'MAJ-PLATBY-08-read', 'MAJ-PLATBY-09-write_and_save', 'MAJ-PLATBY-10-write_and_save', 'MAJ-PLATBY-11-write_nosave', 'MAJ-PLATBY-12-write_and_save', 'MAJ-PLATBY-13-write_nosave', 'MAJ-PLATBY-14-write_and_save', 'MAJ-PLATBY-15-write_and_save'], d: ['MAJ-PLATBY-16-write_and_save', 'MAJ-ROZPIS-12-write_and_save'], o: ['PRO-PRANI-01-read', 'PRO-ROZPIS-01-read', 'PRO-ROZPIS-02-read', 'PRO-PREDNOST-01-read'], s: ['PRO-UVOD-01-read'], fr: ['MAJ-UVOLNENE-01-read'], v: ['MAJ-NASTAVENI-05-write_nosave', 'MAJ-NASTAVENI-06-write_nosave', 'MAJ-NASTAVENI-02-read', 'MAJ-PREDNOST-02-write_nosave'], p: ['MAJ-POHLED-01-read', 'MAJ-UZIVATELE-02-read'], k: ['MAJ-PLATBY-04-read', 'MAJ-PLATBY-03-read'], n: ['MAJ-NAPOVEDA-01-read', 'MAJ-NAPOVEDA-02-read'], f: ['ADM-FIRMY-02-write_nosave'], u: ['MAJ-UVOD-01-read', 'MAJ-POHLED-04-read', 'MAJ-DOTAZ-01-read', 'ADM-HISTORIE-01-read', 'MAJ-ZPRAVY-01-read', 'ADM-UVOD-01-read', 'MAJ-NASTAVENI-03-read', 'MAJ-NASTAVENI-04-read', 'ADM-VZHLED-01-read', 'MAJ-POHLED-05-read', 'ADM-FAZE3-01-read', 'ADM-FIRMY-01-read'] },
  ocekavam: (k, sk) => k.stav !== 'ok' ? 'Zkušební účet není přihlášený.' : ['o', 's', 'ob'].includes(sk) ? (k.role === 'odpovedny' ? null : 'Skupiny o, s a ob čekají roli odpovedny.') : ['admin', 'majitel'].includes(k.role) ? null : 'Sada sprava čeká roli admin nebo majitel (viz sql/90_role.sql).' };
