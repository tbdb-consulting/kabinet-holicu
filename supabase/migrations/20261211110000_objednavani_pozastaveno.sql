-- Přepínač „Objednávání pozastaveno“ (Keksa 11. 12. 2026) – dočasná stránka pro dobu převodu z Reservanta.
-- U každé firmy: analytika.firma.objednani_pozastaveno + volitelný vlastní text vzkazu a telefon.
-- Stránka termin/ se ptá public.objednani_stav(); pojistka je trigger na aplikace.rezervace_strihu:
-- pozastavené firmě nevznikne žádná rezervace od zákazníka (role anon). Holič v aplikaci objednávat může dál,
-- zrušení termínu zákazníkem funguje dál.

alter table analytika.firma add column if not exists objednani_pozastaveno boolean not null default false;
alter table analytika.firma add column if not exists pozastaveno_text text;
alter table analytika.firma add column if not exists pozastaveno_telefon text;

create or replace function public.objednani_stav(p_firma text default null, p_hid integer default null)
 returns jsonb language sql stable security definer set search_path to ''
as $function$
  select jsonb_build_object('pozastaveno', f.objednani_pozastaveno, 'firma', f.nazev,
           'text', case when f.objednani_pozastaveno then nullif(btrim(f.pozastaveno_text), '') end,
           'telefon', case when f.objednani_pozastaveno then nullif(btrim(f.pozastaveno_telefon), '') end)
    from analytika.firma f
   where f.id = coalesce(
           (select aplikace.firma_holice(h.id) from analytika.holic h where h.id = p_hid),
           (select x.id from analytika.firma x where x.odkaz = lower(btrim(p_firma)) or x.id::text = btrim(p_firma) order by x.id limit 1),
           1);
$function$;
revoke all on function public.objednani_stav(text, integer) from public;
grant execute on function public.objednani_stav(text, integer) to anon, authenticated;

create or replace function aplikace.strih_pozastaveno_trg()
 returns trigger language plpgsql security definer set search_path to ''
as $function$
begin
  if coalesce(current_setting('request.jwt.claims', true), '') <> ''
     and coalesce(current_setting('request.jwt.claims', true)::jsonb ->> 'role', '') = 'anon'
     and exists (select 1 from analytika.firma f where f.id = aplikace.firma_holice(new.holic_id) and f.objednani_pozastaveno) then
    raise exception 'Objednávání je teď na chvíli vypnuté – přecházíme na nový rezervační systém. Zkuste to prosím později.';
  end if;
  return new;
end $function$;
drop trigger if exists a_pozastaveno on aplikace.rezervace_strihu;
create trigger a_pozastaveno before insert on aplikace.rezervace_strihu for each row execute function aplikace.strih_pozastaveno_trg();

-- Admin: přepnutí u jedné firmy, nebo u všech (p_firma_id null). Text a telefon se mění, jen když jsou zadané ('' = smazat).
create or replace function public.app_objednani_pozastav(p_firma_id integer, p_pozastavit boolean, p_text text default null, p_telefon text default null)
 returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare x record;
begin
  perform analytika.over_pristup(array['admin']);
  if p_firma_id is not null and not exists (select 1 from analytika.firma f where f.id = p_firma_id) then raise exception 'Firmu jsem nenašel.'; end if;
  if p_text is not null and length(p_text) > 600 then raise exception 'Text vzkazu může mít nejvýš 600 znaků.'; end if;
  if p_telefon is not null and length(p_telefon) > 40 then raise exception 'Telefon může mít nejvýš 40 znaků.'; end if;
  for x in select f.id, f.objednani_pozastaveno, f.pozastaveno_text, f.pozastaveno_telefon from analytika.firma f where (p_firma_id is null or f.id = p_firma_id) and (p_pozastavit is not null or p_text is not null or p_telefon is not null) for update loop
    update analytika.firma set objednani_pozastaveno = coalesce(p_pozastavit, objednani_pozastaveno),
           pozastaveno_text = case when p_text is null then pozastaveno_text else nullif(btrim(p_text), '') end,
           pozastaveno_telefon = case when p_telefon is null then pozastaveno_telefon else nullif(btrim(p_telefon), '') end
     where id = x.id;
    insert into aplikace.zmena (kdo, oblast, klic, pred, po, firma_id)
      select aplikace.kdo(), 'firmy', 'objednani_pozastaveno ' || x.id,
             jsonb_build_object('pozastaveno', x.objednani_pozastaveno, 'text', x.pozastaveno_text, 'telefon', x.pozastaveno_telefon),
             jsonb_build_object('pozastaveno', f.objednani_pozastaveno, 'text', f.pozastaveno_text, 'telefon', f.pozastaveno_telefon), x.id
        from analytika.firma f where f.id = x.id;
  end loop;
  return (select jsonb_agg(jsonb_build_object('id', f.id, 'nazev', f.nazev, 'odkaz', coalesce(f.odkaz, f.id::text), 'pozastaveno', f.objednani_pozastaveno, 'text', f.pozastaveno_text, 'telefon', f.pozastaveno_telefon) order by f.id) from analytika.firma f);
end $function$;
revoke all on function public.app_objednani_pozastav(integer, boolean, text, text) from public, anon;
grant execute on function public.app_objednani_pozastav(integer, boolean, text, text) to authenticated;
