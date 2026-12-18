-- Teachers see only their own classes, and publish notes and YouTube videos to them straight away.
--
-- * public.teacher_classes: which school classes a teacher teaches. A class row with no class name
--   ("Form 2") means the whole form. Set by school administrators with staff_set_teacher_classes.
-- * Row security: a teacher sees a PrimeBook (and its commands, locations, replies, requests and own
--   policy) only when its form and class match one of their classes. Administrators are unchanged.
-- * hub_items / prime_media_videos gain uploaded_by and class_ids. class_ids null = the whole school
--   (every existing item); otherwise only PrimeBooks in those classes receive the item. Teachers may
--   add, change and delete only their own items, aimed only at their own classes.
-- * Storage: teachers upload into <school>/teachers/<their id>/... of primesecure-hub.

create table if not exists public.teacher_classes (
  teacher_id uuid not null references public.profiles(id) on delete cascade,
  class_id uuid not null references public.school_classes(id) on delete cascade,
  school_id uuid not null references public.schools(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (teacher_id, class_id)
);
create index if not exists teacher_classes_school_idx on public.teacher_classes(school_id);
alter table public.teacher_classes enable row level security;
revoke all on table public.teacher_classes from public, anon, authenticated;
grant select on table public.teacher_classes to authenticated;
grant all on table public.teacher_classes to service_role;
drop policy if exists teacher_classes_read on public.teacher_classes;
create policy teacher_classes_read on public.teacher_classes for select to authenticated using (public.can_view_school(school_id));

-- Class ids of the signed-in teacher (empty for everyone else).
create or replace function public.teacher_class_ids()
returns uuid[] language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(t.class_id), '{}') from public.teacher_classes t
   where t.teacher_id = auth.uid() and public.auth_role() = 'teacher'
$$;

-- Whether a class list targets a PrimeBook of this form and class (null list = everyone).
create or replace function public.class_targets(p_classes uuid[], p_form text, p_class text)
returns boolean language sql stable security definer set search_path = '' as $$
  select p_classes is null or exists (select 1 from public.school_classes c
    where c.id = any(p_classes) and c.form_level = p_form
      and (coalesce(c.class_name, '') = '' or c.class_name = p_class))
$$;

-- Whether the signed-in teacher teaches a student of this school, form and class.
create or replace function public.teacher_sees(p_school uuid, p_form text, p_class text)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce(public.auth_role() = 'teacher' and p_school = public.auth_school_id()
    and public.class_targets(public.teacher_class_ids(), p_form, p_class)
    and cardinality(public.teacher_class_ids()) > 0, false)
$$;

create or replace function public.teacher_sees_device(p_device uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select public.teacher_sees(d.school_id, d.form_level, d.class_name) from public.devices d where d.id = p_device), false)
$$;

revoke all on function public.teacher_class_ids() from public, anon;
revoke all on function public.class_targets(uuid[], text, text) from public, anon;
revoke all on function public.teacher_sees(uuid, text, text) from public, anon;
revoke all on function public.teacher_sees_device(uuid) from public, anon;
grant execute on function public.teacher_class_ids() to authenticated, service_role;
grant execute on function public.class_targets(uuid[], text, text) to authenticated, service_role;
grant execute on function public.teacher_sees(uuid, text, text) to authenticated, service_role;
grant execute on function public.teacher_sees_device(uuid) to authenticated, service_role;

-- School administrators choose a teacher's classes (replaces the previous list).
create or replace function public.staff_set_teacher_classes(p_teacher uuid, p_classes uuid[])
returns integer language plpgsql security definer set search_path = '' as $$
declare v_school uuid; v_role public.app_role; v_count integer;
begin
  select school_id, role into v_school, v_role from public.profiles where id = p_teacher;
  if v_school is null or auth.uid() is null or not public.can_manage_school(v_school) then
    raise exception 'School administrator access required' using errcode = '42501';
  end if;
  if v_role <> 'teacher' then raise exception 'Classes can only be given to teachers' using errcode = '22023'; end if;
  if exists (select 1 from unnest(coalesce(p_classes, '{}')) x
             where not exists (select 1 from public.school_classes c where c.id = x and c.school_id = v_school)) then
    raise exception 'Choose classes of this school' using errcode = '22023';
  end if;
  delete from public.teacher_classes where teacher_id = p_teacher and not (class_id = any(coalesce(p_classes, '{}')));
  insert into public.teacher_classes(teacher_id, class_id, school_id)
    select p_teacher, x, v_school from unnest(coalesce(p_classes, '{}')) x on conflict do nothing;
  select count(*) into v_count from public.teacher_classes where teacher_id = p_teacher;
  return v_count;
end;
$$;
revoke all on function public.staff_set_teacher_classes(uuid, uuid[]) from public, anon;
grant execute on function public.staff_set_teacher_classes(uuid, uuid[]) to authenticated, service_role;

-- Student-level data: administrators as before, teachers only for their classes.
drop policy if exists devices_select on public.devices;
create policy devices_select on public.devices for select to authenticated
  using (public.can_manage_school(school_id) or auth_user_id = auth.uid() or public.teacher_sees(school_id, form_level, class_name));

drop policy if exists commands_select on public.commands;
create policy commands_select on public.commands for select to authenticated
  using (device_id = public.current_device_id()
    or ((public.can_manage_school(school_id) or public.teacher_sees_device(device_id))
        and (type <> 'reset_password' or public.can_manage_school(school_id))));
drop policy if exists commands_insert on public.commands;
create policy commands_insert on public.commands for insert to authenticated
  with check (status = 'pending' and created_by = auth.uid()
    and (public.can_manage_school(school_id) or (type = 'message' and public.teacher_sees_device(device_id))));

drop policy if exists locations_select on public.locations;
create policy locations_select on public.locations for select to authenticated
  using (public.can_manage_school(school_id) or public.teacher_sees_device(device_id));

drop policy if exists message_replies_read on public.message_replies;
create policy message_replies_read on public.message_replies for select to authenticated
  using (public.can_manage_school(school_id) or public.teacher_sees_device(device_id) or device_id = public.current_device_id());

drop policy if exists hub_requests_read on public.hub_requests;
create policy hub_requests_read on public.hub_requests for select to authenticated
  using (public.can_manage_school(school_id) or public.teacher_sees_device(device_id) or device_id = public.current_device_id());

drop policy if exists policies_select on public.policies;
create policy policies_select on public.policies for select to authenticated
  using (public.can_manage_school(school_id)
    or (device_id is null and public.can_view_school(school_id))
    or (device_id is not null and public.teacher_sees_device(device_id))
    or device_id = public.current_device_id()
    or (device_id is null and school_id = (select d.school_id from public.devices d where d.id = public.current_device_id())));

-- Teacher publishing.
alter table public.hub_items add column if not exists uploaded_by uuid references auth.users(id) on delete set null default auth.uid();
alter table public.hub_items add column if not exists class_ids uuid[];
alter table public.prime_media_videos add column if not exists uploaded_by uuid references auth.users(id) on delete set null default auth.uid();
alter table public.prime_media_videos add column if not exists class_ids uuid[];

drop policy if exists hub_items_teacher_write on public.hub_items;
create policy hub_items_teacher_write on public.hub_items for all to authenticated
  using (public.auth_role() = 'teacher' and uploaded_by = auth.uid() and school_id = public.auth_school_id())
  with check (public.auth_role() = 'teacher' and uploaded_by = auth.uid() and school_id = public.auth_school_id()
    and kind = 'resource' and class_ids is not null and cardinality(class_ids) between 1 and 60
    and class_ids <@ public.teacher_class_ids());

drop policy if exists media_videos_teacher_write on public.prime_media_videos;
create policy media_videos_teacher_write on public.prime_media_videos for all to authenticated
  using (public.auth_role() = 'teacher' and uploaded_by = auth.uid() and school_id = public.auth_school_id())
  with check (public.auth_role() = 'teacher' and uploaded_by = auth.uid() and school_id = public.auth_school_id()
    and class_ids is not null and cardinality(class_ids) between 1 and 60
    and class_ids <@ public.teacher_class_ids());

drop policy if exists hub_teacher_objects_insert on storage.objects;
create policy hub_teacher_objects_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'primesecure-hub' and public.auth_role() = 'teacher'
    and public.storage_school_id(name) = public.auth_school_id()
    and split_part(name, '/', 2) = 'teachers' and split_part(name, '/', 3) = auth.uid()::text);
drop policy if exists hub_teacher_objects_read on storage.objects;
create policy hub_teacher_objects_read on storage.objects for select to authenticated
  using (bucket_id = 'primesecure-hub' and public.auth_role() = 'teacher'
    and public.storage_school_id(name) = public.auth_school_id()
    and split_part(name, '/', 2) = 'teachers' and split_part(name, '/', 3) = auth.uid()::text);
drop policy if exists hub_teacher_objects_delete on storage.objects;
create policy hub_teacher_objects_delete on storage.objects for delete to authenticated
  using (bucket_id = 'primesecure-hub' and public.auth_role() = 'teacher'
    and public.storage_school_id(name) = public.auth_school_id()
    and split_part(name, '/', 2) = 'teachers' and split_part(name, '/', 3) = auth.uid()::text);

-- Delivery honours class_ids (bodies otherwise unchanged).
create or replace function public.hub_can_read(p_item uuid)
 returns boolean language sql stable security definer set search_path to '' as $function$
 select auth.uid() is not null and exists (
 select 1 from public.hub_items i where i.id=p_item and (
 public.can_view_school(i.school_id) or (i.school_id is null and public.auth_role() is not null)
 or (i.published and (i.kind<>'media' or not exists(select 1 from public.prime_media_settings m where m.school_id=(select school_id from public.devices where auth_user_id=auth.uid()) and not m.enabled)) and exists(select 1 from public.devices d where d.auth_user_id=auth.uid() and d.status <> 'retired'
 and public.class_targets(i.class_ids,d.form_level,d.class_name)
 and (i.school_id=d.school_id or (i.school_id is null and (exists(select 1 from public.hub_access a where a.item_id=i.id and a.school_id=d.school_id)
 or (i.kind='wallpaper' and exists(select 1 from public.hub_settings s where s.default_wallpaper_id=i.id and (s.scope='global' or s.school_id=d.school_id))))))))
 ))
$function$;

create or replace function public.device_hub_catalog()
 returns jsonb language plpgsql security definer set search_path to '' as $function$
declare d public.devices; cfg public.hub_settings; global_cfg public.hub_settings; w uuid;
begin
 select * into d from public.devices where auth_user_id=auth.uid() and auth.uid() is not null and status<>'retired';
 if d.id is null then raise exception 'not an enrolled device' using errcode='42501'; end if;
 select * into cfg from public.hub_settings where school_id=d.school_id;
 select * into global_cfg from public.hub_settings where scope='global';
 select i.id into w from public.hub_items i where i.id=d.wallpaper_choice_id and i.kind='wallpaper' and i.published and coalesce(cfg.allow_wallpaper_choice,global_cfg.allow_wallpaper_choice,true)
 and (i.school_id=d.school_id or (i.school_id is null and exists(select 1 from public.hub_access a where a.item_id=i.id and a.school_id=d.school_id)));
 w := coalesce(w,(select id from public.hub_items where id=cfg.default_wallpaper_id and published and kind='wallpaper' and (school_id=d.school_id or school_id is null)),global_cfg.default_wallpaper_id);
 return jsonb_build_object(
 'items',coalesce((select jsonb_agg(to_jsonb(i) order by i.form_level,i.subject,i.title) from public.hub_items i where i.published and (i.kind<>'app' or public.hub_app_allowed(d.id,i.package_name)) and public.class_targets(i.class_ids,d.form_level,d.class_name) and (i.school_id=d.school_id or (i.school_id is null and exists(select 1 from public.hub_access a where a.item_id=i.id and a.school_id=d.school_id)))),'[]'::jsonb),
 'requests',coalesce((select jsonb_agg(to_jsonb(r)) from (select name,status,created_at from public.hub_requests where device_id=d.id order by created_at desc limit 30) r),'[]'::jsonb),
 'installs',coalesce((select jsonb_agg(to_jsonb(c)) from (select payload->>'hub_item_id' as item_id,status,result,created_at from public.commands where device_id=d.id and type='install_apk' and payload ? 'hub_item_id' order by created_at desc limit 100) c),'[]'::jsonb),
 'wallpaper', (select to_jsonb(i) from public.hub_items i where i.id=w and i.kind='wallpaper' and i.published and (i.school_id=d.school_id or i.school_id is null)),
 'allow_wallpaper_choice',coalesce(cfg.allow_wallpaper_choice,global_cfg.allow_wallpaper_choice,true),
 'hide_vendor_store',coalesce(cfg.hide_vendor_store,global_cfg.hide_vendor_store,false),
 'student_name',d.student_name);
end $function$;

create or replace function public.device_prime_media()
 returns jsonb language plpgsql security definer set search_path to '' as $function$
declare d public.devices; cfg public.prime_media_settings;
begin
 select * into d from public.devices where id=public.current_device_id() and auth_user_id=auth.uid() and status='active';
 if d.id is null then raise exception 'not an active enrolled device' using errcode='42501';end if;
 select * into cfg from public.prime_media_settings where school_id=d.school_id;
 return jsonb_build_object('enabled',coalesce(cfg.enabled,true),'youtube_search',coalesce(cfg.enabled,true) and coalesce(cfg.youtube_search,false),'channels',coalesce(cfg.channels,'[]'::jsonb),
 'videos',case when coalesce(cfg.enabled,true) then coalesce((select jsonb_agg(to_jsonb(v) order by v.title) from public.prime_media_videos v where school_id=d.school_id and published and public.class_targets(v.class_ids,d.form_level,d.class_name)),'[]'::jsonb) else '[]'::jsonb end);
end $function$;

notify pgrst, 'reload schema';
