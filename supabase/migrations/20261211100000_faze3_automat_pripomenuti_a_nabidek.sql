-- Automat fáze 3 (Keksa 11. 12. 2026): připomenutí termínů a slíbené nabídky termínů se spouštějí samy.
-- pg_cron každých 15 minut volá aplikace.automat():
--   * připomenutí 24 h před střihem – okno 2 hodiny, takže krátký výpadek nic neztratí (pripomenuto brání dvojímu odeslání);
--   * slíbené nabídky termínů – jednou denně, při prvním běhu po 8:00 pražského času (nezávisle na letním čase).
-- Vypínač: aplikace.faze3_volby.automat (mění admin na obrazovce Zkušební fáze 3, app_automat).
-- Odesílání e-mailů zákazníkům dál není připojené – automat jen plní frontu aplikace.email_zakaznik.

alter table aplikace.faze3_volby add column if not exists automat boolean not null default true;
alter table aplikace.faze3_volby add column if not exists automat_naposled timestamptz;

create table if not exists aplikace.automat_beh (
  id bigint generated always as identity primary key,
  kdy timestamptz not null default now(),
  pripomenuti integer,
  nabidky integer,
  nabidky_spusteny boolean not null default false,
  chyba text
);
alter table aplikace.automat_beh enable row level security;
revoke all on aplikace.automat_beh from public, anon, authenticated;

-- Připomenutí: ostrý režim se bere podle firmy holiče (faze3_firma), ne podle starého faze3_volby.ostra.
create or replace function aplikace.pripomenuti_do_fronty(p_okno interval default '00:30:00'::interval)
 returns integer language plpgsql security definer set search_path to ''
as $function$
declare x record; n int := 0;
begin
  for x in select r.id from aplikace.rezervace_strihu r join aplikace.zakaznik z on z.id = r.zakaznik_id and z.email is not null
            left join aplikace.strih_volby v on v.holic_id = r.holic_id
           where r.zruseno is null and r.pripomenuto is null and coalesce(v.pripominat, true) and coalesce((to_jsonb(z) ->> 'pripominat')::boolean, true)
             and ((r.zkusebni and z.zkusebni) or aplikace.faze3_stav(r.holic_id) = 'ostre')
             and r.zacatek > aplikace.ted(r.zkusebni) + interval '24 hours' - p_okno and r.zacatek <= aplikace.ted(r.zkusebni) + interval '24 hours' loop
    perform aplikace.strih_email('pripomenuti', x.id);
    update aplikace.rezervace_strihu set pripomenuto = now() where id = x.id;
    n := n + 1;
  end loop;
  return n;
end $function$;
revoke all on function aplikace.pripomenuti_do_fronty(interval) from public, anon, authenticated;

create or replace function aplikace.automat()
 returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare pr int; nb int; spust boolean := false; ch text; mist timestamp := (now() at time zone 'Europe/Prague');
begin
  if not coalesce((select f.automat from aplikace.faze3_volby f where f.id = 1), false) then return jsonb_build_object('vypnuto', true); end if;
  begin
    pr := aplikace.pripomenuti_do_fronty(interval '2 hours');
    spust := extract(hour from mist) >= 8 and not exists (
      select 1 from aplikace.automat_beh b where b.nabidky_spusteny and (b.kdy at time zone 'Europe/Prague')::date = mist::date);
    if spust then nb := aplikace.nabidka_pozdeji_do_fronty(); end if;
  exception when others then ch := sqlerrm; pr := null; nb := null; spust := false;
  end;
  if coalesce(pr, 0) > 0 or spust or ch is not null then
    insert into aplikace.automat_beh (pripomenuti, nabidky, nabidky_spusteny, chyba) values (pr, nb, spust, ch);
  end if;
  update aplikace.faze3_volby set automat_naposled = now() where id = 1;
  delete from aplikace.automat_beh where kdy < now() - interval '90 days';
  return jsonb_build_object('pripomenuti', pr, 'nabidky', nb, 'nabidky_spusteny', spust, 'chyba', ch);
end $function$;
revoke all on function aplikace.automat() from public, anon, authenticated;

-- Stav a vypínač pro admina (obrazovka Zkušební fáze 3).
create or replace function public.app_automat(p_zapnout boolean default null)
 returns jsonb language plpgsql security definer set search_path to ''
as $function$
begin
  perform analytika.over_pristup(array['admin']);
  if p_zapnout is not null then
    update aplikace.faze3_volby set automat = p_zapnout, kdy = now(), kdo = aplikace.kdo() where id = 1;
  end if;
  return jsonb_build_object(
    'zapnuto', (select f.automat from aplikace.faze3_volby f where f.id = 1),
    'naposled', (select f.automat_naposled from aplikace.faze3_volby f where f.id = 1),
    'behy', (select coalesce(jsonb_agg(to_jsonb(q)), '[]'::jsonb) from (
        select b.id, b.kdy, b.pripomenuti, b.nabidky, b.nabidky_spusteny, b.chyba from aplikace.automat_beh b order by b.id desc limit 10) q));
end $function$;
revoke all on function public.app_automat(boolean) from public, anon;
grant execute on function public.app_automat(boolean) to authenticated;

select cron.unschedule(jobid) from cron.job where jobname = 'kabinet-automat-faze3';
select cron.schedule('kabinet-automat-faze3', '*/15 * * * *', 'select aplikace.automat()');
