-- Pravidla storna podle výběru Keksy 17. 12. 2026: prosbu posílá holič tlačítkem až po termínu a jen když zůstal prázdný; „Nepřišel“ u proběhlého střihu;
-- přidělený zákazník (bez výběru holiče) storno neplatí; e-mail vede na stránku s účtem a QR kódem; zaplacení se neeviduje.
alter table aplikace.rezervace_strihu add column if not exists storno_stav text, add column if not exists storno_castka integer, add column if not exists neprisel timestamptz;
alter table aplikace.rezervace_strihu add constraint rezervace_strihu_storno_stav_check check (storno_stav is null or storno_stav in ('ceka', 'poslano', 'neplati'));

create or replace function aplikace.storno_email(p_strih bigint, p_neprisel boolean) returns bigint language plpgsql security definer set search_path to '' as $function$
declare r aplikace.rezervace_strihu; z aplikace.zakaznik; ib text; nid bigint;
begin
  select * into r from aplikace.rezervace_strihu where id = p_strih;
  select * into z from aplikace.zakaznik where id = r.zakaznik_id;
  if z.email is null or r.storno_castka is null then return null; end if;
  if r.token is null then
    r.token := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
    update aplikace.rezervace_strihu set token = r.token where id = r.id;
  end if;
  select nullif(btrim(p.iban), '') into ib from aplikace.prijem_volby p where p.holic_id = r.holic_id;
  insert into aplikace.email_zakaznik (typ, holic_id, strih_id, komu, predmet, telo, zkusebni)
  values ('zruseni', r.holic_id, r.id, lower(z.email), 'Storno: střih ' || aplikace.termin_text(r.zacatek) || ' – Kabinet holičů',
    'Dobrý den,' || E'\n\n' || case when p_neprisel then 'na termín ' || aplikace.termin_text(r.zacatek) || ' jste nepřišli a nezrušili ho.'
                                  else 'termín ' || aplikace.termin_text(r.zacatek) || ' jste zrušili na poslední chvíli a už se ho nepodařilo obsadit.' end
    || ' Křeslo na tu dobu mám zaplacené.' || E'\n\n' || 'Prosím vás proto o úhradu storna ' || r.storno_castka || ' Kč.' || coalesce(E'\n' || 'Účet: ' || ib, '')
    || E'\n' || 'Platba QR kódem: ' || replace(aplikace.termin_adresa(), '?t=', '?s=') || r.token
    || E'\n\n' || 'Děkuji.' || E'\n' || coalesce((select coalesce(h.zobrazene, h.jmeno) from analytika.holic h where h.id = r.holic_id), ''),
    r.zkusebni and z.zkusebni) returning id into nid;
  update aplikace.rezervace_strihu set storno_stav = 'poslano' where id = r.id;
  return nid;
end $function$;
revoke all on function aplikace.storno_email(bigint, boolean) from public, anon, authenticated;

create or replace function public.strih_muj_zrus(p_token text)
 returns jsonb language plpgsql security definer set search_path to '' as $function$
declare r aplikace.rezervace_strihu; v aplikace.strih_volby; ted timestamp; dal int := 0; nabidnuto boolean := false; st jsonb; sc int;
begin
  if p_token is null or length(p_token) < 32 then return jsonb_build_object('ok', false, 'duvod', 'neplatna'); end if;
  select * into r from aplikace.rezervace_strihu where token = p_token for update;
  if not found then return jsonb_build_object('ok', false, 'duvod', 'neplatna'); end if;
  if r.zruseno is not null then return jsonb_build_object('ok', false, 'duvod', 'zruseno'); end if;
  ted := aplikace.ted(r.zkusebni);
  if r.zacatek <= ted then return jsonb_build_object('ok', false, 'duvod', 'probehlo'); end if;
  select * into v from aplikace.strih_volby where holic_id = r.holic_id;
  -- storno: zrušení po lhůtě u zákazníka, který si holiče vybral → čeká, až holič po termínu prosbu pošle (jen když termín zůstal prázdný)
  st := aplikace.strih_storno(r.holic_id);
  if st is not null and not coalesce(r.bez_preference, false) and r.zacatek - ted < make_interval(hours => (st ->> 'hodin')::int) then sc := (st ->> 'castka')::int; end if;
  update aplikace.rezervace_strihu set zruseno = now(), storno_stav = case when sc is not null then 'ceka' end, storno_castka = sc where id = r.id;
  -- na poslední chvíli (nejvýš 24 pracovních hodin do začátku, víc než hodina): termín se sám nabídne dalším zákazníkům, pokud to holič nevypnul
  if coalesce(v.zruseni_nabidnout, true) and r.zacatek - interval '1 hour' > ted and aplikace.prac_hodin(ted, r.zacatek) <= 24 then
    nabidnuto := true; dal := aplikace.strih_nabidni_dalsim(r.id);
  end if;
  insert into aplikace.zprava (od_email, od_role, cil, komu_holic_id, text, email)
  values ('zakaznik', 'Zákazník', 'holic', r.holic_id,
          'Zákazník ' || r.zakaznik || ' zrušil termín ' || aplikace.termin_text(r.zacatek) || coalesce(' (' || r.sluzba || ')', '') || '. Termín je zase volný.'
            || case when nabidnuto and dal > 0 then ' Nabídl jsem ho tvým dalším zákazníkům (' || dal || ').'
                    when nabidnuto then ' Nebylo ho komu nabídnout.' else '' end
            || case when sc is not null then ' Zrušil po lhůtě. Když termín zůstane prázdný, můžeš ho po termínu požádat o storno ' || sc || ' Kč – tlačítko najdeš v Můj den.' else '' end
            || case when r.zkusebni then ' [zkušební data]' else '' end, coalesce(v.zruseni_emailem, true));
  return jsonb_build_object('ok', true, 'termin', aplikace.termin_text(r.zacatek), 'storno', sc);
end $function$;

create or replace function public.strih_muj(p_token text)
 returns jsonb language plpgsql stable security definer set search_path to '' as $function$
declare r aplikace.rezervace_strihu; pid int; st jsonb;
begin
  if p_token is null or length(p_token) < 32 then return jsonb_build_object('stav', 'neplatna'); end if;
  select * into r from aplikace.rezervace_strihu where token = p_token;
  if not found then return jsonb_build_object('stav', 'neplatna'); end if;
  pid := aplikace.strih_kde(r.holic_id, r.zacatek);
  if not coalesce(r.bez_preference, false) then st := aplikace.strih_storno(r.holic_id); end if;
  return jsonb_build_object('stav', case when r.zruseno is not null then 'zruseno' when r.zacatek <= aplikace.ted(r.zkusebni) then 'probehlo' else 'platny' end,
    'termin', aplikace.termin_text(r.zacatek) || '–' || to_char(r.konec, 'FMHH24:MI'), 'sluzba', r.sluzba,
    'storno', case when r.zruseno is null and r.zacatek > aplikace.ted(r.zkusebni) then st
                || jsonb_build_object('plati', r.zacatek - aplikace.ted(r.zkusebni) < make_interval(hours => (st ->> 'hodin')::int)) end,
    'storno_platba', case when r.storno_stav = 'poslano' then jsonb_build_object('castka', r.storno_castka, 'neprisel', r.neprisel is not null,
                'iban', (select nullif(btrim(p.iban), '') from aplikace.prijem_volby p where p.holic_id = r.holic_id)) end,
    'holic', (select coalesce(h.zobrazene, h.jmeno) from analytika.holic h where h.id = r.holic_id), 'o_mne', (select h.o_mne from analytika.holic h where h.id = r.holic_id),
    'provozovna', (select p.nazev from analytika.provozovna p where p.id = pid), 'adresa', (select p.adresa from analytika.provozovna p where p.id = pid));
end $function$;

-- Holič: co čeká na rozhodnutí o stornu (zrušeno po lhůtě)
create or replace function public.app_storno() returns jsonb language plpgsql stable security definer set search_path to '' as $function$
declare hid int;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  hid := analytika.muj_holic();
  if hid is null then return '[]'::jsonb; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'termin', aplikace.termin_text(r.zacatek), 'jmeno', split_part(btrim(r.zakaznik), ' ', 1), 'prijmeni', z.prijmeni, 'castka', r.storno_castka,
            'po_terminu', r.zacatek <= aplikace.ted(r.zkusebni), 'ma_email', z.email is not null,
            'obsazeno', exists (select 1 from aplikace.rezervace_strihu s where s.holic_id = r.holic_id and s.zacatek = r.zacatek and s.zruseno is null)) order by r.zacatek), '[]'::jsonb)
            from aplikace.rezervace_strihu r left join aplikace.zakaznik z on z.id = r.zakaznik_id
           where r.holic_id = hid and r.storno_stav = 'ceka' and r.zacatek > aplikace.ted(r.zkusebni) - interval '30 days');
end $function$;
revoke all on function public.app_storno() from public, anon;
grant execute on function public.app_storno() to authenticated;

create or replace function public.app_storno_posli(p_strih_id bigint, p_poslat boolean default true) returns jsonb language plpgsql security definer set search_path to '' as $function$
declare hid int; r aplikace.rezervace_strihu;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  hid := analytika.muj_holic();
  select * into r from aplikace.rezervace_strihu where id = p_strih_id and holic_id = hid and storno_stav = 'ceka' for update;
  if not found then raise exception 'Tohle storno už je vyřízené.'; end if;
  if not coalesce(p_poslat, true) then
    update aplikace.rezervace_strihu set storno_stav = 'neplati' where id = r.id;
    return jsonb_build_object('ok', true, 'poslano', false);
  end if;
  if r.zacatek > aplikace.ted(r.zkusebni) then raise exception 'Prosbu jde poslat až po termínu.'; end if;
  if exists (select 1 from aplikace.rezervace_strihu s where s.holic_id = r.holic_id and s.zacatek = r.zacatek and s.zruseno is null) then
    update aplikace.rezervace_strihu set storno_stav = 'neplati' where id = r.id;
    return jsonb_build_object('ok', true, 'poslano', false, 'duvod', 'obsazeno');
  end if;
  if aplikace.storno_email(r.id, false) is null then raise exception 'Zákazník nemá e-mail – požádej ho sám.'; end if;
  return jsonb_build_object('ok', true, 'poslano', true);
end $function$;
revoke all on function public.app_storno_posli(bigint, boolean) from public, anon;
grant execute on function public.app_storno_posli(bigint, boolean) to authenticated;

-- Holič: zákazník nepřišel (proběhlý nezaplacený střih, nejdéle 7 dní zpět)
create or replace function public.app_strih_neprisel(p_strih_id bigint) returns jsonb language plpgsql security definer set search_path to '' as $function$
declare hid int; r aplikace.rezervace_strihu; st jsonb; poslano boolean := false; duvod text;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  hid := analytika.muj_holic();
  select * into r from aplikace.rezervace_strihu where id = p_strih_id and holic_id = hid and zruseno is null for update;
  if not found then raise exception 'Střih jsem nenašel.'; end if;
  if r.neprisel is not null then raise exception 'U tohohle střihu už je zapsáno, že zákazník nepřišel.'; end if;
  if r.zacatek > aplikace.ted(r.zkusebni) then raise exception 'Termín ještě nezačal.'; end if;
  if r.zacatek < aplikace.ted(r.zkusebni) - interval '7 days' then raise exception 'To už je moc dávno.'; end if;
  if exists (select 1 from aplikace.prijem p where p.strih_id = r.id and p.zruseno is null) then raise exception 'Střih je zaplacený.'; end if;
  st := aplikace.strih_storno(hid);
  update aplikace.rezervace_strihu set neprisel = now(), storno_castka = case when st is not null and not coalesce(bez_preference, false) then (st ->> 'castka')::int end where id = r.id;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po, firma_id) values (aplikace.kdo(), 'strih_neprisel', r.id::text, jsonb_build_object('neprisel', null), jsonb_build_object('neprisel', now()),
    (select h.firma_id from analytika.holic h where h.id = hid));
  if st is null then duvod := 'vypnuto';
  elsif coalesce(r.bez_preference, false) then duvod := 'prideleny';
  elsif aplikace.storno_email(r.id, true) is null then duvod := 'bez_emailu';
  else poslano := true; end if;
  return jsonb_build_object('ok', true, 'poslano', poslano, 'duvod', duvod, 'castka', (st ->> 'castka')::int);
end $function$;
revoke all on function public.app_strih_neprisel(bigint) from public, anon;
grant execute on function public.app_strih_neprisel(bigint) to authenticated;

do $$
declare d text; n text;
begin
  d := pg_get_functiondef('public.app_moje_strihy(integer)'::regprocedure);
  n := replace(d, $q$'pujde_zrusit', r.zacatek > aplikace.ted(r.zkusebni),$q$, $q$'neprisel', r.neprisel is not null, 'zacal', r.zacatek <= aplikace.ted(r.zkusebni), 'pujde_zrusit', r.zacatek > aplikace.ted(r.zkusebni),$q$);
  if n = d then raise exception 'app_moje_strihy'; end if;
  execute n;
end $$;
