-- Oddělení firem (10. 12. 2026): pokusný majitel a pokusný holič franšízy (firma 2) nesmí vidět ani měnit nic z Kabinetu holičů (firma 1).
-- Pouštět po každé změně funkcí, které pracují s firmou. Celý blok končí výjimkou „VYSLEDEK {…}“ – tím se VŠECHNO vrátí,
-- v databázi nezůstane nic. Správně je "chyby": [] ; každá položka v "chyby" je díra v oddělení.
-- Naposledy 10. 12. 2026: {"chyby": [], "kresla_fransizy": 3, "odmitnuto_pokusu": 13} (první běh našel cizí provozovny v app_ja – opraveno);
-- po přidání dovolené holičů: {"chyby": [], "odmitnuto_pokusu": 14}.
do $$
declare v jsonb := '{}'; chyby text[] := '{}'; x jsonb; hf int; q text; r text; e47 text;
  odmitnout text[] := array[
    'select public.app_firma_vyber(1)',
    'select public.app_kreslo_odeber(''OP1'')',
    'select public.app_kreslo_pridej(''OP'')',
    'select public.app_banka_stav()',
    'select public.app_import_plateb(''[]''::jsonb)',
    'select public.prehled_holici_mesic(current_date - 30, current_date)',
    'select public.prehled_rozvrh(current_date - 7, current_date)',
    'select public.app_holic_dalsi_firmy(47, array[2])',
    'select public.app_uloz_prednost(47, 1)',
    'select public.app_uloz_barvu(47, ''#123456'')',
    'select public.app_zprava_posli(''zkouška'', ''vsichni'', null, null, true)',
    'select public.app_firma_sdileni(2, true)',
    'select public.app_faze3_nastav(1, ''vypnuto'', null)',
    'select public.app_dovolena_nastav(47, 2027, 10)'];
begin
  execute $f$create function pg_temp.jako(p_email text) returns void language sql as
    $q$ select set_config('request.jwt.claims', jsonb_build_object('sub', coalesce((select u.id from auth.users u where u.email = p_email), gen_random_uuid()), 'email', p_email, 'role', 'authenticated')::text, true) $q$ $f$;
  execute $f$create function pg_temp.p(j jsonb) returns jsonb language sql as $q$ select case when jsonb_typeof(j) = 'array' then j else '[]'::jsonb end $q$ $f$;
  select email into e47 from analytika.holic where id = 47;
  insert into analytika.opravneni (email, role, firma_id, poznamka) values ('majitel-fransizy@test.invalid', 'majitel', 2, 'TEST oddělení firem');
  insert into analytika.holic (firma_id, jmeno, aktivni, zobrazene, cele_jmeno, email, provozovna_id, prednost)
    values (2, 'TEST FRANSIZA', true, 'Test franšíza', 'Test franšíza', 'holic-fransizy@test.invalid', (select id from analytika.provozovna where firma_id = 2 order by id limit 1), 0) returning id into hf;

  -- 1) majitel franšízy
  perform pg_temp.jako('majitel-fransizy@test.invalid');
  x := public.app_ja();
  if (x -> 'firma' ->> 'id')::int <> 2 then chyby := array_append(chyby, 'majitel franšízy nepracuje ve firmě 2'); end if;
  if jsonb_array_length(pg_temp.p(x -> 'firmy')) > 1 then chyby := array_append(chyby, 'majitel franšízy má výběr firem'); end if;
  if exists (select 1 from jsonb_array_elements(pg_temp.p(x -> 'provozovny')) p where (p ->> 'firma_id')::int <> 2) then chyby := array_append(chyby, 'majitel franšízy vidí cizí provozovny'); end if;
  x := public.app_kresla(current_date);
  v := v || jsonb_build_object('kresla_fransizy', jsonb_array_length(pg_temp.p(x)));
  if exists (select 1 from jsonb_array_elements(pg_temp.p(x)) k join analytika.kreslo q on q.kod = k ->> 'kod' where aplikace.firma_kresla(q.id) <> 2) then chyby := array_append(chyby, 'app_kresla vrací cizí křesla'); end if;
  x := public.app_tydny() -> 'tydny';
  v := v || jsonb_build_object('tydny_fransizy', jsonb_array_length(pg_temp.p(x)));
  if jsonb_array_length(pg_temp.p(x)) <> (select count(*) from aplikace.tyden where firma_id = 2) then chyby := array_append(chyby, 'app_tydny vrací týdny jiné firmy'); end if;
  x := public.app_simulace_vstupy() -> 'holici';
  if exists (select 1 from jsonb_array_elements(pg_temp.p(x)) h where (h ->> 'holic_id')::int <> hf) then chyby := array_append(chyby, 'vstupy plánovače obsahují cizí holiče'); end if;
  v := v || jsonb_build_object('holicu_fransizy', jsonb_array_length(pg_temp.p(x)));
  if jsonb_array_length(pg_temp.p(public.prehled_prani_holicu())) <> 0 then chyby := array_append(chyby, 'přání holičů obsahují odpovědi jiné firmy'); end if;
  if exists (select 1 from jsonb_array_elements(pg_temp.p(public.app_zpravy(false) -> 'zpravy')) z) then chyby := array_append(chyby, 'majitel franšízy vidí cizí zprávy'); end if;
  if exists (select 1 from public.prehled_opravneni() o where o.email <> 'majitel-fransizy@test.invalid') then chyby := array_append(chyby, 'majitel franšízy vidí oprávnění jiné firmy'); end if;
  if exists (select 1 from jsonb_array_elements(pg_temp.p(public.app_dovolena_prehled(2027) -> 'holici')) h where (h ->> 'id')::int <> hf) then chyby := array_append(chyby, 'dovolená: majitel franšízy vidí cizí holiče'); end if;
  foreach q in array odmitnout loop
    begin execute q; chyby := array_append(chyby, ('PROŠLO, mělo být odmítnuto: ' || q)); exception when others then null; end;
  end loop;
  v := v || jsonb_build_object('odmitnuto_pokusu', array_length(odmitnout, 1) - (select count(*) from unnest(chyby) c where c like 'PROŠLO%'));

  -- 2) holič franšízy
  perform pg_temp.jako('holic-fransizy@test.invalid');
  x := public.app_volne_smeny();
  if x::text ~ '"prov": "(OP|ZV)"' then chyby := array_append(chyby, 'holič franšízy vidí volné směny Kabinetu'); end if;
  x := public.app_ja() -> 'provozovny';
  if exists (select 1 from jsonb_array_elements(pg_temp.p(x)) p where (p ->> 'firma_id')::int <> 2) then chyby := array_append(chyby, 'holič franšízy vidí cizí provozovny'); end if;
  begin perform public.app_kresla(current_date); chyby := array_append(chyby, 'holič franšízy se dostal ke křeslům správy'); exception when others then null; end;

  -- 3) holič Kabinetu nevidí franšízu
  perform pg_temp.jako(e47);
  x := public.app_ja() -> 'provozovny';
  if exists (select 1 from jsonb_array_elements(pg_temp.p(x)) p where (p ->> 'firma_id')::int <> 1) then chyby := array_append(chyby, 'holič Kabinetu vidí provozovny franšízy'); end if;
  if public.app_volne_smeny()::text ~ '"prov": "(MA|NA)"' then chyby := array_append(chyby, 'holič Kabinetu vidí volné směny franšízy'); end if;

  raise exception 'VYSLEDEK %', v || jsonb_build_object('chyby', to_jsonb(chyby));
end $$;
