import type { Metadata } from "next";
import Link from "next/link";
import { BookOpen, GraduationCap, PlaySquare } from "lucide-react";
import { PageHeader } from "@/components/page-header";
import { requireStaff } from "@/lib/auth";
import { classOptions, type ClassRow } from "@/lib/classes";
import { dateTime } from "@/lib/format";
import { createClient } from "@/lib/supabase/server";
import { RemoveTeacherItem, TeacherNoteUpload, TeacherVideoForm } from "./forms";

export const metadata: Metadata = { title: "My classes" };

export default async function TeachingPage() {
  const staff = await requireStaff();
  if (staff.role !== "teacher") return <>
    <PageHeader title="My classes" description="The teacher's workspace." />
    <div className="card p-6 text-sm text-muted">This page is for teachers. Give a teacher their classes on the <Link href="/staff" className="text-brand-700 underline">Staff</Link> page; they then see only those students and can publish notes and YouTube videos to them. School-wide notes live in <Link href="/library" className="text-brand-700 underline">Content &amp; files</Link>.</div>
  </>;
  const db = await createClient();
  const [{ data: mine }, { data: notes }, { data: videos }, { data: students }] = await Promise.all([
    db.from("teacher_classes").select("class_id, school_classes(id, form_level, class_name)").eq("teacher_id", staff.id),
    db.from("hub_items").select("id,title,subject,class_ids,created_at,size").eq("uploaded_by", staff.id).eq("kind", "resource").order("created_at", { ascending: false }).limit(200),
    db.from("prime_media_videos").select("id,title,video_id,class_ids,created_at").eq("uploaded_by", staff.id).order("created_at", { ascending: false }).limit(200),
    db.from("devices").select("form_level,class_name").neq("status", "retired"),
  ]);
  const classes = classOptions((mine ?? []).map((row) => row.school_classes as unknown as ClassRow).filter(Boolean));
  const label = new Map(classes.map((c) => [c.id, c.label]));
  const count = (c: { label: string; form: string }) => (students ?? []).filter((s) => s.form_level === c.form && (c.label.endsWith("(whole form)") || c.label === `${s.form_level} ${s.class_name}`)).length;
  const targets = (ids: string[] | null) => (ids ?? []).map((id) => label.get(id) ?? "Another class").join(", ");

  return <>
    <PageHeader title="My classes" description="Your students, notes and videos. Everything you publish here is live for your classes straight away." />
    {!classes.length ? <div className="card flex flex-col items-center gap-3 px-6 py-14 text-center"><GraduationCap size={30} className="text-slate-300" /><h2 className="font-medium">No classes yet</h2><p className="max-w-md text-sm text-muted">Ask your school administrator to tick your classes on the Staff page. Then your students appear in Students &amp; devices and you can publish to them here.</p></div> : <>
      <div className="mb-5 grid gap-3 sm:grid-cols-2 lg:grid-cols-4">{classes.map((c) => <Link key={c.id} href="/devices" className="card p-4 hover:border-brand-300"><p className="text-xs text-muted">Class</p><p className="mt-1 font-semibold text-ink">{c.label}</p><p className="mt-1 text-xs text-muted">{count(c)} PrimeBook{count(c) === 1 ? "" : "s"}</p></Link>)}</div>
      <div className="grid items-start gap-5 lg:grid-cols-2">
        <section className="card p-5"><h2 className="mb-1 flex items-center gap-2 font-semibold"><BookOpen size={17} className="text-brand-600" />Share notes</h2><p className="mb-4 text-xs text-muted">Appears in your students&apos; PrimeSecure library under the subject you type.</p><TeacherNoteUpload classes={classes} /></section>
        <section className="card p-5"><h2 className="mb-1 flex items-center gap-2 font-semibold"><PlaySquare size={17} className="text-red-600" />Share a YouTube video</h2><p className="mb-4 text-xs text-muted">Appears in Prime Media on your students&apos; PrimeBooks.</p><TeacherVideoForm classes={classes} /></section>
      </div>
    </>}
    <div className="mt-5 grid items-start gap-5 lg:grid-cols-2">
      <section className="card p-5"><h2 className="mb-3 font-semibold">My notes ({notes?.length ?? 0})</h2>
        {notes?.length ? <ul className="divide-y divide-slate-100">{notes.map((n) => <li key={n.id} className="flex items-center justify-between gap-3 py-2 text-sm"><div className="min-w-0"><p className="truncate font-medium">{n.title}</p><p className="truncate text-xs text-muted">{n.subject} · {targets(n.class_ids)} · {dateTime(n.created_at)}</p></div><RemoveTeacherItem id={n.id} kind="note" /></li>)}</ul> : <p className="text-sm text-muted">Nothing shared yet.</p>}
      </section>
      <section className="card p-5"><h2 className="mb-3 font-semibold">My videos ({videos?.length ?? 0})</h2>
        {videos?.length ? <ul className="divide-y divide-slate-100">{videos.map((v) => <li key={v.id} className="flex items-center justify-between gap-3 py-2 text-sm"><div className="min-w-0"><a href={`https://www.youtube.com/watch?v=${v.video_id}`} target="_blank" rel="noreferrer" className="block truncate font-medium hover:underline">{v.title}</a><p className="truncate text-xs text-muted">{targets(v.class_ids)} · {dateTime(v.created_at)}</p></div><RemoveTeacherItem id={v.id} kind="video" /></li>)}</ul> : <p className="text-sm text-muted">No videos yet.</p>}
      </section>
    </div>
  </>;
}
