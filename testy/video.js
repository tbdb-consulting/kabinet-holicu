// Ze snímků kroků (vysledek.json) složí videa po procesech: každý snímek = jeden záběr s titulkem (proces, případ, popis kroku).
//   node video.js            (složka výstupu z KH_VEN; videa a záběry do KH_VEN/video)
// Potřebuje ffmpeg v cestě (nebo KH_FFMPEG). Videa obsahují skutečná jména – patří MIMO repozitář.
const fs = require('fs'), path = require('path'), { execFileSync } = require('child_process');
const { spust, cekej } = require('./cdp.js');
const VEN = process.env.KH_VEN || path.join(process.env.TEMP || '.', 'kabinet-testy');
const FFMPEG = process.env.KH_FFMPEG || 'ffmpeg', SEK = +(process.env.KH_SEKUND || 4);
const V = JSON.parse(fs.readFileSync(path.join(VEN, 'vysledek.json'), 'utf8'));
const esc = s => String(s ?? '').replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));

// pořadí záběrů: [sada, číslo případu, kdo to dělá, (volitelně) jen tyto kroky od 1]
const VIDEA = [
  { soubor: '1_mesicni_kolobeh', nazev: 'Měsíční koloběh: od přání po zaplacený nájem', zabery: [
    ['holic', 'HOL-PRANI-01-read', 'Holič'], ['holic', 'HOL-PRANI-02-write_and_save', 'Holič'], ['sprava', 'MAJ-ROZPIS-02-read', 'Správa'], ['sprava', 'MAJ-ROZPIS-05-read', 'Správa'], ['sprava', 'MAJ-ROZPIS-06-write_and_save', 'Správa'],
    ['sprava', 'MAJ-ROZPIS-09-write_and_save', 'Správa'], ['sprava', 'MAJ-ROZPIS-10-write_and_save', 'Správa'], ['holic', 'HOL-TYDNY-01-read', 'Holič'], ['holic', 'HOL-TYDNY-03-read', 'Holič'], ['holic', 'HOL-TYDNY-04-read', 'Holič'],
    ['sprava', 'MAJ-PLATBY-06-write_and_save', 'Správa'], ['sprava', 'MAJ-PLATBY-07-write_and_save', 'Správa'], ['sprava', 'MAJ-PLATBY-08-read', 'Správa'], ['holic', 'HOL-NAJEM-02-read', 'Holič'], ['holic', 'HOL-NAJEM-03-read', 'Holič'],
    ['sprava', 'MAJ-PLATBY-09-write_and_save', 'Správa'], ['sprava', 'MAJ-PLATBY-10-write_and_save', 'Správa'], ['sprava', 'MAJ-PLATBY-14-write_and_save', 'Správa'], ['holic', 'HOL-NAJEM-04-read', 'Holič'], ['holic', 'HOL-NAJEM-05-read', 'Holič']] },
  { soubor: '2_smena_behem_tydne', nazev: 'Směna během týdne: uvolnit, převzít, vzít volný čas', zabery: [
    ['holic', 'HOL-KRESLA-01-read', 'Holič'], ['holic', 'HOL-KRESLA-02-write_and_save', 'Holič'], ['holic', 'HOL-KRESLA-03-write_and_save', 'Holič'], ['holic', 'HOL-KRESLA-04-write_and_save', 'Holič'], ['holic', 'HOL-KRESLA-05-write_nosave', 'Holič'],
    ['holic', 'HOL-KRESLA-06-write_and_save', 'Holič'], ['holic', 'HOL-KRESLA-07-write_and_save', 'Holič'], ['holic', 'HOL-KRESLA-08-write_nosave', 'Holič'], ['holic', 'HOL-KRESLA-09-write_nosave', 'Holič'], ['holic', 'HOL-KRESLA-10-write_and_save', 'Holič'], ['holic', 'HOL-KRESLA-11-write_and_save', 'Holič'],
    ['sprava', 'MAJ-UVOLNENE-02-read', 'Správa'], ['sprava', 'MAJ-POHLED-02-read', 'Správa'], ['sprava', 'MAJ-PLATBY-08-read', 'Správa']] },
];

(async () => {
  const dir = path.join(VEN, 'video'); fs.mkdirSync(dir, { recursive: true });
  const sab = path.join(dir, '_zaber.html');
  fs.writeFileSync(sab, `<!doctype html><meta charset="utf-8"><style>
html,body{margin:0;width:1280px;height:720px;overflow:hidden;background:#12202e;font-family:Segoe UI,Arial,sans-serif;color:#fff}
#o{position:absolute;inset:0;display:flex}
.pc #o{flex-direction:column}.pc #img{flex:1;min-height:0;display:flex;justify-content:center;background:#0c1620}.pc img{height:100%;max-width:100%;object-fit:cover;object-position:top}
.pc #t{height:150px;padding:14px 28px;box-sizing:border-box}
.tel #img{width:420px;display:flex;justify-content:center;align-items:flex-start;background:#0c1620;padding:14px 0}.tel img{width:334px;height:692px;object-fit:cover;object-position:top;border-radius:14px;border:2px solid #31475c}
.tel #t{flex:1;padding:60px 44px;box-sizing:border-box}
.pr{font-size:17px;color:#9fc3e6;letter-spacing:.3px}.kdo{display:inline-block;font-size:15px;font-weight:600;border-radius:5px;padding:2px 10px;margin:10px 0 6px;background:#2e7d32}.kdo.s{background:#b26a00}
.pc .kdo{margin:4px 10px 4px 0}.pri{font-size:22px;font-weight:600}.tel .pri{font-size:30px;margin:6px 0 18px}.kr{font-size:19px;color:#e6edf4;margin-top:4px}.tel .kr{font-size:25px;line-height:1.35}
.poc{position:absolute;right:24px;bottom:14px;font-size:14px;color:#8aa0b5}
.tit{display:flex;flex-direction:column;justify-content:center;align-items:center;text-align:center;width:100%;padding:0 80px}.tit h1{font-size:44px;margin:0 0 18px}.tit p{font-size:22px;color:#9fc3e6;margin:4px}
</style><body><div id="o"></div></body>`);
  const P = await spust({ profil: (process.env.KH_PROFIL || 'C:/Projekty TBDB/_kabinet_test_profil') + '_anonym', port: 9334 });
  await P.velikost(1280, 720, false);
  await P.jdi('file:///' + encodeURI(sab.replace(/\\/g, '/')));
  const fot = async (html, trida, soubor) => {
    await P.js(`document.body.className=${JSON.stringify(trida)};document.getElementById('o').innerHTML=${JSON.stringify(html)};const i=document.querySelector('img');if(i&&!i.complete)await new Promise(r=>{i.onload=i.onerror=r});return 1`);
    await cekej(80); await P.snimek(soubor);
  };
  const hotova = [];
  for (const v of VIDEA) {
    const zd = path.join(dir, v.soubor); fs.rmSync(zd, { recursive: true, force: true }); fs.mkdirSync(zd, { recursive: true });
    const seznam = []; let n = 0; const chybi = [];
    const zab = [];
    for (const [sada, id, kdo, jen] of v.zabery) {
      const b = V.find(x => x.sada === sada && x.id === id && x.jazyk === 'cs' && x.stav === 'prošel');
      if (!b) { chybi.push(id); continue; }
      b.kroky.forEach((k, i) => { if (!jen || jen.includes(i + 1)) zab.push({ b, k, kdo }); });
    }
    const f0 = path.join(zd, String(++n).padStart(3, '0') + '.png');
    await fot(`<div class="tit"><h1>${esc(v.nazev)}</h1><p>Kabinet holičů – rezervace křesel</p><p>zkušební průchod ${new Date().toLocaleDateString('cs-CZ')} · ${zab.length} kroků</p></div>`, '', f0); seznam.push([f0, 3]);
    for (let i = 0; i < zab.length; i++) {
      const { b, k, kdo } = zab[i], tel = b.zarizeni === 'mobil', f = path.join(zd, String(++n).padStart(3, '0') + '.png');
      const img = 'file:///' + encodeURI(path.join(VEN, k.soubor).replace(/\\/g, '/'));
      const txt = `<div class="pr">${esc(v.nazev)}</div><span class="kdo${kdo === 'Správa' ? ' s' : ''}">${esc(kdo)}</span>${tel ? '' : `<span class="pri">${esc(b.nazev)}</span>`}${tel ? `<div class="pri">${esc(b.nazev)}</div>` : ''}<div class="kr">${esc(k.popis)}</div>`;
      await fot(`<div id="img"><img src="${img}"></div><div id="t">${txt}</div><div class="poc">${i + 1} / ${zab.length}</div>`, tel ? 'tel' : 'pc', f); seznam.push([f, SEK]);
    }
    const txtf = path.join(zd, 'seznam.txt');
    fs.writeFileSync(txtf, seznam.map(([f, d]) => `file '${path.basename(f)}'\nduration ${d}`).join('\n') + `\nfile '${path.basename(seznam[seznam.length - 1][0])}'\n`);
    const mp4 = path.join(dir, v.soubor + '.mp4');
    execFileSync(FFMPEG, ['-y', '-loglevel', 'error', '-f', 'concat', '-safe', '0', '-i', 'seznam.txt', '-vf', 'fps=30,format=yuv420p', '-c:v', 'libx264', '-crf', '23', '-movflags', '+faststart', mp4], { cwd: zd, stdio: 'inherit' });
    hotova.push(`${v.soubor}.mp4 – ${zab.length} kroků, ${Math.round(seznam.reduce((a, x) => a + x[1], 0))} s${chybi.length ? ' · CHYBÍ případy: ' + chybi.join(', ') : ''}`);
  }
  await P.konec(); try { fs.unlinkSync(sab); } catch (e) {}
  console.log(hotova.join('\n'));
})().catch(e => { console.error('CHYBA', e.message); process.exit(1); });
