-- Simulace fáze 3 na zkušebních datech a nabídka uvolněného termínu dalším zákazníkům (Keksa 9. 12. 2026, připomínky k návrhu
-- Otázky/261208_KABINET_simulace_faze3_pripominky.html: „postav“, posun času „ano“, krok 1 „ano“).
-- 1) aplikace.faze3_volby: vypínač ostré fáze 3 a posun času pro zkušební data (hodiny dopředu).
-- 2) Pojistka: do fronty e-mailů zákazníkům nejde zařadit e-mail skutečnému zákazníkovi, dokud fáze 3 není ostrá.
-- 3) Zákazník odpadne na poslední chvíli: holič při zrušení střihu nabídne termín svým dalším zákazníkům (jedna vlna, platí první,
--    kdo potvrdí; nabídka končí hodinu před začátkem). „Poslední chvíle“ = do začátku zbývá nejvýš 24 hodin počítaných jen z Po–Pá 8–22.
-- 4) Zkušební pošta pro admina (app_faze3): fronta e-mailů zkušebním zákazníkům, posun času, ruční spuštění připomenutí.
-- Nic se nemaže. Odesílání e-mailů dál není připojené.

create table if not exists aplikace.faze3_volby (
  id int primary key default 1 check (id = 1),
  ostra boolean not null default false,
  posun_hodin int not null default 0 check (posun_hodin between 0 and 1440),
  kdy timestamptz not null default now(), kdo text
);
insert into aplikace.faze3_volby (id) values (1) on conflict do nothing;
alter table aplikace.faze3_volby enable row level security;
revoke all on aplikace.faze3_volby from anon, authenticated;

-- „teď“ v pražském čase; u zkušebních dat posunuté o nastavený počet hodin
create or replace function aplikace.ted(p_zkusebni boolean) returns timestamp language sql stable security definer set search_path to '' as $$
  select (now() at time zone 'Europe/Prague') + case when p_zkusebni then make_interval(hours => coalesce((select posun_hodin from aplikace.faze3_volby where id = 1), 0)) else interval '0' end $$;
revoke all on function aplikace.ted(boolean) from public, anon, authenticated;

-- kolik hodin z úseku připadá na Po–Pá 8–22 (po celých hodinách; delší úsek než 14 dní = 999)
create or replace function aplikace.prac_hodin(p_od timestamp, p_do timestamp) returns int language sql immutable set search_path to '' as $$
  select case when p_do <= p_od then 0 when p_do - p_od > interval '14 days' then 999 else
    (select count(*)::int from generate_series(date_trunc('hour', p_od), p_do - interval '1 second', interval '1 hour') h
      where extract(isodow from h) <= 5 and extract(hour from h) between 8 and 21) end $$;

-- fronta e-mailů: příznak zkušební, nový typ „volny“ a pojistka
alter table aplikace.email_zakaznik add column if not exists zkusebni boolean not null default false;
update aplikace.email_zakaznik e set zkusebni = true where not e.zkusebni and exists (select 1 from aplikace.rezervace_strihu r where r.id = e.strih_id and r.zkusebni);
alter table aplikace.email_zakaznik drop constraint if exists email_zakaznik_typ_check;
alter table aplikace.email_zakaznik add constraint email_zakaznik_typ_check check (typ in ('pripomenuti', 'zruseni', 'potvrzeni', 'volny'));

create or replace function aplikace.email_zakaznik_pojistka() returns trigger language plpgsql security definer set search_path to '' as $function$
begin
  if new.zkusebni then
    if not exists (select 1 from aplikace.zakaznik z where z.holic_id = new.holic_id and z.zkusebni and lower(z.email) = lower(new.komu)) then
      raise exception 'Zkušební e-mail smí jít jen zkušebnímu zákazníkovi.';
    end if;
  elsif not coalesce((select ostra from aplikace.faze3_volby where id = 1), false) then
    raise exception 'Fáze 3 není zapnutá: e-mail skutečnému zákazníkovi se nezařadí.';
  end if;
  return new;
end $function$;
drop trigger if exists a_pojistka on aplikace.email_zakaznik;
create trigger a_pojistka before insert on aplikace.email_zakaznik for each row execute function aplikace.email_zakaznik_pojistka();

-- uvolněný termín a komu byl nabídnut
create table if not exists aplikace.strih_uvolneny (
  id bigint generated always as identity primary key,
  strih_id bigint not null unique references aplikace.rezervace_strihu (id),
  holic_id int not null references analytika.holic (id),
  zacatek timestamp not null, konec timestamp not null,
  zkusebni boolean not null default false,
  vytvoreno timestamptz not null default now(),
  novy_strih_id bigint references aplikace.rezervace_strihu (id), obsazeno timestamptz
);
create table if not exists aplikace.strih_uvolneny_komu (
  id bigint generated always as identity primary key,
  uvolneny_id bigint not null references aplikace.strih_uvolneny (id),
  zakaznik_id bigint not null references aplikace.zakaznik (id),
  token text not null unique,
  vytvoreno timestamptz not null default now(),
  unique (uvolneny_id, zakaznik_id)
);
alter table aplikace.strih_uvolneny enable row level security;
alter table aplikace.strih_uvolneny_komu enable row level security;
revoke all on aplikace.strih_uvolneny, aplikace.strih_uvolneny_komu from anon, authenticated;

-- e-mail do fronty: stávající typy + příznak zkušební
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
  insert into aplikace.email_zakaznik (typ, holic_id, strih_id, komu, predmet, telo, zkusebni)
    values (p_typ, r.holic_id, r.id, lower(z.email), predmet, telo, r.zkusebni and z.zkusebni) returning id into nid;
  return nid;
end $function$;
revoke all on function aplikace.strih_email(text, bigint, bigint) from public, anon, authenticated;

-- Můj den: u střihu navíc „posledni“ (jde nabídnout dalším zákazníkům); čas zkušebních střihů se bere posunutý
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
                    'pujde_zrusit', r.zacatek > aplikace.ted(r.zkusebni),
                    'posledni', r.zacatek - interval '1 hour' > aplikace.ted(r.zkusebni) and aplikace.prac_hodin(aplikace.ted(r.zkusebni), r.zacatek) <= 24) order by r.zacatek), '[]'::jsonb)
            from aplikace.rezervace_strihu r left join aplikace.zakaznik z on z.id = r.zakaznik_id left join aplikace.strih_volby v on v.holic_id = r.holic_id
           where r.zruseno is null and r.holic_id = hid and r.zacatek >= dnes and r.zacatek < dnes + 42);
end $function$;

-- zrušení střihu holičem; nově p_dalsim = nabídnout uvolněný termín dalším zákazníkům holiče
drop function if exists public.app_strih_zrus(bigint, timestamp[]);
create or replace function public.app_strih_zrus(p_strih_id bigint, p_terminy timestamp[] default null, p_dalsim boolean default false) returns jsonb language plpgsql security definer set search_path to '' as $function$
declare hid int; r aplikace.rezervace_strihu; z aplikace.zakaznik; t timestamp; nab bigint; n int := coalesce(array_length(p_terminy, 1), 0); em bigint;
  ted timestamp; uid bigint; k record; kid bigint; tok text; h text; dal int := 0;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  hid := analytika.muj_holic();
  select * into r from aplikace.rezervace_strihu where id = p_strih_id and holic_id = hid for update;
  if not found then raise exception 'Tahle rezervace střihu není tvoje.' using errcode = '42501'; end if;
  ted := aplikace.ted(r.zkusebni);
  if r.zruseno is not null then raise exception 'Tenhle střih už je zrušený.'; end if;
  if r.zacatek <= ted then raise exception 'Zrušit jde jen střih, který teprve bude.'; end if;
  if exists (select 1 from aplikace.prijem p where p.strih_id = r.id and p.zruseno is null) then raise exception 'Tenhle střih už má zapsanou platbu.'; end if;
  if n > 10 then raise exception 'Nabídnout jde nejvýš 10 termínů.'; end if;
  if coalesce(p_dalsim, false) and not (r.zacatek - interval '1 hour' > ted and aplikace.prac_hodin(ted, r.zacatek) <= 24) then
    raise exception 'Dalším zákazníkům jde termín nabídnout jen na poslední chvíli a nejpozději hodinu před začátkem.';
  end if;
  select * into z from aplikace.zakaznik where id = r.zakaznik_id;
  update aplikace.rezervace_strihu set zruseno = now() where id = r.id;
  if coalesce(p_dalsim, false) then
    select coalesce(x.zobrazene, x.jmeno) into h from analytika.holic x where x.id = hid;
    insert into aplikace.strih_uvolneny (strih_id, holic_id, zacatek, konec, zkusebni) values (r.id, hid, r.zacatek, r.konec, r.zkusebni) returning id into uid;
    for k in select c.id, c.email from aplikace.zakaznik c left join aplikace.strih_volby v on v.holic_id = c.holic_id
              where c.holic_id = hid and c.email is not null and c.id is distinct from r.zakaznik_id and c.zkusebni = r.zkusebni
                and coalesce(c.nabizet_termin, v.nabizet_termin, true)
                and not exists (select 1 from aplikace.rezervace_strihu x where x.zakaznik_id = c.id and x.zruseno is null and x.zacatek < r.konec and x.konec > r.zacatek)
              order by (c.nabizet_termin is true) desc, c.id limit 30 loop
      tok := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
      insert into aplikace.strih_uvolneny_komu (uvolneny_id, zakaznik_id, token) values (uid, k.id, tok) returning id into kid;
      insert into aplikace.email_zakaznik (typ, holic_id, strih_id, komu, predmet, telo, zkusebni)
        values ('volny', hid, null, lower(k.email), 'Uvolnil se termín: ' || aplikace.termin_text(r.zacatek) || ' – Kabinet holičů',
          E'Dobrý den,\nuvolnil se u mě termín. Pokud se vám hodí, potvrďte ho na odkazu níže.'
          || E'\n\nProvozovatel: Kabinet holičů\nTermín: ' || aplikace.termin_text(r.zacatek) || '–' || to_char(r.konec, 'FMHH24:MI') || E'\nHolič: ' || coalesce(h, '')
          || E'\n\nPotvrdit termín: ' || replace(aplikace.termin_adresa(), '?t=', '?u=') || tok
          || E'\n\nTermín dostane ten, kdo ho potvrdí první. Nabídka končí hodinu před začátkem.', r.zkusebni);
      dal := dal + 1;
    end loop;
  end if;
  if z.email is null then return jsonb_build_object('email', false, 'terminu', 0, 'dalsim', dal); end if;
  if n > 0 then
    foreach t in array p_terminy loop
      if t is null or t <= ted or exists (select 1 from aplikace.rezervace_strihu x where x.holic_id = hid and x.zruseno is null and x.zacatek < t + interval '1 hour' and x.konec > t) then
        raise exception 'Termín % už není volný.', aplikace.termin_text(t);
      end if;
    end loop;
    insert into aplikace.strih_nabidka (strih_id, token, terminy) values (r.id, replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''), (select array_agg(distinct x order by x) from unnest(p_terminy) x)) returning id into nab;
  end if;
  em := aplikace.strih_email('zruseni', r.id, nab);
  return jsonb_build_object('email', em is not null, 'terminu', n, 'dalsim', dal);
end $function$;
revoke all on function public.app_strih_zrus(bigint, timestamp[], boolean) from public, anon;
grant execute on function public.app_strih_zrus(bigint, timestamp[], boolean) to authenticated;

-- stránka pro zákazníka: uvolněný termín (odkaz ?u=…)
create or replace function public.strih_volny(p_token text) returns jsonb language plpgsql stable security definer set search_path to '' as $function$
declare k aplikace.strih_uvolneny_komu; u aplikace.strih_uvolneny; h text; s text;
begin
  if p_token is null or length(p_token) < 32 then return jsonb_build_object('stav', 'neplatna'); end if;
  select * into k from aplikace.strih_uvolneny_komu where token = p_token;
  if not found then return jsonb_build_object('stav', 'neplatna'); end if;
  select * into u from aplikace.strih_uvolneny where id = k.uvolneny_id;
  select coalesce(x.zobrazene, x.jmeno) into h from analytika.holic x where x.id = u.holic_id;
  s := case when u.novy_strih_id is not null and exists (select 1 from aplikace.rezervace_strihu x where x.id = u.novy_strih_id and x.zakaznik_id = k.zakaznik_id and x.zruseno is null) then 'vas'
            when u.novy_strih_id is not null or exists (select 1 from aplikace.rezervace_strihu x where x.holic_id = u.holic_id and x.zruseno is null and x.zacatek < u.konec and x.konec > u.zacatek) then 'obsazeno'
            when u.zacatek - interval '1 hour' <= aplikace.ted(u.zkusebni) then 'skoncilo' else 'volny' end;
  return jsonb_build_object('stav', s, 'holic', h, 'termin', aplikace.termin_text(u.zacatek) || '–' || to_char(u.konec, 'FMHH24:MI'));
end $function$;
revoke all on function public.strih_volny(text) from public;
grant execute on function public.strih_volny(text) to anon, authenticated;

create or replace function public.strih_volny_prijmi(p_token text) returns jsonb language plpgsql security definer set search_path to '' as $function$
declare k aplikace.strih_uvolneny_komu; u aplikace.strih_uvolneny; z aplikace.zakaznik; nid bigint;
begin
  if p_token is null or length(p_token) < 32 then return jsonb_build_object('ok', false, 'duvod', 'neplatna'); end if;
  select * into k from aplikace.strih_uvolneny_komu where token = p_token;
  if not found then return jsonb_build_object('ok', false, 'duvod', 'neplatna'); end if;
  select * into u from aplikace.strih_uvolneny where id = k.uvolneny_id for update;
  if u.novy_strih_id is not null then
    return jsonb_build_object('ok', false, 'duvod', case when exists (select 1 from aplikace.rezervace_strihu x where x.id = u.novy_strih_id and x.zakaznik_id = k.zakaznik_id) then 'vas' else 'obsazeno' end);
  end if;
  if u.zacatek - interval '1 hour' <= aplikace.ted(u.zkusebni) then return jsonb_build_object('ok', false, 'duvod', 'skoncilo'); end if;
  select * into z from aplikace.zakaznik where id = k.zakaznik_id;
  begin
    insert into aplikace.rezervace_strihu (holic_id, zacatek, konec, zakaznik, zkusebni, zakaznik_id)
    values (u.holic_id, u.zacatek, u.konec, z.jmeno, u.zkusebni, z.id) returning id into nid;
  exception when unique_violation then return jsonb_build_object('ok', false, 'duvod', 'obsazeno');
  end;
  update aplikace.strih_uvolneny set novy_strih_id = nid, obsazeno = now() where id = u.id;
  perform aplikace.strih_email('potvrzeni', nid);
  return jsonb_build_object('ok', true, 'termin', aplikace.termin_text(u.zacatek));
end $function$;
revoke all on function public.strih_volny_prijmi(text) from public;
grant execute on function public.strih_volny_prijmi(text) to anon, authenticated;

-- nabídka nového termínu po zrušení: čas zkušebních střihů se bere posunutý
do $mig$
declare f text; d text;
begin
  foreach f in array array['strih_nabidka', 'strih_nabidka_prijmi'] loop
    select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = f;
    if position('(now() at time zone ''Europe/Prague'')' in d) = 0 and position('aplikace.ted(' in d) = 0 then raise exception '%: místo pro úpravu nenalezeno', f; end if;
    execute replace(d, '(now() at time zone ''Europe/Prague'')', 'aplikace.ted(coalesce((select q.zkusebni from aplikace.rezervace_strihu q where q.id = n.strih_id), false))');
  end loop;
end $mig$;

-- připomenutí: okno jde rozšířit (simulace posouvá čas po hodinách); skuteční zákazníci až po zapnutí fáze 3
drop function if exists aplikace.pripomenuti_do_fronty();
create or replace function aplikace.pripomenuti_do_fronty(p_okno interval default '30 minutes') returns int language plpgsql security definer set search_path to '' as $function$
declare x record; n int := 0; ostra boolean := coalesce((select f.ostra from aplikace.faze3_volby f where f.id = 1), false);
begin
  for x in select r.id from aplikace.rezervace_strihu r join aplikace.zakaznik z on z.id = r.zakaznik_id and z.email is not null
            left join aplikace.strih_volby v on v.holic_id = r.holic_id
           where r.zruseno is null and r.pripomenuto is null and coalesce(v.pripominat, true) and ((r.zkusebni and z.zkusebni) or ostra)
             and r.zacatek > aplikace.ted(r.zkusebni) + interval '24 hours' - p_okno and r.zacatek <= aplikace.ted(r.zkusebni) + interval '24 hours' loop
    perform aplikace.strih_email('pripomenuti', x.id);
    update aplikace.rezervace_strihu set pripomenuto = now() where id = x.id;
    n := n + 1;
  end loop;
  return n;
end $function$;
revoke all on function aplikace.pripomenuti_do_fronty(interval) from public, anon, authenticated;

-- admin: zkušební pošta, posun času, ruční připomenutí
create or replace function public.app_faze3(p_posun_hodin int default null, p_pripomenuti boolean default false) returns jsonb language plpgsql security definer set search_path to '' as $function$
declare v aplikace.faze3_volby; pr int;
begin
  perform analytika.over_pristup(array['admin']);
  if p_posun_hodin is not null then
    if p_posun_hodin < 0 or p_posun_hodin > 1440 then raise exception 'Posun času jde nastavit od 0 do 1440 hodin.'; end if;
    update aplikace.faze3_volby set posun_hodin = p_posun_hodin, kdy = now(), kdo = aplikace.kdo() where id = 1;
  end if;
  if coalesce(p_pripomenuti, false) then pr := aplikace.pripomenuti_do_fronty(interval '60 minutes'); end if;
  select * into v from aplikace.faze3_volby where id = 1;
  return jsonb_build_object('ostra', v.ostra, 'posun_hodin', v.posun_hodin, 'ted', aplikace.termin_text(aplikace.ted(true)), 'pripomenuto', pr,
    'posta', (select coalesce(jsonb_agg(to_jsonb(q)), '[]'::jsonb) from (select e.id, e.kdy, e.typ, e.komu, e.predmet, e.telo, e.stav, coalesce(h.zobrazene, h.jmeno) holic,
        (select z.jmeno from aplikace.zakaznik z where z.holic_id = e.holic_id and z.zkusebni and lower(z.email) = e.komu order by z.id limit 1) zakaznik
      from aplikace.email_zakaznik e join analytika.holic h on h.id = e.holic_id where e.zkusebni order by e.id desc limit 60) q),
    'uvolnene', (select coalesce(jsonb_agg(to_jsonb(q)), '[]'::jsonb) from (select u.id, aplikace.termin_text(u.zacatek) termin, coalesce(h.zobrazene, h.jmeno) holic,
        (select count(*) from aplikace.strih_uvolneny_komu k where k.uvolneny_id = u.id) nabidnuto,
        case when u.novy_strih_id is not null then 'obsazeno' when u.zacatek - interval '1 hour' <= aplikace.ted(u.zkusebni) then 'skoncilo' else 'volny' end stav,
        (select x.zakaznik from aplikace.rezervace_strihu x where x.id = u.novy_strih_id) vzal
      from aplikace.strih_uvolneny u join analytika.holic h on h.id = u.holic_id where u.zkusebni order by u.id desc limit 30) q));
end $function$;
revoke all on function public.app_faze3(int, boolean) from public, anon;
grant execute on function public.app_faze3(int, boolean) to authenticated;
