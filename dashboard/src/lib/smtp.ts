import tls from "node:tls";
import { randomUUID } from "node:crypto";

// A deliberately small SMTP client: implicit TLS (port 465), AUTH LOGIN, one plain-text message.
// Enough for a Gmail address with an app password; no extra dependency.

export type SmtpConfig = { host: string; port: number; user: string; password: string; timeoutMs?: number; tlsOptions?: tls.ConnectionOptions };
export type MailMessage = { fromName: string; fromEmail: string; to: string; subject: string; text: string };

export const EMAIL_RE = /^[^@\s<>"']+@[^@\s<>"']+\.[^@\s<>"']+$/;

const oneLine = (s: string) => s.replace(/[\r\n]+/g, " ").trim();
const b64 = (s: string) => Buffer.from(s, "utf8").toString("base64");

/** RFC 2047: header text with non-ASCII characters, split so no encoded word is too long. */
export function headerText(s: string): string {
  const t = oneLine(s);
  if (/^[\x20-\x7e]*$/.test(t)) return t;
  const words: string[] = [];
  let chunk = "";
  for (const ch of t) {
    if (Buffer.byteLength(chunk + ch) > 36) { words.push(chunk); chunk = ""; }
    chunk += ch;
  }
  if (chunk) words.push(chunk);
  return words.map((w) => `=?UTF-8?B?${b64(w)}?=`).join("\r\n ");
}

export function buildMessage(m: MailMessage, domain: string): string {
  const body = b64(m.text.replace(/\r?\n/g, "\r\n")).replace(/(.{76})/g, "$1\r\n");
  return [
    `From: ${headerText(m.fromName)} <${oneLine(m.fromEmail)}>`,
    `To: <${oneLine(m.to)}>`,
    `Subject: ${headerText(m.subject)}`,
    `Date: ${new Date().toUTCString().replace("GMT", "+0000")}`,
    `Message-ID: <${randomUUID()}@${domain}>`,
    "MIME-Version: 1.0",
    "Content-Type: text/plain; charset=utf-8",
    "Content-Transfer-Encoding: base64",
    "",
    body,
  ].join("\r\n");
}

type Reply = { code: number; text: string };

export function sendMail(cfg: SmtpConfig, m: MailMessage): Promise<void> {
  if (!EMAIL_RE.test(m.to) || !EMAIL_RE.test(m.fromEmail)) return Promise.reject(new Error("That email address does not look right."));
  return new Promise<void>((resolve, reject) => {
    const socket = tls.connect({ host: cfg.host, port: cfg.port, servername: cfg.host, ...cfg.tlsOptions });
    socket.setEncoding("utf8");
    let buf = "";
    let waiter: { ok: (r: Reply) => void; bad: (e: Error) => void } | null = null;
    let failure: Error | null = null;
    let finished = false;

    const finish = (err?: Error) => {
      if (finished) return;
      finished = true;
      clearTimeout(timer);
      socket.destroy();
      if (err) reject(err); else resolve();
    };
    const timer = setTimeout(() => finish(new Error("The mail server did not answer in time.")), cfg.timeoutMs ?? 20000);

    // A complete reply is every line up to the first "NNN text" line (multi-line replies use "NNN-").
    const take = (): Reply | null => {
      const lines = buf.split("\n");
      const text: string[] = [];
      for (let i = 0; i < lines.length - 1; i++) {
        const line = lines[i].replace(/\r$/, "");
        const mt = /^(\d{3})([ -])(.*)$/.exec(line);
        if (!mt) continue;
        text.push(mt[3]);
        if (mt[2] === " ") { buf = lines.slice(i + 1).join("\n"); return { code: Number(mt[1]), text: text.join(" ") }; }
      }
      return null;
    };
    const pump = () => {
      if (!waiter) return;
      if (failure) { const w = waiter; waiter = null; w.bad(failure); return; }
      const r = take();
      if (r) { const w = waiter; waiter = null; w.ok(r); }
    };
    const read = () => new Promise<Reply>((ok, bad) => { waiter = { ok, bad }; pump(); });
    socket.on("data", (d: string) => { buf += d; pump(); });
    socket.on("error", (e) => { failure = new Error(`Could not reach the mail server (${e.message}).`); pump(); finish(failure); });
    socket.on("close", () => { failure = failure ?? new Error("The mail server closed the connection."); pump(); finish(failure); });

    const expect = async (codes: number[], what: string) => {
      const r = await read();
      if (!codes.includes(r.code)) {
        if (r.code === 535 || r.code === 534) throw new Error("The mail server refused the sender email or app password. Check them in Settings.");
        throw new Error(`The mail server did not accept ${what} (${r.code} ${r.text.slice(0, 160)}).`);
      }
    };
    const send = (line: string) => socket.write(`${line}\r\n`);

    (async () => {
      await expect([220], "the connection");
      send("EHLO primesecure"); await expect([250], "the greeting");
      send("AUTH LOGIN"); await expect([334], "login");
      send(b64(cfg.user)); await expect([334], "the sender email");
      send(b64(cfg.password)); await expect([235], "the app password");
      send(`MAIL FROM:<${oneLine(m.fromEmail)}>`); await expect([250], "the sender");
      send(`RCPT TO:<${oneLine(m.to)}>`); await expect([250, 251], "the recipient");
      send("DATA"); await expect([354], "the message");
      socket.write(`${buildMessage(m, cfg.host)}\r\n.\r\n`); await expect([250], "the message");
      send("QUIT");
      finish();
    })().catch((e: unknown) => finish(e instanceof Error ? e : new Error("Sending failed.")));
  });
}
