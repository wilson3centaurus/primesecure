"use client";
import { useMemo, useState, useTransition } from "react";
import { LoaderCircle, Search, Trash2, X } from "lucide-react";
import { addAppRemovals, deleteAppRemoval, type RemovalResult } from "@/app/(app)/apps/removal-actions";

export type SeenApp = { package: string; label: string; devices: number; inStore: boolean };
type Listed = { id: string; package: string; label: string; everyPrimeBook: boolean; still: number; inStore: boolean };

function Message({ state }: { state?: RemovalResult }) {
  if (!state?.error && !state?.ok) return null;
  return <p role={state.error ? "alert" : "status"} className={`text-xs ${state.error ? "text-red-700" : "text-emerald-700"}`}>{state.error || state.ok}</p>;
}

export function RemovalList({ items, total, superAdmin }: { items: Listed[]; total: number; superAdmin: boolean }) {
  const [pending, start] = useTransition();
  const [busy, setBusy] = useState<string>();
  const [result, setResult] = useState<RemovalResult>();
  if (!items.length) return <p className="mt-4 rounded-xl border border-dashed border-line p-6 text-center text-xs text-muted">Nothing on the list yet. Pick apps below.</p>;
  return <div className="mt-4 space-y-3">
    <Message state={result} />
    <ul className="divide-y divide-line rounded-xl border border-line">
      {items.map(item => {
        const editable = !item.everyPrimeBook || superAdmin;
        return <li key={item.id} className="flex flex-wrap items-center gap-3 p-3">
          <div className="min-w-0 flex-1">
            <p className="truncate text-xs font-semibold text-ink">{item.label || item.package}</p>
            <p className="truncate font-mono text-[10px] text-muted">{item.package}</p>
          </div>
          <span className={`store-pill ${item.everyPrimeBook ? "brand" : ""}`}>{item.everyPrimeBook ? "Every PrimeBook" : "This school"}</span>
          {item.inStore
            ? <span className="store-pill" title="Approved in the App Store, so PrimeBooks keep it">Kept: in App Store</span>
            : <span className={`store-pill ${item.still ? "" : "ok"}`} title="From the latest check-ins">{item.still ? `Still on ${item.still}${total ? ` of ${total}` : ""}` : "Removed everywhere reported"}</span>}
          {editable && <button type="button" className="btn-secondary" disabled={pending} aria-label={`Stop removing ${item.label || item.package}`}
            onClick={() => { setBusy(item.id); start(async () => { setResult(await deleteAppRemoval(item.id)); setBusy(undefined); }); }}>
            {pending && busy === item.id ? <LoaderCircle size={12} className="animate-spin" /> : <X size={12} />}Stop removing
          </button>}
        </li>;
      })}
    </ul>
  </div>;
}

export function SeenAppsPicker({ apps, total, superAdmin, defaultEvery }: { apps: SeenApp[]; total: number; superAdmin: boolean; defaultEvery: boolean }) {
  const [query, setQuery] = useState("");
  const [hideStore, setHideStore] = useState(true);
  const [selected, setSelected] = useState<Set<string>>(new Set());
  const [every, setEvery] = useState(defaultEvery);
  const [manual, setManual] = useState("");
  const [pending, start] = useTransition();
  const [result, setResult] = useState<RemovalResult>();
  const shown = useMemo(() => {
    const words = query.toLowerCase().split(/\s+/).filter(Boolean);
    return apps.filter(a => (!hideStore || !a.inStore) && words.every(w => `${a.label} ${a.package}`.toLowerCase().includes(w)));
  }, [apps, query, hideStore]);
  const toggle = (pkg: string) => setSelected(prev => { const next = new Set(prev); if (next.has(pkg)) next.delete(pkg); else next.add(pkg); return next; });
  const submit = (list: { package: string; label?: string }[]) => start(async () => {
    const answer = await addAppRemovals({ everyPrimeBook: every, apps: list });
    setResult(answer);
    if (!answer.error) { setSelected(new Set()); setManual(""); }
  });
  const chosen = apps.filter(a => selected.has(a.package));
  return <div className="mt-4 space-y-3">
    <div className="flex flex-wrap items-center gap-3">
      <label className="flex min-w-48 flex-1 items-center gap-2 rounded-xl border border-line px-3 py-2"><Search size={14} className="text-muted" />
        <input value={query} onChange={e => setQuery(e.target.value)} placeholder="Search by app name or package…" aria-label="Search apps found on PrimeBooks" className="w-full min-w-0 bg-transparent text-xs outline-none" /></label>
      <label className="flex items-center gap-2 text-xs text-muted"><input type="checkbox" checked={hideStore} onChange={e => setHideStore(e.target.checked)} />Hide App Store apps</label>
    </div>
    {!apps.length && <p className="rounded-xl border border-dashed border-line p-6 text-center text-xs text-muted">{total ? "Every app found is already on the removal list." : "No PrimeBook has reported its apps yet. Lists arrive with each check-in."}</p>}
    {apps.length > 0 && <div className="max-h-[28rem] overflow-y-auto rounded-xl border border-line">
      <table className="w-full text-left text-xs">
        <thead className="sticky top-0 bg-panel text-[11px] text-muted"><tr><th className="w-8 p-2"><span className="sr-only">Choose</span></th><th className="p-2">App</th><th className="p-2 text-right">On PrimeBooks</th></tr></thead>
        <tbody className="divide-y divide-line">
          {shown.slice(0, 400).map(app => <tr key={app.package} className={selected.has(app.package) ? "bg-brand-50/60" : undefined}>
            <td className="p-2"><input type="checkbox" checked={selected.has(app.package)} onChange={() => toggle(app.package)} aria-label={`Choose ${app.label}`} /></td>
            <td className="p-2"><p className="font-medium text-ink">{app.label}{app.inStore && <span className="store-pill ml-2">In App Store</span>}</p><p className="font-mono text-[10px] text-muted">{app.package}</p></td>
            <td className="p-2 text-right tabular-nums text-muted">{app.devices}{total ? ` / ${total}` : ""}</td>
          </tr>)}
          {!shown.length && <tr><td colSpan={3} className="p-6 text-center text-muted">No matching apps.</td></tr>}
        </tbody>
      </table>
    </div>}
    <details className="text-xs"><summary className="cursor-pointer text-brand-700">Add by package name</summary>
      <div className="mt-2 flex flex-wrap gap-2"><input value={manual} onChange={e => setManual(e.target.value)} placeholder="com.example.game, com.other.app" aria-label="Package names" className="input min-w-64 flex-1 text-xs" />
        <button type="button" className="btn-secondary" disabled={pending || !manual.trim()} onClick={() => submit(manual.split(/[\s,]+/).filter(Boolean).map(p => ({ package: p })))}>Add to removal list</button></div>
    </details>
    <div className="flex flex-wrap items-center gap-3 border-t border-line pt-3">
      {superAdmin && <label className="flex items-center gap-2 text-xs"><input type="checkbox" checked={every} onChange={e => setEvery(e.target.checked)} />Every PrimeBook (all schools)</label>}
      <button type="button" className="btn-primary" disabled={pending || !chosen.length}
        onClick={() => { if (confirm(`Remove ${chosen.length} ${chosen.length === 1 ? "app" : "apps"} from ${every ? "every PrimeBook in every school" : "this school's PrimeBooks"}? Their app data on the PrimeBooks is deleted.`)) submit(chosen.map(a => ({ package: a.package, label: a.label }))); }}>
        {pending ? <LoaderCircle size={14} className="animate-spin" /> : <Trash2 size={14} />}Remove {chosen.length || ""} from {every ? "every PrimeBook" : "this school's PrimeBooks"}
      </button>
      <Message state={result} />
    </div>
  </div>;
}
