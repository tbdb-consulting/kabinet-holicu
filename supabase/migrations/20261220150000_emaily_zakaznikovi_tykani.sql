-- E-maily zákazníkovi tykají (rozhodnutí ze schůzky 15. 12. 2026, výběr znění 20. 12. 2026).
-- Oslovení „Dobrý den,“ zůstává. Slíbená nabídka termínů po střihu (typ nabidka) se nemění.
-- Původní znění funkcí se ukládá do aplikace.zmena, oblast funkce_pred_zmenou.
do $m$
declare
  z text[][] := array[
    ['aplikace','strih_vychozi_text','připomínám váš termín. Těším se na vás.','připomínám tvůj termín. Těším se na tebe.'],
    ['aplikace','strih_vychozi_text','omlouvám se, váš termín musím','omlouvám se, tvůj termín musím'],
    ['aplikace','strih_vychozi_text','váš nový termín je potvrzený. Těším se na vás.','tvůj termín je potvrzený. Těším se na tebe.'],
    ['aplikace','strih_email','Nabízím vám nový termín. Stačí klepnout na ten, který se vám hodí:','Nabízím ti nový termín. Stačí kliknout na ten, který se ti hodí:'],
    ['aplikace','strih_email','Termín se vám nehodí? Zrušíte ho tady: ','Termín se ti nehodí? Zrušíš ho tady: '],
    ['aplikace','storno_email',' jste nepřišli a nezrušili ho.',' jsme se nepotkali a termín nebyl zrušený.'],
    ['aplikace','storno_email',' jste zrušili na poslední chvíli',' se rušil na poslední chvíli'],
    ['aplikace','storno_email','Prosím vás proto','Prosím tě proto'],
    ['aplikace','strih_nabidni_dalsim','Pokud se vám hodí, potvrďte ho','Pokud se ti hodí, potvrď ho'],
    ['public','app_strih_presun','Váš termín se změnil.','Tvůj termín se změnil.'],
    ['public','app_prevod_reservanto','Váš termín platí beze změny – jen vám ho připomínáme a posíláme nový odkaz, kdybyste ho potřebovali zrušit.','Tvůj termín platí beze změny – jen ti ho připomínáme a posíláme nový odkaz pro případ, že ho budeš chtít zrušit.'],
    ['public','app_prevod_reservanto','Den předem vám přijde','Den předem ti přijde'],
    ['public','app_prevod_reservanto','Váš termín v novém rezervačním','Tvůj termín v novém rezervačním']];
  f record; d text; puv text; i int;
begin
  for f in select distinct z[k][1] s, z[k][2] n from generate_subscripts(z, 1) k loop
    select pg_get_functiondef(p.oid) into strict puv from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
     where ns.nspname = f.s and p.proname = f.n;
    d := puv;
    for i in 1 .. array_length(z, 1) loop
      if z[i][1] = f.s and z[i][2] = f.n then
        if position(z[i][3] in d) = 0 then raise exception 'Text nenalezen: % / %', f.n, z[i][3]; end if;
        d := replace(d, z[i][3], z[i][4]);
      end if;
    end loop;
    insert into aplikace.zmena (kdo, oblast, klic, pred, po) values ('claude', 'funkce_pred_zmenou', f.n, to_jsonb(puv), to_jsonb('e-maily zákazníkovi: tykání'::text));
    execute d;
  end loop;
end $m$;
