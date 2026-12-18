-- "Reset to no student" failed: devices.form_level, class_name and gender are NOT NULL (unassigned
-- PrimeBooks use ''). Same function as 20261219090000, with blanks instead of nulls.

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
  update public.devices set student_name = null, form_level = '', class_name = '', gender = '',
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
notify pgrst, 'reload schema';
