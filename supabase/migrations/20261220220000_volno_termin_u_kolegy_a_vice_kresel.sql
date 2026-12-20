-- Volno – zbylé části (schůzka 15. 12. 2026 bod 24, pokyn Keksy 20. 12. 2026).
-- 1) Zákazník, který si holiče vybral, dostane při Volnu v e-mailu vedle jiných termínů u svého holiče
--    i svůj původní termín u kolegy (jeden náhodně vybraný kolega firmy, který má v tu hodinu volno na křesle,
--    bere zákazníky bez výběru holiče, stříhá daný druh a není skrytý pro zákazníky).
-- 2) Volno na víc křesel najednou: app_volno_vice – všechna křesla v jedné transakci.
-- Původní znění měněných funkcí je v aplikace.zmena (oblast funkce_pred_zmenou).
do $$
declare d text; puv text;
  procedure_nazvy text[] := array['aplikace.strih_email', 'public.app_volno', 'public.app_volno_nahled'];
  f text;
begin
  foreach f in array procedure_nazvy loop
    insert into aplikace.zmena (kdo, oblast, klic, pred)
    select 'claude', 'funkce_pred_zmenou', p.oid::regprocedure::text, to_jsonb(pg_get_functiondef(p.oid)) from pg_proc p where p.oid = to_regproc(f);
  end loop;

  -- e-mail o zrušení: u termínu u kolegy jméno kolegy
  d := pg_get_functiondef('aplikace.strih_email'::regproc); puv := d;
  d := replace(d, $a$aplikace.termin_text_en(t) || ': ' || aplikace.termin_adresa() || n.token$a$,
    $b$aplikace.termin_text_en(t) || coalesce(' – with my colleague ' || (select coalesce(nullif(hh.zobrazene, ''), hh.jmeno) from analytika.holic hh where hh.id = n.terminy_holic[array_position(n.terminy, t)]), '') || ': ' || aplikace.termin_adresa() || n.token$b$);
  d := replace(d, $a$aplikace.termin_text(t) || ': ' || aplikace.termin_adresa() || n.token$a$,
    $b$aplikace.termin_text(t) || coalesce(' – u kolegy: ' || (select coalesce(nullif(hh.zobrazene, ''), hh.jmeno) from analytika.holic hh where hh.id = n.terminy_holic[array_position(n.terminy, t)]), '') || ': ' || aplikace.termin_adresa() || n.token$b$);
  if length(d) - length(puv) < 300 then raise exception 'strih_email: čekaný text nenalezen'; end if;
  execute d;

  -- Volno: zákazník s vybraným holičem dostane i původní termín u kolegy
  d := pg_get_functiondef('public.app_volno'::regproc); puv := d;
  d := replace(d, 'kres jsonb;', 'kres jsonb; kol int; nab bigint; nu int := 0;');
  d := replace(d, $a$v := public.app_strih_zrus(q.id, ter, false); nt := nt + 1;$a$, $b$kol := null;
      if not coalesce(q.bez_preference, false) then
        select k.id into kol from aplikace.strih_kolegove(q.id, ja) k join analytika.holic hh on hh.id = k.id and not hh.skryt_objednani order by random() limit 1;
      end if;
      v := public.app_strih_zrus(q.id, case when kol is null then ter else coalesce(ter, '{}'::timestamp[]) || q.zacatek end, false); nt := nt + 1;
      if kol is not null and coalesce((v ->> 'email')::boolean, false) and coalesce((v ->> 'terminu')::int, 0) > 0 then
        select sn.id into nab from aplikace.strih_nabidka sn where sn.strih_id = q.id order by sn.id desc limit 1;
        update aplikace.strih_nabidka sn set terminy_holic = (select array_agg(case when x = q.zacatek then kol end order by x) from unnest(sn.terminy) x) where sn.id = nab;
        delete from aplikace.email_zakaznik e where e.id = (select max(e2.id) from aplikace.email_zakaznik e2 where e2.strih_id = q.id and e2.typ = 'zruseni');
        perform aplikace.strih_email('zruseni', q.id, nab); nu := nu + 1;
      end if;$b$);
  d := replace(d, $a$'zruseno', nz,$a$, $b$'zruseno', nz, 'u_kolegy', nu,$b$);
  if length(d) - length(puv) < 900 or d not like '%''u_kolegy'', nu,%' then raise exception 'app_volno: čekaný text nenalezen'; end if;
  execute d;

  -- náhled: počet kolegů i u zákazníka s vybraným holičem (bez skrytých)
  d := pg_get_functiondef('public.app_volno_nahled'::regproc); puv := d;
  d := replace(d, $a$case when q.bez_preference then (select count(*) from aplikace.strih_kolegove(q.id, ja)) else 0 end$a$,
    $b$(select count(*) from aplikace.strih_kolegove(q.id, ja) k join analytika.holic hh on hh.id = k.id where q.bez_preference or not hh.skryt_objednani)$b$);
  if d = puv then raise exception 'app_volno_nahled: čekaný text nenalezen'; end if;
  execute d;
end $$;

create or replace function public.app_volno_vice(p_smeny bigint[], p_zpusob text, p_zakaznici jsonb default '[]'::jsonb, p_komu integer[] default null)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare sid bigint; v jsonb; n int := 0; h int := 0; nk int := 0; nt int := 0; nz int := 0; nu int := 0; zb jsonb;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  if coalesce(array_length(p_smeny, 1), 0) = 0 then raise exception 'Vyber aspoň jedno křeslo.'; end if;
  if array_length(p_smeny, 1) > 14 then raise exception 'Najednou jde nejvýš 14 křesel.'; end if;
  for sid in select s.id from aplikace.smena s where s.id = any(p_smeny) order by s.tyden_od, s.den, s.hod_od loop
    v := public.app_volno(sid, null, null, p_zpusob, p_zakaznici, p_komu);
    n := n + 1; h := h + coalesce((v ->> 'hodin')::int, 0); nk := nk + coalesce((v ->> 'kolega')::int, 0); nt := nt + coalesce((v ->> 'terminy')::int, 0);
    nz := nz + coalesce((v ->> 'zruseno')::int, 0); nu := nu + coalesce((v ->> 'u_kolegy')::int, 0); zb := v -> 'zbyva';
  end loop;
  if n <> (select count(distinct x) from unnest(p_smeny) x) then raise exception 'Některé z vybraných křesel už neexistuje. Načti stránku znovu.'; end if;
  return jsonb_build_object('zpusob', p_zpusob, 'kresel', n, 'hodin', h, 'kolega', nk, 'terminy', nt, 'zruseno', nz, 'u_kolegy', nu, 'zbyva', zb);
end $$;
revoke all on function public.app_volno_vice(bigint[], text, jsonb, integer[]) from public, anon;
grant execute on function public.app_volno_vice(bigint[], text, jsonb, integer[]) to authenticated;
notify pgrst, 'reload schema';

-- 3) Volno na víc křesel: nové termíny se nenabízejí v hodinách ostatních křesel, na která si holič bere volno v téže dávce.
do $$
declare d text; puv text;
begin
  d := pg_get_functiondef('public.app_volno'::regproc); puv := d;
  d := replace(d, $a$and not (x >= d + make_interval(hours => a) and x < d + make_interval(hours => b)) order by x limit 6) y;$a$,
    $b$and not (x >= d + make_interval(hours => a) and x < d + make_interval(hours => b))
           and not exists (select 1 from aplikace.smena sx where sx.id = any(coalesce(nullif(current_setting('kabinet.volno_smeny', true), '')::bigint[], '{}'::bigint[]))
                              and x >= sx.tyden_od + sx.den + make_interval(hours => sx.hod_od) and x < sx.tyden_od + sx.den + make_interval(hours => sx.hod_do)) order by x limit 6) y;$b$);
  if d = puv then raise exception 'app_volno: čekaný text nenalezen'; end if;
  execute d;
  d := pg_get_functiondef('public.app_volno_vice'::regproc); puv := d;
  d := replace(d, $a$  for sid in select s.id from aplikace.smena s$a$, $b$  perform set_config('kabinet.volno_smeny', p_smeny::text, true);
  for sid in select s.id from aplikace.smena s$b$);
  if d = puv then raise exception 'app_volno_vice: čekaný text nenalezen'; end if;
  execute d;
end $$;
