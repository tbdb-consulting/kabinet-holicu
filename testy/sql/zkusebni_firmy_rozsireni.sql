-- Rozšíření zkušebního prostředí (13. 12. 2026): mateřská zkušební firma dostává druhou provozovnu, k ní dvě zkušební franšízy.
-- Stejná stavba jako Kabinet holičů: mateřská firma se dvěma provozovnami + dvě franšízy po jedné, celkem čtyři provozovny.
-- V ostré databázi už proběhlo; skript je záznam postupu a znovu se nespustí (kontrola na začátku). E-maily účtů se berou z účtu
-- zkušebního majitele (plusové adresy), v souboru žádná adresa není.
do $$
declare m int; p2 int; fid int; pid int; ids int[]; vse int[] := '{}'; zaklad text; x record;
begin
  select id into m from analytika.firma where zkusebni order by id limit 1;
  if m is null then raise exception 'Chybí mateřská zkušební firma.'; end if;
  if exists (select 1 from analytika.provozovna where zkratka in ('ZL', 'ZA', 'ZB')) then raise exception 'Rozšíření už proběhlo.'; end if;
  select email into zaklad from analytika.opravneni where firma_id = m and role = 'majitel' and email like '%+zkmajitel@%';
  if zaklad is null then raise exception 'Chybí účet zkušebního majitele.'; end if;

  -- jméno holiče = zobrazené jméno bez diakritiky velkými písmeny (stejně jako v Kabinetu) – podle něj se páruje dotazník, rozhodnutí o nájmu a rozpis
  update analytika.holic set jmeno = 'ZKUSEBNI ' || substring(zobrazene from '[0-9]+$') where firma_id = m and zkusebni and jmeno like 'ZKUSEBNI HOLIC %';
  update analytika.kreslo k set nazev = null from analytika.provozovna p where p.id = k.provozovna_id and p.firma_id = m and k.nazev = '(zkouška)';

  insert into analytika.provozovna (firma_id, nazev, adresa, zkratka, otevreno_od, otevreno_do, poznamka)
    values (m, 'Zkušebna 2', null, 'ZL', 8, 19, 'ZKUŠEBNÍ – druhá provozovna mateřské zkušební firmy (13. 12. 2026)') returning id into p2;
  insert into analytika.kreslo (provozovna_id, kod, poradi, poznamka) select p2, 'ZL' || n, n, 'zkušební' from generate_series(1, 2) n;
  update analytika.holic set provozovna_id = p2 where firma_id = m and jmeno = 'ZKUSEBNI 4';
  -- majitel mateřské firmy zároveň stříhá (v Kabinetu taky) – má přepínač Holič / Správa
  update analytika.opravneni set holic_id = (select id from analytika.holic where firma_id = m and jmeno = 'ZKUSEBNI 2') where email = zaklad;

  for x in select * from (values ('A', 'Zkušební franšíza A', 'Zkušebna A', 8, 20, 2, array['#2a9d8f', '#e76f51', '#457b9d']),
                                 ('B', 'Zkušební franšíza B', 'Zkušebna B', 9, 19, 3, array['#e9c46a', '#8e6bbf', '#6a994e'])) v(pis, firma, prov, od, doo, kresel, barvy) loop
    insert into analytika.firma (nazev, zkusebni) values (x.firma, true) returning id into fid;
    insert into analytika.provozovna (firma_id, nazev, adresa, zkratka, otevreno_od, otevreno_do, poznamka)
      values (fid, x.prov, null, 'Z' || x.pis, x.od, x.doo, 'ZKUŠEBNÍ – franšíza pro testy aplikace (13. 12. 2026)') returning id into pid;
    insert into analytika.kreslo (provozovna_id, kod, poradi, poznamka) select pid, 'Z' || x.pis || n, n, 'zkušební' from generate_series(1, x.kresel) n;
    insert into aplikace.nastaveni (firma_id, plati_od, data, kdo) select fid, n.plati_od, n.data, 'kopie Kabinetu holičů' from aplikace.nastaveni n where n.firma_id = 1;
    insert into aplikace.faze3_firma (firma_id, stav, kdo) values (fid, 'zkusebne', 'Claude – zkušební franšíza') on conflict (firma_id) do nothing;
    with n as (insert into analytika.holic (firma_id, jmeno, zobrazene, cele_jmeno, aktivni, zkusebni, jazyk, provozovna_id, prednost, bez_preference, strih_pansky, strih_damsky, barva, poznamka)
      select fid, 'ZKUSEBNI ' || x.pis || g, 'Zkušební ' || x.pis || g, 'Zkušební holič ' || x.pis || g, true, true, 'cs', pid, 0, true, true, g = 1, x.barvy[g], 'ZKUŠEBNÍ franšíza ' || x.pis
        from generate_series(1, 3) g returning id)
    select array_agg(id order by id) into ids from n;
    update analytika.holic set vs = '27' || lpad(id::text, 3, '0') where id = any(ids) and vs is null;
    insert into analytika.opravneni (email, role, firma_id, poznamka) values (replace(zaklad, '+zkmajitel@', '+zkfr' || lower(x.pis) || 'majitel@'), 'majitel', fid, 'ZKUŠEBNÍ franšíza ' || x.pis || ' – majitel');
    insert into aplikace.zmena (kdo, oblast, klic, pred, po, firma_id) values ('Claude – založení zkušební franšízy', 'firmy', 'zalozeni ' || fid, null,
      jsonb_build_object('firma', x.firma, 'provozovna', x.prov, 'zkratka', 'Z' || x.pis, 'kresel', x.kresel, 'holici', ids), fid);
    vse := vse || ids;
  end loop;

  -- části aplikace Příjmy a Zákazníci (aplikace.vzhled_volby) i pro holiče franšíz
  insert into aplikace.zmena (kdo, oblast, klic, pred, po, firma_id) select 'Claude – zkušební franšízy', 'vzhled', 'casti: pridani holicu franšíz', v.data, to_jsonb(vse), m from aplikace.vzhled_volby v;
  update aplikace.vzhled_volby v set data = jsonb_set(jsonb_set(v.data,
    '{prijmy,holici}', (select jsonb_agg(distinct q order by q) from (select jsonb_array_elements(v.data->'prijmy'->'holici') q union select to_jsonb(g) from unnest(vse) g) s)),
    '{zakaznici,holici}', (select jsonb_agg(distinct q order by q) from (select jsonb_array_elements(v.data->'zakaznici'->'holici') q union select to_jsonb(g) from unnest(vse) g) s));
  perform aplikace.spusteni_prepocet();
end $$;

-- Provozní i ve franšízách (Keksa 13. 12. 2026: franšízy mají role Majitel a Provozní se stejnými právy). Už proběhlo.
insert into analytika.opravneni (email, role, firma_id, poznamka)
select replace(z.email, '+zkmajitel@', '+zkfr' || x.pis || 'provozni@'), 'odpovedny', f.id, 'ZKUŠEBNÍ franšíza ' || upper(x.pis) || ' – provozní'
from (select email from analytika.opravneni where firma_id = (select id from analytika.firma where zkusebni order by id limit 1) and role = 'majitel') z,
     (values ('a', 'Zkušební franšíza A'), ('b', 'Zkušební franšíza B')) x(pis, nazev) join analytika.firma f on f.nazev = x.nazev and f.zkusebni
where not exists (select 1 from analytika.opravneni o where o.firma_id = f.id and o.role = 'odpovedny');
select aplikace.spusteni_prepocet();
