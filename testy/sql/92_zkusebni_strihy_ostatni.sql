-- Zkušební rezervace střihu a zkušební zákazníci pro ostatní aktivní holiče (Keksa 8. 12. 2026: „I dalším holičům“).
-- Střihy leží jen v rezervovaných křeslech holiče ve zveřejněných týdnech, ode dneška dál, bez hodin, které holič uvolnil;
-- zaplní se asi dvě třetiny hodin, vždy celá hodina od celé hodiny, vymyšlená křestní jména, všechno zkusebni = true.
-- Každý holič dostane jednoho zkušebního zákazníka „Keksa“ s e-mailem převzatým od zkušebního zákazníka Testovacího holiče
-- (adresa se sem nepíše) – naváže se na poslední střih každého dne. Spouští se ručně, nic nemaže; opakované spuštění
-- jen doplní, co chybí (obsazené hodiny přeskočí).

insert into aplikace.rezervace_strihu (holic_id, zacatek, konec, zakaznik, sluzba, zkusebni)
select s.holic_id, (s.tyden_od + s.den) + make_interval(hours => h), (s.tyden_od + s.den) + make_interval(hours => h + 1),
       (array['Petr','Tomáš','Jakub','Martin','Lukáš','Ondřej','David','Filip','Adam','Vojtěch','Matěj','Daniel','Michal','Marek','Jiří','Pavel','Roman','Radek','Štěpán','Dominik','Patrik','Karel','Aleš','Viktor'])[1 + (abs(hashtext(s.id::text || h::text)) % 24)],
       (array['Střih','Střih a vousy','Vousy'])[1 + abs(hashtext(s.id::text || h::text || 's')) % 3], true
  from aplikace.smena s
  join aplikace.tyden t on t.od = s.tyden_od and t.stav = 'zverejneno'
  join analytika.holic q on q.id = s.holic_id and q.aktivni and q.id <> 47
  cross join lateral generate_series(s.hod_od, s.hod_do - 1) h
 where (s.tyden_od + s.den) > (now() at time zone 'Europe/Prague')::date
   and abs(hashtext(s.id::text || h::text || 'x')) % 3 <> 0
   and not exists (select 1 from aplikace.uvolneni u where u.smena_id = s.id and h >= u.hod_od and h < u.hod_do)
on conflict do nothing;

insert into aplikace.zakaznik (holic_id, jmeno, email, zkusebni)
select q.id, 'Keksa', (select z.email from aplikace.zakaznik z where z.holic_id = 47 and z.zkusebni and z.email is not null order by z.id limit 1), true
  from analytika.holic q
 where q.aktivni and q.id <> 47 and exists (select 1 from aplikace.rezervace_strihu r where r.holic_id = q.id and r.zkusebni)
   and not exists (select 1 from aplikace.zakaznik z where z.holic_id = q.id and z.zkusebni);

update aplikace.rezervace_strihu r set zakaznik_id = z.id, zakaznik = z.jmeno
  from aplikace.zakaznik z
 where z.holic_id = r.holic_id and z.zkusebni and r.zkusebni and r.holic_id <> 47 and r.zruseno is null
   and r.zacatek = (select max(x.zacatek) from aplikace.rezervace_strihu x where x.holic_id = r.holic_id and x.zkusebni and x.zruseno is null and x.zacatek::date = r.zacatek::date);
