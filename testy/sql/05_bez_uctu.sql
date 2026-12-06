-- Před sadou holic:e (bez čísla účtu): zkušební platby pryč, vzorový účet pryč; předpis zůstává vystavený.
delete from aplikace.platba where holic_id = 47 and zprava like 'zkušební%';
update aplikace.platebni_udaje set iban = null, prijemce = null where iban = 'CZ6508000000192000145399';
