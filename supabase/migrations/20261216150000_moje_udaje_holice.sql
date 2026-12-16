-- Moje nastavení › Moje údaje (výběr Keksy 16. 12. 2026): holič vidí své údaje jen ke čtení. Měnit je dál smí jen majitel.
create or replace function public.app_moje_udaje()
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare hid int;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  hid := analytika.muj_holic();
  if hid is null then return null; end if;
  return (select jsonb_build_object('jmeno', coalesce(nullif(h.zobrazene, ''), h.jmeno), 'cele_jmeno', h.cele_jmeno, 'email', h.email, 'telefon', h.telefon,
            'provozovna', (select p.nazev from analytika.provozovna p where p.id = h.provozovna_id),
            'provozovna2', (select p.nazev from analytika.provozovna p where p.id = h.provozovna2_id))
            from analytika.holic h where h.id = hid);
end $$;
revoke all on function public.app_moje_udaje() from public, anon;
grant execute on function public.app_moje_udaje() to authenticated;
