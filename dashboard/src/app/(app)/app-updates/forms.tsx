"use client";

import { useActionState, useState } from "react";
import { deleteRelease, planUpload, publishRelease, setCurrentRelease } from "./actions";
import { FormMessage } from "@/components/form-message";
import { SubmitButton } from "@/components/submit-button";
import { createClient } from "@/lib/supabase/browser";
import type { FormState } from "@/lib/types";

const BUCKET = "primesecure-apps";
const APK = "application/vnd.android.package-archive";
const APPS = ["PrimeAdmin", "PrimeFind", "PrimeParent"];

async function sha256(file: File) {
  const hash = await crypto.subtle.digest("SHA-256", await file.arrayBuffer());
  return [...new Uint8Array(hash)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

// apps/build-android.ps1 writes PrimeAdmin-1.0.1-b2-arm64.apk and ...-arm32.apk.
const NAME = /^(Prime(?:Admin|Find|Parent))-(\d+\.\d+\.\d+)-b(\d+)-(arm64|arm32)\.apk$/i;

export function PublishApp() {
  const [app, setApp] = useState("PrimeAdmin");
  const [version, setVersion] = useState("");
  const [build, setBuild] = useState("");
  const [notes, setNotes] = useState("");
  const [f64, setF64] = useState<File | null>(null);
  const [f32, setF32] = useState<File | null>(null);
  const [busy, setBusy] = useState("");
  const [state, setState] = useState<FormState>();

  function pick(abi: "arm64" | "arm32", f: File | null) {
    (abi === "arm64" ? setF64 : setF32)(f);
    const m = f?.name.match(NAME);
    if (m) { setApp(APPS.find((a) => a.toLowerCase() === m[1].toLowerCase()) ?? app); setVersion(m[2]); setBuild(m[3]); }
  }

  async function submit(e: React.FormEvent) {
    e.preventDefault();
    if (!f64 || !f32) return setState({ error: "Choose both APKs (most phones and older phones)." });
    setState(undefined);
    try {
      setBusy("Preparing…");
      const plan = await planUpload({ app, version, build: Number(build) });
      if ("error" in plan) return setState({ error: plan.error });
      setBusy("Checking the files…");
      const [s64, s32] = [await sha256(f64), await sha256(f32)];
      const storage = createClient().storage.from(BUCKET);
      setBusy("Uploading the main APK…");
      let up = await storage.uploadToSignedUrl(plan.arm64.path, plan.arm64.token, f64, { contentType: APK });
      if (up.error) return setState({ error: `Upload failed: ${up.error.message}` });
      setBusy("Uploading the older-phones APK…");
      up = await storage.uploadToSignedUrl(plan.arm32.path, plan.arm32.token, f32, { contentType: APK });
      if (up.error) return setState({ error: `Upload failed: ${up.error.message}` });
      setBusy("Publishing…");
      setState(await publishRelease({ app, version, build: Number(build), notes, arm64Sha: s64, arm32Sha: s32 }));
    } catch (err) {
      setState({ error: err instanceof Error ? err.message : "Upload failed." });
    } finally {
      setBusy("");
    }
  }

  return (
    <form onSubmit={submit} className="space-y-3">
      <div className="flex flex-wrap items-end gap-3">
        <div>
          <label htmlFor="app" className="label">App</label>
          <select id="app" value={app} onChange={(e) => setApp(e.target.value)} className="input">
            {APPS.map((a) => <option key={a}>{a}</option>)}
          </select>
        </div>
        <div className="w-28">
          <label htmlFor="ver" className="label">Version</label>
          <input id="ver" value={version} onChange={(e) => setVersion(e.target.value)} required placeholder="1.0.1" className="input" />
        </div>
        <div className="w-24">
          <label htmlFor="bld" className="label">Build</label>
          <input id="bld" value={build} onChange={(e) => setBuild(e.target.value)} required inputMode="numeric" placeholder="2" className="input" />
        </div>
        <div className="min-w-56 flex-1">
          <label htmlFor="notes" className="label">What&apos;s new (shown on the phone)</label>
          <input id="notes" value={notes} onChange={(e) => setNotes(e.target.value)} maxLength={500} className="input" placeholder="New icon and a few fixes" />
        </div>
      </div>
      <div className="flex flex-wrap items-end gap-6">
        <div>
          <label htmlFor="apk64" className="label">Most phones (…-arm64.apk)</label>
          <input id="apk64" type="file" accept=".apk" required onChange={(e) => pick("arm64", e.target.files?.[0] ?? null)} className="block text-sm" />
        </div>
        <div>
          <label htmlFor="apk32" className="label">Older phones (…-arm32.apk)</label>
          <input id="apk32" type="file" accept=".apk" required onChange={(e) => pick("arm32", e.target.files?.[0] ?? null)} className="block text-sm" />
        </div>
        <button type="submit" className="btn-primary" disabled={Boolean(busy)}>{busy || "Publish update"}</button>
      </div>
      <p className="text-xs text-slate-500">
        Build both with <span className="font-mono">apps\build-android.ps1 -App &lt;app&gt;</span>; the files land in <span className="font-mono">apps\dist</span> and
        fill in the fields above. Only release-signed builds update over an installed app. Publishing makes it the version phones are offered.
      </p>
      <FormMessage state={state} />
    </form>
  );
}

export function VersionActions({ app, build, current }: { app: string; build: number; current: boolean }) {
  const [setState, setCurrent] = useActionState(setCurrentRelease, undefined);
  const [delState, remove] = useActionState(deleteRelease, undefined);
  return (
    <div className="flex flex-wrap items-center gap-3">
      {!current && (
        <form action={setCurrent}>
          <input type="hidden" name="app" value={app} />
          <input type="hidden" name="build" value={build} />
          <SubmitButton className="btn-secondary py-1.5" pending="…" confirm="Point the download links at this version?">Make current</SubmitButton>
        </form>
      )}
      {!current && (
        <form action={remove}>
          <input type="hidden" name="app" value={app} />
          <input type="hidden" name="build" value={build} />
          <SubmitButton className="text-sm text-red-600 underline" pending="…" confirm="Delete this version and its APKs?">Delete</SubmitButton>
        </form>
      )}
      <FormMessage state={setState} />
      <FormMessage state={delState} />
    </div>
  );
}
