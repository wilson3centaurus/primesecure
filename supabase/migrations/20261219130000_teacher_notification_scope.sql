-- The bell's student replies: teachers see only replies from students in their classes (admins unchanged).
create or replace function public.staff_notifications(p_school_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare result jsonb;
begin
 if auth.uid() is null or not coalesce(public.can_view_school(p_school_id),false) then raise exception 'School access required' using errcode='42501'; end if;
 with unread as (
  select 'reply'::text kind,r.id,r.device_id,r.created_at,d.student_name name,left(r.body,140) preview,'Student reply'::text title
   from public.message_replies r join public.commands c on c.id=r.command_id join public.devices d on d.id=r.device_id
   where r.school_id=p_school_id and c.deleted_at is null and (public.can_manage_school(p_school_id) or public.teacher_sees_device(r.device_id)) and not exists(select 1 from public.communication_receipts x where x.user_id=auth.uid() and x.kind='reply' and x.message_id=r.id)
  union all
  select 'support',m.id,m.device_id,m.created_at,d.student_name,left(m.body,140),case when m.category='bug_report' then 'Bug report' else 'Support message' end
   from public.support_messages m join public.devices d on d.id=m.device_id where m.school_id=p_school_id and m.sender='student' and m.deleted_at is null
   and public.can_manage_school(m.school_id) and not exists(select 1 from public.communication_receipts x where x.user_id=auth.uid() and x.kind='support' and x.message_id=m.id)
 ) select jsonb_build_object('total',(select count(*) from unread),'replies',(select count(*) from unread where kind='reply'),
 'support',(select count(*) from unread where kind='support'),'items',coalesce((select jsonb_agg(to_jsonb(t)) from (select * from unread order by created_at desc,id limit 25) t),'[]'::jsonb)) into result;
 return result;
end $function$;
revoke all on function public.staff_notifications(uuid) from public, anon;
grant execute on function public.staff_notifications(uuid) to authenticated, service_role;
notify pgrst, 'reload schema';
