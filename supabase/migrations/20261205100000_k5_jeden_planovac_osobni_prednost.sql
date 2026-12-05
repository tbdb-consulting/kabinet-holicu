-- K5 (Keksa 5. 12. 2026, cílový model entit): jeden plánovač = výpočet ze Simulace směn, přednost jen osobní od Toma (0–3) u holiče.
-- Vstupy plánovače nově nesou číslo holiče, klíč jména (pro spárování s rozhodnutím) a osobní přednost; přednost se ukládá do analytika.holic.

create or replace function public.app_simulace_vstupy() returns jsonb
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
      select h.zobrazene as jmeno, jsonb_build_object(
        'jmeno', h.zobrazene, 'holic_id', h.id, 'klic', h.jmeno, 'prednost', coalesce(h.prednost, 0),
        'provozovna', coalesce(d.provozovna, case h.provozovna_id when 1 then 'OP' when 2 then 'ZV' end),
        'zpusob', r.zpusob, 'hodin_tyden', r.hodin_tyden, 'hodin_smeny_tyden', r.hodin_smeny_tyden, 'plati_od', r.plati_od,
        'kresla', coalesce(r.kresla, '[]'::jsonb),
        'v1', case when d.id is null then null else jsonb_build_object('nemuzu', d.nemuzu, 'delka', d.delka, 'poradi', d.bloky -> 'poradi', 'kdy', d.vytvoreno) end,
        'v2', (select jsonb_build_object('kdy', o.odeslano, 'data', o.data) from public.dotaznik_hodiny o
                where o.holic_id = h.id order by o.odeslano desc limit 1),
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
      left join lateral (select dd.* from public.dotaznik_posledni dd where dd.holic_id = h.id order by dd.vytvoreno desc limit 1) d on true) x));
end $$;

-- osobní přednost holiče od Toma (0–3): při plánování jde holič s vyšší předností v každém kole na řadu dřív
create or replace function public.app_uloz_prednost(p_holic_id int, p_prednost int) returns void
language plpgsql security definer set search_path = '' as $$
declare v_stara int;
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  if p_prednost is null or p_prednost not between 0 and 3 then raise exception 'Přednost musí být 0 až 3.'; end if;
  select coalesce(h.prednost, 0) into v_stara from analytika.holic h where h.id = p_holic_id and h.aktivni;
  if not found then raise exception 'Holič nenalezen.'; end if;
  if v_stara = p_prednost then return; end if;
  update analytika.holic set prednost = p_prednost where id = p_holic_id;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po)
  values (aplikace.kdo(), 'prednost', p_holic_id::text, to_jsonb(v_stara), to_jsonb(p_prednost));
end $$;
revoke all on function public.app_uloz_prednost(int, int) from public, anon;
grant execute on function public.app_uloz_prednost(int, int) to authenticated;
