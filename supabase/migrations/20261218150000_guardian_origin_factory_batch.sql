-- Parent enrolment: a PrimeBook prepared by Factory Autopilot already belongs to a client school.
--
-- primesecure.device_origin_school() only looked at the setup code that activated a PrimeBook.
-- Factory Autopilot PrimeBooks have no such code (they register into the RoboKorda HQ Factory
-- system school), so the parent form showed a "choose the school" list although the batch was
-- opened for one school. The batch's client school is now the origin when there is no setup code.
-- device_guardian_context() and device_guardian_enrol() both use this function, so the form shows
-- the school read-only and the enrolment always lands in the batch's school.

create or replace function primesecure.device_origin_school(p_device uuid)
returns uuid language sql stable security definer set search_path = '' as $$
  select coalesce(
    (select s.school_id from public.first_boot_sessions s
      where s.device_id = p_device and s.status = 'activated'
        and not exists (select 1 from primesecure.system_schools x where x.school_id = s.school_id)
      order by s.created_at limit 1),
    (select b.school_id from primesecure.factory_batch_devices d
       join primesecure.factory_batches b on b.id = d.batch_id
      where d.device_id = p_device
        and not exists (select 1 from primesecure.system_schools x where x.school_id = b.school_id)
      order by d.claimed_at desc limit 1)
  )
$$;
revoke all on function primesecure.device_origin_school(uuid) from public, anon, authenticated;
grant execute on function primesecure.device_origin_school(uuid) to service_role;
