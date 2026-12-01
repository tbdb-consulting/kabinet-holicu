-- Zverimex se počítá jen do 20 h (Keksa 1. 12. 2026): zákazníci 20–22 se berou v Old Place.
-- Obsazenost po hodinách: hodiny od 20 h u rezervací holičů Zverimexu patří do Old Place (vytíženost, popularita hodin, ceník).
-- Rezervace samotné (v_rezervace, hodiny holičů) se nemění.

create or replace view analytika.v_obsazenost_hodiny as
with h as (
  select r.provozovna_id, r.provozovna, date_trunc('hour', g.g) as hodina,
         extract(epoch from (least(r.konec, g.g + interval '1 hour') - greatest(r.zacatek, g.g))) / 3600.0 as obs
  from analytika.v_rezervace r,
       lateral generate_series(date_trunc('hour', r.zacatek), r.konec - interval '1 second', interval '1 hour') g(g)
), op as (select id from analytika.provozovna where nazev = 'Old Place')
select case when h.provozovna = 'Zverimex' and extract(hour from h.hodina) >= 20 then (select id from op) else h.provozovna_id end as provozovna_id,
       case when h.provozovna = 'Zverimex' and extract(hour from h.hodina) >= 20 then 'Old Place' else h.provozovna end as provozovna,
       h.hodina,
       round(sum(h.obs), 2) as obsazeno_kresel
from h
group by 1, 2, 3;
