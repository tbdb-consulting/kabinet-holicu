-- Založení zkušební firmy (13. 12. 2026). V ostré databázi už proběhlo: firma č. 5, provozovna č. 6 „Zkušebna“ (ZK, 7–20),
-- křesla ZK1–ZK4, holiči č. 60–65 „Zkušební 1–6“. Skript je záznam postupu; znovu se nespustí (kontrola na začátku).
-- Stejné kroky jako app_fransiza_zaloz, navíc fáze 3 zkušebně a šest zkušebních holičů. Účty a oprávnění tu nejsou.
do $$
declare fid int; pid int; ids int[];
begin
  if exists (select 1 from analytika.firma where nazev = 'Zkušební firma') or exists (select 1 from analytika.provozovna where zkratka = 'ZK') or exists (select 1 from analytika.kreslo where kod ~ '^ZK[0-9]+$') then raise exception 'Zkušební firma už existuje.'; end if;
  insert into analytika.firma (nazev, zkusebni) values ('Zkušební firma', true) returning id into fid;
  insert into analytika.provozovna (firma_id, nazev, adresa, zkratka, otevreno_od, otevreno_do, poznamka)
    values (fid, 'Zkušebna', null, 'ZK', 7, 20, 'ZKUŠEBNÍ – jen pro testy aplikace, ne skutečná provozovna (13. 12. 2026)') returning id into pid;
  insert into analytika.kreslo (provozovna_id, kod, poradi, poznamka) select pid, 'ZK' || n, n, 'zkušební' from generate_series(1, 4) n;
  insert into aplikace.nastaveni (firma_id, plati_od, data, kdo) select fid, n.plati_od, n.data, 'kopie Kabinetu holičů' from aplikace.nastaveni n where n.firma_id = 1;
  insert into aplikace.faze3_firma (firma_id, stav, kdo) values (fid, 'zkusebne', 'Claude – zkušební firma') on conflict (firma_id) do nothing;
  with n as (insert into analytika.holic (firma_id, jmeno, zobrazene, cele_jmeno, aktivni, zkusebni, jazyk, provozovna_id, prednost, bez_preference, strih_pansky, strih_damsky, poznamka)
    select fid, 'ZKUSEBNI HOLIC ' || x.n, 'Zkušební ' || x.n, 'Zkušební holič ' || x.n, true, true, 'cs', pid, 0, x.n <> 4, true, x.n in (1, 2), 'ZKUŠEBNÍ firma – ' || x.co
    from (values (1, 'plný týden s fixním blokem'), (2, 'pár hodin týdně bez fixního bloku'), (3, 'nový holič bez historie a zákazníků'), (4, 'nepřijímá zákazníky bez výběru holiče'), (5, 'dovolená uprostřed plánu'), (6, 'nabízí a přebírá křesla')) x(n, co) returning id)
  select array_agg(id order by id) into ids from n;
  update analytika.holic set vs = '27' || lpad(id::text, 3, '0') where id = any(ids) and vs is null;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po, firma_id) values ('Claude – založení zkušební firmy', 'firmy', 'zalozeni ' || fid, null, jsonb_build_object('firma', 'Zkušební firma', 'provozovna', 'Zkušebna', 'zkratka', 'ZK', 'od', 7, 'do', 20, 'kresel', 4, 'holici', ids), fid);
end $$;

-- barvy zkušebních holičů (13. 12. 2026) – bez nich je v Přednosti šedá a test A15 nemá navrženou barvu
update analytika.holic h set barva = (array['#2a9d8f','#e76f51','#457b9d','#e9c46a','#8e6bbf','#6a994e'])[h.id - 59] where h.id between 60 and 65 and h.firma_id = 5 and h.barva is null;
