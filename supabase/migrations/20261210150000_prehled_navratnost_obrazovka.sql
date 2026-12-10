-- Obrazovka Návratnost zákazníků (Keksa 10. 12. 2026): jen admin a majitel Kabinetu holičů; historie z Reservanta firmy nerozlišuje.
create or replace function public.app_navratnost(p_rok int default null) returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare r int;
begin
  if auth.uid() is null or not (coalesce(analytika.moje_role(), '') = 'admin' or (analytika.moje_role() = 'majitel' and analytika.moje_firma() = 1)) then
    raise exception 'Přehled návratnosti je jen pro majitele Kabinetu holičů.' using errcode = '42501'; end if;
  r := coalesce(p_rok, (select max(rok) - 1 from analytika.zakaznik_rok));
  return jsonb_build_object('rok', r,
    'roky', (select coalesce(jsonb_agg(x order by x desc), '[]'::jsonb) from (select distinct rok x from analytika.zakaznik_rok) q),
    'data_od', (select min(zacatek)::date from analytika.rezervace_hist), 'data_do', (select max(zacatek)::date from analytika.rezervace_hist),
    'souhrn', (select to_jsonb(x) from analytika.prehled_navratnosti(r) x),
    'holici', (select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) from analytika.prehled_navratnosti(r, true) x where x.zakazniku >= 20));
end $$;
revoke all on function public.app_navratnost(int) from public, anon;
grant execute on function public.app_navratnost(int) to authenticated;
