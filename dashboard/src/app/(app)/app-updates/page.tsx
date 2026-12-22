import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { PageHeader } from "@/components/page-header";
import { requireStaff } from "@/lib/auth";
import { loadStatus } from "@/lib/app-releases";
import { dateTime } from "@/lib/format";
import { PublishApp, VersionActions } from "./forms";

export const metadata: Metadata = { title: "App updates" };
export const dynamic = "force-dynamic";

const BLURB: Record<string, string> = {
  PrimeAdmin: "School and RoboKorda admins",
  PrimeFind: "Find a PrimeBook by PrimeID, QR or label",
  PrimeParent: "Parents",
};

export default async function AppUpdatesPage() {
  const staff = await requireStaff();
  if (staff.role !== "super_admin") redirect("/devices");

  let status: Awaited<ReturnType<typeof loadStatus>> = [];
  let problem = "";
  try {
    status = await loadStatus();
  } catch (e) {
    problem = e instanceof Error ? e.message : "Could not read the downloads bucket.";
  }

  return (
    <>
      <PageHeader title="App updates" description="Publish a new PrimeAdmin, PrimeFind or PrimeParent. Phones offer it by themselves; nobody needs a new link." />
      <section className="card mb-6 p-5 text-sm text-slate-600">
        <p>Each app checks for updates when it opens (at most every six hours) and from its menu, <strong>Check for updates</strong>. People see a green banner, tap <strong>Update</strong>, and Android installs it over the old one. Their saved data stays.</p>
        <p className="mt-2">Apps installed before 1.0.1 cannot update themselves. Give those people the download link once; after that they update from the app.</p>
      </section>
      {problem && <p className="mb-4 rounded-lg bg-red-50 p-3 text-sm text-red-700">{problem}</p>}
      <div className="card mb-6 p-4"><h2 className="mb-3 font-semibold">Publish an update</h2><PublishApp /></div>

      <div className="grid gap-6 lg:grid-cols-3">
        {status.map(({ app, current, versions }) => (
          <section key={app} className="card divide-y divide-slate-100">
            <div className="p-4">
              <h2 className="font-semibold">{app}</h2>
              <p className="text-xs text-slate-500">{BLURB[app]}</p>
              {current ? (
                <p className="mt-3 text-sm">
                  Current <strong>{current.version}</strong> <span className="text-slate-500">(build {current.build_number})</span>
                  <span className="block text-xs text-slate-500">{current.published_at && dateTime(current.published_at)}</span>
                </p>
              ) : <p className="mt-3 text-sm text-slate-500">Nothing published yet.</p>}
              {current && (
                <p className="mt-2 break-all text-xs">
                  <a className="underline" href={current.arm64.url}>Download link (most phones)</a><br />
                  <a className="underline" href={current.arm32.url}>Download link (older phones)</a>
                </p>
              )}
            </div>
            {versions.map((v) => (
              <div key={v.build_number} className="space-y-1 p-4">
                <div className="text-sm font-medium">
                  {v.version} <span className="text-slate-500">(build {v.build_number})</span>
                  {current?.build_number === v.build_number && <span className="ml-2 rounded-full bg-green-100 px-2 py-0.5 text-xs text-green-800">current</span>}
                </div>
                <div className="text-xs text-slate-500">{v.published_at && dateTime(v.published_at)}{v.notes && ` · ${v.notes}`}</div>
                <div className="font-mono text-xs text-slate-400">sha256 {v.arm64.sha256.slice(0, 12)}…</div>
                <VersionActions app={app} build={v.build_number} current={current?.build_number === v.build_number} />
              </div>
            ))}
          </section>
        ))}
      </div>
    </>
  );
}
