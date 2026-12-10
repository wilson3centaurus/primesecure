"use server";

import { createClient as createPlainClient } from "@supabase/supabase-js";
import { requireStaff } from "@/lib/auth";
import { SUPABASE_ANON_KEY, SUPABASE_URL } from "@/lib/env";
import { openPassword, revealSecretMatches, vaultConfigured } from "@/lib/password-vault";
import { createAdminClient } from "@/lib/supabase/admin";
import { createClient } from "@/lib/supabase/server";

export type RevealState = { error?: string; password?: string; until?: number } | undefined;
export type AuthenticatorState = { error?: string; qr?: string; secret?: string; factorId?: string; ready?: boolean } | undefined;
export type UnlockState = { error?: string; code?: string; challenge?: string } | undefined;

const REVEALS_PER_HOUR = 5;

/**
 * RoboKorda only. Needs all three: the admin's own password, a code from their authenticator app
 * (Supabase MFA) and PASSWORD_REVEAL_SECRET. Every attempt is logged in primesecure.password_reveals.
 */
export async function revealDevicePassword(_: RevealState, form: FormData): Promise<RevealState> {
  const staff = await requireStaff();
  if (staff.role !== "super_admin") return { error: "Only RoboKorda can reveal stored passwords." };
  if (!vaultConfigured()) return { error: "The password vault is not configured on this server." };
  const deviceId = String(form.get("device_id") ?? "");
  const admin = createAdminClient();
  const log = (outcome: "revealed" | "denied", reason: string | null) =>
    admin.schema("primesecure").from("password_reveals").insert({ device_id: deviceId, revealed_by: staff.id, outcome, reason });

  const since = new Date(Date.now() - 3600_000).toISOString();
  const { count } = await admin.schema("primesecure").from("password_reveals").select("id", { count: "exact", head: true })
    .eq("revealed_by", staff.id).gte("created_at", since);
  if ((count ?? 0) >= REVEALS_PER_HOUR) return { error: "Too many reveal attempts this hour. Try again later." };

  const check = createPlainClient(SUPABASE_URL, SUPABASE_ANON_KEY, { auth: { persistSession: false, autoRefreshToken: false } });
  const { error: passwordError } = await check.auth.signInWithPassword({ email: staff.email, password: String(form.get("admin_password") ?? "") });
  if (passwordError) { await log("denied", "admin_password"); return { error: "Your password, authenticator code or the reveal secret is wrong." }; }
  await check.auth.signOut({ scope: "local" }).catch(() => undefined);

  const supabase = await createClient();
  const { data: factors } = await supabase.auth.mfa.listFactors();
  const totp = factors?.totp?.find((factor) => factor.status === "verified");
  if (!totp) return { error: "Set up your authenticator app first (below)." };
  const { error: otpError } = await supabase.auth.mfa.challengeAndVerify({ factorId: totp.id, code: String(form.get("otp") ?? "").replace(/\s/g, "") });
  if (otpError) { await log("denied", "otp"); return { error: "Your password, authenticator code or the reveal secret is wrong." }; }

  if (!revealSecretMatches(String(form.get("reveal_secret") ?? ""))) {
    await log("denied", "reveal_secret");
    return { error: "Your password, authenticator code or the reveal secret is wrong." };
  }

  const { data: row } = await admin.schema("primesecure").from("password_vault").select("ciphertext,iv").eq("device_id", deviceId).maybeSingle();
  if (!row) { await log("denied", "nothing_stored"); return { error: "No password is stored for this PrimeBook yet." }; }
  let password: string;
  try { password = openPassword(row.ciphertext, row.iv, deviceId); }
  catch { await log("denied", "decrypt_failed"); return { error: "The stored password could not be decrypted (vault key changed?)." }; }
  await log("revealed", null);
  return { password, until: Date.now() + 60_000 };
}

export async function startAuthenticator(): Promise<AuthenticatorState> {
  const staff = await requireStaff();
  if (staff.role !== "super_admin") return { error: "Only RoboKorda staff need an authenticator here." };
  const supabase = await createClient();
  const { data, error } = await supabase.auth.mfa.enroll({ factorType: "totp", friendlyName: `PrimeSecure ${new Date().toISOString().slice(0, 10)}` });
  if (error || !data) return { error: error?.message ?? "Could not start authenticator setup." };
  return { qr: data.totp.qr_code, secret: data.totp.secret, factorId: data.id };
}

export async function confirmAuthenticator(_: AuthenticatorState, form: FormData): Promise<AuthenticatorState> {
  await requireStaff();
  const supabase = await createClient();
  const factorId = String(form.get("factor_id") ?? "");
  const { error } = await supabase.auth.mfa.challengeAndVerify({ factorId, code: String(form.get("otp") ?? "").replace(/\s/g, "") });
  if (error) return { error: "That code did not match. Check the time on your phone and try again.", factorId };
  return { ready: true };
}

/** School admins: the 8-digit answer to a PrimeBook's offline unlock challenge. */
export async function issueOfflineUnlock(_: UnlockState, form: FormData): Promise<UnlockState> {
  await requireStaff();
  const challenge = String(form.get("challenge") ?? "").replace(/\s/g, "");
  const supabase = await createClient();
  const { data, error } = await supabase.schema("primesecure").rpc("staff_offline_unlock_code", {
    p_device: String(form.get("device_id") ?? ""), p_challenge: challenge,
  });
  if (error) return { error: error.message };
  return { code: String(data), challenge };
}
