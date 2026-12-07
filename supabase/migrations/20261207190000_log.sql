-- Log všeho, co se v aplikaci provedlo (Keksa 7. 12. 2026).
-- úroveň 1 = změna dat (zapisují spouště na tabulkách, zachytí i zásah přímo v databázi)
-- úroveň 2 = akce bez změny dat (otevření aplikace, odhlášení, chyba, odmítnutý pokus) – posílá web
-- úroveň 3 = prohlížení obrazovek – posílá web, jde vypnout v aplikace.log_volby
-- Do logu se jen přidává; mazat smí jen aplikace.log_uklid() (úroveň 2 po 24 měsících, úroveň 3 po 6 měsících).

create table if not exists aplikace.log (
  id           bigint generated always as identity primary key,
  kdy          timestamptz not null default now(),
  firma_id     int,
  uroven       smallint not null check (uroven between 1 and 3),
  zdroj        text not null,               -- web | automat | sql
  kdo_email    text,
  kdo_holic_id int,
  kdo_role     text,
  akce         text not null,               -- např. smena.pridat, tyden.zmenit, otevreni, obrazovka, chyba
  objekt       text,                        -- tabulka
  objekt_id    text,                        -- klíč řádku
  holic_id     int,                         -- holič, kterého se akce týká
  tyden_od     date,
  pred         jsonb,
  po           jsonb,
  vysledek     text not null default 'ok' check (vysledek in ('ok', 'odmitnuto', 'chyba')),
  zprava       text,
  obrazovka    text,
  zarizeni     text,
  jazyk        text,
  relace       uuid
);
comment on table aplikace.log is 'Log všeho, co se v aplikaci provedlo. Jen přidávat; čte public.app_log_cti() (jen admin).';
create index if not exists log_kdy on aplikace.log (kdy desc);
create index if not exists log_holic_kdy on aplikace.log (holic_id, kdy desc);
create index if not exists log_akce_kdy on aplikace.log (akce, kdy desc);
create index if not exists log_objekt on aplikace.log (objekt, objekt_id);
alter table aplikace.log enable row level security;

create table if not exists aplikace.log_volby (
  jedina     boolean primary key default true check (jedina),
  prohlizeni boolean not null default true,      -- zapisovat úroveň 3
  zmeneno    timestamptz not null default now(),
  kdo        text
);
alter table aplikace.log_volby enable row level security;
insert into aplikace.log_volby (jedina) values (true) on conflict do nothing;

-- log nejde měnit ani mazat, kromě pravidelného úklidu
create or replace function aplikace.log_jen_pridavat() returns trigger language plpgsql set search_path to '' as $function$
begin
  if coalesce(current_setting('kh.log_uklid', true), '') = '1' and tg_op = 'DELETE' then return old; end if;
  raise exception 'Log se nedá měnit ani mazat.';
end $function$;
drop trigger if exists log_jen_pridavat on aplikace.log;
create trigger log_jen_pridavat before update or delete on aplikace.log for each row execute function aplikace.log_jen_pridavat();
drop trigger if exists log_bez_vyprazdneni on aplikace.log;
create trigger log_bez_vyprazdneni before truncate on aplikace.log for each statement execute function aplikace.log_jen_pridavat();

create or replace function aplikace.log_uklid() returns int language plpgsql security definer set search_path to '' as $function$
declare n int;
begin
  perform set_config('kh.log_uklid', '1', true);
  delete from aplikace.log where (uroven = 2 and kdy < now() - interval '24 months') or (uroven = 3 and kdy < now() - interval '6 months');
  get diagnostics n = row_count;
  perform set_config('kh.log_uklid', '', true);
  return n;
end $function$;
revoke all on function aplikace.log_uklid() from public, anon, authenticated;

-- spoušť pro úroveň 1: u změny řádku ukládá jen sloupce, které se změnily; chyba logu nikdy nezastaví akci
create or replace function aplikace.log_spoust() returns trigger language plpgsql security definer set search_path to '' as $function$
declare st jsonb; nv jsonb; pred jsonb; po jsonb; r jsonb; e text; zdr text;
begin
  begin
    if tg_op <> 'INSERT' then st := to_jsonb(old); end if;
    if tg_op <> 'DELETE' then nv := to_jsonb(new); end if;
    if tg_op = 'UPDATE' then
      select jsonb_object_agg(x.key, x.value) into po from jsonb_each(nv) x where x.value is distinct from st -> x.key;
      if po is null then return null; end if;
      select jsonb_object_agg(k, st -> k) into pred from jsonb_object_keys(po) k;
    else pred := st; po := nv; end if;
    r := coalesce(nv, st);
    e := lower(nullif(auth.jwt() ->> 'email', ''));
    zdr := case when nullif(current_setting('request.jwt.claims', true), '') is not null then 'web'
                when current_setting('application_name', true) ilike 'pg_cron%' then 'automat' else 'sql' end;
    insert into aplikace.log (uroven, zdroj, firma_id, kdo_email, kdo_holic_id, kdo_role, akce, objekt, objekt_id, holic_id, tyden_od, pred, po)
    values (1, zdr, nullif(r ->> 'firma_id', '')::int, e,
      case when e is not null then analytika.muj_holic() end, case when e is not null then analytika.moje_role() end,
      coalesce(nullif(current_setting('kh.akce', true), ''), tg_table_name || '.' || case tg_op when 'INSERT' then 'pridat' when 'UPDATE' then 'zmenit' else 'smazat' end),
      tg_table_schema || '.' || tg_table_name,
      coalesce(r ->> 'id', r ->> 'od', r ->> 'kreslo_id', r ->> 'plati_od', r ->> 'role', r ->> 'email'),
      case when tg_table_name = 'holic' then (r ->> 'id')::int else nullif(r ->> 'holic_id', '')::int end,
      coalesce(nullif(r ->> 'tyden_od', '')::date, case when tg_table_name = 'tyden' then (r ->> 'od')::date end),
      pred, po);
  exception when others then
    raise warning 'aplikace.log_spoust: %', sqlerrm;
  end;
  return null;
end $function$;

do $$
declare t text;
begin
  foreach t in array array['aplikace.smena', 'aplikace.uvolneni', 'aplikace.tyden', 'aplikace.nastaveni', 'aplikace.predpis', 'aplikace.platba',
    'aplikace.platebni_udaje', 'aplikace.role_jmeno', 'aplikace.pripominka', 'aplikace.log_volby',
    'analytika.holic', 'analytika.opravneni', 'analytika.kreslo', 'analytika.kreslo_rezim', 'analytika.najem_rozhodnuti', 'analytika.fixni_blok',
    'public.dotaznik_hodiny'] loop
    execute format('drop trigger if exists zz_log on %s', t);
    execute format('create trigger zz_log after insert or update or delete on %s for each row execute function aplikace.log_spoust()', t);
  end loop;
end $$;
-- Záměrně bez spouště: aplikace.banka_prijem (skript ji přepisuje každých 5 minut), aplikace.smena_pohyb a aplikace.zmena (samy jsou evidence),
-- aplikace.rozpis (starý model), tabulky s historií z Reservanta.

-- úrovně 2 a 3 z webu, po dávkách (nejvýš 50 záznamů na volání)
create or replace function public.app_log(p_zaznamy jsonb) returns int language plpgsql security definer set search_path to '' as $function$
declare e text; hid int; r text; proh boolean; n int;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  if jsonb_typeof(p_zaznamy) <> 'array' then return 0; end if;
  e := lower(auth.jwt() ->> 'email'); hid := analytika.muj_holic(); r := analytika.moje_role();
  select v.prohlizeni into proh from aplikace.log_volby v;
  insert into aplikace.log (kdy, uroven, zdroj, kdo_email, kdo_holic_id, kdo_role, akce, holic_id, vysledek, zprava, obrazovka, zarizeni, jazyk, relace)
  select now() - make_interval(secs => least(greatest(coalesce((z ->> 'pred_s')::numeric, 0), 0), 3600)::double precision),
         case when z ->> 'akce' = 'obrazovka' then 3 else 2 end, 'web', e, hid, r,
         left(coalesce(nullif(z ->> 'akce', ''), 'akce'), 60), hid,
         case when z ->> 'vysledek' in ('odmitnuto', 'chyba') then z ->> 'vysledek' else 'ok' end,
         left(z ->> 'zprava', 500), left(z ->> 'obrazovka', 80),
         case when z ->> 'zarizeni' in ('mobil', 'pc') then z ->> 'zarizeni' end, left(z ->> 'jazyk', 5),
         case when z ->> 'relace' ~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' then (z ->> 'relace')::uuid end
    from (select x.z from jsonb_array_elements(p_zaznamy) with ordinality x(z, i) where jsonb_typeof(x.z) = 'object' order by x.i limit 50) q
   where coalesce(proh, true) or z ->> 'akce' is distinct from 'obrazovka';
  get diagnostics n = row_count;
  return n;
end $function$;
revoke all on function public.app_log(jsonb) from public, anon;
grant execute on function public.app_log(jsonb) to authenticated;

-- čtení logu: jen admin
create or replace function public.app_log_cti(p_uroven int default null, p_holic_id int default null, p_akce text default null,
  p_od date default null, p_do date default null, p_pred_id bigint default null, p_limit int default 100) returns jsonb
 language plpgsql stable security definer set search_path to '' as $function$
begin
  if auth.uid() is null or coalesce(analytika.moje_role(), '') <> 'admin' then raise exception 'Log smí číst jen admin.' using errcode = '42501'; end if;
  return jsonb_build_object(
    'radky', (select coalesce(jsonb_agg(to_jsonb(q) order by q.id desc), '[]') from (
        select l.id, l.kdy, l.uroven, l.zdroj, coalesce(kh.zobrazene, l.kdo_email) as kdo, l.kdo_role, l.akce, l.objekt, l.objekt_id,
               h.zobrazene as holic, l.tyden_od, l.pred, l.po, l.vysledek, l.zprava, l.obrazovka, l.zarizeni
          from aplikace.log l left join analytika.holic kh on kh.id = l.kdo_holic_id left join analytika.holic h on h.id = l.holic_id
         where (p_uroven is null or l.uroven = p_uroven)
           and (p_holic_id is null or l.holic_id = p_holic_id or l.kdo_holic_id = p_holic_id)
           and (nullif(btrim(p_akce), '') is null or l.akce ilike '%' || btrim(p_akce) || '%' or l.objekt ilike '%' || btrim(p_akce) || '%')
           and (p_od is null or l.kdy >= p_od) and (p_do is null or l.kdy < p_do + 1)
           and (p_pred_id is null or l.id < p_pred_id)
         order by l.id desc limit least(greatest(coalesce(p_limit, 100), 1), 500)) q),
    'pocty', (select coalesce(jsonb_object_agg(x.uroven, x.n), '{}') from (select uroven, count(*) n from aplikace.log group by 1) x),
    'velikost', pg_total_relation_size('aplikace.log'::regclass),
    'prohlizeni', (select v.prohlizeni from aplikace.log_volby v),
    'holici', (select jsonb_agg(jsonb_build_object('id', x.id, 'jmeno', x.zobrazene) order by x.zobrazene) from analytika.holic x where x.aktivni));
end $function$;
revoke all on function public.app_log_cti(int, int, text, date, date, bigint, int) from public, anon;
grant execute on function public.app_log_cti(int, int, text, date, date, bigint, int) to authenticated;

create or replace function public.app_log_volby(p_prohlizeni boolean) returns boolean language plpgsql security definer set search_path to '' as $function$
begin
  if auth.uid() is null or coalesce(analytika.moje_role(), '') <> 'admin' then raise exception 'Nastavení logu smí měnit jen admin.' using errcode = '42501'; end if;
  update aplikace.log_volby set prohlizeni = coalesce(p_prohlizeni, true), zmeneno = now(), kdo = aplikace.kdo();
  return coalesce(p_prohlizeni, true);
end $function$;
revoke all on function public.app_log_volby(boolean) from public, anon;
grant execute on function public.app_log_volby(boolean) to authenticated;

-- přihlášený se dozví, jestli má web posílat prohlížení obrazovek
create or replace function public.app_ja()
 returns jsonb
 language plpgsql
 stable security definer
 set search_path to ''
as $function$
declare hid int; r text;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  r := analytika.moje_role(); hid := analytika.muj_holic();
  return jsonb_build_object('role', r, 'holic_id', hid,
    'jmeno', (select h.zobrazene from analytika.holic h where h.id = hid),
    'jazyk', (select h.jazyk from analytika.holic h where h.id = hid),
    'role_jmena', coalesce((select jsonb_object_agg(j.role, jsonb_build_object('kdo', j.jmeno, 'komu', coalesce(j.jmeno_komu, j.jmeno)))
                              from aplikace.role_jmeno j where nullif(btrim(j.jmeno), '') is not null), '{}'::jsonb),
    'log_prohlizeni', coalesce((select v.prohlizeni from aplikace.log_volby v), true));
end $function$;

-- úklid starých záznamů jednou měsíčně
select cron.unschedule(jobid) from cron.job where jobname = 'kabinet-log-uklid';
select cron.schedule('kabinet-log-uklid', '17 3 1 * *', 'select aplikace.log_uklid()');
