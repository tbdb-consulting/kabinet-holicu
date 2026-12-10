-- Návratnost (Keksa 10. 12. 2026): skupiny zákazníků za posledních 12 měsíců historie a průměrná částka, podklad pro doporučení na obrazovce.
-- Skupiny: pravidelni = aspoň 3 návštěvy v rozpětí aspoň 90 dní, obvyklý odstup do 8 týdnů a žádná pauza přes 14 týdnů; s_mezerami = stejně dat, ale delší odstupy;
-- malo_dat = 2 návštěvy nebo krátké období; jednou = jediná návštěva.
create or replace function analytika.prehled_skupin_zakazniku()
returns table (skupina text, zakazniku bigint, navstev bigint, prumer_navstev numeric, prumer_odstup_dni numeric)
language sql stable security definer set search_path to '' as $$
  with h as (select max(zacatek)::date d from analytika.rezervace_hist),
  v as (select zakaznik_kod, den, den - lag(den) over (partition by zakaznik_kod order by zacatek) g from analytika.v_zakaznik_navsteva, h where den > h.d - 365),
  z as (select zakaznik_kod, count(*) n, max(den) - min(den) rozpeti, percentile_cont(.5) within group (order by g) filter (where g > 0) med, max(g) mx from v group by 1)
  select case when n = 1 then 'jednou' when n < 3 or rozpeti < 90 then 'malo_dat' when med <= 56 and mx <= 98 then 'pravidelni' else 's_mezerami' end,
         count(*), sum(n)::bigint, round(avg(n), 1), round(avg(med)::numeric, 0)
    from z group by 1
$$;
revoke all on function analytika.prehled_skupin_zakazniku() from public, anon, authenticated;

do $$ declare d text := pg_get_functiondef('public.app_navratnost(integer)'::regprocedure); a text := $a$'novi', (select$a$;
begin
  if position(a in d) = 0 then raise exception 'app_navratnost: hledaný text chybí'; end if;
  execute replace(d, a, $b$'skupiny', (select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) from analytika.prehled_skupin_zakazniku() x),
    'castka_navsteva', (select round(avg(v.castka)) from analytika.v_zakaznik_navsteva v where v.rok = r and v.castka > 0),
    $b$ || a);
end $$;
