-- Zobrazovaná jména zkušebních uživatelů podle role (Keksa 18. 12. 2026).
-- Pustit po zkusebni_firma.sql a zkusebni_firmy_rozsireni.sql. Klíč analytika.holic.jmeno (ZKUSEBNI n) se nemění –
-- vážou se na něj dotazníky Kdy chci stříhat. Účty bez záznamu holiče berou jméno z analytika.opravneni.poznamka.
-- Původní hodnoty: aplikace.zmena, oblast zkusebni_uzivatele_jmena.
update analytika.holic h set zobrazene = m.nove, cele_jmeno = m.cele
from (values
  ('TESTOVACI HOLIC', 'Testovací majitel', 'Testovací majitel'),
  ('ZKUSEBNI 1', 'Holič 1', 'Zkušební holič 1'), ('ZKUSEBNI 2', 'Majitel', 'Zkušební majitel'),
  ('ZKUSEBNI 3', 'Holič 2', 'Zkušební holič 2'), ('ZKUSEBNI 4', 'Holič 3', 'Zkušební holič 3'),
  ('ZKUSEBNI 5', 'Holič 4', 'Zkušební holič 4'), ('ZKUSEBNI 6', 'Provozní 2', 'Zkušební provozní 2'),
  ('ZKUSEBNI A1', 'Holič A1', 'Zkušební holič A1'), ('ZKUSEBNI A2', 'Holič A2', 'Zkušební holič A2'), ('ZKUSEBNI A3', 'Holič A3', 'Zkušební holič A3'),
  ('ZKUSEBNI B1', 'Holič B1', 'Zkušební holič B1'), ('ZKUSEBNI B2', 'Holič B2', 'Zkušební holič B2'), ('ZKUSEBNI B3', 'Holič B3', 'Zkušební holič B3')
) m(klic, nove, cele) where h.jmeno = m.klic and h.zkusebni;

-- Účty bez záznamu holiče: provozní zkušební firmy, majitelé a provozní franšíz.
update analytika.opravneni o set poznamka = case
  when f.nazev = 'Zkušební firma' then 'Provozní 1'
  when o.role = 'majitel' then 'Majitel ' || right(f.nazev, 1) else 'Provozní ' || right(f.nazev, 1) end
from analytika.firma f where f.id = o.firma_id and f.zkusebni and o.holic_id is null
  and not exists (select 1 from analytika.holic h where lower(h.email) = lower(o.email))
  and (f.nazev <> 'Zkušební firma' or o.role = 'odpovedny');

-- Provozní 1 nestříhá a nemá záznam holiče: jméno pro seznamy (příjemci zpráv, Příprava na spuštění).
insert into aplikace.role_jmeno (firma_id, role, jmeno, jmeno_komu)
select 5, 'odpovedny', 'Provozní 1', 'Provoznímu 1'
where not exists (select 1 from aplikace.role_jmeno where firma_id = 5 and role = 'odpovedny');
