import { canManage, getCurrentSchool, requireStaff } from "@/lib/auth";
import { createClient } from "@/lib/supabase/server";
import { DeleteHubAppButton, HubItemAction, HubSettingsForm, HubUpload } from "./hub-forms";
import { WallpaperDeleteButton } from "./wallpaper-delete";
import { PageHeader } from "./page-header";
import { dateTime } from "@/lib/format";
import Image from "next/image";
import { FolderLibrary } from "./folder-library";
import { AppWindow, Search, ArrowDownToLine, MoreHorizontal, ExternalLink } from "lucide-react";
import Link from "next/link";
import Form from "next/form";
import {AppDefault} from "./app-default";
import {AddApps,RefreshDetails} from "./app-catalogue";
import {filterApps} from "@/lib/app-library-filters";
import {readAllPages} from "@/lib/read-all-pages";

export async function HubLibrary({ kind,settingsOnly=false,query="",page=1,status="all",install="all",category="" }: { kind: "resource" | "wallpaper" | "app";settingsOnly?:boolean;query?:string;page?:number;status?:string;install?:string;category?:string }) {
  const staff = await requireStaff(); const school = await getCurrentSchool();
  if (!school) return <PageHeader title="Student library" description="Create a school first." />;
  const supabase = await createClient();
  const [{ data: rows, error }, { data: access }, { data: settings },{data:groups},{data:folders,error:folderError},{data:appDefaults,error:defaultsError}] = await Promise.all([
    readAllPages((start,end)=>supabase.from("hub_items").select("id,title,description,package_name,version_name,size,published,school_id,preinstall,storage_path,source_url,created_at,form_level,subject,category,mime_type").eq("kind", kind).or(`school_id.is.null,school_id.eq.${school.id}`).order("created_at", { ascending: false }).order('id').range(start,end)),
    readAllPages((start,end)=>supabase.from("hub_access").select("item_id").eq("school_id", school.id).order('item_id').range(start,end)),
    kind==='wallpaper'?supabase.from("hub_settings").select("*").or(`scope.eq.global,school_id.eq.${school.id}`):Promise.resolve({data:[]}),
    kind==='resource'?supabase.from("school_classes").select("form_level,class_name").eq("school_id",school.id):Promise.resolve({data:[]}),
    kind==='resource'?supabase.from('hub_folders').select('path,school_id').or(`school_id.is.null,school_id.eq.${school.id}`):Promise.resolve({data:[],error:null}),
    kind==='app'?supabase.from("hub_app_defaults").select("item_id,preinstall").eq("school_id",school.id):Promise.resolve({data:[],error:null}),
  ]);
  type Item={id:string;title:string;description:string;package_name:string;version_name:string;size:number;published:boolean;school_id:string|null;preinstall:boolean;storage_path:string;source_url:string|null;created_at:string;form_level:string;subject:string;category:string;icon_data?:string;mime_type?:string};
  const items=(rows??[]) as Item[];
  const enabled = new Set((access || []).map(a => a.item_id));
  const overrides=new Map((appDefaults||[]).map(d=>[d.item_id,d.preinstall as boolean]));
  items.forEach(item=>{if(overrides.has(item.id))item.preinstall=overrides.get(item.id)!;});
  const filtered=filterApps(items,enabled,query,status,install);
  const categories=kind==='app'?[...new Set(filtered.map(item=>item.category||'Apps'))].sort():[];
  const matches=category?filtered.filter(item=>(item.category||'Apps')===category):filtered;

  const pages=Math.max(1,Math.ceil(matches.length/24)),currentPage=Math.min(pages,Math.max(1,Number.isFinite(page)?Math.trunc(page):1));
  const displayed=kind==='app'?matches.slice((currentPage-1)*24,currentPage*24):items;
  // Icons load from /api/app-icon/<id>; only ask which apps have none (inlining every icon made pages megabytes).
  const {data:iconless}=kind==='app'&&items.length?await readAllPages((start,end)=>supabase.from('hub_items').select('id').eq('kind','app').is('icon_data',null).or(`school_id.is.null,school_id.eq.${school.id}`).order('id').range(start,end)):{data:[]};
  const noIcon=new Set((iconless||[]).map(item=>item.id as string));
  const manager = canManage(staff, school.id);
  const { data: previews } = kind==='wallpaper'&&displayed.length ? await supabase.storage.from("primesecure-hub").createSignedUrls(displayed.map(i => i.storage_path), 600) : { data: [] };
  const previewUrls = new Map((previews || []).map(p => [p.path, p.signedUrl]));
  if(kind!=='wallpaper')displayed.forEach(item=>previewUrls.set(item.storage_path,`/api/hub-download/${item.id}`));
  const title = kind === "resource" ? "School Notes" : kind === "wallpaper" ? "Wallpapers" : "App Store";
  const defaults=<>
    {kind === "wallpaper" && manager && <div className="grid gap-5 lg:grid-cols-2">
      <div className="card p-5"><h2 className="mb-4 font-semibold">{school.name} defaults</h2><HubSettingsForm wallpapers={(items || []).filter(i => i.published)} settings={settings?.find(s => s.school_id === school.id) || null} /></div>
      {staff.role === "super_admin" && <div className="card p-5"><h2 className="mb-4 font-semibold">RoboKorda master defaults</h2><p className="mb-4 text-sm text-slate-500">Applies across schools without their own settings. New devices receive these at enrollment.</p><HubSettingsForm global wallpapers={(items || []).filter(i => i.published && i.school_id === null)} settings={settings?.find(s => s.scope === "global") || null} /></div>}
    </div>}
  </>;
  if(settingsOnly)return defaults;
  return <section className="space-y-6">
    <PageHeader title={title} description={kind === "resource" ? "An organised, offline-ready learning library for every Primebook." : kind === "app" ? "Approve the apps students can install. Add them from a Google Play link, the open-source catalogue or an APK." : "Set your school's look. Give students a choice within your approved gallery."} />
    {(error||folderError||defaultsError) && <p role="alert" className="card p-4 text-red-700">Library unavailable: {error?.message||folderError?.message||defaultsError?.message}</p>}
    {kind==='app'&&manager&&<AddApps schoolId={school.id} superAdmin={staff.role==='super_admin'} startOpen={!items?.length}/>}
    {kind==='resource'&&<FolderLibrary items={(items||[]).map(i=>({...i,mime:i.mime_type,url:previewUrls.get(i.storage_path)||undefined}))} schoolId={school.id} superAdmin={staff.role==='super_admin'} manager={manager} folders={folders||[]} enabled={[...enabled]} forms={[...new Set((groups||[]).map(g=>g.form_level))]}/>}
    {kind==='wallpaper'&&manager && <details className="card p-5"><summary className="cursor-pointer font-semibold text-brand-700">+ Upload wallpapers</summary><p className="mt-3 text-xs text-slate-500">Uploaded wallpapers are available automatically. Remove an image using its × button.</p><div className="pt-5"><HubUpload kind={kind} schoolId={school.id} superAdmin={staff.role === "super_admin"} /></div></details>}
    {kind==='app'&&(()=>{const approved=(item:Item)=>item.published&&(!!item.school_id||enabled.has(item.id));const own=(item:Item)=>staff.role==='super_admin'||item.school_id===school.id;const link=(extra:Record<string,string|number>)=>({pathname:'/apps',query:{q:query,status,install,category,...extra}});
      const missing=matches.filter(item=>own(item)&&(!item.source_url||noIcon.has(item.id))).map(item=>item.id);
      return <>
      <div className="store-admin-stats"><span><b>{items.filter(approved).length}</b> approved</span><span><b>{items.filter(i=>approved(i)&&i.preinstall).length}</b> install on every PrimeBook</span><span><b>{items.filter(i=>approved(i)&&!i.preinstall).length}</b> optional for students</span></div>
      <Form key={query+status+install+category} className="card flex flex-wrap items-center gap-3 p-3" action="/apps" scroll={false}><input type="hidden" name="tab" value="store"/>{category&&<input type="hidden" name="category" value={category}/>}<label className="flex min-w-48 flex-1 items-center gap-2"><Search size={15} className="text-muted"/><input name="q" defaultValue={query} aria-label="Search approved apps" placeholder="Search apps by name, package or description..." className="w-full min-w-0 bg-transparent text-xs outline-none"/></label><select name="status" aria-label="Filter app availability" defaultValue={status} className="input w-auto text-xs"><option value="all">All availability</option><option value="enabled">Enabled</option><option value="disabled">Disabled / unavailable</option><option value="withdrawn">Withdrawn</option></select><select name="install" aria-label="Filter app installation" defaultValue={install} className="input w-auto text-xs"><option value="all">All install types</option><option value="default">Install on every PrimeBook</option><option value="optional">Optional for students</option></select><button className="btn-secondary">Apply</button>{(query||status!=='all'||install!=='all'||category)&&<Link className="text-xs text-brand-700" href="/apps">Clear</Link>}</Form>
      {categories.length>1&&<nav aria-label="App categories" className="store-chips"><Link href={link({category:'',page:1})} aria-current={!category?'page':undefined}>All apps</Link>{categories.map(c=><Link key={c} href={link({category:c,page:1})} aria-current={category===c?'page':undefined}>{c}</Link>)}</nav>}
      <div className="flex flex-wrap items-center justify-between gap-3 text-xs text-muted"><span>{matches.length} {matches.length===1?'app':'apps'}{category?` in ${category}`:''}</span>{manager&&missing.length>0&&<RefreshDetails ids={missing.slice(0,40)} label={`Get icons & descriptions for ${Math.min(40,missing.length)} ${missing.length===1?'app':'apps'}${missing.length>40?` (of ${missing.length})`:''}`}/>}</div>
      <div className="grid gap-3 sm:grid-cols-2 xl:grid-cols-3 2xl:grid-cols-4">{displayed.map(item=><article key={item.id} className="store-admin-card">
        <span className="store-admin-icon">{noIcon.has(item.id)?<AppWindow size={28} className="text-brand-500"/>:<Image unoptimized src={`/api/app-icon/${item.id}`} alt="" width={64} height={64} loading="lazy" className="size-full object-cover"/>}</span>
        <div className="min-w-0 flex-1">
          <h2 className="truncate text-sm font-semibold text-ink" title={item.title}>{item.title}</h2>
          <p className="truncate text-[11px] text-muted">{[item.category||'Apps',item.version_name&&'v'+item.version_name,(item.size/1048576).toFixed(1)+' MB'].filter(Boolean).join(' · ')}</p>
          <div className="mt-2 flex flex-wrap gap-1.5"><span className={`store-pill ${approved(item)?'ok':''}`}>{approved(item)?'Approved':item.published?'Not enabled':'Withdrawn'}</span>{item.preinstall&&<span className="store-pill brand">Every PrimeBook</span>}{!item.school_id&&<span className="store-pill">RoboKorda shared</span>}</div>
          {item.description&&<p className="mt-2 line-clamp-2 text-[11px] leading-4 text-muted">{item.description}</p>}
          {manager&&<AppDefault id={item.id} preinstall={item.preinstall} available={approved(item)}/>}
          <details className="mt-2 text-xs"><summary className="flex cursor-pointer list-none items-center gap-1 text-muted"><MoreHorizontal size={14}/>Manage</summary><p className="mt-2 break-all font-mono text-[10px] text-muted">{item.package_name}</p><div className="mt-2 flex flex-wrap gap-2">{manager&&!item.school_id&&<HubItemAction id={item.id} action={enabled.has(item.id)?'disable':'enable'}>{enabled.has(item.id)?'Disable':'Enable'}</HubItemAction>}{manager&&own(item)&&<RefreshDetails ids={[item.id]} label="Refresh store details"/>}{previewUrls.get(item.storage_path)&&<a className="btn-secondary" href={previewUrls.get(item.storage_path)||undefined} target="_blank" rel="noreferrer"><ArrowDownToLine size={12}/>APK</a>}{item.source_url&&<a className="btn-secondary" href={item.source_url} target="_blank" rel="noreferrer"><ExternalLink size={12}/>Store page</a>}{manager&&own(item)&&<HubItemAction id={item.id} action="publish">{item.published?'Withdraw':'Republish'}</HubItemAction>}{manager&&own(item)&&<DeleteHubAppButton id={item.id}/>}</div></details>
        </div>
      </article>)}</div>
      {!displayed.length&&(query||status!=='all'||install!=='all'||category)&&<div className="card py-10 text-center"><Search size={22} className="mx-auto mb-3 text-muted"/><p className="text-sm font-medium">No matching apps</p><p className="mt-2 text-xs text-muted">Try another name, or clear the filters.</p></div>}
      {pages>1&&<nav aria-label="App library pages" className="flex items-center justify-between text-xs text-muted"><span>Page {currentPage} of {pages}</span><div className="flex gap-2">{currentPage>1&&<Link className="btn-secondary" href={link({page:currentPage-1})}>Previous</Link>}{currentPage<pages&&<Link className="btn-secondary" href={link({page:currentPage+1})}>Next</Link>}</div></nav>}
    </>})()}
    {kind==='wallpaper'&&<div className="grid gap-5 sm:grid-cols-2 xl:grid-cols-3">{(items||[]).map(item=><article key={item.id} className="card overflow-hidden"><div className="relative">{previewUrls.get(item.storage_path)&&<Image unoptimized src={previewUrls.get(item.storage_path)!} alt={item.title} width={800} height={450} className="aspect-video w-full object-cover"/>}{manager&&(staff.role==='super_admin'||item.school_id===school.id)&&<WallpaperDeleteButton id={item.id} title={item.title} shared={item.school_id===null}/>}</div><div className="space-y-3 p-4"><h2 className="text-sm font-semibold">{item.title}</h2><p className="text-xs text-slate-500">{(item.size/1048576).toFixed(1)} MB · {dateTime(item.created_at)}</p></div></article>)}</div>}
    {kind!=='resource'&&!items?.length && !error && <div className="card p-12 text-center"><h2 className="text-xl font-semibold">Your library starts here</h2><p className="mt-2 text-slate-500">{kind==='wallpaper'?'Upload wallpapers above. They are available automatically.':'Publish a file above. Shared items reach students only after their school enables them.'}</p></div>}
  </section>;
}
