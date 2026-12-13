-- Zkušební firma: přání holičů (dotazník po hodinách) a rozhodnutí o nájmu, aby plánovač měl z čeho počítat návrh týdne (Keksa 13. 12. 2026).
-- Profily jsou smyšlené, se skutečnými odpověďmi holičů nemají nic společného. zk_napln je volá, zk_smaz je maže.
create or replace function aplikace.zk_prani(p_firma int) returns int
language plpgsql security definer set search_path to '' as $f$
declare h int[]; k int[]; dnes date := (now() at time zone 'Europe/Prague')::date; rid bigint; i int; x record;
  vse int[] := array[8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19]; dny text[] := array['Po', 'Ut', 'St', 'Ct', 'Pa']; hod jsonb; del jsonb; d int;
begin
  if not coalesce((select zkusebni from analytika.firma where id = p_firma), false) then raise exception 'Tohle není zkušební firma.'; end if;
  select array_agg(id order by id) into h from analytika.holic where firma_id = p_firma and zkusebni and aktivni;
  select array_agg(q.id order by q.poradi) into k from analytika.kreslo q join analytika.provozovna p on p.id = q.provozovna_id where p.firma_id = p_firma and q.aktivni;
  delete from public.dotaznik_hodiny where holic_id = any(h);
  delete from analytika.najem_rozhodnuti where holic_id = any(h);
  -- ho = pořadí holiče, sm = rezervace mimo fix (délka → počet týdně), hs = jejich hodiny, chce = hodin v dotazníku, mn/mx = délka dne,
  -- dn = dny, kdy může (0 = Po), ur/sp/nm = hodiny určitě / spíš / nemůžu v těch dnech, kr = pořadí křesel, pd = „dny“ v dotazníku
  for x in select * from (values
      (1, '{"4": 2}'::jsonb,  8, 28, 3, 8, '{0,1,2,3,4}'::int[], '{13,14,15,16}'::int[],       '{}'::int[],        '{17,18,19}'::int[],       '{1}'::int[],   'vic'),
      (2, '{"4": 2}',         8,  8, 3, 5, '{1,3}',              '{14,15,16,17}',              '{}',               '{8,9,10,11,12}',          '{2}',          'min'),
      (3, '{"4": 3}',        12, 12, 3, 5, '{0,2,4}',            '{}',                         '{9,10,11,12}',     '{16,17,18,19}',           '{2,3}',        'min'),
      (4, '{"3": 1, "4": 3}', 15, 15, 3, 5, '{1,2,3,4}',         '{10,11,12,13,14}',           '{}',               '{8,18,19}',               '{3}',          'min'),
      (5, '{"3": 2, "4": 3}', 18, 18, 3, 6, '{0,1,2,3,4}',       '{8,9,10,11,12,13}',          '{}',               '{15,16,17,18,19}',        '{4}',          'vic'),
      (6, '{"4": 5}',        20, 30, 3, 5, '{0,1,2,3,4}',        '{15,16,17,18,19}',           '{13,14}',          '{8,9,10}',                '{3,2}',        'vic')
    ) v(ho, sm, hs, chce, mn, mx, dn, ur, sp, nm, kr, pd) loop
    insert into analytika.najem_rozhodnuti (holic_id, rozhodnuto, plati_od, smeny, castka_mesic, dnes_mesic, prani_hodin_tyden, prani_vyjit, stav, zdroj, hodin_smen_tyden)
      values (h[x.ho], dnes - 14, date_trunc('month', dnes)::date, x.sm, x.hs * 260, x.hs * 220, x.chce, case when x.chce > x.hs and x.ho <> 1 then 'castecne' else 'ano' end, 'ano', 'zkušební data', x.hs)
      returning id into rid;
    if x.ho = 1 then
      insert into analytika.fixni_blok (rozhodnuti_id, kreslo_id, den, hod_od, hod_do) select rid, k[1], g, 9, 13 from generate_series(0, 4) g;
    end if;
    hod := '{}'; del := '{}';
    for d in 0..4 loop
      if d = any(x.dn) then
        hod := hod || jsonb_build_object(dny[d + 1], jsonb_build_object('urcite', to_jsonb(x.ur), 'spise', to_jsonb(x.sp), 'nemuzu', to_jsonb(x.nm)));
        del := del || jsonb_build_object(dny[d + 1], jsonb_build_object('min', x.mn, 'max', x.mx));
      else
        hod := hod || jsonb_build_object(dny[d + 1], jsonb_build_object('urcite', '[]'::jsonb, 'spise', '[]'::jsonb, 'nemuzu', to_jsonb(vse)));
      end if;
    end loop;
    insert into public.dotaznik_hodiny (jmeno, email, odeslano, holic_id, data)
      select o.zobrazene, 'zk-prani-' || o.id || '@example.invalid', now(), o.id,
             jsonb_build_object('verze', 2, 'zkusebni', true, 'jazyk', 'cs', 'dny', x.pd, 'fix', null, 'hodin_tyden', x.chce, 'delka', del,
               'hodiny', jsonb_build_object('kazdy', hod), 'kresla', (select jsonb_agg(q.kod order by u.ord) from unnest(x.kr) with ordinality u(n, ord) join analytika.kreslo q on q.id = k[u.n]),
               'poznamka', 'Zkušební přání (generátor zkušební firmy).')
        from analytika.holic o where o.id = h[x.ho];
    update public.dotaznik_hodiny set holic_id = h[x.ho] where email = 'zk-prani-' || h[x.ho] || '@example.invalid' and holic_id is distinct from h[x.ho];
  end loop;
  return (select count(*) from public.dotaznik_hodiny where holic_id = any(h));
end $f$;
revoke all on function aplikace.zk_prani(int) from public, anon, authenticated;

-- zk_smaz maže i přání a rozhodnutí; zk_napln je po smazání nahraje
do $do$
declare d text; a text;
begin
  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'aplikace' and p.proname = 'zk_smaz';
  a := $t$  delete from aplikace.smena_pohyb where firma_id = f;$t$;
  if position(a in d) = 0 then raise exception 'zk_smaz: nenalezeno místo'; end if;
  execute replace(d, a, $t$  delete from public.dotaznik_hodiny where holic_id = any(h);
  delete from analytika.najem_rozhodnuti where holic_id = any(h);
$t$ || a);
  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'aplikace' and p.proname = 'zk_napln';
  a := $t$  smaz := aplikace.zk_smaz(f);$t$;
  if position(a in d) = 0 then raise exception 'zk_napln: nenalezeno místo'; end if;
  execute replace(d, a, a || $t$
  perform aplikace.zk_prani(f);$t$);
end $do$;
