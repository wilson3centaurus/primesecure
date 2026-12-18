import { NextResponse } from 'next/server';
import { getCurrentSchool, requireStaff } from '@/lib/auth';
import { createClient } from '@/lib/supabase/server';

export async function GET() {
  const staff = await requireStaff();
  const school = await getCurrentSchool();
  if (!school) return NextResponse.json({ total: 0, items: [] });
  const db = await createClient();
  const { data, error } = await db.rpc('staff_notifications', { p_school_id: school.id });
  if (error) return NextResponse.json({ error: 'Notifications are temporarily unavailable.' }, { status: 503 });
  if (staff.muteSetupAlerts) {
    const base=(data&&typeof data==='object'?data:{total:0,items:[]}) as {total?:number;items?:unknown[];[key:string]:unknown};
    return NextResponse.json({...base,setup:0,setupMuted:true}, { headers: { 'Cache-Control': 'private, no-store' } });
  }
  let setupQuery=db.schema('primesecure').from('setup_security_events')
    .select('id,device_id,event_type,prime_id,hardware_id,outcome,created_at',{count:'exact'})
    .eq('status','open').or('severity.in.(warning,urgent),event_type.eq.support_requested');
  setupQuery=staff.role==='super_admin'?setupQuery.or(`school_id.eq.${school.id},school_id.is.null`):setupQuery.eq('school_id',school.id);
  const setup=await setupQuery.order('created_at',{ascending:false}).limit(25);
  const base=(data&&typeof data==='object'?data:{total:0,items:[]}) as {total?:number;items?:unknown[];[key:string]:unknown};
  const setupItems=(setup.data||[]).map(item=>({id:item.id,kind:'setup',device_id:item.device_id||'',name:item.prime_id||item.hardware_id||'PrimeBook',title:item.event_type==='support_requested'?'Setup SOS':'Setup security alert',preview:(item.outcome||item.event_type).replaceAll('_',' '),created_at:item.created_at}));
  const items=[...((base.items||[]) as Array<{created_at:string}>),...setupItems].sort((a,b)=>Date.parse(b.created_at)-Date.parse(a.created_at)).slice(0,25);
  return NextResponse.json({...base,total:Number(base.total||0)+Number(setup.count||0),setup:Number(setup.count||0),items}, { headers: { 'Cache-Control': 'private, no-store' } });
}

export async function POST(request: Request) {
  await requireStaff();
  const body = await request.json().catch(() => null);
  if (body && body.kind === 'mute_setup' && typeof body.muted === 'boolean') {
    const db = await createClient();
    const { error } = await db.auth.updateUser({ data: { mute_setup_alerts: body.muted } });
    return NextResponse.json(error ? { error: 'Could not save your preference.' } : { ok: true }, { status: error ? 400 : 200 });
  }
  if (!body || !['support', 'reply'].includes(body.kind) || !Array.isArray(body.ids) || body.ids.length > 200 ||
      body.ids.some((id: unknown) => typeof id !== 'string' || !/^[a-f0-9-]{36}$/i.test(id))) {
    return NextResponse.json({ error: 'Invalid read request.' }, { status: 400 });
  }
  const db = await createClient();
  const { error } = await db.rpc('communication_mark_read', { p_kind: body.kind, p_ids: body.ids });
  return NextResponse.json(error ? { error: 'Could not save read status.' } : { ok: true }, { status: error ? 400 : 200 });
}
