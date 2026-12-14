-- Kontrola existující rezervace zákazníka (Keksa 14. 12. 2026, výběr K1a, R1a, R2a, R3a, R4a, R5a).
-- Zákazník se pozná číslem karty; tentýž člověk na jiné kartě ve firmě podle e-mailu, a když e-mail chybí, podle telefonu.
create or replace function aplikace.zakaznik_terminy(p_zid bigint)
returns table (id bigint, holic_id int, zacatek timestamp)
language sql stable security definer set search_path to '' as $$
  select r.id, r.holic_id, r.zacatek
    from aplikace.zakaznik z
    join aplikace.zakaznik c on c.zkusebni = z.zkusebni
         and (c.id = z.id or (z.email is not null and lower(c.email) = lower(z.email))
              or (z.telefon is not null and c.telefon = z.telefon and (z.email is null or c.email is null)))
         and aplikace.firma_holice(c.holic_id) = aplikace.firma_holice(z.holic_id)
    join aplikace.rezervace_strihu r on r.zakaznik_id = c.id and r.zruseno is null
   where z.id = p_zid
$$;
revoke all on function aplikace.zakaznik_terminy(bigint) from public, anon, authenticated;

drop function public.app_strih_dalsi(bigint, integer, timestamp without time zone);
create function public.app_strih_dalsi(p_strih_id bigint, p_tydnu integer default null, p_z timestamp without time zone default null, p_pridat boolean default null)
returns jsonb language plpgsql security definer set search_path to '' as $function$
declare hid int; r aplikace.rezervace_strihu; c timestamp; t timestamp; nid bigint; eid bigint; uz jsonb;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  hid := analytika.muj_holic();
  if hid is null then raise exception 'Další termín domlouvá jen holič.' using errcode = '42501'; end if;
  select * into r from aplikace.rezervace_strihu where id = p_strih_id and holic_id = hid;
  if not found then raise exception 'Střih jsem nenašel.'; end if;
  t := aplikace.ted(r.zkusebni);
  if p_z is null then
    if p_tydnu is null or p_tydnu < 1 or p_tydnu > 6 then raise exception 'Zvol, za kolik týdnů.'; end if;
    c := r.zacatek + make_interval(weeks => p_tydnu);
    return jsonb_build_object('cil', aplikace.termin_text(c),
      'zverejneno', exists (select 1 from aplikace.tyden w where w.od = date_trunc('week', c)::date and w.firma_id = aplikace.firma_holice(hid) and w.stav in ('zverejneno', 'vyuctovano')),
      'terminy', (select coalesce(jsonb_agg(jsonb_build_object('z', to_char(q.x, 'YYYY-MM-DD"T"HH24:MI'), 't', aplikace.termin_text(q.x), 'presne', q.x = c) order by q.p), '[]'::jsonb)
                    from (select x, row_number() over (order by abs(extract(epoch from x - c))) p
                            from aplikace.strih_volne(hid, (c - interval '7 days')::date, 600, t) x where x <= c + interval '7 days') q where q.p <= 8));
  end if;
  if r.zakaznik_id is not null then
    -- dva termíny téhož zákazníka ve stejný den ve firmě nejdou nikdy
    if exists (select 1 from aplikace.zakaznik_terminy(r.zakaznik_id) q where q.zacatek::date = p_z::date) then
      raise exception 'Zákazník už na ten den termín má. Druhý termín na stejný den zapsat nejde.';
    end if;
    -- p_pridat = false: web se ptá; má-li zákazník budoucí termín, nic se nezapíše a vrátí se seznam. null (starší web) a true zapisují.
    if p_pridat is false then
      select jsonb_agg(jsonb_build_object('id', q.id, 't', aplikace.termin_text(q.zacatek), 'd', to_char(q.zacatek, 'YYYY-MM-DD'), 'muj', q.holic_id = hid,
               'holic', case when q.holic_id <> hid then (select coalesce(h.zobrazene, h.jmeno) from analytika.holic h where h.id = q.holic_id) end) order by q.zacatek)
        into uz from aplikace.zakaznik_terminy(r.zakaznik_id) q where q.zacatek > t;
      if uz is not null then return jsonb_build_object('uz_ma', uz); end if;
    end if;
  end if;
  if not exists (select 1 from aplikace.strih_volne(hid, p_z::date, 600, t) x where x = p_z) then raise exception 'Tenhle termín už není volný.'; end if;
  begin
    insert into aplikace.rezervace_strihu (holic_id, zacatek, konec, zakaznik, sluzba, zkusebni, zakaznik_id, puvod, po_strihu_id)
    values (hid, p_z, p_z + interval '1 hour', r.zakaznik, r.sluzba, r.zkusebni, r.zakaznik_id, 'dalsi', r.id) returning id into nid;
  exception when unique_violation then raise exception 'Tenhle termín už není volný.';
  end;
  eid := aplikace.strih_email('potvrzeni', nid);
  return jsonb_build_object('termin', aplikace.termin_text(p_z), 'email', eid is not null);
end $function$;
revoke all on function public.app_strih_dalsi(bigint, integer, timestamp without time zone, boolean) from public, anon;
grant execute on function public.app_strih_dalsi(bigint, integer, timestamp without time zone, boolean) to authenticated;

-- Neobjednaný s kontaktem a objednání zákazníkem z webu: stejný den odmítnout; limit vlastních budoucích objednávek 3 -> 2.
do $do$
declare d text; n text;
begin
  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'public' and p.proname = 'app_strih_z_ulice';
  n := replace(d, '  insert into aplikace.rezervace_strihu (holic_id, zacatek, konec, zakaznik, sluzba, zkusebni, zakaznik_id, puvod, druh)',
    '  if zid is not null and exists (select 1 from aplikace.zakaznik_terminy(zid) q where q.zacatek::date = p_z::date) then raise exception ''Zákazník už na dnešek termín má. Druhý termín na stejný den zapsat nejde.''; end if;' || chr(10) ||
    '  insert into aplikace.rezervace_strihu (holic_id, zacatek, konec, zakaznik, sluzba, zkusebni, zakaznik_id, puvod, druh)');
  if n = d then raise exception 'app_strih_z_ulice: místo pro úpravu nenalezeno'; end if;
  execute n;
  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'public' and p.proname = 'strih_objednej';
  n := replace(d, 'and r.puvod = ''zakaznik'') >= 3 then', 'and r.puvod = ''zakaznik'') >= 2 then');
  if n = d then raise exception 'strih_objednej: limit nenalezen'; end if;
  d := n;
  n := replace(d, '  if (select count(*) from aplikace.rezervace_strihu r where r.zakaznik_id = z.id',
    '  if exists (select 1 from aplikace.zakaznik_terminy(z.id) q where q.zacatek::date = p_z::date) then return jsonb_build_object(''ok'', false, ''duvod'', ''den''); end if;' || chr(10) ||
    '  if (select count(*) from aplikace.rezervace_strihu r where r.zakaznik_id = z.id');
  if n = d then raise exception 'strih_objednej: místo pro úpravu nenalezeno'; end if;
  execute n;
end $do$;
