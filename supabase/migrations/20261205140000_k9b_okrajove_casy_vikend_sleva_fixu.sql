-- K9b (Keksa 5. 12. 2026, odpovědi z formuláře 261205_k8_k9_rozhodnuti):
-- (3) volný čas křesla i v okrajových časech a o víkendu: Po–Ne, Old Place 7–22, Zverimex 7–20;
-- (8) sleva za převzatou hodinu i u fixního bloku – poměrnou částí paušálu (paušál / (hodiny fixu týdně × 4,33)).

do $$
declare d text; n text;
begin
  d := pg_get_functiondef('public.app_volne_smeny(integer)'::regprocedure);
  n := replace(replace(d, 'generate_series(0, 4) d(den)', 'generate_series(0, 6) d(den)'),
               'int4multirange(int4range(8, 20))', 'int4multirange(int4range(7, case k.provozovna_id when 1 then 22 else 20 end))');
  if n = d or position('generate_series(0, 6)' in n) = 0 or position('int4range(7, case' in n) = 0 then raise exception 'app_volne_smeny se nepodařilo upravit'; end if;
  execute n;
  d := pg_get_functiondef('public.app_vezmi_volnou(date,integer,integer,integer,integer)'::regprocedure);
  n := replace(d, 'p_den not between 0 and 4 or p_od is null or p_do is null or p_od < 8 or p_do > 20 or p_od >= p_do',
    'p_den not between 0 and 6 or p_od is null or p_do is null or p_od < 7 or p_od >= p_do or p_do > (select case k.provozovna_id when 1 then 22 else 20 end from analytika.kreslo k where k.id = p_kreslo_id)');
  n := replace(n, 'Volný čas jde vzít v pondělí až pátek mezi 8 a 20 h.', 'Volný čas jde vzít mezi 7 a 22 h (Zverimex do 20 h).');
  if position('between 0 and 6' in n) = 0 or position('mezi 7 a 22' in n) = 0 then raise exception 'app_vezmi_volnou se nepodařilo upravit'; end if;
  execute n;
end $$;

create or replace function aplikace.predpis_vypocet(p_mesic date)
returns table (holic_id int, najem int, hodin_navic numeric, navic int, hodin_prevzatych numeric, sleva int, celkem int)
language sql stable set search_path = '' as $$
  with m as (select date_trunc('month', p_mesic)::date as od, (date_trunc('month', p_mesic) + interval '1 month')::date as doo),
  c as (select cena_hodiny from analytika.cenik((select od from m))),
  r as (select distinct on (v.holic_id) v.holic_id, coalesce(v.castka_mesic, v.vypocet_mesic, 0) as najem,
               case when coalesce(v.hodin_fixu_tyden, 0) > 0 then coalesce(v.pausal, 0) / (v.hodin_fixu_tyden * 4.33) else 0 end as fix_hod
          from analytika.v_najem_rozhodnuti v, m where v.plati_od <= m.od and v.holic_id is not null
         order by v.holic_id, v.plati_od desc, v.rozhodnuto desc, v.id desc),
  p as (select p.* from aplikace.smena_pohyb p join aplikace.tyden t on t.od = p.tyden_od and t.stav in ('zverejneno', 'vyuctovano'), m
         where (p.tyden_od + p.den) >= m.od and (p.tyden_od + p.den) < m.doo),
  plus as (select komu_holic_id as hid, sum(hod_do - hod_od)::numeric as h from p where druh in ('prevzato', 'vzato_volne') and komu_holic_id is not null group by 1),
  minus as (select od_holic_id as hid, sum(hod_do - hod_od)::numeric as h,
                   sum(hod_do - hod_od) filter (where not byl_fix)::numeric as h_smen, sum(hod_do - hod_od) filter (where byl_fix)::numeric as h_fix
              from p where druh = 'prevzato' and od_holic_id is not null group by 1),
  kdo as (select holic_id as hid from r union select hid from plus union select hid from minus),
  x as (select k.hid, coalesce(r.najem, 0) as najem, coalesce(plus.h, 0) as hp, coalesce(plus.h, 0) * c.cena_hodiny as kp, coalesce(minus.h, 0) as hm,
               coalesce(minus.h_smen, 0) * c.cena_hodiny + coalesce(minus.h_fix, 0) * coalesce(r.fix_hod, 0) as km
          from kdo k cross join c left join r on r.holic_id = k.hid left join plus on plus.hid = k.hid left join minus on minus.hid = k.hid)
  select x.hid, x.najem::int, x.hp, round(x.kp)::int, x.hm, round(x.km)::int, (ceil(greatest(x.najem + x.kp - x.km, 0) / 10.0) * 10)::int
    from x join analytika.holic h on h.id = x.hid and h.aktivni $$;
