import "server-only";
import { createHash } from "node:crypto";
import { SUPABASE_URL } from "@/lib/env";
import { createAdminClient } from "@/lib/supabase/admin";

// The three Prime phone apps are hosted in the public Storage bucket `primesecure-apps`
// (see apps/publish-android.ps1). Phones read <App>.json to find the newest version.
//
//   <App>.json                       what phones read: the version everyone should be on
//   <App>-<ver>-b<build>.json        one per published version (kept so we can roll back)
//   <App>-<ver>-b<build>-arm64.apk   the files themselves; never overwritten
//   <App>.apk / <App>-older-phones.apk   fixed links for WhatsApp; always the current version
//
// No database tables: Storage is the source of truth, so a publish can never half-succeed
// into a state phones disagree with.

export const APP_NAMES = ["PrimeAdmin", "PrimeFind", "PrimeParent"] as const;
export type AppName = (typeof APP_NAMES)[number];

export const BUCKET = "primesecure-apps";
export const APK_TYPE = "application/vnd.android.package-archive";

export type AbiFile = { url: string; versioned_url: string; sha256: string };
export type Manifest = {
  app: string;
  version: string;
  build_number: number;
  notes: string;
  published_at: string;
  arm64: AbiFile;
  arm32: AbiFile;
};

export const isAppName = (v: unknown): v is AppName => APP_NAMES.includes(v as AppName);
export const isVersion = (v: string) => /^\d{1,3}\.\d{1,3}\.\d{1,3}$/.test(v);

export const publicUrl = (name: string) => `${SUPABASE_URL}/storage/v1/object/public/${BUCKET}/${name}`;
export const tag = (version: string, build: number) => `${version}-b${build}`;
export const apkName = (app: AppName, version: string, build: number, abi: "arm64" | "arm32") =>
  `${app}-${tag(version, build)}-${abi}.apk`;
export const manifestName = (app: AppName, version: string, build: number) => `${app}-${tag(version, build)}.json`;
export const fixedApk = (app: AppName, abi: "arm64" | "arm32") => (abi === "arm64" ? `${app}.apk` : `${app}-older-phones.apk`);

/** The pubspec/old publish script wrote "1.0.0+1" into `version`; newer manifests carry build_number. */
export function normalise(app: AppName, raw: unknown): Manifest | null {
  if (!raw || typeof raw !== "object") return null;
  const m = raw as Record<string, unknown>;
  const v = typeof m.version === "string" ? m.version : "";
  const plus = v.indexOf("+");
  const build = typeof m.build_number === "number" ? m.build_number : Number(plus < 0 ? NaN : v.slice(plus + 1));
  const arm64 = m.arm64 as AbiFile | undefined;
  const arm32 = m.arm32 as AbiFile | undefined;
  if (!Number.isInteger(build) || !arm64?.sha256 || !arm32?.sha256) return null;
  return {
    app,
    version: plus < 0 ? v : v.slice(0, plus),
    build_number: build,
    notes: typeof m.notes === "string" ? m.notes : "",
    published_at: typeof m.published_at === "string" ? m.published_at : "",
    arm64,
    arm32,
  };
}

async function readJson(name: string): Promise<unknown> {
  const res = await fetch(`${publicUrl(name)}?t=${Date.now()}`, { cache: "no-store" });
  return res.ok ? res.json().catch(() => null) : null;
}

export type AppStatus = { app: AppName; current: Manifest | null; versions: Manifest[] };

export async function loadStatus(): Promise<AppStatus[]> {
  const admin = createAdminClient();
  const { data: files } = await admin.storage.from(BUCKET).list("", { limit: 1000 });
  const names = new Set((files ?? []).map((f) => f.name));
  return Promise.all(
    APP_NAMES.map(async (app) => {
      const current = names.has(`${app}.json`) ? normalise(app, await readJson(`${app}.json`)) : null;
      const perVersion = [...names].filter((n) => new RegExp(`^${app}-\\d+\\.\\d+\\.\\d+-b\\d+\\.json$`).test(n));
      const found = (await Promise.all(perVersion.map(async (n) => normalise(app, await readJson(n))))).filter(
        (m): m is Manifest => m !== null,
      );
      // Releases made before this page existed only have the current manifest.
      if (current && !found.some((m) => m.build_number === current.build_number)) found.push(current);
      found.sort((a, b) => b.build_number - a.build_number);
      return { app, current, versions: found };
    }),
  );
}

export async function signedUploads(app: AppName, version: string, build: number) {
  const admin = createAdminClient();
  const out: Record<"arm64" | "arm32", { path: string; token: string }> = {} as never;
  for (const abi of ["arm64", "arm32"] as const) {
    const path = apkName(app, version, build, abi);
    const { data, error } = await admin.storage.from(BUCKET).createSignedUploadUrl(path, { upsert: true });
    if (error || !data) throw new Error(error?.message ?? "Could not prepare the upload.");
    out[abi] = { path, token: data.token };
  }
  return out;
}

async function sha256Of(name: string): Promise<string | null> {
  const res = await fetch(`${publicUrl(name)}?t=${Date.now()}`, { cache: "no-store" });
  if (!res.ok) return null;
  return createHash("sha256").update(Buffer.from(await res.arrayBuffer())).digest("hex");
}

async function putJson(name: string, body: unknown) {
  const { error } = await createAdminClient()
    .storage.from(BUCKET)
    .upload(name, new Blob([JSON.stringify(body, null, 2)], { type: "application/json" }), {
      contentType: "application/json",
      cacheControl: "60",
      upsert: true,
    });
  if (error) throw new Error(`Could not write ${name}: ${error.message}`);
}

/** Points the fixed links and <App>.json at an already-uploaded version. */
export async function makeCurrent(m: Manifest) {
  const app = m.app as AppName;
  const storage = createAdminClient().storage.from(BUCKET);
  for (const abi of ["arm64", "arm32"] as const) {
    const fixed = fixedApk(app, abi);
    await storage.remove([fixed]);
    const { error } = await storage.copy(apkName(app, m.version, m.build_number, abi), fixed);
    if (error) throw new Error(`Could not update ${fixed}: ${error.message}`);
  }
  const link = (abi: "arm64" | "arm32"): AbiFile => ({
    url: publicUrl(fixedApk(app, abi)),
    versioned_url: publicUrl(apkName(app, m.version, m.build_number, abi)),
    sha256: m[abi].sha256,
  });
  // Written last: phones only see the new version once every file it points at is in place.
  await putJson(`${app}.json`, { ...m, arm64: link("arm64"), arm32: link("arm32") });
}

export async function publish(input: {
  app: AppName; version: string; build: number; notes: string; arm64Sha: string; arm32Sha: string;
}) {
  const { app, version, build } = input;
  // Re-hash what actually landed in Storage; never trust a checksum from the browser alone.
  const [a64, a32] = await Promise.all([
    sha256Of(apkName(app, version, build, "arm64")),
    sha256Of(apkName(app, version, build, "arm32")),
  ]);
  if (!a64 || !a32) throw new Error("One of the APKs did not upload. Try again.");
  if (a64 !== input.arm64Sha || a32 !== input.arm32Sha) throw new Error("An upload was damaged on the way. Try again.");
  const manifest: Manifest = {
    app, version, build_number: build, notes: input.notes, published_at: new Date().toISOString(),
    arm64: { url: "", versioned_url: "", sha256: a64 },
    arm32: { url: "", versioned_url: "", sha256: a32 },
  };
  await makeCurrent(manifest);
  const stored = normalise(app, await readJson(`${app}.json`));
  if (!stored) throw new Error("Published, but the manifest could not be read back. Check the app links.");
  await putJson(manifestName(app, version, build), stored);
}

export async function removeVersion(m: Manifest) {
  const app = m.app as AppName;
  const { error } = await createAdminClient()
    .storage.from(BUCKET)
    .remove([apkName(app, m.version, m.build_number, "arm64"), apkName(app, m.version, m.build_number, "arm32"), manifestName(app, m.version, m.build_number)]);
  if (error) throw new Error(error.message);
}
