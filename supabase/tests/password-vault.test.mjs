import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { createHash, createHmac } from "node:crypto";
import { PGlite } from "@electric-sql/pglite";
import { pgcrypto } from "@electric-sql/pglite/contrib/pgcrypto";

const here=dirname(fileURLToPath(import.meta.url));
const migration=readFileSync(join(here,"..","migrations","20261213090000_password_vault.sql"),"utf8");

async function fixture(){
  const db=new PGlite({extensions:{pgcrypto}});
  await db.exec(`
    create role anon nologin; create role authenticated nologin; create role service_role nologin bypassrls;
    create schema auth; create schema extensions; create schema primesecure;
    create extension pgcrypto schema extensions;
    create table auth.users(id uuid primary key default gen_random_uuid());
    create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
    create table schools(id uuid primary key default gen_random_uuid(),name text);
    create table managers(user_id uuid,school_id uuid); create table supers(user_id uuid primary key);
    create function is_super_admin() returns boolean language sql stable as $$ select exists(select 1 from public.supers where user_id=auth.uid()) $$;
    create function can_manage_school(w uuid) returns boolean language sql stable as $$
      select public.is_super_admin() or exists(select 1 from public.managers where user_id=auth.uid() and school_id=w) $$;
    create table devices(id uuid primary key default gen_random_uuid(),school_id uuid references schools(id));
    create table device_recovery_channels(device_id uuid primary key references devices(id),secret_hash text not null);
    grant usage on schema public,primesecure,auth,extensions to anon,authenticated,service_role;
    grant select on managers,supers,devices to authenticated;
  `);
  await db.exec(migration);
  const id=async()=>(await db.query("insert into auth.users default values returning id")).rows[0].id;
  const ids={admin:await id(),other:await id()};
  ids.school=(await db.query("insert into schools(name) values('A') returning id")).rows[0].id;
  ids.otherSchool=(await db.query("insert into schools(name) values('B') returning id")).rows[0].id;
  await db.query("insert into managers values($1,$2),($3,$4)",[ids.admin,ids.school,ids.other,ids.otherSchool]);
  ids.device=(await db.query("insert into devices(school_id) values($1) returning id",[ids.school])).rows[0].id;
  ids.secret="c".repeat(64);
  await db.query("insert into device_recovery_channels values($1,encode(sha256(convert_to($2,'UTF8')),'hex'))",[ids.device,ids.secret]);
  return {db,ids};
}
const as=(db,user,sql,params)=>db.transaction(async tx=>{
  await tx.exec("set local role authenticated");await tx.query("select set_config('request.jwt.claim.sub',$1,true)",[user]);
  return (await tx.query(sql,params)).rows;
});
const unlock=(db,user,device,challenge)=>as(db,user,"select primesecure.staff_offline_unlock_code($1,$2) c",[device,challenge]).then(r=>r[0].c);

// The PrimeBook's OfflineUnlock.response(), in Node.
function deviceResponse(secret,device,challenge){
  const key=createHash("sha256").update(secret).digest("hex");
  const mac=createHmac("sha256",key).update(`primesecure-offline-unlock-v1:${device}:${challenge}`).digest();
  const n=((mac[0]&0x7f)*2**24)+(mac[1]<<16)+(mac[2]<<8)+mac[3];
  return String(n%100_000_000).padStart(8,"0");
}

test("the server's unlock code equals the code the PrimeBook computes offline",async()=>{
  const {db,ids}=await fixture();
  for(const challenge of ["12345678","90000001","4444 5555"]){
    assert.equal(await unlock(db,ids.admin,ids.device,challenge),deviceResponse(ids.secret,ids.device,challenge.replace(/\s/g,"")));
  }
  const audit=(await db.query("select count(*)::int n from primesecure.offline_unlock_codes where device_id=$1",[ids.device])).rows[0].n;
  assert.equal(audit,3);
});

test("only that school's admins get unlock codes, with valid challenges, 10 per hour",async()=>{
  const {db,ids}=await fixture();
  await assert.rejects(unlock(db,ids.other,ids.device,"12345678"),/administrator access required/);
  await assert.rejects(unlock(db,ids.admin,ids.device,"1234"),/8-digit challenge/);
  const fresh=(await db.query("insert into devices(school_id) values($1) returning id",[ids.school])).rows[0].id;
  await assert.rejects(unlock(db,ids.admin,fresh,"12345678"),/not ready/);
  for(let i=0;i<10;i++)await unlock(db,ids.admin,ids.device,String(10000000+i));
  await assert.rejects(unlock(db,ids.admin,ids.device,"12345678"),/Too many unlock codes/);
});

test("the vault is unreadable to signed-in users; reveal history is super-admin only",async()=>{
  const {db,ids}=await fixture();
  await db.query("insert into primesecure.password_vault(device_id,ciphertext,iv,source) values($1,'x','y','dashboard_reset')",[ids.device]);
  await assert.rejects(as(db,ids.admin,"select * from primesecure.password_vault",[]),/permission denied/);
  await db.query("insert into primesecure.password_reveals(device_id,revealed_by,outcome) values($1,$2,'denied')",[ids.device,ids.admin]);
  assert.equal((await as(db,ids.admin,"select * from primesecure.password_reveals",[])).length,0);
  await db.query("insert into supers values($1)",[ids.other]);
  assert.equal((await as(db,ids.other,"select * from primesecure.password_reveals",[])).length,1);
});

test("known vector shared with the agent's OfflineUnlockTest",async()=>{
  const {db,ids}=await fixture();
  const fixed="11111111-2222-4333-8444-555555555555";
  await db.query("insert into devices(id,school_id) values($1,$2)",[fixed,ids.school]);
  await db.query("insert into device_recovery_channels values($1,encode(sha256(convert_to($2,'UTF8')),'hex'))",[fixed,"c".repeat(64)]);
  assert.equal(await unlock(db,ids.admin,fixed,"12345678"),"96378024");
});
