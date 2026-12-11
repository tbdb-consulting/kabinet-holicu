-- Převod budoucích rezervací z Reservanta (Keksa 10.–11. 12. 2026). Export (CSV) čte prohlížeč admina, sem přijdou jen řádky.
-- public.app_prevod_reservanto(p_radky, p_rezim, p_cil_holic):
--   'nahled'   – nic nezapíše; vrátí spárování zdrojů s holiči a počty problémů;
--   'zkusebne' – vše vloží jako zkušební data jednomu zkušebnímu holiči, BEZ e-mailů a telefonů (jen jméno a příjmení), e-maily se neřadí;
--   'ostre'    – vloží holičům podle jména zdroje; jen holičům firmy, která má fázi 3 „ostře“; zákazník dostane jeden e-mail s novým odkazem.
-- Řádek: {"z":"2027-02-03T10:00","k":"2027-02-03T11:00","zdroj":"…","jmeno":"…","prijmeni":"…","email":"…","telefon":"…","sluzba":"…","pozn":"…"}
-- Pravidla (návrh 261210_KABINET_prevod_z_reservanta_navrh + rozhodnutí Keksy): délka se zachová, necelá hodina se zaokrouhlí nahoru;
-- začátek v půl zůstane; bez jména = „Zákazník“; bez e-mailu i telefonu = rezervace bez zákazníka v seznamu; souhlas z Reservanta platí,
-- zapíše se čas převodu; příjmení se převádí; „stříhám dámy“ se z exportu nezapíná; vše je služba „Střih“, druh podle názvu služby.
-- Opakovatelnost: holič + začátek už obsazený převedenou rezervací = přeskočí se; obsazený jinou rezervací = kolize (nepřevede se).
-- Rezervace vznikají i mimo rozpis křesel; počet „mimo křeslo“ je ve výsledku.

-- Zákazník, který měl v Reservantu vypnuté upomínky, připomenutí nedostane (z adresáře zákazníků; pripomenuti_do_fronty čte z.pripominat – viz 20261211100000).
alter table aplikace.zakaznik add column if not exists pripominat boolean not null default true;

alter table aplikace.email_zakaznik drop constraint if exists email_zakaznik_typ_check;
alter table aplikace.email_zakaznik add constraint email_zakaznik_typ_check check (typ = any (array['pripomenuti','zruseni','potvrzeni','volny','nabidka','prevod']));

create table if not exists aplikace.prevod_beh (
  id bigint generated always as identity primary key,
  kdy timestamptz not null default now(),
  kdo text,
  rezim text not null,
  souhrn jsonb not null
);
alter table aplikace.prevod_beh enable row level security;
revoke all on aplikace.prevod_beh from public, anon, authenticated;

create or replace function public.app_prevod_reservanto(p_radky jsonb, p_rezim text default 'nahled', p_cil_holic integer default null)
 returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare x record; sou timestamptz; sk timestamptz; adr_je boolean; upo boolean; n_bezsouhl int := 0; n_bezupom int := 0; n_nenal int := 0; hid int; z timestamp; k timestamp; min int; jm text; pj text; em text; tel text; druh text; pozn text; zid bigint; nid bigint; ex aplikace.rezervace_strihu;
  zk boolean := p_rezim = 'zkusebne'; pis boolean := p_rezim in ('zkusebne', 'ostre');
  n_vse int := 0; n_ok int := 0; n_uz int := 0; n_kolize int := 0; n_bezhol int := 0; n_neostre int := 0; n_vadny int := 0; n_minule int := 0;
  n_mimo int := 0; n_bezkont int := 0; n_bezjm int := 0; n_zak int := 0; n_mail int := 0; n_pul int := 0; n_delka int := 0;
  zdroje jsonb := '{}'::jsonb; zd text; q record; telo text; adr text := replace(aplikace.termin_adresa(), '?t=', '?s='); tok text; vysl jsonb; nove bigint[] := '{}';
begin
  perform analytika.over_pristup(array['admin']);
  if p_rezim not in ('nahled', 'zkusebne', 'ostre') then raise exception 'Neznámý režim převodu.'; end if;
  if jsonb_typeof(p_radky) <> 'array' or jsonb_array_length(p_radky) = 0 then raise exception 'Soubor neobsahuje žádné rezervace.'; end if;
  if jsonb_array_length(p_radky) > 5000 then raise exception 'Najednou jde převést nejvýš 5000 rezervací.'; end if;
  if zk and not exists (select 1 from analytika.holic h where h.id = p_cil_holic and h.zkusebni and h.aktivni) then raise exception 'Pro zkoušku nanečisto vyber zkušebního holiče.'; end if;

  for x in select r.v from jsonb_array_elements(p_radky) r(v) loop
    n_vse := n_vse + 1;
    zd := btrim(coalesce(x.v ->> 'zdroj', ''));
    begin z := (x.v ->> 'z')::timestamp; k := (x.v ->> 'k')::timestamp; exception when others then z := null; end;
    if z is null or k is null or k <= z or zd = '' then n_vadny := n_vadny + 1; continue; end if;
    select h.id into hid from analytika.holic h where not h.zkusebni and (upper(btrim(h.jmeno)) = upper(zd) or upper(btrim(coalesce(h.zobrazene, ''))) = upper(zd)) order by h.aktivni desc, h.id limit 1;
    zdroje := jsonb_set(zdroje, array[zd], jsonb_build_object('holic_id', hid, 'pocet', coalesce((zdroje -> zd ->> 'pocet')::int, 0) + 1));
    if hid is null then n_bezhol := n_bezhol + 1; continue; end if;
    if z <= (now() at time zone 'Europe/Prague') then n_minule := n_minule + 1; continue; end if;
    if not zk and aplikace.faze3_stav(hid) <> 'ostre' then n_neostre := n_neostre + 1; if p_rezim = 'ostre' then continue; end if; end if;
    min := (extract(epoch from (k - z)) / 60)::int;
    if min % 60 <> 0 then n_delka := n_delka + 1; k := z + make_interval(hours => ceil(min / 60.0)::int); end if;
    if extract(minute from z) <> 0 then n_pul := n_pul + 1; end if;
    if aplikace.strih_kde(hid, z) is null then n_mimo := n_mimo + 1; end if;
    jm := left(btrim(coalesce(x.v ->> 'jmeno', '')), 40); pj := nullif(left(btrim(coalesce(x.v ->> 'prijmeni', '')), 60), '');
    if jm = '' then jm := 'Zákazník'; n_bezjm := n_bezjm + 1; end if;
    em := nullif(lower(btrim(coalesce(x.v ->> 'email', ''))), ''); tel := nullif(regexp_replace(coalesce(x.v ->> 'telefon', ''), '[^0-9+]', '', 'g'), '');
    if em is not null and (length(em) > 120 or em !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$') then em := null; end if;
    if em is null and tel is null then n_bezkont := n_bezkont + 1; end if;
    druh := case when lower(coalesce(x.v ->> 'sluzba', '')) like '%dámsk%' then 'damsky' else 'pansky' end;
    pozn := nullif(left(btrim(coalesce(x.v ->> 'pozn', '')), 300), '');
    -- adresář zákazníků z Reservanta (nepovinný): skutečné datum souhlasu a volba „posílat upomínky“
    adr_je := coalesce((x.v ->> 'adresar')::boolean, false); sou := null;
    begin sou := (x.v ->> 'souhlas')::timestamp at time zone 'Europe/Prague'; exception when others then sou := null; end;
    upo := coalesce(x.v ->> 'upominky', '') <> 'ne';
    if x.v ? 'adresar' and not adr_je then n_nenal := n_nenal + 1; elsif adr_je and sou is null then n_bezsouhl := n_bezsouhl + 1; end if;
    if not upo then n_bezupom := n_bezupom + 1; end if;
    sk := case when zk then null when x.v ? 'adresar' then sou else now() end;
    if zk then hid := p_cil_holic; em := null; tel := null; end if;
    select * into ex from aplikace.rezervace_strihu r where r.holic_id = hid and r.zacatek = z and r.zruseno is null;
    if found then if ex.puvod = 'reservanto' then n_uz := n_uz + 1; else n_kolize := n_kolize + 1; end if; continue; end if;
    n_ok := n_ok + 1;
    if not pis then continue; end if;
    zid := null;
    if em is not null or tel is not null or zk then
      select c.id into zid from aplikace.zakaznik c where c.holic_id = hid and c.zkusebni = zk
         and ((em is not null and lower(c.email) = em) or (em is null and tel is not null and c.telefon = tel and c.email is null)
              or (zk and c.email is null and c.telefon is null and c.jmeno = jm and coalesce(c.prijmeni, '') = coalesce(pj, ''))) order by c.id limit 1;
      if zid is null then
        insert into aplikace.zakaznik (holic_id, jmeno, prijmeni, email, telefon, zkusebni, souhlas_kdy, pripominat) values (hid, jm, pj, em, tel, zk, sk, upo) returning id into zid;
        n_zak := n_zak + 1;
      else
        update aplikace.zakaznik set prijmeni = coalesce(prijmeni, pj), telefon = coalesce(telefon, tel), souhlas_kdy = coalesce(souhlas_kdy, sk) where id = zid;
      end if;
    end if;
    insert into aplikace.rezervace_strihu (holic_id, zacatek, konec, zakaznik, sluzba, zkusebni, zakaznik_id, puvod, druh, poznamka)
      values (hid, z, k, jm, 'Střih', zk, zid, 'reservanto', druh, pozn) returning id into nid;
    nove := nove || nid;
  end loop;

  -- Ostrý převod: každý zákazník s e-mailem dostane jeden e-mail se svými převedenými termíny a odkazem na zrušení.
  if p_rezim = 'ostre' then
    for q in select c.id, c.email, r0.holic_id, coalesce(h.zobrazene, h.jmeno) holic, coalesce(f.nazev, 'Kabinet holičů') firma, min(r0.id) prvni
               from aplikace.rezervace_strihu r0 join aplikace.zakaznik c on c.id = r0.zakaznik_id and c.email is not null
               join analytika.holic h on h.id = r0.holic_id left join analytika.firma f on f.id = aplikace.firma_holice(r0.holic_id)
              where r0.id = any (nove) group by c.id, c.email, r0.holic_id, h.zobrazene, h.jmeno, f.nazev loop
      telo := E'Dobrý den,\npřecházíme na nový rezervační systém. Váš termín platí beze změny – jen vám ho připomínáme a posíláme nový odkaz, kdybyste ho potřebovali zrušit.';
      for x in select r1.id, r1.zacatek, r1.konec, r1.token from aplikace.rezervace_strihu r1 where r1.id = any (nove) and r1.zakaznik_id = q.id order by r1.zacatek loop
        tok := x.token;
        if tok is null then tok := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''); update aplikace.rezervace_strihu set token = tok where id = x.id; end if;
        telo := telo || E'\n\nTermín: ' || aplikace.termin_text(x.zacatek) || '–' || to_char(x.konec, 'FMHH24:MI') || E'\nZrušení termínu: ' || adr || tok;
      end loop;
      telo := telo || E'\n\nHolič: ' || coalesce(q.holic, '') || E'\nProvozovatel: ' || q.firma || E'\n\nDen předem vám přijde ještě připomenutí.';
      insert into aplikace.email_zakaznik (typ, holic_id, strih_id, komu, predmet, telo, zkusebni)
        values ('prevod', q.holic_id, q.prvni, lower(q.email), 'Váš termín v novém rezervačním systému – ' || q.firma, telo, false);
      n_mail := n_mail + 1;
    end loop;
  end if;

  vysl := jsonb_build_object('rezim', p_rezim, 'radku', n_vse, 'k_prevodu', n_ok, 'uz_prevedeno', n_uz, 'kolize', n_kolize, 'bez_holice', n_bezhol, 'firma_neni_ostre', n_neostre,
    'vadny_radek', n_vadny, 'v_minulosti', n_minule, 'mimo_kreslo', n_mimo, 'bez_kontaktu', n_bezkont, 'bez_jmena', n_bezjm, 'necela_hodina', n_delka, 'zacatek_v_pul', n_pul,
    'novych_zakazniku', n_zak, 'emailu', n_mail, 'bez_souhlasu', n_bezsouhl, 'bez_upominek', n_bezupom, 'neni_v_adresari', n_nenal,
    'zkusebni_holici', (select coalesce(jsonb_agg(jsonb_build_object('id', h.id, 'jmeno', coalesce(h.zobrazene, h.jmeno)) order by h.id), '[]'::jsonb) from analytika.holic h where h.zkusebni and h.aktivni),
    'zdroje', (select coalesce(jsonb_agg(jsonb_build_object('zdroj', e.key, 'pocet', (e.value ->> 'pocet')::int, 'holic_id', (e.value ->> 'holic_id')::int,
        'holic', coalesce(h.zobrazene, h.jmeno), 'aktivni', h.aktivni, 'ma_email', h.email is not null, 'firma', f.nazev, 'faze3', case when h.id is null then null else aplikace.faze3_stav(h.id) end) order by e.key), '[]'::jsonb)
      from jsonb_each(zdroje) e left join analytika.holic h on h.id = (e.value ->> 'holic_id')::int left join analytika.firma f on f.id = h.firma_id));
  if pis then insert into aplikace.prevod_beh (kdo, rezim, souhrn) values (aplikace.kdo(), p_rezim, vysl - 'zdroje'); end if;
  return vysl;
end $function$;
revoke all on function public.app_prevod_reservanto(jsonb, text, integer) from public, anon;
grant execute on function public.app_prevod_reservanto(jsonb, text, integer) to authenticated;

-- Zkoušku nanečisto jde vzít zpět: smaže zkušební převedené rezervace a zákazníky, kteří vznikli jen kvůli nim.
create or replace function public.app_prevod_zkouska_smaz()
 returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare nr int; nz int; ids bigint[];
begin
  perform analytika.over_pristup(array['admin']);
  select coalesce(array_agg(distinct r.zakaznik_id), '{}') into ids from aplikace.rezervace_strihu r where r.zkusebni and r.puvod = 'reservanto' and r.zakaznik_id is not null;
  delete from aplikace.rezervace_strihu r where r.zkusebni and r.puvod = 'reservanto';
  get diagnostics nr = row_count;
  delete from aplikace.zakaznik c where c.zkusebni and c.email is null and c.telefon is null and c.id = any (ids)
     and not exists (select 1 from aplikace.rezervace_strihu r where r.zakaznik_id = c.id);
  get diagnostics nz = row_count;
  insert into aplikace.prevod_beh (kdo, rezim, souhrn) values (aplikace.kdo(), 'smazani_zkousky', jsonb_build_object('rezervaci', nr, 'zakazniku', nz));
  return jsonb_build_object('rezervaci', nr, 'zakazniku', nz);
end $function$;
revoke all on function public.app_prevod_zkouska_smaz() from public, anon;
grant execute on function public.app_prevod_zkouska_smaz() to authenticated;
