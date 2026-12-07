/**
 * `tools/backfill_tutor_pii_deleted.js` — режа, ижро (захира), идемпотентлик, rollback. Firestore Emulator.
 *
 *   firebase emulators:exec --only firestore --project demo-tutor-pii-bf \
 *     "node test/backfill_tutor_pii_deleted_cf.test.js"
 */
'use strict';
const assert = require('assert');
const fs = require('fs');
const os = require('os');
const path = require('path');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-tutor-pii-bf';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const admin = require('firebase-admin');
admin.initializeApp({ projectId: process.env.GCLOUD_PROJECT });
const db = admin.firestore();
const tool = require('../tools/backfill_tutor_pii_deleted');

const TS = admin.firestore.Timestamp;
const T0 = 1_800_000_000_000;
const DEL = '998901110001'; // ўчирилган (қобиқ)
const DEL_NOUSER = '998901110002'; // ўчирилган, users ҳужжати йўқ
const REVIVED = '998901110003'; // ўчирилган, кейин қайта рўйхатдан ўтган
const UPDATED = '998901110004'; // ўчирилган, профил кейин янгиланган
const LIVE = '998901110005'; // ўчирилмаган
const CLEAN = '998901110006'; // ўчирилган, аллақачон тозаланган
const BACKUP_DIR = fs.mkdtempSync(path.join(os.tmpdir(), 'tutor-bf-'));

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.stack || e.message}`);
  }
};
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
const data = async (p) => (await db.doc(p).get()).data();
const exists = async (p) => (await db.doc(p).get()).exists;

const profile = (id, extra = {}) => ({
  tutorId: id, fullName: 'Ali Valiyev', photoUrl: `https://x/profiles/${id}/t.jpg`, centerName: 'Bilim', phone: id,
  telegram: { kind: 'public', username: 'ali' }, certificates: [{ subject: 'math' }], tg: { status: 'ok' },
  tgNextCheckAt: TS.fromMillis(T0), subjects: ['math'], ownerState: 'active', listed: true,
  freeUntil: TS.fromMillis(T0 + 90 * 86400000), freeEndsOn: '2027-03-15', updatedAt: TS.fromMillis(T0 - 1000), ...extra,
});
async function seedTutor(id, prof) {
  await db.collection('tutor_profiles').doc(id).set(prof);
  await db.collection('tutor_cards').doc(id).set({ tutorId: id, fullName: 'Ali Valiyev' });
  await db.collection('tutor_contacts').doc(id).set({ phone: id });
  await db.collection('tutor_stats').doc(id).set({ views: 3 });
}
async function seed() {
  await clearEmulator();
  const done = { status: 'DONE', completedAt: TS.fromMillis(T0) };
  for (const id of [DEL, DEL_NOUSER, REVIVED, UPDATED, CLEAN]) await db.collection('account_deletions').doc(id).set(done);
  await db.collection('account_deletions').doc(LIVE).set({ status: 'CANCELLED' });
  for (const id of [DEL, UPDATED, CLEAN]) await db.collection('users').doc(id).set({ deleted: true, role: 'user', bonusBalance: 0 });
  await db.collection('users').doc(REVIVED).set({ name: 'Yangi', phone: `+${REVIVED}` }); // deleted олинган
  await db.collection('users').doc(LIVE).set({ name: 'Faol' });
  await seedTutor(DEL, profile(DEL));
  await seedTutor(DEL_NOUSER, profile(DEL_NOUSER));
  await seedTutor(REVIVED, profile(REVIVED));
  await seedTutor(UPDATED, profile(UPDATED, { updatedAt: TS.fromMillis(T0 + 5000) }));
  await seedTutor(LIVE, profile(LIVE));
  await db.collection('tutor_profiles').doc(CLEAN).set({ tutorId: CLEAN, ownerState: 'deleted', listed: false, freeUntil: TS.fromMillis(T0) });
}

async function main() {
  await seed();

  await check('B1 dry-run: faqat o\'qiydi; o\'chirilgan 2 hisob (qobiq va users yo\'q), tirilgan/keyin yangilangan/faol/tozalangan — yo\'q', async () => {
    const plan = await tool.planTutorPiiBackfill(db);
    const s = tool.summarize(plan);
    assert.deepStrictEqual(plan.targets.map((t) => t.uid).sort(), [DEL, DEL_NOUSER]);
    assert.strictEqual(s.accounts, 2);
    assert.deepStrictEqual(s.byCol, { tutor_profiles: 2, tutor_cards: 2, tutor_contacts: 2, tutor_stats: 2 });
    assert.deepStrictEqual(s.skipped, { revived: 1, updated_after_deletion: 1 });
    assert.strictEqual(s.scannedDeletions, 5);
    assert.strictEqual((await data(`tutor_profiles/${DEL}`)).fullName, 'Ali Valiyev', 'dry-run yozdi');
    assert.strictEqual((await db.collection('tutor_events').get()).size, 0);
  });

  let backupFile = '';
  await check('B2 apply: avval zaxira (PII bilan, faqat nishon hisoblar), keyin redact_tutor_profile; begonaga tegilmaydi', async () => {
    const logs = [];
    const r = await tool.applyTutorPiiBackfill(db, admin, { backupDir: BACKUP_DIR, log: (m) => logs.push(m), nowMs: T0 });
    backupFile = r.backupFile;
    assert.strictEqual(r.applied, 2);
    assert.strictEqual(r.remaining, 0);
    assert.deepStrictEqual(r.totals, { profiles: 2, cards: 2, contacts: 2, stats: 2 });
    assert.ok(logs.some((l) => l.includes('2/2')), 'jarayon logi yo\'q');
    const backup = JSON.parse(fs.readFileSync(backupFile, 'utf8'));
    assert.strictEqual(backup.docs.length, 8);
    assert.deepStrictEqual([...new Set(backup.docs.map((d) => d.id))].sort(), [DEL, DEL_NOUSER]);
    for (const id of [DEL, DEL_NOUSER]) {
      const p = await data(`tutor_profiles/${id}`);
      for (const f of ['fullName', 'photoUrl', 'centerName', 'telegram', 'phone', 'certificates', 'tg', 'tgNextCheckAt']) assert.ok(!(f in p), `${id}.${f}`);
      assert.strictEqual(p.ownerState, 'deleted');
      assert.strictEqual(p.freeUntil.toMillis(), T0 + 90 * 86400000, 'bepul davr yo\'qoldi');
      for (const c of ['tutor_cards', 'tutor_contacts', 'tutor_stats']) assert.strictEqual(await exists(`${c}/${id}`), false);
    }
    for (const id of [REVIVED, UPDATED, LIVE]) {
      assert.strictEqual((await data(`tutor_profiles/${id}`)).fullName, 'Ali Valiyev', `${id} tegildi`);
      assert.strictEqual(await exists(`tutor_cards/${id}`), true);
    }
    const ev = (await db.collection('tutor_events').get()).docs.map((d) => d.data());
    assert.deepStrictEqual(ev.map((e) => e.tutorId).sort(), [DEL, DEL_NOUSER]);
    assert.ok(ev.every((e) => e.type === 'account_deleted'));
  });

  await check('B3 idempotent: qayta apply — reja bo\'sh, zaxira yozilmaydi, hodisa qo\'shilmaydi', async () => {
    const r = await tool.applyTutorPiiBackfill(db, admin, { backupDir: BACKUP_DIR, log: () => {}, nowMs: T0 + 1 });
    assert.strictEqual(r.applied, 0);
    assert.strictEqual(r.backupFile, null);
    assert.strictEqual((await db.collection('tutor_events').get()).size, 2);
    assert.strictEqual(fs.readdirSync(BACKUP_DIR).length, 1);
  });

  await check('B4 rollback: tozalangan holatdagilar tiklanadi (Timestamp ham); keyin qayta yaratilgan karta tegilmaydi; rollback hodisasi', async () => {
    await db.collection('tutor_cards').doc(DEL_NOUSER).set({ tutorId: DEL_NOUSER, fullName: 'Yangi karta' }); // orada yaratilgan
    const r = await tool.rollbackTutorPiiBackfill(db, admin, backupFile, { log: () => {} });
    assert.strictEqual(r.restored, 7);
    assert.strictEqual(r.skipped, 1);
    const p = await data(`tutor_profiles/${DEL}`);
    assert.strictEqual(p.fullName, 'Ali Valiyev');
    assert.strictEqual(p.ownerState, 'active');
    assert.ok(!('piiRedactedAt' in p));
    assert.strictEqual(p.freeUntil.toMillis(), T0 + 90 * 86400000);
    assert.strictEqual((await data(`tutor_contacts/${DEL}`)).phone, DEL);
    assert.strictEqual((await data(`tutor_cards/${DEL_NOUSER}`)).fullName, 'Yangi karta');
    const types = (await db.collection('tutor_events').get()).docs.map((d) => d.data().type).sort();
    assert.deepStrictEqual(types, ['account_deleted', 'account_deleted', 'account_deleted_rollback', 'account_deleted_rollback']);
  });

  await check('B5 rollback himoyasi: boshqa vosita zaxirasi — rad', async () => {
    const bad = path.join(BACKUP_DIR, 'bad.json');
    fs.writeFileSync(bad, JSON.stringify({ tool: 'x', docs: [] }));
    await assert.rejects(tool.rollbackTutorPiiBackfill(db, admin, bad, { log: () => {} }), /zaxirasi emas/);
  });

  fs.rmSync(BACKUP_DIR, { recursive: true, force: true });
}

main().then(() => {
  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed}/${results.length} passed`);
  process.exit(failed ? 1 : 0);
}).catch((e) => { console.error(e); process.exit(1); });
