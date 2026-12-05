-- Simulace směn z hodin v aplikaci (Majitel → Simulace směn; Keksa 5. 12. 2026) – živé vstupy z databáze.
-- Vrací holiče s posledním rozhodnutím o nájmu a u každého: rozhodnutí (hodiny, křesla a fixní bloky), poslední odpověď
-- z dotazníku po hodinách (2. verze), údaje z 1. dotazníku (kdy nemůže, hodin v kuse, pořadí délek) a rezervace z Reservanta
-- po hodinách za poslední 3 kalendářní měsíce dat. Jen admin a majitel. Výpočet běží v prohlížeči (web/js/simulace.js).
create function public.app_simulace_vstupy() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_do date; v_od date;
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  select max(zacatek)::date into v_do from analytika.v_rezervace;
  v_od := (date_trunc('month', v_do) - interval '2 months')::date;
  v_do := (date_trunc('month', v_do) + interval '1 month')::date;
  return jsonb_build_object(
    'kdy', now(), 'rez_od', v_od, 'rez_do', v_do - 1,
    'kresla', (select jsonb_agg(jsonb_build_array(k.kod, k.nazev, case k.provozovna_id when 1 then 'OP' else 'ZV' end) order by k.provozovna_id, k.poradi)
                 from analytika.kreslo k where k.aktivni and k.provozovna_id in (1, 2)),
    'holici', (select coalesce(jsonb_agg(x.o order by x.jmeno), '[]') from (
      select coalesce(d.jmeno, initcap(h.jmeno)) as jmeno, jsonb_build_object(
        'jmeno', coalesce(d.jmeno, initcap(h.jmeno)),
        'provozovna', coalesce(d.provozovna, (select case hp.provozovna_id when 1 then 'OP' when 2 then 'ZV' end
            from analytika.holic_provozovna hp where hp.holic_id = h.id and hp.provozovna_id in (1, 2)
             and coalesce(hp.plati_do, current_date) >= current_date order by hp.plati_od desc limit 1)),
        'zpusob', r.zpusob, 'hodin_tyden', r.hodin_tyden, 'hodin_smeny_tyden', r.hodin_smeny_tyden, 'plati_od', r.plati_od,
        'kresla', coalesce(r.kresla, '[]'::jsonb),
        'v1', case when d.id is null then null else jsonb_build_object('nemuzu', d.nemuzu, 'delka', d.delka, 'poradi', d.bloky -> 'poradi', 'kdy', d.vytvoreno) end,
        'v2', (select jsonb_build_object('kdy', o.odeslano, 'data', o.data) from public.dotaznik_hodiny o
                where upper(o.jmeno) = upper(coalesce(d.jmeno, h.jmeno)) order by o.odeslano desc limit 1),
        'rez', (select coalesce(jsonb_agg(jsonb_build_array(q.den, q.hod, q.hodin) order by q.den, q.hod), '[]') from (
            select extract(isodow from g)::int - 1 as den, extract(hour from g)::int as hod,
                   round((sum(extract(epoch from (least(z.konec, g + interval '1 hour') - greatest(z.zacatek, g)))) / 3600.0)::numeric, 1) as hodin
              from analytika.v_rezervace z,
                   generate_series(date_trunc('hour', z.zacatek), z.konec - interval '1 second', interval '1 hour') g
             where z.holic_id = h.id and z.zacatek >= v_od and z.zacatek < v_do
               and extract(isodow from g) between 1 and 5 and extract(hour from g) between 8 and 19
             group by 1, 2) q)) as o
      from analytika.v_najem_rozhodnuti_posledni r
      join analytika.holic h on h.id = r.holic_id and h.aktivni
      left join lateral (select dd.* from public.dotaznik_posledni dd
                          where upper(dd.jmeno) = upper(h.jmeno)
                             or exists (select 1 from analytika.holic_alias a where a.holic_id = h.id and upper(a.alias) = upper(dd.jmeno))
                          order by dd.vytvoreno desc limit 1) d on true) x));
end $$;
revoke all on function public.app_simulace_vstupy() from public, anon, authenticated;
grant execute on function public.app_simulace_vstupy() to authenticated;
