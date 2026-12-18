// PrimeBook first-boot verification plus compatibility for the earlier approval flow.
// Raw device secrets and six-digit setup codes are never stored in the database.
import { createClient } from "npm:@supabase/supabase-js@2";

const admin = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  { auth: { persistSession: false, autoRefreshToken: false } },
);
const security = admin.schema("primesecure");

const UUID=/^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const PHONE=/^\+[1-9][0-9]{7,14}$/;
const SIX=/^[0-9]{6}$/;
const SECTION=/^[A-Z]{1,4}$/;
function reply(status:number,body:unknown){return new Response(JSON.stringify(body),{status,headers:{"content-type":"application/json","cache-control":"no-store"}})}
function clean(value:unknown,max:number){return typeof value==="string"&&value.trim()?value.trim().slice(0,max):null}
function clientIp(req:Request){
  const value=(req.headers.get("x-forwarded-for")?.split(",")[0]??req.headers.get("x-real-ip")??"").trim();
  return value.length<=45&&/^[0-9a-f:.]+$/i.test(value)?value:null;
}
async function digest(value:string){
  const bytes=await crypto.subtle.digest("SHA-256",new TextEncoder().encode(value));
  return Array.from(new Uint8Array(bytes),b=>b.toString(16).padStart(2,"0")).join("");
}
function legacyCode(){const n=crypto.getRandomValues(new Uint32Array(1))[0]%1_000_000;return n.toString().padStart(6,"0")}
function formLabel(value:unknown){const n=Number(value);return Number.isInteger(n)&&n>=1&&n<=6?`Form ${n}`:null}

// Setup modes. Agents before the mode screen send no setup_mode and are Student.
const MODES=new Set(["student","private","staff"]);
const ID_NUMBER=/^[A-Z0-9-]{5,20}$/;
function requestedMode(body:Record<string,unknown>){
  const mode=clean(body.setup_mode,16)?.toLowerCase()??"student";
  return MODES.has(mode)?mode:null;
}
// Codes without a purpose row were issued by the legacy RPC (older authenticator builds).
// Their type follows the school they belong to: a code for Private PrimeBooks or
// RoboKorda HQ is a Private or Staff code; any other school's code is a Student code.
async function codePurpose(codeId:string,schoolId:string){
  const {data,error}=await security.from("setup_code_purposes").select("purpose").eq("setup_code_id",codeId).maybeSingle();
  if(error)throw error;
  if(data?.purpose)return data.purpose as string;
  const {data:system,error:systemError}=await security.from("system_schools").select("role").eq("school_id",schoolId).maybeSingle();
  if(systemError)throw systemError;
  return system?.role==="private"||system?.role==="staff"?system.role as string:"student";
}
// Devices without a profile row are legacy, assigned Student devices.
async function deviceProfile(deviceId:string){
  const {data,error}=await security.from("device_profiles").select("ownership_mode,assignment_status").eq("device_id",deviceId).maybeSingle();
  if(error)throw error;
  return data?{ownership_mode:data.ownership_mode as string,assignment_status:data.assignment_status as string,stored:true}
    :{ownership_mode:"student",assignment_status:"assigned",stored:false};
}

async function schoolName(schoolId:string){
  const {data}=await admin.from("schools").select("name").eq("id",schoolId).maybeSingle();
  return data?.name??"Assigned school";
}

async function lookupDevice(serial:string|null,prime:string|null){
  const fields="id,school_id,student_name,serial,prime_id,form_level,class_name,class_form,class_section,status,auth_user_id,created_at";
  if(serial){
    const {data,error}=await admin.from("devices").select(fields).eq("serial",serial).order("created_at",{ascending:true}).limit(1).maybeSingle();
    if(error)throw error;if(data)return data;
  }
  if(prime){
    const {data,error}=await admin.from("devices").select(fields).eq("prime_id",prime).maybeSingle();
    if(error)throw error;if(data)return data;
  }
  return null;
}

async function recordSetupEvent(
  req:Request, secretHash:string, body:Record<string,unknown>, eventType:string,
  severity:"info"|"warning"|"urgent", outcome:string|null=null,
  schoolId:string|null=null, suppliedDevice:Record<string,any>|null=null,
){
  try{
    const serial=clean(body.serial,200)?.toUpperCase()??null;
    const prime=clean(body.prime_id,200)?.toUpperCase()??null;
    const hardware=clean(body.hardware_id,200)?.toUpperCase()??serial??prime;
    const device=suppliedDevice??await lookupDevice(serial,prime);
    let countQuery=security.from("setup_security_events").select("id",{count:"exact",head:true}).eq("event_type","page_view");
    if(hardware)countQuery=countQuery.eq("hardware_id",hardware);
    else countQuery=countQuery.eq("request_secret_hash",secretHash);
    const {count}=await countQuery;
    const visitNumber=(count??0)+1;
    if(eventType==="page_view"){
      const recent=new Date(Date.now()-2*60_000).toISOString();
      const {count:duplicate}=await security.from("setup_security_events").select("id",{count:"exact",head:true})
        .eq("event_type","page_view").eq("request_secret_hash",secretHash).gte("created_at",recent);
      if((duplicate??0)>0)return {known_device:Boolean(device),repeat_visit:(count??0)>0,visit_number:visitNumber};
    }
    // Setup only runs on a PrimeBook that is not enrolled. If the server already enrolled this
    // hardware, it was wiped (hard reset or reflash): alert its school as urgent.
    const wiped=eventType==="page_view"&&Boolean(device?.auth_user_id);
    const row={
      school_id:schoolId??device?.school_id??null,device_id:device?.id??null,event_type:eventType,
      severity:wiped?"urgent":eventType==="page_view"&&(count??0)>0?"warning":severity,
      request_secret_hash:secretHash,hardware_id:hardware,prime_id:prime,serial,
      model:clean(body.model,200),agent_version:clean(body.agent_version,80),known_device:Boolean(device),
      repeat_visit:(count??0)>0,visit_number:visitNumber,outcome:wiped?"reset_detected":outcome,source_ip:clientIp(req),
      wifi_ssid:clean(body.wifi_ssid,120),callback_phone:clean(body.callback_phone,16),
    };
    const {error}=await security.from("setup_security_events").insert(row);
    if(error)throw error;
    return {known_device:Boolean(device),repeat_visit:row.repeat_visit,visit_number:visitNumber};
  }catch(error){console.error("setup event write failed",error);return null}
}

async function sessionPayload(session:{id:string;school_id:string;device_id:string|null;hardware_id:string},device?:Record<string,unknown>|null,mode="student"){
  const assigned=device??(session.device_id?(await admin.from("devices").select("id,school_id,student_name,serial,prime_id,form_level,class_name,class_form,class_section,status,created_at").eq("id",session.device_id).maybeSingle()).data:null);
  const profile=assigned?.id?await deviceProfile(String(assigned.id)):null;
  return {
    session_id:session.id,
    // "assigned" = setup already finished for this device. Staff and unassigned devices
    // have no student name but do have a profile row.
    assignment_state:assigned&&(assigned.student_name||profile?.stored)?"assigned":"unassigned",
    setup_mode:mode,
    ownership_mode:profile?.ownership_mode??mode,
    assignment_status:profile?.assignment_status??null,
    school_name:await schoolName(session.school_id),
    student_name:assigned?.student_name??null,
    assignment_date:assigned?.created_at??null,
    class_form:assigned?.class_form??(Number(String(assigned?.form_level??"").replace(/^Form\s+/i,""))||null),
    class_section:assigned?.class_section??assigned?.class_name??null,
    form_level:assigned?.form_level??formLabel(assigned?.class_form),
    class_name:assigned?.class_name??assigned?.class_section??null,
    hardware_id:session.hardware_id,
  };
}

// Once a setup code has proved the school/device relationship, prepare the
// single-use enrollment token in the same request. The PrimeBook can then show
// the recovered assignment and finish its embedded security work without a
// second "restore assignment" server round-trip.
async function activateVerifiedSession(
  session:{id:string;setup_code_id:string;school_id:string;device_id:string|null;hardware_id:string},
  device:Record<string,any>,
  mode="student",
){
  const {data:token,error:tokenError}=await admin.rpc("gen_enroll_token");
  if(tokenError||!token)throw new Error("token_create_failed");
  const expires=new Date(Date.now()+7*86400_000).toISOString();
  const {error:updateError}=await admin.from("devices").update({enroll_token:token,enroll_token_expires_at:expires}).eq("id",device.id);
  if(updateError)throw updateError;
  await admin.from("first_boot_sessions").update({device_id:device.id,status:"activated"}).eq("id",session.id);
  await admin.from("school_setup_codes").update({used_at:new Date().toISOString()}).eq("id",session.setup_code_id);
  return {...await sessionPayload(session,device,mode),enroll_token:token,enroll_token_expires_at:expires};
}

async function verifyFirstBoot(req:Request,body:Record<string,unknown>,secretHash:string){
  const setupCode=clean(body.setup_code,6),serial=clean(body.serial,200)?.toUpperCase()??null;
  const prime=clean(body.prime_id,200)?.toUpperCase()??null;
  const hardware=clean(body.hardware_id,200)?.toUpperCase()??serial??prime;
  if(!setupCode||!SIX.test(setupCode))return reply(400,{error:"invalid_setup_code"});
  if(prime&&prime.length<3)return reply(400,{error:"invalid_prime_id"});
  if(!hardware||hardware==="IDENTITY PENDING")return reply(400,{error:"identity_unavailable"});
  const mode=requestedMode(body);if(!mode)return reply(400,{error:"invalid_setup_mode"});
  const chosenSchool=clean(body.school_id,36);
  if(chosenSchool&&!UUID.test(chosenSchool))return reply(400,{error:"invalid_school"});

  const {data:existing}=await admin.from("first_boot_sessions")
    .select("id,setup_code_id,school_id,device_id,hardware_id,expires_at").eq("request_secret_hash",secretHash)
    .gt("expires_at",new Date().toISOString()).order("created_at",{ascending:false}).limit(1).maybeSingle();
  if(existing){
    let purpose;try{purpose=await codePurpose(existing.setup_code_id,existing.school_id)}catch{return reply(500,{error:"setup_code_lookup_failed"})}
    if(purpose!==mode)return reply(409,{error:"code_purpose_mismatch",code_purpose:purpose});
    const payload=await sessionPayload(existing,null,mode);
    if(existing.device_id&&payload.assignment_state==="assigned"){
      const {data:device}=await admin.from("devices").select("id,school_id,student_name,serial,prime_id,form_level,class_name,class_form,class_section,status,created_at").eq("id",existing.device_id).maybeSingle();
      if(device){try{
        await recordSetupEvent(req,secretHash,body,"code_verified","info","existing_assignment",existing.school_id,device);
        return reply(200,await activateVerifiedSession(existing,device,mode));
      }catch{return reply(500,{error:"token_create_failed"})}}
    }
    await recordSetupEvent(req,secretHash,body,"code_verified","info","existing_session",existing.school_id,null);
    return reply(200,payload);
  }

  const codeHash=await digest(setupCode);
  const {data:code,error:codeError}=await admin.from("school_setup_codes")
    .select("id,school_id,claimed_secret_hash,claimed_at,expires_at")
    .eq("code_hash",codeHash).is("used_at",null).gt("expires_at",new Date().toISOString()).maybeSingle();
  if(codeError)return reply(500,{error:"setup_code_lookup_failed"});
  if(!code){await recordSetupEvent(req,secretHash,body,"code_failed","warning","invalid_or_expired");return reply(404,{error:"unknown_setup_code"})}
  const claimFresh=code.claimed_at&&Date.now()-Date.parse(code.claimed_at)<30*60_000;
  if(code.claimed_secret_hash&&code.claimed_secret_hash!==secretHash&&claimFresh){
    await recordSetupEvent(req,secretHash,body,"code_failed","warning","code_in_use",code.school_id);
    return reply(409,{error:"setup_code_in_use"});
  }
  // A code unlocks one setup type: a Student code can never set up a Private device.
  let purpose;try{purpose=await codePurpose(code.id,code.school_id)}catch{return reply(500,{error:"setup_code_lookup_failed"})}
  if(purpose!==mode){
    await recordSetupEvent(req,secretHash,body,"code_failed","warning","purpose_mismatch",code.school_id);
    return reply(409,{error:"code_purpose_mismatch",code_purpose:purpose});
  }
  if(mode==="student"&&chosenSchool&&chosenSchool!==code.school_id){
    await recordSetupEvent(req,secretHash,body,"code_failed","warning","school_mismatch",code.school_id);
    return reply(409,{error:"school_mismatch"});
  }

  const {error:claimError}=await admin.from("school_setup_codes").update({claimed_secret_hash:secretHash,claimed_at:new Date().toISOString()}).eq("id",code.id);
  if(claimError)return reply(500,{error:"setup_code_claim_failed"});
  let device;try{device=await lookupDevice(serial,prime)}catch{return reply(500,{error:"device_lookup_failed"})}
  if(device&&device.school_id!==code.school_id){
    await recordSetupEvent(req,secretHash,body,"code_failed","urgent","assigned_other_school",device.school_id,device);
    return reply(409,{error:"device_assigned_other_school"});
  }
  if(device){
    // Changing a device's ownership mode is a dashboard action, never a re-setup.
    let profile;try{profile=await deviceProfile(device.id)}catch{return reply(500,{error:"device_lookup_failed"})}
    if(profile.ownership_mode!==mode){
      await recordSetupEvent(req,secretHash,body,"code_failed","urgent","device_mode_mismatch",device.school_id,device);
      return reply(409,{error:"device_mode_mismatch",ownership_mode:profile.ownership_mode});
    }
  }
  const row={request_secret_hash:secretHash,setup_code_id:code.id,school_id:code.school_id,device_id:device?.id??null,
    hardware_id:hardware,serial,prime_id:prime,android_id:clean(body.android_id,200),model:clean(body.model,200),status:device?"assigned":"verified"};
  const {data:session,error}=await admin.from("first_boot_sessions").insert(row).select("id,setup_code_id,school_id,device_id,hardware_id").single();
  if(error)return reply(500,{error:"session_create_failed"});
  await recordSetupEvent(req,secretHash,body,"code_verified","info",device?"known_device":"new_device",code.school_id,device??null);
  if(device){try{return reply(200,await activateVerifiedSession(session,device,mode))}catch{return reply(500,{error:"token_create_failed"})}}
  return reply(200,await sessionPayload(session,device,mode));
}

async function finishFirstBoot(body:Record<string,unknown>,secretHash:string,assign:boolean){
  const id=clean(body.session_id,36);if(!id||!UUID.test(id))return reply(400,{error:"invalid_session"});
  const {data:session,error}=await admin.from("first_boot_sessions")
    .select("id,setup_code_id,school_id,device_id,hardware_id,serial,prime_id,android_id,model,status,expires_at")
    .eq("id",id).eq("request_secret_hash",secretHash).gt("expires_at",new Date().toISOString()).maybeSingle();
  if(error)return reply(500,{error:"session_lookup_failed"});if(!session)return reply(404,{error:"unknown_session"});
  const mode=requestedMode(body);if(!mode)return reply(400,{error:"invalid_setup_mode"});
  let purpose;try{purpose=await codePurpose(session.setup_code_id,session.school_id)}catch{return reply(500,{error:"setup_code_lookup_failed"})}
  if(purpose!==mode)return reply(409,{error:"code_purpose_mismatch",code_purpose:purpose});
  let deviceId=session.device_id as string|null;
  let student:string|null=null;
  // Devices finished without a student wait in RoboKorda HQ Factory until a school enrols them.
  let targetSchool=session.school_id as string;
  if(assign){
    if(deviceId)return reply(409,{error:"already_assigned"});
    // Student with a name and class (the original flow); Student with unassigned:true
    // (factory finish, enrolled later from the dashboard); Private with owner details;
    // Staff with no person at all.
    const unassigned=mode==="student"&&body.unassigned===true;
    const named=mode==="student"&&!unassigned;
    let form=0,section:string|null=null;
    let owner:{owner_name:string;id_number:string;phone_e164:string}|null=null;
    if(named){
      student=clean(body.student_name,160);if(!student||student.length<2)return reply(400,{error:"invalid_student_name"});
      form=Number(body.class_form);section=clean(body.class_section,4)?.toUpperCase()??null;
      if(!Number.isInteger(form)||form<1||form>6||!section||!SECTION.test(section))return reply(400,{error:"invalid_student_class"});
    }else if(mode==="private"){
      const ownerName=clean(body.owner_name,160);
      const idNumber=clean(body.owner_id_number,40)?.toUpperCase().replace(/\s+/g,"")??null;
      const phone=clean(body.owner_phone,16);
      if(!ownerName||ownerName.length<2)return reply(400,{error:"invalid_owner_name"});
      if(!idNumber||!ID_NUMBER.test(idNumber))return reply(400,{error:"invalid_owner_id_number"});
      if(!phone||!PHONE.test(phone))return reply(400,{error:"invalid_phone"});
      owner={owner_name:ownerName,id_number:idNumber,phone_e164:phone};student=ownerName;
    }
    let existing;try{existing=await lookupDevice(session.serial,session.prime_id)}catch{return reply(500,{error:"device_lookup_failed"})}
    if(existing){
      if(existing.school_id!==session.school_id)return reply(409,{error:"device_assigned_other_school"});
      deviceId=existing.id;student=existing.student_name;
      if(named)await admin.from("devices").update({class_form:form,class_section:section,form_level:formLabel(form),class_name:section}).eq("id",deviceId);
    }else{
      if(unassigned){
        let factory;try{factory=await systemSchoolId("factory")}catch{return reply(500,{error:"school_lookup_failed"})}
        if(!factory)return reply(503,{error:"factory_school_missing"});
        targetSchool=factory;
      }
      const person=named?{student_name:student,class_form:form,class_section:section,form_level:formLabel(form),class_name:section}
        :{student_name:owner?.owner_name??null};
      const {data:created,error:createError}=await admin.from("devices").insert({school_id:targetSchool,...person,
        model:session.model,serial:session.serial,android_id:session.android_id,prime_id:session.prime_id}).select("id,student_name").single();
      if(createError)return reply(500,{error:"device_create_failed"});deviceId=created.id;student=created.student_name;
      const now=new Date().toISOString();
      const {error:profileError}=await security.from("device_profiles").upsert({device_id:deviceId,ownership_mode:mode,
        assignment_status:unassigned?"unassigned":"assigned",updated_at:now});
      if(profileError)return reply(500,{error:"profile_save_failed"});
    }
    if(owner){
      const {error:ownerError}=await security.from("private_owners").upsert({device_id:deviceId,...owner,updated_at:new Date().toISOString()});
      if(ownerError)return reply(500,{error:"owner_save_failed"});
    }
    if(named)await admin.from("first_boot_sessions").update({class_form:form,class_section:section}).eq("id",session.id);
  }
  if(!deviceId)return reply(409,{error:"assignment_required"});
  const {data:device}=await admin.from("devices").select("id,student_name,status").eq("id",deviceId).eq("school_id",targetSchool).maybeSingle();
  if(!device||device.status==="retired")return reply(409,{error:"device_unavailable"});
  const {data:token,error:tokenError}=await admin.rpc("gen_enroll_token");
  if(tokenError||!token)return reply(500,{error:"token_create_failed"});
  const expires=new Date(Date.now()+7*86400_000).toISOString();
  const {error:updateError}=await admin.from("devices").update({enroll_token:token,enroll_token_expires_at:expires,
    serial:session.serial??undefined,prime_id:session.prime_id??undefined,android_id:session.android_id??undefined,model:session.model??undefined}).eq("id",deviceId);
  if(updateError)return reply(500,{error:"token_save_failed"});
  await admin.from("first_boot_sessions").update({device_id:deviceId,student_name:student??device.student_name,status:"activated"}).eq("id",session.id);
  await admin.from("school_setup_codes").update({used_at:new Date().toISOString()}).eq("id",session.setup_code_id).eq("claimed_secret_hash",secretHash);
  let profile;try{profile=await deviceProfile(deviceId)}catch{return reply(500,{error:"device_lookup_failed"})}
  return reply(200,{device_id:deviceId,student_name:student??device.student_name,enroll_token:token,expires_at:expires,
    ownership_mode:profile.ownership_mode,assignment_status:profile.assignment_status});
}

async function systemSchoolId(role:"staff"|"private"|"factory"){
  const {data,error}=await security.from("system_schools").select("school_id").eq("role",role).maybeSingle();
  if(error)throw error;
  return (data?.school_id as string|undefined)??null;
}

async function hmacHex(key:string,message:string){
  const cryptoKey=await crypto.subtle.importKey("raw",new TextEncoder().encode(key),{name:"HMAC",hash:"SHA-256"},false,["sign"]);
  const signature=await crypto.subtle.sign("HMAC",cryptoKey,new TextEncoder().encode(message));
  return Array.from(new Uint8Array(signature),b=>b.toString(16).padStart(2,"0")).join("");
}
function sameHex(a:string,b:string){
  if(a.length!==b.length)return false;
  let diff=0;for(let i=0;i<a.length;i++)diff|=a.charCodeAt(i)^b.charCodeAt(i);
  return diff===0;
}

// Technician skip. The PrimeBook checks the typed key against a PBKDF2 hash compiled into the
// agent, then proves knowledge of it here with HMAC(SETUP_SKIP_SECRET, request_secret). The raw
// key never leaves the device and the proof only works for this device's request secret.
// A known device gets its existing assignment back; a new one waits unassigned in the factory school.
async function factoryRegister(req:Request,body:Record<string,unknown>,secret:string,secretHash:string){
  const configured=Deno.env.get("SETUP_SKIP_SECRET")??"";
  if(configured.length<12)return reply(503,{error:"skip_unavailable"});
  const serial=clean(body.serial,200)?.toUpperCase()??null,prime=clean(body.prime_id,200)?.toUpperCase()??null;
  const hardware=clean(body.hardware_id,200)?.toUpperCase()??serial??prime;
  if(!hardware||hardware==="IDENTITY PENDING")return reply(400,{error:"identity_unavailable"});
  const since=new Date(Date.now()-15*60_000).toISOString();
  const {count}=await security.from("setup_security_events").select("id",{count:"exact",head:true})
    .eq("request_secret_hash",secretHash).eq("outcome","skip_rejected").gte("created_at",since);
  if((count??0)>=5)return reply(429,{error:"skip_rate_limited"});
  const proof=clean(body.skip_proof,64)?.toLowerCase()??"";
  if(!/^[0-9a-f]{64}$/.test(proof)||!sameHex(proof,await hmacHex(configured,secret))){
    await recordSetupEvent(req,secretHash,body,"code_failed","urgent","skip_rejected");
    return reply(403,{error:"invalid_skip_key"});
  }
  let device;try{device=await lookupDevice(serial,prime)}catch{return reply(500,{error:"device_lookup_failed"})}
  if(!device){
    let factory;try{factory=await systemSchoolId("factory")}catch{return reply(500,{error:"school_lookup_failed"})}
    if(!factory)return reply(503,{error:"factory_school_missing"});
    const {data:created,error:createError}=await admin.from("devices").insert({school_id:factory,student_name:null,
      model:clean(body.model,200),serial,android_id:clean(body.android_id,200),prime_id:prime})
      .select("id,school_id,student_name,serial,prime_id,form_level,class_name,class_form,class_section,status,created_at").single();
    if(createError)return reply(500,{error:"device_create_failed"});
    const {error:profileError}=await security.from("device_profiles").upsert({device_id:created.id,ownership_mode:"student",
      assignment_status:"unassigned",updated_at:new Date().toISOString()});
    if(profileError)return reply(500,{error:"profile_save_failed"});
    device=created;
  }
  if(device.status==="retired")return reply(409,{error:"device_unavailable"});
  const {data:token,error:tokenError}=await admin.rpc("gen_enroll_token");
  if(tokenError||!token)return reply(500,{error:"token_create_failed"});
  const expires=new Date(Date.now()+7*86400_000).toISOString();
  const {error:updateError}=await admin.from("devices").update({enroll_token:token,enroll_token_expires_at:expires}).eq("id",device.id);
  if(updateError)return reply(500,{error:"token_save_failed"});
  let profile;try{profile=await deviceProfile(device.id)}catch{return reply(500,{error:"device_lookup_failed"})}
  await recordSetupEvent(req,secretHash,body,"code_verified","warning","factory_skip",device.school_id,device);
  return reply(200,{
    device_id:device.id,enroll_token:token,enroll_token_expires_at:expires,
    school_name:await schoolName(device.school_id),student_name:device.student_name??null,
    assignment_date:device.created_at??null,class_form:device.class_form??null,class_section:device.class_section??device.class_name??null,
    ownership_mode:profile.ownership_mode,assignment_status:profile.assignment_status,hardware_id:hardware,
  });
}

// Factory Autopilot (V29+). A freshly flashed PrimeBook on the factory Wi-Fi asks for a slot in the
// open production batch (dashboard → Factory). The agent proves it is a PrimeSecure build with
// HMAC(autopilot key, request_secret); the autopilot key is HMAC(SETUP_SKIP_SECRET, "factory-autopilot-v1"),
// so the key compiled into the APK never reveals the technician skip key. The PrimeBook is registered
// exactly like "Finish without a student": RoboKorda HQ Factory, Student, unassigned. A PrimeBook the
// server already knows keeps its existing record (a re-flash never creates a duplicate).
async function autopilotKey(){
  const configured=Deno.env.get("SETUP_SKIP_SECRET")??"";
  return configured.length<12?null:await hmacHex(configured,"factory-autopilot-v1");
}
async function factoryAutopilot(req:Request,body:Record<string,unknown>,secret:string,secretHash:string){
  const key=await autopilotKey();if(!key)return reply(503,{error:"autopilot_unavailable"});
  const serial=clean(body.serial,200)?.toUpperCase()??null,prime=clean(body.prime_id,200)?.toUpperCase()??null;
  const hardware=clean(body.hardware_id,200)?.toUpperCase()??serial??prime;
  if(!hardware||hardware==="IDENTITY PENDING")return reply(400,{error:"identity_unavailable"});
  const since=new Date(Date.now()-15*60_000).toISOString();
  const {count}=await security.from("setup_security_events").select("id",{count:"exact",head:true})
    .eq("request_secret_hash",secretHash).eq("outcome","autopilot_rejected").gte("created_at",since);
  if((count??0)>=5)return reply(429,{error:"autopilot_rate_limited"});
  const proof=clean(body.autopilot_proof,64)?.toLowerCase()??"";
  if(!/^[0-9a-f]{64}$/.test(proof)||!sameHex(proof,await hmacHex(key,secret))){
    await recordSetupEvent(req,secretHash,body,"code_failed","urgent","autopilot_rejected");
    return reply(403,{error:"invalid_autopilot_proof"});
  }
  const {data:claims,error:claimError}=await security.rpc("factory_claim",{p_secret_hash:secretHash,p_hardware:hardware,
    p_serial:serial,p_prime:prime,p_model:clean(body.model,200),p_agent_version:clean(body.agent_version,80)});
  if(claimError){
    const message=String(claimError.message??"");
    if(message.includes("no_active_batch"))return reply(404,{error:"no_active_batch"});
    if(message.includes("batch_full"))return reply(409,{error:"batch_full"});
    console.error("factory claim failed",claimError);return reply(500,{error:"autopilot_claim_failed"});
  }
  const claim=(Array.isArray(claims)?claims[0]:claims) as {batch_id:string;school_id:string;power_off:boolean}|undefined;
  if(!claim)return reply(500,{error:"autopilot_claim_failed"});
  const fail=async(status:number,error:string)=>{
    await security.rpc("factory_report",{p_secret_hash:secretHash,p_status:"failed",p_stage:"register",p_error:error,p_device:null,p_agent_version:null});
    return reply(status,{error});
  };
  let device;try{device=await lookupDevice(serial,prime)}catch{return fail(500,"device_lookup_failed")}
  if(!device){
    let factory;try{factory=await systemSchoolId("factory")}catch{return fail(500,"school_lookup_failed")}
    if(!factory)return fail(503,"factory_school_missing");
    const {data:created,error:createError}=await admin.from("devices").insert({school_id:factory,student_name:null,
      model:clean(body.model,200),serial,android_id:clean(body.android_id,200),prime_id:prime})
      .select("id,school_id,student_name,serial,prime_id,form_level,class_name,class_form,class_section,status,created_at").single();
    if(createError)return fail(500,"device_create_failed");
    const {error:profileError}=await security.from("device_profiles").upsert({device_id:created.id,ownership_mode:"student",
      assignment_status:"unassigned",updated_at:new Date().toISOString()});
    if(profileError)return fail(500,"profile_save_failed");
    device=created;
  }
  if(device.status==="retired")return fail(409,"device_unavailable");
  const {data:token,error:tokenError}=await admin.rpc("gen_enroll_token");
  if(tokenError||!token)return fail(500,"token_create_failed");
  const expires=new Date(Date.now()+7*86400_000).toISOString();
  const {error:updateError}=await admin.from("devices").update({enroll_token:token,enroll_token_expires_at:expires}).eq("id",device.id);
  if(updateError)return fail(500,"token_save_failed");
  let profile;try{profile=await deviceProfile(device.id)}catch{return fail(500,"device_lookup_failed")}
  const {data:release}=await admin.from("agent_releases").select("version_code").eq("active",true)
    .order("version_code",{ascending:false}).limit(1).maybeSingle();
  await security.rpc("factory_report",{p_secret_hash:secretHash,p_status:"enrolling",p_stage:"registered",p_error:null,
    p_device:device.id,p_agent_version:clean(body.agent_version,80)});
  await recordSetupEvent(req,secretHash,body,"code_verified","info","factory_autopilot",device.school_id,device);
  return reply(200,{
    device_id:device.id,enroll_token:token,enroll_token_expires_at:expires,
    school_name:await schoolName(device.school_id),student_name:device.student_name??null,
    assignment_date:device.created_at??null,class_form:device.class_form??null,class_section:device.class_section??device.class_name??null,
    ownership_mode:profile.ownership_mode,assignment_status:profile.assignment_status,hardware_id:hardware,
    batch_id:claim.batch_id,power_off:claim.power_off!==false,min_agent_code:release?.version_code??0,
  });
}
const FACTORY_STATUS=new Set(["enrolling","enrolled","done","failed"]);
async function factoryReport(body:Record<string,unknown>,secretHash:string){
  const status=clean(body.status,16);if(!status||!FACTORY_STATUS.has(status))return reply(400,{error:"invalid_status"});
  const device=clean(body.device_id,36);if(device&&!UUID.test(device))return reply(400,{error:"invalid_device"});
  const {data,error}=await security.rpc("factory_report",{p_secret_hash:secretHash,p_status:status,p_stage:clean(body.stage,60),
    p_error:clean(body.error,500),p_device:device,p_agent_version:clean(body.agent_version,80)});
  if(error)return reply(500,{error:"report_failed"});
  return data===true?reply(200,{ok:true}):reply(404,{error:"unknown_claim"});
}

// Schools for the Student mode dropdown. RoboKorda system schools are excluded.
async function listSchools(){
  const [{data:schools,error},{data:system,error:systemError}]=await Promise.all([
    admin.from("schools").select("id,name").order("name"),
    security.from("system_schools").select("school_id"),
  ]);
  if(error||systemError)return reply(500,{error:"school_list_failed"});
  const hidden=new Set((system??[]).map((row:{school_id:string})=>row.school_id));
  return reply(200,{schools:(schools??[]).filter((s:{id:string})=>!hidden.has(s.id))});
}

Deno.serve(async(req)=>{
  if(req.method!=="POST")return reply(405,{error:"method_not_allowed"});
  let body:Record<string,unknown>;try{body=await req.json()}catch{return reply(400,{error:"invalid_json"})}
  const secret=clean(body.request_secret,64);if(!secret||!UUID.test(secret))return reply(401,{error:"invalid_request_secret"});
  const secretHash=await digest(secret);const action=clean(body.action,32)??"request";
  if(action==="setup_event"){
    const event=clean(body.event,32);
    if(event!=="page_view"&&event!=="support_requested")return reply(400,{error:"invalid_setup_event"});
    const phone=clean(body.callback_phone,16);
    if(phone&&!PHONE.test(phone))return reply(400,{error:"invalid_phone"});
    const since=new Date(Date.now()-15*60_000).toISOString();
    const {count}=await security.from("setup_security_events").select("id",{count:"exact",head:true})
      .eq("request_secret_hash",secretHash).gte("created_at",since);
    if((count??0)>=20)return reply(429,{error:"setup_event_rate_limited"});
    const result=await recordSetupEvent(req,secretHash,body,event,event==="support_requested"?"urgent":"info",
      event==="support_requested"?"callback_requested":"verification_page_opened");
    if(!result)return reply(503,{error:"setup_event_unavailable"});
    return reply(201,{ok:true,...result});
  }
  if(action==="list_schools")return listSchools();
  if(action==="factory_register")return factoryRegister(req,body,secret,secretHash);
  if(action==="factory_autopilot")return factoryAutopilot(req,body,secret,secretHash);
  if(action==="factory_report")return factoryReport(body,secretHash);
  if(action==="verify_code")return verifyFirstBoot(req,body,secretHash);
  if(action==="assign")return finishFirstBoot(body,secretHash,true);
  if(action==="activate")return finishFirstBoot(body,secretHash,false);

  // Compatibility with setup requests already created by earlier pilot APKs.
  if(action==="status"){
    const id=clean(body.request_id,36);if(!id||!UUID.test(id))return reply(400,{error:"invalid_request"});
    const {data:r,error}=await admin.from("device_setup_requests").select("id,status,device_id,student_name,region")
      .eq("id",id).eq("request_secret_hash",secretHash).maybeSingle();
    if(error)return reply(500,{error:"lookup_failed"});if(!r)return reply(404,{error:"unknown_request"});
    let enroll_token:null|string=null,expires_at:null|string=null;
    if(r.status==="approved"&&r.device_id){const {data:d}=await admin.from("devices").select("enroll_token,enroll_token_expires_at").eq("id",r.device_id).maybeSingle();enroll_token=d?.enroll_token??null;expires_at=d?.enroll_token_expires_at??null}
    return reply(200,{...r,enroll_token,expires_at});
  }
  if(action!=="request")return reply(400,{error:"unknown_action"});
  const student=clean(body.student_name,160),region=clean(body.region,80),phone=clean(body.phone,16);
  const school=clean(body.school_id,36),prime=clean(body.prime_id,200)?.toUpperCase()??null;
  if(!student||student.length<2||!region||region.length<2)return reply(400,{error:"invalid_identity"});
  if(!phone||!PHONE.test(phone))return reply(400,{error:"invalid_phone"});
  if(school&&!UUID.test(school))return reply(400,{error:"invalid_school"});if(prime&&prime.length<3)return reply(400,{error:"invalid_prime_id"});
  if(school){const {data:s}=await admin.from("schools").select("id").eq("id",school).maybeSingle();if(!s)return reply(400,{error:"unknown_school"})}
  const {data:open}=await admin.from("device_setup_requests").select("id,status,device_id,verification_code")
    .eq("request_secret_hash",secretHash).in("status",["pending","approved"]).maybeSingle();
  if(open)return reply(200,open);
  const row={request_secret_hash:secretHash,verification_code:legacyCode(),school_id:school,student_name:student,phone_e164:phone,region,
    prime_id:prime,model:clean(body.model,200),serial:clean(body.serial,200),android_id:clean(body.android_id,200)};
  const {data,error}=await admin.from("device_setup_requests").insert(row).select("id,status,device_id,verification_code").single();
  if(error)return reply(500,{error:"request_create_failed"});return reply(201,data);
});
