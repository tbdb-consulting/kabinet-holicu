-- Další termín po střihu jako kalendář holiče po týdnech (Keksa 10. 12. 2026): výchozí týden = 5 týdnů po střihu, šipkami o týden vpřed a vzad.
-- Jen čte; rezervaci dál dělá app_strih_dalsi(p_strih_id, null, p_z).
create or replace function public.app_strih_tyden(p_strih_id bigint, p_od date default null)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare hid int; r aplikace.rezervace_strihu; t timestamp; po date; cil date; fid int;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  hid := analytika.muj_holic();
  if hid is null then raise exception 'Další termín domlouvá jen holič.' using errcode = '42501'; end if;
  select * into r from aplikace.rezervace_strihu where id = p_strih_id and holic_id = hid;
  if not found then raise exception 'Střih jsem nenašel.'; end if;
  t := aplikace.ted(r.zkusebni); fid := aplikace.firma_holice(hid);
  cil := (r.zacatek + interval '5 weeks')::date;
  po := greatest(date_trunc('week', coalesce(p_od, cil))::date, date_trunc('week', t)::date);
  return jsonb_build_object('od', po, 'cil', cil, 'cil_tyden', date_trunc('week', cil)::date, 'prvni', date_trunc('week', t)::date,
    'zverejneno', exists (select 1 from aplikace.tyden w where w.od = po and w.firma_id = fid and w.stav in ('zverejneno', 'vyuctovano')),
    'posledni', (select max(w.od) from aplikace.tyden w where w.firma_id = fid and w.stav in ('zverejneno', 'vyuctovano')),
    'dny', (select jsonb_agg(jsonb_build_object('d', po + i,
              'kresla', (select coalesce(jsonb_agg(jsonb_build_object('a', s.hod_od, 'b', s.hod_do) order by s.hod_od), '[]'::jsonb) from aplikace.smena s where s.holic_id = hid and s.tyden_od = po and s.den = i),
              'volne', (select coalesce(jsonb_agg(to_char(x, 'YYYY-MM-DD"T"HH24:MI') order by x), '[]'::jsonb) from aplikace.strih_volne(hid, po + i, 600, t) x where x::date = po + i),
              'obsazeno', (select count(*) from aplikace.rezervace_strihu q where q.holic_id = hid and q.zruseno is null and q.zacatek::date = po + i)) order by i)
              from generate_series(0, 6) i));
end $$;
revoke all on function public.app_strih_tyden(bigint, date) from public, anon;
grant execute on function public.app_strih_tyden(bigint, date) to authenticated;
