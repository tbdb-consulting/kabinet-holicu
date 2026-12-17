-- Jedna karta zákazníka na firmu (K2a), krok 1 – jen příprava, nic se neslučuje ani nemění v chování:
-- karta nese firmu (dosud jen holiče) a pomocná funkce říká, který holič smí vidět podrobnosti (stříhal ho nebo ho má objednaného).
alter table aplikace.zakaznik add column if not exists firma_id integer references analytika.firma(id);
alter table aplikace.zakaznik disable trigger zz_log;   -- doplnění firmy není změna, kterou by měl nést log
update aplikace.zakaznik set firma_id = aplikace.firma_holice(holic_id) where firma_id is null;
alter table aplikace.zakaznik enable trigger zz_log;
create or replace function aplikace.zakaznik_firma() returns trigger language plpgsql security definer set search_path to '' as $f$
begin
  if new.firma_id is null and new.holic_id is not null then new.firma_id := aplikace.firma_holice(new.holic_id); end if;
  return new;
end $f$;
create trigger a_firma before insert or update of holic_id on aplikace.zakaznik for each row execute function aplikace.zakaznik_firma();
create index if not exists zakaznik_firma_email on aplikace.zakaznik (firma_id, lower(email)) where email is not null;
create index if not exists zakaznik_firma_telefon on aplikace.zakaznik (firma_id, telefon) where telefon is not null;

create or replace function aplikace.zakaznik_vidi(p_zakaznik bigint, p_holic integer) returns boolean language sql stable security definer set search_path to '' as $f$
  select exists (select 1 from aplikace.zakaznik z where z.id = p_zakaznik and z.holic_id = p_holic)
      or exists (select 1 from aplikace.rezervace_strihu r where r.zakaznik_id = p_zakaznik and r.holic_id = p_holic and r.zruseno is null)
$f$;
revoke all on function aplikace.zakaznik_vidi(bigint, integer) from public, anon, authenticated;
