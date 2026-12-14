-- Skončené (nebo z nabídky vypadlé) zveřejněné týdny, které nikdo neuzavřel (Keksa 14. 12. 2026):
-- Rozpis nabízí týdny až od prvni_tyden(); starší zveřejněný týden proto nešel z aplikace uzavřít.
-- app_tydny nově vrací klíč "neuzavrene" (od, počet holičů s křeslem); ostatní klíče beze změny.
create or replace function public.app_tydny()
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare z date; pr record;
begin
  perform analytika.over_pristup(array['admin', 'majitel', 'odpovedny']);
  perform aplikace.doplnit_tydny();
  z := aplikace.prvni_tyden();
  select * into pr from aplikace.plan_param((now() at time zone 'Europe/Prague')::date);
  return jsonb_build_object(
    'prvni', z, 'tydnu', pr.tydnu, 'genDen', pr.gen_den, 'genCas', to_char(pr.gen_cas, 'HH24:MI'),
    'tydny', (select coalesce(jsonb_agg(to_jsonb(t) || jsonb_build_object('smeny', case when t.stav <> 'navrh' then aplikace.smeny_tydne(t.od) end, 'zije', case when t.stav = 'zverejneno' then aplikace.tyden_zije(t.od, t.firma_id) end) order by t.od), '[]')
                from aplikace.tyden t where t.firma_id = aplikace.firma_ted() and t.od >= z),
    'neuzavrene', (select coalesce(jsonb_agg(jsonb_build_object('od', t.od,
                      'holicu', (select count(distinct s.holic_id) from aplikace.smena s where s.tyden_od = t.od and s.firma_id = t.firma_id)) order by t.od), '[]')
                from aplikace.tyden t where t.firma_id = aplikace.firma_ted() and t.od < z and t.stav = 'zverejneno'));
end $function$;
