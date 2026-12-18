"use client";
import { useActionState, useState } from "react";
import { Eye, EyeOff, Lock, Trash2, Wifi } from "lucide-react";
import { deleteWifiNetwork, saveWifiNetwork, saveWifiSettings } from "@/app/(app)/settings/actions";
import { FormMessage } from "./form-message";
import { SubmitButton } from "./submit-button";

export type WifiNetwork = { id: string; school_id: string | null; ssid: string; password: string | null; hidden: boolean; note: string | null };

function NetworkRow({ network }: { network: WifiNetwork }) {
  const [shown, setShown] = useState(false);
  const [state, action] = useActionState(deleteWifiNetwork, undefined);
  return <li className="flex flex-wrap items-center gap-3 rounded-lg border border-line bg-panel p-3">
    {network.password ? <Lock className="h-4 w-4 text-slate-400" aria-label="Password protected" /> : <Wifi className="h-4 w-4 text-emerald-600" aria-label="Open network" />}
    <div className="min-w-0 flex-1">
      <p className="truncate text-sm font-semibold">{network.ssid}{network.hidden && <span className="ml-2 rounded-full bg-slate-100 px-2 py-0.5 text-[11px] font-normal text-slate-600">hidden</span>}</p>
      <p className="text-xs text-slate-500">{network.password ? <>Password: <span className="font-mono">{shown ? network.password : "••••••••"}</span>
        <button type="button" onClick={() => setShown(!shown)} className="ml-2 inline-flex items-center text-slate-400 hover:text-slate-700" aria-label={shown ? "Hide password" : "Show password"}>{shown ? <EyeOff className="h-3.5 w-3.5" /> : <Eye className="h-3.5 w-3.5" />}</button></> : "Open network, no password"}
        {network.note && <> · {network.note}</>}</p>
    </div>
    <form action={action} className="flex items-center gap-2"><input type="hidden" name="id" value={network.id} />
      <SubmitButton className="btn-secondary !px-2" confirm={`Remove “${network.ssid}”? PrimeBooks forget it at their next check-in.`}><Trash2 className="h-4 w-4" /><span className="sr-only">Remove</span></SubmitButton>
      <FormMessage state={state} /></form>
  </li>;
}

function AddNetwork({ everyone }: { everyone?: boolean }) {
  const [state, action] = useActionState(saveWifiNetwork, undefined);
  const [show, setShow] = useState(false);
  return <form action={action} className="grid gap-3 md:grid-cols-2">
    {everyone && <input type="hidden" name="scope" value="everyone" />}
    <label className="label">Wi-Fi name (SSID)<input name="ssid" required maxLength={32} className="input mt-1" placeholder="e.g. Rusko-Staff" autoComplete="off" /></label>
    <label className="label">Password<span className="relative mt-1 block"><input name="password" type={show ? "text" : "password"} minLength={8} maxLength={63} className="input pr-10" placeholder="Blank for an open network" autoComplete="new-password" />
      <button type="button" onClick={() => setShow(!show)} className="absolute inset-y-0 right-2 text-slate-400 hover:text-slate-700" aria-label={show ? "Hide password" : "Show password"}>{show ? <EyeOff className="h-4 w-4" /> : <Eye className="h-4 w-4" />}</button></span></label>
    <label className="label">Note (optional)<input name="note" maxLength={120} className="input mt-1" placeholder="e.g. Library router, block B" /></label>
    <label className="flex items-center gap-2 self-end pb-2 text-xs"><input type="checkbox" name="hidden" className="accent-violet-600" />The network is hidden (doesn’t show in the Wi-Fi list)</label>
    <div className="flex items-center gap-4 md:col-span-2"><SubmitButton pending="Saving…">Save network</SubmitButton><FormMessage state={state} /></div>
  </form>;
}

export function WifiSettings({ autoOpen, savedOn, networks, fleetNetworks, superAdmin, schoolName }: {
  autoOpen: boolean; savedOn: boolean; networks: WifiNetwork[]; fleetNetworks: WifiNetwork[]; superAdmin: boolean; schoolName: string;
}) {
  const [state, action] = useActionState(saveWifiSettings, undefined);
  return <div className="max-w-4xl space-y-5">
    <form action={action} className="card p-5">
      <h2 className="text-sm font-semibold">Let PrimeBooks find Wi-Fi on their own</h2>
      <p className="mt-1 text-xs text-slate-500">Because nobody wants to walk around a school typing Wi-Fi passwords into 300 PrimeBooks. Needs PrimeSecure 0.9.64 or newer.</p>
      <div className="mt-4 grid gap-3 md:grid-cols-2">
        <label className="flex items-start gap-3 rounded-lg border border-line bg-panel p-3"><input type="checkbox" name="wifi_saved_networks" defaultChecked={savedOn} className="mt-1 accent-violet-600" /><span><b className="text-xs">Save school Wi-Fi on PrimeBooks</b>
          <span className="mt-1 block text-xs text-slate-500">Every PrimeBook of {schoolName} learns the networks below the moment it touches any internet, even at the RoboKorda factory before it ships. When one comes into range, it joins by itself, even if it has never been there before. Students can’t change or forget them.</span></span></label>
        <label className="flex items-start gap-3 rounded-lg border border-line bg-panel p-3"><input type="checkbox" name="wifi_auto_open" defaultChecked={autoOpen} className="mt-1 accent-violet-600" /><span><b className="text-xs">Join open Wi-Fi automatically</b>
          <span className="mt-1 block text-xs text-slate-500">With no working internet, a PrimeBook tries nearby open networks (no password), strongest first, and keeps the first one that really reaches the internet. Networks with a sign-in page or no internet are skipped. Open Wi-Fi isn’t encrypted; PrimeSecure itself always uses secure connections.</span></span></label>
      </div>
      <div className="mt-4 rounded-lg bg-slate-50 p-3 text-xs text-slate-600"><b>Who wins when several are around?</b> A network the student picked that works is never replaced. Without working internet, the PrimeBook joins whichever saved school network is in range (Android does this by itself, all day, in the background). If none is, it tries open networks.</div>
      <div className="mt-4 flex items-center gap-4"><SubmitButton>Save Wi-Fi settings</SubmitButton><FormMessage state={state} /></div>
    </form>

    <section className="card p-5">
      <h2 className="text-sm font-semibold">Saved networks for {schoolName}</h2>
      <p className="mt-1 mb-4 text-xs text-slate-500">Tip: if the school’s Wi-Fi isn’t set up yet, pick a name and password here and ask the school to create exactly that network. The PrimeBooks arrive already knowing it. Up to 20 networks.{!savedOn && <b className="text-amber-700"> “Save school Wi-Fi on PrimeBooks” is off, so these stay on the dashboard for now.</b>}</p>
      {networks.length ? <ul className="mb-5 space-y-2">{networks.map((n) => <NetworkRow key={n.id} network={n} />)}</ul> : <p className="mb-5 rounded-lg border border-dashed border-line p-4 text-center text-xs text-slate-500">No saved networks yet. Add the school’s Wi-Fi below.</p>}
      <AddNetwork />
    </section>

    {superAdmin && <section className="card p-5">
      <h2 className="text-sm font-semibold">Every PrimeBook (RoboKorda)</h2>
      <p className="mt-1 mb-4 text-xs text-slate-500">Sent to all school PrimeBooks in every school, whatever the school switch says, e.g. the factory network or a RoboKorda field-team hotspot. Private PrimeBooks never get any of these.</p>
      {fleetNetworks.length ? <ul className="mb-5 space-y-2">{fleetNetworks.map((n) => <NetworkRow key={n.id} network={n} />)}</ul> : <p className="mb-5 rounded-lg border border-dashed border-line p-4 text-center text-xs text-slate-500">None yet.</p>}
      <AddNetwork everyone />
    </section>}
  </div>;
}
