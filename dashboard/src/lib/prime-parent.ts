// PrimeParent: shared constants for the invite page, the staff invite and the parent API.

const APPS = "https://api.robokorda.duckdns.org/storage/v1/object/public/primesecure-apps";

/** Fixed download links (apps/publish-android.ps1 publishes them). */
export const PRIME_PARENT_APK = `${APPS}/PrimeParent.apk`;
export const PRIME_PARENT_APK_OLDER = `${APPS}/PrimeParent-older-phones.apk`;
export const PRIME_PARENT_PACKAGE = "com.robokorda.primeparent";

/** XXXX-XXXX-XXXX from the 32-letter alphabet the server uses (no 0/O/1/I). */
export const INVITE_CODE = /^[A-HJ-NP-Z2-9]{4}-?[A-HJ-NP-Z2-9]{4}-?[A-HJ-NP-Z2-9]{4}$/;

export function formatInviteCode(raw: string): string | null {
  const c = raw.toUpperCase().replace(/[^A-Z0-9]/g, "");
  if (!INVITE_CODE.test(c)) return null;
  return `${c.slice(0, 4)}-${c.slice(4, 8)}-${c.slice(8, 12)}`;
}

/**
 * The invite link. The code travels in the #fragment, which browsers never send to a
 * server, so it does not end up in request logs.
 */
export function inviteLink(origin: string, code: string): string {
  return `${origin}/parent#${code}`;
}

/** Android: opens PrimeParent with the code if it is installed, otherwise downloads it. */
export function openAppIntent(code: string): string {
  return `intent://invite?code=${encodeURIComponent(code)}#Intent;scheme=primeparent;package=${PRIME_PARENT_PACKAGE};S.browser_fallback_url=${encodeURIComponent(PRIME_PARENT_APK)};end`;
}

export function whatsappInviteText(p: { guardianFirstName: string; studentFirstName: string; school: string; code: string; link: string; expires: string }): string {
  return [
    `Hello ${p.guardianFirstName}! 💙`,
    `You can now follow ${p.studentFirstName}'s PrimeBook from your phone with PrimeParent: see that it is safe, where it last was, and how it is used for learning.`,
    "",
    `1. Install PrimeParent: ${PRIME_PARENT_APK}`,
    `2. Open this link to connect: ${p.link}`,
    `   Code: ${p.code}. The app also asks for the last 4 characters of your national ID.`,
    "",
    `The code works once and expires on ${p.expires}. Any questions? Just reply here.`,
    `We REALLY care about ${p.studentFirstName}'s learning and safety.`,
    `${p.school}, with PrimeSecure`,
  ].join("\n");
}

/** wa.me wants the number in international form without "+" or spaces. */
export function whatsappLink(phone: string, text: string): string {
  return `https://wa.me/${phone.replace(/[^0-9]/g, "")}?text=${encodeURIComponent(text)}`;
}
