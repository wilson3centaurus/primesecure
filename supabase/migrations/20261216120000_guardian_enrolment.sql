-- Parent self-enrolment. A PrimeBook handed over in its box (finished at the factory with
-- "No student yet") is enrolled at home by a parent or guardian on the PrimeBook itself:
-- guardian and student details plus a declaration. The PrimeBook joins the school whose
-- setup code activated it; when there is none, the parent chooses the school.
--
-- * primesecure.guardian_enrolments: one row per enrolled PrimeBook. Readable by staff who
--   manage the PrimeBook's school; written only by the device RPC below.
-- * primesecure.device_guardian_context(): school shown on the form (origin) and the school
--   list for the dropdown when there is no origin.
-- * primesecure.device_guardian_enrol(p_details jsonb): the enrolment itself.

create table if not exists primesecure.guardian_enrolments (
  id                      uuid primary key default gen_random_uuid(),
  device_id               uuid not null unique references public.devices(id) on delete cascade,
  school_id               uuid not null references public.schools(id) on delete restrict,
  guardian_first_name     text not null check (length(guardian_first_name) between 2 and 80),
  guardian_last_name      text not null check (length(guardian_last_name) between 2 and 80),
  guardian_id_number      text not null check (guardian_id_number ~ '^[A-Z0-9-]{5,20}$'),
  guardian_phone          text not null check (guardian_phone ~ '^\+[1-9][0-9]{7,14}$'),
  guardian_whatsapp       text not null check (guardian_whatsapp ~ '^\+[1-9][0-9]{7,14}$'),
  home_address            text not null check (length(home_address) between 5 and 300),
  relationship            text not null check (relationship in
                            ('mother','father','guardian','brother','sister','grandparent','aunt','uncle','other')),
  student_first_name      text not null check (length(student_first_name) between 2 and 80),
  student_last_name       text not null check (length(student_last_name) between 2 and 80),
  student_dob             date not null,
  class_form              integer not null check (class_form between 1 and 6),
  class_section           text check (class_section ~ '^[A-Z]{1,4}$'),
  declaration_accepted_at timestamptz not null,
  created_at              timestamptz not null default now()
);
create index if not exists guardian_enrolments_school_idx on primesecure.guardian_enrolments(school_id, created_at desc);

alter table primesecure.guardian_enrolments enable row level security;
revoke all on table primesecure.guardian_enrolments from public, anon, authenticated;
grant all on table primesecure.guardian_enrolments to service_role;
grant select on table primesecure.guardian_enrolments to authenticated;

drop policy if exists guardian_enrolments_read on primesecure.guardian_enrolments;
create policy guardian_enrolments_read on primesecure.guardian_enrolments
  for select to authenticated using (public.can_manage_school(school_id));

-- The school a factory PrimeBook was set up for: the school of the setup code that activated it.
create or replace function primesecure.device_origin_school(p_device uuid)
returns uuid language sql stable security definer set search_path = '' as $$
  select s.school_id from public.first_boot_sessions s
  where s.device_id = p_device and s.status = 'activated'
    and not exists (select 1 from primesecure.system_schools x where x.school_id = s.school_id)
  order by s.created_at limit 1
$$;
revoke all on function primesecure.device_origin_school(uuid) from public, anon, authenticated;
grant execute on function primesecure.device_origin_school(uuid) to service_role;

create or replace function primesecure.device_guardian_context()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_device uuid; v_status text; v_mode text; v_origin uuid;
begin
  select d.id into v_device from public.devices d
    where d.auth_user_id = auth.uid() and auth.uid() is not null and d.status <> 'retired';
  if v_device is null then raise exception 'Device enrollment required' using errcode = '42501'; end if;
  select assignment_status, ownership_mode into v_status, v_mode from primesecure.device_profiles where device_id = v_device;
  v_origin := primesecure.device_origin_school(v_device);
  return jsonb_build_object(
    'can_enrol', coalesce(v_status, 'assigned') = 'unassigned' and coalesce(v_mode, 'student') = 'student',
    'school_id', v_origin,
    'school_name', (select name from public.schools where id = v_origin),
    'schools', case when v_origin is null then coalesce((
        select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name) order by s.name) from public.schools s
        where not exists (select 1 from primesecure.system_schools x where x.school_id = s.id)), '[]'::jsonb)
      else '[]'::jsonb end);
end;
$$;
revoke all on function primesecure.device_guardian_context() from public, anon;
grant execute on function primesecure.device_guardian_context() to authenticated;

create or replace function primesecure.device_guardian_enrol(p_details jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_device uuid; v_status text; v_mode text; v_school uuid; v_chosen uuid;
  v_gfirst text := btrim(coalesce(p_details->>'guardian_first_name', ''));
  v_glast text := btrim(coalesce(p_details->>'guardian_last_name', ''));
  v_id text := upper(regexp_replace(coalesce(p_details->>'guardian_id_number', ''), '\s', '', 'g'));
  v_phone text := btrim(coalesce(p_details->>'guardian_phone', ''));
  v_whatsapp text := btrim(coalesce(p_details->>'guardian_whatsapp', ''));
  v_address text := btrim(coalesce(p_details->>'home_address', ''));
  v_relation text := lower(btrim(coalesce(p_details->>'relationship', '')));
  v_sfirst text := btrim(coalesce(p_details->>'student_first_name', ''));
  v_slast text := btrim(coalesce(p_details->>'student_last_name', ''));
  v_dob date; v_form integer;
  v_section text := nullif(upper(btrim(coalesce(p_details->>'class_section', ''))), '');
  v_student text;
begin
  select d.id into v_device from public.devices d
    where d.auth_user_id = auth.uid() and auth.uid() is not null and d.status <> 'retired';
  if v_device is null then raise exception 'Device enrollment required' using errcode = '42501'; end if;
  select assignment_status, ownership_mode into v_status, v_mode from primesecure.device_profiles
    where device_id = v_device for update;
  if coalesce(v_status, 'assigned') <> 'unassigned' or coalesce(v_mode, 'student') <> 'student' then
    raise exception 'This PrimeBook already has a student' using errcode = '55000';
  end if;

  if length(v_gfirst) not between 2 and 80 or length(v_glast) not between 2 and 80 then
    raise exception 'Enter the parent or guardian''s name and surname' using errcode = '22023'; end if;
  if v_id !~ '^[A-Z0-9-]{5,20}$' then raise exception 'Enter a valid national ID number' using errcode = '22023'; end if;
  if v_phone !~ '^\+[1-9][0-9]{7,14}$' then raise exception 'Enter a valid phone number' using errcode = '22023'; end if;
  if v_whatsapp !~ '^\+[1-9][0-9]{7,14}$' then raise exception 'Enter a valid WhatsApp number' using errcode = '22023'; end if;
  if length(v_address) not between 5 and 300 then raise exception 'Enter the home address' using errcode = '22023'; end if;
  if v_relation not in ('mother','father','guardian','brother','sister','grandparent','aunt','uncle','other') then
    raise exception 'Choose your relationship to the student' using errcode = '22023'; end if;
  if length(v_sfirst) not between 2 and 80 or length(v_slast) not between 2 and 80 then
    raise exception 'Enter the student''s name and surname' using errcode = '22023'; end if;
  begin v_dob := (p_details->>'student_dob')::date; exception when others then v_dob := null; end;
  if v_dob is null or v_dob < date '1990-01-01' or v_dob > (current_date - interval '5 years')::date then
    raise exception 'Enter the student''s date of birth' using errcode = '22023'; end if;
  begin v_form := (p_details->>'class_form')::integer; exception when others then v_form := null; end;
  if v_form is null or v_form not between 1 and 6 then raise exception 'Choose the student''s form' using errcode = '22023'; end if;
  if v_section is not null and v_section !~ '^[A-Z]{1,4}$' then
    raise exception 'Class should be letters only, for example A or B' using errcode = '22023'; end if;
  if coalesce((p_details->>'declaration')::boolean, false) is not true then
    raise exception 'Accept the declaration to enrol' using errcode = '22023'; end if;

  v_school := primesecure.device_origin_school(v_device);
  if v_school is null then
    begin v_chosen := (p_details->>'school_id')::uuid; exception when others then v_chosen := null; end;
    if v_chosen is null or not exists (select 1 from public.schools where id = v_chosen)
       or exists (select 1 from primesecure.system_schools where school_id = v_chosen) then
      raise exception 'Choose the student''s school' using errcode = '22023';
    end if;
    v_school := v_chosen;
  end if;

  v_student := v_sfirst || ' ' || v_slast;
  update public.devices set school_id = v_school, student_name = v_student, class_form = v_form,
    class_section = v_section, form_level = 'Form ' || v_form, class_name = coalesce(v_section, '')
  where id = v_device;
  update primesecure.device_profiles set assignment_status = 'assigned', updated_at = now() where device_id = v_device;
  update primesecure.enrolment_codes set used_at = now() where device_id = v_device and used_at is null;
  insert into primesecure.guardian_enrolments(device_id, school_id, guardian_first_name, guardian_last_name,
    guardian_id_number, guardian_phone, guardian_whatsapp, home_address, relationship, student_first_name,
    student_last_name, student_dob, class_form, class_section, declaration_accepted_at)
  values (v_device, v_school, v_gfirst, v_glast, v_id, v_phone, v_whatsapp, v_address, v_relation, v_sfirst,
    v_slast, v_dob, v_form, v_section, now());
  return jsonb_build_object('device_id', v_device, 'student_name', v_student, 'school_id', v_school,
    'school_name', (select name from public.schools where id = v_school));
end;
$$;
revoke all on function primesecure.device_guardian_enrol(jsonb) from public, anon;
grant execute on function primesecure.device_guardian_enrol(jsonb) to authenticated;

notify pgrst, 'reload schema';
