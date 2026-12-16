import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { PGlite } from "@electric-sql/pglite";

const here=dirname(fileURLToPath(import.meta.url));
const read=(f)=>readFileSync(join(here,"..","migrations",f),"utf8");
const setupFunction=readFileSync(join(here,"..","functions","device-setup","index.ts"),"utf8");
const MODES="20261210120000_setup_modes.sql";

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
      serial text,prime_id text,android_id text,model text,status text not null default 'pending',created_at timestamptz not null default now());
    create table device_setup_requests(id uuid primary key default gen_random_uuid(),prime_id text);
    grant usage on schema public to anon,authenticated,service_role;
    grant select on managers,supers,devices to authenticated;
    grant usage on schema auth to anon,authenticated;
  `);
  await db.exec(read("20261103170000_first_boot_setup_codes.sql"));
  await db.exec(read("20261109164344_primeid_serial_and_student_class.sql"));
  await db.exec(read("20261110120000_setup_code_ttl.sql"));
  await db.exec(read(MODES));
  return db;
}

async function as(db,role,user,sql,params=[]){return db.transaction(async tx=>{
  await tx.exec(`set local role ${role}`);await tx.query("select set_config('request.jwt.claim.sub',$1,true)",[user??""]);
  return (await tx.query(sql,params)).rows;
})}
const user=async(db)=>(await db.query("insert into auth.users default values returning id")).rows[0].id;
const systemSchool=async(db,role)=>(await db.query("select school_id from primesecure.system_schools where role=$1",[role])).rows[0].school_id;
const issue=(db,who,school,purpose)=>as(db,"authenticated",who,
  "select primesecure.staff_issue_typed_setup_code($1,$2,30) result",[school,purpose]).then(r=>r[0].result);

test("migration seeds the three RoboKorda system schools once and reuses existing rows",async()=>{
  const db=await database();
  const rows=(await db.query("select s.role,c.name from primesecure.system_schools s join schools c on c.id=s.school_id order by s.role")).rows;
  assert.deepEqual(rows.map(r=>[r.role,r.name]),[["factory","RoboKorda HQ Factory"],["private","Private PrimeBooks"],["staff","RoboKorda HQ"]]);
  await db.exec(read(MODES));
  assert.equal((await db.query("select count(*)::int n from schools")).rows[0].n,3,"re-running adds no schools");

  const db2=await database();
  await db2.exec("delete from primesecure.system_schools where role='staff'");
  await db2.exec(read(MODES));
  assert.equal((await db2.query("select count(*)::int n from schools where name='RoboKorda HQ'")).rows[0].n,1,"an existing school with the name is reused");
});

test("school admins issue Student codes only; super admins issue Private and Staff codes for system schools",async()=>{
  const db=await database();
  const admin=await user(db),boss=await user(db),stranger=await user(db);
  const school=(await db.query("insert into schools(name) values ('Rusununguko') returning id")).rows[0].id;
  await db.query("insert into managers values($1,$2)",[admin,school]);
  await db.query("insert into supers values($1)",[boss]);

  const student=await issue(db,admin,school,"student");
  assert.match(student.code,/^[0-9]{6}$/);
  assert.equal(student.purpose,"student");
  assert.equal(student.school_id,school);
  const stored=(await db.query("select c.school_id,p.purpose from school_setup_codes c join primesecure.setup_code_purposes p on p.setup_code_id=c.id where c.id=$1",[student.id])).rows[0];
  assert.deepEqual(stored,{school_id:school,purpose:"student"});

  await assert.rejects(issue(db,admin,school,"private"),/RoboKorda administrator access required/);
  await assert.rejects(issue(db,admin,school,"staff"),/RoboKorda administrator access required/);
  await assert.rejects(issue(db,stranger,school,"student"),/administrator access required/i);
  await assert.rejects(issue(db,boss,school,"teacher"),/Unknown setup type/);
  await assert.rejects(issue(db,boss,await systemSchool(db,"staff"),"student"),/system school/);
  await assert.rejects(as(db,"anon",null,"select primesecure.staff_issue_typed_setup_code($1,'student',30)",[school]),/permission denied/i);

  const priv=await issue(db,boss,school,"private");
  assert.equal(priv.school_id,await systemSchool(db,"private"),"p_school is ignored for Private codes");
  const staff=await issue(db,boss,null,"staff");
  assert.equal(staff.school_id,await systemSchool(db,"staff"));
  const purposes=(await db.query("select purpose from primesecure.setup_code_purposes order by purpose")).rows.map(r=>r.purpose);
  assert.deepEqual(purposes,["private","staff","student"]);

  const legacy=(await as(db,"authenticated",admin,"select staff_issue_school_setup_code($1,30) result",[school]))[0].result;
  assert.equal((await db.query("select count(*)::int n from primesecure.setup_code_purposes where setup_code_id=$1",[legacy.id])).rows[0].n,0,
    "legacy codes have no purpose row; device-setup types them by their school");
});

test("private owner identity is super-admin only; device profiles follow school access",async()=>{
  const db=await database();
  const admin=await user(db),boss=await user(db);
  const school=(await db.query("insert into schools(name) values ('Rusununguko') returning id")).rows[0].id;
  await db.query("insert into managers values($1,$2)",[admin,school]);
  await db.query("insert into supers values($1)",[boss]);
  const privateSchool=await systemSchool(db,"private");
  const own=(await db.query("insert into devices(school_id,student_name) values($1,null) returning id",[school])).rows[0].id;
  const priv=(await db.query("insert into devices(school_id,student_name) values($1,'Tariro Moyo') returning id",[privateSchool])).rows[0].id;
  await db.query("insert into primesecure.device_profiles(device_id,ownership_mode,assignment_status) values($1,'student','unassigned'),($2,'private','assigned')",[own,priv]);
  await db.query("insert into primesecure.private_owners(device_id,owner_name,id_number,phone_e164) values($1,'Tariro Moyo','63-123456A78','+263771234567')",[priv]);

  const adminProfiles=await as(db,"authenticated",admin,"select device_id,assignment_status from primesecure.device_profiles");
  assert.deepEqual(adminProfiles,[{device_id:own,assignment_status:"unassigned"}]);
  assert.equal((await as(db,"authenticated",admin,"select * from primesecure.private_owners")).length,0);
  assert.equal((await as(db,"authenticated",boss,"select id_number from primesecure.private_owners"))[0].id_number,"63-123456A78");
  await assert.rejects(as(db,"anon",null,"select * from primesecure.private_owners"),/permission denied/i);
  await assert.rejects(as(db,"authenticated",boss,"insert into primesecure.device_profiles(device_id) values($1)",[own]),/permission denied/i);
  await assert.rejects(db.query("insert into primesecure.private_owners(device_id,owner_name,id_number,phone_e164) values($1,'X Y','bad id!','+263771234567')",[own]),/check constraint/);
});

test("device-setup enforces code purpose, device mode and per-mode finish rules",()=>{
  assert.match(setupFunction,/const MODES=new Set\(\["student","private","staff"\]\)/);
  assert.match(setupFunction,/code_purpose_mismatch/);
  assert.match(setupFunction,/"purpose_mismatch"/);
  assert.match(setupFunction,/device_mode_mismatch/);
  assert.match(setupFunction,/school_mismatch/);
  assert.match(setupFunction,/action==="list_schools"/);
  assert.match(setupFunction,/body\.unassigned===true/);
  assert.match(setupFunction,/invalid_owner_id_number/);
  assert.match(setupFunction,/from\("private_owners"\)\.upsert/);
  assert.match(setupFunction,/from\("device_profiles"\)\.upsert/);
  // Older agents send no setup_mode and must keep working as Student.
  assert.match(setupFunction,/clean\(body\.setup_mode,16\)\?\.toLowerCase\(\)\?\?"student"/);
  // Legacy codes (no purpose row) take their type from the system school they were issued for.
  assert.match(setupFunction,/from\("system_schools"\)\.select\("role"\)\.eq\("school_id",schoolId\)/);
  assert.match(setupFunction,/system\?\.role==="private"\|\|system\?\.role==="staff"\?system\.role as string:"student"/);
  for(const call of ["existing.setup_code_id,existing.school_id","code.id,code.school_id","session.setup_code_id,session.school_id"])
    assert.ok(setupFunction.includes(`codePurpose(${call})`),call);
});

test("technician skip proves the key with a device-bound HMAC and parks new devices in the factory school",()=>{
  assert.match(setupFunction,/action==="factory_register"/);
  assert.match(setupFunction,/Deno\.env\.get\("SETUP_SKIP_SECRET"\)/);
  assert.match(setupFunction,/configured\.length<12\)return reply\(503,\{error:"skip_unavailable"\}\)/);
  assert.match(setupFunction,/sameHex\(proof,await hmacHex\(configured,secret\)\)/,"proof is HMAC(key, request_secret), compared in constant time");
  assert.match(setupFunction,/"skip_rejected"/);
  assert.match(setupFunction,/\(count\?\?0\)>=5\)return reply\(429,\{error:"skip_rate_limited"\}\)/);
  assert.match(setupFunction,/systemSchoolId\("factory"\)/);
  assert.doesNotMatch(setupFunction,/skip_proof.*console/,"the proof is never logged");
  // Finishing a Student setup with no student also parks the device in the factory school.
  assert.match(setupFunction,/if\(unassigned\)\{\s*let factory;/);
  assert.match(setupFunction,/eq\("school_id",targetSchool\)/);
});

test("a setup visit from hardware that was already enrolled is an urgent wipe alert",()=>{
  assert.match(setupFunction,/const wiped=eventType==="page_view"&&Boolean\(device\?\.auth_user_id\)/);
  assert.match(setupFunction,/severity:wiped\?"urgent"/);
  assert.match(setupFunction,/outcome:wiped\?"reset_detected":outcome/);
});
