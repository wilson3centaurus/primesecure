-- Device diagnostics have been rejected since 20 Dec 2026 17:46 UTC (HTTP 400 on every upload).
-- The agent logs categories the server did not know ('wifi', 'recovery', 'web_app', 'apps'), and
-- one unknown event failed the whole batch. The agent retries the same oldest 30 events forever,
-- so every PrimeBook's outbox has been stuck behind them.
--
-- Fix:
--  1. accept the four categories the agent uses;
--  2. an event that still fails the per-event checks is skipped instead of failing the batch. Its id
--     is still returned in accepted_ids (when it is a valid uuid), so the PrimeBook drops it from its
--     outbox and the next events can flow. Batch-level and identity checks still raise.
-- Same signature, owner, SECURITY DEFINER and search_path as before; grants are unchanged by
-- CREATE OR REPLACE.

create or replace function public.store_device_events(p_device_id uuid, p_events jsonb)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare e jsonb; ids jsonb:='[]'::jsonb; eid uuid; occurred timestamptz; valid boolean;
begin
 if p_events is null or jsonb_typeof(p_events)<>'array' or jsonb_array_length(p_events)>30 or octet_length(p_events::text)>180000 then raise exception 'invalid diagnostics batch'; end if;
 perform 1 from public.devices where id=p_device_id and status not in ('pending','retired') for update;
 if not found then raise exception 'not an enrolled device' using errcode='42501'; end if;
 for e in select value from jsonb_array_elements(p_events) loop
  eid:=null; occurred:=null;
  if jsonb_typeof(e)='object' and coalesce(e->>'id','') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
   eid:=(e->>'id')::uuid;
  end if;
  valid := eid is not null
   and coalesce(e->>'severity','') in ('info','warning','error','fatal')
   and coalesce(e->>'category','') in ('boot','policy','check_in','command','download','install','wallpaper','setup','crash','anr','update','safety',
                                       'wifi','recovery','web_app','apps')
   and coalesce(e->>'code','') ~ '^[a-z0-9_.:-]{1,80}$' and length(coalesce(e->>'version',''))<=40
   and jsonb_typeof(coalesce(e->'details','{}'))='object' and octet_length(coalesce(e->'details','{}')::text)<=5000
   and not exists(select 1 from jsonb_object_keys(case when jsonb_typeof(coalesce(e->'details','{}'))='object' then coalesce(e->'details','{}') else '{}'::jsonb end) k where k not in
    ('exception','frames','phase','strict','hidden','suspended','package','elapsed_ms','boot_count','user_unlocked','reason'));
  if valid then
   begin occurred:=(e->>'occurred_at')::timestamptz; exception when others then occurred:=null; end;
   valid := occurred is not null;
  end if;
  if valid then
   insert into public.device_events(device_id,id,occurred_at,severity,category,code,version,details)
    values(p_device_id,eid,occurred,e->>'severity',e->>'category',e->>'code',coalesce(e->>'version',''),coalesce(e->'details','{}')) on conflict do nothing;
  end if;
  -- Valid or skipped, the PrimeBook may forget it: a skipped event can never succeed on retry.
  if eid is not null then ids:=ids||jsonb_build_array(eid); end if;
 end loop;
 delete from public.device_events where device_id=p_device_id and id in
  (select id from public.device_events where device_id=p_device_id order by received_at desc,id desc offset 1000);
 return jsonb_build_object('accepted_ids',ids);
end $function$;
