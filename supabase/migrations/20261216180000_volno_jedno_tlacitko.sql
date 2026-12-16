-- Volno jedním tlačítkem (schůzka s majitelem 15. 12. 2026, návrh odsouhlasen Keksou 16. 12. 2026).
-- 1) Dovolená bez lhůty předem: platí jen roční nárok v hodinách. 2) Když křeslo zrušené z dovolené někdo znovu obsadí, hodiny se do nároku vrátí.
-- 3) app_volno_nahled / app_volno: křeslo (z dovolené, nebo nabídka kolegům) a zákazníci v těch hodinách najednou, vše v jedné transakci.

insert into aplikace.zmena (kdo, oblast, klic, pred, po)
select 'migrace', 'dovolena_dni_predem', 'firma', jsonb_object_agg(id::text, dovolena_dni_predem), jsonb_build_object('vsem', 0) from analytika.firma;
update analytika.firma set dovolena_dni_predem = 0 where dovolena_dni_predem <> 0;
alter table analytika.firma alter column dovolena_dni_predem set default 0;

create or replace function aplikace.dovolena_cerpano(p_hid integer, p_rok integer)
returns integer language sql stable security definer set search_path to '' as $$
  select coalesce(sum((p.hod_do - p.hod_od) - coalesce((
           select sum(greatest(least(s.hod_do, p.hod_do) - greatest(s.hod_od, p.hod_od), 0)) from aplikace.smena s
            where s.tyden_od = p.tyden_od and s.kreslo_id = p.kreslo_id and s.den = p.den and s.hod_od < p.hod_do and s.hod_do > p.hod_od), 0)), 0)::int
    from aplikace.smena_pohyb p where p.druh = 'dovolena' and p.od_holic_id = p_hid and extract(year from p.tyden_od + p.den)::int = p_rok
$$;

create or replace function public.app_dovolena_zrus(p_smena_id bigint, p_od integer default null, p_do integer default null)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare ja int := analytika.muj_holic(); s aplikace.smena; a int; b int; r int; n int; c int; dni int; d date;
begin
  if auth.uid() is null or ja is null then raise exception 'Nejsi přihlášený jako holič.' using errcode = '42501'; end if;
  if not exists (select 1 from analytika.holic h where h.id = ja and h.aktivni and h.zkusebni) then raise exception 'Zrušení z dovolené se zatím jen zkouší.'; end if;
  select * into s from aplikace.smena where id = p_smena_id for update;
  if not found or s.holic_id <> ja then raise exception 'Tohle není tvoje rezervované křeslo.'; end if;
  if not exists (select 1 from aplikace.tyden t where t.od = s.tyden_od and t.firma_id = s.firma_id and t.stav = 'zverejneno') then raise exception 'Týden není zveřejněný.'; end if;
  a := coalesce(p_od, s.hod_od); b := coalesce(p_do, s.hod_do);
  if a < s.hod_od or b > s.hod_do or a >= b then raise exception 'Čas musí být uvnitř rezervovaného křesla.'; end if;
  select coalesce(f.dovolena_dni_predem, 0) into dni from analytika.firma f where f.id = s.firma_id;
  if aplikace.smena_zacatek(s.tyden_od, s.den, a) <= now() + make_interval(days => dni) then
    if dni > 0 then raise exception 'Z dovolené jde zrušit jen křeslo, které začíná nejdřív za % dní.', dni; else raise exception 'Z dovolené jde zrušit jen křeslo, které ještě nezačalo.'; end if;
  end if;
  d := s.tyden_od + s.den; r := extract(year from d)::int;
  n := aplikace.dovolena_narok_hodin(ja, r); c := aplikace.dovolena_cerpano(ja, r);
  if c + (b - a) > n then raise exception 'Na rok % ti zbývá % h dovolené, tohle je % h.', r, greatest(n - c, 0), b - a; end if;
  if exists (select 1 from aplikace.rezervace_strihu q where q.holic_id = ja and q.zruseno is null and q.zacatek < d + make_interval(hours => b) and q.konec > d + make_interval(hours => a)) then
    raise exception 'Na ty hodiny máš objednané zákazníky. Nejdřív jim termín zruš nebo přesuň.'; end if;
  delete from aplikace.smena where id = s.id;
  if s.hod_od < a then insert into aplikace.smena (tyden_od, kreslo_id, holic_id, den, hod_od, hod_do, druh, rucne) values (s.tyden_od, s.kreslo_id, s.holic_id, s.den, s.hod_od, a, s.druh, s.rucne); end if;
  if b < s.hod_do then insert into aplikace.smena (tyden_od, kreslo_id, holic_id, den, hod_od, hod_do, druh, rucne) values (s.tyden_od, s.kreslo_id, s.holic_id, s.den, b, s.hod_do, s.druh, s.rucne); end if;
  perform aplikace.smena_spoj(s.tyden_od, s.kreslo_id, s.den);
  insert into aplikace.smena_pohyb (druh, tyden_od, kreslo_id, den, hod_od, hod_do, od_holic_id, byl_fix, firma_id) values ('dovolena', s.tyden_od, s.kreslo_id, s.den, a, b, ja, s.druh = 'fix', s.firma_id);
  return jsonb_build_object('hodin', b - a, 'rok', r, 'zbyva', greatest(n - c - (b - a), 0));
end $$;

create or replace function public.app_volno_nahled(p_smena_id bigint)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare ja int := analytika.muj_holic(); s aplikace.smena; d date;
begin
  if auth.uid() is null or ja is null then raise exception 'Nejsi přihlášený jako holič.' using errcode = '42501'; end if;
  select * into s from aplikace.smena where id = p_smena_id;
  if not found or s.holic_id <> ja then raise exception 'Tohle není tvoje rezervované křeslo.'; end if;
  d := s.tyden_od + s.den;
  return jsonb_build_object('zakaznici', coalesce((
    select jsonb_agg(jsonb_build_object('id', q.id, 'h', extract(hour from q.zacatek)::int, 'jmeno', q.zakaznik, 'prijmeni', z.prijmeni, 'bez', q.bez_preference,
             'ma_email', z.email is not null, 'kolegu', case when q.bez_preference then (select count(*) from aplikace.strih_kolegove(q.id, ja)) else 0 end) order by q.zacatek)
      from aplikace.rezervace_strihu q left join aplikace.zakaznik z on z.id = q.zakaznik_id
     where q.holic_id = ja and q.zruseno is null and q.zacatek >= d + make_interval(hours => s.hod_od) and q.zacatek < d + make_interval(hours => s.hod_do)
       and q.zacatek > aplikace.ted(q.zkusebni)), '[]'::jsonb));
end $$;

create or replace function public.app_volno(p_smena_id bigint, p_od integer, p_do integer, p_zpusob text, p_zakaznici jsonb default '[]'::jsonb, p_komu integer[] default null)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare ja int := analytika.muj_holic(); s aplikace.smena; a int; b int; d date; q record; jak text; ter timestamp[]; v jsonb; nk int := 0; nt int := 0; nz int := 0; kres jsonb;
begin
  if auth.uid() is null or ja is null then raise exception 'Nejsi přihlášený jako holič.' using errcode = '42501'; end if;
  if p_zpusob not in ('dovolena', 'nabidka') then raise exception 'Neznámý způsob volna.'; end if;
  select * into s from aplikace.smena where id = p_smena_id for update;
  if not found or s.holic_id <> ja then raise exception 'Tohle není tvoje rezervované křeslo.'; end if;
  a := coalesce(p_od, s.hod_od); b := coalesce(p_do, s.hod_do);
  if a < s.hod_od or b > s.hod_do or a >= b then raise exception 'Čas musí být uvnitř rezervovaného křesla.'; end if;
  d := s.tyden_od + s.den;
  for q in select r.* from aplikace.rezervace_strihu r where r.holic_id = ja and r.zruseno is null
              and r.zacatek < d + make_interval(hours => b) and r.konec > d + make_interval(hours => a) order by r.zacatek loop
    if q.zacatek <= aplikace.ted(q.zkusebni) then raise exception 'V těch hodinách máš střih, který už začal. Vyber pozdější hodiny.'; end if;
    select x ->> 'jak' into jak from jsonb_array_elements(coalesce(p_zakaznici, '[]'::jsonb)) x where (x ->> 'id')::bigint = q.id limit 1;
    if jak is null then raise exception 'U zákazníka % (%) není vybráno, co s ním.', coalesce(q.zakaznik, '?'), aplikace.termin_text(q.zacatek); end if;
    if jak = 'kolega' then
      perform public.app_strih_predej(q.id, null); nk := nk + 1;
    elsif jak = 'terminy' then
      select array_agg(t order by t) into ter from (
        select x as t from generate_series(0, 20) g, lateral aplikace.strih_volne(ja, (d + g)::date, 600, aplikace.ted(q.zkusebni)) x
         where x > aplikace.ted(q.zkusebni) and not (x >= d + make_interval(hours => a) and x < d + make_interval(hours => b)) order by x limit 6) y;
      v := public.app_strih_zrus(q.id, ter, false); nt := nt + 1;
    elsif jak = 'zrusit' then
      v := public.app_strih_zrus(q.id, null, false); nz := nz + 1;
    else raise exception 'Neznámá volba u zákazníka.';
    end if;
  end loop;
  if p_zpusob = 'dovolena' then kres := public.app_dovolena_zrus(p_smena_id, a, b);
  else perform public.app_uvolni(p_smena_id, a, b, p_komu); kres := '{}'::jsonb; end if;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po, firma_id)
  values (lower(auth.jwt() ->> 'email'), 'volno', p_smena_id::text, jsonb_build_object('tyden', s.tyden_od, 'den', s.den, 'od', s.hod_od, 'do', s.hod_do, 'kreslo_id', s.kreslo_id),
          jsonb_build_object('od', a, 'do', b, 'zpusob', p_zpusob, 'zakaznici', coalesce(p_zakaznici, '[]'::jsonb)), s.firma_id);
  return jsonb_build_object('zpusob', p_zpusob, 'hodin', b - a, 'kolega', nk, 'terminy', nt, 'zruseno', nz, 'zbyva', kres -> 'zbyva');
end $$;

revoke all on function public.app_volno_nahled(bigint) from public, anon;
revoke all on function public.app_volno(bigint, integer, integer, text, jsonb, integer[]) from public, anon;
grant execute on function public.app_volno_nahled(bigint) to authenticated;
grant execute on function public.app_volno(bigint, integer, integer, text, jsonb, integer[]) to authenticated;
