-- Platby po firmách (13. 12. 2026): franšíza má vlastní účet pro platby, předpisy, výpis z banky i klíč pro oznámení z banky
-- a nevidí ani nemění platby jiné firmy. Zkouší se na zkušebních franšízách A a B. Blok končí výjimkou „VYSLEDEK {…}“ –
-- tím se všechno vrátí, v databázi nezůstane nic. Správně je "chyby": []. IBAN je veřejně známý vzorový, žádný skutečný účet.
do $$
declare chyby text[] := '{}'; ea text; eb text; fa int; fb int; v jsonb; n int; r text; pid bigint; vsa text; m date := date_trunc('month', current_date)::date;
  iban text := 'CZ6508000000192000145399'; klic text := repeat('zkusebniklic', 4);
begin
  execute $f$create function pg_temp.jako(p_email text) returns void language sql as
    $q$ select set_config('request.jwt.claims', jsonb_build_object('sub', coalesce((select u.id from auth.users u where u.email = p_email), gen_random_uuid()), 'email', p_email, 'role', 'authenticated')::text, true) $q$ $f$;
  select o.email, o.firma_id into ea, fa from analytika.opravneni o join analytika.firma f on f.id = o.firma_id where f.nazev = 'Zkušební franšíza A' and o.role = 'majitel';
  select o.email, o.firma_id into eb, fb from analytika.opravneni o join analytika.firma f on f.id = o.firma_id where f.nazev = 'Zkušební franšíza B' and o.role = 'majitel';
  perform aplikace.zk_napln_mala(fa); perform aplikace.zk_napln_mala(fb);
  select vs into vsa from analytika.holic where firma_id = fa order by id limit 1;

  perform pg_temp.jako(ea);
  begin perform public.app_vystav_predpisy(m); chyby := chyby || 'A: předpisy šly vystavit bez účtu pro platby'::text; exception when others then null; end;
  perform public.app_uloz_platebni_udaje(iban, 'Zkušební franšíza A', 10);
  v := public.app_predpisy(m);
  if v->'udaje'->>'iban' is distinct from iban or (v->>'splatnost')::date <> m + 9 then chyby := chyby || ('A: účet nebo splatnost nesedí ' || (v->'udaje')::text || ' ' || (v->>'splatnost')); end if;
  if jsonb_array_length(v->'radky') <> 3 then chyby := chyby || ('A: návrh předpisů má řádků ' || jsonb_array_length(v->'radky')); end if;
  n := public.app_vystav_predpisy(m);
  if n <> 3 then chyby := chyby || ('A: vystaveno předpisů ' || n); end if;
  if exists (select 1 from aplikace.predpis q join analytika.holic h on h.id = q.holic_id where q.mesic = m and h.firma_id = fa and q.splatnost <> m + 9) then chyby := chyby || 'A: předpis nemá splatnost franšízy'::text; end if;
  v := public.app_import_plateb(jsonb_build_array(
    jsonb_build_object('id', 'zk-test-1', 'datum', m + 4, 'castka', 100, 'vs', vsa, 'zprava', 'zkouška s VS'),
    jsonb_build_object('id', 'zk-test-2', 'datum', m + 5, 'castka', 200, 'vs', '', 'zprava', 'zkouška bez VS')));
  if (v->>'novych')::int <> 2 or (v->>'sparovanych')::int <> 1 then chyby := chyby || ('A: výpis ' || v::text); end if;
  if exists (select 1 from aplikace.platba where zdroj_id like 'zk-test-%' and firma_id <> fa) then chyby := chyby || 'A: platba z výpisu nemá firmu franšízy'::text; end if;
  select id into pid from aplikace.platba where zdroj_id = 'zk-test-2';
  v := public.app_banka_stav();
  if (v->>'klic')::boolean then chyby := chyby || 'A: franšíza má klíč banky, i když žádný nevznikl'::text; end if;
  -- klíč franšízy (zakládá jen admin; tady vložen přímo) – platba z oznámení musí padnout do firmy A
  insert into aplikace.banka_prijem (id, firma_id, klic_otisk, klic_kdy) values (fa, fa, encode(sha256(convert_to(klic, 'UTF8')), 'hex'), now());
  v := public.app_platby_z_banky(klic, jsonb_build_array(jsonb_build_object('kod', '99000000001', 'datum', m + 6, 'castka', 300, 'vs', vsa)), 0);
  if (v->>'sparovanych')::int <> 1 or not exists (select 1 from aplikace.platba where zdroj_id = 'airbank:99000000001' and firma_id = fa) then chyby := chyby || ('A: oznámení z banky ' || v::text); end if;
  if (select posledni_beh from aplikace.banka_prijem where firma_id = 1) > now() - interval '1 second' then chyby := chyby || 'oznámení franšízy přepsalo stav banky Kabinetu'::text; end if;

  -- majitel franšízy B: vlastní (prázdný) účet, nic z plateb franšízy A nevidí ani nezmění
  perform pg_temp.jako(eb);
  v := public.app_predpisy(m);
  if v->'udaje'->>'iban' is not null then chyby := chyby || 'B: vidí cizí účet pro platby'::text; end if;
  if (v->>'splatnost')::date <> m + 14 then chyby := chyby || ('B: splatnost ' || (v->>'splatnost')); end if;
  if exists (select 1 from jsonb_array_elements(v->'platby') p where p->>'zprava' like 'zkouška%') or jsonb_array_length(v->'platby') > 0 then chyby := chyby || 'B: vidí cizí platby'::text; end if;
  if (v->>'vystaveno')::boolean then chyby := chyby || 'B: vidí cizí vystavené předpisy'::text; end if;
  begin perform public.app_prirad_platbu(pid, (select id from analytika.holic where firma_id = fb order by id limit 1)); chyby := chyby || 'B: přiřadil si cizí platbu'::text; exception when others then null; end;
  begin perform public.app_smaz_platbu(pid); chyby := chyby || 'B: smazal cizí platbu'::text; exception when others then null; end;
  begin perform public.app_vystav_predpisy(m); chyby := chyby || 'B: předpisy šly vystavit bez účtu pro platby'::text; exception when others then null; end;
  -- zpět majitel A: nepřiřazenou platbu přiřadí a smaže
  perform pg_temp.jako(ea);
  perform public.app_prirad_platbu(pid, (select id from analytika.holic where firma_id = fa order by id limit 1));
  perform public.app_smaz_platbu(pid);
  perform public.app_zrus_predpisy(m);
  if exists (select 1 from aplikace.predpis q join analytika.holic h on h.id = q.holic_id where h.firma_id = fa) then chyby := chyby || 'A: zrušení předpisů nic nesmazalo'::text; end if;
  raise exception 'VYSLEDEK %', jsonb_build_object('chyby', chyby, 'kabinet_udaje_beze_zmeny', (select u.iban is null and u.splat_den = 15 from aplikace.platebni_udaje u where u.firma_id = 1));
end $$;
