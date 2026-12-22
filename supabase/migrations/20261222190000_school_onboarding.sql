-- School onboarding: a logo per school, the sender mailbox for invite emails, and a log of invites.
-- Also fixes the holiday profile "Save" button (see the first statement).
-- New objects only, in primesecure (SHARED_DB_RULES.md). Nothing here changes how PrimeBooks behave.

-- 1. Fix for 20261222180000_holiday_profile.sql: the API runs with pg-safeupdate, which refuses an UPDATE
--    without a WHERE clause even inside a function. The profile is one row (id is always true), so say so.
create or replace function primesecure.staff_holiday_save_profile(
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
    relax_web = coalesce(p_web, relax_web), updated_at = now(), updated_by = auth.uid()
    where id;
  perform primesecure.holiday_refresh();
  return jsonb_build_object('ok', true);
end $$;

-- 2. School logo. The image lives in the public Storage bucket 'primesecure-school-logos' (logos are not
--    private); this row only remembers which file. Only the dashboard server (service role) writes it.
create table primesecure.school_profile (
  school_id  uuid primary key references public.schools(id) on delete cascade,
  logo_path  text check (logo_path is null or logo_path ~ '^[0-9a-f-]{36}/[A-Za-z0-9._-]{1,120}$'),
  updated_at timestamptz not null default now(),
  updated_by uuid
);

-- 3. The mailbox that sends invite emails (a Gmail address plus an app password). The password is sealed with
--    AES-256-GCM by the dashboard server using PASSWORD_VAULT_KEY, which exists only in Vercel, so a database
--    dump never exposes it. One row. Service role only: never readable through the API.
create table primesecure.mail_settings (
  id                  boolean primary key default true check (id),
  sender_email        text not null check (length(sender_email) <= 254 and sender_email ~ '^[^@[:space:]<>]+@[^@[:space:]<>]+\.[^@[:space:]<>]+$'),
  sender_name         text not null default 'PrimeSecure' check (length(sender_name) between 1 and 80),
  smtp_host           text not null default 'smtp.gmail.com' check (smtp_host ~ '^[A-Za-z0-9.-]{3,253}$'),
  smtp_port           integer not null default 465 check (smtp_port = 465),   -- implicit TLS only
  password_ciphertext text not null,
  password_iv         text not null,
  key_version         integer not null default 1,
  updated_at          timestamptz not null default now(),
  updated_by          uuid
);

-- 4. Who was invited, how, and whether it worked (no passwords, ever). Feeds the admin analytics later.
create table primesecure.staff_invite_log (
  id         uuid primary key default gen_random_uuid(),
  school_id  uuid not null references public.schools(id) on delete cascade,
  profile_id uuid,
  role       text not null check (role in ('school_admin', 'teacher')),
  channel    text not null check (channel in ('email', 'whatsapp', 'copy')),
  outcome    text not null check (outcome in ('sent', 'prepared', 'failed')),
  sent_by    uuid,
  created_at timestamptz not null default now()
);
create index staff_invite_log_school_idx on primesecure.staff_invite_log(school_id, created_at desc);

alter table primesecure.school_profile enable row level security;
alter table primesecure.mail_settings enable row level security;
alter table primesecure.staff_invite_log enable row level security;
revoke all on table primesecure.school_profile, primesecure.mail_settings, primesecure.staff_invite_log from public, anon, authenticated;
grant all on table primesecure.school_profile, primesecure.mail_settings, primesecure.staff_invite_log to service_role;

-- Staff of a school may read its profile row (the logo); everything else here is service role only.
grant select on table primesecure.school_profile to authenticated;
create policy school_profile_read on primesecure.school_profile for select to authenticated
  using (coalesce(public.can_view_school(school_id), false));

notify pgrst, 'reload schema';
