-- K10 (úklid, Keksa 5. 12. 2026): ukázkový model je z webu pryč, s ním i poslední zbytky vedení osob jménem.
-- Osobní přednost je od K5 u holiče (analytika.holic.prednost, app_uloz_prednost); aplikace.osoba už nikdo nečte ani nezapisuje.
-- Původní obsah tabulky a nastavení je zálohovaný v aplikace.zmena.

insert into aplikace.zmena (kdo, oblast, klic, pred, po)
select 'Claude (K10 úklid)', 'osoba-zruseno', o.jmeno, to_jsonb(o), null from aplikace.osoba o;

drop trigger if exists osoba_do_holice on aplikace.osoba;
drop function if exists analytika.osoba_do_holice();
drop function if exists public.app_uloz_osobu(text, jsonb);
drop table aplikace.osoba;

create or replace function public.app_nacti(p_mesic date) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare m date := aplikace.mesic(p_mesic); r text := analytika.moje_role(); v jsonb;
begin
  perform analytika.over_pristup(array['admin', 'majitel', 'odpovedny']);
  select jsonb_build_object(
    'role', r,
    'mesic', m,
    'nastaveni', (select jsonb_build_object('plati_od', n.plati_od, 'data', n.data, 'kdo', n.kdo, 'kdy', n.kdy)
                  from aplikace.nastaveni n where n.plati_od <= p_mesic order by n.plati_od desc limit 1),
    'verze', (select coalesce(jsonb_agg(jsonb_build_object('plati_od', n.plati_od, 'kdo', n.kdo, 'kdy', n.kdy) order by n.plati_od desc), '[]') from aplikace.nastaveni n),
    'rozpis', (select to_jsonb(z) - 'smeny' from aplikace.rozpis z where z.mesic = m)
  ) into v;
  return v;
end $$;

-- pole ukázkového rozpisu v nastavení (kresel, kresel3, maxDen) už nic nečte
insert into aplikace.zmena (kdo, oblast, klic, pred, po)
select 'Claude (K10 úklid)', 'nastaveni', n.plati_od::text, n.data, n.data - 'kresel' - 'kresel3' - 'maxDen'
  from aplikace.nastaveni n where n.data ?| array['kresel', 'kresel3', 'maxDen'];
update aplikace.nastaveni set data = data - 'kresel' - 'kresel3' - 'maxDen' where data ?| array['kresel', 'kresel3', 'maxDen'];
