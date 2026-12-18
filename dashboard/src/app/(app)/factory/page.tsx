import type { Metadata } from "next";
import Link from "next/link";
import { redirect } from "next/navigation";
import { PageHeader } from "@/components/page-header";
import { SetupProgressRefresh } from "@/components/setup-progress-refresh";
import { getVisibleSchools, requireStaff } from "@/lib/auth";
import { dateTime, timeAgo } from "@/lib/format";
import { createClient } from "@/lib/supabase/server";
import { BatchActions, CreateBatch } from "./forms";

export const metadata: Metadata = { title: "Factory autopilot" };
export const dynamic = "force-dynamic";

type Batch = {
  id: string; label: string; school_id: string; school_name: string | null; quota: number; used: number;
  expires_at: string; wifi_ssid: string; power_off: boolean; revoked_at: string | null; created_at: string;
  open: boolean; done: number; failed: number; in_progress: number;
};
type BatchDevice = {
  id: string; device_id: string | null; hardware_id: string; serial: string | null; prime_id: string | null; model: string | null;
  status: "enrolling" | "enrolled" | "done" | "failed"; stage: string | null; error: string | null; agent_version: string | null;
  attempts: number; claimed_at: string; updated_at: string; finished_at: string | null;
};

const STATUS: Record<BatchDevice["status"], { label: string; tone: string }> = {
  enrolling: { label: "Setting up", tone: "bg-amber-100 text-amber-800" },
  enrolled: { label: "Finishing", tone: "bg-sky-100 text-sky-800" },
  done: { label: "Done", tone: "bg-green-100 text-green-800" },
  failed: { label: "Failed", tone: "bg-red-100 text-red-700" },
};

export default async function FactoryPage({ searchParams }: { searchParams: Promise<{ batch?: string }> }) {
  const staff = await requireStaff();
  if (staff.role !== "super_admin") redirect("/devices");
  const [{ batch: picked }, schools] = await Promise.all([searchParams, getVisibleSchools()]);
  const supabase = await createClient();
  const { data, error } = await supabase.schema("primesecure").rpc("staff_factory_batches");
  const batches = ((Array.isArray(data) ? data : []) as Batch[]);
  const selected = batches.find((b) => b.id === picked) ?? batches.find((b) => b.open) ?? batches[0] ?? null;
  let devices: BatchDevice[] = [];
  if (selected) {
    const { data: rows } = await supabase.schema("primesecure").rpc("staff_factory_batch_devices", { p_batch: selected.id });
    devices = (Array.isArray(rows) ? rows : []) as BatchDevice[];
  }

  return (
    <>
      <SetupProgressRefresh />
      <PageHeader title="Factory autopilot" description="Freshly flashed V29 PrimeBooks join the factory Wi-Fi, set themselves up and power off while a batch is open." />
      <section className="card mb-6 p-5 text-sm text-slate-600">
        <p>Each PrimeBook is registered exactly like <strong>Finish without a student</strong>: it waits in RoboKorda HQ Factory as a Student PrimeBook, unassigned, until the school enrols it. A PrimeBook that chimes and switches itself off is done. A loud alarm and a red screen mean it needs a person; the reason is listed below.</p>
        <p className="mt-2">Without an open batch, or away from the factory Wi-Fi (<strong>STARLINK</strong>), PrimeBooks show the normal setup screens. Close the batch when the run is finished.</p>
      </section>
      <div className="card mb-6 p-4"><h2 className="mb-3 font-semibold">Open a batch</h2><CreateBatch schools={schools.map((s) => ({ id: s.id, name: s.name }))} /></div>
      {error && <p className="mb-4 text-sm text-red-600">Could not load batches: {error.message}</p>}

      <div className="grid gap-6 lg:grid-cols-3">
        <section className="card divide-y divide-slate-100">
          <h2 className="p-4 font-semibold">Batches</h2>
          {batches.length === 0 && <p className="p-4 text-sm text-slate-500">No batches yet.</p>}
          {batches.map((b) => {
            const open = b.open && b.used < b.quota;
            return (
              <Link key={b.id} href={`/factory?batch=${b.id}`} className={`block p-4 hover:bg-slate-50 ${selected?.id === b.id ? "bg-slate-50" : ""}`}>
                <div className="flex items-center justify-between gap-2">
                  <span className="font-medium">{b.label}</span>
                  <span className={`rounded-full px-2 py-0.5 text-xs ${open ? "bg-green-100 text-green-800" : "bg-slate-100 text-slate-600"}`}>
                    {b.revoked_at ? "closed" : !b.open ? "expired" : b.used >= b.quota ? "full" : "open"}
                  </span>
                </div>
                <div className="mt-1 text-xs text-slate-500">{b.school_name ?? "Unknown school"}</div>
                <div className="mt-1 text-xs text-slate-500">{b.done} done · {b.in_progress} setting up · {b.failed} failed · {b.used}/{b.quota} slots</div>
              </Link>
            );
          })}
        </section>

        <section className="card lg:col-span-2">
          {!selected ? <p className="p-4 text-sm text-slate-500">Open a batch to start.</p> : (
            <>
              <div className="border-b border-slate-100 p-4">
                <h2 className="font-semibold">{selected.label}</h2>
                <p className="mt-1 text-xs text-slate-500">
                  {selected.school_name} · Wi-Fi {selected.wifi_ssid} · {selected.power_off ? "powers off when done" : "stays on when done"} · opened {dateTime(selected.created_at)}
                  {selected.revoked_at ? ` · closed ${dateTime(selected.revoked_at)}` : ` · ${selected.open ? "closes" : "expired"} ${dateTime(selected.expires_at)}`}
                </p>
                <div className="mt-3 h-2 overflow-hidden rounded-full bg-slate-100" aria-label={`${selected.done} of ${selected.quota} done`}>
                  <div className="h-full bg-green-500" style={{ width: `${Math.min(100, Math.round((selected.done / Math.max(1, selected.quota)) * 100))}%` }} />
                </div>
                <p className="mt-1 text-xs text-slate-500">{selected.done} of {selected.quota} done</p>
                {!selected.revoked_at && <div className="mt-3"><BatchActions id={selected.id} used={selected.used} /></div>}
              </div>
              {devices.length === 0 ? <p className="p-4 text-sm text-slate-500">No PrimeBooks have joined this batch yet.</p> : (
                <div className="overflow-x-auto">
                  <table className="w-full text-left text-sm">
                    <thead className="text-xs text-slate-500"><tr>
                      <th className="p-3 font-medium">PrimeBook</th><th className="p-3 font-medium">Status</th><th className="p-3 font-medium">Step</th>
                      <th className="p-3 font-medium">Agent</th><th className="p-3 font-medium">Updated</th>
                    </tr></thead>
                    <tbody className="divide-y divide-slate-100">
                      {devices.map((d) => (
                        <tr key={d.id} className="align-top">
                          <td className="p-3">
                            {d.device_id ? <Link className="font-medium text-brand-600 hover:underline" href={`/devices/${d.device_id}`}>{d.serial ?? d.prime_id ?? d.hardware_id}</Link>
                              : <span className="font-medium">{d.serial ?? d.prime_id ?? d.hardware_id}</span>}
                            <div className="text-xs text-slate-500">{[d.model, d.prime_id && d.prime_id !== d.serial ? d.prime_id : null].filter(Boolean).join(" · ")}</div>
                          </td>
                          <td className="p-3"><span className={`rounded-full px-2 py-0.5 text-xs ${STATUS[d.status]?.tone ?? ""}`}>{STATUS[d.status]?.label ?? d.status}</span>
                            {d.attempts > 1 && <div className="mt-1 text-xs text-slate-500">{d.attempts} attempts</div>}</td>
                          <td className="p-3 text-xs">{d.stage ?? "—"}{d.error && <div className="mt-1 text-red-600">{d.error}</div>}</td>
                          <td className="p-3 text-xs">{d.agent_version ?? "—"}</td>
                          <td className="p-3 text-xs text-slate-500" title={dateTime(d.updated_at)}>{timeAgo(d.updated_at)}</td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              )}
            </>
          )}
        </section>
      </div>
    </>
  );
}
