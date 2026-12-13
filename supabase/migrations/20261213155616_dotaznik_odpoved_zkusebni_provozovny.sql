-- První dotazník smí nést i provozovny mateřské zkušební firmy (ZK, ZL) – zkušební data generátoru (13. 12. 2026). Pro Kabinet se nic nemění.
alter table public.dotaznik_odpoved drop constraint dotaznik_odpoved_provozovna_check;
alter table public.dotaznik_odpoved add constraint dotaznik_odpoved_provozovna_check check (provozovna = any (array['OP', 'ZV', 'OBE', 'ZK', 'ZL']));
