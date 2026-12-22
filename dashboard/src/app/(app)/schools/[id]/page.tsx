import type { Metadata } from "next";
import Image from "next/image";
import Link from "next/link";
import { notFound, redirect } from "next/navigation";
import { ArrowLeft } from "lucide-react";
import { PageHeader } from "@/components/page-header";
import { ROLE_LABEL, requireStaff } from "@/lib/auth";
import { dateTime } from "@/lib/format";
import { MODE_LABEL, type HolidayOverview } from "@/lib/holiday";
import { mailStatus } from "@/lib/mail";
import { getPolicy } from "@/lib/policy";
import { SUPABASE_URL } from "@/lib/env";
import { createAdminClient, hasAdminConfig } from "@/lib/supabase/admin";
import { createClient } from "@/lib/supabase/server";
import { switchSchool } from "../../actions";
import { CreateStaffForm, LogoForm, ReinviteForm } from "./forms";

export const metadata: Metadata = { title: "School" };
export const dynamic = "force-dynamic";

type Mgmt = Record<string, unknown>;
const TOGGLES: [string, string, string][] = [
  ["block_usb_storage", "USB storage", "blocked"], ["block_usb_transfer", "USB file transfer", "blocked"],
  ["block_bluetooth", "Bluetooth", "blocked"], ["block_bluetooth_transfer", "Bluetooth sharing", "blocked"],
  ["hide_file_managers", "File managers", "hidden"], ["lock_device_settings", "Android Settings", "locked"],
  ["lock_network_settings", "Network settings", "locked"], ["block_debugging_features", "Debugging tools", "blocked"],
  ["block_factory_reset", "Factory reset", "blocked"], ["approved_apps_only", "Approved apps only", "on"],
];

const Chip = ({ on, label, state }: { on: boolean; label: string; state: string }) => (
  <span className={`inline-flex items-center gap-1 rounded-full px-2.5 py-1 text-xs ${on ? "bg-amber-50 text-amber-900" : "bg-slate-100 text-slate-600"}`}>
    <span className="font-medium">{label}</span> {on ? state : "allowed"}
  </span>
);

export default async function SchoolPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const staff = await requireStaff();
  if (staff.role !== "super_admin") redirect("/devices");

  const db = await createClient();
  const { data: school } = await db.from("schools").select("id, name, created_at").eq("id", id).maybeSingle();
  if (!school) notFound();

  const [{ data: people }, { count: devices }, policy, { data: settings }, { data: own }, { data: granted }, { data: prof }, { data: hol }, mail] = await Promise.all([
    db.from("profiles").select("id, role, full_name, created_at").eq("school_id", id).order("role").order("full_name"),
    db.from("devices").select("id", { count: "exact", head: true }).eq("school_id", id).not("status", "in", "(pending,retired)"),
    getPolicy(id, null),
    db.from("hub_settings").select("*").eq("scope", id).maybeSingle(),
    db.from("hub_items").select("id, title, package_name, published").eq("school_id", id).eq("kind", "app").order("title"),
    db.from("hub_access").select("item_id").eq("school_id", id),
    db.schema("primesecure").from("school_profile").select("logo_path").eq("school_id", id).maybeSingle(),
    db.schema("primesecure").rpc("staff_holiday_overview"),
    mailStatus().catch(() => ({ available: false, configured: false })),
  ]);

  const sharedIds = (granted ?? []).map((g) => g.item_id as string);
  const { data: shared } = sharedIds.length
    ? await db.from("hub_items").select("id, title, package_name, published").in("id", sharedIds).eq("kind", "app").order("title")
    : { data: [] };

  const emails = new Map<string, string>();
  if (hasAdminConfig()) {
    const admin = createAdminClient();
    await Promise.allSettled((people ?? []).map(async (p) => {
      const { data } = await admin.auth.admin.getUserById(p.id);
      if (data.user?.email) emails.set(p.id, data.user.email);
    }));
  }

  const logo = prof?.logo_path ? `${SUPABASE_URL}/storage/v1/object/public/primesecure-school-logos/${prof.logo_path}` : null;
  const holiday = (hol as HolidayOverview | null)?.schools.find((s) => s.id === id);
  const m = (settings ?? {}) as Mgmt;
  const admins = (people ?? []).filter((p) => p.role === "school_admin");
  const apps = [...(own ?? []), ...(shared ?? [])];

  return (
    <>
      <Link href="/schools" className="mb-2 inline-flex items-center gap-1 text-sm text-slate-500 hover:text-slate-800"><ArrowLeft size={14} /> All schools</Link>
      <div className="flex flex-wrap items-center gap-4">
        {logo ? <Image unoptimized src={logo} alt={`${school.name} logo`} width={64} height={64} className="size-16 rounded-xl border border-line bg-white object-contain p-1" />
          : <div className="grid size-16 place-items-center rounded-xl bg-panel text-xl font-semibold text-muted">{school.name.slice(0, 1)}</div>}
        <div className="min-w-0 flex-1"><PageHeader title={school.name} description={`${devices ?? 0} PrimeBook${devices === 1 ? "" : "s"} · ${admins.length} school admin${admins.length === 1 ? "" : "s"} · added ${dateTime(school.created_at)}`} /></div>
        <form action={switchSchool}>
          <input type="hidden" name="school_id" value={school.id} />
          <button className="btn-secondary">Work in this school</button>
        </form>
      </div>

      <div className="mt-6 grid gap-6 lg:grid-cols-3">
        <div className="space-y-6 lg:col-span-2">
          <section className="card p-5">
            <h2 className="mb-1 font-semibold">People who sign in</h2>
            <p className="mb-4 text-xs text-slate-500">School administrators look after the whole school. Teachers share notes and videos with the classes you give them (set the classes on the Staff page after choosing &ldquo;Work in this school&rdquo;).</p>
            <div className="divide-y divide-slate-100 rounded-lg border border-slate-100">
              {(people ?? []).length === 0 && <p className="p-4 text-sm text-slate-500">Nobody yet. Add the school administrator below.</p>}
              {(people ?? []).map((p) => (
                <div key={p.id} className="p-4">
                  <div className="flex flex-wrap items-center justify-between gap-2">
                    <div>
                      <div className="font-medium">{p.full_name || "No name"}</div>
                      <div className="text-xs text-slate-500">{emails.get(p.id) ?? "Email unavailable"}</div>
                    </div>
                    <span className="rounded-full bg-slate-100 px-2.5 py-0.5 text-xs text-slate-700">{ROLE_LABEL[p.role as keyof typeof ROLE_LABEL]}</span>
                  </div>
                  {(p.role === "school_admin" || p.role === "teacher") && <ReinviteForm profileId={p.id} mailReady={mail.configured} />}
                </div>
              ))}
            </div>
            <h3 className="mb-3 mt-6 text-sm font-semibold">Add a person</h3>
            <CreateStaffForm schoolId={school.id} mailReady={mail.configured} />
          </section>

          <section className="card p-5">
            <h2 className="mb-1 font-semibold">What this school has set</h2>
            <p className="mb-4 text-xs text-slate-500">A read-only view. To change any of it, press &ldquo;Work in this school&rdquo; and open Settings. RoboKorda settings (such as the holiday profile) always win over the school&apos;s own.</p>
            <h3 className="mb-2 text-sm font-semibold">Device controls</h3>
            <div className="flex flex-wrap gap-2">{TOGGLES.map(([k, label, state]) => <Chip key={k} on={m[k] === true} label={label} state={state} />)}</div>
            <p className="mt-3 text-xs text-slate-500">
              Location every {String(m.location_interval_minutes ?? 30)} minutes · usage reporting {m.usage_reporting === true ? "on" : "off"}
              {Array.isArray(m.blocked_packages) && m.blocked_packages.length > 0 ? ` · ${m.blocked_packages.length} app(s) blocked by package` : ""}
            </p>
            <h3 className="mb-2 mt-5 text-sm font-semibold">Apps and web</h3>
            {policy ? (
              <ul className="space-y-1 text-sm text-slate-700">
                <li>Web filter: <strong>{policy.web_filter === "off" ? "off" : policy.web_filter === "blocklist" ? `blocking ${policy.web_blocklist.length} site(s)` : `allowing only ${policy.web_allowlist.length} site(s)`}</strong>{policy.safe_search ? ", safe search on" : ""}</li>
                <li>Hidden apps: {policy.hidden_apps.length} · Allow-list: {policy.allowed_apps.length === 0 ? "none (all approved apps)" : `${policy.allowed_apps.length} app(s)`}</li>
                <li>Installing from other sources: {policy.block_installs ? "blocked" : "allowed"} · Android Settings icon: {policy.hide_settings ? "hidden" : "visible"}</li>
              </ul>
            ) : <p className="text-sm text-slate-500">No school policy saved yet, so the defaults apply.</p>}
            <h3 className="mb-2 mt-5 text-sm font-semibold">Apps available to students ({apps.length})</h3>
            {apps.length === 0 ? <p className="text-sm text-slate-500">None yet.</p> : (
              <ul className="grid gap-1 text-sm sm:grid-cols-2">
                {apps.map((a) => <li key={a.id} className="truncate"><span className="font-medium">{a.title}</span> <span className="text-xs text-slate-400">{a.package_name}{a.published ? "" : " · not published"}</span></li>)}
              </ul>
            )}
          </section>
        </div>

        <div className="space-y-6">
          <section className="card p-5"><h2 className="mb-3 font-semibold">School logo</h2><LogoForm schoolId={school.id} hasLogo={Boolean(logo)} /></section>
          <section className="card p-5">
            <h2 className="mb-2 font-semibold">Holidays</h2>
            {holiday ? (
              <p className="text-sm">{holiday.active ? <strong className="text-green-700">On holiday now</strong> : "School policy applies now"}<span className="block text-xs text-slate-500">{MODE_LABEL[holiday.mode]}</span></p>
            ) : <p className="text-sm text-slate-500">Not available yet.</p>}
            <Link href="/holidays" className="mt-3 inline-block text-sm underline">Holiday profile</Link>
          </section>
          <section className="card p-5">
            <h2 className="mb-2 font-semibold">Invites</h2>
            <p className="text-sm text-slate-600">{mail.configured ? <>Emails go out from <strong>{"sender_email" in mail ? mail.sender_email : "the saved address"}</strong>.</> : "Email is not set up yet."}</p>
            <Link href="/settings?tab=mail" className="mt-2 inline-block text-sm underline">Email sender settings</Link>
          </section>
        </div>
      </div>
    </>
  );
}
