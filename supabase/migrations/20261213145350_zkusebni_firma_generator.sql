-- Generátor dat zkušební firmy (Keksa 13. 12. 2026).
--   aplikace.zk_smaz(firma)  – smaže provozní data zkušební firmy (křesla v rozpisu, pohyby, zákazníky, střihy, platby) a týdny vrátí do návrhu.
--   aplikace.zk_napln(firma) – smaže a nahraje znovu; všechno je vztažené ke dni spuštění (T0 = pondělí tohoto týdne).
-- Obě pracují jen s firmou, která má analytika.firma.zkusebni = true; z aplikace se volat nedají.
-- Týdny: T-1 uzavřený, T0–T3 zveřejněné (T1 „živý“: nabídka a převzetí křesla; T3 bez zákazníků = jde vrátit), T4 schválený, dál návrh.
-- Zároveň: pojistka „týden žije“ počítá ve zkušební firmě i zkušební zákazníky (jinak by tam větev zákazníků nešla vyzkoušet).

create or replace function aplikace.tyden_zije(p_od date, p_firma int) returns jsonb
language sql stable security definer set search_path to '' as $f$
  select jsonb_build_object(
    'pohyby', (select count(*) from aplikace.smena_pohyb p where p.tyden_od = p_od and p.firma_id = p_firma),
    'nabidky', (select count(*) from aplikace.uvolneni u join aplikace.smena s on s.id = u.smena_id where s.tyden_od = p_od and s.firma_id = p_firma),
    'zakaznici', (select count(*) from aplikace.rezervace_strihu r
      where r.zruseno is null and (not r.zkusebni or (select f.zkusebni from analytika.firma f where f.id = p_firma)) and exists (select 1 from aplikace.smena s
        where s.tyden_od = p_od and s.firma_id = p_firma and s.holic_id = r.holic_id
          and r.zacatek < (s.tyden_od + s.den)::timestamp + make_interval(hours => s.hod_do)
          and r.konec > (s.tyden_od + s.den)::timestamp + make_interval(hours => s.hod_od))));
$f$;

create or replace function aplikace.zk_smaz(p_firma int default null) returns jsonb
language plpgsql security definer set search_path to '' as $f$
declare f int; h int[]; n_s int; n_z int; n_k int;
begin
  select id into f from analytika.firma where zkusebni and (p_firma is null or id = p_firma) order by id limit 1;
  if f is null then raise exception 'Tohle není zkušební firma.'; end if;
  select coalesce(array_agg(id), '{}') into h from analytika.holic where firma_id = f;
  delete from aplikace.strih_uvolneny_komu where uvolneny_id in (select id from aplikace.strih_uvolneny where holic_id = any(h));
  delete from aplikace.strih_uvolneny where holic_id = any(h);
  update aplikace.strih_nabidka set pozdeji_id = null where strih_id in (select id from aplikace.rezervace_strihu where holic_id = any(h));
  delete from aplikace.nabidka_pozdeji where holic_id = any(h);
  delete from aplikace.strih_nabidka where strih_id in (select id from aplikace.rezervace_strihu where holic_id = any(h));
  delete from aplikace.email_zakaznik where holic_id = any(h);
  delete from aplikace.prijem where holic_id = any(h);
  delete from aplikace.rezervace_strihu where holic_id = any(h); get diagnostics n_s = row_count;
  delete from aplikace.zakaznik where holic_id = any(h); get diagnostics n_z = row_count;
  delete from aplikace.smena_pohyb where firma_id = f;
  delete from aplikace.smena where firma_id = f; get diagnostics n_k = row_count;
  delete from aplikace.tyden where firma_id = f and od < aplikace.prvni_tyden();
  update aplikace.tyden set stav = 'navrh', upravy = '[]', schvalil = null, schvaleno = null, zverejnil = null, zverejneno = null, zmeneno = now(), kdo = 'zkušební data' where firma_id = f;
  return jsonb_build_object('firma', f, 'smazano_strihu', n_s, 'zakazniku', n_z, 'kresel_v_rozpisu', n_k);
end $f$;

create or replace function aplikace.zk_napln(p_firma int default null) returns jsonb
language plpgsql security definer set search_path to '' as $f$
declare f int; h int[]; k int[];
  ted timestamp := now() at time zone 'Europe/Prague'; dnes date; hod int; w0 date;
  pr text[] := array['Stálý', 'Mailový', 'Telefonní', 'Bezkontaktní', 'Poznámkový', 'Přidělený', 'Běžný', 'Druhý', 'Třetí', 'Čtvrtý', 'Nový', 'Dávný'];
  puv text := current_setting('request.jwt.claims', true); c text; sid bigint; uid bigint; pozn text[] := '{}'; smaz jsonb;
begin
  select id into f from analytika.firma where zkusebni and (p_firma is null or id = p_firma) order by id limit 1;
  if f is null then raise exception 'Tohle není zkušební firma.'; end if;
  dnes := ted::date; hod := extract(hour from ted)::int; w0 := date_trunc('week', dnes)::date;
  select array_agg(id order by id) into h from analytika.holic where firma_id = f and zkusebni and aktivni;
  select array_agg(x.id order by x.poradi) into k from analytika.kreslo x join analytika.provozovna p on p.id = x.provozovna_id where p.firma_id = f and x.aktivni;
  if coalesce(array_length(h, 1), 0) < 6 or coalesce(array_length(k, 1), 0) < 4 then raise exception 'Zkušební firma má mít aspoň 6 holičů a 4 křesla.'; end if;
  smaz := aplikace.zk_smaz(f);

  -- týdny
  insert into aplikace.tyden (firma_id, od, stav, kdo, schvalil, schvaleno, zverejnil, zverejneno)
  select f, w0 + 7 * i, case when i = -1 then 'vyuctovano' when i = 4 then 'schvaleno' else 'zverejneno' end, 'zkušební data',
         'zkušební data', now(), case when i < 4 then 'zkušební data' end, case when i < 4 then now() end
    from generate_series(-1, 4) i
  on conflict (firma_id, od) do update set stav = excluded.stav, kdo = excluded.kdo, schvalil = excluded.schvalil, schvaleno = excluded.schvaleno,
    zverejnil = excluded.zverejnil, zverejneno = excluded.zverejneno, zmeneno = now();

  -- křesla v rozpisu: stálý týdenní vzor; holič 5 má v T2 dovolenou (žádná křesla)
  insert into aplikace.smena (tyden_od, kreslo_id, holic_id, den, hod_od, hod_do, druh, firma_id)
  select w0 + 7 * i, k[x.kr], h[x.ho], d, x.a, x.b, x.druh, f
    from generate_series(-1, 4) i,
         (values (1, 1, '{0,1,2,3,4}'::int[], 9, 13, 'fix'), (1, 1, '{0,1,2,3,4}', 13, 17, 'smena'), (1, 1, '{5,6}', 9, 17, 'smena'),
                 (2, 2, '{1,3}', 14, 18, 'smena'), (3, 2, '{0,2,4}', 9, 13, 'smena'), (4, 3, '{0,1,2,3,4}', 10, 15, 'smena'),
                 (5, 4, '{0,1,2,3,4}', 8, 14, 'smena'), (6, 3, '{0,1,2,3,4,5,6}', 15, 20, 'smena'), (6, 2, '{5,6}', 9, 14, 'smena')) x(ho, kr, dny, a, b, druh),
         unnest(x.dny) d
   where not (x.ho = 5 and i = 2);

  -- zákazníci: 12 druhů u každého holiče kromě třetího (nový holič bez zákazníků); příjmení říká, o jaký případ jde
  insert into aplikace.zakaznik (holic_id, jmeno, prijmeni, email, telefon, zkusebni, pripominat, souhlas_kdy)
  select h[ho], x.jm, pr[x.n], case when x.mail then 'zk' || h[ho] || '-' || x.n || '@example.invalid' end,
         case when x.tel then '+420700' || lpad((h[ho] * 100 + x.n)::text, 6, '0') end, true, false, case when x.mail then now() end
    from unnest(array[1, 2, 4, 5, 6]) ho,
         (values (1, 'Adam', true, true), (2, 'Boris', true, false), (3, 'Cyril', false, true), (4, 'David', false, false), (5, 'Emil', true, true), (6, 'Filip', false, true),
                 (7, 'Gustav', true, true), (8, 'Hynek', false, true), (9, 'Ivan', true, false), (10, 'Josef', false, false), (11, 'Karel', true, true), (12, 'Luděk', true, true)) x(n, jm, mail, tel);

  -- zvláštní střihy (před plošným naplněním, to už obsazenou hodinu přeskočí)
  -- nový zákazník: jediný střih, první hodina prvního křesla holiče v T1
  insert into aplikace.rezervace_strihu (holic_id, zacatek, konec, zakaznik, sluzba, zkusebni, zakaznik_id, puvod, druh, pripomenuto)
  select z.holic_id, t.z, t.z + interval '1 hour', z.jmeno, 'Střih', true, z.id, 'zakaznik', 'pansky', now()
    from aplikace.zakaznik z
    join lateral (select (s.tyden_od + s.den)::timestamp + make_interval(hours => s.hod_od) z from aplikace.smena s where s.holic_id = z.holic_id and s.tyden_od = w0 + 7 order by s.den, s.hod_od limit 1) t on true
   where z.holic_id = any(h) and z.prijmeni = 'Nový';
  -- dávný zákazník: tři střihy před 120, 150 a 180 dny
  insert into aplikace.rezervace_strihu (holic_id, zacatek, konec, zakaznik, sluzba, zkusebni, zakaznik_id, puvod, druh, pripomenuto)
  select z.holic_id, (dnes - d)::timestamp + interval '10 hours', (dnes - d)::timestamp + interval '11 hours', z.jmeno, 'Střih', true, z.id, 'zakaznik', 'pansky', now()
    from aplikace.zakaznik z, unnest(array[120, 150, 180]) d where z.holic_id = any(h) and z.prijmeni = 'Dávný';
  -- střih mimo křeslo (rozbitý případ pro pojistky): holič 2 v pondělí T1 v 10:00, kdy křeslo nemá
  insert into aplikace.rezervace_strihu (holic_id, zacatek, konec, zakaznik, sluzba, zkusebni, zakaznik_id, puvod, druh, pripomenuto)
  select z.holic_id, (w0 + 7)::timestamp + interval '10 hours', (w0 + 7)::timestamp + interval '11 hours', z.jmeno, 'Střih', true, z.id, 'zakaznik', 'pansky', now()
    from aplikace.zakaznik z where z.holic_id = h[2] and z.prijmeni = 'Stálý';

  -- plošné naplnění T-1 až T2: asi 60 % hodin na křesle; dnes navíc tato a příští hodina (probíhající a nejbližší střih)
  -- víkendové křeslo holiče 6 v T1 zůstává bez zákazníků (nabízí ho kolegům)
  insert into aplikace.rezervace_strihu (holic_id, zacatek, konec, zakaznik, sluzba, zkusebni, zakaznik_id, puvod, bez_preference, druh, poznamka, pripomenuto)
  select s.holic_id, x.dd::timestamp + make_interval(hours => hh), x.dd::timestamp + make_interval(hours => hh + 1), z.jmeno,
         (array['Střih', 'Střih a vousy', 'Vousy'])[1 + hh % 3], true, z.id, case when x.n = 7 then 'dalsi' else 'zakaznik' end,
         x.n = 6 and ho.bez_preference, 'pansky', case when x.n = 5 then 'Nakrátko po stranách, nahoře jen zarovnat.' end, now()
    from aplikace.smena s
    join analytika.holic ho on ho.id = s.holic_id
    cross join lateral generate_series(s.hod_od, s.hod_do - 1) hh
    cross join lateral (select s.tyden_od + s.den dd, 1 + (extract(doy from s.tyden_od + s.den)::int + hh) % 10 n) x
    join aplikace.zakaznik z on z.holic_id = s.holic_id and z.prijmeni = pr[x.n]
   where s.firma_id = f and s.tyden_od between w0 - 7 and w0 + 14 and s.holic_id <> h[3]
     and not (s.holic_id = h[6] and s.kreslo_id = k[2] and s.tyden_od = w0 + 7)
     and ((extract(doy from x.dd)::int * 3 + hh * 7 + s.holic_id) % 10 < 6 or (x.dd = dnes and hh in (hod, hod + 1)))
  on conflict (holic_id, zacatek) where zruseno is null do nothing;

  -- neobjednaný: dnešní střih holiče 1 před dvěma hodinami (když je)
  update aplikace.rezervace_strihu set puvod = 'ulice' where holic_id = h[1] and zacatek = dnes::timestamp + make_interval(hours => hod - 2);
  -- zrušený: první středeční střih holiče 1 v T1
  update aplikace.rezervace_strihu set zruseno = now() where id = (select id from aplikace.rezervace_strihu where holic_id = h[1] and zacatek::date = w0 + 9 and zruseno is null order by zacatek limit 1);

  -- platby za proběhlé střihy; poslední dnešní proběhlý střih každého holiče zůstává nezaplacený
  insert into aplikace.prijem (holic_id, kdy, den, castka, zpusob, strih_id, zkusebni)
  select r.holic_id, r.konec at time zone 'Europe/Prague', r.zacatek::date, case r.sluzba when 'Střih' then 450 when 'Vousy' then 300 else 650 end,
         case when r.id % 2 = 0 then 'hotove' else 'qr' end, r.id, true
    from aplikace.rezervace_strihu r
   where r.holic_id = any(h) and r.zruseno is null and r.konec <= ted
     and not (r.zacatek::date = dnes and r.zacatek = (select max(q.zacatek) from aplikace.rezervace_strihu q where q.holic_id = r.holic_id and q.zruseno is null and q.zacatek::date = dnes and q.konec <= ted));

  -- „živý“ týden T1 skutečnými funkcemi aplikace: holič 6 nabídne sobotní a nedělní křeslo, holič 3 nedělní převezme
  begin
    select jsonb_build_object('sub', u.id, 'email', u.email, 'role', 'authenticated')::text into c from auth.users u join analytika.holic x on x.email = lower(u.email) where x.id = h[6];
    if c is null then raise exception 'holič 6 nemá přihlášený účet'; end if;
    perform set_config('request.jwt.claims', c, true);
    for sid in select id from aplikace.smena where holic_id = h[6] and kreslo_id = k[2] and tyden_od = w0 + 7 order by den loop
      perform public.app_uvolni(sid, 9, 14, null);
    end loop;
    select jsonb_build_object('sub', u.id, 'email', u.email, 'role', 'authenticated')::text into c from auth.users u join analytika.holic x on x.email = lower(u.email) where x.id = h[3];
    if c is null then raise exception 'holič 3 nemá přihlášený účet'; end if;
    perform set_config('request.jwt.claims', c, true);
    select u.id into uid from aplikace.uvolneni u join aplikace.smena s on s.id = u.smena_id where s.holic_id = h[6] and s.tyden_od = w0 + 7 and s.den = 6;
    perform public.app_prevezmi(uid, 9, 14);
  exception when others then pozn := pozn || ('nabídka a převzetí křesla se nepovedly: ' || sqlerrm);
  end;
  perform set_config('request.jwt.claims', coalesce(puv, ''), true);

  return jsonb_build_object('firma', f, 'dnes', dnes, 't0', w0, 'pred_tim', smaz,
    'kresel_v_rozpisu', (select count(*) from aplikace.smena where firma_id = f),
    'zakazniku', (select count(*) from aplikace.zakaznik where holic_id = any(h)),
    'strihu', (select count(*) from aplikace.rezervace_strihu where holic_id = any(h) and zruseno is null),
    'zrusenych', (select count(*) from aplikace.rezervace_strihu where holic_id = any(h) and zruseno is not null),
    'dnes_strihu', (select count(*) from aplikace.rezervace_strihu where holic_id = any(h) and zruseno is null and zacatek::date = dnes),
    'plateb', (select count(*) from aplikace.prijem where holic_id = any(h)),
    'nabidek_kresel', (select count(*) from aplikace.uvolneni u join aplikace.smena s on s.id = u.smena_id where s.firma_id = f),
    'pohybu', (select count(*) from aplikace.smena_pohyb where firma_id = f),
    'tydny', (select jsonb_agg(jsonb_build_object('od', t.od, 'stav', t.stav, 'zije', aplikace.tyden_zije(t.od, f)) order by t.od) from aplikace.tyden t where t.firma_id = f and t.od between w0 - 7 and w0 + 35),
    'poznamky', to_jsonb(pozn));
end $f$;

revoke all on function aplikace.zk_smaz(int) from public, anon, authenticated;
revoke all on function aplikace.zk_napln(int) from public, anon, authenticated;
