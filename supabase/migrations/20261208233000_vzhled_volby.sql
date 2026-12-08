-- Přepínač, kdo vidí nový vzhled a nové části aplikace (Keksa 8. 12. 2026, připomínky k návrhu „rozšíření na všechny holiče“).
-- Dosud bylo ve webu napevno „jen Testovací holič (č. 47)“. Tři části, každá má režim: test = jen Testovací holič,
-- vybrani = holiči ze seznamu, vsichni = každý přihlášený. Mění jen admin (obrazovka Admin). Nic se nemaže.
--   vzhled    = úvodní stránka z dlaždic, Můj den, nápovědy, průvodce, kalendář v telefonu, správa z dlaždic
--   prijmy    = Příjmy z práce (Love)                      – platí jen tam, kde je zapnutý vzhled
--   zakaznici = E-maily zákazníkům a zrušení střihu        – platí jen tam, kde je zapnutý vzhled
create table if not exists aplikace.vzhled_volby (
  id boolean primary key default true check (id),
  data jsonb not null,
  kdo text,
  kdy timestamptz not null default now()
);
alter table aplikace.vzhled_volby enable row level security;
revoke all on aplikace.vzhled_volby from anon, authenticated;
insert into aplikace.vzhled_volby (id, data) values (true,
  '{"vzhled":{"rezim":"test","holici":[]},"prijmy":{"rezim":"test","holici":[]},"zakaznici":{"rezim":"test","holici":[]}}'::jsonb)
on conflict do nothing;
drop trigger if exists zz_log on aplikace.vzhled_volby;
create trigger zz_log after insert or update or delete on aplikace.vzhled_volby for each row execute function aplikace.log_spoust();

create or replace function aplikace.vzhled_data() returns jsonb language sql stable security definer set search_path to '' as $$
  select coalesce((select v.data from aplikace.vzhled_volby v), '{}'::jsonb) $$;
revoke all on function aplikace.vzhled_data() from public, anon, authenticated;

-- přihlášený: kdo jsem; nově i nastavení částí (web podle něj rozhodne, co ukázat)
create or replace function public.app_ja() returns jsonb language plpgsql stable security definer set search_path to '' as $function$
declare hid int; r text;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  r := analytika.moje_role(); hid := analytika.muj_holic();
  return jsonb_build_object('role', r, 'holic_id', hid,
    'jmeno', (select h.zobrazene from analytika.holic h where h.id = hid),
    'jazyk', (select h.jazyk from analytika.holic h where h.id = hid),
    'role_jmena', coalesce((select jsonb_object_agg(j.role, jsonb_build_object('kdo', j.jmeno, 'komu', coalesce(j.jmeno_komu, j.jmeno)))
                              from aplikace.role_jmeno j where nullif(btrim(j.jmeno), '') is not null), '{}'::jsonb),
    'log_prohlizeni', coalesce((select v.prohlizeni from aplikace.log_volby v), true),
    'log_zapis', coalesce((select v.zapisovat from aplikace.log_volby v), true),
    'casti', aplikace.vzhled_data());
end $function$;

-- admin: uloží nastavení částí (jen známé části a režimy, holiči musí existovat) a vrátí platný stav
create or replace function public.app_vzhled_volby(p_data jsonb) returns jsonb language plpgsql security definer set search_path to '' as $function$
declare k text; c jsonb; n jsonb := '{}'::jsonb; h jsonb;
begin
  if auth.uid() is null or analytika.moje_role() is distinct from 'admin' then raise exception 'Tohle nastavení mění jen admin.' using errcode = '42501'; end if;
  foreach k in array array['vzhled', 'prijmy', 'zakaznici'] loop
    c := p_data -> k;
    if c is null or (c ->> 'rezim') is null or (c ->> 'rezim') not in ('test', 'vybrani', 'vsichni') then raise exception 'Neplatné nastavení části %.', k; end if;
    h := coalesce((select jsonb_agg(distinct x::int) from jsonb_array_elements_text(case when jsonb_typeof(c -> 'holici') = 'array' then c -> 'holici' else '[]'::jsonb end) x
                    where x ~ '^[0-9]+$' and exists (select 1 from analytika.holic q where q.id = x::int)), '[]'::jsonb);
    if c ->> 'rezim' = 'vybrani' and jsonb_array_length(h) = 0 then raise exception 'U části % vyber aspoň jednoho holiče.', k; end if;
    n := n || jsonb_build_object(k, jsonb_build_object('rezim', c ->> 'rezim', 'holici', h));
  end loop;
  update aplikace.vzhled_volby set data = n, kdo = lower(auth.jwt() ->> 'email'), kdy = now() where id;
  return n;
end $function$;
revoke all on function public.app_vzhled_volby(jsonb) from public, anon;
grant execute on function public.app_vzhled_volby(jsonb) to authenticated;
