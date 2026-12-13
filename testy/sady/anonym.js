// Nepřihlášený návštěvník (čistý profil bez přihlášení), šířka telefonu.
const pripady = [
  { id: 'VER-PRIHLASENI-01-read', puvodni: 'P1', nazev: 'Nepřihlášený vidí jen pole pro e-mail a žádné záložky', async kroky(t) {
    await t.krok('Aplikace bez přihlášení');
    await t.over("JA.stav==='bez'", 'nikdo není přihlášen');
    await t.over("!!document.querySelector('#jaEmail')", 'je vidět pole pro e-mail');
    await t.over("document.querySelectorAll('#nav button').length===0", 'žádné záložky');
  } },
  { id: 'VER-PRIHLASENI-02-read', puvodni: 'P2', nazev: 'Nepřihlášený zadá text bez zavináče a odkaz se neodešle', async kroky(t) {
    await t.krok('Text bez zavináče', () => t.P.vypln('#jaEmail', 'tohle neni email'));
    await t.krok('Poslat odkaz', () => t.P.klik('[data-akce="jaPoslat"]'));
    await t.over("document.querySelector('#obsah .chyba')&&/e-mail/i.test(document.querySelector('#obsah .chyba').textContent)", 'hláška „Napiš e-mail“');
    await t.over("!JA.posilam&&!JA.ok", 'nic se neodeslalo');
  } },
  { id: 'VER-PRIHLASENI-03-write_and_save', puvodni: 'P3', nazev: 'Nepřihlášený zadá e-mail a aplikace mu pošle přihlašovací odkaz', async kroky(t) {
    const em = process.env.KH_EMAIL;   // adresa zkušebního účtu se do repozitáře nepíše
    if (!em) t.preskoc('Není zadaná proměnná KH_EMAIL se zkušebním e-mailem (odeslání skutečného e-mailu).');
    await t.krok('Zkušební e-mail', () => t.P.vypln('#jaEmail', em));
    await t.P.js("document.querySelector('#jaEmail').type='password';return 1");   // adresa nemá být na snímku
    await t.krok('Poslat odkaz', async () => { await t.P.klik('[data-akce="jaPoslat"]'); await t.P.cekejNa('!JA.posilam', 20000, 'odpověď serveru'); });
    await t.over('!!JA.ok', 'zelená hláška, že odkaz je v e-mailu');
  } },
  { id: 'VER-PRIHLASENI-04-read', puvodni: 'P7', nazev: 'Nepřihlášený po otevření prošlého odkazu vidí výzvu poslat si nový', async kroky(t) {
    await t.nacti('#error=access_denied&error_code=otp_expired&error_description=Email+link+is+invalid+or+has+expired');
    await t.krok('Otevřený prošlý odkaz');
    await t.over("JA.stav==='bez'&&/neplat|expired/i.test(JA.zprava||'')", 'hláška „Odkaz už neplatí, pošli si nový“');
  } },
  { id: 'VER-PREHLEDY-01-read', puvodni: 'X6', nazev: 'Nepřihlášený v Přehledech nevidí žádná data, jen pole pro e-mail', async kroky(t) {
    await t.P.jdi(t.WEB.replace(/index\.html$/, '') + 'prehledy/?t=' + Date.now());
    await t.cekej(4000);
    await t.krok('Přehledy bez přihlášení', null, { cela: true });
    await t.over("!document.querySelector('table')&&!!document.querySelector('input[type=email]')", 'žádná tabulka s daty, jen pole pro e-mail');
    await t.nacti('');
  } },
];
module.exports = { zarizeni: 'mobil', anonym: true, pripady,
  ocekavam: k => k.stav === 'bez' ? null : 'Sada anonym čeká nepřihlášený profil.' };
