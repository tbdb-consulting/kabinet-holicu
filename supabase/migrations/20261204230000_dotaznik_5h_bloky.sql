-- Keksa 4. 12. 2026: dotazník pro holiče nabízí i 5hodinové bloky (8–13, 10–15, 13–18, 15–20).
-- Kontrola v public.odeslat_dotaznik: pořadí smí obsahovat 5; počet směn a mřížka pro 5h jsou nepovinné
-- (starší otevřená stránka dotazníku je neposílá), ale když přijdou, kontrolují se stejně jako 3h a 4h.
-- Funkce je dlouhá, proto se upravuje jen dotčený text její platné definice; každá záměna se ověřuje.
do $mig$
declare
  f regprocedure := 'public.odeslat_dotaznik(text,text,integer,jsonb,text,jsonb,jsonb,integer,integer,integer,text,jsonb,jsonb,jsonb,integer,jsonb,integer,jsonb,jsonb,text,text,jsonb,text,jsonb)'::regprocedure;
  d text := pg_get_functiondef(f);
  z text[][] := array[
    ['length(p_bloky::text) > 3000', 'length(p_bloky::text) > 4500'],
    ['not between 1 and 4', 'not between 1 and 5'],
    ['not in (3, 4, 6, 12)', 'not in (3, 4, 5, 6, 12)'],
    ['foreach dl in array array[3, 4] loop',
     E'foreach dl in array array[3, 4, 5] loop\n      continue when dl = 5 and not (p_bloky -> ''smeny_tyden'' ? ''5'') and not (p_bloky -> ''prani'' ? ''5'');'],
    ['zac := case dl when 3 then array[8,11,14,17] else array[8,12,16] end;',
     'zac := case dl when 3 then array[8,11,14,17] when 5 then array[8,10,13,15] else array[8,12,16] end;']];
  i int;
begin
  for i in 1 .. array_length(z, 1) loop
    if (length(d) - length(replace(d, z[i][1], ''))) / length(z[i][1]) <> 1 then
      raise exception 'Text „%“ není v definici právě jednou.', z[i][1];
    end if;
    d := replace(d, z[i][1], z[i][2]);
  end loop;
  execute d;
end $mig$;

-- POZOR: tato změna byla týž den vrácena migrací 20261204231000_dotaznik_5h_bloky_zpet.sql (Keksa: původní dotazník se neupravuje).
