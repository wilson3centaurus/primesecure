"use server";

import { revalidatePath } from "next/cache";
import { requireStaff } from "@/lib/auth";
import { createClient } from "@/lib/supabase/server";
import type { FormState } from "@/lib/types";

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const day = /^\d{4}-\d{2}-\d{2}$/;

async function db() {
  const staff = await requireStaff();
  if (staff.role !== "super_admin") return null;
  return (await createClient()).schema("primesecure");
}

function done(error: { message: string } | null, ok: string): FormState {
  if (error) return { error: error.message };
  revalidatePath("/holidays");
  return { ok };
}

export async function saveProfile(_prev: FormState, form: FormData): Promise<FormState> {
  const s = await db();
  if (!s) return { error: "Only RoboKorda admins change the holiday profile." };
  const on = (k: string) => form.get(k) === "on";
  const { error } = await s.rpc("staff_holiday_save_profile", {
    p_enabled: on("enabled"), p_usb: on("usb"), p_bluetooth: on("bluetooth"), p_apps: on("apps"),
    p_settings: on("settings"), p_installs: on("installs"), p_web: on("web"),
  });
  return done(error, "Saved. PrimeBooks already on holiday pick up the change within minutes.");
}

export async function setSchoolMode(_prev: FormState, form: FormData): Promise<FormState> {
  const s = await db();
  if (!s) return { error: "Not allowed." };
  const school = String(form.get("school") ?? ""), mode = String(form.get("mode") ?? "");
  if (!uuid.test(school) || !["off", "auto", "on"].includes(mode)) return { error: "Choose a school and a mode." };
  const { error } = await s.rpc("staff_holiday_set_school", { p_school: school, p_mode: mode });
  return done(error, "Saved.");
}

export async function savePeriod(_prev: FormState, form: FormData): Promise<FormState> {
  const s = await db();
  if (!s) return { error: "Not allowed." };
  const id = String(form.get("id") ?? ""), school = String(form.get("school") ?? "");
  const starts = String(form.get("starts_on") ?? ""), ends = String(form.get("ends_on") ?? "");
  if (!day.test(starts) || !day.test(ends)) return { error: "Choose both dates." };
  if (id && !uuid.test(id)) return { error: "Unknown holiday." };
  if (school && !uuid.test(school)) return { error: "Unknown school." };
  const { error } = await s.rpc("staff_holiday_save_period", {
    p_id: id || null, p_school: school || null, p_name: String(form.get("name") ?? ""), p_starts: starts, p_ends: ends,
    p_confirmed: form.get("confirmed") === "on", p_source: String(form.get("source") ?? ""),
  });
  return done(error, id ? "Saved." : "Added.");
}

export async function deletePeriod(_prev: FormState, form: FormData): Promise<FormState> {
  const s = await db();
  if (!s) return { error: "Not allowed." };
  const id = String(form.get("id") ?? "");
  if (!uuid.test(id)) return { error: "Unknown holiday." };
  const { error } = await s.rpc("staff_holiday_delete_period", { p_id: id });
  return done(error, "Deleted.");
}

export async function runNow(): Promise<FormState> {
  const s = await db();
  if (!s) return { error: "Not allowed." };
  const { data, error } = await s.rpc("staff_holiday_run_now");
  if (error) return { error: error.message };
  revalidatePath("/holidays");
  const r = data as { schools_changed: number; notices_sent: number };
  return { ok: `Checked. ${r.schools_changed} school(s) changed over, ${r.notices_sent} notice(s) sent.` };
}

/** The per-PrimeBook test button: 'on' (24 hours), 'off', or 'clear' (follow the school). */
export async function setDeviceHoliday(_prev: FormState, form: FormData): Promise<FormState> {
  const s = await db();
  if (!s) return { error: "Only RoboKorda admins can start or stop a PrimeBook's holiday profile." };
  const device = String(form.get("device") ?? ""), state = String(form.get("state") ?? "");
  if (!uuid.test(device) || !["on", "off", "clear"].includes(state)) return { error: "Unknown PrimeBook." };
  const { error } = await s.rpc("staff_holiday_set_device", { p_device: device, p_state: state });
  if (error) return { error: error.message };
  revalidatePath(`/devices/${device}`);
  return { ok: state === "on" ? "Holiday profile started. The PrimeBook picks it up within a minute or two when online."
    : state === "off" ? "Holiday profile stopped. The school's policy applies again." : "Back to following the school." };
}
