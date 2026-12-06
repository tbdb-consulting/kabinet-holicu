-- Provozní (role odpovedny) se dostane do správy, ale jen k rozpisu a bez částek nájmu (Keksa 6. 12. 2026: „Ne, jen rozpis“).
-- Dosud mu funkce pro načtení správy přístup odmítly a obrazovka zůstala na „Načítám data z databáze…“ (nález testů S10 a A2).
-- Provozní nově čte: přání holičů z 1. dotazníku bez části o nájmu, rozhodnutí o nájmu bez částek a poznámky, vstupy plánovače (částky neobsahují).
-- Ukládat dál nesmí nic kromě křesel (beze změny); stav týdne, ruční úpravy, přednost, nastavení a platby zůstávají jen adminovi a majiteli.

create or replace function public.prehled_prani_holicu() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v jsonb; bez boolean;
begin
  perform analytika.over_pristup(array['admin', 'majitel', 'odpovedny']);
  bez := analytika.moje_role() = 'odpovedny';
  select coalesce(jsonb_agg(jsonb_build_object(
           'jmeno', o.jmeno,
           'provozovna', o.provozovna,
           'vytvoreno', o.vytvoreno,
           'bloky', o.bloky,
           'delka', o.delka,
           'nemuzu', o.nemuzu,
           'najem', case when bez then null else o.najem end) order by o.jmeno), '[]')
  into v
  from (
    select distinct on (lower(d.jmeno)) d.*
    from public.dotaznik_odpoved d
    where lower(d.jmeno) not in ('zkouška', 'zkouska')
    order by lower(d.jmeno), d.vytvoreno desc
  ) o;
  return v;
end $$;

create or replace function public.app_najem_rozhodnuti() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare bez boolean;
begin
  perform analytika.over_pristup(array['admin', 'majitel', 'odpovedny']);
  bez := analytika.moje_role() = 'odpovedny';
  return coalesce((select jsonb_agg(jsonb_build_object(
      'id', r.id, 'jmeno', r.jmeno, 'zpusob', r.zpusob, 'hodin_tyden', r.hodin_tyden, 'hodin_smeny_tyden', r.hodin_smeny_tyden, 'smeny', r.smeny,
      'cena_hodiny', r.cena_hodiny,
      'pausal', case when bez then null else r.pausal end,
      'castka_mesic', case when bez then null else r.castka_mesic end,
      'dnes_mesic', case when bez then null else r.dnes_mesic end,
      'stav', r.stav, 'plati_od', r.plati_od, 'rozhodnuto', r.rozhodnuto,
      'poznamka', case when bez then null else r.poznamka end,
      'vypocet_mesic', case when bez then null else r.vypocet_mesic end,
      'posledni', exists (select 1 from analytika.v_najem_rozhodnuti_posledni v where v.id = r.id),
      'kresla', coalesce(r.kresla, '[]'::jsonb))
    order by r.jmeno, r.rozhodnuto, r.id)
    from analytika.v_najem_rozhodnuti r), '[]'::jsonb);
end $$;

-- vstupy plánovače: tělo beze změny (K5), jen přístup i pro provozního
create or replace function public.app_simulace_vstupy() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_do date; v_od date;
begin
  perform analytika.over_pristup(array['admin', 'majitel', 'odpovedny']);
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
