"use client";

import { useActionState, useRef, useState } from "react";
import { PlaySquare, Upload } from "lucide-react";
import { createClient } from "@/lib/supabase/browser";
import { SUPABASE_ANON_KEY, SUPABASE_URL } from "@/lib/env";
import { MEDIA_CATEGORIES } from "@/lib/prime-media";
import { FormMessage } from "@/components/form-message";
import { SubmitButton } from "@/components/submit-button";
import type { FormState } from "@/lib/types";
import { addTeacherVideo, prepareTeacherUpload, publishTeacherNote, removeTeacherItem, setTeacherClasses } from "./actions";

export type ClassOption = { id: string; label: string; form: string };

/** Checkbox chips for classes; all ticked by default when there are only a few. */
function ClassPicker({ classes, name = "class_ids" }: { classes: ClassOption[]; name?: string }) {
  return <fieldset><legend className="label">For which classes?</legend>
    <div className="mt-1 flex flex-wrap gap-2">{classes.map((c) => <label key={c.id} className="flex cursor-pointer items-center gap-1.5 rounded-full border border-line px-3 py-1 text-xs has-[:checked]:border-brand-500 has-[:checked]:bg-brand-50">
      <input type="checkbox" name={name} value={c.id} defaultChecked={classes.length <= 3} />{c.label}</label>)}</div></fieldset>;
}

function putFile(path: string, file: File, token: string, progress: (pct: number) => void) {
  return new Promise<void>((resolve, reject) => {
    const xhr = new XMLHttpRequest();
    xhr.open("POST", `${SUPABASE_URL.replace(/\/$/, "")}/storage/v1/object/primesecure-hub/${path.split("/").map(encodeURIComponent).join("/")}`);
    xhr.setRequestHeader("apikey", SUPABASE_ANON_KEY); xhr.setRequestHeader("Authorization", `Bearer ${token}`); xhr.setRequestHeader("x-upsert", "false");
    xhr.upload.onprogress = (e) => { if (e.lengthComputable) progress(Math.round((100 * e.loaded) / e.total)); };
    xhr.onload = () => (xhr.status >= 200 && xhr.status < 300 ? resolve() : reject(new Error(xhr.status === 413 ? "This file is bigger than the server allows." : "Upload failed. Check your connection and try again.")));
    xhr.onerror = () => reject(new Error("Connection interrupted. Try again."));
    const body = new FormData(); body.append("cacheControl", "3600"); body.append("", file, file.name); xhr.send(body);
  });
}

/** Upload one or more notes; each goes live for the ticked classes as soon as it lands. */
export function TeacherNoteUpload({ classes }: { classes: ClassOption[] }) {
  const [state, setState] = useState<FormState>(), [busy, setBusy] = useState(false), [status, setStatus] = useState("");
  const files = useRef<HTMLInputElement>(null);
  async function submit(event: React.FormEvent<HTMLFormElement>) {
    event.preventDefault(); const form = event.currentTarget, data = new FormData(form);
    const picked = Array.from(files.current?.files || []), classIds = data.getAll("class_ids").map(String);
    if (!picked.length) return setState({ error: "Choose a file first." });
    if (!classIds.length) return setState({ error: "Tick at least one class." });
    setBusy(true); setState(undefined);
    try {
      const { data: { session } } = await createClient().auth.getSession();
      if (!session) throw new Error("Your session expired. Sign in again.");
      let done = 0;
      for (const [index, file] of picked.entries()) {
        const slot = await prepareTeacherUpload(file.name, file.size);
        if (slot.error || !slot.path || !slot.id) throw new Error(slot.error || "Could not start the upload.");
        await putFile(slot.path, file, session.access_token, (pct) => setStatus(`Uploading ${index + 1} of ${picked.length}: ${file.name} (${pct}%)`));
        const title = picked.length === 1 && String(data.get("title") || "").trim() ? String(data.get("title")).trim() : file.name.replace(/\.[^.]+$/, "");
        const result = await publishTeacherNote({ id: slot.id, path: slot.path, title, subject: String(data.get("subject") || ""), description: String(data.get("description") || ""), mime: file.type, size: file.size, classIds });
        if (result?.error) throw new Error(`${file.name}: ${result.error}`);
        done++;
      }
      setState({ ok: done === 1 ? "Your note is live for your classes. PrimeBooks get it at their next sync." : `${done} notes are live for your classes.` });
      form.reset();
    } catch (error) { setState({ error: error instanceof Error ? error.message : "Upload failed." }); }
    finally { setBusy(false); setStatus(""); }
  }
  return <form onSubmit={submit} className="space-y-3">
    <label className="label">Files (PDF, Word, PowerPoint, pictures, videos…)<input ref={files} type="file" multiple required className="input mt-1" /></label>
    <div className="grid gap-3 sm:grid-cols-2">
      <label className="label">Title <span className="font-normal text-muted">(one file only; otherwise the file name)</span><input name="title" maxLength={160} className="input mt-1" placeholder="Algebra revision sheet" /></label>
      <label className="label">Subject<input name="subject" required maxLength={100} className="input mt-1" placeholder="Mathematics" /></label>
    </div>
    <label className="label">Short note for students <span className="font-normal text-muted">(optional)</span><textarea name="description" rows={2} maxLength={2000} className="input mt-1" /></label>
    <ClassPicker classes={classes} />
    <div className="flex flex-wrap items-center gap-3"><button className="btn-primary" disabled={busy}><Upload size={15} />{busy ? "Uploading…" : "Upload and publish"}</button>
      {status ? <span className="text-xs text-muted" role="status">{status}</span> : <FormMessage state={state} />}</div>
  </form>;
}

export function TeacherVideoForm({ classes }: { classes: ClassOption[] }) {
  const [state, action] = useActionState(addTeacherVideo, undefined);
  return <form action={action} className="space-y-3">
    <label className="label">YouTube link<input name="url" type="url" required className="input mt-1" placeholder="https://www.youtube.com/watch?v=…" /></label>
    <div className="grid gap-3 sm:grid-cols-3">
      <label className="label sm:col-span-2">Title<input name="title" required maxLength={160} className="input mt-1" placeholder="Photosynthesis explained" /></label>
      <label className="label">Category<select name="category" className="input mt-1">{MEDIA_CATEGORIES.map((c) => <option key={c}>{c}</option>)}</select></label>
    </div>
    <label className="label">Channel <span className="font-normal text-muted">(optional)</span><input name="channel" maxLength={160} className="input mt-1" /></label>
    <ClassPicker classes={classes} />
    <div className="flex flex-wrap items-center gap-3"><SubmitButton pending="Adding…"><PlaySquare size={15} className="mr-1 inline" />Add video</SubmitButton><FormMessage state={state} /></div>
  </form>;
}

export function RemoveTeacherItem({ id, kind }: { id: string; kind: "note" | "video" }) {
  const [state, action] = useActionState(removeTeacherItem, undefined);
  return <form action={action} className="flex items-center gap-2"><input type="hidden" name="id" value={id} /><input type="hidden" name="kind" value={kind} />
    <SubmitButton className="btn-secondary py-1 text-xs text-red-600" pending="Removing…" confirm="Remove this for your students?">Remove</SubmitButton>{state?.error ? <FormMessage state={state} /> : null}</form>;
}

/** Staff page: a school administrator ticks the classes a teacher teaches. */
export function TeacherClassesForm({ teacherId, classes, selected }: { teacherId: string; classes: ClassOption[]; selected: string[] }) {
  const [state, action] = useActionState(setTeacherClasses, undefined);
  const forms = [...new Set(classes.map((c) => c.form))];
  return <details className="mt-2 w-full"><summary className="cursor-pointer text-xs font-medium text-brand-700">Classes ({selected.length || "none yet"})</summary>
    <form action={action} className="mt-3 space-y-3 rounded-lg border border-line bg-panel p-3">
      <input type="hidden" name="teacher_id" value={teacherId} />
      {forms.map((form) => <div key={form} className="flex flex-wrap items-center gap-2"><span className="w-16 text-xs font-semibold text-ink">{form}</span>
        {classes.filter((c) => c.form === form).map((c) => <label key={c.id} className="flex cursor-pointer items-center gap-1.5 rounded-full border border-line bg-white px-2.5 py-0.5 text-xs has-[:checked]:border-brand-500 has-[:checked]:bg-brand-50">
          <input type="checkbox" name="class_ids" value={c.id} defaultChecked={selected.includes(c.id)} />{c.label.replace(`${form} `, "") || c.label}</label>)}</div>)}
      {!classes.length && <p className="text-xs text-muted">This school has no classes yet. Add them in Settings.</p>}
      <p className="text-[11px] text-muted">&ldquo;Whole form&rdquo; covers every class in that form. The teacher sees only these students and publishes only to them.</p>
      <div className="flex items-center gap-3"><SubmitButton className="btn-primary py-1.5">Save classes</SubmitButton><FormMessage state={state} /></div>
    </form></details>;
}
