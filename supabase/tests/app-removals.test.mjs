import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { PGlite } from "@electric-sql/pglite";

const here = dirname(fileURLToPath(import.meta.url));
const migration = readFileSync(join(here, "..", "migrations", "20261217090000_app_removals.sql"), "utf8");

async function database() {
  const db = new PGlite();
  await db.exec(`
    create role anon nologin; create role authenticated nologin; create role service_role nologin bypassrls;
    create schema auth; create schema primesecure;
    create table auth.users(id uuid primary key default gen_random_uuid());
    create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
    create table schools(id uuid primary key default gen_random_uuid(), name text not null default 'School');
    create table managers(user_id uuid not null, school_id uuid not null);
    create table supers(user_id uuid primary key);
    create function is_super_admin() returns boolean language sql stable security definer as $$
      select exists(select 1 from public.supers where user_id=auth.uid()) $$;
    create function auth_role() returns text language sql stable security definer as $$
      select case when public.is_super_admin() then 'super_admin'
        when exists(select 1 from public.managers where user_id=auth.uid()) then 'school_admin' end $$;
    create function can_manage_school(wanted uuid) returns boolean language sql stable security definer as $$
      select public.is_super_admin() or exists(select 1 from public.managers where user_id=auth.uid() and school_id=wanted) $$;
    create function can_view_school(wanted uuid) returns boolean language sql stable security definer as $$
      select public.can_manage_school(wanted) $$;
    create table devices(id uuid primary key default gen_random_uuid(), school_id uuid references schools(id),
      status text not null default 'active', auth_user_id uuid, installed_apps jsonb);
    create table approved(device_id uuid, package text);
    create function hub_app_allowed(p_device uuid, p_package text) returns boolean language sql stable security definer as $$
      select exists(select 1 from public.approved where device_id=p_device and package=p_package) $$;
    grant usage on schema public, primesecure, auth to anon, authenticated, service_role;
  `);
  await db.exec(migration);
  return db;
}
async function as(db, user, sql, params = []) {
  return db.transaction(async tx => {
    await tx.exec("set local role authenticated");
    await tx.query("select set_config('request.jwt.claim.sub',$1,true)", [user ?? ""]);
    return (await tx.query(sql, params)).rows;
  });
}
const one = async (db, sql, params = []) => (await db.query(sql, params)).rows[0];
const user = async db => (await one(db, "insert into auth.users default values returning id")).id;
const apps = (...list) => JSON.stringify(list.map(([pkg, system = false]) => ({ package: pkg, label: pkg.split(".").pop(), system })));

async function world() {
  const db = await database();
  const [a, b] = [(await one(db, "insert into schools default values returning id")).id, (await one(db, "insert into schools default values returning id")).id];
  const [root, adminA, deviceUserA, deviceUserB] = [await user(db), await user(db), await user(db), await user(db)];
  await db.query("insert into supers values($1)", [root]);
  await db.query("insert into managers values($1,$2)", [adminA, a]);
  const deviceA = (await one(db, "insert into devices(school_id,auth_user_id,installed_apps) values($1,$2,$3) returning id",
    [a, deviceUserA, apps(["com.game.one"], ["com.tool.two"], ["com.android.chrome", true], ["com.robokorda.primesecure"])])).id;
  await db.query("insert into devices(school_id,auth_user_id,installed_apps) values($1,$2,$3)", [b, deviceUserB, apps(["com.game.one"])]);
  return { db, a, b, root, adminA, deviceA, deviceUserA, deviceUserB };
}

test("removals reach the right PrimeBooks and approved apps are never removed", async () => {
  const { db, a, root, adminA, deviceA, deviceUserA, deviceUserB } = await world();
  assert.equal((await as(db, root, "select primesecure.staff_add_app_removals(null,$1) n", [JSON.stringify([{ package: "com.game.one", label: "Game" }])]))[0].n, 1);
  assert.equal((await as(db, adminA, "select primesecure.staff_add_app_removals($1,$2) n", [a, JSON.stringify([{ package: "com.tool.two" }, { package: "com.tool.two" }])]))[0].n, 1);
  assert.deepEqual((await as(db, deviceUserA, "select primesecure.device_app_removals() r"))[0].r.packages, ["com.game.one", "com.tool.two"]);
  assert.deepEqual((await as(db, deviceUserB, "select primesecure.device_app_removals() r"))[0].r.packages, ["com.game.one"]);
  await db.query("insert into approved values($1,'com.tool.two')", [deviceA]);
  assert.deepEqual((await as(db, deviceUserA, "select primesecure.device_app_removals() r"))[0].r.packages, ["com.game.one"]);
});

test("only RoboKorda edits the every-PrimeBook list and school admins stay in their school", async () => {
  const { db, a, b, root, adminA } = await world();
  await assert.rejects(as(db, adminA, "select primesecure.staff_add_app_removals(null,'[{\"package\":\"com.game.one\"}]')"), /administrator access/);
  await assert.rejects(as(db, adminA, "select primesecure.staff_add_app_removals($1,'[{\"package\":\"com.game.one\"}]')", [b]), /administrator access/);
  await assert.rejects(as(db, root, "select primesecure.staff_add_app_removals(null,'[{\"package\":\"com.robokorda.primesecure\"}]')"), /cannot be removed/);
  await assert.rejects(as(db, root, "select primesecure.staff_add_app_removals(null,'[{\"package\":\"bad name\"}]')"), /Invalid package/);
  await as(db, root, "select primesecure.staff_add_app_removals(null,'[{\"package\":\"com.game.one\"}]')");
  const global = (await one(db, "select id from primesecure.app_removals where school_id is null")).id;
  await assert.rejects(as(db, adminA, "select primesecure.staff_delete_app_removal($1)", [global]), /administrator access/);
  assert.equal((await as(db, adminA, "select count(*)::int n from primesecure.app_removals"))[0].n, 1, "school admins can see the RoboKorda list");
  await assert.rejects(as(db, adminA, "insert into primesecure.app_removals(package_name) values('com.x.y')"), /permission denied/);
  await as(db, adminA, "select primesecure.staff_add_app_removals($1,'[{\"package\":\"com.tool.two\"}]')", [a]);
  const own = (await one(db, "select id from primesecure.app_removals where school_id=$1", [a])).id;
  await as(db, adminA, "select primesecure.staff_delete_app_removal($1)", [own]);
  await as(db, root, "select primesecure.staff_delete_app_removal($1)", [global]);
  assert.equal((await one(db, "select count(*)::int n from primesecure.app_removals")).n, 0);
});

test("seen apps lists non-system apps with PrimeBook counts", async () => {
  const { db, a, root, adminA, deviceUserA } = await world();
  const school = await as(db, adminA, "select * from primesecure.staff_seen_apps($1)", [a]);
  assert.deepEqual(school.map(r => [r.package_name, Number(r.devices), Number(r.total)]), [["com.game.one", 1, 1], ["com.tool.two", 1, 1]]);
  const all = await as(db, root, "select * from primesecure.staff_seen_apps(null)");
  assert.deepEqual(all.map(r => [r.package_name, Number(r.devices), Number(r.total)])[0], ["com.game.one", 2, 2]);
  await assert.rejects(as(db, adminA, "select * from primesecure.staff_seen_apps(null)"), /administrator access/);
  await assert.rejects(as(db, deviceUserA, "select * from primesecure.staff_seen_apps($1)", [a]), /administrator access/);
});
