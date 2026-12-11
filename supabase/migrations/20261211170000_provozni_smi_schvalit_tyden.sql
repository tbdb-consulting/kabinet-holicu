-- Provozní smí schválit návrh týdne a schválený týden vrátit do úprav (Keksa 11. 12. 2026). Zveřejnit, uzavřít a znovu otevřít smí dál jen majitel a admin.
do $do$ declare d text; a text := $a$  perform analytika.over_pristup(array['admin', 'majitel']);
  if p_stav not in ('navrh', 'schvaleno', 'zverejneno', 'vyuctovano') then raise exception 'Neznámý stav.'; end if;
  select t.stav into stary from aplikace.tyden t where t.od = p_od and t.firma_id = f;
  if stary is null then raise exception 'Týden % v plánu není.', p_od; end if;$a$; begin
  select pg_get_functiondef('public.app_stav_tydne(date, text, jsonb)'::regprocedure) into d;
  if position('odpovedny' in d) > 0 then return; end if;
  if position(a in d) = 0 then raise exception 'app_stav_tydne: místo nenalezeno'; end if;
  execute replace(d, a, replace(a, $b$array['admin', 'majitel']$b$, $b$array['admin', 'majitel', 'odpovedny']$b$) || $c$
  if analytika.moje_role() = 'odpovedny' and (p_stav not in ('navrh', 'schvaleno') or stary not in ('navrh', 'schvaleno')) then
    raise exception 'Zveřejnit, uzavřít nebo vrátit zveřejněný týden smí jen majitel.' using errcode = '42501'; end if;$c$);
end $do$;
