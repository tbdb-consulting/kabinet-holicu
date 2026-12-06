/**
 * Kabinet holičů – příjem oznámení Air Bank o příchozích platbách (Google Apps Script ve vyhrazené schránce Gmail).
 * Každých 5 minut přečte nová oznámení „Zvýšení zůstatku“, ověří podpis domény airbank.cz a platby pošle do databáze.
 *
 * Nastavení (jednou):
 *  1. script.google.com → Nový projekt (přihlášený účtem vyhrazené schránky) → vložit tento soubor.
 *  2. Nastavení projektu → Vlastnosti skriptu → přidat vlastnost KLIC = klíč z aplikace
 *     (Předpisy a platby → Oznámení z banky → Vytvořit klíč pro skript). Klíč nikam jinam neukládat.
 *  3. Spustit funkci „zapni“ a povolit přístup ke schránce. Tím se založí spouštění každých 5 minut.
 *
 * Štítky ve schránce: banka-zapsano (odesláno do aplikace), banka-neprecteno (text se nepodařilo přečíst),
 * banka-podezrele (bez platného podpisu airbank.cz – do aplikace se neposílá).
 */
var URL_DB = 'https://bgnzfrxnvkifvpmrilgd.supabase.co/rest/v1/rpc/app_platby_z_banky';
var VEREJNY_KLIC = 'sb_publishable_-CwxCS480OD5Hfx7N_OsHg_WuVoWOQj';   // veřejný klíč webu, není tajný
var HLEDAT = 'from:info@airbank.cz subject:"Zvýšení zůstatku" -label:banka-zapsano -label:banka-neprecteno -label:banka-podezrele newer_than:30d';

/** Z textu oznámení vybere údaje platby; null = text nejde přečíst. */
function ctiOznameni(text) {
  var t = String(text || '').replace(/ /g, ' ').replace(/\r/g, '');
  var pole = function (nazev) {
    var m = t.match(new RegExp('(?:^|\\n)[ \\t>*]*' + nazev + '[ \\t]*:[ \\t]*(.*)'));
    return m ? m[1].replace(/\*/g, '').trim() : '';
  };
  var castka = pole('Částka').match(/^([\d ]+(?:,\d{1,2})?) ?CZK$/);
  var datum = pole('Datum zaúčtování').match(/^(\d{1,2})\.(\d{1,2})\.(\d{4})$/);
  var kod = pole('Kód transakce');
  if (!castka || !datum || !/^\d{6,30}$/.test(kod)) return null;
  if (!/Příchozí úhrada/.test(t)) return null;
  var ucet = t.match(/Příchozí úhrada z účtu .*?číslo ([\d-]+\/\d{4})/);
  var dve = function (x) { return ('0' + x).slice(-2); };
  return {
    kod: kod,
    datum: datum[3] + '-' + dve(datum[2]) + '-' + dve(datum[1]),
    castka: castka[1].replace(/ /g, '').replace(',', '.'),
    vs: pole('Variabilní symbol').replace(/\D/g, ''),
    zprava: pole('Zpráva pro příjemce').slice(0, 200),
    protiucet: ucet ? ucet[1] : ''
  };
}

/** Podpis: bere se jen první hlavička Authentication-Results (tu přidává Google při přijetí). */
function podpisAirBank(raw) {
  var hlavicky = String(raw || '').split(/\r?\n\r?\n/)[0].replace(/\r?\n[ \t]+/g, ' ');
  var m = hlavicky.match(/(?:^|\n)Authentication-Results:\s*mx\.google\.com;([^\n]*)/i);
  return !!m && /dkim=pass\s+header\.i=@(?:[a-z0-9-]+\.)*airbank\.cz[\s;]/i.test(m[1] + ' ');
}

function stitek(nazev) { return GmailApp.getUserLabelByName(nazev) || GmailApp.createLabel(nazev); }

function zpracuj() {
  var zamek = LockService.getScriptLock();
  if (!zamek.tryLock(1000)) return;
  try {
    var klic = PropertiesService.getScriptProperties().getProperty('KLIC');
    if (!klic) throw new Error('Chybí vlastnost skriptu KLIC.');
    var ok = stitek('banka-zapsano'), spatne = stitek('banka-neprecteno'), cizi = stitek('banka-podezrele');
    var platby = [], oznacit = [], novychSpatnych = 0;
    GmailApp.search(HLEDAT, 0, 50).forEach(function (v) {
      var p = [], stav = ok;
      v.getMessages().forEach(function (m) {
        if (!podpisAirBank(m.getRawContent())) { stav = cizi; return; }
        var x = ctiOznameni(m.getPlainBody());
        if (x) p.push(x); else if (stav === ok) stav = spatne;
      });
      if (stav === cizi) { v.addLabel(cizi); return; }
      if (stav === spatne) novychSpatnych++;
      platby = platby.concat(p);
      oznacit.push([v, stav]);
    });
    var neprectenych = GmailApp.search('label:banka-neprecteno newer_than:30d', 0, 50).length + novychSpatnych;
    var odp = UrlFetchApp.fetch(URL_DB, {
      method: 'post', contentType: 'application/json', muteHttpExceptions: true,
      headers: { apikey: VEREJNY_KLIC, Authorization: 'Bearer ' + VEREJNY_KLIC },
      payload: JSON.stringify({ p_klic: klic, p_platby: platby, p_neprectenych: neprectenych })
    });
    if (odp.getResponseCode() !== 200) throw new Error('Databáze odmítla zápis (' + odp.getResponseCode() + '): ' + odp.getContentText().slice(0, 200));
    oznacit.forEach(function (x) { x[0].addLabel(x[1]); });   // štítky až po úspěšném zápisu; při chybě se zkusí příště znovu
  } finally { zamek.releaseLock(); }
}

/** Spustit jednou ručně: založí spouštění každých 5 minut. */
function zapni() {
  ScriptApp.getProjectTriggers().forEach(function (t) { if (t.getHandlerFunction() === 'zpracuj') ScriptApp.deleteTrigger(t); });
  ScriptApp.newTrigger('zpracuj').timeBased().everyMinutes(5).create();
  zpracuj();
}
