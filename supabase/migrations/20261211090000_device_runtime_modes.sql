-- Device runtime for setup modes: the PrimeBook reads its own ownership mode and assignment,
-- an unassigned PrimeBook shows a short-lived enrolment code, and school staff enrol it.
-- All new objects live in primesecure (SHARED_DB_RULES.md). Builds on 20261210120000_setup_modes.

create table if not exists primesecure.enrolment_codes (
  code_hash  text primary key check (code_hash ~ '^[0-9a-f]{64}$'),
  device_id  uuid not null references public.devices(id) on delete cascade,
  expires_at timestamptz not null,
  used_at    timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists enrolment_codes_device_idx on primesecure.enrolment_codes(device_id, created_at desc);
alter table primesecure.enrolment_codes enable row level security;
revoke all on table primesecure.enrolment_codes from public, anon, authenticated;
grant all on table primesecure.enrolment_codes to service_role;

-- The calling PrimeBook's own mode and assignment. Devices without a profile row are legacy,
-- assigned Student devices.
create or replace function primesecure.device_profile()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare d public.devices; p primesecure.device_profiles; v_school text;
begin
  select * into d from public.devices where auth_user_id = auth.uid() and auth.uid() is not null;
  if d.id is null then raise exception 'Device enrollment required' using errcode = '42501'; end if;
  select * into p from primesecure.device_profiles where device_id = d.id;
  select name into v_school from public.schools where id = d.school_id;
  return jsonb_build_object(
    'device_id', d.id,
    'ownership_mode', coalesce(p.ownership_mode, 'student'),
    'assignment_status', coalesce(p.assignment_status, 'assigned'),
    'student_name', d.student_name,
    'school_name', v_school,
    'class_form', d.class_form,
    'class_section', d.class_section,
    'prime_id', d.prime_id);
end;
$$;

-- A six-digit code shown under the QR on an unassigned PrimeBook. Valid 15 minutes, single use,
-- stored only as a digest. Older codes for the same device are removed.
create or replace function primesecure.device_enrolment_code()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_device uuid; v_status text; v_code text; v_hash text; v_exp timestamptz; tries integer := 0;
begin
  select d.id into v_device from public.devices d where d.auth_user_id = auth.uid() and auth.uid() is not null;
  if v_device is null then raise exception 'Device enrollment required' using errcode = '42501'; end if;
  select assignment_status into v_status from primesecure.device_profiles where device_id = v_device;
  if coalesce(v_status, 'assigned') <> 'unassigned' then
    raise exception 'This PrimeBook already has a student' using errcode = '55000';
  end if;
  delete from primesecure.enrolment_codes where device_id = v_device;
  v_exp := now() + interval '15 minutes';
  loop
    tries := tries + 1;
    v_code := lpad(((('x'||substr(replace(gen_random_uuid()::text,'-',''),1,8))::bit(32)::bigint % 1000000))::text, 6, '0');
    v_hash := encode(extensions.digest(v_code, 'sha256'), 'hex');
    begin
      insert into primesecure.enrolment_codes(code_hash, device_id, expires_at) values (v_hash, v_device, v_exp);
      exit;
    exception when unique_violation then
      if tries >= 8 then raise exception 'Could not issue a unique enrolment code'; end if;
    end;
  end loop;
  return jsonb_build_object('code', v_code, 'expires_at', v_exp);
end;
$$;

-- School staff enrol an unassigned PrimeBook by its six-digit code or the PrimeID from its QR.
-- The device moves from RoboKorda HQ Factory to the staff member's school.
create or replace function primesecure.staff_enrol_device(
  p_school uuid, p_student_name text, p_class_form integer, p_class_section text,
  p_code text default null, p_prime_id text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_device uuid; v_status text; v_name text := btrim(coalesce(p_student_name, ''));
  v_section text := upper(btrim(coalesce(p_class_section, ''))); v_code_hash text;
begin
  if auth.uid() is null or not coalesce(public.can_manage_school(p_school), false) then
    raise exception 'School administrator access required' using errcode = '42501';
  end if;
  if exists (select 1 from primesecure.system_schools where school_id = p_school) then
    raise exception 'Choose a school, not a RoboKorda system school' using errcode = '22023';
  end if;
  if length(v_name) not between 2 and 160 then raise exception 'Enter the student''s full name' using errcode = '22023'; end if;
  if p_class_form is null or p_class_form not between 1 and 6 or v_section !~ '^[A-Z]{1,4}$' then
    raise exception 'Enter a class from Form 1 to Form 6' using errcode = '22023';
  end if;
  if p_code is not null then
    if p_code !~ '^[0-9]{6}$' then raise exception 'Enter the six-digit code shown on the PrimeBook' using errcode = '22023'; end if;
    v_code_hash := encode(extensions.digest(p_code, 'sha256'), 'hex');
    select device_id into v_device from primesecure.enrolment_codes
      where code_hash = v_code_hash and used_at is null and expires_at > now();
  elsif p_prime_id is not null then
    select id into v_device from public.devices where upper(prime_id) = upper(btrim(p_prime_id)) order by created_at limit 1;
  end if;
  if v_device is null then raise exception 'No PrimeBook matches that code or QR' using errcode = 'P0002'; end if;
  select assignment_status into v_status from primesecure.device_profiles where device_id = v_device for update;
  if coalesce(v_status, 'assigned') <> 'unassigned' then
    raise exception 'This PrimeBook already has a student' using errcode = '55000';
  end if;
  update public.devices set school_id = p_school, student_name = v_name, class_form = p_class_form,
    class_section = v_section, form_level = 'Form ' || p_class_form, class_name = v_section
  where id = v_device;
  update primesecure.device_profiles set ownership_mode = 'student', assignment_status = 'assigned', updated_at = now()
  where device_id = v_device;
  update primesecure.enrolment_codes set used_at = now() where device_id = v_device and used_at is null;
  return jsonb_build_object('device_id', v_device, 'student_name', v_name, 'school_id', p_school);
end;
$$;

revoke all on function primesecure.device_profile() from public, anon;
revoke all on function primesecure.device_enrolment_code() from public, anon;
revoke all on function primesecure.staff_enrol_device(uuid, text, integer, text, text, text) from public, anon;
grant execute on function primesecure.device_profile() to authenticated, service_role;
grant execute on function primesecure.device_enrolment_code() to authenticated, service_role;
grant execute on function primesecure.staff_enrol_device(uuid, text, integer, text, text, text) to authenticated, service_role;
notify pgrst, 'reload schema';
