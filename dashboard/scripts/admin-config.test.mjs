import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import ts from 'typescript';
import React from 'react';
import * as jsxRuntime from 'react/jsx-runtime';
import { renderToStaticMarkup } from 'react-dom/server';
const testDirectory = path.dirname(fileURLToPath(import.meta.url));

// Execute the actual server modules with isolated session/database boundaries.
// No production environment, credentials, database or auth mutations are used.
function load(relative, imports, environment = {}) {
  const source = fs.readFileSync(path.join(testDirectory, '..', relative), 'utf8');
  const js = ts.transpileModule(source, { compilerOptions: {
    target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.CommonJS, jsx: ts.JsxEmit.ReactJSX,
  } }).outputText;
  const targetModule = { exports: {} };
  const scopedRequire = name => {
    if (name in imports) return imports[name];
    if (name === 'react/jsx-runtime') return jsxRuntime;
    throw new Error(`Unexpected import: ${name}`);
  };
  new Function('require', 'module', 'exports', 'process', js)(scopedRequire, targetModule, targetModule.exports, { env: environment });
  return targetModule.exports;
}
const school = { id: 'school-a', name: 'QA School' };
test('Tinkercad preset keeps existing approvals and only edits the form until Save',()=>{
 const values=[];let index=0,mutations=0;
 const hooks={...React,useActionState:()=>[undefined,()=>{mutations++}],useState:initial=>{
  const n=index++;if(!(n in values))values[n]=initial;
  return [values[n],next=>{values[n]=typeof next==='function'?next(values[n]):next}];
 }};
 const {PolicyEditor}=load('src/components/policy-editor.tsx',{
  react:hooks,'@/app/(app)/policy/actions':{},'@/components/form-message':{},'@/components/submit-button':{},'@/lib/supabase/browser':{},
  '@/lib/download-rules':{DOWNLOAD_TOOLS:[]},
 });
 const render=()=>{index=0;return PolicyEditor({policy:{web_filter:'off',web_allowlist:['khanacademy.org']},schoolId:'school-a',canEdit:true,mode:'web'})};
 const find=(node,predicate)=>{if(!node||typeof node!=='object')return; if(predicate(node))return node;for(const child of [node.props?.children].flat(Infinity)){const found=find(child,predicate);if(found)return found;}};
 const before=render();let prevented=false;find(before,node=>node.type==='form'&&node.props.onReset).props.onReset({preventDefault:()=>{prevented=true}});assert(prevented);
 find(before,node=>node.type==='button'&&node.props.children==='Add Tinkercad starter sites').props.onClick();
 const after=render(),sites=find(after,node=>node.props?.name==='web_allowlist').props.value.split('\n');
 assert(sites.includes('khanacademy.org'));assert(sites.includes('tinkercad.com'));assert(sites.includes('accounts.autodesk.com'));assert(!sites.includes('*'));
 assert.equal(find(after,node=>node.props?.name==='web_filter'&&node.props.value==='allowlist').props.checked,true);
 assert.equal(find(after,node=>node.props?.name==='browser_home_url').props.value,'https://www.tinkercad.com/');assert.equal(mutations,0);
});

const storeSource=()=>{const lines=fs.readFileSync(path.join(testDirectory,'../../agent/app/src/main/assets/student/workspace.js'),'utf8').split('\n');
 return ['appCat','appIcon','appBadge','appAction','appCard'].map(name=>lines.find(line=>line.startsWith('function '+name+'('))).join('\n');};
const storeCard=(item,{capability=true,task=null}={})=>new Function('state','agentAtLeast','itemTask','terminalTask','size','icon','esc','progress',storeSource()+';return appCard('+JSON.stringify({id:'app-1',title:'Tinkercad',size:1000,...item})+');')(
 {capabilities:{open_approved_apps:capability,uninstall_optional_apps:true}},()=>true,()=>task,s=>['failed','done','installed','removed','superseded'].includes(s),()=>'',()=>'',s=>s,t=>'<progress data-status="'+t.status+'">');
test('student Open buttons require installed apps and the new native capability',()=>{
 assert.match(storeCard({installed:true,required:true}),/data-action="open_app" data-id="app-1"/);
 assert.doesNotMatch(storeCard({installed:true,required:true},{capability:false}),/data-action="open_app"/);assert.doesNotMatch(storeCard({installed:false,required:true}),/data-action="open_app"/);
});
test('an installed app never shows a stale queued install, but a live reinstall still shows progress',()=>{
 const queued={action:'install',status:'queued'};
 assert.doesNotMatch(storeCard({installed:true,can_uninstall:true},{task:queued}),/<progress/);
 assert.match(storeCard({installed:true,can_uninstall:true},{task:queued}),/data-action="uninstall"/);
 assert.match(storeCard({installed:true},{task:{action:'install',status:'installing'}}),/<progress data-status="installing"/);
 assert.match(storeCard({installed:false},{task:queued}),/<progress data-status="queued"/);
});
function recoveryMarkup(code,releases,target=null) {
 const {DeviceSafetyControls}=load('src/components/device-safety-controls.tsx',{
  react:{...React,useActionState:()=>[undefined,()=>{}]},
  'lucide-react':{ShieldCheck:()=>null,RotateCcw:()=>null},
  '@/app/(app)/devices/actions':{},'./form-message':{FormMessage:()=>null},
  './submit-button':{SubmitButton:({children,disabled})=>React.createElement('button',{disabled},children)},
 });
 return renderToStaticMarkup(React.createElement(DeviceSafetyControls,{deviceId:'qa',installedCode:code,installedVersion:'0.8.1-recovery',releases,
  desired:{revision:1,safe_mode:false,ui_rollback_revision:0,updates_paused:true,recovery_release_id:target}}));
}
const recoveryReleases=[{id:'old',version_code:18,version_name:'0.8.2'},{id:'recovery',version_code:19,version_name:'0.8.1-recovery'},{id:'latest',version_code:20,version_name:'0.8.3'}];
test('publishing defaults to a paused APK and fleet rollout requires explicit opt in',async()=>{
 const saved=[];
 const {addRelease}=load('src/app/(app)/agent/actions.ts',{
  'next/cache':{revalidatePath:()=>{}},'@/lib/auth':{requireStaff:async()=>({role:'super_admin'})},
  '@/lib/supabase/server':{createClient:async()=>({from:()=>({insert:async row=>{saved.push(row);return {error:null}}})})},
 });
 const build={versionCode:20,versionName:'0.8.3',storagePath:'releases/20-qa.apk',sha256:'a'.repeat(64),notes:'QA'};
 assert.match((await addRelease(build)).ok,/published|Published/);assert.equal(saved[0].active,false);
 assert.match((await addRelease({...build,startRollout:true})).ok,/Automatic rollout is enabled/);assert.equal(saved[1].active,true);
});
test('recovery code 19 clearly shows its pin and allows only the newer code 20',()=>{
 const html=recoveryMarkup(19,recoveryReleases,'recovery');
 assert.match(html,/The pinned build is already installed/);
 assert.match(html,/Resume automatic updates to clear this pin/);
 assert.match(html,/<option value="old" disabled="">0.8.2 \(18\) - lower code; rebuild required/);
 assert.match(html,/<option value="recovery" disabled="">0.8.1-recovery \(19\) - installed/);
 assert.match(html,/<option value="latest">0.8.3 \(20\)<\/option>/);
 assert.match(html,/updates until you resume them/);
});
test('no higher-code release disables APK installation and explains an obsolete pin',()=>{
 const html=recoveryMarkup(19,recoveryReleases.slice(0,2),'old');
 assert.match(html,/lower install code and cannot replace this APK/);
 assert.match(html,/<button disabled="">Install selected APK<\/button>/);
});
test('package blocking accepts unique IDs and rejects wildcards, labels and oversized lists',()=>{
 const {parseBlockedPackages}=load('src/lib/package-rules.ts',{});
 assert.deepEqual(parseBlockedPackages('com.example.app\norg.school.quiz,com.example.app',['com.floydwiz.browser']),['com.floydwiz.browser','com.example.app','org.school.quiz']);
 for(const text of ['Google Chrome','com.*','https://example.test','com.foo;rm -rf','com..app'])assert.throws(()=>parseBlockedPackages(text,[]));
 assert.throws(()=>parseBlockedPackages(Array.from({length:101},(_,n)=>'com.app'+n).join('\n'),[]));
});
const owner = { id: 'owner', email: 'verified@example.test', role: 'school_admin', schoolId: school.id, fullName: 'QA Admin' };
const teacher = { id: 'other', role: 'teacher', school_id: school.id, full_name: 'QA Teacher' };
const form = fields => { const result = new FormData(); for (const [key, value] of Object.entries(fields)) result.set(key, value); return result; };

function setup(options = {}) {
  const events = [];
  const staff = options.staff || owner;
  const target = options.target || teacher;
  const people = options.people || [{ ...owner, school_id: school.id, full_name: owner.fullName }, teacher];
  const client = { from(table) {
    let mutation = false;
    const query = {
      select() { return query; }, eq() { return query; }, order() { return query; },
      maybeSingle: async () => ({ data: table === 'devices' ? { id: 'device', school_id: school.id, auth_user_id: options.deviceAuth === undefined ? 'device-user' : options.deviceAuth } : target }),
      delete() { mutation = true; events.push(`${table}.delete`); return query; },
      update() { mutation = true; events.push(`${table}.update`); return query; },
      insert() { mutation = true; events.push(`${table}.insert`); return query; },
      then(resolve, reject) { return Promise.resolve(mutation ? { data: [{ id: target.id }], error: options.databaseError || null } : { data: people }).then(resolve, reject); },
    };
    return query;
  } };
  const admin = { auth: { admin: {
    createUser: async () => { events.push('auth.create'); return { data: { user: { id: 'new-user' } } }; },
    updateUserById: async () => { events.push('auth.update'); return {}; },
    deleteUser: async () => { events.push('auth.delete'); return { error: options.authError || null }; },
    getUserById: async id => { events.push('auth.lookup'); if (options.lookupThrows) throw Error('Unavailable'); return options.lookupError ? { data: {}, error: { message: 'Unavailable' } } : { data: { user: { email: `${id}@example.test` } } }; },
  } } };
  const imports = {
    'next/cache': { revalidatePath: () => events.push('revalidate') },
    'next/navigation': { redirect: () => { throw Error('TEST_REDIRECT'); } },
    '@/lib/auth': { requireStaff: async () => staff, getCurrentSchool: async () => school, canManage: (user, id) => user.role === 'super_admin' || (user.role === 'school_admin' && user.schoolId === id), ROLE_LABEL: { school_admin: 'School admin', teacher: 'Teacher' } },
    '@/lib/supabase/server': { createClient: async () => client },
    '@/lib/password-vault': { vaultConfigured: () => false, storePassword: async () => {} },
    '@/lib/supabase/admin': { hasAdminConfig: () => !!options.configured, createAdminClient: () => { events.push('admin.client'); assert(options.configured, 'Unconfigured admin client must never be constructed'); return admin; } },
  };
  return { events, imports, staffActions: () => load('src/app/(app)/staff/actions.ts', imports), deviceActions: () => load('src/app/(app)/devices/actions.ts', imports) };
}
const mutationEvents = events => events.filter(event => /\.(delete|update|insert)$/.test(event) || /^auth\.(create|update|delete)$/.test(event));

test('server config helper exposes only a boolean and treats whitespace as missing', () => {
  const imports = { 'server-only': {}, '@supabase/supabase-js': { createClient: () => ({}) }, '@/lib/env': { SUPABASE_URL: 'https://example.test' } };
  for (const value of [undefined, '', '  ']) {
    const api = load('src/lib/supabase/admin.ts', imports, { SUPABASE_SERVICE_ROLE_KEY: value });
    assert.equal(api.hasAdminConfig(), false);
    assert.throws(api.createAdminClient, /not set/);
    assert.deepEqual(Object.keys(api).sort(), ['createAdminClient', 'hasAdminConfig']);
  }
  assert.equal(load('src/lib/supabase/admin.ts', imports, { SUPABASE_SERVICE_ROLE_KEY: 'isolated-fixture-value' }).hasAdminConfig(), true);
});

for (const [name, fields] of [
  ['addStaff', { full_name: 'New Teacher', email: 'new@example.test', password: 'testing123', role: 'teacher' }],
  ['resetPassword', { id: teacher.id, password: 'testing123' }],
  ['removeStaff', { id: teacher.id }],
]) test(`${name}: missing configuration returns an error before any mutation`, async () => {
  const state = setup();
  const result = await state.staffActions()[name](undefined, form(fields));
  assert.match(result.error, /unavailable/);
  assert.deepEqual(mutationEvents(state.events), []);
  assert(!state.events.includes('admin.client'));
});

test('role changes still use RLS when login administration is unavailable', async () => {
  const state = setup();
  assert.equal((await state.staffActions().changeRole(undefined, form({ id: teacher.id, role: 'school_admin' }))).ok, 'Role updated.');
  assert.deepEqual(mutationEvents(state.events), ['profiles.update']);
});

for (const target of [{ ...teacher, id: owner.id }, { ...teacher, school_id: 'other-school' }, { ...teacher, role: 'super_admin' }]) {
  test(`staff authorization stays enforced for ${target.id}/${target.school_id}/${target.role}`, async () => {
    const state = setup({ configured: true, target });
    assert.match((await state.staffActions().removeStaff(undefined, form({ id: target.id }))).error, /can't remove/);
    assert.deepEqual(mutationEvents(state.events), []);
    assert(!state.events.includes('admin.client'));
  });
}

test('teachers cannot add staff even if login administration is configured', async () => {
  const state = setup({ configured: true, staff: { ...owner, role: 'teacher' } });
  assert.match((await state.staffActions().addStaff(undefined, form({ full_name: 'New', email: 'new@example.test', password: 'testing123', role: 'teacher' }))).error, /can't add/);
  assert.deepEqual(mutationEvents(state.events), []);
});

test('configured staff removal respects a database denial before deleting a login', async () => {
  const state = setup({ configured: true, databaseError: { message: 'RLS denied' } });
  assert.equal((await state.staffActions().removeStaff(undefined, form({ id: teacher.id }))).error, 'RLS denied');
  assert(!state.events.includes('auth.delete'));
});

test('configured staff removal resolves configuration before deleting and reports auth failure', async () => {
  const state = setup({ configured: true, authError: { message: 'Offline' } });
  const result = await state.staffActions().removeStaff(undefined, form({ id: teacher.id }));
  assert(state.events.indexOf('admin.client') < state.events.indexOf('profiles.delete'));
  assert.match(result.error, /login could not be deleted/);
  assert.equal(result.ok, undefined);
});

test('enrolled device cannot be deleted without login administration', async () => {
  const state = setup();
  assert.match((await state.deviceActions().deleteDevice(undefined, form({ id: 'device' }))).error, /has not been deleted/);
  assert.deepEqual(mutationEvents(state.events), []);
});

test('unenrolled device without an auth account can still be deleted without the key', async () => {
  const state = setup({ deviceAuth: null });
  await assert.rejects(state.deviceActions().deleteDevice(undefined, form({ id: 'device' })), /TEST_REDIRECT/);
  assert.deepEqual(mutationEvents(state.events), ['devices.delete']);
  assert(!state.events.includes('admin.client'));
});

test('unauthorized device deletion does not reach configuration or mutation', async () => {
  const state = setup({ configured: true, staff: { ...owner, schoolId: 'other-school' } });
  assert.match((await state.deviceActions().deleteDevice(undefined, form({ id: 'device' }))).error, /can't delete/);
  assert.deepEqual(mutationEvents(state.events), []);
  assert(!state.events.includes('admin.client'));
});

test('configured device removal reports incomplete login cleanup', async () => {
  const state = setup({ configured: true, authError: { message: 'Offline' } });
  assert.match((await state.deviceActions().deleteDevice(undefined, form({ id: 'device' }))).error, /login could not be removed/);
  assert(state.events.indexOf('admin.client') < state.events.indexOf('devices.delete'));
});

async function pageHtml(options) {
  const state = setup(options);
  const Page = load('src/app/(app)/staff/page.tsx', { ...state.imports,
    '@/components/page-header': { PageHeader: ({ title }) => React.createElement('h1', null, title) },
    './forms': { AddStaffForm: () => React.createElement('button', null, 'Add staff'), StaffActions: ({ loginManagement }) => React.createElement('div', null, 'Role picker', loginManagement && 'Reset password / Remove') },
    'lucide-react': { Info: () => React.createElement('svg') },
    '@/lib/classes': { classOptions: (rows) => (rows || []).map((r) => ({ id: r.id, label: r.form_level, form: r.form_level })) },
    '../teaching/forms': { TeacherClassesForm: () => React.createElement('div', null, 'Classes') },
  }).default;
  return { html: renderToStaticMarkup(await Page()), events: state.events };
}

test('Staff renders its RLS roster and verified own email with no admin config', async () => {
  const { html, events } = await pageHtml({ configured: false });
  assert.match(html, /<h1>Staff<\/h1>/);
  assert.match(html, /QA Teacher/);
  assert.match(html, /verified@example.test/);
  assert.match(html, /Email unavailable/);
  assert.match(html, /Role picker/);
  assert(!html.includes('Add staff'));
  assert(!html.includes('Reset password / Remove'));
  assert(!events.includes('admin.client'));
});

for (const failure of ['lookupError', 'lookupThrows']) test(`Staff roster survives ${failure} with configured login management`, async () => {
  const { html } = await pageHtml({ configured: true, [failure]: true });
  assert.match(html, /QA Teacher/);
  assert.match(html, /verified@example.test/);
  assert.match(html, /Some staff email addresses are unavailable/);
});

test('StaffActions hides only login-specific actions when configuration is unavailable', () => {
  const Forms = load('src/app/(app)/staff/forms.tsx', {
    react: { ...React, useActionState: () => [undefined, () => {}], useState: () => [false, () => {}] },
    './actions': {}, '@/components/form-message': { FormMessage: () => null },
    '@/components/submit-button': { SubmitButton: ({ children }) => React.createElement('button', null, children) },
  });
  const missing = renderToStaticMarkup(Forms.StaffActions({ id: teacher.id, role: 'teacher', loginManagement: false }));
  assert.match(missing, /<select/);
  assert(!missing.includes('Reset password'));
  assert(!missing.includes('>Remove<'));
  const configured = renderToStaticMarkup(Forms.StaffActions({ id: teacher.id, role: 'teacher', loginManagement: true }));
  assert.match(configured, /Reset password/);
  assert.match(configured, />Remove</);
});
