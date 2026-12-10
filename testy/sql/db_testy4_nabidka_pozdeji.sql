-- Nabídka termínů e-mailem později (10. 12. 2026): zápis holičem, odeslání ve správný den, objednání z odkazu, zrušení a případ,
-- kdy se zákazník mezitím objedná sám. Běží jako Testovací holič (č. 47) nad jeho zkušebními zákazníky.
-- Celý blok končí výjimkou „VYSLEDEK {…}“ – tím se VŠECHNO vrátí, v databázi nezůstane nic. Správně je "chyby": [].
-- Naposledy 10. 12. 2026: {"chyby": [], "terminu": 8, "prvni": "středa 20. 1. 2027 v 9:00"}.
-- Počítá se střihy zkušebních zákazníků bez dalšího termínu: jeden s e-mailem (A), jeden bez e-mailu (B), další dva s e-mailem (C, D).
do $$
declare chyby text[] := '{}'; v jsonb := '{}'; x jsonb; e47 text; ea text; sa bigint; sb bigint; sc bigint; sd bigint; se bigint; za bigint; zc bigint; n int; tok text; ter timestamp[]; em record; q text;
begin
  execute $f$create function pg_temp.jako(p_email text) returns void language sql as
    $q$ select set_config('request.jwt.claims', jsonb_build_object('sub', coalesce((select u.id from auth.users u where u.email = p_email), gen_random_uuid()), 'email', p_email, 'role', 'authenticated')::text, true) $q$ $f$;
  select email into e47 from analytika.holic where id = 47;
  select email into ea from analytika.opravneni where role = 'admin' order by email limit 1;
  -- střihy od dneška: zákazník bez pozdějšího termínu
  select r.id, r.zakaznik_id into sa, za from aplikace.rezervace_strihu r join aplikace.zakaznik z on z.id = r.zakaznik_id
   where r.holic_id = 47 and r.zruseno is null and r.zkusebni and z.zkusebni and z.email is not null and r.zacatek::date >= (now() at time zone 'Europe/Prague')::date
     and not exists (select 1 from aplikace.rezervace_strihu s where s.zakaznik_id = z.id and s.zruseno is null and s.id <> r.id and s.zacatek > r.zacatek - interval '1 day') order by r.zacatek, r.id limit 1;
  select r.id into sb from aplikace.rezervace_strihu r join aplikace.zakaznik z on z.id = r.zakaznik_id
   where r.holic_id = 47 and r.zruseno is null and z.email is null and r.zacatek::date >= (now() at time zone 'Europe/Prague')::date order by r.zacatek limit 1;
  select r.id, r.zakaznik_id into sc, zc from aplikace.rezervace_strihu r join aplikace.zakaznik z on z.id = r.zakaznik_id
   where r.holic_id = 47 and r.zruseno is null and r.zkusebni and z.zkusebni and z.email is not null and r.id <> sa and r.zacatek::date >= (now() at time zone 'Europe/Prague')::date
     and not exists (select 1 from aplikace.rezervace_strihu s where s.zakaznik_id = z.id and s.zruseno is null and s.id <> r.id and s.zacatek > r.zacatek - interval '1 day') order by r.zacatek, r.id limit 1;
  select r.id into sd from aplikace.rezervace_strihu r join aplikace.zakaznik z on z.id = r.zakaznik_id
   where r.holic_id = 47 and r.zruseno is null and r.zkusebni and z.zkusebni and z.email is not null and r.id not in (sa, sc) and r.zacatek::date >= (now() at time zone 'Europe/Prague')::date
     and not exists (select 1 from aplikace.rezervace_strihu s where s.zakaznik_id = z.id and s.zruseno is null and s.id <> r.id and s.zacatek > r.zacatek - interval '1 day') order by r.zacatek, r.id limit 1;
  select r.id into se from aplikace.rezervace_strihu r where r.holic_id = 47 and r.zruseno is null and r.zakaznik_id is not null and r.zacatek::date >= (now() at time zone 'Europe/Prague')::date
     and exists (select 1 from aplikace.rezervace_strihu s where s.zakaznik_id = r.zakaznik_id and s.zruseno is null and s.zacatek::date > r.zacatek::date) order by r.zacatek limit 1;
  if sa is null or sb is null or sc is null or sd is null or se is null then raise exception 'VYSLEDEK chybí zkušební střihy: %', jsonb_build_object('a', sa, 'b', sb, 'c', sc, 'd', sd, 'e', se); end if;

  perform pg_temp.jako(e47);
  -- odmítnutí
  foreach q in array array[format('select public.app_nabidka_pozdeji(%s, 5, true)', sb), format('select public.app_nabidka_pozdeji(%s, 5, true)', se),
                           format('select public.app_nabidka_pozdeji(%s, 5, false)', sa), format('select public.app_nabidka_pozdeji(%s, 13, true)', sa)] loop
    begin execute q; chyby := chyby || ('nemělo projít: ' || q); exception when others then null; end;
  end loop;
  -- zápis a přepsání počtu týdnů
  x := public.app_nabidka_pozdeji(sa, 4, true); x := public.app_nabidka_pozdeji(sa, 5, true);
  if (x ->> 'poslat')::date <> (select zacatek::date + 35 from aplikace.rezervace_strihu where id = sa) then chyby := chyby || 'den odeslání není střih + 5 týdnů'; end if;
  if (select count(*) from aplikace.nabidka_pozdeji where zakaznik_id = za) <> 1 then chyby := chyby || 'druhý zápis měl přepsat první'; end if;
  if (select souhlas_kdo from aplikace.nabidka_pozdeji where zakaznik_id = za) is distinct from lower(e47) then chyby := chyby || 'souhlas nemá zapsáno, kdo ho zapsal'; end if;
  if not exists (select 1 from jsonb_array_elements(public.app_moje_strihy()) s where (s ->> 'id')::bigint = sa and s -> 'pozdeji' ->> 'tydnu' = '5') then chyby := chyby || 'Můj den nevidí čekající nabídku'; end if;
  if not exists (select 1 from jsonb_array_elements(public.app_moji_zakaznici() -> 'zakaznici') s where s ->> 'nabidka' = x ->> 'poslat') then chyby := chyby || 'Moji zákazníci nevidí čekající nabídku'; end if;
  perform public.app_nabidka_pozdeji(sc, 4, true);
  perform public.app_nabidka_pozdeji(sd, 4, true);
  x := public.app_nabidka_pozdeji_zrus(sd);
  if not (x ->> 'zruseno')::boolean or (select stav from aplikace.nabidka_pozdeji where strih_id = sd) <> 'zruseno' then chyby := chyby || 'zrušení nabídky nefunguje'; end if;

  -- před termínem se nic neposílá
  n := aplikace.nabidka_pozdeji_do_fronty();
  if n <> 0 then chyby := chyby || ('před termínem odešlo ' || n); end if;
  -- posun zkušebního času o 36 dní; zákazník C se mezitím objedná sám
  update aplikace.faze3_volby set posun_hodin = 36 * 24 where id = 1;
  insert into aplikace.rezervace_strihu (holic_id, zacatek, konec, zakaznik, zkusebni, zakaznik_id)
    select 47, k, k + interval '1 hour', 'TEST', true, zc from aplikace.strih_volne(47, aplikace.ted(true)::date + 3, 1, aplikace.ted(true)) k;
  n := aplikace.nabidka_pozdeji_do_fronty();
  if n <> 1 then chyby := chyby || ('po termínu mělo odejít 1, odešlo ' || n); end if;
  if (select stav from aplikace.nabidka_pozdeji where strih_id = sc) <> 'objednal_sam' then chyby := chyby || 'zákazníkovi, který se objednal sám, se nabídka neměla poslat'; end if;
  select e.* into em from aplikace.email_zakaznik e join aplikace.nabidka_pozdeji p on p.email_id = e.id where p.zakaznik_id = za;
  select s.token, s.terminy into tok, ter from aplikace.strih_nabidka s join aplikace.nabidka_pozdeji p on p.nabidka_id = s.id where p.zakaznik_id = za;
  if em.id is null or em.typ <> 'nabidka' or not em.zkusebni or em.stav <> 'ceka' then chyby := chyby || 'e-mail s nabídkou není ve frontě jako zkušební'; end if;
  if tok is null or coalesce(array_length(ter, 1), 0) not between 1 and 8 or position(tok in em.telo) = 0 or position('&h=47&zk=1' in em.telo) = 0 then chyby := chyby || 'e-mail nemá termíny s odkazem'; end if;
  if exists (select 1 from unnest(ter) t where t::date <= aplikace.ted(true)::date or t::date > aplikace.ted(true)::date + 14) then chyby := chyby || 'termíny mimo 14 dní po odeslání'; end if;
  v := v || jsonb_build_object('terminu', array_length(ter, 1), 'prvni', aplikace.termin_text(ter[1]), 'predmet', em.predmet);

  -- zákazník bez přihlášení otevře odkaz a objedná se
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  x := public.strih_nabidka(tok);
  if x ->> 'druh' <> 'pozdeji' or x ->> 'stav' <> 'nabidka' or jsonb_array_length(x -> 'terminy') <> array_length(ter, 1) then chyby := chyby || ('stránka nabídku nepozná: ' || x::text); end if;
  x := public.strih_nabidka_prijmi(tok, ter[1]);
  if not (x ->> 'ok')::boolean then chyby := chyby || ('objednání z odkazu selhalo: ' || x::text); end if;
  if (select stav from aplikace.nabidka_pozdeji where zakaznik_id = za) <> 'objednano' then chyby := chyby || 'po objednání není stav objednano'; end if;
  if not exists (select 1 from aplikace.rezervace_strihu r where r.zakaznik_id = za and r.zacatek = ter[1] and r.puvod = 'nabidka' and r.nahrazuje is null and r.zruseno is null) then chyby := chyby || 'nová rezervace nevznikla správně'; end if;
  if (public.strih_nabidka_prijmi(tok, ter[1]) ->> 'duvod') <> 'prijato' then chyby := chyby || 'druhé potvrzení mělo být odmítnuto'; end if;

  -- přehled pro admina a odmítnutí holiče
  begin perform pg_temp.jako(e47); perform public.app_nabidky_pozdeji(true); chyby := chyby || 'holič nesmí spouštět odeslání'; exception when others then null; end;
  perform pg_temp.jako(ea);
  x := public.app_nabidky_pozdeji(false);
  if jsonb_array_length(x -> 'seznam') < 3 or (x -> 'seznam')::text like '%@%' then chyby := chyby || 'přehled pro admina nesedí'; end if;
  raise exception 'VYSLEDEK %', v || jsonb_build_object('chyby', to_jsonb(chyby));
end $$;
