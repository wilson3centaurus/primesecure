-- Holiday profile: during school holidays a PrimeBook is nearly fully unlocked (USB, Bluetooth,
-- hidden apps, Settings), then goes back to the school's normal policy when term starts.
--
-- No agent update is needed. The agent already enforces whatever the server tells it in
-- effective_policy() (check-in response) and device_hub().management, so holiday mode is two thin
-- wrappers that relax those answers while a device is "on holiday". Nothing about the school's own
-- saved policy is edited or lost: when holiday mode ends the wrappers step aside and the next sync
-- puts the school's policy straight back.
--
-- Who is on holiday (first match wins):
--   1. master switch off (holiday_profile.enabled = false)      -> nobody; the super-admin kill switch
--   2. PrimeBook override 'off'                                 -> not on holiday, even in the holidays
--   3. PrimeBook override 'on' (testing; expires after 24 h)    -> on holiday
--   4. school mode 'on'                                         -> on holiday
--   5. school mode 'auto' and today is inside a confirmed holiday period -> on holiday
--   otherwise                                                   -> normal school policy
-- New schools start at mode 'off': applying this migration changes nothing until a RoboKorda admin
-- turns a school to 'auto' (or presses the test button on one PrimeBook).
--
-- Dates are in Zimbabwe time. Only periods marked confirmed ever act, so a guessed date can never
-- switch restrictions off during term. An hourly job (primesecure.holiday_tick) moves schools in and
-- out of holiday at the boundaries and sends the "3 days to go" notices as ordinary PrimeBook messages.

create table primesecure.holiday_profile (
  id               boolean primary key default true check (id),   -- exactly one row
  enabled          boolean not null default true,                 -- master switch
  relax_usb        boolean not null default true,                 -- USB storage and USB file transfer
  relax_bluetooth  boolean not null default true,                 -- Bluetooth and Bluetooth file sharing
  relax_apps       boolean not null default true,                 -- hidden / blocked / not-on-the-list apps and file managers
  relax_settings   boolean not null default true,                 -- Android Settings and network settings
  relax_installs   boolean not null default false,                -- installing apps from other sources
  relax_web        boolean not null default false,                -- the school's web filter
  updated_at       timestamptz not null default now(),
  updated_by       uuid
);
insert into primesecure.holiday_profile default values;

create table primesecure.holiday_periods (
  id         uuid primary key default gen_random_uuid(),
  school_id  uuid references public.schools(id) on delete cascade,   -- null = every school
  name       text not null check (length(name) between 1 and 80),
  starts_on  date not null,                                         -- first day of the holiday
  ends_on    date not null,                                         -- last day of the holiday (school opens the next day)
  confirmed  boolean not null default true,
  source     text not null default '' check (length(source) <= 300),
  created_at timestamptz not null default now(),
  check (ends_on >= starts_on)
);
create index holiday_periods_dates_idx on primesecure.holiday_periods(starts_on, ends_on);

create table primesecure.holiday_school (
  school_id   uuid primary key references public.schools(id) on delete cascade,
  mode        text not null default 'off' check (mode in ('off', 'auto', 'on')),
  last_active boolean not null default false,        -- what devices were last told; used to spot a change
  updated_at  timestamptz not null default now(),
  updated_by  uuid
);

create table primesecure.holiday_device (
  device_id uuid primary key references public.devices(id) on delete cascade,
  state     text not null check (state in ('on', 'off')),
  set_by    uuid,
  set_at    timestamptz not null default now(),
  until     timestamptz,
  check ((state = 'on' and until is not null) or state = 'off')
);

create table primesecure.holiday_notices (
  school_id uuid not null references public.schools(id) on delete cascade,
  period_id uuid not null references primesecure.holiday_periods(id) on delete cascade,
  kind      text not null check (kind in ('holiday_soon', 'school_soon')),
  sent_at   timestamptz not null default now(),
  devices   integer not null default 0,
  primary key (school_id, period_id, kind)
);

alter table primesecure.holiday_profile enable row level security;
alter table primesecure.holiday_periods enable row level security;
alter table primesecure.holiday_school enable row level security;
alter table primesecure.holiday_device enable row level security;
alter table primesecure.holiday_notices enable row level security;
revoke all on table primesecure.holiday_profile, primesecure.holiday_periods, primesecure.holiday_school,
  primesecure.holiday_device, primesecure.holiday_notices from public, anon, authenticated;
grant all on table primesecure.holiday_profile, primesecure.holiday_periods, primesecure.holiday_school,
  primesecure.holiday_device, primesecure.holiday_notices to service_role;

-- Zimbabwe school calendar, as published by the Ministry of Primary and Secondary Education.
-- 2026 terms: 13 Jan-1 Apr, 12 May-6 Aug, 8 Sep-3 Dec. 2027 terms: 12 Jan-25 Mar, 4 May-5 Aug, 7 Sep-2 Dec
-- (2027 School Calendar, Ministry post of 6 Oct 2026). 2028 Term 1 opens 11 Jan 2028; the rest of 2028 is
-- not published yet, so it is deliberately absent. Add it from the dashboard when it is.
insert into primesecure.holiday_periods(name, starts_on, ends_on, confirmed, source) values
  ('April holiday 2026',    '2026-04-02', '2026-05-11', true, 'Term dates 2026 as published (Term 1 ends 1 Apr, Term 2 opens 12 May)'),
  ('August holiday 2026',   '2026-08-07', '2026-09-07', true, 'Term dates 2026 as published (Term 2 ends 6 Aug, Term 3 opens 8 Sep)'),
  ('December holiday 2026', '2026-12-04', '2027-01-11', true, 'Ministry: Term 3 2026 ends 3 Dec; 2027 School Calendar: Term 1 opens 12 Jan 2027'),
  ('April holiday 2027',    '2027-03-26', '2027-05-03', true, 'Ministry 2027 School Calendar (6 Oct 2026): Term 1 ends 25 Mar, Term 2 opens 4 May'),
  ('August holiday 2027',   '2027-08-06', '2027-09-06', true, 'Ministry 2027 School Calendar (6 Oct 2026): Term 2 ends 5 Aug, Term 3 opens 7 Sep'),
  ('December holiday 2027', '2027-12-03', '2028-01-10', true, 'Ministry 2027 School Calendar (6 Oct 2026): Term 3 ends 2 Dec; 2028 Term 1 opens 11 Jan 2028');

-- ---- internal helpers (not callable from the API) ------------------------------------------

create function primesecure.holiday_today() returns date
language sql stable set search_path = '' as $$
  select (now() at time zone 'Africa/Harare')::date
$$;

-- Is this school inside a confirmed holiday period today? (Ignores the school's mode.)
create function primesecure.holiday_period_today(p_school uuid) returns primesecure.holiday_periods
language sql stable security definer set search_path = '' as $$
  select p.* from primesecure.holiday_periods p
  where p.confirmed and (p.school_id is null or p.school_id = p_school)
    and primesecure.holiday_today() between p.starts_on and p.ends_on
  order by p.ends_on desc limit 1
$$;

-- Is this PrimeBook on holiday right now, and why?
create function primesecure.holiday_state(p_device uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  prof primesecure.holiday_profile;
  sid uuid;
  o primesecure.holiday_device;
  m text;
  per primesecure.holiday_periods;
begin
  select * into prof from primesecure.holiday_profile;
  select d.school_id into sid from public.devices d where d.id = p_device;
  if sid is null then return jsonb_build_object('active', false, 'why', 'no_school'); end if;
  if not prof.enabled then return jsonb_build_object('active', false, 'why', 'switched_off'); end if;

  select * into o from primesecure.holiday_device where device_id = p_device;
  if o.device_id is not null and o.state = 'off' then
    return jsonb_build_object('active', false, 'why', 'device_off');
  end if;
  if o.device_id is not null and o.state = 'on' and o.until > now() then
    return jsonb_build_object('active', true, 'why', 'device_on', 'until', o.until);
  end if;

  select hs.mode into m from primesecure.holiday_school hs where hs.school_id = sid;
  m := coalesce(m, 'off');
  if m = 'on' then return jsonb_build_object('active', true, 'why', 'school_on'); end if;
  if m = 'auto' then
    per := primesecure.holiday_period_today(sid);
    if per.id is not null then
      return jsonb_build_object('active', true, 'why', 'calendar', 'period', per.name, 'ends_on', per.ends_on);
    end if;
    return jsonb_build_object('active', false, 'why', 'term_time');
  end if;
  return jsonb_build_object('active', false, 'why', 'school_off');
end $$;

-- A school's answer, ignoring individual PrimeBook overrides.
create function primesecure.holiday_school_active(p_school uuid) returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare prof primesecure.holiday_profile; m text;
begin
  select * into prof from primesecure.holiday_profile;
  if not prof.enabled then return false; end if;
  select hs.mode into m from primesecure.holiday_school hs where hs.school_id = p_school;
  m := coalesce(m, 'off');
  if m = 'on' then return true; end if;
  return m = 'auto' and (primesecure.holiday_period_today(p_school)).id is not null;
end $$;

-- Tell PrimeBooks to re-read their settings when something that changes their holiday state is edited.
create function primesecure.holiday_signal() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_table_name = 'holiday_device' then
    perform public.queue_device_sync(null, case when tg_op = 'DELETE' then old.device_id else new.device_id end, 'settings');
  else
    perform public.queue_device_sync(null, null, 'settings');
  end if;
  return null;
end $$;
create trigger holiday_device_signal after insert or update or delete on primesecure.holiday_device
  for each row execute function primesecure.holiday_signal();
create trigger holiday_profile_signal after update on primesecure.holiday_profile
  for each row execute function primesecure.holiday_signal();

-- Moves schools in or out of holiday at the boundaries (midnight Zimbabwe time, or an edit to the calendar)
-- and ends expired 'on' tests. Cheap: touches a school only when its answer changed.
create function primesecure.holiday_refresh() returns integer
language plpgsql volatile security definer set search_path = '' as $$
declare r record; act boolean; changed integer := 0;
begin
  delete from primesecure.holiday_device where state = 'on' and until <= now();   -- its trigger syncs that PrimeBook
  for r in select s.id, coalesce(h.last_active, false) as last from public.schools s
           left join primesecure.holiday_school h on h.school_id = s.id loop
    act := primesecure.holiday_school_active(r.id);
    if act is distinct from r.last then
      insert into primesecure.holiday_school(school_id, last_active) values (r.id, act)
        on conflict (school_id) do update set last_active = act, updated_at = now();
      perform public.queue_device_sync(r.id, null, 'settings');
      changed := changed + 1;
    end if;
  end loop;
  return changed;
end $$;

-- The friendly "3 days to go" messages. Sent once per school per period (the notices table is the lock),
-- only for schools on 'auto', and only while the event is still ahead.
create function primesecure.holiday_notify() returns integer
language plpgsql volatile security definer set search_path = '' as $$
declare
  r record; prof primesecure.holiday_profile;
  today date := primesecure.holiday_today();
  n integer; sent integer := 0; days integer; opens date; title text; body text; phrase text;
begin
  select * into prof from primesecure.holiday_profile;
  if not prof.enabled then return 0; end if;
  for r in
    select s.id as school_id, p.id as period_id, p.name, p.starts_on, p.ends_on, k.kind
    from primesecure.holiday_school hs
    join public.schools s on s.id = hs.school_id
    join primesecure.holiday_periods p on p.confirmed and (p.school_id is null or p.school_id = s.id)
    cross join lateral (values ('holiday_soon'), ('school_soon')) k(kind)
    where hs.mode = 'auto'
      and ((k.kind = 'holiday_soon' and today >= p.starts_on - 3 and today < p.starts_on)
        or (k.kind = 'school_soon' and today >= p.ends_on - 2 and today <= p.ends_on))
  loop
    insert into primesecure.holiday_notices(school_id, period_id, kind) values (r.school_id, r.period_id, r.kind)
      on conflict do nothing;
    get diagnostics n = row_count;
    if n = 0 then continue; end if;

    if r.kind = 'holiday_soon' then
      days := r.starts_on - today;
      phrase := case when days <= 1 then 'tomorrow' else 'in about ' || days || ' days' end;
      title := 'Your holidays are almost here!';
      body := 'Your holidays start ' || phrase || ' (' || to_char(r.starts_on, 'FMDay, FMDD FMMonth') || '). '
        || 'While you are on break we switch off the school restrictions, so your apps come back and USB and Bluetooth open up '
        || 'and you can have a great time with your PrimeBook. Rest well, look after it, and keep it charged. '
        || 'We REALLY care about you having a lovely holiday. Your friends at PrimeSecure';
    else
      opens := r.ends_on + 1;
      days := opens - today;
      phrase := case when days <= 1 then 'tomorrow' else 'in about ' || days || ' days' end;
      title := 'School is almost back!';
      body := 'School opens ' || phrase || ' (' || to_char(opens, 'FMDay, FMDD FMMonth') || '). '
        || 'When it does, your school policy and restrictions switch back on: app limits, USB and Bluetooth go back to how your school set them. '
        || 'Charge your PrimeBook, get your notes ready, and have a brilliant term. '
        || 'We REALLY care about how your term goes. Your friends at PrimeSecure';
    end if;

    insert into public.commands(device_id, type, status, payload)
      select d.id, 'message', 'pending', jsonb_build_object(
        'title', title, 'body', body, 'from', 'PrimeSecure', 'image_url', null, 'image_path', null,
        'require_ack', false, 'sent_at', now(), 'broadcast_id', gen_random_uuid())
      from public.devices d
      where d.school_id = r.school_id and d.status in ('active', 'suspended', 'locked');
    get diagnostics n = row_count;
    update primesecure.holiday_notices set devices = n
      where school_id = r.school_id and period_id = r.period_id and kind = r.kind;
    sent := sent + 1;
  end loop;
  return sent;
end $$;

-- What the hourly job runs (from the server's cron; see tools/maintenance/install-holiday-cron.sh).
create function primesecure.holiday_tick() returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare moved integer; notices integer;
begin
  moved := primesecure.holiday_refresh();
  notices := primesecure.holiday_notify();
  return jsonb_build_object('schools_changed', moved, 'notices_sent', notices, 'at', now());
end $$;

revoke all on function primesecure.holiday_today(), primesecure.holiday_period_today(uuid), primesecure.holiday_state(uuid),
  primesecure.holiday_school_active(uuid), primesecure.holiday_signal(), primesecure.holiday_refresh(),
  primesecure.holiday_notify(), primesecure.holiday_tick() from public, anon, authenticated;
grant execute on function primesecure.holiday_tick() to service_role;

-- ---- the two wrappers the agent actually reads -----------------------------------------------

-- Check-in policy (hidden apps, allow-list, Settings, installs, web filter).
alter function public.effective_policy(uuid) rename to effective_policy_before_holiday;
revoke all on function public.effective_policy_before_holiday(uuid) from public, anon, authenticated, service_role;
create function public.effective_policy(p_device_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare base jsonb; st jsonb; prof primesecure.holiday_profile;
begin
  base := public.effective_policy_before_holiday(p_device_id);
  if base = '{}'::jsonb then return base; end if;
  st := primesecure.holiday_state(p_device_id);
  if not coalesce((st ->> 'active')::boolean, false) then return base; end if;
  select * into prof from primesecure.holiday_profile;
  if prof.relax_apps then base := base || jsonb_build_object('hidden_apps', '[]'::jsonb, 'allowed_apps', '[]'::jsonb); end if;
  if prof.relax_settings then base := base || jsonb_build_object('hide_settings', false); end if;
  if prof.relax_installs then base := base || jsonb_build_object('block_installs', false); end if;
  if prof.relax_web then base := base || jsonb_build_object('web_filter', 'off'); end if;
  return base || jsonb_build_object('holiday', true);
end $$;
revoke all on function public.effective_policy(uuid) from public, anon, authenticated;
grant execute on function public.effective_policy(uuid) to service_role;

-- Device management settings (USB, Bluetooth, app lists, Settings lock).
alter function public.device_hub() rename to device_hub_before_holiday;
revoke all on function public.device_hub_before_holiday() from public, anon, authenticated, service_role;
create function public.device_hub() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare result jsonb; did uuid; st jsonb; m jsonb; prof primesecure.holiday_profile;
begin
  result := public.device_hub_before_holiday();
  did := public.current_device_id();
  if did is null then return result; end if;
  st := primesecure.holiday_state(did);
  result := result || jsonb_build_object('holiday', st);
  if not coalesce((st ->> 'active')::boolean, false) then return result; end if;
  select * into prof from primesecure.holiday_profile;
  m := coalesce(result -> 'management', '{}'::jsonb);
  if prof.relax_usb then m := m || jsonb_build_object('block_usb_storage', false, 'block_usb_transfer', false); end if;
  if prof.relax_bluetooth then m := m || jsonb_build_object('block_bluetooth', false, 'block_bluetooth_transfer', false); end if;
  if prof.relax_apps then
    m := m || jsonb_build_object('approved_apps_only', false, 'blocked_packages', '[]'::jsonb, 'hide_file_managers', false);
  end if;
  if prof.relax_settings then
    m := m || jsonb_build_object('lock_device_settings', false, 'lock_network_settings', false);
  end if;
  -- Factory reset, debugging features and extra user accounts stay exactly as the school set them.
  return result || jsonb_build_object('management', m);
end $$;
revoke all on function public.device_hub() from public, anon;
grant execute on function public.device_hub() to authenticated, service_role;

-- ---- staff (dashboard) -----------------------------------------------------------------------

create function primesecure.staff_holiday_overview() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if auth.uid() is null or not coalesce(public.is_super_admin(), false) then
    raise exception 'RoboKorda administrator access required' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'today', primesecure.holiday_today(),
    'profile', (select to_jsonb(p) - 'id' from primesecure.holiday_profile p),
    'periods', coalesce((select jsonb_agg(to_jsonb(x) order by x.starts_on) from primesecure.holiday_periods x), '[]'::jsonb),
    'schools', coalesce((select jsonb_agg(jsonb_build_object(
        'id', s.id, 'name', s.name, 'mode', coalesce(h.mode, 'off'), 'active', primesecure.holiday_school_active(s.id),
        'devices', (select count(*) from public.devices d where d.school_id = s.id and d.status not in ('pending', 'retired')))
        order by s.name)
      from public.schools s left join primesecure.holiday_school h on h.school_id = s.id), '[]'::jsonb),
    'testing', (select count(*) from primesecure.holiday_device where state = 'on' and until > now()),
    'notices', coalesce((select jsonb_agg(jsonb_build_object('school_id', n.school_id, 'period_id', n.period_id,
        'kind', n.kind, 'sent_at', n.sent_at, 'devices', n.devices) order by n.sent_at desc)
      from (select * from primesecure.holiday_notices order by sent_at desc limit 30) n), '[]'::jsonb));
end $$;

create function primesecure.staff_holiday_save_profile(
  p_enabled boolean, p_usb boolean, p_bluetooth boolean, p_apps boolean, p_settings boolean, p_installs boolean, p_web boolean
) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
begin
  if auth.uid() is null or not coalesce(public.is_super_admin(), false) then
    raise exception 'RoboKorda administrator access required' using errcode = '42501';
  end if;
  update primesecure.holiday_profile set enabled = coalesce(p_enabled, enabled), relax_usb = coalesce(p_usb, relax_usb),
    relax_bluetooth = coalesce(p_bluetooth, relax_bluetooth), relax_apps = coalesce(p_apps, relax_apps),
    relax_settings = coalesce(p_settings, relax_settings), relax_installs = coalesce(p_installs, relax_installs),
    relax_web = coalesce(p_web, relax_web), updated_at = now(), updated_by = auth.uid();
  perform primesecure.holiday_refresh();
  return jsonb_build_object('ok', true);
end $$;

create function primesecure.staff_holiday_save_period(
  p_id uuid, p_school uuid, p_name text, p_starts date, p_ends date, p_confirmed boolean, p_source text
) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare pid uuid;
begin
  if auth.uid() is null or not coalesce(public.is_super_admin(), false) then
    raise exception 'RoboKorda administrator access required' using errcode = '42501';
  end if;
  if p_name is null or length(btrim(p_name)) not between 1 and 80 then raise exception 'Give the holiday a name.' using errcode = '22023'; end if;
  if p_starts is null or p_ends is null or p_ends < p_starts then raise exception 'The last day cannot be before the first day.' using errcode = '22023'; end if;
  if p_starts < date '2024-01-01' or p_ends > date '2040-12-31' or p_ends - p_starts > 120 then
    raise exception 'Check the dates (a holiday is at most 120 days).' using errcode = '22023';
  end if;
  if p_school is not null and not exists (select 1 from public.schools where id = p_school) then
    raise exception 'Unknown school.' using errcode = '22023';
  end if;
  if p_id is null then
    insert into primesecure.holiday_periods(school_id, name, starts_on, ends_on, confirmed, source)
      values (p_school, btrim(p_name), p_starts, p_ends, coalesce(p_confirmed, true), left(coalesce(p_source, ''), 300))
      returning id into pid;
  else
    update primesecure.holiday_periods set school_id = p_school, name = btrim(p_name), starts_on = p_starts, ends_on = p_ends,
      confirmed = coalesce(p_confirmed, true), source = left(coalesce(p_source, ''), 300)
      where id = p_id returning id into pid;
    if pid is null then raise exception 'That holiday no longer exists.' using errcode = 'P0002'; end if;
  end if;
  perform primesecure.holiday_refresh();
  return jsonb_build_object('ok', true, 'id', pid);
end $$;

create function primesecure.staff_holiday_delete_period(p_id uuid) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
begin
  if auth.uid() is null or not coalesce(public.is_super_admin(), false) then
    raise exception 'RoboKorda administrator access required' using errcode = '42501';
  end if;
  delete from primesecure.holiday_periods where id = p_id;
  perform primesecure.holiday_refresh();
  return jsonb_build_object('ok', true);
end $$;

-- mode: 'off' (school policy always), 'auto' (follow the calendar), 'on' (holiday now, until set back).
create function primesecure.staff_holiday_set_school(p_school uuid, p_mode text) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
begin
  if auth.uid() is null or not coalesce(public.is_super_admin(), false) then
    raise exception 'RoboKorda administrator access required' using errcode = '42501';
  end if;
  if p_mode not in ('off', 'auto', 'on') then raise exception 'Unknown mode.' using errcode = '22023'; end if;
  if not exists (select 1 from public.schools where id = p_school) then raise exception 'Unknown school.' using errcode = '22023'; end if;
  insert into primesecure.holiday_school(school_id, mode, updated_by) values (p_school, p_mode, auth.uid())
    on conflict (school_id) do update set mode = excluded.mode, updated_at = now(), updated_by = auth.uid();
  perform primesecure.holiday_refresh();
  return jsonb_build_object('ok', true, 'active', primesecure.holiday_school_active(p_school));
end $$;

-- The per-PrimeBook test button. 'on' lasts 24 hours at most; 'off' keeps school policy even in the holidays;
-- 'clear' goes back to following the school.
create function primesecure.staff_holiday_set_device(p_device uuid, p_state text) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
begin
  if auth.uid() is null or not coalesce(public.is_super_admin(), false) then
    raise exception 'RoboKorda administrator access required' using errcode = '42501';
  end if;
  if not exists (select 1 from public.devices where id = p_device and status not in ('pending', 'retired')) then
    raise exception 'Unknown PrimeBook.' using errcode = 'P0002';
  end if;
  if p_state = 'clear' then
    delete from primesecure.holiday_device where device_id = p_device;
  elsif p_state = 'on' then
    insert into primesecure.holiday_device(device_id, state, set_by, set_at, until)
      values (p_device, 'on', auth.uid(), now(), now() + interval '24 hours')
      on conflict (device_id) do update set state = 'on', set_by = auth.uid(), set_at = now(), until = now() + interval '24 hours';
  elsif p_state = 'off' then
    insert into primesecure.holiday_device(device_id, state, set_by, set_at, until)
      values (p_device, 'off', auth.uid(), now(), null)
      on conflict (device_id) do update set state = 'off', set_by = auth.uid(), set_at = now(), until = null;
  else
    raise exception 'Unknown state.' using errcode = '22023';
  end if;
  return primesecure.holiday_state(p_device) || jsonb_build_object('ok', true);
end $$;

-- What a PrimeBook's page shows: any staff member who can see the school may look.
create function primesecure.staff_holiday_device_state(p_device uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare d public.devices; o primesecure.holiday_device; m text;
begin
  select * into d from public.devices where id = p_device;
  if auth.uid() is null or d.id is null or not coalesce(public.can_view_school(d.school_id), false) then
    raise exception 'Not allowed' using errcode = '42501';
  end if;
  select * into o from primesecure.holiday_device where device_id = p_device;
  select hs.mode into m from primesecure.holiday_school hs where hs.school_id = d.school_id;
  return primesecure.holiday_state(p_device) || jsonb_build_object(
    'school_mode', coalesce(m, 'off'),
    'override', case when o.device_id is null then null
                else jsonb_build_object('state', o.state, 'set_at', o.set_at, 'until', o.until) end);
end $$;

-- "Check now": runs the hourly job immediately (safe to repeat; notices are sent once).
create function primesecure.staff_holiday_run_now() returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
begin
  if auth.uid() is null or not coalesce(public.is_super_admin(), false) then
    raise exception 'RoboKorda administrator access required' using errcode = '42501';
  end if;
  return primesecure.holiday_tick();
end $$;

revoke all on function primesecure.staff_holiday_overview(), primesecure.staff_holiday_save_profile(boolean, boolean, boolean, boolean, boolean, boolean, boolean),
  primesecure.staff_holiday_save_period(uuid, uuid, text, date, date, boolean, text), primesecure.staff_holiday_delete_period(uuid),
  primesecure.staff_holiday_set_school(uuid, text), primesecure.staff_holiday_set_device(uuid, text),
  primesecure.staff_holiday_device_state(uuid), primesecure.staff_holiday_run_now() from public, anon;
grant execute on function primesecure.staff_holiday_overview(), primesecure.staff_holiday_save_profile(boolean, boolean, boolean, boolean, boolean, boolean, boolean),
  primesecure.staff_holiday_save_period(uuid, uuid, text, date, date, boolean, text), primesecure.staff_holiday_delete_period(uuid),
  primesecure.staff_holiday_set_school(uuid, text), primesecure.staff_holiday_set_device(uuid, text),
  primesecure.staff_holiday_device_state(uuid), primesecure.staff_holiday_run_now() to authenticated, service_role;

notify pgrst, 'reload schema';
