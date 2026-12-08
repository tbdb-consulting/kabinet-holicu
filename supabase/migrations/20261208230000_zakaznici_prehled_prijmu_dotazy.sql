-- Keksa 8. 12. 2026 („pusť se do bodu 1 až 6“):
-- 1. nabídka nového termínu u konkrétního zákazníka (holič ji nastaví na obrazovce E-maily zákazníkům),
-- 2. přehled příjmů z práce pro majitele a admina (součty po holičích za měsíc),
-- 3. čtení Dotazů k aplikaci pro admina přímo v aplikaci (a označení „vyřízeno“).
-- Nic se nemaže.

drop trigger if exists zz_log on aplikace.zakaznik;
create trigger zz_log after insert or update or delete on aplikace.zakaznik for each row execute function aplikace.log_spoust();

-- 1. nastavení holiče nově vrací i jeho zákazníky (bez e-mailu – jen jestli ho mají)
create or replace function public.app_strih_volby(p_nabizet boolean default null, p_pripominat boolean default null, p_texty jsonb default null) returns jsonb language plpgsql security definer set search_path to '' as $function$
declare hid int; v aplikace.strih_volby;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  hid := analytika.muj_holic();
  if hid is null or not exists (select 1 from analytika.holic h where h.id = hid and h.aktivni) then raise exception 'E-maily zákazníkům jsou jen pro holiče.' using errcode = '42501'; end if;
  if p_nabizet is not null or p_pripominat is not null or p_texty is not null then
    if p_texty is not null and exists (select 1 from jsonb_each_text(p_texty) x where length(x.value) > 1500) then raise exception 'Text e-mailu je moc dlouhý (nejvýš 1500 znaků).'; end if;
    insert into aplikace.strih_volby (holic_id) values (hid) on conflict do nothing;
    update aplikace.strih_volby set nabizet_termin = coalesce(p_nabizet, nabizet_termin), pripominat = coalesce(p_pripominat, pripominat),
      text_pripomenuti = case when p_texty ? 'pripomenuti' then nullif(btrim(p_texty ->> 'pripomenuti'), '') else text_pripomenuti end,
      text_zruseni = case when p_texty ? 'zruseni' then nullif(btrim(p_texty ->> 'zruseni'), '') else text_zruseni end,
      text_potvrzeni = case when p_texty ? 'potvrzeni' then nullif(btrim(p_texty ->> 'potvrzeni'), '') else text_potvrzeni end, kdy = now()
     where holic_id = hid;
  end if;
  select * into v from aplikace.strih_volby where holic_id = hid;
  return jsonb_build_object('nabizet', coalesce(v.nabizet_termin, true), 'pripominat', coalesce(v.pripominat, true),
    'texty', jsonb_build_object('pripomenuti', v.text_pripomenuti, 'zruseni', v.text_zruseni, 'potvrzeni', v.text_potvrzeni),
    'vychozi', jsonb_build_object('pripomenuti', aplikace.strih_vychozi_text('pripomenuti'), 'zruseni', aplikace.strih_vychozi_text('zruseni'), 'potvrzeni', aplikace.strih_vychozi_text('potvrzeni')),
    'emaily', (select coalesce(jsonb_agg(to_jsonb(q)), '[]'::jsonb) from (select e.id, e.kdy, e.typ, e.predmet, e.telo, e.stav from aplikace.email_zakaznik e where e.holic_id = hid order by e.id desc limit 20) q),
    'zakaznici', (select coalesce(jsonb_agg(to_jsonb(q)), '[]'::jsonb) from (
        select z.id, z.jmeno, z.email is not null as ma_email, z.nabizet_termin as nabizet, z.zkusebni,
               (select count(*) from aplikace.rezervace_strihu r where r.zakaznik_id = z.id and r.zruseno is null and r.zacatek > (now() at time zone 'Europe/Prague')) as strihu
          from aplikace.zakaznik z where z.holic_id = hid order by lower(z.jmeno), z.id limit 500) q));
end $function$;
revoke all on function public.app_strih_volby(boolean, boolean, jsonb) from public, anon;
grant execute on function public.app_strih_volby(boolean, boolean, jsonb) to authenticated;

-- holič u svého zákazníka: 'ano' = vždy nabízet, 'ne' = nikdy, cokoli jiného = podle mého nastavení
create or replace function public.app_zakaznik_nabizet(p_zakaznik_id bigint, p_volba text) returns void language plpgsql security definer set search_path to '' as $function$
declare hid int;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  hid := analytika.muj_holic();
  if hid is null then raise exception 'E-maily zákazníkům jsou jen pro holiče.' using errcode = '42501'; end if;
  update aplikace.zakaznik set nabizet_termin = case p_volba when 'ano' then true when 'ne' then false end where id = p_zakaznik_id and holic_id = hid;
  if not found then raise exception 'Zákazník nenalezen.'; end if;
end $function$;
revoke all on function public.app_zakaznik_nabizet(bigint, text) from public, anon;
grant execute on function public.app_zakaznik_nabizet(bigint, text) to authenticated;

-- 2. přehled příjmů z práce pro majitele a admina: součty po holičích za měsíc (bez jednotlivých plateb a bez čísel účtů)
create or replace function public.app_prijmy_prehled(p_mesic date default null) returns jsonb language plpgsql stable security definer set search_path to '' as $function$
declare m date := date_trunc('month', coalesce(p_mesic, (now() at time zone 'Europe/Prague')::date))::date;
begin
  if auth.uid() is null or analytika.moje_role() is null or analytika.moje_role() not in ('admin', 'majitel') then
    raise exception 'Přehled příjmů je jen pro majitele.' using errcode = '42501'; end if;
  return jsonb_build_object('mesic', m,
    'mesice', (select coalesce(jsonb_agg(x order by x desc), '[]'::jsonb) from (select distinct date_trunc('month', p.den)::date as x from aplikace.prijem p where p.zruseno is null) q),
    'holici', (select coalesce(jsonb_agg(to_jsonb(q) order by q.castka desc, q.jmeno), '[]'::jsonb) from (
        select p.holic_id, coalesce(h.zobrazene, 'holič ' || p.holic_id) as jmeno, count(*) as pocet, sum(p.castka) as castka,
               coalesce(sum(p.castka) filter (where p.zpusob = 'qr'), 0) as qr, coalesce(sum(p.castka) filter (where p.zpusob = 'hotove'), 0) as hotove,
               count(distinct p.den) as dnu, bool_or(p.zkusebni) as zkusebni
          from aplikace.prijem p join analytika.holic h on h.id = p.holic_id
         where p.zruseno is null and p.den >= m and p.den < (m + interval '1 month')::date
         group by p.holic_id, h.zobrazene) q));
end $function$;
revoke all on function public.app_prijmy_prehled(date) from public, anon;
grant execute on function public.app_prijmy_prehled(date) to authenticated;

-- 3. Dotazy k aplikaci pro admina: přečtení (posledních 300) a označení vyřízeno / vrátit. E-mail pisatele se neposílá, jen jméno nebo role.
create or replace function public.app_pripominky(p_id bigint default null, p_vyrizeno boolean default null) returns jsonb language plpgsql security definer set search_path to '' as $function$
begin
  if auth.uid() is null or analytika.moje_role() is distinct from 'admin' then raise exception 'Dotazy k aplikaci čte jen admin.' using errcode = '42501'; end if;
  if p_id is not null and p_vyrizeno is not null then
    update aplikace.pripominka set vyrizeno = case when p_vyrizeno then now() end where id = p_id;
    if not found then raise exception 'Dotaz nenalezen.'; end if;
  end if;
  return (select coalesce(jsonb_agg(to_jsonb(q)), '[]'::jsonb) from (
    select p.id, p.vytvoreno, coalesce(h.zobrazene, (select j.jmeno from aplikace.role_jmeno j where j.role = p.role and nullif(btrim(j.jmeno), '') is not null), p.role) as kdo,
           p.role, p.obrazovka, p.jazyk, p.zpusob, p.text, p.vyrizeno
      from aplikace.pripominka p left join analytika.holic h on h.id = p.holic_id order by p.id desc limit 300) q);
end $function$;
revoke all on function public.app_pripominky(bigint, boolean) from public, anon;
grant execute on function public.app_pripominky(bigint, boolean) to authenticated;
