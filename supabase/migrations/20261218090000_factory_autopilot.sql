-- Factory Autopilot: hands-free first-boot setup for a production batch of PrimeBooks.
--
-- A RoboKorda super admin opens a batch in the dashboard (client school, unit quota, expiry).
-- While it is open, a freshly flashed V29 PrimeBook that joins the factory Wi-Fi asks the
-- device-setup function for a slot. The function proves the request came from a PrimeSecure
-- build (HMAC proof) and calls primesecure.factory_claim() with the service role. The PrimeBook
-- is then registered exactly like the manual "Finish without a student" flow: RoboKorda HQ
-- Factory school, Student, unassigned.
--
-- * primesecure.factory_batches: one row per production batch. Closed when revoked, expired or full.
-- * primesecure.factory_batch_devices: one row per PrimeBook per batch, with its progress.
--   A re-flashed PrimeBook in the same batch reuses its row and never uses a second slot.
-- * factory_claim() / factory_report(): service role only (device-setup function).
-- * staff_* functions: super admins only.

create table if not exists primesecure.factory_batches (
  id uuid primary key default gen_random_uuid(),
  label text not null check (length(btrim(label)) between 2 and 120),
  school_id uuid not null references public.schools(id) on delete restrict,
  setup_mode text not null default 'student' check (setup_mode = 'student'),
  quota integer not null check (quota between 1 and 5000),
  used integer not null default 0 check (used >= 0),
  expires_at timestamptz not null,
  wifi_ssid text not null default 'STARLINK' check (length(wifi_ssid) between 1 and 32),
  power_off boolean not null default true,
  revoked_at timestamptz,
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now(),
  check (used <= quota)
);

create table if not exists primesecure.factory_batch_devices (
  id uuid primary key default gen_random_uuid(),
  batch_id uuid not null references primesecure.factory_batches(id) on delete cascade,
  device_id uuid references public.devices(id) on delete set null,
  request_secret_hash text not null check (request_secret_hash ~ '^[0-9a-f]{64}$'),
  hardware_id text not null check (length(hardware_id) between 1 and 200),
  serial text check (length(serial) <= 200),
  prime_id text check (length(prime_id) <= 200),
  model text check (length(model) <= 200),
  status text not null default 'enrolling' check (status in ('enrolling', 'enrolled', 'done', 'failed')),
  stage text check (length(stage) <= 60),
  error text check (length(error) <= 500),
  agent_version text check (length(agent_version) <= 80),
  attempts integer not null default 1,
  claimed_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  finished_at timestamptz,
  unique (batch_id, hardware_id)
);
create index if not exists factory_batch_devices_secret_idx on primesecure.factory_batch_devices (request_secret_hash);
create index if not exists factory_batch_devices_batch_idx on primesecure.factory_batch_devices (batch_id, updated_at desc);

alter table primesecure.factory_batches enable row level security;
alter table primesecure.factory_batch_devices enable row level security;
revoke all on table primesecure.factory_batches from public, anon, authenticated;
revoke all on table primesecure.factory_batch_devices from public, anon, authenticated;
grant all on table primesecure.factory_batches to service_role;
grant all on table primesecure.factory_batch_devices to service_role;

-- Service role (device-setup function): take a slot in the newest open batch.
-- Returns one row, or raises 'no_active_batch' (P0002) / 'batch_full' (P0001).
create or replace function primesecure.factory_claim(
  p_secret_hash text, p_hardware text, p_serial text, p_prime text, p_model text, p_agent_version text)
returns table(claim_id uuid, batch_id uuid, school_id uuid, power_off boolean, wifi_ssid text, reused boolean)
language plpgsql security definer set search_path = '' as $$
declare b primesecure.factory_batches; r primesecure.factory_batch_devices;
begin
  if p_secret_hash !~ '^[0-9a-f]{64}$' or coalesce(btrim(p_hardware), '') = '' then
    raise exception 'invalid_identity' using errcode = '22023';
  end if;
  select * into b from primesecure.factory_batches fb
   where fb.revoked_at is null and fb.expires_at > now()
   order by fb.created_at desc limit 1 for update;
  if b.id is null then raise exception 'no_active_batch' using errcode = 'P0002'; end if;

  select * into r from primesecure.factory_batch_devices d where d.batch_id = b.id and d.hardware_id = p_hardware for update;
  if r.id is not null then
    update primesecure.factory_batch_devices d set request_secret_hash = p_secret_hash, attempts = d.attempts + 1,
      status = 'enrolling', stage = 'claimed', finished_at = null, error = null,
      agent_version = left(p_agent_version, 80), updated_at = now()
     where d.id = r.id;
    return query select r.id, b.id, b.school_id, b.power_off, b.wifi_ssid, true;
    return;
  end if;
  if b.used >= b.quota then raise exception 'batch_full' using errcode = 'P0001'; end if;
  update primesecure.factory_batches fb set used = fb.used + 1 where fb.id = b.id;
  insert into primesecure.factory_batch_devices(batch_id, request_secret_hash, hardware_id, serial, prime_id, model, agent_version, stage)
    values (b.id, p_secret_hash, left(p_hardware, 200), left(p_serial, 200), left(p_prime, 200), left(p_model, 200), left(p_agent_version, 80), 'claimed')
    returning * into r;
  return query select r.id, b.id, b.school_id, b.power_off, b.wifi_ssid, false;
end;
$$;
revoke all on function primesecure.factory_claim(text, text, text, text, text, text) from public, anon, authenticated;
grant execute on function primesecure.factory_claim(text, text, text, text, text, text) to service_role;

-- Service role: progress from the PrimeBook, authenticated by its request secret.
create or replace function primesecure.factory_report(
  p_secret_hash text, p_status text, p_stage text, p_error text, p_device uuid, p_agent_version text)
returns boolean language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  if p_status not in ('enrolling', 'enrolled', 'done', 'failed') then raise exception 'invalid_status' using errcode = '22023'; end if;
  select d.id into v_id from primesecure.factory_batch_devices d
   where d.request_secret_hash = p_secret_hash order by d.updated_at desc limit 1 for update;
  if v_id is null then return false; end if;
  update primesecure.factory_batch_devices d set
      status = p_status, stage = left(p_stage, 60),
      error = case when p_status = 'failed' then left(p_error, 500) else null end,
      device_id = coalesce(p_device, d.device_id),
      agent_version = coalesce(left(p_agent_version, 80), d.agent_version),
      updated_at = now(),
      finished_at = case when p_status in ('done', 'failed') then now() else null end
   where d.id = v_id;
  return true;
end;
$$;
revoke all on function primesecure.factory_report(text, text, text, text, uuid, text) from public, anon, authenticated;
grant execute on function primesecure.factory_report(text, text, text, text, uuid, text) to service_role;

-- Super admins: list batches with live counts.
create or replace function primesecure.staff_factory_batches()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if auth.uid() is null or not public.is_super_admin() then
    raise exception 'RoboKorda administrator access required' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', b.id, 'label', b.label, 'school_id', b.school_id, 'school_name', s.name,
      'quota', b.quota, 'used', b.used, 'expires_at', b.expires_at, 'wifi_ssid', b.wifi_ssid,
      'power_off', b.power_off, 'revoked_at', b.revoked_at, 'created_at', b.created_at,
      'open', b.revoked_at is null and b.expires_at > now(),
      'done', (select count(*) from primesecure.factory_batch_devices d where d.batch_id = b.id and d.status = 'done'),
      'failed', (select count(*) from primesecure.factory_batch_devices d where d.batch_id = b.id and d.status = 'failed'),
      'in_progress', (select count(*) from primesecure.factory_batch_devices d where d.batch_id = b.id and d.status in ('enrolling', 'enrolled'))
    ) order by b.created_at desc)
    from (select * from primesecure.factory_batches order by created_at desc limit 50) b
    join public.schools s on s.id = b.school_id
  ), '[]'::jsonb);
end;
$$;
revoke all on function primesecure.staff_factory_batches() from public, anon;
grant execute on function primesecure.staff_factory_batches() to authenticated;

create or replace function primesecure.staff_create_factory_batch(
  p_label text, p_school uuid, p_quota integer, p_hours integer, p_power_off boolean)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  if auth.uid() is null or not public.is_super_admin() then
    raise exception 'RoboKorda administrator access required' using errcode = '42501';
  end if;
  if p_hours is null or p_hours < 1 or p_hours > 720 then
    raise exception 'A batch stays open between 1 hour and 30 days' using errcode = '22023';
  end if;
  if not exists (select 1 from public.schools where id = p_school) then
    raise exception 'Unknown school' using errcode = '22023';
  end if;
  insert into primesecure.factory_batches(label, school_id, quota, expires_at, power_off)
    values (btrim(p_label), p_school, p_quota, now() + make_interval(hours => p_hours), coalesce(p_power_off, true))
    returning id into v_id;
  return v_id;
end;
$$;
revoke all on function primesecure.staff_create_factory_batch(text, uuid, integer, integer, boolean) from public, anon;
grant execute on function primesecure.staff_create_factory_batch(text, uuid, integer, integer, boolean) to authenticated;

-- Close a batch now, or change its quota/expiry. p_close true closes it permanently.
create or replace function primesecure.staff_update_factory_batch(p_id uuid, p_close boolean, p_quota integer, p_hours integer)
returns void language plpgsql security definer set search_path = '' as $$
declare b primesecure.factory_batches;
begin
  if auth.uid() is null or not public.is_super_admin() then
    raise exception 'RoboKorda administrator access required' using errcode = '42501';
  end if;
  select * into b from primesecure.factory_batches where id = p_id for update;
  if b.id is null then raise exception 'Unknown batch' using errcode = '22023'; end if;
  if coalesce(p_close, false) then
    update primesecure.factory_batches set revoked_at = coalesce(revoked_at, now()) where id = p_id;
    return;
  end if;
  if b.revoked_at is not null then raise exception 'This batch is closed' using errcode = '22023'; end if;
  if p_quota is not null and (p_quota < b.used or p_quota > 5000) then
    raise exception 'Quota must be between % and 5000', b.used using errcode = '22023';
  end if;
  if p_hours is not null and (p_hours < 1 or p_hours > 720) then
    raise exception 'A batch stays open between 1 hour and 30 days' using errcode = '22023';
  end if;
  update primesecure.factory_batches set
      quota = coalesce(p_quota, quota),
      expires_at = case when p_hours is null then expires_at else now() + make_interval(hours => p_hours) end
   where id = p_id;
end;
$$;
revoke all on function primesecure.staff_update_factory_batch(uuid, boolean, integer, integer) from public, anon;
grant execute on function primesecure.staff_update_factory_batch(uuid, boolean, integer, integer) to authenticated;

create or replace function primesecure.staff_factory_batch_devices(p_batch uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if auth.uid() is null or not public.is_super_admin() then
    raise exception 'RoboKorda administrator access required' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', d.id, 'device_id', d.device_id, 'hardware_id', d.hardware_id, 'serial', d.serial, 'prime_id', d.prime_id,
      'model', d.model, 'status', d.status, 'stage', d.stage, 'error', d.error, 'agent_version', d.agent_version,
      'attempts', d.attempts, 'claimed_at', d.claimed_at, 'updated_at', d.updated_at, 'finished_at', d.finished_at
    ) order by d.updated_at desc)
    from primesecure.factory_batch_devices d where d.batch_id = p_batch
  ), '[]'::jsonb);
end;
$$;
revoke all on function primesecure.staff_factory_batch_devices(uuid) from public, anon;
grant execute on function primesecure.staff_factory_batch_devices(uuid) to authenticated;
