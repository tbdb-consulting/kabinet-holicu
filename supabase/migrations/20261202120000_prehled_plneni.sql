-- Plnění nabídky po dnech a hodinách (Keksa 2. 12. 2026): jaký podíl hodin, kdy byl holič v práci, se obsadil zákazníkem.
-- Data o nabídnutých termínech z Reservanta nemáme, proto náhrada: holič je v práci od první do poslední rezervace dne.
-- Počítá se jen uvnitř úseku (bez první a poslední hodiny – ty jsou obsazené z definice). Málo dat (< 8 holičo-hodin)
-- → průměr té hodiny přes všední dny provozovny → průměr provozovny.
create or replace function public.prehled_plneni(p_od date, p_do date)
returns table(provozovna text, den integer, hodina integer, nabidka numeric, obsazeno numeric, plneni numeric, zdroj text)
language plpgsql stable security definer set search_path to ''
as $function$
#variable_conflict use_column
begin
  perform analytika.over_pristup();
  return query
  with r as (
    select v.holic_id, v.provozovna_id, v.zacatek::date d, extract(isodow from v.zacatek)::int dn, extract(hour from v.zacatek)::int h
    from analytika.v_rezervace v
    where v.provozovna_id is not null and v.zacatek >= p_od and v.zacatek < p_do + 1 and extract(isodow from v.zacatek) <= 5
  ), s as (
    select holic_id, provozovna_id, d, dn, min(h) h0, max(h) h1 from r group by 1, 2, 3, 4
  ), nab as (
    select s.provozovna_id, s.dn, g.h, count(*)::numeric n
    from s, lateral generate_series(s.h0 + 1, s.h1 - 1) g(h) group by 1, 2, 3
  ), obs as (
    select r.provozovna_id, r.dn, r.h, count(*)::numeric n
    from r join s using (holic_id, provozovna_id, d, dn) where r.h > s.h0 and r.h < s.h1 group by 1, 2, 3
  ), slot as (
    select n.provozovna_id, n.dn, n.h, n.n nab, coalesce(o.n, 0) obs from nab n left join obs o using (provozovna_id, dn, h)
  ), hod as (
    select provozovna_id, h, sum(obs) / nullif(sum(nab), 0) pl, sum(nab) nab from slot group by 1, 2
  ), prov as (
    select provozovna_id, sum(obs) / nullif(sum(nab), 0) pl from slot group by 1
  ), mriz as (
    select p.id provozovna_id, p.nazev, dn, h
    from analytika.provozovna p, generate_series(1, 5) dn, generate_series(7, 21) h
    where p.nazev in ('Old Place', 'Zverimex')
  )
  select m.nazev, m.dn, m.h, coalesce(sl.nab, 0), coalesce(sl.obs, 0),
    round(case when sl.nab >= 8 then sl.obs / sl.nab when hd.nab >= 8 then hd.pl else pv.pl end, 3),
    case when sl.nab >= 8 then 'hodina' when hd.nab >= 8 then 'prumer_hodiny' else 'prumer_provozovny' end
  from mriz m
  left join slot sl on sl.provozovna_id = m.provozovna_id and sl.dn = m.dn and sl.h = m.h
  left join hod hd on hd.provozovna_id = m.provozovna_id and hd.h = m.h
  left join prov pv on pv.provozovna_id = m.provozovna_id
  order by 1, 2, 3;
end $function$;

revoke all on function public.prehled_plneni(date, date) from public, anon;
grant execute on function public.prehled_plneni(date, date) to authenticated;
