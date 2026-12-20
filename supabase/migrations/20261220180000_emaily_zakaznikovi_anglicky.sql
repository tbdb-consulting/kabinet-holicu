-- E-maily zákazníkovi anglicky (výběr Keksy 20. 12. 2026, Otázky\261220_KABINET_emaily_zakaznikovi_anglicky_navrh.html).
-- Jazyk se bere ze stránky objednání (strih_objednej … p_jazyk), ukládá se ke kartě zákazníka (zakaznik.jazyk) a platí pro další e-maily.
-- Anglický zákazník dostane vždy výchozí anglický úvod (vlastní český text holiče ani firmy se u něj nepoužije).
-- E-mail při převodu z Reservanta je dvojjazyčný. České e-maily se nemění.
-- Funkce se upravují záplatou nad platným zněním; původní znění je v aplikace.zmena, oblast funkce_pred_zmenou.

alter table aplikace.zakaznik add column if not exists jazyk text not null default 'cs' check (jazyk in ('cs', 'en'));

create or replace function aplikace.termin_text_en(z timestamp without time zone) returns text language sql stable set search_path to '' as $f$
  select (array['Monday','Tuesday','Wednesday','Thursday','Friday','Saturday','Sunday'])[extract(isodow from z)::int] || ' ' || to_char(z, 'FMDD') || ' '
      || (array['January','February','March','April','May','June','July','August','September','October','November','December'])[extract(month from z)::int]
      || ' ' || to_char(z, 'YYYY') || ' at ' || to_char(z, 'FMHH24:MI') $f$;

create or replace function aplikace.sluzba_en(p text) returns text language sql immutable set search_path to '' as $f$
  select case p when 'Střih' then 'Haircut' when 'Střih a vousy' then 'Haircut and beard' when 'Vousy' then 'Beard' else p end $f$;

create or replace function aplikace.strih_vychozi_text_en(p_typ text) returns text language sql immutable set search_path to '' as $f$
  select case p_typ when 'pripomenuti' then E'Hello,\njust a reminder of your appointment. I look forward to seeing you.'
                    when 'zruseni' then E'Hello,\nI''m sorry, I have to cancel your appointment.'
                    when 'nabidka' then E'Hello,\nas we agreed, here are the available times for your next haircut. Just click the one that suits you.'
                    else E'Hello,\nyour appointment is confirmed. I look forward to seeing you.' end $f$;

create or replace function aplikace._zaplatuj(p_fn regprocedure, p_co text[]) returns text language plpgsql set search_path to '' as $f$
declare d text := pg_get_functiondef(p_fn); i int; a text;
begin
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values ('claude', 'funkce_pred_zmenou', p_fn::text, to_jsonb(d), to_jsonb('e-maily zákazníkovi anglicky'::text));
  for i in 1 .. array_length(p_co, 1) by 2 loop
    a := p_co[i];
    if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'Záplata %: kotva č. % není v definici právě jednou.', p_fn, (i + 1) / 2; end if;
    d := replace(d, a, p_co[i + 1]);
  end loop;
  return d;
end $f$;

do $do$
declare d text;
begin
  -- potvrzení, připomenutí, zrušení
  execute aplikace._zaplatuj('aplikace.strih_email(text,bigint,bigint)', array[
$a$  uvod := coalesce(nullif(btrim(case p_typ when 'pripomenuti'$a$,
$b$  if z.jazyk = 'en' then
    if p_typ in ('potvrzeni', 'pripomenuti') and r.token is null then
      r.token := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
      update aplikace.rezervace_strihu set token = r.token where id = r.id;
    end if;
    predmet := case p_typ when 'pripomenuti' then 'Reminder: haircut ' when 'zruseni' then 'Cancelled appointment: haircut ' else 'Confirmed: haircut ' end
               || aplikace.termin_text_en(r.zacatek) || ' – Kabinet holičů';
    telo := aplikace.strih_vychozi_text_en(p_typ) || E'\n\n' || case when p_typ = 'zruseni' then 'Cancelled appointment:' else 'Booking summary:' end
      || E'\nProvider: Kabinet holičů' || coalesce(E'\nService: ' || aplikace.sluzba_en(r.sluzba), '')
      || E'\nDate: ' || aplikace.termin_text_en(r.zacatek) || '–' || to_char(r.konec, 'FMHH24:MI') || E'\nBarber: ' || coalesce(h, '');
    if p_typ = 'zruseni' and p_nabidka_id is not null then
      select * into n from aplikace.strih_nabidka where id = p_nabidka_id;
      telo := telo || E'\n\nI''d like to offer you a new time. Just click the one that suits you:';
      foreach t in array n.terminy loop
        telo := telo || E'\n- ' || aplikace.termin_text_en(t) || ': ' || aplikace.termin_adresa() || n.token || '&z=' || to_char(t, 'YYYY-MM-DD"T"HH24:MI') || '&l=en';
      end loop;
      telo := telo || E'\n\nThese times are not held for you – they are available until someone else takes them.';
    end if;
    if p_typ in ('potvrzeni', 'pripomenuti') then
      telo := telo || E'\n\nCan''t make it? Cancel here: ' || replace(aplikace.termin_adresa(), '?t=', '?s=') || r.token || '&l=en';
    end if;
    insert into aplikace.email_zakaznik (typ, holic_id, strih_id, komu, predmet, telo, zkusebni)
      values (p_typ, r.holic_id, r.id, lower(z.email), predmet, telo, r.zkusebni and z.zkusebni) returning id into nid;
    return nid;
  end if;
  uvod := coalesce(nullif(btrim(case p_typ when 'pripomenuti'$b$]);

  -- storno
  execute aplikace._zaplatuj('aplikace.storno_email(bigint,boolean)', array[
$a$  select nullif(btrim(p.iban), '') into ib from aplikace.prijem_volby p where p.holic_id = r.holic_id;$a$,
$b$  select nullif(btrim(p.iban), '') into ib from aplikace.prijem_volby p where p.holic_id = r.holic_id;
  if z.jazyk = 'en' then
    insert into aplikace.email_zakaznik (typ, holic_id, strih_id, komu, predmet, telo, zkusebni)
    values ('zruseni', r.holic_id, r.id, lower(z.email), 'Cancellation fee: haircut ' || aplikace.termin_text_en(r.zacatek) || ' – Kabinet holičů',
      'Hello,' || E'\n\n' || case when p_neprisel then 'we missed each other at the appointment on ' || aplikace.termin_text_en(r.zacatek) || ' and it was not cancelled.'
                                  else 'the appointment on ' || aplikace.termin_text_en(r.zacatek) || ' was cancelled at the last minute and I was not able to fill it.' end
      || ' I pay for the chair for that time.' || E'\n\n' || 'I would therefore like to ask you to pay the cancellation fee of ' || r.storno_castka || ' CZK.' || coalesce(E'\n' || 'Account: ' || ib, '')
      || E'\n' || 'Pay by QR code: ' || replace(aplikace.termin_adresa(), '?t=', '?s=') || r.token || '&l=en'
      || E'\n\n' || 'Thank you.' || E'\n' || coalesce((select coalesce(h.zobrazene, h.jmeno) from analytika.holic h where h.id = r.holic_id), ''),
      r.zkusebni and z.zkusebni) returning id into nid;
    update aplikace.rezervace_strihu set storno_stav = 'poslano' where id = r.id;
    return nid;
  end if;$b$]);

  -- uvolněný termín dalším zákazníkům
  execute aplikace._zaplatuj('aplikace.strih_nabidni_dalsim(bigint)', array[
$a$for k in select c.id, c.email from aplikace.zakaznik c$a$, $b$for k in select c.id, c.email, c.jazyk from aplikace.zakaznik c$b$,
$a$    dal := dal + 1;$a$,
$b$    if k.jazyk = 'en' then
      update aplikace.email_zakaznik e set predmet = 'A time has opened up: ' || aplikace.termin_text_en(r.zacatek) || ' – Kabinet holičů',
        telo = E'Hello,\na time has opened up with me. If it suits you, confirm it using the link below.'
          || E'\n\nProvider: Kabinet holičů\nDate: ' || aplikace.termin_text_en(r.zacatek) || '–' || to_char(r.konec, 'FMHH24:MI') || E'\nBarber: ' || coalesce(h, '')
          || E'\n\nConfirm the appointment: ' || replace(aplikace.termin_adresa(), '?t=', '?u=') || tok || '&l=en'
          || E'\n\nThe first person to confirm gets the appointment. The offer ends one hour before the start.'
       where e.id = currval('aplikace.email_zakaznik_id_seq') and e.typ = 'volny' and e.komu = lower(k.email);
    end if;
    dal := dal + 1;$b$]);

  -- nabídka termínů e-mailem později
  execute aplikace._zaplatuj('aplikace.nabidka_pozdeji_do_fronty()', array[
$a$z.email, z.zkusebni as z_zk, v.text_nabidka$a$, $b$z.email, z.zkusebni as z_zk, v.text_nabidka, z.jazyk$b$,
$a$    update aplikace.nabidka_pozdeji set stav = 'poslano', vyrizeno = now(), nabidka_id = nab, email_id = eid where id = x.id;$a$,
$b$    if x.jazyk = 'en' then
      telo := aplikace.strih_vychozi_text_en('nabidka') || case when kol is null then E'\n\nAvailable times:' else E'\n\nI have no free times in the next two weeks. My colleagues have these:' end;
      foreach q in array ter loop
        telo := telo || E'\n- ' || aplikace.termin_text_en(q) || coalesce(' – ' || (select coalesce(nullif(hh.zobrazene, ''), hh.jmeno) from analytika.holic hh where hh.id = kol[array_position(ter, q)]), '') || ': ' || adr || tok || '&z=' || to_char(q, 'YYYY-MM-DD"T"HH24:MI') || '&l=en';
      end loop;
      telo := telo || E'\n\nThese times are not held for you – they are available until someone else takes them.'
        || E'\nNone of them suit you? Pick another time here: ' || replace(adr, '?t=', '?f=') || fo || '&h=' || x.holic_id || case when x.zkusebni then '&zk=1' else '' end || '&l=en'
        || E'\n\nBarber: ' || coalesce(h, '') || E'\nProvider: ' || coalesce(fn, 'Kabinet holičů');
      execute 'update aplikace.email_zakaznik set predmet = $1, telo = $2 where id = $3' using 'Available times for your haircut – ' || coalesce(fn, 'Kabinet holičů'), telo, eid;
    end if;
    update aplikace.nabidka_pozdeji set stav = 'poslano', vyrizeno = now(), nabidka_id = nab, email_id = eid where id = x.id;$b$]);

  -- změna termínu holičem
  execute aplikace._zaplatuj('public.app_strih_presun(bigint,timestamp without time zone)', array[
$a$  if eid is not null then$a$,
$b$  if eid is not null and (select q.jazyk from aplikace.zakaznik q where q.id = r.zakaznik_id) = 'en' then
    update aplikace.email_zakaznik e set predmet = 'Appointment changed: haircut ' || aplikace.termin_text_en(p_z) || ' – Kabinet holičů',
           telo = 'Your appointment has changed. Original time: ' || aplikace.termin_text_en(r.zacatek) || E'.\n\n' || e.telo where e.id = eid;
  elsif eid is not null then$b$]);

  -- změna holiče (poslání na kolegu)
  execute aplikace._zaplatuj('public.app_strih_predej(bigint,integer)', array[
$a$souhlas_kdy, pripominat, nabizet_termin)$a$, $b$souhlas_kdy, pripominat, nabizet_termin, jazyk)$b$,
$a$z.souhlas_kdy, z.pripominat, z.nabizet_termin)$a$, $b$z.souhlas_kdy, z.pripominat, z.nabizet_termin, z.jazyk)$b$,
$a$  if eid is not null then$a$,
$b$  if eid is not null and (select q.jazyk from aplikace.zakaznik q where q.id = nz) = 'en' then
    update aplikace.email_zakaznik e set predmet = 'Barber changed: haircut ' || aplikace.termin_text_en(r.zacatek) || ' – Kabinet holičů',
           telo = 'Your appointment on ' || aplikace.termin_text_en(r.zacatek) || ' stays as it is; your barber will be ' || k.jmeno
                  || coalesce(E'.\nWhere: ' || k.provozovna || coalesce(', ' || k.adresa, ''), '') || E'.\n\n' || e.telo where e.id = eid;
  elsif eid is not null then$b$]);

  -- převod z Reservanta: česky a pod tím anglicky
  execute aplikace._zaplatuj('public.app_prevod_reservanto(jsonb,text,integer)', array[
$a$      insert into aplikace.email_zakaznik (typ, holic_id, strih_id, komu, predmet, telo, zkusebni)$a$,
$b$      telo := telo || E'\n\n— English —\n\nHello,\nwe are moving to a new booking system. Your appointment stays as it is – this is just a reminder and a new link in case you want to cancel it.';
      for x in select r1.zacatek, r1.konec, r1.token from aplikace.rezervace_strihu r1 where r1.id = any (nove) and r1.zakaznik_id = q.id order by r1.zacatek loop
        telo := telo || E'\n\nDate: ' || aplikace.termin_text_en(x.zacatek) || '–' || to_char(x.konec, 'FMHH24:MI') || E'\nCancel the appointment: ' || adr || x.token || '&l=en';
      end loop;
      telo := telo || E'\n\nBarber: ' || coalesce(q.holic, '') || E'\nProvider: ' || q.firma || case when q.pripominat then E'\n\nYou will get one more reminder the day before.' else '' end;
      insert into aplikace.email_zakaznik (typ, holic_id, strih_id, komu, predmet, telo, zkusebni)$b$,
$a$'Tvůj termín v novém rezervačním systému – ' || q.firma, telo, false);$a$,
$b$'Tvůj termín v novém rezervačním systému – ' || q.firma || ' / Your appointment in the new booking system', telo, false);$b$]);

  -- objednání: nový nepovinný parametr p_jazyk (starší web ho neposílá = jazyk karty se nemění)
  d := aplikace._zaplatuj('public.strih_objednej(integer,timestamp without time zone,text,text,text,boolean,integer,text,text,text,text,boolean,text)', array[
$a$p_prijmeni text DEFAULT NULL::text)$a$, $b$p_prijmeni text DEFAULT NULL::text, p_jazyk text DEFAULT NULL::text)$b$,
$a$  if exists (select 1 from aplikace.zakaznik_terminy(z.id) q where q.zacatek::date = p_z::date) then return jsonb_build_object('ok', false, 'duvod', 'den'); end if;$a$,
$b$  if p_jazyk in ('cs', 'en') then update aplikace.zakaznik set jazyk = p_jazyk where id = z.id; end if;
  if exists (select 1 from aplikace.zakaznik_terminy(z.id) q where q.zacatek::date = p_z::date) then return jsonb_build_object('ok', false, 'duvod', 'den'); end if;$b$]);
  drop function public.strih_objednej(integer,timestamp without time zone,text,text,text,boolean,integer,text,text,text,text,boolean,text);
  execute d;
end $do$;

revoke all on function public.strih_objednej(integer,timestamp without time zone,text,text,text,boolean,integer,text,text,text,text,boolean,text,text) from public;
grant execute on function public.strih_objednej(integer,timestamp without time zone,text,text,text,boolean,integer,text,text,text,text,boolean,text,text) to anon, authenticated;
drop function aplikace._zaplatuj(regprocedure, text[]);
notify pgrst, 'reload schema';
