-- Objednání (Keksa 10. 12. 2026, připomínky k analýze web × aplikace): pánský / dámský střih jako vlastnost holiče, telefon, poznámka pro holiče,
-- potvrzení seznámení se zpracováním osobních údajů, volba „je mi jedno, která firma“ (p_firma = 'vse').

alter table analytika.holic add column if not exists strih_pansky boolean not null default true, add column if not exists strih_damsky boolean not null default false;
alter table aplikace.zakaznik add column if not exists telefon text, add column if not exists souhlas_kdy timestamptz;
alter table aplikace.rezervace_strihu add column if not exists druh text check (druh in ('pansky', 'damsky')), add column if not exists poznamka text check (poznamka is null or char_length(poznamka) <= 300);

create or replace function public.strih_objednani(p_zk boolean default false, p_firma text default null) returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare zk boolean := coalesce(p_zk, false); t timestamp; fid int; fa text := nullif(lower(btrim(coalesce(p_firma, ''))), ''); vse boolean;
begin
  vse := fa = 'vse';
  if not coalesce(vse, false) then
    vse := false;
    select f.id into fid from analytika.firma f where case when fa is null then f.id = 1 else f.odkaz = fa or f.id::text = fa end order by f.id limit 1;
    if fid is null then return jsonb_build_object('stav', 'neplatna'); end if;
  end if;
  if not zk and not exists (select 1 from aplikace.faze3_firma s where s.stav = 'ostre' and (vse or s.firma_id = fid)) then return jsonb_build_object('stav', 'vypnuto'); end if;
  t := aplikace.ted(zk);
  return jsonb_build_object('stav', 'ok', 'zkusebni', zk, 'firma', case when vse then 'Kabinet holičů – všechny provozovny' else (select f.nazev from analytika.firma f where f.id = fid) end,
    'sluzby', jsonb_build_array('Střih', 'Střih a vousy', 'Vousy'), 'odkaz', case when vse then 'vse' else (select coalesce(f.odkaz, f.id::text) from analytika.firma f where f.id = fid) end,
    'firmy', (select jsonb_agg(jsonb_build_object('odkaz', coalesce(f.odkaz, f.id::text), 'nazev', f.nazev,
        'adresa', (select string_agg(distinct p.adresa, ' · ') from analytika.provozovna p where p.firma_id = f.id and p.adresa is not null)) order by f.id) from analytika.firma f),
    'provozovny', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'nazev', p.nazev, 'adresa', coalesce(p.adresa, '')) order by p.id), '[]'::jsonb) from analytika.provozovna p where vse or p.firma_id = fid),
    'holici', (select coalesce(jsonb_agg(jsonb_build_object('id', h.id, 'jmeno', coalesce(h.zobrazene, h.jmeno), 'bez', h.bez_preference, 'pansky', h.strih_pansky, 'damsky', h.strih_damsky, 'volne', q.volne, 'prov', q.prov) order by coalesce(h.zobrazene, h.jmeno)), '[]'::jsonb)
       from analytika.holic h cross join lateral (
         select jsonb_agg(to_char(x.z, 'YYYY-MM-DD"T"HH24:MI') order by x.z) volne, jsonb_agg(x.pid order by x.z) prov
           from (select v as z, aplikace.strih_kde(h.id, v) as pid from aplikace.strih_volne(h.id, null, 600, t) v) x
           join analytika.provozovna p on p.id = x.pid and (vse or p.firma_id = fid)) q
      where h.aktivni and h.zkusebni = zk and aplikace.faze3_stav(h.id) in ('ostre', case when zk then 'zkusebne' end) and q.volne is not null));
end $$;

drop function if exists public.strih_objednej(integer, timestamp, text, text, text, boolean, integer, text);
create or replace function public.strih_objednej(p_hid integer, p_z timestamp, p_sluzba text, p_jmeno text, p_email text, p_zk boolean default false, p_prov integer default null, p_firma text default null,
  p_druh text default null, p_telefon text default null, p_poznamka text default null, p_souhlas boolean default null)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare zk boolean := coalesce(p_zk, false); t timestamp; e text := lower(btrim(coalesce(p_email, ''))); j text := btrim(coalesce(p_jmeno, '')); z aplikace.zakaznik; nid bigint;
  hid int := nullif(p_hid, 0); bez boolean := false; pid int; fa text := nullif(lower(btrim(coalesce(p_firma, ''))), ''); druh text := coalesce(nullif(btrim(coalesce(p_druh, '')), ''), 'pansky');
  tel text := regexp_replace(coalesce(p_telefon, ''), '[^0-9+]', '', 'g'); pozn text := nullif(btrim(coalesce(p_poznamka, '')), '');
begin
  if p_sluzba is null or p_sluzba not in ('Střih', 'Střih a vousy', 'Vousy') or druh not in ('pansky', 'damsky') or length(j) < 1 or length(j) > 40 or length(e) > 120 or e !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'
     or char_length(coalesce(pozn, '')) > 300 then
    return jsonb_build_object('ok', false, 'duvod', 'udaje');
  end if;
  if tel !~ '^\+?[0-9]{9,15}$' then return jsonb_build_object('ok', false, 'duvod', 'telefon'); end if;
  if p_souhlas is not true then return jsonb_build_object('ok', false, 'duvod', 'souhlas'); end if;
  t := aplikace.ted(zk);
  if hid is null then
    -- Termín bez výběru holiče: PRACOVNÍ pravidlo – holič s nejméně takto přidělenými zákazníky v týdnu, při shodě s nejméně objednávkami ten den.
    if p_z is null then return jsonb_build_object('ok', false, 'duvod', 'obsazeno'); end if;
    bez := true;
    select h.id into hid from analytika.holic h
     where h.aktivni and h.zkusebni = zk and h.bez_preference and aplikace.faze3_stav(h.id) in ('ostre', case when zk then 'zkusebne' end)
       and case when druh = 'damsky' then h.strih_damsky else h.strih_pansky end
       and exists (select 1 from analytika.provozovna pp where pp.id = aplikace.strih_kde(h.id, p_z) and (pp.id = p_prov or (p_prov is null and (fa = 'vse' or pp.firma_id =
           (select f.id from analytika.firma f where case when fa is null then f.id = 1 else f.odkaz = fa or f.id::text = fa end order by f.id limit 1)))))
       and exists (select 1 from aplikace.strih_volne(h.id, p_z::date, 600, t) x where x = p_z)
     order by (select count(*) from aplikace.rezervace_strihu r where r.holic_id = h.id and r.bez_preference and r.zruseno is null
                  and r.zacatek >= date_trunc('week', p_z) and r.zacatek < date_trunc('week', p_z) + interval '7 days'),
              (select count(*) from aplikace.rezervace_strihu r where r.holic_id = h.id and r.zruseno is null and r.zacatek::date = p_z::date), h.id
     limit 1;
    if hid is null then return jsonb_build_object('ok', false, 'duvod', 'obsazeno'); end if;
  end if;
  if not exists (select 1 from analytika.holic h where h.id = hid and h.aktivni and h.zkusebni = zk and aplikace.faze3_stav(h.id) in ('ostre', case when zk then 'zkusebne' end)) then return jsonb_build_object('ok', false, 'duvod', 'vypnuto'); end if;
  if not exists (select 1 from analytika.holic h where h.id = hid and case when druh = 'damsky' then h.strih_damsky else h.strih_pansky end) then return jsonb_build_object('ok', false, 'duvod', 'druh'); end if;
  -- zkušební režim: jen adresy zkušebních zákazníků téhož holiče (rozlišení za plusem smí být jiné), aby zkušební pošta nešla cizím lidem
  if zk and not exists (select 1 from aplikace.zakaznik q where q.holic_id = hid and q.zkusebni and q.email is not null
                          and regexp_replace(lower(q.email), '\+[^@]*@', '@') = regexp_replace(e, '\+[^@]*@', '@')) then
    return jsonb_build_object('ok', false, 'duvod', 'zkusebni_email');
  end if;
  if p_z is null or not exists (select 1 from aplikace.strih_volne(hid, p_z::date, 600, t) x where x = p_z) then return jsonb_build_object('ok', false, 'duvod', 'obsazeno'); end if;
  select * into z from aplikace.zakaznik q where q.holic_id = hid and q.zkusebni = zk and lower(q.email) = e order by q.id limit 1;
  if not found then
    insert into aplikace.zakaznik (holic_id, jmeno, email, zkusebni, telefon, souhlas_kdy) values (hid, j, e, zk, tel, now()) returning * into z;
  else
    update aplikace.zakaznik set telefon = tel, souhlas_kdy = now() where id = z.id;
  end if;
  if (select count(*) from aplikace.rezervace_strihu r where r.zakaznik_id = z.id and r.zruseno is null and r.zacatek > t and r.puvod = 'zakaznik') >= 3 then
    return jsonb_build_object('ok', false, 'duvod', 'limit');
  end if;
  begin
    insert into aplikace.rezervace_strihu (holic_id, zacatek, konec, zakaznik, sluzba, zkusebni, zakaznik_id, puvod, bez_preference, druh, poznamka)
    values (hid, p_z, p_z + interval '1 hour', z.jmeno, p_sluzba, zk, z.id, 'zakaznik', bez, druh, pozn) returning id into nid;
  exception when unique_violation then return jsonb_build_object('ok', false, 'duvod', 'obsazeno');
  end;
  perform aplikace.strih_email('potvrzeni', nid);
  pid := aplikace.strih_kde(hid, p_z);
  return jsonb_build_object('ok', true, 'termin', aplikace.termin_text(p_z), 'bez', bez,
    'holic', (select coalesce(h.zobrazene, h.jmeno) from analytika.holic h where h.id = hid), 'o_mne', (select h.o_mne from analytika.holic h where h.id = hid),
    'provozovna', (select p.nazev from analytika.provozovna p where p.id = pid), 'adresa', (select p.adresa from analytika.provozovna p where p.id = pid));
end $$;
revoke all on function public.strih_objednej(integer, timestamp, text, text, text, boolean, integer, text, text, text, text, boolean) from public;
grant execute on function public.strih_objednej(integer, timestamp, text, text, text, boolean, integer, text, text, text, text, boolean) to anon, authenticated;

-- Holič vidí u střihu druh, poznámku, telefon a to, že zákazník přišel bez výběru holiče.
do $$ declare d text := pg_get_functiondef('public.app_moje_strihy(integer)'::regprocedure); a text := $a$'sluzba', r.sluzba,$a$;
begin
  if position(a in d) = 0 then raise exception 'app_moje_strihy: hledaný text chybí'; end if;
  execute replace(d, a, a || $b$ 'druh', r.druh, 'poznamka', r.poznamka, 'bez', r.bez_preference, 'telefon', z.telefon,$b$);
end $$;

-- Holič: pánský a dámský střih v nastavení.
do $$ declare d text := pg_get_functiondef('public.app_strih_volby(boolean,boolean,jsonb)'::regprocedure); a text := $a$'bez_preference', (select h.bez_preference from analytika.holic h where h.id = hid),$a$;
begin
  if position(a in d) = 0 then raise exception 'app_strih_volby: hledaný text chybí'; end if;
  execute replace(d, a, a || $b$ 'pansky', (select h.strih_pansky from analytika.holic h where h.id = hid), 'damsky', (select h.strih_damsky from analytika.holic h where h.id = hid),$b$);
end $$;

drop function if exists public.app_strih_profil(boolean, text);
create or replace function public.app_strih_profil(p_bez boolean, p_o_mne text, p_pansky boolean default null, p_damsky boolean default null) returns void language plpgsql security definer set search_path to '' as $$
declare hid int; h analytika.holic; t text := nullif(btrim(coalesce(p_o_mne, '')), ''); np boolean; nd boolean;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  hid := analytika.muj_holic();
  select * into h from analytika.holic x where x.id = hid and x.aktivni;
  if h.id is null then raise exception 'Tohle nastavení je jen pro holiče.' using errcode = '42501'; end if;
  if char_length(coalesce(t, '')) > 400 then raise exception 'Text o tobě je moc dlouhý (nejvýš 400 znaků).'; end if;
  np := coalesce(p_pansky, h.strih_pansky); nd := coalesce(p_damsky, h.strih_damsky);
  if not np and not nd then raise exception 'Vyber aspoň pánský, nebo dámský střih.'; end if;
  if h.bez_preference is distinct from coalesce(p_bez, h.bez_preference) or h.o_mne is distinct from t or h.strih_pansky <> np or h.strih_damsky <> nd then
    insert into aplikace.zmena (kdo, oblast, klic, pred, po, firma_id) values (aplikace.kdo(), 'holic_profil', hid::text,
      jsonb_build_object('bez_preference', h.bez_preference, 'o_mne', h.o_mne, 'pansky', h.strih_pansky, 'damsky', h.strih_damsky),
      jsonb_build_object('bez_preference', coalesce(p_bez, h.bez_preference), 'o_mne', t, 'pansky', np, 'damsky', nd), h.firma_id);
    update analytika.holic set bez_preference = coalesce(p_bez, bez_preference), o_mne = t, strih_pansky = np, strih_damsky = nd where id = hid;
  end if;
end $$;
revoke all on function public.app_strih_profil(boolean, text, boolean, boolean) from public, anon;
grant execute on function public.app_strih_profil(boolean, text, boolean, boolean) to authenticated;

-- Zkušební holiči: Testovací holič a Testovací holič 2 stříhají i dámy.
update analytika.holic set strih_damsky = true where zkusebni and id in (47, 53);
