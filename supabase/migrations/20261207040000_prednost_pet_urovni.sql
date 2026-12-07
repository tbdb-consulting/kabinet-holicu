-- Přednost v pěti úrovních (Keksa 7. 12. 2026): 4 zlatá, 3 stříbrná, 2 bronzová, 1 bramborová, 0 žádná (výchozí).
-- Dosud bylo číslo 0–3. Uložené hodnoty se nemění, jen se rozšiřuje rozsah o stupeň 4. Měnit ji smí dál jen admin a majitel.
alter table analytika.holic drop constraint if exists holic_prednost_check;
alter table analytika.holic add constraint holic_prednost_check check (prednost between 0 and 4);

create or replace function public.app_uloz_prednost(p_holic_id integer, p_prednost integer) returns void
language plpgsql security definer set search_path = '' as $$
declare v_stara int;
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  if p_prednost is null or p_prednost not between 0 and 4 then raise exception 'Přednost musí být 0 až 4.'; end if;
  select coalesce(h.prednost, 0) into v_stara from analytika.holic h where h.id = p_holic_id and h.aktivni;
  if not found then raise exception 'Holič nenalezen.'; end if;
  if v_stara = p_prednost then return; end if;
  update analytika.holic set prednost = p_prednost where id = p_holic_id;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po)
  values (aplikace.kdo(), 'prednost', p_holic_id::text, to_jsonb(v_stara), to_jsonb(p_prednost));
end $$;
revoke all on function public.app_uloz_prednost(integer, integer) from public, anon;
grant execute on function public.app_uloz_prednost(integer, integer) to authenticated;
