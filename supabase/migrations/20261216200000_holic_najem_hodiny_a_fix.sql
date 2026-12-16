-- Hodiny týdně, fixní blok a výhradní křeslo holiče z aplikace (výběr Keksy 14. 12. 2026: hodiny smí majitel i provozní, fixní blok jen majitel).
-- Každé uložení = nové rozhodnutí o nájmu (analytika.najem_rozhodnuti + fixni_blok); druhé uložení týž den přepíše dnešní řádek. Původní stav do aplikace.zmena.

create or replace function public.app_holic_najem(p_holic_id integer)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare h analytika.holic; maj boolean; r analytika.najem_rozhodnuti; c record; m date := date_trunc('month', (now() at time zone 'Europe/Prague'))::date;
begin
  perform analytika.over_pristup(array['admin', 'majitel', 'odpovedny']);
  h := aplikace.uz_holic(p_holic_id);
  maj := analytika.moje_role() in ('admin', 'majitel');
  select * into r from analytika.najem_rozhodnuti x where x.holic_id = h.id order by x.rozhodnuto desc, x.id desc limit 1;
  select * into c from analytika.cenik((m + interval '1 month')::date, h.firma_id);
  return jsonb_build_object(
    'holic_id', h.id, 'jmeno', coalesce(h.zobrazene, h.jmeno), 'smi_fix', maj, 'ma', r.id is not null,
    'hodin', coalesce(r.hodin_smen_tyden, 0), 'plati_od', r.plati_od,
    'fix', coalesce((select jsonb_agg(jsonb_build_object('kod', k.kod, 'den', b.den, 'od', b.hod_od, 'do', b.hod_do) order by b.den, b.hod_od)
                       from analytika.fixni_blok b join analytika.kreslo k on k.id = b.kreslo_id where b.rozhodnuti_id = r.id), '[]'::jsonb),
    'castka', case when maj then r.castka_mesic end,
    'cenik', case when maj then jsonb_build_object('cena_hodiny', c.cena_hodiny, 'pausal_fix', c.pausal_fix, 'hodin_fix', c.hodin_fix) end,
    'kresla', coalesce((select jsonb_agg(k.kod order by k.provozovna_id, k.poradi) from analytika.kreslo k where k.aktivni and aplikace.firma_kresla(k.id) = h.firma_id), '[]'::jsonb),
    'mesice', jsonb_build_array(m, (m + interval '1 month')::date, (m + interval '2 month')::date));
end $$;

create or replace function public.app_holic_najem_uloz(p_holic_id integer, p_hodin numeric, p_plati_od date, p_fix jsonb default null)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare h analytika.holic; maj boolean; r analytika.najem_rozhodnuti; c record; x jsonb; kid int; fh numeric := 0; castka numeric; nid bigint;
  dnes date := (now() at time zone 'Europe/Prague')::date; hod numeric := round(coalesce(p_hodin, 0), 1); bl jsonb; pred jsonb;
begin
  perform analytika.over_pristup(array['admin', 'majitel', 'odpovedny']);
  h := aplikace.uz_holic(p_holic_id);
  maj := analytika.moje_role() in ('admin', 'majitel');
  if not h.aktivni then raise exception 'Holič je vypnutý.'; end if;
  if p_fix is not null and not maj then raise exception 'Fixní blok smí měnit jen majitel.' using errcode = '42501'; end if;
  if hod < 0 or hod > 60 then raise exception 'Hodiny týdně zadej od 0 do 60.'; end if;
  if p_plati_od is null or extract(day from p_plati_od) <> 1 then raise exception 'Změna platí vždy od 1. dne měsíce.'; end if;
  if p_plati_od < date_trunc('month', dnes)::date or p_plati_od > (date_trunc('month', dnes) + interval '6 month')::date then raise exception 'Vyber tento nebo některý z příštích měsíců.'; end if;
  select * into r from analytika.najem_rozhodnuti q where q.holic_id = h.id order by q.rozhodnuto desc, q.id desc limit 1;
  if r.id is not null and p_plati_od < r.plati_od then raise exception 'Holič už má domluvu platnou od %. Vyber stejný nebo pozdější měsíc.', to_char(r.plati_od, 'FMDD. FMMM. YYYY'); end if;
  bl := coalesce((select jsonb_agg(jsonb_build_object('kod', k.kod, 'den', b.den, 'od', b.hod_od, 'do', b.hod_do) order by b.den, b.hod_od)
                    from analytika.fixni_blok b join analytika.kreslo k on k.id = b.kreslo_id where b.rozhodnuti_id = r.id), '[]'::jsonb);
  pred := case when r.id is null then null else jsonb_build_object('id', r.id, 'hodin', r.hodin_smen_tyden, 'plati_od', r.plati_od, 'rozhodnuto', r.rozhodnuto, 'castka_mesic', r.castka_mesic, 'smeny', r.smeny, 'fix', bl) end;
  if p_fix is not null then
    if jsonb_typeof(p_fix) <> 'array' or jsonb_array_length(p_fix) > 40 then raise exception 'Fixní bloky nejsou zadané správně.'; end if;
    bl := p_fix;
  end if;
  for x in select * from jsonb_array_elements(bl) loop
    if (x ->> 'den')::int not between 0 and 4 or (x ->> 'od')::int < 7 or (x ->> 'do')::int > 22 or (x ->> 'od')::int >= (x ->> 'do')::int then raise exception 'Fixní blok: den Po–Pá, čas 7–22, konec po začátku.'; end if;
    if not exists (select 1 from analytika.kreslo k where k.kod = x ->> 'kod' and k.aktivni and aplikace.firma_kresla(k.id) = h.firma_id) then raise exception 'Křeslo % ve firmě není.', coalesce(x ->> 'kod', '?'); end if;
    fh := fh + ((x ->> 'do')::int - (x ->> 'od')::int);
  end loop;
  if hod = 0 and fh = 0 and r.id is null then raise exception 'Zadej hodiny týdně nebo fixní blok.'; end if;
  select * into c from analytika.cenik(p_plati_od, h.firma_id);
  castka := (case when fh > 0 then ceil(round(c.pausal_fix * fh / c.hodin_fix, 2) / 10) * 10 else 0 end) + ceil(round(hod * 4.33 * c.cena_hodiny, 2) / 10) * 10;
  if r.id is not null and r.rozhodnuto = dnes then
    delete from analytika.fixni_blok where rozhodnuti_id = r.id;
    update analytika.najem_rozhodnuti set plati_od = p_plati_od, hodin_smen_tyden = hod, castka_mesic = castka,
           smeny = case when hod = r.hodin_smen_tyden then r.smeny else '{}'::jsonb end, zdroj = 'aplikace', stav = 'ano' where id = r.id;
    nid := r.id;
  else
    insert into analytika.najem_rozhodnuti (holic_id, rozhodnuto, plati_od, smeny, castka_mesic, dnes_mesic, prani_hodin_tyden, prani_text, prani_vyjit, stav, zdroj, hodin_smen_tyden)
    values (h.id, dnes, p_plati_od, case when hod = r.hodin_smen_tyden then r.smeny else '{}'::jsonb end, castka, r.dnes_mesic, r.prani_hodin_tyden, r.prani_text, r.prani_vyjit, 'ano', 'aplikace', hod)
    returning id into nid;
  end if;
  for x in select * from jsonb_array_elements(bl) loop
    select k.id into kid from analytika.kreslo k where k.kod = x ->> 'kod' and k.aktivni and aplikace.firma_kresla(k.id) = h.firma_id limit 1;
    insert into analytika.fixni_blok (rozhodnuti_id, kreslo_id, den, hod_od, hod_do) values (nid, kid, (x ->> 'den')::int, (x ->> 'od')::int, (x ->> 'do')::int);
  end loop;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po, firma_id)
  values (aplikace.kdo(), 'najem_rozhodnuti', h.id::text, pred, jsonb_build_object('id', nid, 'hodin', hod, 'plati_od', p_plati_od, 'castka_mesic', castka, 'fix', bl), h.firma_id);
  return jsonb_build_object('id', nid, 'hodin', hod, 'hodin_fixu', fh, 'plati_od', p_plati_od, 'castka', case when maj then castka end);
end $$;

revoke all on function public.app_holic_najem(integer) from public, anon;
revoke all on function public.app_holic_najem_uloz(integer, numeric, date, jsonb) from public, anon;
grant execute on function public.app_holic_najem(integer) to authenticated;
grant execute on function public.app_holic_najem_uloz(integer, numeric, date, jsonb) to authenticated;
