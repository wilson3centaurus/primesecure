-- Wi-Fi the PrimeBooks find on their own.
--
-- * Saved networks (primesecure.wifi_networks): a school (or RoboKorda for every PrimeBook) stores
--   Wi-Fi names and passwords. While "Save school Wi-Fi on PrimeBooks" is on, every PrimeBook of that
--   school learns them at its next check-in, even at the factory before it ships (a PrimeBook still
--   in a RoboKorda system school also learns its destination school's networks). PrimeSecure 0.9.64+
--   saves them in Android, which then joins them by itself whenever they come into range, even if the
--   PrimeBook was never there before.
-- * Open Wi-Fi (hub_settings.wifi_auto_open): when a PrimeBook has no working internet, PrimeSecure
--   tries nearby open networks, strongest first, and keeps the first one that really reaches the
--   internet. A network the student chose and that works is never replaced.

alter table public.hub_settings
  add column if not exists wifi_auto_open boolean,
  add column if not exists wifi_saved_networks boolean;

create table if not exists primesecure.wifi_networks (
  id         uuid primary key default gen_random_uuid(),
  school_id  uuid references public.schools(id) on delete cascade, -- null: every PrimeBook (RoboKorda)
  ssid       text not null check (length(ssid) between 1 and 32),
  password   text check (password is null or length(password) between 8 and 63),
  hidden     boolean not null default false,
  note       text check (note is null or length(note) <= 120),
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index if not exists wifi_networks_school_ssid_idx
  on primesecure.wifi_networks (coalesce(school_id, '00000000-0000-0000-0000-000000000000'::uuid), ssid);
alter table primesecure.wifi_networks enable row level security;
revoke all on table primesecure.wifi_networks from public, anon, authenticated;
grant select on table primesecure.wifi_networks to authenticated;
grant all on table primesecure.wifi_networks to service_role;
drop policy if exists wifi_networks_manager_read on primesecure.wifi_networks;
create policy wifi_networks_manager_read on primesecure.wifi_networks for select to authenticated
  using (case when school_id is null then coalesce(public.is_super_admin(), false)
              else coalesce(public.can_manage_school(school_id), false) end);

-- Changes reach connected PrimeBooks straight away (school_id null queues every PrimeBook).
drop trigger if exists wifi_networks_sync on primesecure.wifi_networks;
create trigger wifi_networks_sync after insert or update or delete on primesecure.wifi_networks
  for each row execute function public.signal_device_sync();

-- Add or update (same school and name) a saved network. p_school null = every PrimeBook (RoboKorda only).
-- Blank password = open network.
create or replace function primesecure.staff_save_wifi_network(p_school uuid, p_ssid text, p_password text, p_hidden boolean, p_note text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_ssid text := btrim(coalesce(p_ssid, '')); v_password text := nullif(coalesce(p_password, ''), '');
  v_note text := nullif(btrim(coalesce(p_note, '')), ''); v_id uuid;
begin
  if auth.uid() is null or not (case when p_school is null then coalesce(public.is_super_admin(), false)
                                     else coalesce(public.can_manage_school(p_school), false) end) then
    raise exception 'School administrator access required' using errcode = '42501';
  end if;
  if length(v_ssid) not between 1 and 32 then raise exception 'Enter the Wi-Fi name (1 to 32 characters)' using errcode = '22023'; end if;
  if v_password is not null and length(v_password) not between 8 and 63 then
    raise exception 'Wi-Fi passwords are 8 to 63 characters. Leave it blank for an open network' using errcode = '22023';
  end if;
  if (select count(*) from primesecure.wifi_networks where school_id is not distinct from p_school and ssid <> v_ssid) >= 20 then
    raise exception 'Up to 20 saved networks per school' using errcode = '22023';
  end if;
  select id into v_id from primesecure.wifi_networks where school_id is not distinct from p_school and ssid = v_ssid for update;
  if v_id is null then
    insert into primesecure.wifi_networks(school_id, ssid, password, hidden, note, created_by)
      values (p_school, v_ssid, v_password, coalesce(p_hidden, false), left(v_note, 120), auth.uid()) returning id into v_id;
  else
    update primesecure.wifi_networks set password = v_password, hidden = coalesce(p_hidden, false), note = left(v_note, 120), updated_at = now()
      where id = v_id;
  end if;
  return v_id;
end;
$$;

create or replace function primesecure.staff_delete_wifi_network(p_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare v_school uuid; v_found boolean;
begin
  select school_id, true into v_school, v_found from primesecure.wifi_networks where id = p_id;
  if auth.uid() is null or not coalesce(v_found, false) or not (case when v_school is null then coalesce(public.is_super_admin(), false)
                                                                     else coalesce(public.can_manage_school(v_school), false) end) then
    raise exception 'School administrator access required' using errcode = '42501';
  end if;
  delete from primesecure.wifi_networks where id = p_id;
end;
$$;

-- What the calling PrimeBook should do with Wi-Fi. Private PrimeBooks get nothing.
create or replace function primesecure.device_wifi_plan()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.devices; v_dest uuid; cur public.hub_settings; dest public.hub_settings; g public.hub_settings;
begin
  select * into d from public.devices where auth_user_id = auth.uid() and auth.uid() is not null and status <> 'retired';
  if d.id is null then raise exception 'Device enrollment required' using errcode = '42501'; end if;
  if exists (select 1 from primesecure.private_owners p where p.device_id = d.id) then
    return jsonb_build_object('auto_open', false, 'networks', '[]'::jsonb);
  end if;
  v_dest := primesecure.device_enrol_school(d.id);
  select * into cur from public.hub_settings where school_id = d.school_id;
  select * into dest from public.hub_settings where school_id = v_dest;
  select * into g from public.hub_settings where scope = 'global';
  return jsonb_build_object(
    'auto_open', coalesce(cur.wifi_auto_open, dest.wifi_auto_open, g.wifi_auto_open, false),
    'networks', coalesce((select jsonb_agg(jsonb_build_object('ssid', n.ssid, 'password', n.password, 'hidden', n.hidden)
                                  order by n.school_id is null, n.created_at)
      from primesecure.wifi_networks n
      where n.school_id is null
         or (n.school_id = d.school_id and coalesce(cur.wifi_saved_networks, false))
         or (n.school_id = v_dest and coalesce(dest.wifi_saved_networks, false))), '[]'::jsonb));
end;
$$;

revoke all on function primesecure.staff_save_wifi_network(uuid, text, text, boolean, text) from public, anon;
revoke all on function primesecure.staff_delete_wifi_network(uuid) from public, anon;
revoke all on function primesecure.device_wifi_plan() from public, anon;
grant execute on function primesecure.staff_save_wifi_network(uuid, text, text, boolean, text) to authenticated, service_role;
grant execute on function primesecure.staff_delete_wifi_network(uuid) to authenticated, service_role;
grant execute on function primesecure.device_wifi_plan() to authenticated, service_role;
notify pgrst, 'reload schema';
