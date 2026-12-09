-- Oddělení dat podle firem, krok 2 (Keksa 9. 12. 2026): nastavení a ceny zvlášť pro každou firmu.
-- Franšíza začíná s kopií nastavení Kabinetu a smí mít vlastní ceny a pravidla nájmu.
-- Logika rezervace a pouštění křesel (počet týdnů, den a čas generování, začátek plánu) je pro všechny stejná:
-- aplikace.plan_param čte dál jen nastavení firmy 1. Platební údaje zůstávají společné (nájem jde na stejný účet).

insert into aplikace.zmena (kdo, oblast, klic, pred, po)
select 'migrace', 'firmy', 'krok2_nastaveni', (select jsonb_agg(to_jsonb(n)) from aplikace.nastaveni n), to_jsonb('nastavení dostalo firmu; franšízy mají kopii'::text);

alter table aplikace.nastaveni add column if not exists firma_id int not null default 1 references analytika.firma(id);
alter table aplikace.nastaveni drop constraint nastaveni_pkey;
alter table aplikace.nastaveni add primary key (firma_id, plati_od);
insert into aplikace.nastaveni (firma_id, plati_od, data, kdo, kdy)
select f.id, n.plati_od, n.data, 'kopie nastavení Kabinetu', now() from aplikace.nastaveni n cross join analytika.firma f where n.firma_id = 1 and f.id <> 1
on conflict do nothing;

-- Firma, se kterou přihlášený právě pracuje. Admin bez firmy pracuje s firmou 1, dokud nebude přepínač firmy (krok 4).
create or replace function aplikace.firma_ted() returns int language sql stable security definer set search_path to '' as $$
  select coalesce(analytika.moje_firma(), 1) $$;
revoke all on function aplikace.firma_ted() from public, anon;
grant execute on function aplikace.firma_ted() to authenticated;

create or replace function analytika.cenik(p_den date, p_firma int) returns table(cena_hodiny numeric, pausal_fix numeric, hodin_fix numeric) language sql stable set search_path to '' as $$
  select coalesce(nullif(n.data->>'blokPevna', '')::numeric, 60),
         coalesce(nullif(n.data->>'vyhrCena', '')::numeric, 12200),
         coalesce(nullif(n.data->>'vyhrDen', '')::numeric, 10) * 5
    from (select 1) x
    left join lateral (select s.data from aplikace.nastaveni s where s.firma_id = coalesce(p_firma, 1)
                        order by (s.plati_od <= coalesce(p_den, current_date)) desc,
                                 case when s.plati_od <= coalesce(p_den, current_date) then s.plati_od end desc, s.plati_od
                        limit 1) n on true $$;
create or replace function analytika.cenik(p_den date) returns table(cena_hodiny numeric, pausal_fix numeric, hodin_fix numeric) language sql stable set search_path to '' as $$
  select * from analytika.cenik(p_den, 1) $$;

create or replace function aplikace.plan_param(p date, out tydnu integer, out gen_den integer, out gen_cas time without time zone, out plan_od date) returns record language sql stable as $$
  select least(greatest(coalesce((n.data ->> 'tydnu')::int, 7), 1), 12),
         least(greatest(coalesce((n.data ->> 'genDen')::int, 4), 0), 6),
         coalesce(nullif(n.data ->> 'genCas', '')::time, '15:00'),
         coalesce(nullif(n.data ->> 'planOd', '')::date, '2026-12-07')
  from (select 1) x left join lateral (select data from aplikace.nastaveni where firma_id = 1 and plati_od <= p order by plati_od desc limit 1) n on true $$;

create or replace function aplikace.verze_od(p date) returns date language sql stable set search_path to '' as $$
  select case when exists (select 1 from aplikace.nastaveni n where n.plati_od = p and n.firma_id = aplikace.firma_ted()) then p else aplikace.tyden_od(p) end $$;

create or replace function analytika.najem_rozhodnuti_plati_od() returns trigger language plpgsql security definer set search_path to '' as $$
begin
  if extract(day from new.plati_od) <> 1
     and coalesce((select n.data->>'najemOdPrvniho' from aplikace.nastaveni n
                    where n.firma_id = coalesce((select h.firma_id from analytika.holic h where h.id = new.holic_id), 1)
                    order by n.plati_od desc limit 1), '1') <> '0' then
    raise exception 'Změna nájmu platí jen od 1. dne měsíce (zadáno %). Jiný den jde povolit v Nastavení.', to_char(new.plati_od, 'FMDD. FMMM. YYYY');
  end if;
  return new;
end $$;

create or replace function public.app_uloz_nastaveni(p_od date, p_data jsonb) returns void language plpgsql security definer set search_path to '' as $$
declare m date := aplikace.verze_od(p_od); stare jsonb; f int := aplikace.firma_ted();
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  if p_data is null or jsonb_typeof(p_data) <> 'object' or length(p_data::text) > 50000 then raise exception 'Chybné nastavení.'; end if;
  select n.data into stare from aplikace.nastaveni n where n.plati_od = m and n.firma_id = f;
  if stare is not distinct from p_data then return; end if;
  insert into aplikace.nastaveni (firma_id, plati_od, data, kdo) values (f, m, p_data, aplikace.kdo())
  on conflict (firma_id, plati_od) do update set data = excluded.data, kdo = excluded.kdo, kdy = now();
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'nastaveni', case when f = 1 then m::text else 'firma ' || f || ' ' || m::text end, stare, p_data);
end $$;

do $$ declare d text; n text;
begin
  d := pg_get_functiondef('public.app_nacti(date)'::regprocedure);
  n := replace(replace(d, 'from aplikace.nastaveni n where n.plati_od <= p_mesic order by', 'from aplikace.nastaveni n where n.firma_id = aplikace.firma_ted() and n.plati_od <= p_mesic order by'),
               'order by n.plati_od desc), ''[]'') from aplikace.nastaveni n)', 'order by n.plati_od desc), ''[]'') from aplikace.nastaveni n where n.firma_id = aplikace.firma_ted())');
  if (length(n) - length(replace(n, 'aplikace.firma_ted()', ''))) / length('aplikace.firma_ted()') <> 2 then raise exception 'app_nacti: místa pro úpravu jsem nenašel'; end if;
  execute n;
  -- předpis nájmu: cena hodiny podle firmy holiče
  d := pg_get_functiondef('aplikace.predpis_vypocet(date)'::regprocedure);
  n := replace(replace(d, E'  c as (select cena_hodiny from analytika.cenik((select od from m))),\n', ''),
               'from kdo k cross join c left join r', 'from kdo k join analytika.holic hf on hf.id = k.hid cross join lateral analytika.cenik((select od from m), hf.firma_id) c left join r');
  if position('hf.firma_id' in n) = 0 or position('c as (select cena_hodiny' in n) > 0 then raise exception 'predpis_vypocet: místo pro úpravu jsem nenašel'; end if;
  execute n;
  -- pohled na rozhodnutí o nájmu: ceník firmy holiče
  d := pg_get_viewdef('analytika.v_najem_rozhodnuti'::regclass, true);
  n := replace(d, 'analytika.cenik(r.plati_od) c(', 'analytika.cenik(r.plati_od, h.firma_id) c(');
  if n = d then raise exception 'v_najem_rozhodnuti: místo pro úpravu jsem nenašel'; end if;
  execute 'create or replace view analytika.v_najem_rozhodnuti with (security_invoker = true) as ' || n;
end $$;
