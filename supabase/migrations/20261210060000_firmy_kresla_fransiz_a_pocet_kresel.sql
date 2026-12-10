-- Křesla franšíz a úprava počtu křesel z aplikace (Keksa 10. 12. 2026): Masna 3 křesla, Kabinet Naproti 3 křesla,
-- počet má jít jednoduše změnit. Křeslo se nikdy nemaže, jen vypíná (aktivni = false); přidání nejdřív zapne vypnuté.

insert into analytika.kreslo (provozovna_id, kod, poradi, poznamka)
select p.id, p.zkratka || n, n, 'založeno 10. 12. 2026, počet podle Keksy'
from analytika.provozovna p cross join generate_series(1, 3) n
where p.nazev in ('Masna', 'Kabinet Naproti') and not exists (select 1 from analytika.kreslo k where k.provozovna_id = p.id);
insert into aplikace.zmena (kdo, oblast, klic, pred, po)
select 'migrace', 'kresla', 'zalozeni ' || p.zkratka, '[]'::jsonb, (select jsonb_agg(k.kod order by k.poradi) from analytika.kreslo k where k.provozovna_id = p.id)
from analytika.provozovna p where p.nazev in ('Masna', 'Kabinet Naproti');

create or replace function public.app_kreslo_pridej(p_provozovna text) returns text language plpgsql security definer set search_path to '' as $$
declare pv analytika.provozovna; k analytika.kreslo; pref text; n int; v_kod text;
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  select * into pv from analytika.provozovna p where p.zkratka = p_provozovna and p.firma_id = aplikace.firma_ted();
  if pv.id is null then raise exception 'Provozovnu jsem nenašel.'; end if;
  if (select count(*) from analytika.kreslo q where q.provozovna_id = pv.id and q.aktivni) >= 20 then raise exception 'Provozovna může mít nejvýš 20 křesel.'; end if;
  select * into k from analytika.kreslo q where q.provozovna_id = pv.id and not q.aktivni order by q.poradi limit 1;
  if k.id is not null then
    update analytika.kreslo set aktivni = true, plati_do = null where id = k.id; v_kod := k.kod;
  else
    select coalesce((select substring(q.kod from '^[A-Z]+') from analytika.kreslo q where q.provozovna_id = pv.id order by q.poradi limit 1), pv.zkratka),
           coalesce((select max(q.poradi) from analytika.kreslo q where q.provozovna_id = pv.id), 0) + 1 into pref, n;
    v_kod := pref || n;
    while exists (select 1 from analytika.kreslo q where q.kod = v_kod) loop n := n + 1; v_kod := pref || n; end loop;
    insert into analytika.kreslo (provozovna_id, kod, poradi, poznamka) values (pv.id, v_kod, n, 'přidáno z aplikace');
  end if;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'kresla', 'pridani ' || v_kod, null, to_jsonb(v_kod));
  return v_kod;
end $$;

create or replace function public.app_kreslo_odeber(p_kod text) returns void language plpgsql security definer set search_path to '' as $$
declare k analytika.kreslo;
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  select * into k from analytika.kreslo q where q.kod = p_kod and q.aktivni and aplikace.firma_kresla(q.id) = aplikace.firma_ted();
  if k.id is null then raise exception 'Křeslo jsem nenašel.'; end if;
  if exists (select 1 from aplikace.smena s where s.kreslo_id = k.id and aplikace.smena_zacatek(s.tyden_od, s.den, s.hod_od) > now()) then
    raise exception 'Na křesle jsou ještě budoucí směny. Nejdřív je přesuň nebo uvolni.'; end if;
  if exists (select 1 from analytika.fixni_blok f where f.kreslo_id = k.id) and exists (select 1 from analytika.fixni_blok f where f.kreslo_id = k.id and coalesce(f.plati_do, 'infinity') >= current_date) then
    raise exception 'Křeslo má platný fixní blok v rozhodnutí o nájmu. Nejdřív ho ukonči.'; end if;
  update analytika.kreslo set aktivni = false, plati_do = current_date where id = k.id;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'kresla', 'odebrani ' || k.kod, to_jsonb(k), null);
end $$;
revoke all on function public.app_kreslo_pridej(text), public.app_kreslo_odeber(text) from public, anon;
grant execute on function public.app_kreslo_pridej(text), public.app_kreslo_odeber(text) to authenticated;

do $$ declare d text; n text;
begin
  d := pg_get_functiondef('public.app_ja()'::regprocedure);
  n := replace(d, 'jsonb_build_object(''id'', p.id, ''zkratka'', p.zkratka,', 'jsonb_build_object(''id'', p.id, ''firma_id'', p.firma_id, ''zkratka'', p.zkratka,');
  if n = d then raise exception 'app_ja: místo jsem nenašel'; end if;
  execute n;
end $$;

-- Oprava: fixní blok nemá vlastní platnost (ta je na rozhodnutí o nájmu); křeslo s jakýmkoli fixním blokem se neodebírá.
create or replace function public.app_kreslo_odeber(p_kod text) returns void language plpgsql security definer set search_path to '' as $$
declare k analytika.kreslo;
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  select * into k from analytika.kreslo q where q.kod = p_kod and q.aktivni and aplikace.firma_kresla(q.id) = aplikace.firma_ted();
  if k.id is null then raise exception 'Křeslo jsem nenašel.'; end if;
  if exists (select 1 from aplikace.smena s where s.kreslo_id = k.id and aplikace.smena_zacatek(s.tyden_od, s.den, s.hod_od) > now()) then
    raise exception 'Na křesle jsou ještě budoucí směny. Nejdřív je přesuň nebo uvolni.'; end if;
  if exists (select 1 from analytika.fixni_blok f where f.kreslo_id = k.id) then
    raise exception 'Křeslo má fixní blok v rozhodnutí o nájmu. Nejdřív ho z rozhodnutí odeber.'; end if;
  update analytika.kreslo set aktivni = false, plati_do = current_date where id = k.id;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'kresla', 'odebrani ' || k.kod, to_jsonb(k), null);
end $$;
