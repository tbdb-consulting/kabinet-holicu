-- Stav týdne „vyúčtováno“ = uzavřený týden (Keksa 6. 12. 2026: tlačítko ve správě).
-- Holič týden dál vidí, směny v něm už nejdou brát ani uvolňovat; pohyby směn zůstávají podkladem předpisu.
-- Nově hlídané přechody: vyúčtovat jde jen zveřejněný týden; vyúčtovaný týden nejde rovnou vrátit do úprav ani znovu schválit
-- (smazaly by se směny a pohyby, ze kterých se počítal předpis) – nejdřív se musí znovu otevřít (zpět na „zveřejněno“).
-- Zbytek funkce beze změny (K6).
create or replace function public.app_stav_tydne(p_od date, p_stav text, p_smeny jsonb default null) returns void
language plpgsql security definer set search_path = '' as $$
declare stary text; stare jsonb; n int;
begin
  perform analytika.over_pristup(array['admin', 'majitel']);
  if p_stav not in ('navrh', 'schvaleno', 'zverejneno', 'vyuctovano') then raise exception 'Neznámý stav.'; end if;
  select t.stav into stary from aplikace.tyden t where t.od = p_od;
  if stary is null then raise exception 'Týden % v plánu není.', p_od; end if;
  if p_stav = 'schvaleno' and (p_smeny is null or jsonb_typeof(p_smeny) <> 'array' or length(p_smeny::text) > 200000) then raise exception 'Ke schválení chybí rozpis.'; end if;
  if stary = 'vyuctovano' and p_stav in ('navrh', 'schvaleno') then raise exception 'Týden je uzavřený (vyúčtovaný) – nejdřív ho znovu otevři.'; end if;
  if p_stav = 'vyuctovano' and stary is distinct from 'zverejneno' then raise exception 'Uzavřít jde jen zveřejněný týden.'; end if;
  if p_stav = 'zverejneno' and stary not in ('schvaleno', 'vyuctovano') then raise exception 'Zveřejnit jde jen schválený týden.'; end if;
  if p_stav in ('schvaleno', 'navrh') then
    stare := aplikace.smeny_tydne(p_od);
    if jsonb_array_length(stare) > 0 then
      insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'smeny', p_od::text, stare, case when p_stav = 'schvaleno' then p_smeny end);
    end if;
    delete from aplikace.smena where tyden_od = p_od;
  end if;
  if p_stav = 'schvaleno' then
    begin
      insert into aplikace.smena (tyden_od, kreslo_id, holic_id, den, hod_od, hod_do, druh, rucne)
      select p_od, k.id, h.id, (s->>'d')::int, (s->>'a')::int, (s->>'b')::int,
             case when coalesce((s->>'vyhr')::boolean, false) then 'fix' else 'smena' end, coalesce((s->>'rucne')::boolean, false)
        from jsonb_array_elements(p_smeny) s
        join analytika.kreslo k on k.kod = s->>'kod' and k.aktivni
        join analytika.holic h on h.aktivni and case when s ? 'hid' and jsonb_typeof(s->'hid') = 'number' then h.id = (s->>'hid')::int else h.zobrazene = s->>'j' end;
      get diagnostics n = row_count;
    exception when exclusion_violation then
      raise exception 'Na jednom křesle se dvě směny překrývají – oprav rozpis a schval znovu.';
    end;
    if n <> jsonb_array_length(p_smeny) then
      raise exception 'V rozpisu je směna s neznámým křeslem nebo holičem (% z % uloženo).', n, jsonb_array_length(p_smeny);
    end if;
  end if;
  update aplikace.tyden set stav = p_stav, zmeneno = now(), kdo = aplikace.kdo(),
    schvalil = case when p_stav = 'schvaleno' then aplikace.kdo() when p_stav = 'navrh' then null else schvalil end,
    schvaleno = case when p_stav = 'schvaleno' then now() when p_stav = 'navrh' then null else schvaleno end,
    zverejnil = case when p_stav = 'zverejneno' and stary = 'schvaleno' then aplikace.kdo() when p_stav = 'navrh' then null else zverejnil end,
    zverejneno = case when p_stav = 'zverejneno' and stary = 'schvaleno' then now() when p_stav = 'navrh' then null else zverejneno end
  where od = p_od;
  insert into aplikace.zmena (kdo, oblast, klic, pred, po) values (aplikace.kdo(), 'stav', p_od::text, to_jsonb(stary), to_jsonb(p_stav));
end $$;
