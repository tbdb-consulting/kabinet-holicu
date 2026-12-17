-- Bod 33 (Keksa 16. 12. 2026): nabídka termínů e-mailem – když holič nemá volno v následujících 14 dnech, nabídnou se termíny u kolegů
-- (stejná firma, berou zákazníky bez výběru, stejný druh střihu a kategorie). Termín u kolegy nese jeho číslo v strih_nabidka.terminy_holic.
alter table aplikace.strih_nabidka add column if not exists terminy_holic integer[];

do $$
declare x record; d text; i int;
  zm text[][] := array[
   ['aplikace.nabidka_pozdeji_do_fronty', $a$n int := 0; adr text$a$, $a$n int := 0; kol int[]; adr text$a$],
   ['aplikace.nabidka_pozdeji_do_fronty', $a$    if ter is null then
      if t::date > x.poslat + 14 then$a$, $a$    kol := null;
    if ter is null then
      select array_agg(s.z order by s.z), array_agg(s.hid order by s.z) into ter, kol from (
        select k.z, k.hid from (select v as z, h.id as hid, row_number() over (partition by v::date, extract(hour from v) >= 12 order by v, random()) rn
                           from aplikace.rezervace_strihu r0
                           join analytika.holic h on h.id <> x.holic_id and h.aktivni and h.zkusebni = r0.zkusebni and h.bez_preference
                            and aplikace.firma_holice(h.id) = aplikace.firma_holice(x.holic_id)
                            and aplikace.faze3_stav(h.id) in ('ostre', case when r0.zkusebni then 'zkusebne' end)
                            and case when r0.druh = 'damsky' then h.strih_damsky else h.strih_pansky end and h.trainee = r0.trainee
                           cross join lateral aplikace.strih_volne(h.id, t::date + 1, 600, t) v
                          where r0.id = x.strih_id and v < t::date + 15) k
         where k.rn = 1 order by k.z limit 8) s;
    end if;
    if ter is null then
      if t::date > x.poslat + 14 then$a$],
   ['aplikace.nabidka_pozdeji_do_fronty', $a$insert into aplikace.strih_nabidka (strih_id, token, terminy, pozdeji_id) values (x.strih_id, tok, ter, x.id)$a$, $a$insert into aplikace.strih_nabidka (strih_id, token, terminy, pozdeji_id, terminy_holic) values (x.strih_id, tok, ter, x.id, kol)$a$],
   ['aplikace.nabidka_pozdeji_do_fronty', $a$|| E'\n\nVolné termíny:';$a$, $a$|| case when kol is null then E'\n\nVolné termíny:' else E'\n\nV nejbližších dvou týdnech u mě volno není. Volné termíny mají kolegové:' end;$a$],
   ['aplikace.nabidka_pozdeji_do_fronty', $a$telo := telo || E'\n- ' || aplikace.termin_text(q) || ': '$a$, $a$telo := telo || E'\n- ' || aplikace.termin_text(q) || coalesce(' – ' || (select coalesce(nullif(hh.zobrazene, ''), hh.jmeno) from analytika.holic hh where hh.id = kol[array_position(ter, q)]), '') || ': '$a$],
   ['public.strih_nabidka', $a$'volny', t > aplikace.ted(r.zkusebni) and not exists (select 1 from aplikace.rezervace_strihu x where x.holic_id = r.holic_id and$a$, $a$'holic', (select coalesce(nullif(hh.zobrazene, ''), hh.jmeno) from analytika.holic hh where hh.id = n.terminy_holic[array_position(n.terminy, t)]),
        'volny', t > aplikace.ted(r.zkusebni) and not exists (select 1 from aplikace.rezervace_strihu x where x.holic_id = coalesce(n.terminy_holic[array_position(n.terminy, t)], r.holic_id) and$a$],
   ['public.strih_nabidka_prijmi', $a$  select * into r from aplikace.rezervace_strihu where id = n.strih_id;
  if exists$a$, $a$  select * into r from aplikace.rezervace_strihu where id = n.strih_id;
  r.holic_id := coalesce(n.terminy_holic[array_position(n.terminy, p_z)], r.holic_id);   -- termín u kolegy
  if exists$a$],
   ['public.strih_nabidka_prijmi', $a$|| ' si z tvé nabídky potvrdil termín: ' ||$a$, $a$|| case when n.terminy_holic[array_position(n.terminy, p_z)] is not null then ' si potvrdil termín u tebe – kolega, ke kterému chodí, neměl volno: ' else ' si z tvé nabídky potvrdil termín: ' end ||$a$]];
begin
  for i in 1 .. array_length(zm, 1) loop
    select p.oid into x from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace where ns.nspname || '.' || p.proname = zm[i][1];
    if not found then raise exception 'chybí funkce %', zm[i][1]; end if;
    d := pg_get_functiondef(x.oid);
    if (length(d) - length(replace(d, zm[i][2], ''))) / length(zm[i][2]) <> 1 then raise exception 'krok %: text v % není právě jednou', i, zm[i][1]; end if;
    execute replace(d, zm[i][2], zm[i][3]);
  end loop;
end $$;
