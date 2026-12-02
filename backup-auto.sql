-- Sauvegarde automatique du soir (à exécuter APRÈS supabase.sql) : Supabase > SQL Editor > Run

alter table public.shops add column if not exists backup_email    text;
alter table public.shops add column if not exists backup_whatsapp text;
alter table public.shops add column if not exists backup_hour     integer not null default 21;  -- heure UTC (= Abidjan)
alter table public.shops add column if not exists backup_on       boolean not null default false;
alter table public.shops add column if not exists last_backup_day date;

-- Historique de 30 jours : une copie par jour, mise à jour à chaque changement de données
create table if not exists public.shop_backups (
  shop       text not null references public.shops(code) on delete cascade,
  day        date not null,
  data       jsonb not null,
  created_at timestamptz not null default now(),
  primary key (shop, day)
);
alter table public.shop_backups enable row level security;

create or replace function public._snapshot_shop() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into shop_backups (shop, day, data) values (new.code, (now() at time zone 'utc')::date, new.data)
  on conflict (shop, day) do update set data = excluded.data, created_at = now();
  delete from shop_backups where shop = new.code and day < (now() at time zone 'utc')::date - 30;
  return new;
end $$;
revoke all on function public._snapshot_shop() from public, anon, authenticated;

drop trigger if exists trg_snapshot_shop on public.shops;
create trigger trg_snapshot_shop after update of data on public.shops
for each row when (new.data is distinct from old.data) execute function public._snapshot_shop();

-- Appelée par l'application : enregistre e-mail, WhatsApp, heure (UTC) et activation
create or replace function public.sync_set_backup(p_shop text, p_secret text, p_email text, p_wa text, p_hour integer, p_on boolean)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare st text;
begin
  st := _shop_auth(p_shop, p_secret);
  if st <> 'ok' then return jsonb_build_object('status', st); end if;
  if p_hour is null or p_hour < 0 or p_hour > 23 then return jsonb_build_object('status', 'bad_hour'); end if;
  update shops set
    backup_email    = nullif(left(trim(coalesce(p_email, '')), 200), ''),
    backup_whatsapp = nullif(regexp_replace(coalesce(p_wa, ''), '[^0-9]', '', 'g'), ''),
    backup_hour     = p_hour,
    backup_on       = coalesce(p_on, false)
  where code = p_shop;
  return jsonb_build_object('status', 'ok');
end $$;
revoke all on function public.sync_set_backup(text, text, text, text, integer, boolean) from public;
grant execute on function public.sync_set_backup(text, text, text, text, integer, boolean) to anon;

-- ===== Planification (à lancer à part, après avoir déployé la fonction, en remplaçant les 2 valeurs) =====
-- create extension if not exists pg_cron;
-- create extension if not exists pg_net;
-- select cron.schedule('nightly-backup', '0 * * * *', $$
--   select net.http_post(
--     url     := 'https://REFERENCE_PROJET.supabase.co/functions/v1/nightly-backup',
--     headers := jsonb_build_object('Content-Type', 'application/json', 'x-cron-secret', 'VOTRE_CRON_SECRET'),
--     body    := '{}'::jsonb);
-- $$);
