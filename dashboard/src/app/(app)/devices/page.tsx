import type { Metadata } from "next";
import Link from "next/link";
import { Battery, OnlineDot, StatusBadge } from "@/components/badges";
import { MessageForm } from "@/components/message-form";
import { PageHeader } from "@/components/page-header";
import { RealtimeRefresh } from "@/components/realtime-refresh";
import { StudentAvatar } from "@/components/student-avatar";
import { canManage, getCurrentSchool, getVisibleSchools, requireStaff } from "@/lib/auth";
import { deviceLabel, isOnline } from "@/lib/format";
import { createAdminClient, hasAdminConfig } from "@/lib/supabase/admin";
import { createClient } from "@/lib/supabase/server";
import type { Device, DeviceStatus } from "@/lib/types";
import { approveDeviceSetup, rejectDeviceSetup } from "./actions";
import { AddDevicesForm } from "./add-devices-form";

export const metadata: Metadata = { title: "Students & devices" };
const FILTERS = ["all", "online", "offline", "unassigned", "pending", "suspended", "locked", "retired"] as const;
type Filter = (typeof FILTERS)[number];
const FILTER_LABEL: Partial<Record<Filter, string>> = { unassigned: "No student yet", pending: "Not enrolled" };
type DeviceRow = Pick<Device, "id" | "student_name" | "student_id" | "form_level" | "class_name" | "gender" | "status" | "last_seen_at" | "battery_level" | "battery_charging" | "model" | "serial" | "android_id" | "agent_version"> & { prime_id: string | null };
type SetupRequest = { id:string;student_name:string;phone_e164:string;region:string;prime_id:string|null;model:string|null;status:string;verification_code:string;created_at:string;device_id:string|null;devices:{enroll_token:string|null;enroll_token_expires_at:string|null;status:string}|null };
const PAGE_SIZE = 50;
const LIST_FIELDS = "id,student_name,student_id,prime_id,form_level,class_name,gender,status,last_seen_at,battery_level,battery_charging,model,serial,android_id,agent_version";

export default async function DevicesPage({ searchParams }: PageProps<"/devices">) {
  const staff = await requireStaff();
  const school = await getCurrentSchool();
  if (!school) return <PageHeader title="Students & devices" description="No school yet. A RoboKorda admin needs to add one." />;
  const sp = await searchParams;
  const q = typeof sp.q === "string" ? sp.q.trim() : "";
  const filter: Filter = FILTERS.includes(sp.filter as Filter) ? (sp.filter as Filter) : "all";
  const selectedForm = typeof sp.form_level === "string" ? sp.form_level : "";
  const selectedClass = typeof sp.class_name === "string" ? sp.class_name : "";
  const selectedGender = typeof sp.gender === "string" ? sp.gender : "";
  const selectedOrigin = typeof sp.origin === "string" ? sp.origin : "";
  const manager = canManage(staff, school.id);
  const supabase = await createClient();
  const [first, { data: groups }, setupRequestsResult, { data: unassignedRows }, { data: systemRows }] = await Promise.all([
    supabase.from("devices").select(LIST_FIELDS).eq("school_id", school.id)
      .order("student_name", { ascending: true, nullsFirst: false }).order("id").range(0,999),
    supabase.from("school_classes").select("id,form_level,class_name").eq("school_id", school.id).order("form_level").order("class_name"),
    manager ? supabase.from("device_setup_requests")
      .select("id,student_name,phone_e164,region,prime_id,model,status,verification_code,created_at,device_id,devices(enroll_token,enroll_token_expires_at,status)")
      .eq("school_id",school.id).in("status",["pending","approved"]).order("created_at",{ascending:false}).limit(50)
      : Promise.resolve({data:[],error:null}),
    // PrimeBooks finished with "No student yet" (RLS limits this to schools the user manages).
    manager ? supabase.schema("primesecure").from("device_profiles").select("device_id").eq("assignment_status","unassigned")
      : Promise.resolve({data:[]}),
    supabase.schema("primesecure").from("system_schools").select("role,school_id"),
  ]);
  const setupRequests=(setupRequestsResult.data ?? []) as unknown as SetupRequest[];
  const rest=first.data?.length===1000 ? await supabase.from("devices").select(LIST_FIELDS).eq("school_id",school.id)
    .order("student_name",{ascending:true,nullsFirst:false}).order("id").range(1000,1999) : {data:[],error:null};
  // Two bounded ranges also respect PostgREST's usual 1,000-row response limit.
  const all = [...(first.data ?? []), ...(rest.data ?? [])] as DeviceRow[];
  const error=first.error || rest.error;
  const unassigned = new Set((unassignedRows ?? []).map((row) => row.device_id as string));
  const isFactory = (systemRows ?? []).some((row) => row.role === "factory" && row.school_id === school.id);
  // In RoboKorda HQ Factory, show which school's setup code each PrimeBook was set up with.
  const origins = isFactory && staff.role === "super_admin" && hasAdminConfig() ? await setupOrigins(all.map((d) => d.id)) : null;
  const schoolNames = origins ? new Map((await getVisibleSchools()).map((s) => [s.id, s.name])) : null;
  const originOptions = origins && schoolNames ? [...new Set(origins.values())].map((id) => ({ id, name: schoolNames.get(id) ?? "Unknown school" })).sort((a, b) => a.name.localeCompare(b.name)) : [];
  const levels = [...new Set([...all.map((d) => d.form_level), ...(groups ?? []).map((g) => g.form_level)].filter(Boolean))].sort() as string[];
  const classes = [...new Set([...all.map((d) => d.class_name), ...(groups ?? []).map((g) => g.class_name)].filter(Boolean))].sort() as string[];
  const genders = [...new Set(all.map((d) => d.gender).filter(Boolean))].sort() as string[];
  const grouped = all.filter((d) => (!selectedForm || d.form_level === selectedForm) && (!selectedClass || d.class_name === selectedClass)
    && (!selectedGender || d.gender === selectedGender) && (!origins || !selectedOrigin || origins.get(d.id) === selectedOrigin));
  const { counts, devices } = filterDevices(grouped, filter, q, unassigned);
  const pages = Math.max(1, Math.ceil(devices.length / PAGE_SIZE));
  const requestedPage = typeof sp.page === "string" && /^\d{1,6}$/.test(sp.page) ? Number(sp.page) : 1;
  const page = Math.min(pages, Math.max(1, requestedPage));
  const visible = devices.slice((page - 1) * PAGE_SIZE, page * PAGE_SIZE);
  const { data: portraits } = manager && visible.length > 0
    ? await supabase.from("student_records").select("device_id,profile_photo").in("device_id", visible.map((d) => d.id))
    : { data: [] };
  const photos = new Map((portraits ?? []).map((record) => [record.device_id, record.profile_photo as string | null]));
  const query = { ...(q && { q }), ...(filter !== "all" && { filter }), ...(selectedForm && { form_level: selectedForm }), ...(selectedClass && { class_name: selectedClass }), ...(selectedGender && { gender: selectedGender }), ...(origins && selectedOrigin && { origin: selectedOrigin }) };
  const filterFields = [
    { name: "form_level", label: "All forms", options: levels.map((v) => ({ value: v, label: v })), value: selectedForm },
    { name: "class_name", label: "All classes", options: classes.map((v) => ({ value: v, label: v })), value: selectedClass },
    { name: "gender", label: "All genders", options: genders.map((v) => ({ value: v, label: v })), value: selectedGender },
    ...(origins ? [{ name: "origin", label: "Set up for any school", options: originOptions.map((o) => ({ value: o.id, label: o.name })), value: selectedOrigin }] : []),
  ].filter((field) => field.options.length > 0 || field.value);
  const columns = origins ? 8 : 7;

  return <>
    <RealtimeRefresh table="devices" filter={`school_id=eq.${school.id}`} />
    <PageHeader title="Students & devices" description={isFactory ? "PrimeBooks set up with “No student yet” wait here until a school enrols them." : `Students and PrimeBooks at ${school.name}.`}>
      <div className="flex flex-wrap items-start gap-2"><MessageForm target="school" collapsible label="Message all devices" />{manager && !isFactory ? <AddDevicesForm groups={groups ?? []} /> : null}</div>
    </PageHeader>
    {typeof sp.setup_notice === "string" && <p role="status" className="mb-4 rounded-xl bg-emerald-50 p-4 text-sm text-emerald-800">{sp.setup_notice}</p>}
    {typeof sp.setup_error === "string" && <p role="alert" className="mb-4 rounded-xl bg-red-50 p-4 text-sm text-red-700">{sp.setup_error}</p>}
    {manager && (setupRequests.length > 0 || setupRequestsResult.error) && <section className="card mb-5 overflow-hidden">
      <div className="border-b border-slate-200 px-5 py-4"><h2 className="font-semibold text-slate-900">Waiting for approval</h2><p className="mt-1 text-xs text-slate-500">Check the six-digit code on the PrimeBook before approving.</p></div>
      {setupRequestsResult.error && <p role="alert" className="p-5 text-sm text-red-700">Enrollment requests could not be loaded.</p>}
      {setupRequests.length>0 && <div className="overflow-x-auto"><table className="w-full min-w-[820px] text-sm"><tbody className="divide-y divide-slate-100">{setupRequests.map((request)=><tr key={request.id}>
        <td className="px-4 py-3"><div className="font-semibold text-slate-900">{request.student_name}</div><div className="text-xs text-slate-500">{request.phone_e164} · {request.region}</div></td>
        <td className="px-4 py-3 font-mono text-xs text-slate-500">{request.prime_id ? `Prime ID ${request.prime_id}` : request.model ?? "PrimeBook"}</td>
        <td className="px-4 py-3 font-mono text-xl font-bold tracking-[0.2em] text-brand-700">{request.verification_code}</td>
        <td className="px-4 py-3"><span className="capitalize">{request.status}</span>{request.devices?.enroll_token && <span className="ml-2 font-mono font-semibold">{request.devices.enroll_token}</span>}</td>
        <td className="px-4 py-3"><div className="flex justify-end gap-2">{request.status==="pending" && <form action={approveDeviceSetup}><input type="hidden" name="request_id" value={request.id}/><button className="btn-primary">Approve</button></form>}<form action={rejectDeviceSetup}><input type="hidden" name="request_id" value={request.id}/><button className="btn-secondary">Reject</button></form></div></td>
      </tr>)}</tbody></table></div>}
    </section>}
    <div className="mb-3 flex flex-wrap items-center gap-2">
      {FILTERS.filter((value) => value === "all" || counts[value] > 0 || filter === value).map((value) => <Link key={value} href={{ pathname: "/devices", query: { ...query, filter: value } }} className={`rounded-full px-3 py-1.5 text-sm capitalize ring-1 ring-inset ${filter === value ? "bg-slate-900 text-white ring-slate-900" : "bg-white text-slate-600 ring-slate-200 hover:bg-slate-50"}`}>
        {FILTER_LABEL[value] ?? value} <span className="opacity-60">{counts[value]}</span>
      </Link>)}
    </div>
    <form className="mb-4 flex flex-wrap items-center gap-2">
      {filter !== "all" && <input type="hidden" name="filter" value={filter} />}
      <input name="q" defaultValue={q} placeholder="Name, Prime ID, serial…" aria-label="Search students and devices" className="input w-64" />
      {filterFields.map(({ name, label, options, value }) => <select key={name} name={name} defaultValue={value} className="input w-auto" aria-label={label}><option value="">{label}</option>{options.map((option) => <option key={option.value} value={option.value}>{option.label}</option>)}</select>)}
      <button className="btn-secondary">Apply</button>
      <span className="ml-auto text-xs text-slate-500">{devices.length} of {all.length}</span>
    </form>
    {error && <p role="alert" className="mb-4 rounded-xl bg-red-50 p-4 text-sm text-red-700">Student records could not be loaded. Refresh and try again.</p>}
    {all.length === 2000 && <p className="mb-4 text-xs text-slate-500">The directory currently covers the first 2,000 records in this school.</p>}
    <div className="card overflow-x-auto">
      <table className="w-full min-w-[880px] text-sm">
        <thead className="border-b border-slate-200 bg-slate-50 text-left text-xs tracking-wide text-slate-500 uppercase"><tr>
          <th className="w-16 px-4 py-3"></th><th className="px-4 py-3">Student / Prime ID</th><th className="px-4 py-3">Class</th>{origins && <th className="px-4 py-3">Set up for</th>}<th className="px-4 py-3">Status</th><th className="px-4 py-3">Last seen</th><th className="px-4 py-3">Battery</th><th className="px-4 py-3">Agent</th>
        </tr></thead>
        <tbody className="divide-y divide-slate-100">
          {visible.length === 0 && <tr><td colSpan={columns} className="px-4 py-10 text-center text-slate-500">{error ? "Records unavailable." : "No students match these filters."}</td></tr>}
          {visible.map((d) => <tr key={d.id} className="hover:bg-slate-50">
            <td className="px-4 py-2.5"><StudentAvatar src={photos.get(d.id)} name={deviceLabel(d)} /></td>
            <td className="px-4 py-2.5"><Link href={`/devices/${d.id}`} className="font-semibold text-brand-700 hover:underline">{unassigned.has(d.id) && !d.student_name ? "No student yet" : deviceLabel(d)}</Link><div className="mt-0.5 font-mono text-xs text-slate-500">{d.prime_id ? `Prime ID ${d.prime_id}` : d.serial ? `Serial ${d.serial}` : "Prime ID not reported"}</div></td>
            <td className="px-4 py-2.5 text-slate-600">{[d.form_level, d.class_name].filter(Boolean).join(" · ") || "—"}</td>
            {origins && <td className="px-4 py-2.5 text-slate-600">{schoolNames?.get(origins.get(d.id) ?? "") ?? "—"}</td>}
            <td className="px-4 py-2.5"><StatusBadge status={d.status} /></td>
            <td className="px-4 py-2.5">{d.status === "pending" ? <span className="text-slate-400">—</span> : <OnlineDot device={d} />}</td>
            <td className="px-4 py-2.5"><Battery level={d.battery_level} charging={d.battery_charging} /></td>
            <td className="px-4 py-2.5 font-mono text-xs text-slate-500">{d.agent_version ?? "—"}</td>
          </tr>)}
        </tbody>
      </table>
    </div>
    <nav aria-label="Student directory pages" className="mt-4 flex flex-wrap items-center justify-between gap-3 text-sm text-slate-500">
      <span>{devices.length ? `${(page - 1) * PAGE_SIZE + 1}–${Math.min(page * PAGE_SIZE, devices.length)} of ${devices.length}` : "0 students"}</span>
      <div className="flex items-center gap-3">{page > 1 && <Link className="btn-secondary" href={{ pathname: "/devices", query: { ...query, page: page - 1 } }}>Previous</Link>}<span>Page {page} of {pages}</span>{page < pages && <Link className="btn-secondary" href={{ pathname: "/devices", query: { ...query, page: page + 1 } }}>Next</Link>}</div>
    </nav>
  </>;
}

// Device id -> school whose setup code activated it. Sessions are service-role only, so this
// runs only for super admins (checked by the caller). Ids go in batches to keep URLs short.
async function setupOrigins(ids: string[]) {
  const admin = createAdminClient();
  const batches: string[][] = [];
  for (let i = 0; i < ids.length; i += 100) batches.push(ids.slice(i, i + 100));
  const results = await Promise.all(batches.map((batch) => admin.from("first_boot_sessions").select("device_id,school_id,created_at")
    .in("device_id", batch).eq("status", "activated").order("created_at", { ascending: true })));
  const origins = new Map<string, string>();
  for (const { data } of results) for (const row of data ?? []) origins.set(row.device_id as string, row.school_id as string);
  return origins;
}

function filterDevices(all: DeviceRow[], filter: Filter, q: string, unassigned: Set<string>) {
  const now = Date.now();
  const online = (d: DeviceRow) => d.status !== "pending" && d.status !== "retired" && isOnline(d, now);
  const offline = (d: DeviceRow) => d.status !== "pending" && d.status !== "retired" && !isOnline(d, now);
  const counts: Record<Filter, number> = { all: all.length, online: all.filter(online).length, offline: all.filter(offline).length,
    unassigned: all.filter((d) => unassigned.has(d.id)).length, pending: 0, suspended: 0, locked: 0, retired: 0 };
  for (const device of all) if (device.status !== "active") counts[device.status as Exclude<DeviceStatus, "active">]++;
  const needle = q.toLowerCase();
  const devices = all.filter((d) => {
    if (filter === "online" && !online(d)) return false;
    if (filter === "offline" && !offline(d)) return false;
    if (filter === "unassigned" && !unassigned.has(d.id)) return false;
    if (!["all", "online", "offline", "unassigned"].includes(filter) && d.status !== filter) return false;
    return !needle || [d.student_name, d.student_id, d.prime_id, d.serial, d.model, d.android_id].some((value) => value?.toLowerCase().includes(needle));
  });
  return { counts, devices };
}
