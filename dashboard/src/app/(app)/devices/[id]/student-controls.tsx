"use client";

import { useActionState, useState } from "react";
import { ArrowRightLeft, UserX } from "lucide-react";
import { FormMessage } from "@/components/form-message";
import { SubmitButton } from "@/components/submit-button";
import { transferPrimeBook, unassignStudent } from "./student-actions";

/** "No student yet": wipes the student from this PrimeBook and brings parent enrolment back. */
export function UnassignForm({ deviceId, student, screenLock, oldAgent }: { deviceId: string; student: string; screenLock: boolean | null; oldAgent: boolean }) {
  const [state, action] = useActionState(unassignStudent, undefined);
  const [sure, setSure] = useState(false);
  return <form action={action} className="space-y-3">
    <input type="hidden" name="device_id" value={deviceId} />
    <div className="flex items-start gap-3"><UserX size={18} className="mt-0.5 shrink-0 text-amber-600" /><div>
      <h3 className="text-sm font-semibold text-ink">Reset to &ldquo;No student yet&rdquo;</h3>
      <p className="mt-1 text-xs leading-5 text-muted">For test units or wrong names. Removes {student}, the class, the parent enrolment, emergency record and stored passwords.
        The PrimeBook stays in this school, clears the old screen lock and the student&apos;s data, then shows parent enrolment again the next time it is online. No need to open the box.</p>
      {screenLock ? <p className="mt-2 rounded-lg bg-amber-50 p-2 text-xs text-amber-800">This PrimeBook has a screen lock. PrimeSecure 0.9.63 or newer removes it during the reset. Until then, the next person needs the old password.</p> : null}
      {oldAgent ? <p className="mt-2 rounded-lg bg-amber-50 p-2 text-xs text-amber-800">This PrimeBook runs an older PrimeSecure. It shows parent enrolment right away; the screen-lock and local clean-up happen once it updates.</p> : null}
    </div></div>
    <label className="flex items-center gap-2 text-xs text-ink"><input type="checkbox" name="confirm" checked={sure} onChange={(e) => setSure(e.target.checked)} /> Yes, remove the student from this PrimeBook</label>
    <div className="flex flex-wrap items-center gap-3"><SubmitButton className="btn-danger" pending="Resetting…" disabled={!sure}
      confirm="Reset this PrimeBook to No student yet? The student's details on it are removed.">Reset to no student</SubmitButton><FormMessage state={state} /></div>
  </form>;
}

/** RoboKorda only: moves the PrimeBook and its student to another school. */
export function TransferForm({ deviceId, schools, current }: { deviceId: string; schools: { id: string; name: string }[]; current: string }) {
  const [state, action] = useActionState(transferPrimeBook, undefined);
  return <form action={action} className="space-y-3">
    <input type="hidden" name="device_id" value={deviceId} />
    <div className="flex items-start gap-3"><ArrowRightLeft size={18} className="mt-0.5 shrink-0 text-brand-600" /><div>
      <h3 className="text-sm font-semibold text-ink">Transfer to another school</h3>
      <p className="mt-1 text-xs leading-5 text-muted">Moves the PrimeBook and its student, with parent enrolment, messages and cases, out of {current}. It takes the new school&apos;s settings, library and apps at its next check-in.</p>
    </div></div>
    <div className="flex flex-wrap items-center gap-2">
      <select name="school_id" className="input max-w-xs" required defaultValue=""><option value="" disabled>Choose the new school</option>{schools.map((s) => <option key={s.id} value={s.id}>{s.name}</option>)}</select>
      <SubmitButton className="btn-secondary" pending="Moving…" confirm="Move this PrimeBook and its student to the selected school?">Transfer</SubmitButton>
    </div>
    <FormMessage state={state} />
  </form>;
}
