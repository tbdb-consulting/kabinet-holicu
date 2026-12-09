-- Komu se nabízí uvolněný termín (Keksa 9. 12. 2026): zákazníkům holiče, kteří nemají žádnou budoucí rezervaci a jejichž
-- poslední střih byl aspoň N dní před uvolněným termínem. N si holič nastaví sám (strih_volby.nabidka_dni, 0 = bez omezení).
-- Zákazník, který u holiče ještě nebyl, se počítá, jako by podmínku dnů splnil. Platí pro zrušení holičem i zákazníkem.

alter table aplikace.strih_volby add column if not exists nabidka_dni int not null default 0;
alter table aplikace.strih_volby drop constraint if exists strih_volby_nabidka_dni_check;
alter table aplikace.strih_volby add constraint strih_volby_nabidka_dni_check check (nabidka_dni between 0 and 365);

create or replace function aplikace.strih_nabidni_dalsim(p_strih_id bigint) returns int language plpgsql security definer set search_path to '' as $$
declare r aplikace.rezervace_strihu; uid bigint; k record; tok text; h text; dal int := 0; ted timestamp; dni int;
begin
  select * into r from aplikace.rezervace_strihu where id = p_strih_id;
  if not found then return 0; end if;
  ted := aplikace.ted(r.zkusebni);
  select coalesce(x.zobrazene, x.jmeno) into h from analytika.holic x where x.id = r.holic_id;
  select coalesce((select v.nabidka_dni from aplikace.strih_volby v where v.holic_id = r.holic_id), 0) into dni;
  insert into aplikace.strih_uvolneny (strih_id, holic_id, zacatek, konec, zkusebni) values (r.id, r.holic_id, r.zacatek, r.konec, r.zkusebni) returning id into uid;
  for k in select c.id, c.email from aplikace.zakaznik c left join aplikace.strih_volby v on v.holic_id = c.holic_id
            where c.holic_id = r.holic_id and c.email is not null and c.id is distinct from r.zakaznik_id and c.zkusebni = r.zkusebni
              and coalesce(c.nabizet_termin, v.nabizet_termin, true)
              and not exists (select 1 from aplikace.rezervace_strihu x where x.zakaznik_id = c.id and x.zruseno is null and x.konec > ted)
              and coalesce((select max(x.zacatek) from aplikace.rezervace_strihu x where x.zakaznik_id = c.id and x.zruseno is null and x.zacatek <= ted) <= r.zacatek - make_interval(days => dni), true)
            order by (c.nabizet_termin is true) desc, c.id limit 30 loop
    tok := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
    insert into aplikace.strih_uvolneny_komu (uvolneny_id, zakaznik_id, token) values (uid, k.id, tok);
    insert into aplikace.email_zakaznik (typ, holic_id, strih_id, komu, predmet, telo, zkusebni)
      values ('volny', r.holic_id, null, lower(k.email), 'Uvolnil se termín: ' || aplikace.termin_text(r.zacatek) || ' – Kabinet holičů',
        E'Dobrý den,\nuvolnil se u mě termín. Pokud se vám hodí, potvrďte ho na odkazu níže.'
        || E'\n\nProvozovatel: Kabinet holičů\nTermín: ' || aplikace.termin_text(r.zacatek) || '–' || to_char(r.konec, 'FMHH24:MI') || E'\nHolič: ' || coalesce(h, '')
        || E'\n\nPotvrdit termín: ' || replace(aplikace.termin_adresa(), '?t=', '?u=') || tok
        || E'\n\nTermín dostane ten, kdo ho potvrdí první. Nabídka končí hodinu před začátkem.', r.zkusebni);
    dal := dal + 1;
  end loop;
  return dal;
end $$;
revoke all on function aplikace.strih_nabidni_dalsim(bigint) from public, anon, authenticated;

-- app_strih_zrus: vlastní smyčku nahradí společná funkce, aby pravidla byla na jednom místě.
do $$ declare d text := pg_get_functiondef('public.app_strih_zrus(bigint,timestamp without time zone[],boolean)'::regprocedure); a int; b int; zac text := 'select coalesce(x.zobrazene, x.jmeno) into h from analytika.holic x where x.id = hid;'; kon text := 'dal := dal + 1;';
begin
  a := position(zac in d); b := position(kon in d);
  if a = 0 and position('strih_nabidni_dalsim' in d) > 0 then return; end if;
  if a = 0 or b < a then raise exception 'app_strih_zrus: místo pro úpravu jsem nenašel'; end if;
  b := b + length(kon) + position('end loop;' in substr(d, b + length(kon))) + length('end loop;') - 1;
  execute substr(d, 1, a - 1) || 'dal := aplikace.strih_nabidni_dalsim(r.id);' || substr(d, b);
end $$;

do $$ declare d text := pg_get_functiondef('public.app_strih_volby(boolean,boolean,jsonb)'::regprocedure); n text;
begin
  if position('nabidka_dni' in d) > 0 then return; end if;
  n := replace(d, '''zruseni_nabidnout'', coalesce(v.zruseni_nabidnout, true),', '''zruseni_nabidnout'', coalesce(v.zruseni_nabidnout, true), ''nabidka_dni'', coalesce(v.nabidka_dni, 0),');
  if n = d then raise exception 'app_strih_volby: místo pro úpravu jsem nenašel'; end if;
  execute n;
end $$;

drop function if exists public.app_strih_volby_zruseni(boolean, boolean);
create function public.app_strih_volby_zruseni(p_emailem boolean, p_nabidnout boolean, p_dni int default null) returns void language plpgsql security definer set search_path to '' as $$
declare hid int;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  hid := analytika.muj_holic();
  if hid is null or not exists (select 1 from analytika.holic h where h.id = hid and h.aktivni) then raise exception 'E-maily zákazníkům jsou jen pro holiče.' using errcode = '42501'; end if;
  if p_dni is not null and (p_dni < 0 or p_dni > 365) then raise exception 'Počet dní od posledního střihu jde nastavit od 0 do 365.'; end if;
  insert into aplikace.strih_volby (holic_id) values (hid) on conflict do nothing;
  update aplikace.strih_volby set zruseni_emailem = coalesce(p_emailem, zruseni_emailem), zruseni_nabidnout = coalesce(p_nabidnout, zruseni_nabidnout),
         nabidka_dni = coalesce(p_dni, nabidka_dni), kdy = now() where holic_id = hid;
end $$;
revoke all on function public.app_strih_volby_zruseni(boolean, boolean, int) from public, anon;
grant execute on function public.app_strih_volby_zruseni(boolean, boolean, int) to authenticated;
