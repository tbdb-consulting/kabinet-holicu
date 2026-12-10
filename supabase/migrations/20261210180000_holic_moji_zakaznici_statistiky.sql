-- Moji zákazníci (Keksa 10. 12. 2026): holič vidí seznam svých zákazníků se statistikami a u každého střihu v Můj den statistiku zákazníka.
-- Dva zdroje: (1) zákazníci z aplikace (aplikace.zakaznik + rezervace_strihu, se jménem), (2) historie Reservanta (jen anonymní kód, bez jmen a bez útraty).
-- Historie se k holiči páruje jménem (analytika.holic.jmeno = rezervace_hist.holic_zdroj). Propojit anonymní kód se zákazníkem v aplikaci nejde.

-- Statistika jednoho zákazníka u holiče z rezervací v aplikaci (jen uskutečněné, nezrušené, do teď).
create or replace function aplikace.zakaznik_stat(p_zid bigint, p_zk boolean)
returns jsonb language sql stable security definer set search_path to '' as $$
  with v as (select r.zacatek::date d, r.zacatek::date - lag(r.zacatek::date) over (order by r.zacatek) g
               from aplikace.rezervace_strihu r where r.zakaznik_id = p_zid and r.zruseno is null and r.zacatek < aplikace.ted(p_zk))
  select jsonb_build_object('navstev', (select count(*) from v), 'prvni', (select min(d) from v), 'naposled', (select max(d) from v),
           'odstup', (select round((percentile_cont(.5) within group (order by g))::numeric, 0) from v where g > 0),
           'zruseno', (select count(*) from aplikace.rezervace_strihu r where r.zakaznik_id = p_zid and r.zruseno is not null))
$$;
revoke all on function aplikace.zakaznik_stat(bigint, boolean) from public, anon, authenticated;

-- Můj den: ke každému střihu přidat statistiku zákazníka (klíč stat).
do $$ declare d text := pg_get_functiondef('public.app_moje_strihy(integer)'::regprocedure); a text := $a$'ma_email', z.email is not null,$a$;
begin
  if position(a in d) = 0 then raise exception 'app_moje_strihy: hledaný text chybí'; end if;
  execute replace(d, a, $b$'stat', case when r.zakaznik_id is not null then aplikace.zakaznik_stat(r.zakaznik_id, r.zkusebni) end, $b$ || a);
end $$;

create or replace function public.app_moji_zakaznici(p_holic_id integer default null, p_rok integer default null)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare hid int; vse boolean; jm text; r int; hd date;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  vse := coalesce(analytika.moje_role(), '') in ('admin', 'majitel');
  hid := case when vse then coalesce(p_holic_id, analytika.muj_holic()) else analytika.muj_holic() end;
  if vse and hid is not null and not aplikace.vidim_holice(hid) then raise exception 'Holič nenalezen.' using errcode = '42501'; end if;
  if hid is null then raise exception 'Seznam zákazníků je jen pro holiče.' using errcode = '42501'; end if;
  select lower(jmeno) into jm from analytika.holic where id = hid;
  select max(zacatek)::date into hd from analytika.rezervace_hist;
  r := coalesce(p_rok, (select max(rok) from analytika.zakaznik_rok where lower(hlavni_holic) = jm));
  return jsonb_build_object('rok', r, 'data_od', (select min(zacatek)::date from analytika.rezervace_hist), 'data_do', hd,
    'roky', (select coalesce(jsonb_agg(x order by x desc), '[]'::jsonb) from (select distinct rok x from analytika.zakaznik_rok where lower(hlavni_holic) = jm) q),
    'souhrn', (select to_jsonb(x) from analytika.prehled_navratnosti(r, true) x where lower(x.skupina) = jm),
    -- zákazníci z aplikace, se jménem
    'zakaznici', (select coalesce(jsonb_agg(aplikace.zakaznik_stat(z.id, z.zkusebni) || jsonb_build_object('jmeno', split_part(btrim(z.jmeno), ' ', 1), 'zkusebni', z.zkusebni,
                      'dalsi', (select min(s.zacatek)::date from aplikace.rezervace_strihu s where s.zakaznik_id = z.id and s.zruseno is null and s.zacatek >= aplikace.ted(z.zkusebni))) order by z.jmeno), '[]'::jsonb)
                    from aplikace.zakaznik z where z.holic_id = hid),
    -- zákazníci z historie, jen anonymní kód; patří k holiči, u kterého byli v tom roce nejčastěji
    'historie', (select coalesce(jsonb_agg(jsonb_build_object('kod', zr.zakaznik_kod, 'navstev', zr.navstev, 'prvni', zr.prvni, 'naposled', zr.posledni, 'odstup', zr.median_odstup_dni,
                      'u_tebe_pct', round(zr.podil_hlavniho * 100), 'novy', zr.novy, 'dalsi_rok', zr.prisel_dalsi_rok,
                      'skupina', case when zr.navstev = 1 then 'jednou' when zr.navstev >= 4 and zr.median_odstup_dni <= 56 then 'pravidelny' else 'obcas' end,
                      'po_terminu', case when zr.navstev >= 2 and zr.median_odstup_dni > 0 and r = extract(year from hd)::int then (hd - zr.posledni) > 1.5 * zr.median_odstup_dni end)
                    order by zr.navstev desc, zr.posledni desc), '[]'::jsonb)
                   from analytika.zakaznik_rok zr where zr.rok = r and lower(zr.hlavni_holic) = jm));
end $$;
revoke all on function public.app_moji_zakaznici(integer, integer) from public, anon;
grant execute on function public.app_moji_zakaznici(integer, integer) to authenticated;
