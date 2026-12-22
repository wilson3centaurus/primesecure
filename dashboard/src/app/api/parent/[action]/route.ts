import { NextResponse } from "next/server";
import { createAdminClient, hasAdminConfig } from "@/lib/supabase/admin";
import { formatInviteCode } from "@/lib/prime-parent";

/**
 * The PrimeParent app's API. Parents have no Supabase login (the shared auth server's
 * "authenticated" role reaches other projects' data), so the app sends its own session token
 * and this route calls the primesecure.parent_* functions with the service role. Those
 * functions check the token and answer only for that parent's own children.
 *
 *   POST /api/parent/redeem    {code, id_last4, label}          → {token, student_name}
 *   POST /api/parent/home      (Bearer token)                    → {account, children, server_time}
 *   POST /api/parent/locate    (Bearer token) {device_id}        → {ok, locates_left}
 *   POST /api/parent/sign-out  (Bearer token)                    → {ok}
 */
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const token = /^[0-9a-f]{64}$/;
const noStore = { "Cache-Control": "no-store" };

function reply(body: unknown, status = 200) {
  return NextResponse.json(body, { status, headers: noStore });
}

/** Maps the functions' {"error": ...} answers to HTTP statuses the app can act on. */
function fromResult(data: unknown) {
  const r = (data ?? {}) as { error?: string };
  if (!r.error) return reply(data);
  const status = r.error === "signed_out" ? 401 : r.error === "limit" ? 429 : r.error === "not_linked" ? 403 : 400;
  return reply(data, status);
}

export async function POST(request: Request, { params }: { params: Promise<{ action: string }> }) {
  if (!hasAdminConfig()) return reply({ error: "unavailable" }, 503);
  const { action } = await params;
  const bearer = request.headers.get("authorization")?.replace(/^Bearer\s+/i, "") ?? "";
  const body = (await request.json().catch(() => ({}))) as Record<string, unknown>;
  const db = createAdminClient().schema("primesecure");

  if (action === "redeem") {
    const code = formatInviteCode(String(body.code ?? ""));
    const last4 = String(body.id_last4 ?? "").toUpperCase().replace(/[^A-Z0-9]/g, "");
    if (!code) return reply({ error: "invalid_code" }, 400);
    if (last4.length !== 4) return reply({ error: "id_mismatch" }, 400);
    const { data, error } = await db.rpc("parent_redeem", {
      p_code: code,
      p_id_last4: last4,
      p_label: String(body.label ?? "").slice(0, 80),
      p_current_token: token.test(bearer) ? bearer : null,
    });
    if (error) return reply({ error: "unavailable" }, 503);
    return fromResult(data);
  }

  if (!token.test(bearer)) return reply({ error: "signed_out" }, 401);

  if (action === "home") {
    const { data, error } = await db.rpc("parent_home", { p_token: bearer });
    if (error) return reply({ error: "unavailable" }, 503);
    return fromResult(data);
  }
  if (action === "locate") {
    const device = String(body.device_id ?? "");
    if (!uuid.test(device)) return reply({ error: "not_linked" }, 403);
    const { data, error } = await db.rpc("parent_locate", { p_token: bearer, p_device: device });
    if (error) return reply({ error: "unavailable" }, 503);
    return fromResult(data);
  }
  if (action === "sign-out") {
    const { error } = await db.rpc("parent_sign_out", { p_token: bearer });
    if (error) return reply({ error: "unavailable" }, 503);
    return reply({ ok: true });
  }
  return reply({ error: "not_found" }, 404);
}
