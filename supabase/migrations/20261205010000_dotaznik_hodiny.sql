-- Dotazník pro holiče, 2. verze po hodinách (Keksa 5. 12. 2026) – ostrá verze s přihlášením e-mailem.
-- Stránka web/dotaznik-pro-holice-hodiny/. Holič se přihlásí e-mailem (odkaz bez hesla); podle e-mailu se najde jeho jméno
-- (potvrzený účet, kontakty, e-mail z 1. dotazníku) a stránka se předvyplní: rozhodnutí o nájmu (hodiny, fixní bloky),
-- „nemůžu“ a délky z 1. dotazníku, „chci“ podle rezervací z Reservanta za posledních 13 týdnů dat.
-- Odpovědi se ukládají do public.dotaznik_hodiny (každé odeslání nový řádek, platí poslední). Do tabulky se z webu
-- nedá číst ani psát (RLS bez pravidel), jen přes funkce níže. Admin a majitel si mohou stránku prohlédnout za kteréhokoli
-- holiče (p_jmeno), odeslat za něj nemohou.

create table public.dotaznik_hodiny (
  id bigint generated always as identity primary key,
  jmeno text not null,
  user_id uuid references auth.users (id) on delete set null,
  email text not null,
  odeslano timestamptz not null default now(),
  data jsonb not null check (jsonb_typeof(data) = 'object' and pg_column_size(data) < 20000)
);
create index dotaznik_hodiny_jmeno on public.dotaznik_hodiny (jmeno, odeslano desc);
alter table public.dotaznik_hodiny enable row level security;

-- jméno přihlášeného holiče podle e-mailu (null = e-mail neznáme)
create function public.hodiny_jmeno() returns text
language sql stable security definer set search_path = '' as $$
  select coalesce(
    (select u.jmeno from public.holic_ucet u where u.user_id = auth.uid() and u.stav = 'overeno'),
    (select k.jmeno from public.holic_kontakt k where k.email = lower(auth.jwt() ->> 'email')),
    (select d.jmeno from public.dotaznik_posledni d where lower(d.email) = lower(auth.jwt() ->> 'email') order by d.vytvoreno desc limit 1));
$$;

-- všechno, co stránka potřebuje k předvyplnění
create function public.hodiny_nacist(p_jmeno text default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_role text := analytika.moje_role();
  v_sprava boolean := coalesce(v_role in ('admin', 'majitel'), false);
  v_jmeno text; v_nahled boolean := false;
  v_h analytika.holic; v_d public.dotaznik_posledni; v_r analytika.v_najem_rozhodnuti_posledni;
  v_do date; v_rez jsonb; v_prov text; v_jmena jsonb;
begin
  if auth.uid() is null then return jsonb_build_object('stav', 'neprihlasen'); end if;
  if v_sprava then
    select coalesce(jsonb_agg(j order by j), '[]') into v_jmena from (
      select jmeno as j from public.holic_kontakt union select jmeno from public.dotaznik_posledni) x;
  end if;
  if p_jmeno is not null and v_sprava then v_jmeno := p_jmeno; v_nahled := true;
  else v_jmeno := public.hodiny_jmeno(); end if;
  if v_jmeno is null then
    return jsonb_build_object('stav', 'neznamy', 'email', lower(auth.jwt() ->> 'email'), 'jmena', v_jmena);
  end if;

  select h.* into v_h from analytika.holic h
   where upper(h.jmeno) = upper(v_jmeno)
      or exists (select 1 from analytika.holic_alias a where a.holic_id = h.id and upper(a.alias) = upper(v_jmeno))
   order by (upper(h.jmeno) = upper(v_jmeno)) desc, h.aktivni desc limit 1;
  if v_h.id is not null and not v_h.aktivni then
    return jsonb_build_object('stav', 'neaktivni', 'jmeno', v_jmeno, 'jmena', v_jmena);
  end if;
  select d.* into v_d from public.dotaznik_posledni d where upper(d.jmeno) = upper(v_jmeno) order by d.vytvoreno desc limit 1;
  select r.* into v_r from analytika.v_najem_rozhodnuti_posledni r where r.holic_id = v_h.id;

  -- provozovna: podle přiřazení holiče, jinak z 1. dotazníku
  select case hp.provozovna_id when 1 then 'OP' when 2 then 'ZV' end into v_prov
    from analytika.holic_provozovna hp
   where hp.holic_id = v_h.id and hp.provozovna_id in (1, 2) and coalesce(hp.plati_do, current_date) >= current_date
   order by hp.plati_od desc limit 1;

  -- Reservanto: podíl obsazených hodin Po–Pá 8–20 za posledních 13 týdnů dat, [den 0–4, hodina, podíl 0–1]
  select max(zacatek)::date into v_do from analytika.v_rezervace;
  select coalesce(jsonb_agg(jsonb_build_array(den, hod, podil) order by den, hod), '[]') into v_rez from (
    select extract(isodow from g)::int - 1 as den, extract(hour from g)::int as hod,
           round((sum(extract(epoch from (least(r.konec, g + interval '1 hour') - greatest(r.zacatek, g)))) / 3600.0 / 13)::numeric, 2) as podil
      from analytika.v_rezervace r,
           generate_series(date_trunc('hour', r.zacatek), r.konec - interval '1 second', interval '1 hour') g
     where r.holic_id = v_h.id and r.zacatek >= v_do - 90 and r.zacatek < v_do + 1
       and extract(isodow from g) between 1 and 5 and extract(hour from g) between 8 and 19
     group by 1, 2) x;

  return jsonb_build_object(
    'stav', 'ok', 'jmeno', v_jmeno, 'nahled', v_nahled, 'jmena', v_jmena,
    'jazyk', coalesce((select k.jazyk from public.holic_kontakt k where upper(k.jmeno) = upper(v_jmeno)), 'cs'),
    'provozovna', coalesce(v_prov, v_d.provozovna),
    'rozhodnuti', case when v_r.id is null then null else jsonb_build_object(
        'zpusob', v_r.zpusob, 'hodin_tyden', v_r.hodin_tyden, 'hodin_smeny_tyden', v_r.hodin_smeny_tyden,
        'plati_od', v_r.plati_od, 'kresla', coalesce(v_r.kresla, '[]'::jsonb)) end,
    'nemuzu', v_d.nemuzu, 'delka', v_d.delka, 'hodin_dotaznik', v_d.hodin,
    'reservanto', v_rez,
    'kresla', (select jsonb_agg(jsonb_build_array(k.kod, k.nazev, case k.provozovna_id when 1 then 'OP' else 'ZV' end) order by k.provozovna_id, k.poradi)
                 from analytika.kreslo k where k.aktivni and k.provozovna_id in (1, 2)),
    'posledni', (select jsonb_build_object('odeslano', o.odeslano, 'data', o.data)
                   from public.dotaznik_hodiny o where upper(o.jmeno) = upper(v_jmeno) order by o.odeslano desc limit 1));
end $$;

-- uložit odpovědi (každé odeslání nový řádek, platí poslední)
create function public.hodiny_odeslat(p_data jsonb) returns timestamptz
language plpgsql security definer set search_path = '' as $$
declare v_jmeno text; v_kdy timestamptz;
begin
  if auth.uid() is null then raise exception 'Nejdřív se přihlas.' using errcode = '42501'; end if;
  v_jmeno := public.hodiny_jmeno();
  if v_jmeno is null then raise exception 'Tenhle e-mail u nás nemáme.' using errcode = '42501'; end if;
  if p_data is null or jsonb_typeof(p_data) <> 'object' then raise exception 'Chybí odpovědi.'; end if;
  insert into public.dotaznik_hodiny (jmeno, user_id, email, data)
  values (v_jmeno, auth.uid(), lower(auth.jwt() ->> 'email'), p_data)
  returning odeslano into v_kdy;
  return v_kdy;
end $$;

-- admin a majitel: poslední odpověď každého holiče a kdo ještě neodpověděl
create function public.prehled_dotaznik_hodiny() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  return jsonb_build_object(
    'odpovedi', (select coalesce(jsonb_agg(jsonb_build_object('jmeno', x.jmeno, 'odeslano', x.odeslano, 'data', x.data) order by x.jmeno), '[]')
                   from (select distinct on (upper(o.jmeno)) o.jmeno, o.odeslano, o.data
                           from public.dotaznik_hodiny o order by upper(o.jmeno), o.odeslano desc) x),
    'bez_odpovedi', (select coalesce(jsonb_agg(k.jmeno order by k.jmeno), '[]') from public.holic_kontakt k
                      where not exists (select 1 from public.dotaznik_hodiny o where upper(o.jmeno) = upper(k.jmeno))));
end $$;

revoke all on function public.hodiny_jmeno(), public.hodiny_nacist(text), public.hodiny_odeslat(jsonb), public.prehled_dotaznik_hodiny() from public, anon, authenticated;
grant execute on function public.hodiny_nacist(text), public.hodiny_odeslat(jsonb), public.prehled_dotaznik_hodiny() to authenticated;
