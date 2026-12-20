-- Příprava na spuštění: franšízy mají stejné termíny jako Kabinet (Keksa 17. 12. 2026):
-- Chci stříhat do 5. 1. 2027, rozpis a křesla v aplikaci od 11. 1. 2027, zákazníci od 1. 2. 2027.
-- Původní znění obou funkcí je v aplikace.zmena (oblast funkce_pred_zmenou).
-- Termín kroků jen pro franšízy (křesla a doba, osobní údaje) 5. 1. 2027 a Chci stříhat franšíz 5. 1. 2027 jsou pracovní.
do $$
declare d text;
begin
  insert into aplikace.zmena (kdo, oblast, klic, pred)
  select 'claude', 'funkce_pred_zmenou', p.oid::regprocedure::text, to_jsonb(pg_get_functiondef(p.oid))
    from pg_proc p where p.oid in ('aplikace.spusteni_termin'::regproc, 'aplikace.spusteni_spocti'::regproc);

  d := pg_get_functiondef('aplikace.spusteni_spocti'::regproc);
  if d not like '%case when u.firma_id = 1 then date ''2027-01-11'' else date ''2027-02-01'' end%' then
    raise exception 'spusteni_spocti: čekaný text nenalezen';
  end if;
  d := replace(d, 'case when u.firma_id = 1 then date ''2027-01-11'' else date ''2027-02-01'' end', 'date ''2027-01-11''');
  execute d;
end $$;

create or replace function aplikace.spusteni_termin(p_krok text, p_firma integer)
returns date language sql immutable set search_path to '' as $function$
  select case when coalesce(p_firma, 1) = 1 then t.t1 else t.t2 end from (values
    ('prihlaseni', date '2027-01-08', date '2027-01-08'), ('prani', date '2026-12-22', date '2027-01-05'),
    ('tydny', date '2027-01-11', date '2027-01-11'), ('najemh', date '2027-01-11', date '2027-01-11'), ('volne', date '2027-01-11', date '2027-01-11'),
    ('zakaznici', date '2027-01-25', date '2027-01-25'), ('profil', date '2027-01-25', date '2027-01-25'),
    ('nastaveni', date '2027-01-08', date '2027-01-08'), ('nastaveni_ulozeno', date '2027-01-08', date '2027-01-08'),
    ('najem', date '2027-01-08', date '2027-01-08'), ('prednost', date '2027-01-08', date '2027-01-08'),
    ('prednost_nastavena', date '2027-01-08', date '2027-01-08'), ('ucet', date '2027-01-08', date '2027-01-08'),
    ('holici', date '2027-01-08', date '2027-01-08'), ('kresla', null, date '2027-01-05'), ('spravce', null, date '2027-01-05'),
    ('rozpis', date '2027-01-08', date '2027-01-08'), ('zadosti', date '2027-01-11', date '2027-01-11'),
    ('schvaleni', date '2027-01-08', date '2027-01-08'), ('zverejneni', date '2027-01-08', date '2027-01-08')) t(krok, t1, t2) where t.krok = p_krok;
$function$;

select aplikace.spusteni_prepocet();
