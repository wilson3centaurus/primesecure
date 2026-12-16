import { createHash } from "node:crypto";
import { requireStaff } from "@/lib/auth";
import { createClient } from "@/lib/supabase/server";

const TYPES = new Set(["image/png", "image/webp", "image/jpeg", "image/gif"]);

/**
 * One App Store icon as an image. The library page used to inline every icon as a base64
 * data URL, which made each page several megabytes and cut icons off near the response
 * limit. Icons are now separate, revalidated requests (a 304 when unchanged).
 */
export async function GET(request: Request, { params }: { params: Promise<{ id: string }> }) {
  await requireStaff();
  const { id } = await params;
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(id)) return new Response(null, { status: 404 });
  const db = await createClient();
  const { data } = await db.from("hub_items").select("icon_data").eq("id", id).eq("kind", "app").maybeSingle();
  const match = /^data:([a-z/+.-]+);base64,([A-Za-z0-9+/=]+)$/.exec(String(data?.icon_data || ""));
  if (!match || !TYPES.has(match[1])) return new Response(null, { status: 404, headers: { "Cache-Control": "private, no-store" } });
  const etag = `"${createHash("sha1").update(match[2]).digest("base64url")}"`;
  const headers = { "Cache-Control": "private, max-age=300, stale-while-revalidate=86400", ETag: etag, "X-Content-Type-Options": "nosniff" };
  if (request.headers.get("if-none-match") === etag) return new Response(null, { status: 304, headers });
  return new Response(Buffer.from(match[2], "base64"), { headers: { ...headers, "Content-Type": match[1] } });
}
