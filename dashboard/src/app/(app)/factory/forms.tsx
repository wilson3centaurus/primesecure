"use client";

import { useActionState } from "react";
import { createFactoryBatch, updateFactoryBatch } from "./actions";
import { FormMessage } from "@/components/form-message";
import { SubmitButton } from "@/components/submit-button";

export function CreateBatch({ schools }: { schools: { id: string; name: string }[] }) {
  const [state, action] = useActionState(createFactoryBatch, undefined);
  return (
    <form action={action} className="space-y-3">
      <div className="flex flex-wrap items-end gap-3">
        <div className="min-w-48 flex-1">
          <label htmlFor="batch-label" className="label">Batch name</label>
          <input id="batch-label" name="label" required maxLength={120} className="input" placeholder="Rusununguko 150" />
        </div>
        <div className="min-w-56 flex-1">
          <label htmlFor="batch-school" className="label">For school</label>
          <select id="batch-school" name="school" required className="input" defaultValue="">
            <option value="" disabled>Choose a school</option>
            {schools.map((s) => <option key={s.id} value={s.id}>{s.name}</option>)}
          </select>
        </div>
        <div className="w-28">
          <label htmlFor="batch-quota" className="label">PrimeBooks</label>
          <input id="batch-quota" name="quota" required inputMode="numeric" defaultValue="150" className="input" />
        </div>
        <div className="w-28">
          <label htmlFor="batch-hours" className="label">Open (hours)</label>
          <input id="batch-hours" name="hours" required inputMode="numeric" defaultValue="72" className="input" />
        </div>
        <SubmitButton pending="Opening…">Open batch</SubmitButton>
      </div>
      <label className="flex items-center gap-2 text-xs"><input type="checkbox" name="power_off" defaultChecked />Power off each PrimeBook when its setup is complete</label>
      <FormMessage state={state} />
    </form>
  );
}

export function BatchActions({ id, used }: { id: string; used: number }) {
  const [state, action] = useActionState(updateFactoryBatch, undefined);
  return (
    <form action={action} className="space-y-2">
      <input type="hidden" name="id" value={id} />
      <div className="flex flex-wrap items-end gap-2">
        <div className="w-24">
          <label className="label" htmlFor={`quota-${id}`}>New quota</label>
          <input id={`quota-${id}`} name="quota" inputMode="numeric" placeholder={`≥ ${used}`} className="input" />
        </div>
        <div className="w-24">
          <label className="label" htmlFor={`hours-${id}`}>Hours</label>
          <input id={`hours-${id}`} name="hours" inputMode="numeric" placeholder="72" className="input" />
        </div>
        <button type="submit" name="intent" value="update" className="btn-secondary">Update</button>
        <button type="submit" name="intent" value="close" className="btn-danger"
          onClick={(e) => { if (!window.confirm("Close this batch now? PrimeBooks that have not started fall back to manual setup.")) e.preventDefault(); }}>
          Close batch
        </button>
      </div>
      <FormMessage state={state} />
    </form>
  );
}
