-- Zpráva jednomu uživateli bez ohledu na to, zda je holič (Keksa 11. 12. 2026).
-- Společný identifikátor každého uživatele aplikace je přihlašovací e-mail (holič i vedení); číslo holiče mají jen holiči.
-- Nový cíl zprávy 'uzivatel' s adresátem komu_email. Odpověď na dotaz k aplikaci a reakce na ni se vážou na pisatele dotazu,
-- takže fungují i pro majitele a provozního, kteří nejsou holiči.

alter table aplikace.zprava add column if not exists komu_email text;

do $$
declare c record;
begin
  for c in select conname from pg_constraint where conrelid = 'aplikace.zprava'::regclass and contype = 'c' and pg_get_constraintdef(oid) like '%cil%' loop
    execute format('alter table aplikace.zprava drop constraint %I', c.conname);
  end loop;
end $$;
alter table aplikace.zprava
  add constraint zprava_cil_check check (cil in ('holic', 'vsichni', 'sprava', 'uzivatel')),
  add constraint zprava_komu_holic_check check ((cil = 'holic') = (komu_holic_id is not null)),
  add constraint zprava_komu_email_check check ((cil = 'uzivatel') = (komu_email is not null));

create or replace function aplikace.zpravy_moje()
returns setof aplikace.zprava language sql stable security definer set search_path to '' as $$
  select z.* from aplikace.zprava z
   where z.od_email = lower(auth.jwt() ->> 'email')
      or (z.cil = 'holic' and z.komu_holic_id = analytika.muj_holic())
      or (z.cil = 'uzivatel' and z.komu_email = lower(auth.jwt() ->> 'email'))
      or (z.cil = 'vsichni' and (z.firma_id is null or z.firma_id = any(aplikace.moje_firmy())))
      or (z.cil = 'sprava' and analytika.moje_role() in ('admin', 'majitel', 'odpovedny')
          and (analytika.moje_role() = 'admin' or z.firma_id is null or z.firma_id = aplikace.firma_ted())) $$;

create or replace function aplikace.oznam_uzivateli(p_email text, p_text text, p_pripominka bigint default null)
returns boolean language plpgsql security definer set search_path to '' as $$
declare e text := lower(btrim(coalesce(p_email, '')));
begin
  if e = '' or btrim(coalesce(p_text, '')) = '' then return false; end if;
  insert into aplikace.zprava (od_email, od_holic_id, od_role, cil, komu_email, text, email, firma_id, pripominka_id)
  values ('aplikace', null, 'aplikace', 'uzivatel', e, left(btrim(p_text), 2000), false, null, p_pripominka);
  return true;
end $$;
revoke all on function aplikace.oznam_uzivateli(text, text, bigint) from public, anon, authenticated;

create or replace function public.app_pripominka_odpovez(p_id bigint, p_text text)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare p aplikace.pripominka; t text := btrim(coalesce(p_text, '')); ok boolean;
begin
  if auth.uid() is null or analytika.moje_role() is distinct from 'admin' then raise exception 'Na dotazy k aplikaci odpovídá jen admin.' using errcode = '42501'; end if;
  if t = '' then raise exception 'Odpověď je prázdná.'; end if;
  if length(t) > 1500 then raise exception 'Odpověď je moc dlouhá (nejvýš 1500 znaků).'; end if;
  select * into p from aplikace.pripominka where id = p_id for update;
  if not found then raise exception 'Dotaz nenalezen.'; end if;
  update aplikace.pripominka set odpoved = t, odpoved_kdo = 'admin', odpoved_kdy = now(), navrh_odpovedi = null,
         vlakno = vlakno || jsonb_build_object('kdo', 'admin', 'kdy', now(), 'text', t),
         vyrizeno = case when navrh_reseni is null then now() else vyrizeno end where id = p_id;
  ok := aplikace.oznam_uzivateli(p.email, 'Odpověď na tvůj dotaz „' || left(p.text, 200) || case when length(p.text) > 200 then '…' else '' end || '“: ' || t, p.id);
  return jsonb_build_object('doruceno', ok);
end $$;
revoke all on function public.app_pripominka_odpovez(bigint, text) from public, anon;
grant execute on function public.app_pripominka_odpovez(bigint, text) to authenticated;

create or replace function public.app_pripominka_reakce(p_id bigint, p_text text)
returns void language plpgsql security definer set search_path to '' as $$
declare p aplikace.pripominka; t text := btrim(coalesce(p_text, '')); e text := lower(auth.jwt() ->> 'email');
begin
  if auth.uid() is null or e is null or (analytika.moje_role() is null and analytika.muj_holic() is null) then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  if t = '' then raise exception 'Nejdřív něco napiš.'; end if;
  if length(t) > 2000 then raise exception 'Text je moc dlouhý (nejvýš 2000 znaků).'; end if;
  select * into p from aplikace.pripominka where id = p_id for update;
  if not found or lower(p.email) is distinct from e then raise exception 'Tenhle dotaz není tvůj.' using errcode = '42501'; end if;
  if jsonb_array_length(p.vlakno) >= 40 then raise exception 'Tohle vlákno je už dlouhé. Napiš prosím nový dotaz.'; end if;
  update aplikace.pripominka set vlakno = vlakno || jsonb_build_object('kdo', 'pisatel', 'kdy', now(), 'text', t),
         vyrizeno = null, zpracovano = null, navrh_odpovedi = null where id = p_id;
end $$;
revoke all on function public.app_pripominka_reakce(bigint, text) from public, anon;
grant execute on function public.app_pripominka_reakce(bigint, text) to authenticated;

do $$
declare d text;
begin
  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace where ns.nspname = 'public' and p.proname = 'app_pripominky';
  if position('p.holic_id is not null as do_zprav' in d) > 0 then
    execute replace(d, 'p.holic_id is not null as do_zprav', 'nullif(btrim(p.email), '''') is not null as do_zprav');
  end if;
end $$;
