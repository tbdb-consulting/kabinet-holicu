-- K1b (Keksa 5. 12. 2026, cílový model entit): funkce čtou holiče podle čísla a údaje z analytika.holic.
-- Výstupy funkcí se nemění (web zůstává, jak je). Staré tabulky se zatím neruší.
-- Zkušební záznam „Zkouška“ nemá číslo holiče, proto u dotazníků zůstává náhradní hledání podle jména (jen když číslo chybí).

-- 1) nové řádky dostanou číslo holiče samy
create or replace function analytika.dopln_holic_id() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.holic_id is null then new.holic_id := analytika.holic_podle_jmena(new.jmeno); end if;
  return new;
end $$;

create or replace function analytika.osoba_do_holice() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.holic_id is null then new.holic_id := analytika.holic_podle_jmena(new.jmeno); end if;
  if new.holic_id is not null then
    update analytika.holic h
       set prednost = case when new.data->>'tom' ~ '^[0-9]+$' then least(3, (new.data->>'tom')::int) else 0 end
     where h.id = new.holic_id;
  end if;
  return new;
end $$;

drop trigger if exists holic_id_dopln on public.dotaznik_odpoved;
create trigger holic_id_dopln before insert on public.dotaznik_odpoved for each row execute function analytika.dopln_holic_id();
drop trigger if exists holic_id_dopln on public.dotaznik_hodiny;
create trigger holic_id_dopln before insert on public.dotaznik_hodiny for each row execute function analytika.dopln_holic_id();
drop trigger if exists holic_id_dopln on public.holic_kontakt;
create trigger holic_id_dopln before insert on public.holic_kontakt for each row execute function analytika.dopln_holic_id();
drop trigger if exists holic_id_dopln on public.holic_ucet;
create trigger holic_id_dopln before insert or update of jmeno on public.holic_ucet for each row execute function analytika.dopln_holic_id();
drop trigger if exists holic_id_dopln on public.doplneni_otazka;
create trigger holic_id_dopln before insert on public.doplneni_otazka for each row execute function analytika.dopln_holic_id();
drop trigger if exists holic_id_dopln on public.doplneni_souhrn;
create trigger holic_id_dopln before insert on public.doplneni_souhrn for each row execute function analytika.dopln_holic_id();
drop trigger if exists osoba_do_holice on aplikace.osoba;
create trigger osoba_do_holice before insert or update on aplikace.osoba for each row execute function analytika.osoba_do_holice();

-- 2) poslední odpověď 1. dotazníku nese číslo holiče
create or replace view public.dotaznik_posledni as
 select distinct on ((lower(jmeno))) id, vytvoreno, jmeno, provozovna, hodin, prani, poznamka, delka, prani3, smen, odhad_volno, hodin_3m,
    sloty_stav, sloty, dalsi, nemuzu, blok, prani_blok, hodin_prumer, sloty_rez, najem, email, telefon, poznamky, cele_jmeno, bloky, holic_id
   from public.dotaznik_odpoved
  order by (lower(jmeno)), vytvoreno desc;

-- 3) kdo je přihlášený holič
create or replace function analytika.muj_holic() returns int
language sql stable security definer set search_path = '' as $$
  select coalesce(
    (select u.holic_id from public.holic_ucet u where u.user_id = auth.uid() and u.stav = 'overeno'),
    (select h.id from analytika.holic h where h.email = lower(auth.jwt() ->> 'email')),
    (select d.holic_id from public.dotaznik_posledni d where lower(d.email) = lower(auth.jwt() ->> 'email') order by d.vytvoreno desc limit 1));
$$;

create or replace function public.hodiny_jmeno() returns text
language sql stable security definer set search_path = '' as $$
  select coalesce(
    (select h.zobrazene from analytika.holic h where h.id = analytika.muj_holic()),
    (select u.jmeno from public.holic_ucet u where u.user_id = auth.uid() and u.stav = 'overeno'),
    (select k.jmeno from public.holic_kontakt k where k.holic_id is null and k.email = lower(auth.jwt() ->> 'email')),
    (select d.jmeno from public.dotaznik_posledni d where d.holic_id is null and lower(d.email) = lower(auth.jwt() ->> 'email') order by d.vytvoreno desc limit 1));
$$;

-- 4) dotazník po hodinách
create or replace function public.hodiny_nacist(p_jmeno text default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_role text := analytika.moje_role();
  v_sprava boolean := coalesce(v_role in ('admin', 'majitel'), false);
  v_jmeno text; v_nahled boolean := false; v_hid int;
  v_h analytika.holic; v_d public.dotaznik_posledni; v_r analytika.v_najem_rozhodnuti_posledni;
  v_do date; v_rez jsonb; v_prov text; v_jmena jsonb;
begin
  if auth.uid() is null then return jsonb_build_object('stav', 'neprihlasen'); end if;
  if v_sprava then
    select coalesce(jsonb_agg(j order by j), '[]') into v_jmena from (
      select h.zobrazene as j from analytika.holic h where h.aktivni
      union select k.jmeno from public.holic_kontakt k where k.holic_id is null
      union select d.jmeno from public.dotaznik_posledni d where d.holic_id is null) x;
  end if;
  if p_jmeno is not null and v_sprava then
    v_jmeno := p_jmeno; v_nahled := true; v_hid := analytika.holic_podle_jmena(p_jmeno);
  else
    v_jmeno := public.hodiny_jmeno(); v_hid := analytika.muj_holic();
  end if;
  if v_jmeno is null then
    return jsonb_build_object('stav', 'neznamy', 'email', lower(auth.jwt() ->> 'email'), 'jmena', v_jmena);
  end if;

  select h.* into v_h from analytika.holic h where h.id = v_hid;
  if v_h.id is not null and not v_h.aktivni then
    return jsonb_build_object('stav', 'neaktivni', 'jmeno', v_jmeno, 'jmena', v_jmena);
  end if;
  select d.* into v_d from public.dotaznik_posledni d
   where (v_h.id is not null and d.holic_id = v_h.id) or (v_h.id is null and d.holic_id is null and upper(d.jmeno) = upper(v_jmeno))
   order by d.vytvoreno desc limit 1;
  select r.* into v_r from analytika.v_najem_rozhodnuti_posledni r where r.holic_id = v_h.id;
  v_prov := case v_h.provozovna_id when 1 then 'OP' when 2 then 'ZV' end;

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
    'jazyk', coalesce(v_h.jazyk, (select k.jazyk from public.holic_kontakt k where k.holic_id is null and upper(k.jmeno) = upper(v_jmeno)), 'cs'),
    'provozovna', coalesce(v_prov, v_d.provozovna),
    'rozhodnuti', case when v_r.id is null then null else jsonb_build_object(
        'zpusob', v_r.zpusob, 'hodin_tyden', v_r.hodin_tyden, 'hodin_smeny_tyden', v_r.hodin_smeny_tyden,
        'plati_od', v_r.plati_od, 'kresla', coalesce(v_r.kresla, '[]'::jsonb)) end,
    'nemuzu', v_d.nemuzu, 'delka', v_d.delka, 'hodin_dotaznik', v_d.hodin,
    'reservanto', v_rez,
    'kresla', (select jsonb_agg(jsonb_build_array(k.kod, k.nazev, case k.provozovna_id when 1 then 'OP' else 'ZV' end) order by k.provozovna_id, k.poradi)
                 from analytika.kreslo k where k.aktivni and k.provozovna_id in (1, 2)),
    'posledni', (select jsonb_build_object('odeslano', o.odeslano, 'data', o.data)
                   from public.dotaznik_hodiny o
                  where (v_h.id is not null and o.holic_id = v_h.id) or (v_h.id is null and o.holic_id is null and upper(o.jmeno) = upper(v_jmeno))
                  order by o.odeslano desc limit 1));
end $$;

create or replace function public.hodiny_odeslat(p_data jsonb) returns timestamptz
language plpgsql security definer set search_path = '' as $$
declare v_jmeno text; v_kdy timestamptz;
begin
  if auth.uid() is null then raise exception 'Nejdřív se přihlas.' using errcode = '42501'; end if;
  v_jmeno := public.hodiny_jmeno();
  if v_jmeno is null then raise exception 'Tenhle e-mail u nás nemáme.' using errcode = '42501'; end if;
  if p_data is null or jsonb_typeof(p_data) <> 'object' then raise exception 'Chybí odpovědi.'; end if;
  insert into public.dotaznik_hodiny (jmeno, holic_id, user_id, email, data)
  values (v_jmeno, analytika.muj_holic(), auth.uid(), lower(auth.jwt() ->> 'email'), p_data)
  returning odeslano into v_kdy;
  return v_kdy;
end $$;

-- 5) vstupy Simulace
create or replace function public.app_simulace_vstupy() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_do date; v_od date;
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  select max(zacatek)::date into v_do from analytika.v_rezervace;
  v_od := (date_trunc('month', v_do) - interval '2 months')::date;
  v_do := (date_trunc('month', v_do) + interval '1 month')::date;
  return jsonb_build_object(
    'kdy', now(), 'rez_od', v_od, 'rez_do', v_do - 1,
    'kresla', (select jsonb_agg(jsonb_build_array(k.kod, k.nazev, case k.provozovna_id when 1 then 'OP' else 'ZV' end) order by k.provozovna_id, k.poradi)
                 from analytika.kreslo k where k.aktivni and k.provozovna_id in (1, 2)),
    'holici', (select coalesce(jsonb_agg(x.o order by x.jmeno), '[]') from (
      select h.zobrazene as jmeno, jsonb_build_object(
        'jmeno', h.zobrazene,
        'provozovna', coalesce(d.provozovna, case h.provozovna_id when 1 then 'OP' when 2 then 'ZV' end),
        'zpusob', r.zpusob, 'hodin_tyden', r.hodin_tyden, 'hodin_smeny_tyden', r.hodin_smeny_tyden, 'plati_od', r.plati_od,
        'kresla', coalesce(r.kresla, '[]'::jsonb),
        'v1', case when d.id is null then null else jsonb_build_object('nemuzu', d.nemuzu, 'delka', d.delka, 'poradi', d.bloky -> 'poradi', 'kdy', d.vytvoreno) end,
        'v2', (select jsonb_build_object('kdy', o.odeslano, 'data', o.data) from public.dotaznik_hodiny o
                where o.holic_id = h.id order by o.odeslano desc limit 1),
        'rez', (select coalesce(jsonb_agg(jsonb_build_array(q.den, q.hod, q.hodin) order by q.den, q.hod), '[]') from (
            select extract(isodow from g)::int - 1 as den, extract(hour from g)::int as hod,
                   round((sum(extract(epoch from (least(z.konec, g + interval '1 hour') - greatest(z.zacatek, g)))) / 3600.0)::numeric, 1) as hodin
              from analytika.v_rezervace z,
                   generate_series(date_trunc('hour', z.zacatek), z.konec - interval '1 second', interval '1 hour') g
             where z.holic_id = h.id and z.zacatek >= v_od and z.zacatek < v_do
               and extract(isodow from g) between 1 and 5 and extract(hour from g) between 8 and 19
             group by 1, 2) q)) as o
      from analytika.v_najem_rozhodnuti_posledni r
      join analytika.holic h on h.id = r.holic_id and h.aktivni
      left join lateral (select dd.* from public.dotaznik_posledni dd where dd.holic_id = h.id order by dd.vytvoreno desc limit 1) d on true) x));
end $$;

-- 6) Přehledy
create or replace function public.prehled_dotaznik_hodiny() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  return jsonb_build_object(
    'kdy', now(),
    'odpovedi', (select coalesce(jsonb_agg(jsonb_build_object('jmeno', x.jmeno, 'odeslano', x.odeslano, 'data', x.data,
                          'pocet', (select count(*) from public.dotaznik_hodiny c where coalesce(c.holic_id::text, upper(c.jmeno)) = x.klic)) order by x.jmeno), '[]')
                   from (select distinct on (coalesce(o.holic_id::text, upper(o.jmeno))) coalesce(o.holic_id::text, upper(o.jmeno)) as klic,
                                coalesce(h.zobrazene, o.jmeno) as jmeno, o.odeslano, o.data
                           from public.dotaznik_hodiny o left join analytika.holic h on h.id = o.holic_id
                          order by coalesce(o.holic_id::text, upper(o.jmeno)), o.odeslano desc) x),
    'holici', (select coalesce(jsonb_agg(jsonb_build_object(
                   'jmeno', h.zobrazene, 'zpusob', r.zpusob, 'hodin_tyden', r.hodin_tyden,
                   'hodin_smeny_tyden', r.hodin_smeny_tyden, 'kresla', coalesce(r.kresla, '[]'::jsonb),
                   'ma_email', h.email is not null)
                 order by h.zobrazene), '[]')
                 from analytika.v_najem_rozhodnuti_posledni r
                 join analytika.holic h on h.id = r.holic_id and h.aktivni));
end $$;

create or replace function public.prehled_kontrola_fixu() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  return jsonb_build_object(
    'kdy', now(),
    'rozhodnuti', (select coalesce(jsonb_agg(jsonb_build_object(
                     'jmeno', h.zobrazene, 'zpusob', r.zpusob, 'hodin_tyden', r.hodin_tyden,
                     'hodin_smeny_tyden', r.hodin_smeny_tyden, 'plati_od', r.plati_od, 'kresla', coalesce(r.kresla, '[]'::jsonb))
                   order by h.zobrazene), '[]')
                   from analytika.v_najem_rozhodnuti_posledni r
                   join analytika.holic h on h.id = r.holic_id and h.aktivni),
    'osoby', (select coalesce(jsonb_agg(jsonb_build_object('jmeno', o.jmeno, 'pevne', o.data->'pevne') order by o.jmeno), '[]')
                from aplikace.osoba o where jsonb_typeof(o.data->'pevne') = 'array' and jsonb_array_length(o.data->'pevne') > 0),
    'kresla', (select coalesce(jsonb_agg(jsonb_build_object('plati_od', n.plati_od, 'kod', k->>'kod', 'rezim', k->>'rezim', 'holic', k->>'holic', 'cas', k->'cas')
                 order by n.plati_od, k->>'kod'), '[]')
                 from aplikace.nastaveni n cross join lateral jsonb_array_elements(coalesce(n.data->'kresla', '[]'::jsonb)) k
                where k->>'rezim' = 'vyhradni' or coalesce(k->>'holic', '') <> ''),
    'tydny', (select coalesce(jsonb_agg(jsonb_build_object('od', t.od, 'stav', t.stav, 'smeny', t.smeny) order by t.od), '[]')
                from aplikace.tyden t where t.stav <> 'navrh' and jsonb_typeof(t.smeny) = 'array' and t.od >= current_date - 7));
end $$;

create or replace function public.prehled_holici_aliasy() returns table(alias text, holic text, provozovna text)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform analytika.over_pristup();
  return query
  select upper(a.alias), h.jmeno, p.nazev
  from analytika.holic_alias a join analytika.holic h on h.id = a.holic_id
  left join analytika.provozovna p on p.id = h.provozovna_id
  order by 1;
end $$;

create or replace function public.prehled_rozvrh(p_od date, p_do date) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v jsonb;
begin
  perform analytika.over_pristup(array['admin', 'majitel', 'odpovedny']);
  if p_do < p_od or p_do - p_od > 62 then
    raise exception 'Rozvrh jde zobrazit nejvýš za 2 měsíce.';
  end if;
  select jsonb_build_object(
    'kresla', (select coalesce(jsonb_agg(jsonb_build_object('provozovna', p.nazev, 'kresel',
                 (select k.kresel from analytika.kapacita k where k.provozovna_id = p.id
                   and (k.plati_do is null or k.plati_do >= current_date) order by k.plati_od desc limit 1)) order by p.id), '[]')
               from analytika.provozovna p join analytika.firma f on f.id = p.firma_id
               where f.nazev = 'Kabinet holičů'),
    'data_od', (select min(o.zacatek) from analytika.reservanto_obsazenost o),
    'data_do', (select max(o.zacatek) from analytika.reservanto_obsazenost o),
    'radky', (select coalesce(jsonb_agg(jsonb_build_object(
                 'z', to_char(o.zacatek, 'YYYY-MM-DD"T"HH24:MI'),
                 'h', coalesce(h.jmeno, o.holic_zdroj),
                 'p', pr.nazev,
                 'k', case when analytika.moje_role() in ('admin', 'majitel') then o.zakaznik end) order by o.zacatek, coalesce(h.jmeno, o.holic_zdroj)), '[]')
              from analytika.reservanto_obsazenost o
              left join analytika.holic_alias a on upper(a.alias) = o.holic_zdroj
              left join analytika.holic h on h.id = a.holic_id
              left join analytika.provozovna pr on pr.id = h.provozovna_id
              where o.zacatek >= p_od and o.zacatek < p_do + 1))
  into v;
  return v;
end $$;

-- 7) doplňující otázky
create or replace function public.doplneni_jmena() returns table(jmeno text)
language sql stable security definer set search_path = '' as $$
  select h.zobrazene from analytika.holic h
  where exists (select 1 from public.doplneni_otazka o where o.holic_id = h.id)
     or exists (select 1 from public.doplneni_souhrn s where s.holic_id = h.id)
  order by h.zobrazene;
$$;

create or replace function public.doplneni_moje() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_u public.holic_ucet;
begin
  if auth.uid() is null then return jsonb_build_object('stav', 'neprihlasen'); end if;
  select * into v_u from public.holic_ucet where user_id = auth.uid();
  if not found then return jsonb_build_object('stav', 'zadny'); end if;
  if v_u.stav <> 'overeno' then return jsonb_build_object('stav', v_u.stav, 'jmeno', v_u.jmeno); end if;
  return jsonb_build_object(
    'stav', 'overeno', 'jmeno', v_u.jmeno,
    'jazyk', coalesce((select h.jazyk from analytika.holic h where h.id = v_u.holic_id),
                      (select k.jazyk from public.holic_kontakt k where v_u.holic_id is null and k.jmeno = v_u.jmeno)),
    'souhrn', (select s.radky from public.doplneni_souhrn s
                where (v_u.holic_id is not null and s.holic_id = v_u.holic_id) or (v_u.holic_id is null and s.holic_id is null and s.jmeno = v_u.jmeno) limit 1),
    'otazky', (select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'text', o.text, 'odpoved', a.odpoved, 'upraveno', a.upraveno) order by o.poradi), '[]')
               from public.doplneni_otazka o left join public.doplneni_odpoved a on a.otazka_id = o.id
               where (v_u.holic_id is not null and o.holic_id = v_u.holic_id) or (v_u.holic_id is null and o.holic_id is null and o.jmeno = v_u.jmeno)));
end $$;

create or replace function public.doplneni_prihlasit(p_jmeno text) returns text
language plpgsql security definer set search_path = '' as $$
declare v_email text := lower(auth.jwt() ->> 'email'); v_hid int := analytika.holic_podle_jmena(p_jmeno); v_znamy text; v_stav text;
begin
  if auth.uid() is null then raise exception 'Nejdřív se přihlas.' using errcode = '42501'; end if;
  if v_hid is not null then
    select coalesce(h.email, '') into v_znamy from analytika.holic h where h.id = v_hid;
  else
    select coalesce(k.email, '') into v_znamy from public.holic_kontakt k where k.holic_id is null and k.jmeno = p_jmeno;
    if not found then raise exception 'Neznámé jméno.'; end if;
  end if;
  v_stav := case when v_znamy = v_email then 'overeno' else 'ceka' end;
  insert into public.holic_ucet (user_id, jmeno, holic_id, email, stav) values (auth.uid(), p_jmeno, v_hid, v_email, v_stav)
  on conflict (user_id) do update set
    jmeno = excluded.jmeno, holic_id = excluded.holic_id, email = excluded.email,
    stav = case when public.holic_ucet.stav = 'overeno' and public.holic_ucet.jmeno = excluded.jmeno then 'overeno' else excluded.stav end
  returning stav into v_stav;
  return v_stav;
end $$;

create or replace function public.doplneni_uloz(p_otazka bigint, p_odpoved text) returns void
language plpgsql security definer set search_path = '' as $$
declare v_u public.holic_ucet;
begin
  select * into v_u from public.holic_ucet where user_id = auth.uid() and stav = 'overeno';
  if not found then raise exception 'Účet zatím není potvrzený.' using errcode = '42501'; end if;
  if not exists (select 1 from public.doplneni_otazka o where o.id = p_otazka
                  and ((v_u.holic_id is not null and o.holic_id = v_u.holic_id) or (v_u.holic_id is null and o.holic_id is null and o.jmeno = v_u.jmeno))) then
    raise exception 'Tahle otázka není tvoje.' using errcode = '42501';
  end if;
  if coalesce(btrim(p_odpoved), '') = '' then
    delete from public.doplneni_odpoved where otazka_id = p_otazka;
  else
    insert into public.doplneni_odpoved (otazka_id, user_id, odpoved) values (p_otazka, auth.uid(), left(btrim(p_odpoved), 4000))
    on conflict (otazka_id) do update set odpoved = excluded.odpoved, user_id = excluded.user_id, upraveno = now();
  end if;
end $$;
