-- Pohled holiče: Moje nastavení jen ke čtení pro majitele, provozního a admina (Keksa 20. 12. 2026).
-- Jen čte. Nevrací číslo účtu holiče ani tajný odkaz na kalendář (jen zda existují);
-- provozní navíc nedostane žádnou částku (tlačítka částek, storno) ani přihlašovací e-mail.
create or replace function public.app_holic_nastaveni(p_holic_id integer)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare
  r text := coalesce(analytika.moje_role(), '');
  smi_c boolean;
  h analytika.holic%rowtype;
  s aplikace.strih_volby%rowtype;
  o aplikace.oznameni_volby%rowtype;
begin
  if auth.uid() is null then raise exception 'Nejsi přihlášený.' using errcode = '42501'; end if;
  if r not in ('admin', 'majitel', 'odpovedny') then raise exception 'Nastavení holiče vidí jen majitel a provozní.' using errcode = '42501'; end if;
  select * into h from analytika.holic where id = p_holic_id;
  if h.id is null or not aplikace.vidim_holice(p_holic_id) then raise exception 'Holič nenalezen.' using errcode = '42501'; end if;
  smi_c := r in ('admin', 'majitel');
  select * into s from aplikace.strih_volby where holic_id = h.id;
  select * into o from aplikace.oznameni_volby where email = h.email;
  return jsonb_build_object(
    'holic_id', h.id, 'castky', smi_c,
    'udaje', jsonb_build_object('jmeno', coalesce(nullif(h.zobrazene, ''), h.jmeno), 'cele_jmeno', h.cele_jmeno,
      'email', case when smi_c then h.email end, 'ma_email', h.email is not null, 'telefon', h.telefon, 'jazyk', h.jazyk,
      'provozovna', (select p.nazev from analytika.provozovna p where p.id = h.provozovna_id),
      'provozovna2', (select p.nazev from analytika.provozovna p where p.id = h.provozovna2_id)),
    'zakaznici', jsonb_build_object('bez_preference', h.bez_preference, 'pansky', h.strih_pansky, 'damsky', h.strih_damsky, 'trainee', h.trainee,
      'o_mne', h.o_mne, 'skryt', h.skryt_objednani),
    'storno', jsonb_build_object('zapnuto', coalesce(s.storno, false), 'hodin', coalesce(s.storno_hodin, 24),
      'castka', case when smi_c then s.storno_castka end),
    'emaily', jsonb_build_object('pripominat', coalesce(s.pripominat, true), 'nabizet', coalesce(s.nabizet_termin, true),
      'zruseni_emailem', coalesce(s.zruseni_emailem, true), 'zruseni_nabidnout', coalesce(s.zruseni_nabidnout, true), 'nabidka_dni', coalesce(s.nabidka_dni, 25),
      'vlastni', jsonb_build_object('potvrzeni', nullif(btrim(coalesce(s.text_potvrzeni, '')), '') is not null,
        'pripomenuti', nullif(btrim(coalesce(s.text_pripomenuti, '')), '') is not null,
        'zruseni', nullif(btrim(coalesce(s.text_zruseni, '')), '') is not null,
        'nabidka', nullif(btrim(coalesce(s.text_nabidka, '')), '') is not null)),
    'platby', (select jsonb_build_object('ma_ucet', v.iban is not null, 'castky', case when smi_c then to_jsonb(v.castky) end)
                 from (select (select p.iban from aplikace.prijem_volby p where p.holic_id = h.id) iban,
                              coalesce((select p.castky from aplikace.prijem_volby p where p.holic_id = h.id), '{400,500,600,700}'::integer[]) castky) v),
    'oznameni', jsonb_build_object('zarizeni', (select count(*) from aplikace.oznameni_odber d where d.email = h.email),
      'zpravy', coalesce(o.zpravy, true), 'rezervace', coalesce(o.rezervace, true),
      'klid', o.email is null or o.klid_od is not null, 'klid_od', coalesce(o.klid_od, 21), 'klid_do', coalesce(o.klid_do, 7)),
    'kalendar', jsonb_build_object('ma_odkaz', exists (select 1 from aplikace.kalendar_odkaz k where k.holic_id = h.id)));
end $$;
revoke all on function public.app_holic_nastaveni(integer) from public, anon;
grant execute on function public.app_holic_nastaveni(integer) to authenticated;
notify pgrst, 'reload schema';
