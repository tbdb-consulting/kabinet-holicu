-- Keksa 4. 12. 2026: původní dotazník se neupravuje, směny 3, 4 a 5 hodin se použijí jen při plánování.
-- Vrací kontrolu v public.odeslat_dotaznik do stavu před migrací 20261204230000_dotaznik_5h_bloky.sql.
do $mig$
declare
  f regprocedure := 'public.odeslat_dotaznik(text,text,integer,jsonb,text,jsonb,jsonb,integer,integer,integer,text,jsonb,jsonb,jsonb,integer,jsonb,integer,jsonb,jsonb,text,text,jsonb,text,jsonb)'::regprocedure;
  d text := pg_get_functiondef(f);
  z text[][] := array[
    ['length(p_bloky::text) > 4500', 'length(p_bloky::text) > 3000'],
    ['not between 1 and 5', 'not between 1 and 4'],
    ['not in (3, 4, 5, 6, 12)', 'not in (3, 4, 6, 12)'],
    [E'foreach dl in array array[3, 4, 5] loop\n      continue when dl = 5 and not (p_bloky -> ''smeny_tyden'' ? ''5'') and not (p_bloky -> ''prani'' ? ''5'');',
     'foreach dl in array array[3, 4] loop'],
    ['zac := case dl when 3 then array[8,11,14,17] when 5 then array[8,10,13,15] else array[8,12,16] end;',
     'zac := case dl when 3 then array[8,11,14,17] else array[8,12,16] end;']];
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
