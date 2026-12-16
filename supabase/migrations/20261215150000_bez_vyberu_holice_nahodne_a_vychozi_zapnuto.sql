-- Schůzka s majitelem 15. 12. 2026 (pokyn Keksy 15. 12. 2026):
-- 1) termín bez výběru holiče se přiděluje NÁHODNĚ mezi holiči s volnou hodinou (dřív: nejméně takto přidělených v týdnu),
-- 2) příjem zákazníků bez výběru je u holiče ve výchozím stavu zapnutý.
-- Původní znění funkce a původní hodnoty jsou v aplikace.zmena (oblast bez_vyberu_nahodne).
do $$
declare
  f regprocedure := 'public.strih_objednej(integer,timestamp without time zone,text,text,text,boolean,integer,text,text,text,text,boolean,text)'::regprocedure;
  d text := pg_get_functiondef(f);
  n text;
begin
  n := regexp_replace(d, 'order by \(select count\(\*\) from aplikace\.rezervace_strihu r where r\.holic_id = h\.id and r\.bez_preference.*?h\.id\s+limit 1;', E'order by random()\n     limit 1;');
  n := replace(n, 'PRACOVNÍ pravidlo – holič s nejméně takto přidělenými zákazníky v týdnu, při shodě s nejméně objednávkami ten den.', 'náhodně mezi holiči s volnou hodinou (schůzka s majitelem 15. 12. 2026).');
  if n = d or position('order by random()' in n) = 0 then raise exception 'strih_objednej: řazení nenalezeno'; end if;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po)
  values ('migrace', 'bez_vyberu_nahodne', 'strih_objednej', to_jsonb(d), to_jsonb(n));
  execute n;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po)
  select 'migrace', 'bez_vyberu_nahodne', 'holic.bez_preference',
         jsonb_build_object('vypnuto_u', coalesce(jsonb_agg(h.id order by h.id), '[]'::jsonb)), jsonb_build_object('bez_preference', true)
    from analytika.holic h where not coalesce(h.zkusebni, false) and not h.bez_preference;
  update analytika.holic set bez_preference = true where not coalesce(zkusebni, false) and not bez_preference;
end $$;
alter table analytika.holic alter column bez_preference set default true;
