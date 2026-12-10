-- Setup modes for the PrimeBook first-boot wizard: Student, Private and RoboKorda System.
--
-- Follows SHARED_DB_RULES.md: every new object lives in the primesecure schema.
-- Legacy public tables (schools, devices, school_setup_codes) are referenced, not altered.
--
-- * A setup code unlocks exactly one setup type. Codes without a purpose row
--   (everything issued before this migration and by the legacy RPC) are Student codes.
-- * Private and RoboKorda System devices belong to fixed RoboKorda-owned schools,
--   recorded in primesecure.system_schools.
-- * device_profiles records ownership mode and whether a student is assigned. Devices
--   without a row are legacy assigned Student devices.
-- * private_owners holds the private owner's identity. Only super admins can read it.

create schema if not exists primesecure;
grant usage on schema primesecure to authenticated, service_role;

create table if not exists primesecure.system_schools (
  role      text primary key check (role in ('staff','private','factory')),
  school_id uuid not null unique references public.schools(id) on delete restrict
);

do $$
declare r record; v uuid;
begin
  for r in select * from (values
      ('staff','RoboKorda HQ'),
      ('private','Private PrimeBooks'),
      ('factory','RoboKorda HQ Factory')) t(role,name) loop
    if not exists (select 1 from primesecure.system_schools s where s.role = r.role) then
      select id into v from public.schools where name = r.name order by created_at limit 1;
      if v is null then
        insert into public.schools(name) values (r.name) returning id into v;
      end if;
      insert into primesecure.system_schools(role, school_id) values (r.role, v);
    end if;
  end loop;
end $$;

create table if not exists primesecure.setup_code_purposes (
  setup_code_id uuid primary key references public.school_setup_codes(id) on delete cascade,
  purpose       text not null check (purpose in ('student','private','staff')),
  created_at    timestamptz not null default now()
);

create table if not exists primesecure.device_profiles (
  device_id         uuid primary key references public.devices(id) on delete cascade,
  ownership_mode    text not null default 'student' check (ownership_mode in ('student','private','staff')),
  assignment_status text not null default 'assigned' check (assignment_status in ('assigned','unassigned')),
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now()
);

create table if not exists primesecure.private_owners (
  device_id  uuid primary key references public.devices(id) on delete cascade,
  owner_name text not null check (length(trim(owner_name)) between 2 and 160),
  id_number  text not null check (id_number ~ '^[A-Z0-9-]{5,20}$'),
  phone_e164 text not null check (phone_e164 ~ '^\+[1-9][0-9]{7,14}$'),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table primesecure.system_schools enable row level security;
alter table primesecure.setup_code_purposes enable row level security;
alter table primesecure.device_profiles enable row level security;
alter table primesecure.private_owners enable row level security;
revoke all on table primesecure.system_schools, primesecure.setup_code_purposes,
  primesecure.device_profiles, primesecure.private_owners from public, anon, authenticated;
grant all on table primesecure.system_schools, primesecure.setup_code_purposes,
  primesecure.device_profiles, primesecure.private_owners to service_role;
grant select on table primesecure.system_schools, primesecure.device_profiles,
  primesecure.private_owners to authenticated;

drop policy if exists system_schools_read on primesecure.system_schools;
create policy system_schools_read on primesecure.system_schools
  for select to authenticated using (true);

drop policy if exists device_profiles_read on primesecure.device_profiles;
create policy device_profiles_read on primesecure.device_profiles
  for select to authenticated using (exists (
    select 1 from public.devices d
    where d.id = device_profiles.device_id and public.can_manage_school(d.school_id)));

-- National ID numbers and phone numbers of private owners: super admins only.
drop policy if exists private_owners_read on primesecure.private_owners;
create policy private_owners_read on primesecure.private_owners
  for select to authenticated using (public.is_super_admin());

-- Issues a setup code that unlocks one setup type.
-- Student: for p_school, by that school's administrators (same check as before).
-- Private and staff: RoboKorda super admins only; the code belongs to the system school
-- and p_school is ignored.
create or replace function primesecure.staff_issue_typed_setup_code(
  p_school uuid, p_purpose text, p_ttl_seconds integer default 900)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_school uuid; v_result jsonb;
begin
  if p_purpose is null or p_purpose not in ('student','private','staff') then
    raise exception 'Unknown setup type' using errcode = '22023';
  end if;
  if p_purpose = 'student' then
    if exists (select 1 from primesecure.system_schools where school_id = p_school) then
      raise exception 'Student codes cannot be issued for a RoboKorda system school' using errcode = '22023';
    end if;
    v_school := p_school;
  else
    if not coalesce(public.is_super_admin(), false) then
      raise exception 'RoboKorda administrator access required' using errcode = '42501';
    end if;
    select school_id into v_school from primesecure.system_schools where role = p_purpose;
    if v_school is null then
      raise exception 'RoboKorda system school is not configured' using errcode = '55000';
    end if;
  end if;
  v_result := public.staff_issue_school_setup_code(v_school, p_ttl_seconds);
  insert into primesecure.setup_code_purposes(setup_code_id, purpose)
    values ((v_result->>'id')::uuid, p_purpose);
  return v_result || jsonb_build_object('purpose', p_purpose, 'school_id', v_school);
end;
$$;

revoke all on function primesecure.staff_issue_typed_setup_code(uuid, text, integer) from public, anon;
grant execute on function primesecure.staff_issue_typed_setup_code(uuid, text, integer) to authenticated, service_role;
notify pgrst, 'reload schema';
