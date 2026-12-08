-- E-mail o nové zprávě (část C, dohodnuto 7. 12. 2026: jen podle nastavení příjemce, výchozí vypnuto; Keksa 8. 12. 2026 „pusť se do toho“).
-- Tahle migrace staví nastavení a frontu. Samotné odeslání (kdo e-mail fyzicky pošle) se připojí zvlášť – čte frontu přes
-- aplikace.email_davka() a výsledek zapisuje přes aplikace.email_vysledek(). Dokud odesílač není, fronta jen čeká.
-- V e-mailu nikdy není text zprávy: jen kolik je nových zpráv a od koho. Nic se nemaže.

create table if not exists aplikace.zprava_volby (
  email text primary key,
  posilat_email boolean not null default false,
  kdy timestamptz not null default now()
);
alter table aplikace.zprava_volby enable row level security;
revoke all on aplikace.zprava_volby from anon, authenticated;
drop trigger if exists zz_log on aplikace.zprava_volby;
create trigger zz_log after insert or update or delete on aplikace.zprava_volby for each row execute function aplikace.log_spoust();

create table if not exists aplikace.zprava_email (
  id bigint generated always as identity primary key,
  zprava_id bigint not null references aplikace.zprava (id),
  email text not null,
  kdy timestamptz not null default now(),
  stav text not null default 'ceka' check (stav in ('ceka', 'odeslano', 'preskoceno', 'chyba')),
  vyrizeno timestamptz,
  pokusu int not null default 0,
  chyba text,
  unique (zprava_id, email)
);
create index if not exists zprava_email_ceka on aplikace.zprava_email (email) where stav = 'ceka';
alter table aplikace.zprava_email enable row level security;
revoke all on aplikace.zprava_email from anon, authenticated;

-- po uložení zprávy: do fronty jen příjemci, kteří si e-mail zapnuli (odesílatel nikdy)
create or replace function aplikace.zprava_do_fronty() returns trigger language plpgsql security definer set search_path to '' as $function$
begin
  insert into aplikace.zprava_email (zprava_id, email)
  select new.id, p.email from (
    select lower(h.email) as email from analytika.holic h where new.cil = 'holic' and h.id = new.komu_holic_id and h.aktivni
    union
    select lower(h.email) from analytika.holic h where new.cil = 'vsichni' and h.aktivni
    union
    select lower(o.email) from analytika.opravneni o where new.cil = 'sprava' and o.role in ('admin', 'majitel', 'odpovedny')
  ) p join aplikace.zprava_volby v on v.email = p.email and v.posilat_email
  where p.email is not null and p.email <> lower(new.od_email)
  on conflict do nothing;
  return new;
end $function$;
drop trigger if exists zprava_fronta on aplikace.zprava;
create trigger zprava_fronta after insert on aplikace.zprava for each row execute function aplikace.zprava_do_fronty();

-- přihlášený: zjistí (p_posilat = null) nebo nastaví, jestli chce e-mail o nové zprávě
create or replace function public.app_zpravy_email(p_posilat boolean default null) returns boolean language plpgsql security definer set search_path to '' as $function$
declare e text := lower(auth.jwt() ->> 'email');
begin
  if auth.uid() is null or analytika.moje_role() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  if p_posilat is not null then
    insert into aplikace.zprava_volby (email, posilat_email) values (e, p_posilat)
    on conflict (email) do update set posilat_email = excluded.posilat_email, kdy = now();
    -- po vypnutí se čekající e-maily už neposílají
    if not p_posilat then update aplikace.zprava_email set stav = 'preskoceno', vyrizeno = now() where email = e and stav = 'ceka'; end if;
  end if;
  return coalesce((select v.posilat_email from aplikace.zprava_volby v where v.email = e), false);
end $function$;
revoke all on function public.app_zpravy_email(boolean) from public, anon;
grant execute on function public.app_zpravy_email(boolean) to authenticated;

-- pro odesílač: dávka e-mailů k odeslání. Jeden e-mail na příjemce (víc zpráv se spojí), zpráva musí čekat aspoň p_cekat –
-- kdo si ji mezitím v aplikaci přečetl, e-mail nedostane. Vrací [{email, jazyk, n, od: [jména], ids: [čísla řádků fronty]}].
create or replace function aplikace.email_davka(p_max int default 50, p_cekat interval default interval '2 minutes') returns jsonb language plpgsql security definer set search_path to '' as $function$
declare v jsonb;
begin
  -- přečtené mezitím v aplikaci nebo vypnuté nastavení: přeskočit
  update aplikace.zprava_email f set stav = 'preskoceno', vyrizeno = now()
   where f.stav = 'ceka'
     and (exists (select 1 from aplikace.zprava z join aplikace.zprava_cteni c on c.email = f.email where z.id = f.zprava_id and c.precteno >= z.kdy)
       or not exists (select 1 from aplikace.zprava_volby w where w.email = f.email and w.posilat_email));
  select coalesce(jsonb_agg(to_jsonb(q)), '[]'::jsonb) into v from (
    select f.email, coalesce((select h.jazyk from analytika.holic h where lower(h.email) = f.email limit 1), 'cs') as jazyk,
           count(*) as n, jsonb_agg(f.id order by f.id) as ids,
           (select jsonb_agg(distinct coalesce(h.zobrazene, (select j.jmeno from aplikace.role_jmeno j where j.role = z.od_role and nullif(btrim(j.jmeno), '') is not null), z.od_role))
              from aplikace.zprava_email g join aplikace.zprava z on z.id = g.zprava_id left join analytika.holic h on h.id = z.od_holic_id
             where g.email = f.email and g.stav = 'ceka' and g.kdy <= now() - p_cekat and g.pokusu < 5) as od
      from aplikace.zprava_email f
     where f.stav = 'ceka' and f.kdy <= now() - p_cekat and f.pokusu < 5
     group by f.email order by min(f.id) limit greatest(1, least(coalesce(p_max, 50), 200))) q;
  return v;
end $function$;
revoke all on function aplikace.email_davka(int, interval) from public, anon, authenticated;

-- pro odesílač: výsledek odeslání. Úspěch = odesláno; neúspěch = další pokus příště, po pátém pokusu stav „chyba“.
create or replace function aplikace.email_vysledek(p_ids bigint[], p_ok boolean, p_chyba text default null) returns void language plpgsql security definer set search_path to '' as $function$
begin
  if p_ok then
    update aplikace.zprava_email set stav = 'odeslano', vyrizeno = now(), pokusu = pokusu + 1, chyba = null where id = any(p_ids) and stav = 'ceka';
  else
    update aplikace.zprava_email set pokusu = pokusu + 1, chyba = left(coalesce(p_chyba, ''), 300),
           stav = case when pokusu + 1 >= 5 then 'chyba' else 'ceka' end, vyrizeno = case when pokusu + 1 >= 5 then now() end
     where id = any(p_ids) and stav = 'ceka';
  end if;
end $function$;
revoke all on function aplikace.email_vysledek(bigint[], boolean, text) from public, anon, authenticated;
