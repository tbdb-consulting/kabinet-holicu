-- Přání holičů pro panel „Dopad změny“ v aplikaci (Keksa 1. 12. 2026: Dopad vidí Tom a admin).
-- Jen data potřebná pro výpočet – bez e-mailů, telefonů a textových poznámek (ty zůstávají jen v prehled_dotaznik pro admina).
-- Poslední odpověď každého holiče podle jména, bez zkušební odpovědi „Zkouška“.
-- Nasazuje se ručně v SQL Editoru: https://supabase.com/dashboard/project/bgnzfrxnvkifvpmrilgd/sql

create or replace function public.prehled_prani_holicu()
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v jsonb;
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  select coalesce(jsonb_agg(jsonb_build_object(
           'jmeno', o.jmeno,
           'provozovna', o.provozovna,
           'vytvoreno', o.vytvoreno,
           'bloky', o.bloky,
           'delka', o.delka,
           'nemuzu', o.nemuzu,
           'najem', o.najem) order by o.jmeno), '[]')
  into v
  from (
    select distinct on (lower(d.jmeno)) d.*
    from public.dotaznik_odpoved d
    where lower(d.jmeno) not in ('zkouška', 'zkouska')
    order by lower(d.jmeno), d.vytvoreno desc
  ) o;
  return v;
end $$;

revoke all on function public.prehled_prani_holicu() from public, anon;
grant execute on function public.prehled_prani_holicu() to authenticated;

-- kontrola (v SQL Editoru jako postgres funkce over_pristup nepustí – ověřit na stránce po přihlášení):
-- select jsonb_array_length(public.prehled_prani_holicu());
