-- Platby po firmách (Keksa 13. 12. 2026): franšíza je nezávislá firma a v platbách má totéž co Kabinet holičů – vlastní účet pro platby
-- a splatnost, předpisy se svým účtem, nahrání výpisu z banky a vlastní klíč pro příjem oznámení z banky.
-- Dřív: platební údaje i stav banky byl jediný řádek pro celou aplikaci (id = 1) a platby firmu nenesly.
-- Původní obsah tabulek je v aplikace.zmena (oblast 'platby', klíč 'stav pred zmenou 13. 12. 2026').

-- 1) účet pro platby a splatnost: jeden řádek na firmu (id = číslo firmy)
alter table aplikace.platebni_udaje drop constraint platebni_udaje_id_check;
alter table aplikace.platebni_udaje alter column id drop default;
alter table aplikace.platebni_udaje add column firma_id integer references analytika.firma(id);
update aplikace.platebni_udaje set firma_id = id;
alter table aplikace.platebni_udaje alter column firma_id set not null;
alter table aplikace.platebni_udaje add constraint platebni_udaje_firma_key unique (firma_id);
insert into aplikace.platebni_udaje (id, firma_id, kdo) select f.id, f.id, 'platby po firmách' from analytika.firma f where not exists (select 1 from aplikace.platebni_udaje u where u.firma_id = f.id);

-- 2) příjem oznámení z banky: jeden řádek na firmu, vzniká s prvním klíčem
alter table aplikace.banka_prijem drop constraint banka_prijem_id_check;
alter table aplikace.banka_prijem alter column id drop default;
alter table aplikace.banka_prijem add column firma_id integer references analytika.firma(id);
update aplikace.banka_prijem set firma_id = id;
alter table aplikace.banka_prijem alter column firma_id set not null;
alter table aplikace.banka_prijem add constraint banka_prijem_firma_key unique (firma_id);

-- 3) platba nese firmu (i ta, která ještě nemá přiřazeného holiče)
alter table aplikace.platba add column firma_id integer references analytika.firma(id);
update aplikace.platba b set firma_id = coalesce((select h.firma_id from analytika.holic h where h.id = b.holic_id), 1);
alter table aplikace.platba alter column firma_id set not null;
create index platba_firma_idx on aplikace.platba (firma_id);

create or replace function aplikace.udaje_json() returns jsonb language sql stable set search_path to '' as $function$
  select coalesce((select jsonb_build_object('iban', u.iban, 'prijemce', u.prijemce, 'splat_den', u.splat_den) from aplikace.platebni_udaje u where u.firma_id = aplikace.firma_ted()),
                  jsonb_build_object('iban', null, 'prijemce', null, 'splat_den', 15)) $function$;

create or replace function public.app_uloz_platebni_udaje(p_iban text, p_prijemce text, p_splat_den integer) returns void
language plpgsql security definer set search_path to '' as $function$
declare i text := nullif(upper(regexp_replace(coalesce(p_iban, ''), '\s', '', 'g')), ''); pred jsonb; c text; z numeric := 0; ch text; f int := aplikace.firma_ted();
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  if i is not null then
    if i !~ '^CZ\d{22}$' then raise exception 'IBAN musí být český: CZ a 22 číslic.'; end if;
    c := substr(i, 5) || '1235' || substr(i, 3, 2);
    foreach ch in array regexp_split_to_array(c, '') loop z := mod(z * 10 + ch::int, 97); end loop;
    if z <> 1 then raise exception 'IBAN nesedí (kontrolní číslice).'; end if;
  end if;
  if p_splat_den is null or p_splat_den not between 1 and 28 then raise exception 'Den splatnosti musí být 1 až 28.'; end if;
  select to_jsonb(u) into pred from aplikace.platebni_udaje u where u.firma_id = f;
  insert into aplikace.platebni_udaje (id, firma_id, iban, prijemce, splat_den, kdo, kdy)
    values (f, f, i, nullif(left(btrim(coalesce(p_prijemce, '')), 60), ''), p_splat_den, aplikace.kdo(), now())
  on conflict (firma_id) do update set iban = excluded.iban, prijemce = excluded.prijemce, splat_den = excluded.splat_den, kdo = excluded.kdo, kdy = excluded.kdy;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po, firma_id) values (aplikace.kdo(), 'platebni_udaje', f::text, pred, (select to_jsonb(u) from aplikace.platebni_udaje u where u.firma_id = f), f);
end $function$;

create or replace function public.app_banka_novy_klic() returns text
language plpgsql security definer set search_path to '' as $function$
declare k text := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''); f int := aplikace.firma_ted();
begin
  perform analytika.over_pristup(array['admin']);
  insert into aplikace.banka_prijem (id, firma_id, klic_otisk, klic_kdy) values (f, f, encode(sha256(convert_to(k, 'UTF8')), 'hex'), now())
  on conflict (firma_id) do update set klic_otisk = excluded.klic_otisk, klic_kdy = excluded.klic_kdy;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po, firma_id) values (aplikace.kdo(), 'banka_klic', f::text, null, to_jsonb('nový klíč'::text), f);
  return k;
end $function$;

create or replace function public.app_banka_stav() returns jsonb
language plpgsql stable security definer set search_path to '' as $function$
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  return coalesce((select jsonb_build_object('klic', b.klic_otisk is not null, 'klic_kdy', b.klic_kdy, 'beh', b.posledni_beh, 'platba', b.posledni_platba,
            'neprectenych', b.neprectenych, 'chyba', b.posledni_chyba, 'ted', now()) from aplikace.banka_prijem b where b.firma_id = aplikace.firma_ted()),
    jsonb_build_object('klic', false, 'klic_kdy', null, 'beh', null, 'platba', null, 'neprectenych', 0, 'chyba', null, 'ted', now()));
end $function$;

create or replace function public.app_import_plateb(p_radky jsonb) returns jsonb
language plpgsql security definer set search_path to '' as $function$
declare r jsonb; nov int := 0; spar int := 0; dup int := 0; presk int := 0; hid int; v text; pid bigint; f int := aplikace.firma_ted();
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  if p_radky is null or jsonb_typeof(p_radky) <> 'array' or jsonb_array_length(p_radky) > 5000 then raise exception 'Chybná data výpisu.'; end if;
  for r in select * from jsonb_array_elements(p_radky) loop
    if coalesce((r->>'castka')::numeric, 0) <= 0 or nullif(r->>'id', '') is null or nullif(r->>'datum', '') is null then presk := presk + 1; continue; end if;
    if exists (select 1 from aplikace.platba where zdroj_id = r->>'id' or par_id = r->>'id') then dup := dup + 1; continue; end if;
    v := nullif(ltrim(regexp_replace(coalesce(r->>'vs', ''), '\D', '', 'g'), '0'), '');
    select b.id into pid from aplikace.platba b
     where b.firma_id = f and b.zdroj = 'banka' and b.par_id is null and b.castka = (r->>'castka')::numeric and b.vs is not distinct from v
       and abs(b.datum - (r->>'datum')::date) <= 1
     order by abs(b.datum - (r->>'datum')::date), b.id limit 1;
    if pid is not null then update aplikace.platba set par_id = r->>'id' where id = pid; dup := dup + 1; continue; end if;
    hid := null;
    select h.id into hid from analytika.holic h where h.vs = v and h.firma_id = f;
    insert into aplikace.platba (holic_id, datum, castka, vs, zprava, protiucet, zdroj, zdroj_id, firma_id)
      values (hid, (r->>'datum')::date, (r->>'castka')::numeric, v, left(r->>'zprava', 200), left(r->>'protiucet', 60), 'vypis', r->>'id', f);
    nov := nov + 1; if hid is not null then spar := spar + 1; end if;
  end loop;
  return jsonb_build_object('novych', nov, 'sparovanych', spar, 'duplicit', dup, 'preskoceno', presk);
end $function$;

-- firmu určuje klíč: každá firma má vlastní
create or replace function public.app_platby_z_banky(p_klic text, p_platby jsonb default '[]'::jsonb, p_neprectenych integer default 0) returns jsonb
language plpgsql security definer set search_path to '' as $function$
declare r jsonb; nov int := 0; spar int := 0; dup int := 0; presk int := 0; hid int; v text; zid text; d date; c numeric; pid bigint; f int;
begin
  if p_klic is not null and length(p_klic) >= 32 then
    select firma_id into f from aplikace.banka_prijem where klic_otisk = encode(sha256(convert_to(p_klic, 'UTF8')), 'hex');
  end if;
  if f is null then raise exception 'Neplatný klíč.' using errcode = '42501'; end if;
  if p_platby is null or jsonb_typeof(p_platby) <> 'array' or jsonb_array_length(p_platby) > 200 then raise exception 'Chybná data.'; end if;
  for r in select * from jsonb_array_elements(p_platby) loop
    begin
      c := (r->>'castka')::numeric; d := (r->>'datum')::date;
    exception when others then c := null; d := null; end;
    if coalesce(c, 0) <= 0 or d is null or coalesce(r->>'kod', '') !~ '^\d{6,30}$' then presk := presk + 1; continue; end if;
    zid := 'airbank:' || (r->>'kod');
    if exists (select 1 from aplikace.platba where zdroj_id = zid or par_id = zid) then dup := dup + 1; continue; end if;
    v := nullif(ltrim(regexp_replace(coalesce(r->>'vs', ''), '\D', '', 'g'), '0'), '');
    select b.id into pid from aplikace.platba b
     where b.firma_id = f and b.zdroj = 'vypis' and b.par_id is null and b.castka = c and b.vs is not distinct from v and abs(b.datum - d) <= 1
     order by abs(b.datum - d), b.id limit 1;
    if pid is not null then update aplikace.platba set par_id = zid where id = pid; dup := dup + 1; continue; end if;
    hid := null;
    select h.id into hid from analytika.holic h where h.vs = v and h.firma_id = f;
    insert into aplikace.platba (holic_id, datum, castka, vs, zprava, protiucet, zdroj, zdroj_id, kdo, firma_id)
      values (hid, d, c, v, left(r->>'zprava', 200), left(r->>'protiucet', 60), 'banka', zid, 'banka (oznámení)', f);
    nov := nov + 1; if hid is not null then spar := spar + 1; end if;
  end loop;
  update aplikace.banka_prijem set posledni_beh = now(),
    posledni_platba = case when jsonb_array_length(p_platby) > 0 then now() else posledni_platba end,
    neprectenych = greatest(coalesce(p_neprectenych, 0), 0),
    posledni_chyba = case when coalesce(p_neprectenych, 0) > 0 then now() else posledni_chyba end
  where firma_id = f;
  return jsonb_build_object('novych', nov, 'sparovanych', spar, 'duplicit', dup, 'preskoceno', presk);
end $function$;

create or replace function public.app_predpisy(p_mesic date) returns jsonb
language plpgsql stable security definer set search_path to '' as $function$
declare m date := date_trunc('month', p_mesic)::date; vyst boolean; f int := aplikace.firma_ted();
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  vyst := exists (select 1 from aplikace.predpis q where q.mesic = m and aplikace.vidim_holice(q.holic_id));
  return jsonb_build_object('mesic', m, 'vystaveno', vyst, 'udaje', aplikace.udaje_json(),
    'splatnost', m + coalesce((select splat_den from aplikace.platebni_udaje where firma_id = f), 15) - 1,
    'radky', (select coalesce(jsonb_agg(jsonb_build_object('holic_id', h.id, 'jmeno', h.zobrazene, 'vs', h.vs,
                'najem', x.najem, 'hodin_navic', x.hodin_navic, 'navic', x.navic, 'hodin_prevzatych', x.hodin_prevzatych, 'sleva', x.sleva, 'celkem', x.celkem,
                'vystaveno', x.vystaveno,
                'predepsano', (select coalesce(sum(q.celkem), 0) from aplikace.predpis q where q.holic_id = h.id),
                'zaplaceno', (select coalesce(sum(b.castka), 0) from aplikace.platba b where b.holic_id = h.id)) order by h.zobrazene), '[]')
       from (select q.holic_id, q.najem, q.hodin_navic, q.navic, q.hodin_prevzatych, q.sleva, q.celkem, q.vystaveno from aplikace.predpis q where q.mesic = m
             union all
             select v.holic_id, v.najem, v.hodin_navic, v.navic, v.hodin_prevzatych, v.sleva, v.celkem, null::timestamptz from aplikace.predpis_vypocet(m) v where not vyst) x
       join analytika.holic h on h.id = x.holic_id and aplikace.vidim_holice(h.id)),
    'platby', (select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'datum', b.datum, 'castka', b.castka, 'vs', b.vs, 'zprava', b.zprava, 'zdroj', b.zdroj,
                 'holic_id', b.holic_id, 'jmeno', h.zobrazene) order by b.datum desc, b.id desc), '[]')
       from aplikace.platba b left join analytika.holic h on h.id = b.holic_id
      where (b.holic_id is null and b.firma_id = f) or (aplikace.vidim_holice(b.holic_id) and b.datum >= m - interval '1 month' and b.datum < m + interval '2 months')),
    'holici', (select jsonb_agg(jsonb_build_object('id', h.id, 'jmeno', h.zobrazene) order by h.zobrazene) from analytika.holic h where h.aktivni and aplikace.vidim_holice(h.id)));
end $function$;

-- dřív šla přiřadit jakákoli platba podle čísla, i cizí firmy
create or replace function public.app_prirad_platbu(p_id bigint, p_holic_id integer) returns void
language plpgsql security definer set search_path to '' as $function$
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  if p_holic_id is not null and not exists (select 1 from analytika.holic where id = p_holic_id and aplikace.vidim_holice(id)) then raise exception 'Holič nenalezen.'; end if;
  update aplikace.platba b set holic_id = p_holic_id, firma_id = coalesce((select h.firma_id from analytika.holic h where h.id = p_holic_id), b.firma_id)
   where b.id = p_id and ((b.holic_id is null and b.firma_id = aplikace.firma_ted()) or aplikace.vidim_holice(b.holic_id));
  if not found then raise exception 'Platba nenalezena.'; end if;
end $function$;

create or replace function public.app_smaz_platbu(p_id bigint) returns void
language plpgsql security definer set search_path to '' as $function$
declare pred jsonb;
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  select to_jsonb(b) into pred from aplikace.platba b where b.id = p_id and ((b.holic_id is null and b.firma_id = aplikace.firma_ted()) or aplikace.vidim_holice(b.holic_id));
  if pred is null then raise exception 'Platba nenalezena.'; end if;
  delete from aplikace.platba where id = p_id;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'platba', p_id::text, pred, null);
end $function$;

create or replace function public.app_uloz_platbu(p_holic_id integer, p_datum date, p_castka numeric, p_zprava text default null::text) returns bigint
language plpgsql security definer set search_path to '' as $function$
declare nid bigint;
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  if not exists (select 1 from analytika.holic where id = p_holic_id and aplikace.vidim_holice(id)) then raise exception 'Holič nenalezen.'; end if;
  if p_datum is null or p_castka is null or p_castka = 0 then raise exception 'Chybí datum nebo částka.'; end if;
  insert into aplikace.platba (holic_id, datum, castka, vs, zprava, firma_id)
    select h.id, p_datum, p_castka, h.vs, left(p_zprava, 200), h.firma_id from analytika.holic h where h.id = p_holic_id returning id into nid;
  return nid;
end $function$;

-- předpisy se splatností vlastní firmy; bez účtu pro platby se nevystaví (holič by neměl kam platit)
create or replace function public.app_vystav_predpisy(p_mesic date) returns integer
language plpgsql security definer set search_path to '' as $function$
declare m date := date_trunc('month', p_mesic)::date; n int; spl date; pred jsonb; f int := aplikace.firma_ted();
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  if not exists (select 1 from aplikace.platebni_udaje where firma_id = f and nullif(btrim(iban), '') is not null) then
    raise exception 'Nejdřív vyplň účet pro platby. Bez něj by holiči neměli kam platit.';
  end if;
  select m + splat_den - 1 into spl from aplikace.platebni_udaje where firma_id = f;
  select jsonb_agg(to_jsonb(q)) into pred from aplikace.predpis q where q.mesic = m and aplikace.vidim_holice(q.holic_id);
  delete from aplikace.predpis q where q.mesic = m and aplikace.vidim_holice(q.holic_id);
  insert into aplikace.predpis (holic_id, mesic, najem, hodin_navic, navic, hodin_prevzatych, sleva, celkem, vs, splatnost)
    select v.holic_id, m, v.najem, v.hodin_navic, v.navic, v.hodin_prevzatych, v.sleva, v.celkem, h.vs, spl
      from aplikace.predpis_vypocet(m) v join analytika.holic h on h.id = v.holic_id and aplikace.vidim_holice(h.id) where v.celkem > 0;
  get diagnostics n = row_count;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'predpis', m::text, pred, to_jsonb(n));
  return n;
end $function$;

-- drobné úpravy hotových funkcí: výpočet předpisů bere zkušební holiče ve zkušebních firmách, příprava na spuštění čte účet Kabinetu,
-- generátor zkušebních dat po sobě maže i předpisy a platby
do $do$
declare d text; i int; fce text; r text[];
  vypocet text[] := array[['h.aktivni and not h.zkusebni', 'h.aktivni and (not h.zkusebni or exists (select 1 from analytika.firma fz where fz.id = h.firma_id and fz.zkusebni))']];
  spust text[] := array[['from aplikace.platebni_udaje p where nullif', 'from aplikace.platebni_udaje p where p.firma_id = 1 and nullif']];
  smaz text[] := array[['delete from aplikace.prijem where holic_id = any(h);', E'delete from aplikace.prijem where holic_id = any(h);\n  delete from aplikace.predpis where holic_id = any(h);\n  delete from aplikace.platba where firma_id = f;']];
begin
  foreach fce in array array['predpis_vypocet', 'spusteni_spocti', 'zk_smaz'] loop
    select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'aplikace' and p.proname = fce;
    r := case fce when 'predpis_vypocet' then vypocet when 'spusteni_spocti' then spust else smaz end;
    for i in 1..array_length(r, 1) loop
      if position(r[i][1] in d) = 0 then raise exception '%: nenalezeno místo %', fce, i; end if;
      d := replace(d, r[i][1], r[i][2]);
    end loop;
    execute d;
  end loop;
end $do$;
