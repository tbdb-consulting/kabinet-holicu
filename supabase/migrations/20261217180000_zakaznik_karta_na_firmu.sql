-- Jedna karta zákazníka na firmu (výběr Keksy 17. 12. 2026, Otázky\261217_KABINET_karta_zakaznika_na_firmu_vyber.md):
-- páruje se e-mailem, bez e-mailu telefonem; každá firma má své karty; holič vidí jen zákazníka, kterého stříhal nebo má objednaného,
-- neobjednanému se karta podle kontaktu připojí sama; ze statistik jen své návštěvy + „byl i u kolegy“; opravit kontakt smí holič, který ho stříhal;
-- „nabízet nový termín“ je jedna volba na kartě; zákazník bez kontaktu zůstává u holiče, který ho zapsal.

create or replace function aplikace.zakaznik_najdi(p_firma integer, p_zk boolean, p_email text, p_tel text) returns bigint
language sql stable security definer set search_path to '' as $f$
  select c.id from aplikace.zakaznik c
   where c.firma_id = p_firma and c.zkusebni = p_zk
     and ((p_email is not null and lower(c.email) = lower(p_email))
       or (p_tel is not null and c.telefon = p_tel and (p_email is null or c.email is null)))
   order by (p_email is not null and lower(c.email) = lower(p_email)) desc, c.id limit 1
$f$;
revoke all on function aplikace.zakaznik_najdi(integer, boolean, text, text) from public, anon, authenticated;

-- holič kartu vidí, když u zákazníka má nezrušený střih; kartu bez jakéhokoli střihu vidí ten, kdo ji založil
create or replace function aplikace.zakaznik_vidi(p_zakaznik bigint, p_holic integer) returns boolean
language sql stable security definer set search_path to '' as $f$
  select exists (select 1 from aplikace.rezervace_strihu r where r.zakaznik_id = p_zakaznik and r.holic_id = p_holic and r.zruseno is null)
      or (exists (select 1 from aplikace.zakaznik z where z.id = p_zakaznik and z.holic_id = p_holic)
          and not exists (select 1 from aplikace.rezervace_strihu r where r.zakaznik_id = p_zakaznik and r.zruseno is null))
$f$;

-- statistika jen z návštěv u daného holiče + příznak, že byl i u kolegy (bez jména kolegy)
create or replace function aplikace.zakaznik_stat_h(p_zid bigint, p_zk boolean, p_holic integer, p_pred timestamp without time zone default null) returns jsonb
language sql stable security definer set search_path to '' as $f$
  with v as (select r.zacatek::date d, r.zacatek::date - lag(r.zacatek::date) over (order by r.zacatek) g
               from aplikace.rezervace_strihu r where r.zakaznik_id = p_zid and r.holic_id = p_holic and r.zruseno is null and r.zacatek < least(aplikace.ted(p_zk), coalesce(p_pred, 'infinity')))
  select jsonb_build_object('navstev', (select count(*) from v), 'prvni', (select min(d) from v), 'naposled', (select max(d) from v),
           'odstup', (select round((percentile_cont(.5) within group (order by g))::numeric, 0) from v where g > 0),
           'zruseno', (select count(*) from aplikace.rezervace_strihu r where r.zakaznik_id = p_zid and r.holic_id = p_holic and r.zruseno is not null),
           'u_kolegy', exists (select 1 from aplikace.rezervace_strihu r where r.zakaznik_id = p_zid and r.holic_id <> p_holic and r.zruseno is null and r.zacatek < aplikace.ted(p_zk)))
$f$;
revoke all on function aplikace.zakaznik_stat_h(bigint, boolean, integer, timestamp) from public, anon, authenticated;

do $$
declare x record; d text; n text; i int;
  zm text[][] := array[
   ['public.strih_objednej', 'q where q.holic_id = hid and q.zkusebni and q.email is not null', 'q where q.firma_id = aplikace.firma_holice(hid) and q.zkusebni and q.email is not null'],
   ['public.strih_objednej', 'select * into z from aplikace.zakaznik q where q.holic_id = hid and q.zkusebni = zk and lower(q.email) = e order by q.id limit 1;', 'select * into z from aplikace.zakaznik q where q.id = aplikace.zakaznik_najdi(aplikace.firma_holice(hid), zk, e, tel);'],
   ['public.strih_objednej', 'update aplikace.zakaznik set telefon = tel, souhlas_kdy = now(),', 'update aplikace.zakaznik set email = coalesce(email, e), telefon = tel, souhlas_kdy = now(),'],
   ['aplikace.email_zakaznik_pojistka', 'z.holic_id = new.holic_id and z.zkusebni', 'z.firma_id = aplikace.firma_holice(new.holic_id) and z.zkusebni'],
   ['public.app_strih_z_ulice', E'select c.id into zid from aplikace.zakaznik c where c.holic_id = hid and c.zkusebni = zk\n       and ((e is not null and lower(c.email) = e) or (e is null and c.telefon = tel)) order by c.id limit 1;', 'zid := aplikace.zakaznik_najdi(aplikace.firma_holice(hid), zk, e, tel);'],
   ['public.app_strih_z_ulice', 'else update aplikace.zakaznik set prijmeni = coalesce(prijmeni, pj), telefon = coalesce(telefon, tel) where id = zid; end if;', 'else update aplikace.zakaznik set prijmeni = coalesce(prijmeni, pj), telefon = coalesce(telefon, tel), email = coalesce(email, e) where id = zid; end if;'],
   ['public.app_zakaznik_kontakt', E'select c.* into z from aplikace.zakaznik c where c.holic_id = hid and c.zkusebni = r.zkusebni\n       and ((e is not null and lower(c.email) = e) or (e is null and c.telefon = tel)) order by c.id limit 1;', 'select c.* into z from aplikace.zakaznik c where c.id = aplikace.zakaznik_najdi(aplikace.firma_holice(hid), r.zkusebni, e, tel);'],
   ['public.app_zakaznik_kontakt', 'update aplikace.zakaznik set prijmeni = coalesce(prijmeni, pj), telefon = coalesce(telefon, tel) where id = z.id returning * into z;', 'update aplikace.zakaznik set prijmeni = coalesce(prijmeni, pj), telefon = coalesce(telefon, tel), email = coalesce(email, e) where id = z.id returning * into z;'],
   ['public.app_zakaznik_kontakt', 'select * into z from aplikace.zakaznik c where c.id = r.zakaznik_id and c.holic_id = hid;', 'select * into z from aplikace.zakaznik c where c.id = r.zakaznik_id;'],
   ['public.app_zakaznik_kontakt', E'  if e is not null and (z.email is not null or e !~', E'  if e is not null and z.email is null and aplikace.zakaznik_najdi(z.firma_id, z.zkusebni, e, null) is not null then raise exception ''Tenhle e-mail už má jiný zákazník.''; end if;\n  if e is not null and (z.email is not null or e !~'],
   ['public.app_strih_predej', 'where q.holic_id = k.id and q.zkusebni = z.zkusebni', 'where q.firma_id = aplikace.firma_holice(k.id) and q.zkusebni = z.zkusebni'],
   ['public.app_moje_strihy', 'aplikace.zakaznik_stat(r.zakaznik_id, r.zkusebni, r.zacatek)', 'aplikace.zakaznik_stat_h(r.zakaznik_id, r.zkusebni, r.holic_id, r.zacatek)'],
   ['public.app_moji_zakaznici', 'aplikace.zakaznik_stat(z.id, z.zkusebni)', 'aplikace.zakaznik_stat_h(z.id, z.zkusebni, hid)'],
   ['public.app_moji_zakaznici', 'jsonb_build_object(''jmeno'', split_part', 'jsonb_build_object(''id'', z.id, ''jmeno'', split_part'],
   ['public.app_moji_zakaznici', 'from aplikace.zakaznik z where z.holic_id = hid),', 'from aplikace.zakaznik z where z.firma_id = aplikace.firma_holice(hid) and aplikace.zakaznik_vidi(z.id, hid)),'],
   ['public.app_strih_volby', 'from aplikace.zakaznik z where z.holic_id = hid order by', 'from aplikace.zakaznik z where z.firma_id = aplikace.firma_holice(hid) and aplikace.zakaznik_vidi(z.id, hid) order by'],
   ['public.app_zakaznik_nabizet', 'where id = p_zakaznik_id and holic_id = hid;', 'where id = p_zakaznik_id and aplikace.zakaznik_vidi(id, hid);'],
   ['public.app_nabidka_pozdeji', 'where id = r.zakaznik_id and holic_id = hid;', 'where id = r.zakaznik_id;'],
   ['aplikace.strih_nabidni_dalsim', 'left join aplikace.strih_volby v on v.holic_id = c.holic_id', 'left join aplikace.strih_volby v on v.holic_id = r.holic_id'],
   ['aplikace.strih_nabidni_dalsim', 'where c.holic_id = r.holic_id and c.email is not null', 'where c.firma_id = aplikace.firma_holice(r.holic_id) and aplikace.zakaznik_vidi(c.id, r.holic_id) and c.email is not null'],
   ['public.app_prevod_reservanto', 'from aplikace.zakaznik c where c.holic_id = hid and c.zkusebni = zk', 'from aplikace.zakaznik c where c.firma_id = aplikace.firma_holice(hid) and c.zkusebni = zk']];
begin
  for i in 1 .. array_length(zm, 1) loop
    select p.oid into x from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace where ns.nspname || '.' || p.proname = zm[i][1];
    if not found then raise exception 'chybí funkce %', zm[i][1]; end if;
    d := pg_get_functiondef(x.oid);
    if (length(d) - length(replace(d, zm[i][2], ''))) / length(zm[i][2]) <> 1 then raise exception 'krok %: text v % není právě jednou', i, zm[i][1]; end if;
    n := replace(d, zm[i][2], zm[i][3]);
    execute n;
  end loop;
end $$;

-- oprava jména a kontaktu na společné kartě: smí holič, který zákazníka stříhal nebo ho má objednaného
create or replace function public.app_zakaznik_oprav(p_zakaznik_id bigint, p_jmeno text, p_prijmeni text, p_email text, p_telefon text) returns jsonb
language plpgsql security definer set search_path to '' as $f$
declare hid int := analytika.muj_holic(); z aplikace.zakaznik; jm text := left(btrim(coalesce(p_jmeno, '')), 40); pj text := nullif(btrim(coalesce(p_prijmeni, '')), '');
  e text := nullif(lower(btrim(coalesce(p_email, ''))), ''); tel text := nullif(regexp_replace(coalesce(p_telefon, ''), '[^0-9+]', '', 'g'), ''); jiny bigint;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  if hid is null then raise exception 'Údaje zákazníka opravuje jen jeho holič.' using errcode = '42501'; end if;
  select * into z from aplikace.zakaznik c where c.id = p_zakaznik_id and c.firma_id = aplikace.firma_holice(hid) for update;
  if not found or not aplikace.zakaznik_vidi(z.id, hid) then raise exception 'Zákazník nenalezen.'; end if;
  if jm = '' then raise exception 'Jméno nesmí být prázdné.'; end if;
  if pj is not null and (length(pj) < 2 or length(pj) > 60) then raise exception 'Příjmení nevypadá správně.'; end if;
  if e is not null and (e !~ '^[^@[:space:]]+@[^@[:space:]]+[.][^@[:space:]]+$' or length(e) > 120) then raise exception 'E-mail nevypadá správně.'; end if;
  if tel is not null and tel !~ '^[+]?[0-9]{9,15}$' then raise exception 'Telefon nevypadá správně.'; end if;
  if e is null and z.email is not null and exists (select 1 from aplikace.rezervace_strihu r where r.zakaznik_id = z.id and r.zruseno is null and r.zacatek > aplikace.ted(z.zkusebni)) then
    raise exception 'Zákazník má objednaný termín, e-mail mu smazat nejde.'; end if;
  if e is not null and e is distinct from lower(z.email) then
    select c.id into jiny from aplikace.zakaznik c where c.firma_id = z.firma_id and c.zkusebni = z.zkusebni and lower(c.email) = e and c.id <> z.id limit 1;
    if jiny is not null then raise exception 'Tenhle e-mail už má jiný zákazník.'; end if;
    if z.zkusebni then raise exception 'Zkušebnímu zákazníkovi e-mail měnit nejde.'; end if;
  end if;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po, firma_id)
  values (lower(auth.jwt() ->> 'email'), 'zakaznik_oprava', z.id::text, jsonb_build_object('jmeno', z.jmeno, 'prijmeni', z.prijmeni, 'email', z.email, 'telefon', z.telefon),
          jsonb_build_object('jmeno', jm, 'prijmeni', pj, 'email', e, 'telefon', tel), z.firma_id);
  update aplikace.zakaznik set jmeno = jm, prijmeni = pj, email = e, telefon = tel where id = z.id;
  update aplikace.rezervace_strihu set zakaznik = jm where zakaznik_id = z.id and zruseno is null and zacatek > aplikace.ted(z.zkusebni);
  return jsonb_build_object('ok', true);
end $f$;
revoke all on function public.app_zakaznik_oprav(bigint, text, text, text, text) from public, anon;
grant execute on function public.app_zakaznik_oprav(bigint, text, text, text, text) to authenticated;

-- údaje k opravě (telefon i e-mail) vydá jen holiči, který kartu vidí
create or replace function public.app_zakaznik_udaje(p_zakaznik_id bigint) returns jsonb
language plpgsql stable security definer set search_path to '' as $f$
declare hid int := analytika.muj_holic(); z aplikace.zakaznik;
begin
  if auth.uid() is null or hid is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  select * into z from aplikace.zakaznik c where c.id = p_zakaznik_id and c.firma_id = aplikace.firma_holice(hid);
  if not found or not aplikace.zakaznik_vidi(z.id, hid) then raise exception 'Zákazník nenalezen.'; end if;
  return jsonb_build_object('id', z.id, 'jmeno', z.jmeno, 'prijmeni', z.prijmeni, 'email', z.email, 'telefon', z.telefon, 'zkusebni', z.zkusebni);
end $f$;
revoke all on function public.app_zakaznik_udaje(bigint) from public, anon;
grant execute on function public.app_zakaznik_udaje(bigint) to authenticated;

-- Sloučení zdvojených zkušebních karet (17. 12. 2026, provedeno ručně přes SQL, původní karty v aplikace.zmena, oblast zakaznik_slouceni):
-- karty se stejným e-mailem ve firmě se sloučily do nejstarší, střihy, nabídky a uvolněné termíny se převěsily. Potom:
create unique index if not exists zakaznik_firma_email_jedna on aplikace.zakaznik (firma_id, zkusebni, lower(email)) where email is not null;
