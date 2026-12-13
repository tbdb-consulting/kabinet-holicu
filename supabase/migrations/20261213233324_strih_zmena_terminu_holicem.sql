-- Změna termínu střihu holičem (Keksa 14. 12. 2026): holič přesune budoucí střih na jinou volnou hodinu na svém rezervovaném křesle.
-- Rezervace zůstává tatáž (zákazník, odkaz na zrušení), mění se jen čas; původní čas se uloží do aplikace.zmena.
-- Zákazník s e-mailem dostane zprávu o změně (typ potvrzeni, čeká ve frontě jako ostatní e-maily).
create or replace function public.app_strih_presun(p_strih_id bigint, p_z timestamp without time zone)
 returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare hid int; r aplikace.rezervace_strihu; t timestamp; eid bigint; puv text;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  hid := analytika.muj_holic();
  if hid is null then raise exception 'Termín mění jen holič.' using errcode = '42501'; end if;
  select * into r from aplikace.rezervace_strihu where id = p_strih_id and holic_id = hid and zruseno is null for update;
  if not found then raise exception 'Střih jsem nenašel.'; end if;
  t := aplikace.ted(r.zkusebni);
  if r.zacatek <= t then raise exception 'Změnit jde jen termín, který ještě nezačal.'; end if;
  if p_z is null or p_z = r.zacatek then raise exception 'Vyber jiný termín, než je ten současný.'; end if;
  if not exists (select 1 from aplikace.strih_volne(hid, p_z::date, 600, t) x where x = p_z) then raise exception 'Tenhle termín už není volný.'; end if;
  puv := aplikace.termin_text(r.zacatek);
  insert into aplikace.zmena (kdo, oblast, klic, pred, po, firma_id)
  values (lower(auth.jwt() ->> 'email'), 'strih_presun', r.id::text, jsonb_build_object('zacatek', r.zacatek, 'konec', r.konec, 'pripomenuto', r.pripomenuto),
          jsonb_build_object('zacatek', p_z, 'konec', p_z + (r.konec - r.zacatek)), aplikace.firma_holice(hid));
  begin
    update aplikace.rezervace_strihu set zacatek = p_z, konec = p_z + (r.konec - r.zacatek), pripomenuto = null where id = r.id;
  exception when unique_violation then raise exception 'Tenhle termín už není volný.';
  end;
  eid := aplikace.strih_email('potvrzeni', r.id);
  if eid is not null then
    update aplikace.email_zakaznik e set predmet = 'Změna termínu: střih ' || aplikace.termin_text(p_z) || ' – Kabinet holičů',
           telo = 'Váš termín se změnil. Původní termín: ' || puv || E'.\n\n' || e.telo where e.id = eid;
  end if;
  return jsonb_build_object('termin', aplikace.termin_text(p_z), 'puvodni', puv, 'email', eid is not null);
end $function$;
revoke all on function public.app_strih_presun(bigint, timestamp without time zone) from public, anon;
grant execute on function public.app_strih_presun(bigint, timestamp without time zone) to authenticated;
