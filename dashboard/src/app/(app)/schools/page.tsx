import type { Metadata } from "next";
import Image from "next/image";
import Link from "next/link";
import { redirect } from "next/navigation";
import { PageHeader } from "@/components/page-header";
import { getVisibleSchools, requireStaff } from "@/lib/auth";
import { SUPABASE_URL } from "@/lib/env";
import { createClient } from "@/lib/supabase/server";
import { CreateSchoolForm, RenameSchoolForm } from "./forms";

export const metadata: Metadata = { title: "Schools" };
export const dynamic = "force-dynamic";

export default async function SchoolsPage() {
  const staff = await requireStaff();
  if (staff.role !== "super_admin") redirect("/devices");

  const supabase = await createClient();
  const schools = await getVisibleSchools();
  const [{ data: profiles }, { data: logos }, ...counts] = await Promise.all([
    supabase.from("profiles").select("school_id, role"),
    supabase.schema("primesecure").from("school_profile").select("school_id, logo_path"),
    ...schools.map((s) => supabase.from("devices").select("id", { count: "exact", head: true }).eq("school_id", s.id)),
  ]);
  const deviceCount = new Map(schools.map((s, i) => [s.id, counts[i].count ?? 0]));
  const logoOf = new Map((logos ?? []).map((l) => [l.school_id as string, l.logo_path as string | null]));
  const people = (school: string, role: string) => (profiles ?? []).filter((p) => p.school_id === school && p.role === role).length;

  return (
    <>
      <PageHeader title="Schools" description="Every school RoboKorda manages. Open one to add its administrator and teachers, set its logo and see its policy and apps." />
      <div className="card mb-6 p-4"><CreateSchoolForm /></div>
      <div className="card divide-y divide-slate-100">
        {schools.length === 0 && <p className="p-4 text-sm text-slate-500">No schools yet.</p>}
        {schools.map((s) => {
          const path = logoOf.get(s.id);
          return (
            <div key={s.id} className="flex flex-wrap items-center gap-4 p-4">
              {path ? <Image unoptimized src={`${SUPABASE_URL}/storage/v1/object/public/primesecure-school-logos/${path}`} alt="" width={40} height={40} className="size-10 rounded-lg border border-line bg-white object-contain p-0.5" />
                : <div className="grid size-10 place-items-center rounded-lg bg-panel text-sm font-semibold text-muted">{s.name.slice(0, 1)}</div>}
              <div className="min-w-64 flex-1"><RenameSchoolForm id={s.id} name={s.name} /></div>
              <div className="text-sm text-slate-500">
                {deviceCount.get(s.id) ?? 0} devices · {people(s.id, "school_admin")} admin{people(s.id, "school_admin") === 1 ? "" : "s"} · {people(s.id, "teacher")} teacher{people(s.id, "teacher") === 1 ? "" : "s"}
              </div>
              <Link href={`/schools/${s.id}`} className="btn-secondary py-1.5">Open</Link>
            </div>
          );
        })}
      </div>
    </>
  );
}
