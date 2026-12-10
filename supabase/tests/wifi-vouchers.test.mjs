import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { PGlite } from "@electric-sql/pglite";

const here=dirname(fileURLToPath(import.meta.url));
const migration=readFileSync(join(here,"..","migrations","20261214090000_wifi_vouchers.sql"),"utf8");

async function fixture(){
  const db=new PGlite();
  await db.exec(`
    create role anon nologin; create role authenticated nologin; create role service_role nologin bypassrls;
    create schema auth; create schema primesecure;
    create table auth.users(id uuid primary key default gen_random_uuid());
    create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
    create table schools(id uuid primary key default gen_random_uuid(),name text);
    create table managers(user_id uuid,school_id uuid); create table supers(user_id uuid primary key);
    create function is_super_admin() returns boolean language sql stable as $$ select exists(select 1 from public.supers where user_id=auth.uid()) $$;
    create function can_manage_school(w uuid) returns boolean language sql stable as $$
      select public.is_super_admin() or exists(select 1 from public.managers where user_id=auth.uid() and school_id=w) $$;
    create table devices(id uuid primary key default gen_random_uuid(),school_id uuid references schools(id),auth_user_id uuid unique);
    grant usage on schema public,primesecure,auth to anon,authenticated,service_role;
    grant select on managers,supers,devices to authenticated;
  `);
  await db.exec(migration);
  const id=async()=>(await db.query("insert into auth.users default values returning id")).rows[0].id;
  const ids={admin:await id(),other:await id(),bookA:await id(),bookB:await id(),bookC:await id()};
  ids.school=(await db.query("insert into schools(name) values('Rusununguko') returning id")).rows[0].id;
  ids.otherSchool=(await db.query("insert into schools(name) values('Other') returning id")).rows[0].id;
  await db.query("insert into managers values($1,$2),($3,$4)",[ids.admin,ids.school,ids.other,ids.otherSchool]);
  for(const k of ["bookA","bookB"])await db.query("insert into devices(school_id,auth_user_id) values($1,$2)",[ids.school,ids[k]]);
  await db.query("insert into devices(school_id,auth_user_id) values($1,$2)",[ids.otherSchool,ids.bookC]);
  return {db,ids};
}
const as=(db,user,sql,params=[])=>db.transaction(async tx=>{
  await tx.exec("set local role authenticated");await tx.query("select set_config('request.jwt.claim.sub',$1,true)",[user]);
  return (await tx.query(sql,params)).rows;
});
const importCodes=(db,user,school,codes)=>as(db,user,"select primesecure.staff_import_vouchers($1,'Rusko-Hotspot',$2) r",[school,codes]).then(r=>r[0].r);
const voucher=(db,user)=>as(db,user,"select primesecure.device_wifi_voucher() v").then(r=>r[0].v);

test("school admins import their own vouchers; dashes are ignored, duplicates and junk counted",async()=>{
  const {db,ids}=await fixture();
  await assert.rejects(importCodes(db,ids.other,ids.school,["12345"]),/administrator access required/);
  const r=await importCodes(db,ids.admin,ids.school,["12345-67890","1234567890","abc","", "55555"]);
  assert.deepEqual(r,{imported:2,duplicates:1,rejected:1});
  assert.equal((await as(db,ids.other,"select * from primesecure.wifi_vouchers")).length,0,"other schools cannot read them");
});

test("each PrimeBook keeps one voucher; schools never share; used vouchers are reported",async()=>{
  const {db,ids}=await fixture();
  await importCodes(db,ids.admin,ids.school,["11111","22222"]);
  const a=await voucher(db,ids.bookA);
  assert.deepEqual(a,{code:"11111",ssid:"Rusko-Hotspot",status:"unused"});
  assert.deepEqual(await voucher(db,ids.bookA),a,"the same voucher again");
  assert.equal((await voucher(db,ids.bookB)).code,"22222");
  assert.equal(await voucher(db,ids.bookC),null,"another school's PrimeBook gets nothing");
  await as(db,ids.bookA,"select primesecure.device_voucher_used('111-11')");
  assert.equal((await voucher(db,ids.bookA)).status,"used");
  await as(db,ids.bookB,"select primesecure.device_voucher_used('11111')");
  assert.equal((await db.query("select status from primesecure.wifi_vouchers where code='22222'")).rows[0].status,"unused","a device cannot mark someone else's voucher");
});

test("admins release unused vouchers only",async()=>{
  const {db,ids}=await fixture();
  await importCodes(db,ids.admin,ids.school,["11111","22222"]);
  await voucher(db,ids.bookA);await voucher(db,ids.bookB);
  const rows=(await db.query("select id,code from primesecure.wifi_vouchers order by code")).rows;
  await as(db,ids.bookA,"select primesecure.device_voucher_used('11111')");
  await assert.rejects(as(db,ids.admin,"select primesecure.staff_release_voucher($1)",[rows[0].id]),/Only unused/);
  await assert.rejects(as(db,ids.other,"select primesecure.staff_release_voucher($1)",[rows[1].id]),/administrator access/);
  await as(db,ids.admin,"select primesecure.staff_release_voucher($1)",[rows[1].id]);
  assert.equal((await db.query("select device_id from primesecure.wifi_vouchers where code='22222'")).rows[0].device_id,null);
});
