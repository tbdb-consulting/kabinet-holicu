-- Dotazník pro holiče, přestavba 28. 11. 2026 (Keksa):
--  * otázka 2: k přezdívce z Reservanta i jméno a příjmení (povinné) → sloupec cele_jmeno, parametr p_cele_jmeno;
--  * otázky 3–5b: pořadí délek bloků (3 / 4 / 6 h), počet směn týdně zvlášť pro 3h a 4h bloky
--    a dvě mřížky přání (3h a 4h) → sloupec bloky, parametr p_bloky:
--    {"poradi":[4,3], "smeny_tyden":{"3":5,"4":4}, "prani":{"3":{"Po":{"8":3,...},...},"4":{...}}};
--    s p_bloky se nevyžaduje stará mřížka (p_prani / p_prani_blok);
--  * poznámky můžou být dlouhé (diktování): poznámka k otázce až 10 000 znaků, klíč i „5b“; p_dalsi až 20 000 znaků.
-- Nové parametry jsou nepovinné, takže stávající stránka ukládá dál. Nasadit dřív, než se zveřejní nová stránka.

alter table public.dotaznik_odpoved add column cele_jmeno text;
alter table public.dotaznik_odpoved add column bloky jsonb;

drop function public.odeslat_dotaznik(text, text, integer, jsonb, text, jsonb, jsonb, integer, integer, integer, text, jsonb, jsonb, jsonb, integer, jsonb, integer, jsonb, jsonb, text, text, jsonb);

create function public.odeslat_dotaznik(
  p_jmeno text, p_provozovna text, p_hodin integer, p_prani jsonb default null,
  p_poznamka text default null, p_delka jsonb default null, p_prani3 jsonb default null,
  p_smen integer default null, p_odhad_volno integer default null, p_hodin_3m integer default null,
  p_sloty_stav text default null, p_sloty jsonb default null, p_dalsi jsonb default null,
  p_nemuzu jsonb default null, p_blok integer default null, p_prani_blok jsonb default null,
  p_hodin_prumer integer default null, p_sloty_rez jsonb default null,
  p_najem jsonb default null, p_email text default null, p_telefon text default null,
  p_poznamky jsonb default null, p_cele_jmeno text default null, p_bloky jsonb default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  d text;
  b text;
  w text;
  v jsonb;
  mi int;
  ma int;
  zac int[];
  dl int;
begin
  if p_bloky is not null then
    -- nově: pořadí délek, směny týdně a mřížky pro 3h i 4h bloky
    if jsonb_typeof(p_bloky) <> 'object' or length(p_bloky::text) > 3000 then
      raise exception 'chybné bloky';
    end if;
    if jsonb_typeof(p_bloky -> 'poradi') is distinct from 'array'
       or jsonb_array_length(p_bloky -> 'poradi') not between 1 and 4
       or exists (select 1 from jsonb_array_elements(p_bloky -> 'poradi') x
                  where jsonb_typeof(x) <> 'number' or (x::text)::int not in (3, 4, 6, 12))
       or (select count(distinct x::text) from jsonb_array_elements(p_bloky -> 'poradi') x)
          <> jsonb_array_length(p_bloky -> 'poradi') then
      raise exception 'chybné pořadí bloků';
    end if;
    foreach dl in array array[3, 4] loop
      v := p_bloky -> 'smeny_tyden' -> dl::text;
      if v is null or jsonb_typeof(v) <> 'number' or (v::text)::int not between 0 and 20 then
        raise exception 'chybný počet směn týdně pro % h', dl;
      end if;
      zac := case dl when 3 then array[8,11,14,17] else array[8,12,16] end;
      if jsonb_typeof(p_bloky -> 'prani' -> dl::text) is distinct from 'object' then
        raise exception 'chybí přání pro % h bloky', dl;
      end if;
      foreach d in array array['Po','Ut','St','Ct','Pa'] loop
        if jsonb_typeof(p_bloky -> 'prani' -> dl::text -> d) is distinct from 'object'
           or (select count(*) from jsonb_object_keys(p_bloky -> 'prani' -> dl::text -> d)) <> array_length(zac, 1) then
          raise exception 'chybí nebo přebývá volba % h u dne %', dl, d;
        end if;
        foreach mi in array zac loop
          v := p_bloky -> 'prani' -> dl::text -> d -> mi::text;
          if v is null or jsonb_typeof(v) <> 'number' or (v::text)::int not in (0, 1, 2, 3) then
            raise exception 'chybí nebo je chybná volba % h % %', dl, d, mi;
          end if;
        end loop;
      end loop;
    end loop;
  elsif p_blok is not null or p_prani_blok is not null then
    -- postaru: délka bloku + jedna mřížka
    zac := case p_blok when 3 then array[8,11,14,17] when 4 then array[8,12,16]
                       when 6 then array[8,14] when 12 then array[8] end;
    if zac is null then
      raise exception 'chybná délka bloku';
    end if;
    if jsonb_typeof(p_prani_blok) is distinct from 'object' then
      raise exception 'prani_blok musí být objekt';
    end if;
    foreach d in array array['Po','Ut','St','Ct','Pa'] loop
      if jsonb_typeof(p_prani_blok -> d) is distinct from 'object'
         or (select count(*) from jsonb_object_keys(p_prani_blok -> d)) <> array_length(zac, 1) then
        raise exception 'chybí nebo přebývá volba u dne %', d;
      end if;
      foreach mi in array zac loop
        v := p_prani_blok -> d -> mi::text;
        if v is null or jsonb_typeof(v) <> 'number' or (v::text)::int not in (0, 1, 2, 3) then
          raise exception 'chybí nebo je chybná volba % %', d, mi;
        end if;
      end loop;
    end loop;
  else
    -- nejstarší: mřížka 4h (R/S/O)
    if jsonb_typeof(p_prani) is distinct from 'object' then
      raise exception 'prani musí být objekt';
    end if;
    foreach d in array array['Po','Ut','St','Ct','Pa'] loop
      foreach b in array array['R','S','O'] loop
        v := p_prani -> d -> b;
        if v is null or jsonb_typeof(v) <> 'number' or (v::text)::int not in (0, 1, 2, 3) then
          raise exception 'chybí nebo je chybná volba % %', d, b;
        end if;
      end loop;
    end loop;
  end if;
  if p_prani3 is not null then
    if jsonb_typeof(p_prani3) <> 'object' then
      raise exception 'prani3 musí být objekt';
    end if;
    foreach d in array array['Po','Ut','St','Ct','Pa'] loop
      foreach b in array array['A','B','C','D'] loop
        v := p_prani3 -> d -> b;
        if v is null or jsonb_typeof(v) <> 'number' or (v::text)::int not in (0, 1, 2, 3) then
          raise exception 'chybí nebo je chybná volba 3h % %', d, b;
        end if;
      end loop;
    end loop;
  end if;
  if p_hodin is null or p_hodin < 0 or p_hodin > 400 then
    raise exception 'chybný počet hodin';
  end if;
  if p_delka is not null then
    if jsonb_typeof(p_delka) <> 'object' then
      raise exception 'delka musí být objekt';
    end if;
    for d in select jsonb_object_keys(p_delka) loop
      if d not in ('Po','Ut','St','Ct','Pa') then
        raise exception 'neznámý den %', d;
      end if;
      if jsonb_typeof(p_delka -> d -> 'min') <> 'number' or jsonb_typeof(p_delka -> d -> 'max') <> 'number' then
        raise exception 'chybí délka u dne %', d;
      end if;
      mi := (p_delka -> d ->> 'min')::int;
      ma := (p_delka -> d ->> 'max')::int;
      if mi < 1 or ma > 12 or mi > ma then
        raise exception 'chybná délka u dne %', d;
      end if;
    end loop;
  end if;
  if p_smen is not null and (p_smen < 0 or p_smen > 60) then
    raise exception 'chybný počet směn';
  end if;
  if p_odhad_volno is not null and (p_odhad_volno < 0 or p_odhad_volno > 100) then
    raise exception 'chybný odhad volných křesel';
  end if;
  if p_hodin_3m is not null and (p_hodin_3m < 0 or p_hodin_3m > 1500) then
    raise exception 'chybné hodiny za 3 měsíce';
  end if;
  if p_hodin_prumer is not null and (p_hodin_prumer < 0 or p_hodin_prumer > 300) then
    raise exception 'chybné obvyklé hodiny za měsíc';
  end if;
  if p_sloty_stav is not null and p_sloty_stav not in ('ano', 'ne') then
    raise exception 'chybný stav obsazených hodin';
  end if;
  if p_sloty is not null then
    if jsonb_typeof(p_sloty) <> 'object' or (select count(*) from jsonb_object_keys(p_sloty)) > 13 then
      raise exception 'sloty musí být objekt s nejvýš 13 týdny';
    end if;
    for w in select jsonb_object_keys(p_sloty) loop
      if w !~ '^\d{4}-\d{2}-\d{2}$' or jsonb_typeof(p_sloty -> w) <> 'object' then
        raise exception 'chybný týden %', w;
      end if;
      for d in select jsonb_object_keys(p_sloty -> w) loop
        if d not in ('Po','Ut','St','Ct','Pa') or jsonb_typeof(p_sloty -> w -> d) <> 'array'
           or jsonb_array_length(p_sloty -> w -> d) > 15 then
          raise exception 'chybný den % %', w, d;
        end if;
        if exists (select 1 from jsonb_array_elements(p_sloty -> w -> d) x
                   where jsonb_typeof(x) <> 'number' or (x::text)::numeric not between 7 and 21) then
          raise exception 'chybná hodina % %', w, d;
        end if;
      end loop;
    end loop;
  end if;
  if p_sloty_rez is not null then
    if jsonb_typeof(p_sloty_rez) <> 'object' or (select count(*) from jsonb_object_keys(p_sloty_rez)) > 13 then
      raise exception 'sloty_rez musí být objekt s nejvýš 13 týdny';
    end if;
    for w in select jsonb_object_keys(p_sloty_rez) loop
      if w !~ '^\d{4}-\d{2}-\d{2}$' or jsonb_typeof(p_sloty_rez -> w) <> 'object' then
        raise exception 'chybný týden %', w;
      end if;
      for d in select jsonb_object_keys(p_sloty_rez -> w) loop
        if d not in ('Po','Ut','St','Ct','Pa') or jsonb_typeof(p_sloty_rez -> w -> d) <> 'array'
           or jsonb_array_length(p_sloty_rez -> w -> d) > 15 then
          raise exception 'chybný den % %', w, d;
        end if;
        if exists (select 1 from jsonb_array_elements(p_sloty_rez -> w -> d) x
                   where jsonb_typeof(x) <> 'number' or (x::text)::numeric not between 7 and 21) then
          raise exception 'chybná hodina % %', w, d;
        end if;
      end loop;
    end loop;
  end if;
  if p_dalsi is not null then
    if jsonb_typeof(p_dalsi) <> 'object' or length(p_dalsi::text) > 20000 then
      raise exception 'chybné další fáze';
    end if;
    if p_dalsi ? 'funkce' and (jsonb_typeof(p_dalsi -> 'funkce') <> 'array' or exists (
        select 1 from jsonb_array_elements_text(p_dalsi -> 'funkce') f
        where f not in ('chat','nabidnout','prevzit','moji_zakaznici','zruseni','interval','eet'))) then
      raise exception 'neznámá funkce';
    end if;
  end if;
  if p_nemuzu is not null then
    if jsonb_typeof(p_nemuzu) <> 'object' then
      raise exception 'nemuzu musí být objekt';
    end if;
    for d in select jsonb_object_keys(p_nemuzu) loop
      if d not in ('Po','Ut','St','Ct','Pa') or jsonb_typeof(p_nemuzu -> d) <> 'array'
         or jsonb_array_length(p_nemuzu -> d) > 15 then
        raise exception 'chybný den nemůže %', d;
      end if;
      if exists (select 1 from jsonb_array_elements(p_nemuzu -> d) x
                 where jsonb_typeof(x) <> 'number' or (x::text)::numeric not between 7 and 21) then
        raise exception 'chybná hodina nemůže %', d;
      end if;
    end loop;
  end if;
  if p_najem is not null then
    if jsonb_typeof(p_najem) <> 'object' or length(p_najem::text) > 500 then
      raise exception 'chybný nájem';
    end if;
    if p_najem ? 'prumer' and jsonb_typeof(p_najem -> 'prumer') <> 'null' and (jsonb_typeof(p_najem -> 'prumer') <> 'number'
       or (p_najem ->> 'prumer')::numeric not between 0 and 50000) then
      raise exception 'chybný průměrný nájem';
    end if;
    if p_najem ? 'vyhradni' and jsonb_typeof(p_najem -> 'vyhradni') <> 'null'
       and coalesce(p_najem ->> 'vyhradni', '') not in ('ano', 'castecne', 'ne') then
      raise exception 'chybná odpověď na výhradní křeslo';
    end if;
    if p_najem ? 'vyhradni_castka' and jsonb_typeof(p_najem -> 'vyhradni_castka') <> 'null'
       and (jsonb_typeof(p_najem -> 'vyhradni_castka') <> 'number' or (p_najem ->> 'vyhradni_castka')::numeric not between 0 and 50000) then
      raise exception 'chybná částka za výhradní křeslo';
    end if;
    if p_najem ? 'mesice' then
      if jsonb_typeof(p_najem -> 'mesice') <> 'object' or (select count(*) from jsonb_object_keys(p_najem -> 'mesice')) > 3 then
        raise exception 'nájem po měsících: nejvýš 3 měsíce';
      end if;
      for w in select jsonb_object_keys(p_najem -> 'mesice') loop
        if w !~ '^\d{4}-\d{2}$' or jsonb_typeof(p_najem -> 'mesice' -> w) <> 'number'
           or (p_najem -> 'mesice' ->> w)::numeric not between 0 and 50000 then
          raise exception 'chybný nájem za měsíc %', w;
        end if;
      end loop;
    end if;
  end if;
  if p_email is not null and (length(p_email) > 200 or lower(trim(p_email)) !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$') then
    raise exception 'chybný e-mail';
  end if;
  if p_telefon is not null and regexp_replace(p_telefon, '[^0-9+]', '', 'g') !~ '^\+?[0-9]{9,15}$' then
    raise exception 'chybný telefon';
  end if;
  if p_cele_jmeno is not null and length(trim(p_cele_jmeno)) > 120 then
    raise exception 'chybné jméno a příjmení';
  end if;
  if p_poznamka is not null and length(p_poznamka) > 20000 then
    raise exception 'příliš dlouhá poznámka';
  end if;
  if p_poznamky is not null then
    if jsonb_typeof(p_poznamky) <> 'object' or length(p_poznamky::text) > 100000 then
      raise exception 'chybné poznámky';
    end if;
    if exists (select 1 from jsonb_each(p_poznamky) e
               where e.key !~ '^[0-9]{1,2}b?$' or jsonb_typeof(e.value) <> 'string' or length(e.value #>> '{}') > 10000) then
      raise exception 'chybná poznámka k otázce';
    end if;
  end if;
  -- omezení zahlcení: nejvýš 20 odpovědí za minutu celkem
  if (select count(*) from public.dotaznik_odpoved where vytvoreno > now() - interval '1 minute') >= 20 then
    raise exception 'příliš mnoho odpovědí, zkuste to za chvíli';
  end if;
  insert into public.dotaznik_odpoved (jmeno, provozovna, hodin, prani, poznamka, delka, prani3,
                                       smen, odhad_volno, hodin_3m, sloty_stav, sloty, dalsi, nemuzu,
                                       blok, prani_blok, hodin_prumer, sloty_rez, najem, email, telefon, poznamky,
                                       cele_jmeno, bloky)
  values (trim(p_jmeno), p_provozovna, p_hodin, p_prani, nullif(trim(p_poznamka), ''), p_delka, p_prani3,
          p_smen, p_odhad_volno, p_hodin_3m, p_sloty_stav, p_sloty, p_dalsi, p_nemuzu,
          p_blok, p_prani_blok, p_hodin_prumer, p_sloty_rez, p_najem,
          nullif(lower(trim(p_email)), ''), nullif(regexp_replace(coalesce(p_telefon, ''), '[^0-9+]', '', 'g'), ''),
          nullif(p_poznamky, '{}'::jsonb), nullif(trim(p_cele_jmeno), ''), p_bloky);
end;
$$;

revoke all on function public.odeslat_dotaznik(text, text, integer, jsonb, text, jsonb, jsonb, integer, integer, integer, text, jsonb, jsonb, jsonb, integer, jsonb, integer, jsonb, jsonb, text, text, jsonb, text, jsonb) from public;
grant execute on function public.odeslat_dotaznik(text, text, integer, jsonb, text, jsonb, jsonb, integer, integer, integer, text, jsonb, jsonb, jsonb, integer, jsonb, integer, jsonb, jsonb, text, text, jsonb, text, jsonb) to anon, authenticated;

-- pohled (select *) se při přidání sloupce sám nerozšíří
create or replace view public.dotaznik_posledni
with (security_invoker = true) as
select distinct on (lower(jmeno)) *
from public.dotaznik_odpoved
order by lower(jmeno), vytvoreno desc;

revoke all on public.dotaznik_posledni from anon, authenticated;
