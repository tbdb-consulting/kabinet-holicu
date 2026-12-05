-- K1a (Keksa 5. 12. 2026, cílový model entit): Holič jako jedno místo. Krok jen přidává – nic nemaže a nic nepřepíná.
-- 1) pole Holiče: zobrazované a celé jméno, e-mail, telefon, jazyk, primární a sekundární provozovna, osobní přednost od Toma
-- 2) číslo holiče (holic_id) do tabulek, kde je dnes jen jméno textem
-- Staré tabulky (kontakty, údaje u osoby, provozovna holiče s platností) zůstávají, dokud se na nová pole nepřepnou funkce (K1b).
alter table analytika.holic
  add column if not exists zobrazene text,
  add column if not exists cele_jmeno text,
  add column if not exists email text,
  add column if not exists telefon text,
  add column if not exists jazyk text check (jazyk in ('cs', 'en')),
  add column if not exists provozovna_id int references analytika.provozovna(id),
  add column if not exists provozovna2_id int references analytika.provozovna(id),
  add column if not exists prednost smallint not null default 0 check (prednost between 0 and 3);
comment on column analytika.holic.zobrazene is 'jméno, jak se ukazuje v aplikaci (např. Klára); jmeno zůstává klíčem pro import z Reservanta';
comment on column analytika.holic.provozovna_id is 'primární provozovna';
comment on column analytika.holic.provozovna2_id is 'sekundární provozovna (holič může stříhat i tam)';
comment on column analytika.holic.prednost is 'osobní přednost od Toma 0–3';

-- číslo holiče podle jména: přesné jméno, zobrazované jméno, nebo přezdívka
create or replace function analytika.holic_podle_jmena(p_jmeno text) returns int
language sql stable set search_path = '' as $$
  select h.id from analytika.holic h
   where upper(h.jmeno) = upper(btrim(p_jmeno)) or upper(h.zobrazene) = upper(btrim(p_jmeno))
      or exists (select 1 from analytika.holic_alias a where a.holic_id = h.id and upper(a.alias) = upper(btrim(p_jmeno)))
   order by (upper(h.jmeno) = upper(btrim(p_jmeno))) desc, h.aktivni desc, h.id limit 1
$$;

alter table public.dotaznik_odpoved add column if not exists holic_id int references analytika.holic(id);
alter table public.dotaznik_hodiny  add column if not exists holic_id int references analytika.holic(id);
alter table public.holic_kontakt    add column if not exists holic_id int references analytika.holic(id);
alter table public.holic_ucet       add column if not exists holic_id int references analytika.holic(id);
alter table public.doplneni_otazka  add column if not exists holic_id int references analytika.holic(id);
alter table public.doplneni_souhrn  add column if not exists holic_id int references analytika.holic(id);
alter table aplikace.osoba          add column if not exists holic_id int references analytika.holic(id);
alter table analytika.opravneni     add column if not exists holic_id int references analytika.holic(id);

update public.dotaznik_odpoved t set holic_id = analytika.holic_podle_jmena(t.jmeno) where t.holic_id is null;
update public.dotaznik_hodiny  t set holic_id = analytika.holic_podle_jmena(t.jmeno) where t.holic_id is null;
update public.holic_kontakt    t set holic_id = analytika.holic_podle_jmena(t.jmeno) where t.holic_id is null;
update public.holic_ucet       t set holic_id = analytika.holic_podle_jmena(t.jmeno) where t.holic_id is null;
update public.doplneni_otazka  t set holic_id = analytika.holic_podle_jmena(t.jmeno) where t.holic_id is null;
update public.doplneni_souhrn  t set holic_id = analytika.holic_podle_jmena(t.jmeno) where t.holic_id is null;
update aplikace.osoba          t set holic_id = analytika.holic_podle_jmena(t.jmeno) where t.holic_id is null;

-- naplnění polí Holiče z dnešních zdrojů: poslední odpověď 1. dotazníku, kontakty, provozovna holiče, údaje u osoby
update analytika.holic h set
  zobrazene  = coalesce(h.zobrazene, d.jmeno, k.jmeno, initcap(h.jmeno)),
  cele_jmeno = coalesce(h.cele_jmeno, nullif(btrim(d.cele_jmeno), '')),
  email      = coalesce(h.email, nullif(lower(btrim(k.email)), ''), nullif(lower(btrim(d.email)), '')),
  telefon    = coalesce(h.telefon, nullif(btrim(d.telefon), '')),
  jazyk      = coalesce(h.jazyk, k.jazyk),
  provozovna_id = coalesce(h.provozovna_id, p.provozovna_id),
  prednost   = case when h.prednost = 0 then least(3, greatest(0, coalesce((o.data->>'tom')::int, 0))) else h.prednost end
from analytika.holic h0
left join lateral (select * from public.dotaznik_odpoved dd where dd.holic_id = h0.id order by dd.vytvoreno desc limit 1) d on true
left join lateral (select * from public.holic_kontakt kk where kk.holic_id = h0.id limit 1) k on true
left join lateral (select hp.provozovna_id from analytika.holic_provozovna hp where hp.holic_id = h0.id order by hp.plati_od desc, hp.id desc limit 1) p on true
left join lateral (select oo.data from aplikace.osoba oo where oo.holic_id = h0.id limit 1) o on true
where h0.id = h.id;

-- sekundární provozovna: kdo v 1. dotazníku uvedl obě a primární má Old Place nebo Zverimex, dostane tu druhou
update analytika.holic h set provozovna2_id = (select p2.id from analytika.provozovna p2 where p2.firma_id = p1.firma_id and p2.nazev in ('Old Place', 'Zverimex') and p2.id <> p1.id)
from analytika.provozovna p1
where p1.id = h.provozovna_id and p1.nazev in ('Old Place', 'Zverimex') and h.provozovna2_id is null
  and (select dd.provozovna from public.dotaznik_odpoved dd where dd.holic_id = h.id order by dd.vytvoreno desc limit 1) = 'OBE';

update analytika.opravneni o set holic_id = (select h.id from analytika.holic h where h.email = lower(o.email) limit 1) where o.holic_id is null;

create unique index if not exists holic_email_uq on analytika.holic (email) where email is not null;
