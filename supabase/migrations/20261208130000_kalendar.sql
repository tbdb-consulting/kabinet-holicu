-- Kalendář holiče k odběru (část C, dohodnuto: Google kalendář odběrem přes tajný odkaz, až 6 týdnů,
-- v události jen den, čas a křestní jméno; uvolněné nepřevzaté křeslo ne).
-- Odkaz je tajný: kdo ho zná, kalendář přečte bez přihlášení. Holič si může vytvořit nový, starý tím přestane platit.
-- V kalendáři jsou: rezervovaná křesla ve zveřejněných týdnech (bez uvolněných hodin) a rezervace střihu (křestní jméno zákazníka).

create table if not exists aplikace.kalendar_odkaz (
  holic_id int primary key references analytika.holic (id),
  token text not null unique,
  vytvoreno timestamptz not null default now(),
  cteno timestamptz,
  cteni int not null default 0
);
alter table aplikace.kalendar_odkaz enable row level security;
revoke all on aplikace.kalendar_odkaz from anon, authenticated;

-- přihlášený holič: vrátí svůj odkaz (založí ho při prvním volání); p_novy = true vytvoří nový a starý zneplatní
create or replace function public.app_kalendar_odkaz(p_novy boolean default false) returns jsonb language plpgsql security definer set search_path to '' as $function$
declare hid int; t text; r aplikace.kalendar_odkaz;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  hid := analytika.muj_holic();
  if hid is null or not exists (select 1 from analytika.holic h where h.id = hid and h.aktivni) then raise exception 'Kalendář je jen pro holiče.' using errcode = '42501'; end if;
  t := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
  if p_novy then
    insert into aplikace.kalendar_odkaz (holic_id, token) values (hid, t)
    on conflict (holic_id) do update set token = excluded.token, vytvoreno = now(), cteno = null, cteni = 0;
  else
    insert into aplikace.kalendar_odkaz (holic_id, token) values (hid, t) on conflict (holic_id) do nothing;
  end if;
  select * into r from aplikace.kalendar_odkaz k where k.holic_id = hid;
  return jsonb_build_object('token', r.token, 'vytvoreno', r.vytvoreno, 'cteno', r.cteno, 'cteni', r.cteni);
end $function$;
revoke all on function public.app_kalendar_odkaz(boolean) from public, anon;
grant execute on function public.app_kalendar_odkaz(boolean) to authenticated;

-- text kalendáře (formát iCalendar) podle tajného odkazu; bez přihlášení. Neplatný odkaz = prázdný výsledek.
create or replace function public.kalendar_ics(p_token text) returns text language plpgsql security definer set search_path to '' as $function$
declare hid int; dnes date := (now() at time zone 'Europe/Prague')::date; nl text := E'\r\n'; o text; razitko text := to_char(now() at time zone 'UTC', 'YYYYMMDD"T"HH24MISS"Z"');
  utc constant text := 'YYYYMMDD"T"HH24MISS"Z"';
begin
  if p_token is null or length(p_token) < 32 then return null; end if;
  select k.holic_id into hid from aplikace.kalendar_odkaz k join analytika.holic h on h.id = k.holic_id and h.aktivni where k.token = p_token;
  if hid is null then return null; end if;
  update aplikace.kalendar_odkaz set cteno = now(), cteni = cteni + 1 where holic_id = hid;
  o := 'BEGIN:VCALENDAR' || nl || 'VERSION:2.0' || nl || 'PRODID:-//Kabinet holicu//Kalendar//CS' || nl || 'CALSCALE:GREGORIAN' || nl || 'METHOD:PUBLISH' || nl
    || 'X-WR-CALNAME:Kabinet holičů' || nl || 'X-WR-TIMEZONE:Europe/Prague' || nl || 'REFRESH-INTERVAL;VALUE=DURATION:PT1H' || nl || 'X-PUBLISHED-TTL:PT1H' || nl;
  -- rezervovaná křesla ve zveřejněných týdnech, bez hodin, které holič uvolnil a nikdo je zatím nepřevzal
  o := o || coalesce((
    select string_agg('BEGIN:VEVENT' || nl || 'UID:kreslo-' || hid || '-' || to_char(q.den, 'YYYYMMDD') || '-' || q.kreslo_id || '-' || q.a || '@kabinet-holicu' || nl
        || 'DTSTAMP:' || razitko || nl
        || 'DTSTART:' || to_char(((q.den + make_interval(hours => q.a)) at time zone 'Europe/Prague') at time zone 'UTC', utc) || nl
        || 'DTEND:' || to_char(((q.den + make_interval(hours => q.b)) at time zone 'Europe/Prague') at time zone 'UTC', utc) || nl
        || 'SUMMARY:Křeslo ' || q.kod || nl || 'LOCATION:' || replace(q.prov, ',', '\,') || nl || 'TRANSP:OPAQUE' || nl || 'END:VEVENT' || nl, '' order by q.den, q.a)
      from (
        select x.den, x.kreslo_id, x.kod, x.prov, min(x.h) as a, max(x.h) + 1 as b
          from (
            select (s.tyden_od + s.den)::date as den, s.id, s.kreslo_id, k.kod, p.nazev as prov, g.h,
                   g.h - row_number() over (partition by s.id order by g.h) as sk
              from aplikace.smena s join aplikace.tyden t on t.od = s.tyden_od and t.stav in ('zverejneno', 'vyuctovano')
              join analytika.kreslo k on k.id = s.kreslo_id join analytika.provozovna p on p.id = k.provozovna_id
              cross join lateral generate_series(s.hod_od, s.hod_do - 1) g(h)
             where s.holic_id = hid and (s.tyden_od + s.den) >= dnes and (s.tyden_od + s.den) < dnes + 42
               and not exists (select 1 from aplikace.uvolneni u where u.smena_id = s.id and g.h >= u.hod_od and g.h < u.hod_do)
          ) x group by x.den, x.id, x.kreslo_id, x.kod, x.prov, x.sk
      ) q), '');
  -- rezervace střihu: jen čas a křestní jméno zákazníka
  o := o || coalesce((
    select string_agg('BEGIN:VEVENT' || nl || 'UID:strih-' || r.id || '@kabinet-holicu' || nl || 'DTSTAMP:' || razitko || nl
        || 'DTSTART:' || to_char((r.zacatek at time zone 'Europe/Prague') at time zone 'UTC', utc) || nl
        || 'DTEND:' || to_char((r.konec at time zone 'Europe/Prague') at time zone 'UTC', utc) || nl
        || 'SUMMARY:' || regexp_replace(split_part(btrim(r.zakaznik), ' ', 1), '[,;\\\r\n]', '', 'g') || nl || 'TRANSP:OPAQUE' || nl || 'END:VEVENT' || nl, '' order by r.zacatek)
      from aplikace.rezervace_strihu r where r.holic_id = hid and r.zacatek >= dnes and r.zacatek < dnes + 42), '');
  return o || 'END:VCALENDAR' || nl;
end $function$;
revoke all on function public.kalendar_ics(text) from public;
grant execute on function public.kalendar_ics(text) to anon, authenticated;
