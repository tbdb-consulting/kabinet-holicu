-- Příjmení zákazníka (Keksa 10. 12. 2026: příjmení se převádí z Reservanta a nově se chce i u nových objednávek).
-- aplikace.zakaznik.prijmeni; public.strih_objednej dostává p_prijmeni (2–60 znaků). Stránka ho vyžaduje; funkce zatím pustí i volání bez p_prijmeni (starší verze stránky) – po nasazení webu zpřísnit.
-- V rezervaci (rezervace_strihu.zakaznik) a v kalendáři holiče zůstává jen křestní jméno.
-- Funkce se upravuje úpravou stávající definice, aby se tu neopisovalo celé tělo (poslední plné znění: 20261210120000).

alter table aplikace.zakaznik add column if not exists prijmeni text;

do $do$
declare d text; stara regprocedure := 'public.strih_objednej(integer, timestamp without time zone, text, text, text, boolean, integer, text, text, text, text, boolean)'::regprocedure;
  a1 text := 'p_souhlas boolean DEFAULT NULL::boolean)';
  a2 text := 'pozn text := nullif(btrim(coalesce(p_poznamka, '''')), '''');';
  a3 text := 'if p_souhlas is not true then return jsonb_build_object(''ok'', false, ''duvod'', ''souhlas''); end if;';
  a4 text := 'insert into aplikace.zakaznik (holic_id, jmeno, email, zkusebni, telefon, souhlas_kdy) values (hid, j, e, zk, tel, now())';
  a5 text := 'update aplikace.zakaznik set telefon = tel, souhlas_kdy = now() where id = z.id;';
begin
  select pg_get_functiondef(stara) into d;
  if position(a1 in d) = 0 or position(a2 in d) = 0 or position(a3 in d) = 0 or position(a4 in d) = 0 or position(a5 in d) = 0 then raise exception 'strih_objednej má jiné znění, než migrace čeká'; end if;
  d := replace(d, a1, 'p_souhlas boolean DEFAULT NULL::boolean, p_prijmeni text DEFAULT NULL::text)');
  d := replace(d, a2, a2 || ' pj text := btrim(coalesce(p_prijmeni, ''''));');
  d := replace(d, a3, a3 || E'\n  if p_prijmeni is not null and (length(pj) < 2 or length(pj) > 60) then return jsonb_build_object(''ok'', false, ''duvod'', ''prijmeni''); end if;');
  d := replace(d, a4, 'insert into aplikace.zakaznik (holic_id, jmeno, prijmeni, email, zkusebni, telefon, souhlas_kdy) values (hid, j, nullif(pj, ''''), e, zk, tel, now())');
  d := replace(d, a5, 'update aplikace.zakaznik set telefon = tel, souhlas_kdy = now(), prijmeni = coalesce(nullif(pj, ''''), prijmeni) where id = z.id;');
  execute 'drop function ' || stara::text;
  execute d;
end $do$;

revoke all on function public.strih_objednej(integer, timestamp without time zone, text, text, text, boolean, integer, text, text, text, text, boolean, text) from public;
grant execute on function public.strih_objednej(integer, timestamp without time zone, text, text, text, boolean, integer, text, text, text, text, boolean, text) to anon, authenticated;

-- 11. 12. 2026 po nasazení webu 20261211a: příjmení je povinné (stránka termin/ ho posílá vždy).
do $do$ declare d text; a text := 'if p_prijmeni is not null and (length(pj) < 2'; begin
  select pg_get_functiondef(oid) into d from pg_proc where proname = 'strih_objednej' and pronamespace = 'public'::regnamespace;
  if position(a in d) > 0 then execute replace(d, a, 'if (length(pj) < 2'); end if;
end $do$;
