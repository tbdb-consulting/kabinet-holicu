-- Dotazy k aplikaci jako vlákno (Keksa 11. 12. 2026): dotaz, odeslané odpovědi a reakce pisatele se ukládají
-- k jednomu záznamu aplikace.pripominka do sloupce vlakno = [{kdo: 'pisatel' | 'admin', kdy, text}, …].
-- Holič reaguje tlačítkem Odpovědět u odpovědi ve Zprávách; reakce dotaz znovu otevře a úloha ho přečte znovu.

alter table aplikace.pripominka add column if not exists vlakno jsonb not null default '[]'::jsonb;
alter table aplikace.zprava add column if not exists pripominka_id bigint references aplikace.pripominka(id);
comment on column aplikace.pripominka.vlakno is 'Vlákno: první příspěvek je dotaz, dál odeslané odpovědi (admin) a reakce pisatele.';

update aplikace.pripominka set vlakno = jsonb_build_array(jsonb_build_object('kdo', 'pisatel', 'kdy', vytvoreno, 'text', text)) where vlakno = '[]'::jsonb;

create or replace function aplikace.pripominka_vlakno_zaloz() returns trigger language plpgsql set search_path to '' as $$
begin
  if new.vlakno is null or new.vlakno = '[]'::jsonb then
    new.vlakno := jsonb_build_array(jsonb_build_object('kdo', 'pisatel', 'kdy', coalesce(new.vytvoreno, now()), 'text', new.text));
  end if;
  return new;
end $$;
drop trigger if exists a_vlakno on aplikace.pripominka;
create trigger a_vlakno before insert on aplikace.pripominka for each row execute function aplikace.pripominka_vlakno_zaloz();

-- zpráva od aplikace může patřit k dotazu
drop function if exists aplikace.oznam_holici(int, text);
create or replace function aplikace.oznam_holici(p_holic int, p_text text, p_pripominka bigint default null)
returns void language plpgsql security definer set search_path to '' as $$
begin
  if p_holic is null or btrim(coalesce(p_text, '')) = '' then return; end if;
  if not exists (select 1 from analytika.holic h where h.id = p_holic and h.aktivni) then return; end if;
  insert into aplikace.zprava (od_email, od_holic_id, od_role, cil, komu_holic_id, text, email, firma_id, pripominka_id)
  values ('aplikace', null, 'aplikace', 'holic', p_holic, left(btrim(p_text), 2000), false, aplikace.firma_holice(p_holic), p_pripominka);
end $$;
revoke all on function aplikace.oznam_holici(int, text, bigint) from public, anon, authenticated;

-- ruční odeslání odpovědi adminem: připíše se do vlákna
create or replace function public.app_pripominka_odpovez(p_id bigint, p_text text)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare p aplikace.pripominka; t text := btrim(coalesce(p_text, ''));
begin
  if auth.uid() is null or analytika.moje_role() is distinct from 'admin' then raise exception 'Na dotazy k aplikaci odpovídá jen admin.' using errcode = '42501'; end if;
  if t = '' then raise exception 'Odpověď je prázdná.'; end if;
  if length(t) > 1500 then raise exception 'Odpověď je moc dlouhá (nejvýš 1500 znaků).'; end if;
  select * into p from aplikace.pripominka where id = p_id for update;
  if not found then raise exception 'Dotaz nenalezen.'; end if;
  update aplikace.pripominka set odpoved = t, odpoved_kdo = 'admin', odpoved_kdy = now(), navrh_odpovedi = null,
         vlakno = vlakno || jsonb_build_object('kdo', 'admin', 'kdy', now(), 'text', t),
         vyrizeno = case when navrh_reseni is null then now() else vyrizeno end where id = p_id;
  if p.holic_id is null then return jsonb_build_object('doruceno', false); end if;
  perform aplikace.oznam_holici(p.holic_id, 'Odpověď na tvůj dotaz „' || left(p.text, 200) || case when length(p.text) > 200 then '…' else '' end || '“: ' || t, p.id);
  return jsonb_build_object('doruceno', true);
end $$;
revoke all on function public.app_pripominka_odpovez(bigint, text) from public, anon;
grant execute on function public.app_pripominka_odpovez(bigint, text) to authenticated;

-- reakce pisatele na odpověď: připíše se do téhož záznamu, dotaz se otevře a úloha ho přečte znovu
create or replace function public.app_pripominka_reakce(p_id bigint, p_text text)
returns void language plpgsql security definer set search_path to '' as $$
declare p aplikace.pripominka; t text := btrim(coalesce(p_text, '')); ja int := analytika.muj_holic();
begin
  if auth.uid() is null or ja is null then raise exception 'Nejsi přihlášený jako holič.' using errcode = '42501'; end if;
  if t = '' then raise exception 'Nejdřív něco napiš.'; end if;
  if length(t) > 2000 then raise exception 'Text je moc dlouhý (nejvýš 2000 znaků).'; end if;
  select * into p from aplikace.pripominka where id = p_id for update;
  if not found or p.holic_id is distinct from ja then raise exception 'Tenhle dotaz není tvůj.' using errcode = '42501'; end if;
  if jsonb_array_length(p.vlakno) >= 40 then raise exception 'Tohle vlákno je už dlouhé. Napiš prosím nový dotaz.'; end if;
  update aplikace.pripominka set vlakno = vlakno || jsonb_build_object('kdo', 'pisatel', 'kdy', now(), 'text', t),
         vyrizeno = null, zpracovano = null, navrh_odpovedi = null where id = p_id;
end $$;
revoke all on function public.app_pripominka_reakce(bigint, text) from public, anon;
grant execute on function public.app_pripominka_reakce(bigint, text) to authenticated;

-- úloha: otevřené dotazy, které ještě nečetla (i znovu otevřené reakcí), s celým vláknem
drop function if exists aplikace.dotazy_nove();
create or replace function aplikace.dotazy_nove()
returns table (id bigint, vytvoreno timestamptz, role text, obrazovka text, jazyk text, zpusob text, dotaz text, pisatel_je_holic boolean, vlakno jsonb, dosavadni_reseni text)
language sql stable security definer set search_path to '' as $$
  select p.id, p.vytvoreno, p.role, p.obrazovka, p.jazyk, p.zpusob, p.text, p.holic_id is not null, p.vlakno, p.navrh_reseni
    from aplikace.pripominka p
   where p.zpracovano is null and p.vyrizeno is null
   order by p.id limit 50 $$;
revoke all on function aplikace.dotazy_nove() from public, anon, authenticated;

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
  if p.zpracovano is not null or p.vyrizeno is not null then return jsonb_build_object('ok', false, 'duvod', 'uz_zpracovano'); end if;
  update aplikace.pripominka set zpracovano = now(), druh = case when p_druh = 'reseni' or navrh_reseni is not null then 'reseni' else 'vysvetleni' end, navrh_odpovedi = o,
         navrh_reseni = case when p_druh <> 'reseni' then navrh_reseni when navrh_reseni is null then n else left(navrh_reseni || E'\n\nDoplnění po reakci pisatele: ' || n, 8000) end,
         reseni_stav = case when p_druh = 'reseni' then 'navrzeno' else reseni_stav end
   where id = p_id;
  return jsonb_build_object('ok', true);
end $$;
revoke all on function aplikace.dotaz_zpracuj(bigint, text, text, text) from public, anon, authenticated;

-- seznam pro admina vrací vlákno; Zprávy vracejí vazbu na dotaz
do $$
declare d text;
begin
  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace where ns.nspname = 'public' and p.proname = 'app_pripominky';
  if position('p.vlakno' in d) = 0 then
    if position('p.navrh_odpovedi, ' in d) = 0 then raise exception 'app_pripominky: místo nenalezeno'; end if;
    execute replace(d, 'p.navrh_odpovedi, ', 'p.vlakno, p.navrh_odpovedi, ');
  end if;
  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace where ns.nspname = 'public' and p.proname = 'app_zpravy';
  if position('z.pripominka_id' in d) = 0 then
    if position('z.text, z.od_email = e as moje,' in d) = 0 then raise exception 'app_zpravy: místo nenalezeno'; end if;
    execute replace(d, 'z.text, z.od_email = e as moje,', 'z.text, z.pripominka_id, z.od_email = e as moje,');
  end if;
end $$;
