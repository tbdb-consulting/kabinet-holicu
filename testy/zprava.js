// Ze souboru vysledek.json (spust.js) a db-vysledky.json (sql/db_testy.sql) složí přehlednou zprávu se snímky.
//   node zprava.js            (složka výstupu z KH_VEN)
const fs = require('fs'), path = require('path');
const VEN = process.env.KH_VEN || path.join(process.env.TEMP || '.', 'kabinet-testy');
const cti = (f, d) => { try { return JSON.parse(fs.readFileSync(f, 'utf8')); } catch (e) { return d; } };
const P = cti(path.join(__dirname, 'pripady.json'), []), V = cti(path.join(VEN, 'vysledek.json'), []), DBV = cti(path.join(VEN, 'db-vysledky.json'), {}), RU = cti(path.join(VEN, 'rucne.json'), {});
const esc = s => String(s ?? '').replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
const ted = new Date().toLocaleString('cs-CZ', { dateStyle: 'long', timeStyle: 'short' });
const stavy = { 'prošel': 0, 'selhal': 0, 'přeskočen': 0, 'nespuštěn': 0 };
const radky = P.map(p => {
  const behy = V.filter(v => v.id === p.id), db = DBV[p.id], ru = RU[p.id];
  let stav = 'nespuštěn';
  if (behy.length) stav = behy.some(b => b.stav === 'selhal') ? 'selhal' : behy.some(b => b.stav === 'prošel') ? 'prošel' : 'přeskočen';
  if (db) stav = db.ok ? (stav === 'selhal' ? 'selhal' : 'prošel') : 'selhal';
  if ((!behy.length || stav === 'přeskočen') && !db && ru && ru.stav) stav = ru.stav;
  stavy[stav] = (stavy[stav] || 0) + 1;
  return { p, behy, db, ru, stav };
});
const barva = { 'prošel': '#1b7a2f', 'selhal': '#b3261e', 'přeskočen': '#8a6d00', 'nespuštěn': '#666' };
let h = `<!doctype html><html lang="cs"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Kabinet holičů – výsledky testů</title>
<style>body{font:15px/1.45 Verdana,sans-serif;margin:0;background:#f2f5f9;color:#16202b}main{max-width:1100px;margin:0 auto;padding:16px}h1{font-size:22px}h2{font-size:17px;margin:26px 0 8px}
.k{background:#fff;border:1px solid #d5dee8;border-radius:8px;padding:12px 14px;margin:10px 0}.st{display:inline-block;color:#fff;border-radius:4px;padding:1px 8px;font-size:12.5px}
.m{color:#55606c;font-size:13px}.sn{display:flex;flex-wrap:wrap;gap:10px;margin-top:8px}.sn figure{margin:0;width:170px}.sn.pc figure{width:330px}.sn img{width:100%;border:1px solid #c5ced8;border-radius:4px;display:block;max-height:420px;object-fit:cover;object-position:top}
.sn figcaption{font-size:12px;color:#333;margin-top:3px}.okno{background:#fff7e0;border:1px solid #e5cf8a;border-radius:4px;padding:2px 6px;font-size:12px;margin-top:3px;white-space:pre-wrap}
table{border-collapse:collapse;width:100%;background:#fff}td,th{border:1px solid #d5dee8;padding:5px 8px;text-align:left;font-size:13.5px;vertical-align:top}a{color:#1d4f7a}
details summary{cursor:pointer}.sou b{font-size:20px}</style></head><body><main>
<h1>Kabinet holičů – výsledky testovacích případů</h1><p class="m">Vygenerováno ${esc(ted)} · snímky jsou ve složkách vedle tohoto souboru (holic-cs, holic-en, sprava, anonym)</p>
<div class="k sou">${Object.entries(stavy).map(([k, n]) => `<span class="st" style="background:${barva[k]}">${k}</span> <b>${n}</b> &nbsp; `).join('')} z ${P.length} případů</div>
<div class="k"><table><tr><th>Č.</th><th>Oblast</th><th>Případ</th><th>Jak</th><th>Výsledek</th><th>Poznámka</th></tr>${radky.map(r => `<tr><td><a href="#${r.p.id}">${r.p.id}</a></td><td>${esc(r.p.oblast)}</td><td>${esc(r.p.nazev)}</td>
<td>${r.behy.length ? 'web' + (r.db ? ' + databáze' : '') : r.db ? 'databáze' : '–'}</td><td><span class="st" style="background:${barva[r.stav]}">${r.stav}</span></td>
<td class="m">${esc(r.behy.filter(b => b.chyba).map(b => (r.behy.length > 1 ? b.jazyk + ': ' : '') + b.chyba).join(' · ') || (r.db && r.db.chyba) || (r.ru && r.ru.pozn) || '')}</td></tr>`).join('')}</table></div>`;
let oblast = '';
for (const r of radky) {
  if (r.p.oblast !== oblast) { oblast = r.p.oblast; h += `<h2>${esc(oblast)}</h2>`; }
  h += `<div class="k" id="${r.p.id}"><b>${r.p.id} · ${esc(r.p.nazev)}</b> <span class="st" style="background:${barva[r.stav]}">${r.stav}</span>
  <div class="m">Kroky: ${esc(r.p.kroky)}<br>Očekávání: ${esc(r.p.ocekavani)}</div>`;
  if (r.ru && r.ru.pozn) h += `<div class="m"><b>Poznámka:</b> ${esc(r.ru.pozn)}</div>`;
  if (r.db) h += `<div class="m"><b>Databáze:</b> ${r.db.ok ? 'prošel' : 'selhal'} – <code>${esc(JSON.stringify(Object.fromEntries(Object.entries(r.db).filter(([k]) => k !== 'ok'))))}</code></div>`;
  for (const b of r.behy) {
    h += `<details ${b.stav === 'selhal' ? 'open' : ''}><summary>${esc(b.sada)}${b.skupina ? ':' + esc(b.skupina) : ''} · ${b.jazyk === 'en' ? 'anglicky' : 'česky'} · ${b.zarizeni === 'mobil' ? 'telefon' : 'počítač'} · <b style="color:${barva[b.stav]}">${b.stav}</b>${b.chyba ? ' – ' + esc(b.chyba) : ''} <span class="m">(${b.kroky.length} snímků)</span></summary>
    ${b.overeno && b.overeno.length ? `<div class="m">Ověřeno: ${b.overeno.map(esc).join(' · ')}</div>` : ''}
    <div class="sn${b.zarizeni === 'mobil' ? '' : ' pc'}">${b.kroky.map((k, i) => `<figure><a href="${esc(encodeURI(k.soubor))}" target="_blank"><img loading="lazy" src="${esc(encodeURI(k.soubor))}" alt=""></a><figcaption>${i + 1}. ${esc(k.popis)}</figcaption>${(k.okna || []).map(o => `<div class="okno">okno: ${esc(o)}</div>`).join('')}</figure>`).join('')}</div></details>`;
  }
  h += '</div>';
}
h += '</main></body></html>';
fs.writeFileSync(path.join(VEN, 'zprava.html'), h);
console.log('Zpráva:', path.join(VEN, 'zprava.html'), JSON.stringify(stavy));
