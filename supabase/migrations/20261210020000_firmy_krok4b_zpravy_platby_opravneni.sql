-- Oddělení dat podle firem, krok 4b (Keksa 9. 12. 2026).
-- Zprávy jen uvnitř firmy (admin a majitel Kabinetu smí oslovit všechny firmy), jména rolí po firmách,
-- předpisy a platby jen za holiče firmy, společný účet a starší přehledy z Reservanta jen pro Kabinet holičů,
-- oprávnění a seznam změn po firmách, náhled střihů a příjmů cizího holiče odmítnut.

-- 1) pomocné
create or replace function aplikace.moje_firmy() returns int[] language sql stable security definer set search_path to '' as $$
  select case when analytika.moje_role() in ('admin', 'majitel', 'odpovedny') then array[aplikace.firma_ted()] else '{}'::int[] end
      || coalesce((select array[h.firma_id] || h.dalsi_firmy from analytika.holic h where h.id = analytika.muj_holic()), '{}'::int[]) $$;
revoke all on function aplikace.moje_firmy() from public, anon, authenticated;

create or replace function aplikace.jen_kabinet() returns void language plpgsql stable security definer set search_path to '' as $$
begin
  if aplikace.firma_ted() <> 1 then raise exception 'Tohle je jen pro Kabinet holičů.' using errcode = '42501'; end if;
end $$;
revoke all on function aplikace.jen_kabinet() from public, anon, authenticated;

-- starší přehledy (data z Reservanta, scénáře, dohody) volají over_pristup() bez rolí: jsou jen pro Kabinet holičů
create or replace function analytika.over_pristup(p_role text[] default null) returns void language plpgsql stable security definer set search_path to '' as $$
begin
  if coalesce(analytika.moje_role(), '') <> all (coalesce(p_role, array['admin', 'majitel'])) then
    raise exception 'Nemáte přístup k přehledům.' using errcode = '42501';
  end if;
  if p_role is null then perform aplikace.jen_kabinet(); end if;
end $$;

-- 2) jména rolí a zprávy
alter table aplikace.role_jmeno add column if not exists firma_id int not null default 1 references analytika.firma(id);
alter table aplikace.role_jmeno drop constraint role_jmeno_pkey;
alter table aplikace.role_jmeno add primary key (firma_id, role);
alter table aplikace.zprava add column if not exists firma_id int references analytika.firma(id);
update aplikace.zprava set firma_id = 1 where firma_id is null;
alter table aplikace.zmena add column if not exists firma_id int not null default 1;
alter table aplikace.zmena alter column firma_id set default aplikace.firma_ted();

create or replace function aplikace.zpravy_moje() returns setof aplikace.zprava language sql stable security definer set search_path to '' as $$
  select z.* from aplikace.zprava z
   where z.od_email = lower(auth.jwt() ->> 'email')
      or (z.cil = 'holic' and z.komu_holic_id = analytika.muj_holic())
      or (z.cil = 'vsichni' and (z.firma_id is null or z.firma_id = any(aplikace.moje_firmy())))
      or (z.cil = 'sprava' and analytika.moje_role() in ('admin', 'majitel', 'odpovedny')
          and (analytika.moje_role() = 'admin' or z.firma_id is null or z.firma_id = aplikace.firma_ted())) $$;

drop function if exists public.app_zprava_posli(text, text, integer, boolean);
create or replace function public.app_zprava_posli(p_text text, p_cil text, p_komu integer default null, p_email boolean default false, p_vsem_firmam boolean default false) returns bigint language plpgsql security definer set search_path to '' as $$
declare e text := lower(auth.jwt() ->> 'email'); hid int; r text; t text := btrim(coalesce(p_text, '')); nid bigint; f int; mf int[];
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  r := analytika.moje_role(); hid := analytika.muj_holic();
  if r is null then raise exception 'Zprávy jsou jen pro uživatele aplikace.' using errcode = '42501'; end if;
  if t = '' then raise exception 'Zpráva je prázdná.'; end if;
  if length(t) > 2000 then raise exception 'Zpráva je moc dlouhá (nejvýš 2000 znaků).'; end if;
  mf := aplikace.moje_firmy();
  f := case when r in ('admin', 'majitel', 'odpovedny') then aplikace.firma_ted() else aplikace.firma_holice(hid) end;
  if p_cil = 'holic' then
    if p_komu is null or not exists (select 1 from analytika.holic h where h.id = p_komu and h.aktivni and (h.firma_id = any(mf) or h.dalsi_firmy && mf)) then raise exception 'Vyber, komu zprávu posíláš.'; end if;
    if p_komu = hid then raise exception 'Sám sobě zprávu poslat nejde.'; end if;
  elsif p_cil = 'vsichni' then
    if r not in ('admin', 'majitel', 'odpovedny') then raise exception 'Všem holičům smí psát jen vedení.' using errcode = '42501'; end if;
    if coalesce(p_vsem_firmam, false) then
      if not (r = 'admin' or (r = 'majitel' and analytika.moje_firma() = 1)) then raise exception 'Všem firmám smí psát jen majitel Kabinetu holičů.' using errcode = '42501'; end if;
      f := null;
    end if;
  elsif p_cil = 'sprava' then null;
  else raise exception 'Vyber, komu zprávu posíláš.';
  end if;
  if (select count(*) from aplikace.zprava z where z.od_email = e and z.kdy > now() - interval '1 day') >= 100 then
    raise exception 'Dnes už je zpráv hodně. Zkus to prosím zítra.';
  end if;
  insert into aplikace.zprava (od_email, od_holic_id, od_role, cil, komu_holic_id, text, email, firma_id)
  values (e, hid, r, p_cil, case when p_cil = 'holic' then p_komu end, t, coalesce(p_email, false), f) returning id into nid;
  return nid;
end $$;
revoke all on function public.app_zprava_posli(text, text, integer, boolean, boolean) from public, anon;
grant execute on function public.app_zprava_posli(text, text, integer, boolean, boolean) to authenticated;

create or replace function aplikace.zprava_do_fronty() returns trigger language plpgsql security definer set search_path to '' as $$
begin
  if not new.email then return new; end if;
  insert into aplikace.zprava_email (zprava_id, email)
  select new.id, p.email from (
    select lower(h.email) as email from analytika.holic h where new.cil = 'holic' and h.id = new.komu_holic_id and h.aktivni
    union
    select lower(h.email) from analytika.holic h where new.cil = 'vsichni' and h.aktivni and not h.zkusebni
       and (new.firma_id is null or h.firma_id = new.firma_id or new.firma_id = any(h.dalsi_firmy))
    union
    select lower(o.email) from analytika.opravneni o where new.cil = 'sprava' and o.role in ('admin', 'majitel', 'odpovedny')
       and (o.role = 'admin' or new.firma_id is null or o.firma_id = new.firma_id)
  ) p where p.email is not null and p.email <> lower(new.od_email)
  on conflict do nothing;
  return new;
end $$;

do $$ declare x record; d text; n text; i int; o oid; pocet int;
  jm constant text := 'from aplikace.role_jmeno j where j.role = z.od_role and';
  jm_n constant text := 'from aplikace.role_jmeno j where j.firma_id = coalesce(z.firma_id, 1) and j.role = z.od_role and';
  maj constant text := 'perform analytika.over_pristup(array[''admin'', ''majitel'']);';
  vse3 constant text := 'perform analytika.over_pristup(array[''admin'', ''majitel'', ''odpovedny'']);';
  cizi constant text := ' if vse and hid is not null and not aplikace.vidim_holice(hid) then raise exception ''Holič nenalezen.'' using errcode = ''42501''; end if;';
begin
  for x in select * from (values
    ('public', 'app_ja', array['from aplikace.role_jmeno j where nullif(', 'from aplikace.role_jmeno j where j.firma_id = aplikace.firma_ted() and nullif(']),
    ('public', 'app_zpravy', array[jm, jm_n,
       '''holic_id'', hid, ''sprava'',', '''holic_id'', hid, ''vsem_firmam'', r = ''admin'' or (r = ''majitel'' and analytika.moje_firma() = 1), ''sprava'',',
       'from analytika.holic x where x.aktivni and x.id is distinct from hid and', 'from analytika.holic x where x.aktivni and (x.firma_id = any(aplikace.moje_firmy()) or x.dalsi_firmy && aplikace.moje_firmy()) and x.id is distinct from hid and']),
    ('public', 'app_zpravy_nove', array[jm, jm_n]),
    ('aplikace', 'email_davka', array[jm, jm_n]),
    ('public', 'app_pripominky', array['from aplikace.role_jmeno j where j.role = p.role and', 'from aplikace.role_jmeno j where j.firma_id = coalesce(h.firma_id, 1) and j.role = p.role and']),
    ('public', 'app_zrus_predpisy', array['from aplikace.predpis q where q.mesic = m;', 'from aplikace.predpis q where q.mesic = m and aplikace.vidim_holice(q.holic_id);',
       'delete from aplikace.predpis where mesic = m;', 'delete from aplikace.predpis q where q.mesic = m and aplikace.vidim_holice(q.holic_id);']),
    ('public', 'app_vystav_predpisy', array['from aplikace.predpis q where q.mesic = m;', 'from aplikace.predpis q where q.mesic = m and aplikace.vidim_holice(q.holic_id);',
       'delete from aplikace.predpis where mesic = m;', 'delete from aplikace.predpis q where q.mesic = m and aplikace.vidim_holice(q.holic_id);']),
    ('public', 'app_predpisy', array['exists (select 1 from aplikace.predpis where mesic = m);', 'exists (select 1 from aplikace.predpis q where q.mesic = m and aplikace.vidim_holice(q.holic_id));',
       'where b.holic_id is null or (b.datum >=', 'where (b.holic_id is null and aplikace.firma_ted() = 1) or (aplikace.vidim_holice(b.holic_id) and b.datum >=']),
    ('public', 'app_smaz_platbu', array['from aplikace.platba b where b.id = p_id;', 'from aplikace.platba b where b.id = p_id and ((b.holic_id is null and aplikace.firma_ted() = 1) or aplikace.vidim_holice(b.holic_id));']),
    ('public', 'app_import_plateb', array[maj, maj || ' perform aplikace.jen_kabinet();']),
    ('public', 'app_banka_stav', array[maj, maj || ' perform aplikace.jen_kabinet();']),
    ('public', 'app_uloz_platebni_udaje', array[maj, maj || ' perform aplikace.jen_kabinet();']),
    ('public', 'prehled_rozvrh', array[vse3, vse3 || ' perform aplikace.jen_kabinet();']),
    ('public', 'prehled_prani_holicu', array[vse3, vse3 || ' perform aplikace.jen_kabinet();']),
    ('public', 'app_moje_strihy', array['hid := case when vse then coalesce(p_holic_id, analytika.muj_holic()) else analytika.muj_holic() end;', 'hid := case when vse then coalesce(p_holic_id, analytika.muj_holic()) else analytika.muj_holic() end;' || cizi]),
    ('public', 'app_prijmy', array['hid := case when vse then coalesce(p_holic_id, ja) else ja end;', 'hid := case when vse then coalesce(p_holic_id, ja) else ja end;' || cizi]),
    ('public', 'app_zmeny', array['from aplikace.zmena z order by', 'from aplikace.zmena z where z.firma_id = aplikace.firma_ted() order by']),
    ('public', 'prehled_opravneni', array['on f.id = o.firma_id' || E'\n' || '  order by', 'on f.id = o.firma_id' || E'\n' || '  where analytika.moje_role() = ''admin'' or o.firma_id = aplikace.firma_ted()' || E'\n' || '  order by']),
    ('public', 'prehled_smazat_opravneni', array['select o.role into v_stara from analytika.opravneni o where o.email = v_email;', 'select o.role into v_stara from analytika.opravneni o where o.email = v_email and (analytika.moje_role() = ''admin'' or o.firma_id is not distinct from analytika.moje_firma());']),
    ('public', 'prehled_ulozit_opravneni', array['if v_ja <> ''admin'' then', 'if v_ja <> ''admin'' then' || E'\n' || '    v_firma := analytika.moje_firma();' || E'\n' ||
       '    if exists (select 1 from analytika.opravneni o where o.email = v_email and o.firma_id is distinct from v_firma) then raise exception ''Tenhle účet patří jiné firmě.'' using errcode = ''42501''; end if;'])
  ) v(sch, fce, zmeny) loop
    select count(*), min(p.oid::int)::oid into pocet, o from pg_proc p where p.pronamespace = x.sch::regnamespace and p.proname = x.fce;
    if pocet <> 1 then raise exception '%: čekám právě jednu funkci, je jich %', x.fce, pocet; end if;
    d := pg_get_functiondef(o); n := d;
    for i in 1 .. array_length(x.zmeny, 1) / 2 loop
      if position(x.zmeny[2 * i - 1] in n) = 0 then raise exception '%: místo „%“ jsem nenašel', x.fce, x.zmeny[2 * i - 1]; end if;
      n := replace(n, x.zmeny[2 * i - 1], x.zmeny[2 * i]);
    end loop;
    execute n;
  end loop;
end $$;
