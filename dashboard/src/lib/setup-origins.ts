import "server-only";
import { createAdminClient } from "@/lib/supabase/admin";

/**
 * Device id -> school whose setup code activated it. first_boot_sessions is service-role only,
 * so callers must have checked the user is a super admin. Ids go in batches to keep URLs short.
 */
export async function setupOrigins(ids: string[]) {
  const admin = createAdminClient();
  const batches: string[][] = [];
  for (let i = 0; i < ids.length; i += 100) batches.push(ids.slice(i, i + 100));
  const results = await Promise.all(batches.map((batch) => admin.from("first_boot_sessions").select("device_id,school_id,created_at")
    .in("device_id", batch).eq("status", "activated").order("created_at", { ascending: true })));
  const origins = new Map<string, string>();
  for (const { data } of results) for (const row of data ?? []) if (!origins.has(row.device_id as string)) origins.set(row.device_id as string, row.school_id as string);
  return origins;
}
