-- Log: lidské názvy akcí (Keksa 7. 12. 2026).
-- Spoušť nově zapisuje, kterým voláním z webu změna vznikla (volani = název funkce z cesty požadavku /rpc/…)
-- a číslo transakce. Web podle toho řádky jedné události seskupí a pojmenuje; funkce se kvůli tomu nemění.
alter table aplikace.log add column if not exists volani text, add column if not exists transakce bigint;
comment on column aplikace.log.volani is 'Funkce, kterou web zavolal (z request.path); prázdné u zásahu přímo v databázi a u automatu.';
comment on column aplikace.log.transakce is 'Číslo transakce – řádky jedné události mají stejné.';

create or replace function aplikace.log_spoust() returns trigger language plpgsql security definer set search_path to '' as $function$
declare st jsonb; nv jsonb; pred jsonb; po jsonb; r jsonb; e text; zdr text; vol text;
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
    vol := substring(coalesce(current_setting('request.path', true), '') from '/rpc/([a-z0-9_]+)$');
    insert into aplikace.log (volani, transakce, uroven, zdroj, firma_id, kdo_email, kdo_holic_id, kdo_role, akce, objekt, objekt_id, holic_id, tyden_od, pred, po)
    values (vol, txid_current(), 1, zdr, nullif(r ->> 'firma_id', '')::int, e,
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

create or replace function public.app_log_cti(p_uroven int default null, p_holic_id int default null, p_akce text default null,
  p_od date default null, p_do date default null, p_pred_id bigint default null, p_limit int default 100) returns jsonb
 language plpgsql stable security definer set search_path to '' as $function$
begin
  if auth.uid() is null or coalesce(analytika.moje_role(), '') <> 'admin' then raise exception 'Log smí číst jen admin.' using errcode = '42501'; end if;
  return jsonb_build_object(
    'radky', (select coalesce(jsonb_agg(to_jsonb(q) order by q.id desc), '[]') from (
        select l.id, l.kdy, l.uroven, l.zdroj, coalesce(kh.zobrazene, l.kdo_email) as kdo, l.kdo_role, l.akce, l.objekt, l.objekt_id,
               h.zobrazene as holic, l.tyden_od, l.pred, l.po, l.vysledek, l.zprava, l.obrazovka, l.zarizeni, l.volani, l.transakce
          from aplikace.log l left join analytika.holic kh on kh.id = l.kdo_holic_id left join analytika.holic h on h.id = l.holic_id
         where (p_uroven is null or l.uroven = p_uroven)
           and (p_holic_id is null or l.holic_id = p_holic_id or l.kdo_holic_id = p_holic_id)
           and (nullif(btrim(p_akce), '') is null or l.akce ilike '%' || btrim(p_akce) || '%' or l.objekt ilike '%' || btrim(p_akce) || '%' or l.volani ilike '%' || btrim(p_akce) || '%')
           and (p_od is null or l.kdy >= p_od) and (p_do is null or l.kdy < p_do + 1)
           and (p_pred_id is null or l.id < p_pred_id)
         order by l.id desc limit least(greatest(coalesce(p_limit, 100), 1), 500)) q),
    'pocty', (select coalesce(jsonb_object_agg(x.uroven, x.n), '{}') from (select uroven, count(*) n from aplikace.log group by 1) x),
    'velikost', pg_total_relation_size('aplikace.log'::regclass),
    'prohlizeni', (select v.prohlizeni from aplikace.log_volby v),
    'holici', (select jsonb_agg(jsonb_build_object('id', x.id, 'jmeno', x.zobrazene) order by x.zobrazene) from analytika.holic x where x.aktivni));
end $function$;
