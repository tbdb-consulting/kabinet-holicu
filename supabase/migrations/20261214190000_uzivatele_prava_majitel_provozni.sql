-- Uživatelé firmy a práva majitele a provozního u holičů (výběr Keksy 14. 12. 2026, 19 úkonů).
-- Majitel i provozní: seznam uživatelů se stavem, pozvánka e-mailem (i znovu), barva holiče.
-- Jen majitel (a admin): přidat holiče, opravit jméno a e-mail, vypnout a zapnout, změnit provozovnu,
-- další firma holiče, dát a odebrat práva provozního, založit provozního, který nestříhá, „zároveň holič“.
-- Dalšího majitele dál přidává jen admin (prehled_ulozit_opravneni beze změny).
-- Hodiny týdně, fixní blok a výhradní křeslo zatím obrazovku nemají (rozhodnutí o nájmu jen v databázi).

-- Pozvánky: kdo komu kdy poslal odkaz na přihlášení (samotný e-mail posílá web přes přihlášení odkazem).
create table if not exists aplikace.pozvanka (
  id bigint generated always as identity primary key,
  email text not null check (email = lower(email)),
  firma_id int references analytika.firma(id),
  kdo text not null,
  kdy timestamptz not null default now());
create index if not exists pozvanka_email on aplikace.pozvanka (email, kdy desc);
alter table aplikace.pozvanka enable row level security;
revoke all on aplikace.pozvanka from anon, authenticated;

-- Pomocná: smí volající spravovat uživatele aktuální firmy (majitel a admin)?
create or replace function aplikace.uz_jen_majitel() returns void language plpgsql stable security definer set search_path to '' as $$
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
end $$;
revoke all on function aplikace.uz_jen_majitel() from public, anon, authenticated;

-- Holič aktuální firmy (i vypnutý), jinak chyba.
create or replace function aplikace.uz_holic(p_holic_id int) returns analytika.holic language plpgsql stable security definer set search_path to '' as $$
declare h analytika.holic;
begin
  select * into h from analytika.holic x where x.id = p_holic_id and x.firma_id = aplikace.firma_ted();
  if h.id is null then raise exception 'Holiče jsem v téhle firmě nenašel.'; end if;
  return h;
end $$;
revoke all on function aplikace.uz_holic(int) from public, anon, authenticated;

-- Kontrola e-mailu: platný tvar a nikdo jiný ho nemá (holič ani účet správy). p_holic_id / p_ok_opravneni = výjimky.
create or replace function aplikace.uz_email_volny(p_email text, p_holic_id int default null, p_ok_opravneni boolean default false) returns text
language plpgsql stable security definer set search_path to '' as $$
declare e text := lower(btrim(coalesce(p_email, '')));
begin
  if e !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' or length(e) > 200 then raise exception 'E-mail nevypadá správně.'; end if;
  if exists (select 1 from analytika.holic h where lower(h.email) = e and h.id is distinct from p_holic_id) then
    raise exception 'Tenhle e-mail už má jiný holič.'; end if;
  if not p_ok_opravneni and exists (select 1 from analytika.opravneni o where o.email = e
       and o.holic_id is distinct from p_holic_id and (p_holic_id is null or o.email <> coalesce((select lower(h.email) from analytika.holic h where h.id = p_holic_id), ''))) then
    raise exception 'Tenhle e-mail už má jiný uživatel aplikace.'; end if;
  return e;
end $$;
revoke all on function aplikace.uz_email_volny(text, int, boolean) from public, anon, authenticated;

-- Seznam uživatelů aktuální firmy se stavem (majitel, provozní, admin).
create or replace function public.app_uzivatele() returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare f int; r text := analytika.moje_role();
begin
  perform analytika.over_pristup(array['admin', 'majitel', 'odpovedny']);
  f := aplikace.firma_ted();
  return jsonb_build_object(
    'firma_id', f, 'role', r,
    'provozovny', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'nazev', p.nazev) order by p.id), '[]'::jsonb) from analytika.provozovna p where p.firma_id = f),
    'uzivatele', (select coalesce(jsonb_agg(u order by (u->>'aktivni')::boolean desc, u->>'poradi', lower(u->>'jmeno')), '[]'::jsonb) from (
      select jsonb_build_object(
        'holic_id', h.id, 'email', lower(h.email), 'jmeno', coalesce(h.zobrazene, h.jmeno), 'cele_jmeno', h.cele_jmeno,
        'aktivni', h.aktivni, 'zkusebni', h.zkusebni, 'barva', h.barva, 'jazyk', h.jazyk,
        'provozovna_id', h.provozovna_id, 'provozovna', (select p.nazev from analytika.provozovna p where p.id = h.provozovna_id),
        'dalsi_firmy', coalesce(to_jsonb(h.dalsi_firmy), '[]'::jsonb),
        'role', coalesce(o.role, 'holic'), 'je_holic', coalesce(o.je_holic, true),
        'hodin_tyden', (select v.hodin_tyden from analytika.v_najem_rozhodnuti_posledni v where v.holic_id = h.id),
        'fix', (select v.hodin_fixu_tyden > 0 from analytika.v_najem_rozhodnuti_posledni v where v.holic_id = h.id),
        'prihlasen', (select max(a.last_sign_in_at) from auth.users a where lower(a.email) = lower(h.email)),
        'pozvanka', (select max(p.kdy) from aplikace.pozvanka p where p.email = lower(h.email)),
        'poradi', case coalesce(o.role, 'holic') when 'majitel' then '1' when 'odpovedny' then '2' else '3' end) u
        from analytika.holic h
        left join lateral (select x.role, x.je_holic from analytika.opravneni x where (x.holic_id = h.id or x.email = lower(h.email)) and x.role in ('majitel', 'odpovedny', 'admin')
                            order by array_position(array['admin','majitel','odpovedny'], x.role) limit 1) o on true
       where h.firma_id = f and (h.aktivni or r in ('admin', 'majitel', 'odpovedny'))
      union all
      select jsonb_build_object(
        'holic_id', null, 'email', o.email, 'jmeno', coalesce(nullif(btrim(o.poznamka), ''), aplikace.uzivatel_jmeno(o.email)), 'cele_jmeno', null,
        'aktivni', true, 'zkusebni', false, 'barva', null, 'jazyk', null, 'provozovna_id', null, 'provozovna', null, 'dalsi_firmy', '[]'::jsonb,
        'role', o.role, 'je_holic', false, 'hodin_tyden', null, 'fix', false,
        'prihlasen', (select max(a.last_sign_in_at) from auth.users a where lower(a.email) = o.email),
        'pozvanka', (select max(p.kdy) from aplikace.pozvanka p where p.email = o.email),
        'poradi', case o.role when 'majitel' then '1' else '2' end)
        from analytika.opravneni o
       where o.firma_id = f and o.role in ('majitel', 'odpovedny')
         and not exists (select 1 from analytika.holic h where h.firma_id = f and (h.id = o.holic_id or lower(h.email) = o.email))) x(u)));
end $$;
revoke all on function public.app_uzivatele() from public, anon;
grant execute on function public.app_uzivatele() to authenticated;

-- Přidat holiče (jen majitel a admin). Barvu a VS přidělí aplikace, přednost začíná na žádné.
create or replace function public.app_holic_pridej(p_jmeno text, p_email text, p_provozovna_id int, p_jazyk text default 'cs',
  p_cele_jmeno text default null, p_telefon text default null) returns int language plpgsql security definer set search_path to '' as $$
declare f int; j text := btrim(coalesce(p_jmeno, '')); e text; o analytika.opravneni; nid int; b text; zk boolean; k text; cj text := nullif(btrim(coalesce(p_cele_jmeno, '')), '');
begin
  perform aplikace.uz_jen_majitel();
  f := aplikace.firma_ted();
  if length(j) < 2 or length(j) > 40 then raise exception 'Napiš, jak mu říkáte (2 až 40 znaků).'; end if;
  if not exists (select 1 from analytika.provozovna p where p.id = p_provozovna_id and p.firma_id = f) then raise exception 'Vyber provozovnu.'; end if;
  if coalesce(p_jazyk, 'cs') not in ('cs', 'en') then raise exception 'Jazyk: česky nebo anglicky.'; end if;
  -- e-mail smí mít jen provozní téže firmy, který zatím nestříhá (pak se k němu holič připojí)
  e := lower(btrim(coalesce(p_email, '')));
  select * into o from analytika.opravneni x where x.email = e;
  if o.email is not null and not (o.role = 'odpovedny' and o.firma_id = f and o.holic_id is null) then raise exception 'Tenhle e-mail už má jiný uživatel aplikace.'; end if;
  e := aplikace.uz_email_volny(e, null, o.email is not null);
  if exists (select 1 from analytika.holic h where h.firma_id = f and h.aktivni and lower(coalesce(h.zobrazene, h.jmeno)) = lower(j)) then
    raise exception 'Holič „%“ už ve firmě je. Odliš ho, třeba počátečním písmenem příjmení.', j; end if;
  k := case when cj is not null and not exists (select 1 from analytika.holic h where h.jmeno = cj) then cj
            when not exists (select 1 from analytika.holic h where h.jmeno = j) then j end;
  if k is null then raise exception 'Holič „%“ už v aplikaci je (možná v jiné firmě). Odliš ho, třeba počátečním písmenem příjmení.', j; end if;
  select coalesce(x.zkusebni, false) into zk from analytika.firma x where x.id = f;
  -- barva: první z palety, kterou ve firmě nikdo nemá
  select c into b from unnest(array['#a8b8ee','#f6dc9c','#b5e6c6','#f5bfe0','#a9dcee','#efb894','#c9b3ea','#d6efa0','#f6b8b8','#9fe0cf','#dede9a','#bcc9f7']) with ordinality u(c, n)
   where not exists (select 1 from analytika.holic h where h.firma_id = f and h.aktivni and h.barva = u.c) order by n limit 1;
  insert into analytika.holic (firma_id, jmeno, zobrazene, cele_jmeno, email, telefon, jazyk, provozovna_id, aktivni, prednost, barva, zkusebni, poznamka)
  values (f, k, j, cj, e,
          nullif(btrim(coalesce(p_telefon, '')), ''), coalesce(p_jazyk, 'cs'), p_provozovna_id, true, 0, coalesce(b, '#a8b8ee'), zk, 'přidal ' || aplikace.kdo())
  returning id into nid;
  if o.email is not null then update analytika.opravneni set holic_id = nid, je_holic = true where email = e; end if;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'holic_pridan', nid::text, null,
    jsonb_build_object('jmeno', j, 'firma_id', f, 'provozovna_id', p_provozovna_id, 'jazyk', coalesce(p_jazyk, 'cs')));
  return nid;
end $$;
revoke all on function public.app_holic_pridej(text, text, int, text, text, text) from public, anon;
grant execute on function public.app_holic_pridej(text, text, int, text, text, text) to authenticated;

-- Opravit jméno (jak mu říkají) a e-mail (jen majitel a admin). Interní jméno holiče (klíč) se nemění.
create or replace function public.app_holic_uprav(p_holic_id int, p_jmeno text, p_email text) returns void language plpgsql security definer set search_path to '' as $$
declare h analytika.holic; j text := btrim(coalesce(p_jmeno, '')); e text;
begin
  perform aplikace.uz_jen_majitel();
  h := aplikace.uz_holic(p_holic_id);
  if length(j) < 2 or length(j) > 40 then raise exception 'Napiš, jak mu říkáte (2 až 40 znaků).'; end if;
  e := aplikace.uz_email_volny(p_email, h.id);
  if exists (select 1 from analytika.holic x where x.firma_id = h.firma_id and x.aktivni and x.id <> h.id and lower(coalesce(x.zobrazene, x.jmeno)) = lower(j)) then
    raise exception 'Holič „%“ už ve firmě je.', j; end if;
  if j is not distinct from coalesce(h.zobrazene, h.jmeno) and e is not distinct from lower(h.email) then return; end if;
  update analytika.holic set zobrazene = j, email = e where id = h.id;
  if lower(h.email) is distinct from e and h.email is not null then
    update analytika.opravneni set email = e, holic_id = h.id where email = lower(h.email);
  end if;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'holic_uprav', h.id::text,
    jsonb_build_object('jmeno', coalesce(h.zobrazene, h.jmeno), 'email', lower(h.email)), jsonb_build_object('jmeno', j, 'email', e));
end $$;
revoke all on function public.app_holic_uprav(int, text, text) from public, anon;
grant execute on function public.app_holic_uprav(int, text, text) to authenticated;

-- Vypnout a zapnout holiče (jen majitel a admin). Vypnout jde jen bez budoucích křesel a objednaných zákazníků.
create or replace function public.app_holic_aktivni(p_holic_id int, p_aktivni boolean) returns void language plpgsql security definer set search_path to '' as $$
declare h analytika.holic; n_s int; n_z int;
begin
  perform aplikace.uz_jen_majitel();
  h := aplikace.uz_holic(p_holic_id);
  if p_aktivni is null or h.aktivni = p_aktivni then return; end if;
  if not p_aktivni then
    if h.id = analytika.muj_holic() then raise exception 'Sám sebe vypnout nejde.'; end if;
    if exists (select 1 from analytika.opravneni o where (o.holic_id = h.id or o.email = lower(h.email)) and o.role in ('majitel', 'admin')) then
      raise exception 'Majitele vypnout nejde.'; end if;
    select count(*) into n_s from aplikace.smena s where s.holic_id = h.id and aplikace.smena_zacatek(s.tyden_od, s.den, s.hod_od) > now();
    select count(*) into n_z from aplikace.rezervace_strihu r where r.holic_id = h.id and r.zruseno is null and r.zacatek > now() and not r.zkusebni;
    if n_s > 0 or n_z > 0 then
      raise exception 'Vypnout teď nejde: %.', concat_ws(' a ',
        case when n_s > 0 then 'má ještě ' || n_s || case when n_s = 1 then ' rezervované křeslo' when n_s < 5 then ' rezervovaná křesla' else ' rezervovaných křesel' end || ' do budoucna' end,
        case when n_z > 0 then 'má ' || n_z || case when n_z = 1 then ' objednaného zákazníka' else ' objednaných zákazníků' end end);
    end if;
  end if;
  update analytika.holic set aktivni = p_aktivni where id = h.id;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'holic_aktivni', h.id::text, to_jsonb(h.aktivni), to_jsonb(p_aktivni));
end $$;
revoke all on function public.app_holic_aktivni(int, boolean) from public, anon;
grant execute on function public.app_holic_aktivni(int, boolean) to authenticated;

-- Změnit provozovnu holiče (jen majitel a admin).
create or replace function public.app_holic_provozovna(p_holic_id int, p_provozovna_id int) returns void language plpgsql security definer set search_path to '' as $$
declare h analytika.holic;
begin
  perform aplikace.uz_jen_majitel();
  h := aplikace.uz_holic(p_holic_id);
  if not exists (select 1 from analytika.provozovna p where p.id = p_provozovna_id and p.firma_id = h.firma_id) then raise exception 'Vyber provozovnu.'; end if;
  if h.provozovna_id is not distinct from p_provozovna_id then return; end if;
  update analytika.holic set provozovna_id = p_provozovna_id,
         provozovna2_id = case when provozovna2_id = p_provozovna_id then h.provozovna_id else provozovna2_id end where id = h.id;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'holic_provozovna', h.id::text, to_jsonb(h.provozovna_id), to_jsonb(p_provozovna_id));
end $$;
revoke all on function public.app_holic_provozovna(int, int) from public, anon;
grant execute on function public.app_holic_provozovna(int, int) to authenticated;

-- Pozvánka (majitel, provozní, admin): zapíše, kdo komu poslal; e-mail s odkazem pošle web přihlášením odkazem.
create or replace function public.app_pozvanka(p_email text) returns jsonb language plpgsql security definer set search_path to '' as $$
declare f int; e text := lower(btrim(coalesce(p_email, ''))); posl timestamptz;
begin
  perform analytika.over_pristup(array['admin', 'majitel', 'odpovedny']);
  f := aplikace.firma_ted();
  if not exists (select 1 from analytika.holic h where lower(h.email) = e and h.firma_id = f and h.aktivni)
     and not exists (select 1 from analytika.opravneni o where o.email = e and o.firma_id = f and o.role in ('majitel', 'odpovedny')) then
    raise exception 'Tenhle e-mail jsem v téhle firmě nenašel.'; end if;
  select max(p.kdy) into posl from aplikace.pozvanka p where p.email = e;
  if posl > now() - interval '60 seconds' then raise exception 'Pozvánka odešla před chvílí. Další jde poslat za minutu.'; end if;
  if (select count(*) from aplikace.pozvanka p where p.kdo = aplikace.kdo() and p.kdy > now() - interval '1 hour') >= 20 then
    raise exception 'Za hodinu jde poslat nejvýš 20 pozvánek.'; end if;
  insert into aplikace.pozvanka (email, firma_id, kdo) values (e, f, aplikace.kdo());
  return jsonb_build_object('ok', true, 'kdy', now());
end $$;
revoke all on function public.app_pozvanka(text) from public, anon;
grant execute on function public.app_pozvanka(text) to authenticated;

-- Práva provozního: dát a odebrat (jen majitel a admin). Holiči firmy, nebo nový účet provozního, který nestříhá (p_jmeno).
create or replace function public.app_provozni_nastav(p_email text, p_provozni boolean, p_jmeno text default null) returns void language plpgsql security definer set search_path to '' as $$
declare f int; e text := lower(btrim(coalesce(p_email, ''))); o analytika.opravneni; h analytika.holic;
begin
  perform aplikace.uz_jen_majitel();
  f := aplikace.firma_ted();
  if p_provozni is null then raise exception 'Chybí volba ano / ne.'; end if;
  select * into o from analytika.opravneni x where x.email = e;
  select * into h from analytika.holic x where lower(x.email) = e;
  if p_provozni then
    if o.email is not null then
      if o.role = 'odpovedny' and o.firma_id = f then return; end if;
      raise exception 'Tenhle účet už má jinou roli.' using errcode = '42501';
    end if;
    if h.id is not null then
      if h.firma_id <> f or not h.aktivni then raise exception 'Holiče jsem v téhle firmě nenašel.'; end if;
      insert into analytika.opravneni (email, role, firma_id, holic_id, je_holic) values (e, 'odpovedny', f, h.id, true);
    else
      e := aplikace.uz_email_volny(e);
      if length(btrim(coalesce(p_jmeno, ''))) < 2 then raise exception 'Napiš jméno provozního.'; end if;
      insert into analytika.opravneni (email, role, firma_id, je_holic, poznamka) values (e, 'odpovedny', f, false, left(btrim(p_jmeno), 40));
    end if;
    insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'provozni', e, null, to_jsonb('odpovedny'::text));
  else
    if o.email is null then return; end if;
    if o.role <> 'odpovedny' or o.firma_id is distinct from f then raise exception 'Odebrat jde jen práva provozního.' using errcode = '42501'; end if;
    if e = lower(auth.jwt() ->> 'email') then raise exception 'Sám sobě práva odebrat nejde.'; end if;
    delete from analytika.opravneni where email = e;
    insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'provozni', e, to_jsonb(row_to_json(o)), null);
  end if;
end $$;
revoke all on function public.app_provozni_nastav(text, boolean, text) from public, anon;
grant execute on function public.app_provozni_nastav(text, boolean, text) to authenticated;

-- „Zároveň holič“ u provozního: jen majitel a admin, u provozního své firmy nebo u sebe.
create or replace function public.prehled_opravneni_holic(p_email text, p_je_holic boolean) returns void language plpgsql security definer set search_path to '' as $$
declare e text := lower(trim(p_email)); ja text := lower(auth.jwt() ->> 'email'); r analytika.opravneni; puv boolean;
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  if p_je_holic is null then raise exception 'Chybí volba ano / ne.'; end if;
  select * into r from analytika.opravneni o where o.email = e;
  if not found or r.role not in ('majitel', 'odpovedny') then raise exception 'Volba je jen u majitele a provozního.'; end if;
  if analytika.moje_role() <> 'admin' and not (e = ja or (r.role = 'odpovedny' and r.firma_id is not distinct from analytika.moje_firma())) then
    raise exception 'Tohle u tohohle účtu měnit nemůžeš.' using errcode = '42501'; end if;
  if p_je_holic and r.holic_id is null and not exists (select 1 from analytika.holic h where lower(h.email) = e) then
    raise exception 'K tomuhle účtu není mezi holiči nikdo se stejným e-mailem. Nejdřív ho přidej jako holiče se stejným e-mailem.'; end if;
  puv := r.je_holic;
  if puv = p_je_holic then return; end if;
  update analytika.opravneni set je_holic = p_je_holic,
         holic_id = coalesce(holic_id, (select h.id from analytika.holic h where lower(h.email) = e)) where email = e;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (ja, 'role_je_holic', r.id::text, to_jsonb(puv), to_jsonb(p_je_holic));
end $$;

-- Barva holiče: i provozní (výběr Keksy, bod 6).
create or replace function public.app_uloz_barvu(p_holic_id integer, p_barva text) returns void language plpgsql security definer set search_path to '' as $$
declare v_stara text;
begin
  perform analytika.over_pristup(array['admin', 'majitel', 'odpovedny']);
  p_barva := lower(p_barva);
  if p_barva is null or p_barva !~ '^#[0-9a-f]{6}$' then raise exception 'Barva musí být ve tvaru #rrggbb.'; end if;
  select h.barva into v_stara from analytika.holic h where h.id = p_holic_id and h.aktivni and aplikace.vidim_holice(h.id);
  if not found then raise exception 'Holič nenalezen.'; end if;
  if v_stara is not distinct from p_barva then return; end if;
  update analytika.holic set barva = p_barva where id = p_holic_id and aplikace.vidim_holice(id);
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'barva', p_holic_id::text, to_jsonb(v_stara), to_jsonb(p_barva));
end $$;

-- Další firma holiče: i majitel, ale jen u holičů své firmy (výběr Keksy, bod 7).
create or replace function public.app_holic_dalsi_firmy(p_holic_id integer, p_firmy integer[]) returns void language plpgsql security definer set search_path to '' as $$
declare h analytika.holic; nove int[];
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  select * into h from analytika.holic x where x.id = p_holic_id and x.aktivni;
  if h.id is null or (analytika.moje_role() <> 'admin' and h.firma_id <> aplikace.firma_ted()) then raise exception 'Holič nenalezen.'; end if;
  select coalesce(array_agg(distinct f.id order by f.id), '{}') into nove from analytika.firma f where f.id = any(coalesce(p_firmy, '{}')) and f.id <> h.firma_id;
  if exists (select 1 from unnest(coalesce(p_firmy, '{}')) x where x <> h.firma_id and not exists (select 1 from analytika.firma f where f.id = x)) then raise exception 'Firmu jsem nenašel.'; end if;
  if analytika.moje_role() <> 'admin' and exists (select 1 from analytika.firma f where f.id = any(nove) and f.zkusebni and not coalesce((select x.zkusebni from analytika.firma x where x.id = h.firma_id), false)) then
    raise exception 'Firmu jsem nenašel.'; end if;
  if nove is not distinct from h.dalsi_firmy then return; end if;
  if exists (select 1 from aplikace.smena s where s.holic_id = h.id and s.firma_id <> h.firma_id and not s.firma_id = any(nove)
              and aplikace.smena_zacatek(s.tyden_od, s.den, s.hod_od) > now()) then
    raise exception 'Holič má v té firmě ještě budoucí rezervovaná křesla. Nejdřív je uvolni nebo přeplánuj.';
  end if;
  update analytika.holic set dalsi_firmy = nove where id = h.id;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'holic', 'dalsi_firmy ' || h.id, to_jsonb(h.dalsi_firmy), to_jsonb(nove));
end $$;
