-- Krok 5 (Keksa 10. 12. 2026): založení franšízy a úprava provozovny z aplikace. Jen admin.
-- Nová franšíza = firma + jedna provozovna + křesla + kopie nastavení Kabinetu holičů + fáze 3 vypnutá + volitelně majitel.

create or replace function public.app_fransizy() returns jsonb language plpgsql stable security definer set search_path to '' as $$
begin
  perform analytika.over_pristup(array['admin']);
  return (select jsonb_agg(jsonb_build_object('id', f.id, 'nazev', f.nazev, 'kabinet_vidi', f.kabinet_vidi,
      'holicu', (select count(*) from analytika.holic h where h.firma_id = f.id and h.aktivni),
      'nastaveni', (select count(*) from aplikace.nastaveni n where n.firma_id = f.id),
      'faze3', coalesce((select s.stav from aplikace.faze3_firma s where s.firma_id = f.id), 'vypnuto'),
      'sprava', (select coalesce(jsonb_agg(jsonb_build_object('email', o.email, 'role', o.role) order by o.role, o.email), '[]') from analytika.opravneni o where o.firma_id = f.id and o.role in ('majitel', 'odpovedny')),
      'provozovny', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'nazev', p.nazev, 'adresa', coalesce(p.adresa, ''), 'zkratka', p.zkratka, 'od', p.otevreno_od, 'do', p.otevreno_do,
                        'kresel', (select count(*) from analytika.kreslo k where k.provozovna_id = p.id and k.aktivni)) order by p.id), '[]') from analytika.provozovna p where p.firma_id = f.id)) order by f.id)
          from analytika.firma f);
end $$;

create or replace function public.app_provozovna_uloz(p_id int, p_nazev text, p_adresa text, p_zkratka text, p_od int, p_do int) returns void language plpgsql security definer set search_path to '' as $$
declare p analytika.provozovna; v_nazev text := btrim(coalesce(p_nazev, '')); v_zk text := upper(btrim(coalesce(p_zkratka, '')));
begin
  perform analytika.over_pristup(array['admin']);
  select * into p from analytika.provozovna x where x.id = p_id;
  if p.id is null then raise exception 'Provozovnu jsem nenašel.'; end if;
  if char_length(v_nazev) not between 2 and 40 then raise exception 'Název provozovny má mít 2 až 40 znaků.'; end if;
  if v_zk !~ '^[A-Z]{2,3}$' then raise exception 'Zkratka má být 2 až 3 velká písmena bez diakritiky.'; end if;
  if p_od is null or p_do is null or p_od < 0 or p_do > 24 or p_od >= p_do then raise exception 'Otevírací doba není platná.'; end if;
  if exists (select 1 from analytika.provozovna x where x.id <> p.id and (x.zkratka = v_zk or lower(x.nazev) = lower(v_nazev))) then raise exception 'Jiná provozovna už má stejný název nebo zkratku.'; end if;
  if exists (select 1 from aplikace.smena s join analytika.kreslo k on k.id = s.kreslo_id where k.provozovna_id = p.id
              and aplikace.smena_zacatek(s.tyden_od, s.den, s.hod_od) > now() and (s.hod_od < p_od or s.hod_do > p_do)) then
    raise exception 'V nové otevírací době by nebyly některé budoucí směny. Nejdřív je přesuň nebo uvolni.'; end if;
  update analytika.provozovna set nazev = v_nazev, adresa = nullif(btrim(coalesce(p_adresa, '')), ''), zkratka = v_zk, otevreno_od = p_od, otevreno_do = p_do where id = p.id;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po, firma_id)
  select aplikace.kdo(), 'provozovna', p.id::text, to_jsonb(p), to_jsonb(x), p.firma_id from analytika.provozovna x where x.id = p.id;
end $$;

create or replace function public.app_fransiza_zaloz(p_nazev text, p_provozovna text, p_adresa text, p_zkratka text, p_od int, p_do int, p_kresel int, p_majitel text default null)
returns int language plpgsql security definer set search_path to '' as $$
declare v_nazev text := btrim(coalesce(p_nazev, '')); v_prov text := btrim(coalesce(p_provozovna, '')); v_zk text := upper(btrim(coalesce(p_zkratka, '')));
  v_mail text := nullif(lower(btrim(coalesce(p_majitel, ''))), ''); fid int; pid int;
begin
  perform analytika.over_pristup(array['admin']);
  if char_length(v_nazev) not between 3 and 60 then raise exception 'Název firmy má mít 3 až 60 znaků.'; end if;
  if char_length(v_prov) not between 2 and 40 then raise exception 'Název provozovny má mít 2 až 40 znaků.'; end if;
  if v_zk !~ '^[A-Z]{2,3}$' then raise exception 'Zkratka má být 2 až 3 velká písmena bez diakritiky.'; end if;
  if p_od is null or p_do is null or p_od < 0 or p_do > 24 or p_od >= p_do then raise exception 'Otevírací doba není platná.'; end if;
  if p_kresel is null or p_kresel not between 1 and 20 then raise exception 'Počet křesel má být 1 až 20.'; end if;
  if exists (select 1 from analytika.firma f where lower(f.nazev) = lower(v_nazev)) then raise exception 'Firma s tímhle názvem už existuje.'; end if;
  if exists (select 1 from analytika.provozovna x where x.zkratka = v_zk or lower(x.nazev) = lower(v_prov)) then raise exception 'Jiná provozovna už má stejný název nebo zkratku.'; end if;
  if exists (select 1 from analytika.kreslo k where k.kod ~ ('^' || v_zk || '[0-9]+$')) then raise exception 'Zkratku už používají kódy křesel jiné provozovny.'; end if;
  if v_mail is not null then
    if v_mail !~ '^[^@\s]+@[^@\s]+\.[a-z]{2,}$' then raise exception 'E-mail majitele není platný.'; end if;
    if exists (select 1 from analytika.opravneni o where o.email = v_mail) then raise exception 'Tenhle e-mail už v aplikaci oprávnění má.'; end if;
  end if;
  insert into analytika.firma (nazev) values (v_nazev) returning id into fid;
  insert into analytika.provozovna (firma_id, nazev, adresa, zkratka, otevreno_od, otevreno_do, poznamka)
    values (fid, v_prov, nullif(btrim(coalesce(p_adresa, '')), ''), v_zk, p_od, p_do, 'založeno z aplikace') returning id into pid;
  insert into analytika.kreslo (provozovna_id, kod, poradi, poznamka) select pid, v_zk || n, n, 'založeno z aplikace' from generate_series(1, p_kresel) n;
  insert into aplikace.nastaveni (firma_id, plati_od, data, kdo) select fid, n.plati_od, n.data, 'kopie Kabinetu holičů' from aplikace.nastaveni n where n.firma_id = 1;
  insert into aplikace.faze3_firma (firma_id, stav, kdo) values (fid, 'vypnuto', aplikace.kdo()) on conflict (firma_id) do nothing;
  if v_mail is not null then insert into analytika.opravneni (email, role, firma_id, poznamka) values (v_mail, 'majitel', fid, 'majitel franšízy, založeno z aplikace'); end if;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po, firma_id) values (aplikace.kdo(), 'firmy', 'zalozeni ' || fid, null,
    jsonb_build_object('firma', v_nazev, 'provozovna', v_prov, 'zkratka', v_zk, 'od', p_od, 'do', p_do, 'kresel', p_kresel, 'majitel', v_mail is not null), fid);
  return fid;
end $$;

revoke all on function public.app_fransizy(), public.app_provozovna_uloz(int, text, text, text, int, int), public.app_fransiza_zaloz(text, text, text, text, int, int, int, text) from public, anon;
grant execute on function public.app_fransizy(), public.app_provozovna_uloz(int, text, text, text, int, int), public.app_fransiza_zaloz(text, text, text, text, int, int, int, text) to authenticated;
