-- Zrušení termínu zákazníkem (Keksa 9. 12. 2026): holič se o něm dozví i e-mailem a termín zrušený na poslední chvíli
-- se sám nabídne jeho dalším zákazníkům. Obojí si holič vypíná ve svém nastavení (výchozí: zapnuto).

alter table aplikace.strih_volby add column if not exists zruseni_emailem boolean not null default true,
                                 add column if not exists zruseni_nabidnout boolean not null default true;

-- Nabídka uvolněného termínu dalším zákazníkům téhož holiče (stejná pravidla jako v app_strih_zrus). Vrací počet oslovených.
create or replace function aplikace.strih_nabidni_dalsim(p_strih_id bigint) returns int language plpgsql security definer set search_path to '' as $$
declare r aplikace.rezervace_strihu; uid bigint; k record; tok text; h text; dal int := 0;
begin
  select * into r from aplikace.rezervace_strihu where id = p_strih_id;
  if not found then return 0; end if;
  select coalesce(x.zobrazene, x.jmeno) into h from analytika.holic x where x.id = r.holic_id;
  insert into aplikace.strih_uvolneny (strih_id, holic_id, zacatek, konec, zkusebni) values (r.id, r.holic_id, r.zacatek, r.konec, r.zkusebni) returning id into uid;
  for k in select c.id, c.email from aplikace.zakaznik c left join aplikace.strih_volby v on v.holic_id = c.holic_id
            where c.holic_id = r.holic_id and c.email is not null and c.id is distinct from r.zakaznik_id and c.zkusebni = r.zkusebni
              and coalesce(c.nabizet_termin, v.nabizet_termin, true)
              and not exists (select 1 from aplikace.rezervace_strihu x where x.zakaznik_id = c.id and x.zruseno is null and x.zacatek < r.konec and x.konec > r.zacatek)
            order by (c.nabizet_termin is true) desc, c.id limit 30 loop
    tok := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
    insert into aplikace.strih_uvolneny_komu (uvolneny_id, zakaznik_id, token) values (uid, k.id, tok);
    insert into aplikace.email_zakaznik (typ, holic_id, strih_id, komu, predmet, telo, zkusebni)
      values ('volny', r.holic_id, null, lower(k.email), 'Uvolnil se termín: ' || aplikace.termin_text(r.zacatek) || ' – Kabinet holičů',
        E'Dobrý den,\nuvolnil se u mě termín. Pokud se vám hodí, potvrďte ho na odkazu níže.'
        || E'\n\nProvozovatel: Kabinet holičů\nTermín: ' || aplikace.termin_text(r.zacatek) || '–' || to_char(r.konec, 'FMHH24:MI') || E'\nHolič: ' || coalesce(h, '')
        || E'\n\nPotvrdit termín: ' || replace(aplikace.termin_adresa(), '?t=', '?u=') || tok
        || E'\n\nTermín dostane ten, kdo ho potvrdí první. Nabídka končí hodinu před začátkem.', r.zkusebni);
    dal := dal + 1;
  end loop;
  return dal;
end $$;
revoke all on function aplikace.strih_nabidni_dalsim(bigint) from public, anon, authenticated;

create or replace function public.strih_muj_zrus(p_token text) returns jsonb language plpgsql security definer set search_path to '' as $$
declare r aplikace.rezervace_strihu; v aplikace.strih_volby; ted timestamp; dal int := 0; nabidnuto boolean := false;
begin
  if p_token is null or length(p_token) < 32 then return jsonb_build_object('ok', false, 'duvod', 'neplatna'); end if;
  select * into r from aplikace.rezervace_strihu where token = p_token for update;
  if not found then return jsonb_build_object('ok', false, 'duvod', 'neplatna'); end if;
  if r.zruseno is not null then return jsonb_build_object('ok', false, 'duvod', 'zruseno'); end if;
  ted := aplikace.ted(r.zkusebni);
  if r.zacatek <= ted then return jsonb_build_object('ok', false, 'duvod', 'probehlo'); end if;
  select * into v from aplikace.strih_volby where holic_id = r.holic_id;
  update aplikace.rezervace_strihu set zruseno = now() where id = r.id;
  -- na poslední chvíli (nejvýš 24 pracovních hodin do začátku, víc než hodina): termín se sám nabídne dalším zákazníkům, pokud to holič nevypnul
  if coalesce(v.zruseni_nabidnout, true) and r.zacatek - interval '1 hour' > ted and aplikace.prac_hodin(ted, r.zacatek) <= 24 then
    nabidnuto := true; dal := aplikace.strih_nabidni_dalsim(r.id);
  end if;
  insert into aplikace.zprava (od_email, od_role, cil, komu_holic_id, text, email)
  values ('zakaznik', 'Zákazník', 'holic', r.holic_id,
          'Zákazník ' || r.zakaznik || ' zrušil termín ' || aplikace.termin_text(r.zacatek) || coalesce(' (' || r.sluzba || ')', '') || '. Termín je zase volný.'
            || case when nabidnuto and dal > 0 then ' Nabídl jsem ho tvým dalším zákazníkům (' || dal || ').'
                    when nabidnuto then ' Nebylo ho komu nabídnout.' else '' end
            || case when r.zkusebni then ' [zkušební data]' else '' end, coalesce(v.zruseni_emailem, true));
  return jsonb_build_object('ok', true, 'termin', aplikace.termin_text(r.zacatek));
end $$;

-- Nastavení holiče: app_strih_volby nově vrací i obě volby; ukládá je app_strih_volby_zruseni.
do $$ declare d text := pg_get_functiondef('public.app_strih_volby(boolean,boolean,jsonb)'::regprocedure); n text;
begin
  if position('zruseni_emailem' in d) > 0 then return; end if;
  n := replace(d, '''pripominat'', coalesce(v.pripominat, true),', '''pripominat'', coalesce(v.pripominat, true), ''zruseni_emailem'', coalesce(v.zruseni_emailem, true), ''zruseni_nabidnout'', coalesce(v.zruseni_nabidnout, true),');
  if n = d then raise exception 'app_strih_volby: místo pro úpravu jsem nenašel'; end if;
  execute n;
end $$;

create or replace function public.app_strih_volby_zruseni(p_emailem boolean, p_nabidnout boolean) returns void language plpgsql security definer set search_path to '' as $$
declare hid int;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  hid := analytika.muj_holic();
  if hid is null or not exists (select 1 from analytika.holic h where h.id = hid and h.aktivni) then raise exception 'E-maily zákazníkům jsou jen pro holiče.' using errcode = '42501'; end if;
  insert into aplikace.strih_volby (holic_id) values (hid) on conflict do nothing;
  update aplikace.strih_volby set zruseni_emailem = coalesce(p_emailem, zruseni_emailem), zruseni_nabidnout = coalesce(p_nabidnout, zruseni_nabidnout), kdy = now() where holic_id = hid;
end $$;
revoke all on function public.app_strih_volby_zruseni(boolean, boolean) from public, anon;
grant execute on function public.app_strih_volby_zruseni(boolean, boolean) to authenticated;
