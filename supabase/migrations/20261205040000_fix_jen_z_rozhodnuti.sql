-- Sjednocení fixních bloků (Keksa 5. 12. 2026): jediný zdroj = rozhodnutí o nájmu, křesla a časy v analytika.najem_rozhodnuti_kreslo.
-- Staré sloupce přímo u rozhodnutí (jedno křeslo) už nic nečte; původní hodnoty jsou v aplikace.zmena (oblast 'rozhodnuti-stare-sloupce').
alter table analytika.najem_rozhodnuti drop column if exists kreslo_kod, drop column if exists okno;

-- Přehledy → Kontrola fixu: podklady pro porovnání rozhodnutí se zbylými místy, kde se fix může objevit.
create or replace function public.prehled_kontrola_fixu() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  return jsonb_build_object(
    'kdy', now(),
    'rozhodnuti', (select coalesce(jsonb_agg(jsonb_build_object(
                     'jmeno', coalesce(d.jmeno, initcap(h.jmeno)), 'zpusob', r.zpusob, 'hodin_tyden', r.hodin_tyden,
                     'hodin_smeny_tyden', r.hodin_smeny_tyden, 'plati_od', r.plati_od, 'kresla', coalesce(r.kresla, '[]'::jsonb))
                   order by coalesce(d.jmeno, h.jmeno)), '[]')
                   from analytika.v_najem_rozhodnuti_posledni r
                   join analytika.holic h on h.id = r.holic_id and h.aktivni
                   left join lateral (select dd.jmeno from public.dotaznik_posledni dd
                                       where upper(dd.jmeno) = upper(h.jmeno)
                                          or exists (select 1 from analytika.holic_alias a where a.holic_id = h.id and upper(a.alias) = upper(dd.jmeno))
                                       order by dd.vytvoreno desc limit 1) d on true),
    'osoby', (select coalesce(jsonb_agg(jsonb_build_object('jmeno', o.jmeno, 'pevne', o.data->'pevne') order by o.jmeno), '[]')
                from aplikace.osoba o where jsonb_typeof(o.data->'pevne') = 'array' and jsonb_array_length(o.data->'pevne') > 0),
    'kresla', (select coalesce(jsonb_agg(jsonb_build_object('plati_od', n.plati_od, 'kod', k->>'kod', 'rezim', k->>'rezim', 'holic', k->>'holic', 'cas', k->'cas')
                 order by n.plati_od, k->>'kod'), '[]')
                 from aplikace.nastaveni n cross join lateral jsonb_array_elements(coalesce(n.data->'kresla', '[]'::jsonb)) k
                where k->>'rezim' = 'vyhradni' or coalesce(k->>'holic', '') <> ''),
    'tydny', (select coalesce(jsonb_agg(jsonb_build_object('od', t.od, 'stav', t.stav, 'smeny', t.smeny) order by t.od), '[]')
                from aplikace.tyden t where t.stav <> 'navrh' and jsonb_typeof(t.smeny) = 'array' and t.od >= current_date - 7));
end $$;
revoke all on function public.prehled_kontrola_fixu() from public, anon;
grant execute on function public.prehled_kontrola_fixu() to authenticated;
