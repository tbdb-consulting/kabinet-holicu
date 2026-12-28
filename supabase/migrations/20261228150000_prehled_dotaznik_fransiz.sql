-- Přehledy → Dotazník franšíz (Keksa 28. 12. 2026: „Chci link, kde uvidím výsledky z vyplněného dotazníku“).
-- Čte public.dotaznik_fransiza (odpovědi majitelů a holičů franšíz). Jen admin – jsou v nich kontakty a údaje cizích firem.
create function public.prehled_dotaznik_fransiz() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform analytika.over_pristup(array['admin']);
  return jsonb_build_object(
    'kdy', now(),
    'odpovedi', (select coalesce(jsonb_agg(jsonb_build_object('id', d.id, 'odeslano', d.odeslano, 'typ', d.typ,
                          'fransiza', d.fransiza, 'souhrn', d.souhrn, 'odpovedi', d.odpovedi) order by d.odeslano desc), '[]')
                   from public.dotaznik_fransiza d));
end $$;
revoke all on function public.prehled_dotaznik_fransiz() from public, anon;
grant execute on function public.prehled_dotaznik_fransiz() to authenticated;
