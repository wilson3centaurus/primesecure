"use client";

import Image from "next/image";
import { useActionState, useEffect, useState, useTransition } from "react";
import { confirmAuthenticator, issueOfflineUnlock, revealDevicePassword, startAuthenticator,
  type AuthenticatorState, type RevealState, type UnlockState } from "./password-actions";

/** School admins: answer the PrimeBook's offline unlock challenge. */
export function OfflineUnlockPanel({ deviceId }: { deviceId: string }) {
  const [state, action, pending] = useActionState<UnlockState, FormData>(issueOfflineUnlock, undefined);
  return <form action={action} className="card space-y-3 p-5" aria-label="Offline unlock">
    <h2 className="font-semibold text-ink">Offline unlock</h2>
    <p className="text-sm text-muted">If the student forgot the password and the PrimeBook has no internet, tap
      <b> Forgot your password?</b> on its lock screen and type the challenge it shows here.</p>
    <input type="hidden" name="device_id" value={deviceId} />
    <div className="flex gap-2">
      <input name="challenge" className="input flex-1 font-mono" inputMode="numeric" placeholder="1234 5678" required autoComplete="off" />
      <button className="btn-secondary" disabled={pending}>{pending ? "Working…" : "Get unlock code"}</button>
    </div>
    {state?.error ? <p className="text-sm text-red-700" role="alert">{state.error}</p> : null}
    {state?.code ? <p className="rounded-xl bg-brand-50 p-3 text-sm" role="status">Unlock code for challenge {state.challenge}:
      <span className="ml-2 font-mono text-2xl font-bold tracking-widest">{state.code.slice(0, 4)} {state.code.slice(4)}</span></p> : null}
  </form>;
}

/** RoboKorda only: reveal the stored password with admin password + authenticator code + reveal secret. */
export function RevealPasswordPanel({ deviceId, stored, hasAuthenticator }: { deviceId: string; stored: string | null; hasAuthenticator: boolean }) {
  const [state, action, pending] = useActionState<RevealState, FormData>(revealDevicePassword, undefined);
  const [now, setNow] = useState(() => Date.now());
  useEffect(() => {
    if (!state?.until) return;
    const timer = setInterval(() => setNow(Date.now()), 1000);
    return () => clearInterval(timer);
  }, [state?.until]);
  const visible = state?.password && state.until && now < state.until;
  return <section className="card space-y-3 p-5" aria-label="Stored password">
    <h2 className="font-semibold text-ink">Stored password</h2>
    <p className="text-sm text-muted">{stored ?? "No password stored yet. Passwords set from this dashboard, or by the student in PrimeSecure, are kept encrypted."}</p>
    {hasAuthenticator ? <form action={action} className="grid gap-2 sm:grid-cols-3">
      <input type="hidden" name="device_id" value={deviceId} />
      <input name="admin_password" type="password" className="input" placeholder="Your password" required autoComplete="current-password" />
      <input name="otp" className="input font-mono" inputMode="numeric" placeholder="Authenticator code" required autoComplete="one-time-code" />
      <input name="reveal_secret" type="password" className="input" placeholder="Reveal secret" required autoComplete="off" />
      <button className="btn-secondary sm:col-span-3 sm:w-fit" disabled={pending}>{pending ? "Checking…" : "Reveal for 60 seconds"}</button>
    </form> : <AuthenticatorSetup />}
    {state?.error ? <p className="text-sm text-red-700" role="alert">{state.error}</p> : null}
    {visible ? <p className="rounded-xl bg-amber-50 p-3 text-sm text-amber-900" role="status">
      <span className="font-mono text-xl font-bold">{state.password}</span>
      <span className="ml-3 text-xs">Hidden in {Math.ceil((state.until! - now) / 1000)} s. This reveal was logged.</span></p> : null}
  </section>;
}

function AuthenticatorSetup() {
  const [started, setStarted] = useState<AuthenticatorState>(undefined);
  const [busy, startTransition] = useTransition();
  const [confirmed, confirm, confirming] = useActionState<AuthenticatorState, FormData>(confirmAuthenticator, undefined);
  if (confirmed?.ready) return <p className="text-sm text-emerald-700">Authenticator ready. Reload the page to reveal passwords.</p>;
  if (!started?.factorId) return <div>
    <p className="mb-2 text-sm text-muted">Revealing a password needs an authenticator app (Google Authenticator, Microsoft Authenticator or similar) on your phone.</p>
    <button type="button" className="btn-secondary" disabled={busy} onClick={() => startTransition(async () => setStarted(await startAuthenticator()))}>
      {busy ? "Starting…" : "Set up authenticator"}</button>
    {started?.error ? <p className="mt-2 text-sm text-red-700">{started.error}</p> : null}
  </div>;
  return <form action={confirm} className="space-y-2">
    <p className="text-sm text-muted">Scan this with your authenticator app, then enter the 6-digit code it shows.</p>
    {started.qr ? <Image src={started.qr} alt="Authenticator QR code" width={180} height={180} unoptimized /> : null}
    <p className="break-all font-mono text-xs text-muted">Key: {started.secret}</p>
    <input type="hidden" name="factor_id" value={started.factorId} />
    <div className="flex gap-2">
      <input name="otp" className="input flex-1 font-mono" inputMode="numeric" placeholder="123456" required autoComplete="one-time-code" />
      <button className="btn-secondary" disabled={confirming}>{confirming ? "Checking…" : "Confirm"}</button>
    </div>
    {confirmed?.error ? <p className="text-sm text-red-700">{confirmed.error}</p> : null}
  </form>;
}
