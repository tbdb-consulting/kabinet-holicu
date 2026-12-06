-- Databázové testovací případy (P8, H6, N7, R5, V7, V10, V12, V13, V14, F6, F7, F17, X7, X8).
-- Celý blok končí výjimkou „VYSLEDEK {…}“ – tím se VŠECHNO vrátí, v databázi nezůstane nic.
-- Zkušební holič = analytika.holic.id 47; kolegové se zakládají jen uvnitř bloku (adresy @test.invalid neexistují).
do $$
declare v jsonb := '{}'; r jsonb; x text; tw date := '2027-01-18'; e47 text; adm text; kol int; kol2 int; fixh int; efix text;
  sid bigint; uid bigint; n int; n2 int; proslo text[] := '{}'; f text; cena numeric;
begin
  execute $f$create function pg_temp.jako(p_email text) returns void language sql as
    $q$ select set_config('request.jwt.claims', jsonb_build_object('sub', coalesce((select u.id from auth.users u where u.email = p_email), gen_random_uuid()), 'email', p_email, 'role', 'authenticated')::text, true) $q$ $f$;
  select email into e47 from analytika.holic where id = 47;
  select email into adm from analytika.opravneni where role = 'admin' order by vytvoreno limit 1;
  insert into analytika.holic (firma_id, jmeno, aktivni, zobrazene, cele_jmeno, email, provozovna_id, prednost) values (1, 'TEST KOLEGA A', true, 'Test kolega A', 'Test kolega A', 'kolega-a@test.invalid', 1, 0) returning id into kol;
  insert into analytika.holic (firma_id, jmeno, aktivni, zobrazene, cele_jmeno, email, provozovna_id, prednost) values (1, 'TEST KOLEGA B', true, 'Test kolega B', 'Test kolega B', 'kolega-b@test.invalid', 1, 0) returning id into kol2;
  update aplikace.tyden set stav = 'zverejneno' where od = tw;
  select cena_hodiny into cena from analytika.cenik('2027-01-01');

  -- P8 neaktivní holič nemá roli
  begin perform pg_temp.jako(e47); r := public.app_ja(); update analytika.holic set aktivni = false where id = 47;
    begin x := coalesce(public.app_ja()->>'role', '(žádná)'); exception when others then x := 'odmítnuto: ' || sqlerrm; end;
    update analytika.holic set aktivni = true where id = 47;
    v := v || jsonb_build_object('P8', jsonb_build_object('ok', x = '(žádná)' or x like 'odmítnuto%', 'aktivni', r->>'role', 'neaktivni', x));
  exception when others then v := v || jsonb_build_object('P8', jsonb_build_object('ok', false, 'chyba', sqlerrm)); end;

  -- H6, N7 cizí číslo holiče se ignoruje
  begin insert into aplikace.smena (tyden_od, kreslo_id, holic_id, den, hod_od, hod_do, druh, rucne) values (tw, 2, kol, 0, 9, 14, 'smena', false);
    perform pg_temp.jako(e47); r := public.app_moje_tydny(kol);
    v := v || jsonb_build_object('H6', jsonb_build_object('ok', (r->>'holic_id')::int = 47 and not jsonb_path_exists(r, '$.tydny[*].smeny[*]'), 'holic_id', r->'holic_id'));
    r := public.app_muj_najem(kol);
    v := v || jsonb_build_object('N7', jsonb_build_object('ok', (r->>'holic_id')::int = 47, 'holic_id', r->'holic_id'));
  exception when others then v := v || jsonb_build_object('H6_N7', jsonb_build_object('ok', false, 'chyba', sqlerrm)); end;

  -- R5 platí poslední uložení přání
  begin perform pg_temp.jako(e47); select data into r from public.dotaznik_hodiny where holic_id = 47 order by odeslano desc, id desc limit 1;
    perform public.hodiny_odeslat(r || '{"hodin_tyden": 11}'); perform public.hodiny_odeslat(r || '{"hodin_tyden": 12}');
    select data->>'hodin_tyden' into x from public.dotaznik_hodiny where holic_id = 47 order by odeslano desc, id desc limit 1;
    v := v || jsonb_build_object('R5', jsonb_build_object('ok', x = '12', 'posledni_hodin', x, 'formular_nacte', public.hodiny_nacist(null)->'posledni'->'data'->'hodin_tyden'));
  exception when others then v := v || jsonb_build_object('R5', jsonb_build_object('ok', false, 'chyba', sqlerrm)); end;

  -- V10 okrajové časy: Old Place 7–8 a 20–22 ano, Zverimex po 20. hodině ne
  begin perform pg_temp.jako(e47); perform public.app_vezmi_volnou(tw, 1, 1, 7, 8); perform public.app_vezmi_volnou(tw, 1, 1, 20, 22);
    begin perform public.app_vezmi_volnou(tw, 7, 1, 20, 22); x := 'prošlo'; exception when others then x := sqlerrm; end;
    v := v || jsonb_build_object('V10', jsonb_build_object('ok', x <> 'prošlo', 'old_place', 'prošlo 7–8 i 20–22', 'zverimex_20_22', x));
  exception when others then v := v || jsonb_build_object('V10', jsonb_build_object('ok', false, 'chyba', sqlerrm)); end;

  -- V12 kdo dřív klikne
  begin insert into aplikace.smena (tyden_od, kreslo_id, holic_id, den, hod_od, hod_do, druh, rucne) values (tw, 2, kol, 2, 9, 12, 'smena', false) returning id into sid;
    perform pg_temp.jako('kolega-a@test.invalid'); perform public.app_uvolni(sid, 9, 12, null); select id into uid from aplikace.uvolneni where smena_id = sid;
    perform pg_temp.jako(e47); perform public.app_prevezmi(uid, 9, 12);
    perform pg_temp.jako('kolega-b@test.invalid'); begin perform public.app_prevezmi(uid, 9, 12); x := 'prošlo'; exception when others then x := sqlerrm; end;
    v := v || jsonb_build_object('V12', jsonb_build_object('ok', x <> 'prošlo', 'prvni', 'převzal', 'druhy', x));
  exception when others then v := v || jsonb_build_object('V12', jsonb_build_object('ok', false, 'chyba', sqlerrm)); end;

  -- V13 minulost nejde vzít ani uvolnit
  begin insert into aplikace.tyden (od, stav) values ('2026-11-23', 'zverejneno');
    insert into aplikace.smena (tyden_od, kreslo_id, holic_id, den, hod_od, hod_do, druh, rucne) values ('2026-11-23', 1, 47, 0, 9, 12, 'smena', false) returning id into sid;
    perform pg_temp.jako(e47);
    begin perform public.app_vezmi_volnou('2026-11-23', 1, 1, 9, 12); x := 'prošlo'; exception when others then x := sqlerrm; end;
    begin perform public.app_uvolni(sid, 9, 12, null); f := 'prošlo'; exception when others then f := sqlerrm; end;
    v := v || jsonb_build_object('V13', jsonb_build_object('ok', x <> 'prošlo' and f <> 'prošlo', 'vzit', x, 'uvolnit', f));
  exception when others then v := v || jsonb_build_object('V13', jsonb_build_object('ok', false, 'chyba', sqlerrm)); end;

  -- V14 převzít část a vrátit ji → kousky téhož holiče se spojí
  begin insert into aplikace.smena (tyden_od, kreslo_id, holic_id, den, hod_od, hod_do, druh, rucne) values (tw, 1, 47, 3, 9, 14, 'smena', false) returning id into sid;
    perform pg_temp.jako(e47); perform public.app_uvolni(sid, 9, 11, null); select id into uid from aplikace.uvolneni where smena_id = sid;
    perform pg_temp.jako('kolega-a@test.invalid'); perform public.app_prevezmi(uid, 9, 11);
    select id into sid from aplikace.smena where tyden_od = tw and den = 3 and holic_id = kol;
    perform public.app_uvolni(sid, 9, 11, null); select id into uid from aplikace.uvolneni where smena_id = sid;
    perform pg_temp.jako(e47); perform public.app_prevezmi(uid, 9, 11);
    select count(*), string_agg(hod_od || '–' || hod_do, ', ') into n, x from aplikace.smena where tyden_od = tw and den = 3 and kreslo_id = 1;
    v := v || jsonb_build_object('V14', jsonb_build_object('ok', n = 1 and x = '9–14', 'smeny_po', x));
  exception when others then v := v || jsonb_build_object('V14', jsonb_build_object('ok', false, 'chyba', sqlerrm)); end;

  -- V7 převzetí části nabídky: 1 h, pak 3 h z pětihodinové směny; zbytek zůstává a nabízí se
  begin insert into aplikace.smena (tyden_od, kreslo_id, holic_id, den, hod_od, hod_do, druh, rucne) values (tw, 2, kol, 4, 9, 14, 'smena', false) returning id into sid;
    perform pg_temp.jako('kolega-a@test.invalid'); perform public.app_uvolni(sid, 9, 14, null);
    perform pg_temp.jako(e47);
    select u.id into uid from aplikace.uvolneni u join aplikace.smena s on s.id = u.smena_id where s.tyden_od = tw and s.den = 4 and s.kreslo_id = 2; perform public.app_prevezmi(uid, 9, 10);
    select u.id into uid from aplikace.uvolneni u join aplikace.smena s on s.id = u.smena_id where s.tyden_od = tw and s.den = 4 and s.kreslo_id = 2; perform public.app_prevezmi(uid, 10, 13);
    select string_agg(case holic_id when 47 then 'zkušební ' else 'kolega ' end || hod_od || '–' || hod_do, ', ' order by hod_od), sum(hod_do - hod_od) into x, n from aplikace.smena where tyden_od = tw and den = 4 and kreslo_id = 2;
    select string_agg(u.hod_od || '–' || u.hod_do, ', ') into f from aplikace.uvolneni u join aplikace.smena s on s.id = u.smena_id where s.tyden_od = tw and s.den = 4 and s.kreslo_id = 2;
    v := v || jsonb_build_object('V7', jsonb_build_object('ok', n = 5 and x = 'zkušební 9–13, kolega 13–14' and f = '13–14', 'smeny', x, 'hodin', n, 'dal_se_nabizi', f));
  exception when others then v := v || jsonb_build_object('V7', jsonb_build_object('ok', false, 'chyba', sqlerrm)); end;

  -- F6 sleva u směny (cena hodiny) a u fixního bloku (poměrná část paušálu); F7 zaokrouhlení na desetikoruny
  begin select holic_id into fixh from analytika.v_najem_rozhodnuti where coalesce(hodin_fixu_tyden, 0) > 0 and coalesce(pausal, 0) > 0 and holic_id is not null and plati_od <= '2027-01-01' order by holic_id limit 1;
    select email into efix from analytika.holic where id = fixh;
    insert into aplikace.smena (tyden_od, kreslo_id, holic_id, den, hod_od, hod_do, druh, rucne) values (tw, 3, fixh, 5, 9, 13, 'fix', false) returning id into sid;
    perform pg_temp.jako(efix); perform public.app_uvolni(sid, 9, 13, null); select id into uid from aplikace.uvolneni where smena_id = sid;
    perform pg_temp.jako('kolega-b@test.invalid'); perform public.app_prevezmi(uid, 9, 13);
    select jsonb_build_object('fix_prevzato_h', p.hodin_prevzatych, 'fix_sleva', p.sleva,
             'fix_ocekavano', (select round(4 * q.pausal / (q.hodin_fixu_tyden * 4.33)) from (select distinct on (holic_id) pausal, hodin_fixu_tyden from analytika.v_najem_rozhodnuti where holic_id = fixh and plati_od <= '2027-01-01' order by holic_id, plati_od desc, rozhodnuto desc, id desc) q))
      into r from aplikace.predpis_vypocet('2027-01-01') p where p.holic_id = fixh;
    select r || jsonb_build_object('smena_prevzato_h', p.hodin_prevzatych, 'smena_sleva', p.sleva, 'smena_ocekavano', round(p.hodin_prevzatych * cena)) into r from aplikace.predpis_vypocet('2027-01-01') p where p.holic_id = kol;
    v := v || jsonb_build_object('F6', r || jsonb_build_object('ok', (r->>'fix_sleva')::numeric = (r->>'fix_ocekavano')::numeric and (r->>'smena_sleva')::numeric = (r->>'smena_ocekavano')::numeric and (r->>'fix_sleva')::numeric > 0 and (r->>'smena_sleva')::numeric > 0));
    select count(*), count(*) filter (where celkem % 10 <> 0) into n, n2 from aplikace.predpis_vypocet('2027-01-01');
    v := v || jsonb_build_object('F7', jsonb_build_object('ok', n > 0 and n2 = 0, 'radku', n, 'nezaokrouhlenych', n2));
  exception when others then v := v || jsonb_build_object('F6_F7', jsonb_build_object('ok', false, 'chyba', sqlerrm)); end;

  -- F17 holič nesmí volat funkce správy
  perform pg_temp.jako(e47);
  foreach f in array array[
    $q$select public.app_predpisy('2027-01-01')$q$, $q$select public.app_vystav_predpisy('2027-01-01')$q$, $q$select public.app_zrus_predpisy('2027-01-01')$q$,
    $q$select public.app_uloz_platbu(47, current_date, 1, 'x')$q$, $q$select public.app_import_plateb('[]'::jsonb)$q$, $q$select public.app_smaz_platbu(0)$q$,
    $q$select public.app_prirad_platbu(0, 47)$q$, $q$select public.app_uloz_platebni_udaje('CZ6508000000192000145399', 'x', 15)$q$,
    $q$select public.app_stav_tydne('2027-01-18', 'navrh', null)$q$, $q$select public.app_pohyby_smen(10)$q$, $q$select public.app_uloz_prednost(47, 1)$q$,
    $q$select public.app_nacti(null)$q$, $q$select public.app_zmeny(10)$q$]
  loop begin execute f; proslo := proslo || f; exception when others then null; end; end loop;
  v := v || jsonb_build_object('F17', jsonb_build_object('ok', cardinality(proslo) = 0, 'zkouseno', 13, 'proslo', to_jsonb(proslo)));

  -- X7 doplnění týdnů: opakované volání nic nezdvojí (posun o týden nejde bez změny data ověřit)
  begin select count(*) into n from aplikace.tyden where od >= '2026-12-07'; perform aplikace.doplnit_tydny(); perform aplikace.doplnit_tydny(); select count(*) into n2 from aplikace.tyden where od >= '2026-12-07';
    v := v || jsonb_build_object('X7', jsonb_build_object('ok', n = n2, 'tydnu_pred', n, 'tydnu_po', n2, 'pozn', 'ověřeno jen, že opakované spuštění nic nepřidá'));
  exception when others then v := v || jsonb_build_object('X7', jsonb_build_object('ok', false, 'chyba', sqlerrm)); end;

  -- X8 + S9 návrat do návrhu: záznam v historii, směny a pohyby týdne pryč
  begin select count(*) into n from aplikace.zmena; perform pg_temp.jako(adm); perform public.app_stav_tydne(tw, 'navrh', null);
    select count(*) into n2 from aplikace.zmena;
    v := v || jsonb_build_object('X8', jsonb_build_object('ok', n2 > n and not exists (select 1 from aplikace.smena where tyden_od = tw) and not exists (select 1 from aplikace.smena_pohyb where tyden_od = tw),
      'novych_zaznamu', n2 - n, 'posledni', (select jsonb_build_object('oblast', oblast, 'klic', klic, 'ma_puvodni_hodnotu', pred is not null) from aplikace.zmena order by id desc limit 1),
      'smen_po', (select count(*) from aplikace.smena where tyden_od = tw), 'pohybu_po', (select count(*) from aplikace.smena_pohyb where tyden_od = tw)));
  exception when others then v := v || jsonb_build_object('X8', jsonb_build_object('ok', false, 'chyba', sqlerrm)); end;

  raise exception 'VYSLEDEK %', v;
end $$;
