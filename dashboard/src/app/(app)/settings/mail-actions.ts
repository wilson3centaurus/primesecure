"use server";

import { revalidatePath } from "next/cache";
import { requireStaff } from "@/lib/auth";
import { saveMailSettings, sendFromSettings } from "@/lib/mail";
import type { FormState } from "@/lib/types";

export async function saveMail(_prev: FormState, form: FormData): Promise<FormState> {
  const staff = await requireStaff();
  if (staff.role !== "super_admin") return { error: "Only RoboKorda admins change the sender email." };
  const err = await saveMailSettings({
    email: String(form.get("email") ?? ""), name: String(form.get("name") ?? ""),
    host: String(form.get("host") ?? ""), password: String(form.get("password") ?? ""),
  }, staff.id);
  if (err) return { error: err };
  revalidatePath("/settings");
  return { ok: "Saved. The app password is stored encrypted and is never shown again." };
}

/** Sends a short test message to the signed-in admin's own address. */
export async function sendTestMail(): Promise<FormState> {
  const staff = await requireStaff();
  if (staff.role !== "super_admin") return { error: "Not allowed." };
  try {
    await sendFromSettings(staff.email, "PrimeSecure email test", "If you are reading this, PrimeSecure can send invite emails. We REALLY care that your invites arrive.\n\nThe RoboKorda team");
  } catch (e) {
    return { error: e instanceof Error ? e.message : "The test email failed." };
  }
  return { ok: `Test email sent to ${staff.email}. Check your inbox (and spam).` };
}
