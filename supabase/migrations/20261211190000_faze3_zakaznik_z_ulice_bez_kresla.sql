-- Zákazník z ulice jde zapsat i mimo rezervované křeslo (Keksa 11. 12. 2026). Zůstává: jen dnešní hodina, která neskončila, a holič v ní nemá jiného zákazníka.
-- app_kdo_je_volny vrací navíc "moje_hodiny" = dnešní hodiny od právě běžící do 21, kdy holič nemá zákazníka (bez ohledu na křeslo).
do $do$ declare d text; a text; b text; begin
  select pg_get_functiondef('public.app_strih_z_ulice(timestamp without time zone,text,text,text,text,text,text)'::regprocedure) into d;
  a := $a$  if aplikace.strih_kde(hid, p_z) is null then raise exception 'V tuhle hodinu nemáš rezervované křeslo.'; end if;
$a$;
  if position(a in d) > 0 then execute replace(d, a, '');
  elsif position('nemáš rezervované křeslo' in d) > 0 then raise exception 'app_strih_z_ulice: místo nenalezeno'; end if;

  select pg_get_functiondef('public.app_kdo_je_volny()'::regprocedure) into d;
  if position('moje_hodiny' in d) = 0 then
    a := $a$'ja', hid, 'zkusebni', zk,$a$;
    b := $b$'ja', hid, 'zkusebni', zk,
    'moje_hodiny', case when hid is not null and aplikace.faze3_stav(hid) in ('ostre', case when zk then 'zkusebne' end) then
      (select coalesce(jsonb_agg(g order by g), '[]'::jsonb) from generate_series(h0, 21) g
        where not exists (select 1 from aplikace.rezervace_strihu r where r.holic_id = hid and r.zruseno is null
              and r.zacatek < t::date + make_interval(hours => g + 1) and r.konec > t::date + make_interval(hours => g))) else '[]'::jsonb end,$b$;
    if position(a in d) = 0 then raise exception 'app_kdo_je_volny: místo nenalezeno'; end if;
    execute replace(d, a, b);
  end if;
end $do$;
