"use client";

import { useActionState } from "react";
import { PartyPopper } from "lucide-react";
import { FormMessage } from "@/components/form-message";
import { dateTime } from "@/lib/format";
import type { DeviceHoliday } from "@/lib/holiday";
import { setDeviceHoliday } from "../../holidays/actions";

const WHY: Record<DeviceHoliday["why"], string> = {
  switched_off: "Holiday profiles are switched off for everyone.",
  device_off: "Stopped on this PrimeBook: the school's policy applies, even in the holidays.",
  device_on: "Started on this PrimeBook for testing.",
  school_on: "The school is on holiday (switched on by RoboKorda).",
  calendar: "The school holidays are on, following the term calendar.",
  term_time: "Term time: the school's policy applies.",
  school_off: "Holiday profiles are off for this school, so the school's policy applies.",
  no_school: "This PrimeBook is not assigned to a school.",
};

/** Holiday profile for one PrimeBook. Everyone who can see it sees the status; RoboKorda admins get the test buttons. */
export function HolidayPanel({ deviceId, holiday, canControl }: { deviceId: string; holiday: DeviceHoliday; canControl: boolean }) {
  const [state, action] = useActionState(setDeviceHoliday, undefined);
  return (
    <section className="card p-4" aria-label="Holiday profile">
      <div className="flex items-start gap-3">
        <PartyPopper size={18} className={`mt-0.5 shrink-0 ${holiday.active ? "text-green-600" : "text-slate-400"}`} />
        <div>
          <h2 className="font-semibold">Holiday profile</h2>
          <p className="mt-1 text-sm">
            {holiday.active ? <span className="font-medium text-green-700">On holiday now</span> : <span className="font-medium">School policy applies</span>}
            {holiday.active && holiday.period ? ` · ${holiday.period}` : ""}
          </p>
          <p className="mt-1 text-xs leading-5 text-slate-500">
            {WHY[holiday.why]}
            {holiday.until ? ` Ends ${dateTime(holiday.until)} at the latest.` : ""}
            {holiday.ends_on ? ` Holiday runs to ${holiday.ends_on}.` : ""}
          </p>
        </div>
      </div>
      {canControl && (
        <form action={action} className="mt-3 flex flex-wrap items-center gap-2 border-t border-slate-100 pt-3">
          <input type="hidden" name="device" value={deviceId} />
          <button name="state" value="on" className="btn-primary py-1.5" disabled={holiday.override?.state === "on" && holiday.active}>Start holiday profile now</button>
          <button name="state" value="off" className="btn-secondary py-1.5" disabled={holiday.override?.state === "off"}>Stop holiday profile</button>
          {holiday.override && <button name="state" value="clear" className="text-sm underline">Follow the school again</button>}
          <FormMessage state={state} />
        </form>
      )}
      {canControl && <p className="mt-2 text-xs text-slate-500">For testing. Starting lasts 24 hours at most; the PrimeBook picks it up within a minute or two while online.</p>}
    </section>
  );
}
