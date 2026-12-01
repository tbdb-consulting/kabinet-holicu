-- Krok 6 sjednocení (Keksa 1. 12. 2026): ukládání aplikace do databáze.
-- Nastavení platí od zvoleného měsíce s historií verzí (pro vyúčtování se dá dohledat ceník daného měsíce).
-- Údaje u holičů (děti od–do, nováček, ruční přednost a úroveň), rozpis měsíce s ručními úpravami a stavem cyklu, záznam změn.
-- Práva podle analytika.pravo: nastavení a přednost mění admin a majitel, režim křesel i odpovědný (pověřený provozní),
-- rozpis mění admin a majitel; holič vidí jen své směny ze zveřejněného rozpisu.
-- Schéma aplikace není vystavené přes API – přístup jen přes funkce public.app_*.

create schema if not exists aplikace;
revoke all on schema aplikace from public, anon, authenticated;

create table aplikace.nastaveni (
  plati_od date primary key check (extract(day from plati_od) = 1),   -- první den měsíce, od kterého verze platí
  data jsonb not null,
  kdo text not null,
  kdy timestamptz not null default now()
);
create table aplikace.osoba (
  jmeno text primary key,
  data jsonb not null default '{}',
  kdo text, kdy timestamptz not null default now()
);
create table aplikace.rozpis (
  mesic date primary key check (extract(day from mesic) = 1),
  stav text not null default 'priprava' check (stav in ('priprava', 'prani', 'rozdeleni', 'kontrola', 'schvaleno', 'zverejneno', 'vyuctovano')),
  upravy jsonb not null default '[]',
  smeny jsonb,                                  -- výsledný rozpis uložený při schválení [{prov,kod,d,a,b,j}]
  zmeneno timestamptz not null default now(), kdo text,
  schvalil text, schvaleno timestamptz, zverejnil text, zverejneno timestamptz
);
create table aplikace.zmena (
  id bigserial primary key,
  kdy timestamptz not null default now(),
  kdo text not null,
  oblast text not null,                         -- nastaveni / kresla / osoba / rozpis / stav
  klic text,
  pred jsonb, po jsonb
);
alter table aplikace.nastaveni enable row level security;
alter table aplikace.osoba enable row level security;
alter table aplikace.rozpis enable row level security;
alter table aplikace.zmena enable row level security;
revoke all on all tables in schema aplikace from public, anon, authenticated;

create function aplikace.kdo() returns text language sql stable as $$ select coalesce(lower(auth.jwt() ->> 'email'), 'databáze') $$;
create function aplikace.mesic(p date) returns date language sql immutable as $$ select date_trunc('month', p)::date $$;

-- ===== čtení: vše pro aplikaci na daný měsíc =====
create function public.app_nacti(p_mesic date)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare m date := aplikace.mesic(p_mesic); r text := analytika.moje_role(); v jsonb;
begin
  perform analytika.over_pristup(array['admin', 'majitel', 'odpovedny']);
  select jsonb_build_object(
    'role', r,
    'mesic', m,
    'nastaveni', (select jsonb_build_object('plati_od', n.plati_od, 'data', n.data, 'kdo', n.kdo, 'kdy', n.kdy)
                  from aplikace.nastaveni n where n.plati_od <= m order by n.plati_od desc limit 1),
    'verze', (select coalesce(jsonb_agg(jsonb_build_object('plati_od', n.plati_od, 'kdo', n.kdo, 'kdy', n.kdy) order by n.plati_od desc), '[]') from aplikace.nastaveni n),
    'osoby', (select coalesce(jsonb_object_agg(o.jmeno, o.data), '{}') from aplikace.osoba o),
    'rozpis', (select to_jsonb(z) - 'smeny' from aplikace.rozpis z where z.mesic = m)
  ) into v;
  return v;
end $$;

-- ===== nastavení: verze od měsíce (admin, majitel) =====
create function public.app_uloz_nastaveni(p_od date, p_data jsonb) returns void
language plpgsql security definer set search_path = '' as $$
declare m date := aplikace.mesic(p_od); stare jsonb;
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  if p_data is null or jsonb_typeof(p_data) <> 'object' or length(p_data::text) > 50000 then raise exception 'Chybné nastavení.'; end if;
  select n.data into stare from aplikace.nastaveni n where n.plati_od = m;
  if stare is not distinct from p_data then return; end if;
  insert into aplikace.nastaveni (plati_od, data, kdo) values (m, p_data, aplikace.kdo())
  on conflict (plati_od) do update set data = excluded.data, kdo = excluded.kdo, kdy = now();
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'nastaveni', m::text, stare, p_data);
end $$;

-- ===== křesla: režim a výhradní holič (admin, majitel, odpovědný) – mění jen část "kresla" ve verzi od měsíce =====
create function public.app_uloz_kresla(p_od date, p_kresla jsonb) returns void
language plpgsql security definer set search_path = '' as $$
declare m date := aplikace.mesic(p_od); zaklad jsonb; stare jsonb;
begin
  perform analytika.over_pristup(array['admin', 'majitel', 'odpovedny']);
  if p_kresla is null or jsonb_typeof(p_kresla) <> 'array' or length(p_kresla::text) > 10000 then raise exception 'Chybná křesla.'; end if;
  select n.data into zaklad from aplikace.nastaveni n where n.plati_od <= m order by n.plati_od desc limit 1;
  stare := zaklad -> 'kresla';
  if stare is not distinct from p_kresla then return; end if;
  insert into aplikace.nastaveni (plati_od, data, kdo) values (m, coalesce(zaklad, '{}') || jsonb_build_object('kresla', p_kresla), aplikace.kdo())
  on conflict (plati_od) do update set data = aplikace.nastaveni.data || jsonb_build_object('kresla', p_kresla), kdo = excluded.kdo, kdy = now();
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'kresla', m::text, stare, p_kresla);
end $$;

-- ===== údaje u holiče pro přednost (admin, majitel) =====
create function public.app_uloz_osobu(p_jmeno text, p_data jsonb) returns void
language plpgsql security definer set search_path = '' as $$
declare stare jsonb;
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  if p_jmeno is null or length(p_jmeno) > 60 or p_data is null or jsonb_typeof(p_data) <> 'object' or length(p_data::text) > 2000 then raise exception 'Chybné údaje.'; end if;
  select o.data into stare from aplikace.osoba o where o.jmeno = p_jmeno;
  if stare is not distinct from p_data then return; end if;
  insert into aplikace.osoba (jmeno, data, kdo) values (p_jmeno, p_data, aplikace.kdo())
  on conflict (jmeno) do update set data = excluded.data, kdo = excluded.kdo, kdy = now();
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'osoba', p_jmeno, stare, p_data);
end $$;

-- ===== rozpis: ruční úpravy a stav cyklu (admin, majitel) =====
create function public.app_uloz_upravy(p_mesic date, p_upravy jsonb) returns void
language plpgsql security definer set search_path = '' as $$
declare m date := aplikace.mesic(p_mesic); stare jsonb; st text;
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  if p_upravy is null or jsonb_typeof(p_upravy) <> 'array' or length(p_upravy::text) > 50000 then raise exception 'Chybné úpravy.'; end if;
  select z.upravy, z.stav into stare, st from aplikace.rozpis z where z.mesic = m;
  if st in ('schvaleno', 'zverejneno', 'vyuctovano') then raise exception 'Rozpis je schválený – nejdřív ho vrať ke kontrole.'; end if;
  if stare is not distinct from p_upravy then return; end if;
  insert into aplikace.rozpis (mesic, stav, upravy, kdo) values (m, 'kontrola', p_upravy, aplikace.kdo())
  on conflict (mesic) do update set upravy = excluded.upravy, kdo = excluded.kdo, zmeneno = now();
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'rozpis', m::text, stare, p_upravy);
end $$;

create function public.app_stav_rozpisu(p_mesic date, p_stav text, p_smeny jsonb default null) returns void
language plpgsql security definer set search_path = '' as $$
declare m date := aplikace.mesic(p_mesic); stary text;
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  if p_stav not in ('kontrola', 'schvaleno', 'zverejneno', 'vyuctovano') then raise exception 'Neznámý stav.'; end if;
  if p_stav = 'schvaleno' and (p_smeny is null or jsonb_typeof(p_smeny) <> 'array' or length(p_smeny::text) > 200000) then raise exception 'Ke schválení chybí rozpis.'; end if;
  select z.stav into stary from aplikace.rozpis z where z.mesic = m;
  if p_stav = 'zverejneno' and stary is distinct from 'schvaleno' then raise exception 'Zveřejnit jde jen schválený rozpis.'; end if;
  insert into aplikace.rozpis (mesic, stav, kdo) values (m, p_stav, aplikace.kdo()) on conflict (mesic) do nothing;
  update aplikace.rozpis set stav = p_stav, zmeneno = now(), kdo = aplikace.kdo(),
    smeny = case when p_stav = 'schvaleno' then p_smeny when p_stav = 'kontrola' then null else smeny end,
    schvalil = case when p_stav = 'schvaleno' then aplikace.kdo() when p_stav = 'kontrola' then null else schvalil end,
    schvaleno = case when p_stav = 'schvaleno' then now() when p_stav = 'kontrola' then null else schvaleno end,
    zverejnil = case when p_stav = 'zverejneno' then aplikace.kdo() when p_stav = 'kontrola' then null else zverejnil end,
    zverejneno = case when p_stav = 'zverejneno' then now() when p_stav = 'kontrola' then null else zverejneno end
  where mesic = m;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'stav', m::text, to_jsonb(stary), to_jsonb(p_stav));
end $$;

-- ===== holič: jen své směny ze zveřejněného rozpisu =====
create function public.app_muj_rozpis(p_mesic date)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare m date := aplikace.mesic(p_mesic); j text; v jsonb;
begin
  select u.jmeno into j from public.holic_ucet u where u.user_id = auth.uid() and u.stav = 'overeno' limit 1;
  if j is null then raise exception 'Nejsi přihlášený jako holič.' using errcode = '42501'; end if;
  select coalesce(jsonb_agg(s), '[]') into v from aplikace.rozpis z, jsonb_array_elements(z.smeny) s
  where z.mesic = m and z.stav in ('zverejneno', 'vyuctovano') and s ->> 'j' = j;
  return jsonb_build_object('jmeno', j, 'mesic', m, 'smeny', v);
end $$;

-- ===== záznam změn (admin, majitel) =====
create function public.app_zmeny(p_limit int default 50)
returns table (kdy timestamptz, kdo text, oblast text, klic text, pred jsonb, po jsonb)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  return query select z.kdy, z.kdo, z.oblast, z.klic, z.pred, z.po from aplikace.zmena z order by z.id desc limit least(greatest(p_limit, 1), 500);
end $$;

revoke all on function public.app_nacti(date), public.app_uloz_nastaveni(date, jsonb), public.app_uloz_kresla(date, jsonb),
  public.app_uloz_osobu(text, jsonb), public.app_uloz_upravy(date, jsonb), public.app_stav_rozpisu(date, text, jsonb),
  public.app_muj_rozpis(date), public.app_zmeny(int) from public, anon;
grant execute on function public.app_nacti(date), public.app_uloz_nastaveni(date, jsonb), public.app_uloz_kresla(date, jsonb),
  public.app_uloz_osobu(text, jsonb), public.app_uloz_upravy(date, jsonb), public.app_stav_rozpisu(date, text, jsonb),
  public.app_muj_rozpis(date), public.app_zmeny(int) to authenticated;
revoke all on function aplikace.kdo(), aplikace.mesic(date) from public, anon, authenticated;

-- práva v tabulce práv: rozpis – odpovědný vidí (mění jen admin a majitel); nastavení – odpovědný jen režim křesel
update analytika.pravo set poznamka = 'odpovědný: jen režim křesel (app_uloz_kresla); ceník – potvrdit' where oblast = 'Nastavení';
