-- Další firma v profilu holiče (Keksa 10. 12. 2026): admin u holiče nastaví, ve kterých dalších firmách smí stříhat.
-- Mění jen admin: zápis pouští holiče k volným křeslům a kolegům jiné firmy, takže ho nesmí udělat majitel jedné z firem sám.
-- K volbě zprávy „všem holičům všech firem“ se vrací názvy firem.

create or replace function public.app_holic_dalsi_firmy(p_holic_id int, p_firmy int[]) returns void language plpgsql security definer set search_path to '' as $$
declare h analytika.holic; nove int[];
begin
  perform analytika.over_pristup(array['admin']);
  select * into h from analytika.holic x where x.id = p_holic_id and x.aktivni;
  if h.id is null then raise exception 'Holič nenalezen.'; end if;
  select coalesce(array_agg(distinct f.id order by f.id), '{}') into nove from analytika.firma f where f.id = any(coalesce(p_firmy, '{}')) and f.id <> h.firma_id;
  if exists (select 1 from unnest(coalesce(p_firmy, '{}')) x where x <> h.firma_id and not exists (select 1 from analytika.firma f where f.id = x)) then raise exception 'Firmu jsem nenašel.'; end if;
  if nove is not distinct from h.dalsi_firmy then return; end if;
  if exists (select 1 from aplikace.smena s where s.holic_id = h.id and s.firma_id <> h.firma_id and not s.firma_id = any(nove)
              and aplikace.smena_zacatek(s.tyden_od, s.den, s.hod_od) > now()) then
    raise exception 'Holič má v té firmě ještě budoucí směny. Nejdřív je uvolni nebo přeplánuj.';
  end if;
  update analytika.holic set dalsi_firmy = nove where id = h.id;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'holic', 'dalsi_firmy ' || h.id, to_jsonb(h.dalsi_firmy), to_jsonb(nove));
end $$;
revoke all on function public.app_holic_dalsi_firmy(int, int[]) from public, anon;
grant execute on function public.app_holic_dalsi_firmy(int, int[]) to authenticated;

do $$ declare d text; n text;
begin
  d := pg_get_functiondef((select oid from pg_proc where pronamespace = 'public'::regnamespace and proname = 'app_simulace_vstupy'));
  n := replace(d, '''holic_id'', h.id, ''klic'', h.jmeno,', '''holic_id'', h.id, ''firma_id'', h.firma_id, ''dalsi_firmy'', to_jsonb(h.dalsi_firmy), ''klic'', h.jmeno,');
  if n = d then raise exception 'app_simulace_vstupy: místo pro úpravu jsem nenašel'; end if;
  execute n;
  d := pg_get_functiondef((select oid from pg_proc where pronamespace = 'public'::regnamespace and proname = 'app_zpravy'));
  n := replace(d, '''holic_id'', hid, ''vsem_firmam'',', '''holic_id'', hid, ''firmy'', (select jsonb_agg(jsonb_build_object(''id'', f.id, ''nazev'', f.nazev) order by f.id) from analytika.firma f), ''vsem_firmam'',');
  if n = d then raise exception 'app_zpravy: místo pro úpravu jsem nenašel'; end if;
  execute n;
end $$;

-- app_ja vrací názvy všech firem (firmy_vse), aby je web uměl vypsat i tomu, kdo si firmu vybírat nesmí.
do $$ declare d text; n text;
begin
  d := pg_get_functiondef('public.app_ja()'::regprocedure);
  n := replace(d, '''firmy'', aplikace.firmy_na_vyber());', '''firmy'', aplikace.firmy_na_vyber(),
    ''firmy_vse'', (select jsonb_agg(jsonb_build_object(''id'', f.id, ''nazev'', f.nazev) order by f.id) from analytika.firma f));');
  if n = d then raise exception 'app_ja: místo pro úpravu jsem nenašel'; end if;
  execute n;
end $$;
