-- Příprava na spuštění – úpravy podle výběru Keksy z 12. 12. 2026:
-- nové kroky (holič: Nájem, Volná křesla, profil pro zákazníky; majitel: uložené Nastavení, nastavená přednost; provozní: Uvolněná křesla;
-- majitel franšízy: potvrzení křesel a otevírací doby, údaje správce osobních údajů), termín u každého kroku, tabulku vidí i holiči (svou firmu).
alter table aplikace.spusteni_stav add column if not exists termin date;

create table if not exists aplikace.spusteni_potvrzeni (
  firma_id int not null references analytika.firma(id), krok text not null check (krok in ('kresla', 'spravce')),
  kdo text not null, kdy timestamptz not null default now(), data jsonb,
  primary key (firma_id, krok));
alter table aplikace.spusteni_potvrzeni enable row level security;
revoke all on aplikace.spusteni_potvrzeni from anon, authenticated;

-- termíny kroků: Kabinet (start 11. 1. 2027) a franšízy (start 1. 2. 2027) – návrh z plánu nasazení
create or replace function aplikace.spusteni_termin(p_krok text, p_firma int) returns date
language sql immutable set search_path to '' as $$
  select case when coalesce(p_firma, 1) = 1 then t.t1 else t.t2 end from (values
    ('prihlaseni', date '2027-01-08', date '2027-01-22'), ('prani', date '2026-12-22', date '2027-01-22'),
    ('tydny', date '2027-01-11', date '2027-02-01'), ('najemh', date '2027-01-11', date '2027-02-01'), ('volne', date '2027-01-11', date '2027-02-01'),
    ('zakaznici', date '2027-01-25', date '2027-01-25'), ('profil', date '2027-01-25', date '2027-01-25'),
    ('nastaveni', date '2027-01-08', date '2027-01-15'), ('nastaveni_ulozeno', date '2027-01-08', date '2027-01-15'),
    ('najem', date '2027-01-08', date '2027-01-15'), ('prednost', date '2027-01-08', date '2027-01-15'),
    ('prednost_nastavena', date '2027-01-08', date '2027-01-15'), ('ucet', date '2027-01-08', null),
    ('holici', date '2027-01-08', date '2027-01-15'), ('kresla', null, date '2027-01-15'), ('spravce', null, date '2027-01-15'),
    ('rozpis', date '2027-01-08', date '2027-01-25'), ('zadosti', date '2027-01-11', date '2027-02-01'),
    ('schvaleni', date '2027-01-08', date '2027-01-25'), ('zverejneni', date '2027-01-08', date '2027-01-25')) t(krok, t1, t2) where t.krok = p_krok;
$$;

create or replace function aplikace.spusteni_spocti()
returns table (email text, krok text, splneno boolean, kdy timestamptz, trvaly boolean)
language sql stable security definer set search_path to '' as $$
  with u as (select * from aplikace.spusteni_uzivatele()),
  -- krok z logu: uživatel si otevřel obrazovku (role 'holic' = kdo má záznam holiče)
  obr(krok, obr, role) as (values
    ('tydny','holic/tydny','holic'), ('najemh','holic/najemh','holic'), ('volne','holic/volne','holic'),
    ('nastaveni','majitel/nastaveni','majitel'), ('najem','majitel/najem','majitel'), ('prednost','majitel/prednost','majitel'),
    ('rozpis','majitel/rozpis','majitel'), ('rozpis','majitel/rozpis','odpovedny'), ('zadosti','majitel/zadosti','odpovedny')),
  k as (
    -- přihlášení: účet se přihlásil, nebo je v logu otevření aplikace – všichni
    select u.email, 'prihlaseni' krok, x.kdy is not null splneno, x.kdy, true trvaly, u.firma_id
      from u, lateral (select least(
        (select min(a.last_sign_in_at) from auth.users a where lower(a.email) = u.email),
        (select min(l.kdy) from aplikace.log l where l.kdo_email = u.email and l.akce in ('otevreni','obrazovka'))) kdy) x
    union all  -- otevřené obrazovky
    select u.email, o.krok, x.kdy is not null, x.kdy, true, u.firma_id
      from u join obr o on (o.role = 'holic' and u.holic_id is not null) or (o.role <> 'holic' and o.role = u.role),
      lateral (select min(l.kdy) kdy from aplikace.log l where l.akce = 'obrazovka' and l.obrazovka = o.obr and l.kdo_email = u.email) x
    union all  -- holič: vyplnil „Chci stříhat“
    select u.email, 'prani', x.kdy is not null, x.kdy, false, u.firma_id
      from u, lateral (select max(d.odeslano) kdy from public.dotaznik_hodiny d
        where d.holic_id = u.holic_id and coalesce(d.email, '') <> 'zkusebni-data') x where u.holic_id is not null
    union all  -- holič: uložil nastavení e-mailů zákazníkům
    select u.email, 'zakaznici', x.kdy is not null, x.kdy, false, u.firma_id
      from u, lateral (select max(s.kdy) kdy from aplikace.strih_volby s where s.holic_id = u.holic_id) x where u.holic_id is not null
    union all  -- holič: nastavil pánský / dámský střih a text „O mně“ (uložení profilu v logu, nebo vyplněné „O mně“)
    select u.email, 'profil', x.kdy is not null or x.omne, x.kdy, true, u.firma_id
      from u, lateral (select (select min(l.kdy) from aplikace.log l where l.volani = 'app_strih_profil' and l.kdo_email = u.email) kdy,
                              coalesce((select nullif(trim(h.o_mne), '') is not null from analytika.holic h where h.id = u.holic_id), false) omne) x
     where u.holic_id is not null
    union all  -- majitel: uložil Nastavení
    select u.email, 'nastaveni_ulozeno', x.kdy is not null, x.kdy, true, u.firma_id
      from u, lateral (select min(l.kdy) kdy from aplikace.log l where l.akce = 'nastaveni.zmenit' and l.kdo_email = u.email) x where u.role = 'majitel'
    union all  -- majitel: nastavil přednost aspoň jednomu holiči
    select u.email, 'prednost_nastavena', x.kdy is not null, x.kdy, true, u.firma_id
      from u, lateral (select min(l.kdy) kdy from aplikace.log l where l.akce = 'holic.zmenit' and l.po ? 'prednost' and l.kdo_email = u.email) x
     where u.role = 'majitel'
    union all  -- účet pro platby (společný, jen majitel Kabinetu)
    select u.email, 'ucet', x.kdy is not null, x.kdy, false, u.firma_id
      from u, lateral (select max(p.kdy) kdy from aplikace.platebni_udaje p where nullif(trim(p.iban), '') is not null) x
     where u.role = 'majitel' and u.firma_id = 1
    union all  -- majitel: holiči firmy jsou založení a mají e-mail
    select u.email, 'holici', x.n > 0 and x.bez = 0, null::timestamptz, false, u.firma_id
      from u, lateral (select count(*) filter (where h.aktivni) n, count(*) filter (where h.aktivni and h.email is null) bez
                         from analytika.holic h where h.firma_id = u.firma_id and not h.zkusebni) x
     where u.role = 'majitel'
    union all  -- majitel franšízy: potvrdil křesla a otevírací dobu, dodal údaje správce osobních údajů
    select u.email, p.krok, x.kdy is not null, x.kdy, false, u.firma_id
      from u cross join (values ('kresla'), ('spravce')) p(krok),
      lateral (select max(s.kdy) kdy from aplikace.spusteni_potvrzeni s where s.firma_id = u.firma_id and s.krok = p.krok) x
     where u.role = 'majitel' and u.firma_id > 1
    union all  -- schválení týdne ostrého provozu
    select u.email, 'schvaleni', x.kdy is not null, x.kdy, false, u.firma_id
      from u, lateral (select min(t.schvaleno) kdy from aplikace.tyden t
        where t.firma_id = u.firma_id and t.od >= case when u.firma_id = 1 then date '2027-01-11' else date '2027-02-01' end
          and t.stav <> 'navrh' and lower(t.schvalil) = u.email) x
     where u.role in ('majitel','odpovedny')
    union all  -- zveřejnění týdne ostrého provozu
    select u.email, 'zverejneni', x.kdy is not null, x.kdy, false, u.firma_id
      from u, lateral (select min(t.zverejneno) kdy from aplikace.tyden t
        where t.firma_id = u.firma_id and t.od >= case when u.firma_id = 1 then date '2027-01-11' else date '2027-02-01' end
          and t.stav in ('zverejneno','vyuctovano') and lower(t.zverejnil) = u.email) x
     where u.role = 'majitel')
  select k.email, k.krok, k.splneno, k.kdy, k.trvaly from k;
$$;

create or replace function aplikace.spusteni_prepocet() returns int
language plpgsql security definer set search_path to '' as $$
declare t0 timestamptz := clock_timestamp(); n int; ted timestamptz := now();
begin
  insert into aplikace.spusteni_stav as s (email, krok, splneno, kdy, zjisteno, termin)
  select p.email, p.krok, p.splneno, p.kdy, ted,
         aplikace.spusteni_termin(p.krok, (select u.firma_id from aplikace.spusteni_uzivatele() u where u.email = p.email))
    from aplikace.spusteni_spocti() p
  on conflict (email, krok) do update set
    splneno = excluded.splneno or (s.splneno and (select q.trvaly from aplikace.spusteni_spocti() q where q.email = s.email and q.krok = s.krok limit 1)),
    kdy = coalesce(excluded.kdy, case when s.splneno then s.kdy end), zjisteno = ted, termin = excluded.termin;
  get diagnostics n = row_count;
  update aplikace.spusteni_beh set naposled = ted, trvalo_ms = (extract(epoch from clock_timestamp() - t0) * 1000)::int where id = 1;
  return n;
end $$;
revoke all on function aplikace.spusteni_prepocet(), aplikace.spusteni_spocti() from public, anon, authenticated;

-- přehled: admin všechny firmy; majitel, provozní i holič svou firmu. Kroky o přednosti vidí jen admin a majitel. Bez e-mailů.
create or replace function public.app_spusteni() returns jsonb
language plpgsql stable security definer set search_path to '' as $$
declare r text := analytika.moje_role(); hid int := analytika.muj_holic(); f int; np timestamptz; ja text := lower(auth.jwt() ->> 'email');
begin
  if auth.uid() is null then raise exception 'Nejdřív se přihlas.' using errcode = '42501'; end if;
  if r in ('admin', 'majitel', 'odpovedny') then f := case when r = 'admin' then null else analytika.moje_firma() end;
  elsif hid is not null then r := 'holic'; f := aplikace.firma_holice(hid);
  else raise exception 'Tahle obrazovka je jen pro uživatele aplikace.' using errcode = '42501'; end if;
  select b.naposled into np from aplikace.spusteni_beh b where b.id = 1;
  return jsonb_build_object(
    'naposled', np, 'vse', r = 'admin', 'dnes', (now() at time zone 'Europe/Prague')::date,
    'potvrzeni', case when r = 'majitel' and f > 1 then jsonb_build_object(
        'provozovny', (select coalesce(jsonb_agg(jsonb_build_object('nazev', p.nazev, 'adresa', p.adresa, 'od', p.otevreno_od, 'do', p.otevreno_do,
            'kresel', (select count(*) from analytika.kreslo k where k.provozovna_id = p.id and k.aktivni)) order by p.id), '[]'::jsonb)
            from analytika.provozovna p where p.firma_id = f),
        'kresla', (select s.kdy from aplikace.spusteni_potvrzeni s where s.firma_id = f and s.krok = 'kresla'),
        'spravce', (select s.data from aplikace.spusteni_potvrzeni s where s.firma_id = f and s.krok = 'spravce')) end,
    'uzivatele', (select coalesce(jsonb_agg(jsonb_build_object(
        'jmeno', coalesce((select h.zobrazene from analytika.holic h where h.id = u.holic_id),
                          case when u.role = 'holic' then 'Uživatel bez záznamu holiče' else aplikace.uzivatel_jmeno(u.email) end),
        'role', case when u.role = 'majitel' and u.firma_id > 1 then 'majitel_f' else u.role end,
        'firma', (select fi.nazev from analytika.firma fi where fi.id = u.firma_id),
        'firma_id', u.firma_id, 'holic', u.holic_id is not null, 'zkusebni', u.zkusebni, 'ja', u.email = ja,
        'kroky', (select coalesce(jsonb_object_agg(s.krok, jsonb_build_object('s', s.splneno, 'kdy', s.kdy, 'do', s.termin)), '{}'::jsonb)
                    from aplikace.spusteni_stav s where s.email = u.email and s.zjisteno = np
                     and (r in ('admin', 'majitel') or s.krok not in ('prednost', 'prednost_nastavena'))))
        order by u.firma_id nulls first, array_position(array['admin','majitel','odpovedny','holic'], u.role), u.email), '[]'::jsonb)
      from aplikace.spusteni_uzivatele() u
     where r = 'admin' or (u.firma_id = f and u.role <> 'admin')));
end $$;
revoke all on function public.app_spusteni() from public, anon;
grant execute on function public.app_spusteni() to authenticated;

-- majitel franšízy potvrzuje křesla a otevírací dobu a zapisuje údaje správce osobních údajů své firmy
create or replace function public.app_spusteni_potvrd(p_krok text, p_data jsonb default null) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare f int := analytika.moje_firma(); ja text := lower(auth.jwt() ->> 'email'); d jsonb; puv aplikace.spusteni_potvrzeni;
begin
  perform analytika.over_pristup(array['majitel']);
  if coalesce(f, 1) = 1 then raise exception 'Tohle potvrzuje majitel franšízy.'; end if;
  if p_krok = 'kresla' then
    d := (select jsonb_agg(jsonb_build_object('provozovna', p.nazev, 'od', p.otevreno_od, 'do', p.otevreno_do,
            'kresel', (select count(*) from analytika.kreslo k where k.provozovna_id = p.id and k.aktivni)) order by p.id)
            from analytika.provozovna p where p.firma_id = f);
  elsif p_krok = 'spravce' then
    d := jsonb_build_object('nazev', left(trim(coalesce(p_data ->> 'nazev', '')), 200), 'ico', left(trim(coalesce(p_data ->> 'ico', '')), 20),
                            'kontakt', left(trim(coalesce(p_data ->> 'kontakt', '')), 200), 'doba', left(trim(coalesce(p_data ->> 'doba', '')), 200));
    if d ->> 'nazev' = '' or d ->> 'kontakt' = '' then raise exception 'Vyplň název správce a kontakt.'; end if;
  else raise exception 'Neznámý krok.'; end if;
  select s.* into puv from aplikace.spusteni_potvrzeni s where s.firma_id = f and s.krok = p_krok;
  if puv.firma_id is not null then
    insert into aplikace.zmena (kdo, oblast, klic, pred, po, firma_id) values (ja, 'spusteni_potvrzeni', p_krok, to_jsonb(puv), d, f);
  end if;
  insert into aplikace.spusteni_potvrzeni as s (firma_id, krok, kdo, data) values (f, p_krok, ja, d)
  on conflict (firma_id, krok) do update set kdo = excluded.kdo, kdy = now(), data = excluded.data;
  perform aplikace.spusteni_prepocet();
  return jsonb_build_object('krok', p_krok);
end $$;
revoke all on function public.app_spusteni_potvrd(text, jsonb) from public, anon;
grant execute on function public.app_spusteni_potvrd(text, jsonb) to authenticated;

select aplikace.spusteni_prepocet();
