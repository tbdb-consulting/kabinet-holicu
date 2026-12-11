-- Zprávy: adresátem může být každý uživatel aplikace jednotlivě, i když není holič (Keksa 11. 12. 2026).
-- Uživatelé z analytika.opravneni dostávají číslo (id), aby je šlo adresovat bez prozrazení e-mailu.
-- Skupina „vedení“ se v aplikaci už nenabízí (cíl 'sprava' zůstává jen kvůli starým zprávám).

alter table analytika.opravneni add column if not exists id integer generated always as identity;
create unique index if not exists opravneni_id_key on analytika.opravneni (id);

create or replace function aplikace.uzivatel_jmeno(p_email text)
returns text language sql stable security definer set search_path to '' as $$
  select coalesce(
    (select h.zobrazene from analytika.holic h where lower(h.email) = lower(p_email) and h.aktivni limit 1),
    (select coalesce((select nullif(btrim(j.jmeno), '') from aplikace.role_jmeno j where j.firma_id = coalesce(o.firma_id, 1) and j.role = o.role),
                     case o.role when 'majitel' then 'Majitel' when 'odpovedny' then 'Provozní' else 'Správce aplikace' end)
       from analytika.opravneni o where lower(o.email) = lower(p_email) order by o.id limit 1)) $$;
revoke all on function aplikace.uzivatel_jmeno(text) from public, anon, authenticated;

create or replace function public.app_zprava_posli(p_text text, p_cil text, p_komu integer default null, p_email boolean default false, p_vsem_firmam boolean default false)
returns bigint language plpgsql security definer set search_path to '' as $$
declare e text := lower(auth.jwt() ->> 'email'); hid int; r text; t text := btrim(coalesce(p_text, '')); nid bigint; f int; mf int[]; ke text;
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
  elsif p_cil = 'uzivatel' then
    select lower(o.email) into ke from analytika.opravneni o
     where o.id = p_komu and ((o.role in ('majitel', 'odpovedny') and o.firma_id = any(mf)) or (o.role = 'admin' and r in ('admin', 'majitel', 'odpovedny')));
    if ke is null then raise exception 'Vyber, komu zprávu posíláš.'; end if;
    if ke = e then raise exception 'Sám sobě zprávu poslat nejde.'; end if;
  elsif p_cil = 'vsichni' then
    if r not in ('admin', 'majitel', 'odpovedny') then raise exception 'Všem holičům smí psát jen majitel a provozní.' using errcode = '42501'; end if;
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
  insert into aplikace.zprava (od_email, od_holic_id, od_role, cil, komu_holic_id, komu_email, text, email, firma_id)
  values (e, hid, r, p_cil, case when p_cil = 'holic' then p_komu end, case when p_cil = 'uzivatel' then ke end, t, coalesce(p_email, false), f) returning id into nid;
  return nid;
end $$;

create or replace function public.app_zpravy(p_precist boolean default false)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare e text := lower(auth.jwt() ->> 'email'); hid int; r text; v_od timestamptz; v jsonb; mf int[];
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  r := analytika.moje_role(); hid := analytika.muj_holic(); mf := aplikace.moje_firmy();
  if r is null then raise exception 'Zprávy jsou jen pro uživatele aplikace.' using errcode = '42501'; end if;
  select c.precteno into v_od from aplikace.zprava_cteni c where c.email = e;
  v := jsonb_build_object(
    'holic_id', hid, 'firmy', (select jsonb_agg(jsonb_build_object('id', f.id, 'nazev', f.nazev) order by f.id) from analytika.firma f), 'vsem_firmam', r = 'admin' or (r = 'majitel' and analytika.moje_firma() = 1), 'sprava', r in ('admin', 'majitel', 'odpovedny'),
    'zpravy', (select coalesce(jsonb_agg(to_jsonb(q) order by q.id desc), '[]'::jsonb) from (
        select z.id, z.kdy, z.cil, z.komu_holic_id, z.od_holic_id, z.text, z.pripominka_id, z.od_email = e as moje,
               coalesce(h.zobrazene, (select j.jmeno from aplikace.role_jmeno j where j.firma_id = coalesce(z.firma_id, 1) and j.role = z.od_role and nullif(btrim(j.jmeno), '') is not null), z.od_role) as od,
               coalesce(k.zobrazene, case when z.cil = 'uzivatel' then aplikace.uzivatel_jmeno(z.komu_email) end) as komu,
               z.cil = 'uzivatel' and z.komu_email = e as komu_ja,
               case when z.od_holic_id is null then (select o.id from analytika.opravneni o where lower(o.email) = z.od_email order by o.id limit 1) end as od_uziv,
               z.od_role in ('admin', 'majitel', 'odpovedny') as od_spravy,
               z.od_email <> e and (v_od is null or z.kdy > v_od) as nova
          from aplikace.zpravy_moje() z left join analytika.holic h on h.id = z.od_holic_id left join analytika.holic k on k.id = z.komu_holic_id
         order by z.id desc limit 200) q),
    'adresati', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'jmeno', x.zobrazene, 'role', (select o.role from analytika.opravneni o where lower(o.email) = lower(x.email) and o.role in ('majitel', 'odpovedny') and o.firma_id = any(mf) limit 1)) order by x.zobrazene), '[]'::jsonb)
                   from analytika.holic x where x.aktivni and (x.firma_id = any(mf) or x.dalsi_firmy && mf) and x.id is distinct from hid and (not x.zkusebni or r = 'admin' or coalesce((select q.zkusebni from analytika.holic q where q.id = hid), false))),
    -- uživatelé, kteří nejsou holiči (majitel, provozní; správce aplikace jen pro majitele, provozního a admina)
    'uzivatele', (select coalesce(jsonb_agg(jsonb_build_object('id', u.id, 'jmeno', u.jmeno || case when u.n > 1 then ' ' || u.rn else '' end) order by u.jmeno, u.rn), '[]'::jsonb) from (
                    select o.id, aplikace.uzivatel_jmeno(o.email) as jmeno, count(*) over (partition by aplikace.uzivatel_jmeno(o.email)) as n, row_number() over (partition by aplikace.uzivatel_jmeno(o.email) order by o.id) as rn
                      from analytika.opravneni o
                     where lower(o.email) <> e and not exists (select 1 from analytika.holic h where lower(h.email) = lower(o.email) and h.aktivni)
                       and ((o.role in ('majitel', 'odpovedny') and o.firma_id = any(mf)) or (o.role = 'admin' and r in ('admin', 'majitel', 'odpovedny')))) u));
  if p_precist then
    insert into aplikace.zprava_cteni (email, precteno) values (e, now()) on conflict (email) do update set precteno = excluded.precteno;
  end if;
  return v;
end $$;
