/**
 * functions/tools/migrate_device_binding_keys.js — emulator testi (ega 2026-12-06, «розиман» b-band).
 *
 *   firebase emulators:exec --only firestore --project demo-devkeys-tool "node functions/test/migrate_device_binding_keys_tool.test.js"
 *
 * DRY-RUN reja → apply (har amal tranzaksiya) → verify (0 qoldi) → takror apply (idempotent, 0 yozuv) →
 * rollback (asl holat tiklanadi, ko'chirilgan nusxalar o'chiriladi) → zaxira seriyalash (Timestamp saqlanadi).
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-devkeys-tool';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const admin = require('firebase-admin');
admin.initializeApp({ projectId: process.env.GCLOUD_PROJECT });
const db = admin.firestore();
const tool = require('../tools/migrate_device_binding_keys');
const K = require('../device_binding_keys');

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e && e.stack ? e.stack.split('\n').slice(0, 3).join(' | ') : e}`);
  }
};
const get = async (p) => (await db.doc(p).get()).data();
const H = (c) => c.repeat(64).slice(0, 64);
const P = '998941000001';
const RAW = H('a');
const KEY = K.bindingKeyOf(RAW);
const FP = { platform: 'android', firebaseInstallationId: 'fid_tool_00001', ssaid: 'ss_tool_0001', model: 'X', brand: 'Y' };
const silent = () => {};

async function clear() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}

async function seed() {
  const ts = admin.firestore.Timestamp.fromMillis(1764000000000);
  await db.doc(`device_bindings/${RAW}`).set({ phone: P, deviceFingerprintHash: RAW, fingerprint: FP, firstRegisteredAt: ts });
  await db.doc(`device_bindings/${K.bindingKeyOf(H('b'))}`).set({ phone: '998941000002', keyVersion: 2, fingerprint: K.protectFingerprint(FP) });
  await db.doc(`device_aliases/${P}`).set({ phone: P, deviceFingerprintHash: RAW });
  await db.doc('device_transfer_requests/rq1').set({ phone: P, fromHash: RAW, toHash: H('c'), toFingerprint: FP, status: 'pending', createdAt: ts });
  await db.doc(`device_binding_denials/${P}__${H('c')}`).set({ phone: P, blockedUntil: ts });
  await db.doc(`incentive_device_claims/relative_link_${RAW}`).set({ programId: 'relative_link', personKey: P });
  await db.doc(`pending_codes/${P}`).set({ status: 'pending', deviceFingerprintHash: RAW, fingerprint: FP });
}

(async () => {
  await clear();
  await seed();
  let plan;
  let backup;

  await check('T1 DRY-RUN reja: 6 amal, 0 ziddiyat, v2 hujjat tegilmaydi; hech narsa yozilmadi', async () => {
    plan = (await tool.buildPlan(db)).plan;
    assert.strictEqual(plan.ops.length, 6);
    assert.strictEqual(plan.conflicts.length, 0);
    assert.ok(await get(`device_bindings/${RAW}`), 'reja yozmaydi');
    const red = JSON.stringify(plan.ops.map(tool.redactOp));
    assert.ok(!red.includes(RAW), 'konsol chiqishida xom hash yo\'q');
  });

  await check('T2 apply: hammasi ko\'chdi; xom ID/qiymat qolmadi; Timestamp saqlandi; verify → 0', async () => {
    const { input } = await tool.buildPlan(db);
    backup = { runId: 'run_t', project: process.env.GCLOUD_PROJECT, entries: plan.ops.map((op) => tool.backupEntry(op, input, admin)) };
    backup = JSON.parse(JSON.stringify(backup)); // faylga yozib o'qish simulyatsiyasi
    const r = await tool.applyPlan(db, admin, plan, { runId: 'run_t', log: silent });
    assert.deepStrictEqual(r, { applied: 6, skipped: 0 });
    assert.strictEqual(await get(`device_bindings/${RAW}`), undefined);
    const b = await get(`device_bindings/${KEY}`);
    assert.strictEqual(b.keyVersion, 2);
    assert.strictEqual(b.keyMigration, 'run_t');
    assert.strictEqual(b.firstRegisteredAt.toMillis(), 1764000000000);
    assert.match(b.fingerprint.firebaseInstallationId, /^h1:/);
    assert.deepStrictEqual([(await get(`device_aliases/${P}`)).deviceFingerprintHash, (await get(`device_aliases/${P}`)).keyVersion], [KEY, 2]);
    const rq = await get('device_transfer_requests/rq1');
    assert.deepStrictEqual([rq.fromHash, rq.toHash, rq.keyVersion], [KEY, K.bindingKeyOf(H('c')), 2]);
    assert.ok(await get(`device_binding_denials/${P}__${K.bindingKeyOf(H('c'))}`));
    assert.ok(await get(`incentive_device_claims/relative_link_${KEY}`));
    const pc = await get(`pending_codes/${P}`);
    assert.strictEqual(pc.deviceFingerprintHash, undefined);
    assert.strictEqual(pc.fingerprint, undefined);
    assert.strictEqual(pc.status, 'pending');
    const v = await tool.verify(db);
    assert.strictEqual(v.remainingOps, 0);
  });

  await check('T3 takror apply (eski reja bilan) — idempotent: 0 yozuv, hammasi skip', async () => {
    const r = await tool.applyPlan(db, admin, plan, { runId: 'run_t2', log: silent });
    assert.strictEqual(r.applied, 0);
    assert.strictEqual(r.skipped, 6);
  });

  await check('T4 jonli server orada alias\'ni yangi qurilmaga (v2) yozgan bo\'lsa — migratsiya tegmaydi', async () => {
    await db.doc('device_aliases/998941000009').set({ phone: '998941000009', deviceFingerprintHash: H('d') });
    const p2 = (await tool.buildPlan(db)).plan;
    const newer = K.bindingKeyOf(H('e'));
    await db.doc('device_aliases/998941000009').set({ deviceFingerprintHash: newer, keyVersion: 2 });
    const r = await tool.applyPlan(db, admin, { ops: p2.ops.filter((o) => o.id === '998941000009') }, { runId: 'run_t3', log: silent });
    assert.strictEqual(r.skipped, 1);
    assert.strictEqual((await get('device_aliases/998941000009')).deviceFingerprintHash, newer);
  });

  await check('T5 rollback: asl hujjatlar tiklandi (xom ID qaytdi), ko\'chirilgan nusxalar o\'chdi, reja yana 6 amal', async () => {
    await db.doc('device_aliases/998941000009').delete();
    const r = await tool.rollback(db, admin, backup, { log: silent });
    assert.strictEqual(r.restored, 6);
    const b = await get(`device_bindings/${RAW}`);
    assert.strictEqual(b.fingerprint.firebaseInstallationId, 'fid_tool_00001');
    assert.strictEqual(b.firstRegisteredAt.toMillis(), 1764000000000, 'Timestamp zaxiradan tiklandi');
    assert.strictEqual(await get(`device_bindings/${KEY}`), undefined);
    assert.strictEqual((await get(`device_aliases/${P}`)).deviceFingerprintHash, RAW);
    assert.strictEqual((await get(`device_aliases/${P}`)).keyVersion, undefined);
    assert.strictEqual((await get(`pending_codes/${P}`)).deviceFingerprintHash, RAW);
    assert.strictEqual(await get(`incentive_device_claims/relative_link_${KEY}`), undefined);
    assert.strictEqual((await tool.buildPlan(db)).plan.ops.length, 6);
  });

  await check('T6 seriyalash: Timestamp ↔ {__ts}, ichma-ich xarita/massiv', async () => {
    const ts = admin.firestore.Timestamp.fromMillis(1700000000123);
    const s = tool.serializeValue({ a: ts, b: [ts, { c: ts }], d: 'x', e: null }, admin);
    assert.deepStrictEqual(s.a, { __ts: [ts.seconds, ts.nanoseconds] });
    const back = tool.deserializeValue(JSON.parse(JSON.stringify(s)), admin);
    assert.strictEqual(back.b[1].c.toMillis(), 1700000000123);
    assert.strictEqual(back.d, 'x');
  });

  const failed = results.filter((r) => !r).length;
  console.log(`\n${results.length - failed}/${results.length} migrate_device_binding_keys tool checks passed.`);
  process.exit(failed ? 1 : 0);
})().catch((e) => { console.error('FATAL', e); process.exit(1); });
