-- Druh střihu ve dvou krocích (schůzka 15. 12. 2026): pán / dáma / trainee, pod trainee znovu pán / dáma. Trainee je kategorie holiče v jeho nastavení.
-- Holič v kategorii trainee se nabízí jen pod volbou Trainee; ostatní holiči jen pod Pán / Dáma.
alter table analytika.holic add column if not exists trainee boolean not null default false;
comment on column analytika.holic.trainee is 'Holič je v kategorii trainee – zákazník ho najde jen pod volbou Trainee.';
alter table aplikace.rezervace_strihu add column if not exists trainee boolean not null default false;

do $$
declare d text; n text;
begin
  -- objednání: p_druh smí být i trainee_pansky / trainee_damsky
  d := pg_get_functiondef('public.strih_objednej(integer, timestamp, text, text, text, boolean, integer, text, text, text, text, boolean, text)'::regprocedure);
  n := replace(d, $q$pj text := btrim(coalesce(p_prijmeni, ''));
begin$q$, $q$pj text := btrim(coalesce(p_prijmeni, '')); tr boolean := false;
begin
  if druh like 'trainee\_%' then tr := true; druh := substr(druh, 9); end if;$q$);
  if n = d then raise exception 'strih_objednej 1'; end if;
  d := n; n := replace(d, $q$       and case when druh = 'damsky' then h.strih_damsky else h.strih_pansky end
       and exists (select 1 from analytika.provozovna pp$q$, $q$       and case when druh = 'damsky' then h.strih_damsky else h.strih_pansky end and h.trainee = tr
       and exists (select 1 from analytika.provozovna pp$q$);
  if n = d then raise exception 'strih_objednej 2'; end if;
  d := n; n := replace(d, $q$where h.id = hid and case when druh = 'damsky' then h.strih_damsky else h.strih_pansky end) then$q$, $q$where h.id = hid and case when druh = 'damsky' then h.strih_damsky else h.strih_pansky end and h.trainee = tr) then$q$);
  if n = d then raise exception 'strih_objednej 3'; end if;
  d := n; n := replace(d, $q$zakaznik_id, puvod, bez_preference, druh, poznamka)
    values (hid, p_z, p_z + interval '1 hour', z.jmeno, p_sluzba, zk, z.id, 'zakaznik', bez, druh, pozn)$q$, $q$zakaznik_id, puvod, bez_preference, druh, poznamka, trainee)
    values (hid, p_z, p_z + interval '1 hour', z.jmeno, p_sluzba, zk, z.id, 'zakaznik', bez, druh, pozn, tr)$q$);
  if n = d then raise exception 'strih_objednej 4'; end if;
  execute n;

  d := pg_get_functiondef('public.strih_objednani(boolean, text)'::regprocedure);
  n := replace(d, $q$'damsky', h.strih_damsky, 'volne'$q$, $q$'damsky', h.strih_damsky, 'trainee', h.trainee, 'volne'$q$);
  if n = d then raise exception 'strih_objednani'; end if;
  execute n;

  -- poslat na kolegu: jen ve stejné kategorii
  d := pg_get_functiondef('aplikace.strih_kolegove(bigint, integer)'::regprocedure);
  n := replace(d, $q$and case when r.druh = 'damsky' then h.strih_damsky else h.strih_pansky end$q$, $q$and case when r.druh = 'damsky' then h.strih_damsky else h.strih_pansky end and h.trainee = r.trainee$q$);
  if n = d then raise exception 'strih_kolegove'; end if;
  execute n;

  d := pg_get_functiondef('public.app_strih_volby(boolean, boolean, jsonb)'::regprocedure);
  n := replace(d, $q$'damsky', (select h.strih_damsky from analytika.holic h where h.id = hid),$q$, $q$'damsky', (select h.strih_damsky from analytika.holic h where h.id = hid), 'trainee', (select h.trainee from analytika.holic h where h.id = hid),$q$);
  if n = d then raise exception 'app_strih_volby'; end if;
  execute n;

  d := pg_get_functiondef('public.app_moje_strihy'::regproc);
  n := replace(d, $q$'druh', r.druh, 'poznamka'$q$, $q$'druh', r.druh, 'trainee', r.trainee, 'poznamka'$q$);
  if n = d then raise exception 'app_moje_strihy'; end if;
  execute n;
end $$;

-- Kategorii trainee si holič přepíná sám (Moje nastavení); app_strih_profil zůstává beze změny.
create or replace function public.app_strih_trainee(p_trainee boolean)
returns void language plpgsql security definer set search_path to '' as $function$
declare hid int; h analytika.holic;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  hid := analytika.muj_holic();
  select * into h from analytika.holic x where x.id = hid and x.aktivni;
  if h.id is null then raise exception 'Tohle nastavení je jen pro holiče.' using errcode = '42501'; end if;
  if p_trainee is null or p_trainee = h.trainee then return; end if;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po, firma_id) values (aplikace.kdo(), 'holic_profil', hid::text,
    jsonb_build_object('trainee', h.trainee), jsonb_build_object('trainee', p_trainee), h.firma_id);
  update analytika.holic set trainee = p_trainee where id = hid;
end $function$;
revoke all on function public.app_strih_trainee(boolean) from public, anon;
grant execute on function public.app_strih_trainee(boolean) to authenticated;
