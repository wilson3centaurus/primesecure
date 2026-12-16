-- Student profile prefill from a parent enrolment.
--
-- * primesecure.device_guardian_prefill(): for the calling PrimeBook, the profile details a
--   parent already gave during self-enrolment (date of birth, home address, the parent's
--   phone in the mother/father slot that matches the relationship). Returns {} when the
--   PrimeBook was not enrolled by a parent, so the student fills the full profile as before.
--   Read-only; nothing is written.

create or replace function primesecure.device_guardian_prefill()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_device uuid; g primesecure.guardian_enrolments;
begin
  select d.id into v_device from public.devices d
    where d.auth_user_id = auth.uid() and auth.uid() is not null and d.status <> 'retired';
  if v_device is null then raise exception 'Device enrollment required' using errcode = '42501'; end if;
  select * into g from primesecure.guardian_enrolments where device_id = v_device;
  if g.id is null then return '{}'::jsonb; end if;
  return jsonb_build_object(
    'dob', g.student_dob,
    'home_address', g.home_address,
    'mother_phone', case when g.relationship = 'father' then '' else g.guardian_phone end,
    'father_phone', case when g.relationship = 'father' then g.guardian_phone else '' end,
    'guardian_name', g.guardian_first_name || ' ' || g.guardian_last_name,
    'relationship', g.relationship);
end;
$$;
revoke all on function primesecure.device_guardian_prefill() from public, anon;
grant execute on function primesecure.device_guardian_prefill() to authenticated;
