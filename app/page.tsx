"use client";
import { FormEvent, useEffect, useState } from "react";
import { db } from "../lib/supabase";

type Row = any;
const TYPES = ["pdf", "doc", "docx", "ppt", "pptx"];
const fields = (e: FormEvent<HTMLFormElement>) => { e.preventDefault(); return new FormData(e.currentTarget); };
const val = (f: FormData, k: string) => String(f.get(k) ?? "").trim();
const opts = (rows: Row[]) => rows.map(r => <option key={r.id} value={r.id}>{r.name}</option>);

export default function Page() {
  const [user, setUser] = useState<Row>(null);
  const [mode, setMode] = useState("login");
  const [msg, setMsg] = useState("");
  const [d, setD] = useState<Record<string, Row[]>>({});
  const [edit, setEdit] = useState<Row>(null);
  const [q, setQ] = useState({ text: "", dep: "", sem: "", sub: "" });

  const [hash, setHash] = useState("");
  useEffect(() => {
    const on = () => setHash(location.hash.slice(1));
    on(); addEventListener("hashchange", on);
    return () => removeEventListener("hashchange", on);
  }, []);

  const say = (error: Row, ok = "Saved.") => setMsg(error ? error.message : ok);

  async function load() {
    const names = ["profiles", "departments", "semesters", "subjects", "material_categories", "study_materials", "user_activity_logs"];
    const res = await Promise.all(names.map(n => db.from(n).select("*").order(n === "profiles" ? "full_name" : "id", { ascending: !["study_materials", "user_activity_logs"].includes(n) })));
    const failed = res.find(r => r.error);
    if (failed) say(failed.error);
    setD(Object.fromEntries(names.map((n, i) => [n, res[i].data ?? []])));
  }

  useEffect(() => {
    const { data } = db.auth.onAuthStateChange((event, session) => {
      if (event === "PASSWORD_RECOVERY") setMode("reset");
      setUser(session?.user ?? null);
    });
    return () => data.subscription.unsubscribe();
  }, []);
  useEffect(() => { if (user) load(); else setD({}); }, [user?.id]);

  async function auth(e: FormEvent<HTMLFormElement>) {
    const f = fields(e), email = val(f, "email"), password = String(f.get("password") ?? "");
    if (mode === "register") {
      const { error } = await db.auth.signUp({ email, password, options: { data: { full_name: val(f, "name") } } });
      say(error, "Registered. Check your email if confirmation is on.");
    } else if (mode === "forgot") {
      const { error } = await db.auth.resetPasswordForEmail(email, { redirectTo: location.origin });
      say(error, "Check your email for the reset link.");
    } else if (mode === "reset") {
      const { error } = await db.auth.updateUser({ password });
      say(error, "Password changed."); if (!error) setMode("login");
    } else say((await db.auth.signInWithPassword({ email, password })).error, "");
  }

  if (!user || mode === "reset") return <><header><b>PUBians</b><span>Pundra University of Science and Technology</span></header><main>
    <div className="hero"><h1>Find the notes your seniors and classmates already made</h1>
      <p>Share lecture notes, previous questions, lab reports and books, sorted by department, semester and subject.</p></div>
    {msg && <p className="msg">{msg}</p>}
    <section><h2>{({ login: "Log in", register: "Create account", forgot: "Recover password", reset: "Set new password" } as Row)[mode]}</h2>
      <form onSubmit={auth} key={mode}>
        {mode === "register" && <input name="name" placeholder="Full name" required />}
        {mode !== "reset" && <input name="email" type="email" placeholder="Email" required />}
        {mode !== "forgot" && <input name="password" type="password" placeholder="Password (8+ characters)" minLength={8} required />}
        <button>Continue</button>
      </form>
      <p className="row">{["login", "register", "forgot"].map(m => <button key={m} onClick={() => { setMode(m); setMsg(""); }}>{m === "forgot" ? "Forgot password" : m === "login" ? "Log in" : "Register"}</button>)}</p>
    </section></main></>;

  const { profiles = [], departments = [], semesters = [], subjects = [], material_categories: cats = [], study_materials: mats = [], user_activity_logs: logs = [] } = d;
  const me = profiles.find(p => p.id === user.id);
  const admin = me?.role === "admin";
  const byId = (rows: Row[], id: Row) => rows.find(r => r.id === id);
  const shown = mats.filter(m => {
    const s = byId(subjects, m.subject_id);
    return `${m.title} ${m.description}`.toLowerCase().includes(q.text.toLowerCase())
      && (!q.dep || s?.department_id === +q.dep) && (!q.sem || s?.semester_id === +q.sem) && (!q.sub || m.subject_id === +q.sub);
  });

  const view = ["library", "upload", "admin"].includes(hash) || hash.startsWith("m-") ? hash : "dashboard";
  const open = mats.find(m => `m-${m.id}` === view);
  const actions = (m: Row) => <div className="row"><button onClick={() => download(m)}>Download</button>
    {(admin || m.uploader_id === user.id) && <><button onClick={() => { setEdit(m); location.hash = "upload"; }}>Edit</button><button className="danger" onClick={() => remove(m)}>Delete</button></>}
    {admin && <button onClick={() => change("m", db.from("study_materials").update({ is_published: !m.is_published }).eq("id", m.id))}>{m.is_published ? "Unpublish" : "Publish"}</button>}
  </div>;

  async function saveMaterial(e: FormEvent<HTMLFormElement>) {
    const form = e.currentTarget, f = fields(e), file = f.get("file") as File;
    const row: Row = { title: val(f, "title"), description: val(f, "description"), subject_id: +val(f, "subject"), category_id: +val(f, "category") };
    if (file?.size) {
      const ext = file.name.split(".").pop()!.toLowerCase();
      if (!TYPES.includes(ext) || file.size > 10485760) return setMsg("Use a PDF, Word or PowerPoint file up to 10 MB.");
      row.file_path = `${user.id}/${crypto.randomUUID()}.${ext}`;
      const { error } = await db.storage.from("materials").upload(row.file_path, file);
      if (error) return say(error);
    }
    const { error } = edit
      ? await db.from("study_materials").update(row).eq("id", edit.id).select().single()
      : await db.from("study_materials").insert(row);
    if (error && row.file_path) await db.storage.from("materials").remove([row.file_path]);
    if (!error) {
      if (edit && row.file_path) await db.storage.from("materials").remove([edit.file_path]);
      form.reset(); if (edit) location.hash = "library"; setEdit(null);
    }
    say(error); load();
  }
  async function remove(m: Row) {
    if (!confirm(`Delete "${m.title}"?`)) return;
    const { error } = await db.from("study_materials").delete().eq("id", m.id).select().single();
    if (!error) await db.storage.from("materials").remove([m.file_path]);
    say(error, "Deleted."); load();
  }
  async function download(m: Row) {
    const { data, error } = await db.storage.from("materials").createSignedUrl(m.file_path, 60, { download: true });
    if (data) location.href = data.signedUrl; else say(error);
  }
  async function change(table: string, action: PromiseLike<Row>) { say((await action).error); load(); }

  return <><header><b>PUBians</b><span>{me?.full_name} ({me?.role}) <button onClick={() => db.auth.signOut()}>Log out</button></span></header><main>
    {msg && <p className="msg">{msg}</p>}
    <nav>{["dashboard", "library", "upload", ...(admin ? ["admin"] : [])].map(v => <a key={v} href={`#${v}`} aria-current={view === v ? "page" : undefined}>{v[0].toUpperCase() + v.slice(1)}</a>)}</nav>
    {view.startsWith("m-") && <section>{open ? <><h2>{open.title}</h2><p>{open.description || "No description."}</p>
      <p>Subject: {byId(subjects, open.subject_id)?.name}<br />Department: {byId(departments, byId(subjects, open.subject_id)?.department_id)?.name}<br />
      Semester: {byId(semesters, byId(subjects, open.subject_id)?.semester_id)?.name}<br />Category: {byId(cats, open.category_id)?.name}<br />
      Uploaded by {byId(profiles, open.uploader_id)?.full_name} on {new Date(open.created_at).toLocaleDateString()}</p>{actions(open)}</> : <p>This material is not available.</p>}
      <p><a href="#library">Back to library</a></p></section>}
    <section hidden={view !== "dashboard"}><h2>Dashboard</h2>
      <p>{mats.length} materials visible, {mats.filter(m => m.uploader_id === user.id).length} uploaded by you{admin && `, ${profiles.length} users`}.</p>
      {me && <form onSubmit={e => { const f = fields(e); change("profiles", db.from("profiles").update({ full_name: val(f, "name"), department_id: +val(f, "dep") || null }).eq("id", user.id)); }}>
        <input name="name" defaultValue={me.full_name} required />
        <select name="dep" defaultValue={me.department_id ?? ""}><option value="">Your department</option>{opts(departments)}</select>
        <button>Save profile</button></form>}
      <h3>Recent activity</h3><ul>{logs.slice(0, 5).map(l => <li key={l.id}>{l.action} “{l.material_title}” on {new Date(l.created_at).toLocaleString()}</li>)}</ul>
    </section>
    <section hidden={view !== "upload"}><h2>{edit ? "Edit material" : "Add material"}</h2>
      <form onSubmit={saveMaterial} key={edit?.id ?? "new"}>
        <input name="title" placeholder="Title" defaultValue={edit?.title} required minLength={3} maxLength={150} />
        <textarea name="description" placeholder="Description" defaultValue={edit?.description} maxLength={1000} />
        <select name="subject" defaultValue={edit?.subject_id ?? ""} required><option value="">Subject</option>{opts(subjects)}</select>
        <select name="category" defaultValue={edit?.category_id ?? ""} required><option value="">Category</option>{opts(cats)}</select>
        <input name="file" type="file" accept={TYPES.map(t => "." + t).join()} required={!edit} />
        <button>{edit ? "Save changes" : "Upload"}</button>
        {edit && <button type="button" onClick={() => setEdit(null)}>Cancel</button>}
      </form></section>
    <section hidden={view !== "library"}><h2>Library</h2>
      <div className="row"><input placeholder="Search" onChange={e => setQ({ ...q, text: e.target.value })} />
        {([["dep", "All departments", departments], ["sem", "All semesters", semesters], ["sub", "All subjects", subjects]] as const).map(([k, label, rows]) =>
          <select key={k} onChange={e => setQ({ ...q, [k]: e.target.value })}><option value="">{label}</option>{opts(rows)}</select>)}</div>
      {!shown.length && <p>No materials found. Upload one above or change the filters.</p>}
      <ul>{shown.map(m => <li key={m.id}><a href={`#m-${m.id}`}>{m.title}</a> {!m.is_published && "(unpublished)"}<br />{m.description}<br />
        <small>{byId(subjects, m.subject_id)?.name}, {byId(cats, m.category_id)?.name}, by {byId(profiles, m.uploader_id)?.full_name}</small>
        {actions(m)}</li>)}</ul></section>
    {admin && <section hidden={view !== "admin"}><h2>Admin</h2>
      {([["departments", departments], ["semesters", semesters], ["material_categories", cats], ["subjects", subjects]] as [string, Row[]][]).map(([table, rows]) => <div key={table}>
        <h3>{table.replace("_", " ")}</h3>
        <form onSubmit={e => { const form = e.currentTarget, f = fields(e); change(table, db.from(table).insert({ name: val(f, "name"), ...(table === "subjects" && { department_id: +val(f, "dep"), semester_id: +val(f, "sem") }) })); form.reset(); }}>
          <input name="name" placeholder="New name" required />
          {table === "subjects" && <><select name="dep" required><option value="">Department</option>{opts(departments)}</select><select name="sem" required><option value="">Semester</option>{opts(semesters)}</select></>}
          <button>Add</button></form>
        <p className="row">{rows.map(r => <button key={r.id} onClick={() => confirm(`Delete ${r.name}?`) && change(table, db.from(table).delete().eq("id", r.id))}>{r.name} ✕</button>)}</p></div>)}
      <h3>Users</h3><ul>{profiles.map(p => <li key={p.id}>{p.full_name} ({p.role})</li>)}</ul>
    </section>}
  </main></>;
}
