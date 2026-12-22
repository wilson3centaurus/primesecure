"use server";

import { revalidatePath } from "next/cache";
import { requireStaff } from "@/lib/auth";
import {
  isAppName, isVersion, loadStatus, makeCurrent, publish, removeVersion, signedUploads, type AppName,
} from "@/lib/app-releases";
import type { FormState } from "@/lib/types";

async function allowed() {
  return (await requireStaff()).role === "super_admin";
}

const fail = (e: unknown): { error: string } => ({ error: e instanceof Error ? e.message : "Something went wrong." });

export type UploadPlan = { error: string } | { arm64: { path: string; token: string }; arm32: { path: string; token: string } };

/** Step 1: signed upload slots, so the APKs go from the browser straight to Storage. */
export async function planUpload(input: { app: string; version: string; build: number }): Promise<UploadPlan> {
  if (!(await allowed())) return { error: "Only RoboKorda admins publish app updates." };
  if (!isAppName(input.app)) return { error: "Choose an app." };
  if (!isVersion(input.version)) return { error: "Version looks like 1.0.1." };
  if (!Number.isInteger(input.build) || input.build < 1 || input.build > 99999) return { error: "Enter the build number (the number after the + in pubspec)." };
  try {
    const status = (await loadStatus()).find((s) => s.app === input.app);
    const newest = status?.versions[0]?.build_number ?? 0;
    if (input.build <= newest) return { error: `Build ${newest} is already published. Phones only update to a bigger build number; use ${newest + 1} or more.` };
    return await signedUploads(input.app, input.version, input.build);
  } catch (e) {
    return fail(e);
  }
}

/** Step 2: after both uploads, verify them and make this the version phones are offered. */
export async function publishRelease(input: {
  app: string; version: string; build: number; notes: string; arm64Sha: string; arm32Sha: string;
}): Promise<FormState> {
  if (!(await allowed())) return { error: "Only RoboKorda admins publish app updates." };
  if (!isAppName(input.app) || !isVersion(input.version) || !Number.isInteger(input.build)) return { error: "Check the app, version and build." };
  if (!/^[0-9a-f]{64}$/.test(input.arm64Sha) || !/^[0-9a-f]{64}$/.test(input.arm32Sha)) return { error: "Upload the APKs again." };
  try {
    await publish({ ...input, app: input.app as AppName, notes: input.notes.trim().slice(0, 500) });
  } catch (e) {
    return fail(e);
  }
  revalidatePath("/app-updates");
  return { ok: `Published ${input.app} ${input.version}. Phones are offered it the next time they open the app (within about six hours).` };
}

export async function setCurrentRelease(_prev: FormState, formData: FormData): Promise<FormState> {
  if (!(await allowed())) return { error: "Not allowed." };
  const app = String(formData.get("app") ?? "");
  const build = Number(formData.get("build"));
  if (!isAppName(app)) return { error: "Unknown app." };
  try {
    const m = (await loadStatus()).find((s) => s.app === app)?.versions.find((v) => v.build_number === build);
    if (!m) return { error: "That version no longer exists." };
    await makeCurrent(m);
  } catch (e) {
    return fail(e);
  }
  revalidatePath("/app-updates");
  return { ok: "Download links now point to this version. Phones already on a newer build keep it (Android never installs an older build over a newer one)." };
}

export async function deleteRelease(_prev: FormState, formData: FormData): Promise<FormState> {
  if (!(await allowed())) return { error: "Not allowed." };
  const app = String(formData.get("app") ?? "");
  const build = Number(formData.get("build"));
  if (!isAppName(app)) return { error: "Unknown app." };
  try {
    const s = (await loadStatus()).find((x) => x.app === app);
    const m = s?.versions.find((v) => v.build_number === build);
    if (!m) return { error: "That version no longer exists." };
    if (s?.current?.build_number === build) return { error: "That is the current version. Make another one current first." };
    await removeVersion(m);
  } catch (e) {
    return fail(e);
  }
  revalidatePath("/app-updates");
  return { ok: "Deleted." };
}
