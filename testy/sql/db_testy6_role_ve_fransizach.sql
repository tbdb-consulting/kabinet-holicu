-- Stejná práva rolí ve franšízách (Keksa 13. 12. 2026): majitel a provozní zkušební franšízy musí u každého volání dopadnout stejně
-- jako majitel a provozní mateřské zkušební firmy (prošlo / stejná chyba). Volání se dělají nad vlastní firmou účtu.
-- Blok končí výjimkou „VYSLEDEK {…}“ – tím se všechno vrátí, v databázi nezůstane nic. Správně je "rozdily": [].
-- Naposledy 13. 12. 2026: {"uctu": 6, "rozdily": []} – 16 volání, majitel 15 prošlo (banka je jen pro Kabinet), provozní 7 prošlo včetně schválení týdne.
-- "vysledky" ukazují, jak volání dopadla v mateřské firmě (majitel / provozní). Účty se berou z analytika.opravneni.
do $$
declare x record; c record; h1 int; pz text; tyd date; mes date := date_trunc('month', current_date)::date; r text; q text;
  v jsonb := '{}'; rozdily text[] := '{}'; mat int; klic text; uctu int := 0;
begin
  select id into mat from analytika.firma where zkusebni order by id limit 1;
  for x in select o.email, o.role, o.firma_id f, fi.nazev from analytika.opravneni o join analytika.firma fi on fi.id = o.firma_id and fi.zkusebni
            where o.role in ('majitel', 'odpovedny') order by o.firma_id, o.role loop
    uctu := uctu + 1;
    perform set_config('request.jwt.claims', jsonb_build_object('sub', coalesce((select u.id from auth.users u where u.email = x.email), gen_random_uuid()), 'email', x.email, 'role', 'authenticated')::text, true);
    select id into h1 from analytika.holic where firma_id = x.f and aktivni order by id desc limit 1;
    select zkratka into pz from analytika.provozovna where firma_id = x.f order by id limit 1;
    select max(od) into tyd from aplikace.tyden where firma_id = x.f and stav in ('schvaleno', 'navrh');   -- majitel ho vrátí do návrhu, provozní po něm zase schválí
    for c in select * from (values
        (1, 'app_ja', 'select public.app_ja()'),
        (2, 'app_tydny', 'select public.app_tydny()'),
        (3, 'app_nacti', format('select public.app_nacti(%L)', mes)),
        (4, 'app_najem_rozhodnuti', 'select public.app_najem_rozhodnuti()'),
        (5, 'prehled_prani_holicu', 'select public.prehled_prani_holicu()'),
        (6, 'app_simulace_vstupy', 'select public.app_simulace_vstupy()'),
        (7, 'app_predpisy', format('select public.app_predpisy(%L)', mes)),
        (8, 'app_prijmy_prehled', format('select public.app_prijmy_prehled(%L)', mes)),
        (9, 'app_dovolena_prehled', 'select public.app_dovolena_prehled(2027)'),
        (10, 'app_banka_stav', 'select public.app_banka_stav()'),
        (11, 'app_uloz_prednost', format('select public.app_uloz_prednost(%s, 1)', h1)),
        (12, 'app_uloz_barvu', format('select public.app_uloz_barvu(%s, %L)', h1, '#123456')),
        (13, 'app_dovolena_nastav', format('select public.app_dovolena_nastav(%s, 2027, 10)', h1)),
        (14, 'app_kreslo_pridej', format('select public.app_kreslo_pridej(%L)', pz)),
        (15, 'app_stav_tydne (majitel vrací do návrhu, provozní schvaluje)', format('select public.app_stav_tydne(%L, %L, %L::jsonb)', tyd, case x.role when 'majitel' then 'navrh' else 'schvaleno' end, '[]')),
        (16, 'app_vystav_predpisy', format('select public.app_vystav_predpisy(%L)', mes))) t(n, nazev, sql) order by n loop
      begin execute c.sql; r := 'prošlo'; exception when others then r := 'odmítnuto: ' || sqlerrm; end;
      klic := x.role || ' · ' || c.nazev;
      if x.f = mat then v := v || jsonb_build_object(klic, r);
      elsif v->>klic is distinct from r then rozdily := rozdily || (x.nazev || ' · ' || klic || ': ' || r || '  ×  mateřská: ' || coalesce(v->>klic, '?')); end if;
    end loop;
  end loop;
  raise exception 'VYSLEDEK %', jsonb_build_object('uctu', uctu, 'rozdily', rozdily, 'vysledky', v);
end $$;
