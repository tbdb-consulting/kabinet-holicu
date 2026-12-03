-- Klouzavý plán 7 týdnů (Keksa 3. 12. 2026): rozpis se ukládá po týdnech místo po měsících.
-- Týden = pondělí (aplikace.tyden.od). Plán drží D týdnů dopředu (nastavení "tydnu", výchozí 7). Každý týden v den a čas
-- z nastavení ("genDen" 0 = pondělí … 4 = pátek, "genCas" 15:00, čas Praha) dokončený týden odpadne a přidá se další týden
-- jako návrh (stav 'navrh'). Návrh aplikace počítá z aktuálních přání a nastavení; schválením se rozpis týdne uloží (smeny)
-- a dál se automaticky nepřepočítává – mění se jen ručně (vrácení do úprav, uvolnění, převzetí bloku).
-- Doplnění týdnů hlídá pg_cron každých 15 minut (funkce je idempotentní, den a čas generování jde měnit v Nastavení).
-- Měsíční tabulka aplikace.rozpis a její funkce zůstávají kvůli zpětné kompatibilitě, aplikace je už nepoužívá.

create table aplikace.tyden (
  od date primary key check (extract(isodow from od) = 1),   -- pondělí týdne
  stav text not null default 'navrh' check (stav in ('navrh', 'schvaleno', 'zverejneno', 'vyuctovano')),
  upravy jsonb not null default '[]',           -- ruční úpravy návrhu [{kod,d,a,b,j}]
  smeny jsonb,                                  -- rozpis týdne uložený při schválení [{prov,kod,d,a,b,j}]
  pridano timestamptz not null default now(),   -- kdy týden přibyl do plánu (vygenerování)
  zmeneno timestamptz not null default now(), kdo text,
  schvalil text, schvaleno timestamptz, zverejnil text, zverejneno timestamptz
);
alter table aplikace.tyden enable row level security;
revoke all on aplikace.tyden from public, anon, authenticated;

create function aplikace.tyden_od(p date) returns date language sql immutable as $$ select date_trunc('week', p)::date $$;

-- parametry plánu z nastavení platného pro daný den
create function aplikace.plan_param(p date, out tydnu int, out gen_den int, out gen_cas time, out plan_od date)
language sql stable as $$
  select least(greatest(coalesce((n.data ->> 'tydnu')::int, 7), 1), 12),
         least(greatest(coalesce((n.data ->> 'genDen')::int, 4), 0), 6),
         coalesce(nullif(n.data ->> 'genCas', '')::time, '15:00'),
         coalesce(nullif(n.data ->> 'planOd', '')::date, '2026-12-07')
  from (select 1) x left join lateral (select data from aplikace.nastaveni where plati_od <= aplikace.mesic(p) order by plati_od desc limit 1) n on true
$$;

-- první (běžící) týden plánu: po dni a čase generování v tomto týdnu už je to příští týden
create function aplikace.prvni_tyden(p_ted timestamptz default now()) returns date
language plpgsql stable as $$
declare t timestamp := p_ted at time zone 'Europe/Prague'; po date := aplikace.tyden_od(t::date); pr record;
begin
  select * into pr from aplikace.plan_param(t::date);
  if t >= (po + pr.gen_den) + pr.gen_cas then po := po + 7; end if;
  return greatest(po, aplikace.tyden_od(pr.plan_od));
end $$;

-- doplní chybějící týdny plánu jako návrh (idempotentní; volá pg_cron i aplikace při načtení)
create function aplikace.doplnit_tydny() returns int
language plpgsql security definer set search_path = '' as $$
declare z date := aplikace.prvni_tyden(); n int := (aplikace.plan_param((now() at time zone 'Europe/Prague')::date)).tydnu; pridano int;
begin
  with nove as (
    insert into aplikace.tyden (od, kdo) select z + 7 * i, 'plán' from generate_series(0, n - 1) i
    on conflict (od) do nothing returning od)
  select count(*) into pridano from nove;
  if pridano > 0 then
    insert into aplikace.zmena (kdo, oblast, klic, po) values ('plán', 'tyden', z::text, to_jsonb(pridano));
  end if;
  return pridano;
end $$;

-- ===== čtení: týdny plánu (od běžícího týdne) =====
create function public.app_tydny()
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare z date; pr record;
begin
  perform analytika.over_pristup(array['admin', 'majitel', 'odpovedny']);
  perform aplikace.doplnit_tydny();
  z := aplikace.prvni_tyden();
  select * into pr from aplikace.plan_param((now() at time zone 'Europe/Prague')::date);
  return jsonb_build_object(
    'prvni', z, 'tydnu', pr.tydnu, 'genDen', pr.gen_den, 'genCas', to_char(pr.gen_cas, 'HH24:MI'),
    'tydny', (select coalesce(jsonb_agg(to_jsonb(t) order by t.od), '[]') from aplikace.tyden t where t.od >= z));
end $$;

-- ===== ruční úpravy návrhu týdne (admin, majitel) =====
create function public.app_uloz_upravy_tydne(p_od date, p_upravy jsonb) returns void
language plpgsql security definer set search_path = '' as $$
declare stare jsonb; st text;
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  if p_upravy is null or jsonb_typeof(p_upravy) <> 'array' or length(p_upravy::text) > 50000 then raise exception 'Chybné úpravy.'; end if;
  select t.upravy, t.stav into stare, st from aplikace.tyden t where t.od = p_od;
  if st is null then raise exception 'Týden % v plánu není.', p_od; end if;
  if st <> 'navrh' then raise exception 'Týden je schválený – nejdřív ho vrať do úprav.'; end if;
  if stare is not distinct from p_upravy then return; end if;
  update aplikace.tyden set upravy = p_upravy, kdo = aplikace.kdo(), zmeneno = now() where od = p_od;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'rozpis', p_od::text, stare, p_upravy);
end $$;

-- ===== stav týdne: navrh → schvaleno (uloží rozpis) → zverejneno → vyuctovano; navrh = vrátit do úprav =====
create function public.app_stav_tydne(p_od date, p_stav text, p_smeny jsonb default null) returns void
language plpgsql security definer set search_path = '' as $$
declare stary text;
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  if p_stav not in ('navrh', 'schvaleno', 'zverejneno', 'vyuctovano') then raise exception 'Neznámý stav.'; end if;
  select t.stav into stary from aplikace.tyden t where t.od = p_od;
  if stary is null then raise exception 'Týden % v plánu není.', p_od; end if;
  if p_stav = 'schvaleno' and (p_smeny is null or jsonb_typeof(p_smeny) <> 'array' or length(p_smeny::text) > 200000) then raise exception 'Ke schválení chybí rozpis.'; end if;
  if p_stav = 'zverejneno' and stary is distinct from 'schvaleno' then raise exception 'Zveřejnit jde jen schválený týden.'; end if;
  update aplikace.tyden set stav = p_stav, zmeneno = now(), kdo = aplikace.kdo(),
    smeny = case when p_stav = 'schvaleno' then p_smeny else smeny end,
    schvalil = case when p_stav = 'schvaleno' then aplikace.kdo() when p_stav = 'navrh' then null else schvalil end,
    schvaleno = case when p_stav = 'schvaleno' then now() when p_stav = 'navrh' then null else schvaleno end,
    zverejnil = case when p_stav = 'zverejneno' then aplikace.kdo() when p_stav = 'navrh' then null else zverejnil end,
    zverejneno = case when p_stav = 'zverejneno' then now() when p_stav = 'navrh' then null else zverejneno end
  where od = p_od;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'stav', p_od::text, to_jsonb(stary), to_jsonb(p_stav));
end $$;

-- ===== holič: své směny ve zveřejněných týdnech plánu =====
create function public.app_moje_tydny()
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare j text; v jsonb;
begin
  select u.jmeno into j from public.holic_ucet u where u.user_id = auth.uid() and u.stav = 'overeno' limit 1;
  if j is null then raise exception 'Nejsi přihlášený jako holič.' using errcode = '42501'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('od', t.od, 'smeny',
    (select coalesce(jsonb_agg(s), '[]') from jsonb_array_elements(t.smeny) s where s ->> 'j' = j)) order by t.od), '[]') into v
  from aplikace.tyden t where t.od >= aplikace.prvni_tyden() and t.stav in ('zverejneno', 'vyuctovano');
  return jsonb_build_object('jmeno', j, 'tydny', v);
end $$;

revoke all on function public.app_tydny(), public.app_uloz_upravy_tydne(date, jsonb), public.app_stav_tydne(date, text, jsonb),
  public.app_moje_tydny() from public, anon;
grant execute on function public.app_tydny(), public.app_uloz_upravy_tydne(date, jsonb), public.app_stav_tydne(date, text, jsonb),
  public.app_moje_tydny() to authenticated;
revoke all on function aplikace.tyden_od(date), aplikace.plan_param(date), aplikace.prvni_tyden(timestamptz), aplikace.doplnit_tydny()
  from public, anon, authenticated;

-- ===== automatické doplnění týdnů (každých 15 minut; den a čas generování se čte z Nastavení) =====
create extension if not exists pg_cron;
select cron.schedule('kabinet-doplnit-tydny', '*/15 * * * *', 'select aplikace.doplnit_tydny()');
select aplikace.doplnit_tydny();
