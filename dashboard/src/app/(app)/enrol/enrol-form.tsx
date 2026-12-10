"use client";

import { useActionState, useEffect, useRef, useState } from "react";
import { enrolPrimeBook, type EnrolState } from "./actions";

type Detector = { detect(source: HTMLVideoElement): Promise<{ rawValue: string }[]> };
declare global { interface Window { BarcodeDetector?: new (options: { formats: string[] }) => Detector } }

/** Enrol an unassigned PrimeBook: scan its QR with the camera (where the browser supports it) or type its code. */
export function EnrolForm() {
  const [state, action, pending] = useActionState<EnrolState, FormData>(enrolPrimeBook, undefined);
  const [value, setValue] = useState("");
  const [scanning, setScanning] = useState(false);
  const [scanError, setScanError] = useState<string | null>(null);
  const video = useRef<HTMLVideoElement>(null);
  const canScan = typeof window !== "undefined" && !!window.BarcodeDetector && !!navigator.mediaDevices;

  useEffect(() => {
    if (!scanning) return;
    let stream: MediaStream | null = null;
    let stopped = false;
    (async () => {
      try {
        stream = await navigator.mediaDevices.getUserMedia({ video: { facingMode: "environment" } });
        if (!video.current) return;
        video.current.srcObject = stream;
        await video.current.play();
        const detector = new window.BarcodeDetector!({ formats: ["qr_code"] });
        while (!stopped && video.current) {
          const found = await detector.detect(video.current).catch(() => []);
          const hit = found.find((item) => item.rawValue.toLowerCase().startsWith("primesecure:enrol?"));
          if (hit) { setValue(hit.rawValue); setScanning(false); break; }
          await new Promise((resolve) => setTimeout(resolve, 250));
        }
      } catch {
        setScanError("The camera could not be opened. Type the six-digit code instead.");
        setScanning(false);
      }
    })();
    return () => { stopped = true; stream?.getTracks().forEach((track) => track.stop()); };
  }, [scanning]);

  const scanned = value.toLowerCase().startsWith("primesecure:enrol?");
  return <form action={action} className="space-y-4">
    <div>
      <label className="text-sm font-medium text-ink" htmlFor="enrolment">PrimeBook code</label>
      <div className="mt-1 flex gap-2">
        <input id="enrolment" name="enrolment" className="input flex-1 font-mono" inputMode={scanned ? "text" : "numeric"}
          placeholder="123 456" value={value} onChange={(event) => setValue(event.target.value)} required autoComplete="off" />
        {canScan ? <button type="button" className="btn-secondary" onClick={() => { setScanError(null); setScanning((on) => !on); }}>
          {scanning ? "Stop camera" : "Scan QR"}</button> : null}
      </div>
      {scanned ? <p className="mt-1 text-xs text-emerald-700">QR code scanned.</p> : null}
      {scanError ? <p className="mt-1 text-xs text-red-700">{scanError}</p> : null}
      {scanning ? <video ref={video} className="mt-3 w-full rounded-xl bg-black" muted playsInline /> : null}
    </div>
    <div>
      <label className="text-sm font-medium text-ink" htmlFor="student_name">Student full name</label>
      <input id="student_name" name="student_name" className="input mt-1 w-full" required minLength={2} maxLength={160} autoComplete="off" />
    </div>
    <div className="flex gap-3">
      <div className="flex-1">
        <label className="text-sm font-medium text-ink" htmlFor="class_form">Form</label>
        <select id="class_form" name="class_form" className="input mt-1 w-full" required defaultValue="">
          <option value="" disabled>Choose</option>
          {[1, 2, 3, 4, 5, 6].map((form) => <option key={form} value={form}>Form {form}</option>)}
        </select>
      </div>
      <div className="flex-1">
        <label className="text-sm font-medium text-ink" htmlFor="class_section">Class</label>
        <input id="class_section" name="class_section" className="input mt-1 w-full uppercase" required pattern="[A-Za-z]{1,4}" maxLength={4} placeholder="A" />
      </div>
    </div>
    <button className="btn-primary w-full sm:w-auto" disabled={pending}>{pending ? "Enrolling…" : "Enrol PrimeBook"}</button>
    {state?.error ? <p className="text-sm text-red-700" role="alert">{state.error}</p> : null}
    {state?.enrolled ? <p className="rounded-xl bg-emerald-50 p-3 text-sm text-emerald-800" role="status">
      Enrolled for {state.enrolled}. The PrimeBook unlocks and welcomes them at its next check-in, usually within a minute.</p> : null}
  </form>;
}
