-- Přehledy → Dotazník po hodinách (Keksa 5. 12. 2026): odpovědi z 2. verze dotazníku a kdo ještě neodpověděl.
-- „Kdo má odpovědět“ = aktivní holiči s rozhodnutím o nájmu (ne jen ti v kontaktech); u každého hodiny a fixní bloky
-- z rozhodnutí pro porovnání s odpovědí a jestli k němu máme e-mail (bez něj se do dotazníku nepřihlásí).
create or replace function public.prehled_dotaznik_hodiny() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  return jsonb_build_object(
    'kdy', now(),
    'odpovedi', (select coalesce(jsonb_agg(jsonb_build_object('jmeno', x.jmeno, 'odeslano', x.odeslano, 'data', x.data,
                          'pocet', (select count(*) from public.dotaznik_hodiny c where upper(c.jmeno) = upper(x.jmeno))) order by x.jmeno), '[]')
                   from (select distinct on (upper(o.jmeno)) o.jmeno, o.odeslano, o.data
                           from public.dotaznik_hodiny o order by upper(o.jmeno), o.odeslano desc) x),
    'holici', (select coalesce(jsonb_agg(jsonb_build_object(
                   'jmeno', coalesce(d.jmeno, initcap(h.jmeno)), 'zpusob', r.zpusob, 'hodin_tyden', r.hodin_tyden,
                   'hodin_smeny_tyden', r.hodin_smeny_tyden, 'kresla', coalesce(r.kresla, '[]'::jsonb),
                   'ma_email', coalesce(d.email, '') <> '' or exists (select 1 from public.holic_kontakt k where upper(k.jmeno) = upper(coalesce(d.jmeno, h.jmeno))))
                 order by coalesce(d.jmeno, h.jmeno)), '[]')
                 from analytika.v_najem_rozhodnuti_posledni r
                 join analytika.holic h on h.id = r.holic_id and h.aktivni
                 left join lateral (select dd.jmeno, dd.email from public.dotaznik_posledni dd
                                     where upper(dd.jmeno) = upper(h.jmeno)
                                        or exists (select 1 from analytika.holic_alias a where a.holic_id = h.id and upper(a.alias) = upper(dd.jmeno))
                                     order by dd.vytvoreno desc limit 1) d on true));
end $$;
