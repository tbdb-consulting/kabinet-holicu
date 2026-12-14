-- Procesní mapa majitele (Keksa 14. 12. 2026, výběr H1 a O1): historie změn přání vzatých na vědomí a údaj, kdo a kdy naposledy uložil nastavení.
-- E-maily se do prohlížeče neposílají, jen název role.
create or replace function aplikace.role_slovem(p_email text, p_firma int)
 returns text language sql stable security definer set search_path to '' as $$
  select coalesce((select case o.role when 'majitel' then 'majitel' when 'odpovedny' then 'provozní' when 'admin' then 'správce aplikace' else o.role end
    from analytika.opravneni o where lower(o.email) = lower(p_email) order by (o.firma_id is not distinct from p_firma) desc, o.id limit 1), 'správa') $$;
revoke all on function aplikace.role_slovem(text, int) from public, anon, authenticated;

create or replace function public.app_prani_vyrizene()
 returns jsonb language plpgsql stable security definer set search_path to '' as $function$
declare f int;
begin
  perform analytika.over_pristup(array['admin', 'majitel', 'odpovedny']);
  f := aplikace.firma_ted();
  return coalesce((select jsonb_agg(jsonb_build_object('holic_id', h.id, 'jmeno', coalesce(h.zobrazene, h.jmeno), 'zmeneno', q.odeslano, 'videno', v.kdy, 'kdo', aplikace.role_slovem(v.kdo, f)) order by v.kdy desc)
    from aplikace.prani_videno v join analytika.holic h on h.id = v.holic_id left join public.dotaznik_hodiny q on q.id = v.dotaznik_id
    where h.firma_id = f), '[]'::jsonb);
end $function$;

create or replace function public.app_nastaveni_posledni()
 returns jsonb language plpgsql stable security definer set search_path to '' as $function$
declare f int; n record; p record;
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  f := aplikace.firma_ted();
  select * into n from aplikace.nastaveni x where x.firma_id = f order by x.kdy desc nulls last, x.plati_od desc limit 1;
  if not found then return null; end if;
  select * into p from aplikace.nastaveni x where x.firma_id = f and x.plati_od < n.plati_od order by x.plati_od desc limit 1;
  return jsonb_build_object('kdy', n.kdy, 'kdo', aplikace.role_slovem(n.kdo, f), 'plati_od', n.plati_od,
    'zmeneno', case when p.plati_od is null then null else (select coalesce(jsonb_agg(k order by k), '[]'::jsonb) from (select jsonb_object_keys(n.data || p.data) k) s where (n.data -> k) is distinct from (p.data -> k)) end);
end $function$;
revoke all on function public.app_prani_vyrizene() from public, anon;
revoke all on function public.app_nastaveni_posledni() from public, anon;
grant execute on function public.app_prani_vyrizene() to authenticated;
grant execute on function public.app_nastaveni_posledni() to authenticated;
