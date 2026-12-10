"use server";

import { revalidatePath } from "next/cache";
import { canManage, getCurrentSchool, requireStaff } from "@/lib/auth";
import { createClient } from "@/lib/supabase/server";

export type ImportState = { error?: string; result?: { imported: number; duplicates: number; rejected: number } } | undefined;

export async function importVouchers(_: ImportState, form: FormData): Promise<ImportState> {
  const staff = await requireStaff();
  const school = await getCurrentSchool();
  if (!school || !canManage(staff, school.id)) return { error: "Only school administrators can import vouchers." };
  const codes = String(form.get("codes") ?? "").split(/[\s,;]+/).map((code) => code.trim()).filter(Boolean);
  if (!codes.length) return { error: "Paste at least one voucher code." };
  if (codes.length > 5000) return { error: "Import at most 5000 vouchers at a time." };
  const supabase = await createClient();
  const { data, error } = await supabase.schema("primesecure").rpc("staff_import_vouchers", {
    p_school: school.id, p_ssid: String(form.get("ssid") ?? "").trim(), p_codes: codes,
  });
  if (error) return { error: error.message };
  revalidatePath("/vouchers");
  return { result: data as { imported: number; duplicates: number; rejected: number } };
}

export async function releaseVoucher(form: FormData): Promise<void> {
  await requireStaff();
  const supabase = await createClient();
  await supabase.schema("primesecure").rpc("staff_release_voucher", { p_voucher: String(form.get("id") ?? "") });
  revalidatePath("/vouchers");
}
