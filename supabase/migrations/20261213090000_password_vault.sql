-- Passwords and offline recovery (PR 5). New objects only, in primesecure (SHARED_DB_RULES.md).

-- Device passwords set from the dashboard or by the student in PrimeSecure. Encrypted with
-- AES-256-GCM by the dashboard server using PASSWORD_VAULT_KEY (Vercel only); this table never
-- holds plaintext. Only the service role can read or write it.
create table if not exists primesecure.password_vault (
  device_id   uuid primary key references public.devices(id) on delete cascade,
  ciphertext  text not null,
  iv          text not null,
  key_version integer not null default 1,
  source      text not null check (source in ('dashboard_reset', 'student_set')),
  set_by      uuid references auth.users(id) on delete set null,
  updated_at  timestamptz not null default now()
);
alter table primesecure.password_vault enable row level security;
revoke all on table primesecure.password_vault from public, anon, authenticated;
grant all on table primesecure.password_vault to service_role;

-- Every reveal attempt, successful or not. Super admins can read the log.
create table if not exists primesecure.password_reveals (
  id          uuid primary key default gen_random_uuid(),
  device_id   uuid references public.devices(id) on delete set null,
  revealed_by uuid references auth.users(id) on delete set null,
  outcome     text not null check (outcome in ('revealed', 'denied')),
  reason      text,
  created_at  timestamptz not null default now()
);
create index if not exists password_reveals_user_idx on primesecure.password_reveals(revealed_by, created_at desc);
alter table primesecure.password_reveals enable row level security;
revoke all on table primesecure.password_reveals from public, anon, authenticated;
grant select on table primesecure.password_reveals to authenticated;
grant all on table primesecure.password_reveals to service_role;
drop policy if exists password_reveals_super_read on primesecure.password_reveals;
create policy password_reveals_super_read on primesecure.password_reveals for select to authenticated
  using (coalesce(public.is_super_admin(), false));

-- Offline unlock codes issued, for audit and rate limiting.
create table if not exists primesecure.offline_unlock_codes (
  id         uuid primary key default gen_random_uuid(),
  device_id  uuid not null references public.devices(id) on delete cascade,
  issued_by  uuid references auth.users(id) on delete set null,
  challenge  text not null check (challenge ~ '^[0-9]{8}$'),
  created_at timestamptz not null default now()
);
create index if not exists offline_unlock_codes_user_idx on primesecure.offline_unlock_codes(issued_by, created_at desc);
alter table primesecure.offline_unlock_codes enable row level security;
revoke all on table primesecure.offline_unlock_codes from public, anon, authenticated;
grant select on table primesecure.offline_unlock_codes to authenticated;
grant all on table primesecure.offline_unlock_codes to service_role;
drop policy if exists offline_unlock_codes_manager_read on primesecure.offline_unlock_codes;
create policy offline_unlock_codes_manager_read on primesecure.offline_unlock_codes for select to authenticated
  using (exists (select 1 from public.devices d where d.id = device_id and coalesce(public.can_manage_school(d.school_id), false)));

-- The 8-digit answer to a PrimeBook's offline unlock challenge. The key is the SHA-256 hex of the
-- device's boot-recovery secret, which the server already stores and the device can recompute.
-- School admins of that device's school only; 10 codes per admin per hour.
create or replace function primesecure.staff_offline_unlock_code(p_device uuid, p_challenge text)
returns text language plpgsql security definer set search_path = '' as $$
declare v_school uuid; v_key text; v_mac bytea; v_recent integer; v_challenge text := regexp_replace(coalesce(p_challenge, ''), '\s', '', 'g');
begin
  select school_id into v_school from public.devices where id = p_device;
  if auth.uid() is null or v_school is null or not coalesce(public.can_manage_school(v_school), false) then
    raise exception 'School administrator access required' using errcode = '42501';
  end if;
  if v_challenge !~ '^[0-9]{8}$' then raise exception 'Enter the 8-digit challenge shown on the PrimeBook' using errcode = '22023'; end if;
  select count(*) into v_recent from primesecure.offline_unlock_codes
    where issued_by = auth.uid() and created_at > now() - interval '1 hour';
  if v_recent >= 10 then raise exception 'Too many unlock codes this hour. Try again later.' using errcode = '54000'; end if;
  select secret_hash into v_key from public.device_recovery_channels where device_id = p_device;
  if v_key is null then
    raise exception 'Offline unlock is not ready on this PrimeBook: it has not registered recovery yet' using errcode = '55000';
  end if;
  v_mac := extensions.hmac('primesecure-offline-unlock-v1:' || p_device::text || ':' || v_challenge, v_key, 'sha256');
  insert into primesecure.offline_unlock_codes(device_id, issued_by, challenge) values (p_device, auth.uid(), v_challenge);
  return lpad(((((get_byte(v_mac, 0) & 127)::bigint << 24) | (get_byte(v_mac, 1)::bigint << 16)
    | (get_byte(v_mac, 2)::bigint << 8) | get_byte(v_mac, 3)::bigint) % 100000000)::text, 8, '0');
end;
$$;
revoke all on function primesecure.staff_offline_unlock_code(uuid, text) from public, anon;
grant execute on function primesecure.staff_offline_unlock_code(uuid, text) to authenticated, service_role;
notify pgrst, 'reload schema';
