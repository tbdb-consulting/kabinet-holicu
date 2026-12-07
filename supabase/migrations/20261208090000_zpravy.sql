-- Zprávy v aplikaci (část C návrhu dalších kroků, Keksa 7. 12. 2026): jeden panel, počet nových a od koho, zprávy i mezi holiči.
-- Kdo komu: holič → jeden kolega nebo vedení; správa (admin, majitel, provozní) → jeden holič, všichni holiči nebo vedení.
-- Kdo co vidí: své odeslané; zprávy pro sebe; zprávy „všem“; zprávy „vedení“ vidí všichni ze správy. Zprávu mezi dvěma holiči nevidí nikdo třetí (ani admin v aplikaci).
-- Nic se nemaže. E-mail o nové zprávě zatím není (dohodnuto: jen podle nastavení holiče, výchozí vypnuto) – postaví se zvlášť.
-- Do logu (aplikace.log) se zprávy nezapisují – text zprávy do něj nepatří.

create table if not exists aplikace.zprava (
  id bigint generated always as identity primary key,
  kdy timestamptz not null default now(),
  od_email text not null,
  od_holic_id int references analytika.holic (id),
  od_role text not null,
  cil text not null check (cil in ('holic', 'vsichni', 'sprava')),
  komu_holic_id int references analytika.holic (id),
  text text not null check (length(btrim(text)) between 1 and 2000),
  check ((cil = 'holic') = (komu_holic_id is not null))
);
create index if not exists zprava_komu on aplikace.zprava (komu_holic_id, kdy desc);
create index if not exists zprava_od on aplikace.zprava (od_email, kdy desc);
create table if not exists aplikace.zprava_cteni (
  email text primary key,
  precteno timestamptz not null default now()
);
alter table aplikace.zprava enable row level security;
alter table aplikace.zprava_cteni enable row level security;
revoke all on aplikace.zprava, aplikace.zprava_cteni from anon, authenticated;

-- zprávy, které přihlášený smí vidět
create or replace function aplikace.zpravy_moje() returns setof aplikace.zprava language sql stable security definer set search_path to '' as $function$
  select z.* from aplikace.zprava z
   where z.od_email = lower(auth.jwt() ->> 'email')
      or (z.cil = 'holic' and z.komu_holic_id = analytika.muj_holic())
      or z.cil = 'vsichni'
      or (z.cil = 'sprava' and analytika.moje_role() in ('admin', 'majitel', 'odpovedny'));
$function$;
revoke all on function aplikace.zpravy_moje() from public, anon, authenticated;

-- počet nových a od koho (dlaždice a záložka)
create or replace function public.app_zpravy_nove() returns jsonb language plpgsql stable security definer set search_path to '' as $function$
declare e text := lower(auth.jwt() ->> 'email'); v_od timestamptz;
begin
  if auth.uid() is null or analytika.moje_role() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  select c.precteno into v_od from aplikace.zprava_cteni c where c.email = e;
  return (select jsonb_build_object('n', count(*), 'od', coalesce(jsonb_agg(distinct x.od), '[]'::jsonb)) from (
    select coalesce(h.zobrazene, (select j.jmeno from aplikace.role_jmeno j where j.role = z.od_role and nullif(btrim(j.jmeno), '') is not null), z.od_role) as od
      from aplikace.zpravy_moje() z left join analytika.holic h on h.id = z.od_holic_id
     where z.od_email <> e and (v_od is null or z.kdy > v_od)) x);
end $function$;

-- panel: posledních 200 zpráv, adresáti; p_precist = true označí všechno jako přečtené
create or replace function public.app_zpravy(p_precist boolean default false) returns jsonb language plpgsql security definer set search_path to '' as $function$
declare e text := lower(auth.jwt() ->> 'email'); hid int; r text; v_od timestamptz; v jsonb;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  r := analytika.moje_role(); hid := analytika.muj_holic();
  if r is null then raise exception 'Zprávy jsou jen pro uživatele aplikace.' using errcode = '42501'; end if;
  select c.precteno into v_od from aplikace.zprava_cteni c where c.email = e;
  v := jsonb_build_object(
    'holic_id', hid, 'sprava', r in ('admin', 'majitel', 'odpovedny'),
    'zpravy', (select coalesce(jsonb_agg(to_jsonb(q) order by q.id desc), '[]'::jsonb) from (
        select z.id, z.kdy, z.cil, z.komu_holic_id, z.od_holic_id, z.text, z.od_email = e as moje,
               coalesce(h.zobrazene, (select j.jmeno from aplikace.role_jmeno j where j.role = z.od_role and nullif(btrim(j.jmeno), '') is not null), z.od_role) as od,
               k.zobrazene as komu, z.od_role in ('admin', 'majitel', 'odpovedny') as od_spravy,
               z.od_email <> e and (v_od is null or z.kdy > v_od) as nova
          from aplikace.zpravy_moje() z left join analytika.holic h on h.id = z.od_holic_id left join analytika.holic k on k.id = z.komu_holic_id
         order by z.id desc limit 200) q),
    'adresati', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'jmeno', x.zobrazene) order by x.zobrazene), '[]'::jsonb)
                   from analytika.holic x where x.aktivni and x.id is distinct from hid));
  if p_precist then
    insert into aplikace.zprava_cteni (email, precteno) values (e, now()) on conflict (email) do update set precteno = excluded.precteno;
  end if;
  return v;
end $function$;

create or replace function public.app_zprava_posli(p_text text, p_cil text, p_komu int default null) returns bigint language plpgsql security definer set search_path to '' as $function$
declare e text := lower(auth.jwt() ->> 'email'); hid int; r text; t text := btrim(coalesce(p_text, '')); nid bigint;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  r := analytika.moje_role(); hid := analytika.muj_holic();
  if r is null then raise exception 'Zprávy jsou jen pro uživatele aplikace.' using errcode = '42501'; end if;
  if t = '' then raise exception 'Zpráva je prázdná.'; end if;
  if length(t) > 2000 then raise exception 'Zpráva je moc dlouhá (nejvýš 2000 znaků).'; end if;
  if p_cil = 'holic' then
    if p_komu is null or not exists (select 1 from analytika.holic h where h.id = p_komu and h.aktivni) then raise exception 'Vyber, komu zprávu posíláš.'; end if;
    if p_komu = hid then raise exception 'Sám sobě zprávu poslat nejde.'; end if;
  elsif p_cil = 'vsichni' then
    if r not in ('admin', 'majitel', 'odpovedny') then raise exception 'Všem holičům smí psát jen vedení.' using errcode = '42501'; end if;
  elsif p_cil = 'sprava' then null;
  else raise exception 'Vyber, komu zprávu posíláš.';
  end if;
  if (select count(*) from aplikace.zprava z where z.od_email = e and z.kdy > now() - interval '1 day') >= 100 then
    raise exception 'Dnes už je zpráv hodně. Zkus to prosím zítra.';
  end if;
  insert into aplikace.zprava (od_email, od_holic_id, od_role, cil, komu_holic_id, text)
  values (e, hid, r, p_cil, case when p_cil = 'holic' then p_komu end, t) returning id into nid;
  return nid;
end $function$;

revoke all on function public.app_zpravy_nove(), public.app_zpravy(boolean), public.app_zprava_posli(text, text, int) from public, anon;
grant execute on function public.app_zpravy_nove(), public.app_zpravy(boolean), public.app_zprava_posli(text, text, int) to authenticated;
