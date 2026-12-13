-- Zkušební prostředí jako Kabinet: mateřská firma se dvěma provozovnami a dvě franšízy (13. 12. 2026).
-- zk_napln: křesla v pořadí provozoven, holič 4 stříhá v druhé provozovně; zk_prani: první dotazník (dotaznik_odpoved) pro holiče 1, 2, 4, 5, 6
-- (holič 3 zůstává nový bez dotazníku); zk_smaz maže i dotazník; zk_napln_mala: malá franšíza (3 holiči, 2+ křesla); zk_napln_vse: všechny zkušební firmy.
do $do$
declare d text; i int; fce text; r text[];
  napln text[] := array[
    ['array_agg(x.id order by x.poradi) into k', 'array_agg(x.id order by p.id, x.poradi) into k'],
    ['coalesce(array_length(k, 1), 0) < 4 then raise exception ''Zkušební firma má mít aspoň 6 holičů a 4 křesla.''', 'coalesce(array_length(k, 1), 0) < 6 then raise exception ''Mateřská zkušební firma má mít aspoň 6 holičů a 6 křesel.'''],
    ['(4, 3, ''{0,1,2,3,4}'', 10, 15, ''smena'')', '(4, 5, ''{0,1,2,3,4}'', 10, 15, ''smena''), (5, 6, ''{5}'', 9, 13, ''smena'')']];
  smaz text[] := array[
    ['delete from public.dotaznik_hodiny where holic_id = any(h);', E'delete from public.dotaznik_hodiny where holic_id = any(h);\n  delete from public.dotaznik_odpoved where holic_id = any(h);']];
  prani text[] := array[
    ['array_agg(q.id order by q.poradi) into k', 'array_agg(q.id order by p.id, q.poradi) into k'],
    ['delete from public.dotaznik_hodiny where holic_id = any(h);', E'delete from public.dotaznik_hodiny where holic_id = any(h);\n  delete from public.dotaznik_odpoved where holic_id = any(h);'],
    ['and holic_id is distinct from h[x.ho];', $t$and holic_id is distinct from h[x.ho];
    -- první dotazník (z něj správa staví karty holičů a tabulku nájmu); holič 3 je nový a dotazník nemá
    if x.ho <> 3 then
      insert into public.dotaznik_odpoved (jmeno, provozovna, hodin, delka, nemuzu, najem, bloky, holic_id, cele_jmeno, poznamka)
      select o.zobrazene, p.zkratka, x.chce, del,
             (select jsonb_object_agg(dny[g + 1], case when g = any(x.dn) then to_jsonb(x.nm) else to_jsonb(vse) end) from generate_series(0, 4) g),
             jsonb_build_object('mesice', (select jsonb_object_agg(to_char(date_trunc('month', dnes) - make_interval(months => mm), 'YYYY-MM'), x.hs * 220) from generate_series(1, 3) mm), 'prumer', x.hs * 220),
             jsonb_build_object('poradi', '[4, 3]'::jsonb, 'smeny_tyden', x.sm, 'prani',
               (select jsonb_object_agg(bl::text, (select jsonb_object_agg(dny[g + 1],
                  (select jsonb_object_agg(z::text, case when z = any(x.nm) then 0 when z = any(x.ur) then 3 when z = any(x.sp) then 2 else 1 end) from generate_series(8, 17, bl) z))
                  from unnest(x.dn) g)) from unnest(array[3, 4]) bl)),
             o.id, o.cele_jmeno, 'Zkušební dotazník (generátor zkušební firmy).'
        from analytika.holic o join analytika.provozovna p on p.id = o.provozovna_id where o.id = h[x.ho];
    end if;$t$]];
begin
  foreach fce in array array['zk_napln', 'zk_smaz', 'zk_prani'] loop
    select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'aplikace' and p.proname = fce;
    r := case fce when 'zk_napln' then napln when 'zk_smaz' then smaz else prani end;
    for i in 1..array_length(r, 1) loop
      if position(r[i][1] in d) = 0 then raise exception '%: nenalezeno místo %', fce, i; end if;
      d := replace(d, r[i][1], r[i][2]);
    end loop;
    if fce = 'zk_prani' then
      if d !~ '''\{8,18,19\}'',\s+''\{3\}''' then raise exception 'zk_prani: nenalezena křesla holiče 4'; end if;
      d := regexp_replace(d, '(''\{8,18,19\}'',\s+)''\{3\}''', '\1''{5}''');
    end if;
    execute d;
  end loop;
end $do$;

create or replace function aplikace.zk_napln_mala(p_firma integer) returns jsonb
language plpgsql security definer set search_path to '' as $function$
declare f int := p_firma; h int[]; k int[]; ted timestamp := now() at time zone 'Europe/Prague'; dnes date; hod int; w0 date; smaz jsonb;
  pr text[] := array['Stálý', 'Mailový', 'Telefonní', 'Bezkontaktní', 'Běžný', 'Druhý'];
begin
  if not coalesce((select zkusebni from analytika.firma where id = f), false) then raise exception 'Tohle není zkušební firma.'; end if;
  dnes := ted::date; hod := extract(hour from ted)::int; w0 := date_trunc('week', dnes)::date;
  select array_agg(id order by id) into h from analytika.holic where firma_id = f and zkusebni and aktivni;
  select array_agg(x.id order by p.id, x.poradi) into k from analytika.kreslo x join analytika.provozovna p on p.id = x.provozovna_id where p.firma_id = f and x.aktivni;
  if coalesce(array_length(h, 1), 0) < 3 or coalesce(array_length(k, 1), 0) < 2 then raise exception 'Zkušební franšíza má mít aspoň 3 holiče a 2 křesla.'; end if;
  smaz := aplikace.zk_smaz(f);

  insert into aplikace.tyden (firma_id, od, stav, kdo, schvalil, schvaleno, zverejnil, zverejneno)
  select f, w0 + 7 * i, case when i = -1 then 'vyuctovano' when i = 5 then 'schvaleno' else 'zverejneno' end, 'zkušební data',
         'zkušební data', now(), case when i < 5 then 'zkušební data' end, case when i < 5 then now() end
    from generate_series(-1, 5) i
  on conflict (firma_id, od) do update set stav = excluded.stav, kdo = excluded.kdo, schvalil = excluded.schvalil, schvaleno = excluded.schvaleno,
    zverejnil = excluded.zverejnil, zverejneno = excluded.zverejneno, zmeneno = now();

  insert into aplikace.smena (tyden_od, kreslo_id, holic_id, den, hod_od, hod_do, druh, firma_id)
  select w0 + 7 * i, k[x.kr], h[x.ho], d, x.a, x.b, 'smena', f
    from generate_series(-1, 5) i,
         (values (1, 1, '{0,1,2,3,4}'::int[], 9, 13), (2, 2, '{0,1,2,3,4}', 13, 18), (3, 1, '{0,2,4}', 14, 18), (1, 2, '{5}', 9, 13)) x(ho, kr, dny, a, b),
         unnest(x.dny) d;

  insert into aplikace.zakaznik (holic_id, jmeno, prijmeni, email, telefon, zkusebni, pripominat, souhlas_kdy)
  select h[ho], x.jm, pr[x.n], case when x.mail then 'zk' || h[ho] || '-' || x.n || '@example.invalid' end,
         case when x.tel then '+420700' || lpad((h[ho] * 100 + x.n)::text, 6, '0') end, true, false, case when x.mail then now() end
    from generate_series(1, 3) ho,
         (values (1, 'Adam', false, true), (2, 'Boris', true, false), (3, 'Cyril', false, true), (4, 'David', false, false), (5, 'Emil', false, true), (6, 'Filip', false, true)) x(n, jm, mail, tel);

  insert into aplikace.rezervace_strihu (holic_id, zacatek, konec, zakaznik, sluzba, zkusebni, zakaznik_id, puvod, bez_preference, druh, pripomenuto)
  select s.holic_id, x.dd::timestamp + make_interval(hours => hh), x.dd::timestamp + make_interval(hours => hh + 1), z.jmeno,
         (array['Střih', 'Střih a vousy', 'Vousy'])[1 + hh % 3], true, z.id, 'zakaznik', x.n = 6, 'pansky', now()
    from aplikace.smena s
    cross join lateral generate_series(s.hod_od, s.hod_do - 1) hh
    cross join lateral (select s.tyden_od + s.den dd, 1 + (extract(doy from s.tyden_od + s.den)::int + hh) % 6 n) x
    join aplikace.zakaznik z on z.holic_id = s.holic_id and z.prijmeni = pr[x.n]
   where s.firma_id = f and s.tyden_od between w0 - 7 and w0 + 14
     and ((extract(doy from x.dd)::int * 3 + hh * 7 + s.holic_id) % 10 < 6 or (x.dd = dnes and hh in (hod, hod + 1)))
  on conflict (holic_id, zacatek) where zruseno is null do nothing;

  insert into aplikace.prijem (holic_id, kdy, den, castka, zpusob, strih_id, zkusebni)
  select r.holic_id, r.konec at time zone 'Europe/Prague', r.zacatek::date, case r.sluzba when 'Střih' then 450 when 'Vousy' then 300 else 650 end,
         case when r.id % 2 = 0 then 'hotove' else 'qr' end, r.id, true
    from aplikace.rezervace_strihu r where r.holic_id = any(h) and r.zruseno is null and r.konec <= ted;

  return jsonb_build_object('firma', f, 'dnes', dnes, 't0', w0,
    'kresel_v_rozpisu', (select count(*) from aplikace.smena where firma_id = f),
    'zakazniku', (select count(*) from aplikace.zakaznik where holic_id = any(h)),
    'strihu', (select count(*) from aplikace.rezervace_strihu where holic_id = any(h) and zruseno is null),
    'plateb', (select count(*) from aplikace.prijem where holic_id = any(h)));
end $function$;

create or replace function aplikace.zk_napln_vse() returns jsonb
language plpgsql security definer set search_path to '' as $function$
declare x record; v jsonb := '[]';
begin
  for x in select f.id, (select count(*) from analytika.holic h where h.firma_id = f.id and h.zkusebni and h.aktivni) n from analytika.firma f where f.zkusebni order by f.id loop
    v := v || case when x.n >= 6 then aplikace.zk_napln(x.id) - 'pred_tim' - 'tydny' else aplikace.zk_napln_mala(x.id) end;
  end loop;
  return v;
end $function$;
revoke all on function aplikace.zk_napln_mala(integer) from public, anon, authenticated;
revoke all on function aplikace.zk_napln_vse() from public, anon, authenticated;
