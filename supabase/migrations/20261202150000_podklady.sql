-- Podklady za přihlášením (Keksa 2. 12. 2026): HTML podklady se skutečnými daty (jména, nájmy) nesmí do veřejného repozitáře,
-- proto se ukládají do databáze a stránka Přehledy → Podklady je ukáže jen adminovi a majiteli. Obsah se nahrává mimo repozitář.
create table analytika.podklad (
  id text primary key,                 -- krátký klíč, např. cena-hodin, holic-tom
  skupina text not null,               -- nadpis skupiny v seznamu
  nazev text not null,
  popis text,
  poradi int not null default 0,
  html text not null,
  upraveno timestamptz not null default now()
);
alter table analytika.podklad enable row level security;   -- přímý přístup nikdo, jen přes funkce níže

create function public.prehled_podklady()
returns table (id text, skupina text, nazev text, popis text, upraveno timestamptz)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform analytika.over_pristup();
  return query select p.id, p.skupina, p.nazev, p.popis, p.upraveno from analytika.podklad p order by p.poradi, p.nazev;
end $$;

create function public.prehled_podklad(p_id text)
returns text
language plpgsql stable security definer set search_path = '' as $$
begin
  perform analytika.over_pristup();
  return (select p.html from analytika.podklad p where p.id = p_id);
end $$;

revoke all on function public.prehled_podklady() from public, anon;
revoke all on function public.prehled_podklad(text) from public, anon;
grant execute on function public.prehled_podklady() to authenticated;
grant execute on function public.prehled_podklad(text) to authenticated;
