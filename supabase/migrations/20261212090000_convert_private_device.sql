-- RoboKorda converts a Private PrimeBook into a school Student PrimeBook (super admins only).
-- The owner's identity record is removed: it is not needed once the device belongs to a school.
create or replace function primesecure.staff_convert_private_device(
  p_device uuid, p_school uuid, p_student_name text, p_class_form integer, p_class_section text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_mode text; v_name text := btrim(coalesce(p_student_name, ''));
  v_section text := upper(btrim(coalesce(p_class_section, '')));
begin
  if auth.uid() is null or not coalesce(public.is_super_admin(), false) then
    raise exception 'RoboKorda super administrator access required' using errcode = '42501';
  end if;
  if exists (select 1 from primesecure.system_schools where school_id = p_school)
     or not exists (select 1 from public.schools where id = p_school) then
    raise exception 'Choose a school, not a RoboKorda system school' using errcode = '22023';
  end if;
  if length(v_name) not between 2 and 160 then raise exception 'Enter the student''s full name' using errcode = '22023'; end if;
  if p_class_form is null or p_class_form not between 1 and 6 or v_section !~ '^[A-Z]{1,4}$' then
    raise exception 'Enter a class from Form 1 to Form 6' using errcode = '22023';
  end if;
  select ownership_mode into v_mode from primesecure.device_profiles where device_id = p_device for update;
  if coalesce(v_mode, '') <> 'private' then raise exception 'This PrimeBook is not a Private PrimeBook' using errcode = '55000'; end if;
  update public.devices set school_id = p_school, student_name = v_name, class_form = p_class_form,
    class_section = v_section, form_level = 'Form ' || p_class_form, class_name = v_section
  where id = p_device;
  update primesecure.device_profiles set ownership_mode = 'student', assignment_status = 'assigned', updated_at = now()
  where device_id = p_device;
  delete from primesecure.private_owners where device_id = p_device;
  return jsonb_build_object('device_id', p_device, 'school_id', p_school, 'student_name', v_name);
end;
$$;
revoke all on function primesecure.staff_convert_private_device(uuid, uuid, text, integer, text) from public, anon;
grant execute on function primesecure.staff_convert_private_device(uuid, uuid, text, integer, text) to authenticated, service_role;
notify pgrst, 'reload schema';
