-- Barva holiče (Keksa 6. 12. 2026): majitel nebo admin ji nastaví u holiče; stejnou barvu mají plochy jeho směn a bloků v rozpisu a na křeslech.
-- Výchozí barvy: světlé odstíny čitelné s tmavým písmem, přidělené aktivním holičům podle abecedy. Bez osobních údajů.
alter table analytika.holic add column if not exists barva text check (barva ~ '^#[0-9a-f]{6}$');

with paleta as (
  select b, i from unnest(array['#f6b8b8','#b8d8f6','#c4eeb0','#f6dc9c','#d9c2f5','#aeeadf','#f5bfe0','#dede9a','#bcc9f7','#f7c9a6','#b5e6c6','#e9aaaa',
    '#a9dcee','#d6efa0','#f0c890','#c9b3ea','#9fe0cf','#eeb0cf','#cfd08a','#a8b8ee','#efb894','#a3d9b3','#f3d3d3','#c8e3f3']) with ordinality as p(b, i)),
poradi as (select h.id, row_number() over (order by h.zobrazene, h.id) as i from analytika.holic h where h.aktivni and h.barva is null)
update analytika.holic h set barva = p.b from poradi o join paleta p on p.i = (o.i - 1) % 24 + 1 where h.id = o.id;

create or replace function public.app_uloz_barvu(p_holic_id integer, p_barva text) returns void
language plpgsql security definer set search_path = '' as $$
declare v_stara text;
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  p_barva := lower(p_barva);
  if p_barva is null or p_barva !~ '^#[0-9a-f]{6}$' then raise exception 'Barva musí být ve tvaru #rrggbb.'; end if;
  select h.barva into v_stara from analytika.holic h where h.id = p_holic_id and h.aktivni;
  if not found then raise exception 'Holič nenalezen.'; end if;
  if v_stara is not distinct from p_barva then return; end if;
  update analytika.holic set barva = p_barva where id = p_holic_id;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po)
  values (aplikace.kdo(), 'barva', p_holic_id::text, to_jsonb(v_stara), to_jsonb(p_barva));
end $$;
revoke all on function public.app_uloz_barvu(integer, text) from public, anon;
grant execute on function public.app_uloz_barvu(integer, text) to authenticated;

-- vstupy plánovače nově vracejí i barvu holiče (jinak beze změny)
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
        'jmeno', h.zobrazene, 'holic_id', h.id, 'klic', h.jmeno, 'prednost', coalesce(h.prednost, 0), 'barva', h.barva,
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
