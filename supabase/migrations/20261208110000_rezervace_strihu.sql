-- Rezervace střihu (objednávka zákazníka) v aplikaci – základ pro „Můj den“ se jménem zákazníka (Keksa 8. 12. 2026).
-- Zatím jen zkušební data (zkusebni = true, vymyšlená křestní jména); skutečné rezervace běží dál v Reservantu.
-- Čas je místní (Europe/Prague) bez pásma, stejně jako v analytika.rezervace_hist.
create table if not exists aplikace.rezervace_strihu (
  id bigint generated always as identity primary key,
  holic_id int not null references analytika.holic (id),
  zacatek timestamp not null,
  konec timestamp not null check (konec > zacatek),
  zakaznik text not null check (length(btrim(zakaznik)) between 1 and 80),
  sluzba text,
  zkusebni boolean not null default false,
  vytvoreno timestamptz not null default now()
);
create index if not exists rezervace_strihu_holic on aplikace.rezervace_strihu (holic_id, zacatek);
alter table aplikace.rezervace_strihu enable row level security;
revoke all on aplikace.rezervace_strihu from anon, authenticated;

-- rezervace střihu holiče ode dneška na 6 týdnů; holič jen svoje, admin a majitel zvoleného holiče (náhled). Ze jména jen křestní.
create or replace function public.app_moje_strihy(p_holic_id int default null) returns jsonb language plpgsql stable security definer set search_path to '' as $function$
declare hid int; vse boolean; dnes date := (now() at time zone 'Europe/Prague')::date;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  vse := coalesce(analytika.moje_role(), '') in ('admin', 'majitel');
  hid := case when vse then coalesce(p_holic_id, analytika.muj_holic()) else analytika.muj_holic() end;
  if hid is null then return '[]'::jsonb; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('d', r.zacatek::date, 'a', to_char(r.zacatek, 'FMHH24:MI'), 'b', to_char(r.konec, 'FMHH24:MI'),
                    'jmeno', split_part(btrim(r.zakaznik), ' ', 1), 'sluzba', r.sluzba, 'zkusebni', r.zkusebni) order by r.zacatek), '[]'::jsonb)
            from aplikace.rezervace_strihu r where r.holic_id = hid and r.zacatek >= dnes and r.zacatek < dnes + 42);
end $function$;
revoke all on function public.app_moje_strihy(int) from public, anon;
grant execute on function public.app_moje_strihy(int) to authenticated;
