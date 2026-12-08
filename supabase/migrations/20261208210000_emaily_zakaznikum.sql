-- E-maily zákazníkům (fáze 3, zatím jen na zkušebních datech; Keksa 8. 12. 2026, připomínky k návrhu
-- Otázky/261208_KABINET_emaily_zakaznikum_pripominky.html): připomenutí 24 hodin předem (bez odkazu „Nemůžu přijít“),
-- zrušení holičem (holič ruší sám) s volitelnou nabídkou nových termínů (od data, které zvolí holič; kolik jich nabídne,
-- tolik je tlačítek; termíny se neblokují – platí, kdo si je vezme první) a potvrzení nového termínu.
-- Obecný text každého e-mailu si holič píše sám; aplikace k němu přidá shrnutí rezervace.
-- Odesílání e-mailů není připojené: e-maily se jen řadí do fronty aplikace.email_zakaznik. Nic se nemaže.

create table if not exists aplikace.zakaznik (
  id bigint generated always as identity primary key,
  holic_id int not null references analytika.holic (id),
  jmeno text not null,
  email text,
  nabizet_termin boolean,          -- null = podle nastavení holiče
  zkusebni boolean not null default false,
  vytvoreno timestamptz not null default now()
);
alter table aplikace.zakaznik enable row level security;
revoke all on aplikace.zakaznik from anon, authenticated;

alter table aplikace.rezervace_strihu add column if not exists zakaznik_id bigint references aplikace.zakaznik (id);
alter table aplikace.rezervace_strihu add column if not exists zruseno timestamptz;
alter table aplikace.rezervace_strihu add column if not exists nahrazuje bigint references aplikace.rezervace_strihu (id);
alter table aplikace.rezervace_strihu add column if not exists pripomenuto timestamptz;
create unique index if not exists strih_jeden_v_case on aplikace.rezervace_strihu (holic_id, zacatek) where zruseno is null;

create table if not exists aplikace.strih_volby (
  holic_id int primary key references analytika.holic (id),
  nabizet_termin boolean not null default true,
  pripominat boolean not null default true,
  text_pripomenuti text, text_zruseni text, text_potvrzeni text,
  kdy timestamptz not null default now()
);
alter table aplikace.strih_volby enable row level security;
revoke all on aplikace.strih_volby from anon, authenticated;
drop trigger if exists zz_log on aplikace.strih_volby;
create trigger zz_log after insert or update or delete on aplikace.strih_volby for each row execute function aplikace.log_spoust();

create table if not exists aplikace.strih_nabidka (
  id bigint generated always as identity primary key,
  strih_id bigint not null references aplikace.rezervace_strihu (id),
  token text not null unique,
  terminy timestamp[] not null,
  vytvoreno timestamptz not null default now(),
  prijato timestamptz,
  novy_strih_id bigint references aplikace.rezervace_strihu (id)
);
alter table aplikace.strih_nabidka enable row level security;
revoke all on aplikace.strih_nabidka from anon, authenticated;

create table if not exists aplikace.email_zakaznik (
  id bigint generated always as identity primary key,
  kdy timestamptz not null default now(),
  typ text not null check (typ in ('pripomenuti', 'zruseni', 'potvrzeni')),
  holic_id int not null references analytika.holic (id),
  strih_id bigint references aplikace.rezervace_strihu (id),
  komu text not null,
  predmet text not null,
  telo text not null,
  stav text not null default 'ceka' check (stav in ('ceka', 'odeslano', 'chyba')),
  vyrizeno timestamptz, pokusu int not null default 0, chyba text
);
alter table aplikace.email_zakaznik enable row level security;
revoke all on aplikace.email_zakaznik from anon, authenticated;

-- zrušené střihy se nikde neukazují (Můj den, Příjmy z práce, kalendář v telefonu)
do $mig$
declare f text; d text; stare constant text := 'from aplikace.rezervace_strihu r where r.holic_id = hid and'; nove constant text := 'from aplikace.rezervace_strihu r where r.zruseno is null and r.holic_id = hid and';
begin
  foreach f in array array['app_prijmy', 'kalendar_ics'] loop
    select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = f;
    if position(nove in d) = 0 then
      if position(stare in d) = 0 then raise exception '%: místo pro úpravu nenalezeno', f; end if;
      execute replace(d, stare, nove);
    end if;
  end loop;
end $mig$;

create or replace function public.app_moje_strihy(p_holic_id int default null) returns jsonb language plpgsql stable security definer set search_path to '' as $function$
declare hid int; vse boolean; dnes date := (now() at time zone 'Europe/Prague')::date;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  vse := coalesce(analytika.moje_role(), '') in ('admin', 'majitel');
  hid := case when vse then coalesce(p_holic_id, analytika.muj_holic()) else analytika.muj_holic() end;
  if hid is null then return '[]'::jsonb; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'd', r.zacatek::date, 'a', to_char(r.zacatek, 'FMHH24:MI'), 'b', to_char(r.konec, 'FMHH24:MI'),
                    'jmeno', split_part(btrim(r.zakaznik), ' ', 1), 'sluzba', r.sluzba, 'zkusebni', r.zkusebni,
                    'ma_email', z.email is not null, 'nabizet', coalesce(z.nabizet_termin, v.nabizet_termin, true),
                    'pujde_zrusit', r.zacatek > (now() at time zone 'Europe/Prague')) order by r.zacatek), '[]'::jsonb)
            from aplikace.rezervace_strihu r left join aplikace.zakaznik z on z.id = r.zakaznik_id left join aplikace.strih_volby v on v.holic_id = r.holic_id
           where r.zruseno is null and r.holic_id = hid and r.zacatek >= dnes and r.zacatek < dnes + 42);
end $function$;

-- pomocné: adresa stránky pro zákazníka, český zápis termínu, výchozí texty, složení e-mailu do fronty
create or replace function aplikace.termin_adresa() returns text language sql immutable set search_path to '' as $$ select 'https://tbdb-consulting.github.io/kabinet-holicu/termin/?t='::text $$;
create or replace function aplikace.termin_text(z timestamp) returns text language sql immutable set search_path to '' as $$
  select (array['pondělí','úterý','středa','čtvrtek','pátek','sobota','neděle'])[extract(isodow from z)::int] || ' ' || to_char(z, 'FMDD. FMMM. YYYY') || ' v ' || to_char(z, 'FMHH24:MI') $$;
create or replace function aplikace.strih_vychozi_text(p_typ text) returns text language sql immutable set search_path to '' as $$
  select case p_typ when 'pripomenuti' then E'Dobrý den,\npřipomínám váš termín. Těším se na vás.'
                    when 'zruseni' then E'Dobrý den,\nomlouvám se, váš termín musím bohužel zrušit.'
                    else E'Dobrý den,\nváš nový termín je potvrzený. Těším se na vás.' end $$;

create or replace function aplikace.strih_email(p_typ text, p_strih_id bigint, p_nabidka_id bigint default null) returns bigint language plpgsql security definer set search_path to '' as $function$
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
  insert into aplikace.email_zakaznik (typ, holic_id, strih_id, komu, predmet, telo) values (p_typ, r.holic_id, r.id, lower(z.email), predmet, telo) returning id into nid;
  return nid;
end $function$;
revoke all on function aplikace.strih_email(text, bigint, bigint) from public, anon, authenticated;

-- nastavení holiče: nabízet nový termín, připomínat, vlastní texty (null v parametru = neměnit)
create or replace function public.app_strih_volby(p_nabizet boolean default null, p_pripominat boolean default null, p_texty jsonb default null) returns jsonb language plpgsql security definer set search_path to '' as $function$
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
      text_potvrzeni = case when p_texty ? 'potvrzeni' then nullif(btrim(p_texty ->> 'potvrzeni'), '') else text_potvrzeni end, kdy = now()
     where holic_id = hid;
  end if;
  select * into v from aplikace.strih_volby where holic_id = hid;
  return jsonb_build_object('nabizet', coalesce(v.nabizet_termin, true), 'pripominat', coalesce(v.pripominat, true),
    'texty', jsonb_build_object('pripomenuti', v.text_pripomenuti, 'zruseni', v.text_zruseni, 'potvrzeni', v.text_potvrzeni),
    'vychozi', jsonb_build_object('pripomenuti', aplikace.strih_vychozi_text('pripomenuti'), 'zruseni', aplikace.strih_vychozi_text('zruseni'), 'potvrzeni', aplikace.strih_vychozi_text('potvrzeni')),
    'emaily', (select coalesce(jsonb_agg(to_jsonb(q)), '[]'::jsonb) from (select e.id, e.kdy, e.typ, e.predmet, e.telo, e.stav from aplikace.email_zakaznik e where e.holic_id = hid order by e.id desc limit 20) q));
end $function$;
revoke all on function public.app_strih_volby(boolean, boolean, jsonb) from public, anon;
grant execute on function public.app_strih_volby(boolean, boolean, jsonb) to authenticated;

-- volné hodiny holiče od zvoleného data (nejdál 6 týdnů): ve zveřejněných týdnech jen v jeho rezervovaných křeslech (bez uvolněných hodin);
-- v týdnech, které ještě zveřejněné nejsou, zatím pracovní dny 9–17 (dočasné, než fáze 3 určí, kdy holič přijímá objednávky)
create or replace function aplikace.strih_volne(p_hid int, p_od date, p_max int) returns setof timestamp language sql stable security definer set search_path to '' as $function$
  with ted as (select (now() at time zone 'Europe/Prague') as t),
  zver as (select t.od from aplikace.tyden t where t.stav in ('zverejneno', 'vyuctovano')),
  kandidati as (
    select (s.tyden_od + s.den)::timestamp + make_interval(hours => g.h) as z
      from aplikace.smena s join zver on zver.od = s.tyden_od cross join lateral generate_series(s.hod_od, s.hod_do - 1) g(h)
     where s.holic_id = p_hid and not exists (select 1 from aplikace.uvolneni u where u.smena_id = s.id and g.h >= u.hod_od and g.h < u.hod_do)
    union
    select d::timestamp + make_interval(hours => h) from generate_series(greatest(p_od, (select t::date from ted)), (select t::date from ted) + 42, interval '1 day') d cross join generate_series(9, 16) h
     where extract(isodow from d) <= 5 and not exists (select 1 from zver where zver.od = date_trunc('week', d)::date))
  select k.z from kandidati k, ted
   where k.z > ted.t and k.z::date >= coalesce(p_od, ted.t::date) and k.z < ted.t::date + 43
     and not exists (select 1 from aplikace.rezervace_strihu r where r.holic_id = p_hid and r.zruseno is null and r.zacatek < k.z + interval '1 hour' and r.konec > k.z)
   order by k.z limit greatest(1, least(coalesce(p_max, 12), 40));
$function$;
revoke all on function aplikace.strih_volne(int, date, int) from public, anon, authenticated;

create or replace function public.app_strih_terminy(p_od date default null, p_max int default 12) returns jsonb language plpgsql stable security definer set search_path to '' as $function$
declare hid int;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  hid := analytika.muj_holic();
  if hid is null then raise exception 'Termíny jsou jen pro holiče.' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('z', to_char(x, 'YYYY-MM-DD"T"HH24:MI'), 't', aplikace.termin_text(x)) order by x), '[]'::jsonb) from aplikace.strih_volne(hid, p_od, p_max) x);
end $function$;
revoke all on function public.app_strih_terminy(date, int) from public, anon;
grant execute on function public.app_strih_terminy(date, int) to authenticated;

-- zrušení střihu holičem; p_terminy = termíny, které zákazníkovi nabízí (prázdné = bez nabídky)
create or replace function public.app_strih_zrus(p_strih_id bigint, p_terminy timestamp[] default null) returns jsonb language plpgsql security definer set search_path to '' as $function$
declare hid int; r aplikace.rezervace_strihu; z aplikace.zakaznik; t timestamp; nab bigint; n int := coalesce(array_length(p_terminy, 1), 0); em bigint;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  hid := analytika.muj_holic();
  select * into r from aplikace.rezervace_strihu where id = p_strih_id and holic_id = hid for update;
  if not found then raise exception 'Tahle rezervace střihu není tvoje.' using errcode = '42501'; end if;
  if r.zruseno is not null then raise exception 'Tenhle střih už je zrušený.'; end if;
  if r.zacatek <= (now() at time zone 'Europe/Prague') then raise exception 'Zrušit jde jen střih, který teprve bude.'; end if;
  if exists (select 1 from aplikace.prijem p where p.strih_id = r.id and p.zruseno is null) then raise exception 'Tenhle střih už má zapsanou platbu.'; end if;
  if n > 10 then raise exception 'Nabídnout jde nejvýš 10 termínů.'; end if;
  select * into z from aplikace.zakaznik where id = r.zakaznik_id;
  update aplikace.rezervace_strihu set zruseno = now() where id = r.id;
  if z.email is null then return jsonb_build_object('email', false, 'terminu', 0); end if;
  if n > 0 then
    foreach t in array p_terminy loop
      if t is null or t <= (now() at time zone 'Europe/Prague') or exists (select 1 from aplikace.rezervace_strihu x where x.holic_id = hid and x.zruseno is null and x.zacatek < t + interval '1 hour' and x.konec > t) then
        raise exception 'Termín % už není volný.', aplikace.termin_text(t);
      end if;
    end loop;
    insert into aplikace.strih_nabidka (strih_id, token, terminy) values (r.id, replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''), (select array_agg(distinct x order by x) from unnest(p_terminy) x)) returning id into nab;
  end if;
  em := aplikace.strih_email('zruseni', r.id, nab);
  return jsonb_build_object('email', em is not null, 'terminu', n);
end $function$;
revoke all on function public.app_strih_zrus(bigint, timestamp[]) from public, anon;
grant execute on function public.app_strih_zrus(bigint, timestamp[]) to authenticated;

-- stránka pro zákazníka (bez přihlášení, podle tajného odkazu z e-mailu): co se nabízí
create or replace function public.strih_nabidka(p_token text) returns jsonb language plpgsql stable security definer set search_path to '' as $function$
declare n aplikace.strih_nabidka; r aplikace.rezervace_strihu; h text; novy timestamp;
begin
  if p_token is null or length(p_token) < 32 then return jsonb_build_object('stav', 'neplatna'); end if;
  select * into n from aplikace.strih_nabidka where token = p_token;
  if not found then return jsonb_build_object('stav', 'neplatna'); end if;
  select * into r from aplikace.rezervace_strihu where id = n.strih_id;
  select coalesce(x.zobrazene, x.jmeno) into h from analytika.holic x where x.id = r.holic_id;
  select x.zacatek into novy from aplikace.rezervace_strihu x where x.id = n.novy_strih_id and x.zruseno is null;
  return jsonb_build_object('stav', case when novy is not null then 'prijato' else 'nabidka' end, 'holic', h, 'sluzba', r.sluzba, 'puvodni', aplikace.termin_text(r.zacatek),
    'novy', case when novy is not null then aplikace.termin_text(novy) end,
    'terminy', (select coalesce(jsonb_agg(jsonb_build_object('z', to_char(t, 'YYYY-MM-DD"T"HH24:MI'), 't', aplikace.termin_text(t),
        'volny', t > (now() at time zone 'Europe/Prague') and not exists (select 1 from aplikace.rezervace_strihu x where x.holic_id = r.holic_id and x.zruseno is null and x.zacatek < t + interval '1 hour' and x.konec > t)) order by t), '[]'::jsonb)
      from unnest(n.terminy) t));
end $function$;
revoke all on function public.strih_nabidka(text) from public;
grant execute on function public.strih_nabidka(text) to anon, authenticated;

-- stránka pro zákazníka: přijetí jednoho z nabídnutých termínů
create or replace function public.strih_nabidka_prijmi(p_token text, p_z timestamp) returns jsonb language plpgsql security definer set search_path to '' as $function$
declare n aplikace.strih_nabidka; r aplikace.rezervace_strihu; nid bigint;
begin
  if p_token is null or length(p_token) < 32 then return jsonb_build_object('ok', false, 'duvod', 'neplatna'); end if;
  select * into n from aplikace.strih_nabidka where token = p_token for update;
  if not found then return jsonb_build_object('ok', false, 'duvod', 'neplatna'); end if;
  if n.novy_strih_id is not null and exists (select 1 from aplikace.rezervace_strihu x where x.id = n.novy_strih_id and x.zruseno is null) then return jsonb_build_object('ok', false, 'duvod', 'prijato'); end if;
  if p_z is null or not (p_z = any(n.terminy)) then return jsonb_build_object('ok', false, 'duvod', 'neplatna'); end if;
  if p_z <= (now() at time zone 'Europe/Prague') then return jsonb_build_object('ok', false, 'duvod', 'obsazeno'); end if;
  select * into r from aplikace.rezervace_strihu where id = n.strih_id;
  if exists (select 1 from aplikace.rezervace_strihu x where x.holic_id = r.holic_id and x.zruseno is null and x.zacatek < p_z + interval '1 hour' and x.konec > p_z) then return jsonb_build_object('ok', false, 'duvod', 'obsazeno'); end if;
  begin
    insert into aplikace.rezervace_strihu (holic_id, zacatek, konec, zakaznik, sluzba, zkusebni, zakaznik_id, nahrazuje)
    values (r.holic_id, p_z, p_z + interval '1 hour', r.zakaznik, r.sluzba, r.zkusebni, r.zakaznik_id, r.id) returning id into nid;
  exception when unique_violation then return jsonb_build_object('ok', false, 'duvod', 'obsazeno');
  end;
  update aplikace.strih_nabidka set prijato = now(), novy_strih_id = nid where id = n.id;
  perform aplikace.strih_email('potvrzeni', nid);
  return jsonb_build_object('ok', true, 'termin', aplikace.termin_text(p_z));
end $function$;
revoke all on function public.strih_nabidka_prijmi(text, timestamp) from public;
grant execute on function public.strih_nabidka_prijmi(text, timestamp) to anon, authenticated;

-- připomenutí 24 hodin předem: zařadí do fronty střihy, které začínají za 23,5 až 24 hodin (spouštět každých 15 minut).
-- Naplánované spouštění se zapne až s odesíláním e-mailů.
create or replace function aplikace.pripomenuti_do_fronty() returns int language plpgsql security definer set search_path to '' as $function$
declare x record; n int := 0; ted timestamp := now() at time zone 'Europe/Prague';
begin
  for x in select r.id from aplikace.rezervace_strihu r join aplikace.zakaznik z on z.id = r.zakaznik_id and z.email is not null
            left join aplikace.strih_volby v on v.holic_id = r.holic_id
           where r.zruseno is null and r.pripomenuto is null and coalesce(v.pripominat, true)
             and r.zacatek > ted + interval '23 hours 30 minutes' and r.zacatek <= ted + interval '24 hours' loop
    perform aplikace.strih_email('pripomenuti', x.id);
    update aplikace.rezervace_strihu set pripomenuto = now() where id = x.id;
    n := n + 1;
  end loop;
  return n;
end $function$;
revoke all on function aplikace.pripomenuti_do_fronty() from public, anon, authenticated;
