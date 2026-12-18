import { redirect } from "next/navigation";
import Link from "next/link";
import { Bell, BellOff, CheckCheck, ShieldAlert } from "lucide-react";
import { PageHeader } from "@/components/page-header";
import { RealtimeRefresh } from "@/components/realtime-refresh";
import { canManage,getCurrentSchool,requireStaff } from "@/lib/auth";
import { dateTime } from "@/lib/format";
import { createClient } from "@/lib/supabase/server";
import { acknowledgeAllSetupEvents, setSetupAlertMute, setSetupEventStatus } from "./actions";

type SetupEvent={id:string;school_id:string|null;device_id:string|null;event_type:"page_view"|"code_failed"|"code_verified"|"support_requested";severity:"info"|"warning"|"urgent";hardware_id:string|null;prime_id:string|null;serial:string|null;model:string|null;agent_version:string|null;known_device:boolean;repeat_visit:boolean;visit_number:number;outcome:string|null;source_ip:string|null;wifi_ssid:string|null;callback_phone:string|null;status:"open"|"acknowledged"|"resolved";created_at:string};
const eventNames={page_view:"Verification page opened",code_failed:"Setup code failed",code_verified:"Setup code verified",support_requested:"SOS support requested"};

export default async function SetupActivityPage({searchParams}:{searchParams:Promise<{show?:string}>}){
  const show=(await searchParams).show==="all"?"all":"open";
  const [staff,school]=await Promise.all([requireStaff(),getCurrentSchool()]);
  if(!school)return <p>Select a school first.</p>;
  if(!canManage(staff,school.id))redirect("/overview");
  const db=await createClient();
  let query=db.schema("primesecure").from("setup_security_events").select("*");
  query=staff.role==="super_admin"?query.or(`school_id.eq.${school.id},school_id.is.null`):query.eq("school_id",school.id);
  if(show==="open")query=query.eq("status","open");
  let countQuery=db.schema("primesecure").from("setup_security_events").select("id",{count:"exact",head:true}).eq("status","open");
  countQuery=staff.role==="super_admin"?countQuery.or(`school_id.eq.${school.id},school_id.is.null`):countQuery.eq("school_id",school.id);
  const [{data,error},{count:openCount}]=await Promise.all([query.order("created_at",{ascending:false}).limit(300),countQuery]);
  const events=(data||[]) as SetupEvent[];
  return <>
    <RealtimeRefresh table="setup_security_events" schema="primesecure" sound={!staff.muteSetupAlerts} />
    <PageHeader title="PrimeBook setup activity" description="Security and support events reported from the six-digit setup screen."/>
    <div className="mb-5 rounded-xl border border-blue-200 bg-blue-50 p-4 text-xs leading-6 text-blue-900">The setup screen tells the user what is reported. This log contains Prime ID/serial, model, the server-observed internet address, current Wi-Fi name when available, and an optional callback number only when the user submits SOS. It does not collect Wi-Fi passwords or precise location.</div>
    <div className="mb-5 flex flex-wrap items-center justify-between gap-3">
      <nav aria-label="Filter setup events" className="section-tabs !mb-0"><Link href="/setup-activity" aria-current={show==="open"?"page":undefined}>Open ({openCount??0})</Link><Link href="/setup-activity?show=all" aria-current={show==="all"?"page":undefined}>All recent</Link></nav>
      <div className="flex flex-wrap items-center gap-2">
        <form action={setSetupAlertMute}><input type="hidden" name="muted" value={staff.muteSetupAlerts?"false":"true"}/><button className="btn-secondary" title="Only changes your own bell and sound">{staff.muteSetupAlerts?<><Bell size={15}/>Turn my setup alerts on</>:<><BellOff size={15}/>Mute my setup alerts</>}</button></form>
        {(openCount??0)>0&&<form action={acknowledgeAllSetupEvents}><button className="btn-primary"><CheckCheck size={15}/>Acknowledge all {openCount} open</button></form>}
      </div>
    </div>
    {staff.muteSetupAlerts&&<p className="mb-5 rounded-xl border border-line bg-panel p-3 text-xs text-muted">Setup alerts are muted for you: no bell count and no sound. Other administrators still get them, and everything is still recorded here.</p>}
    {error&&<div role="alert" className="mb-5 rounded-xl border border-amber-200 bg-amber-50 p-4 text-sm text-amber-900">Setup activity is unavailable. Apply the setup-security migration before using this page.</div>}
    <div className="space-y-4">{events.map(event=><article id={`setup-${event.id}`} className={`card p-5 ${event.severity==="urgent"?"border-red-300":event.severity==="warning"?"border-amber-300":""}`} key={event.id}>
      <div className="flex flex-wrap items-start justify-between gap-3"><div className="flex gap-3"><ShieldAlert size={20} className={event.severity==="urgent"?"text-red-600":event.severity==="warning"?"text-amber-600":"text-brand-600"}/><div><h2 className="font-semibold text-ink">{event.outcome==="reset_detected"?"PrimeBook was wiped (reset or reflashed)":eventNames[event.event_type]}</h2><p className="mt-1 text-xs text-muted">{dateTime(event.created_at)} · {event.known_device?"Known PrimeBook":"New or unknown PrimeBook"}{event.repeat_visit?` · Repeat visit #${event.visit_number}`:" · First recorded visit"}</p></div></div><span className={`rounded-full px-3 py-1 text-xs font-medium ${event.status==="resolved"?"bg-emerald-50 text-emerald-700":event.severity==="urgent"?"bg-red-50 text-red-700":"bg-amber-50 text-amber-700"}`}>{event.status}</span></div>
      <dl className="mt-4 grid gap-3 text-xs sm:grid-cols-2 lg:grid-cols-4"><div><dt className="text-muted">Prime ID / hardware</dt><dd className="mt-1 break-all font-mono">{event.prime_id||event.hardware_id||"Unavailable"}</dd></div><div><dt className="text-muted">Serial</dt><dd className="mt-1 break-all font-mono">{event.serial||"Unavailable"}</dd></div><div><dt className="text-muted">Model / agent</dt><dd className="mt-1">{event.model||"Unknown"}{event.agent_version?` · ${event.agent_version}`:""}</dd></div><div><dt className="text-muted">Outcome</dt><dd className="mt-1">{event.outcome?.replaceAll("_"," ")||"Recorded"}</dd></div><div><dt className="text-muted">Server-observed IP</dt><dd className="mt-1 font-mono">{event.source_ip||"Unavailable"}</dd></div><div><dt className="text-muted">Current Wi-Fi name</dt><dd className="mt-1">{event.wifi_ssid||"Not reported"}</dd></div><div><dt className="text-muted">Optional callback</dt><dd className="mt-1">{event.callback_phone||"Not supplied"}</dd></div></dl>
      {event.status!=="resolved"&&<div className="mt-4 flex gap-2 border-t border-line pt-4">{event.status==="open"&&<form action={setSetupEventStatus}><input type="hidden" name="event_id" value={event.id}/><input type="hidden" name="status" value="acknowledged"/><button className="btn-secondary">Acknowledge</button></form>}<form action={setSetupEventStatus}><input type="hidden" name="event_id" value={event.id}/><input type="hidden" name="status" value="resolved"/><button className="btn-primary">Resolve</button></form></div>}
    </article>)}</div>
    {!events.length&&!error&&<div className="card flex flex-col items-center gap-3 px-6 py-14 text-center"><ShieldAlert size={30} className="text-slate-300"/><h2 className="font-medium">{show==="open"?"All caught up":"No setup events yet"}</h2><p className="max-w-lg text-sm text-muted">{show==="open"?"No open setup alerts. ":""}Events will appear when a PrimeBook opens the verification page, verifies a code, fails verification, or requests setup help.</p></div>}
  </>;
}
