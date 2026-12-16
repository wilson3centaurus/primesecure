-- App removal list: apps that must come off PrimeBooks (for example preloaded apps that are
-- not in the App Store).
--
-- * primesecure.app_removals: one row per package. school_id null = every PrimeBook
--   (RoboKorda only); otherwise one school's PrimeBooks.
-- * primesecure.device_app_removals(): for the calling PrimeBook, the packages to remove.
--   Packages approved in the App Store for that PrimeBook are left out, so approving an
--   app again always wins over an old removal entry. The agent caches the list and removes
--   the apps whenever it can. Returns {"packages": [...]}, including offline and after a later reinstall.
-- * primesecure.staff_seen_apps(): non-system apps reported by PrimeBooks (from
--   devices.installed_apps), with how many PrimeBooks have each, so admins can pick
--   preloaded apps without typing package names.
-- * primesecure.staff_add_app_removals() / staff_delete_app_removal(): manage the list.

create table if not exists primesecure.app_removals (
  id uuid primary key default gen_random_uuid(),
  school_id uuid references public.schools(id) on delete cascade,
  package_name text not null check (length(package_name) <= 200 and package_name ~ '^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$'),
  label text not null default '' check (length(label) <= 160),
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now()
);
create unique index if not exists app_removals_scope_package_idx
  on primesecure.app_removals (coalesce(school_id, '00000000-0000-0000-0000-000000000000'::uuid), package_name);
alter table primesecure.app_removals enable row level security;
revoke all on table primesecure.app_removals from public, anon, authenticated;
grant select on table primesecure.app_removals to authenticated;
grant all on table primesecure.app_removals to service_role;
drop policy if exists app_removals_staff_read on primesecure.app_removals;
create policy app_removals_staff_read on primesecure.app_removals for select to authenticated
  using (public.is_super_admin() or (school_id is null and public.auth_role() is not null)
    or coalesce(public.can_view_school(school_id), false));

create or replace function primesecure.device_app_removals()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare d public.devices;
begin
  select * into d from public.devices where auth_user_id = auth.uid() and auth.uid() is not null and status <> 'retired';
  if d.id is null then raise exception 'Device enrollment required' using errcode = '42501'; end if;
  return jsonb_build_object('packages', coalesce((
    select jsonb_agg(distinct r.package_name order by r.package_name)
      from primesecure.app_removals r
     where (r.school_id is null or r.school_id = d.school_id)
       and not coalesce(public.hub_app_allowed(d.id, r.package_name), false)
  ), '[]'::jsonb));
end;
$$;
revoke all on function primesecure.device_app_removals() from public, anon;
grant execute on function primesecure.device_app_removals() to authenticated;

-- p_school null with a super admin: every PrimeBook. Otherwise one school's PrimeBooks.
create or replace function primesecure.staff_seen_apps(p_school uuid)
returns table(package_name text, label text, devices bigint, total bigint)
language plpgsql stable security definer set search_path = '' as $$
begin
  if auth.uid() is null or not (case when p_school is null then public.is_super_admin() else coalesce(public.can_manage_school(p_school), false) end) then
    raise exception 'School administrator access required' using errcode = '42501';
  end if;
  return query
    with scoped as (
      select d.id, d.installed_apps from public.devices d
       where d.status <> 'retired' and d.installed_apps is not null and (p_school is null or d.school_id = p_school)
    ), apps as (
      select s.id, a->>'package' as pkg, nullif(a->>'label', '') as lbl
        from scoped s, jsonb_array_elements(s.installed_apps) a
       where not coalesce((a->>'system')::boolean, false) and a->>'package' is not null
    )
    select apps.pkg, left(coalesce(max(apps.lbl), apps.pkg), 160), count(distinct apps.id), (select count(*) from scoped)
      from apps
     where apps.pkg <> 'com.robokorda.primesecure'
     group by apps.pkg
     order by count(distinct apps.id) desc, apps.pkg
     limit 1000;
end;
$$;
revoke all on function primesecure.staff_seen_apps(uuid) from public, anon;
grant execute on function primesecure.staff_seen_apps(uuid) to authenticated;

-- p_apps: [{"package": "...", "label": "..."}]. Existing entries are skipped.
create or replace function primesecure.staff_add_app_removals(p_school uuid, p_apps jsonb)
returns integer language plpgsql security definer set search_path = '' as $$
declare a jsonb; v_pkg text; v_added integer := 0;
begin
  if auth.uid() is null or not (case when p_school is null then public.is_super_admin() else coalesce(public.can_manage_school(p_school), false) end) then
    raise exception 'School administrator access required' using errcode = '42501';
  end if;
  if jsonb_typeof(p_apps) <> 'array' or jsonb_array_length(p_apps) > 200 then
    raise exception 'Choose at most 200 apps at a time' using errcode = '22023';
  end if;
  for a in select value from jsonb_array_elements(p_apps) loop
    v_pkg := btrim(coalesce(a->>'package', ''));
    if length(v_pkg) > 200 or v_pkg !~ '^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$' then
      raise exception 'Invalid package name: %', left(v_pkg, 80) using errcode = '22023';
    end if;
    if v_pkg in ('com.robokorda.primesecure', 'com.android.settings', 'android') then
      raise exception '% cannot be removed', v_pkg using errcode = '22023';
    end if;
    insert into primesecure.app_removals(school_id, package_name, label)
      values (p_school, v_pkg, left(btrim(coalesce(a->>'label', '')), 160))
      on conflict do nothing;
    if found then v_added := v_added + 1; end if;
  end loop;
  return v_added;
end;
$$;
revoke all on function primesecure.staff_add_app_removals(uuid, jsonb) from public, anon;
grant execute on function primesecure.staff_add_app_removals(uuid, jsonb) to authenticated;

create or replace function primesecure.staff_delete_app_removal(p_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare v_school uuid; v_found boolean;
begin
  select school_id, true into v_school, v_found from primesecure.app_removals where id = p_id;
  if auth.uid() is null or not coalesce(v_found, false) or not (case when v_school is null then public.is_super_admin() else coalesce(public.can_manage_school(v_school), false) end) then
    raise exception 'School administrator access required' using errcode = '42501';
  end if;
  delete from primesecure.app_removals where id = p_id;
end;
$$;
revoke all on function primesecure.staff_delete_app_removal(uuid) from public, anon;
grant execute on function primesecure.staff_delete_app_removal(uuid) to authenticated;
