-- Objednání z pohledu zákazníka (Keksa 10. 12. 2026): termín bez výběru holiče, text „O mně“, odkaz na objednání pro každou firmu,
-- počet týdnů dopředu jako parametr firmy. Pravidlo přidělení holiče je PRACOVNÍ (čeká na schůzku s majitelem 15. 12. 2026).

alter table analytika.holic add column if not exists bez_preference boolean not null default false,
  add column if not exists o_mne text check (o_mne is null or char_length(o_mne) <= 400);
alter table analytika.firma add column if not exists objednani_tydnu int not null default 7 check (objednani_tydnu between 1 and 12),
  add column if not exists odkaz text unique check (odkaz ~ '^[a-z0-9-]{2,30}$');
update analytika.firma set odkaz = case id when 1 then 'kabinet' when 2 then 'masna' when 3 then 'naproti' end where id in (1, 2, 3) and odkaz is null;
alter table aplikace.rezervace_strihu add column if not exists bez_preference boolean not null default false;

-- Objednat jde nejvýš tolik týdnů dopředu, kolik má nastaveno firma holiče (dřív pevně 6 týdnů); dál platí jen zveřejněné týdny.
do $$ declare d text := pg_get_functiondef('aplikace.strih_volne(integer,date,integer,timestamp without time zone)'::regprocedure);
begin
  if position('ted.t::date + 43' in d) = 0 then raise exception 'strih_volne: hledaný text chybí'; end if;
  execute replace(d, 'ted.t::date + 43', 'ted.t::date + 1 + 7 * (select f.objednani_tydnu from analytika.firma f where f.id = aplikace.firma_holice(p_hid))');
end $$;

-- Provozovna, ve které má holič v danou hodinu rezervované křeslo.
create or replace function aplikace.strih_kde(p_hid int, p_z timestamp) returns int language sql stable security definer set search_path to '' as $$
  select k.provozovna_id from aplikace.smena s join analytika.kreslo k on k.id = s.kreslo_id
   where s.holic_id = p_hid and (s.tyden_od + s.den) = p_z::date and extract(hour from p_z)::int >= s.hod_od and extract(hour from p_z)::int < s.hod_do
     and not exists (select 1 from aplikace.uvolneni u where u.smena_id = s.id and extract(hour from p_z)::int >= u.hod_od and extract(hour from p_z)::int < u.hod_do)
   order by s.id limit 1 $$;
revoke all on function aplikace.strih_kde(int, timestamp) from public, anon, authenticated;

drop function if exists public.strih_objednani(boolean);
create or replace function public.strih_objednani(p_zk boolean default false, p_firma text default null) returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare zk boolean := coalesce(p_zk, false); t timestamp; fid int; fa text := nullif(lower(btrim(coalesce(p_firma, ''))), '');
begin
  select f.id into fid from analytika.firma f where case when fa is null then f.id = 1 else f.odkaz = fa or f.id::text = fa end order by f.id limit 1;
  if fid is null then return jsonb_build_object('stav', 'neplatna'); end if;
  if not zk and coalesce((select s.stav from aplikace.faze3_firma s where s.firma_id = fid), 'vypnuto') <> 'ostre' then return jsonb_build_object('stav', 'vypnuto'); end if;
  t := aplikace.ted(zk);
  return jsonb_build_object('stav', 'ok', 'zkusebni', zk, 'firma', (select f.nazev from analytika.firma f where f.id = fid), 'sluzby', jsonb_build_array('Střih', 'Střih a vousy', 'Vousy'),
    'provozovny', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'nazev', p.nazev, 'adresa', coalesce(p.adresa, '')) order by p.id), '[]'::jsonb) from analytika.provozovna p where p.firma_id = fid),
    'holici', (select coalesce(jsonb_agg(jsonb_build_object('id', h.id, 'jmeno', coalesce(h.zobrazene, h.jmeno), 'bez', h.bez_preference, 'volne', q.volne, 'prov', q.prov) order by coalesce(h.zobrazene, h.jmeno)), '[]'::jsonb)
       from analytika.holic h cross join lateral (
         select jsonb_agg(to_char(x.z, 'YYYY-MM-DD"T"HH24:MI') order by x.z) volne, jsonb_agg(x.pid order by x.z) prov
           from (select v as z, aplikace.strih_kde(h.id, v) as pid from aplikace.strih_volne(h.id, null, 600, t) v) x
           join analytika.provozovna p on p.id = x.pid and p.firma_id = fid) q
      where h.aktivni and h.zkusebni = zk and aplikace.faze3_stav(h.id) in ('ostre', case when zk then 'zkusebne' end) and q.volne is not null));
end $$;

drop function if exists public.strih_objednej(integer, timestamp, text, text, text, boolean);
create or replace function public.strih_objednej(p_hid integer, p_z timestamp, p_sluzba text, p_jmeno text, p_email text, p_zk boolean default false, p_prov integer default null)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare zk boolean := coalesce(p_zk, false); t timestamp; e text := lower(btrim(coalesce(p_email, ''))); j text := btrim(coalesce(p_jmeno, '')); z aplikace.zakaznik; nid bigint;
  hid int := nullif(p_hid, 0); bez boolean := false; pid int;
begin
  if p_sluzba is null or p_sluzba not in ('Střih', 'Střih a vousy', 'Vousy') or length(j) < 1 or length(j) > 40 or length(e) > 120 or e !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then
    return jsonb_build_object('ok', false, 'duvod', 'udaje');
  end if;
  t := aplikace.ted(zk);
  if hid is null then
    -- Termín bez výběru holiče: PRACOVNÍ pravidlo – holič s nejméně takto přidělenými zákazníky v týdnu, při shodě s nejméně objednávkami ten den.
    if p_prov is null or p_z is null then return jsonb_build_object('ok', false, 'duvod', 'obsazeno'); end if;
    bez := true;
    select h.id into hid from analytika.holic h
     where h.aktivni and h.zkusebni = zk and h.bez_preference and aplikace.faze3_stav(h.id) in ('ostre', case when zk then 'zkusebne' end)
       and aplikace.strih_kde(h.id, p_z) = p_prov and exists (select 1 from aplikace.strih_volne(h.id, p_z::date, 600, t) x where x = p_z)
     order by (select count(*) from aplikace.rezervace_strihu r where r.holic_id = h.id and r.bez_preference and r.zruseno is null
                  and r.zacatek >= date_trunc('week', p_z) and r.zacatek < date_trunc('week', p_z) + interval '7 days'),
              (select count(*) from aplikace.rezervace_strihu r where r.holic_id = h.id and r.zruseno is null and r.zacatek::date = p_z::date), h.id
     limit 1;
    if hid is null then return jsonb_build_object('ok', false, 'duvod', 'obsazeno'); end if;
  end if;
  if not exists (select 1 from analytika.holic h where h.id = hid and h.aktivni and h.zkusebni = zk and aplikace.faze3_stav(h.id) in ('ostre', case when zk then 'zkusebne' end)) then return jsonb_build_object('ok', false, 'duvod', 'vypnuto'); end if;
  -- zkušební režim: jen adresy zkušebních zákazníků téhož holiče (rozlišení za plusem smí být jiné), aby zkušební pošta nešla cizím lidem
  if zk and not exists (select 1 from aplikace.zakaznik q where q.holic_id = hid and q.zkusebni and q.email is not null
                          and regexp_replace(lower(q.email), '\+[^@]*@', '@') = regexp_replace(e, '\+[^@]*@', '@')) then
    return jsonb_build_object('ok', false, 'duvod', 'zkusebni_email');
  end if;
  if p_z is null or not exists (select 1 from aplikace.strih_volne(hid, p_z::date, 600, t) x where x = p_z) then return jsonb_build_object('ok', false, 'duvod', 'obsazeno'); end if;
  select * into z from aplikace.zakaznik q where q.holic_id = hid and q.zkusebni = zk and lower(q.email) = e order by q.id limit 1;
  if not found then
    insert into aplikace.zakaznik (holic_id, jmeno, email, zkusebni) values (hid, j, e, zk) returning * into z;
  end if;
  if (select count(*) from aplikace.rezervace_strihu r where r.zakaznik_id = z.id and r.zruseno is null and r.zacatek > t and r.puvod = 'zakaznik') >= 3 then
    return jsonb_build_object('ok', false, 'duvod', 'limit');
  end if;
  begin
    insert into aplikace.rezervace_strihu (holic_id, zacatek, konec, zakaznik, sluzba, zkusebni, zakaznik_id, puvod, bez_preference)
    values (hid, p_z, p_z + interval '1 hour', z.jmeno, p_sluzba, zk, z.id, 'zakaznik', bez) returning id into nid;
  exception when unique_violation then return jsonb_build_object('ok', false, 'duvod', 'obsazeno');
  end;
  perform aplikace.strih_email('potvrzeni', nid);
  pid := aplikace.strih_kde(hid, p_z);
  return jsonb_build_object('ok', true, 'termin', aplikace.termin_text(p_z), 'bez', bez,
    'holic', (select coalesce(h.zobrazene, h.jmeno) from analytika.holic h where h.id = hid), 'o_mne', (select h.o_mne from analytika.holic h where h.id = hid),
    'provozovna', (select p.nazev from analytika.provozovna p where p.id = pid), 'adresa', (select p.adresa from analytika.provozovna p where p.id = pid));
end $$;

create or replace function public.strih_muj(p_token text) returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare r aplikace.rezervace_strihu; pid int;
begin
  if p_token is null or length(p_token) < 32 then return jsonb_build_object('stav', 'neplatna'); end if;
  select * into r from aplikace.rezervace_strihu where token = p_token;
  if not found then return jsonb_build_object('stav', 'neplatna'); end if;
  pid := aplikace.strih_kde(r.holic_id, r.zacatek);
  return jsonb_build_object('stav', case when r.zruseno is not null then 'zruseno' when r.zacatek <= aplikace.ted(r.zkusebni) then 'probehlo' else 'platny' end,
    'termin', aplikace.termin_text(r.zacatek) || '–' || to_char(r.konec, 'FMHH24:MI'), 'sluzba', r.sluzba,
    'holic', (select coalesce(h.zobrazene, h.jmeno) from analytika.holic h where h.id = r.holic_id), 'o_mne', (select h.o_mne from analytika.holic h where h.id = r.holic_id),
    'provozovna', (select p.nazev from analytika.provozovna p where p.id = pid), 'adresa', (select p.adresa from analytika.provozovna p where p.id = pid));
end $$;

revoke all on function public.strih_objednani(boolean, text), public.strih_objednej(integer, timestamp, text, text, text, boolean, integer) from public;
grant execute on function public.strih_objednani(boolean, text), public.strih_objednej(integer, timestamp, text, text, text, boolean, integer) to anon, authenticated;

-- Holič: příjem zákazníků bez výběru holiče a text „O mně“.
do $$ declare d text := pg_get_functiondef('public.app_strih_volby(boolean,boolean,jsonb)'::regprocedure); a text := $a$'nabidka_dni', coalesce(v.nabidka_dni, 25),$a$;
begin
  if position(a in d) = 0 then raise exception 'app_strih_volby: hledaný text chybí'; end if;
  execute replace(d, a, a || $b$ 'bez_preference', (select h.bez_preference from analytika.holic h where h.id = hid), 'o_mne', (select coalesce(h.o_mne, '') from analytika.holic h where h.id = hid),$b$);
end $$;

create or replace function public.app_strih_profil(p_bez boolean, p_o_mne text) returns void language plpgsql security definer set search_path to '' as $$
declare hid int; h analytika.holic; t text := nullif(btrim(coalesce(p_o_mne, '')), '');
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  hid := analytika.muj_holic();
  select * into h from analytika.holic x where x.id = hid and x.aktivni;
  if h.id is null then raise exception 'Tohle nastavení je jen pro holiče.' using errcode = '42501'; end if;
  if char_length(coalesce(t, '')) > 400 then raise exception 'Text o tobě je moc dlouhý (nejvýš 400 znaků).'; end if;
  if h.bez_preference is distinct from coalesce(p_bez, h.bez_preference) or h.o_mne is distinct from t then
    insert into aplikace.zmena (kdo, oblast, klic, pred, po, firma_id) values (aplikace.kdo(), 'holic_profil', hid::text,
      jsonb_build_object('bez_preference', h.bez_preference, 'o_mne', h.o_mne), jsonb_build_object('bez_preference', coalesce(p_bez, h.bez_preference), 'o_mne', t), h.firma_id);
    update analytika.holic set bez_preference = coalesce(p_bez, bez_preference), o_mne = t where id = hid;
  end if;
end $$;

-- Firma: kolik týdnů dopředu jde objednat (mění admin a majitel své firmy).
create or replace function public.app_objednani_tydnu(p_tydnu int) returns void language plpgsql security definer set search_path to '' as $$
declare fid int; pred int;
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  if p_tydnu is null or p_tydnu not between 1 and 12 then raise exception 'Počet týdnů má být 1 až 12.'; end if;
  fid := aplikace.firma_ted();
  select f.objednani_tydnu into pred from analytika.firma f where f.id = fid;
  if pred is distinct from p_tydnu then
    update analytika.firma set objednani_tydnu = p_tydnu where id = fid;
    insert into aplikace.zmena (kdo, oblast, klic, pred, po, firma_id) values (aplikace.kdo(), 'firmy', 'objednani_tydnu ' || fid, to_jsonb(pred), to_jsonb(p_tydnu), fid);
  end if;
end $$;

do $$ declare d text := pg_get_functiondef('public.app_fransizy()'::regprocedure); a text := $a$'kabinet_vidi', f.kabinet_vidi,$a$;
begin
  if position(a in d) = 0 then raise exception 'app_fransizy: hledaný text chybí'; end if;
  execute replace(d, a, a || $b$ 'objednani_tydnu', f.objednani_tydnu, 'odkaz', f.odkaz,$b$);
end $$;

revoke all on function public.app_strih_profil(boolean, text), public.app_objednani_tydnu(int) from public, anon;
grant execute on function public.app_strih_profil(boolean, text), public.app_objednani_tydnu(int) to authenticated;
