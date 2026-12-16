"use server";

import { randomUUID } from "node:crypto";
import { revalidatePath } from "next/cache";
import { canManage, getCurrentSchool, requireStaff } from "@/lib/auth";
import { createClient } from "@/lib/supabase/server";
import { inspectAppPackage } from "@/lib/apk";
import { APK_MAX_BYTES } from "@/lib/upload-limits";
import {
  type AppListing, type CatalogueResult, downloadFdroidApk, fetchFdroidListing, fetchListing, fetchPlayListing,
  iconDataUrl, parseAppLink, searchFdroid, validPackage,
} from "@/lib/app-catalogue";

type Owned = { id: string; title: string; school_id: string | null };
export type LookupResult = { error?: string; listing?: AppListing; inLibrary?: Owned[]; updated?: number };
export type SearchResult = { error?: string; results?: (CatalogueResult & { inLibrary: boolean })[] };
export type ActionResult = { error?: string; ok?: string };

async function managerContext() {
  const staff = await requireStaff(); const school = await getCurrentSchool();
  if (!school || !canManage(staff, school.id)) throw new Error("Administrator access required.");
  return { staff, school, supabase: await createClient() };
}
const failure = (e: unknown) => ({ error: e instanceof Error ? e.message : "Something went wrong. Try again." });

async function libraryItems(supabase: Awaited<ReturnType<typeof createClient>>, schoolId: string, packages: string[]) {
  if (!packages.length) return [] as (Owned & { package_name: string })[];
  const { data, error } = await supabase.from("hub_items").select("id,title,school_id,package_name").eq("kind", "app")
    .in("package_name", packages).or(`school_id.is.null,school_id.eq.${schoolId}`);
  if (error) throw error;
  return (data || []) as (Owned & { package_name: string })[];
}

/** Store details for an app already in the library (icon, description, category, source link). */
async function applyListing(supabase: Awaited<ReturnType<typeof createClient>>, ids: string[], listing: AppListing) {
  if (!ids.length) return 0;
  const icon = await iconDataUrl(listing.iconUrl);
  const { error, count } = await supabase.from("hub_items").update({
    ...(icon ? { icon_data: icon } : {}), description: listing.description, category: listing.category, source_url: listing.url,
  }, { count: "exact" }).in("id", ids);
  if (error) throw error;
  return count ?? ids.length;
}
const editable = (staff: { role: string }, schoolId: string, item: { school_id: string | null }) =>
  item.school_id === schoolId || (item.school_id === null && staff.role === "super_admin");

/** Reads a Google Play or F-Droid link. Apps already in the library get the store details. */
export async function lookupAppLink(link: string): Promise<LookupResult> {
  try {
    const { staff, school, supabase } = await managerContext();
    const parsed = parseAppLink(link);
    if (!parsed) return { error: "Paste a Google Play or F-Droid app link, e.g. https://play.google.com/store/apps/details?id=com.duolingo" };
    const listing = await fetchListing(parsed);
    const inLibrary = await libraryItems(supabase, school.id, [parsed.packageName]);
    const updated = await applyListing(supabase, inLibrary.filter(i => editable(staff, school.id, i)).map(i => i.id), listing);
    if (updated) revalidatePath("/apps");
    return { listing, inLibrary, updated };
  } catch (e) { return failure(e); }
}

export async function searchCatalogue(query: string): Promise<SearchResult> {
  try {
    const { school, supabase } = await managerContext();
    const results = await searchFdroid(query);
    const owned = new Set((await libraryItems(supabase, school.id, results.map(r => r.packageName))).map(i => i.package_name));
    return { results: results.map(r => ({ ...r, inLibrary: owned.has(r.packageName) })) };
  } catch (e) { return failure(e); }
}

/** Downloads an open-source app from F-Droid, checks it and publishes it as approved. */
export async function importFdroidApp(input: { packageName: string; shared: boolean; preinstall: boolean }): Promise<ActionResult> {
  try {
    const { staff, school, supabase } = await managerContext();
    if (!validPackage(input.packageName)) return { error: "Choose an app from the list." };
    if (input.shared && staff.role !== "super_admin") return { error: "Only RoboKorda can publish to the shared library." };
    if ((await libraryItems(supabase, school.id, [input.packageName])).length) return { error: "This app is already in the App Store." };
    const listing = await fetchFdroidListing(input.packageName);
    const bytes = await downloadFdroidApk(listing, APK_MAX_BYTES);
    const apk = await inspectAppPackage(bytes, `${input.packageName}.apk`);
    if (apk.packageName !== input.packageName) return { error: "The downloaded file is a different app. It was not published." };
    const id = randomUUID(), path = `${input.shared ? "shared" : school.id}/${id}/${input.packageName}.apk`;
    const { error: uploadError } = await supabase.storage.from("primesecure-hub").upload(path, bytes, { contentType: apk.mime, upsert: false });
    if (uploadError) return { error: uploadError.message };
    const icon = await iconDataUrl(listing.iconUrl);
    const { error } = await supabase.from("hub_items").insert({
      id, school_id: input.shared ? null : school.id, kind: "app", title: (apk.title || listing.title).slice(0, 160),
      description: listing.description, category: listing.category, storage_path: path, mime_type: apk.mime, size: bytes.length,
      package_name: apk.packageName, preinstall: input.preinstall, version_name: apk.version || listing.versionName,
      icon_data: icon || apk.icon, sha256: apk.sha256, source_url: listing.url,
    });
    if (error) { await supabase.storage.from("primesecure-hub").remove([path]); return { error: error.message }; }
    revalidatePath("/apps");
    return { ok: `${listing.title} is now in the App Store.${input.shared ? " Enable it for the schools that should receive it." : " PrimeBooks see it at their next sync."}` };
  } catch (e) { return failure(e); }
}

/** Refreshes icon, description and category from Google Play (falling back to F-Droid). */
export async function refreshAppDetails(ids: string[]): Promise<ActionResult> {
  try {
    const { staff, school, supabase } = await managerContext();
    const { data, error } = await supabase.from("hub_items").select("id,school_id,package_name,source_url").eq("kind", "app").in("id", ids.slice(0, 40));
    if (error) throw error;
    const items = (data || []).filter(i => i.package_name && editable(staff, school.id, i));
    let done = 0;
    const queue = [...items];
    await Promise.all(Array.from({ length: 4 }, async () => {
      for (let item = queue.shift(); item; item = queue.shift()) {
        const fdroid = String(item.source_url || "").startsWith("https://f-droid.org/");
        const listing = await (fdroid ? fetchFdroidListing(item.package_name) : fetchPlayListing(item.package_name, 8_000))
          .catch(() => fdroid ? null : fetchFdroidListing(item.package_name).catch(() => null));
        if (listing && await applyListing(supabase, [item.id], listing).catch(() => 0)) done++;
      }
    }));
    revalidatePath("/apps");
    return done ? { ok: `Updated store details for ${done} of ${items.length} ${items.length === 1 ? "app" : "apps"}.` }
      : { error: items.length ? "No store listing was found for these apps." : "You can only refresh apps your school owns." };
  } catch (e) { return failure(e); }
}
