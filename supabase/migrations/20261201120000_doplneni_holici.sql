-- Osobní stránka holiče s doplňujícími otázkami k dotazníku (Keksa 1. 12. 2026).
-- Holič vybere své jméno, přihlásí se e-mailem (odkaz bez hesla, tím vznikne účet) a uvidí, jak jsme pochopili jeho přání,
-- a své konkrétní otázky. Účet se spáruje se jménem jen tehdy, když e-mail sedí s e-mailem z dotazníku; jinak čeká na schválení adminem.
-- Kontakty, souhrny a otázky se plní ručně v SQL Editoru – osobní údaje nepatří do veřejného repozitáře.
-- Do tabulek se z webu nedá číst ani psát (RLS bez pravidel), jen přes funkce níže.

create table public.holic_kontakt (
  jmeno text primary key,                                   -- přezdívka jako v dotazníku (Banána, Can…)
  email text not null check (email = lower(email)),
  jazyk text not null default 'cs' check (jazyk in ('cs', 'en'))
);
create table public.holic_ucet (
  user_id uuid primary key references auth.users (id) on delete cascade,
  jmeno text not null references public.holic_kontakt (jmeno),
  email text not null,
  stav text not null check (stav in ('overeno', 'ceka')),   -- ceka = e-mail nesedí s dotazníkem, schválí admin
  vytvoreno timestamptz not null default now(),
  schvaleno timestamptz
);
create table public.doplneni_souhrn (
  jmeno text primary key references public.holic_kontakt (jmeno),
  radky jsonb not null                                      -- [[popisek, hodnota, poznámka pod], …] – „Takhle jsme pochopili tvoje přání“
);
create table public.doplneni_otazka (
  id bigint generated always as identity primary key,
  jmeno text not null references public.holic_kontakt (jmeno),
  poradi int not null,
  text text not null
);
create table public.doplneni_odpoved (
  otazka_id bigint primary key references public.doplneni_otazka (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  odpoved text not null check (length(odpoved) between 1 and 4000),
  upraveno timestamptz not null default now()
);
alter table public.holic_kontakt enable row level security;
alter table public.holic_ucet enable row level security;
alter table public.doplneni_souhrn enable row level security;
alter table public.doplneni_otazka enable row level security;
alter table public.doplneni_odpoved enable row level security;

-- jména na výběr (jsou i na webu kabinetholicu.cz)
create function public.doplneni_jmena() returns table (jmeno text)
language sql stable security definer set search_path = '' as $$
  select k.jmeno from public.holic_kontakt k
  where exists (select 1 from public.doplneni_otazka o where o.jmeno = k.jmeno)
     or exists (select 1 from public.doplneni_souhrn s where s.jmeno = k.jmeno)
  order by k.jmeno;
$$;

-- po přihlášení: spáruje účet se jménem; vrací 'overeno' nebo 'ceka'
create function public.doplneni_prihlasit(p_jmeno text) returns text
language plpgsql security definer set search_path = '' as $$
declare v_email text := lower(auth.jwt() ->> 'email'); v_k public.holic_kontakt; v_stav text;
begin
  if auth.uid() is null then raise exception 'Nejdřív se přihlas.' using errcode = '42501'; end if;
  select * into v_k from public.holic_kontakt where jmeno = p_jmeno;
  if not found then raise exception 'Neznámé jméno.'; end if;
  v_stav := case when v_k.email = v_email then 'overeno' else 'ceka' end;
  insert into public.holic_ucet (user_id, jmeno, email, stav) values (auth.uid(), p_jmeno, v_email, v_stav)
  on conflict (user_id) do update set
    jmeno = excluded.jmeno, email = excluded.email,
    stav = case when public.holic_ucet.stav = 'overeno' and public.holic_ucet.jmeno = excluded.jmeno then 'overeno' else excluded.stav end
  returning stav into v_stav;
  return v_stav;
end $$;

-- moje stránka: stav, souhrn a otázky s mými odpověďmi
create function public.doplneni_moje() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_u public.holic_ucet;
begin
  if auth.uid() is null then return jsonb_build_object('stav', 'neprihlasen'); end if;
  select * into v_u from public.holic_ucet where user_id = auth.uid();
  if not found then return jsonb_build_object('stav', 'zadny'); end if;
  if v_u.stav <> 'overeno' then return jsonb_build_object('stav', v_u.stav, 'jmeno', v_u.jmeno); end if;
  return jsonb_build_object(
    'stav', 'overeno', 'jmeno', v_u.jmeno,
    'jazyk', (select jazyk from public.holic_kontakt where jmeno = v_u.jmeno),
    'souhrn', (select radky from public.doplneni_souhrn where jmeno = v_u.jmeno),
    'otazky', (select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'text', o.text, 'odpoved', a.odpoved, 'upraveno', a.upraveno) order by o.poradi), '[]')
               from public.doplneni_otazka o left join public.doplneni_odpoved a on a.otazka_id = o.id
               where o.jmeno = v_u.jmeno));
end $$;

-- uložit odpověď (prázdná = smazat)
create function public.doplneni_uloz(p_otazka bigint, p_odpoved text) returns void
language plpgsql security definer set search_path = '' as $$
declare v_u public.holic_ucet;
begin
  select * into v_u from public.holic_ucet where user_id = auth.uid() and stav = 'overeno';
  if not found then raise exception 'Účet zatím není potvrzený.' using errcode = '42501'; end if;
  if not exists (select 1 from public.doplneni_otazka where id = p_otazka and jmeno = v_u.jmeno) then
    raise exception 'Tahle otázka není tvoje.' using errcode = '42501';
  end if;
  if coalesce(btrim(p_odpoved), '') = '' then
    delete from public.doplneni_odpoved where otazka_id = p_otazka;
  else
    insert into public.doplneni_odpoved (otazka_id, user_id, odpoved) values (p_otazka, auth.uid(), left(btrim(p_odpoved), 4000))
    on conflict (otazka_id) do update set odpoved = excluded.odpoved, user_id = excluded.user_id, upraveno = now();
  end if;
end $$;

-- admin: účty a odpovědi
create function public.prehled_doplneni() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform analytika.over_pristup(array['admin']);
  return jsonb_build_object(
    'ucty', (select coalesce(jsonb_agg(jsonb_build_object('user_id', u.user_id, 'jmeno', u.jmeno, 'email', u.email, 'stav', u.stav,
                                                          'vytvoreno', u.vytvoreno) order by u.vytvoreno), '[]') from public.holic_ucet u),
    'otazky', (select coalesce(jsonb_agg(jsonb_build_object('jmeno', o.jmeno, 'text', o.text, 'odpoved', a.odpoved, 'upraveno', a.upraveno)
                                         order by o.jmeno, o.poradi), '[]')
               from public.doplneni_otazka o left join public.doplneni_odpoved a on a.otazka_id = o.id));
end $$;

create function public.doplneni_schvalit(p_user uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform analytika.over_pristup(array['admin']);
  update public.holic_ucet set stav = 'overeno', schvaleno = now() where user_id = p_user;
end $$;

revoke all on function public.doplneni_jmena(), public.doplneni_prihlasit(text), public.doplneni_moje(),
  public.doplneni_uloz(bigint, text), public.prehled_doplneni(), public.doplneni_schvalit(uuid) from public, anon;
grant execute on function public.doplneni_jmena() to anon, authenticated;
grant execute on function public.doplneni_prihlasit(text), public.doplneni_moje(), public.doplneni_uloz(bigint, text),
  public.prehled_doplneni(), public.doplneni_schvalit(uuid) to authenticated;
