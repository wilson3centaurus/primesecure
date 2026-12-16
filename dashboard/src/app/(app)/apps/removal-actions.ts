"use server";

import { revalidatePath } from "next/cache";
import { canManage, getCurrentSchool, requireStaff } from "@/lib/auth";
import { createClient } from "@/lib/supabase/server";
import { validPackage } from "@/lib/app-catalogue";

export type RemovalResult = { error?: string; ok?: string };

/** Puts apps on the removal list: this school's PrimeBooks, or every PrimeBook (RoboKorda only). */
export async function addAppRemovals(input: { everyPrimeBook: boolean; apps: { package: string; label?: string }[] }): Promise<RemovalResult> {
  try {
    const staff = await requireStaff(); const school = await getCurrentSchool();
    if (!school || !canManage(staff, school.id)) return { error: "Administrator access required." };
    if (input.everyPrimeBook && staff.role !== "super_admin") return { error: "Only RoboKorda can remove apps from every PrimeBook." };
    const apps = input.apps.map(a => ({ package: String(a.package || "").trim(), label: String(a.label || "").trim().slice(0, 160) })).filter(a => a.package);
    if (!apps.length) return { error: "Choose at least one app." };
    if (apps.length > 200) return { error: "Choose at most 200 apps at a time." };
    const bad = apps.find(a => !validPackage(a.package));
    if (bad) return { error: `“${bad.package.slice(0, 80)}” is not a valid package name, e.g. com.example.game` };
    const supabase = await createClient();
    const { data, error } = await supabase.schema("primesecure").rpc("staff_add_app_removals", { p_school: input.everyPrimeBook ? null : school.id, p_apps: apps });
    if (error) return { error: error.message };
    revalidatePath("/apps");
    const added = Number(data) || 0;
    return added ? { ok: `${added} ${added === 1 ? "app is" : "apps are"} now on the removal list. PrimeBooks remove ${added === 1 ? "it" : "them"} at their next sync, or as soon as they are back online.` }
      : { ok: "Those apps were already on the removal list." };
  } catch (e) { return { error: e instanceof Error ? e.message : "Something went wrong. Try again." }; }
}

export async function deleteAppRemoval(id: string): Promise<RemovalResult> {
  try {
    const staff = await requireStaff(); const school = await getCurrentSchool();
    if (!school || !canManage(staff, school.id)) return { error: "Administrator access required." };
    const supabase = await createClient();
    const { error } = await supabase.schema("primesecure").rpc("staff_delete_app_removal", { p_id: id });
    if (error) return { error: error.message };
    revalidatePath("/apps");
    return { ok: "Removed from the list. PrimeBooks stop removing this app; it is not reinstalled automatically." };
  } catch (e) { return { error: e instanceof Error ? e.message : "Something went wrong. Try again." }; }
}
