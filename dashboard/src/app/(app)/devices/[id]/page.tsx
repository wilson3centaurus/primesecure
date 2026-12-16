import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { InstallOnDeviceForm, RemoveAppButton } from "@/components/app-forms";
import { Battery, OnlineDot, StatusBadge } from "@/components/badges";
import { CommandHistory } from "@/components/command-history";
import { LocationPanel } from "@/components/location-panel";
import { MessageForm } from "@/components/message-form";
import { RealtimeRefresh } from "@/components/realtime-refresh";
import { canManage, requireStaff } from "@/lib/auth";
import { dateTime, deviceLabel } from "@/lib/format";
import { getPolicy } from "@/lib/policy";
import { createClient } from "@/lib/supabase/server";
import type { App, Command, Device, DeviceLocation } from "@/lib/types";
import { DeleteDeviceForm, IssueTokenForm, StudentForm } from "./forms";
import { DeviceSafetyControls, type SafetyControl } from "@/components/device-safety-controls";
import { RecoveryControls } from "@/components/recovery-controls";
import { StateControls } from "./state-controls";
import { DeviceDiagnostics, type DeviceEvent } from "@/components/device-diagnostics";
import { DeviceSync } from "@/components/device-sync";
import { StudentAvatar } from "@/components/student-avatar";
import { DeviceNetwork } from "@/components/device-network";
import { LostDeviceControls } from "@/components/lost-device-controls";
import { PrimeIdForm } from "@/components/prime-id-form";
import { RemoteControls } from "@/components/remote-controls";
import { RemoteCaptureResults } from "@/components/remote-capture-results";
import { DeviceWallpaper } from "@/components/setup-progress";
import { ConvertPrivateForm } from "../../enrol/convert-form";
import { OfflineUnlockPanel, RevealPasswordPanel } from "./password-tools";
import { createAdminClient, hasAdminConfig } from "@/lib/supabase/admin";
import { dateTime as vaultDate } from "@/lib/format";

export const metadata: Metadata = { title: "Device" };

function Row({ label, children }: { label: string; children: React.ReactNode }) {
  return (
    <div className="flex justify-between gap-4 py-2 text-sm">
      <dt className="text-slate-500">{label}</dt>
      <dd className="text-right font-medium break-all">{children ?? "—"}</dd>
    </div>
  );
}

export default async function DevicePage({ params }: PageProps<"/devices/[id]">) {
  const { id } = await params;
  const staff = await requireStaff();
  const supabase = await createClient();
  const { data } = await supabase.from("devices").select("*").eq("id", id).maybeSingle();
  if (!data) notFound();
  const d = data as Device;
  const manager = canManage(staff, d.school_id);
  const [ownPolicy, commands, { data: library }, { data: locationRows }, {data:groups}, {data:runtime}, {data:studentRecord}, diagnostics] = await Promise.all([
    getPolicy(d.school_id, d.id),
    recentCommands(d.id),
    supabase.from("apps").select("*").eq("school_id", d.school_id).order("name"),
    supabase.from("locations").select("*").eq("device_id", d.id).order("created_at", { ascending: false }).limit(10),
    supabase.from('school_classes').select('id,form_level,class_name').eq('school_id',d.school_id),
    manager ? supabase.from('device_runtime').select('readings,reported_at').eq('device_id',d.id).maybeSingle() : Promise.resolve({data:null}),
    manager ? supabase.from('student_records').select('*').eq('device_id',d.id).maybeSingle() : Promise.resolve({data:null}),
    manager ? supabase.from("device_events").select("id,occurred_at,received_at,severity,category,code,version,details")
      .eq("device_id",d.id).order("received_at",{ascending:false}).order("id",{ascending:false}).limit(100) : Promise.resolve({data:[],error:null}),
  ]);
  const [{data:safety},{data:recoveryReleases}]=await Promise.all([manager?supabase.from('device_safety_controls').select('*').eq('device_id',d.id).maybeSingle():Promise.resolve({data:null}),staff.role==='super_admin'?supabase.from('agent_releases').select('id,version_code,version_name').not('sha256','is',null).order('version_code',{ascending:false}):Promise.resolve({data:[]})]);
  // Setup type (primesecure.device_profiles); RoboKorda can convert Private PrimeBooks.
  const { data: profile } = await supabase.schema("primesecure").from("device_profiles")
    .select("ownership_mode,assignment_status").eq("device_id", d.id).maybeSingle();
  // Parent or guardian who enrolled this PrimeBook at home (RLS: staff who manage the school).
  const { data: guardian } = manager ? await supabase.schema("primesecure").from("guardian_enrolments")
    .select("guardian_first_name,guardian_last_name,guardian_id_number,guardian_phone,guardian_whatsapp,home_address,relationship,student_dob,created_at")
    .eq("device_id", d.id).maybeSingle() : { data: null };
  const convertSchools = staff.role === "super_admin" && profile?.ownership_mode === "private"
    ? await Promise.all([
        supabase.from("schools").select("id,name").order("name"),
        supabase.schema("primesecure").from("system_schools").select("school_id"),
      ]).then(([all, system]) => {
        const hidden = new Set((system.data ?? []).map((row) => row.school_id as string));
        return (all.data ?? []).filter((school) => !hidden.has(school.id as string)) as { id: string; name: string }[];
      })
    : null;
  // Stored password summary (never the value) and whether this admin has an authenticator for reveals.
  const vault = staff.role === "super_admin" && hasAdminConfig()
    ? (await createAdminClient().schema("primesecure").from("password_vault").select("source,updated_at").eq("device_id", d.id).maybeSingle()).data
    : null;
  const hasAuthenticator = staff.role === "super_admin"
    ? Boolean((await supabase.auth.mfa.listFactors()).data?.totp?.some((factor) => factor.status === "verified"))
    : false;
  const locations = (locationRows ?? []) as DeviceLocation[];
  const installed = [...(d.installed_apps ?? [])].sort((a, b) => Number(a.system) - Number(b.system) || a.label.localeCompare(b.label));
  const enrolled = d.status !== "pending" && d.status !== "retired";
  const tokenValid = d.enroll_token && d.enroll_token_expires_at && new Date(d.enroll_token_expires_at) > new Date();
  const diagnosticEvents = (diagnostics.data ?? []).map((event) => ({...event,
    occurredLabel:dateTime(event.occurred_at),receivedLabel:dateTime(event.received_at)})) as DeviceEvent[];

  return (
    <>
      <RealtimeRefresh table="devices" filter={`id=eq.${d.id}`} />
      <RealtimeRefresh table="commands" filter={`device_id=eq.${d.id}`} />
      {profile?.assignment_status === "unassigned" ? <p className="mb-3 rounded-xl bg-amber-50 p-3 text-sm text-amber-800">
        This PrimeBook has no student yet and stays locked. A parent can enrol it on the PrimeBook, or enrol it from <Link href="/enrol" className="underline">Enrol a PrimeBook</Link>.</p> : null}
      {convertSchools ? <ConvertPrivateForm deviceId={d.id} schools={convertSchools} /> : null}
      {guardian ? <section className="card mb-6 p-4"><h2 className="mb-2 font-semibold">Enrolled by a parent</h2>
        <dl className="grid gap-x-6 gap-y-2 text-sm sm:grid-cols-2 lg:grid-cols-3">
          {([["Parent / guardian", `${guardian.guardian_first_name} ${guardian.guardian_last_name} (${guardian.relationship})`], ["National ID", guardian.guardian_id_number],
            ["Phone", guardian.guardian_phone], ["WhatsApp", guardian.guardian_whatsapp], ["Home address", guardian.home_address],
            ["Student date of birth", guardian.student_dob], ["Enrolled on", new Date(guardian.created_at).toLocaleString()]] as [string, string][]).map(([k, v]) =>
            <div key={k}><dt className="text-xs text-slate-500">{k}</dt><dd className="text-slate-900">{v}</dd></div>)}
        </dl></section> : null}
      {manager && profile?.ownership_mode !== "private" ? <div className="mb-6 grid gap-4 lg:grid-cols-2">
        <OfflineUnlockPanel deviceId={d.id} />
        {staff.role === "super_admin" ? <RevealPasswordPanel deviceId={d.id} hasAuthenticator={hasAuthenticator}
          stored={vault ? `Stored ${vault.source === "student_set" ? "by the student in PrimeSecure" : "from the dashboard"} on ${vaultDate(vault.updated_at)}.` : null} /> : null}
      </div> : null}
      <Link href="/devices" className="text-sm text-slate-500 hover:underline">← Devices</Link>
      <section className="card mt-3 mb-6 flex flex-wrap items-center justify-between gap-6 bg-gradient-to-r from-white to-indigo-50 p-6" aria-label="Student and device identity">
        <div className="flex min-w-0 items-center gap-5">
          <StudentAvatar src={studentRecord?.profile_photo} name={deviceLabel(d)} large />
          <div className="min-w-0">
            <div className="flex flex-wrap items-center gap-3"><h1 className="text-2xl font-semibold text-slate-900">{deviceLabel(d)}</h1><StatusBadge status={d.status} />{d.lost_mode && <span className="rounded-full bg-red-100 px-2.5 py-1 text-xs font-semibold text-red-700">Reported lost</span>}</div>
            <p className="mt-2 text-sm text-slate-600">{[d.form_level,d.class_name,d.gender].filter(Boolean).join(" · ") || "Class not assigned"}</p>
            <p className="mt-2 font-mono text-sm text-slate-800">Prime ID: {d.prime_id || "Not reported"}</p>
            <p className="mt-1 text-xs text-slate-500">Student number: {d.student_id || "Not assigned"}</p>
          </div>
        </div>
        <div className="space-y-3 text-right">{d.status !== "pending" && <OnlineDot device={d} />}{manager && <details className="text-left"><summary className="cursor-pointer text-sm font-medium text-brand-700">Verify / correct Prime ID</summary><div className="mt-3 max-w-sm"><PrimeIdForm deviceId={d.id} value={d.prime_id ?? ""} /></div></details>}</div>
      </section>

      {manager && <div className="mb-6 grid gap-6 lg:grid-cols-2"><DeviceWallpaper deviceId={d.id} schoolId={d.school_id} /></div>}

      <div className="grid gap-6 lg:grid-cols-2">
        <section className="card p-4">
          <h2 className="mb-2 font-semibold">Device</h2>
          <dl className="divide-y divide-slate-100">
            <Row label="Model">{[d.manufacturer, d.model].filter(Boolean).join(" ") || null}</Row>
            <Row label="Form / class">{[d.form_level,d.class_name].filter(Boolean).join(' / ')||'Not assigned'}</Row>
            <Row label="Prime ID (hardware Wi-Fi MAC)">{d.prime_id || "Not reported"}</Row>
            <Row label="Student number">{d.student_id}</Row>
            <Row label="Serial">{d.serial}</Row>
            <Row label="Android ID">{d.android_id}</Row>
            <Row label="OS">{d.os_version}</Row>
            <Row label="Agent">{d.agent_version}</Row>
            <Row label="Battery"><Battery level={d.battery_level} charging={d.battery_charging} /></Row>
            <Row label="Last IP">{d.last_ip}</Row>
            <Row label="Last check-in">{dateTime(d.last_seen_at)}</Row>
            <Row label="Enrolled">{dateTime(d.enrolled_at)}</Row>
          </dl>
          <details className="mt-3 text-xs text-slate-400"><summary className="cursor-pointer">Internal record reference</summary><p className="mt-2 break-all font-mono">Internal record ID: {d.id}</p><p className="mt-1">This database reference is separate from the Prime ID printed on the Primebook.</p></details>

          <h2 className="mt-6 mb-2 font-semibold">Apps</h2>
          {manager && enrolled && <div className="mb-3"><InstallOnDeviceForm deviceId={d.id} apps={(library ?? []) as App[]} /></div>}
          {installed.length === 0 ? (
            <p className="text-sm text-slate-500">{enrolled ? "Reported at the next check-in." : "—"}</p>
          ) : (
            <ul className="max-h-80 divide-y divide-slate-100 overflow-y-auto text-sm">
              {installed.map((a) => (
                <li key={a.package} className="flex items-center justify-between gap-3 py-1.5">
                  <div className="min-w-0">
                    <div className="truncate">{a.label}{a.system && <span className="ml-2 text-xs text-slate-400">system</span>}{a.hidden && <span className="ml-2 text-xs text-amber-700">Hidden on device</span>}{a.suspended && <span className="ml-2 text-xs text-amber-700">Suspended</span>}</div>
                    <div className="truncate font-mono text-xs text-slate-500">{a.package}{a.version && ` · ${a.version}`}</div>
                  </div>
                  {manager && enrolled && !a.system && a.package !== "com.robokorda.primesecure" && (
                    <RemoveAppButton deviceId={d.id} pkg={a.package} label={a.label} />
                  )}
                </li>
              ))}
            </ul>
          )}

          <h2 className="mt-6 mb-2 font-semibold">Recent commands</h2>
          <CommandHistory commands={commands} canCancel={manager} />
        </section>

        <div className="space-y-6">
          {manager && enrolled && <LostDeviceControls deviceId={d.id} lost={d.lost_mode??false} alarm={d.lost_alarm??false} message={d.lost_message??""} />}
          {manager && enrolled && <div><RemoteControls deviceId={d.id} /><RemoteCaptureResults deviceId={d.id} /></div>}
          {manager && <DeviceNetwork runtime={runtime} primeId={d.prime_id ?? null} lastIp={d.last_ip} />}
          {manager && <DeviceSync deviceId={d.id} requested={d.sync_revision??0} applied={d.sync_applied_revision??0} requestedLabel={dateTime(d.sync_requested_at)} appliedLabel={dateTime(d.sync_applied_at)} topics={d.sync_topics??[]}/>}
          {manager && <DeviceDiagnostics events={diagnosticEvents} unavailable={Boolean(diagnostics.error)} currentVersion={d.agent_version}/>}
          <section className="card p-5">
            <h2 className="mb-3 font-semibold">Battery diagnostics</h2>
            {d.battery_diagnostics ? <><dl className="divide-y divide-slate-100">
              <Row label="Android health status">{d.battery_diagnostics.health || "Not reported"}</Row>
              <Row label="Temperature">{d.battery_diagnostics.temperature_c != null ? `${d.battery_diagnostics.temperature_c} °C` : "Unsupported"}</Row>
              <Row label="Voltage">{d.battery_diagnostics.voltage_mv != null ? `${d.battery_diagnostics.voltage_mv} mV` : "Unsupported"}</Row>
              <Row label="Remaining charge">{d.battery_diagnostics.charge_uah != null ? `${Math.round(d.battery_diagnostics.charge_uah / 1000)} mAh` : "Unsupported"}</Row>
              <Row label="Reported">{dateTime(d.battery_diagnostics.reported_at || null)}</Row>
            </dl><p className="mt-3 text-xs text-slate-500">Hardware-reported readings, not a battery lifespan test. “Good” does not guarantee full original capacity. Remaining capacity percentage is unavailable on this agent.</p></> : <p className="text-sm text-slate-500">Available after a check-in from agent 0.2.0 or later.</p>}
          </section>
          {d.status !== "pending" && d.status !== "retired" && (
            <section className="card p-4">
              <h2 className="mb-3 font-semibold">Message the student</h2>
              <MessageForm target={d.id} />
            </section>
          )}

          {d.status !== "pending" && (
            <section className="card p-4">
              <h2 className="mb-3 font-semibold">Location</h2>
              <LocationPanel deviceId={d.id} locations={locations} canLocate={manager && enrolled}
                times={locations.map((l) => dateTime(l.created_at))} />
            </section>
          )}

          {manager && (
            <section className="card p-4">
              <h2 className="mb-3 font-semibold">Lock, suspend, retire</h2>
              <DeviceSafetyControls deviceId={d.id} desired={safety as SafetyControl|null} reported={runtime?.readings?.safety} releases={recoveryReleases??[]} installedCode={d.agent_version_code??null} installedVersion={d.agent_version}/><RecoveryControls deviceId={d.id} runtime={runtime}/><StateControls id={d.id} status={d.status} message={d.status_message} />
              {d.status_changed_at && <p className="mt-3 text-xs text-slate-400">State last changed {dateTime(d.status_changed_at)}</p>}
            </section>
          )}

          <section className="card p-4">
            <h2 className="mb-3 font-semibold">Enrollment</h2>
            {tokenValid ? (
              <div className="mb-3">
                <div className="text-sm text-slate-500">Enroll token (single use, expires {dateTime(d.enroll_token_expires_at)})</div>
                <div className="font-mono text-3xl font-semibold tracking-widest">{d.enroll_token}</div>
                <p className="mt-2 text-xs text-slate-500">
                  On the Primebook: <code className="rounded bg-slate-100 px-1">adb shell am start -n com.robokorda.primesecure/.MainActivity --es token {d.enroll_token}</code>
                </p>
              </div>
            ) : (
              <p className="mb-3 text-sm text-slate-600">
                {d.auth_user_id ? "Enrolled. Issue a new token only to re-enroll after a reset or reinstall." : "The enroll token has expired."}
              </p>
            )}
            {manager && <IssueTokenForm id={d.id} label={tokenValid ? "Issue a different token" : "Issue enroll token"} />}
          </section>

          <section className="card p-4">
            <h2 className="mb-1 font-semibold">Policy</h2>
            <p className="mb-3 text-sm text-slate-600">
              {ownPolicy ? "Has its own policy (replaces the school policy)." : "Follows the school policy."}
            </p>
            <div className="flex flex-wrap gap-2">
              <Link href={`/devices/${d.id}/policy`} className="btn-secondary">
                {ownPolicy ? "Edit device policy" : manager ? "Give this device its own policy" : "View"}
              </Link>
              {manager && enrolled && <Link href={`/devices/${d.id}/files`} className="btn-secondary">Browse files</Link>}
            </div>
          </section>

          {manager && (
            <section className="card p-4">
              <h2 className="mb-3 font-semibold">Student</h2>
              <StudentForm id={d.id} name={d.student_name} studentId={d.student_id} formLevel={d.form_level} className={d.class_name} gender={d.gender} groups={groups||[]} />
              <h3 className="mt-6 mb-3 font-semibold">Emergency record</h3>{studentRecord?<dl className="divide-y divide-slate-100"><Row label="Date of birth">{studentRecord.dob}</Row><Row label="Home address">{studentRecord.home_address}</Row><Row label="Mother / guardian">{studentRecord.mother_phone||'Not provided'}</Row><Row label="Father / guardian">{studentRecord.father_phone||'Not provided'}</Row><Row label="Student phone">{studentRecord.personal_phone||'Not provided'}</Row></dl>:<p className="text-sm text-slate-400">The student will complete emergency details when the updated app is opened.</p>}
            </section>
          )}

          {manager && (
            <section className="card border-red-200 p-4">
              <h2 className="mb-3 font-semibold text-red-700">Danger zone</h2>
              <DeleteDeviceForm id={d.id} />
            </section>
          )}
        </div>
      </div>
    </>
  );
}

async function recentCommands(deviceId: string) {
  const supabase = await createClient();
  const { data } = await supabase
    .from("commands")
    .select("*")
    .eq("device_id", deviceId)
    .order("created_at", { ascending: false })
    .limit(25);
  const commands = (data ?? []) as Command[];

  const senderIds = [...new Set(commands.map((c) => c.created_by).filter((v): v is string => !!v))];
  const { data: people } = senderIds.length
    ? await supabase.from("profiles").select("id, full_name").in("id", senderIds)
    : { data: [] };
  const names = new Map((people ?? []).map((p) => [p.id, p.full_name as string | null]));

  return commands.map((c) => ({
    ...c,
    sender: (c.created_by && names.get(c.created_by)) || null,
    when: dateTime(c.created_at),
  }));
}
