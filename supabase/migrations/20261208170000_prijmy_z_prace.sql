-- Příjmy z práce (část C, fáze 3 – nejdřív vzhled; Keksa 7. 12. 2026): holič si zapisuje platby od zákazníků.
-- QR platba je výchozí a jde na účet holiče, hotovost se přepne ručně. Částky na tlačítkách a svůj účet si holič nastaví sám.
-- Vidí holič (jen své) a admin s majitelem v náhledu za holiče; provozní ne. Nic se nemaže – platba se jen zruší (zruseno).

create table if not exists aplikace.prijem (
  id bigint generated always as identity primary key,
  holic_id int not null references analytika.holic (id),
  kdy timestamptz not null default now(),
  den date not null default ((now() at time zone 'Europe/Prague')::date),
  castka int not null check (castka between 1 and 100000),
  zpusob text not null check (zpusob in ('qr', 'hotove')),
  strih_id bigint references aplikace.rezervace_strihu (id),
  zruseno timestamptz,
  zkusebni boolean not null default false
);
create index if not exists prijem_holic_den on aplikace.prijem (holic_id, den);
create unique index if not exists prijem_jeden_na_strih on aplikace.prijem (strih_id) where strih_id is not null and zruseno is null;
alter table aplikace.prijem enable row level security;
revoke all on aplikace.prijem from anon, authenticated;

create table if not exists aplikace.prijem_volby (
  holic_id int primary key references analytika.holic (id),
  iban text,
  castky int[] not null default '{400,500,600,700}',
  kdy timestamptz not null default now()
);
alter table aplikace.prijem_volby enable row level security;
revoke all on aplikace.prijem_volby from anon, authenticated;

drop trigger if exists zz_log on aplikace.prijem;
create trigger zz_log after insert or update or delete on aplikace.prijem for each row execute function aplikace.log_spoust();
drop trigger if exists zz_log on aplikace.prijem_volby;
create trigger zz_log after insert or update or delete on aplikace.prijem_volby for each row execute function aplikace.log_spoust();

-- rezervace střihu nově vrací i číslo (id), aby šlo z Můj den otevřít platbu
create or replace function public.app_moje_strihy(p_holic_id int default null) returns jsonb language plpgsql stable security definer set search_path to '' as $function$
declare hid int; vse boolean; dnes date := (now() at time zone 'Europe/Prague')::date;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  vse := coalesce(analytika.moje_role(), '') in ('admin', 'majitel');
  hid := case when vse then coalesce(p_holic_id, analytika.muj_holic()) else analytika.muj_holic() end;
  if hid is null then return '[]'::jsonb; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'd', r.zacatek::date, 'a', to_char(r.zacatek, 'FMHH24:MI'), 'b', to_char(r.konec, 'FMHH24:MI'),
                    'jmeno', split_part(btrim(r.zakaznik), ' ', 1), 'sluzba', r.sluzba, 'zkusebni', r.zkusebni) order by r.zacatek), '[]'::jsonb)
            from aplikace.rezervace_strihu r where r.holic_id = hid and r.zacatek >= dnes and r.zacatek < dnes + 42);
end $function$;

-- přehled příjmů: dnešní zákazníci s platbou, dnešní platby, součty za 14 dní, volby holiče
create or replace function public.app_prijmy(p_holic_id int default null) returns jsonb language plpgsql stable security definer set search_path to '' as $function$
declare ja int; hid int; vse boolean; dnes date := (now() at time zone 'Europe/Prague')::date;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  vse := coalesce(analytika.moje_role(), '') in ('admin', 'majitel');
  ja := analytika.muj_holic();
  hid := case when vse then coalesce(p_holic_id, ja) else ja end;
  if hid is null or not exists (select 1 from analytika.holic h where h.id = hid and h.aktivni) then raise exception 'Příjmy z práce jsou jen pro holiče.' using errcode = '42501'; end if;
  return jsonb_build_object('holic_id', hid, 'nahled', hid is distinct from ja, 'dnes', dnes,
    'volby', coalesce((select jsonb_build_object('iban', case when hid is distinct from ja then null else v.iban end, 'ma_ucet', v.iban is not null, 'castky', to_jsonb(v.castky))
                         from aplikace.prijem_volby v where v.holic_id = hid),
                      jsonb_build_object('iban', null, 'ma_ucet', false, 'castky', '[400,500,600,700]'::jsonb)),
    'zakaznici', (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'a', to_char(r.zacatek, 'FMHH24:MI'), 'b', to_char(r.konec, 'FMHH24:MI'),
                    'jmeno', split_part(btrim(r.zakaznik), ' ', 1), 'sluzba', r.sluzba, 'zkusebni', r.zkusebni,
                    'platba', (select jsonb_build_object('id', p.id, 'castka', p.castka, 'zpusob', p.zpusob) from aplikace.prijem p where p.strih_id = r.id and p.zruseno is null))
                    order by r.zacatek), '[]'::jsonb)
                  from aplikace.rezervace_strihu r where r.holic_id = hid and r.zacatek >= dnes and r.zacatek < dnes + 1),
    'platby', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'cas', to_char(p.kdy at time zone 'Europe/Prague', 'FMHH24:MI'), 'castka', p.castka, 'zpusob', p.zpusob,
                    'strih_id', p.strih_id, 'jmeno', (select split_part(btrim(r.zakaznik), ' ', 1) from aplikace.rezervace_strihu r where r.id = p.strih_id), 'zkusebni', p.zkusebni)
                    order by p.kdy), '[]'::jsonb)
                 from aplikace.prijem p where p.holic_id = hid and p.den = dnes and p.zruseno is null),
    'dny', (select coalesce(jsonb_agg(jsonb_build_object('den', x.den, 'pocet', x.pocet, 'qr', x.qr, 'hotove', x.hotove) order by x.den desc), '[]'::jsonb)
              from (select p.den, count(*) as pocet, coalesce(sum(p.castka) filter (where p.zpusob = 'qr'), 0) as qr, coalesce(sum(p.castka) filter (where p.zpusob = 'hotove'), 0) as hotove
                      from aplikace.prijem p where p.holic_id = hid and p.zruseno is null and p.den > dnes - 14 group by p.den) x));
end $function$;
revoke all on function public.app_prijmy(int) from public, anon;
grant execute on function public.app_prijmy(int) to authenticated;

-- zapsání platby: jen holič sám za sebe; ke střihu jen svému a jen jednou
create or replace function public.app_prijem_zapis(p_castka int, p_zpusob text, p_strih_id bigint default null) returns bigint language plpgsql security definer set search_path to '' as $function$
declare hid int; zk boolean := false; nove bigint;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  hid := analytika.muj_holic();
  if hid is null or not exists (select 1 from analytika.holic h where h.id = hid and h.aktivni) then raise exception 'Příjmy z práce jsou jen pro holiče.' using errcode = '42501'; end if;
  if p_castka is null or p_castka not between 1 and 100000 then raise exception 'Částka musí být 1 až 100 000 Kč.'; end if;
  if p_zpusob is null or p_zpusob not in ('qr', 'hotove') then raise exception 'Způsob platby je QR, nebo hotově.'; end if;
  if p_strih_id is not null then
    select r.zkusebni into zk from aplikace.rezervace_strihu r where r.id = p_strih_id and r.holic_id = hid;
    if not found then raise exception 'Tahle rezervace střihu není tvoje.' using errcode = '42501'; end if;
    if exists (select 1 from aplikace.prijem p where p.strih_id = p_strih_id and p.zruseno is null) then raise exception 'Tenhle střih už má zapsanou platbu.'; end if;
  end if;
  if (select count(*) from aplikace.prijem p where p.holic_id = hid and p.den = (now() at time zone 'Europe/Prague')::date) >= 200 then raise exception 'Dnes už je zapsáno příliš mnoho plateb.'; end if;
  insert into aplikace.prijem (holic_id, castka, zpusob, strih_id, zkusebni) values (hid, p_castka, p_zpusob, p_strih_id, coalesce(zk, false)) returning id into nove;
  return nove;
end $function$;
revoke all on function public.app_prijem_zapis(int, text, bigint) from public, anon;
grant execute on function public.app_prijem_zapis(int, text, bigint) to authenticated;

-- zrušení platby: jen vlastní a jen týž den; řádek zůstává
create or replace function public.app_prijem_zrus(p_id bigint) returns void language plpgsql security definer set search_path to '' as $function$
declare hid int;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  hid := analytika.muj_holic();
  update aplikace.prijem set zruseno = now() where id = p_id and holic_id = hid and zruseno is null and den = (now() at time zone 'Europe/Prague')::date;
  if not found then raise exception 'Platbu jde zrušit jen vlastní a jen týž den.'; end if;
end $function$;
revoke all on function public.app_prijem_zrus(bigint) from public, anon;
grant execute on function public.app_prijem_zrus(bigint) to authenticated;

-- volby holiče: vlastní účet pro QR (český IBAN, prázdné = bez účtu) a částky na tlačítkách (1 až 6 hodnot)
create or replace function public.app_prijem_volby(p_iban text, p_castky int[]) returns void language plpgsql security definer set search_path to '' as $function$
declare hid int; i text := nullif(upper(regexp_replace(coalesce(p_iban, ''), '\s', '', 'g')), ''); c text; z numeric := 0; ch text; x int;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  hid := analytika.muj_holic();
  if hid is null or not exists (select 1 from analytika.holic h where h.id = hid and h.aktivni) then raise exception 'Příjmy z práce jsou jen pro holiče.' using errcode = '42501'; end if;
  if i is not null then
    if i !~ '^CZ\d{22}$' then raise exception 'IBAN musí být český: CZ a 22 číslic.'; end if;
    c := substr(i, 5) || '1235' || substr(i, 3, 2);
    foreach ch in array regexp_split_to_array(c, '') loop z := mod(z * 10 + ch::int, 97); end loop;
    if z <> 1 then raise exception 'IBAN nesedí (kontrolní číslice).'; end if;
  end if;
  if p_castky is null or coalesce(array_length(p_castky, 1), 0) not between 1 and 6 then raise exception 'Částek na tlačítkách může být 1 až 6.'; end if;
  foreach x in array p_castky loop if x is null or x not between 10 and 100000 then raise exception 'Částka na tlačítku musí být 10 až 100 000 Kč.'; end if; end loop;
  insert into aplikace.prijem_volby (holic_id, iban, castky) values (hid, i, p_castky)
  on conflict (holic_id) do update set iban = excluded.iban, castky = excluded.castky, kdy = now();
end $function$;
revoke all on function public.app_prijem_volby(text, int[]) from public, anon;
grant execute on function public.app_prijem_volby(text, int[]) to authenticated;
