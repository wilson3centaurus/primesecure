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
      serial text,prime_id text,android_id text,model text,status text not null default 'pending',auth_user_id uuid unique,
      form_level text,class_name text,created_at timestamptz not null default now());
    create table device_setup_requests(id uuid primary key default gen_random_uuid(),prime_id text);
    grant usage on schema public to anon,authenticated,service_role;
    grant usage on schema auth to anon,authenticated;
    grant select on managers,supers,devices to authenticated;
  `);
  for(const f of ["20261103170000_first_boot_setup_codes.sql","20261109164344_primeid_serial_and_student_class.sql",
    "20261110120000_setup_code_ttl.sql","20261210120000_setup_modes.sql","20261211090000_device_runtime_modes.sql","20261212090000_convert_private_device.sql"])await db.exec(read(f));
  return db;
}
async function as(db,role,user,sql,params=[]){return db.transaction(async tx=>{
  await tx.exec(`set local role ${role}`);await tx.query("select set_config('request.jwt.claim.sub',$1,true)",[user??""]);
  return (await tx.query(sql,params)).rows;
})}
const user=async(db)=>(await db.query("insert into auth.users default values returning id")).rows[0].id;

async function fixture(){
  const db=await database();
  const ids={admin:await user(db),other:await user(db),deviceUser:await user(db),legacyUser:await user(db)};
  ids.school=(await db.query("insert into schools(name) values ('Rusununguko') returning id")).rows[0].id;
  ids.otherSchool=(await db.query("insert into schools(name) values ('Other High') returning id")).rows[0].id;
  ids.factory=(await db.query("select school_id from primesecure.system_schools where role='factory'")).rows[0].school_id;
  await db.query("insert into managers values($1,$2),($3,$4)",[ids.admin,ids.school,ids.other,ids.otherSchool]);
  ids.device=(await db.query("insert into devices(school_id,prime_id,auth_user_id) values($1,'AA:BB:CC:DD:EE:01',$2) returning id",[ids.factory,ids.deviceUser])).rows[0].id;
  await db.query("insert into primesecure.device_profiles(device_id,ownership_mode,assignment_status) values($1,'student','unassigned')",[ids.device]);
  ids.legacy=(await db.query("insert into devices(school_id,student_name,auth_user_id) values($1,'Old Student',$2) returning id",[ids.school,ids.legacyUser])).rows[0].id;
  return {db,ids};
}
const profileOf=(db,who)=>as(db,"authenticated",who,"select primesecure.device_profile() p").then(r=>r[0].p);
const codeFor=(db,who)=>as(db,"authenticated",who,"select primesecure.device_enrolment_code() c").then(r=>r[0].c);
const enrol=(db,who,args)=>as(db,"authenticated",who,
  "select primesecure.staff_enrol_device($1,$2,$3,$4,$5,$6) r",[args.school,args.name??"Tariro Moyo",args.form??3,args.section??"b",args.code??null,args.prime??null]).then(r=>r[0].r);

test("a PrimeBook reads only its own profile; legacy devices are assigned Student devices",async()=>{
  const {db,ids}=await fixture();
  const own=await profileOf(db,ids.deviceUser);
  assert.equal(own.device_id,ids.device);
  assert.equal(own.assignment_status,"unassigned");
  assert.equal(own.school_name,"RoboKorda HQ Factory");
  const legacy=await profileOf(db,ids.legacyUser);
  assert.deepEqual([legacy.ownership_mode,legacy.assignment_status,legacy.student_name],["student","assigned","Old Student"]);
  await assert.rejects(profileOf(db,ids.admin),/Device enrollment required/);
  await assert.rejects(as(db,"anon",null,"select primesecure.device_profile()"),/permission denied/i);
});

test("enrolment codes: unassigned devices only, one live code, stored as a digest",async()=>{
  const {db,ids}=await fixture();
  const first=await codeFor(db,ids.deviceUser);
  assert.match(first.code,/^[0-9]{6}$/);
  const second=await codeFor(db,ids.deviceUser);
  const rows=(await db.query("select code_hash from primesecure.enrolment_codes where device_id=$1",[ids.device])).rows;
  assert.equal(rows.length,1,"a new code replaces the old one");
  assert.notEqual(rows[0].code_hash,second.code);
  await assert.rejects(codeFor(db,ids.legacyUser),/already has a student/);
  await assert.rejects(as(db,"authenticated",ids.deviceUser,"select * from primesecure.enrolment_codes"),/permission denied/i);
});

test("staff enrol by code or PrimeID into their own school; the device leaves the factory school",async()=>{
  const {db,ids}=await fixture();
  const {code}=await codeFor(db,ids.deviceUser);
  await assert.rejects(enrol(db,ids.other,{school:ids.school,code}),/administrator access required/i);
  await assert.rejects(enrol(db,ids.admin,{school:ids.factory,code}),/administrator access required/i);
  const boss=await user(db);await db.query("insert into supers values($1)",[boss]);
  await assert.rejects(enrol(db,boss,{school:ids.factory,code}),/system school/,"even super admins enrol into a real school");
  await assert.rejects(enrol(db,ids.admin,{school:ids.school,code,form:7}),/Form 1 to Form 6/);
  await assert.rejects(enrol(db,ids.admin,{school:ids.school,code:"000000"}),/No PrimeBook matches/);

  const done=await enrol(db,ids.admin,{school:ids.school,code});
  assert.equal(done.device_id,ids.device);
  const row=(await db.query("select school_id,student_name,class_form,class_section,form_level from devices where id=$1",[ids.device])).rows[0];
  assert.deepEqual(row,{school_id:ids.school,student_name:"Tariro Moyo",class_form:3,class_section:"B",form_level:"Form 3"});
  const profile=await profileOf(db,ids.deviceUser);
  assert.deepEqual([profile.assignment_status,profile.school_name,profile.student_name],["assigned","Rusununguko","Tariro Moyo"]);
  await assert.rejects(enrol(db,ids.admin,{school:ids.school,code}),/No PrimeBook matches|already has a student/,"a used code cannot enrol again");
  await assert.rejects(enrol(db,ids.admin,{school:ids.school,prime:"aa:bb:cc:dd:ee:01"}),/already has a student/);
});

test("the QR path finds the device by PrimeID, case-insensitively",async()=>{
  const {db,ids}=await fixture();
  const done=await enrol(db,ids.admin,{school:ids.school,prime:" aa:bb:cc:dd:ee:01 "});
  assert.equal(done.device_id,ids.device);
});

test("only RoboKorda converts a Private PrimeBook, into a real school, and the owner record is deleted",async()=>{
  const {db,ids}=await fixture();
  const privateSchool=(await db.query("select school_id from primesecure.system_schools where role='private'")).rows[0].school_id;
  const owned=(await db.query("insert into devices(school_id,auth_user_id) values($1,$2) returning id",[privateSchool,await user(db)])).rows[0].id;
  await db.query("insert into primesecure.device_profiles(device_id,ownership_mode,assignment_status) values($1,'private','assigned')",[owned]);
  await db.query("insert into primesecure.private_owners(device_id,owner_name,id_number,phone_e164) values($1,'Owner Person','63-123456A78','+263771234567')",[owned]);
  const convert=(who,school,device=owned)=>as(db,"authenticated",who,"select primesecure.staff_convert_private_device($1,$2,'Rudo Banda',2,'c') r",[device,school]).then(r=>r[0].r);
  await assert.rejects(convert(ids.admin,ids.school),/super administrator/);
  const boss=await user(db);await db.query("insert into supers values($1)",[boss]);
  await assert.rejects(convert(boss,ids.factory),/system school/);
  await assert.rejects(convert(boss,ids.school,ids.device),/not a Private PrimeBook/);
  await convert(boss,ids.school);
  const row=(await db.query("select school_id,student_name,class_section from devices where id=$1",[owned])).rows[0];
  assert.deepEqual(row,{school_id:ids.school,student_name:"Rudo Banda",class_section:"C"});
  const profile=(await db.query("select ownership_mode,assignment_status from primesecure.device_profiles where device_id=$1",[owned])).rows[0];
  assert.deepEqual(profile,{ownership_mode:"student",assignment_status:"assigned"});
  assert.equal((await db.query("select count(*)::int n from primesecure.private_owners where device_id=$1",[owned])).rows[0].n,0);
});
