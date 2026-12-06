-- Změna nájmu platí od 1. dne měsíce (Keksa 6. 12. 2026): rozhodnutí o nájmu s jiným dnem „platí od“ databáze odmítne.
-- Vypnout jde v Nastavení polem najemOdPrvniho = 0 (bere se nejnovější verze nastavení; chybí-li pole, pravidlo platí).
create or replace function analytika.najem_rozhodnuti_plati_od() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if extract(day from new.plati_od) <> 1
     and coalesce((select n.data->>'najemOdPrvniho' from aplikace.nastaveni n order by n.plati_od desc limit 1), '1') <> '0' then
    raise exception 'Změna nájmu platí jen od 1. dne měsíce (zadáno %). Jiný den jde povolit v Nastavení.', to_char(new.plati_od, 'FMDD. FMMM. YYYY');
  end if;
  return new;
end $$;
drop trigger if exists najem_rozhodnuti_plati_od on analytika.najem_rozhodnuti;
create trigger najem_rozhodnuti_plati_od before insert or update of plati_od on analytika.najem_rozhodnuti
  for each row execute function analytika.najem_rozhodnuti_plati_od();
