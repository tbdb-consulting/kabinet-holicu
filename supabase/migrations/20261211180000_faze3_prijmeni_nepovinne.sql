-- Příjmení zákazníka je všude nepovinné (Keksa 11. 12. 2026). Objednání odmítne jen příjmení delší než 60 znaků.
do $do$ declare d text; a text := $a$  if (length(pj) < 2 or length(pj) > 60) then return jsonb_build_object('ok', false, 'duvod', 'prijmeni'); end if;$a$; begin
  select pg_get_functiondef('public.strih_objednej(integer,timestamp without time zone,text,text,text,boolean,integer,text,text,text,text,boolean,text)'::regprocedure) into d;
  if position(a in d) = 0 then
    if position('length(pj) > 60 then' in d) > 0 then return; end if;
    raise exception 'strih_objednej: místo nenalezeno'; end if;
  execute replace(d, a, $b$  if length(pj) > 60 then return jsonb_build_object('ok', false, 'duvod', 'prijmeni'); end if;$b$);
end $do$;
