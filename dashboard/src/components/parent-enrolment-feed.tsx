import Link from "next/link";
import { ArrowUpRight, UserPlus } from "lucide-react";
import { createClient } from "@/lib/supabase/server";
import { getVisibleSchools } from "@/lib/auth";
import { dateTime, timeAgo } from "@/lib/format";

type Enrolment = {
  device_id: string; school_id: string; guardian_first_name: string; guardian_last_name: string;
  guardian_phone: string; relationship: string; student_first_name: string; student_last_name: string;
  class_form: number; class_section: string | null; created_at: string;
};

/**
 * Activity feed of parent enrolments: "PrimeBook <PrimeID>: <student> was registered in Form <n><s>,
 * <school>, by <parent> (<phone>)". RLS (can_manage_school) limits rows to the schools the
 * viewer manages: every school for a RoboKorda admin, their own school for a school admin.
 * Pass schoolId to limit the feed to one school.
 */
export async function ParentEnrolmentFeed({ schoolId, limit = 8 }: { schoolId?: string; limit?: number }) {
  const db = await createClient();
  let query = db.schema("primesecure").from("guardian_enrolments")
    .select("device_id,school_id,guardian_first_name,guardian_last_name,guardian_phone,relationship,student_first_name,student_last_name,class_form,class_section,created_at")
    .order("created_at", { ascending: false }).limit(limit);
  if (schoolId) query = query.eq("school_id", schoolId);
  const [{ data }, schools] = await Promise.all([query, getVisibleSchools()]);
  const rows = (data ?? []) as Enrolment[];

  // guardian_enrolments lives in the primesecure schema, devices in public: PostgREST cannot
  // embed across schemas, so the PrimeIDs come from a second, RLS-filtered read.
  const { data: devices } = rows.length
    ? await db.from("devices").select("id,prime_id,serial").in("id", rows.map((r) => r.device_id))
    : { data: [] as { id: string; prime_id: string | null; serial: string | null }[] };
  const deviceById = new Map((devices ?? []).map((d) => [d.id, d]));
  const schoolName = new Map(schools.map((s) => [s.id, s.name]));

  return <section className="card overflow-hidden">
    <div className="flex items-center justify-between border-b border-line px-5 py-4">
      <div className="flex items-center gap-2"><UserPlus size={16} className="text-brand-500"/><h2 className="text-sm font-semibold">Parent enrolments</h2></div>
      <Link href="/primebook-report" className="flex items-center gap-1 text-xs text-brand-700">Full report<ArrowUpRight size={12}/></Link>
    </div>
    <ul className="divide-y divide-line">
      {rows.map((r) => {
        const device = deviceById.get(r.device_id);
        const primeId = device?.prime_id || device?.serial || "without a PrimeID";
        return <li key={r.device_id} className="flex items-start gap-3 px-5 py-3">
          <span className="mt-0.5 flex size-8 shrink-0 items-center justify-center rounded-lg bg-emerald-50 text-emerald-500"><UserPlus size={15}/></span>
          <div className="min-w-0 flex-1">
            <p className="text-xs leading-5 text-ink">
              PrimeBook <Link href={`/devices/${r.device_id}`} className="font-mono font-semibold text-brand-700 hover:underline">{primeId}</Link>
              {" "}was registered for <span className="font-semibold">{r.student_first_name} {r.student_last_name}</span>,
              {" "}Form {r.class_form}{r.class_section ?? ""}, {schoolName.get(r.school_id) ?? "Unknown school"},
              {" "}by <span className="font-semibold">{r.guardian_first_name} {r.guardian_last_name}</span> <span className="capitalize text-muted">({r.relationship})</span>
            </p>
            <p className="mt-0.5 font-mono text-[11px] text-muted">{r.guardian_phone}</p>
          </div>
          <time dateTime={r.created_at} title={dateTime(r.created_at)} className="shrink-0 text-[10px] text-muted">{timeAgo(r.created_at)}</time>
        </li>;
      })}
      {!rows.length && <li className="px-5 py-8 text-center text-xs text-muted">No parent enrolments yet. They will appear here as parents register their child&apos;s PrimeBook.</li>}
    </ul>
  </section>;
}
