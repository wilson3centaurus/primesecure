-- Student PrimeBook housekeeping from the dashboard.
--
-- * primesecure.staff_unassign_device(p_device): "No student yet". The PrimeBook keeps its school,
--   forgets its student (name, class, parent enrolment, emergency record, stored passwords) and is
--   asked to check in. On the PrimeBook, PrimeSecure 0.9.63+ then clears the old screen lock and the
--   student's local data and shows parent enrolment again; older agents show enrolment and keep the
--   rest until they update. School administrators of that school, or RoboKorda.
-- * primesecure.staff_transfer_device(p_device, p_school): moves a PrimeBook with its student to
--   another school. RoboKorda only, because it crosses schools.
-- * primesecure.device_enrol_school(p_device): the school a parent enrols into. A PrimeBook that
--   already sits in a real school stays there; one still in a RoboKorda system school (factory)
--   uses the school its setup code or factory batch came from.
-- * primesecure.staff_setup_events_acknowledge_all(p_school): clears the open setup-alert backlog.

create or replace function primesecure.device_enrol_school(p_device uuid)
returns uuid language sql stable security definer set search_path = '' as $$
  select case when d.school_id is not null
      and not exists (select 1 from primesecure.system_schools x where x.school_id = d.school_id)
    then d.school_id else primesecure.device_origin_school(d.id) end
  from public.devices d where d.id = p_device
$$;
revoke all on function primesecure.device_enrol_school(uuid) from public, anon, authenticated;
grant execute on function primesecure.device_enrol_school(uuid) to service_role;

create or replace function primesecure.staff_unassign_device(p_device uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_school uuid; v_status text; v_prime text;
begin
  select school_id, status::text, prime_id into v_school, v_status, v_prime from public.devices where id = p_device for update;
  if v_school is null then raise exception 'PrimeBook not found' using errcode = 'P0002'; end if;
  if auth.uid() is null or not public.can_manage_school(v_school) then
    raise exception 'School administrator access required' using errcode = '42501';
  end if;
  if v_status in ('pending', 'retired') then
    raise exception 'Only an enrolled PrimeBook can go back to no student' using errcode = '55000';
  end if;
  update public.devices set student_name = null, form_level = null, class_name = null, gender = null,
    class_form = null, class_section = null, wallpaper_choice_id = null,
    student_id = 'PS-' || extract(year from current_date)::text || '-' || lpad(nextval('public.student_number_seq')::text, 6, '0')
  where id = p_device;
  insert into primesecure.device_profiles(device_id, ownership_mode, assignment_status)
    values (p_device, 'student', 'unassigned')
    on conflict (device_id) do update set ownership_mode = 'student', assignment_status = 'unassigned', updated_at = now();
  delete from primesecure.guardian_enrolments where device_id = p_device;
  delete from primesecure.private_owners where device_id = p_device;
  delete from primesecure.enrolment_codes where device_id = p_device;
  delete from primesecure.password_vault where device_id = p_device;
  delete from primesecure.offline_unlock_codes where device_id = p_device;
  delete from primesecure.student_chat_presence where device_id = p_device;
  delete from public.student_records where device_id = p_device;
  perform public.queue_device_sync(null, p_device, 'profile');
  return jsonb_build_object('device_id', p_device, 'prime_id', v_prime, 'school_id', v_school);
end;
$$;
revoke all on function primesecure.staff_unassign_device(uuid) from public, anon;
grant execute on function primesecure.staff_unassign_device(uuid) to authenticated, service_role;

create or replace function primesecure.staff_transfer_device(p_device uuid, p_school uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_from uuid; v_status text;
begin
  if auth.uid() is null or not coalesce(public.is_super_admin(), false) then
    raise exception 'RoboKorda super administrator access required' using errcode = '42501';
  end if;
  if p_school is null or not exists (select 1 from public.schools where id = p_school)
     or exists (select 1 from primesecure.system_schools where school_id = p_school) then
    raise exception 'Choose a school, not a RoboKorda system school' using errcode = '22023';
  end if;
  select school_id, status::text into v_from, v_status from public.devices where id = p_device for update;
  if v_from is null then raise exception 'PrimeBook not found' using errcode = 'P0002'; end if;
  if v_from = p_school then raise exception 'This PrimeBook is already in that school' using errcode = '22023'; end if;
  if v_status = 'retired' then raise exception 'This PrimeBook is retired' using errcode = '55000'; end if;
  update public.devices set school_id = p_school where id = p_device;
  -- The student's records move with the PrimeBook.
  update primesecure.guardian_enrolments set school_id = p_school where device_id = p_device;
  update primesecure.student_chat_presence set school_id = p_school where device_id = p_device;
  update public.policies set school_id = p_school where device_id = p_device;
  update public.commands set school_id = p_school where device_id = p_device and status in ('pending', 'delivered');
  update public.support_messages set school_id = p_school where device_id = p_device;
  update public.message_replies set school_id = p_school where device_id = p_device;
  update public.locations set school_id = p_school where device_id = p_device;
  update public.device_cases set school_id = p_school where device_id = p_device;
  update public.hub_requests set school_id = p_school where device_id = p_device;
  perform public.queue_device_sync(null, p_device, 'policy');
  return jsonb_build_object('device_id', p_device, 'from_school', v_from, 'school_id', p_school,
    'school_name', (select name from public.schools where id = p_school));
end;
$$;
revoke all on function primesecure.staff_transfer_device(uuid, uuid) from public, anon;
grant execute on function primesecure.staff_transfer_device(uuid, uuid) to authenticated, service_role;

-- Parent enrolment uses device_enrol_school (bodies otherwise unchanged from 20261216120000).
create or replace function primesecure.device_guardian_context()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_device uuid; v_status text; v_mode text; v_origin uuid;
begin
  select d.id into v_device from public.devices d
    where d.auth_user_id = auth.uid() and auth.uid() is not null and d.status <> 'retired';
  if v_device is null then raise exception 'Device enrollment required' using errcode = '42501'; end if;
  select assignment_status, ownership_mode into v_status, v_mode from primesecure.device_profiles where device_id = v_device;
  v_origin := primesecure.device_enrol_school(v_device);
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

  v_school := primesecure.device_enrol_school(v_device);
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

-- Clears the setup-alert backlog for one school in one go (open -> acknowledged). A super admin
-- also clears alerts not yet tied to a school, as the Setup activity page shows them together.
create or replace function primesecure.staff_setup_events_acknowledge_all(p_school uuid)
returns integer language plpgsql security definer set search_path = '' as $$
declare v_count integer;
begin
  if auth.uid() is null or p_school is null or not coalesce(public.can_manage_school(p_school), false) then
    raise exception 'School administrator access required' using errcode = '42501';
  end if;
  update primesecure.setup_security_events set status = 'acknowledged', acknowledged_by = auth.uid(), acknowledged_at = now()
   where status = 'open'
     and (school_id = p_school or (school_id is null and coalesce(public.is_super_admin(), false)));
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;
revoke all on function primesecure.staff_setup_events_acknowledge_all(uuid) from public, anon;
grant execute on function primesecure.staff_setup_events_acknowledge_all(uuid) to authenticated, service_role;
notify pgrst, 'reload schema';
