-- K8 (Keksa 5. 12. 2026, cílový model entit): volné směny, uvolnění a převzetí, jazyk na profilu holiče.
-- Pravidla: kdo dřív klikne, ten směnu má (bez schvalování); holič při uvolnění vybírá, komu ji nabízí (výchozí všem);
-- uvolněná směna zůstává jeho, dokud ji někdo nepřevezme; převzít jde i jedna hodina (řádek směny se rozdělí).
-- Jen ve zveřejněných týdnech a jen do budoucna. Volný čas křesla = Po–Pá 8–20 mimo směny.

create table aplikace.uvolneni (
  id        bigint generated always as identity primary key,
  smena_id  bigint not null unique references aplikace.smena(id) on delete cascade,
  hod_od    smallint not null,
  hod_do    smallint not null,
  komu      int[],                                   -- null = všem, jinak čísla holičů
  vytvoreno timestamptz not null default now(),
  check (hod_od < hod_do)
);
alter table aplikace.uvolneni enable row level security;

-- záznam pohybů (podklad pro předpis nájmu v K9); bez vazby na týden, aby historie zůstala
create table aplikace.smena_pohyb (
  id            bigint generated always as identity primary key,
  kdy           timestamptz not null default now(),
  druh          text not null check (druh in ('uvolneno', 'vraceno', 'prevzato', 'vzato_volne')),
  tyden_od      date not null,
  kreslo_id     int not null references analytika.kreslo(id),
  den           smallint not null,
  hod_od        smallint not null,
  hod_do        smallint not null,
  od_holic_id   int references analytika.holic(id),  -- kdo směnu měl (null = volný čas křesla)
  komu_holic_id int references analytika.holic(id),  -- kdo ji převzal
  byl_fix       boolean not null default false,
  kdo           text not null default aplikace.kdo()
);
alter table aplikace.smena_pohyb enable row level security;
create index smena_pohyb_tyden on aplikace.smena_pohyb (tyden_od);

-- začátek směny jako čas v Praze
create or replace function aplikace.smena_zacatek(p_tyden date, p_den int, p_hod int) returns timestamptz
language sql immutable set search_path = '' as $$
  select ((p_tyden + p_den)::timestamp + make_interval(hours => p_hod)) at time zone 'Europe/Prague' $$;

-- holič má v tu dobu už jinou směnu (na kterémkoli křesle)?
create or replace function aplikace.ma_smenu(p_holic int, p_tyden date, p_den int, p_od int, p_do int, p_krome bigint default null) returns boolean
language sql stable set search_path = '' as $$
  select exists (select 1 from aplikace.smena s where s.holic_id = p_holic and s.tyden_od = p_tyden and s.den = p_den
                   and s.hod_od < p_do and s.hod_do > p_od and s.id is distinct from p_krome) $$;

-- kdo jsem: role, číslo holiče, jméno, jazyk (aplikace podle toho ukáže záložky)
create or replace function public.app_ja() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare hid int; r text;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  r := analytika.moje_role(); hid := analytika.muj_holic();
  return jsonb_build_object('role', r, 'holic_id', hid,
    'jmeno', (select h.zobrazene from analytika.holic h where h.id = hid),
    'jazyk', (select h.jazyk from analytika.holic h where h.id = hid));
end $$;

create or replace function public.app_uloz_jazyk(p_jazyk text) returns void
language plpgsql security definer set search_path = '' as $$
declare hid int := analytika.muj_holic(); st text;
begin
  if auth.uid() is null or hid is null then raise exception 'Nejsi přihlášený jako holič.' using errcode = '42501'; end if;
  if p_jazyk is null or p_jazyk not in ('cs', 'en') then raise exception 'Jazyk musí být cs nebo en.'; end if;
  select h.jazyk into st from analytika.holic h where h.id = hid;
  if st is not distinct from p_jazyk then return; end if;
  update analytika.holic set jazyk = p_jazyk where id = hid;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'jazyk', hid::text, to_jsonb(st), to_jsonb(p_jazyk));
end $$;

-- přehled pro holiče: moje směny (s nabídkou), nabídky kolegů pro mě, volný čas křesel
create or replace function public.app_volne_smeny(p_holic_id int default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare ja int; hid int; j text; vse boolean; v jsonb; ted timestamptz := now();
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  vse := coalesce(analytika.moje_role(), '') in ('admin', 'majitel');
  ja := analytika.muj_holic();
  hid := case when vse then coalesce(p_holic_id, ja) else ja end;
  if not vse and hid is null then raise exception 'Nejsi přihlášený jako holič.' using errcode = '42501'; end if;
  select h.zobrazene into j from analytika.holic h where h.id = hid and h.aktivni;
  if hid is not null and j is null then raise exception 'Holič nenalezen.' using errcode = '42501'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('od', t.od,
    'moje', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'kod', k.kod, 'nazev', k.nazev, 'prov', case k.provozovna_id when 1 then 'OP' else 'ZV' end,
                'd', s.den, 'a', s.hod_od, 'b', s.hod_do, 'fix', s.druh = 'fix',
                'nab', (select jsonb_build_object('id', u.id, 'a', u.hod_od, 'b', u.hod_do, 'komu', u.komu) from aplikace.uvolneni u where u.smena_id = s.id))
                order by s.den, s.hod_od), '[]')
               from aplikace.smena s join analytika.kreslo k on k.id = s.kreslo_id
              where s.tyden_od = t.od and s.holic_id = hid and aplikace.smena_zacatek(t.od, s.den, s.hod_do - 1) > ted),
    'nabidky', (select coalesce(jsonb_agg(jsonb_build_object('id', u.id, 'kod', k.kod, 'nazev', k.nazev, 'prov', case k.provozovna_id when 1 then 'OP' else 'ZV' end,
                'd', s.den, 'a', greatest(u.hod_od, q.od1), 'b', u.hod_do, 'od', h.zobrazene) order by s.den, u.hod_od, k.poradi), '[]')
               from aplikace.uvolneni u join aplikace.smena s on s.id = u.smena_id join analytika.kreslo k on k.id = s.kreslo_id
               join analytika.holic h on h.id = s.holic_id
               cross join lateral (select case when (t.od + s.den) = (ted at time zone 'Europe/Prague')::date
                                               then extract(hour from ted at time zone 'Europe/Prague')::int + 1 else 0 end as od1) q
              where s.tyden_od = t.od and s.holic_id <> hid and (u.komu is null or hid = any(u.komu))
                and greatest(u.hod_od, q.od1) < u.hod_do and (t.od + s.den) >= (ted at time zone 'Europe/Prague')::date),
    'volne', (select coalesce(jsonb_agg(jsonb_build_object('kreslo_id', x.id, 'kod', x.kod, 'nazev', x.nazev, 'prov', x.prov, 'd', x.den, 'a', x.a, 'b', x.b)
                order by x.den, x.a, x.provozovna_id, x.poradi), '[]')
               from (select k.id, k.kod, k.nazev, k.poradi, k.provozovna_id, case k.provozovna_id when 1 then 'OP' else 'ZV' end as prov, d.den,
                            greatest(lower(r), case when (t.od + d.den) = (ted at time zone 'Europe/Prague')::date
                                                    then extract(hour from ted at time zone 'Europe/Prague')::int + 1 else 0 end) as a, upper(r) as b
                       from analytika.kreslo k cross join generate_series(0, 4) d(den)
                       cross join lateral unnest(int4multirange(int4range(8, 20)) - coalesce(
                         (select range_agg(int4range(s.hod_od, s.hod_do)) from aplikace.smena s
                           where s.tyden_od = t.od and s.kreslo_id = k.id and s.den = d.den), '{}'::int4multirange)) r
                      where k.aktivni and k.provozovna_id in (1, 2) and (t.od + d.den) >= (ted at time zone 'Europe/Prague')::date) x
              where x.a < x.b)) order by t.od), '[]') into v
    from aplikace.tyden t where hid is not null and t.od >= aplikace.prvni_tyden() and t.stav = 'zverejneno';
  return jsonb_build_object('jmeno', j, 'holic_id', hid, 'nahled', hid is distinct from ja, 'tydny', coalesce(v, '[]'::jsonb),
    'kolegove', (select coalesce(jsonb_agg(jsonb_build_object('id', h.id, 'jmeno', h.zobrazene) order by h.zobrazene), '[]')
                   from analytika.holic h where h.aktivni and h.provozovna_id in (1, 2) and h.id is distinct from hid),
    'holici', case when vse then (select jsonb_agg(jsonb_build_object('id', h.id, 'jmeno', h.zobrazene) order by h.zobrazene) from analytika.holic h where h.aktivni) end);
end $$;

-- holič nabídne svou směnu (nebo její část) k převzetí; p_komu null = všem
create or replace function public.app_uvolni(p_smena_id bigint, p_od int default null, p_do int default null, p_komu int[] default null) returns void
language plpgsql security definer set search_path = '' as $$
declare ja int := analytika.muj_holic(); s aplikace.smena; a int; b int; komu int[];
begin
  if auth.uid() is null or ja is null then raise exception 'Nejsi přihlášený jako holič.' using errcode = '42501'; end if;
  select * into s from aplikace.smena where id = p_smena_id for update;
  if not found or s.holic_id <> ja then raise exception 'Tohle není tvoje směna.'; end if;
  if not exists (select 1 from aplikace.tyden t where t.od = s.tyden_od and t.stav = 'zverejneno') then raise exception 'Týden není zveřejněný.'; end if;
  a := coalesce(p_od, s.hod_od); b := coalesce(p_do, s.hod_do);
  if a < s.hod_od or b > s.hod_do or a >= b then raise exception 'Čas musí být uvnitř směny.'; end if;
  if aplikace.smena_zacatek(s.tyden_od, s.den, a) <= now() then raise exception 'Uvolnit jde jen čas, který ještě nezačal.'; end if;
  if p_komu is not null then
    select array_agg(h.id order by h.id) into komu from analytika.holic h where h.aktivni and h.id = any(p_komu) and h.id <> ja;
    if komu is null then raise exception 'Vyber aspoň jednoho kolegu.'; end if;
  end if;
  insert into aplikace.uvolneni (smena_id, hod_od, hod_do, komu) values (s.id, a, b, komu)
    on conflict (smena_id) do update set hod_od = excluded.hod_od, hod_do = excluded.hod_do, komu = excluded.komu, vytvoreno = now();
  insert into aplikace.smena_pohyb (druh, tyden_od, kreslo_id, den, hod_od, hod_do, od_holic_id, byl_fix)
    values ('uvolneno', s.tyden_od, s.kreslo_id, s.den, a, b, ja, s.druh = 'fix');
end $$;

-- holič vezme nabídku zpět (dokud ji nikdo nepřevzal)
create or replace function public.app_zrus_uvolneni(p_id bigint) returns void
language plpgsql security definer set search_path = '' as $$
declare ja int := analytika.muj_holic(); s aplikace.smena; u aplikace.uvolneni;
begin
  if auth.uid() is null or ja is null then raise exception 'Nejsi přihlášený jako holič.' using errcode = '42501'; end if;
  select * into u from aplikace.uvolneni where id = p_id for update;
  if not found then raise exception 'Nabídka už neexistuje (někdo ji možná převzal).'; end if;
  select * into s from aplikace.smena where id = u.smena_id;
  if s.holic_id <> ja then raise exception 'Tohle není tvoje směna.'; end if;
  delete from aplikace.uvolneni where id = p_id;
  insert into aplikace.smena_pohyb (druh, tyden_od, kreslo_id, den, hod_od, hod_do, od_holic_id, byl_fix)
    values ('vraceno', s.tyden_od, s.kreslo_id, s.den, u.hod_od, u.hod_do, ja, s.druh = 'fix');
end $$;

-- kolega převezme nabídnutou směnu nebo její část: řádek směny se rozdělí, zbytek zůstává původnímu holiči (a dál nabízený)
create or replace function public.app_prevezmi(p_uvolneni_id bigint, p_od int default null, p_do int default null) returns void
language plpgsql security definer set search_path = '' as $$
declare ja int := analytika.muj_holic(); s aplikace.smena; u aplikace.uvolneni; a int; b int; nid bigint;
begin
  if auth.uid() is null or ja is null then raise exception 'Nejsi přihlášený jako holič.' using errcode = '42501'; end if;
  if not exists (select 1 from analytika.holic h where h.id = ja and h.aktivni) then raise exception 'Holič nenalezen.'; end if;
  select * into u from aplikace.uvolneni where id = p_uvolneni_id for update;
  if not found then raise exception 'Tahle směna už není volná – někdo byl rychlejší.'; end if;
  select * into s from aplikace.smena where id = u.smena_id for update;
  if s.holic_id = ja then raise exception 'Je to tvoje směna – nabídku můžeš vzít zpět.'; end if;
  if u.komu is not null and not (ja = any(u.komu)) then raise exception 'Tahle nabídka není pro tebe.'; end if;
  if not exists (select 1 from aplikace.tyden t where t.od = s.tyden_od and t.stav = 'zverejneno') then raise exception 'Týden není zveřejněný.'; end if;
  a := coalesce(p_od, u.hod_od); b := coalesce(p_do, u.hod_do);
  if a < u.hod_od or b > u.hod_do or a >= b then raise exception 'Čas musí být uvnitř nabídky.'; end if;
  if aplikace.smena_zacatek(s.tyden_od, s.den, a) <= now() then raise exception 'Tenhle čas už začal.'; end if;
  if aplikace.ma_smenu(ja, s.tyden_od, s.den, a, b) then raise exception 'V tu dobu už směnu máš.'; end if;
  delete from aplikace.smena where id = s.id;   -- nabídka zmizí s ní
  insert into aplikace.smena (tyden_od, kreslo_id, holic_id, den, hod_od, hod_do, druh, rucne)
    values (s.tyden_od, s.kreslo_id, ja, s.den, a, b, 'smena', true);
  if s.hod_od < a then
    insert into aplikace.smena (tyden_od, kreslo_id, holic_id, den, hod_od, hod_do, druh, rucne)
      values (s.tyden_od, s.kreslo_id, s.holic_id, s.den, s.hod_od, a, s.druh, s.rucne) returning id into nid;
    if u.hod_od < a then insert into aplikace.uvolneni (smena_id, hod_od, hod_do, komu) values (nid, u.hod_od, a, u.komu); end if;
  end if;
  if b < s.hod_do then
    insert into aplikace.smena (tyden_od, kreslo_id, holic_id, den, hod_od, hod_do, druh, rucne)
      values (s.tyden_od, s.kreslo_id, s.holic_id, s.den, b, s.hod_do, s.druh, s.rucne) returning id into nid;
    if b < u.hod_do then insert into aplikace.uvolneni (smena_id, hod_od, hod_do, komu) values (nid, b, u.hod_do, u.komu); end if;
  end if;
  insert into aplikace.smena_pohyb (druh, tyden_od, kreslo_id, den, hod_od, hod_do, od_holic_id, komu_holic_id, byl_fix)
    values ('prevzato', s.tyden_od, s.kreslo_id, s.den, a, b, s.holic_id, ja, s.druh = 'fix');
end $$;

-- holič si vezme volný čas křesla (Po–Pá 8–20, celé hodiny)
create or replace function public.app_vezmi_volnou(p_tyden date, p_kreslo_id int, p_den int, p_od int, p_do int) returns void
language plpgsql security definer set search_path = '' as $$
declare ja int := analytika.muj_holic();
begin
  if auth.uid() is null or ja is null then raise exception 'Nejsi přihlášený jako holič.' using errcode = '42501'; end if;
  if not exists (select 1 from analytika.holic h where h.id = ja and h.aktivni) then raise exception 'Holič nenalezen.'; end if;
  if not exists (select 1 from aplikace.tyden t where t.od = p_tyden and t.stav = 'zverejneno') then raise exception 'Týden není zveřejněný.'; end if;
  if not exists (select 1 from analytika.kreslo k where k.id = p_kreslo_id and k.aktivni and k.provozovna_id in (1, 2)) then raise exception 'Neznámé křeslo.'; end if;
  if p_den is null or p_den not between 0 and 4 or p_od is null or p_do is null or p_od < 8 or p_do > 20 or p_od >= p_do then
    raise exception 'Volný čas jde vzít v pondělí až pátek mezi 8 a 20 h.'; end if;
  if aplikace.smena_zacatek(p_tyden, p_den, p_od) <= now() then raise exception 'Tenhle čas už začal.'; end if;
  if aplikace.ma_smenu(ja, p_tyden, p_den, p_od, p_do) then raise exception 'V tu dobu už směnu máš.'; end if;
  begin
    insert into aplikace.smena (tyden_od, kreslo_id, holic_id, den, hod_od, hod_do, druh, rucne)
      values (p_tyden, p_kreslo_id, ja, p_den, p_od, p_do, 'smena', true);
  exception when exclusion_violation then raise exception 'Tenhle čas už není volný – někdo byl rychlejší.';
  end;
  insert into aplikace.smena_pohyb (druh, tyden_od, kreslo_id, den, hod_od, hod_do, komu_holic_id)
    values ('vzato_volne', p_tyden, p_kreslo_id, p_den, p_od, p_do, ja);
end $$;

-- přehled pro správu: otevřené nabídky a poslední pohyby
create or replace function public.app_pohyby_smen(p_limit int default 200) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform analytika.over_pristup(array['admin', 'majitel', 'odpovedny']);
  return jsonb_build_object(
    'nabidky', (select coalesce(jsonb_agg(jsonb_build_object('tyden', s.tyden_od, 'kod', k.kod, 'd', s.den, 'a', u.hod_od, 'b', u.hod_do, 'kdo', h.zobrazene,
                  'fix', s.druh = 'fix', 'komu', (select jsonb_agg(x.zobrazene order by x.zobrazene) from analytika.holic x where x.id = any(u.komu)), 'kdy', u.vytvoreno)
                  order by s.tyden_od, s.den, u.hod_od), '[]')
                  from aplikace.uvolneni u join aplikace.smena s on s.id = u.smena_id join analytika.kreslo k on k.id = s.kreslo_id
                  join analytika.holic h on h.id = s.holic_id where s.tyden_od >= aplikace.prvni_tyden()),
    'pohyby', (select coalesce(jsonb_agg(q.o order by q.kdy desc), '[]') from (
                 select p.kdy, jsonb_build_object('kdy', p.kdy, 'druh', p.druh, 'tyden', p.tyden_od, 'kod', k.kod, 'd', p.den, 'a', p.hod_od, 'b', p.hod_do,
                          'od', h1.zobrazene, 'komu', h2.zobrazene, 'fix', p.byl_fix) as o
                   from aplikace.smena_pohyb p join analytika.kreslo k on k.id = p.kreslo_id
                   left join analytika.holic h1 on h1.id = p.od_holic_id left join analytika.holic h2 on h2.id = p.komu_holic_id
                  order by p.kdy desc limit greatest(1, least(coalesce(p_limit, 200), 1000))) q));
end $$;

revoke all on function public.app_ja(), public.app_uloz_jazyk(text), public.app_volne_smeny(int), public.app_uvolni(bigint, int, int, int[]),
  public.app_zrus_uvolneni(bigint), public.app_prevezmi(bigint, int, int), public.app_vezmi_volnou(date, int, int, int, int),
  public.app_pohyby_smen(int) from public, anon;
grant execute on function public.app_ja(), public.app_uloz_jazyk(text), public.app_volne_smeny(int), public.app_uvolni(bigint, int, int, int[]),
  public.app_zrus_uvolneni(bigint), public.app_prevezmi(bigint, int, int), public.app_vezmi_volnou(date, int, int, int, int),
  public.app_pohyby_smen(int) to authenticated;
