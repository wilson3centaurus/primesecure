"use server";

import { headers } from "next/headers";
import { revalidatePath } from "next/cache";
import { requireStaff } from "@/lib/auth";
import { createClient } from "@/lib/supabase/server";
import { inviteLink, whatsappInviteText, whatsappLink } from "@/lib/prime-parent";

export type InviteState =
  | { error: string }
  | { code: string; expires: string; guardian: string; link: string; whatsapp: string; message: string }
  | undefined;

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** Creates a one-time PrimeParent invite for the guardian who enrolled this PrimeBook. */
export async function createParentInvite(_prev: InviteState, form: FormData): Promise<InviteState> {
  await requireStaff();
  const id = String(form.get("device_id") ?? "");
  if (!uuid.test(id)) return { error: "Unknown PrimeBook." };
  const db = await createClient();
  const { data, error } = await db.schema("primesecure").rpc("staff_create_parent_invite", { p_device: id });
  if (error) return { error: error.message };
  const r = data as { code: string; expires_at: string; guardian_name: string; guardian_whatsapp: string; student_name: string };
  const { data: device } = await db.from("devices").select("school_id").eq("id", id).maybeSingle();
  const { data: schoolRow } = device?.school_id ? await db.from("schools").select("name").eq("id", device.school_id).maybeSingle() : { data: null };
  const school = schoolRow?.name ?? "Your school";
  const h = await headers();
  const origin = `${h.get("x-forwarded-proto") ?? "https"}://${h.get("x-forwarded-host") ?? h.get("host")}`;
  const link = inviteLink(origin, r.code);
  const expires = new Date(r.expires_at).toLocaleDateString("en-GB", { day: "numeric", month: "long", timeZone: "Africa/Harare" });
  const message = whatsappInviteText({
    guardianFirstName: r.guardian_name.split(" ")[0],
    studentFirstName: r.student_name.split(" ")[0],
    school,
    code: r.code,
    link,
    expires,
  });
  revalidatePath(`/devices/${id}`);
  return { code: r.code, expires, guardian: r.guardian_name, link, whatsapp: whatsappLink(r.guardian_whatsapp, message), message };
}
