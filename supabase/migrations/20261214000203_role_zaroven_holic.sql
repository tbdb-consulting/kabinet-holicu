-- „Jsem zároveň holič“ u majitele a provozního (Keksa 14. 12. 2026). Výchozí ano = dosavadní chování (kdo má záznam holiče, stříhá).
-- Ne = účet se chová jen jako majitel / provozní: analytika.muj_holic() vrátí null, aplikace neukáže pohled holiče.
alter table analytika.opravneni add column if not exists je_holic boolean not null default true;

create or replace function analytika.muj_holic() returns integer language sql stable security definer set search_path to '' as $$
  select case when exists (select 1 from analytika.opravneni o where o.email = lower(auth.jwt() ->> 'email') and o.role in ('majitel', 'odpovedny') and not o.je_holic) then null
  else coalesce(
    (select o.holic_id from analytika.opravneni o where o.email = lower(auth.jwt() ->> 'email')),
    (select h.id from analytika.holic h where h.email = lower(auth.jwt() ->> 'email')),
    (select u.holic_id from public.holic_ucet u where u.user_id = auth.uid() and u.stav = 'overeno'),
    (select d.holic_id from public.dotaznik_posledni d where lower(d.email) = lower(auth.jwt() ->> 'email') order by d.vytvoreno desc limit 1)) end;
$$;

drop function if exists public.prehled_opravneni();
create function public.prehled_opravneni() returns table(email text, role text, firma text, poznamka text, vytvoreno timestamptz, je_holic boolean, ma_holice boolean)
language plpgsql stable security definer set search_path to '' as $$
#variable_conflict use_column
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  return query select o.email, o.role, f.nazev, o.poznamka, o.vytvoreno, o.je_holic,
    (o.holic_id is not null or exists (select 1 from analytika.holic h where h.email = o.email))
  from analytika.opravneni o left join analytika.firma f on f.id = o.firma_id
  where analytika.moje_role() = 'admin' or o.firma_id = aplikace.firma_ted()
  order by case o.role when 'admin' then 1 when 'majitel' then 2 when 'odpovedny' then 3 else 4 end, o.email;
end $$;
revoke all on function public.prehled_opravneni() from public, anon;
grant execute on function public.prehled_opravneni() to authenticated;

-- admin komukoli; majitel sobě a provozním své firmy
create or replace function public.prehled_opravneni_holic(p_email text, p_je_holic boolean) returns void
language plpgsql security definer set search_path to '' as $$
declare e text := lower(trim(p_email)); ja text := lower(auth.jwt() ->> 'email'); r analytika.opravneni; puv boolean;
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  if p_je_holic is null then raise exception 'Chybí volba ano / ne.'; end if;
  select * into r from analytika.opravneni o where o.email = e;
  if not found or r.role not in ('majitel', 'odpovedny') then raise exception 'Volba je jen u majitele a provozního.'; end if;
  if analytika.moje_role() <> 'admin' and not (e = ja or (r.role = 'odpovedny' and r.firma_id is not distinct from analytika.moje_firma())) then
    raise exception 'Tohle u tohohle účtu měnit nemůžeš.' using errcode = '42501'; end if;
  if p_je_holic and r.holic_id is null and not exists (select 1 from analytika.holic h where h.email = e) then
    raise exception 'K tomuhle účtu není mezi holiči nikdo se stejným e-mailem. Nejdřív ho založ mezi holiči.'; end if;
  puv := r.je_holic;
  if puv = p_je_holic then return; end if;
  update analytika.opravneni set je_holic = p_je_holic where email = e;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (ja, 'role_je_holic', r.id::text, to_jsonb(puv), to_jsonb(p_je_holic));
end $$;
revoke all on function public.prehled_opravneni_holic(text, boolean) from public, anon;
grant execute on function public.prehled_opravneni_holic(text, boolean) to authenticated;
