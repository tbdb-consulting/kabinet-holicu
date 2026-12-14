-- Změněná přání holičů (Keksa 14. 12. 2026, výběr A1 B1 C1 D1 E1 F1 G1): správa vidí, kdo od posledního schválení týdne změnil „Kdy chci stříhat“,
-- předchozí a nové přání, střety se schválenými a zveřejněnými týdny, a změnu může vzít na vědomí (společně pro majitele i provozního).
create table if not exists aplikace.prani_videno (
  holic_id int primary key references analytika.holic(id),
  dotaznik_id bigint not null,
  kdo text,
  kdy timestamptz not null default now());
alter table aplikace.prani_videno enable row level security;

create or replace function public.app_prani_zmeny()
 returns jsonb language plpgsql stable security definer set search_path to '' as $function$
declare f int; t0 timestamptz;
begin
  perform analytika.over_pristup(array['admin', 'majitel', 'odpovedny']);
  f := aplikace.firma_ted();
  select max(t.schvaleno) into t0 from aplikace.tyden t where t.firma_id = f;
  return jsonb_build_object('od', t0, 'zmeny', coalesce((select jsonb_agg(x.j order by x.kdy desc) from (
    select n.odeslano as kdy, jsonb_build_object('holic_id', h.id, 'jmeno', coalesce(h.zobrazene, h.jmeno), 'kdy', n.odeslano, 'nove', n.data, 'drive', d.data, 'drive_kdy', d.odeslano,
      'strety', (select coalesce(jsonb_agg(jsonb_build_object('tyden', s.tyden_od, 'stav', t.stav, 'kod', k.kod, 'd', s.den, 'a', s.hod_od, 'b', s.hod_do, 'hodiny', hh.hod) order by s.tyden_od, s.den, s.hod_od), '[]'::jsonb)
        from aplikace.smena s join aplikace.tyden t on t.od = s.tyden_od and t.firma_id = s.firma_id join analytika.kreslo k on k.id = s.kreslo_id
        cross join lateral (select jsonb_agg(g order by g) as hod from generate_series(s.hod_od::int, s.hod_do::int - 1) g
          where coalesce(n.data -> 'hodiny' -> (case when jsonb_exists(n.data -> 'hodiny', 'kazdy') then 'kazdy' when extract(week from s.tyden_od)::int % 2 = 0 then 'sudy' else 'lichy' end)
            -> ((array['Po', 'Ut', 'St', 'Ct', 'Pa', 'So', 'Ne'])[s.den + 1]) -> 'nemuzu', '[]'::jsonb) @> to_jsonb(g)) hh
        where s.holic_id = h.id and s.firma_id = f and t.stav in ('schvaleno', 'zverejneno') and aplikace.smena_zacatek(s.tyden_od, s.den::int, s.hod_od::int) > now() and hh.hod is not null)) as j
    from analytika.holic h
    join lateral (select q.* from public.dotaznik_hodiny q where q.holic_id = h.id order by q.odeslano desc, q.id desc limit 1) n on true
    left join aplikace.prani_videno v on v.holic_id = h.id
    left join lateral (select q.* from public.dotaznik_hodiny q where q.holic_id = h.id and q.id <> n.id and (q.id = v.dotaznik_id or q.odeslano <= t0) order by q.odeslano desc, q.id desc limit 1) d on true
    where h.aktivni and h.firma_id = f and t0 is not null and n.odeslano > t0 and (v.dotaznik_id is null or v.dotaznik_id <> n.id)
      and (d.id is null or (d.data - 'jazyk') is distinct from (n.data - 'jazyk'))) x), '[]'::jsonb));
end $function$;

create or replace function public.app_prani_videno(p_holic int)
 returns void language plpgsql security definer set search_path to '' as $function$
declare f int; nid bigint;
begin
  perform analytika.over_pristup(array['admin', 'majitel', 'odpovedny']);
  f := aplikace.firma_ted();
  if not exists (select 1 from analytika.holic h where h.id = p_holic and h.firma_id = f) then raise exception 'Neznámý holič.'; end if;
  select q.id into nid from public.dotaznik_hodiny q where q.holic_id = p_holic order by q.odeslano desc, q.id desc limit 1;
  if nid is null then raise exception 'Holič zatím žádné přání neodeslal.'; end if;
  insert into aplikace.prani_videno (holic_id, dotaznik_id, kdo, kdy) values (p_holic, nid, auth.jwt() ->> 'email', now())
    on conflict (holic_id) do update set dotaznik_id = excluded.dotaznik_id, kdo = excluded.kdo, kdy = excluded.kdy;
end $function$;
revoke all on function public.app_prani_zmeny() from public, anon;
revoke all on function public.app_prani_videno(int) from public, anon;
grant execute on function public.app_prani_zmeny() to authenticated;
grant execute on function public.app_prani_videno(int) to authenticated;
