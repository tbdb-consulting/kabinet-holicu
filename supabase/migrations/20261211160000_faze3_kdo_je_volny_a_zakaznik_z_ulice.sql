-- Kdo je teď volný + zápis zákazníka z ulice (rozhodnuto: zákazníka z ulice zapisuje holič, vše po hodině).
-- app_kdo_je_volny(): holiči téže firmy s fází 3, kteří mají dnes od právě běžící hodiny volnou hodinu na rezervovaném křesle.
-- app_strih_z_ulice(...): holič zapíše zákazníka sobě na dnešní volnou hodinu (i právě běžící). E-mail zákazníkovi neodchází;
-- zákazník do seznamu vznikne jen s e-mailem nebo telefonem (souhlas se nezapisuje – nerozhodnuto, stejně jako u doplnění kontaktu holičem).
create or replace function public.app_kdo_je_volny()
 returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
declare hid int := analytika.muj_holic(); zk boolean; fid int; t timestamp; h0 int;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  if hid is null and coalesce(analytika.moje_role(), '') not in ('admin', 'majitel', 'odpovedny') then raise exception 'Nemáš přístup.' using errcode = '42501'; end if;
  zk := coalesce((select h.zkusebni from analytika.holic h where h.id = hid), false);
  fid := coalesce(aplikace.firma_holice(hid), aplikace.firma_ted());
  t := aplikace.ted(zk); h0 := extract(hour from t)::int;
  return jsonb_build_object('ted', to_char(t, 'YYYY-MM-DD"T"HH24:MI'), 'ja', hid, 'zkusebni', zk,
    'holici', (select coalesce(jsonb_agg(jsonb_build_object('id', h.id, 'jmeno', coalesce(h.zobrazene, h.jmeno), 'hodiny', q.hodiny,
        'prov', (select p.nazev from analytika.provozovna p where p.id = aplikace.strih_kde(h.id, t::date + make_interval(hours => q.hodiny[1])))) order by q.hodiny[1], coalesce(h.zobrazene, h.jmeno)), '[]'::jsonb)
      from analytika.holic h cross join lateral (
        select array_agg(g order by g) hodiny from generate_series(h0, 21) g
         where aplikace.strih_kde(h.id, t::date + make_interval(hours => g)) is not null
           and not exists (select 1 from aplikace.rezervace_strihu r where r.holic_id = h.id and r.zruseno is null
                 and r.zacatek < t::date + make_interval(hours => g + 1) and r.konec > t::date + make_interval(hours => g))) q
     where h.aktivni and h.zkusebni = zk and aplikace.firma_holice(h.id) = fid
       and aplikace.faze3_stav(h.id) in ('ostre', case when zk then 'zkusebne' end) and q.hodiny is not null));
end $function$;
revoke all on function public.app_kdo_je_volny() from public, anon;
grant execute on function public.app_kdo_je_volny() to authenticated;

create or replace function public.app_strih_z_ulice(p_z timestamp, p_jmeno text, p_prijmeni text default null, p_sluzba text default 'Střih', p_druh text default 'pansky', p_telefon text default null, p_email text default null)
 returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare hid int := analytika.muj_holic(); zk boolean; t timestamp; zid bigint; nid bigint;
  jm text := left(btrim(coalesce(p_jmeno, '')), 40); pj text := nullif(left(btrim(coalesce(p_prijmeni, '')), 60), '');
  e text := nullif(lower(btrim(coalesce(p_email, ''))), ''); tel text := nullif(regexp_replace(coalesce(p_telefon, ''), '[^0-9+]', '', 'g'), '');
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  if hid is null then raise exception 'Zákazníka z ulice zapisuje holič sám sobě.' using errcode = '42501'; end if;
  select h.zkusebni into zk from analytika.holic h where h.id = hid;
  if aplikace.faze3_stav(hid) not in ('ostre', case when zk then 'zkusebne' else 'ostre' end) then raise exception 'Zákazníci v aplikaci zatím nejsou zapnutí.'; end if;
  t := aplikace.ted(zk);
  if p_z is null or p_z <> date_trunc('hour', p_z) or p_z::date <> t::date or p_z < date_trunc('hour', t) then raise exception 'Zapsat jde jen dnešní hodinu, která ještě neskončila.'; end if;
  if aplikace.strih_kde(hid, p_z) is null then raise exception 'V tuhle hodinu nemáš rezervované křeslo.'; end if;
  if exists (select 1 from aplikace.rezervace_strihu r where r.holic_id = hid and r.zruseno is null and r.zacatek < p_z + interval '1 hour' and r.konec > p_z) then raise exception 'V tuhle hodinu už zákazníka máš.'; end if;
  if jm = '' then jm := 'Zákazník'; end if;
  if p_sluzba not in ('Střih', 'Střih a vousy', 'Vousy') then raise exception 'Neznámá služba.'; end if;
  if p_druh not in ('pansky', 'damsky') then raise exception 'Neznámý druh střihu.'; end if;
  if e is not null and (e !~ '^[^@[:space:]]+@[^@[:space:]]+[.][^@[:space:]]+$' or length(e) > 120) then raise exception 'E-mail nevypadá správně.'; end if;
  if tel is not null and tel !~ '^[+]?[0-9]{9,15}$' then raise exception 'Telefon nevypadá správně.'; end if;
  if pj is not null and length(pj) < 2 then raise exception 'Příjmení nevypadá správně.'; end if;
  if e is not null or tel is not null then
    select c.id into zid from aplikace.zakaznik c where c.holic_id = hid and c.zkusebni = zk
       and ((e is not null and lower(c.email) = e) or (e is null and c.telefon = tel)) order by c.id limit 1;
    if zid is null then insert into aplikace.zakaznik (holic_id, jmeno, prijmeni, email, telefon, zkusebni) values (hid, jm, pj, e, tel, zk) returning id into zid;
    else update aplikace.zakaznik set prijmeni = coalesce(prijmeni, pj), telefon = coalesce(telefon, tel) where id = zid; end if;
  end if;
  insert into aplikace.rezervace_strihu (holic_id, zacatek, konec, zakaznik, sluzba, zkusebni, zakaznik_id, puvod, druh)
    values (hid, p_z, p_z + interval '1 hour', jm, p_sluzba, zk, zid, 'ulice', p_druh) returning id into nid;
  return jsonb_build_object('id', nid, 'z', to_char(p_z, 'YYYY-MM-DD"T"HH24:MI'), 'v_seznamu', zid is not null);
end $function$;
revoke all on function public.app_strih_z_ulice(timestamp, text, text, text, text, text, text) from public, anon;
grant execute on function public.app_strih_z_ulice(timestamp, text, text, text, text, text, text) to authenticated;
