-- E-mail o nové zprávě nastavuje autor zprávy (Keksa 8. 12. 2026: „upozornění by měl nastavit autor zprávy“).
-- Dosavadní nastavení u příjemce (aplikace.zprava_volby, app_zpravy_email) zůstává v databázi, ale už se nepoužívá.
alter table aplikace.zprava add column if not exists email boolean not null default false;

create or replace function aplikace.zprava_do_fronty() returns trigger language plpgsql security definer set search_path to '' as $function$
begin
  if not new.email then return new; end if;
  insert into aplikace.zprava_email (zprava_id, email)
  select new.id, p.email from (
    select lower(h.email) as email from analytika.holic h where new.cil = 'holic' and h.id = new.komu_holic_id and h.aktivni
    union
    select lower(h.email) from analytika.holic h where new.cil = 'vsichni' and h.aktivni
    union
    select lower(o.email) from analytika.opravneni o where new.cil = 'sprava' and o.role in ('admin', 'majitel', 'odpovedny')
  ) p where p.email is not null and p.email <> lower(new.od_email)
  on conflict do nothing;
  return new;
end $function$;

drop function if exists public.app_zprava_posli(text, text, int);
create or replace function public.app_zprava_posli(p_text text, p_cil text, p_komu int default null, p_email boolean default false) returns bigint language plpgsql security definer set search_path to '' as $function$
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
  insert into aplikace.zprava (od_email, od_holic_id, od_role, cil, komu_holic_id, text, email)
  values (e, hid, r, p_cil, case when p_cil = 'holic' then p_komu end, t, coalesce(p_email, false)) returning id into nid;
  return nid;
end $function$;
revoke all on function public.app_zprava_posli(text, text, int, boolean) from public, anon;
grant execute on function public.app_zprava_posli(text, text, int, boolean) to authenticated;

-- dávka pro odesílač: nastavení příjemce už nerozhoduje, přeskočí se jen zprávy mezitím přečtené v aplikaci
create or replace function aplikace.email_davka(p_max int default 50, p_cekat interval default interval '2 minutes') returns jsonb language plpgsql security definer set search_path to '' as $function$
declare v jsonb;
begin
  update aplikace.zprava_email f set stav = 'preskoceno', vyrizeno = now()
   where f.stav = 'ceka'
     and exists (select 1 from aplikace.zprava z join aplikace.zprava_cteni c on c.email = f.email where z.id = f.zprava_id and c.precteno >= z.kdy);
  select coalesce(jsonb_agg(to_jsonb(q)), '[]'::jsonb) into v from (
    select f.email, coalesce((select h.jazyk from analytika.holic h where lower(h.email) = f.email limit 1), 'cs') as jazyk,
           count(*) as n, jsonb_agg(f.id order by f.id) as ids,
           (select jsonb_agg(distinct coalesce(h.zobrazene, (select j.jmeno from aplikace.role_jmeno j where j.role = z.od_role and nullif(btrim(j.jmeno), '') is not null), z.od_role))
              from aplikace.zprava_email g join aplikace.zprava z on z.id = g.zprava_id left join analytika.holic h on h.id = z.od_holic_id
             where g.email = f.email and g.stav = 'ceka' and g.kdy <= now() - p_cekat and g.pokusu < 5) as od
      from aplikace.zprava_email f
     where f.stav = 'ceka' and f.kdy <= now() - p_cekat and f.pokusu < 5
     group by f.email order by min(f.id) limit greatest(1, least(coalesce(p_max, 50), 200))) q;
  return v;
end $function$;
revoke all on function aplikace.email_davka(int, interval) from public, anon, authenticated;
