-- Dotazník pro majitele a holiče franšíz (Keksa 26. 12. 2026: stejný způsob jako dotazník holičů Kabinetu –
-- webová stránka s odkazem, odpovědi se ukládají do databáze).
-- Stránky: web/dotaznik-pro-majitele-fransiz/ a web/dotaznik-pro-holice-fransiz/ (franšíza předvybraná kotvou #masna / #naproti).
-- Každé odeslání je nový řádek, platí poslední. Z webu se do tabulky nedá číst ani zapisovat přímo, jen přes funkci.
create table public.dotaznik_fransiza (
  id bigint generated always as identity primary key,
  odeslano timestamptz not null default now(),
  typ text not null check (typ in ('majitel','holic')),
  fransiza text not null check (fransiza in ('Masna','Naproti')),
  odpovedi jsonb not null,
  souhrn text not null
);
alter table public.dotaznik_fransiza enable row level security;
revoke all on table public.dotaznik_fransiza from anon, authenticated;

create function public.odeslat_dotaznik_fransizy(p_typ text, p_fransiza text, p_odpovedi jsonb, p_souhrn text)
returns bigint language plpgsql security definer set search_path = '' as $$
declare v_id bigint;
begin
  if p_typ is null or p_typ not in ('majitel','holic') then raise exception 'Neznámý typ dotazníku.'; end if;
  if p_fransiza is null or p_fransiza not in ('Masna','Naproti') then raise exception 'Vyber franšízu.'; end if;
  if p_odpovedi is null or jsonb_typeof(p_odpovedi) <> 'object' then raise exception 'Chybí odpovědi.'; end if;
  if length(coalesce(p_souhrn,'')) < 20 or length(p_souhrn) > 20000 or length(p_odpovedi::text) > 60000 then
    raise exception 'Odpovědi jsou prázdné nebo moc dlouhé.'; end if;
  if (select count(*) from public.dotaznik_fransiza where odeslano > now() - interval '1 hour') >= 40 then
    raise exception 'Zkus to prosím za chvíli znovu.'; end if;
  insert into public.dotaznik_fransiza (typ, fransiza, odpovedi, souhrn)
  values (p_typ, p_fransiza, p_odpovedi, p_souhrn) returning id into v_id;
  return v_id;
end $$;
revoke all on function public.odeslat_dotaznik_fransizy(text,text,jsonb,text) from public;
grant execute on function public.odeslat_dotaznik_fransizy(text,text,jsonb,text) to anon, authenticated;
