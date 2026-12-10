"use client";

import { useActionState } from "react";
import { convertPrivatePrimeBook, type ConvertState } from "./actions";

/** RoboKorda only: shown on a Private PrimeBook's page. */
export function ConvertPrivateForm({ deviceId, schools }: { deviceId: string; schools: { id: string; name: string }[] }) {
  const [state, action, pending] = useActionState<ConvertState, FormData>(convertPrivatePrimeBook, undefined);
  return <form action={action} className="card mb-6 space-y-3 p-5" aria-label="Convert to a Student PrimeBook">
    <h2 className="font-semibold text-ink">Private PrimeBook</h2>
    <p className="text-sm text-muted">The owner can use every app and PrimeSecure is hidden. Converting it gives it to a student:
      it takes that school&apos;s settings at its next check-in and the owner&apos;s ID record is deleted.</p>
    <input type="hidden" name="device_id" value={deviceId} />
    <div className="grid gap-3 sm:grid-cols-4">
      <select name="school_id" className="input sm:col-span-2" required defaultValue="">
        <option value="" disabled>School</option>
        {schools.map((school) => <option key={school.id} value={school.id}>{school.name}</option>)}
      </select>
      <select name="class_form" className="input" required defaultValue="">
        <option value="" disabled>Form</option>
        {[1, 2, 3, 4, 5, 6].map((form) => <option key={form} value={form}>Form {form}</option>)}
      </select>
      <input name="class_section" className="input uppercase" required pattern="[A-Za-z]{1,4}" maxLength={4} placeholder="Class (A)" />
    </div>
    <input name="student_name" className="input" required minLength={2} maxLength={160} placeholder="Student full name" autoComplete="off" />
    <button className="btn-secondary" disabled={pending}>{pending ? "Converting…" : "Convert to Student PrimeBook"}</button>
    {state?.error ? <p className="text-sm text-red-700" role="alert">{state.error}</p> : null}
    {state?.converted ? <p className="text-sm text-emerald-700" role="status">Converted for {state.converted}.</p> : null}
  </form>;
}
