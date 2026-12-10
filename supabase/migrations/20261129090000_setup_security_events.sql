create schema if not exists primesecure;

create table if not exists primesecure.setup_security_events (
  id uuid primary key default gen_random_uuid(),
  school_id uuid references public.schools(id) on delete set null,
  device_id uuid references public.devices(id) on delete set null,
  event_type text not null check (event_type in ('page_view','code_failed','code_verified','support_requested')),
  severity text not null default 'info' check (severity in ('info','warning','urgent')),
  request_secret_hash text not null check (request_secret_hash ~ '^[0-9a-f]{64}$'),
  hardware_id text,
  prime_id text,
  serial text,
  model text,
  agent_version text,
  known_device boolean not null default false,
  repeat_visit boolean not null default false,
  visit_number integer not null default 1 check (visit_number > 0),
  outcome text,
  source_ip inet,
  wifi_ssid text,
  callback_phone text check (callback_phone is null or callback_phone ~ '^\+[1-9][0-9]{7,14}$'),
  status text not null default 'open' check (status in ('open','acknowledged','resolved')),
  acknowledged_by uuid references auth.users(id) on delete set null,
  acknowledged_at timestamptz,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default (now() + interval '90 days')
);

create index if not exists setup_security_events_school_created_idx
  on primesecure.setup_security_events(school_id, created_at desc);
create index if not exists setup_security_events_device_created_idx
  on primesecure.setup_security_events(device_id, created_at desc);
create index if not exists setup_security_events_open_idx
  on primesecure.setup_security_events(status, severity, created_at desc)
  where status = 'open';
create index if not exists setup_security_events_request_idx
  on primesecure.setup_security_events(request_secret_hash, created_at desc);

alter table primesecure.setup_security_events enable row level security;
revoke all on table primesecure.setup_security_events from public, anon, authenticated;
grant select on table primesecure.setup_security_events to authenticated, service_role;
grant insert, update, delete on table primesecure.setup_security_events to service_role;

drop policy if exists setup_security_events_staff_read on primesecure.setup_security_events;
create policy setup_security_events_staff_read on primesecure.setup_security_events
for select to authenticated using (
  coalesce(public.is_super_admin(), false)
  or (school_id is not null and coalesce(public.can_manage_school(school_id), false))
);

create or replace function primesecure.staff_setup_event_status(p_event uuid, p_status text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare changed primesecure.setup_security_events;
begin
  if p_status not in ('acknowledged','resolved') then
    raise exception 'Invalid setup event status' using errcode='22023';
  end if;
  update primesecure.setup_security_events
     set status=p_status,
         acknowledged_by=auth.uid(),
         acknowledged_at=case when p_status='acknowledged' then now() else coalesce(acknowledged_at,now()) end
   where id=p_event
     and auth.uid() is not null
     and (coalesce(public.is_super_admin(),false)
          or (school_id is not null and coalesce(public.can_manage_school(school_id),false)))
  returning * into changed;
  if changed.id is null then
    raise exception 'Setup event unavailable or administrator access required' using errcode='42501';
  end if;
  return jsonb_build_object('id',changed.id,'status',changed.status);
end $$;

revoke all on function primesecure.staff_setup_event_status(uuid,text) from public, anon;
grant execute on function primesecure.staff_setup_event_status(uuid,text) to authenticated, service_role;

do $$
begin
  if exists (select 1 from pg_publication where pubname='supabase_realtime')
     and not exists (
       select 1 from pg_publication_tables
       where pubname='supabase_realtime' and schemaname='primesecure' and tablename='setup_security_events'
     ) then
    alter publication supabase_realtime add table primesecure.setup_security_events;
  end if;
end $$;

notify pgrst, 'reload schema';
