-- Dotazy k aplikaci: pravidelná úloha (8:00, 14:00, 20:00) je čte, odpovídá na ty, které stačí vysvětlit,
-- a u ostatních zapíše navrhované řešení. Admin řešení v administraci schválí, změní nebo zamítne (Keksa 11. 12. 2026).
-- Tabulka aplikace.pripominka = dotaz (text), odpověď (odpoved) a navrhované řešení (navrh_reseni).

alter table aplikace.pripominka
  add column if not exists zpracovano timestamptz,
  add column if not exists druh text check (druh in ('vysvetleni', 'reseni')),
  add column if not exists odpoved_kdo text check (odpoved_kdo in ('automat', 'admin')),
  add column if not exists odpoved_kdy timestamptz,
  add column if not exists navrh_reseni text,
  add column if not exists reseni_stav text check (reseni_stav in ('navrzeno', 'schvaleno', 'zamitnuto')),
  add column if not exists reseni_kdy timestamptz,
  add column if not exists reseni_kdo text;

comment on column aplikace.pripominka.zpracovano is 'Kdy dotaz přečetla pravidelná úloha.';
comment on column aplikace.pripominka.druh is 'vysvetleni = stačila odpověď; reseni = je potřeba změna v aplikaci.';
comment on column aplikace.pripominka.navrh_reseni is 'Navrhované řešení (píše úloha, admin smí změnit).';
comment on column aplikace.pripominka.reseni_stav is 'navrzeno / schvaleno / zamitnuto – mění admin.';

-- Pro úlohu (volá se přímo SQL, z webu nejde): nezpracované dotazy bez e-mailu a jména pisatele.
create or replace function aplikace.dotazy_nove()
returns table (id bigint, vytvoreno timestamptz, role text, obrazovka text, jazyk text, zpusob text, dotaz text, pisatel_je_holic boolean)
language sql stable security definer set search_path to '' as $$
  select p.id, p.vytvoreno, p.role, p.obrazovka, p.jazyk, p.zpusob, p.text, p.holic_id is not null
    from aplikace.pripominka p
   where p.zpracovano is null and p.vyrizeno is null and p.odpoved is null
   order by p.id limit 50 $$;
revoke all on function aplikace.dotazy_nove() from public, anon, authenticated;

-- Pro úlohu: zapíše výsledek. p_druh 'vysvetleni' = odpověď stačí (pošle se pisateli do Zpráv a dotaz je vyřízený);
-- 'reseni' = zapíše navrhované řešení (stav navrzeno, čeká na admina), odpověď pisateli je nepovinná.
create or replace function aplikace.dotaz_zpracuj(p_id bigint, p_druh text, p_odpoved text default null, p_navrh text default null)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare p aplikace.pripominka; o text := nullif(btrim(coalesce(p_odpoved, '')), ''); n text := nullif(btrim(coalesce(p_navrh, '')), '');
begin
  if p_druh not in ('vysvetleni', 'reseni') then raise exception 'Druh musí být vysvetleni nebo reseni.'; end if;
  if p_druh = 'vysvetleni' and o is null then raise exception 'U vysvětlení musí být odpověď.'; end if;
  if p_druh = 'reseni' and n is null then raise exception 'U řešení musí být navrhované řešení.'; end if;
  if length(coalesce(o, '')) > 1500 then raise exception 'Odpověď je moc dlouhá (nejvýš 1500 znaků).'; end if;
  if length(coalesce(n, '')) > 4000 then raise exception 'Návrh řešení je moc dlouhý (nejvýš 4000 znaků).'; end if;
  select * into p from aplikace.pripominka where id = p_id for update;
  if not found then raise exception 'Dotaz nenalezen.'; end if;
  if p.zpracovano is not null or p.odpoved is not null or p.vyrizeno is not null then return jsonb_build_object('ok', false, 'duvod', 'uz_zpracovano'); end if;
  update aplikace.pripominka set zpracovano = now(), druh = p_druh,
         odpoved = o, odpoved_kdo = case when o is not null then 'automat' end, odpoved_kdy = case when o is not null then now() end,
         navrh_reseni = case when p_druh = 'reseni' then n end, reseni_stav = case when p_druh = 'reseni' then 'navrzeno' end,
         vyrizeno = case when p_druh = 'vysvetleni' then now() end
   where id = p_id;
  if o is not null and p.holic_id is not null then
    perform aplikace.oznam_holici(p.holic_id, 'Odpověď na tvůj dotaz „' || left(p.text, 200) || case when length(p.text) > 200 then '…' else '' end || '“: ' || o);
  end if;
  return jsonb_build_object('ok', true, 'doruceno', o is not null and p.holic_id is not null);
end $$;
revoke all on function aplikace.dotaz_zpracuj(bigint, text, text, text) from public, anon, authenticated;

-- Admin: schválí, změní nebo zamítne řešení. Text přepíše návrh; řešení jde doplnit i k dotazu, který ho neměl.
create or replace function public.app_pripominka_reseni(p_id bigint, p_stav text, p_text text default null)
returns void language plpgsql security definer set search_path to '' as $$
declare t text := nullif(btrim(coalesce(p_text, '')), '');
begin
  if auth.uid() is null or analytika.moje_role() is distinct from 'admin' then raise exception 'Řešení dotazů schvaluje jen admin.' using errcode = '42501'; end if;
  if p_stav not in ('navrzeno', 'schvaleno', 'zamitnuto') then raise exception 'Neznámý stav řešení.'; end if;
  if length(coalesce(t, '')) > 4000 then raise exception 'Řešení je moc dlouhé (nejvýš 4000 znaků).'; end if;
  update aplikace.pripominka set navrh_reseni = coalesce(t, navrh_reseni), druh = 'reseni', reseni_stav = p_stav, reseni_kdy = now(), reseni_kdo = 'admin'
   where id = p_id and (t is not null or navrh_reseni is not null);
  if not found then raise exception 'Dotaz nemá žádné řešení – nejdřív ho napiš.'; end if;
end $$;
revoke all on function public.app_pripominka_reseni(bigint, text, text) from public, anon;
grant execute on function public.app_pripominka_reseni(bigint, text, text) to authenticated;

-- odpověď admina si pamatuje, kdo odpověděl
do $$
declare d text; stare text := 'update aplikace.pripominka set odpoved = t, vyrizeno = now() where id = p_id;';
begin
  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace where ns.nspname = 'public' and p.proname = 'app_pripominka_odpovez';
  if position('odpoved_kdo' in d) > 0 then return; end if;
  if position(stare in d) = 0 then raise exception 'app_pripominka_odpovez: místo nenalezeno'; end if;
  execute replace(d, stare, 'update aplikace.pripominka set odpoved = t, odpoved_kdo = ''admin'', odpoved_kdy = now(), vyrizeno = now() where id = p_id;');
end $$;

-- seznam pro admina vrací i druh, kdo odpověděl a řešení
do $$
declare d text; stare text := 'p.odpoved, p.holic_id is not null as do_zprav';
begin
  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace where ns.nspname = 'public' and p.proname = 'app_pripominky';
  if position('p.navrh_reseni' in d) > 0 then return; end if;
  if position(stare in d) = 0 then raise exception 'app_pripominky: místo nenalezeno'; end if;
  execute replace(d, stare, stare || ', p.zpracovano, p.druh, p.odpoved_kdo, p.navrh_reseni, p.reseni_stav, p.reseni_kdy');
end $$;
