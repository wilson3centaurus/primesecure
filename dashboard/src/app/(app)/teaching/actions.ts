"use server";

import { revalidatePath } from "next/cache";
import { canManage, requireStaff } from "@/lib/auth";
import { createClient } from "@/lib/supabase/server";
import { MEDIA_CATEGORIES, youtubeId } from "@/lib/prime-media";
import { LIBRARY_MAX_BYTES } from "@/lib/upload-limits";
import type { FormState } from "@/lib/types";

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const BLOCKED = /\.(apk|apks|xapk|exe|bat|cmd|sh|js|msi)$/i;

/** The signed-in teacher's school and class ids, or an error. */
async function teacher() {
  const staff = await requireStaff();
  if (staff.role !== "teacher" || !staff.schoolId) return { error: "This is for teachers." } as const;
  const db = await createClient();
  const { data } = await db.from("teacher_classes").select("class_id").eq("teacher_id", staff.id);
  const classes = new Set((data ?? []).map((row) => row.class_id as string));
  return { staff, db, school: staff.schoolId, classes } as const;
}
function pickClasses(raw: unknown, allowed: Set<string>): string[] | null {
  const ids = (Array.isArray(raw) ? raw : []).filter((id): id is string => typeof id === "string" && uuid.test(id));
  return ids.length && ids.length <= 60 && ids.every((id) => allowed.has(id)) ? [...new Set(ids)] : null;
}

/** Where a teacher's file goes in storage; the browser uploads there itself. */
export async function prepareTeacherUpload(name: string, size: number): Promise<{ path?: string; id?: string; error?: string }> {
  const t = await teacher();
  if ("error" in t) return { error: t.error };
  if (!t.classes.size) return { error: "Ask your school administrator to give you your classes first." };
  if (!Number.isSafeInteger(size) || size <= 0 || size > LIBRARY_MAX_BYTES) return { error: "Choose a file of 500 MB or less." };
  if (BLOCKED.test(name)) return { error: "Apps and programs can't be shared as notes." };
  const id = crypto.randomUUID();
  const safe = name.normalize("NFKC").replace(/[\\/\u0000-\u001f]/g, "_").slice(-120) || "file";
  return { id, path: `${t.school}/teachers/${t.staff.id}/${id}/${safe}` };
}

/** Publishes an uploaded file to the chosen classes straight away. */
export async function publishTeacherNote(input: { id: string; path: string; title: string; subject: string; description: string; mime: string; size: number; classIds: string[] }): Promise<FormState> {
  const t = await teacher();
  if ("error" in t) return { error: t.error };
  const classIds = pickClasses(input.classIds, t.classes);
  if (!classIds) return { error: "Choose at least one of your classes." };
  if (!uuid.test(input.id) || !input.path.startsWith(`${t.school}/teachers/${t.staff.id}/${input.id}/`) || input.path.includes("..")) return { error: "Invalid upload." };
  const title = input.title.trim(), subject = input.subject.trim();
  if (!title || title.length > 160 || input.description.length > 2000) return { error: "Enter a title of up to 160 characters." };
  if (!subject || subject.length > 100 || /[\\/\u0000-\u001f]/.test(subject)) return { error: "Enter the subject, for example Mathematics." };
  const slash = input.path.lastIndexOf("/");
  const { data: files, error: listError } = await t.db.storage.from("primesecure-hub").list(input.path.slice(0, slash), { search: input.path.slice(slash + 1) });
  const file = files?.find((f) => f.name === input.path.slice(slash + 1));
  if (listError || !file || Number(file.metadata?.size) !== input.size) return { error: "The upload could not be verified. Please try again." };
  const { data: rows } = await t.db.from("school_classes").select("form_level").in("id", classIds);
  const forms = [...new Set((rows ?? []).map((row) => row.form_level as string))];
  const { error } = await t.db.from("hub_items").insert({
    id: input.id, school_id: t.school, kind: "resource", title, description: input.description.trim(),
    form_level: (forms.length === 1 ? forms[0] : "My classes").slice(0, 80), subject: subject.slice(0, 100),
    category: (t.staff.fullName || "Teacher notes").slice(0, 80), storage_path: input.path,
    mime_type: (input.mime || "application/octet-stream").slice(0, 120), size: input.size, published: true,
    uploaded_by: t.staff.id, class_ids: classIds,
  });
  if (error) return { error: error.message };
  revalidatePath("/teaching");
  return { ok: `"${title}" is live for your classes. PrimeBooks receive it at their next sync.` };
}

/** Adds a YouTube video for the chosen classes straight away. */
export async function addTeacherVideo(_prev: FormState, form: FormData): Promise<FormState> {
  const t = await teacher();
  if ("error" in t) return { error: t.error };
  const classIds = pickClasses(form.getAll("class_ids"), t.classes);
  if (!classIds) return { error: "Choose at least one of your classes." };
  const video_id = youtubeId(String(form.get("url") || "")), title = String(form.get("title") || "").trim();
  const channel = String(form.get("channel") || "").trim(), category = String(form.get("category") || "Learning");
  if (!video_id || !title || title.length > 160 || channel.length > 160 || !MEDIA_CATEGORIES.some((c) => c === category)) return { error: "Enter a YouTube link, a title and a category." };
  const { error } = await t.db.from("prime_media_videos").insert({ school_id: t.school, video_id, title, channel, category, uploaded_by: t.staff.id, class_ids: classIds });
  if (error?.code === "23505") return { error: "That video is already in your school's Prime Media collection, so your students can already watch it." };
  if (error) return { error: error.message };
  revalidatePath("/teaching");
  return { ok: `"${title}" is live in Prime Media for your classes.` };
}

/** Deletes one of the teacher's own notes or videos. */
export async function removeTeacherItem(_prev: FormState, form: FormData): Promise<FormState> {
  const t = await teacher();
  if ("error" in t) return { error: t.error };
  const id = String(form.get("id") || ""), kind = String(form.get("kind") || "");
  if (!uuid.test(id)) return { error: "Unknown item." };
  if (kind === "video") {
    const { error } = await t.db.from("prime_media_videos").delete().eq("id", id).eq("uploaded_by", t.staff.id);
    if (error) return { error: error.message };
  } else {
    const { data: item } = await t.db.from("hub_items").select("storage_path").eq("id", id).eq("uploaded_by", t.staff.id).maybeSingle();
    if (!item) return { error: "Only your own notes can be removed here." };
    const { error } = await t.db.from("hub_items").delete().eq("id", id).eq("uploaded_by", t.staff.id);
    if (error) return { error: error.message };
    if (item.storage_path) await t.db.storage.from("primesecure-hub").remove([item.storage_path]);
  }
  revalidatePath("/teaching");
  return { ok: "Removed. PrimeBooks drop it at their next sync." };
}

/** School administrators: which classes a teacher teaches. */
export async function setTeacherClasses(_prev: FormState, form: FormData): Promise<FormState> {
  const staff = await requireStaff();
  const id = String(form.get("teacher_id") || "");
  if (!uuid.test(id)) return { error: "Unknown teacher." };
  const db = await createClient();
  const { data: person } = await db.from("profiles").select("school_id").eq("id", id).maybeSingle();
  if (!person?.school_id || !canManage(staff, person.school_id)) return { error: "School administrator access required." };
  const classIds = form.getAll("class_ids").map(String).filter((value) => uuid.test(value));
  const { data, error } = await db.rpc("staff_set_teacher_classes", { p_teacher: id, p_classes: classIds });
  if (error) return { error: error.message };
  revalidatePath("/staff");
  return { ok: `Saved: ${data ?? classIds.length} class${(data ?? classIds.length) === 1 ? "" : "es"}.` };
}
