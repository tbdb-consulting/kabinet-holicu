-- Oznámení do telefonu (Keksa 14. 12. 2026, výběr A1 B1 C1 D1 E1 F3 G1): nová zpráva a nová rezervace od zákazníka.
-- Holič si oznámení zapíná sám na každém zařízení (odběr), každý druh zvlášť, noční klid si nastaví (výchozí 21–7).
-- Text oznámení neobsahuje jméno zákazníka ani obsah zprávy. Odesílá Edge Function „oznameni“ (klíče si při prvním běhu vytvoří sama
-- a uloží sem; v repozitáři ani v chatu nejsou). Zatím jen zkušebním holičům a adminovi (rezim = 'test').
create extension if not exists pg_net with schema extensions;

create table if not exists aplikace.oznameni_nastaveni (
  id int primary key default 1 check (id = 1),
  rezim text not null default 'test' check (rezim in ('vypnuto', 'test', 'vsichni')),
  vapid_verejny text, vapid_soukromy text,
  tajne text not null default replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''),
  adresa text not null default 'https://bgnzfrxnvkifvpmrilgd.supabase.co/functions/v1/oznameni');
insert into aplikace.oznameni_nastaveni (id) values (1) on conflict do nothing;

create table if not exists aplikace.oznameni_volby (
  email text primary key, zpravy boolean not null default true, rezervace boolean not null default true,
  klid_od int default 21 check (klid_od between 0 and 23), klid_do int default 7 check (klid_do between 0 and 23),
  novinek int not null default 0, zmeneno timestamptz not null default now(),
  check ((klid_od is null) = (klid_do is null)), check (klid_od is null or klid_od <> klid_do));

create table if not exists aplikace.oznameni_odber (
  id bigint generated always as identity primary key, email text not null, endpoint text not null unique,
  p256dh text not null, auth text not null, zarizeni text, vytvoreno timestamptz not null default now(),
  posledni_ok timestamptz, chyb int not null default 0);
create index if not exists oznameni_odber_email on aplikace.oznameni_odber (email);

create table if not exists aplikace.oznameni_fronta (
  id bigint generated always as identity primary key, kdy timestamptz not null default now(), email text not null,
  druh text not null check (druh in ('zprava', 'rezervace', 'zkouska')), text text not null, tab text not null default 'domu',
  poslat_po timestamptz not null default now(), stav text not null default 'ceka' check (stav in ('ceka', 'odesilam', 'odeslano', 'chyba', 'zahozeno')),
  vzato timestamptz, vyrizeno timestamptz, chyba text);
create index if not exists oznameni_fronta_ceka on aplikace.oznameni_fronta (poslat_po) where stav in ('ceka', 'odesilam');

alter table aplikace.oznameni_nastaveni enable row level security;
alter table aplikace.oznameni_volby enable row level security;
alter table aplikace.oznameni_odber enable row level security;
alter table aplikace.oznameni_fronta enable row level security;
revoke all on aplikace.oznameni_nastaveni, aplikace.oznameni_volby, aplikace.oznameni_odber, aplikace.oznameni_fronta from anon, authenticated;

-- komu se oznámení smějí posílat
create or replace function aplikace.oznameni_smi(p_email text) returns boolean language sql stable security definer set search_path to '' as $$
  select case (select rezim from aplikace.oznameni_nastaveni where id = 1)
    when 'vsichni' then true
    when 'test' then exists (select 1 from analytika.holic h where lower(h.email) = lower(p_email) and h.aktivni and h.zkusebni)
                  or exists (select 1 from analytika.opravneni o where lower(o.email) = lower(p_email) and o.role = 'admin')
    else false end $$;

-- kdy smí oznámení odejít: hned, nebo po konci nočního klidu příjemce (pražský čas)
create or replace function aplikace.oznameni_kdy(p_email text) returns timestamptz language plpgsql stable security definer set search_path to '' as $$
declare a int; b int; t timestamp := now() at time zone 'Europe/Prague'; h int := extract(hour from t)::int; d date := t::date;
begin
  select klid_od, klid_do into a, b from aplikace.oznameni_volby where email = lower(p_email);
  if not found then a := 21; b := 7; end if;
  if a is null then return now(); end if;
  if a > b then
    if h >= a then return ((d + 1)::timestamp + make_interval(hours => b)) at time zone 'Europe/Prague'; end if;
    if h < b then return (d::timestamp + make_interval(hours => b)) at time zone 'Europe/Prague'; end if;
  elsif h >= a and h < b then return (d::timestamp + make_interval(hours => b)) at time zone 'Europe/Prague';
  end if;
  return now();
end $$;

-- popostrčí odesílací funkci, když něco čeká
create or replace function aplikace.oznameni_odesli() returns void language plpgsql security definer set search_path to '' as $$
declare n aplikace.oznameni_nastaveni;
begin
  select * into n from aplikace.oznameni_nastaveni where id = 1;
  if n.rezim = 'vypnuto' then return; end if;
  if not exists (select 1 from aplikace.oznameni_fronta f where (f.stav = 'ceka' or (f.stav = 'odesilam' and f.vzato < now() - interval '5 minutes')) and f.poslat_po <= now()) then return; end if;
  perform net.http_post(url := n.adresa, body := '{}'::jsonb, headers := jsonb_build_object('Content-Type', 'application/json', 'x-kabinet', n.tajne), timeout_milliseconds := 20000);
exception when others then null;   -- odeslání oznámení nesmí shodit zápis zprávy ani rezervace
end $$;

create or replace function aplikace.oznameni_zarad(p_email text, p_druh text, p_text text, p_tab text, p_hned boolean default false) returns void
language plpgsql security definer set search_path to '' as $$
declare e text := lower(p_email); v aplikace.oznameni_volby; kdy timestamptz;
begin
  if e is null or not aplikace.oznameni_smi(e) or not exists (select 1 from aplikace.oznameni_odber o where o.email = e) then return; end if;
  select * into v from aplikace.oznameni_volby where email = e;
  if found and ((p_druh = 'zprava' and not v.zpravy) or (p_druh = 'rezervace' and not v.rezervace)) then return; end if;
  -- pojistka proti hromadnému zápisu (generátor zkušebních dat): nejvýš 2 oznámení o rezervaci v jedné transakci
  if p_druh = 'rezervace' and (select count(*) from aplikace.oznameni_fronta f where f.email = e and f.druh = 'rezervace' and f.kdy = now()) >= 2 then return; end if;
  kdy := case when p_hned then now() else aplikace.oznameni_kdy(e) end;
  insert into aplikace.oznameni_fronta (email, druh, text, tab, poslat_po) values (e, p_druh, left(p_text, 200), p_tab, kdy);
  if kdy <= now() then perform aplikace.oznameni_odesli(); end if;
exception when others then null;
end $$;

create or replace function aplikace.oznameni_zprava_trg() returns trigger language plpgsql security definer set search_path to '' as $$
declare kdo text; r record;
begin
  kdo := case when new.od_role = 'aplikace' then 'Aplikace' else coalesce(aplikace.uzivatel_jmeno(new.od_email), 'kolegy') end;
  for r in
    select distinct p.email from (
      select lower(h.email) as email from analytika.holic h where new.cil = 'holic' and h.id = new.komu_holic_id and h.aktivni
      union select lower(new.komu_email) where new.cil = 'uzivatel'
      union select lower(h.email) from analytika.holic h where new.cil = 'vsichni' and h.aktivni
         and (new.firma_id is null or h.firma_id = new.firma_id or new.firma_id = any(coalesce(h.dalsi_firmy, '{}')))
      union select lower(o.email) from analytika.opravneni o where new.cil = 'sprava' and o.role in ('admin', 'majitel', 'odpovedny')
         and (o.role = 'admin' or new.firma_id is null or o.firma_id = new.firma_id)) p
     where p.email is not null and p.email is distinct from lower(new.od_email)
  loop perform aplikace.oznameni_zarad(r.email, 'zprava', 'Nová zpráva od: ' || kdo, 'zpravy'); end loop;
  return new;
exception when others then return new;
end $$;
drop trigger if exists zprava_oznameni on aplikace.zprava;
create trigger zprava_oznameni after insert on aplikace.zprava for each row execute function aplikace.oznameni_zprava_trg();

-- nová rezervace, kterou si zákazník udělal sám (puvod = 'zakaznik'); ostatní původy zapisuje holič nebo o nich chodí zpráva
create or replace function aplikace.oznameni_strih_trg() returns trigger language plpgsql security definer set search_path to '' as $$
begin
  if new.puvod = 'zakaznik' and new.zruseno is null and new.zacatek > (now() at time zone 'Europe/Prague') then
    perform aplikace.oznameni_zarad((select h.email from analytika.holic h where h.id = new.holic_id), 'rezervace', 'Nová rezervace: ' || aplikace.termin_text(new.zacatek), 'domu');
  end if;
  return new;
exception when others then return new;
end $$;
drop trigger if exists strih_oznameni on aplikace.rezervace_strihu;
create trigger strih_oznameni after insert on aplikace.rezervace_strihu for each row execute function aplikace.oznameni_strih_trg();

-- ===== aplikace (přihlášený uživatel) =====
create or replace function public.app_oznameni() returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare e text := lower(auth.jwt() ->> 'email'); v aplikace.oznameni_volby;
begin
  if auth.uid() is null or e is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  select * into v from aplikace.oznameni_volby where email = e;
  return jsonb_build_object('povoleno', aplikace.oznameni_smi(e), 'klic', (select vapid_verejny from aplikace.oznameni_nastaveni where id = 1),
    'zpravy', coalesce(v.zpravy, true), 'rezervace', coalesce(v.rezervace, true), 'klid', v.email is null or v.klid_od is not null,
    'klid_od', case when v.email is null then 21 else coalesce(v.klid_od, 21) end, 'klid_do', case when v.email is null then 7 else coalesce(v.klid_do, 7) end,
    'zarizeni', (select count(*) from aplikace.oznameni_odber o where o.email = e),
    'koncovky', (select coalesce(jsonb_agg(right(o.endpoint, 24)), '[]'::jsonb) from aplikace.oznameni_odber o where o.email = e));
end $$;

create or replace function public.app_oznameni_uloz(p_zpravy boolean, p_rezervace boolean, p_klid boolean, p_klid_od int, p_klid_do int) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare e text := lower(auth.jwt() ->> 'email'); a int := case when p_klid then p_klid_od end; b int := case when p_klid then p_klid_do end;
begin
  if auth.uid() is null or e is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  if p_klid and (a is null or b is null or a not between 0 and 23 or b not between 0 and 23 or a = b) then raise exception 'Vyber, od kolika do kolika hodin má být klid.'; end if;
  insert into aplikace.oznameni_volby (email, zpravy, rezervace, klid_od, klid_do) values (e, coalesce(p_zpravy, true), coalesce(p_rezervace, true), a, b)
  on conflict (email) do update set zpravy = excluded.zpravy, rezervace = excluded.rezervace, klid_od = excluded.klid_od, klid_do = excluded.klid_do, zmeneno = now();
  return public.app_oznameni();
end $$;

create or replace function public.app_oznameni_odber(p_endpoint text, p_p256dh text, p_auth text, p_zarizeni text default null) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare e text := lower(auth.jwt() ->> 'email');
begin
  if auth.uid() is null or e is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  if not aplikace.oznameni_smi(e) then raise exception 'Oznámení zatím nejsou zapnutá.'; end if;
  if p_endpoint is null or p_endpoint !~ '^https://' or length(p_endpoint) > 1000 or coalesce(length(p_p256dh), 0) not between 20 and 200 or coalesce(length(p_auth), 0) not between 8 and 100 then raise exception 'Zařízení se nepodařilo přihlásit k oznámením.'; end if;
  insert into aplikace.oznameni_odber (email, endpoint, p256dh, auth, zarizeni) values (e, p_endpoint, p_p256dh, p_auth, left(p_zarizeni, 40))
  on conflict (endpoint) do update set email = excluded.email, p256dh = excluded.p256dh, auth = excluded.auth, zarizeni = excluded.zarizeni, chyb = 0;
  delete from aplikace.oznameni_odber o where o.email = e and o.id not in (select id from aplikace.oznameni_odber where email = e order by id desc limit 5);
  insert into aplikace.oznameni_volby (email) values (e) on conflict do nothing;
  return public.app_oznameni();
end $$;

create or replace function public.app_oznameni_odhlas(p_endpoint text) returns jsonb language plpgsql security definer set search_path to '' as $$
declare e text := lower(auth.jwt() ->> 'email');
begin
  if auth.uid() is null or e is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  delete from aplikace.oznameni_odber where email = e and endpoint = p_endpoint;
  return public.app_oznameni();
end $$;

create or replace function public.app_oznameni_videno() returns void language plpgsql security definer set search_path to '' as $$
begin
  update aplikace.oznameni_volby set novinek = 0 where email = lower(auth.jwt() ->> 'email') and novinek <> 0;
end $$;

create or replace function public.app_oznameni_zkus() returns jsonb language plpgsql security definer set search_path to '' as $$
declare e text := lower(auth.jwt() ->> 'email');
begin
  if auth.uid() is null or e is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  if not exists (select 1 from aplikace.oznameni_odber o where o.email = e) then raise exception 'Nejdřív zapni oznámení na tomhle zařízení.'; end if;
  if (select count(*) from aplikace.oznameni_fronta f where f.email = e and f.druh = 'zkouska' and f.kdy > now() - interval '1 hour') >= 10 then raise exception 'Zkoušek bylo dost, zkus to za hodinu.'; end if;
  perform aplikace.oznameni_zarad(e, 'zkouska', 'Zkouška: oznámení fungují.', 'oznameni', true);
  return jsonb_build_object('ok', true);
end $$;

-- ===== odesílací funkce (jen service_role, navíc tajné heslo z nastavení) =====
create or replace function public.oznameni_davka(p_tajne text, p_verejny text default null, p_soukromy text default null) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare n aplikace.oznameni_nastaveni; vys jsonb;
begin
  select * into n from aplikace.oznameni_nastaveni where id = 1 for update;
  if p_tajne is distinct from n.tajne then raise exception 'Přístup odepřen.' using errcode = '42501'; end if;
  if n.vapid_verejny is null and p_verejny is not null and p_soukromy is not null then
    update aplikace.oznameni_nastaveni set vapid_verejny = p_verejny, vapid_soukromy = p_soukromy where id = 1 returning * into n;
  end if;
  if n.vapid_verejny is null then return jsonb_build_object('klice', false); end if;
  with vzate as (
    update aplikace.oznameni_fronta f set stav = 'odesilam', vzato = now()
     where f.id in (select id from aplikace.oznameni_fronta where (stav = 'ceka' or (stav = 'odesilam' and vzato < now() - interval '5 minutes')) and poslat_po <= now() order by id limit 200 for update skip locked)
    returning f.id, f.email, f.text, f.tab),
  sk as (select email, array_agg(id order by id) ids, count(*) n, (array_agg(text order by id desc))[1] txt, (array_agg(tab order by id desc))[1] tab from vzate group by email),
  poc as (update aplikace.oznameni_volby v set novinek = v.novinek + sk.n from sk where v.email = sk.email returning v.email, v.novinek)
  select coalesce(jsonb_agg(jsonb_build_object('ids', sk.ids, 'text', case when sk.n = 1 then sk.txt else 'Máš ' || sk.n || ' novinky v aplikaci.' end,
           'tab', case when sk.n = 1 then sk.tab else 'domu' end, 'pocet', coalesce((select novinek from poc where poc.email = sk.email), sk.n),
           'odbery', (select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'endpoint', o.endpoint, 'p256dh', o.p256dh, 'auth', o.auth)), '[]'::jsonb) from aplikace.oznameni_odber o where o.email = sk.email))), '[]'::jsonb)
    into vys from sk;
  return jsonb_build_object('klice', true, 'verejny', n.vapid_verejny, 'soukromy', n.vapid_soukromy, 'polozky', vys);
end $$;

create or replace function public.oznameni_vysledek(p_tajne text, p_vysledky jsonb) returns void language plpgsql security definer set search_path to '' as $$
declare x jsonb;
begin
  if p_tajne is distinct from (select tajne from aplikace.oznameni_nastaveni where id = 1) then raise exception 'Přístup odepřen.' using errcode = '42501'; end if;
  for x in select * from jsonb_array_elements(coalesce(p_vysledky, '[]'::jsonb)) loop
    update aplikace.oznameni_fronta set stav = case when (x ->> 'ok')::boolean then 'odeslano' when x ->> 'chyba' = 'bez zařízení' then 'zahozeno' else 'chyba' end, vyrizeno = now(), chyba = left(x ->> 'chyba', 300)
     where id in (select (jsonb_array_elements_text(x -> 'ids'))::bigint);
    update aplikace.oznameni_odber set posledni_ok = now(), chyb = 0 where id in (select (jsonb_array_elements_text(coalesce(x -> 'dobre', '[]'::jsonb)))::bigint);
    delete from aplikace.oznameni_odber where id in (select (jsonb_array_elements_text(coalesce(x -> 'mrtve', '[]'::jsonb)))::bigint);
  end loop;
end $$;

revoke all on function public.oznameni_davka(text, text, text), public.oznameni_vysledek(text, jsonb) from public, anon, authenticated;
grant execute on function public.oznameni_davka(text, text, text), public.oznameni_vysledek(text, jsonb) to service_role;
revoke all on function public.app_oznameni(), public.app_oznameni_uloz(boolean, boolean, boolean, int, int), public.app_oznameni_odber(text, text, text, text), public.app_oznameni_odhlas(text), public.app_oznameni_videno(), public.app_oznameni_zkus() from public, anon;
grant execute on function public.app_oznameni(), public.app_oznameni_uloz(boolean, boolean, boolean, int, int), public.app_oznameni_odber(text, text, text, text), public.app_oznameni_odhlas(text), public.app_oznameni_videno(), public.app_oznameni_zkus() to authenticated;

-- odložená oznámení (po nočním klidu) odcházejí každou minutu
select cron.schedule('kabinet-oznameni', '* * * * *', 'select aplikace.oznameni_odesli()');
