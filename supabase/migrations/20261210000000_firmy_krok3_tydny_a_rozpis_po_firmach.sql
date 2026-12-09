-- Oddělení dat podle firem, krok 3 (Keksa 9. 12. 2026): týdny a rozpis zvlášť pro každou firmu.
-- Týden a jeho stav (návrh, schváleno, zveřejněno, vyúčtováno) patří firmě. Směna a pohyb směny patří firmě křesla.
-- Týdny se samy zakládají jen firmám, které mají aktivní křeslo (dnes jen Kabinet holičů), takže se chování nemění.

insert into aplikace.zmena (kdo, oblast, klic, pred, po)
select 'migrace', 'firmy', 'krok3_tydny', (select jsonb_agg(jsonb_build_object('od', t.od, 'stav', t.stav)) from aplikace.tyden t), to_jsonb('týden, směna a pohyb směny dostaly firmu'::text);

alter table aplikace.tyden add column if not exists firma_id int not null default 1 references analytika.firma(id);
alter table aplikace.smena add column if not exists firma_id int not null default 1;
alter table aplikace.smena_pohyb add column if not exists firma_id int not null default 1 references analytika.firma(id);
alter table aplikace.smena drop constraint smena_tyden_od_fkey;
alter table aplikace.tyden drop constraint tyden_pkey;
alter table aplikace.tyden add primary key (firma_id, od);
alter table aplikace.smena add constraint smena_tyden_fkey foreign key (firma_id, tyden_od) references aplikace.tyden(firma_id, od) on delete cascade;
create index if not exists smena_firma_tyden on aplikace.smena (firma_id, tyden_od);

-- firma směny a pohybu = firma křesla; doplňuje se sama, funkce ji zadávat nemusí
create or replace function aplikace.firma_kresla(p_kreslo_id int) returns int language sql stable security definer set search_path to '' as $$
  select coalesce((select pv.firma_id from analytika.kreslo k join analytika.provozovna pv on pv.id = k.provozovna_id where k.id = p_kreslo_id), 1) $$;
revoke all on function aplikace.firma_kresla(int) from public, anon, authenticated;
create or replace function aplikace.smena_firma() returns trigger language plpgsql security definer set search_path to '' as $$
begin new.firma_id := aplikace.firma_kresla(new.kreslo_id); return new; end $$;
drop trigger if exists a_firma on aplikace.smena;
create trigger a_firma before insert or update of kreslo_id on aplikace.smena for each row execute function aplikace.smena_firma();
drop trigger if exists a_firma on aplikace.smena_pohyb;
create trigger a_firma before insert or update of kreslo_id on aplikace.smena_pohyb for each row execute function aplikace.smena_firma();

create or replace function aplikace.smeny_tydne(p_od date, p_firma int) returns jsonb language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg(
           jsonb_build_object('prov', case k.provozovna_id when 1 then 'OP' else 'ZV' end, 'kod', k.kod, 'd', s.den, 'a', s.hod_od, 'b', s.hod_do,
                              'j', h.zobrazene, 'hid', s.holic_id)
           || case when s.druh = 'fix' then jsonb_build_object('vyhr', true) else '{}'::jsonb end
           || case when s.rucne then jsonb_build_object('rucne', true) else '{}'::jsonb end
           order by k.provozovna_id, k.poradi, s.den, s.hod_od), '[]'::jsonb)
    from aplikace.smena s
    join analytika.kreslo k on k.id = s.kreslo_id
    join analytika.holic h on h.id = s.holic_id
   where s.tyden_od = p_od and s.firma_id = p_firma $$;
revoke all on function aplikace.smeny_tydne(date, int) from public, anon, authenticated;
create or replace function aplikace.smeny_tydne(p_od date) returns jsonb language sql stable security definer set search_path to '' as $$
  select aplikace.smeny_tydne(p_od, aplikace.firma_ted()) $$;

create or replace function aplikace.doplnit_tydny() returns integer language plpgsql security definer set search_path to '' as $$
declare z date := aplikace.prvni_tyden(); n int := (aplikace.plan_param((now() at time zone 'Europe/Prague')::date)).tydnu; pridano int;
begin
  with nove as (
    insert into aplikace.tyden (firma_id, od, kdo)
    select f.id, z + 7 * i, 'plán' from generate_series(0, n - 1) i
      cross join (select distinct pv.firma_id as id from analytika.kreslo k join analytika.provozovna pv on pv.id = k.provozovna_id where k.aktivni) f
    on conflict (firma_id, od) do nothing returning od)
  select count(*) into pridano from nove;
  if pridano > 0 then
    insert into aplikace.zmena (kdo, oblast, klic, po) values ('plán', 'tyden', z::text, to_jsonb(pridano));
  end if;
  return pridano;
end $$;

create or replace function aplikace.tyden_navrh_pohyby() returns trigger language plpgsql security definer set search_path to '' as $$
declare v jsonb;
begin
  if new.stav = 'navrh' and old.stav is distinct from 'navrh' then
    select jsonb_agg(to_jsonb(p)) into v from aplikace.smena_pohyb p where p.tyden_od = new.od and p.firma_id = new.firma_id;
    if v is not null then
      insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'smena_pohyb', new.od::text, v, null);
      delete from aplikace.smena_pohyb where tyden_od = new.od and firma_id = new.firma_id;
    end if;
  end if;
  return new;
end $$;

do $$ declare x record; d text; n text; i int; cnt int;
  holic_firma constant text := '(select hf.firma_id from analytika.holic hf where hf.id = hid)';
begin
  for x in select * from (values
    ('public.app_stav_tydne(date,text,jsonb)', array[
       'declare stary text; stare jsonb; n int;', 'declare stary text; stare jsonb; n int; f int := aplikace.firma_ted();',
       'from aplikace.tyden t where t.od = p_od;', 'from aplikace.tyden t where t.od = p_od and t.firma_id = f;',
       'delete from aplikace.smena where tyden_od = p_od;', 'delete from aplikace.smena where tyden_od = p_od and firma_id = f;',
       'on k.kod = s->>''kod'' and k.aktivni', 'on k.kod = s->>''kod'' and k.aktivni and aplikace.firma_kresla(k.id) = f',
       E'\n  where od = p_od;', E'\n  where od = p_od and firma_id = f;']),
    ('public.app_uloz_upravy_tydne(date,jsonb)', array[
       'declare stare jsonb; st text;', 'declare stare jsonb; st text; f int := aplikace.firma_ted();',
       'from aplikace.tyden t where t.od = p_od;', 'from aplikace.tyden t where t.od = p_od and t.firma_id = f;',
       'zmeneno = now() where od = p_od;', 'zmeneno = now() where od = p_od and firma_id = f;']),
    ('public.app_tydny()', array['from aplikace.tyden t where t.od >= z)', 'from aplikace.tyden t where t.firma_id = aplikace.firma_ted() and t.od >= z)']),
    ('public.app_prevezmi(bigint,integer,integer)', array['where t.od = s.tyden_od and t.stav', 'where t.od = s.tyden_od and t.firma_id = s.firma_id and t.stav']),
    ('public.app_uvolni(bigint,integer,integer,integer[])', array['where t.od = s.tyden_od and t.stav', 'where t.od = s.tyden_od and t.firma_id = s.firma_id and t.stav']),
    ('public.app_vezmi_volnou(date,integer,integer,integer,integer)', array['where t.od = p_tyden and t.stav', 'where t.od = p_tyden and t.firma_id = aplikace.firma_kresla(p_kreslo_id) and t.stav']),
    ('public.app_moje_tydny(integer)', array['from aplikace.tyden t where hid is not null and', 'from aplikace.tyden t where hid is not null and t.firma_id = ' || holic_firma || ' and']),
    ('public.app_volne_smeny(integer)', array['from aplikace.tyden t where hid is not null and', 'from aplikace.tyden t where hid is not null and t.firma_id = ' || holic_firma || ' and']),
    ('public.kalendar_ics(text)', array['on t.od = s.tyden_od and t.stav', 'on t.od = s.tyden_od and t.firma_id = s.firma_id and t.stav']),
    ('aplikace.strih_volne(integer,date,integer,timestamp without time zone)', array['on w.od = s.tyden_od and w.stav', 'on w.od = s.tyden_od and w.firma_id = s.firma_id and w.stav']),
    ('aplikace.predpis_vypocet(date)', array['on t.od = p.tyden_od and t.stav', 'on t.od = p.tyden_od and t.firma_id = p.firma_id and t.stav']),
    ('public.app_strih_dalsi(bigint,integer,timestamp without time zone)', array['where w.od = date_trunc(''week'', c)::date and w.stav', 'where w.od = date_trunc(''week'', c)::date and w.firma_id = ' || holic_firma || ' and w.stav']),
    ('public.prehled_kontrola_fixu()', array[
       'from aplikace.tyden t where t.stav <> ''navrh'' and', 'from aplikace.tyden t where t.firma_id = aplikace.firma_ted() and t.stav <> ''navrh'' and',
       'from aplikace.smena s where s.tyden_od = t.od)', 'from aplikace.smena s where s.tyden_od = t.od and s.firma_id = t.firma_id)'])
  ) v(fce, zmeny) loop
    d := pg_get_functiondef(x.fce::regprocedure); n := d;
    for i in 1 .. array_length(x.zmeny, 1) / 2 loop
      cnt := (length(n) - length(replace(n, x.zmeny[2 * i - 1], ''))) / length(x.zmeny[2 * i - 1]);
      if cnt < 1 then raise exception '%: místo „%“ jsem nenašel', x.fce, x.zmeny[2 * i - 1]; end if;
      n := replace(n, x.zmeny[2 * i - 1], x.zmeny[2 * i]);
    end loop;
    execute n;
  end loop;
end $$;
