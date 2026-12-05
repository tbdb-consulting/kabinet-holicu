-- K2 (Keksa 5. 12. 2026, cílový model entit): křesla a jejich režim směn jsou jen v databázi, z nastavení aplikace mizí.
-- Počet křesel provozovny = počet aktivních křesel; tabulka kapacit se ruší (obsah uložen v aplikace.zmena).

-- 1) režim směn křesla s platností od
create table if not exists analytika.kreslo_rezim (
  kreslo_id int not null references analytika.kreslo(id) on delete cascade,
  plati_od date not null,
  rezim text not null check (rezim in ('3h+4h+5h', '4h', '3h', '8–15 + 15–20', '9–15 + 15–20', '8–13 + 13–20')),
  kdo text not null default 'databáze',
  kdy timestamptz not null default now(),
  primary key (kreslo_id, plati_od)
);
alter table analytika.kreslo_rezim enable row level security;
comment on table analytika.kreslo_rezim is 'režim směn křesla, platí od; čte app_kresla, zapisuje app_uloz_kresla';

insert into analytika.kreslo_rezim (kreslo_id, plati_od, rezim, kdo)
select k.id, n.plati_od, case when x->>'rezim' = 'vyhradni' then coalesce(x->>'jinak', '4h') else x->>'rezim' end, 'převod z nastavení 5. 12. 2026'
  from aplikace.nastaveni n cross join lateral jsonb_array_elements(n.data->'kresla') x
  join analytika.kreslo k on k.kod = x->>'kod'
on conflict do nothing;

create or replace function analytika.kresel(p_provozovna int) returns int
language sql stable set search_path = '' as $$
  select nullif(count(*), 0)::int from analytika.kreslo k where k.provozovna_id = p_provozovna and k.aktivni
$$;

-- 2) křesla pro aplikaci
create or replace function public.app_kresla(p_den date default current_date) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform analytika.over_pristup(array['admin', 'majitel', 'odpovedny']);
  return (select coalesce(jsonb_agg(jsonb_build_object(
            'kod', k.kod, 'prov', case k.provozovna_id when 1 then 'OP' else 'ZV' end, 'nazev', coalesce(k.nazev, ''),
            'rezim', coalesce(
              (select r.rezim from analytika.kreslo_rezim r where r.kreslo_id = k.id and r.plati_od <= coalesce(p_den, current_date) order by r.plati_od desc limit 1),
              (select r.rezim from analytika.kreslo_rezim r where r.kreslo_id = k.id order by r.plati_od limit 1),
              '3h+4h+5h'))
          order by k.provozovna_id, k.poradi), '[]')
            from analytika.kreslo k where k.aktivni and k.provozovna_id in (1, 2));
end $$;
revoke all on function public.app_kresla(date) from public, anon;
grant execute on function public.app_kresla(date) to authenticated;

-- 3) uložení názvu a režimu křesla: do tabulek křesel, ne do nastavení
create or replace function public.app_uloz_kresla(p_od date, p_kresla jsonb) returns void
language plpgsql security definer set search_path = '' as $$
declare m date := aplikace.verze_od(p_od); x jsonb; k analytika.kreslo; v_rezim text; v_ted text; v_nazev text; stare jsonb; zmena boolean := false;
begin
  perform analytika.over_pristup(array['admin', 'majitel', 'odpovedny']);
  if p_kresla is null or jsonb_typeof(p_kresla) <> 'array' or length(p_kresla::text) > 10000 then raise exception 'Chybná křesla.'; end if;
  stare := public.app_kresla(m);
  for x in select * from jsonb_array_elements(p_kresla) loop
    select * into k from analytika.kreslo q where q.kod = x->>'kod' and q.aktivni;
    if not found then continue; end if;
    v_nazev := nullif(left(btrim(coalesce(x->>'nazev', '')), 40), '');
    if v_nazev is distinct from k.nazev then
      update analytika.kreslo set nazev = v_nazev where id = k.id; zmena := true;
    end if;
    v_rezim := case when x->>'rezim' = 'vyhradni' then coalesce(x->>'jinak', '4h') else x->>'rezim' end;
    if v_rezim is null then continue; end if;
    if v_rezim not in ('3h+4h+5h', '4h', '3h', '8–15 + 15–20', '9–15 + 15–20', '8–13 + 13–20') then raise exception 'Neznámý režim křesla.'; end if;
    select r.rezim into v_ted from analytika.kreslo_rezim r where r.kreslo_id = k.id and r.plati_od <= m order by r.plati_od desc limit 1;
    if v_rezim is distinct from v_ted then
      insert into analytika.kreslo_rezim (kreslo_id, plati_od, rezim, kdo) values (k.id, m, v_rezim, aplikace.kdo())
      on conflict (kreslo_id, plati_od) do update set rezim = excluded.rezim, kdo = excluded.kdo, kdy = now();
      zmena := true;
    end if;
  end loop;
  if zmena then
    insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'kresla', m::text, stare, public.app_kresla(m));
  end if;
end $$;

-- 4) počet křesel v Přehledech z tabulky křesel
create or replace function public.prehled_provozovny() returns table(provozovna text, firma text, fransiza boolean, kresel integer, data_od date, data_do date)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform analytika.over_pristup();
  return query
  select p.nazev, f.nazev, f.nazev <> 'Kabinet holičů', analytika.kresel(p.id),
         (select min(r.zacatek)::date from analytika.rezervace_hist r),
         (select max(r.zacatek)::date from analytika.rezervace_hist r)
  from analytika.provozovna p join analytika.firma f on f.id = p.firma_id
  order by p.id;
end $$;

create or replace function public.prehled_vytizenost_mesic(p_od date, p_do date, p_hod_od integer default 7, p_hod_do integer default 22)
returns table(mesic date, provozovna text, kresel integer, obsazeno_h numeric, kapacita_h numeric, procent numeric)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform analytika.over_pristup();
  if p_hod_od < 0 or p_hod_do > 24 or p_hod_od >= p_hod_do then
    raise exception 'chybný rozsah hodin';
  end if;
  return query
  with o as (
    select v.provozovna_id, v.provozovna, date_trunc('month', v.hodina)::date as mesic, sum(v.obsazeno_kresel) as s
    from analytika.v_obsazenost_hodiny v
    where v.provozovna_id is not null and v.hodina >= p_od and v.hodina < p_do + 1
      and extract(isodow from v.hodina) <= 5 and extract(hour from v.hodina) >= p_hod_od and extract(hour from v.hodina) < p_hod_do
    group by 1, 2, 3
  ), dny as (
    select date_trunc('month', d)::date as mesic, count(*) filter (where extract(isodow from d) <= 5) as n
    from generate_series(p_od::timestamp, p_do::timestamp, interval '1 day') d group by 1
  )
  select o.mesic, o.provozovna, k.kresel, round(o.s, 1), (dny.n * (p_hod_do - p_hod_od) * k.kresel)::numeric,
         round(100 * o.s / nullif(dny.n * (p_hod_do - p_hod_od) * k.kresel, 0), 1)
  from o join dny on dny.mesic = o.mesic
  join lateral (select analytika.kresel(o.provozovna_id) as kresel) k on k.kresel is not null
  order by 1, 2;
end $$;

create or replace function public.prehled_rozvrh(p_od date, p_do date) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v jsonb;
begin
  perform analytika.over_pristup(array['admin', 'majitel', 'odpovedny']);
  if p_do < p_od or p_do - p_od > 62 then
    raise exception 'Rozvrh jde zobrazit nejvýš za 2 měsíce.';
  end if;
  select jsonb_build_object(
    'kresla', (select coalesce(jsonb_agg(jsonb_build_object('provozovna', p.nazev, 'kresel', analytika.kresel(p.id)) order by p.id), '[]')
               from analytika.provozovna p join analytika.firma f on f.id = p.firma_id
               where f.nazev = 'Kabinet holičů'),
    'data_od', (select min(o.zacatek) from analytika.reservanto_obsazenost o),
    'data_do', (select max(o.zacatek) from analytika.reservanto_obsazenost o),
    'radky', (select coalesce(jsonb_agg(jsonb_build_object(
                 'z', to_char(o.zacatek, 'YYYY-MM-DD"T"HH24:MI'),
                 'h', coalesce(h.jmeno, o.holic_zdroj),
                 'p', pr.nazev,
                 'k', case when analytika.moje_role() in ('admin', 'majitel') then o.zakaznik end) order by o.zacatek, coalesce(h.jmeno, o.holic_zdroj)), '[]')
              from analytika.reservanto_obsazenost o
              left join analytika.holic_alias a on upper(a.alias) = o.holic_zdroj
              left join analytika.holic h on h.id = a.holic_id
              left join analytika.provozovna pr on pr.id = h.provozovna_id
              where o.zacatek >= p_od and o.zacatek < p_do + 1))
  into v;
  return v;
end $$;

-- 5) kapacity: obsah uložit a tabulku zrušit
insert into aplikace.zmena (kdo, oblast, klic, pred, po)
select 'Claude (K2 – zrušení kapacit 5. 12. 2026)', 'kapacita', 'analytika.kapacita', (select jsonb_agg(to_jsonb(k)) from analytika.kapacita k), null
 where to_regclass('analytika.kapacita') is not null;
drop table if exists analytika.kapacita;
