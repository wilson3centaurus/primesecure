import "server-only";
import { randomInt } from "node:crypto";
import type { AppRole } from "@/lib/types";

export const STAFF_ROLE_LABEL: Record<"school_admin" | "teacher", string> = { school_admin: "school administrator", teacher: "teacher" };

// 12 characters, no 0/O/1/l/I: easy to read out over the phone. Letters, digits and one symbol-free mix.
const ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789";
export function tempPassword(): string {
  return Array.from({ length: 12 }, () => ALPHABET[randomInt(ALPHABET.length)]).join("");
}

export type Invite = { subject: string; body: string };

/** The welcome message: the same words go by email and WhatsApp. */
export function staffInvite(i: { name: string; school: string; role: Extract<AppRole, "school_admin" | "teacher">; email: string; password: string; loginUrl: string }): Invite {
  const first = i.name.trim().split(/\s+/)[0] || "there";
  const job = i.role === "school_admin"
    ? "As a school administrator you can see and look after every PrimeBook at your school, send messages, and manage your teachers."
    : "As a teacher you can share notes and videos with your classes, and your students will see them on their PrimeBooks.";
  return {
    subject: `Welcome to PrimeSecure, ${i.school}`,
    body: [
      `Hello ${first},`,
      "",
      `${i.school} is now on PrimeSecure and you have been added as a ${STAFF_ROLE_LABEL[i.role]}. ${job}`,
      "",
      `Sign in here: ${i.loginUrl}`,
      `Email: ${i.email}`,
      `Temporary password: ${i.password}`,
      "",
      "Please change that password after you sign in, and keep it to yourself. We REALLY care about your students and your school's PrimeBooks, so if anything is unclear just reply to this message and the RoboKorda team will help.",
      "",
      "The RoboKorda team",
    ].join("\n"),
  };
}

/** wa.me link. A Zimbabwean 07... number becomes +263...; without a number WhatsApp lets you pick the chat. */
export function waLink(phone: string, text: string): string {
  let d = phone.replace(/\D/g, "");
  if (d.startsWith("00")) d = d.slice(2);
  else if (d.startsWith("0") && d.length === 10) d = `263${d.slice(1)}`;
  const ok = d.length >= 9 && d.length <= 15;
  return `https://wa.me/${ok ? d : ""}?text=${encodeURIComponent(text)}`;
}
