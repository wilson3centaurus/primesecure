import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { PGlite } from "@electric-sql/pglite";

const here=dirname(fileURLToPath(import.meta.url));
const read=(f)=>readFileSync(join(here,"..","migrations",f),"utf8");

async function database(){
  const db=new PGlite();
  await db.exec(`
    create role anon nologin; create role authenticated nologin; create role service_role nologin bypassrls;
    create schema auth; create schema extensions;
    create function extensions.digest(value text,algorithm text) returns bytea language sql immutable as $$
      select decode(md5(value)||md5(reverse(value)),'hex')
    $$;
    create table auth.users(id uuid primary key default gen_random_uuid());
    create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
    create table schools(id uuid primary key default gen_random_uuid(),name text not null,created_at timestamptz not null default now());
    create table managers(user_id uuid not null,school_id uuid not null);
    create table supers(user_id uuid primary key);
    create function is_super_admin() returns boolean language sql stable as $$
      select exists(select 1 from public.supers where user_id=auth.uid())
    $$;
    create function can_manage_school(wanted uuid) returns boolean language sql stable as $$
      select public.is_super_admin() or exists(select 1 from public.managers where user_id=auth.uid() and school_id=wanted)
    $$;
    create function touch_updated_at() returns trigger language plpgsql as $$ begin new.updated_at=now();return new;end $$;
    create table devices(id uuid primary key default gen_random_uuid(),school_id uuid references schools(id),student_name text,
      serial text,prime_id text,android_id text,model text,status text not null default 'pending',created_at timestamptz not null default now(),
      auth_user_id uuid,form_level text not null default '',class_name text not null default '');
    create table device_setup_requests(id uuid primary key default gen_random_uuid(),prime_id text);
    grant usage on schema public to anon,authenticated,service_role;
    grant select on managers,supers,devices to authenticated;
    grant usage on schema auth to anon,authenticated;
  `);
  for (const f of ["20261103170000_first_boot_setup_codes.sql","20261109164344_primeid_serial_and_student_class.sql",
    "20261110120000_setup_code_ttl.sql","20261210120000_setup_modes.sql","20261211090000_device_runtime_modes.sql",
    "20261216120000_guardian_enrolment.sql","20261216180000_guardian_profile_prefill.sql"]) await db.exec(read(f));
  return db;
}
async function as(db,role,user,sql,params=[]){return db.transaction(async tx=>{
  await tx.exec(`set local role ${role}`);await tx.query("select set_config('request.jwt.claim.sub',$1,true)",[user??""]);
  return (await tx.query(sql,params)).rows;
})}
const user=async(db)=>(await db.query("insert into auth.users default values returning id")).rows[0].id;
const systemSchool=async(db,role)=>(await db.query("select school_id from primesecure.system_schools where role=$1",[role])).rows[0].school_id;
const details=(extra={})=>JSON.stringify({guardian_first_name:"Rudo",guardian_last_name:"Moyo",guardian_id_number:"63-123456 a78",
  guardian_phone:"+263771234567",guardian_whatsapp:"+263771234567",home_address:"12 Main Road, Marondera",relationship:"Mother",
  student_first_name:"Tendai",student_last_name:"Moyo",student_dob:"2011-04-02",class_form:2,class_section:"",declaration:true,...extra});

async function factoryDevice(db,{origin}={}){
  const factory=await systemSchool(db,"factory");
  const auth=await user(db);
  const device=(await db.query("insert into devices(school_id,auth_user_id,status) values($1,$2,'active') returning id",[factory,auth])).rows[0].id;
  await db.query("insert into primesecure.device_profiles(device_id,ownership_mode,assignment_status) values($1,'student','unassigned')",[device]);
  if(origin){
    const code=(await db.query("insert into school_setup_codes(school_id,code_hash,expires_at) values($1,md5(random()::text)||md5(random()::text),now()+interval '1 day') returning id",[origin])).rows[0].id;
    await db.query("insert into first_boot_sessions(request_secret_hash,setup_code_id,school_id,device_id,hardware_id,status) values(md5(random()::text)||md5(random()::text),$1,$2,$3,'BH03009041','activated')",[code,origin,device]);
  }
  return {device,auth};
}

test("a parent enrols a factory PrimeBook into the school whose code set it up",async()=>{
  const db=await database();
  const school=(await db.query("insert into schools(name) values ('Rusununguko') returning id")).rows[0].id;
  const {device,auth}=await factoryDevice(db,{origin:school});
  const ctx=(await as(db,"authenticated",auth,"select primesecure.device_guardian_context() c"))[0].c;
  assert.equal(ctx.can_enrol,true);assert.equal(ctx.school_name,"Rusununguko");assert.deepEqual(ctx.schools,[]);
  const result=(await as(db,"authenticated",auth,"select primesecure.device_guardian_enrol($1::jsonb) r",[details()]))[0].r;
  assert.equal(result.student_name,"Tendai Moyo");assert.equal(result.school_id,school);
  const row=(await db.query("select school_id,student_name,form_level,class_name,class_form from devices where id=$1",[device])).rows[0];
  assert.deepEqual(row,{school_id:school,student_name:"Tendai Moyo",form_level:"Form 2",class_name:"",class_form:2});
  assert.equal((await db.query("select assignment_status from primesecure.device_profiles where device_id=$1",[device])).rows[0].assignment_status,"assigned");
  const g=(await db.query("select guardian_id_number,relationship,class_section from primesecure.guardian_enrolments where device_id=$1",[device])).rows[0];
  assert.deepEqual(g,{guardian_id_number:"63-123456A78",relationship:"mother",class_section:null});
  await assert.rejects(as(db,"authenticated",auth,"select primesecure.device_guardian_enrol($1::jsonb)",[details()]),/already has a student/);
});

test("without an origin school the parent must choose a real school, never a system school",async()=>{
  const db=await database();
  const school=(await db.query("insert into schools(name) values ('Chiredzi High') returning id")).rows[0].id;
  const {device,auth}=await factoryDevice(db);
  const ctx=(await as(db,"authenticated",auth,"select primesecure.device_guardian_context() c"))[0].c;
  assert.equal(ctx.school_id,null);assert.deepEqual(ctx.schools.map(s=>s.name),["Chiredzi High"]);
  await assert.rejects(as(db,"authenticated",auth,"select primesecure.device_guardian_enrol($1::jsonb)",[details()]),/Choose the student's school/);
  await assert.rejects(as(db,"authenticated",auth,"select primesecure.device_guardian_enrol($1::jsonb)",[details({school_id:await systemSchool(db,"private")})]),/Choose the student's school/);
  await as(db,"authenticated",auth,"select primesecure.device_guardian_enrol($1::jsonb)",[details({school_id:school})]);
  assert.equal((await db.query("select school_id from devices where id=$1",[device])).rows[0].school_id,school);
});

test("details are validated and only the PrimeBook itself can enrol",async()=>{
  const db=await database();
  const school=(await db.query("insert into schools(name) values ('Rusununguko') returning id")).rows[0].id;
  const {auth}=await factoryDevice(db,{origin:school});
  for(const [bad,msg] of [[{guardian_phone:"0771"},/valid phone/],[{relationship:"friend"},/relationship/],[{student_dob:"2025-01-01"},/date of birth/],
    [{class_form:7},/form/],[{declaration:false},/declaration/],[{class_section:"2B"},/letters only/],[{guardian_id_number:"x"},/national ID/]])
    await assert.rejects(as(db,"authenticated",auth,"select primesecure.device_guardian_enrol($1::jsonb)",[details(bad)]),msg);
  const stranger=await user(db);
  await assert.rejects(as(db,"authenticated",stranger,"select primesecure.device_guardian_enrol($1::jsonb)",[details()]),/Device enrollment required/);
  await assert.rejects(as(db,"anon",null,"select primesecure.device_guardian_enrol($1::jsonb)",[details()]),/permission denied/);
});

test("guardian details are visible only to staff who manage the school",async()=>{
  const db=await database();
  const school=(await db.query("insert into schools(name) values ('Rusununguko') returning id")).rows[0].id;
  const other=(await db.query("insert into schools(name) values ('Other') returning id")).rows[0].id;
  const admin=await user(db),outsider=await user(db);
  await db.query("insert into managers values($1,$2),($3,$4)",[admin,school,outsider,other]);
  const {auth}=await factoryDevice(db,{origin:school});
  await as(db,"authenticated",auth,"select primesecure.device_guardian_enrol($1::jsonb)",[details()]);
  assert.equal((await as(db,"authenticated",admin,"select guardian_phone from primesecure.guardian_enrolments")).length,1);
  assert.equal((await as(db,"authenticated",outsider,"select guardian_phone from primesecure.guardian_enrolments")).length,0);
  await assert.rejects(as(db,"authenticated",admin,"insert into primesecure.guardian_enrolments(device_id) values(gen_random_uuid())"),/permission denied/);
});

test("a parent-enrolled PrimeBook gets the profile prefill; others get an empty object",async()=>{
  const db=await database();
  const school=(await db.query("insert into schools(name) values ('Rusununguko') returning id")).rows[0].id;
  const {auth}=await factoryDevice(db,{origin:school});
  assert.deepEqual((await as(db,"authenticated",auth,"select primesecure.device_guardian_prefill() p"))[0].p,{});
  await as(db,"authenticated",auth,"select primesecure.device_guardian_enrol($1::jsonb)",[details()]);
  const p=(await as(db,"authenticated",auth,"select primesecure.device_guardian_prefill() p"))[0].p;
  assert.deepEqual(p,{dob:"2011-04-02",home_address:"12 Main Road, Marondera",mother_phone:"+263771234567",father_phone:"",guardian_name:"Rudo Moyo",relationship:"mother"});
  const father=await factoryDevice(db,{origin:school});
  await as(db,"authenticated",father.auth,"select primesecure.device_guardian_enrol($1::jsonb)",[details({relationship:"Father"})]);
  const f=(await as(db,"authenticated",father.auth,"select primesecure.device_guardian_prefill() p"))[0].p;
  assert.equal(f.father_phone,"+263771234567");assert.equal(f.mother_phone,"");
  await assert.rejects(as(db,"anon",null,"select primesecure.device_guardian_prefill()"),/permission denied/);
});
