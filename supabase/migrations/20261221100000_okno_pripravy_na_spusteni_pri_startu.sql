-- Okno Příprava na spuštění při startu aplikace (Keksa 21. 12. 2026): admin na obrazovce Admin zapíná, komu z holičů se po otevření
-- aplikace ukáže okno s obrazovkou Příprava na spuštění. Nová část přepínače vzhledu „okno_spusteni“; navíc režim „nikdo“ (výchozí).
insert into aplikace.zmena (kdo, oblast, klic, pred)
select 'claude', 'funkce_pred_zmenou', p.oid::regprocedure::text, to_jsonb(pg_get_functiondef(p.oid))
  from pg_proc p where p.oid = 'public.app_vzhled_volby(jsonb)'::regprocedure;

create or replace function public.app_vzhled_volby(p_data jsonb)
 returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare k text; c jsonb; n jsonb := '{}'::jsonb; h jsonb;
  puv jsonb := coalesce((select v.data from aplikace.vzhled_volby v), '{}'::jsonb);
begin
  if auth.uid() is null or analytika.moje_role() is distinct from 'admin' then raise exception 'Tohle nastavení mění jen admin.' using errcode = '42501'; end if;
  foreach k in array array['vzhled', 'prijmy', 'okno_spusteni'] loop
    c := p_data -> k;
    if k = 'okno_spusteni' and c is null then   -- starší web tuhle část neposílá: zůstane, jak je
      n := n || jsonb_build_object(k, coalesce(puv -> k, jsonb_build_object('rezim', 'nikdo', 'holici', '[]'::jsonb)));
      continue;
    end if;
    if c is null or (c ->> 'rezim') is null
       or not ((c ->> 'rezim') in ('test', 'vybrani', 'vsichni') or (k = 'okno_spusteni' and (c ->> 'rezim') = 'nikdo')) then
      raise exception 'Neplatné nastavení části %.', k;
    end if;
    h := coalesce((select jsonb_agg(distinct x::int) from jsonb_array_elements_text(case when jsonb_typeof(c -> 'holici') = 'array' then c -> 'holici' else '[]'::jsonb end) x
                    where x ~ '^[0-9]+$' and exists (select 1 from analytika.holic q where q.id = x::int)), '[]'::jsonb);
    if c ->> 'rezim' = 'vybrani' and jsonb_array_length(h) = 0 then raise exception 'U části % vyber aspoň jednoho holiče.', k; end if;
    n := n || jsonb_build_object(k, jsonb_build_object('rezim', c ->> 'rezim', 'holici', h));
  end loop;
  update aplikace.vzhled_volby set data = n, kdo = lower(auth.jwt() ->> 'email'), kdy = now() where id;
  return aplikace.vzhled_data();
end $function$;
