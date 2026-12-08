-- Zkušební zákazníci pro simulaci fáze 3 (Keksa 9. 12. 2026): každý aktivní holič se zkušebními střihy má vedle zákazníka „Keksa“
-- (adresa Keksy) ještě čtyři vymyšlené. Jejich adresa je adresa Keksy s rozlišením za znakem plus (pošta tak skončí jen u Keksy);
-- adresa se sem nepíše, bere se od zkušebního zákazníka Testovacího holiče. Budoucí zkušební střihy bez zákazníka se mezi ně rozdělí.
-- Spouští se ručně, nic nemaže, opakovaně jen doplní, co chybí.
do $$ declare zaklad text;
begin
  select z.email into zaklad from aplikace.zakaznik z where z.holic_id = 47 and z.zkusebni and z.email is not null and position('+' in z.email) = 0 order by z.id limit 1;
  if zaklad is null then raise exception 'Chybí zkušební zákazník Testovacího holiče s e-mailem.'; end if;
  insert into aplikace.zakaznik (holic_id, jmeno, email, zkusebni)
  select q.id, j.jmeno, replace(zaklad, '@', '+' || j.tag || '@'), true
    from analytika.holic q cross join (values ('Petr', 'petr'), ('Tomáš', 'tomas'), ('Lukáš', 'lukas'), ('Martin', 'martin')) j(jmeno, tag)
   where q.aktivni and exists (select 1 from aplikace.rezervace_strihu r where r.holic_id = q.id and r.zkusebni)
     and not exists (select 1 from aplikace.zakaznik z where z.holic_id = q.id and z.zkusebni and z.jmeno = j.jmeno);
  update aplikace.rezervace_strihu r set zakaznik_id = c.id, zakaznik = c.jmeno
    from (select x.id, x.holic_id, row_number() over (partition by x.holic_id order by x.zacatek) rn from aplikace.rezervace_strihu x
           where x.zkusebni and x.zruseno is null and x.zakaznik_id is null and x.zacatek > (now() at time zone 'Europe/Prague')) s
    join lateral (select z.id, z.jmeno, row_number() over (order by z.id) k from aplikace.zakaznik z where z.holic_id = s.holic_id and z.zkusebni and position('+' in z.email) > 0) c on c.k = 1 + (s.rn % 4)
   where r.id = s.id;
end $$;

-- Testovací holič má navíc jednoho zkušebního zákazníka bez e-mailu (test X28 ověřuje hlášku „zákazník nemá e-mail“);
-- patří mu každý sedmý budoucí zkušební střih od pozítří.
with z as (insert into aplikace.zakaznik (holic_id, jmeno, email, zkusebni) select 47, 'Viktor', null, true where not exists (select 1 from aplikace.zakaznik where holic_id = 47 and zkusebni and email is null) returning id, jmeno),
c as (select id, jmeno from z union all select id, jmeno from aplikace.zakaznik where holic_id = 47 and zkusebni and email is null limit 1)
update aplikace.rezervace_strihu r set zakaznik_id = c.id, zakaznik = c.jmeno from c
 where r.id in (select x.id from (select id, row_number() over (order by zacatek) rn from aplikace.rezervace_strihu where holic_id = 47 and zkusebni and zruseno is null and zacatek > (now() at time zone 'Europe/Prague') + interval '1 day') x where x.rn % 7 = 3);
