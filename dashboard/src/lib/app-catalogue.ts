// Store listings for the school App Store.
//
// Google Play is used only for the public listing (name, icon, description, category,
// developer, rating, screenshots). PrimeBooks have no Play Store, so Play apps still need
// their APK uploaded once; the upload is matched to the listing by package name.
// F-Droid apps are open source and published with direct HTTPS downloads, so they can be
// imported fully automatically.
//
// Every request goes to a fixed allow-list of hosts and never follows a redirect elsewhere.

export type AppSource = "play" | "fdroid";
export type AppListing = {
  source: AppSource; packageName: string; title: string; description: string; category: string;
  developer: string; rating: number | null; iconUrl: string | null; screenshots: string[]; url: string;
  apkUrl?: string; versionName?: string;
};
export type CatalogueResult = { packageName: string; title: string; summary: string; iconUrl: string | null; url: string };

const PACKAGE = /^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$/;
const HOSTS = new Set(["play.google.com", "play-lh.googleusercontent.com", "f-droid.org", "search.f-droid.org", "ftp.fau.de"]);

export function validPackage(name: string) { return name.length <= 200 && PACKAGE.test(name); }

/** A Play or F-Droid link (or a bare package name, treated as Play) to a source and package. */
export function parseAppLink(input: string): { source: AppSource; packageName: string } | null {
  const text = input.trim();
  if (validPackage(text)) return { source: "play", packageName: text };
  let url: URL;
  try { url = new URL(text); } catch { return null; }
  if (url.protocol !== "https:") return null;
  if (url.hostname === "play.google.com" && url.pathname.startsWith("/store/apps/details")) {
    const id = url.searchParams.get("id") || "";
    return validPackage(id) ? { source: "play", packageName: id } : null;
  }
  if (url.hostname === "f-droid.org") {
    const match = url.pathname.match(/^\/(?:[a-z]{2}(?:[-_][A-Za-z]+)?\/)?packages\/([^/]+)\/?$/);
    return match && validPackage(match[1]) ? { source: "fdroid", packageName: match[1] } : null;
  }
  return null;
}

const decode = (s: string) => s.replace(/&amp;/g, "&").replace(/&quot;/g, '"').replace(/&#39;|&#x27;/g, "'").replace(/&lt;/g, "<").replace(/&gt;/g, ">");
const meta = (html: string, property: string) => {
  const m = html.match(new RegExp(`<meta[^>]+(?:property|name)="${property}"[^>]+content="([^"]*)"`, "i"));
  return m ? decode(m[1]) : "";
};
export const prettyCategory = (value: string) =>
  value.replace(/^GAME_/, "").split("_").filter(Boolean).map(w => w[0] + w.slice(1).toLowerCase()).join(" ").replace(/\bAnd\b/g, "&") || "Apps";

/** Parses a public Play listing page. */
export function parsePlayListing(packageName: string, html: string): AppListing | null {
  let ld: Record<string, unknown> | null = null;
  for (const block of html.matchAll(/<script type="application\/ld\+json"[^>]*>([\s\S]*?)<\/script>/g)) {
    try { const value = JSON.parse(block[1]); if (value?.["@type"] === "SoftwareApplication") { ld = value; break; } } catch { /* next block */ }
  }
  const title = String(ld?.name || meta(html, "og:title").replace(/ - Apps on Google Play$/, "")).trim();
  if (!title) return null;
  const author = ld?.author as { name?: string } | undefined;
  const rating = Number((ld?.aggregateRating as { ratingValue?: string } | undefined)?.ratingValue);
  const icon = String(ld?.image || meta(html, "og:image") || "");
  const screenshots = [...new Set([...html.matchAll(/https:\/\/play-lh\.googleusercontent\.com\/([A-Za-z0-9_-]{20,})=w526-h296/g)].map(m => m[1]))]
    .slice(0, 6).map(id => `https://play-lh.googleusercontent.com/${id}=w526-h296`);
  return {
    source: "play", packageName, title: title.slice(0, 160),
    description: decode(String(ld?.description || meta(html, "description"))).replace(/\s+\n/g, "\n").trim().slice(0, 2000),
    category: prettyCategory(String(ld?.applicationCategory || "")), developer: String(author?.name || "").slice(0, 120),
    rating: Number.isFinite(rating) && rating > 0 ? Math.round(rating * 10) / 10 : null,
    iconUrl: icon.startsWith("https://play-lh.googleusercontent.com/") ? icon.replace(/=[^/=]*$/, "") + "=s256" : null,
    screenshots, url: `https://play.google.com/store/apps/details?id=${packageName}`,
  };
}

/** Parses an F-Droid package page plus its version API answer. */
export function parseFdroidListing(packageName: string, html: string, versions: { suggestedVersionCode?: number; packages?: { versionName: string; versionCode: number }[] }): AppListing | null {
  const title = meta(html, "og:title").replace(/ \| F-Droid.*$/, "").trim();
  const code = versions.suggestedVersionCode;
  if (!title || !Number.isSafeInteger(code)) return null;
  const description = (html.match(/<div class="package-description"[^>]*>([\s\S]*?)<\/div>/)?.[1] || meta(html, "og:description"))
    .replace(/<br\s*\/?>/g, "\n").replace(/<\/p>\s*<p>/g, "\n\n").replace(/<[^>]+>/g, "").trim();
  const icon = meta(html, "og:image");
  const screenshots = [...new Set([...html.matchAll(/https:\/\/f-droid\.org\/repo\/[^"'\s]+\/phoneScreenshots\/[^"'\s]+\.(?:png|jpg|jpeg|webp)/g)].map(m => m[0]))].slice(0, 6);
  return {
    source: "fdroid", packageName, title: title.slice(0, 160), description: decode(description).slice(0, 2000),
    category: "Open source", developer: "", rating: null,
    iconUrl: icon.startsWith("https://f-droid.org/") ? icon : null, screenshots,
    url: `https://f-droid.org/packages/${packageName}/`,
    apkUrl: `https://f-droid.org/repo/${packageName}_${code}.apk`,
    versionName: versions.packages?.find(p => p.versionCode === code)?.versionName,
  };
}

async function get(url: string, init: { timeout?: number; accept?: string } = {}) {
  const target = new URL(url);
  if (target.protocol !== "https:" || !HOSTS.has(target.hostname)) throw new Error("That address is not an approved app store.");
  const response = await fetch(target, {
    redirect: "manual", cache: "no-store", signal: AbortSignal.timeout(init.timeout ?? 10_000),
    headers: { "User-Agent": "Mozilla/5.0 (Linux; Android 13) PrimeSecureCatalogue/1.0", "Accept-Language": "en", Accept: init.accept ?? "*/*" },
  });
  if (response.status === 404) throw new Error("That app was not found in the store.");
  if (!response.ok) throw new Error(`The store answered ${response.status}. Try again shortly.`);
  return response;
}

export async function fetchPlayListing(packageName: string, timeout = 10_000) {
  if (!validPackage(packageName)) throw new Error("Enter a valid Google Play link.");
  const html = await (await get(`https://play.google.com/store/apps/details?id=${packageName}&hl=en&gl=US`, { timeout })).text();
  const listing = parsePlayListing(packageName, html);
  if (!listing) throw new Error("Google Play did not return details for that app.");
  return listing;
}

export async function fetchFdroidListing(packageName: string) {
  if (!validPackage(packageName)) throw new Error("Enter a valid F-Droid link.");
  const [page, versions] = await Promise.all([
    get(`https://f-droid.org/en/packages/${packageName}/`).then(r => r.text()),
    get(`https://f-droid.org/api/v1/packages/${packageName}`, { accept: "application/json" }).then(r => r.json()),
  ]);
  const listing = parseFdroidListing(packageName, page, versions);
  if (!listing) throw new Error("F-Droid did not return a downloadable version of that app.");
  return listing;
}

export async function fetchListing(link: { source: AppSource; packageName: string }) {
  return link.source === "fdroid" ? fetchFdroidListing(link.packageName) : fetchPlayListing(link.packageName);
}

export async function searchFdroid(query: string): Promise<CatalogueResult[]> {
  const q = query.trim().slice(0, 80);
  if (q.length < 2) return [];
  const data = await (await get(`https://search.f-droid.org/api/search_apps?q=${encodeURIComponent(q)}`, { accept: "application/json" })).json();
  return (Array.isArray(data?.apps) ? data.apps : []).flatMap((app: { name?: string; summary?: string; icon?: string; url?: string }) => {
    const link = parseAppLink(String(app.url || ""));
    if (!link) return [];
    const icon = String(app.icon || "");
    return [{ packageName: link.packageName, title: String(app.name || link.packageName).slice(0, 160), summary: String(app.summary || "").slice(0, 300),
      iconUrl: /^https:\/\/(f-droid\.org|ftp\.fau\.de)\//.test(icon) ? icon : null, url: `https://f-droid.org/packages/${link.packageName}/` }];
  }).slice(0, 24);
}

/** Downloads an icon from an approved host as a data URL small enough for hub_items.icon_data. */
export async function iconDataUrl(url: string | null) {
  if (!url) return null;
  try {
    const response = await get(url, { timeout: 8_000, accept: "image/*" });
    const type = (response.headers.get("content-type") || "").split(";")[0];
    if (!["image/png", "image/webp", "image/jpeg"].includes(type)) return null;
    const bytes = Buffer.from(await response.arrayBuffer());
    return bytes.length && bytes.length <= 200_000 ? `data:${type};base64,${bytes.toString("base64")}` : null;
  } catch { return null; }
}

/** Downloads an F-Droid APK, refusing anything over the limit. */
export async function downloadFdroidApk(listing: AppListing, maxBytes: number) {
  if (listing.source !== "fdroid" || !listing.apkUrl) throw new Error("Only F-Droid apps can be imported automatically.");
  const response = await get(listing.apkUrl, { timeout: 90_000, accept: "application/vnd.android.package-archive" });
  const declared = Number(response.headers.get("content-length") || 0);
  if (declared > maxBytes) throw new Error("That app is larger than the 500 MB limit.");
  const reader = response.body?.getReader();
  if (!reader) throw new Error("F-Droid did not send the app.");
  const chunks: Uint8Array[] = []; let total = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    total += value.length;
    if (total > maxBytes) { await reader.cancel(); throw new Error("That app is larger than the 500 MB limit."); }
    chunks.push(value);
  }
  return Buffer.concat(chunks);
}
