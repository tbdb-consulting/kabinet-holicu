-- Volná křesla: u obsazených hodin ukázat jméno holiče (pokyn Keksy 8. 12. 2026).
-- Do výsledku app_volne_smeny přibude v každém týdnu pole "obsazene": rezervace křesel ostatních holičů
-- (křeslo, den, od–do, zobrazené jméno), jen ode dneška dál a jen na aktivních křeslech obou provozoven.
-- Funkce se upravuje vložením do stávajícího znění, zbytek zůstává beze změny.
do $mig$
declare d text; stare constant text := E'              where x.a < x.b)) order by t.od), ''[]'') into v';
  nove constant text := E'              where x.a < x.b),\n'
    || E'    ''obsazene'', (select coalesce(jsonb_agg(jsonb_build_object(''kreslo_id'', k.id, ''kod'', k.kod, ''prov'', case k.provozovna_id when 1 then ''OP'' else ''ZV'' end,\n'
    || E'                ''d'', s.den, ''a'', s.hod_od, ''b'', s.hod_do, ''jmeno'', h.zobrazene) order by s.den, s.hod_od, k.poradi), ''[]'')\n'
    || E'               from aplikace.smena s join analytika.kreslo k on k.id = s.kreslo_id and k.aktivni and k.provozovna_id in (1, 2)\n'
    || E'               join analytika.holic h on h.id = s.holic_id\n'
    || E'              where s.tyden_od = t.od and s.holic_id <> hid and (t.od + s.den) >= (ted at time zone ''Europe/Prague'')::date)) order by t.od), ''[]'') into v';
begin
  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'app_volne_smeny';
  if position('''obsazene''' in d) > 0 then return; end if;
  if position(stare in d) = 0 then raise exception 'app_volne_smeny: místo pro vložení nenalezeno'; end if;
  execute replace(d, stare, nove);
end $mig$;
