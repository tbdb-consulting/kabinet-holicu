-- Dotazy k aplikaci: úloha odpověď jen navrhne (navrh_odpovedi), nic neposílá. Odesílá admin ručně (Keksa 11. 12. 2026).
-- Příznak otevřeno / uzavřeno = sloupec vyrizeno (prázdný = otevřeno).

alter table aplikace.pripominka add column if not exists navrh_odpovedi text;
comment on column aplikace.pripominka.navrh_odpovedi is 'Odpověď navržená úlohou; pisateli odejde, až ji admin ručně odešle (pak je v odpoved).';

create or replace function aplikace.dotaz_zpracuj(p_id bigint, p_druh text, p_odpoved text default null, p_navrh text default null)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare p aplikace.pripominka; o text := nullif(btrim(coalesce(p_odpoved, '')), ''); n text := nullif(btrim(coalesce(p_navrh, '')), '');
begin
  if p_druh not in ('vysvetleni', 'reseni') then raise exception 'Druh musí být vysvetleni nebo reseni.'; end if;
  if p_druh = 'vysvetleni' and o is null then raise exception 'U vysvětlení musí být navržená odpověď.'; end if;
  if p_druh = 'reseni' and n is null then raise exception 'U řešení musí být navrhované řešení.'; end if;
  if length(coalesce(o, '')) > 1500 then raise exception 'Odpověď je moc dlouhá (nejvýš 1500 znaků).'; end if;
  if length(coalesce(n, '')) > 4000 then raise exception 'Návrh řešení je moc dlouhý (nejvýš 4000 znaků).'; end if;
  select * into p from aplikace.pripominka where id = p_id for update;
  if not found then raise exception 'Dotaz nenalezen.'; end if;
  if p.zpracovano is not null or p.odpoved is not null or p.vyrizeno is not null then return jsonb_build_object('ok', false, 'duvod', 'uz_zpracovano'); end if;
  update aplikace.pripominka set zpracovano = now(), druh = p_druh, navrh_odpovedi = o,
         navrh_reseni = case when p_druh = 'reseni' then n end, reseni_stav = case when p_druh = 'reseni' then 'navrzeno' end
   where id = p_id;
  return jsonb_build_object('ok', true);
end $$;
revoke all on function aplikace.dotaz_zpracuj(bigint, text, text, text) from public, anon, authenticated;

-- Ruční odeslání odpovědi adminem. Dotaz se tím uzavře jen tehdy, když nemá řešení; s řešením ho uzavírá admin.
create or replace function public.app_pripominka_odpovez(p_id bigint, p_text text)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare p aplikace.pripominka; t text := btrim(coalesce(p_text, ''));
begin
  if auth.uid() is null or analytika.moje_role() is distinct from 'admin' then raise exception 'Na dotazy k aplikaci odpovídá jen admin.' using errcode = '42501'; end if;
  if t = '' then raise exception 'Odpověď je prázdná.'; end if;
  if length(t) > 1500 then raise exception 'Odpověď je moc dlouhá (nejvýš 1500 znaků).'; end if;
  select * into p from aplikace.pripominka where id = p_id for update;
  if not found then raise exception 'Dotaz nenalezen.'; end if;
  update aplikace.pripominka set odpoved = t, odpoved_kdo = 'admin', odpoved_kdy = now(),
         vyrizeno = case when navrh_reseni is null then now() else vyrizeno end where id = p_id;
  if p.holic_id is null then return jsonb_build_object('doruceno', false); end if;
  perform aplikace.oznam_holici(p.holic_id, 'Odpověď na tvůj dotaz „' || left(p.text, 200) || case when length(p.text) > 200 then '…' else '' end || '“: ' || t);
  return jsonb_build_object('doruceno', true);
end $$;
revoke all on function public.app_pripominka_odpovez(bigint, text) from public, anon;
grant execute on function public.app_pripominka_odpovez(bigint, text) to authenticated;

do $$
declare d text; stare text := 'p.navrh_reseni, p.reseni_stav';
begin
  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace where ns.nspname = 'public' and p.proname = 'app_pripominky';
  if position('p.navrh_odpovedi' in d) > 0 then return; end if;
  if position(stare in d) = 0 then raise exception 'app_pripominky: místo nenalezeno'; end if;
  execute replace(d, stare, 'p.navrh_odpovedi, p.odpoved_kdy, ' || stare);
end $$;
