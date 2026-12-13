-- Okno Změna křesla (public.app_kreslo_zmena, Keksa 12. 12. 2026): provozní ve zveřejněném týdnu křeslo odebere, přidělí a přesune.
-- Běží nad zkušební firmou jako její provozní; K11 a K12 nad Kabinetem pod testovacím účtem správy. Blok končí výjimkou „VYSLEDEK {…}“ – tím se VŠECHNO vrátí, v databázi nezůstane nic.
-- Správně je "chyby": []. Účty se berou z analytika.opravneni a analytika.holic (v souboru žádná adresa není).
do $$
declare f int; tw date; s aplikace.smena; hol record; kol int; prov text; kod text; kod2 text; r text; n int; n0 int; sid bigint; tn date; tp date; sk aplikace.smena; spr text;
  chyby text[] := '{}'; v jsonb := '{}'; a int; b int;
begin
  select id into f from analytika.firma where zkusebni order by id limit 1;
  select o.email into prov from analytika.opravneni o where o.firma_id = f and o.role = 'odpovedny' and o.holic_id is null order by o.id limit 1;
  select sm.* into s from aplikace.smena sm join aplikace.tyden t on t.od = sm.tyden_od and t.firma_id = sm.firma_id and t.stav = 'zverejneno'
    join analytika.holic h on h.id = sm.holic_id and h.email is not null and h.aktivni
   where sm.firma_id = f and sm.tyden_od > current_date and sm.hod_do - sm.hod_od >= 3 order by sm.tyden_od, sm.den, sm.hod_od limit 1;
  if s.id is null or prov is null then raise exception 'VYSLEDEK %', jsonb_build_object('chyby', jsonb_build_array('chybí zveřejněný budoucí týden zkušební firmy nebo účet provozního – pusť aplikace.zk_napln_vse()')); end if;
  tw := s.tyden_od; a := s.hod_od; b := s.hod_do;
  select id, email into hol from analytika.holic where id = s.holic_id;
  select k.kod into kod from analytika.kreslo k where k.id = s.kreslo_id;
  select h.id into kol from analytika.holic h where h.firma_id = f and h.aktivni and h.id <> s.holic_id and not aplikace.ma_smenu(h.id, tw, s.den, a, b) order by h.id limit 1;
  select k.kod into kod2 from analytika.kreslo k where k.aktivni and aplikace.firma_kresla(k.id) = f and k.id <> s.kreslo_id
     and not exists (select 1 from aplikace.smena x where x.tyden_od = tw and x.kreslo_id = k.id and x.den = s.den and x.hod_od < a + 1 and x.hod_do > a) order by k.id limit 1;
  v := v || jsonb_build_object('tyden', tw, 'kreslo', kod, 'den', s.den, 'hodiny', a || '–' || b, 'volne_kreslo', kod2);
  -- týden bez zákazníků (jen uvnitř bloku)
  update aplikace.rezervace_strihu q set zruseno = now() where q.zruseno is null and q.holic_id in (s.holic_id, kol) and q.zacatek >= tw and q.zacatek < tw + 7;

  perform set_config('request.jwt.claims', jsonb_build_object('sub', coalesce((select u.id from auth.users u where u.email = prov), gen_random_uuid()), 'email', prov, 'role', 'authenticated')::text, true);
  -- K1 odebrání první hodiny: holiči zůstane zbytek, zapíše se pohyb a holič dostane zprávu
  select count(*) into n0 from aplikace.zprava;
  begin perform public.app_kreslo_zmena(tw, 'odeber', kod, s.den, a, a + 1, null, null, null, null, 'zkouška testu'); r := 'prošlo'; exception when others then r := sqlerrm; end;
  if r <> 'prošlo' then chyby := chyby || ('K1 odebrání hodiny: ' || r); end if;
  if aplikace.ma_smenu(s.holic_id, tw, s.den, a, a + 1) or not aplikace.ma_smenu(s.holic_id, tw, s.den, a + 1, b) then chyby := chyby || 'K1 po odebrání má holič mít jen zbytek křesla'::text; end if;
  if not exists (select 1 from aplikace.smena_pohyb p where p.tyden_od = tw and p.druh = 'sprava' and p.akce = 'odeber' and p.od_holic_id = s.holic_id and p.hod_od = a) then chyby := chyby || 'K1 chybí pohyb sprava/odeber'::text; end if;
  select count(*) into n from aplikace.zprava; if n <> n0 + 1 then chyby := chyby || ('K1 holič měl dostat jednu zprávu, přibylo ' || (n - n0)); end if;
  -- K2 přidělení uvolněné hodiny kolegovi; K3 podruhé už nejde
  if kol is null then chyby := chyby || 'K2 chybí kolega bez křesla v tu dobu'::text; else
    begin perform public.app_kreslo_zmena(tw, 'pridel', kod, s.den, a, a + 1, kol); r := 'prošlo'; exception when others then r := sqlerrm; end;
    if r <> 'prošlo' or not aplikace.ma_smenu(kol, tw, s.den, a, a + 1) then chyby := chyby || ('K2 přidělení kolegovi: ' || r); end if;
    begin perform public.app_kreslo_zmena(tw, 'pridel', kod, s.den, a, a + 1, kol); r := 'prošlo'; exception when others then r := sqlerrm; end;
    if r = 'prošlo' then chyby := chyby || 'K3 obsazenou hodinu šlo přidělit podruhé'::text; end if;
    -- K4 přesun hodiny od kolegy zpět původnímu holiči
    begin perform public.app_kreslo_zmena(tw, 'presun', kod, s.den, a, a + 1, s.holic_id); r := 'prošlo'; exception when others then r := sqlerrm; end;
    if r <> 'prošlo' or aplikace.ma_smenu(kol, tw, s.den, a, a + 1) or not aplikace.ma_smenu(s.holic_id, tw, s.den, a, a + 1) then chyby := chyby || ('K4 přesun zpět původnímu holiči: ' || r); end if;
  end if;
  -- K5 objednaný zákazník odebrání zastaví
  insert into aplikace.rezervace_strihu (holic_id, zacatek, konec, zakaznik, sluzba, zkusebni, puvod)
  values (s.holic_id, (tw + s.den)::timestamp + make_interval(hours => a), (tw + s.den)::timestamp + make_interval(hours => a + 1), 'Zkušební zákazník testu', 'Střih', true, 'db_testy9');
  begin perform public.app_kreslo_zmena(tw, 'odeber', kod, s.den, a, a + 1); r := 'prošlo'; exception when others then r := sqlerrm; end;
  if r not like 'Holič má na ty hodiny objednané zákazníky%' then chyby := chyby || ('K5 odebrání hodiny se zákazníkem: ' || r); end if;
  -- K6 výjimka: stejný holič a čas, jen jiné křeslo – jde i se zákazníkem
  if kod2 is null then v := v || jsonb_build_object('K6', 'není volné druhé křeslo – přeskočeno'); else
    begin perform public.app_kreslo_zmena(tw, 'presun', kod, s.den, a, a + 1, null, kod2); r := 'prošlo'; exception when others then r := sqlerrm; end;
    if r <> 'prošlo' or not exists (select 1 from aplikace.smena x join analytika.kreslo k on k.id = x.kreslo_id where x.tyden_od = tw and x.den = s.den and x.holic_id = s.holic_id and k.kod = kod2 and x.hod_od = a) then chyby := chyby || ('K6 přesun na jiné křeslo se zákazníkem: ' || r); end if;
  end if;
  -- K7 holič okno použít nesmí
  perform set_config('request.jwt.claims', jsonb_build_object('sub', coalesce((select u.id from auth.users u where u.email = hol.email), gen_random_uuid()), 'email', hol.email, 'role', 'authenticated')::text, true);
  begin perform public.app_kreslo_zmena(tw, 'odeber', kod, s.den, b - 1, b); r := 'prošlo'; exception when others then r := sqlerrm; end;
  if r = 'prošlo' then chyby := chyby || 'K7 holič změnil křeslo oknem správy'::text; end if;
  -- K8 otevřená nabídka na odebíraných hodinách se zruší
  select x.id into sid from aplikace.smena x where x.tyden_od = tw and x.kreslo_id = s.kreslo_id and x.den = s.den and x.holic_id = s.holic_id and x.hod_do = b;
  begin perform public.app_uvolni(sid, b - 1, b, null); r := 'prošlo'; exception when others then r := sqlerrm; end;
  if r <> 'prošlo' then chyby := chyby || ('K8 příprava – holič nabídne poslední hodinu: ' || r); end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', coalesce((select u.id from auth.users u where u.email = prov), gen_random_uuid()), 'email', prov, 'role', 'authenticated')::text, true);
  begin perform public.app_kreslo_zmena(tw, 'odeber', kod, s.den, b - 1, b); r := 'prošlo'; exception when others then r := sqlerrm; end;
  if r <> 'prošlo' or exists (select 1 from aplikace.uvolneni u where u.smena_id = sid) then chyby := chyby || ('K8 odebrání hodiny s otevřenou nabídkou: ' || r); end if;
  -- K9 týden v návrhu oknem měnit nejde
  select od into tn from aplikace.tyden where firma_id = f and stav = 'navrh' and od > current_date order by od limit 1;
  if tn is null then v := v || jsonb_build_object('K9', 'žádný týden v návrhu – přeskočeno'); else
    begin perform public.app_kreslo_zmena(tn, 'pridel', kod, 0, 9, 10, s.holic_id); r := 'prošlo'; exception when others then r := sqlerrm; end;
    if r not like 'Takhle jde měnit jen schválený nebo zveřejněný týden%' then chyby := chyby || ('K9 změna v návrhu: ' || r); end if;
  end if;
  -- K10 hodiny, které už začaly, měnit nejde
  select od into tp from aplikace.tyden where firma_id = f and stav = 'zverejneno' and od <= current_date - 7 order by od desc limit 1;
  if tp is null then v := v || jsonb_build_object('K10', 'žádný minulý zveřejněný týden – přeskočeno'); else
    begin perform public.app_kreslo_zmena(tp, 'pridel', kod, 0, 9, 10, s.holic_id); r := 'prošlo'; exception when others then r := sqlerrm; end;
    if r not like 'Měnit jde jen hodiny, které ještě nezačaly%' then chyby := chyby || ('K10 změna v minulosti: ' || r); end if;
  end if;
  -- K11, K12 skutečná firma (Kabinet): zkušební střih u skutečného holiče změnu nezastaví, skutečný střih ano (migrace 20261213231041)
  select o.email into spr from analytika.opravneni o join analytika.holic h on h.id = o.holic_id and h.zkusebni where coalesce(o.firma_id, 1) = 1 and o.role in ('majitel', 'admin') order by o.id limit 1;
  select sm.* into sk from aplikace.smena sm join aplikace.tyden t on t.od = sm.tyden_od and t.firma_id = sm.firma_id and t.stav = 'zverejneno'
    join analytika.holic h on h.id = sm.holic_id and h.aktivni and not h.zkusebni
   where sm.firma_id = 1 and aplikace.smena_zacatek(sm.tyden_od, sm.den, sm.hod_od) > now() and sm.hod_do - sm.hod_od >= 2 order by sm.tyden_od, sm.den, sm.hod_od limit 1;
  if sk.id is null or spr is null then v := v || jsonb_build_object('K11', 'v Kabinetu není budoucí zveřejněné křeslo skutečného holiče nebo testovací účet správy – přeskočeno'); else
    select k.kod into kod from analytika.kreslo k where k.id = sk.kreslo_id;
    update aplikace.rezervace_strihu q set zruseno = now() where q.zruseno is null and q.holic_id = sk.holic_id and q.zacatek >= sk.tyden_od + sk.den and q.zacatek < sk.tyden_od + sk.den + 1;
    insert into aplikace.rezervace_strihu (holic_id, zacatek, konec, zakaznik, sluzba, zkusebni, puvod)
    values (sk.holic_id, (sk.tyden_od + sk.den)::timestamp + make_interval(hours => sk.hod_od), (sk.tyden_od + sk.den)::timestamp + make_interval(hours => sk.hod_od + 1), 'Zkušební zákazník testu', 'Střih', true, 'db_testy9'),
           (sk.holic_id, (sk.tyden_od + sk.den)::timestamp + make_interval(hours => sk.hod_od + 1), (sk.tyden_od + sk.den)::timestamp + make_interval(hours => sk.hod_od + 2), 'Zákazník testu', 'Střih', false, 'db_testy9');
    perform set_config('request.jwt.claims', jsonb_build_object('sub', coalesce((select u.id from auth.users u where u.email = spr), gen_random_uuid()), 'email', spr, 'role', 'authenticated')::text, true);
    begin perform public.app_kreslo_zmena(sk.tyden_od, 'odeber', kod, sk.den, sk.hod_od, sk.hod_od + 1); r := 'prošlo'; exception when others then r := sqlerrm; end;
    if r <> 'prošlo' then chyby := chyby || ('K11 zkušební střih u skutečného holiče nemá změnu zastavit: ' || r); end if;
    begin perform public.app_kreslo_zmena(sk.tyden_od, 'odeber', kod, sk.den, sk.hod_od + 1, sk.hod_od + 2); r := 'prošlo'; exception when others then r := sqlerrm; end;
    if r not like 'Holič má na ty hodiny objednané zákazníky%' then chyby := chyby || ('K12 skutečný střih má změnu zastavit: ' || r); end if;
  end if;
  raise exception 'VYSLEDEK %', jsonb_build_object('chyby', to_jsonb(chyby), 'pripady', 12) || v;
end $$;
