-- Fáze 3: zákazník se objedná sám, smí svůj termín zrušit odkazem, holič domluví další termín po střihu.
-- Rozhodnutí 9. 12. 2026: rezervace platí hned, objednat jde jen do zveřejněných týdnů, další termín za 3 až 6 týdnů.

alter table aplikace.rezervace_strihu add column if not exists token text unique, add column if not exists puvod text;
alter table aplikace.faze3_volby add column if not exists zkusebni_holici int[] not null default '{}';
update aplikace.faze3_volby set zkusebni_holici = coalesce((select array_agg(h.id order by h.id) from analytika.holic h where h.jmeno like 'TESTOVACI HOLIC%'), '{}') where id = 1;

-- Volné termíny: jen zveřejněné týdny (dočasné pravidlo 9–17 zrušeno); p_ted = „teď“ (u zkušebních dat posunuté).
drop function if exists aplikace.strih_volne(integer, date, integer);
create function aplikace.strih_volne(p_hid int, p_od date, p_max int, p_ted timestamp default null) returns setof timestamp language sql stable security definer set search_path to '' as $$
  with ted as (select coalesce(p_ted, (now() at time zone 'Europe/Prague')::timestamp) as t)
  select k.z from (
    select distinct (s.tyden_od + s.den)::timestamp + make_interval(hours => g.h) as z
      from aplikace.smena s join aplikace.tyden w on w.od = s.tyden_od and w.stav in ('zverejneno', 'vyuctovano') cross join lateral generate_series(s.hod_od, s.hod_do - 1) g(h)
     where s.holic_id = p_hid and not exists (select 1 from aplikace.uvolneni u where u.smena_id = s.id and g.h >= u.hod_od and g.h < u.hod_do)) k, ted
   where k.z > ted.t and k.z::date >= coalesce(p_od, ted.t::date) and k.z < ted.t::date + 43
     and not exists (select 1 from aplikace.rezervace_strihu r where r.holic_id = p_hid and r.zruseno is null and r.zacatek < k.z + interval '1 hour' and r.konec > k.z)
   order by k.z limit greatest(1, least(coalesce(p_max, 12), 600));
$$;
revoke all on function aplikace.strih_volne(int, date, int, timestamp) from public, anon, authenticated;

-- E-mail zákazníkovi: potvrzení a připomenutí nově nesou odkaz na zrušení termínu.
create or replace function aplikace.strih_email(p_typ text, p_strih_id bigint, p_nabidka_id bigint default null) returns bigint language plpgsql security definer set search_path to '' as $$
declare r aplikace.rezervace_strihu; z aplikace.zakaznik; v aplikace.strih_volby; h text; uvod text; telo text; predmet text; n aplikace.strih_nabidka; t timestamp; nid bigint;
begin
  select * into r from aplikace.rezervace_strihu where id = p_strih_id;
  select * into z from aplikace.zakaznik where id = r.zakaznik_id;
  if z.email is null then return null; end if;
  select * into v from aplikace.strih_volby where holic_id = r.holic_id;
  select coalesce(x.zobrazene, x.jmeno) into h from analytika.holic x where x.id = r.holic_id;
  uvod := coalesce(nullif(btrim(case p_typ when 'pripomenuti' then v.text_pripomenuti when 'zruseni' then v.text_zruseni else v.text_potvrzeni end), ''), aplikace.strih_vychozi_text(p_typ));
  predmet := case p_typ when 'pripomenuti' then 'Připomenutí: střih ' || aplikace.termin_text(r.zacatek)
                        when 'zruseni' then 'Zrušený termín: střih ' || aplikace.termin_text(r.zacatek)
                        else 'Potvrzeno: střih ' || aplikace.termin_text(r.zacatek) end || ' – Kabinet holičů';
  telo := uvod || E'\n\n' || case when p_typ = 'zruseni' then 'Zrušený termín:' else 'Shrnutí rezervace:' end
    || E'\nProvozovatel: Kabinet holičů' || coalesce(E'\nSlužba: ' || r.sluzba, '')
    || E'\nTermín: ' || aplikace.termin_text(r.zacatek) || '–' || to_char(r.konec, 'FMHH24:MI') || E'\nHolič: ' || coalesce(h, '');
  if p_typ = 'zruseni' and p_nabidka_id is not null then
    select * into n from aplikace.strih_nabidka where id = p_nabidka_id;
    telo := telo || E'\n\nNabízím vám nový termín. Stačí klepnout na ten, který se vám hodí:';
    foreach t in array n.terminy loop
      telo := telo || E'\n- ' || aplikace.termin_text(t) || ': ' || aplikace.termin_adresa() || n.token || '&z=' || to_char(t, 'YYYY-MM-DD"T"HH24:MI');
    end loop;
    telo := telo || E'\n\nTermíny nejsou blokované – platí, dokud si je nevezme někdo jiný.';
  end if;
  if p_typ in ('potvrzeni', 'pripomenuti') then
    if r.token is null then
      r.token := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
      update aplikace.rezervace_strihu set token = r.token where id = r.id;
    end if;
    telo := telo || E'\n\nTermín se vám nehodí? Zrušíte ho tady: ' || replace(aplikace.termin_adresa(), '?t=', '?s=') || r.token;
  end if;
  insert into aplikace.email_zakaznik (typ, holic_id, strih_id, komu, predmet, telo, zkusebni)
    values (p_typ, r.holic_id, r.id, lower(z.email), predmet, telo, r.zkusebni and z.zkusebni) returning id into nid;
  return nid;
end $$;

-- Objednání: seznam holičů a jejich volných hodin. Skuteční holiči jen při zapnuté fázi 3, zkušební jen ve zkušebním režimu.
create or replace function public.strih_objednani(p_zk boolean default false) returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare v aplikace.faze3_volby; zk boolean := coalesce(p_zk, false); t timestamp;
begin
  select * into v from aplikace.faze3_volby where id = 1;
  if not zk and not coalesce(v.ostra, false) then return jsonb_build_object('stav', 'vypnuto'); end if;
  t := aplikace.ted(zk);
  return jsonb_build_object('stav', 'ok', 'zkusebni', zk, 'sluzby', jsonb_build_array('Střih', 'Střih a vousy', 'Vousy'),
    'holici', (select coalesce(jsonb_agg(jsonb_build_object('id', h.id, 'jmeno', coalesce(h.zobrazene, h.jmeno), 'volne', q.volne) order by coalesce(h.zobrazene, h.jmeno)), '[]'::jsonb)
       from analytika.holic h cross join lateral (select jsonb_agg(to_char(x, 'YYYY-MM-DD"T"HH24:MI') order by x) volne from aplikace.strih_volne(h.id, null, 600, t) x) q
      where h.aktivni and (h.id = any(v.zkusebni_holici)) = zk and q.volne is not null));
end $$;
revoke all on function public.strih_objednani(boolean) from public;
grant execute on function public.strih_objednani(boolean) to anon, authenticated;

create or replace function public.strih_objednej(p_hid int, p_z timestamp, p_sluzba text, p_jmeno text, p_email text, p_zk boolean default false) returns jsonb language plpgsql security definer set search_path to '' as $$
declare v aplikace.faze3_volby; zk boolean := coalesce(p_zk, false); t timestamp; e text := lower(btrim(coalesce(p_email, ''))); j text := btrim(coalesce(p_jmeno, '')); z aplikace.zakaznik; nid bigint;
begin
  select * into v from aplikace.faze3_volby where id = 1;
  if not zk and not coalesce(v.ostra, false) then return jsonb_build_object('ok', false, 'duvod', 'vypnuto'); end if;
  if not exists (select 1 from analytika.holic h where h.id = p_hid and h.aktivni and (h.id = any(v.zkusebni_holici)) = zk) then return jsonb_build_object('ok', false, 'duvod', 'udaje'); end if;
  if p_sluzba is null or p_sluzba not in ('Střih', 'Střih a vousy', 'Vousy') or length(j) < 1 or length(j) > 40 or length(e) > 120 or e !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then
    return jsonb_build_object('ok', false, 'duvod', 'udaje');
  end if;
  -- zkušební režim: jen adresy zkušebních zákazníků téhož holiče (rozlišení za plusem smí být jiné), aby zkušební pošta nešla cizím lidem
  if zk and not exists (select 1 from aplikace.zakaznik q where q.holic_id = p_hid and q.zkusebni and q.email is not null
                          and regexp_replace(lower(q.email), '\+[^@]*@', '@') = regexp_replace(e, '\+[^@]*@', '@')) then
    return jsonb_build_object('ok', false, 'duvod', 'zkusebni_email');
  end if;
  t := aplikace.ted(zk);
  if p_z is null or not exists (select 1 from aplikace.strih_volne(p_hid, p_z::date, 600, t) x where x = p_z) then return jsonb_build_object('ok', false, 'duvod', 'obsazeno'); end if;
  select * into z from aplikace.zakaznik q where q.holic_id = p_hid and q.zkusebni = zk and lower(q.email) = e order by q.id limit 1;
  if not found then
    insert into aplikace.zakaznik (holic_id, jmeno, email, zkusebni) values (p_hid, j, e, zk) returning * into z;
  end if;
  if (select count(*) from aplikace.rezervace_strihu r where r.zakaznik_id = z.id and r.zruseno is null and r.zacatek > t and r.puvod = 'zakaznik') >= 3 then
    return jsonb_build_object('ok', false, 'duvod', 'limit');
  end if;
  begin
    insert into aplikace.rezervace_strihu (holic_id, zacatek, konec, zakaznik, sluzba, zkusebni, zakaznik_id, puvod)
    values (p_hid, p_z, p_z + interval '1 hour', z.jmeno, p_sluzba, zk, z.id, 'zakaznik') returning id into nid;
  exception when unique_violation then return jsonb_build_object('ok', false, 'duvod', 'obsazeno');
  end;
  perform aplikace.strih_email('potvrzeni', nid);
  return jsonb_build_object('ok', true, 'termin', aplikace.termin_text(p_z), 'holic', (select coalesce(h.zobrazene, h.jmeno) from analytika.holic h where h.id = p_hid));
end $$;
revoke all on function public.strih_objednej(int, timestamp, text, text, text, boolean) from public;
grant execute on function public.strih_objednej(int, timestamp, text, text, text, boolean) to anon, authenticated;

-- Zákazník a jeho termín (odkaz z potvrzení nebo připomenutí): stav a zrušení.
create or replace function public.strih_muj(p_token text) returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare r aplikace.rezervace_strihu;
begin
  if p_token is null or length(p_token) < 32 then return jsonb_build_object('stav', 'neplatna'); end if;
  select * into r from aplikace.rezervace_strihu where token = p_token;
  if not found then return jsonb_build_object('stav', 'neplatna'); end if;
  return jsonb_build_object('stav', case when r.zruseno is not null then 'zruseno' when r.zacatek <= aplikace.ted(r.zkusebni) then 'probehlo' else 'platny' end,
    'termin', aplikace.termin_text(r.zacatek) || '–' || to_char(r.konec, 'FMHH24:MI'), 'sluzba', r.sluzba,
    'holic', (select coalesce(h.zobrazene, h.jmeno) from analytika.holic h where h.id = r.holic_id));
end $$;
revoke all on function public.strih_muj(text) from public;
grant execute on function public.strih_muj(text) to anon, authenticated;

create or replace function public.strih_muj_zrus(p_token text) returns jsonb language plpgsql security definer set search_path to '' as $$
declare r aplikace.rezervace_strihu;
begin
  if p_token is null or length(p_token) < 32 then return jsonb_build_object('ok', false, 'duvod', 'neplatna'); end if;
  select * into r from aplikace.rezervace_strihu where token = p_token for update;
  if not found then return jsonb_build_object('ok', false, 'duvod', 'neplatna'); end if;
  if r.zruseno is not null then return jsonb_build_object('ok', false, 'duvod', 'zruseno'); end if;
  if r.zacatek <= aplikace.ted(r.zkusebni) then return jsonb_build_object('ok', false, 'duvod', 'probehlo'); end if;
  update aplikace.rezervace_strihu set zruseno = now() where id = r.id;
  insert into aplikace.zprava (od_email, od_role, cil, komu_holic_id, text, email)
  values ('zakaznik', 'Zákazník', 'holic', r.holic_id,
          'Zákazník ' || r.zakaznik || ' zrušil termín ' || aplikace.termin_text(r.zacatek) || coalesce(' (' || r.sluzba || ')', '') || '. Termín je zase volný.'
            || case when r.zkusebni then ' [zkušební data]' else '' end, false);
  return jsonb_build_object('ok', true, 'termin', aplikace.termin_text(r.zacatek));
end $$;
revoke all on function public.strih_muj_zrus(text) from public;
grant execute on function public.strih_muj_zrus(text) to anon, authenticated;

-- Další termín po střihu: bez p_z vrátí volné termíny kolem data za p_tydnu týdnů, s p_z rezervaci založí.
create or replace function public.app_strih_dalsi(p_strih_id bigint, p_tydnu int default null, p_z timestamp default null) returns jsonb language plpgsql security definer set search_path to '' as $$
declare hid int; r aplikace.rezervace_strihu; c timestamp; t timestamp; nid bigint; eid bigint;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  hid := analytika.muj_holic();
  if hid is null then raise exception 'Další termín domlouvá jen holič.' using errcode = '42501'; end if;
  select * into r from aplikace.rezervace_strihu where id = p_strih_id and holic_id = hid;
  if not found then raise exception 'Střih jsem nenašel.'; end if;
  t := aplikace.ted(r.zkusebni);
  if p_z is null then
    if p_tydnu is null or p_tydnu < 1 or p_tydnu > 6 then raise exception 'Zvol, za kolik týdnů.'; end if;
    c := r.zacatek + make_interval(weeks => p_tydnu);
    return jsonb_build_object('cil', aplikace.termin_text(c),
      'zverejneno', exists (select 1 from aplikace.tyden w where w.od = date_trunc('week', c)::date and w.stav in ('zverejneno', 'vyuctovano')),
      'terminy', (select coalesce(jsonb_agg(jsonb_build_object('z', to_char(q.x, 'YYYY-MM-DD"T"HH24:MI'), 't', aplikace.termin_text(q.x), 'presne', q.x = c) order by q.p), '[]'::jsonb)
                    from (select x, row_number() over (order by abs(extract(epoch from x - c))) p
                            from aplikace.strih_volne(hid, (c - interval '7 days')::date, 600, t) x where x <= c + interval '7 days') q where q.p <= 8));
  end if;
  if not exists (select 1 from aplikace.strih_volne(hid, p_z::date, 600, t) x where x = p_z) then raise exception 'Tenhle termín už není volný.'; end if;
  begin
    insert into aplikace.rezervace_strihu (holic_id, zacatek, konec, zakaznik, sluzba, zkusebni, zakaznik_id, puvod)
    values (hid, p_z, p_z + interval '1 hour', r.zakaznik, r.sluzba, r.zkusebni, r.zakaznik_id, 'dalsi') returning id into nid;
  exception when unique_violation then raise exception 'Tenhle termín už není volný.';
  end;
  eid := aplikace.strih_email('potvrzeni', nid);
  return jsonb_build_object('termin', aplikace.termin_text(p_z), 'email', eid is not null);
end $$;
revoke all on function public.app_strih_dalsi(bigint, int, timestamp) from public, anon;
grant execute on function public.app_strih_dalsi(bigint, int, timestamp) to authenticated;
