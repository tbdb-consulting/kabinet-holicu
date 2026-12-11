-- 1) Holič doplní zákazníkovi i příjmení (karta Dokončení střihu). Jen doplňuje prázdné, nepřepisuje.
-- 2) E-mail při převodu z Reservanta slibuje připomenutí den předem jen tomu, komu opravdu přijde.
drop function if exists public.app_zakaznik_kontakt(bigint, text, text);
create or replace function public.app_zakaznik_kontakt(p_strih_id bigint, p_email text default null, p_telefon text default null, p_prijmeni text default null)
 returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare hid int; z aplikace.zakaznik; e text := nullif(lower(btrim(coalesce(p_email, ''))), ''); tel text := nullif(regexp_replace(coalesce(p_telefon, ''), '[^0-9+]', '', 'g'), '');
  pj text := nullif(btrim(coalesce(p_prijmeni, '')), '');
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  hid := analytika.muj_holic();
  if hid is null then raise exception 'Kontakt zákazníka doplňuje jen jeho holič.' using errcode = '42501'; end if;
  select zk.* into z from aplikace.rezervace_strihu r join aplikace.zakaznik zk on zk.id = r.zakaznik_id where r.id = p_strih_id and r.holic_id = hid and zk.holic_id = hid;
  if z.id is null then raise exception 'Zákazník nenalezen.'; end if;
  if e is null and tel is null and pj is null then raise exception 'Vyplň příjmení, e-mail nebo telefon.'; end if;
  if e is not null and (z.email is not null or e !~ '^[^@[:space:]]+@[^@[:space:]]+[.][^@[:space:]]+$' or length(e) > 120) then
    raise exception '%', case when z.email is not null then 'E-mail už zákazník má.' else 'E-mail nevypadá správně.' end; end if;
  if tel is not null and (z.telefon is not null or tel !~ '^[+]?[0-9]{9,15}$') then
    raise exception '%', case when z.telefon is not null then 'Telefon už zákazník má.' else 'Telefon nevypadá správně.' end; end if;
  if pj is not null and (z.prijmeni is not null or length(pj) < 2 or length(pj) > 60) then
    raise exception '%', case when z.prijmeni is not null then 'Příjmení už zákazník má.' else 'Příjmení nevypadá správně.' end; end if;
  update aplikace.zakaznik set email = coalesce(email, e), telefon = coalesce(telefon, tel), prijmeni = coalesce(prijmeni, pj) where id = z.id returning * into z;
  return jsonb_build_object('ma_email', z.email is not null, 'ma_telefon', z.telefon is not null, 'prijmeni', z.prijmeni);
end $function$;
revoke all on function public.app_zakaznik_kontakt(bigint, text, text, text) from public, anon;
grant execute on function public.app_zakaznik_kontakt(bigint, text, text, text) to authenticated;

do $do$ declare d text; begin
  select pg_get_functiondef('public.app_prevod_reservanto(jsonb, text, integer)'::regprocedure) into d;
  if position('c.pripominat' in d) = 0 then
    d := replace(d, 'for q in select c.id, c.email, r0.holic_id,', 'for q in select c.id, c.email, c.pripominat, r0.holic_id,');
    d := replace(d, 'group by c.id, c.email, r0.holic_id,', 'group by c.id, c.email, c.pripominat, r0.holic_id,');
    d := replace(d, $a$|| q.firma || E'\n\nDen předem vám přijde ještě připomenutí.';$a$, $b$|| q.firma || case when q.pripominat then E'\n\nDen předem vám přijde ještě připomenutí.' else '' end;$b$);
    if position('case when q.pripominat' in d) = 0 or position('c.pripominat, r0.holic_id, h.zobrazene' in d) = 0 then raise exception 'app_prevod_reservanto: místo nenalezeno'; end if;
    execute d;
  end if;
end $do$;
