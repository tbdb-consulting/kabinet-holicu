-- Výsledky dotazníku pro holiče na stránce přehledů (Keksa 30. 11. 2026: „vidět výsledky dotazníků přehledně“).
-- Čte jen admin (Keksa 30. 11. 2026: „výsledky musí být přístupné jenom pro admina, případně někoho dalšího
-- potom po doplnění“ – další role přidat sem do pole over_pristup a do kontroly role na stránce).
-- Odpovědi obsahují jména, e-maily a telefony. Tabulka dotaznik_odpoved zůstává bez pravidel RLS, přístup jen přes tuto funkci.
-- Vrací poslední odpověď každého holiče (podle jména, stejně jako pohled dotaznik_posledni) a počet jeho odeslání.

create or replace function public.prehled_dotaznik()
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v jsonb;
begin
  perform analytika.over_pristup(array['admin']);
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', o.id,
           'vytvoreno', o.vytvoreno,
           'jmeno', o.jmeno,
           'cele_jmeno', o.cele_jmeno,
           'provozovna', o.provozovna,
           'hodin', o.hodin,
           'bloky', o.bloky,
           'delka', o.delka,
           'nemuzu', o.nemuzu,
           'odhad_volno', o.odhad_volno,
           'hodin_prumer', o.hodin_prumer,
           'najem', o.najem,
           'dalsi', o.dalsi,
           'poznamka', o.poznamka,
           'poznamky', o.poznamky,
           'email', o.email,
           'telefon', o.telefon,
           'pocet', o.pocet) order by o.jmeno), '[]')
  into v
  from (
    select distinct on (lower(d.jmeno)) d.*,
           count(*) over (partition by lower(d.jmeno)) as pocet
    from public.dotaznik_odpoved d
    order by lower(d.jmeno), d.vytvoreno desc
  ) o;
  return v;
end $$;

revoke all on function public.prehled_dotaznik() from public, anon;
grant execute on function public.prehled_dotaznik() to authenticated;
