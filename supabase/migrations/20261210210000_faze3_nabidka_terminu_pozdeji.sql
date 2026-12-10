-- Nabídka termínů e-mailem později (Keksa 10. 12. 2026): zákazník se po střihu nechce objednat na pevný termín. Holič se souhlasem zákazníka
-- zapíše, za kolik týdnů mu má přijít e-mail s volnými termíny; z odkazu v e-mailu se zákazník rovnou objedná (stránka termin/?t=).
-- PRACOVNÍ (čeká na rozhodnutí Keksy): e-mail odchází v den „střih + N týdnů“, nabízí nejvýš 8 termínů z následujících 14 dní (první dopolední
-- a první odpolední každého dne), neopakuje se; když není co nabídnout, zkouší se to dalších 14 dní a pak nabídka propadne (bez_terminu).
-- Odeslání se zatím spouští ručně (app_nabidky_pozdeji(true), obrazovka Zkušební fáze 3) – naplánované spouštění neexistuje.

create table aplikace.nabidka_pozdeji (
  id bigint generated always as identity primary key,
  zakaznik_id bigint not null references aplikace.zakaznik(id),
  holic_id integer not null references analytika.holic(id),
  strih_id bigint not null references aplikace.rezervace_strihu(id),   -- střih, po kterém se holič se zákazníkem domluvil
  tydnu integer not null check (tydnu between 1 and 12),
  poslat date not null,                                                -- den, kdy má e-mail odejít (den střihu + tydnu × 7)
  souhlas_kdy timestamptz not null default now(),                      -- kdy holič zapsal, že zákazník s e-mailem souhlasí
  souhlas_kdo text not null,                                           -- kdo souhlas zapsal (přihlašovací e-mail holiče)
  stav text not null default 'ceka' check (stav in ('ceka', 'poslano', 'objednano', 'objednal_sam', 'zruseno', 'bez_terminu')),
  zkusebni boolean not null default false,
  vytvoreno timestamptz not null default now(),
  vyrizeno timestamptz,                                                -- kdy nabídka přestala čekat
  zrusil text,
  nabidka_id bigint references aplikace.strih_nabidka(id),
  email_id bigint references aplikace.email_zakaznik(id)
);
create unique index nabidka_pozdeji_jedna_cekajici on aplikace.nabidka_pozdeji (zakaznik_id) where stav = 'ceka';
create index nabidka_pozdeji_holic on aplikace.nabidka_pozdeji (holic_id, stav);
alter table aplikace.nabidka_pozdeji enable row level security;
revoke all on aplikace.nabidka_pozdeji from public, anon, authenticated;
create trigger zz_log after insert or update or delete on aplikace.nabidka_pozdeji for each row execute function aplikace.log_spoust();

alter table aplikace.strih_nabidka add column pozdeji_id bigint references aplikace.nabidka_pozdeji(id);
alter table aplikace.strih_volby add column text_nabidka text;
alter table aplikace.email_zakaznik drop constraint email_zakaznik_typ_check;
alter table aplikace.email_zakaznik add constraint email_zakaznik_typ_check check (typ = any (array['pripomenuti', 'zruseni', 'potvrzeni', 'volny', 'nabidka']));

create or replace function aplikace.strih_vychozi_text(p_typ text)
 returns text language sql immutable set search_path to ''
as $function$
  select case p_typ when 'pripomenuti' then E'Dobrý den,\npřipomínám váš termín. Těším se na vás.'
                    when 'zruseni' then E'Dobrý den,\nomlouvám se, váš termín musím bohužel zrušit.'
                    when 'nabidka' then E'Dobrý den,\njak jsme se domluvili, posílám volné termíny na další střih. Stačí kliknout na ten, který se vám hodí.'
                    else E'Dobrý den,\nváš nový termín je potvrzený. Těším se na vás.' end $function$;

-- Holič zapíše slíbenou nabídku (jedna čekající na zákazníka; nový zápis přepíše počet týdnů).
create or replace function public.app_nabidka_pozdeji(p_strih_id bigint, p_tydnu integer, p_souhlas boolean default false)
 returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare hid int; r aplikace.rezervace_strihu; z aplikace.zakaznik; f3 text; d date; nid bigint;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  hid := analytika.muj_holic();
  if hid is null then raise exception 'Nabídku termínů domlouvá jen holič.' using errcode = '42501'; end if;
  f3 := aplikace.faze3_stav(hid);
  if not (f3 = 'ostre' or (f3 = 'zkusebne' and exists (select 1 from analytika.holic h where h.id = hid and h.zkusebni))) then
    raise exception 'Nabídka termínů e-mailem zatím není zapnutá.' using errcode = '42501'; end if;
  select * into r from aplikace.rezervace_strihu where id = p_strih_id and holic_id = hid and zruseno is null;
  if not found then raise exception 'Střih jsem nenašel.'; end if;
  select * into z from aplikace.zakaznik where id = r.zakaznik_id and holic_id = hid;
  if z.id is null then raise exception 'Tenhle střih nemá zákazníka v seznamu.'; end if;
  if z.email is null then raise exception 'Nejdřív doplň e-mail zákazníka.'; end if;
  if not coalesce(p_souhlas, false) then raise exception 'Potvrď, že zákazník s e-mailem souhlasí.'; end if;
  if p_tydnu is null or p_tydnu < 1 or p_tydnu > 12 then raise exception 'Zvol 1 až 12 týdnů.'; end if;
  if exists (select 1 from aplikace.rezervace_strihu s where s.zakaznik_id = z.id and s.zruseno is null and s.zacatek::date > r.zacatek::date) then
    raise exception 'Zákazník už má další termín objednaný.'; end if;
  d := r.zacatek::date + 7 * p_tydnu;
  update aplikace.nabidka_pozdeji set strih_id = r.id, tydnu = p_tydnu, poslat = d, souhlas_kdy = now(), souhlas_kdo = aplikace.kdo()
   where zakaznik_id = z.id and stav = 'ceka' returning id into nid;
  if nid is null then
    insert into aplikace.nabidka_pozdeji (zakaznik_id, holic_id, strih_id, tydnu, poslat, souhlas_kdo, zkusebni)
    values (z.id, hid, r.id, p_tydnu, d, aplikace.kdo(), r.zkusebni and z.zkusebni) returning id into nid;
  end if;
  return jsonb_build_object('id', nid, 'poslat', d, 'tydnu', p_tydnu);
end $function$;
revoke all on function public.app_nabidka_pozdeji(bigint, integer, boolean) from public, anon;
grant execute on function public.app_nabidka_pozdeji(bigint, integer, boolean) to authenticated;

-- Holič čekající nabídku zruší (zákazník si to rozmyslel).
create or replace function public.app_nabidka_pozdeji_zrus(p_strih_id bigint)
 returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare hid int; zid bigint; n int;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  hid := analytika.muj_holic();
  select r.zakaznik_id into zid from aplikace.rezervace_strihu r where r.id = p_strih_id and r.holic_id = hid;
  if zid is null then raise exception 'Střih jsem nenašel.'; end if;
  update aplikace.nabidka_pozdeji set stav = 'zruseno', vyrizeno = now(), zrusil = aplikace.kdo() where zakaznik_id = zid and holic_id = hid and stav = 'ceka';
  get diagnostics n = row_count;
  return jsonb_build_object('zruseno', n > 0);
end $function$;
revoke all on function public.app_nabidka_pozdeji_zrus(bigint) from public, anon;
grant execute on function public.app_nabidka_pozdeji_zrus(bigint) to authenticated;

-- Zařadí do fronty e-maily s nabídkou, kterým nastal den. Zkušební řádky se řídí posunutým časem (aplikace.ted).
create or replace function aplikace.nabidka_pozdeji_do_fronty()
 returns integer language plpgsql security definer set search_path to ''
as $function$
declare x record; t timestamp; ter timestamp[]; q timestamp; nab bigint; tok text; h text; fn text; fo text; telo text; eid bigint; n int := 0; adr text := aplikace.termin_adresa();
begin
  for x in select p.id, p.zakaznik_id, p.holic_id, p.strih_id, p.poslat, p.zkusebni, z.email, z.zkusebni as z_zk, v.text_nabidka
             from aplikace.nabidka_pozdeji p join aplikace.zakaznik z on z.id = p.zakaznik_id left join aplikace.strih_volby v on v.holic_id = p.holic_id
            where p.stav = 'ceka' order by p.poslat, p.id for update of p loop
    t := aplikace.ted(x.zkusebni);
    if x.poslat > t::date or x.email is null then continue; end if;
    if not ((x.zkusebni and x.z_zk) or aplikace.faze3_stav(x.holic_id) = 'ostre') then continue; end if;
    -- zákazník se mezitím objednal sám: nic se neposílá
    if exists (select 1 from aplikace.rezervace_strihu r where r.zakaznik_id = x.zakaznik_id and r.zruseno is null and r.zacatek > t) then
      update aplikace.nabidka_pozdeji set stav = 'objednal_sam', vyrizeno = now() where id = x.id; continue;
    end if;
    select array_agg(s.z order by s.z) into ter from (
      select k.z from (select v as z, row_number() over (partition by v::date, extract(hour from v) >= 12 order by v) rn
                         from aplikace.strih_volne(x.holic_id, t::date + 1, 600, t) v where v < t::date + 15) k
       where k.rn = 1 order by k.z limit 8) s;
    if ter is null then
      if t::date > x.poslat + 14 then update aplikace.nabidka_pozdeji set stav = 'bez_terminu', vyrizeno = now() where id = x.id; end if;
      continue;
    end if;
    tok := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
    insert into aplikace.strih_nabidka (strih_id, token, terminy, pozdeji_id) values (x.strih_id, tok, ter, x.id) returning id into nab;
    select coalesce(hh.zobrazene, hh.jmeno) into h from analytika.holic hh where hh.id = x.holic_id;
    select f.nazev, coalesce(f.odkaz, f.id::text) into fn, fo from analytika.firma f where f.id = aplikace.firma_holice(x.holic_id);
    telo := coalesce(nullif(btrim(x.text_nabidka), ''), aplikace.strih_vychozi_text('nabidka')) || E'\n\nVolné termíny:';
    foreach q in array ter loop
      telo := telo || E'\n- ' || aplikace.termin_text(q) || ': ' || adr || tok || '&z=' || to_char(q, 'YYYY-MM-DD"T"HH24:MI');
    end loop;
    telo := telo || E'\n\nTermíny nejsou blokované – platí, dokud si je nevezme někdo jiný.'
      || E'\nNehodí se vám žádný? Jiný termín si vyberete tady: ' || replace(adr, '?t=', '?f=') || fo || '&h=' || x.holic_id || case when x.zkusebni then '&zk=1' else '' end
      || E'\n\nHolič: ' || coalesce(h, '') || E'\nProvozovatel: ' || coalesce(fn, 'Kabinet holičů');
    insert into aplikace.email_zakaznik (typ, holic_id, strih_id, komu, predmet, telo, zkusebni)
      values ('nabidka', x.holic_id, x.strih_id, lower(x.email), 'Volné termíny na střih – ' || coalesce(fn, 'Kabinet holičů'), telo, x.zkusebni and x.z_zk) returning id into eid;
    update aplikace.nabidka_pozdeji set stav = 'poslano', vyrizeno = now(), nabidka_id = nab, email_id = eid where id = x.id;
    n := n + 1;
  end loop;
  return n;
end $function$;
revoke all on function aplikace.nabidka_pozdeji_do_fronty() from public, anon, authenticated;

-- Zkušební fáze 3 (admin): přehled zkušebních slíbených nabídek a ruční spuštění odeslání.
create or replace function public.app_nabidky_pozdeji(p_posli boolean default false)
 returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare n int;
begin
  perform analytika.over_pristup(array['admin']);
  if coalesce(p_posli, false) then n := aplikace.nabidka_pozdeji_do_fronty(); end if;
  return jsonb_build_object('poslano', n, 'dnes', aplikace.ted(true)::date,
    'seznam', (select coalesce(jsonb_agg(to_jsonb(q)), '[]'::jsonb) from (
        select p.id, split_part(btrim(z.jmeno), ' ', 1) zakaznik, coalesce(h.zobrazene, h.jmeno) holic, p.tydnu, p.poslat, p.stav, p.souhlas_kdy, z.email is not null ma_email
          from aplikace.nabidka_pozdeji p join aplikace.zakaznik z on z.id = p.zakaznik_id join analytika.holic h on h.id = p.holic_id
         where p.zkusebni order by (p.stav = 'ceka') desc, p.poslat desc, p.id desc limit 60) q));
end $function$;
revoke all on function public.app_nabidky_pozdeji(boolean) from public, anon;
grant execute on function public.app_nabidky_pozdeji(boolean) to authenticated;

-- Stránka termin/?t=: nabídka po zrušení holičem i nabídka slíbená po střihu (druh = 'pozdeji').
create or replace function public.strih_nabidka(p_token text)
 returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
declare n aplikace.strih_nabidka; r aplikace.rezervace_strihu; h text; novy timestamp;
begin
  if p_token is null or length(p_token) < 32 then return jsonb_build_object('stav', 'neplatna'); end if;
  select * into n from aplikace.strih_nabidka where token = p_token;
  if not found then return jsonb_build_object('stav', 'neplatna'); end if;
  select * into r from aplikace.rezervace_strihu where id = n.strih_id;
  select coalesce(x.zobrazene, x.jmeno) into h from analytika.holic x where x.id = r.holic_id;
  select x.zacatek into novy from aplikace.rezervace_strihu x where x.id = n.novy_strih_id and x.zruseno is null;
  return jsonb_build_object('stav', case when novy is not null then 'prijato' else 'nabidka' end, 'holic', h, 'sluzba', r.sluzba, 'puvodni', aplikace.termin_text(r.zacatek),
    'druh', case when n.pozdeji_id is not null then 'pozdeji' else 'zruseni' end, 'hid', r.holic_id, 'zkusebni', r.zkusebni,
    'firma', (select coalesce(f.odkaz, f.id::text) from analytika.firma f where f.id = aplikace.firma_holice(r.holic_id)),
    'novy', case when novy is not null then aplikace.termin_text(novy) end,
    'terminy', (select coalesce(jsonb_agg(jsonb_build_object('z', to_char(t, 'YYYY-MM-DD"T"HH24:MI'), 't', aplikace.termin_text(t),
        'volny', t > aplikace.ted(r.zkusebni) and not exists (select 1 from aplikace.rezervace_strihu x where x.holic_id = r.holic_id and x.zruseno is null and x.zacatek < t + interval '1 hour' and x.konec > t)) order by t), '[]'::jsonb)
      from unnest(n.terminy) t));
end $function$;

create or replace function public.strih_nabidka_prijmi(p_token text, p_z timestamp without time zone)
 returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare n aplikace.strih_nabidka; r aplikace.rezervace_strihu; nid bigint;
begin
  if p_token is null or length(p_token) < 32 then return jsonb_build_object('ok', false, 'duvod', 'neplatna'); end if;
  select * into n from aplikace.strih_nabidka where token = p_token for update;
  if not found then return jsonb_build_object('ok', false, 'duvod', 'neplatna'); end if;
  if n.novy_strih_id is not null and exists (select 1 from aplikace.rezervace_strihu x where x.id = n.novy_strih_id and x.zruseno is null) then return jsonb_build_object('ok', false, 'duvod', 'prijato'); end if;
  if p_z is null or not (p_z = any(n.terminy)) then return jsonb_build_object('ok', false, 'duvod', 'neplatna'); end if;
  if p_z <= aplikace.ted(coalesce((select q.zkusebni from aplikace.rezervace_strihu q where q.id = n.strih_id), false)) then return jsonb_build_object('ok', false, 'duvod', 'obsazeno'); end if;
  select * into r from aplikace.rezervace_strihu where id = n.strih_id;
  if exists (select 1 from aplikace.rezervace_strihu x where x.holic_id = r.holic_id and x.zruseno is null and x.zacatek < p_z + interval '1 hour' and x.konec > p_z) then return jsonb_build_object('ok', false, 'duvod', 'obsazeno'); end if;
  begin
    -- nabídka slíbená po střihu původní střih nenahrazuje (ten proběhl), je to nová objednávka z nabídky
    insert into aplikace.rezervace_strihu (holic_id, zacatek, konec, zakaznik, sluzba, zkusebni, zakaznik_id, nahrazuje, puvod)
    values (r.holic_id, p_z, p_z + interval '1 hour', r.zakaznik, r.sluzba, r.zkusebni, r.zakaznik_id, case when n.pozdeji_id is null then r.id end, case when n.pozdeji_id is not null then 'nabidka' end) returning id into nid;
  exception when unique_violation then return jsonb_build_object('ok', false, 'duvod', 'obsazeno');
  end;
  update aplikace.strih_nabidka set prijato = now(), novy_strih_id = nid where id = n.id;
  if n.pozdeji_id is not null then update aplikace.nabidka_pozdeji set stav = 'objednano' where id = n.pozdeji_id and stav = 'poslano'; end if;
  perform aplikace.strih_email('potvrzeni', nid);
  return jsonb_build_object('ok', true, 'termin', aplikace.termin_text(p_z));
end $function$;

-- Můj den: u střihu klíč 'pozdeji' = zákazník čeká na nabídku e-mailem (jen dokud nemá další termín).
create or replace function public.app_moje_strihy(p_holic_id integer default null::integer)
 returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
declare hid int; vse boolean; dnes date := (now() at time zone 'Europe/Prague')::date;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  vse := coalesce(analytika.moje_role(), '') in ('admin', 'majitel');
  hid := case when vse then coalesce(p_holic_id, analytika.muj_holic()) else analytika.muj_holic() end; if vse and hid is not null and not aplikace.vidim_holice(hid) then raise exception 'Holič nenalezen.' using errcode = '42501'; end if;
  if hid is null then return '[]'::jsonb; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'd', r.zacatek::date, 'a', to_char(r.zacatek, 'FMHH24:MI'), 'b', to_char(r.konec, 'FMHH24:MI'),
                    'jmeno', split_part(btrim(r.zakaznik), ' ', 1), 'sluzba', r.sluzba, 'druh', r.druh, 'poznamka', r.poznamka, 'bez', r.bez_preference, 'telefon', z.telefon, 'zkusebni', r.zkusebni,
                    'stat', case when r.zakaznik_id is not null then aplikace.zakaznik_stat(r.zakaznik_id, r.zkusebni, r.zacatek) end, 'ma_email', z.email is not null, 'ma_telefon', z.telefon is not null, 'dalsi', (select min(s.zacatek)::date from aplikace.rezervace_strihu s where s.zakaznik_id = r.zakaznik_id and s.zruseno is null and s.zacatek::date > r.zacatek::date), 'nabizet', coalesce(z.nabizet_termin, v.nabizet_termin, true),
                    'pozdeji', (select jsonb_build_object('poslat', p.poslat, 'tydnu', p.tydnu) from aplikace.nabidka_pozdeji p where p.zakaznik_id = r.zakaznik_id and p.stav = 'ceka'
                                   and not exists (select 1 from aplikace.rezervace_strihu s where s.zakaznik_id = r.zakaznik_id and s.zruseno is null and s.zacatek::date > r.zacatek::date)),
                    'pujde_zrusit', r.zacatek > aplikace.ted(r.zkusebni),
                    'posledni', r.zacatek - interval '1 hour' > aplikace.ted(r.zkusebni) and aplikace.prac_hodin(aplikace.ted(r.zkusebni), r.zacatek) <= 24) order by r.zacatek), '[]'::jsonb)
            from aplikace.rezervace_strihu r left join aplikace.zakaznik z on z.id = r.zakaznik_id left join aplikace.strih_volby v on v.holic_id = r.holic_id
           where r.zruseno is null and r.holic_id = hid and r.zacatek >= dnes and r.zacatek < dnes + 42);
end $function$;

-- Moji zákazníci: 'nabidka' = den, kdy čekající nabídka odejde.
create or replace function public.app_moji_zakaznici(p_holic_id integer default null::integer, p_rok integer default null::integer)
 returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
declare hid int; vse boolean; jm text; r int; hd date;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  vse := coalesce(analytika.moje_role(), '') in ('admin', 'majitel');
  hid := case when vse then coalesce(p_holic_id, analytika.muj_holic()) else analytika.muj_holic() end;
  if vse and hid is not null and not aplikace.vidim_holice(hid) then raise exception 'Holič nenalezen.' using errcode = '42501'; end if;
  if hid is null then raise exception 'Seznam zákazníků je jen pro holiče.' using errcode = '42501'; end if;
  select lower(jmeno) into jm from analytika.holic where id = hid;
  select max(zacatek)::date into hd from analytika.rezervace_hist;
  r := coalesce(p_rok, (select max(rok) from analytika.zakaznik_rok where lower(hlavni_holic) = jm));
  return jsonb_build_object('rok', r, 'data_od', (select min(zacatek)::date from analytika.rezervace_hist), 'data_do', hd,
    'roky', (select coalesce(jsonb_agg(x order by x desc), '[]'::jsonb) from (select distinct rok x from analytika.zakaznik_rok where lower(hlavni_holic) = jm) q),
    'souhrn', (select to_jsonb(x) from analytika.prehled_navratnosti(r, true) x where lower(x.skupina) = jm),
    -- zákazníci z aplikace, se jménem
    'zakaznici', (select coalesce(jsonb_agg(aplikace.zakaznik_stat(z.id, z.zkusebni) || jsonb_build_object('jmeno', split_part(btrim(z.jmeno), ' ', 1), 'zkusebni', z.zkusebni,
                      'dalsi', (select min(s.zacatek)::date from aplikace.rezervace_strihu s where s.zakaznik_id = z.id and s.zruseno is null and s.zacatek >= aplikace.ted(z.zkusebni)),
                      'nabidka', (select p.poslat from aplikace.nabidka_pozdeji p where p.zakaznik_id = z.id and p.stav = 'ceka')) order by z.jmeno), '[]'::jsonb)
                    from aplikace.zakaznik z where z.holic_id = hid),
    -- zákazníci z historie, jen anonymní kód; patří k holiči, u kterého byli v tom roce nejčastěji
    'historie', (select coalesce(jsonb_agg(jsonb_build_object('kod', zr.zakaznik_kod, 'navstev', zr.navstev, 'prvni', zr.prvni, 'naposled', zr.posledni, 'odstup', zr.median_odstup_dni,
                      'u_tebe_pct', round(zr.podil_hlavniho * 100), 'novy', zr.novy, 'dalsi_rok', zr.prisel_dalsi_rok,
                      'skupina', case when zr.navstev = 1 then 'jednou' when zr.navstev >= 4 and zr.median_odstup_dni <= 56 then 'pravidelny' else 'obcas' end,
                      'po_terminu', case when zr.navstev >= 2 and zr.median_odstup_dni > 0 and r = extract(year from hd)::int then (hd - zr.posledni) > 1.5 * zr.median_odstup_dni end)
                    order by zr.navstev desc, zr.posledni desc), '[]'::jsonb)
                   from analytika.zakaznik_rok zr where zr.rok = r and lower(zr.hlavni_holic) = jm));
end $function$;

-- E-maily zákazníkům: čtvrtý text, který si holič píše sám (úvod nabídky termínů).
create or replace function public.app_strih_volby(p_nabizet boolean default null::boolean, p_pripominat boolean default null::boolean, p_texty jsonb default null::jsonb)
 returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare hid int; v aplikace.strih_volby;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  hid := analytika.muj_holic();
  if hid is null or not exists (select 1 from analytika.holic h where h.id = hid and h.aktivni) then raise exception 'E-maily zákazníkům jsou jen pro holiče.' using errcode = '42501'; end if;
  if p_nabizet is not null or p_pripominat is not null or p_texty is not null then
    if p_texty is not null and exists (select 1 from jsonb_each_text(p_texty) x where length(x.value) > 1500) then raise exception 'Text e-mailu je moc dlouhý (nejvýš 1500 znaků).'; end if;
    insert into aplikace.strih_volby (holic_id) values (hid) on conflict do nothing;
    update aplikace.strih_volby set nabizet_termin = coalesce(p_nabizet, nabizet_termin), pripominat = coalesce(p_pripominat, pripominat),
      text_pripomenuti = case when p_texty ? 'pripomenuti' then nullif(btrim(p_texty ->> 'pripomenuti'), '') else text_pripomenuti end,
      text_zruseni = case when p_texty ? 'zruseni' then nullif(btrim(p_texty ->> 'zruseni'), '') else text_zruseni end,
      text_potvrzeni = case when p_texty ? 'potvrzeni' then nullif(btrim(p_texty ->> 'potvrzeni'), '') else text_potvrzeni end,
      text_nabidka = case when p_texty ? 'nabidka' then nullif(btrim(p_texty ->> 'nabidka'), '') else text_nabidka end, kdy = now()
     where holic_id = hid;
  end if;
  select * into v from aplikace.strih_volby where holic_id = hid;
  return jsonb_build_object('nabizet', coalesce(v.nabizet_termin, true), 'pripominat', coalesce(v.pripominat, true), 'zruseni_emailem', coalesce(v.zruseni_emailem, true), 'zruseni_nabidnout', coalesce(v.zruseni_nabidnout, true), 'nabidka_dni', coalesce(v.nabidka_dni, 25), 'bez_preference', (select h.bez_preference from analytika.holic h where h.id = hid), 'pansky', (select h.strih_pansky from analytika.holic h where h.id = hid), 'damsky', (select h.strih_damsky from analytika.holic h where h.id = hid), 'o_mne', (select coalesce(h.o_mne, '') from analytika.holic h where h.id = hid),
    'texty', jsonb_build_object('pripomenuti', v.text_pripomenuti, 'zruseni', v.text_zruseni, 'potvrzeni', v.text_potvrzeni, 'nabidka', v.text_nabidka),
    'vychozi', jsonb_build_object('pripomenuti', aplikace.strih_vychozi_text('pripomenuti'), 'zruseni', aplikace.strih_vychozi_text('zruseni'), 'potvrzeni', aplikace.strih_vychozi_text('potvrzeni'), 'nabidka', aplikace.strih_vychozi_text('nabidka')),
    'emaily', (select coalesce(jsonb_agg(to_jsonb(q)), '[]'::jsonb) from (select e.id, e.kdy, e.typ, e.predmet, e.telo, e.stav from aplikace.email_zakaznik e where e.holic_id = hid order by e.id desc limit 20) q),
    'zakaznici', (select coalesce(jsonb_agg(to_jsonb(q)), '[]'::jsonb) from (
        select z.id, z.jmeno, z.email is not null as ma_email, z.nabizet_termin as nabizet, z.zkusebni,
               (select count(*) from aplikace.rezervace_strihu r where r.zakaznik_id = z.id and r.zruseno is null and r.zacatek > (now() at time zone 'Europe/Prague')) as strihu
          from aplikace.zakaznik z where z.holic_id = hid order by lower(z.jmeno), z.id limit 500) q));
end $function$;
