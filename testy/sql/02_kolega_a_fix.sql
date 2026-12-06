-- Po zveřejnění zkušebního týdne (sprava:b), před sadou holic:b.
-- Založí zkušebního kolegu (adresa @test.invalid neexistuje), dá mu víkendové směny a nabídne je přes funkci aplikace;
-- zkušebnímu holiči (47) přidá nedělní fixní blok, aby šel vyfotit štítek „fixní blok“.
do $$
declare tw date := '2027-01-18'; kol int; s1 bigint; s2 bigint; s3 bigint;
begin
  if (select stav from aplikace.tyden where od = tw) <> 'zverejneno' then raise exception 'Týden % není zveřejněný.', tw; end if;
  select id into kol from analytika.holic where email = 'testovaci.kolega@test.invalid';
  if kol is null then insert into analytika.holic (firma_id, jmeno, aktivni, zobrazene, cele_jmeno, email, provozovna_id, prednost, poznamka)
    values (1, 'TESTOVACI KOLEGA', true, 'Testovací kolega', 'Testovací kolega', 'testovaci.kolega@test.invalid', 1, 0, 'Zkušební účet pro automatické testy – ne skutečný holič') returning id into kol;
  else update analytika.holic set aktivni = true where id = kol; end if;
  insert into aplikace.smena (tyden_od, kreslo_id, holic_id, den, hod_od, hod_do, druh, rucne) values (tw, 1, kol, 6, 8, 11, 'smena', false) returning id into s1;
  insert into aplikace.smena (tyden_od, kreslo_id, holic_id, den, hod_od, hod_do, druh, rucne) values (tw, 1, kol, 6, 12, 17, 'smena', false) returning id into s2;
  insert into aplikace.smena (tyden_od, kreslo_id, holic_id, den, hod_od, hod_do, druh, rucne) values (tw, 2, kol, 5, 14, 17, 'smena', false) returning id into s3;
  insert into aplikace.smena (tyden_od, kreslo_id, holic_id, den, hod_od, hod_do, druh, rucne) values (tw, 4, 47, 6, 18, 21, 'fix', false);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', gen_random_uuid(), 'email', 'testovaci.kolega@test.invalid', 'role', 'authenticated')::text, true);
  perform public.app_uvolni(s1, 8, 11, null); perform public.app_uvolni(s2, 12, 17, null); perform public.app_uvolni(s3, 14, 17, null);
end $$;
