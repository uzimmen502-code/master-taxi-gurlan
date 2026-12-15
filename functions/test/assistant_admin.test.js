/**
 * assistant_admin.js — AVA AI созламалари (С7): admin рол, оқ рўйхат, тур/чегара, admin_audit (ким/қачон/олдин/кейин),
 * идемпотентлик, версия қулфи, махфий майдонлар (systemPrompt, freeProPhones) ҳеч қачон қайтарилмайди/қабул қилинмайди.
 * Эмулятор шарт эмас (хотирадаги Firestore тақлиди). Ишлатиш: node test/assistant_admin.test.js
 */
'use strict';

const assert = require('assert');
const { makeDb, SERVER_TS } = require('./helpers/ai_fake_db');
const A = require('../assistant_admin');

class HttpsError extends Error {
  constructor(code, message, details) { super(message); this.code = code; this.details = details; }
}
const functions = { https: { HttpsError, onCall: (fn) => fn } };
const admin = { firestore: { FieldValue: { serverTimestamp: () => SERVER_TS } } };
const ADMIN = '998900000001';
const USER = '998900000002';

function setup() {
  const db = makeDb();
  db.seed(`users/${ADMIN}`, { role: 'admin' });
  db.seed(`users/${USER}`, { role: 'user' });
  db.seed('settings/assistant', {
    enabled: true, model: 'gpt-6.1-terra', systemPrompt: 'SECRET PROMPT', freeProPhones: ['998911111111'],
    packages: [{ id: 'd10', days: 10, price: 25000 }], priceSearchStage: 'off',
  });
  // index.js requireCallerRoles нусхаси (токен телефони → users/{uid}.role).
  const requireCallerRoles = async (context, roles, msg) => {
    if (!context || !context.auth) throw new HttpsError('unauthenticated', 'Authentication required');
    const uid = String(context.auth.token.phone_number || '').replace(/\D/g, '');
    if (uid.length < 9) throw new HttpsError('unauthenticated', 'Phone token required');
    const s = await db.collection('users').doc(uid).get();
    const role = (s.data() || {}).role || 'user';
    if (!roles.includes(role)) throw new HttpsError('permission-denied', msg || 'Insufficient role');
    return uid;
  };
  const ex = {};
  A.attachAssistantAdmin(ex, { functions, db, admin, requireCallerRoles });
  return { db, ex };
}
const ctx = (phone) => ({ auth: { uid: 'x', token: { phone_number: `+${phone}` } } });
async function rejects(p, code, detailCode) {
  try { await p; } catch (e) {
    assert.strictEqual(e.code, code, e.message);
    if (detailCode) { assert.strictEqual(e.details && e.details.code, detailCode); assert.strictEqual(e.details.reason, detailCode); }
    return e;
  }
  throw new Error(`expected ${code}`);
}

const tests = [];
const test = (n, f) => tests.push({ n, f });

test('non-admin and anonymous denied (get + update)', async () => {
  const { ex } = setup();
  await rejects(ex.assistantAdminGetSettings({}, ctx(USER)), 'permission-denied', 'PERMISSION_DENIED');
  await rejects(ex.assistantAdminUpdateSettings({ settings: { enabled: false } }, ctx(USER)), 'permission-denied', 'PERMISSION_DENIED');
  await rejects(ex.assistantAdminGetSettings({}, {}), 'unauthenticated', 'UNAUTHENTICATED');
});

test('get: only whitelisted keys with defaults; secrets never returned', async () => {
  const { ex } = setup();
  const r = await ex.assistantAdminGetSettings({}, ctx(ADMIN));
  assert.deepStrictEqual(Object.keys(r.settings).sort(), [...A.EDITABLE_KEYS].sort());
  assert.strictEqual(r.settings.model, 'gpt-6.1-terra');
  assert.strictEqual(r.settings.agentStage, 'off');
  assert.strictEqual(r.settings.dailyBudgetUsd, 3);
  assert.strictEqual(r.settings.freeDailyLimit, 10);
  const s = JSON.stringify(r);
  for (const leak of ['SECRET PROMPT', '998911111111', 'systemPrompt', 'freeProPhones', 'packages']) assert.ok(!s.includes(leak), leak);
});

test('update: validates, writes only changed keys with merge, audit before/after, idempotent', async () => {
  const { db, ex } = setup();
  const patch = {
    agentStage: 'internal', agentTesterIds: ['901234567', '+998 90 123 45 67', '998907654321'], agentPilotDistrictIds: ['gurlan'],
    dailyBudgetUsd: 2.5, model: 'gpt-6.1-terra', reasoningEffort: 'low', proDailyLimit: 200,
  };
  const r = await ex.assistantAdminUpdateSettings({ settings: patch, reason: 'pilot' }, ctx(ADMIN));
  assert.deepStrictEqual([r.ok, r.changed, r.version, r.changedKeys], [true, true, 1, ['reasoningEffort', 'agentStage', 'agentTesterIds', 'agentPilotDistrictIds', 'dailyBudgetUsd', 'proDailyLimit']]);
  // Жавоб — сақлангандан кейинги самарали қийматлар (илова админ экрани шартномаси), фақат оқ рўйхат, махфий йўқ.
  assert.deepStrictEqual(Object.keys(r.settings).sort(), [...A.EDITABLE_KEYS].sort());
  assert.deepStrictEqual([r.settings.agentStage, r.settings.dailyBudgetUsd, r.settings.model, r.settings.freeDailyLimit], ['internal', 2.5, 'gpt-6.1-terra', 10]);
  assert.ok(!JSON.stringify(r).includes('SECRET') && !JSON.stringify(r).includes('998911111111'));
  const doc = db.read('settings/assistant');
  assert.strictEqual(doc.systemPrompt, 'SECRET PROMPT', 'other fields untouched');
  assert.deepStrictEqual(doc.freeProPhones, ['998911111111']);
  assert.deepStrictEqual(doc.agentTesterIds, ['998901234567', '998907654321']);
  assert.strictEqual(doc.dailyBudgetUsd, 2.5);
  assert.strictEqual(doc.updatedBy, ADMIN);
  const audits = db.list('admin_audit');
  assert.strictEqual(audits.length, 1);
  const au = audits[0];
  assert.strictEqual(au.kind, 'assistant_settings');
  assert.strictEqual(au.actor, ADMIN);
  assert.strictEqual(au.target, 'settings/assistant v1');
  assert.strictEqual(au.reason, 'pilot');
  assert.deepStrictEqual(au.before, { reasoningEffort: null, agentStage: null, agentTesterIds: null, agentPilotDistrictIds: null, dailyBudgetUsd: null, proDailyLimit: null });
  assert.strictEqual(au.after.agentStage, 'internal');
  assert.ok(au.at, 'when');
  assert.ok(!JSON.stringify(au).includes('SECRET'));
  // Такрор — ўзгариш йўқ: ёзув ва audit йўқ (эскирган expectedVersion ҳам зиддият бермайди).
  const again = await ex.assistantAdminUpdateSettings({ settings: patch, expectedVersion: 0 }, ctx(ADMIN));
  assert.deepStrictEqual([again.changed, again.version, again.changedKeys, again.settings.agentStage], [false, 1, [], 'internal']);
  assert.strictEqual(db.list('admin_audit').length, 1);
});

test('update: forbidden/unknown keys and bad values rejected; version conflict', async () => {
  const { db, ex } = setup();
  const bad = async (settings, needle) => {
    const e = await rejects(ex.assistantAdminUpdateSettings({ settings }, ctx(ADMIN)), 'invalid-argument', 'SETTINGS_INVALID');
    assert.ok(e.details.errors.some((x) => x.includes(needle)), `${needle}: ${e.details.errors}`);
  };
  await bad({ systemPrompt: 'x' }, 'FIELD_FORBIDDEN systemPrompt');
  await bad({ freeProPhones: ['998900000003'] }, 'FIELD_FORBIDDEN freeProPhones');
  await bad({ packages: [] }, 'FIELD_FORBIDDEN packages');
  await bad({ foo: 1 }, 'FIELD_UNKNOWN foo');
  await bad({ enabled: 'yes' }, 'TYPE_BOOL');
  await bad({ model: 'gpt 6; rm -rf' }, 'MODEL_INVALID');
  await bad({ reasoningEffort: 'max' }, 'EFFORT_INVALID');
  await bad({ agentStage: 'beta' }, 'STAGE_INVALID');
  await bad({ priceSearchStage: 'pilot' }, 'STAGE_INVALID');
  await bad({ agentTesterIds: ['12345'] }, 'PHONE_INVALID');
  await bad({ agentPilotDistrictIds: ['Gurlan!'] }, 'DISTRICT_INVALID');
  await bad({ dailyBudgetUsd: 1.234 }, 'BUDGET_INVALID');
  await bad({ dailyBudgetUsd: -1 }, 'BUDGET_INVALID');
  await bad({ dailyBudgetUsd: 1001 }, 'BUDGET_INVALID');
  await bad({ freeDailyLimit: 1.5 }, 'LIMIT_INVALID');
  await bad({ proDailyLimit: 20000 }, 'LIMIT_INVALID');
  await rejects(ex.assistantAdminUpdateSettings({ settings: {} }, ctx(ADMIN)), 'invalid-argument');
  await rejects(ex.assistantAdminUpdateSettings({}, ctx(ADMIN)), 'invalid-argument');
  assert.strictEqual(db.list('admin_audit').length, 0);
  await ex.assistantAdminUpdateSettings({ settings: { enabled: false } }, ctx(ADMIN));
  await rejects(ex.assistantAdminUpdateSettings({ settings: { freeDailyLimit: 5 }, expectedVersion: 0 }, ctx(ADMIN)), 'failed-precondition', 'VERSION_CONFLICT');
  const ok = await ex.assistantAdminUpdateSettings({ settings: { freeDailyLimit: 5 }, expectedVersion: 1 }, ctx(ADMIN));
  assert.strictEqual(ok.version, 2);
  assert.strictEqual(db.list('admin_audit').length, 2);
});

test('pure: validatePatch boundaries', () => {
  assert.deepStrictEqual(A.validatePatch({ dailyBudgetUsd: 0 }), { ok: true, patch: { dailyBudgetUsd: 0 } });
  assert.deepStrictEqual(A.validatePatch({ dailyBudgetUsd: 1000 }), { ok: true, patch: { dailyBudgetUsd: 1000 } });
  assert.deepStrictEqual(A.validatePatch({ agentTesterIds: [] }), { ok: true, patch: { agentTesterIds: [] } });
  assert.strictEqual(A.validatePatch({ agentTesterIds: new Array(201).fill('998900000001') }).ok, false);
  assert.deepStrictEqual(A.validatePatch({ model: ' gpt-6-luna ' }), { ok: true, patch: { model: 'gpt-6-luna' } });
  assert.strictEqual(A.validatePatch(null).ok, false);
});

(async () => {
  let pass = 0; let fail = 0;
  for (const t of tests) {
    try { await t.f(); pass += 1; console.log(`  ok  ${t.n}`); } catch (e) { fail += 1; console.log(`  FAIL ${t.n}\n    ${e && e.stack}`); }
  }
  console.log(`\nassistant_admin: ${pass} passed, ${fail} failed`);
  process.exit(fail ? 1 : 0);
})();
