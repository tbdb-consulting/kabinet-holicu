-- Fáze 3 až po připojení franšíz (rozhodnutí Keksy 9. 12. 2026):
-- firmy a adresy provozoven podle webu kabinetholicu.cz, příznak zkušebního holiče, vypínač fáze 3 po firmách
-- (vypnuto / zkusebne / ostre) místo faze3_volby.ostra a části „zakaznici“ v přepínači vzhledu, kontrolní seznam spuštění.

insert into aplikace.zmena (kdo, oblast, klic, pred, po)
select 'migrace', 'firmy', 'faze3_firmy', jsonb_build_object('firma', (select jsonb_agg(to_jsonb(f)) from analytika.firma f), 'provozovna', (select jsonb_agg(to_jsonb(p)) from analytika.provozovna p)), to_jsonb('názvy firem a adresy provozoven z webu'::text);

update analytika.firma set nazev = 'Kabinet holičů Masna' where nazev = 'Masna (franšíza)';
update analytika.firma set nazev = 'Kabinet holičů Naproti' where nazev = 'Kabinet Naproti (franšíza)';
update analytika.provozovna set adresa = 'Kotlářská 258/19, 602 00 Brno' where nazev in ('Old Place', 'Zverimex') and adresa is null;
update analytika.provozovna set adresa = 'Tučkova 19, 602 00 Brno' where nazev = 'Masna' and adresa is null;
update analytika.provozovna set adresa = 'Kotlářská 6, 602 00 Brno' where nazev = 'Kabinet Naproti' and adresa is null;

-- Zkušební holič: stejný řádek jako skutečný, ale nevystavuje se mu nájem, skuteční holiči ho nevidí mezi adresáty zpráv
-- a části fáze 3 vidí už ve stavu „zkusebne“.
alter table analytika.holic add column if not exists zkusebni boolean not null default false;
update analytika.holic set zkusebni = true where jmeno like 'TESTOVACI HOLIC%' and not zkusebni;
update aplikace.faze3_volby set zkusebni_holici = coalesce((select array_agg(h.id order by h.id) from analytika.holic h where h.zkusebni), '{}') where id = 1;

create table if not exists aplikace.faze3_firma (
  firma_id int primary key references analytika.firma(id),
  stav text not null default 'vypnuto' check (stav in ('vypnuto', 'zkusebne', 'ostre')),
  kdy timestamptz not null default now(), kdo text);
alter table aplikace.faze3_firma enable row level security;
insert into aplikace.faze3_firma (firma_id, stav) select f.id, case when f.id = (select min(id) from analytika.firma) then 'zkusebne' else 'vypnuto' end from analytika.firma f on conflict do nothing;
alter table aplikace.faze3_volby add column if not exists kontrola jsonb not null default '{}'::jsonb;

create or replace function aplikace.faze3_stav(p_holic_id int) returns text language sql stable security definer set search_path to '' as $$
  select coalesce((select f.stav from analytika.holic h join aplikace.faze3_firma f on f.firma_id = h.firma_id where h.id = p_holic_id), 'vypnuto') $$;
revoke all on function aplikace.faze3_stav(int) from public, anon, authenticated;

-- Část „zakaznici“ už neurčuje přepínač vzhledu, ale stav fáze 3 firmy holiče.
create or replace function aplikace.vzhled_data() returns jsonb language sql stable security definer set search_path to '' as $$
  select coalesce((select v.data from aplikace.vzhled_volby v), '{}'::jsonb)
      || jsonb_build_object('zakaznici', jsonb_build_object('rezim', 'vybrani', 'holici',
           coalesce((select jsonb_agg(h.id order by h.id) from analytika.holic h join aplikace.faze3_firma f on f.firma_id = h.firma_id
                      where h.aktivni and (f.stav = 'ostre' or (f.stav = 'zkusebne' and h.zkusebni))), '[]'::jsonb))) $$;

do $$ declare d text; n text;
begin
  -- přepínač vzhledu: část „zakaznici“ se už neukládá
  d := pg_get_functiondef('public.app_vzhled_volby(jsonb)'::regprocedure);
  n := replace(replace(d, 'array[''vzhled'', ''prijmy'', ''zakaznici'']', 'array[''vzhled'', ''prijmy'']'), 'return n;', 'return aplikace.vzhled_data();');
  if n = d and position('return aplikace.vzhled_data();' in d) = 0 then raise exception 'app_vzhled_volby: místo pro úpravu jsem nenašel'; end if;
  execute n;
  -- předpis nájmu: zkušebním holičům se nevystavuje
  d := pg_get_functiondef('aplikace.predpis_vypocet(date)'::regprocedure);
  n := replace(d, 'h.id = x.hid and h.aktivni', 'h.id = x.hid and h.aktivni and not h.zkusebni');
  if position('not h.zkusebni' in n) = 0 then raise exception 'predpis_vypocet: místo pro úpravu jsem nenašel'; end if;
  execute n;
  -- zprávy: zkušební holiče mezi adresáty vidí jen admin a zkušební holiči; hromadný e-mail „všem“ jim nejde
  d := pg_get_functiondef('public.app_zpravy(boolean)'::regprocedure);
  n := replace(d, 'where x.aktivni and x.id is distinct from hid)', 'where x.aktivni and x.id is distinct from hid and (not x.zkusebni or r = ''admin'' or coalesce((select q.zkusebni from analytika.holic q where q.id = hid), false)))');
  if position('not x.zkusebni' in n) = 0 then raise exception 'app_zpravy: místo pro úpravu jsem nenašel'; end if;
  execute n;
  d := pg_get_functiondef('aplikace.zprava_do_fronty()'::regprocedure);
  n := replace(d, 'new.cil = ''vsichni'' and h.aktivni', 'new.cil = ''vsichni'' and h.aktivni and not h.zkusebni');
  if position('not h.zkusebni' in n) = 0 then raise exception 'zprava_do_fronty: místo pro úpravu jsem nenašel'; end if;
  execute n;
  -- pojistka e-mailů: rozhoduje stav fáze 3 firmy holiče
  d := pg_get_functiondef('aplikace.email_zakaznik_pojistka()'::regprocedure);
  n := replace(d, 'elsif not coalesce((select ostra from aplikace.faze3_volby where id = 1), false) then', 'elsif aplikace.faze3_stav(new.holic_id) is distinct from ''ostre'' then');
  if position('faze3_stav' in n) = 0 then raise exception 'pojistka: místo pro úpravu jsem nenašel'; end if;
  execute n;
  -- objednání: skuteční holiči jen z firem ve stavu „ostre“, zkušební ve stavu „zkusebne“ nebo „ostre“
  d := pg_get_functiondef('public.strih_objednani(boolean)'::regprocedure);
  n := replace(replace(d, 'if not zk and not coalesce(v.ostra, false) then', 'if not zk and not exists (select 1 from aplikace.faze3_firma f where f.stav = ''ostre'') then'),
               '(h.id = any(v.zkusebni_holici)) = zk', 'h.zkusebni = zk and aplikace.faze3_stav(h.id) in (''ostre'', case when zk then ''zkusebne'' end)');
  if position('faze3_stav' in n) = 0 or position('v.ostra' in n) > 0 then raise exception 'strih_objednani: místo pro úpravu jsem nenašel'; end if;
  execute n;
  d := pg_get_functiondef('public.strih_objednej(integer,timestamp without time zone,text,text,text,boolean)'::regprocedure);
  n := replace(replace(d, 'if not zk and not coalesce(v.ostra, false) then return jsonb_build_object(''ok'', false, ''duvod'', ''vypnuto''); end if;', ''),
               '(h.id = any(v.zkusebni_holici)) = zk) then return jsonb_build_object(''ok'', false, ''duvod'', ''udaje'')',
               'h.zkusebni = zk and aplikace.faze3_stav(h.id) in (''ostre'', case when zk then ''zkusebne'' end)) then return jsonb_build_object(''ok'', false, ''duvod'', ''vypnuto'')');
  if position('faze3_stav' in n) = 0 or position('v.ostra' in n) > 0 then raise exception 'strih_objednej: místo pro úpravu jsem nenašel'; end if;
  execute n;
  -- obrazovka Zkušební fáze 3: stavy firem a kontrolní seznam
  d := pg_get_functiondef('public.app_faze3(integer,boolean)'::regprocedure);
  n := replace(d, 'return jsonb_build_object(''ostra'', v.ostra,', 'return jsonb_build_object(''ostra'', exists (select 1 from aplikace.faze3_firma where stav = ''ostre''), ''kontrola'', coalesce(v.kontrola, ''{}''::jsonb),
    ''firmy'', (select jsonb_agg(jsonb_build_object(''id'', f.id, ''nazev'', f.nazev, ''stav'', coalesce(s.stav, ''vypnuto''),
        ''holicu'', (select count(*) from analytika.holic h where h.firma_id = f.id and h.aktivni and not h.zkusebni),
        ''kresel'', (select count(*) from analytika.kreslo k join analytika.provozovna p on p.id = k.provozovna_id where p.firma_id = f.id and k.aktivni)) order by f.id)
      from analytika.firma f left join aplikace.faze3_firma s on s.firma_id = f.id),');
  if position('''firmy''' in n) = 0 then raise exception 'app_faze3: místo pro úpravu jsem nenašel'; end if;
  execute n;
end $$;

-- Nastavení fáze 3 (jen admin): kontrolní seznam a stav firmy. „ostre“ jde zapnout, až je seznam celý splněný
-- a firma má v aplikaci holiče i křesla.
create or replace function public.app_faze3_nastav(p_firma_id int default null, p_stav text default null, p_kontrola jsonb default null) returns void language plpgsql security definer set search_path to '' as $$
declare k jsonb; klice text[] := array['fransizy', 'email', 'reservanto', 'pripomenuti'];
begin
  perform analytika.over_pristup(array['admin']);
  if p_kontrola is not null then
    update aplikace.faze3_volby set kontrola = (select jsonb_object_agg(x, coalesce((p_kontrola ->> x)::boolean, false)) from unnest(klice) x), kdy = now(), kdo = aplikace.kdo() where id = 1;
  end if;
  if p_firma_id is not null then
    if p_stav is null or p_stav not in ('vypnuto', 'zkusebne', 'ostre') then raise exception 'Neznámý stav fáze 3.'; end if;
    if not exists (select 1 from analytika.firma f where f.id = p_firma_id) then raise exception 'Firmu jsem nenašel.'; end if;
    if p_stav = 'ostre' then
      select kontrola into k from aplikace.faze3_volby where id = 1;
      if exists (select 1 from unnest(klice) x where not coalesce((k ->> x)::boolean, false)) then raise exception 'Fázi 3 jde zapnout ostře, až bude celý kontrolní seznam splněný.'; end if;
      if not exists (select 1 from analytika.holic h where h.firma_id = p_firma_id and h.aktivni and not h.zkusebni)
         or not exists (select 1 from analytika.kreslo c join analytika.provozovna p on p.id = c.provozovna_id where p.firma_id = p_firma_id and c.aktivni) then
        raise exception 'Firma zatím nemá v aplikaci holiče nebo křesla.';
      end if;
    end if;
    insert into aplikace.faze3_firma (firma_id, stav, kdo) values (p_firma_id, p_stav, aplikace.kdo())
      on conflict (firma_id) do update set stav = excluded.stav, kdy = now(), kdo = excluded.kdo;
  end if;
end $$;
revoke all on function public.app_faze3_nastav(int, text, jsonb) from public, anon;
grant execute on function public.app_faze3_nastav(int, text, jsonb) to authenticated;
