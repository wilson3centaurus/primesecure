import "server-only";
import { createCipheriv, createDecipheriv, createHash, randomBytes, timingSafeEqual } from "node:crypto";
import { createAdminClient, hasAdminConfig } from "@/lib/supabase/admin";

// Device passwords are stored AES-256-GCM encrypted. PASSWORD_VAULT_KEY (32 bytes, base64) exists
// only in the Vercel environment, so a database dump or SQL access never exposes a password.
function vaultKey(): Buffer | null {
  const raw = process.env.PASSWORD_VAULT_KEY?.trim();
  if (!raw) return null;
  const key = Buffer.from(raw, "base64");
  return key.length === 32 ? key : null;
}

export function vaultConfigured(): boolean {
  return vaultKey() !== null && hasAdminConfig();
}

/** The device id is bound in as associated data, so a ciphertext cannot be moved to another device. */
export function sealPassword(password: string, deviceId: string): { ciphertext: string; iv: string } {
  const key = vaultKey();
  if (!key) throw new Error("PASSWORD_VAULT_KEY is not set to a 32-byte base64 key");
  const iv = randomBytes(12);
  const cipher = createCipheriv("aes-256-gcm", key, iv).setAAD(Buffer.from(deviceId));
  const sealed = Buffer.concat([cipher.update(password, "utf8"), cipher.final(), cipher.getAuthTag()]);
  return { ciphertext: sealed.toString("base64"), iv: iv.toString("base64") };
}

export function openPassword(ciphertext: string, iv: string, deviceId: string): string {
  const key = vaultKey();
  if (!key) throw new Error("PASSWORD_VAULT_KEY is not set to a 32-byte base64 key");
  const sealed = Buffer.from(ciphertext, "base64");
  const decipher = createDecipheriv("aes-256-gcm", key, Buffer.from(iv, "base64")).setAAD(Buffer.from(deviceId));
  decipher.setAuthTag(sealed.subarray(sealed.length - 16));
  return Buffer.concat([decipher.update(sealed.subarray(0, sealed.length - 16)), decipher.final()]).toString("utf8");
}

/** PASSWORD_REVEAL_SECRET (Vercel only): the third factor for revealing a password. */
export function revealSecretMatches(typed: string): boolean {
  const expected = process.env.PASSWORD_REVEAL_SECRET?.trim();
  if (!expected || expected.length < 16) return false;
  const a = createHash("sha256").update(typed).digest();
  const b = createHash("sha256").update(expected).digest();
  return timingSafeEqual(a, b);
}

export async function storePassword(deviceId: string, password: string, source: "dashboard_reset" | "student_set", setBy: string | null) {
  const { ciphertext, iv } = sealPassword(password, deviceId);
  const { error } = await createAdminClient().schema("primesecure").from("password_vault").upsert({
    device_id: deviceId, ciphertext, iv, key_version: 1, source, set_by: setBy, updated_at: new Date().toISOString(),
  });
  if (error) throw new Error(error.message);
}
