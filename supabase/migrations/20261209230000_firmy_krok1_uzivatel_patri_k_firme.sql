-- Oddělení dat podle firem, krok 1 (Keksa 9. 12. 2026): každý uživatel patří k firmě.
-- Majitel a provozní dostanou firmu, admin zůstává nad všemi (firma_id null). Na datech firem se nic nemění;
-- aplikace jen ví, ke které firmě přihlášený patří. Omezení čtení a zápisu podle firmy přijde v kroku 4.

insert into aplikace.zmena (kdo, oblast, klic, pred, po)
select 'migrace', 'firmy', 'krok1_opravneni', (select jsonb_agg(jsonb_build_object('role', o.role, 'holic_id', o.holic_id, 'firma_id', o.firma_id)) from analytika.opravneni o),
       to_jsonb('majitel a provozní dostali firmu 1'::text);

update analytika.opravneni set firma_id = (select min(id) from analytika.firma) where role in ('majitel', 'odpovedny') and firma_id is null;

-- Firma přihlášeného: z oprávnění, jinak z holiče. Admin bez firmy = null (vidí všechny).
create or replace function analytika.moje_firma() returns int language sql stable security definer set search_path to '' as $$
  select coalesce(
    (select o.firma_id from analytika.opravneni o where auth.uid() is not null and o.email = lower(auth.jwt() ->> 'email')),
    (select h.firma_id from analytika.holic h where h.id = analytika.muj_holic())) $$;
revoke all on function analytika.moje_firma() from public, anon;
grant execute on function analytika.moje_firma() to authenticated;

do $$ declare d text; n text;
begin
  d := pg_get_functiondef('public.app_ja()'::regprocedure);
  n := replace(d, '''casti'', aplikace.vzhled_data());', '''casti'', aplikace.vzhled_data(),
    ''firma'', (select jsonb_build_object(''id'', f.id, ''nazev'', f.nazev) from analytika.firma f where f.id = analytika.moje_firma()),
    ''firmy'', case when r = ''admin'' then (select jsonb_agg(jsonb_build_object(''id'', f.id, ''nazev'', f.nazev) order by f.id) from analytika.firma f) end);');
  if position('''firma''' in n) = 0 then raise exception 'app_ja: místo pro úpravu jsem nenašel'; end if;
  execute n;
end $$;
