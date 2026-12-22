"use server";

import { headers } from "next/headers";
import { revalidatePath } from "next/cache";
import { requireStaff } from "@/lib/auth";
import { EMAIL_RE } from "@/lib/smtp";
import { mailStatus, sendFromSettings } from "@/lib/mail";
import { staffInvite, tempPassword, waLink } from "@/lib/school-staff";
import { createAdminClient, hasAdminConfig } from "@/lib/supabase/admin";
import { createClient } from "@/lib/supabase/server";
import type { FormState } from "@/lib/types";

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const LOGO_BUCKET = "primesecure-school-logos";
const LOGO_MAX = 800 * 1024; // Server Actions accept about 1 MB of form data

export type InviteState =
  | { error: string }
  | {
      ok: string; name: string; email: string; password: string; subject: string; message: string;
      whatsapp: string; emailed: "sent" | "failed" | "not_requested"; emailError?: string;
    }
  | undefined;

async function superAdminId() {
  const staff = await requireStaff();
  return staff.role === "super_admin" ? staff.id : null;
}

async function origin() {
  const h = await headers();
  return `${h.get("x-forwarded-proto") ?? "https"}://${h.get("x-forwarded-host") ?? h.get("host")}`;
}

async function logInvite(row: { school_id: string; profile_id: string; role: string; channel: "email" | "whatsapp" | "copy"; outcome: "sent" | "prepared" | "failed"; sent_by: string }) {
  await createAdminClient().schema("primesecure").from("staff_invite_log").insert(row);
}

// ---- logo -------------------------------------------------------------------------------------

function imageKind(b: Uint8Array): "png" | "jpg" | "webp" | null {
  if (b.length > 12 && b[0] === 0x89 && b[1] === 0x50 && b[2] === 0x4e && b[3] === 0x47) return "png";
  if (b.length > 3 && b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff) return "jpg";
  if (b.length > 12 && b[0] === 0x52 && b[1] === 0x49 && b[2] === 0x46 && b[3] === 0x46 && b[8] === 0x57 && b[9] === 0x45 && b[10] === 0x42 && b[11] === 0x50) return "webp";
  return null;
}

export async function uploadSchoolLogo(_prev: FormState, form: FormData): Promise<FormState> {
  const by = await superAdminId();
  if (!by) return { error: "Only RoboKorda admins change a school's logo." };
  const schoolId = String(form.get("school_id") ?? "");
  const file = form.get("logo");
  if (!uuid.test(schoolId)) return { error: "Unknown school." };
  if (!(file instanceof File) || file.size === 0) return { error: "Choose a logo image." };
  if (file.size > LOGO_MAX) return { error: "That image is over 800 KB. Use a smaller PNG, JPG or WebP (a logo rarely needs more than 512 pixels wide)." };
  if (!hasAdminConfig()) return { error: "Logo upload is not available in this environment." };

  const bytes = new Uint8Array(await file.arrayBuffer());
  const kind = imageKind(bytes);
  if (!kind) return { error: "That file is not a PNG, JPG or WebP image." };

  const db = await createClient();
  const { data: school } = await db.from("schools").select("id").eq("id", schoolId).maybeSingle();
  if (!school) return { error: "Unknown school." };

  const admin = createAdminClient();
  const made = await admin.storage.createBucket(LOGO_BUCKET, { public: true, fileSizeLimit: 1024 * 1024, allowedMimeTypes: ["image/png", "image/jpeg", "image/webp"] });
  if (made.error && !/already exists|duplicate/i.test(made.error.message)) return { error: `Could not prepare storage: ${made.error.message}` };

  const path = `${schoolId}/logo-${Date.now()}.${kind}`;
  const type = kind === "png" ? "image/png" : kind === "jpg" ? "image/jpeg" : "image/webp";
  const up = await admin.storage.from(LOGO_BUCKET).upload(path, bytes, { contentType: type, cacheControl: "3600" });
  if (up.error) return { error: `Upload failed: ${up.error.message}` };

  const profile = admin.schema("primesecure").from("school_profile");
  const { data: old } = await profile.select("logo_path").eq("school_id", schoolId).maybeSingle();
  const { error } = await profile.upsert({ school_id: schoolId, logo_path: path, updated_at: new Date().toISOString(), updated_by: by });
  if (error) { await admin.storage.from(LOGO_BUCKET).remove([path]); return { error: error.message }; }
  if (old?.logo_path) await admin.storage.from(LOGO_BUCKET).remove([old.logo_path as string]);
  revalidatePath(`/schools/${schoolId}`);
  revalidatePath("/schools");
  return { ok: "Logo saved." };
}

export async function removeSchoolLogo(_prev: FormState, form: FormData): Promise<FormState> {
  const by = await superAdminId();
  if (!by) return { error: "Not allowed." };
  const schoolId = String(form.get("school_id") ?? "");
  if (!uuid.test(schoolId) || !hasAdminConfig()) return { error: "Unknown school." };
  const admin = createAdminClient();
  const profile = admin.schema("primesecure").from("school_profile");
  const { data: old } = await profile.select("logo_path").eq("school_id", schoolId).maybeSingle();
  if (old?.logo_path) await admin.storage.from(LOGO_BUCKET).remove([old.logo_path as string]);
  const { error } = await profile.update({ logo_path: null, updated_at: new Date().toISOString(), updated_by: by }).eq("school_id", schoolId);
  if (error) return { error: error.message };
  revalidatePath(`/schools/${schoolId}`);
  revalidatePath("/schools");
  return { ok: "Logo removed." };
}

// ---- people -----------------------------------------------------------------------------------

async function deliver(opts: {
  schoolId: string; schoolName: string; profileId: string; role: "school_admin" | "teacher"; name: string; email: string;
  password: string; whatsapp: string; sendEmail: boolean; by: string; okText: string;
}): Promise<InviteState> {
  const invite = staffInvite({ name: opts.name, school: opts.schoolName, role: opts.role, email: opts.email, password: opts.password, loginUrl: `${await origin()}/login` });
  let emailed: "sent" | "failed" | "not_requested" = "not_requested";
  let emailError: string | undefined;
  if (opts.sendEmail) {
    try {
      await sendFromSettings(opts.email, invite.subject, invite.body);
      emailed = "sent";
    } catch (e) {
      emailed = "failed";
      emailError = e instanceof Error ? e.message : "The email could not be sent.";
    }
  }
  await logInvite({
    school_id: opts.schoolId, profile_id: opts.profileId, role: opts.role, sent_by: opts.by,
    channel: opts.sendEmail ? "email" : opts.whatsapp ? "whatsapp" : "copy",
    outcome: emailed === "sent" ? "sent" : emailed === "failed" ? "failed" : "prepared",
  });
  return {
    ok: opts.okText, name: opts.name, email: opts.email, password: opts.password, subject: invite.subject, message: invite.body,
    whatsapp: waLink(opts.whatsapp, invite.body), emailed, emailError,
  };
}

export async function createSchoolStaff(_prev: InviteState, form: FormData): Promise<InviteState> {
  const by = await superAdminId();
  if (!by) return { error: "Only RoboKorda admins add people from here. School admins use the Staff page." };
  if (!hasAdminConfig()) return { error: "Login management is unavailable in this environment." };

  const schoolId = String(form.get("school_id") ?? "");
  const name = String(form.get("full_name") ?? "").trim();
  const email = String(form.get("email") ?? "").trim().toLowerCase();
  const role = String(form.get("role") ?? "");
  const whatsapp = String(form.get("whatsapp") ?? "").trim();
  const sendEmail = form.get("send_email") === "on";
  if (!uuid.test(schoolId)) return { error: "Unknown school." };
  if (!name || name.length > 120) return { error: "Enter their name." };
  if (!EMAIL_RE.test(email)) return { error: "Enter a valid email address." };
  if (role !== "school_admin" && role !== "teacher") return { error: "Choose school administrator or teacher." };
  if (sendEmail && !(await mailStatus()).configured) return { error: "Email sending is not set up yet. Add the sender email in Settings, Email sender, or untick the email box." };

  const db = await createClient();
  const { data: school } = await db.from("schools").select("id, name").eq("id", schoolId).maybeSingle();
  if (!school) return { error: "Unknown school." };

  const admin = createAdminClient();
  const password = tempPassword();
  const { data: created, error } = await admin.auth.admin.createUser({ email, password, email_confirm: true, user_metadata: { full_name: name } });
  if (error || !created.user) {
    return { error: /already/i.test(error?.message ?? "") ? "That email already has an account." : (error?.message ?? "Could not create the login.") };
  }
  const { error: profileError } = await admin.from("profiles").insert({ id: created.user.id, school_id: school.id, role, full_name: name });
  if (profileError) {
    await admin.auth.admin.deleteUser(created.user.id);
    return { error: profileError.message };
  }
  revalidatePath(`/schools/${schoolId}`);
  return deliver({
    schoolId, schoolName: school.name, profileId: created.user.id, role, name, email, password, whatsapp, sendEmail, by,
    okText: `${name} can now sign in.`,
  });
}

/** A new temporary password and a fresh invite for someone already added (lost the first message, or never got it). */
export async function reinviteStaff(_prev: InviteState, form: FormData): Promise<InviteState> {
  const by = await superAdminId();
  if (!by) return { error: "Not allowed." };
  if (!hasAdminConfig()) return { error: "Login management is unavailable in this environment." };
  const id = String(form.get("profile_id") ?? "");
  const whatsapp = String(form.get("whatsapp") ?? "").trim();
  const sendEmail = form.get("send_email") === "on";
  if (!uuid.test(id)) return { error: "Unknown person." };
  if (sendEmail && !(await mailStatus()).configured) return { error: "Email sending is not set up yet. Add the sender email in Settings, Email sender." };

  const db = await createClient();
  const { data: person } = await db.from("profiles").select("id, school_id, role, full_name").eq("id", id).maybeSingle();
  if (!person?.school_id || (person.role !== "school_admin" && person.role !== "teacher")) return { error: "You can only re-invite school admins and teachers." };
  const { data: school } = await db.from("schools").select("name").eq("id", person.school_id).maybeSingle();

  const admin = createAdminClient();
  const { data: user, error: lookup } = await admin.auth.admin.getUserById(id);
  if (lookup || !user.user?.email) return { error: "That person's login could not be found." };
  const password = tempPassword();
  const { error } = await admin.auth.admin.updateUserById(id, { password });
  if (error) return { error: error.message };
  return deliver({
    schoolId: person.school_id, schoolName: school?.name ?? "your school", profileId: id, role: person.role, name: person.full_name ?? "there",
    email: user.user.email, password, whatsapp, sendEmail, by, okText: "New temporary password created.",
  });
}
