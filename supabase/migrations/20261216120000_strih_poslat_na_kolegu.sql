-- Poslat přiděleného zákazníka na kolegu (schůzka s majitelem 15. 12. 2026, výběr Keksy 16. 12. 2026).
-- Jen střih objednaný bez výběru holiče, jen budoucí. Kolega: stejná firma, bere zákazníky bez výběru, stříhá daný druh
-- a má v tu hodinu volno na křesle. Holič kolegu vybere, nebo ho nechá vybrat náhodně. Zákazník dostane e-mail
-- s novým holičem a adresou, kolega zprávu od Aplikace. Karta zákazníka se kolegovi založí (karty jsou po holičích).

create or replace function aplikace.strih_kolegove(p_strih_id bigint, p_holic int)
returns table (id int, jmeno text, provozovna text, adresa text)
language sql stable security definer set search_path to '' as $$
  select h.id, coalesce(nullif(h.zobrazene, ''), h.jmeno), pp.nazev, pp.adresa
    from aplikace.rezervace_strihu r
    join analytika.holic h on h.id <> r.holic_id and h.aktivni and h.zkusebni = r.zkusebni and h.bez_preference
     and aplikace.firma_holice(h.id) = aplikace.firma_holice(r.holic_id)
     and aplikace.faze3_stav(h.id) in ('ostre', case when r.zkusebni then 'zkusebne' end)
     and case when r.druh = 'damsky' then h.strih_damsky else h.strih_pansky end
    left join analytika.provozovna pp on pp.id = aplikace.strih_kde(h.id, r.zacatek)
   where r.id = p_strih_id and r.holic_id = p_holic and r.zruseno is null
     and exists (select 1 from aplikace.strih_volne(h.id, r.zacatek::date, 600, aplikace.ted(r.zkusebni)) x where x = r.zacatek)
   order by 2
$$;
revoke all on function aplikace.strih_kolegove(bigint, int) from public, anon, authenticated;

create or replace function public.app_strih_kolegove(p_strih_id bigint)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare hid int; r aplikace.rezervace_strihu;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  hid := analytika.muj_holic();
  if hid is null then raise exception 'Poslat zákazníka na kolegu smí jen holič.' using errcode = '42501'; end if;
  select * into r from aplikace.rezervace_strihu where id = p_strih_id and holic_id = hid and zruseno is null;
  if not found then raise exception 'Střih jsem nenašel.'; end if;
  if not r.bez_preference then raise exception 'Na kolegu jde poslat jen zákazník, který si holiče nevybral.'; end if;
  if r.zacatek <= aplikace.ted(r.zkusebni) then raise exception 'Poslat jde jen termín, který ještě nezačal.'; end if;
  return jsonb_build_object('termin', aplikace.termin_text(r.zacatek),
    'kolegove', coalesce((select jsonb_agg(jsonb_build_object('id', k.id, 'jmeno', k.jmeno, 'provozovna', k.provozovna)) from aplikace.strih_kolegove(r.id, hid) k), '[]'::jsonb));
end $$;

create or replace function public.app_strih_predej(p_strih_id bigint, p_holic_id int default null)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare hid int; r aplikace.rezervace_strihu; k record; z aplikace.zakaznik; nz bigint; eid bigint; ja text;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  hid := analytika.muj_holic();
  if hid is null then raise exception 'Poslat zákazníka na kolegu smí jen holič.' using errcode = '42501'; end if;
  select * into r from aplikace.rezervace_strihu where id = p_strih_id and holic_id = hid and zruseno is null for update;
  if not found then raise exception 'Střih jsem nenašel.'; end if;
  if not r.bez_preference then raise exception 'Na kolegu jde poslat jen zákazník, který si holiče nevybral.'; end if;
  if r.zacatek <= aplikace.ted(r.zkusebni) then raise exception 'Poslat jde jen termín, který ještě nezačal.'; end if;
  select * into k from aplikace.strih_kolegove(r.id, hid) q where p_holic_id is null or q.id = p_holic_id order by random() limit 1;
  if not found then
    raise exception '%', case when p_holic_id is null then 'V tu hodinu nemá žádný kolega volno.' else 'Tenhle kolega už v tu hodinu volno nemá.' end;
  end if;
  -- karta zákazníka u kolegy (karty jsou po holičích): najít podle e-mailu, jinak telefonu, jinak založit
  if r.zakaznik_id is not null then
    select * into z from aplikace.zakaznik where id = r.zakaznik_id;
    select q.id into nz from aplikace.zakaznik q
     where q.holic_id = k.id and q.zkusebni = z.zkusebni
       and ((z.email is not null and lower(q.email) = lower(z.email)) or (z.email is null and z.telefon is not null and q.telefon = z.telefon))
     order by q.id limit 1;
    if nz is null then
      insert into aplikace.zakaznik (holic_id, jmeno, prijmeni, email, zkusebni, telefon, souhlas_kdy, pripominat, nabizet_termin)
      values (k.id, z.jmeno, z.prijmeni, z.email, z.zkusebni, z.telefon, z.souhlas_kdy, z.pripominat, z.nabizet_termin) returning id into nz;
    end if;
  end if;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po, firma_id)
  values (lower(auth.jwt() ->> 'email'), 'strih_predej', r.id::text, jsonb_build_object('holic_id', r.holic_id, 'zakaznik_id', r.zakaznik_id, 'pripomenuto', r.pripomenuto),
          jsonb_build_object('holic_id', k.id, 'zakaznik_id', nz), aplikace.firma_holice(hid));
  begin
    update aplikace.rezervace_strihu set holic_id = k.id, zakaznik_id = nz, pripomenuto = null where id = r.id;
  exception when unique_violation then raise exception 'Tenhle kolega už v tu hodinu volno nemá.';
  end;
  eid := aplikace.strih_email('potvrzeni', r.id);
  if eid is not null then
    update aplikace.email_zakaznik e set predmet = 'Změna holiče: střih ' || aplikace.termin_text(r.zacatek) || ' – Kabinet holičů',
           telo = 'Termín ' || aplikace.termin_text(r.zacatek) || ' zůstává, stříhat bude ' || k.jmeno
                  || coalesce(E'.\nKde: ' || k.provozovna || coalesce(', ' || k.adresa, ''), '') || E'.\n\n' || e.telo where e.id = eid;
  end if;
  select coalesce(nullif(h.zobrazene, ''), h.jmeno) into ja from analytika.holic h where h.id = hid;
  perform aplikace.oznam_holici(k.id, ja || ' ti posílá zákazníka bez výběru holiče: ' || aplikace.termin_text(r.zacatek) || coalesce(' · ' || r.zakaznik, '') || '. Najdeš ho v Můj den.');
  return jsonb_build_object('kolega', k.jmeno, 'provozovna', k.provozovna, 'termin', aplikace.termin_text(r.zacatek), 'email', eid is not null);
end $$;

revoke all on function public.app_strih_kolegove(bigint) from public, anon;
revoke all on function public.app_strih_predej(bigint, int) from public, anon;
grant execute on function public.app_strih_kolegove(bigint) to authenticated;
grant execute on function public.app_strih_predej(bigint, int) to authenticated;
