"use client";
import { useState, useTransition } from "react";
import Image from "next/image";
import { AppWindow, Check, Download, ExternalLink, Link2, LoaderCircle, RefreshCw, Search, Star, Upload } from "lucide-react";
import { importFdroidApp, lookupAppLink, refreshAppDetails, searchCatalogue, type LookupResult, type SearchResult } from "@/app/(app)/apps/catalogue-actions";
import type { AppListing } from "@/lib/app-catalogue";
import { HubUpload } from "./hub-forms";

type Tab = "play" | "fdroid" | "upload";

function Message({ state }: { state?: { error?: string; ok?: string } }) {
  if (!state?.error && !state?.ok) return null;
  return <p role={state.error ? "alert" : "status"} className={`text-xs ${state.error ? "text-red-700" : "text-emerald-700"}`}>{state.error || state.ok}</p>;
}

function StoreIcon({ src, title, size = 56 }: { src?: string | null; title: string; size?: number }) {
  return <span className="store-admin-icon" style={{ width: size, height: size }}>
    {src ? <Image unoptimized src={src} alt={title} width={size} height={size} className="size-full object-cover" /> : <AppWindow size={size / 2.2} className="text-brand-500" />}
  </span>;
}

function ListingPreview({ listing, lookup, schoolId, superAdmin }: { listing: AppListing; lookup: LookupResult; schoolId: string; superAdmin: boolean }) {
  const [pending, start] = useTransition();
  const [result, setResult] = useState<{ error?: string; ok?: string }>();
  const [preinstall, setPreinstall] = useState(false), [shared, setShared] = useState(false);
  const owned = (lookup.inLibrary || []).length > 0;
  return <article className="store-listing">
    <div className="flex gap-4">
      <StoreIcon src={listing.iconUrl} title={listing.title} size={72} />
      <div className="min-w-0 flex-1">
        <h3 className="text-base font-semibold leading-6 text-ink">{listing.title}</h3>
        <p className="text-xs font-medium text-brand-700">{listing.developer || (listing.source === "fdroid" ? "F-Droid · open source" : "Google Play")}</p>
        <p className="mt-1 flex flex-wrap items-center gap-x-3 gap-y-1 text-[11px] text-muted">
          {listing.rating && <span className="inline-flex items-center gap-1"><Star size={11} className="fill-amber-400 text-amber-400" />{listing.rating}</span>}
          <span>{listing.category}</span>{listing.versionName && <span>v{listing.versionName}</span>}
          <span className="font-mono">{listing.packageName}</span>
          <a className="inline-flex items-center gap-1 text-brand-700" href={listing.url} target="_blank" rel="noreferrer">Store page<ExternalLink size={11} /></a>
        </p>
      </div>
    </div>
    {listing.screenshots.length > 0 && <div className="store-shots">{listing.screenshots.map(src => <Image key={src} unoptimized src={src} alt="" width={263} height={148} />)}</div>}
    {listing.description && <p className="line-clamp-4 whitespace-pre-line text-xs leading-5 text-muted">{listing.description}</p>}
    {owned ? <p className="flex items-center gap-2 rounded-xl bg-emerald-50 p-3 text-xs text-emerald-800"><Check size={14} />Already in the App Store{lookup.updated ? ". Its icon, description and category were updated from this listing." : "."}</p>
      : listing.source === "fdroid" ? <div className="flex flex-wrap items-center gap-4 rounded-xl bg-brand-50 p-3">
        <label className="flex items-center gap-2 text-xs"><input type="checkbox" checked={preinstall} onChange={e => setPreinstall(e.target.checked)} />Install on every PrimeBook</label>
        {superAdmin && <label className="flex items-center gap-2 text-xs"><input type="checkbox" checked={shared} onChange={e => setShared(e.target.checked)} />Shared RoboKorda library</label>}
        <button className="btn-primary" disabled={pending} onClick={() => start(async () => setResult(await importFdroidApp({ packageName: listing.packageName, preinstall, shared })))}>
          {pending ? <LoaderCircle size={14} className="animate-spin" /> : <Download size={14} />}{pending ? "Downloading and checking..." : "Add to App Store"}</button>
        <Message state={result} />
      </div>
      : <div className="space-y-3 rounded-xl border border-dashed border-brand-100 p-4">
        <p className="text-xs text-muted"><b className="text-ink">One more step:</b> PrimeBooks have no Google Play, so upload this app&apos;s APK once (from the developer&apos;s official download). PrimeSecure checks the file is <span className="font-mono">{listing.packageName}</span> and uses this listing&apos;s icon and description automatically.</p>
        <HubUpload kind="app" schoolId={schoolId} superAdmin={superAdmin} />
      </div>}
  </article>;
}

export function AddApps({ schoolId, superAdmin, startOpen }: { schoolId: string; superAdmin: boolean; startOpen: boolean }) {
  const [tab, setTab] = useState<Tab>("play");
  const [pending, start] = useTransition();
  const [link, setLink] = useState(""), [lookup, setLookup] = useState<LookupResult>();
  const [query, setQuery] = useState(""), [search, setSearch] = useState<SearchResult>();
  const [imports, setImports] = useState<Record<string, { error?: string; ok?: string } | "busy">>({});
  const tabs: [Tab, string, React.ReactNode][] = [["play", "Google Play link", <Link2 key="p" size={14} />], ["fdroid", "Browse open-source apps", <Search key="f" size={14} />], ["upload", "Upload APK", <Upload key="u" size={14} />]];
  return <details className="card overflow-hidden" open={startOpen}>
    <summary className="flex cursor-pointer items-center justify-between gap-3 p-4"><span><span className="text-sm font-semibold text-ink">Add apps</span><span className="ml-2 text-xs text-muted">Students only ever see apps you approve here.</span></span><span className="btn-primary">+ Add apps</span></summary>
    <div className="border-t border-line p-4">
      <div role="tablist" className="store-tabs">{tabs.map(([id, label, icon]) => <button key={id} role="tab" type="button" aria-selected={tab === id} onClick={() => setTab(id)}>{icon}{label}</button>)}</div>
      {tab === "play" && <div className="mt-4 space-y-4">
        <form className="flex flex-wrap gap-2" onSubmit={e => { e.preventDefault(); start(async () => setLookup(await lookupAppLink(link))); }}>
          <input value={link} onChange={e => setLink(e.target.value)} required aria-label="Google Play or F-Droid link" placeholder="Paste a Google Play link, e.g. https://play.google.com/store/apps/details?id=com.duolingo" className="input min-w-64 flex-1" />
          <button className="btn-primary" disabled={pending}>{pending ? <LoaderCircle size={14} className="animate-spin" /> : <Search size={14} />}Look up</button>
        </form>
        <Message state={lookup?.error ? lookup : undefined} />
        {lookup?.listing && <ListingPreview key={lookup.listing.packageName} listing={lookup.listing} lookup={lookup} schoolId={schoolId} superAdmin={superAdmin} />}
      </div>}
      {tab === "fdroid" && <div className="mt-4 space-y-4">
        <p className="text-xs text-muted">Free, open-source apps from F-Droid install fully automatically: PrimeSecure downloads the app, checks it and publishes it.</p>
        <form className="flex flex-wrap gap-2" onSubmit={e => { e.preventDefault(); start(async () => setSearch(await searchCatalogue(query))); }}>
          <input value={query} onChange={e => setQuery(e.target.value)} required minLength={2} aria-label="Search open-source apps" placeholder="Search, e.g. calculator, chess, dictionary" className="input min-w-64 flex-1" />
          <button className="btn-primary" disabled={pending}>{pending ? <LoaderCircle size={14} className="animate-spin" /> : <Search size={14} />}Search</button>
        </form>
        <Message state={search?.error ? search : undefined} />
        {search?.results && (search.results.length ? <div className="grid gap-3 md:grid-cols-2 xl:grid-cols-3">{search.results.map(app => {
          const state = imports[app.packageName];
          return <article key={app.packageName} className="store-admin-card">
            <StoreIcon src={app.iconUrl} title={app.title} />
            <div className="min-w-0 flex-1"><h3 className="truncate text-sm font-semibold text-ink" title={app.title}>{app.title}</h3><p className="line-clamp-2 text-[11px] leading-4 text-muted">{app.summary}</p>
              <div className="mt-2 flex items-center gap-2">{app.inLibrary || (state && state !== "busy" && state.ok) ? <span className="store-pill ok"><Check size={11} />In App Store</span>
                : <button className="btn-secondary" disabled={state === "busy"} onClick={async () => { setImports(s => ({ ...s, [app.packageName]: "busy" })); const r = await importFdroidApp({ packageName: app.packageName, preinstall: false, shared: false }); setImports(s => ({ ...s, [app.packageName]: r })); }}>
                  {state === "busy" ? <LoaderCircle size={12} className="animate-spin" /> : <Download size={12} />}{state === "busy" ? "Adding..." : "Add"}</button>}
                <a className="text-[11px] text-brand-700" href={app.url} target="_blank" rel="noreferrer">Details</a></div>
              {state && state !== "busy" && state.error && <p className="mt-1 text-[11px] text-red-700">{state.error}</p>}
            </div>
          </article>;
        })}</div> : <p className="text-xs text-muted">No open-source apps match. Try another word.</p>)}
      </div>}
      {tab === "upload" && <div className="mt-4 space-y-3"><p className="text-xs text-muted">Name, version and package are read from the file. If the app is on Google Play, its icon, description and category are added automatically.</p><HubUpload key={schoolId} kind="app" schoolId={schoolId} superAdmin={superAdmin} /></div>}
    </div>
  </details>;
}

export function RefreshDetails({ ids, label }: { ids: string[]; label: string }) {
  const [pending, start] = useTransition();
  const [state, setState] = useState<{ error?: string; ok?: string }>();
  if (!ids.length) return null;
  return <span className="inline-flex flex-wrap items-center gap-2">
    <button type="button" className="btn-secondary" disabled={pending} onClick={() => start(async () => setState(await refreshAppDetails(ids)))}>
      <RefreshCw size={12} className={pending ? "animate-spin" : ""} />{pending ? "Updating..." : label}</button><Message state={state} />
  </span>;
}
