-- Zkušební franšízy dostávají rozhodnutí o nájmu (3 holiči), aby se v nich daly zkoušet předpisy a platby (13. 12. 2026).
do $do$
declare d text; a text := '  insert into aplikace.zakaznik (holic_id, jmeno, prijmeni, email, telefon, zkusebni, pripominat, souhlas_kdy)';
begin
  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'aplikace' and p.proname = 'zk_napln_mala';
  if position(a in d) = 0 then raise exception 'zk_napln_mala: nenalezeno místo'; end if;
  d := replace(d, a, $t$  insert into analytika.najem_rozhodnuti (holic_id, rozhodnuto, plati_od, smeny, castka_mesic, dnes_mesic, prani_hodin_tyden, prani_vyjit, stav, zdroj, hodin_smen_tyden)
  select h[x.ho], dnes - 14, date_trunc('month', dnes)::date, x.sm, x.hs * 260, x.hs * 220, x.hs, 'ano', 'ano', 'zkušební data', x.hs
    from (values (1, '{"4": 5}'::jsonb, 20), (2, '{"3": 1, "4": 5}', 23), (3, '{"4": 3}', 12)) x(ho, sm, hs);

$t$ || a);
  execute d;
end $do$;
