-- Statistika zákazníka u střihu v Můj den se počítá jen z návštěv PŘED tímto střihem (dnešní střih po svém začátku se nepočítal jako „naposled“).
drop function aplikace.zakaznik_stat(bigint, boolean);
create or replace function aplikace.zakaznik_stat(p_zid bigint, p_zk boolean, p_pred timestamp default null)
returns jsonb language sql stable security definer set search_path to '' as $$
  with v as (select r.zacatek::date d, r.zacatek::date - lag(r.zacatek::date) over (order by r.zacatek) g
               from aplikace.rezervace_strihu r where r.zakaznik_id = p_zid and r.zruseno is null and r.zacatek < least(aplikace.ted(p_zk), coalesce(p_pred, 'infinity')))
  select jsonb_build_object('navstev', (select count(*) from v), 'prvni', (select min(d) from v), 'naposled', (select max(d) from v),
           'odstup', (select round((percentile_cont(.5) within group (order by g))::numeric, 0) from v where g > 0),
           'zruseno', (select count(*) from aplikace.rezervace_strihu r where r.zakaznik_id = p_zid and r.zruseno is not null))
$$;
revoke all on function aplikace.zakaznik_stat(bigint, boolean, timestamp) from public, anon, authenticated;
do $$ declare d text := pg_get_functiondef('public.app_moje_strihy(integer)'::regprocedure); a text := 'aplikace.zakaznik_stat(r.zakaznik_id, r.zkusebni)';
begin
  if position(a in d) = 0 then raise exception 'app_moje_strihy: hledaný text chybí'; end if;
  execute replace(d, a, 'aplikace.zakaznik_stat(r.zakaznik_id, r.zkusebni, r.zacatek)');
end $$;
