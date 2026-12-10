-- Návratnost (Keksa 10. 12. 2026): udržení nových zákazníků po měsících první návštěvy a odcházející pravidelní zákazníci.

-- Noví podle měsíce první návštěvy a kolik se jich vrátilo do 2, 3 a 6 měsíců. Procento je null, dokud od konce měsíce neuplynula celá lhůta.
-- První půlrok historie se vynechává: kdo tehdy přišel „poprvé“, mohl být zákazníkem už dřív.
create or replace function analytika.prehled_udrzeni_novych(p_rok int)
returns table (mesic date, novych bigint, do_2_mesicu_pct numeric, do_3_mesicu_pct numeric, do_6_mesicu_pct numeric)
language sql stable security definer set search_path to '' as $$
  with h as (select max(zacatek)::date d_do, (min(zacatek) + interval '6 months')::date d_od from analytika.rezervace_hist),
  p as (select zakaznik_kod, min(den) filter (where poradi = 1) prvni, min(den) filter (where poradi = 2) druha from analytika.v_zakaznik_navsteva where poradi <= 2 group by 1),
  q as (select date_trunc('month', p.prvni)::date m, p.druha - p.prvni d from p, h where extract(year from p.prvni) = p_rok and p.prvni >= h.d_od)
  select q.m, count(*),
         case when (q.m + interval '1 month' + interval '60 days')::date <= (select d_do from h) then round(100.0 * count(*) filter (where q.d <= 60) / count(*), 0) end,
         case when (q.m + interval '1 month' + interval '90 days')::date <= (select d_do from h) then round(100.0 * count(*) filter (where q.d <= 90) / count(*), 0) end,
         case when (q.m + interval '1 month' + interval '180 days')::date <= (select d_do from h) then round(100.0 * count(*) filter (where q.d <= 180) / count(*), 0) end
    from q group by q.m order by q.m
$$;
revoke all on function analytika.prehled_udrzeni_novych(int) from public, anon, authenticated;

-- Pravidelný zákazník k poslední návštěvě: za posledních 12 měsíců před ní aspoň 4 návštěvy s obvyklým odstupem do 8 týdnů.
-- Odešel = od poslední návštěvy uplynul víc než dvojnásobek jeho obvyklého odstupu (nejméně 8 týdnů); měsíc odchodu = kdy ta lhůta vypršela.
create or replace view analytika.v_zakaznik_pravidelny with (security_invoker = true) as
with l as (select zakaznik_kod, max(den) posledni from analytika.v_zakaznik_navsteva group by 1),
s as (select l.zakaznik_kod, l.posledni, count(*) n, percentile_cont(0.5) within group (order by v.dni_od_predchozi) filter (where v.dni_od_predchozi > 0 and v.den - v.dni_od_predchozi > l.posledni - 365) med,
             (array_agg(v.holic order by v.zacatek desc))[1] posledni_holic
        from l join analytika.v_zakaznik_navsteva v on v.zakaznik_kod = l.zakaznik_kod and v.den > l.posledni - 365 group by 1, 2)
select s.zakaznik_kod, s.posledni, s.n as navstev_12m, round(s.med::numeric, 0) as odstup_dni, s.posledni_holic,
       (s.posledni + greatest(56, (2 * s.med)::int)) as lhuta,
       (s.posledni + greatest(56, (2 * s.med)::int)) <= (select max(zacatek)::date from analytika.rezervace_hist) as odesel
  from s where s.n >= 4 and s.med <= 56;

create or replace function public.app_navratnost(p_rok int default null) returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare r int;
begin
  if auth.uid() is null or not (coalesce(analytika.moje_role(), '') = 'admin' or (analytika.moje_role() = 'majitel' and analytika.moje_firma() = 1)) then
    raise exception 'Přehled návratnosti je jen pro majitele Kabinetu holičů.' using errcode = '42501'; end if;
  r := coalesce(p_rok, (select max(rok) - 1 from analytika.zakaznik_rok));
  return jsonb_build_object('rok', r,
    'roky', (select coalesce(jsonb_agg(x order by x desc), '[]'::jsonb) from (select distinct rok x from analytika.zakaznik_rok) q),
    'data_od', (select min(zacatek)::date from analytika.rezervace_hist), 'data_do', (select max(zacatek)::date from analytika.rezervace_hist),
    'souhrn', (select to_jsonb(x) from analytika.prehled_navratnosti(r) x),
    'holici', (select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) from analytika.prehled_navratnosti(r, true) x where x.zakazniku >= 20),
    'novi', (select coalesce(jsonb_agg(to_jsonb(x) order by x.mesic), '[]'::jsonb) from analytika.prehled_udrzeni_novych(r) x),
    'pravidelnych_ted', (select count(*) from analytika.v_zakaznik_pravidelny p where not p.odesel),
    'odesli_mesice', (select coalesce(jsonb_agg(jsonb_build_object('mesic', m, 'pocet', c) order by m), '[]'::jsonb) from (select date_trunc('month', p.lhuta)::date m, count(*) c from analytika.v_zakaznik_pravidelny p where p.odesel and extract(year from p.lhuta) = r group by 1) q),
    'odesli_holici', (select coalesce(jsonb_agg(jsonb_build_object('holic', h, 'odeslo', c, 'zustava', z) order by c desc), '[]'::jsonb) from (select p.posledni_holic h, count(*) filter (where p.odesel and extract(year from p.lhuta) = r) c, count(*) filter (where not p.odesel) z from analytika.v_zakaznik_pravidelny p group by 1) q where c >= 5));
end $$;
