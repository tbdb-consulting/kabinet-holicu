-- Zkušební rezervace střihu pro Testovacího holiče (id 47): vymyšlená křestní jména, pracovní dny na 6 týdnů dopředu.
-- Spouští se ručně; před novým naplněním smaže jen dřívější zkušební řádky téhož holiče (zkusebni = true).
delete from aplikace.rezervace_strihu where holic_id = 47 and zkusebni;
insert into aplikace.rezervace_strihu (holic_id, zacatek, konec, zakaznik, sluzba, zkusebni)
select 47, d + make_interval(mins => m), d + make_interval(mins => m + case s when 0 then 30 when 1 then 45 else 60 end),
       (array['Petr','Tomáš','Jakub','Martin','Lukáš','Ondřej','David','Filip','Adam','Vojtěch','Matěj','Daniel','Michal','Marek','Jiří','Pavel','Roman','Radek','Štěpán','Dominik','Patrik','Karel','Aleš','Viktor'])[1 + (abs(hashtext(d::text || m::text)) % 24)],
       (array['Střih','Střih a vousy','Vousy'])[1 + s], true
  from (select g::date as d from generate_series(current_date, current_date + 41, interval '1 day') g where extract(isodow from g) <= 5) dny
  cross join lateral (select 540 + i * 75 as m, abs(hashtext(dny.d::text || i::text || 's')) % 3 as s
                        from generate_series(0, 6) i where abs(hashtext(dny.d::text || i::text)) % 4 <> 0) casy;
