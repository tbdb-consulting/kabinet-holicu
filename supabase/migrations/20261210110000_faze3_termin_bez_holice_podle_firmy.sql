-- Termín bez výběru holiče (Keksa 10. 12. 2026): zákazník nevybírá provozovnu, ale firmu. Provozovny Kabinetu holičů jsou vedle sebe,
-- zákazník se dozví provozovnu až s přiděleným holičem. strih_objednani vrací seznam firem, strih_objednej bere p_firma.
do $$ declare d text := pg_get_functiondef('public.strih_objednani(boolean,text)'::regprocedure); a text := $a$'sluzby', jsonb_build_array('Střih', 'Střih a vousy', 'Vousy'),$a$;
begin
  if position(a in d) = 0 then raise exception 'strih_objednani: hledaný text chybí'; end if;
  execute replace(d, a, a || $b$ 'odkaz', (select coalesce(f.odkaz, f.id::text) from analytika.firma f where f.id = fid),
    'firmy', (select jsonb_agg(jsonb_build_object('odkaz', coalesce(f.odkaz, f.id::text), 'nazev', f.nazev,
        'adresa', (select string_agg(distinct p.adresa, ' · ') from analytika.provozovna p where p.firma_id = f.id and p.adresa is not null)) order by f.id) from analytika.firma f),$b$);
end $$;

do $$ declare d text := pg_get_functiondef('public.strih_objednej(integer,timestamp without time zone,text,text,text,boolean,integer)'::regprocedure);
  a1 text := 'p_prov integer DEFAULT NULL::integer'; a2 text := 'if p_prov is null or p_z is null then'; a3 text := 'and aplikace.strih_kde(h.id, p_z) = p_prov and';
begin
  if position(a1 in d) = 0 or position(a2 in d) = 0 or position(a3 in d) = 0 then raise exception 'strih_objednej: hledaný text chybí'; end if;
  d := replace(d, a1, a1 || ', p_firma text DEFAULT NULL::text');
  d := replace(d, a2, 'if p_z is null then');
  d := replace(d, a3, $b$and exists (select 1 from analytika.provozovna pp where pp.id = aplikace.strih_kde(h.id, p_z) and (pp.id = p_prov or (p_prov is null and pp.firma_id =
           (select f.id from analytika.firma f where case when nullif(btrim(coalesce(p_firma, '')), '') is null then f.id = 1 else f.odkaz = lower(btrim(p_firma)) or f.id::text = btrim(p_firma) end order by f.id limit 1)))) and$b$);
  execute d;
end $$;
drop function public.strih_objednej(integer, timestamp, text, text, text, boolean, integer);
revoke all on function public.strih_objednej(integer, timestamp, text, text, text, boolean, integer, text) from public;
grant execute on function public.strih_objednej(integer, timestamp, text, text, text, boolean, integer, text) to anon, authenticated;
