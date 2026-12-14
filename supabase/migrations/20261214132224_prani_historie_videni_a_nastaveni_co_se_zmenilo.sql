-- Keksa 14. 12. 2026: historie všech změn přání vzatých na vědomí (dřív jen poslední u holiče) a v Nastavení, co přesně se naposledy změnilo (z logu, bylo → bude).
create table if not exists aplikace.prani_videno_hist (
  id bigint generated always as identity primary key,
  holic_id int not null references analytika.holic(id),
  dotaznik_id bigint,
  kdo text,
  kdy timestamptz not null default now());
alter table aplikace.prani_videno_hist enable row level security;
revoke all on aplikace.prani_videno_hist from anon, authenticated;
insert into aplikace.prani_videno_hist (holic_id, dotaznik_id, kdo, kdy)
  select v.holic_id, v.dotaznik_id, v.kdo, v.kdy from aplikace.prani_videno v
  where not exists (select 1 from aplikace.prani_videno_hist);

create or replace function public.app_prani_videno(p_holic integer)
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
  insert into aplikace.prani_videno_hist (holic_id, dotaznik_id, kdo) values (p_holic, nid, auth.jwt() ->> 'email');
end $function$;

create or replace function public.app_prani_vyrizene()
 returns jsonb language plpgsql stable security definer set search_path to '' as $function$
declare f int;
begin
  perform analytika.over_pristup(array['admin', 'majitel', 'odpovedny']);
  f := aplikace.firma_ted();
  return coalesce((select jsonb_agg(x.j order by x.kdy desc) from (
    select v.kdy, jsonb_build_object('holic_id', h.id, 'jmeno', coalesce(h.zobrazene, h.jmeno), 'zmeneno', q.odeslano, 'videno', v.kdy, 'kdo', aplikace.role_slovem(v.kdo, f)) as j
    from aplikace.prani_videno_hist v join analytika.holic h on h.id = v.holic_id left join public.dotaznik_hodiny q on q.id = v.dotaznik_id
    where h.firma_id = f order by v.kdy desc limit 30) x), '[]'::jsonb);
end $function$;

create or replace function public.app_nastaveni_posledni()
 returns jsonb language plpgsql stable security definer set search_path to '' as $function$
declare f int; n record; l record;
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  f := aplikace.firma_ted();
  select * into n from aplikace.nastaveni x where x.firma_id = f order by x.kdy desc nulls last, x.plati_od desc limit 1;
  if not found then return null; end if;
  -- poslední uložení, které opravdu něco změnilo (log může být vypnutý nebo uklizený – pak se změny neukážou)
  select g.kdy, g.kdo_role, g.pred -> 'data' as pred, g.po -> 'data' as po into l from aplikace.log g
    where g.akce = 'nastaveni.zmenit' and g.firma_id = f and g.vysledek = 'ok' and (g.pred -> 'data') is not null and (g.pred -> 'data') is distinct from (g.po -> 'data')
    order by g.id desc limit 1;
  return jsonb_build_object('kdy', n.kdy, 'kdo', aplikace.role_slovem(n.kdo, f), 'plati_od', n.plati_od,
    'zmeny_kdy', l.kdy,
    'zmeny', case when l.kdy is null then null else (select coalesce(jsonb_agg(jsonb_build_object('k', k, 'bylo', l.pred -> k, 'bude', l.po -> k) order by k), '[]'::jsonb)
      from (select jsonb_object_keys(l.pred || l.po) k) s where (l.pred -> k) is distinct from (l.po -> k)) end);
end $function$;
