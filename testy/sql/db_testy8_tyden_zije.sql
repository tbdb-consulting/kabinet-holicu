-- Pojistky u zveřejněného týdne (Keksa 13. 12. 2026; aplikace.tyden_zije, app_stav_tydne, app_uvolni, app_prevezmi).
-- Zveřejněný týden jde vrátit do návrhu nebo znovu schválit jen, dokud „nežije“: žádný objednaný zákazník v hodinách křesel,
-- žádný pohyb křesla, žádná otevřená nabídka. Holič nenabídne a kolega nepřevezme hodiny, ve kterých má holič objednaného zákazníka.
-- Ve skutečné firmě se zkušební střihy nepočítají, ve zkušební firmě ano.
-- Běží nad zkušební firmou (č. 5) a jedním výpočtem nad Kabinetem. Blok končí výjimkou „VYSLEDEK {…}“ – tím se VŠECHNO vrátí,
-- v databázi nezůstane nic. Správně je "chyby": []. Účty se berou z analytika.opravneni a analytika.holic (v souboru žádná adresa není).
do $$
declare f int; tw date; s aplikace.smena; hol record; kol record; maj text; uid bigint; r text; z jsonb; z0 jsonb; k int; zk_f1 int;
  chyby text[] := '{}'; v jsonb := '{}';
begin
  select id into f from analytika.firma where zkusebni order by id limit 1;
  select o.email into maj from analytika.opravneni o where o.firma_id = f and o.role = 'majitel' order by o.id limit 1;
  -- zveřejněný budoucí týden zkušební firmy a v něm křeslo holiče, který má účet, aspoň 3 hodiny dlouhé
  select sm.* into s from aplikace.smena sm join aplikace.tyden t on t.od = sm.tyden_od and t.firma_id = sm.firma_id and t.stav = 'zverejneno'
    join analytika.holic h on h.id = sm.holic_id and h.email is not null and h.aktivni
   where sm.firma_id = f and sm.tyden_od > current_date and sm.hod_do - sm.hod_od >= 3
   order by sm.tyden_od, sm.den, sm.hod_od limit 1;
  if s.id is null then raise exception 'VYSLEDEK %', jsonb_build_object('chyby', jsonb_build_array('ve zkušební firmě není zveřejněný budoucí týden s křeslem holiče s účtem – pusť nejdřív aplikace.zk_napln_vse()')); end if;
  tw := s.tyden_od;
  select id, email into hol from analytika.holic where id = s.holic_id;
  select h.id, h.email into kol from analytika.holic h where h.firma_id = f and h.aktivni and h.email is not null and h.id <> s.holic_id
     and not aplikace.ma_smenu(h.id, s.tyden_od, s.den, s.hod_od, s.hod_do) order by h.id limit 1;
  v := v || jsonb_build_object('tyden', tw, 'kreslo', s.kreslo_id, 'den', s.den, 'hodiny', s.hod_od || '–' || s.hod_do);

  -- výchozí stav: týden „vyčistit“ (jen uvnitř bloku) – žádné střihy, pohyby ani nabídky
  update aplikace.rezervace_strihu r set zruseno = now() where r.zruseno is null and exists (select 1 from aplikace.smena x where x.tyden_od = tw and x.firma_id = f and x.holic_id = r.holic_id
     and r.zacatek < (x.tyden_od + x.den)::timestamp + make_interval(hours => x.hod_do) and r.konec > (x.tyden_od + x.den)::timestamp + make_interval(hours => x.hod_od));
  delete from aplikace.uvolneni u using aplikace.smena x where x.id = u.smena_id and x.tyden_od = tw and x.firma_id = f;
  delete from aplikace.smena_pohyb p where p.tyden_od = tw and p.firma_id = f;
  z0 := aplikace.tyden_zije(tw, f);
  if z0 <> '{"pohyby": 0, "nabidky": 0, "zakaznici": 0}'::jsonb then chyby := chyby || ('Z0 vyčištěný týden má žít 0/0/0: ' || z0::text); end if;

  -- objednaný zákazník v první hodině křesla
  insert into aplikace.rezervace_strihu (holic_id, zacatek, konec, zakaznik, sluzba, zkusebni, puvod)
  values (s.holic_id, (tw + s.den)::timestamp + make_interval(hours => s.hod_od), (tw + s.den)::timestamp + make_interval(hours => s.hod_od + 1), 'Zkušební zákazník testu', 'Střih', true, 'db_testy8');
  z := aplikace.tyden_zije(tw, f);
  if (z->>'zakaznici')::int <> 1 then chyby := chyby || ('Z1 zákazník ve zkušební firmě se má počítat: ' || z::text); end if;

  -- Z2, Z3: správa nevrátí žijící týden do návrhu ani ho znovu neschválí
  perform set_config('request.jwt.claims', jsonb_build_object('sub', coalesce((select u.id from auth.users u where u.email = maj), gen_random_uuid()), 'email', maj, 'role', 'authenticated')::text, true);
  begin perform public.app_stav_tydne(tw, 'navrh', null); r := 'prošlo'; exception when others then r := sqlerrm; end;
  if r not like 'Tenhle týden už žije%' then chyby := chyby || ('Z2 vrácení žijícího týdne do návrhu: ' || r); end if;
  begin perform public.app_stav_tydne(tw, 'schvaleno', '[]'::jsonb); r := 'prošlo'; exception when others then r := sqlerrm; end;
  if r not like 'Tenhle týden už žije%' then chyby := chyby || ('Z3 nové schválení žijícího týdne: ' || r); end if;

  -- Z4: holič nenabídne hodinu se zákazníkem; Z5: zbytek bez zákazníka nabídnout jde
  perform set_config('request.jwt.claims', jsonb_build_object('sub', coalesce((select u.id from auth.users u where u.email = hol.email), gen_random_uuid()), 'email', hol.email, 'role', 'authenticated')::text, true);
  begin perform public.app_uvolni(s.id, s.hod_od, s.hod_od + 1, null); r := 'prošlo'; exception when others then r := sqlerrm; end;
  if r not like 'V těch hodinách máš objednaného zákazníka%' then chyby := chyby || ('Z4 nabídka hodiny se zákazníkem: ' || r); end if;
  begin perform public.app_uvolni(s.id, s.hod_od + 1, s.hod_do, null); r := 'prošlo'; exception when others then r := sqlerrm; end;
  if r <> 'prošlo' then chyby := chyby || ('Z5 nabídka hodin bez zákazníka: ' || r); end if;
  select id into uid from aplikace.uvolneni where smena_id = s.id;
  z := aplikace.tyden_zije(tw, f);
  if (z->>'nabidky')::int <> 1 or (z->>'pohyby')::int <> 1 then chyby := chyby || ('Z6 nabídka se má počítat jako nabídka i pohyb: ' || z::text); end if;

  -- Z7: kolega nepřevezme hodinu, kdy má holič zákazníka (zákazník se mezitím objedná do nabídnutých hodin)
  if kol.id is null then chyby := chyby || 'Z7 ve zkušební firmě chybí kolega s účtem bez křesla v tu dobu'::text;
  else
    insert into aplikace.rezervace_strihu (holic_id, zacatek, konec, zakaznik, sluzba, zkusebni, puvod)
    values (s.holic_id, (tw + s.den)::timestamp + make_interval(hours => s.hod_od + 1), (tw + s.den)::timestamp + make_interval(hours => s.hod_od + 2), 'Zkušební zákazník testu 2', 'Střih', true, 'db_testy8');
    perform set_config('request.jwt.claims', jsonb_build_object('sub', coalesce((select u.id from auth.users u where u.email = kol.email), gen_random_uuid()), 'email', kol.email, 'role', 'authenticated')::text, true);
    begin perform public.app_prevezmi(uid, s.hod_od + 1, s.hod_od + 2); r := 'prošlo'; exception when others then r := sqlerrm; end;
    if r not like 'V těch hodinách má koleg%' then chyby := chyby || ('Z7 převzetí hodiny se zákazníkem: ' || r); end if;
    -- Z8: zbytek bez zákazníka převzít jde
    if s.hod_do - s.hod_od >= 3 then
      begin perform public.app_prevezmi(uid, s.hod_od + 2, s.hod_do); r := 'prošlo'; exception when others then r := sqlerrm; end;
      if r <> 'prošlo' then chyby := chyby || ('Z8 převzetí hodin bez zákazníka: ' || r); end if;
    end if;
  end if;

  -- Z9: po zrušení zákazníků, nabídek a pohybů týden zase nežije a jde vrátit do návrhu
  update aplikace.rezervace_strihu set zruseno = now() where puvod = 'db_testy8' and zruseno is null;
  delete from aplikace.uvolneni u using aplikace.smena x where x.id = u.smena_id and x.tyden_od = tw and x.firma_id = f;
  delete from aplikace.smena_pohyb p where p.tyden_od = tw and p.firma_id = f;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', coalesce((select u.id from auth.users u where u.email = maj), gen_random_uuid()), 'email', maj, 'role', 'authenticated')::text, true);
  begin perform public.app_stav_tydne(tw, 'navrh', null); r := 'prošlo'; exception when others then r := sqlerrm; end;
  if r <> 'prošlo' then chyby := chyby || ('Z9 vrácení týdne, který nežije: ' || r); end if;

  -- Z10: ve skutečné firmě (Kabinet) se zkušební střih nepočítá, skutečný ano – jen výpočet, nic se nevolá jménem uživatele
  select sm.* into s from aplikace.smena sm join aplikace.tyden t on t.od = sm.tyden_od and t.firma_id = sm.firma_id and t.stav = 'zverejneno'
   where sm.firma_id = 1 and sm.tyden_od > current_date order by sm.tyden_od, sm.den limit 1;
  if s.id is null then v := v || jsonb_build_object('Z10', 'v Kabinetu není zveřejněný budoucí týden – přeskočeno');
  else
    z0 := aplikace.tyden_zije(s.tyden_od, 1);
    insert into aplikace.rezervace_strihu (holic_id, zacatek, konec, zakaznik, sluzba, zkusebni, puvod)
    values (s.holic_id, (s.tyden_od + s.den)::timestamp + make_interval(hours => s.hod_od), (s.tyden_od + s.den)::timestamp + make_interval(hours => s.hod_od + 1), 'Zkušební zákazník testu 3', 'Střih', true, 'db_testy8');
    z := aplikace.tyden_zije(s.tyden_od, 1);
    if (z->>'zakaznici')::int <> (z0->>'zakaznici')::int then chyby := chyby || ('Z10 zkušební střih v Kabinetu se nemá počítat: ' || z0::text || ' → ' || z::text); end if;
    update aplikace.rezervace_strihu set zkusebni = false where puvod = 'db_testy8' and zakaznik = 'Zkušební zákazník testu 3';
    z := aplikace.tyden_zije(s.tyden_od, 1);
    if (z->>'zakaznici')::int <> (z0->>'zakaznici')::int + 1 then chyby := chyby || ('Z11 skutečný střih v Kabinetu se má počítat: ' || z0::text || ' → ' || z::text); end if;
  end if;

  raise exception 'VYSLEDEK %', jsonb_build_object('chyby', to_jsonb(chyby), 'pripady', 11) || v;
end $$;
