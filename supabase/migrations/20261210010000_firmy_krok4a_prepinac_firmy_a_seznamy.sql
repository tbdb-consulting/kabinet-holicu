-- Oddělení dat podle firem, krok 4a (Keksa 9. 12. 2026): přepínač firmy a seznamy holičů a křesel jen za firmu.
-- 1) Holič může pracovat i v další firmě (dalsi_firmy). Oprava kroku 3: holič vedený u firmy bez křesel má týdny
--    té firmy, kde opravdu stříhá (aplikace.firma_holice).
-- 2) Admin si vybírá firmu, se kterou pracuje; majitel Kabinetu smí vybrat franšízu, u které to admin povolil.
-- 3) Správa vidí holiče, křesla, rozhodnutí o nájmu, předpisy, příjmy a pohyby směn jen své firmy a do cizí nezasáhne.

insert into aplikace.zmena (kdo, oblast, klic, pred, po)
select 'migrace', 'firmy', 'krok4a_holic_dalsi_firmy', (select jsonb_agg(jsonb_build_object('id', h.id, 'firma_id', h.firma_id, 'provozovna_id', h.provozovna_id)) from analytika.holic h where h.firma_id <> 1),
       to_jsonb('holič jiné firmy se směnami na křeslech firmy 1 dostal dalsi_firmy = {1}'::text);

alter table analytika.holic add column if not exists dalsi_firmy int[] not null default '{}';
update analytika.holic h set dalsi_firmy = (select array_agg(distinct s.firma_id) from aplikace.smena s where s.holic_id = h.id and s.firma_id <> h.firma_id)
 where exists (select 1 from aplikace.smena s where s.holic_id = h.id and s.firma_id <> h.firma_id);
alter table analytika.firma add column if not exists kabinet_vidi boolean not null default false;

create table if not exists aplikace.firma_volba (email text primary key, firma_id int not null references analytika.firma(id), kdy timestamptz not null default now());
alter table aplikace.firma_volba enable row level security;

-- Firma, v jejímž rozpisu holič je: jeho firma, pokud má křesla; jinak první další firma s křesly.
create or replace function aplikace.firma_holice(p_hid int) returns int language sql stable security definer set search_path to '' as $$
  select coalesce(
    (select x.f from analytika.holic h cross join lateral unnest(array[h.firma_id] || h.dalsi_firmy) with ordinality x(f, i)
      where h.id = p_hid and exists (select 1 from analytika.kreslo k join analytika.provozovna pv on pv.id = k.provozovna_id where pv.firma_id = x.f and k.aktivni)
      order by x.i limit 1),
    (select h.firma_id from analytika.holic h where h.id = p_hid), 1) $$;
revoke all on function aplikace.firma_holice(int) from public, anon, authenticated;

-- Firma, se kterou přihlášený právě pracuje.
create or replace function aplikace.firma_ted() returns int language sql stable security definer set search_path to '' as $$
  with j as (select analytika.moje_role() r, analytika.moje_firma() f, lower(auth.jwt() ->> 'email') e)
  select case
    when j.r = 'admin' then coalesce((select v.firma_id from aplikace.firma_volba v where v.email = j.e), j.f, 1)
    when j.r = 'majitel' and j.f = 1 then coalesce((select v.firma_id from aplikace.firma_volba v join analytika.firma f on f.id = v.firma_id and (f.id = 1 or f.kabinet_vidi) where v.email = j.e), 1)
    else coalesce(j.f, 1) end from j $$;

create or replace function aplikace.vidim_holice(p_hid int) returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from analytika.holic h where h.id = p_hid and (h.firma_id = aplikace.firma_ted() or aplikace.firma_ted() = any(h.dalsi_firmy))) $$;
revoke all on function aplikace.vidim_holice(int) from public, anon, authenticated;

create or replace function aplikace.firmy_na_vyber() returns jsonb language sql stable security definer set search_path to '' as $$
  select case
    when analytika.moje_role() = 'admin' then (select jsonb_agg(jsonb_build_object('id', f.id, 'nazev', f.nazev) order by f.id) from analytika.firma f)
    when analytika.moje_role() = 'majitel' and analytika.moje_firma() = 1 and exists (select 1 from analytika.firma f where f.kabinet_vidi)
      then (select jsonb_agg(jsonb_build_object('id', f.id, 'nazev', f.nazev) order by f.id) from analytika.firma f where f.id = 1 or f.kabinet_vidi) end $$;
revoke all on function aplikace.firmy_na_vyber() from public, anon, authenticated;

create or replace function public.app_firma_vyber(p_firma_id int) returns void language plpgsql security definer set search_path to '' as $$
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  if not exists (select 1 from jsonb_array_elements(coalesce(aplikace.firmy_na_vyber(), '[]'::jsonb)) x where (x ->> 'id')::int = p_firma_id) then
    raise exception 'Tuhle firmu vybrat nemůžeš.' using errcode = '42501';
  end if;
  insert into aplikace.firma_volba (email, firma_id) values (lower(auth.jwt() ->> 'email'), p_firma_id)
    on conflict (email) do update set firma_id = excluded.firma_id, kdy = now();
end $$;
revoke all on function public.app_firma_vyber(int) from public, anon;
grant execute on function public.app_firma_vyber(int) to authenticated;

create or replace function public.app_firma_sdileni(p_firma_id int, p_kabinet_vidi boolean) returns void language plpgsql security definer set search_path to '' as $$
declare stare boolean;
begin
  perform analytika.over_pristup(array['admin']);
  select f.kabinet_vidi into stare from analytika.firma f where f.id = p_firma_id and f.id <> 1;
  if stare is null then raise exception 'Firmu jsem nenašel.'; end if;
  update analytika.firma set kabinet_vidi = coalesce(p_kabinet_vidi, false) where id = p_firma_id;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'firmy', 'kabinet_vidi ' || p_firma_id, to_jsonb(stare), to_jsonb(coalesce(p_kabinet_vidi, false)));
end $$;
revoke all on function public.app_firma_sdileni(int, boolean) from public, anon;
grant execute on function public.app_firma_sdileni(int, boolean) to authenticated;

do $$ declare x record; d text; n text; i int; o oid; pocet int;
  hf_stare constant text := '(select hf.firma_id from analytika.holic hf where hf.id = hid)';
  seznam constant text := 'from analytika.holic h where h.aktivni) end);';
  seznam_n constant text := 'from analytika.holic h where h.aktivni and aplikace.vidim_holice(h.id)) end);';
  jeden constant text := 'from analytika.holic h where h.id = hid and h.aktivni;';
  jeden_n constant text := 'from analytika.holic h where h.id = hid and h.aktivni and (not vse or aplikace.vidim_holice(h.id));';
  rozh constant text := 'join analytika.holic h on h.id = r.holic_id and h.aktivni';
  rozh_n constant text := 'join analytika.holic h on h.id = r.holic_id and h.aktivni and aplikace.vidim_holice(h.id)';
begin
  for x in select * from (values
    ('app_ja', array[
       'from analytika.firma f where f.id = analytika.moje_firma()),', 'from analytika.firma f where f.id = aplikace.firma_ted()),',
       'case when r = ''admin'' then (select jsonb_agg(jsonb_build_object(''id'', f.id, ''nazev'', f.nazev) order by f.id) from analytika.firma f) end);', 'aplikace.firmy_na_vyber());']),
    ('app_faze3', array['''nazev'', f.nazev, ''stav'',', '''nazev'', f.nazev, ''kabinet_vidi'', f.kabinet_vidi, ''stav'',']),
    ('app_moje_tydny', array[hf_stare, 'aplikace.firma_holice(hid)', seznam, seznam_n, jeden, jeden_n]),
    ('app_volne_smeny', array[hf_stare, 'aplikace.firma_holice(hid)', seznam, seznam_n, jeden, jeden_n,
       'where k.aktivni and k.provozovna_id in (1, 2) and', 'where k.aktivni and aplikace.firma_kresla(k.id) = aplikace.firma_holice(hid) and',
       'and k.aktivni and k.provozovna_id in (1, 2)', 'and k.aktivni and aplikace.firma_kresla(k.id) = aplikace.firma_holice(hid)',
       'where h.aktivni and h.provozovna_id in (1, 2) and h.id is distinct from hid', 'where h.aktivni and (h.firma_id = aplikace.firma_holice(hid) or aplikace.firma_holice(hid) = any(h.dalsi_firmy)) and h.id is distinct from hid']),
    ('app_strih_dalsi', array[hf_stare, 'aplikace.firma_holice(hid)']),
    ('app_muj_najem', array[
       'from analytika.holic x where x.id = hid and x.aktivni;', 'from analytika.holic x where x.id = hid and x.aktivni and (not vse or aplikace.vidim_holice(x.id));',
       'from analytika.holic x where x.aktivni) end);', 'from analytika.holic x where x.aktivni and aplikace.vidim_holice(x.id)) end);']),
    ('app_log_cti', array['from analytika.holic x where x.aktivni));', 'from analytika.holic x where x.aktivni and aplikace.vidim_holice(x.id)));']),
    ('app_kresla', array['where k.aktivni and k.provozovna_id in (1, 2));', 'where k.aktivni and aplikace.firma_kresla(k.id) = aplikace.firma_ted());']),
    ('app_simulace_vstupy', array['where k.aktivni and k.provozovna_id in (1, 2)),', 'where k.aktivni and aplikace.firma_kresla(k.id) = aplikace.firma_ted()),', rozh, rozh_n]),
    ('prehled_kontrola_fixu', array[rozh, rozh_n]),
    ('prehled_dotaznik_hodiny', array[rozh, rozh_n]),
    ('prehled_kresla', array['join analytika.provozovna p on p.id = k.provozovna_id order by', 'join analytika.provozovna p on p.id = k.provozovna_id where p.firma_id = aplikace.firma_ted() order by']),
    ('app_uloz_kresla', array['where q.kod = x->>''kod'' and q.aktivni;', 'where q.kod = x->>''kod'' and q.aktivni and aplikace.firma_kresla(q.id) = aplikace.firma_ted();']),
    ('app_najem_rozhodnuti', array['from analytika.v_najem_rozhodnuti r),', 'from analytika.v_najem_rozhodnuti r where aplikace.vidim_holice(r.holic_id)),']),
    ('app_predpisy', array[
       'join analytika.holic h on h.id = x.holic_id),', 'join analytika.holic h on h.id = x.holic_id and aplikace.vidim_holice(h.id)),',
       'from analytika.holic h where h.aktivni));', 'from analytika.holic h where h.aktivni and aplikace.vidim_holice(h.id)));']),
    ('app_vystav_predpisy', array['join analytika.holic h on h.id = v.holic_id where v.celkem > 0;', 'join analytika.holic h on h.id = v.holic_id and aplikace.vidim_holice(h.id) where v.celkem > 0;']),
    ('app_prijmy_prehled', array['from aplikace.prijem p join analytika.holic h on h.id = p.holic_id', 'from aplikace.prijem p join analytika.holic h on h.id = p.holic_id and aplikace.vidim_holice(h.id)']),
    ('app_pohyby_smen', array[
       'where s.tyden_od >= aplikace.prvni_tyden()),', 'where s.firma_id = aplikace.firma_ted() and s.tyden_od >= aplikace.prvni_tyden()),',
       'from aplikace.smena_pohyb p join analytika.kreslo k on k.id = p.kreslo_id', 'from aplikace.smena_pohyb p join analytika.kreslo k on k.id = p.kreslo_id and p.firma_id = aplikace.firma_ted()']),
    ('app_uloz_barvu', array['where h.id = p_holic_id and h.aktivni;', 'where h.id = p_holic_id and h.aktivni and aplikace.vidim_holice(h.id);', 'where id = p_holic_id;', 'where id = p_holic_id and aplikace.vidim_holice(id);']),
    ('app_uloz_prednost', array['where h.id = p_holic_id and h.aktivni;', 'where h.id = p_holic_id and h.aktivni and aplikace.vidim_holice(h.id);', 'where id = p_holic_id;', 'where id = p_holic_id and aplikace.vidim_holice(id);']),
    ('app_uloz_platbu', array['from analytika.holic where id = p_holic_id) then', 'from analytika.holic where id = p_holic_id and aplikace.vidim_holice(id)) then']),
    ('app_prirad_platbu', array['from analytika.holic where id = p_holic_id) then', 'from analytika.holic where id = p_holic_id and aplikace.vidim_holice(id)) then'])
  ) v(fce, zmeny) loop
    select count(*), min(p.oid) into pocet, o from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = x.fce;
    if pocet <> 1 then raise exception '%: čekám právě jednu funkci, je jich %', x.fce, pocet; end if;
    d := pg_get_functiondef(o); n := d;
    for i in 1 .. array_length(x.zmeny, 1) / 2 loop
      if position(x.zmeny[2 * i - 1] in n) = 0 then raise exception '%: místo „%“ jsem nenašel', x.fce, x.zmeny[2 * i - 1]; end if;
      n := replace(n, x.zmeny[2 * i - 1], x.zmeny[2 * i]);
    end loop;
    execute n;
  end loop;
end $$;
