import Link from "next/link";
import { canManage, getCurrentSchool, requireStaff } from "@/lib/auth";
import { createClient } from "@/lib/supabase/server";
import { readAllPages } from "@/lib/read-all-pages";
import { PageHeader } from "./page-header";
import { RemovalList, SeenAppsPicker, type SeenApp } from "./app-removal-picker";

/** Apps to take off PrimeBooks, including preloaded apps that are not in the App Store. */
export async function AppRemovals({ scope }: { scope: string }) {
  const staff = await requireStaff(); const school = await getCurrentSchool();
  if (!school || !canManage(staff, school.id)) return <PageHeader title="Remove apps" description="Administrator access required." />;
  const superAdmin = staff.role === "super_admin";
  const everyPrimeBook = superAdmin && scope === "all";
  const supabase = await createClient();
  const [{ data: listed, error: listError }, { data: seen, error: seenError }, { data: store }] = await Promise.all([
    supabase.schema("primesecure").from("app_removals").select("id,school_id,package_name,label,created_at")
      .or(`school_id.is.null,school_id.eq.${school.id}`).order("created_at", { ascending: false }),
    supabase.schema("primesecure").rpc("staff_seen_apps", { p_school: everyPrimeBook ? null : school.id }),
    readAllPages((start, end) => supabase.from("hub_items").select("package_name").eq("kind", "app").eq("published", true)
      .or(`school_id.is.null,school_id.eq.${school.id}`).order("id").range(start, end)),
  ]);
  const seenRows = (seen || []) as { package_name: string; label: string; devices: number; total: number }[];
  const counts = new Map(seenRows.map(r => [r.package_name, Number(r.devices)]));
  const total = Number(seenRows[0]?.total || 0);
  const inStore = new Set((store || []).map(r => r.package_name as string));
  const onList = new Set((listed || []).map(r => r.package_name as string));
  const candidates: SeenApp[] = seenRows.filter(r => !onList.has(r.package_name))
    .map(r => ({ package: r.package_name, label: r.label, devices: Number(r.devices), inStore: inStore.has(r.package_name) }));
  return <section className="space-y-6">
    <PageHeader title="Remove apps from PrimeBooks" description="Take apps off PrimeBooks, including apps that came with the preload and are not in the App Store. A PrimeBook that is offline removes them when it is back, and again if the app ever returns." />
    {(listError || seenError) && <p role="alert" className="card p-4 text-xs text-red-700">Could not load the removal list: {listError?.message || seenError?.message}</p>}
    <div className="card p-5">
      <h2 className="text-sm font-semibold">Removal list <span className="ml-1 text-xs font-normal text-muted">{(listed || []).length}</span></h2>
      <p className="mt-1 text-xs text-muted">PrimeSecure, system apps, the keyboard and launcher are never removed. An app you approve in the App Store is not removed.</p>
      <RemovalList superAdmin={superAdmin} items={(listed || []).map(r => ({ id: r.id, package: r.package_name, label: r.label, everyPrimeBook: r.school_id === null,
        still: counts.get(r.package_name) || 0, inStore: inStore.has(r.package_name) }))} total={total} />
    </div>
    <div className="card p-5">
      <div className="flex flex-wrap items-start justify-between gap-3">
        <div><h2 className="text-sm font-semibold">Apps found on PrimeBooks</h2>
          <p className="mt-1 text-xs text-muted">Apps the PrimeBooks report at check-in, excluding system apps.{total ? ` From ${total} ${total === 1 ? "PrimeBook" : "PrimeBooks"}${everyPrimeBook ? " across all schools" : ` at ${school.name}`}.` : ""}</p></div>
        {superAdmin && <nav className="store-chips !m-0" aria-label="PrimeBooks to read">
          <Link href={{ pathname: "/apps", query: { tab: "remove" } }} aria-current={!everyPrimeBook ? "page" : undefined}>This school</Link>
          <Link href={{ pathname: "/apps", query: { tab: "remove", scope: "all" } }} aria-current={everyPrimeBook ? "page" : undefined}>All schools</Link>
        </nav>}
      </div>
      <SeenAppsPicker apps={candidates} total={total} superAdmin={superAdmin} defaultEvery={everyPrimeBook} />
    </div>
  </section>;
}
