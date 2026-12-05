-- K9 (Keksa 5. 12. 2026, cílový model entit): předpis a platby nájmu, variabilní symbol holiče, údaje pro QR platbu.
-- Předpis měsíce = dohodnutá částka z rozhodnutí platného k 1. dni měsíce + hodiny navíc (převzaté a vzaté volné) × cena hodiny
-- − hodiny směn, které po holiči někdo převzal × cena hodiny (fixní blok bez slevy); celkem nahoru na desetikoruny.
-- Vyúčtování měsíčně; platby se párují na holiče podle variabilního symbolu (ruční zápis nebo import z výpisu).

alter table analytika.holic add column vs text unique;
update analytika.holic set vs = '27' || lpad(id::text, 3, '0');
create or replace function analytika.holic_vs_dopln() returns trigger language plpgsql set search_path = '' as $$
begin if new.vs is null then new.vs := '27' || lpad(new.id::text, 3, '0'); end if; return new; end $$;
create trigger holic_vs_dopln before insert on analytika.holic for each row execute function analytika.holic_vs_dopln();

create table aplikace.platebni_udaje (
  id        int primary key default 1 check (id = 1),
  iban      text,
  prijemce  text,
  splat_den smallint not null default 15 check (splat_den between 1 and 28),
  kdo       text, kdy timestamptz not null default now()
);
insert into aplikace.platebni_udaje (id) values (1);
alter table aplikace.platebni_udaje enable row level security;

create table aplikace.predpis (
  id          bigint generated always as identity primary key,
  holic_id    int not null references analytika.holic(id),
  mesic       date not null check (extract(day from mesic) = 1),
  najem       int not null, hodin_navic numeric not null default 0, navic int not null default 0,
  hodin_prevzatych numeric not null default 0, sleva int not null default 0, celkem int not null,
  vs          text, splatnost date not null,
  vystaveno   timestamptz not null default now(), kdo text not null default aplikace.kdo(),
  unique (holic_id, mesic)
);
alter table aplikace.predpis enable row level security;

create table aplikace.platba (
  id        bigint generated always as identity primary key,
  holic_id  int references analytika.holic(id),          -- null = nespárovaná
  datum     date not null, castka numeric not null check (castka <> 0),
  vs        text, zprava text, protiucet text,
  zdroj     text not null default 'rucne' check (zdroj in ('rucne', 'vypis')),
  zdroj_id  text unique,                                  -- číslo pohybu z výpisu (proti dvojímu importu)
  vytvoreno timestamptz not null default now(), kdo text not null default aplikace.kdo()
);
alter table aplikace.platba enable row level security;
create index platba_holic on aplikace.platba (holic_id);

-- vrácení týdne do návrhu maže jeho směny, proto i pohyby (uvolnění, převzetí) – jinak by se počítaly do předpisu
create or replace function aplikace.tyden_navrh_pohyby() returns trigger language plpgsql security definer set search_path = '' as $$
declare v jsonb;
begin
  if new.stav = 'navrh' and old.stav is distinct from 'navrh' then
    select jsonb_agg(to_jsonb(p)) into v from aplikace.smena_pohyb p where p.tyden_od = new.od;
    if v is not null then
      insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'smena_pohyb', new.od::text, v, null);
      delete from aplikace.smena_pohyb where tyden_od = new.od;
    end if;
  end if;
  return new;
end $$;
create trigger tyden_navrh_pohyby after update of stav on aplikace.tyden for each row execute function aplikace.tyden_navrh_pohyby();

-- výpočet předpisu měsíce pro všechny holiče, kterých se týká
create or replace function aplikace.predpis_vypocet(p_mesic date)
returns table (holic_id int, najem int, hodin_navic numeric, navic int, hodin_prevzatych numeric, sleva int, celkem int)
language sql stable set search_path = '' as $$
  with m as (select date_trunc('month', p_mesic)::date as od, (date_trunc('month', p_mesic) + interval '1 month')::date as doo),
  c as (select cena_hodiny from analytika.cenik((select od from m))),
  r as (select distinct on (v.holic_id) v.holic_id, coalesce(v.castka_mesic, v.vypocet_mesic, 0) as najem
          from analytika.v_najem_rozhodnuti v, m where v.plati_od <= m.od and v.holic_id is not null
         order by v.holic_id, v.plati_od desc, v.rozhodnuto desc, v.id desc),
  p as (select p.* from aplikace.smena_pohyb p join aplikace.tyden t on t.od = p.tyden_od and t.stav in ('zverejneno', 'vyuctovano'), m
         where (p.tyden_od + p.den) >= m.od and (p.tyden_od + p.den) < m.doo),
  plus as (select komu_holic_id as hid, sum(hod_do - hod_od)::numeric as h from p where druh in ('prevzato', 'vzato_volne') and komu_holic_id is not null group by 1),
  minus as (select od_holic_id as hid, sum(hod_do - hod_od)::numeric as h from p where druh = 'prevzato' and not byl_fix and od_holic_id is not null group by 1),
  kdo as (select holic_id as hid from r union select hid from plus union select hid from minus)
  select k.hid, coalesce(r.najem, 0)::int, coalesce(plus.h, 0), (coalesce(plus.h, 0) * c.cena_hodiny)::int,
         coalesce(minus.h, 0), (coalesce(minus.h, 0) * c.cena_hodiny)::int,
         (ceil(greatest(coalesce(r.najem, 0) + (coalesce(plus.h, 0) - coalesce(minus.h, 0)) * c.cena_hodiny, 0) / 10.0) * 10)::int
    from kdo k cross join c join analytika.holic h on h.id = k.hid and h.aktivni
    left join r on r.holic_id = k.hid left join plus on plus.hid = k.hid left join minus on minus.hid = k.hid $$;

create or replace function aplikace.udaje_json() returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object('iban', u.iban, 'prijemce', u.prijemce, 'splat_den', u.splat_den) from aplikace.platebni_udaje u where u.id = 1 $$;

-- správa: předpisy měsíce (vystavené ze zápisu, jinak živý výpočet), saldo holičů a platby
create or replace function public.app_predpisy(p_mesic date) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare m date := date_trunc('month', p_mesic)::date; vyst boolean;
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  vyst := exists (select 1 from aplikace.predpis where mesic = m);
  return jsonb_build_object('mesic', m, 'vystaveno', vyst, 'udaje', aplikace.udaje_json(),
    'splatnost', m + (select splat_den - 1 from aplikace.platebni_udaje where id = 1),
    'radky', (select coalesce(jsonb_agg(jsonb_build_object('holic_id', h.id, 'jmeno', h.zobrazene, 'vs', h.vs,
                'najem', x.najem, 'hodin_navic', x.hodin_navic, 'navic', x.navic, 'hodin_prevzatych', x.hodin_prevzatych, 'sleva', x.sleva, 'celkem', x.celkem,
                'vystaveno', x.vystaveno,
                'predepsano', (select coalesce(sum(q.celkem), 0) from aplikace.predpis q where q.holic_id = h.id),
                'zaplaceno', (select coalesce(sum(b.castka), 0) from aplikace.platba b where b.holic_id = h.id)) order by h.zobrazene), '[]')
       from (select q.holic_id, q.najem, q.hodin_navic, q.navic, q.hodin_prevzatych, q.sleva, q.celkem, q.vystaveno from aplikace.predpis q where q.mesic = m
             union all
             select v.holic_id, v.najem, v.hodin_navic, v.navic, v.hodin_prevzatych, v.sleva, v.celkem, null::timestamptz from aplikace.predpis_vypocet(m) v where not vyst) x
       join analytika.holic h on h.id = x.holic_id),
    'platby', (select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'datum', b.datum, 'castka', b.castka, 'vs', b.vs, 'zprava', b.zprava, 'zdroj', b.zdroj,
                 'holic_id', b.holic_id, 'jmeno', h.zobrazene) order by b.datum desc, b.id desc), '[]')
       from aplikace.platba b left join analytika.holic h on h.id = b.holic_id
      where b.holic_id is null or (b.datum >= m - interval '1 month' and b.datum < m + interval '2 months')),
    'holici', (select jsonb_agg(jsonb_build_object('id', h.id, 'jmeno', h.zobrazene) order by h.zobrazene) from analytika.holic h where h.aktivni));
end $$;

-- správa: vystavit (nebo přepočítat) předpisy měsíce
create or replace function public.app_vystav_predpisy(p_mesic date) returns int
language plpgsql security definer set search_path = '' as $$
declare m date := date_trunc('month', p_mesic)::date; n int; spl date; pred jsonb;
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  select m + splat_den - 1 into spl from aplikace.platebni_udaje where id = 1;
  select jsonb_agg(to_jsonb(q)) into pred from aplikace.predpis q where q.mesic = m;
  delete from aplikace.predpis where mesic = m;
  insert into aplikace.predpis (holic_id, mesic, najem, hodin_navic, navic, hodin_prevzatych, sleva, celkem, vs, splatnost)
    select v.holic_id, m, v.najem, v.hodin_navic, v.navic, v.hodin_prevzatych, v.sleva, v.celkem, h.vs, spl
      from aplikace.predpis_vypocet(m) v join analytika.holic h on h.id = v.holic_id where v.celkem > 0;
  get diagnostics n = row_count;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'predpis', m::text, pred, to_jsonb(n));
  return n;
end $$;

create or replace function public.app_zrus_predpisy(p_mesic date) returns void
language plpgsql security definer set search_path = '' as $$
declare m date := date_trunc('month', p_mesic)::date; pred jsonb;
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  select jsonb_agg(to_jsonb(q)) into pred from aplikace.predpis q where q.mesic = m;
  if pred is null then return; end if;
  delete from aplikace.predpis where mesic = m;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'predpis', m::text, pred, null);
end $$;

-- holič: moje předpisy, platby, saldo a údaje pro QR platbu; správa má náhled za vybraného holiče
create or replace function public.app_muj_najem(p_holic_id int default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare ja int; hid int; vse boolean; h analytika.holic;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  vse := coalesce(analytika.moje_role(), '') in ('admin', 'majitel');
  ja := analytika.muj_holic(); hid := case when vse then coalesce(p_holic_id, ja) else ja end;
  if not vse and hid is null then raise exception 'Nejsi přihlášený jako holič.' using errcode = '42501'; end if;
  select * into h from analytika.holic x where x.id = hid and x.aktivni;
  if hid is not null and h.id is null then raise exception 'Holič nenalezen.' using errcode = '42501'; end if;
  return jsonb_build_object('jmeno', h.zobrazene, 'holic_id', hid, 'vs', h.vs, 'nahled', hid is distinct from ja, 'udaje', aplikace.udaje_json(),
    'predpisy', (select coalesce(jsonb_agg(jsonb_build_object('mesic', q.mesic, 'najem', q.najem, 'hodin_navic', q.hodin_navic, 'navic', q.navic,
                   'hodin_prevzatych', q.hodin_prevzatych, 'sleva', q.sleva, 'celkem', q.celkem, 'splatnost', q.splatnost) order by q.mesic desc), '[]')
                   from aplikace.predpis q where q.holic_id = hid),
    'platby', (select coalesce(jsonb_agg(jsonb_build_object('datum', b.datum, 'castka', b.castka) order by b.datum desc, b.id desc), '[]')
                 from aplikace.platba b where b.holic_id = hid),
    'predepsano', (select coalesce(sum(q.celkem), 0) from aplikace.predpis q where q.holic_id = hid),
    'zaplaceno', (select coalesce(sum(b.castka), 0) from aplikace.platba b where b.holic_id = hid),
    'holici', case when vse then (select jsonb_agg(jsonb_build_object('id', x.id, 'jmeno', x.zobrazene) order by x.zobrazene) from analytika.holic x where x.aktivni) end);
end $$;

create or replace function public.app_uloz_platbu(p_holic_id int, p_datum date, p_castka numeric, p_zprava text default null) returns bigint
language plpgsql security definer set search_path = '' as $$
declare nid bigint;
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  if not exists (select 1 from analytika.holic where id = p_holic_id) then raise exception 'Holič nenalezen.'; end if;
  if p_datum is null or p_castka is null or p_castka = 0 then raise exception 'Chybí datum nebo částka.'; end if;
  insert into aplikace.platba (holic_id, datum, castka, vs, zprava) values (p_holic_id, p_datum, p_castka,
    (select vs from analytika.holic where id = p_holic_id), left(p_zprava, 200)) returning id into nid;
  return nid;
end $$;

create or replace function public.app_prirad_platbu(p_id bigint, p_holic_id int) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  if p_holic_id is not null and not exists (select 1 from analytika.holic where id = p_holic_id) then raise exception 'Holič nenalezen.'; end if;
  update aplikace.platba set holic_id = p_holic_id where id = p_id;
  if not found then raise exception 'Platba nenalezena.'; end if;
end $$;

create or replace function public.app_smaz_platbu(p_id bigint) returns void
language plpgsql security definer set search_path = '' as $$
declare pred jsonb;
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  select to_jsonb(b) into pred from aplikace.platba b where b.id = p_id;
  if pred is null then raise exception 'Platba nenalezena.'; end if;
  delete from aplikace.platba where id = p_id;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'platba', p_id::text, pred, null);
end $$;

-- import pohybů z výpisu: [{id, datum, castka, vs, zprava, protiucet}]; páruje podle variabilního symbolu, jen příchozí platby
create or replace function public.app_import_plateb(p_radky jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare r jsonb; nov int := 0; spar int := 0; dup int := 0; presk int := 0; hid int; v text;
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  if p_radky is null or jsonb_typeof(p_radky) <> 'array' or jsonb_array_length(p_radky) > 5000 then raise exception 'Chybná data výpisu.'; end if;
  for r in select * from jsonb_array_elements(p_radky) loop
    if coalesce((r->>'castka')::numeric, 0) <= 0 or nullif(r->>'id', '') is null or nullif(r->>'datum', '') is null then presk := presk + 1; continue; end if;
    if exists (select 1 from aplikace.platba where zdroj_id = r->>'id') then dup := dup + 1; continue; end if;
    v := nullif(ltrim(regexp_replace(coalesce(r->>'vs', ''), '\D', '', 'g'), '0'), '');
    select h.id into hid from analytika.holic h where h.vs = v;
    insert into aplikace.platba (holic_id, datum, castka, vs, zprava, protiucet, zdroj, zdroj_id)
      values (hid, (r->>'datum')::date, (r->>'castka')::numeric, v, left(r->>'zprava', 200), left(r->>'protiucet', 60), 'vypis', r->>'id');
    nov := nov + 1; if hid is not null then spar := spar + 1; end if;
  end loop;
  return jsonb_build_object('novych', nov, 'sparovanych', spar, 'duplicit', dup, 'preskoceno', presk);
end $$;

create or replace function public.app_uloz_platebni_udaje(p_iban text, p_prijemce text, p_splat_den int) returns void
language plpgsql security definer set search_path = '' as $$
declare i text := nullif(upper(regexp_replace(coalesce(p_iban, ''), '\s', '', 'g')), ''); pred jsonb; c text; z numeric := 0; ch text;
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  if i is not null then
    if i !~ '^CZ\d{22}$' then raise exception 'IBAN musí být český: CZ a 22 číslic.'; end if;
    c := substr(i, 5) || '1235' || substr(i, 3, 2);   -- C = 12, Z = 35
    foreach ch in array regexp_split_to_array(c, '') loop z := mod(z * 10 + ch::int, 97); end loop;
    if z <> 1 then raise exception 'IBAN nesedí (kontrolní číslice).'; end if;
  end if;
  if p_splat_den is null or p_splat_den not between 1 and 28 then raise exception 'Den splatnosti musí být 1 až 28.'; end if;
  select to_jsonb(u) into pred from aplikace.platebni_udaje u where u.id = 1;
  update aplikace.platebni_udaje set iban = i, prijemce = nullif(left(btrim(coalesce(p_prijemce, '')), 60), ''), splat_den = p_splat_den, kdo = aplikace.kdo(), kdy = now() where id = 1;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'platebni_udaje', '1', pred, (select to_jsonb(u) from aplikace.platebni_udaje u where u.id = 1));
end $$;

revoke all on function public.app_predpisy(date), public.app_vystav_predpisy(date), public.app_zrus_predpisy(date), public.app_muj_najem(int),
  public.app_uloz_platbu(int, date, numeric, text), public.app_prirad_platbu(bigint, int), public.app_smaz_platbu(bigint),
  public.app_import_plateb(jsonb), public.app_uloz_platebni_udaje(text, text, int) from public, anon;
grant execute on function public.app_predpisy(date), public.app_vystav_predpisy(date), public.app_zrus_predpisy(date), public.app_muj_najem(int),
  public.app_uloz_platbu(int, date, numeric, text), public.app_prirad_platbu(bigint, int), public.app_smaz_platbu(bigint),
  public.app_import_plateb(jsonb), public.app_uloz_platebni_udaje(text, text, int) to authenticated;

-- Doplněk ke K8 (zkouška 5. 12. 2026): po převzetí části směny a jejím vrácení zůstávaly holiči sousední kousky (13–15, 15–16, 16–18).
-- Sousední řádky téhož holiče na stejném křesle a dni se spojí, když aspoň jeden vznikl ručně a žádný není nabízený.
create or replace function aplikace.smena_spoj(p_tyden date, p_kreslo int, p_den int) returns void
language plpgsql set search_path = '' as $$
declare a aplikace.smena; b aplikace.smena;
begin
  loop
    select x.* into a from aplikace.smena x join aplikace.smena y on y.tyden_od = x.tyden_od and y.kreslo_id = x.kreslo_id and y.den = x.den
       and y.holic_id = x.holic_id and y.druh = x.druh and y.hod_od = x.hod_do and (x.rucne or y.rucne)
     where x.tyden_od = p_tyden and x.kreslo_id = p_kreslo and x.den = p_den
       and not exists (select 1 from aplikace.uvolneni u where u.smena_id in (x.id, y.id)) limit 1;
    exit when not found;
    select * into b from aplikace.smena y where y.tyden_od = a.tyden_od and y.kreslo_id = a.kreslo_id and y.den = a.den and y.holic_id = a.holic_id and y.hod_od = a.hod_do;
    delete from aplikace.smena where id = b.id;
    update aplikace.smena set hod_do = b.hod_do, rucne = true where id = a.id;
  end loop;
end $$;
do $$
declare f text; d text; n text;
begin
  foreach f in array array['app_prevezmi(bigint,integer,integer)', 'app_vezmi_volnou(date,integer,integer,integer,integer)', 'app_zrus_uvolneni(bigint)'] loop
    d := pg_get_functiondef(('public.' || f)::regprocedure);
    if position('smena_spoj' in d) > 0 then continue; end if;
    n := regexp_replace(d, 'insert into aplikace\.smena_pohyb',
      case when f like 'app_vezmi%' then 'perform aplikace.smena_spoj(p_tyden, p_kreslo_id, p_den); insert into aplikace.smena_pohyb'
           else 'perform aplikace.smena_spoj(s.tyden_od, s.kreslo_id, s.den); insert into aplikace.smena_pohyb' end);
    if n = d then raise exception 'Funkci % se nepodařilo upravit', f; end if;
    execute n;
  end loop;
end $$;
