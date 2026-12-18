import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { PGlite } from "@electric-sql/pglite";

const here = dirname(fileURLToPath(import.meta.url));
const migration = readFileSync(join(here, "..", "migrations", "20261218090000_factory_autopilot.sql"), "utf8");
const setupFunction = readFileSync(join(here, "..", "functions", "device-setup", "index.ts"), "utf8");
const hash = n => n.toString(16).padStart(64, "0");

async function world() {
  const db = new PGlite();
  await db.exec(`
    create role anon nologin; create role authenticated nologin; create role service_role nologin bypassrls;
    create schema auth; create schema primesecure;
    create table auth.users(id uuid primary key default gen_random_uuid());
    create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
    create table schools(id uuid primary key default gen_random_uuid(), name text not null default 'Rusununguko');
    create table supers(user_id uuid primary key);
    create function is_super_admin() returns boolean language sql stable security definer as $$
      select exists(select 1 from public.supers where user_id=auth.uid()) $$;
    create table devices(id uuid primary key default gen_random_uuid(), school_id uuid references schools(id));
    grant usage on schema public, primesecure, auth to anon, authenticated, service_role;
  `);
  await db.exec(migration);
  const school = (await db.query("insert into schools default values returning id")).rows[0].id;
  const root = (await db.query("insert into auth.users default values returning id")).rows[0].id;
  const admin = (await db.query("insert into auth.users default values returning id")).rows[0].id;
  await db.query("insert into supers values($1)", [root]);
  return { db, school, root, admin };
}
async function as(db, user, sql, params = []) {
  return db.transaction(async tx => {
    await tx.exec("set local role authenticated");
    await tx.query("select set_config('request.jwt.claim.sub',$1,true)", [user ?? ""]);
    return (await tx.query(sql, params)).rows;
  });
}
async function service(db, sql, params = []) {
  return db.transaction(async tx => { await tx.exec("set local role service_role"); return (await tx.query(sql, params)).rows; });
}
const claim = (db, secret, hw) => service(db, "select * from primesecure.factory_claim($1,$2,$3,null,'Primebook',$4)", [hash(secret), hw, hw, "0.9.59 (91)"]);

test("only super admins open, list and close batches", async () => {
  const { db, school, root, admin } = await world();
  await assert.rejects(as(db, admin, "select primesecure.staff_create_factory_batch('Batch',$1,10,24,true)", [school]), /administrator access/);
  await assert.rejects(as(db, null, "select primesecure.staff_factory_batches()"), /administrator access/);
  await assert.rejects(as(db, root, "select primesecure.staff_create_factory_batch('Batch',$1,10,0,true)", [school]), /between 1 hour/);
  const id = (await as(db, root, "select primesecure.staff_create_factory_batch('Rusununguko Dec',$1,150,72,true) id", [school]))[0].id;
  const list = (await as(db, root, "select primesecure.staff_factory_batches() b"))[0].b;
  assert.equal(list.length, 1); assert.equal(list[0].open, true); assert.equal(list[0].quota, 150); assert.equal(list[0].school_name, "Rusununguko");
  await assert.rejects(as(db, admin, "select primesecure.staff_update_factory_batch($1,true,null,null)", [id]), /administrator access/);
  await assert.rejects(as(db, admin, "select * from primesecure.factory_batches"), /permission denied/);
  await as(db, root, "select primesecure.staff_update_factory_batch($1,true,null,null)", [id]);
  assert.equal((await as(db, root, "select primesecure.staff_factory_batches() b"))[0].b[0].open, false);
  await assert.rejects(as(db, root, "select primesecure.staff_update_factory_batch($1,false,20,null)", [id]), /closed/);
});

test("claims need an open batch, respect the quota and reuse a re-flashed PrimeBook's slot", async () => {
  const { db, school, root } = await world();
  await assert.rejects(claim(db, 1, "SN1"), /no_active_batch/);
  const id = (await as(db, root, "select primesecure.staff_create_factory_batch('Two units',$1,2,24,true) id", [school]))[0].id;
  const first = (await claim(db, 1, "SN1"))[0];
  assert.equal(first.batch_id, id); assert.equal(first.reused, false); assert.equal(first.power_off, true); assert.equal(first.wifi_ssid, "STARLINK");
  assert.equal((await claim(db, 2, "SN2"))[0].reused, false);
  await assert.rejects(claim(db, 3, "SN3"), /batch_full/);
  const again = (await claim(db, 4, "SN1"))[0];
  assert.equal(again.reused, true); assert.equal(again.claim_id, first.claim_id);
  const batch = (await as(db, root, "select primesecure.staff_factory_batches() b"))[0].b[0];
  assert.equal(batch.used, 2); assert.equal(batch.in_progress, 2);
  await assert.rejects(as(db, root, "select primesecure.staff_update_factory_batch($1,false,1,null)", [id]), /between 2 and 5000/);
  await as(db, root, "select primesecure.staff_update_factory_batch($1,false,3,null)", [id]);
  assert.equal((await claim(db, 5, "SN3"))[0].reused, false);
});

test("reports move a PrimeBook through its stages and only the service role can claim or report", async () => {
  const { db, school, root, admin } = await world();
  const id = (await as(db, root, "select primesecure.staff_create_factory_batch('Batch',$1,5,24,true) id", [school]))[0].id;
  await claim(db, 7, "SN7");
  const device = (await db.query("insert into devices(school_id) values($1) returning id", [school])).rows[0].id;
  assert.equal((await service(db, "select primesecure.factory_report($1,'enrolled','enrolled',null,$2,null) ok", [hash(7), device]))[0].ok, true);
  assert.equal((await service(db, "select primesecure.factory_report($1,'failed','update','Update timed out',null,null) ok", [hash(7)]))[0].ok, true);
  let rows = (await as(db, root, "select primesecure.staff_factory_batch_devices($1) d", [id]))[0].d;
  assert.equal(rows[0].status, "failed"); assert.equal(rows[0].error, "Update timed out"); assert.equal(rows[0].device_id, device);
  await service(db, "select primesecure.factory_report($1,'done','powered_off',null,null,'0.9.59 (91)')", [hash(7)]);
  rows = (await as(db, root, "select primesecure.staff_factory_batch_devices($1) d", [id]))[0].d;
  assert.equal(rows[0].status, "done"); assert.equal(rows[0].error, null); assert.ok(rows[0].finished_at);
  assert.equal((await service(db, "select primesecure.factory_report($1,'done','x',null,null,null) ok", [hash(99)]))[0].ok, false);
  await assert.rejects(as(db, admin, "select * from primesecure.factory_claim($1,'SN8','SN8',null,null,null)", [hash(8)]), /permission denied/);
  await assert.rejects(as(db, root, "select primesecure.factory_report($1,'done','x',null,null,null)", [hash(7)]), /permission denied/);
  await assert.rejects(as(db, admin, "select primesecure.staff_factory_batch_devices($1)", [id]), /administrator access/);
});

test("device-setup verifies an HMAC proof before any autopilot claim and registers like Finish without a student", () => {
  assert.match(setupFunction, /action==="factory_autopilot"/);
  assert.match(setupFunction, /action==="factory_report"/);
  assert.match(setupFunction, /factory-autopilot-v1/);
  const body = setupFunction.slice(setupFunction.indexOf("async function factoryAutopilot"));
  assert.ok(body.indexOf("sameHex") < body.indexOf("factory_claim"), "proof is checked before a slot is taken");
  assert.match(body, /systemSchoolId\("factory"\)/);
  assert.match(body, /assignment_status:"unassigned"/);
});
