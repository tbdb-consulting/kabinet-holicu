-- Údaje provozovny z kódu do databáze (Keksa 10. 12. 2026): zkratka a otevírací doba.
-- Dosud bylo ve funkcích natvrdo „provozovna 1 = OP do 22 h, každá jiná = ZV do 20 h“ a „plánují se provozovny 1 a 2“.
-- Pro Kabinet holičů se nic nemění (OP 7–22, ZV 7–20). Franšízy mají pracovní hodnoty MA a NA, 7–22, upraví je admin při založení.

insert into aplikace.zmena (kdo, oblast, klic, pred, po)
select 'migrace', 'firmy', 'provozovna_zkratka', (select jsonb_agg(to_jsonb(p)) from analytika.provozovna p), to_jsonb('provozovna dostala zkratku a otevírací dobu'::text);

alter table analytika.provozovna add column if not exists zkratka text;
alter table analytika.provozovna add column if not exists otevreno_od smallint not null default 7;
alter table analytika.provozovna add column if not exists otevreno_do smallint not null default 22;
update analytika.provozovna set zkratka = case id when 1 then 'OP' when 2 then 'ZV' when 3 then 'MA' when 4 then 'NA' else upper(left(nazev, 2)) end where zkratka is null;
update analytika.provozovna set otevreno_do = 20 where id = 2;
alter table analytika.provozovna alter column zkratka set not null;
alter table analytika.provozovna add constraint provozovna_zkratka_uniq unique (zkratka);
alter table analytika.provozovna add constraint provozovna_otevreno_check check (otevreno_od >= 0 and otevreno_do <= 24 and otevreno_od < otevreno_do);

create or replace function aplikace.prov_zkratka(p_id int) returns text language sql stable security definer set search_path to '' as $$
  select p.zkratka from analytika.provozovna p where p.id = p_id $$;
create or replace function aplikace.prov_od(p_id int) returns int language sql stable security definer set search_path to '' as $$
  select p.otevreno_od::int from analytika.provozovna p where p.id = p_id $$;
create or replace function aplikace.prov_do(p_id int) returns int language sql stable security definer set search_path to '' as $$
  select p.otevreno_do::int from analytika.provozovna p where p.id = p_id $$;
revoke all on function aplikace.prov_zkratka(int), aplikace.prov_od(int), aplikace.prov_do(int) from public, anon, authenticated;

do $$ declare x record; d text; n text; i int; o oid;
  zk constant text := 'case k.provozovna_id when 1 then ''OP'' else ''ZV'' end';
  zk_n constant text := 'aplikace.prov_zkratka(k.provozovna_id)';
begin
  for x in select * from (values
    ('public.app_kresla(date)', array[zk, zk_n]),
    ('public.app_moje_tydny(integer)', array[zk, zk_n]),
    ('aplikace.smeny_tydne(date,integer)', array[zk, zk_n]),
    ('public.app_simulace_vstupy()', array[zk, zk_n]),
    ('public.app_volne_smeny(integer)', array[zk, zk_n,
       'int4range(7, case k.provozovna_id when 1 then 22 else 20 end)', 'int4range(aplikace.prov_od(k.provozovna_id), aplikace.prov_do(k.provozovna_id))']),
    ('public.app_vezmi_volnou(date,integer,integer,integer,integer)', array[
       'k.aktivni and k.provozovna_id in (1, 2))', 'k.aktivni and aplikace.firma_kresla(k.id) = any(aplikace.moje_firmy()))',
       'p_od < 7 or', 'p_od < (select aplikace.prov_od(k.provozovna_id) from analytika.kreslo k where k.id = p_kreslo_id) or',
       '(select case k.provozovna_id when 1 then 22 else 20 end from analytika.kreslo k where k.id = p_kreslo_id)', '(select aplikace.prov_do(k.provozovna_id) from analytika.kreslo k where k.id = p_kreslo_id)',
       'Volný čas jde vzít mezi 7 a 22 h (Zverimex do 20 h).', 'Volný čas jde vzít jen v otevírací době provozovny.']),
    ('public.hodiny_nacist(text)', array[zk, zk_n, 'k.aktivni and k.provozovna_id in (1, 2)),', 'k.aktivni and aplikace.firma_kresla(k.id) = aplikace.firma_holice(v_hid)),']),
    ('public.app_ja()', array['''firmy_vse'',', '''provozovny'', (select jsonb_agg(jsonb_build_object(''id'', p.id, ''zkratka'', p.zkratka, ''nazev'', p.nazev, ''od'', p.otevreno_od, ''do'', p.otevreno_do) order by p.id)
                     from analytika.provozovna p where p.firma_id = any(aplikace.moje_firmy()) or p.firma_id = aplikace.firma_holice(hid)),
    ''firmy_vse'','])
  ) v(fce, zmeny) loop
    o := x.fce::regprocedure; d := pg_get_functiondef(o); n := d;
    for i in 1 .. array_length(x.zmeny, 1) / 2 loop
      if position(x.zmeny[2 * i - 1] in n) = 0 then raise exception '%: místo „%“ jsem nenašel', x.fce, x.zmeny[2 * i - 1]; end if;
      n := replace(n, x.zmeny[2 * i - 1], x.zmeny[2 * i]);
    end loop;
    execute n;
  end loop;
end $$;
