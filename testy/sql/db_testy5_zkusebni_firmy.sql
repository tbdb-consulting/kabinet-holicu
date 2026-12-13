-- Oddělení zkušebních firem (13. 12. 2026): majitel mateřské zkušební firmy a majitelé obou zkušebních franšíz smějí vidět jen svou firmu.
-- Nic se nezapisuje; blok končí výjimkou „VYSLEDEK {…}“. Správně je "chyby": []. Účty se berou z analytika.opravneni (v souboru žádná adresa není).
-- Naposledy 13. 12. 2026: {"chyby": [], "majitelu": 3, "odmitnuto_prepnuti": 15} (každý majitel vidí v seznamu firem 1, 2, 3 a svou).
do $$
declare chyby text[] := '{}'; x record; ja jsonb; v jsonb; cizi int; n int := 0; odm int := 0; jina int;
begin
  execute $f$create function pg_temp.jako(p_email text) returns void language sql as
    $q$ select set_config('request.jwt.claims', jsonb_build_object('sub', coalesce((select u.id from auth.users u where u.email = p_email), gen_random_uuid()), 'email', p_email, 'role', 'authenticated')::text, true) $q$ $f$;
  for x in select o.email, o.firma_id f, fi.nazev from analytika.opravneni o join analytika.firma fi on fi.id = o.firma_id and fi.zkusebni where o.role = 'majitel' order by o.firma_id loop
    perform pg_temp.jako(x.email); n := n + 1;
    ja := public.app_ja();
    if (ja->'firma'->>'id')::int is distinct from x.f then chyby := chyby || (x.nazev || ': app_ja vrací firmu ' || coalesce(ja->'firma'->>'id', 'null')); end if;
    select count(*) into cizi from jsonb_array_elements(coalesce(ja->'provozovny', '[]')) p where (p->>'firma_id')::int <> x.f;
    if cizi > 0 then chyby := chyby || (x.nazev || ': cizí provozovny v app_ja ' || cizi); end if;
    if jsonb_array_length(coalesce(ja->'provozovny', '[]')) <> (select count(*) from analytika.provozovna where firma_id = x.f) then chyby := chyby || (x.nazev || ': počet provozoven v app_ja nesedí'); end if;
    -- jména skutečných firem vidí v seznamu každý (tak to bylo i dřív); cizí ZKUŠEBNÍ firmu vidět nesmí
    select count(*) into cizi from jsonb_array_elements(coalesce(ja->'firmy_vse', '[]')) q join analytika.firma fz on fz.id = (q->>'id')::int and fz.zkusebni where (q->>'id')::int <> x.f;
    if cizi > 0 then chyby := chyby || (x.nazev || ': v seznamu firem jsou cizí zkušební firmy ' || cizi); end if;
    v := public.app_najem_rozhodnuti();
    select count(*) into cizi from jsonb_array_elements(v) r join analytika.holic h on h.id = (r->>'holic_id')::int where h.firma_id <> x.f;
    if cizi > 0 then chyby := chyby || (x.nazev || ': cizí rozhodnutí o nájmu ' || cizi); end if;
    v := public.prehled_prani_holicu();
    select count(*) into cizi from jsonb_array_elements(v) r where not exists (select 1 from analytika.holic h where h.firma_id = x.f and h.zobrazene = r->>'jmeno');
    if cizi > 0 then chyby := chyby || (x.nazev || ': cizí první dotazníky ' || cizi); end if;
    v := public.app_simulace_vstupy();
    select count(*) into cizi from jsonb_array_elements(coalesce(v->'holici', '[]')) r join analytika.holic h on h.id = (r->>'holic_id')::int where h.firma_id <> x.f;
    if cizi > 0 then chyby := chyby || (x.nazev || ': cizí holiči ve vstupech plánovače ' || cizi); end if;
    -- přepnutí do jiné firmy (zkušební i skutečné) musí databáze odmítnout
    for jina in select id from analytika.firma where id <> x.f order by id loop
      begin perform public.app_firma_vyber(jina); chyby := chyby || (x.nazev || ': smí se přepnout do firmy ' || jina);
      exception when others then odm := odm + 1; end;
    end loop;
  end loop;
  raise exception 'VYSLEDEK %', jsonb_build_object('majitelu', n, 'odmitnuto_prepnuti', odm, 'chyby', chyby);
end $$;
