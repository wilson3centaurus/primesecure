-- Wi-Fi vouchers (PR 6): a school imports its UniFi hotspot vouchers (e.g. Rusununguko's
-- "Rusko-Hotspot"); each PrimeBook is given one and PrimeSecure logs in to the captive portal with it.
create table if not exists primesecure.wifi_vouchers (
  id          uuid primary key default gen_random_uuid(),
  school_id   uuid not null references public.schools(id) on delete cascade,
  ssid        text not null default 'Rusko-Hotspot' check (length(ssid) between 1 and 32),
  code        text not null check (code ~ '^[0-9]{5,12}$'),
  status      text not null default 'unused' check (status in ('unused', 'used', 'expired')),
  device_id   uuid references public.devices(id) on delete set null,
  assigned_at timestamptz,
  used_at     timestamptz,
  imported_by uuid references auth.users(id) on delete set null,
  created_at  timestamptz not null default now(),
  unique (school_id, code)
);
create index if not exists wifi_vouchers_device_idx on primesecure.wifi_vouchers(device_id);
create index if not exists wifi_vouchers_free_idx on primesecure.wifi_vouchers(school_id, created_at) where device_id is null and status = 'unused';
alter table primesecure.wifi_vouchers enable row level security;
revoke all on table primesecure.wifi_vouchers from public, anon, authenticated;
grant select, delete on table primesecure.wifi_vouchers to authenticated;
grant all on table primesecure.wifi_vouchers to service_role;
drop policy if exists wifi_vouchers_manager_read on primesecure.wifi_vouchers;
create policy wifi_vouchers_manager_read on primesecure.wifi_vouchers for select to authenticated
  using (coalesce(public.can_manage_school(school_id), false));
drop policy if exists wifi_vouchers_manager_delete on primesecure.wifi_vouchers;
create policy wifi_vouchers_manager_delete on primesecure.wifi_vouchers for delete to authenticated
  using (coalesce(public.can_manage_school(school_id), false));

-- Import pasted codes (dashes and spaces ignored). Duplicates are skipped.
create or replace function primesecure.staff_import_vouchers(p_school uuid, p_ssid text, p_codes text[])
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_code text; v_clean text; v_imported integer := 0; v_duplicates integer := 0; v_rejected integer := 0;
  v_ssid text := btrim(coalesce(p_ssid, ''));
begin
  if auth.uid() is null or not coalesce(public.can_manage_school(p_school), false) then
    raise exception 'School administrator access required' using errcode = '42501';
  end if;
  if length(v_ssid) not between 1 and 32 then raise exception 'Enter the hotspot Wi-Fi name' using errcode = '22023'; end if;
  if coalesce(array_length(p_codes, 1), 0) > 5000 then raise exception 'Import at most 5000 vouchers at a time' using errcode = '22023'; end if;
  foreach v_code in array coalesce(p_codes, '{}') loop
    v_clean := regexp_replace(coalesce(v_code, ''), '[\s-]', '', 'g');
    if v_clean = '' then continue; end if;
    if v_clean !~ '^[0-9]{5,12}$' then v_rejected := v_rejected + 1; continue; end if;
    insert into primesecure.wifi_vouchers(school_id, ssid, code, imported_by) values (p_school, v_ssid, v_clean, auth.uid())
      on conflict (school_id, code) do nothing;
    if found then v_imported := v_imported + 1; else v_duplicates := v_duplicates + 1; end if;
  end loop;
  return jsonb_build_object('imported', v_imported, 'duplicates', v_duplicates, 'rejected', v_rejected);
end;
$$;

-- Take an unused voucher back from a PrimeBook so it can be given to another one.
create or replace function primesecure.staff_release_voucher(p_voucher uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare v_school uuid; v_status text;
begin
  select school_id, status into v_school, v_status from primesecure.wifi_vouchers where id = p_voucher for update;
  if auth.uid() is null or v_school is null or not coalesce(public.can_manage_school(v_school), false) then
    raise exception 'School administrator access required' using errcode = '42501';
  end if;
  if v_status <> 'unused' then raise exception 'Only unused vouchers can be released' using errcode = '55000'; end if;
  update primesecure.wifi_vouchers set device_id = null, assigned_at = null where id = p_voucher;
end;
$$;

-- The calling PrimeBook's voucher. Gives it the oldest free one of its school if it has none
-- (or only expired ones). Returns null when the school has no vouchers left.
create or replace function primesecure.device_wifi_voucher()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.devices; v primesecure.wifi_vouchers;
begin
  select * into d from public.devices where auth_user_id = auth.uid() and auth.uid() is not null;
  if d.id is null then raise exception 'Device enrollment required' using errcode = '42501'; end if;
  select * into v from primesecure.wifi_vouchers where device_id = d.id and status <> 'expired' order by assigned_at desc limit 1;
  if v.id is null then
    select * into v from primesecure.wifi_vouchers where school_id = d.school_id and device_id is null and status = 'unused'
      order by created_at, code limit 1 for update skip locked;
    if v.id is null then return null; end if;
    update primesecure.wifi_vouchers set device_id = d.id, assigned_at = now() where id = v.id returning * into v;
  end if;
  return jsonb_build_object('code', v.code, 'ssid', v.ssid, 'status', v.status);
end;
$$;

-- The PrimeBook reports that the captive portal accepted its voucher.
create or replace function primesecure.device_voucher_used(p_code text)
returns void language plpgsql security definer set search_path = '' as $$
declare v_device uuid;
begin
  select id into v_device from public.devices where auth_user_id = auth.uid() and auth.uid() is not null;
  if v_device is null then raise exception 'Device enrollment required' using errcode = '42501'; end if;
  update primesecure.wifi_vouchers set status = 'used', used_at = coalesce(used_at, now())
    where device_id = v_device and code = regexp_replace(coalesce(p_code, ''), '[\s-]', '', 'g') and status = 'unused';
end;
$$;

revoke all on function primesecure.staff_import_vouchers(uuid, text, text[]) from public, anon;
revoke all on function primesecure.staff_release_voucher(uuid) from public, anon;
revoke all on function primesecure.device_wifi_voucher() from public, anon;
revoke all on function primesecure.device_voucher_used(text) from public, anon;
grant execute on function primesecure.staff_import_vouchers(uuid, text, text[]) to authenticated, service_role;
grant execute on function primesecure.staff_release_voucher(uuid) to authenticated, service_role;
grant execute on function primesecure.device_wifi_voucher() to authenticated, service_role;
grant execute on function primesecure.device_voucher_used(text) to authenticated, service_role;
notify pgrst, 'reload schema';
