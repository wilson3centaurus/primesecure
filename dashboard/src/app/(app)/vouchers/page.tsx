import Link from "next/link";
import { PageHeader } from "@/components/page-header";
import { canManage, getCurrentSchool, requireStaff } from "@/lib/auth";
import { dateTime } from "@/lib/format";
import { createClient } from "@/lib/supabase/server";
import { releaseVoucher } from "./actions";
import { VoucherImportForm } from "./import-form";

export const metadata = { title: "Wi-Fi vouchers" };

type Voucher = { id: string; ssid: string; code: string; status: "unused" | "used" | "expired"; device_id: string | null; assigned_at: string | null; used_at: string | null };
const show = (code: string) => code.length === 10 ? `${code.slice(0, 5)}-${code.slice(5)}` : code;

export default async function VouchersPage() {
  const [staff, school] = await Promise.all([requireStaff(), getCurrentSchool()]);
  if (!school || !canManage(staff, school.id)) {
    return <><PageHeader title="Wi-Fi vouchers" /><p className="text-sm text-red-700">Only school administrators can manage vouchers.</p></>;
  }
  const supabase = await createClient();
  const [{ data }, { data: devices }] = await Promise.all([
    supabase.schema("primesecure").from("wifi_vouchers").select("id,ssid,code,status,device_id,assigned_at,used_at")
      .eq("school_id", school.id).order("assigned_at", { ascending: false, nullsFirst: false }).limit(1000),
    supabase.from("devices").select("id,student_name").eq("school_id", school.id),
  ]);
  const vouchers = (data ?? []) as Voucher[];
  const names = new Map((devices ?? []).map((d) => [d.id as string, (d.student_name as string | null) ?? "PrimeBook"]));
  const free = vouchers.filter((v) => !v.device_id && v.status === "unused").length;
  const assigned = vouchers.filter((v) => v.device_id && v.status === "unused").length;
  const used = vouchers.filter((v) => v.status === "used").length;
  return <>
    <PageHeader title="Wi-Fi vouchers" description="Each PrimeBook is given one voucher and signs in to the school hotspot by itself." />
    <div className="grid gap-6 lg:grid-cols-[minmax(0,1fr)_minmax(0,2fr)]">
      <section className="card p-5"><VoucherImportForm /></section>
      <section className="card p-5">
        <p className="mb-4 text-sm text-muted"><b className="text-ink">{free}</b> free · <b className="text-ink">{assigned}</b> given, not used yet ·
          <b className="text-ink"> {used}</b> used</p>
        {vouchers.length ? <div className="overflow-x-auto"><table className="w-full text-left text-sm">
          <thead className="text-xs text-muted"><tr><th className="py-2">Voucher</th><th>Status</th><th>PrimeBook</th><th>Since</th><th /></tr></thead>
          <tbody>{vouchers.map((v) => <tr key={v.id} className="border-t border-[var(--ps-border)]">
            <td className="py-2 font-mono">{show(v.code)}<span className="ml-2 text-xs text-muted">{v.ssid}</span></td>
            <td><span className={`rounded-full px-2 py-0.5 text-xs ${v.status === "used" ? "bg-red-50 text-red-700" : v.status === "expired" ? "bg-slate-100 text-slate-600" : "bg-emerald-50 text-emerald-700"}`}>{v.status}</span></td>
            <td>{v.device_id ? <Link className="underline" href={`/devices/${v.device_id}`}>{names.get(v.device_id) ?? "PrimeBook"}</Link> : <span className="text-muted">Free</span>}</td>
            <td className="text-xs text-muted">{v.used_at ? dateTime(v.used_at) : v.assigned_at ? dateTime(v.assigned_at) : ""}</td>
            <td>{v.device_id && v.status === "unused" ? <form action={releaseVoucher}><input type="hidden" name="id" value={v.id} />
              <button className="btn-secondary">Release</button></form> : null}</td>
          </tr>)}</tbody>
        </table></div> : <p className="text-sm text-muted">No vouchers yet. Import the vouchers you created in the UniFi controller.</p>}
      </section>
    </div>
  </>;
}
