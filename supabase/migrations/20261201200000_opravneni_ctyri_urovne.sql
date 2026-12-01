-- Čtyři úrovně práv (Keksa 1. 12. 2026): admin (TBDB Consulting – Keksa), majitel (Tom), odpovědný = pověřený provozní
-- (Jakub Tajovský) a holič (ostatní). Přihlášení vždy e-mailem (odkaz do e-mailu, bez hesla).
-- Tabulku práv a seznam účtů vidí jen admin a majitel; měnit účty smí jen admin.
-- Holič nemusí být v opravneni: potvrzený účet z osobní stránky (public.holic_ucet, stav 'overeno') má roli holič automaticky.
-- E-maily se do repozitáře nepíšou – zapisují se na stránce Přehledy nebo dotazem v databázi.

alter table analytika.opravneni drop constraint if exists opravneni_role_check;
alter table analytika.opravneni add constraint opravneni_role_check check (role in ('admin', 'majitel', 'odpovedny', 'holic'));

create or replace function analytika.moje_role() returns text
language sql stable security definer set search_path = '' as $$
  select coalesce(
    (select o.role from analytika.opravneni o where auth.uid() is not null and o.email = lower(auth.jwt() ->> 'email')),
    (select 'holic' from public.holic_ucet u where auth.uid() is not null and u.user_id = auth.uid() and u.stav = 'overeno' limit 1));
$$;

-- ===== co která role vidí a mění (přehled pro Toma a admina; vynucuje se v jednotlivých funkcích) =====
create table analytika.pravo (
  oblast text primary key,
  poradi int not null,
  popis text,
  admin text not null, majitel text not null, odpovedny text not null, holic text not null,
  poznamka text
);
alter table analytika.pravo enable row level security;
revoke all on analytika.pravo from public, anon, authenticated;

insert into analytika.pravo (poradi, oblast, popis, admin, majitel, odpovedny, holic, poznamka) values
 (1,  'Uživatelé a práva',        'seznam účtů a tato tabulka',                      'mění', 'vidí', 'ne', 'ne', 'Keksa 1. 12. 2026'),
 (2,  'Přehledy',                 'vytíženost, odstříhané hodiny, nájem, holiči',     'vidí', 'vidí', 'ne', 'ne', 'odpovědný: vybraná data – zatím nerozhodnuto'),
 (3,  'Rozvrh křesel',            'kdo kdy stříhá',                                   'vidí', 'vidí', 'vidí', 'ne', 'Keksa 28. 11. 2026'),
 (4,  'Jména zákazníků v rozvrhu','„Jan Nov“',                                        'vidí', 'vidí', 'ne', 'ne', 'Keksa 28. 11. 2026, do souhlasu Toma'),
 (5,  'Dohody s holiči',          'výhradní křeslo, pevná částka',                    'mění', 'mění', 'ne', 'ne', null),
 (6,  'Výsledky dotazníku',       'odpovědi včetně kontaktů',                         'vidí', 'ne',   'ne', 'jen svoje', 'Keksa 30. 11. 2026'),
 (7,  'Nastavení',                'křesla a jejich režim, ceník, cíl příjmu',         'mění', 'mění', 'mění', 'ne', 'odpovědný: režim křesel 4h / 3h (Keksa 27. 11. 2026); ceník – potvrdit'),
 (8,  'Přednost',                 'kritéria, děti, ruční úroveň, pevné bloky',        'mění', 'mění', 'ne', 'ne', 'Keksa 27. 11. 2026: vidí a mění jen Tom'),
 (9,  'Dopad změny',              'co zaplatí holiči a kolik vybere majitel',         'vidí', 'vidí', 'ne', 'ne', 'Keksa 1. 12. 2026'),
 (10, 'Karta holiče',             'realita, přání, nájem',                            'vidí', 'vidí', 'ne', 'jen svoje', 'holič později jen svou'),
 (11, 'Rozpis',                   'rozdělení, ruční úpravy, schválení, zveřejnění',   'mění', 'mění', 'vidí', 'jen svoje', 'odpovědný – potvrdit, jestli i mění'),
 (12, 'Přání',                    'směny, bloky, kdy nemůže',                         'vidí', 'vidí', 'vidí', 'jen svoje', 'zakládá holič sám, ostatní vidí kopii'),
 (13, 'EET 2.0',                  'náklady evidence po holičích',                     'vidí', 'vidí', 'ne', 'ne', null);

create function public.prehled_prava()
returns table (oblast text, popis text, admin text, majitel text, odpovedny text, holic text, poznamka text)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  return query select p.oblast, p.popis, p.admin, p.majitel, p.odpovedny, p.holic, p.poznamka from analytika.pravo p order by p.poradi;
end $$;

-- seznam účtů: čte admin i majitel (měnit dál jen admin)
create or replace function public.prehled_opravneni()
returns table (email text, role text, firma text, poznamka text, vytvoreno timestamptz)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  return query select o.email, o.role, f.nazev, o.poznamka, o.vytvoreno
  from analytika.opravneni o left join analytika.firma f on f.id = o.firma_id
  order by case o.role when 'admin' then 1 when 'majitel' then 2 when 'odpovedny' then 3 else 4 end, o.email;
end $$;

create or replace function public.prehled_ulozit_opravneni(p_email text, p_role text, p_firma text default null, p_poznamka text default null)
returns void
language plpgsql security definer set search_path = '' as $$
declare v_email text := lower(trim(p_email)); v_firma int; v_stara text;
begin
  perform analytika.over_pristup(array['admin']);
  if v_email is null or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' or length(v_email) > 200 then
    raise exception 'Neplatný e-mail.';
  end if;
  if p_role not in ('admin', 'majitel', 'odpovedny', 'holic') then raise exception 'Role: admin, majitel, odpovedny nebo holic.'; end if;
  if p_firma is not null and p_firma <> '' then
    select f.id into v_firma from analytika.firma f where f.nazev = p_firma;
    if v_firma is null then raise exception 'Firma neexistuje.'; end if;
  end if;
  select o.role into v_stara from analytika.opravneni o where o.email = v_email;
  if v_stara = 'admin' and p_role <> 'admin'
     and (select count(*) from analytika.opravneni o where o.role = 'admin') <= 1 then
    raise exception 'Musí zůstat aspoň jeden admin.';
  end if;
  insert into analytika.opravneni (email, role, firma_id, poznamka)
  values (v_email, p_role, v_firma, nullif(left(trim(coalesce(p_poznamka, '')), 200), ''))
  on conflict (email) do update set role = excluded.role, firma_id = excluded.firma_id, poznamka = excluded.poznamka;
end $$;

revoke all on function public.prehled_prava() from public, anon;
grant execute on function public.prehled_prava() to authenticated;
