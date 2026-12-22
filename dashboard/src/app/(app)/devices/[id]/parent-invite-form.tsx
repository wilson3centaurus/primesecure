"use client";

import { useActionState, useState } from "react";
import { Copy, HeartHandshake, MessageCircle } from "lucide-react";
import { SubmitButton } from "@/components/submit-button";
import { createParentInvite } from "./parent-invite";

export type ParentStatus = { connectedAt: string | null; invite: { expires: string; used: boolean; locked: boolean; live: boolean } | null };

/** "Invite parent": a one-time PrimeParent code for the guardian, sent on WhatsApp. */
export function ParentInviteForm({ deviceId, status }: { deviceId: string; status: ParentStatus }) {
  const [state, action] = useActionState(createParentInvite, undefined);
  const [copied, setCopied] = useState(false);
  const made = state && "code" in state ? state : null;
  return <form action={action} className="space-y-3 border-t border-slate-100 pt-4">
    <input type="hidden" name="device_id" value={deviceId} />
    <div className="flex items-start gap-3"><HeartHandshake size={18} className="mt-0.5 shrink-0 text-brand" /><div>
      <h3 className="text-sm font-semibold text-ink">PrimeParent</h3>
      <p className="mt-1 text-xs leading-5 text-muted">
        {status.connectedAt ? `Parent app connected since ${status.connectedAt}.`
          : status.invite?.live ? `An invite is waiting (expires ${status.invite.expires}). A new one replaces it.`
          : status.invite?.locked ? "The last invite was locked after five wrong ID attempts. Send a new one."
          : "Not connected yet. The invite is a one-time code; the parent also enters the last 4 characters of their national ID."}
      </p>
    </div></div>
    {made ? <div className="space-y-2 rounded-lg bg-slate-50 p-3 text-sm">
      <p>Code for {made.guardian}: <span className="font-mono font-semibold tracking-widest">{made.code}</span> (expires {made.expires})</p>
      <div className="flex flex-wrap gap-2">
        <a href={made.whatsapp} target="_blank" rel="noreferrer" className="btn-primary inline-flex items-center gap-1"><MessageCircle size={16} /> Send on WhatsApp</a>
        <button type="button" className="btn-secondary inline-flex items-center gap-1" onClick={() => { navigator.clipboard.writeText(made.message).then(() => setCopied(true)); }}>
          <Copy size={16} /> {copied ? "Copied" : "Copy message"}</button>
      </div>
    </div> : null}
    {state && "error" in state ? <p className="text-xs text-red-600">{state.error}</p> : null}
    <SubmitButton className="btn-secondary" pending="Creating…">{made || status.invite?.live || status.connectedAt ? "Create a new invite" : "Invite parent"}</SubmitButton>
  </form>;
}
