"use client";

import { useActionState, useState } from "react";
import { Copy, MessageCircle } from "lucide-react";
import { FormMessage } from "@/components/form-message";
import { SubmitButton } from "@/components/submit-button";
import { createSchoolStaff, reinviteStaff, removeSchoolLogo, uploadSchoolLogo, type InviteState } from "./actions";

export function LogoForm({ schoolId, hasLogo }: { schoolId: string; hasLogo: boolean }) {
  const [up, upload] = useActionState(uploadSchoolLogo, undefined);
  const [rm, remove] = useActionState(removeSchoolLogo, undefined);
  return (
    <div className="space-y-3">
      <form action={upload} className="flex flex-wrap items-end gap-3">
        <input type="hidden" name="school_id" value={schoolId} />
        <div>
          <label htmlFor="logo" className="label">{hasLogo ? "Replace the logo" : "Upload the logo"}</label>
          <input id="logo" name="logo" type="file" accept="image/png,image/jpeg,image/webp" required className="block text-sm" />
        </div>
        <SubmitButton pending="Uploading…">Save logo</SubmitButton>
      </form>
      <p className="text-xs text-slate-500">PNG, JPG or WebP up to 800 KB. A square or wide logo on a plain or transparent background looks best.</p>
      <FormMessage state={up} />
      {hasLogo && (
        <form action={remove} className="flex items-center gap-3">
          <input type="hidden" name="school_id" value={schoolId} />
          <SubmitButton className="text-sm text-red-600 underline" pending="…" confirm="Remove this school's logo?">Remove logo</SubmitButton>
          <FormMessage state={rm} />
        </form>
      )}
    </div>
  );
}

function CopyButton({ text, label }: { text: string; label: string }) {
  const [done, setDone] = useState(false);
  return (
    <button type="button" className="btn-secondary inline-flex items-center gap-1 py-1.5" onClick={() => { navigator.clipboard.writeText(text).then(() => { setDone(true); setTimeout(() => setDone(false), 2000); }); }}>
      <Copy size={15} /> {done ? "Copied" : label}
    </button>
  );
}

export function InviteResult({ state }: { state: InviteState }) {
  if (!state) return null;
  if ("error" in state) return <p className="text-sm text-red-600">{state.error}</p>;
  return (
    <div className="space-y-3 rounded-lg border border-green-200 bg-green-50 p-4 text-sm">
      <p className="font-medium text-green-800">{state.ok}</p>
      <p>
        Email <span className="font-mono">{state.email}</span> · temporary password <span className="font-mono font-semibold tracking-wide">{state.password}</span>
        <span className="block text-xs text-slate-600">This is the only time the password is shown. Send it now; you can always make a new one.</span>
      </p>
      {state.emailed === "sent" && <p className="text-green-800">Email sent to {state.email}.</p>}
      {state.emailed === "failed" && <p className="text-red-700">The email was not sent: {state.emailError} Use WhatsApp or copy the message below.</p>}
      <textarea readOnly value={state.message} rows={9} className="input w-full font-sans text-xs" aria-label="Welcome message" />
      <div className="flex flex-wrap gap-2">
        <a href={state.whatsapp} target="_blank" rel="noreferrer" className="btn-primary inline-flex items-center gap-1 py-1.5"><MessageCircle size={15} /> Send on WhatsApp</a>
        <CopyButton text={state.message} label="Copy message" />
        <CopyButton text={state.password} label="Copy password" />
      </div>
    </div>
  );
}

export function CreateStaffForm({ schoolId, mailReady }: { schoolId: string; mailReady: boolean }) {
  const [state, action] = useActionState(createSchoolStaff, undefined);
  return (
    <form action={action} className="space-y-3">
      <input type="hidden" name="school_id" value={schoolId} />
      <div className="grid gap-3 sm:grid-cols-6">
        <div className="sm:col-span-2">
          <label htmlFor="role" className="label">Role</label>
          <select id="role" name="role" className="input" defaultValue="school_admin">
            <option value="school_admin">School administrator</option>
            <option value="teacher">Teacher</option>
          </select>
        </div>
        <div className="sm:col-span-2"><label htmlFor="full_name" className="label">Full name</label><input id="full_name" name="full_name" required maxLength={120} className="input" /></div>
        <div className="sm:col-span-2"><label htmlFor="email" className="label">Email (their sign-in)</label><input id="email" name="email" type="email" required className="input" /></div>
        <div className="sm:col-span-2"><label htmlFor="whatsapp" className="label">WhatsApp number (optional)</label><input id="whatsapp" name="whatsapp" inputMode="tel" className="input" placeholder="0771 234 567" /></div>
        <label className={`flex items-center gap-2 text-sm sm:col-span-4 ${mailReady ? "" : "text-slate-400"}`}>
          <input type="checkbox" name="send_email" disabled={!mailReady} defaultChecked={mailReady} />
          {mailReady ? "Email the welcome message now" : "Email is not set up yet (Settings, Email sender): you can still copy the message or send it on WhatsApp"}
        </label>
      </div>
      <SubmitButton pending="Creating…">Create login</SubmitButton>
      <InviteResult state={state} />
    </form>
  );
}

export function ReinviteForm({ profileId, mailReady }: { profileId: string; mailReady: boolean }) {
  const [state, action] = useActionState(reinviteStaff, undefined);
  return (
    <details className="mt-2 text-sm">
      <summary className="cursor-pointer text-slate-600 underline">Send a new invite</summary>
      <form action={action} className="mt-2 space-y-2 rounded-lg bg-slate-50 p-3">
        <input type="hidden" name="profile_id" value={profileId} />
        <p className="text-xs text-slate-500">Makes a new temporary password (the old one stops working) and a fresh welcome message.</p>
        <input name="whatsapp" inputMode="tel" className="input max-w-xs" placeholder="WhatsApp number (optional)" aria-label="WhatsApp number" />
        <label className={`flex items-center gap-2 text-xs ${mailReady ? "" : "text-slate-400"}`}><input type="checkbox" name="send_email" disabled={!mailReady} />Email it too</label>
        <SubmitButton className="btn-secondary py-1.5" pending="Working…" confirm="Make a new temporary password? The current one stops working.">Make new invite</SubmitButton>
        <InviteResult state={state} />
      </form>
    </details>
  );
}
