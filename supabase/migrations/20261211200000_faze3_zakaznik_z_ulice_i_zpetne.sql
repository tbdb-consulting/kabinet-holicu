-- Zákazník z ulice: jde zapsat kterákoli dnešní hodina (i už uplynulá), výchozí je právě běžící (Keksa 11. 12. 2026).
-- app_kdo_je_volny: "moje_hodiny" = dnešní hodiny 7–21, kdy holič nemá zákazníka.
do $do$ declare d text; a text; begin
  select pg_get_functiondef('public.app_strih_z_ulice(timestamp without time zone,text,text,text,text,text,text)'::regprocedure) into d;
  a := $a$ or p_z::date <> t::date or p_z < date_trunc('hour', t) then raise exception 'Zapsat jde jen dnešní hodinu, která ještě neskončila.'; end if;$a$;
  if position(a in d) > 0 then execute replace(d, a, $b$ or p_z::date <> t::date or extract(hour from p_z) not between 7 and 21 then raise exception 'Zapsat jde jen dnešní hodinu mezi 7:00 a 22:00.'; end if;$b$);
  elsif position('která ještě neskončila' in d) > 0 then raise exception 'app_strih_z_ulice: místo nenalezeno'; end if;
  select pg_get_functiondef('public.app_kdo_je_volny()'::regprocedure) into d;
  a := $a$'[]'::jsonb) from generate_series(h0, 21) g
        where not exists (select 1 from aplikace.rezervace_strihu r where r.holic_id = hid$a$;
  if position(a in d) > 0 then execute replace(d, a, replace(a, 'generate_series(h0, 21)', 'generate_series(7, 21)'));
  elsif position('generate_series(7, 21)' in d) = 0 then raise exception 'app_kdo_je_volny: místo nenalezeno'; end if;
end $do$;
