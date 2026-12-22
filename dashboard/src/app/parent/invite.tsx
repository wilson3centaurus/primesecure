"use client";

import { useSyncExternalStore } from "react";
import { HeartHandshake, Smartphone } from "lucide-react";
import { formatInviteCode, openAppIntent, PRIME_PARENT_APK, PRIME_PARENT_APK_OLDER } from "@/lib/prime-parent";

const subscribe = (onChange: () => void) => {
  window.addEventListener("hashchange", onChange);
  return () => window.removeEventListener("hashchange", onChange);
};

/** Reads the code from the #fragment (never sent to the server). */
export function ParentInvite() {
  const code = useSyncExternalStore(subscribe, () => formatInviteCode(decodeURIComponent(window.location.hash.slice(1))), () => null);
  return <>
    <div className="text-center">
      <HeartHandshake className="mx-auto text-brand" size={44} aria-hidden />
      <h1 className="mt-3 text-2xl font-semibold text-ink">Welcome to PrimeParent</h1>
      <p className="mt-2 text-sm leading-6 text-muted">See that your child&apos;s PrimeBook is safe, where it last was, and how it is used for learning, right from your phone. We REALLY care, and we know you do too.</p>
    </div>

    {code ? <div className="card p-4 text-center">
      <p className="text-xs uppercase tracking-wide text-muted">Your invite code</p>
      <p className="mt-1 font-mono text-2xl font-semibold tracking-widest text-ink">{code}</p>
      <p className="mt-2 text-xs text-muted">It works once. The app also asks for the last 4 characters of your national ID.</p>
    </div> : <div className="card p-4 text-sm text-muted">Open the link from your WhatsApp invite to see your code here, or type the code into the app.</div>}

    <div className="card space-y-3 p-4">
      <h2 className="flex items-center gap-2 font-semibold text-ink"><Smartphone size={18} aria-hidden /> Two steps</h2>
      <ol className="list-decimal space-y-2 pl-5 text-sm text-ink">
        <li><a className="font-medium text-brand underline" href={PRIME_PARENT_APK}>Download PrimeParent</a> and install it. If your phone asks, allow installing apps from your browser or WhatsApp; that is normal for apps from your school.</li>
        <li>{code ? <a className="font-medium text-brand underline" href={openAppIntent(code)}>Open PrimeParent with this code</a> : "Open PrimeParent"} and enter the last 4 characters of your national ID.</li>
      </ol>
      {code ? <a className="btn-primary block w-full text-center" href={openAppIntent(code)}>Open PrimeParent</a> : null}
      <p className="text-xs text-muted">Phone says &ldquo;App not installed&rdquo;? It may be an older phone: <a className="underline" href={PRIME_PARENT_APK_OLDER}>download this version instead</a>.</p>
    </div>

    <p className="text-center text-xs text-muted">Need help? Reply to the WhatsApp message from your school. PrimeSecure keeps PrimeBooks safe for learning.</p>
  </>;
}
