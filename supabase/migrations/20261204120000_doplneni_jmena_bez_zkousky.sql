-- Testovací položka „Zkouška“ se v seznamu jmen doplňujícího dotazníku nezobrazuje (Keksa 4. 12. 2026).
create or replace function public.doplneni_jmena()
 returns table(jmeno text) language sql stable security definer set search_path to ''
as $$
  select k.jmeno from public.holic_kontakt k
  where k.jmeno <> 'Zkouška'
    and (exists (select 1 from public.doplneni_otazka o where o.jmeno = k.jmeno)
      or exists (select 1 from public.doplneni_souhrn s where s.jmeno = k.jmeno))
  order by k.jmeno;
$$;
