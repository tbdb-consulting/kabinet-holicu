-- Další termín u zákazníka bez kontaktu (Keksa 14. 12. 2026): rezervace z „Další“ si pamatuje střih, ze kterého vznikla,
-- a Můj den podle toho ukáže další termín i tam, kde zákazník nemá záznam (neobjednaný bez e-mailu a telefonu).
alter table aplikace.rezervace_strihu add column if not exists po_strihu_id bigint references aplikace.rezervace_strihu(id) on delete set null;
create index if not exists rezervace_strihu_po_strihu on aplikace.rezervace_strihu (po_strihu_id) where po_strihu_id is not null;
do $$
declare d text; a text; b text;
begin
  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'app_strih_dalsi';
  a := 'zkusebni, zakaznik_id, puvod)'; b := 'zkusebni, zakaznik_id, puvod, po_strihu_id)';
  if position(b in d) = 0 then
    if position(a in d) = 0 or position('r.zakaznik_id, ''dalsi'')' in d) = 0 then raise exception 'app_strih_dalsi má jiné znění, než čekám.'; end if;
    execute replace(replace(d, a, b), 'r.zakaznik_id, ''dalsi'')', 'r.zakaznik_id, ''dalsi'', r.id)');
  end if;
  select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'app_moje_strihy';
  a := '''dalsi'', (select min(s.zacatek)::date from aplikace.rezervace_strihu s where s.zakaznik_id = r.zakaznik_id and s.zruseno is null and s.zacatek::date > r.zacatek::date)';
  b := '''dalsi'', (select min(s.zacatek)::date from aplikace.rezervace_strihu s where (s.zakaznik_id = r.zakaznik_id or s.po_strihu_id = r.id) and s.zruseno is null and s.zacatek::date > r.zacatek::date)';
  if position(b in d) = 0 then
    if position(a in d) = 0 then raise exception 'app_moje_strihy má jiné znění, než čekám.'; end if;
    execute replace(d, a, b);
  end if;
end $$;
-- zkušební rezervace vzniklé před změnou – doplnit vazbu na střih, ze kterého byly objednány
update aplikace.rezervace_strihu n set po_strihu_id = s.id from aplikace.rezervace_strihu s
 where n.puvod = 'dalsi' and n.po_strihu_id is null and n.zakaznik_id is null and n.zkusebni and s.zakaznik_id is null and s.holic_id = n.holic_id
   and s.zakaznik = n.zakaznik and s.zacatek < n.zacatek and s.zacatek::date = (n.vytvoreno at time zone 'Europe/Prague')::date;
