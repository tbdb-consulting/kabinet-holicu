-- Práva provozního rozšířena (Keksa 12. 12. 2026): provozní smí stejně jako majitel
--   ROZ10 zveřejnit týden, ROZ11 uzavřít týden a vrátit zveřejněný (i znovu otevřít), ROZ12 ručně upravit návrh,
--   PRI6 Pohled holiče (jen Moje týdny a Volná křesla – bez nájmu, příjmů a zákazníků),
--   ROZ13–ROZ15 Simulace, Zájem o křeslo, karty holičů a křesel (k tomu hodiny z Reservanta po dnech; částky a přednost web provoznímu dál neukazuje).
-- Mění migraci 20261211170000 (provozní směl jen schválit návrh a schválený vrátit).
-- Funkce se upravují nahrazením jedné pasáže v platném znění; když pasáž nesedí, migrace skončí chybou a nic nezmění.
do $$
declare z record; d text; n text;
begin
  for z in select * from (values
    ('public.app_stav_tydne(date,text,jsonb)',
     E'  if analytika.moje_role() = ''odpovedny'' and (p_stav not in (''navrh'', ''schvaleno'') or stary not in (''navrh'', ''schvaleno'')) then\n    raise exception ''Zveřejnit, uzavřít nebo vrátit zveřejněný týden smí jen majitel.'' using errcode = ''42501''; end if;\n',
     ''),
    ('public.app_uloz_upravy_tydne(date,jsonb)',
     'perform analytika.over_pristup(array[''admin'', ''majitel'']);',
     'perform analytika.over_pristup(array[''admin'', ''majitel'', ''odpovedny'']);'),
    ('public.app_uloz_upravy(date,jsonb)',
     'perform analytika.over_pristup(array[''admin'', ''majitel'']);',
     'perform analytika.over_pristup(array[''admin'', ''majitel'', ''odpovedny'']);'),
    ('public.app_volne_smeny(integer)',
     'vse := coalesce(analytika.moje_role(), '''') in (''admin'', ''majitel'');',
     'vse := coalesce(analytika.moje_role(), '''') in (''admin'', ''majitel'', ''odpovedny'');'),
    ('public.app_moje_tydny(integer)',
     E'vse := coalesce(analytika.moje_role(), '''') in (''admin'', ''majitel'');\n  hid := case when vse then p_holic_id else analytika.muj_holic() end;',
     E'vse := coalesce(analytika.moje_role(), '''') in (''admin'', ''majitel'', ''odpovedny'');\n  hid := case when vse then coalesce(p_holic_id, case when analytika.moje_role() = ''odpovedny'' then analytika.muj_holic() end) else analytika.muj_holic() end;'),
    ('public.prehled_holic_hodiny(date,date)',
     'perform analytika.over_pristup();',
     'perform analytika.over_pristup(array[''admin'', ''majitel'', ''odpovedny'']); perform aplikace.jen_kabinet();')
  ) as t(f, stare, nove) loop
    d := pg_get_functiondef(z.f::regprocedure);
    n := replace(d, z.stare, z.nove);
    if n = d then raise exception 'Pasáž ve funkci % nenalezena – migrace nic nezměnila.', z.f; end if;
    execute n;
  end loop;
end $$;
