/** Accepts the PrimeBook's QR text (primesecure:enrol?prime_id=…&code=…) or a typed six-digit code. */
export function parseEnrolment(raw: string): { code: string | null; primeId: string | null } {
  const text = raw.trim();
  if (/^\d{3}\s?\d{3}$/.test(text)) return { code: text.replace(/\s/g, ""), primeId: null };
  const match = /^primesecure:enrol\?(.*)$/i.exec(text);
  if (!match) return { code: null, primeId: null };
  const params = new URLSearchParams(match[1]);
  const code = params.get("code")?.trim() ?? "";
  const primeId = params.get("prime_id")?.trim() ?? "";
  return { code: /^\d{6}$/.test(code) ? code : null, primeId: primeId.length >= 3 && primeId.length <= 200 ? primeId : null };
}
