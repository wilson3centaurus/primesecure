import type { Metadata } from "next";
import Link from "next/link";
import { PageHeader } from "@/components/page-header";
import { canManage, getCurrentSchool, getVisibleSchools, requireStaff } from "@/lib/auth";
import { setupOrigins } from "@/lib/setup-origins";
import { hasAdminConfig } from "@/lib/supabase/admin";
import { createClient } from "@/lib/supabase/server";

export const metadata: Metadata = { title: "PrimeBook report" };

type DeviceRow = { id: string; school_id: string; status: string; student_name: string | null };
type Guardian = { device_id: string; school_id: string; guardian_first_name: string; guardian_last_name: string; guardian_phone: string;
  guardian_whatsapp: string; relationship: string; student_first_name: string; student_last_name: string; class_form: number; created_at: string };
type Row = { key: string; name: string; total: number; noStudent: number; notEnrolled: number; enrolled: number; parent: number; retired: number };

const PAGE = 1000;

export default async function PrimeBookReportPage() {
  const staff = await requireStaff();
  const current = await getCurrentSchool();
  const everySchool = staff.role === "super_admin";
  if (!everySchool && (!current || !canManage(staff, current.id))) {
    return <PageHeader title="PrimeBook report" description="Only school administrators can see this report." />;
  }
  const supabase = await createClient();
  const devices: DeviceRow[] = [];
  for (let from = 0; from < 10 * PAGE; from += PAGE) {
    let query = supabase.from("devices").select("id,school_id,status,student_name").order("id").range(from, from + PAGE - 1);
    if (!everySchool) query = query.eq("school_id", current!.id);
    const { data } = await query;
    devices.push(...((data ?? []) as DeviceRow[]));
    if (!data || data.length < PAGE) break;
  }
  const [{ data: unassignedRows }, { data: systemRows }, { data: guardianRows }, schools] = await Promise.all([
    supabase.schema("primesecure").from("device_profiles").select("device_id").eq("assignment_status", "unassigned"),
    supabase.schema("primesecure").from("system_schools").select("role,school_id"),
    supabase.schema("primesecure").from("guardian_enrolments")
      .select("device_id,school_id,guardian_first_name,guardian_last_name,guardian_phone,guardian_whatsapp,relationship,student_first_name,student_last_name,class_form,created_at")
      .order("created_at", { ascending: false }).limit(500),
    getVisibleSchools(),
  ]);
  const names = new Map(schools.map((s) => [s.id, s.name]));
  const unassigned = new Set((unassignedRows ?? []).map((r) => r.device_id as string));
  const guardians = (guardianRows ?? []) as Guardian[];
  const parentEnrolled = new Set(guardians.map((g) => g.device_id));
  const factory = (systemRows ?? []).find((r) => r.role === "factory")?.school_id as string | undefined;
  // PrimeBooks waiting in RoboKorda HQ Factory are counted under the school whose code set them up.
  const factoryIds = devices.filter((d) => d.school_id === factory).map((d) => d.id);
  const origins = everySchool && factory && hasAdminConfig() && factoryIds.length ? await setupOrigins(factoryIds) : new Map<string, string>();

  const rows = new Map<string, Row>();
  const row = (key: string, name: string) => rows.get(key) ?? rows.set(key, { key, name, total: 0, noStudent: 0, notEnrolled: 0, enrolled: 0, parent: 0, retired: 0 }).get(key)!;
  for (const d of devices) {
    const home = d.school_id === factory ? origins.get(d.id) : d.school_id;
    const r = home ? row(home, names.get(home) ?? "Unknown school") : row("factory", "RoboKorda HQ Factory (no school yet)");
    r.total++;
    if (d.status === "retired") r.retired++;
    else if (unassigned.has(d.id)) r.noStudent++;
    else if (d.status === "pending") r.notEnrolled++;
    else r.enrolled++;
    if (parentEnrolled.has(d.id)) r.parent++;
  }
  const table = [...rows.values()].sort((a, b) => (a.key === "factory" ? 1 : b.key === "factory" ? -1 : a.name.localeCompare(b.name)));
  const totals = table.reduce((t, r) => ({ total: t.total + r.total, noStudent: t.noStudent + r.noStudent, notEnrolled: t.notEnrolled + r.notEnrolled,
    enrolled: t.enrolled + r.enrolled, parent: t.parent + r.parent }), { total: 0, noStudent: 0, notEnrolled: 0, enrolled: 0, parent: 0 });
  const cards = [
    { label: "PrimeBooks", value: totals.total, hint: "All PrimeBooks in the report" },
    { label: "No student yet", value: totals.noStudent, hint: "Set up in the box, waiting for a parent or the school to enrol" },
    { label: "Not enrolled", value: totals.notEnrolled, hint: "Added but PrimeSecure never finished setting up" },
    { label: "Enrolled", value: totals.enrolled, hint: "Have a student and are managed" },
    { label: "Enrolled by a parent", value: totals.parent, hint: "Enrolled at home with the parent form" },
  ];

  return <>
    <PageHeader title="PrimeBook report" description={everySchool ? "Every school, including PrimeBooks still waiting in RoboKorda HQ Factory." : `PrimeBooks at ${current!.name}.`} />
    <div className="mb-5 grid gap-3 sm:grid-cols-2 lg:grid-cols-5">
      {cards.map((c) => <div key={c.label} className="card p-4"><p className="text-xs font-medium tracking-wide text-slate-500 uppercase">{c.label}</p>
        <p className="mt-1 text-3xl font-semibold text-slate-900">{c.value}</p><p className="mt-1 text-xs text-slate-500">{c.hint}</p></div>)}
    </div>
    <div className="card mb-6 overflow-x-auto">
      <table className="w-full min-w-[760px] text-sm">
        <thead className="border-b border-slate-200 bg-slate-50 text-left text-xs tracking-wide text-slate-500 uppercase"><tr>
          <th className="px-4 py-3">School</th><th className="px-4 py-3 text-right">PrimeBooks</th><th className="px-4 py-3 text-right">No student yet</th>
          <th className="px-4 py-3 text-right">Not enrolled</th><th className="px-4 py-3 text-right">Enrolled</th><th className="px-4 py-3 text-right">By a parent</th><th className="px-4 py-3 text-right">Retired</th>
        </tr></thead>
        <tbody className="divide-y divide-slate-100">
          {table.length === 0 && <tr><td colSpan={7} className="px-4 py-8 text-center text-slate-500">No PrimeBooks yet.</td></tr>}
          {table.map((r) => <tr key={r.key}>
            <td className="px-4 py-2.5 font-medium text-slate-900">{r.name}</td><td className="px-4 py-2.5 text-right">{r.total}</td>
            <td className="px-4 py-2.5 text-right">{r.noStudent ? <span className="font-semibold text-amber-700">{r.noStudent}</span> : 0}</td>
            <td className="px-4 py-2.5 text-right">{r.notEnrolled}</td><td className="px-4 py-2.5 text-right text-emerald-700">{r.enrolled}</td>
            <td className="px-4 py-2.5 text-right">{r.parent}</td><td className="px-4 py-2.5 text-right text-slate-400">{r.retired}</td>
          </tr>)}
        </tbody>
      </table>
    </div>
    <h2 className="mb-3 font-semibold text-slate-900">Enrolled by parents</h2>
    <div className="card overflow-x-auto">
      <table className="w-full min-w-[880px] text-sm">
        <thead className="border-b border-slate-200 bg-slate-50 text-left text-xs tracking-wide text-slate-500 uppercase"><tr>
          <th className="px-4 py-3">Student</th><th className="px-4 py-3">Parent / guardian</th><th className="px-4 py-3">Phone</th><th className="px-4 py-3">WhatsApp</th>
          <th className="px-4 py-3">School</th><th className="px-4 py-3">Enrolled</th>
        </tr></thead>
        <tbody className="divide-y divide-slate-100">
          {guardians.length === 0 && <tr><td colSpan={6} className="px-4 py-8 text-center text-slate-500">No parent enrolments yet.</td></tr>}
          {guardians.map((g) => <tr key={g.device_id}>
            <td className="px-4 py-2.5"><Link href={`/devices/${g.device_id}`} className="font-semibold text-brand-700 hover:underline">{g.student_first_name} {g.student_last_name}</Link>
              <div className="text-xs text-slate-500">Form {g.class_form}</div></td>
            <td className="px-4 py-2.5">{g.guardian_first_name} {g.guardian_last_name}<div className="text-xs capitalize text-slate-500">{g.relationship}</div></td>
            <td className="px-4 py-2.5 font-mono text-xs">{g.guardian_phone}</td><td className="px-4 py-2.5 font-mono text-xs">{g.guardian_whatsapp}</td>
            <td className="px-4 py-2.5 text-slate-600">{names.get(g.school_id) ?? "—"}</td>
            <td className="px-4 py-2.5 text-slate-500">{new Date(g.created_at).toLocaleDateString()}</td>
          </tr>)}
        </tbody>
      </table>
    </div>
  </>;
}
