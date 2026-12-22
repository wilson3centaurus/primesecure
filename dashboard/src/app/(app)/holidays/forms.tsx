"use client";

import { useActionState, useTransition, useState } from "react";
import { FormMessage } from "@/components/form-message";
import { SubmitButton } from "@/components/submit-button";
import { MODE_LABEL, type HolidayPeriod, type HolidayProfile, type HolidaySchool } from "@/lib/holiday";
import type { FormState } from "@/lib/types";
import { deletePeriod, runNow, saveProfile, savePeriod, setSchoolMode } from "./actions";

const OPTIONS: [keyof Omit<HolidayProfile, "enabled">, string, string][] = [
  ["relax_usb", "USB storage and USB file transfer", "Flash drives and cable transfers work."],
  ["relax_bluetooth", "Bluetooth and Bluetooth sharing", "Headphones, speakers and file sharing work."],
  ["relax_apps", "Apps", "Hidden or blocked apps come back, the school's \"approved apps only\" list is paused, file managers return."],
  ["relax_settings", "Android Settings and network settings", "Students can change Wi-Fi and device settings."],
  ["relax_installs", "Installing apps from other sources", "Normally stays off: this lets students install anything."],
  ["relax_web", "Web filter", "Normally stays off: the school's web filter keeps working."],
];

export function ProfileForm({ profile }: { profile: HolidayProfile }) {
  const [state, action] = useActionState(saveProfile, undefined);
  const flag: Record<string, boolean> = { enabled: profile.enabled, usb: profile.relax_usb, bluetooth: profile.relax_bluetooth, apps: profile.relax_apps, settings: profile.relax_settings, installs: profile.relax_installs, web: profile.relax_web };
  return (
    <form action={action} className="space-y-4">
      <label className="flex items-start gap-3 rounded-lg bg-amber-50 p-3 text-sm">
        <input type="checkbox" name="enabled" defaultChecked={profile.enabled} className="mt-1" />
        <span><strong>Holiday profiles are allowed</strong><span className="block text-xs text-slate-600">The master switch. Untick it and no PrimeBook anywhere relaxes, whatever the calendar or the test buttons say.</span></span>
      </label>
      <fieldset className="grid gap-3 sm:grid-cols-2">
        <legend className="mb-2 text-sm font-medium">What a holiday relaxes</legend>
        {OPTIONS.map(([key, title, hint]) => {
          const name = key.replace("relax_", "");
          return (
            <label key={key} className="flex items-start gap-3 text-sm">
              <input type="checkbox" name={name} defaultChecked={flag[name]} className="mt-1" />
              <span>{title}<span className="block text-xs text-slate-500">{hint}</span></span>
            </label>
          );
        })}
      </fieldset>
      <p className="text-xs text-slate-500">Always kept as the school set them: factory-reset block, debugging block, extra user accounts, and the PrimeSecure agent itself. Nothing in a school&apos;s saved policy is changed; when the holiday ends it simply applies again.</p>
      <div className="flex items-center gap-3"><SubmitButton pending="Saving…">Save holiday profile</SubmitButton><FormMessage state={state} /></div>
    </form>
  );
}

export function SchoolRow({ school }: { school: HolidaySchool }) {
  const [state, action] = useActionState(setSchoolMode, undefined);
  return (
    <form action={action} className="flex flex-wrap items-center gap-3 p-4">
      <input type="hidden" name="school" value={school.id} />
      <div className="min-w-48 flex-1">
        <div className="font-medium">{school.name}</div>
        <div className="text-xs text-slate-500">
          {school.devices} PrimeBook{school.devices === 1 ? "" : "s"} ·{" "}
          {school.active ? <span className="font-medium text-green-700">on holiday now</span> : "school policy applies now"}
        </div>
      </div>
      <select name="mode" defaultValue={school.mode} className="input w-72" aria-label={`Holiday mode for ${school.name}`}>
        {(Object.keys(MODE_LABEL) as HolidaySchool["mode"][]).map((m) => <option key={m} value={m}>{MODE_LABEL[m]}</option>)}
      </select>
      <SubmitButton className="btn-secondary py-1.5" pending="…">Save</SubmitButton>
      <FormMessage state={state} />
    </form>
  );
}

function PeriodFields({ p, schools }: { p?: HolidayPeriod; schools: HolidaySchool[] }) {
  return (
    <div className="grid gap-3 sm:grid-cols-6">
      <div className="sm:col-span-2"><label className="label">Name</label><input name="name" defaultValue={p?.name} required maxLength={80} className="input" placeholder="August holiday 2028" /></div>
      <div><label className="label">First day</label><input type="date" name="starts_on" defaultValue={p?.starts_on} required className="input" /></div>
      <div><label className="label">Last day</label><input type="date" name="ends_on" defaultValue={p?.ends_on} required className="input" /></div>
      <div className="sm:col-span-2"><label className="label">Applies to</label>
        <select name="school" defaultValue={p?.school_id ?? ""} className="input"><option value="">Every school</option>{schools.map((s) => <option key={s.id} value={s.id}>{s.name} only</option>)}</select></div>
      <div className="sm:col-span-4"><label className="label">Where the dates come from</label><input name="source" defaultValue={p?.source} maxLength={300} className="input" placeholder="Ministry 2028 School Calendar" /></div>
      <label className="flex items-center gap-2 text-sm sm:col-span-2"><input type="checkbox" name="confirmed" defaultChecked={p ? p.confirmed : true} />Confirmed (only confirmed holidays act)</label>
    </div>
  );
}

export function PeriodRow({ p, schools, schoolName }: { p: HolidayPeriod; schools: HolidaySchool[]; schoolName: string }) {
  const [saveState, save] = useActionState(savePeriod, undefined);
  const [delState, del] = useActionState(deletePeriod, undefined);
  const [open, setOpen] = useState(false);
  return (
    <div className="p-4">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div>
          <div className="font-medium">{p.name}{!p.confirmed && <span className="ml-2 rounded-full bg-amber-100 px-2 py-0.5 text-xs text-amber-800">not confirmed: does nothing</span>}</div>
          <div className="text-xs text-slate-500">{p.starts_on} to {p.ends_on} · {schoolName}{p.source && ` · ${p.source}`}</div>
        </div>
        <div className="flex items-center gap-3">
          <button type="button" className="btn-secondary py-1.5" onClick={() => setOpen(!open)}>{open ? "Close" : "Edit"}</button>
          <form action={del}><input type="hidden" name="id" value={p.id} />
            <SubmitButton className="text-sm text-red-600 underline" pending="…" confirm={`Delete ${p.name}?`}>Delete</SubmitButton></form>
        </div>
      </div>
      {open && (
        <form action={save} className="mt-4 space-y-3 rounded-lg bg-slate-50 p-3">
          <input type="hidden" name="id" value={p.id} />
          <PeriodFields p={p} schools={schools} />
          <div className="flex items-center gap-3"><SubmitButton pending="Saving…">Save changes</SubmitButton><FormMessage state={saveState} /></div>
        </form>
      )}
      <FormMessage state={delState} />
    </div>
  );
}

export function AddPeriod({ schools }: { schools: HolidaySchool[] }) {
  const [state, action] = useActionState(savePeriod, undefined);
  return (
    <form action={action} className="space-y-3">
      <PeriodFields schools={schools} />
      <div className="flex items-center gap-3"><SubmitButton pending="Adding…">Add holiday</SubmitButton><FormMessage state={state} /></div>
    </form>
  );
}

export function RunNow() {
  const [state, setState] = useState<FormState>();
  const [pending, start] = useTransition();
  return (
    <div className="flex items-center gap-3">
      <button type="button" className="btn-secondary" disabled={pending} onClick={() => start(async () => setState(await runNow()))}>{pending ? "Checking…" : "Check now"}</button>
      <FormMessage state={state} />
    </div>
  );
}
