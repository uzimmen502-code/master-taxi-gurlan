/**
 * `tools/cleanup_deleted_accounts_view_stats.js` — режа, DRY RUN (сонлар, телефонсиз), ижро (backup олдин, ≤ 400
 * batch, жараён, текширув), идемпотентлик, rollback, CLI ҳимояси. Firestore Emulator.
 *
 *   firebase emulators:exec --only firestore --project demo-view-stats-cleanup \
 *     "node test/cleanup_deleted_accounts_view_stats_cf.test.js"
 */
'use strict';
const assert = require('assert');
const fs = require('fs');
const os = require('os');
const path = require('path');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-view-stats-cleanup';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');
const PROJECT = process.env.GCLOUD_PROJECT;

const admin = require('firebase-admin');
admin.initializeApp({ projectId: PROJECT });
const db = admin.firestore();
const tool = require('../tools/cleanup_deleted_accounts_view_stats');

const TS = admin.firestore.Timestamp;
const T0 = 1_800_000_000_000;
const DEL = '998901110001'; // ўчирилган, қобиқ (12 хонали)
const DEL_NOUSER = '998901110002'; // ўчирилган, users ҳужжати йўқ; 450 кунлик (batch чегараси)
const REVIVED = '998901110003'; // ўчирилган, кейин қайта рўйхатдан ўтган
const LIVE = '998901110004'; // ўчириш сўрови йўқ
const PENDING = '998901110005'; // сўров кутишда
const CANCELLED = '998901110006'; // бекор қилинган
const DEL_9 = '998901110007'; // ўчирилган, фақат 9 хонали қобиқ; фақат жами
const REVIVED_9 = '998901110008'; // 12 хонали қобиқ, лекин 9 хонали ҳужжат тирик
const DONE_EMPTY = '998901110009'; // ўчирилган, статистика йўқ
const BIG = 450;
const BACKUP_DIR = fs.mkdtempSync(path.join(os.tmpdir(), 'view-stats-cleanup-'));
const PHONE_RE = /\d{9,}/; // логда телефон (9/12 хонали) бўлмаслиги керак

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.stack || e.message}`);
  }
};
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
const exists = async (p) => (await db.doc(p).get()).exists;
const count = async (q) => (await q.count().get()).data().count;
const dailyOf = (uid) => count(db.collection('shop_stats').where('ownerPhone', '==', uid));
const day = (i) => `2026${String(1 + Math.floor(i / 28)).padStart(2, '0')}${String(1 + (i % 28)).padStart(2, '0')}`;
const dailyDoc = (uid, d, n = 1) => ({
  ownerPhone: uid, day: d, shopViews: n, productViews: n + 1, src: { market: n }, items: { it1: n },
  updatedAt: TS.fromMillis(T0 + n),
});

async function writeAll(entries) {
  for (let i = 0; i < entries.length; i += 400) {
    const b = db.batch();
    entries.slice(i, i + 400).forEach(([p, d]) => b.set(db.doc(p), d));
    await b.commit();
  }
}

async function seed() {
  await clearEmulator();
  const e = [];
  const done = { status: 'DONE', completedAt: TS.fromMillis(T0) };
  for (const id of [DEL, DEL_NOUSER, REVIVED, DEL_9, REVIVED_9, DONE_EMPTY, 'not_a_phone']) e.push([`account_deletions/${id}`, done]);
  e.push([`account_deletions/${PENDING}`, { status: 'PENDING' }]);
  e.push([`account_deletions/${CANCELLED}`, { status: 'CANCELLED' }]);
  const shell = { deleted: true, role: 'user', bonusBalance: 0 };
  for (const id of [DEL, REVIVED_9, DONE_EMPTY]) e.push([`users/${id}`, shell]);
  e.push([`users/${DEL_9.slice(3)}`, shell]);
  e.push([`users/${REVIVED_9.slice(3)}`, { name: 'Tirik', phone: `+${REVIVED_9}` }]);
  e.push([`users/${REVIVED}`, { name: 'Yangi', phone: `+${REVIVED}` }]);
  e.push([`users/${LIVE}`, { name: 'Faol' }]);
  for (let i = 0; i < 3; i += 1) e.push([`shop_stats/${DEL}_${day(i)}`, dailyDoc(DEL, day(i), i + 1)]);
  for (let i = 0; i < BIG; i += 1) e.push([`shop_stats/${DEL_NOUSER}_${day(i)}_${i}`, dailyDoc(DEL_NOUSER, day(i))]);
  for (const id of [REVIVED, REVIVED_9, LIVE, PENDING]) {
    e.push([`shop_stats/${id}_${day(0)}`, dailyDoc(id, day(0))]);
    e.push([`shop_stats/${id}_${day(1)}`, dailyDoc(id, day(1))]);
  }
  const total = (uid) => ({ ownerPhone: uid, shopViews: 10, productViews: 20, throughDay: '20261231', updatedAt: TS.fromMillis(T0 + 7) });
  for (const id of [DEL, DEL_9, REVIVED, REVIVED_9, LIVE, CANCELLED]) e.push([`shop_stats_total/${id}`, total(id)]);
  await writeAll(e);
}

const KEEP = [REVIVED, REVIVED_9, LIVE, PENDING];

async function main() {
  await seed();

  await check('V1 CLI himoyasi: sukut — emulator (demo), master-taxi-gurlan — production, boshqa loyiha / --apply+--dry-run — rad', async () => {
    const r0 = tool.resolveTarget(tool.parseArgs([]), {});
    assert.deepStrictEqual(r0, { project: tool.EMULATOR_PROJECT, emulatorHost: '127.0.0.1:18080', production: false });
    const rp = tool.resolveTarget(tool.parseArgs(['--project', 'master-taxi-gurlan']), {});
    assert.strictEqual(rp.production, true);
    const re = tool.resolveTarget(tool.parseArgs(['--project', 'master-taxi-gurlan']), { FIRESTORE_EMULATOR_HOST: '127.0.0.1:1' });
    assert.strictEqual(re.production, false, 'emulator o\'zgaruvchisi bo\'lsa — emulator');
    assert.throws(() => tool.resolveTarget(tool.parseArgs(['--project', 'boshqa-prod']), {}), /faqat/);
    assert.throws(() => tool.resolveTarget(tool.parseArgs(['--apply', '--dry-run']), {}), /birga emas/);
    assert.throws(() => tool.resolveTarget(tool.parseArgs(['--project']), {}), /qiymati/);
    assert.throws(() => tool.resolveTarget(tool.parseArgs(['--rollback']), {}), /fayli/);
  });

  await check('V2 reja: faqat DONE + qobiq/yo\'q hisoblar (12 va 9 xonali); tirilgan, faol, kutishdagi, bekor — tegilmaydi', async () => {
    const plan = await tool.planViewStatsCleanup(db);
    assert.deepStrictEqual(plan.targets.map((t) => t.uid).sort(), [DEL, DEL_NOUSER, DEL_9]);
    const s = tool.summarize(plan);
    assert.deepStrictEqual(s, {
      scannedDeletions: 7, accounts: 3, daily: 3 + BIG, totals: 2, skipped: { revived: 2, invalidId: 1 },
    });
  });

  await check('V3 DRY RUN (CLI): faqat sonlar, logda telefon yo\'q, hech narsa o\'zgarmaydi, backup yo\'q', async () => {
    const logs = [];
    const s = await tool.main(['--project', PROJECT], {
      env: { FIRESTORE_EMULATOR_HOST: process.env.FIRESTORE_EMULATOR_HOST }, log: (m) => logs.push(m), backupDir: BACKUP_DIR,
    });
    assert.strictEqual(s.daily, 3 + BIG);
    assert.ok(logs.some((l) => l.startsWith('DRY RUN')), logs.join('\n'));
    for (const l of logs) assert.ok(!PHONE_RE.test(l), `logda telefon: ${l}`);
    assert.strictEqual(await dailyOf(DEL_NOUSER), BIG);
    assert.strictEqual(await exists(`shop_stats_total/${DEL}`), true);
    assert.strictEqual(fs.readdirSync(BACKUP_DIR).length, 0);
  });

  let backupFile = '';
  await check('V4 APPLY: avval to\'liq backup, keyin <= 400 batch (kunlik, keyin jami), jarayon logi, tekshiruv 0 qoldi; begonaga tegilmaydi', async () => {
    const logs = [];
    const r = await tool.applyViewStatsCleanup(db, { project: PROJECT, backupDir: BACKUP_DIR, log: (m) => logs.push(m), nowMs: T0 });
    backupFile = r.backupFile;
    const n = 3 + BIG + 2;
    assert.deepStrictEqual(r.deleted, { daily: 3 + BIG, totals: 2 });
    assert.strictEqual(r.verifiedGone, n);
    assert.deepStrictEqual(r.remaining, { daily: 0, totals: 0 });
    // batch'лар: 400 + 55 — иккита жараён қатори
    const progress = logs.filter((l) => l.includes('o\'chirildi'));
    assert.deepStrictEqual(progress.map((l) => l.match(/(\d+)\/(\d+)/)[0]), [`400/${n}`, `${n}/${n}`]);
    for (const l of logs) assert.ok(!PHONE_RE.test(l), `logda telefon: ${l}`);
    // backup: sarlavha + aynan o'chirilgan hujjatlar, to'liq ma'lumot bilan; jami qatorlar oxirida
    const lines = fs.readFileSync(backupFile, 'utf8').split('\n').filter(Boolean).map((l) => JSON.parse(l));
    assert.deepStrictEqual(lines[0].kind, tool.KIND);
    assert.strictEqual(lines[0].project, PROJECT);
    const rows = lines.slice(1);
    assert.strictEqual(rows.length, n);
    assert.deepStrictEqual(rows.slice(-2).map((x) => `${x.col}/${x.id}`).sort(), [`shop_stats_total/${DEL}`, `shop_stats_total/${DEL_9}`]);
    assert.ok(rows.slice(0, -2).every((x) => x.col === 'shop_stats' && [DEL, DEL_NOUSER].includes(x.data.ownerPhone)));
    const d0 = rows.find((x) => x.id === `${DEL}_${day(0)}`);
    assert.deepStrictEqual(d0.data.updatedAt, { __ts: [Math.floor((T0 + 1) / 1000), ((T0 + 1) % 1000) * 1e6] });
    for (const id of [DEL, DEL_NOUSER]) assert.strictEqual(await dailyOf(id), 0, id);
    for (const id of [DEL, DEL_9]) assert.strictEqual(await exists(`shop_stats_total/${id}`), false, id);
    for (const id of KEEP) assert.strictEqual(await dailyOf(id), 2, `${id} tegildi`);
    for (const id of [REVIVED, REVIVED_9, LIVE, CANCELLED]) assert.strictEqual(await exists(`shop_stats_total/${id}`), true, `${id} jami tegildi`);
    assert.strictEqual(await exists(`account_deletions/${DEL}`), true, 'o\'chirish holati tegilmasin');
    assert.strictEqual(await exists(`users/${DEL}`), true, 'qobiq tegilmasin');
  });

  await check('V5 idempotent: qayta APPLY — reja bo\'sh, backup yozilmaydi, hech narsa o\'chmaydi', async () => {
    const r = await tool.applyViewStatsCleanup(db, { project: PROJECT, backupDir: BACKUP_DIR, log: () => {}, nowMs: T0 + 1 });
    assert.strictEqual(r.backupFile, null);
    assert.deepStrictEqual(r.deleted, { daily: 0, totals: 0 });
    assert.strictEqual(r.accounts, 0);
    assert.strictEqual(fs.readdirSync(BACKUP_DIR).length, 1);
    for (const id of KEEP) assert.strictEqual(await dailyOf(id), 2);
  });

  await check('V6 ROLLBACK: dry-run yozmaydi; apply yo\'qlarini asl ma\'lumoti (Timestamp) bilan tiklaydi, orada paydo bo\'lganiga tegmaydi', async () => {
    const dry = await tool.rollbackViewStatsCleanup(db, admin, { file: backupFile, project: PROJECT, apply: false, log: () => {} });
    assert.deepStrictEqual(dry, { planned: 3 + BIG + 2, existing: 0, restored: 0 });
    assert.strictEqual(await dailyOf(DEL), 0);
    await db.doc(`shop_stats_total/${DEL}`).set({ ownerPhone: DEL, shopViews: 1, productViews: 1, throughDay: '20270101' }); // orada
    const logs = [];
    const r = await tool.rollbackViewStatsCleanup(db, admin, { file: backupFile, project: PROJECT, apply: true, log: (m) => logs.push(m) });
    assert.deepStrictEqual(r, { planned: 3 + BIG + 1, existing: 1, restored: 3 + BIG + 1 });
    for (const l of logs) assert.ok(!PHONE_RE.test(l), `logda telefon: ${l}`);
    assert.strictEqual(await dailyOf(DEL_NOUSER), BIG);
    const d0 = (await db.doc(`shop_stats/${DEL}_${day(0)}`).get()).data();
    assert.strictEqual(d0.updatedAt.toMillis(), T0 + 1);
    assert.deepStrictEqual(d0.src, { market: 1 });
    assert.strictEqual((await db.doc(`shop_stats_total/${DEL}`).get()).data().throughDay, '20270101', 'orada paydo bo\'lgani ustidan yozildi');
    assert.strictEqual((await db.doc(`shop_stats_total/${DEL_9}`).get()).data().shopViews, 10);
  });

  await check('V7 rollback himoyasi: boshqa loyiha / boshqa vosita backup\'i — rad', async () => {
    await assert.rejects(tool.rollbackViewStatsCleanup(db, admin, { file: backupFile, project: 'demo-boshqa', log: () => {} }), /boshqa loyiha/);
    const bad = path.join(BACKUP_DIR, 'bad.ndjson');
    fs.writeFileSync(bad, `${JSON.stringify({ kind: 'x', project: PROJECT })}\n`);
    await assert.rejects(tool.rollbackViewStatsCleanup(db, admin, { file: bad, project: PROJECT, log: () => {} }), /boshqa loyiha\/vosita/);
  });

  await check('V8 APPLY (CLI): to\'liq yo\'l — natija, tekshiruv, ROLLBACK buyrug\'i; logda telefon yo\'q, exitCode 0', async () => {
    await db.doc(`shop_stats_total/${DEL}`).delete(); // V6 даги «орада» ҳужжатни оламиз — кутилган сон аниқ бўлсин
    const logs = [];
    process.exitCode = 0;
    const r = await tool.main(['--project', PROJECT, '--apply'], {
      env: { FIRESTORE_EMULATOR_HOST: process.env.FIRESTORE_EMULATOR_HOST }, log: (m) => logs.push(m), backupDir: BACKUP_DIR,
    });
    assert.deepStrictEqual(r.deleted, { daily: 3 + BIG, totals: 1 });
    assert.deepStrictEqual(r.remaining, { daily: 0, totals: 0 });
    assert.strictEqual(process.exitCode, 0);
    assert.ok(logs.some((l) => l.startsWith('ROLLBACK: ')), logs.join('\n'));
    for (const l of logs) assert.ok(!PHONE_RE.test(l.replace(BACKUP_DIR, '')), `logda telefon: ${l}`);
    for (const id of KEEP) assert.strictEqual(await dailyOf(id), 2);
  });

  fs.rmSync(BACKUP_DIR, { recursive: true, force: true });
}

main().then(() => {
  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed}/${results.length} passed`);
  process.exit(failed ? 1 : 0);
}).catch((e) => { console.error(e); process.exit(1); });
