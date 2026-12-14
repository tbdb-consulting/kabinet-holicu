-- Oprava 14. 12. 2026: seznam uživatelů bere e-mail i z opravnění (majitel holič bez e-mailu u holiče se ukazoval jako nepozvaný);
-- majitel přidává holiče do další firmy jen mezi skutečnými, nebo jen mezi zkušebními firmami (zkušební holič nesmí do skutečné firmy).
create or replace function public.app_uzivatele() returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare f int; r text := analytika.moje_role();
begin
  perform analytika.over_pristup(array['admin', 'majitel', 'odpovedny']);
  f := aplikace.firma_ted();
  return jsonb_build_object(
    'firma_id', f, 'role', r,
    -- další firmy, kam smí holiče přidat: majitel jen mezi skutečnými, nebo jen mezi zkušebními firmami
    'firmy_dalsi', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'nazev', x.nazev) order by x.id), '[]'::jsonb) from analytika.firma x
                     where x.id <> f and (r = 'admin' or coalesce(x.zkusebni, false) = coalesce((select y.zkusebni from analytika.firma y where y.id = f), false))),
    'provozovny', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'nazev', p.nazev) order by p.id), '[]'::jsonb) from analytika.provozovna p where p.firma_id = f),
    'uzivatele', (select coalesce(jsonb_agg(u order by (u->>'aktivni')::boolean desc, u->>'poradi', lower(u->>'jmeno')), '[]'::jsonb) from (
      select jsonb_build_object(
        'holic_id', h.id, 'email', coalesce(lower(h.email), o.email), 'jmeno', coalesce(h.zobrazene, h.jmeno), 'cele_jmeno', h.cele_jmeno,
        'aktivni', h.aktivni, 'zkusebni', h.zkusebni, 'barva', h.barva, 'jazyk', h.jazyk,
        'provozovna_id', h.provozovna_id, 'provozovna', (select p.nazev from analytika.provozovna p where p.id = h.provozovna_id),
        'dalsi_firmy', coalesce(to_jsonb(h.dalsi_firmy), '[]'::jsonb),
        'role', coalesce(o.role, 'holic'), 'je_holic', coalesce(o.je_holic, true),
        'hodin_tyden', (select v.hodin_tyden from analytika.v_najem_rozhodnuti_posledni v where v.holic_id = h.id),
        'fix', (select v.hodin_fixu_tyden > 0 from analytika.v_najem_rozhodnuti_posledni v where v.holic_id = h.id),
        'prihlasen', (select max(a.last_sign_in_at) from auth.users a where lower(a.email) in (lower(h.email), o.email)),
        'pozvanka', (select max(p.kdy) from aplikace.pozvanka p where p.email in (lower(h.email), o.email)),
        'poradi', case coalesce(o.role, 'holic') when 'majitel' then '1' when 'odpovedny' then '2' else '3' end) u
        from analytika.holic h
        left join lateral (select x.role, x.je_holic, x.email from analytika.opravneni x where (x.holic_id = h.id or x.email = lower(h.email)) and x.role in ('majitel', 'odpovedny', 'admin')
                            order by array_position(array['admin','majitel','odpovedny'], x.role) limit 1) o on true
       where h.firma_id = f and (h.aktivni or r in ('admin', 'majitel', 'odpovedny'))
      union all
      select jsonb_build_object(
        'holic_id', null, 'email', o.email, 'jmeno', coalesce(nullif(btrim(o.poznamka), ''), aplikace.uzivatel_jmeno(o.email)), 'cele_jmeno', null,
        'aktivni', true, 'zkusebni', false, 'barva', null, 'jazyk', null, 'provozovna_id', null, 'provozovna', null, 'dalsi_firmy', '[]'::jsonb,
        'role', o.role, 'je_holic', false, 'hodin_tyden', null, 'fix', false,
        'prihlasen', (select max(a.last_sign_in_at) from auth.users a where lower(a.email) = o.email),
        'pozvanka', (select max(p.kdy) from aplikace.pozvanka p where p.email = o.email),
        'poradi', case o.role when 'majitel' then '1' else '2' end)
        from analytika.opravneni o
       where o.firma_id = f and o.role in ('majitel', 'odpovedny')
         and not exists (select 1 from analytika.holic h where h.firma_id = f and (h.id = o.holic_id or lower(h.email) = o.email))) x(u)));
end $$;
revoke all on function public.app_uzivatele() from public, anon;
grant execute on function public.app_uzivatele() to authenticated;

create or replace function public.app_holic_dalsi_firmy(p_holic_id integer, p_firmy integer[]) returns void language plpgsql security definer set search_path to '' as $$
declare h analytika.holic; nove int[];
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  select * into h from analytika.holic x where x.id = p_holic_id and x.aktivni;
  if h.id is null or (analytika.moje_role() <> 'admin' and h.firma_id <> aplikace.firma_ted()) then raise exception 'Holič nenalezen.'; end if;
  select coalesce(array_agg(distinct f.id order by f.id), '{}') into nove from analytika.firma f where f.id = any(coalesce(p_firmy, '{}')) and f.id <> h.firma_id;
  if exists (select 1 from unnest(coalesce(p_firmy, '{}')) x where x <> h.firma_id and not exists (select 1 from analytika.firma f where f.id = x)) then raise exception 'Firmu jsem nenašel.'; end if;
  if analytika.moje_role() <> 'admin' and exists (select 1 from analytika.firma f where f.id = any(nove) and coalesce(f.zkusebni, false) <> coalesce((select x.zkusebni from analytika.firma x where x.id = h.firma_id), false)) then
    raise exception 'Firmu jsem nenašel.'; end if;
  if nove is not distinct from h.dalsi_firmy then return; end if;
  if exists (select 1 from aplikace.smena s where s.holic_id = h.id and s.firma_id <> h.firma_id and not s.firma_id = any(nove)
              and aplikace.smena_zacatek(s.tyden_od, s.den, s.hod_od) > now()) then
    raise exception 'Holič má v té firmě ještě budoucí rezervovaná křesla. Nejdřív je uvolni nebo přeplánuj.';
  end if;
  update analytika.holic set dalsi_firmy = nove where id = h.id;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'holic', 'dalsi_firmy ' || h.id, to_jsonb(h.dalsi_firmy), to_jsonb(nove));
end $$;
