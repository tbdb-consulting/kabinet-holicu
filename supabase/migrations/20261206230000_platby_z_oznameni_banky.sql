-- Platby z oznámení banky (Keksa 6. 12. 2026): Air Bank posílá e-mail o příchozí platbě do vyhrazené schránky,
-- skript v té schránce ho každých 5 minut přečte a pošle sem. Volá se bez přihlášení, jen s tajným klíčem;
-- v databázi je uložený pouze otisk klíče. Platba se zapíše stejně jako z výpisu (párování podle variabilního symbolu).
-- Pojistka proti dvojímu zápisu, kdyby „Kód transakce“ z e-mailu nebyl stejný jako „Referenční číslo“ ve výpisu
-- (neověřeno): platba z druhého zdroje se spojí s už zapsanou podle data (± 1 den), částky a variabilního symbolu, vždy jedna k jedné.

alter table aplikace.platba drop constraint platba_zdroj_check;
alter table aplikace.platba add constraint platba_zdroj_check check (zdroj in ('rucne', 'vypis', 'banka'));
alter table aplikace.platba add column if not exists par_id text unique;   -- číslo téže platby z druhého zdroje (výpis ↔ oznámení)

create table aplikace.banka_prijem (
  id             int primary key default 1 check (id = 1),
  klic_otisk     text,            -- sha256 tajného klíče skriptu; null = příjem vypnutý
  klic_kdy       timestamptz,
  posledni_beh   timestamptz,     -- kdy se skript naposledy ozval (i bez platby)
  posledni_platba timestamptz,    -- kdy naposledy poslal aspoň jedno oznámení
  neprectenych   int not null default 0,   -- kolik e-mailů z banky skript při posledním běhu nedokázal přečíst
  posledni_chyba timestamptz
);
insert into aplikace.banka_prijem (id) values (1);
alter table aplikace.banka_prijem enable row level security;

-- admin: vytvoří nový klíč pro skript (starý tím přestane platit) a vrátí ho – ukáže se jen jednou
create or replace function public.app_banka_novy_klic() returns text
language plpgsql security definer set search_path = '' as $$
declare k text := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
begin
  perform analytika.over_pristup(array['admin']);
  update aplikace.banka_prijem set klic_otisk = encode(sha256(convert_to(k, 'UTF8')), 'hex'), klic_kdy = now() where id = 1;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'banka_klic', '1', null, to_jsonb('nový klíč'::text));
  return k;
end $$;

create or replace function public.app_banka_stav() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  return (select jsonb_build_object('klic', b.klic_otisk is not null, 'klic_kdy', b.klic_kdy, 'beh', b.posledni_beh, 'platba', b.posledni_platba,
            'neprectenych', b.neprectenych, 'chyba', b.posledni_chyba, 'ted', now()) from aplikace.banka_prijem b where b.id = 1);
end $$;

-- skript schránky: [{kod, datum, castka, vs, zprava, protiucet}]; prázdné pole = jen ohlášení, že skript běží
create or replace function public.app_platby_z_banky(p_klic text, p_platby jsonb default '[]', p_neprectenych int default 0) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare r jsonb; nov int := 0; spar int := 0; dup int := 0; presk int := 0; hid int; v text; zid text; d date; c numeric; pid bigint; otisk text;
begin
  select klic_otisk into otisk from aplikace.banka_prijem where id = 1;
  if otisk is null or p_klic is null or length(p_klic) < 32 or encode(sha256(convert_to(p_klic, 'UTF8')), 'hex') <> otisk then
    raise exception 'Neplatný klíč.' using errcode = '42501';
  end if;
  if p_platby is null or jsonb_typeof(p_platby) <> 'array' or jsonb_array_length(p_platby) > 200 then raise exception 'Chybná data.'; end if;
  for r in select * from jsonb_array_elements(p_platby) loop
    begin
      c := (r->>'castka')::numeric; d := (r->>'datum')::date;
    exception when others then c := null; d := null; end;
    if coalesce(c, 0) <= 0 or d is null or coalesce(r->>'kod', '') !~ '^\d{6,30}$' then presk := presk + 1; continue; end if;
    zid := 'airbank:' || (r->>'kod');
    if exists (select 1 from aplikace.platba where zdroj_id = zid or par_id = zid) then dup := dup + 1; continue; end if;
    v := nullif(ltrim(regexp_replace(coalesce(r->>'vs', ''), '\D', '', 'g'), '0'), '');
    -- táž platba už nahraná z výpisu pod jiným číslem
    select b.id into pid from aplikace.platba b
     where b.zdroj = 'vypis' and b.par_id is null and b.castka = c and b.vs is not distinct from v and abs(b.datum - d) <= 1
     order by abs(b.datum - d), b.id limit 1;
    if pid is not null then update aplikace.platba set par_id = zid where id = pid; dup := dup + 1; continue; end if;
    hid := null;
    select h.id into hid from analytika.holic h where h.vs = v;
    insert into aplikace.platba (holic_id, datum, castka, vs, zprava, protiucet, zdroj, zdroj_id, kdo)
      values (hid, d, c, v, left(r->>'zprava', 200), left(r->>'protiucet', 60), 'banka', zid, 'banka (oznámení)');
    nov := nov + 1; if hid is not null then spar := spar + 1; end if;
  end loop;
  update aplikace.banka_prijem set posledni_beh = now(),
    posledni_platba = case when jsonb_array_length(p_platby) > 0 then now() else posledni_platba end,
    neprectenych = greatest(coalesce(p_neprectenych, 0), 0),
    posledni_chyba = case when coalesce(p_neprectenych, 0) > 0 then now() else posledni_chyba end
  where id = 1;
  return jsonb_build_object('novych', nov, 'sparovanych', spar, 'duplicit', dup, 'preskoceno', presk);
end $$;

-- import z výpisu: nově pozná i platbu, která už přišla oznámením z banky pod jiným číslem
create or replace function public.app_import_plateb(p_radky jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare r jsonb; nov int := 0; spar int := 0; dup int := 0; presk int := 0; hid int; v text; pid bigint;
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  if p_radky is null or jsonb_typeof(p_radky) <> 'array' or jsonb_array_length(p_radky) > 5000 then raise exception 'Chybná data výpisu.'; end if;
  for r in select * from jsonb_array_elements(p_radky) loop
    if coalesce((r->>'castka')::numeric, 0) <= 0 or nullif(r->>'id', '') is null or nullif(r->>'datum', '') is null then presk := presk + 1; continue; end if;
    if exists (select 1 from aplikace.platba where zdroj_id = r->>'id' or par_id = r->>'id') then dup := dup + 1; continue; end if;
    v := nullif(ltrim(regexp_replace(coalesce(r->>'vs', ''), '\D', '', 'g'), '0'), '');
    select b.id into pid from aplikace.platba b
     where b.zdroj = 'banka' and b.par_id is null and b.castka = (r->>'castka')::numeric and b.vs is not distinct from v
       and abs(b.datum - (r->>'datum')::date) <= 1
     order by abs(b.datum - (r->>'datum')::date), b.id limit 1;
    if pid is not null then update aplikace.platba set par_id = r->>'id' where id = pid; dup := dup + 1; continue; end if;
    hid := null;
    select h.id into hid from analytika.holic h where h.vs = v;
    insert into aplikace.platba (holic_id, datum, castka, vs, zprava, protiucet, zdroj, zdroj_id)
      values (hid, (r->>'datum')::date, (r->>'castka')::numeric, v, left(r->>'zprava', 200), left(r->>'protiucet', 60), 'vypis', r->>'id');
    nov := nov + 1; if hid is not null then spar := spar + 1; end if;
  end loop;
  return jsonb_build_object('novych', nov, 'sparovanych', spar, 'duplicit', dup, 'preskoceno', presk);
end $$;

revoke all on function public.app_banka_novy_klic(), public.app_banka_stav(), public.app_platby_z_banky(text, jsonb, int), public.app_import_plateb(jsonb) from public, anon;
grant execute on function public.app_banka_novy_klic(), public.app_banka_stav(), public.app_import_plateb(jsonb) to authenticated;
grant execute on function public.app_platby_z_banky(text, jsonb, int) to anon, authenticated;
