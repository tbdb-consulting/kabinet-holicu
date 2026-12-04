-- Keksa 4. 12. 2026 (návrh změn po kroku D8, N1 a N2).
-- N1: verze nastavení platí od pondělí zvoleného týdne (dřív od 1. dne měsíce). Starší verze s datem 1. dne měsíce zůstávají platné.
-- N2: aplikace dostane všechna rozhodnutí o nájmu s datem „platí od“, aby každý týden plánu použil rozhodnutí platné v jeho pondělí.

alter table aplikace.nastaveni drop constraint nastaveni_plati_od_check;
alter table aplikace.nastaveni add constraint nastaveni_plati_od_check
  check (extract(day from plati_od) = 1 or extract(isodow from plati_od) = 1);   -- pondělí týdne, nebo (starší verze) 1. den měsíce

-- datum verze, do které se ukládá: existující verze se upravuje, jinak nová verze od pondělí týdne
create function aplikace.verze_od(p date) returns date language sql stable set search_path = '' as $$
  select case when exists (select 1 from aplikace.nastaveni n where n.plati_od = p) then p else aplikace.tyden_od(p) end $$;

-- čtení: nastavení platné v den p_mesic (aplikace posílá pondělí posledního týdne plánu); rozpis měsíce beze změny
create or replace function public.app_nacti(p_mesic date)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare m date := aplikace.mesic(p_mesic); r text := analytika.moje_role(); v jsonb;
begin
  perform analytika.over_pristup(array['admin', 'majitel', 'odpovedny']);
  select jsonb_build_object(
    'role', r,
    'mesic', m,
    'nastaveni', (select jsonb_build_object('plati_od', n.plati_od, 'data', n.data, 'kdo', n.kdo, 'kdy', n.kdy)
                  from aplikace.nastaveni n where n.plati_od <= p_mesic order by n.plati_od desc limit 1),
    'verze', (select coalesce(jsonb_agg(jsonb_build_object('plati_od', n.plati_od, 'kdo', n.kdo, 'kdy', n.kdy) order by n.plati_od desc), '[]') from aplikace.nastaveni n),
    'osoby', (select coalesce(jsonb_object_agg(o.jmeno, o.data), '{}') from aplikace.osoba o),
    'rozpis', (select to_jsonb(z) - 'smeny' from aplikace.rozpis z where z.mesic = m)
  ) into v;
  return v;
end $$;

create or replace function public.app_uloz_nastaveni(p_od date, p_data jsonb) returns void
language plpgsql security definer set search_path = '' as $$
declare m date := aplikace.verze_od(p_od); stare jsonb;
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  if p_data is null or jsonb_typeof(p_data) <> 'object' or length(p_data::text) > 50000 then raise exception 'Chybné nastavení.'; end if;
  select n.data into stare from aplikace.nastaveni n where n.plati_od = m;
  if stare is not distinct from p_data then return; end if;
  insert into aplikace.nastaveni (plati_od, data, kdo) values (m, p_data, aplikace.kdo())
  on conflict (plati_od) do update set data = excluded.data, kdo = excluded.kdo, kdy = now();
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'nastaveni', m::text, stare, p_data);
end $$;

create or replace function public.app_uloz_kresla(p_od date, p_kresla jsonb) returns void
language plpgsql security definer set search_path = '' as $$
declare m date := aplikace.verze_od(p_od); zaklad jsonb; stare jsonb;
begin
  perform analytika.over_pristup(array['admin', 'majitel', 'odpovedny']);
  if p_kresla is null or jsonb_typeof(p_kresla) <> 'array' or length(p_kresla::text) > 10000 then raise exception 'Chybná křesla.'; end if;
  select n.data into zaklad from aplikace.nastaveni n where n.plati_od <= m order by n.plati_od desc limit 1;
  stare := zaklad -> 'kresla';
  if stare is not distinct from p_kresla then return; end if;
  insert into aplikace.nastaveni (plati_od, data, kdo) values (m, coalesce(zaklad, '{}') || jsonb_build_object('kresla', p_kresla), aplikace.kdo())
  on conflict (plati_od) do update set data = aplikace.nastaveni.data || jsonb_build_object('kresla', p_kresla), kdo = excluded.kdo, kdy = now();
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'kresla', m::text, stare, p_kresla);
end $$;

-- parametry plánu podle verze platné v daný den (dřív podle měsíce)
create or replace function aplikace.plan_param(p date, out tydnu int, out gen_den int, out gen_cas time, out plan_od date)
language sql stable as $$
  select least(greatest(coalesce((n.data ->> 'tydnu')::int, 7), 1), 12),
         least(greatest(coalesce((n.data ->> 'genDen')::int, 4), 0), 6),
         coalesce(nullif(n.data ->> 'genCas', '')::time, '15:00'),
         coalesce(nullif(n.data ->> 'planOd', '')::date, '2026-12-07')
  from (select 1) x left join lateral (select data from aplikace.nastaveni where plati_od <= p order by plati_od desc limit 1) n on true
$$;

-- N2: všechna rozhodnutí o nájmu (ne jen poslední) s příznakem „posledni“; týden plánu si vybere rozhodnutí platné v jeho pondělí
create or replace function public.app_najem_rozhodnuti()
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  return coalesce((select jsonb_agg(jsonb_build_object(
      'id', r.id, 'jmeno', h.jmeno, 'zpusob', r.zpusob, 'hodin_tyden', r.hodin_tyden, 'hodin_smeny_tyden', r.hodin_smeny_tyden, 'smeny', r.smeny,
      'cena_hodiny', r.cena_hodiny, 'pausal', r.pausal, 'castka_mesic', r.castka_mesic, 'dnes_mesic', r.dnes_mesic,
      'stav', r.stav, 'plati_od', r.plati_od, 'rozhodnuto', r.rozhodnuto, 'poznamka', r.poznamka,
      'posledni', exists (select 1 from analytika.v_najem_rozhodnuti_posledni v where v.id = r.id),
      'kresla', coalesce((select jsonb_agg(jsonb_build_object('poradi', k.poradi, 'kod', k.kreslo_kod, 'okno', k.okno) order by k.poradi)
                          from analytika.najem_rozhodnuti_kreslo k where k.rozhodnuti_id = r.id), '[]'::jsonb))
    order by h.jmeno, r.rozhodnuto, r.id)
    from analytika.najem_rozhodnuti r join analytika.holic h on h.id = r.holic_id), '[]'::jsonb);
end $$;
