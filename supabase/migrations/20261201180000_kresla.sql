-- Křesla v provozovnách (Keksa 1. 12. 2026): Old Place 6 křesel (OP1–OP6), Zverimex 4 křesla (Z1–Z4).
-- Kód je trvalé číslo křesla, název je volitelné triviální označení (např. „u okna“), zatím prázdné.
-- Nasazuje se ručně v SQL Editoru: https://supabase.com/dashboard/project/bgnzfrxnvkifvpmrilgd/sql

create table analytika.kreslo (
  id serial primary key,
  provozovna_id int not null references analytika.provozovna(id),
  kod text not null unique check (kod ~ '^[A-Z]{1,3}[0-9]{1,2}$'),   -- OP1, Z1 …
  poradi int not null,
  nazev text check (char_length(nazev) <= 40),                      -- triviální název, volitelný
  aktivni boolean not null default true,
  plati_od date not null default '2000-01-01',
  plati_do date,
  poznamka text,
  unique (provozovna_id, poradi)
);
revoke all on analytika.kreslo from public, anon, authenticated;

insert into analytika.kreslo (provozovna_id, kod, poradi)
select p.id, x.prefix || n, n
from (values ('Old Place', 'OP', 6), ('Zverimex', 'Z', 4)) x(nazev, prefix, pocet)
join analytika.provozovna p on p.nazev = x.nazev
cross join lateral generate_series(1, x.pocet) n;

-- čtení: admin, majitel, odpovědný pracovník; přejmenování: admin a majitel
create function public.prehled_kresla()
returns table (kod text, provozovna text, poradi int, nazev text, aktivni boolean, poznamka text)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform analytika.over_pristup(array['admin', 'majitel', 'odpovedny']);
  return query select k.kod, p.nazev, k.poradi, k.nazev, k.aktivni, k.poznamka
  from analytika.kreslo k join analytika.provozovna p on p.id = k.provozovna_id order by p.id, k.poradi;
end $$;

create function public.prehled_kreslo_nazev(p_kod text, p_nazev text, p_poznamka text default null) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  update analytika.kreslo set nazev = nullif(trim(left(p_nazev, 40)), ''), poznamka = coalesce(left(p_poznamka, 300), poznamka)
  where kod = upper(p_kod);
  if not found then raise exception 'Křeslo % neexistuje.', p_kod; end if;
end $$;

revoke all on function public.prehled_kresla() from public, anon;
revoke all on function public.prehled_kreslo_nazev(text, text, text) from public, anon;
grant execute on function public.prehled_kresla() to authenticated;
grant execute on function public.prehled_kreslo_nazev(text, text, text) to authenticated;

-- kontrola: select kod, provozovna, poradi from analytika.kreslo k join analytika.provozovna p on p.id = k.provozovna_id order by 1;
