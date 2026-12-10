-- Anonymizovaní zákazníci z historie Reservanta (Keksa 10. 12. 2026): výchozí stav pro pozdější posouzení vlivu aplikace.
-- Zdroj analytika.rezervace_hist (zákazník je tam jen pod anonymním kódem). Bez jmen a kontaktů.

-- Každá návštěva zákazníka s pořadím a odstupem od předchozí.
create or replace view analytika.v_zakaznik_navsteva with (security_invoker = true) as
select r.zakaznik as zakaznik_kod, r.zacatek, r.zacatek::date as den, extract(year from r.zacatek)::int as rok, r.holic_zdroj as holic,
       case when r.sluzba ilike 'Dám%' then 'damsky' else 'pansky' end as druh, r.castka,
       row_number() over w as poradi,
       (r.zacatek::date - lag(r.zacatek::date) over w) as dni_od_predchozi,
       lag(r.holic_zdroj) over w as predchozi_holic
  from analytika.rezervace_hist r
 where r.zakaznik is not null and coalesce(r.dostavil, '') <> 'Nedostavil se'
window w as (partition by r.zakaznik order by r.zacatek);

-- Jeden řádek na zákazníka a rok.
create table if not exists analytika.zakaznik_rok (
  zakaznik_kod text not null, rok int not null, navstev int not null, prvni date not null, posledni date not null,
  holicu int not null, hlavni_holic text, podil_hlavniho numeric(4,2), damsky int not null, utrata numeric,
  median_odstup_dni numeric, novy boolean not null, byl_predchozi_rok boolean not null, prisel_dalsi_rok boolean,
  primary key (zakaznik_kod, rok));
comment on table analytika.zakaznik_rok is 'Anonymizovaní zákazníci z historie Reservanta po rocích (zdroj rezervace_hist, 2. 1. 2024 – 26. 11. 2026). novy = první návštěva v historii je v tomto roce; prisel_dalsi_rok je null u posledního roku. Přepočet: select analytika.zakaznik_rok_prepocitej().';
alter table analytika.zakaznik_rok enable row level security;

create or replace function analytika.zakaznik_rok_prepocitej() returns int language plpgsql security definer set search_path to '' as $$
declare n int; maxrok int;
begin
  select max(rok) into maxrok from analytika.v_zakaznik_navsteva;
  delete from analytika.zakaznik_rok where true;
  insert into analytika.zakaznik_rok
  with a as (select zakaznik_kod, rok, count(*) navstev, min(den) prvni, max(den) posledni, count(distinct holic) holicu,
                    mode() within group (order by holic) hlavni, count(*) filter (where druh = 'damsky') damsky, sum(castka) utrata,
                    percentile_cont(0.5) within group (order by dni_od_predchozi) filter (where dni_od_predchozi > 0) med,
                    bool_or(poradi = 1) novy
               from analytika.v_zakaznik_navsteva group by 1, 2)
  select a.zakaznik_kod, a.rok, a.navstev, a.prvni, a.posledni, a.holicu, a.hlavni,
         round((select count(*) from analytika.v_zakaznik_navsteva v where v.zakaznik_kod = a.zakaznik_kod and v.rok = a.rok and v.holic = a.hlavni)::numeric / a.navstev, 2),
         a.damsky, a.utrata, round(a.med::numeric, 0), a.novy,
         exists (select 1 from a p where p.zakaznik_kod = a.zakaznik_kod and p.rok = a.rok - 1),
         case when a.rok < maxrok then exists (select 1 from a d where d.zakaznik_kod = a.zakaznik_kod and d.rok = a.rok + 1) end
    from a;
  get diagnostics n = row_count; return n;
end $$;
revoke all on function analytika.zakaznik_rok_prepocitej() from public, anon, authenticated;
select analytika.zakaznik_rok_prepocitej();

-- Přehled návratnosti za rok: select * from analytika.prehled_navratnosti(2025);  nebo po holičích: …(2025, true)
create or replace function analytika.prehled_navratnosti(p_rok int, p_po_holicich boolean default false)
returns table (skupina text, zakazniku bigint, navstev bigint, navstev_na_zakaznika numeric, jen_jednou_pct numeric, dvakrat_az_trikrat_pct numeric,
               ctyrikrat_az_sedmkrat_pct numeric, osmkrat_a_vic_pct numeric, median_odstup_dni numeric, novych_pct numeric, vratilo_se_z_minuleho_roku_pct numeric,
               prislo_i_dalsi_rok_pct numeric, vernych_jednomu_holici_pct numeric)
language sql stable security definer set search_path to '' as $$
  select coalesce(case when p_po_holicich then z.hlavni_holic end, 'všichni'), count(*), sum(z.navstev), round(avg(z.navstev), 1),
         round(100.0 * count(*) filter (where z.navstev = 1) / count(*), 0), round(100.0 * count(*) filter (where z.navstev between 2 and 3) / count(*), 0),
         round(100.0 * count(*) filter (where z.navstev between 4 and 7) / count(*), 0), round(100.0 * count(*) filter (where z.navstev >= 8) / count(*), 0),
         (percentile_cont(0.5) within group (order by z.median_odstup_dni))::numeric(6,0),
         round(100.0 * count(*) filter (where z.novy) / count(*), 0), round(100.0 * count(*) filter (where z.byl_predchozi_rok) / count(*), 0),
         round(100.0 * count(*) filter (where z.prisel_dalsi_rok) / nullif(count(*) filter (where z.prisel_dalsi_rok is not null), 0), 0),
         round(100.0 * count(*) filter (where z.navstev >= 2 and z.holicu = 1) / nullif(count(*) filter (where z.navstev >= 2), 0), 0)
    from analytika.zakaznik_rok z where z.rok = p_rok
   group by 1 order by 2 desc
$$;
revoke all on function analytika.prehled_navratnosti(int, boolean) from public, anon, authenticated;
