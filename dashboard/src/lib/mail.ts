import "server-only";
import { createAdminClient, hasAdminConfig } from "@/lib/supabase/admin";
import { openPassword, sealPassword, vaultConfigured } from "@/lib/password-vault";
import { EMAIL_RE, sendMail } from "@/lib/smtp";

// The mailbox that sends invite emails. The app password is sealed with the same AES-256-GCM key as the
// device password vault (PASSWORD_VAULT_KEY, Vercel only), bound to this purpose so it cannot be swapped
// for another sealed value. It never leaves the server and is never shown again after saving.
const PURPOSE = "mail-sender";

export type MailStatus = {
  available: boolean; // the server has what it needs to store a password
  configured: boolean;
  sender_email?: string;
  sender_name?: string;
  smtp_host?: string;
  updated_at?: string;
};

type Row = { sender_email: string; sender_name: string; smtp_host: string; smtp_port: number; password_ciphertext: string; password_iv: string; updated_at: string };

async function row(): Promise<Row | null> {
  const { data } = await createAdminClient().schema("primesecure").from("mail_settings").select("*").eq("id", true).maybeSingle();
  return (data as Row | null) ?? null;
}

export async function mailStatus(): Promise<MailStatus> {
  const available = vaultConfigured();
  if (!hasAdminConfig()) return { available: false, configured: false };
  const r = await row();
  return r
    ? { available, configured: true, sender_email: r.sender_email, sender_name: r.sender_name, smtp_host: r.smtp_host, updated_at: r.updated_at }
    : { available, configured: false };
}

export async function saveMailSettings(input: { email: string; name: string; host: string; password: string }, by: string): Promise<string | null> {
  if (!vaultConfigured()) return "The server's encryption key is not set up, so a password cannot be stored safely.";
  const email = input.email.trim().toLowerCase();
  const name = input.name.trim() || "PrimeSecure";
  const host = input.host.trim().toLowerCase() || "smtp.gmail.com";
  const password = input.password.replace(/\s+/g, ""); // Google shows app passwords as "abcd efgh ijkl mnop"
  if (!EMAIL_RE.test(email)) return "Enter the sender email address.";
  if (name.length > 80) return "The sender name is too long.";
  if (!/^[a-z0-9.-]{3,253}$/.test(host)) return "Enter the mail server, for example smtp.gmail.com.";
  const existing = await row();
  if (!password && !existing) return "Enter the app password.";
  if (password && (password.length < 8 || password.length > 128)) return "That does not look like an app password.";
  const sealed = password ? sealPassword(password, PURPOSE) : null;
  const { error } = await createAdminClient().schema("primesecure").from("mail_settings").upsert({
    id: true, sender_email: email, sender_name: name, smtp_host: host, smtp_port: 465,
    ...(sealed ? { password_ciphertext: sealed.ciphertext, password_iv: sealed.iv, key_version: 1 }
               : { password_ciphertext: existing!.password_ciphertext, password_iv: existing!.password_iv }),
    updated_at: new Date().toISOString(), updated_by: by,
  });
  return error ? error.message : null;
}

/** Sends from the saved mailbox. Throws an Error with a message that is safe to show to staff. */
export async function sendFromSettings(to: string, subject: string, text: string): Promise<void> {
  if (!hasAdminConfig() || !vaultConfigured()) throw new Error("Email sending is not set up on the server.");
  const r = await row();
  if (!r) throw new Error("No sender email is set up yet. Add one in Settings, Email sender.");
  let password: string;
  try { password = openPassword(r.password_ciphertext, r.password_iv, PURPOSE); }
  catch { throw new Error("The saved app password cannot be read. Enter it again in Settings, Email sender."); }
  await sendMail({ host: r.smtp_host, port: r.smtp_port, user: r.sender_email, password }, {
    fromName: r.sender_name, fromEmail: r.sender_email, to, subject, text,
  });
}
