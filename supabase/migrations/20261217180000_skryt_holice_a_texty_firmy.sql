-- Skrýt holiče pro zákazníky a jednotné texty e-mailů za firmu (výběr Keksy 17. 12. 2026 z rozboru Reservanta, body 1 a 8).
-- 1) analytika.holic.skryt_objednani: holič se nenabízí na stránce pro zákazníka, nedostává zákazníky bez výběru holiče
--    a jeho termíny se nenabízejí v e-mailu „termíny u kolegů“. V rozpisu, nájmu a aplikaci zůstává, sám si zákazníka zapsat smí.
-- 2) aplikace.firma_texty: úvodní texty e-mailů za firmu. Pořadí: vlastní text holiče › text firmy › výchozí text aplikace.

alter table analytika.holic add column if not exists skryt_objednani boolean not null default false;

create table if not exists aplikace.firma_texty (
  firma_id int primary key references analytika.firma(id),
  text_potvrzeni text, text_pripomenuti text, text_zruseni text, text_nabidka text,
  kdy timestamptz not null default now(), kdo text);
alter table aplikace.firma_texty enable row level security;

create or replace function aplikace.firma_text(p_holic int, p_typ text) returns text
language sql stable security definer set search_path to '' as $$
  select nullif(btrim(case p_typ when 'potvrzeni' then t.text_potvrzeni when 'pripomenuti' then t.text_pripomenuti
                                 when 'zruseni' then t.text_zruseni when 'nabidka' then t.text_nabidka end), '')
    from aplikace.firma_texty t where t.firma_id = aplikace.firma_holice(p_holic)
$$;
revoke all on function aplikace.firma_text(int, text) from public, anon, authenticated;

-- úpravy stávajících funkcí náhradou v jejich znění; každá náhrada musí sedět přesně tolikrát, kolikrát se čeká
do $do$
declare
  d text;
begin
  insert into aplikace.zmena (kdo, oblast, klic, pred, po)
  select 'migrace', 'funkce_pred_zmenou', p.oid::regprocedure::text, to_jsonb(pg_get_functiondef(p.oid)), to_jsonb('20261217180000_skryt_holice_a_texty_firmy'::text)
    from pg_proc p where p.oid in ('public.strih_objednani'::regproc, 'public.strih_objednej'::regproc, 'aplikace.strih_email'::regproc,
                                   'aplikace.nabidka_pozdeji_do_fronty'::regproc, 'public.app_strih_volby'::regproc, 'public.app_uzivatele'::regproc);

  -- strih_objednani: skrytý holič se nenabízí
  d := pg_get_functiondef('public.strih_objednani'::regproc);
  if (length(d) - length(replace(d, $q$where h.aktivni and h.zkusebni = zk and aplikace.faze3_stav(h.id)$q$, ''))) / length($q$where h.aktivni and h.zkusebni = zk and aplikace.faze3_stav(h.id)$q$) <> 1 then raise exception 'strih_objednani: náhrada nesedí'; end if;
  execute replace(d, $q$where h.aktivni and h.zkusebni = zk and aplikace.faze3_stav(h.id)$q$, $q$where h.aktivni and not h.skryt_objednani and h.zkusebni = zk and aplikace.faze3_stav(h.id)$q$);

  -- strih_objednej: bez výběru holiče se skrytý nevybere, s výběrem se odmítne
  d := pg_get_functiondef('public.strih_objednej'::regproc);
  if position($q$where h.aktivni and h.zkusebni = zk and h.bez_preference and$q$ in d) = 0 or position($q$where h.id = hid and h.aktivni and h.zkusebni = zk and$q$ in d) = 0 then raise exception 'strih_objednej: náhrada nesedí'; end if;
  d := replace(d, $q$where h.aktivni and h.zkusebni = zk and h.bez_preference and$q$, $q$where h.aktivni and not h.skryt_objednani and h.zkusebni = zk and h.bez_preference and$q$);
  d := replace(d, $q$where h.id = hid and h.aktivni and h.zkusebni = zk and$q$, $q$where h.id = hid and h.aktivni and not h.skryt_objednani and h.zkusebni = zk and$q$);
  execute d;

  -- strih_email: text firmy před výchozím textem
  d := pg_get_functiondef('aplikace.strih_email'::regproc);
  if position($q$, ''), aplikace.strih_vychozi_text(p_typ));$q$ in d) = 0 then raise exception 'strih_email: náhrada nesedí'; end if;
  execute replace(d, $q$, ''), aplikace.strih_vychozi_text(p_typ));$q$, $q$, ''), aplikace.firma_text(r.holic_id, p_typ), aplikace.strih_vychozi_text(p_typ));$q$);

  -- nabidka_pozdeji_do_fronty: text firmy a bez skrytých kolegů
  d := pg_get_functiondef('aplikace.nabidka_pozdeji_do_fronty'::regproc);
  if position($q$, ''), aplikace.strih_vychozi_text('nabidka'))$q$ in d) = 0 or position($q$h.aktivni and h.zkusebni = r0.zkusebni and h.bez_preference$q$ in d) = 0 then raise exception 'nabidka_pozdeji_do_fronty: náhrada nesedí'; end if;
  d := replace(d, $q$, ''), aplikace.strih_vychozi_text('nabidka'))$q$, $q$, ''), aplikace.firma_text(x.holic_id, 'nabidka'), aplikace.strih_vychozi_text('nabidka'))$q$);
  d := replace(d, $q$h.aktivni and h.zkusebni = r0.zkusebni and h.bez_preference$q$, $q$h.aktivni and not h.skryt_objednani and h.zkusebni = r0.zkusebni and h.bez_preference$q$);
  execute d;

  -- app_strih_volby: „výchozí“ text, který holič vidí, je text firmy, pokud ho firma má
  d := pg_get_functiondef('public.app_strih_volby'::regproc);
  if position($q$aplikace.strih_vychozi_text('potvrzeni')$q$ in d) = 0 then raise exception 'app_strih_volby: náhrada nesedí'; end if;
  execute regexp_replace(d, $q$aplikace\.strih_vychozi_text\('(\w+)'\)$q$, $q$coalesce(aplikace.firma_text(hid, '\1'), aplikace.strih_vychozi_text('\1'))$q$, 'g');

  -- app_uzivatele: vrací i přepínač
  d := pg_get_functiondef('public.app_uzivatele'::regproc);
  if position($q$'holic_id', h.id, 'email',$q$ in d) = 0 then raise exception 'app_uzivatele: náhrada nesedí'; end if;
  execute replace(d, $q$'holic_id', h.id, 'email',$q$, $q$'holic_id', h.id, 'skryt', h.skryt_objednani, 'email',$q$);
end $do$;

create or replace function public.app_holic_skryt(p_holic_id integer, p_skryt boolean) returns void
language plpgsql security definer set search_path to '' as $$
declare h analytika.holic;
begin
  perform aplikace.uz_jen_majitel();
  h := aplikace.uz_holic(p_holic_id);
  if p_skryt is null or h.skryt_objednani = p_skryt then return; end if;
  update analytika.holic set skryt_objednani = p_skryt where id = h.id;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'holic_skryt_objednani', h.id::text, to_jsonb(h.skryt_objednani), to_jsonb(p_skryt));
end $$;
revoke all on function public.app_holic_skryt(integer, boolean) from public, anon;
grant execute on function public.app_holic_skryt(integer, boolean) to authenticated;

create or replace function public.app_firma_texty(p_texty jsonb default null) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare f int; t aplikace.firma_texty; pred jsonb;
begin
  perform aplikace.uz_jen_majitel();
  f := aplikace.firma_ted();
  if p_texty is not null then
    if exists (select 1 from jsonb_each_text(p_texty) x where length(x.value) > 1500) then raise exception 'Text e-mailu je moc dlouhý (nejvýš 1500 znaků).'; end if;
    select to_jsonb(x) into pred from aplikace.firma_texty x where x.firma_id = f;
    insert into aplikace.firma_texty (firma_id) values (f) on conflict do nothing;
    update aplikace.firma_texty set
      text_potvrzeni = case when p_texty ? 'potvrzeni' then nullif(btrim(p_texty ->> 'potvrzeni'), '') else text_potvrzeni end,
      text_pripomenuti = case when p_texty ? 'pripomenuti' then nullif(btrim(p_texty ->> 'pripomenuti'), '') else text_pripomenuti end,
      text_zruseni = case when p_texty ? 'zruseni' then nullif(btrim(p_texty ->> 'zruseni'), '') else text_zruseni end,
      text_nabidka = case when p_texty ? 'nabidka' then nullif(btrim(p_texty ->> 'nabidka'), '') else text_nabidka end,
      kdy = now(), kdo = aplikace.kdo()
     where firma_id = f;
    insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'firma_texty', f::text, pred, (select to_jsonb(x) from aplikace.firma_texty x where x.firma_id = f));
  end if;
  select * into t from aplikace.firma_texty where firma_id = f;
  return jsonb_build_object(
    'texty', jsonb_build_object('potvrzeni', t.text_potvrzeni, 'pripomenuti', t.text_pripomenuti, 'zruseni', t.text_zruseni, 'nabidka', t.text_nabidka),
    'vychozi', jsonb_build_object('potvrzeni', aplikace.strih_vychozi_text('potvrzeni'), 'pripomenuti', aplikace.strih_vychozi_text('pripomenuti'),
                                  'zruseni', aplikace.strih_vychozi_text('zruseni'), 'nabidka', aplikace.strih_vychozi_text('nabidka')),
    'vlastni', (select count(*) from aplikace.strih_volby v join analytika.holic h on h.id = v.holic_id
                 where h.aktivni and aplikace.firma_holice(h.id) = f
                   and coalesce(nullif(btrim(v.text_potvrzeni), ''), nullif(btrim(v.text_pripomenuti), ''), nullif(btrim(v.text_zruseni), ''), nullif(btrim(v.text_nabidka), '')) is not null));
end $$;
revoke all on function public.app_firma_texty(jsonb) from public, anon;
grant execute on function public.app_firma_texty(jsonb) to authenticated;
