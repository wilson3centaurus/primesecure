"use server";

import { revalidatePath } from "next/cache";
import { requireStaff } from "@/lib/auth";
import { createClient } from "@/lib/supabase/server";
import type { FormState } from "@/lib/types";

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** Sends a PrimeBook back to "No student yet": it forgets its student and shows parent enrolment again. */
export async function unassignStudent(_prev: FormState, form: FormData): Promise<FormState> {
  await requireStaff();
  const id = String(form.get("device_id") ?? "");
  if (!uuid.test(id)) return { error: "Unknown PrimeBook." };
  if (form.get("confirm") !== "on") return { error: "Tick the box to confirm first." };
  const db = await createClient();
  const { error } = await db.schema("primesecure").rpc("staff_unassign_device", { p_device: id });
  if (error) return { error: error.message };
  revalidatePath(`/devices/${id}`);
  revalidatePath("/devices");
  return { ok: "Done. The PrimeBook goes back to parent enrolment as soon as it next connects to the internet." };
}

/** RoboKorda only: moves a PrimeBook, with its student, to another school. */
export async function transferPrimeBook(_prev: FormState, form: FormData): Promise<FormState> {
  const staff = await requireStaff();
  if (staff.role !== "super_admin") return { error: "Only RoboKorda can move a PrimeBook between schools." };
  const id = String(form.get("device_id") ?? ""), school = String(form.get("school_id") ?? "");
  if (!uuid.test(id)) return { error: "Unknown PrimeBook." };
  if (!uuid.test(school)) return { error: "Choose the new school first." };
  const db = await createClient();
  const { data, error } = await db.schema("primesecure").rpc("staff_transfer_device", { p_device: id, p_school: school });
  if (error) return { error: error.message };
  revalidatePath(`/devices/${id}`);
  revalidatePath("/devices");
  const name = (data as { school_name?: string } | null)?.school_name ?? "the new school";
  return { ok: `Moved to ${name}. It picks up that school's settings at its next check-in.` };
}
