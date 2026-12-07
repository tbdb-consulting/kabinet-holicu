-- Jméno, které v textech této aplikace zastupuje roli (Keksa 7. 12. 2026).
-- Prázdné jméno = aplikace píše obecné slovo role (majitel, admin, provozní, holič).
-- Jména sama do repozitáře nepatří: nastavují se přímo v databázi, např.
--   update aplikace.role_jmeno set jmeno = '…', jmeno_komu = '…' where role = 'majitel';
create table if not exists aplikace.role_jmeno (
  role       text primary key check (role in ('admin', 'majitel', 'odpovedny', 'holic')),
  jmeno      text,          -- 1. pád (kdo): „… zveřejní týden“
  jmeno_komu text,          -- 3. pád (komu): „napiš …“
  zmeneno    timestamptz not null default now()
);
comment on table aplikace.role_jmeno is 'Jméno zastupující roli v textech aplikace; prázdné = obecné slovo role.';
alter table aplikace.role_jmeno enable row level security;   -- bez politik: čte se jen přes public.app_ja()
insert into aplikace.role_jmeno (role) values ('admin'), ('majitel'), ('odpovedny'), ('holic') on conflict do nothing;

create or replace function public.app_ja()
 returns jsonb
 language plpgsql
 stable security definer
 set search_path to ''
as $function$
declare hid int; r text;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  r := analytika.moje_role(); hid := analytika.muj_holic();
  return jsonb_build_object('role', r, 'holic_id', hid,
    'jmeno', (select h.zobrazene from analytika.holic h where h.id = hid),
    'jazyk', (select h.jazyk from analytika.holic h where h.id = hid),
    'role_jmena', coalesce((select jsonb_object_agg(j.role, jsonb_build_object('kdo', j.jmeno, 'komu', coalesce(j.jmeno_komu, j.jmeno)))
                              from aplikace.role_jmeno j where nullif(btrim(j.jmeno), '') is not null), '{}'::jsonb));
end $function$;
