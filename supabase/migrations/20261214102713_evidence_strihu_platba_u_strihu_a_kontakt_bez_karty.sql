-- Evidence střihu až po platbu (Keksa 14. 12. 2026, výběr C1 a I1).
-- C1: Můj den má poznat zaplacený střih – app_moje_strihy vrací částku zapsané platby.
do $do$
declare d text; n text;
begin
  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'public' and p.proname = 'app_moje_strihy';
  n := replace(d, '''pujde_zrusit'', r.zacatek > aplikace.ted(r.zkusebni),',
    '''pujde_zrusit'', r.zacatek > aplikace.ted(r.zkusebni), ''platba'', (select pp.castka from aplikace.prijem pp where pp.strih_id = r.id and pp.zruseno is null order by pp.id limit 1),');
  if n = d or (length(n) - length(d)) > 200 then raise exception 'app_moje_strihy: místo pro úpravu nenalezeno nebo je víckrát'; end if;
  execute n;
end $do$;

-- I1: střih bez zákazníka v seznamu (neobjednaný bez kontaktu) – doplněním telefonu nebo e-mailu vznikne karta zákazníka.
create or replace function public.app_zakaznik_kontakt(p_strih_id bigint, p_email text default null, p_telefon text default null, p_prijmeni text default null)
returns jsonb language plpgsql security definer set search_path to '' as $function$
declare hid int; r aplikace.rezervace_strihu; z aplikace.zakaznik; e text := nullif(lower(btrim(coalesce(p_email, ''))), ''); tel text := nullif(regexp_replace(coalesce(p_telefon, ''), '[^0-9+]', '', 'g'), '');
  pj text := nullif(btrim(coalesce(p_prijmeni, '')), ''); novy boolean := false;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  hid := analytika.muj_holic();
  if hid is null then raise exception 'Kontakt zákazníka doplňuje jen jeho holič.' using errcode = '42501'; end if;
  select * into r from aplikace.rezervace_strihu where id = p_strih_id and holic_id = hid;
  if not found then raise exception 'Zákazník nenalezen.'; end if;
  if e is null and tel is null and pj is null then raise exception 'Vyplň příjmení, e-mail nebo telefon.'; end if;
  if r.zakaznik_id is null then
    if e is null and tel is null then raise exception 'Doplň telefon nebo e-mail, jinak zákazníka do seznamu neuložím.'; end if;
    if e is not null and (e !~ '^[^@[:space:]]+@[^@[:space:]]+[.][^@[:space:]]+$' or length(e) > 120) then raise exception 'E-mail nevypadá správně.'; end if;
    if tel is not null and tel !~ '^[+]?[0-9]{9,15}$' then raise exception 'Telefon nevypadá správně.'; end if;
    if pj is not null and (length(pj) < 2 or length(pj) > 60) then raise exception 'Příjmení nevypadá správně.'; end if;
    select c.* into z from aplikace.zakaznik c where c.holic_id = hid and c.zkusebni = r.zkusebni
       and ((e is not null and lower(c.email) = e) or (e is null and c.telefon = tel)) order by c.id limit 1;
    if z.id is null then
      insert into aplikace.zakaznik (holic_id, jmeno, prijmeni, email, telefon, zkusebni) values (hid, r.zakaznik, pj, e, tel, r.zkusebni) returning * into z;
    else
      update aplikace.zakaznik set prijmeni = coalesce(prijmeni, pj), telefon = coalesce(telefon, tel) where id = z.id returning * into z;
    end if;
    update aplikace.rezervace_strihu set zakaznik_id = z.id where id = r.id;
    return jsonb_build_object('ma_email', z.email is not null, 'ma_telefon', z.telefon is not null, 'prijmeni', z.prijmeni, 'novy', true);
  end if;
  select * into z from aplikace.zakaznik c where c.id = r.zakaznik_id and c.holic_id = hid;
  if z.id is null then raise exception 'Zákazník nenalezen.'; end if;
  if e is not null and (z.email is not null or e !~ '^[^@[:space:]]+@[^@[:space:]]+[.][^@[:space:]]+$' or length(e) > 120) then
    raise exception '%', case when z.email is not null then 'E-mail už zákazník má.' else 'E-mail nevypadá správně.' end; end if;
  if tel is not null and (z.telefon is not null or tel !~ '^[+]?[0-9]{9,15}$') then
    raise exception '%', case when z.telefon is not null then 'Telefon už zákazník má.' else 'Telefon nevypadá správně.' end; end if;
  if pj is not null and (z.prijmeni is not null or length(pj) < 2 or length(pj) > 60) then
    raise exception '%', case when z.prijmeni is not null then 'Příjmení už zákazník má.' else 'Příjmení nevypadá správně.' end; end if;
  update aplikace.zakaznik set email = coalesce(email, e), telefon = coalesce(telefon, tel), prijmeni = coalesce(prijmeni, pj) where id = z.id returning * into z;
  return jsonb_build_object('ma_email', z.email is not null, 'ma_telefon', z.telefon is not null, 'prijmeni', z.prijmeni);
end $function$;
