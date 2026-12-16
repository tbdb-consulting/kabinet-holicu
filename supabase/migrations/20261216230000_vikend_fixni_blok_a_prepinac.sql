-- Víkend: fixní blok i v sobotu a v neděli (jen na křesle provozovny s víkendem) a přepínač víkendu u provozovny (admin).
alter table analytika.fixni_blok drop constraint fixni_blok_den_check;
alter table analytika.fixni_blok add constraint fixni_blok_den_check check (den >= 0 and den <= 6);

create or replace function public.app_provozovna_vikend(p_id integer, p_vikend boolean)
returns void language plpgsql security definer set search_path to '' as $function$
declare p analytika.provozovna;
begin
  perform analytika.over_pristup(array['admin']);
  select * into p from analytika.provozovna x where x.id = p_id;
  if p.id is null then raise exception 'Provozovnu jsem nenašel.'; end if;
  if p_vikend is null or p_vikend = p.vikend then return; end if;
  if not p_vikend then
    if exists (select 1 from aplikace.smena s join analytika.kreslo k on k.id = s.kreslo_id where k.provozovna_id = p.id and s.den > 4
                and aplikace.smena_zacatek(s.tyden_od, s.den, s.hod_od) > now()) then
      raise exception 'O víkendu tu jsou do budoucna rezervovaná křesla. Nejdřív je přesuň nebo uvolni.'; end if;
    if exists (select 1 from analytika.fixni_blok b join analytika.kreslo k on k.id = b.kreslo_id join analytika.najem_rozhodnuti r on r.id = b.rozhodnuti_id
                where k.provozovna_id = p.id and b.den > 4
                  and r.id = (select r2.id from analytika.najem_rozhodnuti r2 where r2.holic_id = r.holic_id order by r2.rozhodnuto desc, r2.id desc limit 1)) then
      raise exception 'Některý holič tu má fixní blok o víkendu. Nejdřív ho zruš.'; end if;
  end if;
  update analytika.provozovna set vikend = p_vikend where id = p.id;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po, firma_id)
  values (aplikace.kdo(), 'provozovna_vikend', p.id::text, jsonb_build_object('vikend', p.vikend), jsonb_build_object('vikend', p_vikend), p.firma_id);
end $function$;
revoke all on function public.app_provozovna_vikend(integer, boolean) from public, anon;
grant execute on function public.app_provozovna_vikend(integer, boolean) to authenticated;

do $$
declare d text; n text;
begin
  d := pg_get_functiondef('public.app_fransizy()'::regprocedure);
  n := replace(d, $q$'od', p.otevreno_od, 'do', p.otevreno_do,$q$, $q$'od', p.otevreno_od, 'do', p.otevreno_do, 'vikend', p.vikend,$q$);
  if n = d then raise exception 'app_fransizy: nenalezeno'; end if;
  execute n;

  d := pg_get_functiondef('public.app_holic_najem(integer)'::regprocedure);
  n := replace(d, $q$    'mesice', jsonb_build_array($q$,
    $q$    'kresla_vikend', coalesce((select jsonb_agg(k.kod order by k.provozovna_id, k.poradi) from analytika.kreslo k join analytika.provozovna pr on pr.id = k.provozovna_id
                                  where k.aktivni and pr.vikend and aplikace.firma_kresla(k.id) = h.firma_id), '[]'::jsonb),
    'mesice', jsonb_build_array($q$);
  if n = d then raise exception 'app_holic_najem: nenalezeno'; end if;
  execute n;

  d := pg_get_functiondef('public.app_holic_najem_uloz(integer, numeric, date, jsonb)'::regprocedure);
  n := replace(d, $q$if (x ->> 'den')::int not between 0 and 4 or (x ->> 'od')::int < 7 or (x ->> 'do')::int > 22 or (x ->> 'od')::int >= (x ->> 'do')::int then raise exception 'Fixní blok: den Po–Pá, čas 7–22, konec po začátku.'; end if;$q$,
    $q$if (x ->> 'den')::int not between 0 and 6 or (x ->> 'od')::int < 7 or (x ->> 'do')::int > 22 or (x ->> 'od')::int >= (x ->> 'do')::int then raise exception 'Fixní blok: čas 7–22, konec po začátku.'; end if;
    if (x ->> 'den')::int > 4 and not exists (select 1 from analytika.kreslo k join analytika.provozovna pr on pr.id = k.provozovna_id where k.kod = x ->> 'kod' and k.aktivni and pr.vikend and aplikace.firma_kresla(k.id) = h.firma_id) then
      raise exception 'Křeslo % se o víkendu neplánuje.', coalesce(x ->> 'kod', '?'); end if;$q$);
  if n = d then raise exception 'app_holic_najem_uloz: nenalezeno'; end if;
  execute n;
end $$;
