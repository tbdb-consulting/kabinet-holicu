-- „Nájem průběžně“ (Keksa 7. 12. 2026): holič vidí předběžný nájem za tento a příští měsíc ještě před vystavením předpisu.
-- Stejný výpočet jako předpis (aplikace.predpis_vypocet); měsíc, který už předpis má, se neukazuje.
create or replace function public.app_muj_najem(p_holic_id integer default null::integer)
 returns jsonb
 language plpgsql
 stable security definer
 set search_path to ''
as $function$
declare ja int; hid int; vse boolean; h analytika.holic; m0 date := date_trunc('month', (now() at time zone 'Europe/Prague'))::date;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  vse := coalesce(analytika.moje_role(), '') in ('admin', 'majitel');
  ja := analytika.muj_holic(); hid := case when vse then coalesce(p_holic_id, ja) else ja end;
  if not vse and hid is null then raise exception 'Nejsi přihlášený jako holič.' using errcode = '42501'; end if;
  select * into h from analytika.holic x where x.id = hid and x.aktivni;
  if hid is not null and h.id is null then raise exception 'Holič nenalezen.' using errcode = '42501'; end if;
  return jsonb_build_object('jmeno', h.zobrazene, 'holic_id', hid, 'vs', h.vs, 'nahled', hid is distinct from ja, 'udaje', aplikace.udaje_json(),
    'predpisy', (select coalesce(jsonb_agg(jsonb_build_object('mesic', q.mesic, 'najem', q.najem, 'hodin_navic', q.hodin_navic, 'navic', q.navic,
                   'hodin_prevzatych', q.hodin_prevzatych, 'sleva', q.sleva, 'celkem', q.celkem, 'splatnost', q.splatnost) order by q.mesic desc), '[]')
                   from aplikace.predpis q where q.holic_id = hid),
    'prubezne', (select coalesce(jsonb_agg(jsonb_build_object('mesic', g.mes, 'najem', v.najem, 'hodin_navic', v.hodin_navic, 'navic', v.navic,
                   'hodin_prevzatych', v.hodin_prevzatych, 'sleva', v.sleva, 'celkem', v.celkem) order by g.mes), '[]')
                   from (values (m0), ((m0 + interval '1 month')::date)) g(mes)
                   cross join lateral aplikace.predpis_vypocet(g.mes) v
                  where v.holic_id = hid and not exists (select 1 from aplikace.predpis q where q.holic_id = hid and q.mesic = g.mes)),
    'platby', (select coalesce(jsonb_agg(jsonb_build_object('datum', b.datum, 'castka', b.castka) order by b.datum desc, b.id desc), '[]')
                 from aplikace.platba b where b.holic_id = hid),
    'predepsano', (select coalesce(sum(q.celkem), 0) from aplikace.predpis q where q.holic_id = hid),
    'zaplaceno', (select coalesce(sum(b.castka), 0) from aplikace.platba b where b.holic_id = hid),
    'holici', case when vse then (select jsonb_agg(jsonb_build_object('id', x.id, 'jmeno', x.zobrazene) order by x.zobrazene) from analytika.holic x where x.aktivni) end);
end $function$;
