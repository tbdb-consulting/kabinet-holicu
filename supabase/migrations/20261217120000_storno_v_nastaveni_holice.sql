-- Storno (schůzka 15. 12. 2026 a upřesnění Keksy: holič si sám zapne a nastaví částku; e-mail zákazníkovi s prosbou o úhradu).
-- PRACOVNÍ: lhůta v hodinách před termínem (výchozí 24) a to, že prosba odchází sama při pozdním zrušení zákazníkem.
alter table aplikace.strih_volby add column if not exists storno boolean not null default false,
  add column if not exists storno_castka integer, add column if not exists storno_hodin integer not null default 24;
alter table aplikace.strih_volby add constraint strih_volby_storno_check check ((storno_castka is null or storno_castka between 10 and 5000) and storno_hodin between 1 and 168 and (not storno or storno_castka is not null));
-- E-mail s prosbou o storno jde frontou jako typ 'zruseni' (předmět začíná „Storno“), aby se neměnilo omezení typů.

create or replace function aplikace.strih_storno(p_holic integer) returns jsonb language sql stable security definer set search_path to '' as $f$
  select jsonb_build_object('castka', v.storno_castka, 'hodin', v.storno_hodin) from aplikace.strih_volby v where v.holic_id = p_holic and v.storno and v.storno_castka is not null
$f$;
revoke all on function aplikace.strih_storno(integer) from public, anon, authenticated;

create or replace function public.app_strih_storno(p_zapnuto boolean, p_castka integer default null, p_hodin integer default null)
returns void language plpgsql security definer set search_path to '' as $function$
declare hid int; v aplikace.strih_volby; nc int; nh int; nz boolean;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  hid := analytika.muj_holic();
  if hid is null or not exists (select 1 from analytika.holic h where h.id = hid and h.aktivni) then raise exception 'Tohle nastavení je jen pro holiče.' using errcode = '42501'; end if;
  insert into aplikace.strih_volby (holic_id) values (hid) on conflict do nothing;
  select * into v from aplikace.strih_volby where holic_id = hid;
  nz := coalesce(p_zapnuto, v.storno); nc := coalesce(p_castka, v.storno_castka); nh := coalesce(p_hodin, v.storno_hodin);
  if nc is not null and nc not between 10 and 5000 then raise exception 'Storno zadej od 10 do 5000 Kč.'; end if;
  if nh not between 1 and 168 then raise exception 'Lhůtu zadej od 1 do 168 hodin.'; end if;
  if nz and nc is null then raise exception 'Zadej částku storna.'; end if;
  if nz is distinct from v.storno or nc is distinct from v.storno_castka or nh is distinct from v.storno_hodin then
    insert into aplikace.zmena (kdo, oblast, klic, pred, po, firma_id) values (aplikace.kdo(), 'holic_storno', hid::text,
      jsonb_build_object('storno', v.storno, 'castka', v.storno_castka, 'hodin', v.storno_hodin), jsonb_build_object('storno', nz, 'castka', nc, 'hodin', nh),
      (select h.firma_id from analytika.holic h where h.id = hid));
    update aplikace.strih_volby set storno = nz, storno_castka = nc, storno_hodin = nh, kdy = now() where holic_id = hid;
  end if;
end $function$;
revoke all on function public.app_strih_storno(boolean, integer, integer) from public, anon;
grant execute on function public.app_strih_storno(boolean, integer, integer) to authenticated;

do $$
declare d text; n text;
begin
  d := pg_get_functiondef('public.app_strih_volby(boolean, boolean, jsonb)'::regprocedure);
  n := replace(d, $q$'nabidka_dni', coalesce(v.nabidka_dni, 25),$q$, $q$'nabidka_dni', coalesce(v.nabidka_dni, 25), 'storno', coalesce(v.storno, false), 'storno_castka', v.storno_castka, 'storno_hodin', coalesce(v.storno_hodin, 24),$q$);
  if n = d then raise exception 'app_strih_volby'; end if;
  execute n;

  d := pg_get_functiondef('public.strih_objednani(boolean, text)'::regprocedure);
  n := replace(d, $q$'trainee', h.trainee, 'volne'$q$, $q$'trainee', h.trainee, 'storno', aplikace.strih_storno(h.id), 'volne'$q$);
  if n = d then raise exception 'strih_objednani'; end if;
  execute n;

  d := pg_get_functiondef('public.strih_muj(text)'::regprocedure);
  n := replace(d, $q$'sluzba', r.sluzba,$q$, $q$'sluzba', r.sluzba,
    'storno', case when r.zruseno is null and r.zacatek > aplikace.ted(r.zkusebni) then aplikace.strih_storno(r.holic_id)
                || jsonb_build_object('plati', r.zacatek - aplikace.ted(r.zkusebni) < make_interval(hours => (aplikace.strih_storno(r.holic_id) ->> 'hodin')::int)) end,$q$);
  if n = d then raise exception 'strih_muj'; end if;
  execute n;

  d := pg_get_functiondef('public.strih_muj_zrus(text)'::regprocedure);
  n := replace(d, $q$dal int := 0; nabidnuto boolean := false;$q$, $q$dal int := 0; nabidnuto boolean := false; st jsonb; sc int; ze text; ib text; poslano boolean := false;$q$);
  if n = d then raise exception 'strih_muj_zrus 1'; end if;
  d := n; n := replace(d, $q$  insert into aplikace.zprava (od_email, od_role, cil, komu_holic_id, text, email)$q$, $q$  -- storno: zrušení po lhůtě, kterou si holič nastavil → zákazník dostane e-mail s prosbou o úhradu
  st := aplikace.strih_storno(r.holic_id);
  if st is not null and r.zacatek - ted < make_interval(hours => (st ->> 'hodin')::int) then
    sc := (st ->> 'castka')::int;
    select lower(z.email) into ze from aplikace.zakaznik z where z.id = r.zakaznik_id;
    if ze is not null then
      select nullif(btrim(p.iban), '') into ib from aplikace.prijem_volby p where p.holic_id = r.holic_id;
      insert into aplikace.email_zakaznik (typ, holic_id, strih_id, komu, predmet, telo, zkusebni)
      values ('zruseni', r.holic_id, r.id, ze, 'Storno: střih ' || aplikace.termin_text(r.zacatek) || ' – Kabinet holičů',
        'Dobrý den,' || E'\n\n' || 'termín ' || aplikace.termin_text(r.zacatek) || ' jste zrušili méně než ' || (st ->> 'hodin') || ' h předem. Křeslo na tu dobu už mám zaplacené a nestihnu ho obsadit.'
        || E'\n\n' || 'Prosím vás proto o úhradu storna ' || sc || ' Kč.' || coalesce(E'\n' || 'Účet: ' || ib, '')
        || E'\n\n' || 'Děkuji.' || E'\n' || coalesce((select coalesce(h.zobrazene, h.jmeno) from analytika.holic h where h.id = r.holic_id), ''),
        r.zkusebni and coalesce((select z.zkusebni from aplikace.zakaznik z where z.id = r.zakaznik_id), false));
      poslano := true;
    end if;
  end if;
  insert into aplikace.zprava (od_email, od_role, cil, komu_holic_id, text, email)$q$);
  if n = d then raise exception 'strih_muj_zrus 2'; end if;
  d := n; n := replace(d, $q$                    when nabidnuto then ' Nebylo ho komu nabídnout.' else '' end$q$, $q$                    when nabidnuto then ' Nebylo ho komu nabídnout.' else '' end
            || case when poslano then ' Zrušil po lhůtě – poslal jsem mu e-mail s prosbou o storno ' || sc || ' Kč.'
                    when sc is not null then ' Zrušil po lhůtě, ale nemá e-mail – o storno ho požádej sám.' else '' end$q$);
  if n = d then raise exception 'strih_muj_zrus 3'; end if;
  d := n; n := replace(d, $q$return jsonb_build_object('ok', true, 'termin', aplikace.termin_text(r.zacatek));$q$, $q$return jsonb_build_object('ok', true, 'termin', aplikace.termin_text(r.zacatek), 'storno', sc);$q$);
  if n = d then raise exception 'strih_muj_zrus 4'; end if;
  execute n;
end $$;
