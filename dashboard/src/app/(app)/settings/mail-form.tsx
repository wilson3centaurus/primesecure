"use client";

import { useActionState, useState, useTransition } from "react";
import { FormMessage } from "@/components/form-message";
import { SubmitButton } from "@/components/submit-button";
import type { FormState } from "@/lib/types";
import { saveMail, sendTestMail } from "./mail-actions";

type Props = { available: boolean; configured: boolean; email: string; name: string; host: string; updatedAt: string };

export function MailForm(p: Props) {
  const [state, action] = useActionState(saveMail, undefined);
  const [test, setTest] = useState<FormState>();
  const [pending, start] = useTransition();
  return (
    <div className="max-w-2xl space-y-5">
      <section className="card p-5">
        <h2 className="font-semibold">Email sender</h2>
        <p className="mt-1 text-sm text-slate-600">
          The address PrimeSecure sends invite emails from. For Gmail, turn on 2-step verification, then create an <strong>app password</strong> at
          myaccount.google.com/apppasswords and paste it here. Use that, not your normal Gmail password.
        </p>
        {!p.available && <p className="mt-3 rounded-lg bg-red-50 p-3 text-sm text-red-700">The server&apos;s encryption key is not set up, so a password cannot be stored safely yet.</p>}
        <form action={action} className="mt-4 space-y-3">
          <div><label htmlFor="mail-email" className="label">Sender email</label><input id="mail-email" name="email" type="email" required defaultValue={p.email} className="input" placeholder="robokorda@gmail.com" /></div>
          <div><label htmlFor="mail-name" className="label">Sender name (what people see)</label><input id="mail-name" name="name" defaultValue={p.name || "PrimeSecure"} maxLength={80} className="input" /></div>
          <div><label htmlFor="mail-pass" className="label">App password</label>
            <input id="mail-pass" name="password" type="password" autoComplete="new-password" className="input" placeholder={p.configured ? "Saved. Leave blank to keep it" : "16-letter app password"} />
            <p className="mt-1 text-xs text-slate-500">Stored encrypted (AES-256). It can never be read back out of the dashboard; to change it, type a new one.</p></div>
          <details className="text-sm"><summary className="cursor-pointer text-slate-600">Mail server (leave as is for Gmail)</summary>
            <div className="mt-2"><label htmlFor="mail-host" className="label">SMTP server (secure port 465)</label><input id="mail-host" name="host" defaultValue={p.host || "smtp.gmail.com"} className="input" /></div></details>
          <div className="flex items-center gap-3"><SubmitButton pending="Saving…" disabled={!p.available}>Save sender</SubmitButton><FormMessage state={state} /></div>
        </form>
      </section>
      {p.configured && (
        <section className="card p-5">
          <h2 className="font-semibold">Send a test</h2>
          <p className="mt-1 text-sm text-slate-600">Sends a short message to your own address to prove it works. Last saved {p.updatedAt}.</p>
          <div className="mt-3 flex items-center gap-3">
            <button type="button" className="btn-secondary" disabled={pending} onClick={() => start(async () => setTest(await sendTestMail()))}>{pending ? "Sending…" : "Send test email"}</button>
            <FormMessage state={test} />
          </div>
        </section>
      )}
    </div>
  );
}
