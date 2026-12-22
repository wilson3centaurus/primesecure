-- PrimeParent v1 (information only): a parent sees their own child's PrimeBook status, where it
-- last was, daily screen time and top apps, and can ask "Locate now" a few times a day.
--
-- Parents get NO Supabase login account. The auth server is shared by every project on this
-- VPS and its 'authenticated' role can reach other projects' tables, so handing the public an
-- authenticated JWT is not safe. A parent instead holds an opaque session token (only its
-- SHA-256 is stored here). The dashboard API calls the parent_* functions with the service
-- role, and they answer only for that parent's own children.
--
-- Getting in: staff press "Invite parent" (staff_create_parent_invite) for a PrimeBook whose
-- guardian enrolment exists; the one-time code goes to the guardian on WhatsApp; the app
-- redeems it with the last 4 characters of the guardian's national ID. Five wrong IDs lock the
-- code; codes expire after 7 days; a new invite replaces the previous unused one.
--
-- When a PrimeBook is unassigned or transferred, its guardian enrolment is deleted and the
-- parent's link goes with it (on delete cascade).

create table primesecure.parent_accounts (
  id           uuid primary key default gen_random_uuid(),
  phone        text not null unique check (phone ~ '^\+[1-9][0-9]{7,14}$'),
  display_name text not null check (length(display_name) between 1 and 160),
  created_at   timestamptz not null default now()
);

create table primesecure.parent_invites (
  id              uuid primary key default gen_random_uuid(),
  enrolment_id    uuid not null references primesecure.guardian_enrolments(id) on delete cascade,
  code_hash       text not null unique,
  created_by      uuid,
  created_at      timestamptz not null default now(),
  expires_at      timestamptz not null,
  used_at         timestamptz,
  failed_attempts integer not null default 0
);
create index parent_invites_enrolment_idx on primesecure.parent_invites(enrolment_id, created_at desc);

create table primesecure.parent_links (
  account_id   uuid not null references primesecure.parent_accounts(id) on delete cascade,
  enrolment_id uuid not null references primesecure.guardian_enrolments(id) on delete cascade,
  created_at   timestamptz not null default now(),
  primary key (account_id, enrolment_id)
);
create index parent_links_enrolment_idx on primesecure.parent_links(enrolment_id);

create table primesecure.parent_sessions (
  id           uuid primary key default gen_random_uuid(),
  account_id   uuid not null references primesecure.parent_accounts(id) on delete cascade,
  token_hash   text not null unique,
  label        text not null default '',
  created_at   timestamptz not null default now(),
  last_used_at timestamptz not null default now(),
  revoked_at   timestamptz
);
create index parent_sessions_account_idx on primesecure.parent_sessions(account_id);

create table primesecure.parent_locates (
  id         bigint generated always as identity primary key,
  account_id uuid not null references primesecure.parent_accounts(id) on delete cascade,
  device_id  uuid not null references public.devices(id) on delete cascade,
  created_at timestamptz not null default now()
);
create index parent_locates_device_idx on primesecure.parent_locates(device_id, created_at desc);

alter table primesecure.parent_accounts enable row level security;
alter table primesecure.parent_invites enable row level security;
alter table primesecure.parent_links enable row level security;
alter table primesecure.parent_sessions enable row level security;
alter table primesecure.parent_locates enable row level security;
revoke all on table primesecure.parent_accounts, primesecure.parent_invites, primesecure.parent_links,
  primesecure.parent_sessions, primesecure.parent_locates from public, anon, authenticated;
grant all on table primesecure.parent_accounts, primesecure.parent_invites, primesecure.parent_links,
  primesecure.parent_sessions, primesecure.parent_locates to service_role;

-- Staff may see whether a child's parent is connected and whether an invite is waiting
-- (never the code hash, never sessions).
grant select on table primesecure.parent_links to authenticated;
grant select (id, enrolment_id, created_at, expires_at, used_at, failed_attempts) on table primesecure.parent_invites to authenticated;
create policy parent_links_staff_read on primesecure.parent_links for select to authenticated
  using (exists (select 1 from primesecure.guardian_enrolments e where e.id = enrolment_id and public.can_manage_school(e.school_id)));
create policy parent_invites_staff_read on primesecure.parent_invites for select to authenticated
  using (exists (select 1 from primesecure.guardian_enrolments e where e.id = enrolment_id and public.can_manage_school(e.school_id)));

-- ---- internal helpers (not callable from the API) ------------------------------------------

create function primesecure.parent_hash(p text) returns text
language sql immutable set search_path = '' as $$
  select encode(extensions.digest(convert_to(p, 'UTF8'), 'sha256'), 'hex')
$$;

-- 12 characters from a 32-letter alphabet without 0/O/1/I (60 bits); 256 % 32 = 0, so unbiased.
create function primesecure.parent_new_code() returns text
language sql volatile set search_path = '' as $$
  select string_agg(substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789', (get_byte(b, i) % 32) + 1, 1), '' order by i)
  from (select extensions.gen_random_bytes(12) as b) x, generate_series(0, 11) i
$$;

-- The account behind a live session token, or null. Touches last_used_at at most every 10 minutes.
create function primesecure.parent_account(p_token text) returns uuid
language plpgsql volatile set search_path = '' as $$
declare s primesecure.parent_sessions;
begin
  if p_token is null or p_token !~ '^[0-9a-f]{64}$' then return null; end if;
  select * into s from primesecure.parent_sessions where token_hash = primesecure.parent_hash(p_token) and revoked_at is null;
  if s.id is null then return null; end if;
  if s.last_used_at < now() - interval '10 minutes' then
    update primesecure.parent_sessions set last_used_at = now() where id = s.id;
  end if;
  return s.account_id;
end $$;

-- Start of today in Zimbabwe, for the daily "Locate now" allowance.
create function primesecure.parent_day_start() returns timestamptz
language sql stable set search_path = '' as $$
  select date_trunc('day', now() at time zone 'Africa/Harare') at time zone 'Africa/Harare'
$$;

revoke all on function primesecure.parent_hash(text), primesecure.parent_new_code(), primesecure.parent_account(text),
  primesecure.parent_day_start() from public, anon, authenticated;

-- ---- staff ----------------------------------------------------------------------------------

create function primesecure.staff_create_parent_invite(p_device uuid) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  e primesecure.guardian_enrolments;
  code text;
  expires timestamptz := now() + interval '7 days';
begin
  select * into e from primesecure.guardian_enrolments where device_id = p_device;
  if auth.uid() is null or (e.id is not null and not coalesce(public.can_manage_school(e.school_id), false)) then
    raise exception 'School administrator access required' using errcode = '42501';
  end if;
  if e.id is null then
    raise exception 'This PrimeBook has no parent details yet. The parent registers them when the PrimeBook is set up.' using errcode = 'P0002';
  end if;
  update primesecure.parent_invites set expires_at = now()
    where enrolment_id = e.id and used_at is null and expires_at > now();
  code := primesecure.parent_new_code();
  insert into primesecure.parent_invites(enrolment_id, code_hash, created_by, expires_at)
    values (e.id, primesecure.parent_hash(code), auth.uid(), expires);
  return jsonb_build_object(
    'code', substr(code, 1, 4) || '-' || substr(code, 5, 4) || '-' || substr(code, 9, 4),
    'expires_at', expires,
    'guardian_name', e.guardian_first_name || ' ' || e.guardian_last_name,
    'guardian_whatsapp', e.guardian_whatsapp,
    'student_name', e.student_first_name || ' ' || e.student_last_name);
end $$;
revoke all on function primesecure.staff_create_parent_invite(uuid) from public, anon;
grant execute on function primesecure.staff_create_parent_invite(uuid) to authenticated;

-- ---- parent (service role only: called by the dashboard API) -----------------------------------
-- Errors come back as {"error": "..."} rather than exceptions, so a wrong-ID attempt is counted
-- (an exception would roll the count back).

create function primesecure.parent_redeem(p_code text, p_id_last4 text, p_label text default '', p_current_token text default null)
returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  norm text := upper(regexp_replace(coalesce(p_code, ''), '[^A-Za-z0-9]', '', 'g'));
  given text := upper(regexp_replace(coalesce(p_id_last4, ''), '[^A-Za-z0-9]', '', 'g'));
  i primesecure.parent_invites;
  e primesecure.guardian_enrolments;
  idnum text;
  acc uuid;
  tok text;
begin
  if length(norm) <> 12 then return jsonb_build_object('error', 'invalid_code'); end if;
  select * into i from primesecure.parent_invites where code_hash = primesecure.parent_hash(norm) for update;
  if i.id is null then return jsonb_build_object('error', 'invalid_code'); end if;
  if i.used_at is not null then return jsonb_build_object('error', 'code_used'); end if;
  if i.expires_at <= now() then return jsonb_build_object('error', 'code_expired'); end if;
  if i.failed_attempts >= 5 then return jsonb_build_object('error', 'code_locked'); end if;
  select * into e from primesecure.guardian_enrolments where id = i.enrolment_id;
  if e.id is null then return jsonb_build_object('error', 'invalid_code'); end if;

  -- Accept the last 4 characters of the ID as written, or its last 4 digits
  -- (Zimbabwe IDs end in a letter and two digits, e.g. 63-2208731F42: "1F42" or "3142").
  idnum := upper(regexp_replace(e.guardian_id_number, '[^A-Za-z0-9]', '', 'g'));
  if length(given) <> 4 or (given <> right(idnum, 4) and given <> right(regexp_replace(idnum, '[^0-9]', '', 'g'), 4)) then
    update primesecure.parent_invites set failed_attempts = failed_attempts + 1 where id = i.id;
    return jsonb_build_object('error', 'id_mismatch', 'attempts_left', greatest(0, 4 - i.failed_attempts));
  end if;

  -- Adding another child from a phone that is already connected keeps that account.
  acc := primesecure.parent_account(p_current_token);
  if acc is null then
    insert into primesecure.parent_accounts(phone, display_name)
      values (e.guardian_phone, e.guardian_first_name || ' ' || e.guardian_last_name)
      on conflict (phone) do update set display_name = excluded.display_name
      returning id into acc;
    tok := encode(extensions.gen_random_bytes(32), 'hex');
    insert into primesecure.parent_sessions(account_id, token_hash, label)
      values (acc, primesecure.parent_hash(tok), left(coalesce(p_label, ''), 80));
  else
    tok := p_current_token;
  end if;
  insert into primesecure.parent_links(account_id, enrolment_id) values (acc, e.id) on conflict do nothing;
  update primesecure.parent_invites set used_at = now() where id = i.id;
  return jsonb_build_object('token', tok, 'student_name', e.student_first_name || ' ' || e.student_last_name);
end $$;

create function primesecure.parent_home(p_token text) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  acc uuid := primesecure.parent_account(p_token);
  today date := (now() at time zone 'Africa/Harare')::date;
begin
  if acc is null then return jsonb_build_object('error', 'signed_out'); end if;
  return jsonb_build_object(
    'server_time', now(),
    'account', (select jsonb_build_object('name', a.display_name, 'phone', a.phone) from primesecure.parent_accounts a where a.id = acc),
    'children', coalesce((
      select jsonb_agg(c.child order by c.name)
      from (
        select e.student_first_name || ' ' || e.student_last_name as name,
          jsonb_build_object(
            'device_id', d.id,
            'prime_id', d.prime_id,
            'student_name', e.student_first_name || ' ' || e.student_last_name,
            'class_form', e.class_form,
            'class_section', e.class_section,
            'school_name', s.name,
            'status', d.status,
            'lost_mode', d.lost_mode,
            'battery_level', d.battery_level,
            'last_seen_at', d.last_seen_at,
            'location', (
              select jsonb_build_object('lat', l.lat, 'lng', l.lng, 'accuracy', l.accuracy, 'at', l.created_at)
              from public.locations l where l.device_id = d.id order by l.created_at desc limit 1),
            'screen_days', (
              select coalesce(jsonb_agg(jsonb_build_object('day', u.day, 'screen_ms', u.screen_ms) order by u.day), '[]'::jsonb)
              from public.device_usage_daily u where u.device_id = d.id and u.day >= today - 6),
            'top_apps', (
              select coalesce(jsonb_agg(jsonb_build_object('label', t.label, 'ms', t.ms) order by t.ms desc), '[]'::jsonb)
              from (
                select max(coalesce(nullif(btrim(a.label), ''), a.package)) as label, sum(a.foreground_ms) as ms
                from public.device_app_usage_daily a
                where a.device_id = d.id and a.day >= today - 6
                group by a.package order by sum(a.foreground_ms) desc limit 5) t),
            'locates_left', greatest(0, 3 - (
              select count(*) from primesecure.parent_locates p
              where p.device_id = d.id and p.created_at >= primesecure.parent_day_start()))::int
          ) as child
        from primesecure.parent_links k
        join primesecure.guardian_enrolments e on e.id = k.enrolment_id
        join public.devices d on d.id = e.device_id
        join public.schools s on s.id = e.school_id
        where k.account_id = acc) c), '[]'::jsonb));
end $$;

-- "Locate now": three a day per PrimeBook (shared by its guardians). The PrimeBook is told,
-- so locating is never secret: tracking, not spying.
create function primesecure.parent_locate(p_token text, p_device uuid) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  acc uuid := primesecure.parent_account(p_token);
  d public.devices;
  who text;
  used int;
begin
  if acc is null then return jsonb_build_object('error', 'signed_out'); end if;
  if not exists (
    select 1 from primesecure.parent_links k join primesecure.guardian_enrolments e on e.id = k.enrolment_id
    where k.account_id = acc and e.device_id = p_device) then
    return jsonb_build_object('error', 'not_linked');
  end if;
  -- Serialise parent locates per PrimeBook (keeps the daily count exact) without locking the
  -- devices row the agent updates on every check-in.
  perform pg_advisory_xact_lock(hashtext('parent_locate:' || p_device::text));
  select * into d from public.devices where id = p_device;
  if d.id is null or d.status in ('pending', 'retired') then return jsonb_build_object('error', 'unavailable'); end if;
  select count(*) into used from primesecure.parent_locates where device_id = p_device and created_at >= primesecure.parent_day_start();
  if used >= 3 then return jsonb_build_object('error', 'limit', 'locates_left', 0); end if;
  select split_part(display_name, ' ', 1) into who from primesecure.parent_accounts where id = acc;
  insert into primesecure.parent_locates(account_id, device_id) values (acc, p_device);
  insert into public.commands(device_id, type, status, payload)
    values (p_device, 'locate', 'pending', jsonb_build_object('request_id', gen_random_uuid(), 'by', 'parent'));
  insert into public.commands(device_id, type, status, payload)
    values (p_device, 'message', 'pending', jsonb_build_object(
      'title', 'Your family checked in',
      'body', coalesce(who, 'Your parent') || ' asked where your PrimeBook is, so PrimeSecure shared its location with them. Families looking out for each other.',
      'from', 'PrimeSecure', 'image_url', null, 'image_path', null, 'require_ack', false, 'sent_at', now()));
  return jsonb_build_object('ok', true, 'locates_left', 2 - used);
end $$;

create function primesecure.parent_sign_out(p_token text) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
begin
  if p_token is not null and p_token ~ '^[0-9a-f]{64}$' then
    update primesecure.parent_sessions set revoked_at = now()
      where token_hash = primesecure.parent_hash(p_token) and revoked_at is null;
  end if;
  return jsonb_build_object('ok', true);
end $$;

revoke all on function primesecure.parent_redeem(text, text, text, text), primesecure.parent_home(text),
  primesecure.parent_locate(text, uuid), primesecure.parent_sign_out(text) from public, anon, authenticated;
grant execute on function primesecure.parent_redeem(text, text, text, text), primesecure.parent_home(text),
  primesecure.parent_locate(text, uuid), primesecure.parent_sign_out(text) to service_role;
