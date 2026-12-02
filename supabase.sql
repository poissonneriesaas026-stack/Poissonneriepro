-- Poissonnerie Pro : backend SaaS (Supabase)
-- Étape A : remplacez CHANGEZ_MOI (ligne "master_hash" plus bas) par VOTRE code maître concepteur.
-- Étape B (tableau de bord admin.html inclus) : collez tout dans Supabase > SQL Editor > Run. Relancer le script est sans danger.

create extension if not exists pgcrypto with schema extensions;

-- ===== Tables =====
create table if not exists public.shops (
  code        text primary key,
  secret_hash text not null,
  data        jsonb not null default '{}'::jsonb,
  version     integer not null default 0,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
alter table public.shops add column if not exists trial_until       timestamptz not null default now();
alter table public.shops add column if not exists license_until     timestamptz;
alter table public.shops add column if not exists license_permanent boolean not null default false;
alter table public.shops add column if not exists fail_count        integer not null default 0;
alter table public.shops add column if not exists locked_until      timestamptz;

create table if not exists public.shop_devices (
  shop      text not null references public.shops(code) on delete cascade,
  device    text not null,
  label     text,
  last_seen timestamptz not null default now(),
  primary key (shop, device)
);

create table if not exists public.admin_config (
  id           integer primary key default 1 check (id = 1),
  master_hash  text not null,
  trial_days   integer not null default 3,   -- 0 = les nouvelles boutiques doivent être activées par vous
  fail_count   integer not null default 0,
  locked_until timestamptz
);
-- >>> Remplacez CHANGEZ_MOI par votre code maître (ne le partagez jamais) :
insert into public.admin_config (master_hash)
values (extensions.crypt('CHANGEZ_MOI', extensions.gen_salt('bf')))
on conflict (id) do nothing;

-- Aucun accès direct aux tables : tout passe par les fonctions ci-dessous
alter table public.shops enable row level security;
alter table public.shop_devices enable row level security;
alter table public.admin_config enable row level security;

-- ===== Fonctions internes (non accessibles depuis l'app) =====
create or replace function public._license(s public.shops)
returns jsonb language sql stable set search_path = public as $$
  select case
    when s.license_permanent then
      jsonb_build_object('status', 'permanent', 'permanent', true, 'until', null)
    when s.license_until is not null and s.license_until > now() then
      jsonb_build_object('status', 'active', 'permanent', false, 'until', (extract(epoch from s.license_until) * 1000)::bigint)
    when s.license_until is null and s.trial_until > now() then
      jsonb_build_object('status', 'trial', 'permanent', false, 'until', (extract(epoch from s.trial_until) * 1000)::bigint)
    else
      jsonb_build_object('status', 'expired', 'permanent', false, 'until', (extract(epoch from coalesce(s.license_until, s.trial_until)) * 1000)::bigint)
  end
$$;

-- Vérifie le mot de passe de la boutique, avec verrouillage 10 min après 10 échecs
create or replace function public._shop_auth(p_shop text, p_secret text)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare s public.shops%rowtype;
begin
  select * into s from shops where code = p_shop for update;
  if not found then return 'no_shop'; end if;
  if s.locked_until is not null and s.locked_until > now() then return 'locked'; end if;
  if p_secret is null or s.secret_hash <> crypt(p_secret, s.secret_hash) then
    update shops set
      locked_until = case when s.fail_count + 1 >= 10 then now() + interval '10 minutes' else s.locked_until end,
      fail_count   = case when s.fail_count + 1 >= 10 then 0 else s.fail_count + 1 end
    where code = p_shop;
    return 'denied';
  end if;
  if s.fail_count > 0 or s.locked_until is not null then
    update shops set fail_count = 0, locked_until = null where code = p_shop;
  end if;
  return 'ok';
end $$;

-- ===== Fonctions appelées par l'application =====
create or replace function public.sync_create(p_shop text, p_secret text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare td integer;
begin
  if p_shop is null or length(p_shop) < 3 or p_secret is null or length(p_secret) < 6 then
    return jsonb_build_object('status', 'short');
  end if;
  select trial_days into td from admin_config where id = 1;
  insert into shops (code, secret_hash, trial_until)
  values (p_shop, crypt(p_secret, gen_salt('bf')), now() + make_interval(days => coalesce(td, 3)))
  on conflict (code) do nothing;
  if not found then return jsonb_build_object('status', 'exists'); end if;
  return jsonb_build_object('status', 'ok');
end $$;

create or replace function public.sync_pull(p_shop text, p_secret text, p_device text, p_label text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare st text; s public.shops%rowtype; n int;
begin
  st := _shop_auth(p_shop, p_secret);
  if st <> 'ok' then return jsonb_build_object('status', st); end if;
  select * into s from shops where code = p_shop;
  if exists (select 1 from shop_devices where shop = p_shop and device = p_device) then
    update shop_devices set last_seen = now(), label = left(coalesce(p_label, label), 60)
    where shop = p_shop and device = p_device;
  else
    select count(*) into n from shop_devices where shop = p_shop;
    if n >= 5 then return jsonb_build_object('status', 'limit'); end if;
    insert into shop_devices (shop, device, label) values (p_shop, p_device, left(coalesce(p_label, ''), 60));
  end if;
  return jsonb_build_object('status', 'ok', 'version', s.version, 'data', s.data, 'license', _license(s));
end $$;

create or replace function public.sync_push(p_shop text, p_secret text, p_device text, p_expected integer, p_data jsonb)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare st text; s public.shops%rowtype; lic jsonb;
begin
  st := _shop_auth(p_shop, p_secret);
  if st <> 'ok' then return jsonb_build_object('status', 'denied'); end if;
  select * into s from shops where code = p_shop for update;
  if not exists (select 1 from shop_devices where shop = p_shop and device = p_device) then
    return jsonb_build_object('status', 'denied');
  end if;
  lic := _license(s);
  if lic->>'status' = 'expired' then
    return jsonb_build_object('status', 'expired', 'license', lic);
  end if;
  if s.version <> p_expected then
    return jsonb_build_object('status', 'conflict', 'version', s.version);
  end if;
  update shops set data = p_data, version = s.version + 1, updated_at = now() where code = p_shop;
  return jsonb_build_object('status', 'ok', 'version', s.version + 1);
end $$;

-- ===== Espace concepteur (tout est protégé par votre code maître) =====
-- Vérifie le code maître, verrouillage 15 min après 5 échecs
create or replace function public._admin_auth(p_master text)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare c public.admin_config%rowtype;
begin
  select * into c from admin_config where id = 1 for update;
  if c.locked_until is not null and c.locked_until > now() then return 'locked'; end if;
  if p_master is null or p_master = 'CHANGEZ_MOI' or c.master_hash <> crypt(p_master, c.master_hash) then
    update admin_config set
      locked_until = case when c.fail_count + 1 >= 5 then now() + interval '15 minutes' else c.locked_until end,
      fail_count   = case when c.fail_count + 1 >= 5 then 0 else c.fail_count + 1 end
    where id = 1;
    return 'denied';
  end if;
  if c.fail_count > 0 or c.locked_until is not null then
    update admin_config set fail_count = 0, locked_until = null where id = 1;
  end if;
  return 'ok';
end $$;

-- Attribue une licence (p_days = 0 -> illimitée). Cumule avec les jours restants.
create or replace function public.admin_set_license(p_master text, p_shop text, p_days integer)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare st text; s public.shops%rowtype; newu timestamptz;
begin
  st := _admin_auth(p_master);
  if st <> 'ok' then return jsonb_build_object('status', st); end if;
  select * into s from shops where code = p_shop for update;
  if not found then return jsonb_build_object('status', 'no_shop'); end if;
  if p_days is null or p_days < 0 or p_days > 46000 then return jsonb_build_object('status', 'bad_days'); end if;
  if p_days = 0 then
    update shops set license_permanent = true where code = p_shop;
    return jsonb_build_object('status', 'ok', 'permanent', true);
  end if;
  newu := greatest(now(), coalesce(s.license_until, now())) + make_interval(days => p_days);
  update shops set license_until = newu, license_permanent = false where code = p_shop;
  return jsonb_build_object('status', 'ok', 'permanent', false, 'until', (extract(epoch from newu) * 1000)::bigint);
end $$;

-- Liste de toutes les boutiques avec leur statut (pour le tableau de bord admin.html)
create or replace function public.admin_list_shops(p_master text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare st text;
begin
  st := _admin_auth(p_master);
  if st <> 'ok' then return jsonb_build_object('status', st); end if;
  return jsonb_build_object('status', 'ok', 'now', (extract(epoch from now()) * 1000)::bigint,
    'trial_days', (select trial_days from admin_config where id = 1),
    'shops', coalesce((
      select jsonb_agg(jsonb_build_object(
        'code', s.code,
        'created_at', (extract(epoch from s.created_at) * 1000)::bigint,
        'last_sync', (extract(epoch from s.updated_at) * 1000)::bigint,
        'devices', (select count(*) from shop_devices d where d.shop = s.code),
        'license', _license(s)
      ) order by s.created_at desc)
      from shops s), '[]'::jsonb));
end $$;

-- Suspend une boutique immédiatement (licence et essai terminés)
create or replace function public.admin_revoke(p_master text, p_shop text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare st text;
begin
  st := _admin_auth(p_master);
  if st <> 'ok' then return jsonb_build_object('status', st); end if;
  update shops set license_permanent = false, license_until = now(), trial_until = now() where code = p_shop;
  if not found then return jsonb_build_object('status', 'no_shop'); end if;
  return jsonb_build_object('status', 'ok');
end $$;

-- Supprime définitivement une boutique et ses données
create or replace function public.admin_delete_shop(p_master text, p_shop text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare st text;
begin
  st := _admin_auth(p_master);
  if st <> 'ok' then return jsonb_build_object('status', st); end if;
  delete from shops where code = p_shop;
  if not found then return jsonb_build_object('status', 'no_shop'); end if;
  return jsonb_build_object('status', 'ok');
end $$;

-- ===== Droits : seules les 4 fonctions de l'app sont appelables =====
revoke all on function public._license(public.shops) from public, anon, authenticated;
revoke all on function public._shop_auth(text, text) from public, anon, authenticated;
revoke all on function public.sync_create(text, text) from public;
revoke all on function public.sync_pull(text, text, text, text) from public;
revoke all on function public.sync_push(text, text, text, integer, jsonb) from public;
revoke all on function public._admin_auth(text) from public, anon, authenticated;
revoke all on function public.admin_set_license(text, text, integer) from public;
revoke all on function public.admin_list_shops(text) from public;
revoke all on function public.admin_revoke(text, text) from public;
revoke all on function public.admin_delete_shop(text, text) from public;
grant execute on function public.sync_create(text, text) to anon;
grant execute on function public.sync_pull(text, text, text, text) to anon;
grant execute on function public.sync_push(text, text, text, integer, jsonb) to anon;
grant execute on function public.admin_set_license(text, text, integer) to anon;
grant execute on function public.admin_list_shops(text) to anon;
grant execute on function public.admin_revoke(text, text) to anon;
grant execute on function public.admin_delete_shop(text, text) to anon;

-- ===== Utile =====
-- Nouvelles boutiques sans essai gratuit (vous les activez vous-même) :
--   update public.admin_config set trial_days = 0;
-- Libérer un appareil (limite de 5 par boutique) :
--   delete from public.shop_devices where shop = 'oceanfrais01' and device = 'ID_APPAREIL';
-- Voir les boutiques et leur licence :
--   select code, trial_until, license_until, license_permanent, updated_at from public.shops;
