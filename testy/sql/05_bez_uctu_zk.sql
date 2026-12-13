-- Zkušební firma, před sadou holic:e (dluh bez čísla účtu): zkušební platby holiče 1 pryč, účet firmy pryč; předpis zůstává vystavený.
delete from aplikace.platba where holic_id = 60 and firma_id = 5 and zprava like 'zkušební%';
update aplikace.platebni_udaje set iban = null, prijemce = null where firma_id = 5;
