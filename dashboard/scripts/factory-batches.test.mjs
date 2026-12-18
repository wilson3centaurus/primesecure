import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import ts from 'typescript';
const root = path.join(path.dirname(fileURLToPath(import.meta.url)), '..');

// Runs the real server actions with stubbed auth and database; nothing touches production.
function load(role, calls) {
  const source = fs.readFileSync(path.join(root, 'src/app/(app)/factory/actions.ts'), 'utf8');
  const js = ts.transpileModule(source, { compilerOptions: { target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.CommonJS } }).outputText;
  const client = { schema: s => ({ rpc: async (name, args) => { calls.push({ s, name, args }); return { error: null }; } }) };
  const imports = {
    'next/cache': { revalidatePath: () => {} },
    '@/lib/auth': { requireStaff: async () => ({ role }) },
    '@/lib/supabase/server': { createClient: async () => client },
  };
  const m = { exports: {} };
  new Function('require', 'module', 'exports', js)(n => { if (n in imports) return imports[n]; throw new Error(n); }, m, m.exports);
  return m.exports;
}
const form = o => { const f = new FormData(); for (const [k, v] of Object.entries(o)) f.set(k, v); return f; };
const SCHOOL = '0b8f3c1e-1111-4222-8333-444455556666';

test('only RoboKorda admins open or change factory batches', async () => {
  for (const role of ['school_admin', 'teacher']) {
    const calls = [];
    const { createFactoryBatch, updateFactoryBatch } = load(role, calls);
    assert.match((await createFactoryBatch(undefined, form({ label: 'x', school: SCHOOL, quota: '5', hours: '2' }))).error, /RoboKorda/);
    assert.match((await updateFactoryBatch(undefined, form({ id: SCHOOL, intent: 'close' }))).error, /RoboKorda/);
    assert.equal(calls.length, 0);
  }
});

test('opening a batch validates input and calls the primesecure RPC', async () => {
  const calls = [];
  const { createFactoryBatch } = load('super_admin', calls);
  assert.ok((await createFactoryBatch(undefined, form({ label: '', school: SCHOOL, quota: '150', hours: '72' }))).error);
  assert.ok((await createFactoryBatch(undefined, form({ label: 'A', school: 'nope', quota: '150', hours: '72' }))).error);
  assert.ok((await createFactoryBatch(undefined, form({ label: 'A', school: SCHOOL, quota: '0', hours: '72' }))).error);
  assert.ok((await createFactoryBatch(undefined, form({ label: 'A', school: SCHOOL, quota: '150', hours: '721' }))).error);
  assert.equal(calls.length, 0);
  const ok = await createFactoryBatch(undefined, form({ label: ' Rusununguko 150 ', school: SCHOOL, quota: '150', hours: '72', power_off: 'on' }));
  assert.ok(ok.ok, ok.error);
  assert.deepEqual(calls, [{ s: 'primesecure', name: 'staff_create_factory_batch', args: { p_label: 'Rusununguko 150', p_school: SCHOOL, p_quota: 150, p_hours: 72, p_power_off: true } }]);
});

test('closing ignores quota/hours; updating needs one of them', async () => {
  const calls = [];
  const { updateFactoryBatch } = load('super_admin', calls);
  assert.ok((await updateFactoryBatch(undefined, form({ id: SCHOOL, intent: 'update' }))).error);
  assert.ok((await updateFactoryBatch(undefined, form({ id: SCHOOL, intent: 'update', quota: '9999' }))).error);
  assert.ok((await updateFactoryBatch(undefined, form({ id: SCHOOL, intent: 'close', quota: '200' }))).ok);
  assert.ok((await updateFactoryBatch(undefined, form({ id: SCHOOL, intent: 'update', quota: '200' }))).ok);
  assert.deepEqual(calls.map(c => c.args), [
    { p_id: SCHOOL, p_close: true, p_quota: null, p_hours: null },
    { p_id: SCHOOL, p_close: false, p_quota: 200, p_hours: null },
  ]);
});

test('Factory page and navigation are super-admin only', () => {
  const page = fs.readFileSync(path.join(root, 'src/app/(app)/factory/page.tsx'), 'utf8');
  assert.match(page, /staff\.role !== "super_admin"\) redirect/);
  const layout = fs.readFileSync(path.join(root, 'src/app/(app)/layout.tsx'), 'utf8');
  assert.match(layout, /staff\.role==="super_admin"&&<NavLink href="\/factory">/);
});
