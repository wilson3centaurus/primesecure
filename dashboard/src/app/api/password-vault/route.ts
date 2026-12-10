import { NextResponse } from "next/server";
import { storePassword, vaultConfigured } from "@/lib/password-vault";
import { createAdminClient } from "@/lib/supabase/admin";

/**
 * A PrimeBook reports a password the student set in PrimeSecure. Authenticated with the device's
 * own Supabase session; the password is encrypted before it is stored. Private PrimeBooks are refused.
 */
export async function POST(request: Request) {
  if (!vaultConfigured()) return NextResponse.json({ error: "vault_unavailable" }, { status: 503 });
  const token = request.headers.get("authorization")?.replace(/^Bearer\s+/i, "") ?? "";
  if (!token) return NextResponse.json({ error: "unauthorized" }, { status: 401 });
  const admin = createAdminClient();
  const { data: auth } = await admin.auth.getUser(token);
  if (!auth?.user) return NextResponse.json({ error: "unauthorized" }, { status: 401 });
  const { data: device } = await admin.from("devices").select("id").eq("auth_user_id", auth.user.id).maybeSingle();
  if (!device) return NextResponse.json({ error: "not_a_device" }, { status: 403 });
  const { data: profile } = await admin.schema("primesecure").from("device_profiles").select("ownership_mode").eq("device_id", device.id).maybeSingle();
  if (profile?.ownership_mode === "private") return NextResponse.json({ error: "private_device" }, { status: 403 });
  const body = await request.json().catch(() => null);
  const password = typeof body?.password === "string" ? body.password : "";
  if (password.length < 4 || password.length > 64) return NextResponse.json({ error: "invalid_password" }, { status: 400 });
  await storePassword(device.id, password, "student_set", null);
  return NextResponse.json({ ok: true }, { headers: { "Cache-Control": "no-store" } });
}
