-- Dokončení procesů, které končily naprázdno (Keksa 11. 12. 2026):
-- 1) holič dostane zprávu do Zpráv, když si kolega převezme jeho nabídnuté křeslo,
-- 2) holič dostane zprávu, když si zákazník potvrdí termín z nabídky,
-- 3) admin může na dotaz k aplikaci odpovědět; odpověď přijde holiči do Zpráv.
-- Zprávy od aplikace mají od_role = 'aplikace' a e-mailem se neposílají.

create or replace function aplikace.oznam_holici(p_holic int, p_text text)
returns void language plpgsql security definer set search_path to '' as $$
begin
  if p_holic is null or btrim(coalesce(p_text, '')) = '' then return; end if;
  if not exists (select 1 from analytika.holic h where h.id = p_holic and h.aktivni) then return; end if;
  insert into aplikace.zprava (od_email, od_holic_id, od_role, cil, komu_holic_id, text, email, firma_id)
  values ('aplikace', null, 'aplikace', 'holic', p_holic, left(btrim(p_text), 2000), false, aplikace.firma_holice(p_holic));
end $$;
revoke all on function aplikace.oznam_holici(int, text) from public, anon, authenticated;

-- 1) převzetí nabídnutého křesla
do $$
declare d text; n text; stare text := '    values (''prevzato'', s.tyden_od, s.kreslo_id, s.den, a, b, s.holic_id, ja, s.druh = ''fix'');';
begin
  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace where ns.nspname = 'public' and p.proname = 'app_prevezmi';
  if position('oznam_holici' in d) > 0 then return; end if;
  if position(stare in d) = 0 then raise exception 'app_prevezmi: místo pro oznámení nenalezeno'; end if;
  n := replace(d, stare, stare || E'\n  perform aplikace.oznam_holici(s.holic_id, ''Tvoje nabídnuté křeslo je převzaté: '' || aplikace.termin_text((s.tyden_od + s.den)::timestamp + make_interval(hours => a)) || ''–'' || b || '':00, křeslo '' || coalesce((select k.kod from analytika.kreslo k where k.id = s.kreslo_id), ''?'') || ''. Převzal(a) ho '' || coalesce((select h.zobrazene from analytika.holic h where h.id = ja), ''kolega'') || ''.'');');
  execute n;
end $$;

-- 2) zákazník si potvrdil termín z nabídky
do $$
declare d text; n text; stare text := '  perform aplikace.strih_email(''potvrzeni'', nid);';
begin
  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace where ns.nspname = 'public' and p.proname = 'strih_nabidka_prijmi';
  if position('oznam_holici' in d) > 0 then return; end if;
  if position(stare in d) = 0 then raise exception 'strih_nabidka_prijmi: místo pro oznámení nenalezeno'; end if;
  n := replace(d, stare, stare || E'\n  perform aplikace.oznam_holici(r.holic_id, ''Zákazník '' || coalesce(nullif(btrim(r.zakaznik), ''''), ''bez jména'') || '' si z tvé nabídky potvrdil termín: '' || aplikace.termin_text(p_z) || ''.'');');
  execute n;
end $$;

-- 3) odpověď na dotaz k aplikaci
alter table aplikace.pripominka add column if not exists odpoved text;

create or replace function public.app_pripominka_odpovez(p_id bigint, p_text text)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare p aplikace.pripominka; t text := btrim(coalesce(p_text, ''));
begin
  if auth.uid() is null or analytika.moje_role() is distinct from 'admin' then raise exception 'Na dotazy k aplikaci odpovídá jen admin.' using errcode = '42501'; end if;
  if t = '' then raise exception 'Odpověď je prázdná.'; end if;
  if length(t) > 1500 then raise exception 'Odpověď je moc dlouhá (nejvýš 1500 znaků).'; end if;
  select * into p from aplikace.pripominka where id = p_id for update;
  if not found then raise exception 'Dotaz nenalezen.'; end if;
  update aplikace.pripominka set odpoved = t, vyrizeno = now() where id = p_id;
  if p.holic_id is null then return jsonb_build_object('doruceno', false); end if;
  perform aplikace.oznam_holici(p.holic_id, 'Odpověď na tvůj dotaz „' || left(p.text, 200) || case when length(p.text) > 200 then '…' else '' end || '“: ' || t);
  return jsonb_build_object('doruceno', true);
end $$;
revoke all on function public.app_pripominka_odpovez(bigint, text) from public, anon;
grant execute on function public.app_pripominka_odpovez(bigint, text) to authenticated;

-- seznam dotazů pro admina vrací i odpověď a to, zda jde doručit do Zpráv
do $$
declare d text; n text; stare text := 'p.text, p.vyrizeno';
begin
  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace where ns.nspname = 'public' and p.proname = 'app_pripominky';
  if position('p.odpoved' in d) > 0 then return; end if;
  if position(stare in d) = 0 then raise exception 'app_pripominky: místo nenalezeno'; end if;
  n := replace(d, stare, stare || ', p.odpoved, p.holic_id is not null as do_zprav');
  execute n;
end $$;
