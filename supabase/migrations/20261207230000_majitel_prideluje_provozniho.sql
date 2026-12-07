-- Majitel přiděluje roli provozního (Keksa 7. 12. 2026).
-- Admin dál smí všechno. Majitel smí přidat, upravit a odebrat jen účet s rolí „odpovedny“ (provozní);
-- účtu, který už má jinou roli, ji změnit ani odebrat nesmí.

create or replace function public.prehled_ulozit_opravneni(p_email text, p_role text, p_firma text default null, p_poznamka text default null)
 returns void language plpgsql security definer set search_path to '' as $function$
declare v_email text := lower(trim(p_email)); v_firma int; v_stara text; v_ja text;
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  v_ja := analytika.moje_role();
  if v_email is null or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' or length(v_email) > 200 then
    raise exception 'Neplatný e-mail.';
  end if;
  if p_role not in ('admin', 'majitel', 'odpovedny', 'holic') then raise exception 'Role: admin, majitel, odpovedny nebo holic.'; end if;
  if p_firma is not null and p_firma <> '' then
    select f.id into v_firma from analytika.firma f where f.nazev = p_firma;
    if v_firma is null then raise exception 'Firma neexistuje.'; end if;
  end if;
  select o.role into v_stara from analytika.opravneni o where o.email = v_email;
  if v_ja <> 'admin' then
    if p_role <> 'odpovedny' then raise exception 'Přidělit jde jen role provozního.' using errcode = '42501'; end if;
    if v_stara is not null and v_stara <> 'odpovedny' then raise exception 'Tenhle účet už má jinou roli.' using errcode = '42501'; end if;
  end if;
  if v_stara = 'admin' and p_role <> 'admin'
     and (select count(*) from analytika.opravneni o where o.role = 'admin') <= 1 then
    raise exception 'Musí zůstat aspoň jeden admin.';
  end if;
  insert into analytika.opravneni (email, role, firma_id, poznamka)
  values (v_email, p_role, v_firma, nullif(left(trim(coalesce(p_poznamka, '')), 200), ''))
  on conflict (email) do update set role = excluded.role, firma_id = excluded.firma_id, poznamka = excluded.poznamka;
end $function$;

create or replace function public.prehled_smazat_opravneni(p_email text)
 returns void language plpgsql security definer set search_path to '' as $function$
declare v_email text := lower(trim(p_email)); v_stara text;
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  if v_email = lower(auth.jwt() ->> 'email') then raise exception 'Sám sebe smazat nejde.'; end if;
  select o.role into v_stara from analytika.opravneni o where o.email = v_email;
  if analytika.moje_role() <> 'admin' and v_stara is distinct from 'odpovedny' then
    raise exception 'Odebrat jde jen role provozního.' using errcode = '42501';
  end if;
  if v_stara = 'admin' and (select count(*) from analytika.opravneni o where o.role = 'admin') <= 1 then
    raise exception 'Musí zůstat aspoň jeden admin.';
  end if;
  delete from analytika.opravneni where email = v_email;
end $function$;

-- tabulka „Co která role vidí a mění“ v Přehledech (původní řádek uložen do aplikace.zmena, oblast 'pravo')
insert into aplikace.zmena (kdo, oblast, klic, pred, po)
select 'Claude (pokyn Keksy 7. 12. 2026)', 'pravo', p.oblast, to_jsonb(p), jsonb_build_object('majitel', 'jen provozního', 'poznamka', 'Keksa 7. 12. 2026: majitel přiděluje a odebírá roli provozního') from analytika.pravo p where p.oblast = 'Uživatelé a práva' and p.majitel <> 'jen provozního';
update analytika.pravo set majitel = 'jen provozního', poznamka = 'Keksa 7. 12. 2026: majitel přiděluje a odebírá roli provozního' where oblast = 'Uživatelé a práva';
