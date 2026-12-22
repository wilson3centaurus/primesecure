import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { PageHeader } from "@/components/page-header";
import { requireStaff } from "@/lib/auth";
import { dateTime } from "@/lib/format";
import type { HolidayOverview } from "@/lib/holiday";
import { createClient } from "@/lib/supabase/server";
import { AddPeriod, PeriodRow, ProfileForm, RunNow, SchoolRow } from "./forms";

export const metadata: Metadata = { title: "Holiday profile" };
export const dynamic = "force-dynamic";

export default async function HolidaysPage() {
  const staff = await requireStaff();
  if (staff.role !== "super_admin") redirect("/devices");

  const { data, error } = await (await createClient()).schema("primesecure").rpc("staff_holiday_overview");
  const o = data as HolidayOverview | null;

  return (
    <>
      <PageHeader title="Holiday profile" description="During school holidays PrimeBooks are nearly fully unlocked: USB, Bluetooth, apps. When term starts the school's own policy applies again." />
      {error || !o ? (
        <p className="card p-4 text-sm text-slate-600">The holiday tools are not switched on in the database yet. {error?.message}</p>
      ) : (
        <div className="space-y-6">
          <section className="card p-5 text-sm leading-6 text-slate-600">
            <p>Each school is <strong>Off</strong> (always the school&apos;s policy), <strong>Automatic</strong> (follows the term calendar below, Zimbabwe time) or <strong>Holiday now</strong>. New schools start Off, so nothing changes until you turn a school to Automatic. Today is <strong>{o.today}</strong>.</p>
            <p className="mt-2">Three days before a holiday starts, and three days before school opens, every PrimeBook at an Automatic school gets a friendly message once. Schools switch over just after midnight. Super-admin settings here always win over a school&apos;s own policy, and a single PrimeBook can be started or stopped from its own page for testing.</p>
            {o.testing > 0 && <p className="mt-2 font-medium text-amber-700">{o.testing} PrimeBook{o.testing === 1 ? " is" : "s are"} on a test holiday right now (each lasts 24 hours at most).</p>}
          </section>

          <section className="card p-5"><h2 className="mb-3 font-semibold">What a holiday relaxes</h2><ProfileForm profile={o.profile} /></section>

          <section className="card divide-y divide-slate-100">
            <div className="flex flex-wrap items-center justify-between gap-3 p-4"><h2 className="font-semibold">Schools</h2><RunNow /></div>
            {o.schools.length === 0 && <p className="p-4 text-sm text-slate-500">No schools yet.</p>}
            {o.schools.map((s) => <SchoolRow key={s.id} school={s} />)}
          </section>

          <section className="card divide-y divide-slate-100">
            <div className="p-4"><h2 className="font-semibold">Holiday calendar</h2>
              <p className="mt-1 text-xs text-slate-500">Ministry of Primary and Secondary Education dates for 2026 and 2027. Only 2028 Term 1 opening (11 January 2028) is published so far; add the 2028 holidays here when the Ministry releases them. Dates can change: edit them if the Ministry says so.</p></div>
            {o.periods.map((p) => (
              <PeriodRow key={p.id} p={p} schools={o.schools} schoolName={p.school_id ? o.schools.find((s) => s.id === p.school_id)?.name ?? "One school" : "Every school"} />
            ))}
            <div className="p-4"><h3 className="mb-3 text-sm font-semibold">Add a holiday</h3><AddPeriod schools={o.schools} /></div>
          </section>

          <section className="card divide-y divide-slate-100">
            <h2 className="p-4 font-semibold">Notices sent</h2>
            {o.notices.length === 0 && <p className="p-4 text-sm text-slate-500">None yet.</p>}
            {o.notices.map((n) => (
              <div key={`${n.school_id}${n.period_id}${n.kind}`} className="p-4 text-sm">
                <span className="font-medium">{o.schools.find((s) => s.id === n.school_id)?.name ?? "A school"}</span>{" "}
                <span className="text-slate-500">· {n.kind === "holiday_soon" ? "holidays start in 3 days" : "school opens in 3 days"} · {n.devices} PrimeBook{n.devices === 1 ? "" : "s"} · {dateTime(n.sent_at)}</span>
              </div>
            ))}
          </section>
        </div>
      )}
    </>
  );
}
