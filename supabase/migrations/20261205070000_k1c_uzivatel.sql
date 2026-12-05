-- K1c (Keksa 5. 12. 2026, cílový model entit): Uživatel = analytika.opravneni (e-mail, role, holič, firma).
-- Holič nepotřebuje vlastní řádek ani schvalovaný účet: přihlásí se e-mailem, který má u sebe v analytika.holic, a dostane roli „holic“.
-- Správa (admin, majitel, odpovědný) zůstává v analytika.opravneni; sloupec holic_id říká, kdo ze správy je zároveň holič (Tom, Jakub).
-- public.holic_ucet zůstává jen pro archivní doplňující otázky (je prázdná) a zruší se s nimi.

create or replace function analytika.moje_role() returns text
language sql stable security definer set search_path = '' as $$
  select coalesce(
    (select o.role from analytika.opravneni o where auth.uid() is not null and o.email = lower(auth.jwt() ->> 'email')),
    (select 'holic' from analytika.holic h where auth.uid() is not null and h.aktivni and h.email = lower(auth.jwt() ->> 'email')),
    (select 'holic' from public.holic_ucet u where auth.uid() is not null and u.user_id = auth.uid() and u.stav = 'overeno' limit 1));
$$;

create or replace function analytika.muj_holic() returns int
language sql stable security definer set search_path = '' as $$
  select coalesce(
    (select o.holic_id from analytika.opravneni o where o.email = lower(auth.jwt() ->> 'email')),
    (select h.id from analytika.holic h where h.email = lower(auth.jwt() ->> 'email')),
    (select u.holic_id from public.holic_ucet u where u.user_id = auth.uid() and u.stav = 'overeno'),
    (select d.holic_id from public.dotaznik_posledni d where lower(d.email) = lower(auth.jwt() ->> 'email') order by d.vytvoreno desc limit 1));
$$;

-- Přehledy jsou jen pro správu: holič tu roli nedostane a uvidí „bez přístupu“ (data chrání over_pristup tak jako dřív)
create or replace function public.prehled_role() returns table(email text, role text)
language sql stable security definer set search_path = '' as $$
  select lower(auth.jwt() ->> 'email'), nullif(analytika.moje_role(), 'holic') where auth.uid() is not null;
$$;

-- moje týdny holiče: podle čísla holiče místo schvalovaného účtu
create or replace function public.app_moje_tydny() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare j text; v jsonb;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený jako holič.' using errcode = '42501'; end if;
  select h.zobrazene into j from analytika.holic h where h.id = analytika.muj_holic() and h.aktivni;
  if j is null then raise exception 'Nejsi přihlášený jako holič.' using errcode = '42501'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('od', t.od, 'smeny',
    (select coalesce(jsonb_agg(s), '[]') from jsonb_array_elements(t.smeny) s where s ->> 'j' = j)) order by t.od), '[]') into v
  from aplikace.tyden t where t.od >= aplikace.prvni_tyden() and t.stav in ('zverejneno', 'vyuctovano');
  return jsonb_build_object('jmeno', j, 'tydny', v);
end $$;
