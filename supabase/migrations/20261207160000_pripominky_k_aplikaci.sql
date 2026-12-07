-- Připomínky k aplikaci (Keksa 7. 12. 2026): každý přihlášený uživatel s rolí může z úvodní obrazovky poslat připomínku,
-- psanou nebo nadiktovanou. Čte se zatím jen přímo v databázi (obrazovka na čtení není).
create table if not exists aplikace.pripominka (
  id         bigint generated always as identity primary key,
  vytvoreno  timestamptz not null default now(),
  holic_id   int references analytika.holic(id),
  role       text,
  email      text,
  obrazovka  text,                       -- odkud byla poslána, např. holic/domu
  jazyk      text,
  zpusob     text check (zpusob in ('text', 'hlas')),
  text       text not null check (length(btrim(text)) between 1 and 5000),
  vyrizeno   timestamptz,
  poznamka   text                        -- poznámka toho, kdo připomínku vyřizuje
);
comment on table aplikace.pripominka is 'Připomínky uživatelů k aplikaci; zapisuje public.app_pripominka().';
alter table aplikace.pripominka enable row level security;   -- bez politik: zápis jen přes funkci

create or replace function public.app_pripominka(p_text text, p_obrazovka text default null, p_jazyk text default null, p_zpusob text default 'text')
 returns bigint
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare r text; e text; t text := btrim(coalesce(p_text, '')); nid bigint;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  r := analytika.moje_role();
  if r is null then raise exception 'Připomínku může poslat jen uživatel aplikace.' using errcode = '42501'; end if;
  if t = '' then raise exception 'Připomínka je prázdná.'; end if;
  if length(t) > 5000 then raise exception 'Připomínka je moc dlouhá (nejvýš 5000 znaků).'; end if;
  e := lower(auth.jwt() ->> 'email');
  if (select count(*) from aplikace.pripominka p where p.email = e and p.vytvoreno > now() - interval '1 day') >= 30 then
    raise exception 'Dnes už je připomínek hodně. Zkus to prosím zítra.';
  end if;
  insert into aplikace.pripominka (holic_id, role, email, obrazovka, jazyk, zpusob, text)
  values (analytika.muj_holic(), r, e, left(p_obrazovka, 80), left(p_jazyk, 5), case when p_zpusob = 'hlas' then 'hlas' else 'text' end, t)
  returning id into nid;
  return nid;
end $function$;
revoke all on function public.app_pripominka(text, text, text, text) from public, anon;
grant execute on function public.app_pripominka(text, text, text, text) to authenticated;
