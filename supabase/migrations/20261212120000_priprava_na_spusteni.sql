-- Příprava na spuštění (Keksa 12. 12. 2026): přehled, kdo z uživatelů aplikace udělal kroky potřebné ke spuštění.
-- Uživatel = každý, jehož e-mail je v aplikaci (analytika.opravneni nebo aktivní analytika.holic s e-mailem).
-- Stav přepočítává každých 15 minut aplikace.spusteni_prepocet() z logu (aplikace.log) a z dat.
create table if not exists aplikace.spusteni_stav (
  email text not null, krok text not null, splneno boolean not null default false,
  kdy timestamptz, zjisteno timestamptz not null default now(),
  primary key (email, krok));
create table if not exists aplikace.spusteni_beh (id int primary key check (id = 1), naposled timestamptz, trvalo_ms int);
insert into aplikace.spusteni_beh (id) values (1) on conflict do nothing;
alter table aplikace.spusteni_stav enable row level security;
alter table aplikace.spusteni_beh enable row level security;
revoke all on aplikace.spusteni_stav, aplikace.spusteni_beh from anon, authenticated;

-- kdo je uživatel
create or replace function aplikace.spusteni_uzivatele()
returns table (email text, role text, firma_id int, holic_id int, zkusebni boolean)
language sql stable security definer set search_path to '' as $$
  with o as (
    select lower(o.email) e, o.role, o.firma_id, o.holic_id,
           row_number() over (partition by lower(o.email) order by array_position(array['admin','majitel','odpovedny','holic'], o.role)) rn
      from analytika.opravneni o where o.email is not null),
  h as (select lower(h.email) e, h.id, h.firma_id, h.zkusebni from analytika.holic h where h.aktivni and h.email is not null)
  select coalesce(o.e, h.e),
         case when o.role in ('admin','majitel','odpovedny') then o.role else 'holic' end,
         coalesce(o.firma_id, h.firma_id),
         coalesce(h.id, (select x.id from analytika.holic x where x.id = o.holic_id and x.aktivni)),
         coalesce(h.zkusebni, (select x.zkusebni from analytika.holic x where x.id = o.holic_id), false)
    from (select * from o where rn = 1) o full join h on h.e = o.e;
$$;

-- výpočet kroků: trvaly = krok zjištěný z logu, jednou splněný zůstává splněný (log se časem čistí)
create or replace function aplikace.spusteni_spocti()
returns table (email text, krok text, splneno boolean, kdy timestamptz, trvaly boolean)
language sql stable security definer set search_path to '' as $$
  with u as (select * from aplikace.spusteni_uzivatele())
  -- přihlášení: účet se přihlásil, nebo je v logu otevření aplikace – všichni
  select u.email, 'prihlaseni', x.kdy is not null, x.kdy, true
    from u, lateral (select least(
      (select min(a.last_sign_in_at) from auth.users a where lower(a.email) = u.email),
      (select min(l.kdy) from aplikace.log l where l.kdo_email = u.email and l.akce in ('otevreni','obrazovka'))) kdy) x
  union all  -- holič: vyplnil „Chci stříhat“
  select u.email, 'prani', x.kdy is not null, x.kdy, false
    from u, lateral (select max(d.odeslano) kdy from public.dotaznik_hodiny d
      where d.holic_id = u.holic_id and coalesce(d.email, '') <> 'zkusebni-data') x where u.holic_id is not null
  union all  -- holič: prohlédl si Moje týdny
  select u.email, 'tydny', x.kdy is not null, x.kdy, true
    from u, lateral (select min(l.kdy) kdy from aplikace.log l
      where l.akce = 'obrazovka' and l.obrazovka = 'holic/tydny' and l.kdo_email = u.email) x where u.holic_id is not null
  union all  -- holič: uložil nastavení pro zákazníky
  select u.email, 'zakaznici', x.kdy is not null, x.kdy, false
    from u, lateral (select max(s.kdy) kdy from aplikace.strih_volby s where s.holic_id = u.holic_id) x where u.holic_id is not null
  union all  -- majitel a provozní: prošel obrazovku
  select u.email, k.krok, x.kdy is not null, x.kdy, true
    from u join (values ('nastaveni','majitel/nastaveni','majitel'), ('najem','majitel/najem','majitel'), ('prednost','majitel/prednost','majitel'),
                        ('rozpis','majitel/rozpis','majitel'), ('rozpis','majitel/rozpis','odpovedny')) k(krok, obr, role) on k.role = u.role,
    lateral (select min(l.kdy) kdy from aplikace.log l where l.akce = 'obrazovka' and l.obrazovka = k.obr and l.kdo_email = u.email) x
  union all  -- účet pro platby (společný, jen majitel Kabinetu)
  select u.email, 'ucet', x.kdy is not null, x.kdy, false
    from u, lateral (select max(p.kdy) kdy from aplikace.platebni_udaje p where nullif(trim(p.iban), '') is not null) x
   where u.role = 'majitel' and u.firma_id = 1
  union all  -- majitel: holiči firmy jsou založení a mají e-mail
  select u.email, 'holici', x.n > 0 and x.bez = 0, null::timestamptz, false
    from u, lateral (select count(*) filter (where h.aktivni) n, count(*) filter (where h.aktivni and h.email is null) bez
                       from analytika.holic h where h.firma_id = u.firma_id and not h.zkusebni) x
   where u.role = 'majitel'
  union all  -- schválení týdne ostrého provozu (Kabinet od 11. 1. 2027, franšízy od 1. 2. 2027)
  select u.email, 'schvaleni', x.kdy is not null, x.kdy, false
    from u, lateral (select min(t.schvaleno) kdy from aplikace.tyden t
      where t.firma_id = u.firma_id and t.od >= case when u.firma_id = 1 then date '2027-01-11' else date '2027-02-01' end
        and t.stav <> 'navrh' and lower(t.schvalil) = u.email) x
   where u.role in ('majitel','odpovedny')
  union all  -- zveřejnění týdne ostrého provozu
  select u.email, 'zverejneni', x.kdy is not null, x.kdy, false
    from u, lateral (select min(t.zverejneno) kdy from aplikace.tyden t
      where t.firma_id = u.firma_id and t.od >= case when u.firma_id = 1 then date '2027-01-11' else date '2027-02-01' end
        and t.stav in ('zverejneno','vyuctovano') and lower(t.zverejnil) = u.email) x
   where u.role = 'majitel';
$$;

create or replace function aplikace.spusteni_prepocet() returns int
language plpgsql security definer set search_path to '' as $$
declare t0 timestamptz := clock_timestamp(); n int; ted timestamptz := now();
begin
  insert into aplikace.spusteni_stav as s (email, krok, splneno, kdy, zjisteno)
  select p.email, p.krok, p.splneno, p.kdy, ted from aplikace.spusteni_spocti() p
  on conflict (email, krok) do update set
    splneno = excluded.splneno or (s.splneno and (select q.trvaly from aplikace.spusteni_spocti() q where q.email = s.email and q.krok = s.krok limit 1)),
    kdy = coalesce(excluded.kdy, case when s.splneno then s.kdy end), zjisteno = ted;
  get diagnostics n = row_count;
  update aplikace.spusteni_beh set naposled = ted, trvalo_ms = (extract(epoch from clock_timestamp() - t0) * 1000)::int where id = 1;
  return n;
end $$;
revoke all on function aplikace.spusteni_prepocet(), aplikace.spusteni_uzivatele(), aplikace.spusteni_spocti() from public, anon, authenticated;

-- přehled pro obrazovku: admin vše, majitel a provozní svou firmu; bez e-mailů; jen kroky z posledního přepočtu
create or replace function public.app_spusteni() returns jsonb
language plpgsql stable security definer set search_path to '' as $$
declare r text := analytika.moje_role(); f int; np timestamptz;
begin
  perform analytika.over_pristup(array['admin','majitel','odpovedny']);
  f := case when r = 'admin' then null else analytika.moje_firma() end;
  select b.naposled into np from aplikace.spusteni_beh b where b.id = 1;
  return jsonb_build_object(
    'naposled', np, 'vse', r = 'admin',
    'uzivatele', (select coalesce(jsonb_agg(jsonb_build_object(
        'jmeno', coalesce((select h.zobrazene from analytika.holic h where h.id = u.holic_id), aplikace.uzivatel_jmeno(u.email)),
        'role', case when u.role = 'majitel' and u.firma_id > 1 then 'majitel_f' else u.role end,
        'firma', (select fi.nazev from analytika.firma fi where fi.id = u.firma_id),
        'firma_id', u.firma_id, 'holic', u.holic_id is not null, 'zkusebni', u.zkusebni,
        'kroky', (select coalesce(jsonb_object_agg(s.krok, jsonb_build_object('s', s.splneno, 'kdy', s.kdy)), '{}'::jsonb)
                    from aplikace.spusteni_stav s where s.email = u.email and s.zjisteno = np))
        order by u.firma_id nulls first, array_position(array['admin','majitel','odpovedny','holic'], u.role), u.email), '[]'::jsonb)
      from aplikace.spusteni_uzivatele() u
     where r = 'admin' or (u.firma_id = f and u.role <> 'admin')));
end $$;
revoke all on function public.app_spusteni() from public, anon;
grant execute on function public.app_spusteni() to authenticated;

select aplikace.spusteni_prepocet();
select cron.schedule('kabinet-priprava-na-spusteni', '*/15 * * * *', 'select aplikace.spusteni_prepocet()');

-- uživatel s rolí holiče bez záznamu holiče se nejmenuje „Správce aplikace“ (v databázi jako migrace priprava_na_spusteni_jmeno)
do $$
declare d text; n text;
begin
  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'public' and p.proname = 'app_spusteni';
  n := replace(d, $a$aplikace.uzivatel_jmeno(u.email)),$a$, $a$case when u.role = 'holic' then 'Uživatel bez záznamu holiče' else aplikace.uzivatel_jmeno(u.email) end),$a$);
  if n = d then raise exception 'app_spusteni: text nenalezen'; end if;
  execute n;
end $$;
