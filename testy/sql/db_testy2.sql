-- Databázové případy doplněné podle procesů (6. 12. 2026): A8a–A8c, S14, V17, H7, F18, F19, X9.
-- Celý blok končí výjimkou „VYSLEDEK {…}“ – tím se VŠECHNO vrátí, v databázi nezůstane nic.
do $$
declare v jsonb := '{}'; r jsonb; x text; y text; z text; tw date := '2027-01-18'; e47 text; adm text; kol int; hr int; rid bigint;
  sid bigint; uid bigint; n int; n2 int; c1 int; c2 int; c3 int; cena numeric;
begin
  execute $f$create function pg_temp.jako(p_email text) returns void language sql as
    $q$ select set_config('request.jwt.claims', jsonb_build_object('sub', coalesce((select u.id from auth.users u where u.email = p_email), gen_random_uuid()), 'email', p_email, 'role', 'authenticated')::text, true) $q$ $f$;
  select email into e47 from analytika.holic where id = 47;
  select email into adm from analytika.opravneni where role = 'admin' order by vytvoreno limit 1;
  insert into analytika.holic (firma_id, jmeno, aktivni, zobrazene, cele_jmeno, email, provozovna_id, prednost) values (1, 'TEST KOLEGA A', true, 'Test kolega A', 'Test kolega A', 'kolega-a@test.invalid', 1, 0) returning id into kol;
  update aplikace.tyden set stav = 'zverejneno' where od = tw;
  select cena_hodiny into cena from analytika.cenik('2027-01-01');
  select holic_id into hr from analytika.najem_rozhodnuti where castka_mesic > 0 order by holic_id limit 1;

  -- A8a změna nájmu jen od 1. dne měsíce; A8b po vypnutí v Nastavení jde jakýkoli den
  begin
    begin insert into analytika.najem_rozhodnuti (holic_id, rozhodnuto, plati_od, smeny, castka_mesic, dnes_mesic, stav, hodin_smen_tyden)
        select holic_id, current_date, '2027-02-15', smeny, castka_mesic + 1000, dnes_mesic, stav, hodin_smen_tyden from analytika.najem_rozhodnuti where holic_id = hr order by plati_od desc, id desc limit 1;
      x := 'prošlo'; exception when others then x := sqlerrm; end;
    v := v || jsonb_build_object('A8a', jsonb_build_object('ok', x <> 'prošlo', 'den_15', x));
    update aplikace.nastaveni set data = data || '{"najemOdPrvniho": 0}' where plati_od = (select max(plati_od) from aplikace.nastaveni);
    begin insert into analytika.najem_rozhodnuti (holic_id, rozhodnuto, plati_od, smeny, castka_mesic, dnes_mesic, stav, hodin_smen_tyden)
        select holic_id, current_date, '2027-03-15', smeny, castka_mesic, dnes_mesic, stav, hodin_smen_tyden from analytika.najem_rozhodnuti where holic_id = hr order by plati_od desc, id desc limit 1;
      y := 'prošlo'; exception when others then y := sqlerrm; end;
    delete from analytika.najem_rozhodnuti where holic_id = hr and plati_od = '2027-03-15';
    update aplikace.nastaveni set data = data - 'najemOdPrvniho' where plati_od = (select max(plati_od) from aplikace.nastaveni);
    v := v || jsonb_build_object('A8b', jsonb_build_object('ok', y = 'prošlo', 'po_vypnuti_den_15', y));
  exception when others then v := v || jsonb_build_object('A8ab', jsonb_build_object('ok', false, 'chyba', sqlerrm)); end;

  -- A8c nové rozhodnutí od 1. 2. 2027 (+1000 Kč): lednový předpis stejný, únorový vyšší
  begin select najem into c1 from aplikace.predpis_vypocet('2027-01-01') where holic_id = hr;
    insert into analytika.najem_rozhodnuti (holic_id, rozhodnuto, plati_od, smeny, castka_mesic, dnes_mesic, stav, hodin_smen_tyden)
      select holic_id, current_date, '2027-02-01', smeny, castka_mesic + 1000, dnes_mesic, stav, hodin_smen_tyden from analytika.najem_rozhodnuti where holic_id = hr order by plati_od desc, id desc limit 1 returning id into rid;
    select najem into c2 from aplikace.predpis_vypocet('2027-01-01') where holic_id = hr;
    select najem into c3 from aplikace.predpis_vypocet('2027-02-01') where holic_id = hr;
    delete from analytika.fixni_blok where rozhodnuti_id = rid; delete from analytika.najem_rozhodnuti where id = rid;
    v := v || jsonb_build_object('A8c', jsonb_build_object('ok', c1 = c2 and c3 = c1 + 1000, 'leden_pred', c1, 'leden_po', c2, 'unor', c3));
  exception when others then v := v || jsonb_build_object('A8c', jsonb_build_object('ok', false, 'chyba', sqlerrm)); end;

  -- V17 řetězec na jedné směně: A nabídne 9–14 → B převezme 9–11 → A vezme zbytek nabídky zpět → předpis obou
  begin insert into aplikace.smena (tyden_od, kreslo_id, holic_id, den, hod_od, hod_do, druh, rucne) values (tw, 2, kol, 1, 9, 14, 'smena', false) returning id into sid;
    select coalesce((select celkem from aplikace.predpis_vypocet('2027-01-01') where holic_id = 47), 0) into c1;
    perform pg_temp.jako('kolega-a@test.invalid'); perform public.app_uvolni(sid, 9, 14, null); select id into uid from aplikace.uvolneni where smena_id = sid;
    perform pg_temp.jako(e47); perform public.app_prevezmi(uid, 9, 11);
    perform pg_temp.jako('kolega-a@test.invalid');
    select u.id into uid from aplikace.uvolneni u join aplikace.smena s on s.id = u.smena_id where s.tyden_od = tw and s.den = 1 and s.kreslo_id = 2; perform public.app_zrus_uvolneni(uid);
    select string_agg(case holic_id when 47 then 'zkušební ' else 'kolega ' end || hod_od || '–' || hod_do, ', ' order by hod_od) into x from aplikace.smena where tyden_od = tw and den = 1 and kreslo_id = 2;
    select count(*) into n from aplikace.uvolneni u join aplikace.smena s on s.id = u.smena_id where s.tyden_od = tw and s.den = 1 and s.kreslo_id = 2;
    select celkem into c2 from aplikace.predpis_vypocet('2027-01-01') where holic_id = 47;
    select jsonb_build_object('hodin_prevzatych', hodin_prevzatych, 'sleva', sleva) into r from aplikace.predpis_vypocet('2027-01-01') where holic_id = kol;
    v := v || jsonb_build_object('V17', jsonb_build_object('ok', x = 'zkušební 9–11, kolega 11–14' and n = 0 and c2 - c1 = ceil(2 * cena / 10) * 10 and (r->>'hodin_prevzatych')::numeric = 2,
      'smeny', x, 'nabidek_po', n, 'prevzal_plati_navic', c2 - c1, 'puvodni_holic', r));
  exception when others then v := v || jsonb_build_object('V17', jsonb_build_object('ok', false, 'chyba', sqlerrm)); end;

  -- S14 stav „vyúčtováno“: jde nastavit, holič týden dál vidí, ale směny v něm už nejdou brát ani uvolňovat
  begin insert into aplikace.smena (tyden_od, kreslo_id, holic_id, den, hod_od, hod_do, druh, rucne) values (tw, 1, 47, 2, 9, 12, 'smena', false) returning id into sid;
    perform pg_temp.jako(adm); perform public.app_stav_tydne(tw, 'vyuctovano', null);
    perform pg_temp.jako(e47); r := public.app_moje_tydny(null);
    begin perform public.app_uvolni(sid, 9, 12, null); x := 'prošlo'; exception when others then x := sqlerrm; end;
    begin perform public.app_vezmi_volnou(tw, 1, 3, 9, 12); y := 'prošlo'; exception when others then y := sqlerrm; end;
    v := v || jsonb_build_object('S14', jsonb_build_object('ok', jsonb_path_exists(r, '$.tydny[*] ? (@.stav == "vyuctovano")') and x <> 'prošlo' and y <> 'prošlo',
      'holic_vidi_tyden', jsonb_path_exists(r, '$.tydny[*] ? (@.stav == "vyuctovano")'), 'uvolnit', x, 'vzit_volnou', y));
    -- S16 přechody: uzavřený týden nejde vrátit do úprav ani schválit, směna zůstane; znovu otevřít jde; uzavřít jde jen zveřejněný
    perform pg_temp.jako(adm);
    begin perform public.app_stav_tydne(tw, 'navrh', null); x := 'prošlo'; exception when others then x := sqlerrm; end;
    begin perform public.app_stav_tydne(tw, 'schvaleno', '[]'::jsonb); y := 'prošlo'; exception when others then y := sqlerrm; end;
    select count(*) into c1 from aplikace.smena where id = sid;
    perform public.app_stav_tydne(tw, 'zverejneno', null);
    select count(*) into c2 from aplikace.tyden where od = tw and stav = 'zverejneno';
    perform public.app_stav_tydne(tw - 7, 'navrh', null);
    begin perform public.app_stav_tydne(tw - 7, 'vyuctovano', null); z := 'prošlo'; exception when others then z := sqlerrm; end;
    v := v || jsonb_build_object('S16', jsonb_build_object('ok', x <> 'prošlo' and y <> 'prošlo' and z <> 'prošlo' and c1 = 1 and c2 = 1,
      'vratit_do_uprav', x, 'schvalit', y, 'smena_zustala', c1 = 1, 'znovu_otevreno', c2 = 1, 'uzavrit_navrh', z));
    update aplikace.tyden set stav = 'zverejneno' where od = tw;
  exception when others then v := v || jsonb_build_object('S14', jsonb_build_object('ok', false, 'chyba', sqlerrm)); update aplikace.tyden set stav = 'zverejneno' where od = tw; end;

  -- H7 vypnutí holiče, který má směnu, nabídku a nájem: co po něm zůstane (zjištění, ne zkouška správnosti)
  begin insert into aplikace.smena (tyden_od, kreslo_id, holic_id, den, hod_od, hod_do, druh, rucne) values (tw, 2, kol, 3, 9, 12, 'smena', false) returning id into sid;
    perform pg_temp.jako('kolega-a@test.invalid'); perform public.app_uvolni(sid, 9, 12, null);
    perform pg_temp.jako(adm); perform public.app_vystav_predpisy('2027-01-01');
    update analytika.holic set aktivni = false where id = kol;
    perform pg_temp.jako(e47); r := public.app_volne_smeny(null);
    perform pg_temp.jako(adm);
    v := v || jsonb_build_object('H7', jsonb_build_object('ok', true, 'zjisteni', true,
      'smen_vypnuteho_zustalo', (select count(*) from aplikace.smena where holic_id = kol),
      'jeho_nabidku_kolegove_vidi', jsonb_path_exists(r, '$.tydny[*].nabidky[*] ? (@.od == "Test kolega A")'),
      'je_mezi_kolegy_pri_uvolneni', jsonb_path_exists(r, '$.kolegove[*] ? (@.jmeno == "Test kolega A")'),
      'vystaveny_predpis_zustal', exists (select 1 from aplikace.predpis where holic_id = kol),
      'v_novem_vypoctu_predpisu', exists (select 1 from aplikace.predpis_vypocet('2027-01-01') where holic_id = kol)));
    update analytika.holic set aktivni = true where id = kol;
  exception when others then v := v || jsonb_build_object('H7', jsonb_build_object('ok', false, 'chyba', sqlerrm)); end;

  -- F18 zrušení předpisů, na které už přišla platba: platba zůstane, holič má přeplatek (zjištění)
  begin perform pg_temp.jako(adm); perform public.app_vystav_predpisy('2027-01-01');
    perform public.app_uloz_platbu(47, '2027-01-10', 100, 'zkušební platba F18');
    perform public.app_zrus_predpisy('2027-01-01');
    perform pg_temp.jako(e47); r := public.app_muj_najem(null);
    v := v || jsonb_build_object('F18', jsonb_build_object('ok', exists (select 1 from aplikace.platba where zprava = 'zkušební platba F18') and not exists (select 1 from aplikace.predpis where mesic = '2027-01-01'),
      'platba_zustala', exists (select 1 from aplikace.platba where zprava = 'zkušební platba F18'), 'predpisu_po_zruseni', (select count(*) from aplikace.predpis where mesic = '2027-01-01'),
      'holic_vidi', r - 'predpisy' - 'platby' - 'holici'));
  exception when others then v := v || jsonb_build_object('F18', jsonb_build_object('ok', false, 'chyba', sqlerrm)); end;

  -- F19 majitel smí totéž co admin u týdne a předpisů (role majitel jinak nemá vlastní průchod)
  begin select email into x from analytika.opravneni where role = 'majitel' limit 1; perform pg_temp.jako(x);
    perform public.app_predpisy('2027-01-01'); perform public.app_pohyby_smen(5); perform public.app_zmeny(5); perform public.app_najem_rozhodnuti();
    perform public.app_stav_tydne(tw, 'navrh', null);
    begin perform public.prehled_ulozit_opravneni('nikdo@test.invalid', 'admin', null, 'test'); y := 'prošlo'; exception when others then y := sqlerrm; end;
    v := v || jsonb_build_object('F19', jsonb_build_object('ok', y <> 'prošlo', 'cteni_a_stav_tydne', 'prošlo', 'pridat_admina', y));
  exception when others then v := v || jsonb_build_object('F19', jsonb_build_object('ok', false, 'chyba', sqlerrm)); end;

  -- X9 páteční přidání týdne: po smazání posledního týdne ho doplnění vrátí
  begin select max(od) into tw from aplikace.tyden; select count(*) into n from aplikace.tyden where od >= aplikace.prvni_tyden();
    delete from aplikace.tyden where od = tw; perform aplikace.doplnit_tydny();
    select count(*) into n2 from aplikace.tyden where od >= aplikace.prvni_tyden();
    v := v || jsonb_build_object('X9', jsonb_build_object('ok', n = n2 and exists (select 1 from aplikace.tyden where od = tw and stav = 'navrh'), 'tydnu_pred', n, 'tydnu_po', n2, 'doplneny', tw));
  exception when others then v := v || jsonb_build_object('X9', jsonb_build_object('ok', false, 'chyba', sqlerrm)); end;

  raise exception 'VYSLEDEK %', v;
end $$;
