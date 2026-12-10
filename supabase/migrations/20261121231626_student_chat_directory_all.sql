-- Allow the student People tab to load the active school directory when the
-- query is empty. Existing deployments need this replacement migration.
create or replace function primesecure.device_chat_directory(p_query text,p_limit integer default 30) returns jsonb
language plpgsql security definer set search_path='' as $$
declare d public.devices; q text; lim integer;
begin
 select * into d from public.devices where id=public.current_device_id() and auth_user_id=auth.uid() and status='active';
 if d.id is null then raise exception 'not an active enrolled device' using errcode='42501'; end if;
 q:=btrim(coalesce(p_query,'')); lim:=least(greatest(coalesce(p_limit,30),1),50);
 if length(q)>40 then raise exception 'Search text is too long' using errcode='22023'; end if;
 return jsonb_build_object('profiles',coalesce((select jsonb_agg(to_jsonb(r) order by r.username,r.device_id) from (
  select other.id device_id,s.username,s.profile_photo,
   case when b.blocker_device_id is not null then 'blocked'
        when c.id is not null then 'friend'
        when incoming.id is not null then 'incoming'
        when outgoing.id is not null then 'outgoing' else 'available' end relationship,
   coalesce(incoming.id,outgoing.id) request_id
  from public.devices other join public.student_records s on s.device_id=other.id
  left join primesecure.student_contacts c on c.device_low_id=least(d.id,other.id) and c.device_high_id=greatest(d.id,other.id)
  left join primesecure.student_blocks b on (b.blocker_device_id=d.id and b.blocked_device_id=other.id) or (b.blocker_device_id=other.id and b.blocked_device_id=d.id)
  left join primesecure.student_friend_requests incoming on incoming.requester_device_id=other.id and incoming.recipient_device_id=d.id and incoming.status='pending'
  left join primesecure.student_friend_requests outgoing on outgoing.requester_device_id=d.id and outgoing.recipient_device_id=other.id and outgoing.status='pending'
  where other.school_id=d.school_id and other.id<>d.id and other.status='active' and s.username<>''
   and (q='' or s.username ilike '%'||q||'%')
  order by s.username,other.id limit lim
 ) r),'[]'::jsonb));
end $$;
