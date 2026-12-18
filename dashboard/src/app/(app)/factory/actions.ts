"use server";

import { revalidatePath } from "next/cache";
import { requireStaff } from "@/lib/auth";
import { createClient } from "@/lib/supabase/server";
import type { FormState } from "@/lib/types";

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

async function superAdmin() {
  const staff = await requireStaff();
  return staff.role === "super_admin" ? createClient() : null;
}

function whole(value: FormDataEntryValue | null) {
  const text = String(value ?? "").trim();
  return /^\d+$/.test(text) ? Number(text) : NaN;
}

/** Opens a production batch: freshly flashed V29 PrimeBooks on the factory Wi-Fi set themselves up until it is full, closed or expired. */
export async function createFactoryBatch(_prev: FormState, formData: FormData): Promise<FormState> {
  try {
    const supabase = await superAdmin();
    if (!supabase) return { error: "Only RoboKorda admins run factory batches." };
    const label = String(formData.get("label") ?? "").trim().slice(0, 120);
    const school = String(formData.get("school") ?? "");
    const quota = whole(formData.get("quota"));
    const hours = whole(formData.get("hours"));
    if (!label) return { error: "Name the batch, e.g. Rusununguko 150." };
    if (!UUID.test(school)) return { error: "Choose the school these PrimeBooks are for." };
    if (!Number.isInteger(quota) || quota < 1 || quota > 5000) return { error: "Enter how many PrimeBooks (1 to 5000)." };
    if (!Number.isInteger(hours) || hours < 1 || hours > 720) return { error: "Keep the batch open between 1 and 720 hours." };
    const { error } = await supabase.schema("primesecure").rpc("staff_create_factory_batch", {
      p_label: label, p_school: school, p_quota: quota, p_hours: hours, p_power_off: formData.get("power_off") === "on",
    });
    if (error) return { error: error.message };
    revalidatePath("/factory");
    return { ok: `Batch “${label}” is open for ${quota} PrimeBooks. Power on freshly flashed V29 PrimeBooks near the factory Wi-Fi.` };
  } catch (e) { return { error: e instanceof Error ? e.message : "Something went wrong. Try again." }; }
}

/** Closes a batch now (PrimeBooks already setting up still finish), or changes its quota or time left. */
export async function updateFactoryBatch(_prev: FormState, formData: FormData): Promise<FormState> {
  try {
    const supabase = await superAdmin();
    if (!supabase) return { error: "Only RoboKorda admins run factory batches." };
    const id = String(formData.get("id") ?? "");
    if (!UUID.test(id)) return { error: "Unknown batch." };
    const close = formData.get("intent") === "close";
    const quotaText = String(formData.get("quota") ?? "").trim(), hoursText = String(formData.get("hours") ?? "").trim();
    const quota = quotaText ? whole(quotaText) : null, hours = hoursText ? whole(hoursText) : null;
    if (!close) {
      if (quota === null && hours === null) return { error: "Enter a new quota or hours to keep it open." };
      if (quota !== null && (!Number.isInteger(quota) || quota < 1 || quota > 5000)) return { error: "Quota must be 1 to 5000." };
      if (hours !== null && (!Number.isInteger(hours) || hours < 1 || hours > 720)) return { error: "Hours must be 1 to 720." };
    }
    const { error } = await supabase.schema("primesecure").rpc("staff_update_factory_batch", {
      p_id: id, p_close: close, p_quota: close ? null : quota, p_hours: close ? null : hours,
    });
    if (error) return { error: error.message };
    revalidatePath("/factory");
    return { ok: close ? "Batch closed. New PrimeBooks fall back to manual setup." : "Batch updated." };
  } catch (e) { return { error: e instanceof Error ? e.message : "Something went wrong. Try again." }; }
}
