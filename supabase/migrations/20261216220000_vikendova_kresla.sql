-- Víkendová křesla (schůzka 15. 12. 2026, upřesnění Keksy: Old Place sobota i neděle stejně jako ve všední den).
-- Provozovna má příznak „plánuje se i víkend“; plánovač a dotazník Chci stříhat ho dostanou u křesel.
alter table analytika.provozovna add column if not exists vikend boolean not null default false;
comment on column analytika.provozovna.vikend is 'Rozpis se navrhuje i na sobotu a neděli (ve stejných hodinách jako ve všední den).';

insert into aplikace.zmena (kdo, oblast, klic, pred, po)
select 'claude', 'provozovna_vikend', p.id::text, jsonb_build_object('vikend', p.vikend), jsonb_build_object('vikend', true)
  from analytika.provozovna p where p.zkratka in ('OP', 'ZK') and not p.vikend;
update analytika.provozovna set vikend = true where zkratka in ('OP', 'ZK');

do $$
declare d text; n text;
begin
  -- app_ja: provozovny nesou vikend
  d := pg_get_functiondef('public.app_ja()'::regprocedure);
  n := replace(d, $q$'do', p.otevreno_do)$q$, $q$'do', p.otevreno_do, 'vikend', p.vikend)$q$);
  if n = d then raise exception 'app_ja: nenalezeno'; end if;
  execute n;

  -- app_simulace_vstupy: křeslo [kód, název, provozovna, víkend]; rezervace z Reservanta i za víkend
  d := pg_get_functiondef('public.app_simulace_vstupy()'::regprocedure);
  n := replace(d, $q$jsonb_build_array(k.kod, k.nazev, aplikace.prov_zkratka(k.provozovna_id))$q$,
                  $q$jsonb_build_array(k.kod, k.nazev, aplikace.prov_zkratka(k.provozovna_id), (select pr.vikend from analytika.provozovna pr where pr.id = k.provozovna_id))$q$);
  if n = d then raise exception 'app_simulace_vstupy: křesla nenalezena'; end if;
  d := n; n := replace(d, 'extract(isodow from g) between 1 and 5', 'extract(isodow from g) between 1 and 7');
  if n = d then raise exception 'app_simulace_vstupy: dny nenalezeny'; end if;
  execute n;

  -- hodiny_nacist: křeslo [kód, název, zkratka, název provozovny, víkend]
  d := pg_get_functiondef('public.hodiny_nacist(text)'::regprocedure);
  n := replace(d, $q$(select pr.nazev from analytika.provozovna pr where pr.id = k.provozovna_id))$q$,
                  $q$(select pr.nazev from analytika.provozovna pr where pr.id = k.provozovna_id), (select pr.vikend from analytika.provozovna pr where pr.id = k.provozovna_id))$q$);
  if n = d then raise exception 'hodiny_nacist: křesla nenalezena'; end if;
  d := n; n := replace(d, 'extract(isodow from g) between 1 and 5', 'extract(isodow from g) between 1 and 7');
  if n = d then raise exception 'hodiny_nacist: dny nenalezeny'; end if;
  execute n;
end $$;
