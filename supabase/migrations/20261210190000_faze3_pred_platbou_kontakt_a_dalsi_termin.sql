-- Postup před platbou (Keksa 10. 12. 2026): holič nejdřív doplní chybějící kontakt, domluví další termín a až pak přejde k platbě.
-- Můj den: u střihu navíc ma_telefon a dalsi (nejbližší další termín zákazníka po tomto střihu).
do $$ declare d text := pg_get_functiondef('public.app_moje_strihy(integer)'::regprocedure); a text := $a$'ma_email', z.email is not null,$a$;
begin
  if position(a in d) = 0 then raise exception 'app_moje_strihy: hledaný text chybí'; end if;
  execute replace(d, a, a || $b$ 'ma_telefon', z.telefon is not null, 'dalsi', (select min(s.zacatek)::date from aplikace.rezervace_strihu s where s.zakaznik_id = r.zakaznik_id and s.zruseno is null and s.zacatek > r.zacatek),$b$);
end $$;

-- Doplnění chybějícího kontaktu zákazníka holičem. Jen doplňuje prázdné, existující údaj nepřepisuje.
create or replace function public.app_zakaznik_kontakt(p_strih_id bigint, p_email text default null, p_telefon text default null)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare hid int; z aplikace.zakaznik; e text := nullif(lower(btrim(coalesce(p_email, ''))), ''); tel text := nullif(regexp_replace(coalesce(p_telefon, ''), '[^0-9+]', '', 'g'), '');
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  hid := analytika.muj_holic();
  if hid is null then raise exception 'Kontakt zákazníka doplňuje jen jeho holič.' using errcode = '42501'; end if;
  select zk.* into z from aplikace.rezervace_strihu r join aplikace.zakaznik zk on zk.id = r.zakaznik_id where r.id = p_strih_id and r.holic_id = hid and zk.holic_id = hid;
  if z.id is null then raise exception 'Zákazník nenalezen.'; end if;
  if e is null and tel is null then raise exception 'Vyplň e-mail nebo telefon.'; end if;
  if e is not null and (z.email is not null or e !~ '^[^@[:space:]]+@[^@[:space:]]+[.][^@[:space:]]+$' or length(e) > 120) then
    raise exception '%', case when z.email is not null then 'E-mail už zákazník má.' else 'E-mail nevypadá správně.' end; end if;
  if tel is not null and (z.telefon is not null or tel !~ '^[+]?[0-9]{9,15}$') then
    raise exception '%', case when z.telefon is not null then 'Telefon už zákazník má.' else 'Telefon nevypadá správně.' end; end if;
  update aplikace.zakaznik set email = coalesce(email, e), telefon = coalesce(telefon, tel) where id = z.id returning * into z;
  return jsonb_build_object('ma_email', z.email is not null, 'ma_telefon', z.telefon is not null);
end $$;
revoke all on function public.app_zakaznik_kontakt(bigint, text, text) from public, anon;
grant execute on function public.app_zakaznik_kontakt(bigint, text, text) to authenticated;
