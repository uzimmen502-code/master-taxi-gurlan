/**
 * AVAGram лайк кўзгуси (эга 2026-12-15) — `onTvClipLikeWritten` (functions/tv_liked_mirror.js), ҲАҚИҚИЙ index.js
 * экспорти `.run(change, context)` орқали, Firestore Emulator устида (Admin SDK, rules'сиз; rules — алоҳида
 * liked_tv_clips_rules.test.js).
 *
 *   firebase emulators:exec --only firestore --project demo-likes --config <cfg> "node test/tv_liked_mirror_cf.test.js"
 *
 * Қулф:
 *   T1 яратилди → кўзгу {clipId, createdAt = лайк createTime}
 *   T2 такрор «яратилди» воқеаси → noop (кўзгу қайта ёзилмайди)
 *   T3 ўчди → кўзгу ўчади;  T4 такрор «ўчди» → noop
 *   T5 тартибсиз воқеалар: эски «ўчди» лайк бор пайтда → кўзгу қолади; эски «яратилди» лайк йўқ пайтда → кўзгу йўқ
 *   T6 «update» (mergeAnonSession set merge) → кўзгу бор, қайта ёзилмайди
 *   T7 tv_clip_stats ва tv_clips ҳужжатига ТЕГИЛМАЙДИ
 *   T8 9 хонали (эски) likerId → кўзгу айнан шу ID остида;  T9 бошқа фойдаланувчига тегмайди
 *   T10 бир вақтда икки чақирув → битта кўзгу, хатосиз;  T11 эълон: йўл, maxInstances;  T12 соф функциялар
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-likes';
process.env.FUNCTIONS_EMULATOR = 'true';

const fns = require('../index.js');
const admin = require('firebase-admin');
const fnCaps = require('../function_caps');
const mirror = require('../tv_liked_mirror');

const db = admin.firestore();

const A = '998901112233';
const A9 = '901112244';
const B = '998907778899';

let pass = 0;
let failCount = 0;
async function check(name, fn) {
  try {
    await fn();
    pass += 1;
    console.log(`PASS - ${name}`);
  } catch (e) {
    failCount += 1;
    console.log(`FAIL - ${name} :: ${e.message}`);
  }
}

const likeDoc = (clipId, liker) => db.doc(`tv_clips/${clipId}/likes/${liker}`);
const mirrorDoc = (liker, clipId) => db.doc(`users/${liker}/liked_tv_clips/${clipId}`);
const ex = (v) => ({ exists: v });
const change = (before, after) => ({ before: ex(before), after: ex(after) });
const ctx = (clipId, likerId) => ({ params: { clipId, likerId } });
const run = (clipId, likerId, ch) => fns.onTvClipLikeWritten.run(ch, ctx(clipId, likerId));

async function clearAll() {
  for (const p of ['tv_clips', 'tv_clip_stats', 'users']) await db.recursiveDelete(db.collection(p));
}

async function main() {
  await clearAll();
  await db.doc('tv_clips/c1').set({ ownerPhone: B, status: 'active', title: 't', likeCount: 3 });
  await db.doc('tv_clip_stats/c1').set({ likeCount: 5 });
  const clipBefore = await db.doc('tv_clips/c1').get();
  const statsBefore = await db.doc('tv_clip_stats/c1').get();

  await check('T11 эълон: tv_clips/{clipId}/likes/{likerId} onWrite, maxInstances = TRIGGER', async () => {
    const e = fns.onTvClipLikeWritten.__endpoint;
    assert.ok(e && e.eventTrigger, 'eventTrigger йўқ');
    assert.ok(String(e.eventTrigger.eventType).endsWith('document.write'), e.eventTrigger.eventType);
    assert.ok(String(e.eventTrigger.eventFilters.resource).endsWith('/documents/tv_clips/{clipId}/likes/{likerId}'),
      e.eventTrigger.eventFilters.resource);
    assert.strictEqual(e.maxInstances, fnCaps.MAX_INSTANCES.TRIGGER);
  });

  // T1
  await likeDoc('c1', A).set({ createdAt: admin.firestore.FieldValue.serverTimestamp() });
  await run('c1', A, change(false, true));
  let firstUpdate = null;
  await check('T1 яратилди → кўзгу {clipId, createdAt = лайк createTime}', async () => {
    const [m, l] = await Promise.all([mirrorDoc(A, 'c1').get(), likeDoc('c1', A).get()]);
    assert.ok(m.exists, 'кўзгу йўқ');
    assert.deepStrictEqual(Object.keys(m.data()).sort(), ['clipId', 'createdAt']);
    assert.strictEqual(m.data().clipId, 'c1');
    assert.ok(m.data().createdAt.isEqual(l.createTime), 'createdAt ≠ createTime');
    firstUpdate = m.updateTime;
  });

  // T2
  await check('T2 такрор «яратилди» воқеаси → noop (кўзгу қайта ёзилмайди)', async () => {
    assert.strictEqual(await mirror.reconcileLikeMirror(db, 'c1', A), 'noop');
    await run('c1', A, change(false, true));
    const m = await mirrorDoc(A, 'c1').get();
    assert.ok(m.exists && m.updateTime.isEqual(firstUpdate), 'кўзгу қайта ёзилди');
  });

  // T6
  await check('T6 «update» (set merge, mergeAnonSession) → кўзгу қолади, қайта ёзилмайди', async () => {
    await likeDoc('c1', A).set({ likedAt: admin.firestore.FieldValue.serverTimestamp(), fromAnonMerge: true },
      { merge: true });
    await run('c1', A, change(true, true));
    const m = await mirrorDoc(A, 'c1').get();
    assert.ok(m.exists && m.updateTime.isEqual(firstUpdate));
  });

  // T5a — лайк бор, лекин кечиккан «ўчди» воқеаси келди
  await check('T5a тартибсиз: эски «ўчди» воқеаси лайк бор пайтда → кўзгу ЎЧМАЙДИ', async () => {
    await run('c1', A, change(true, false));
    assert.ok((await mirrorDoc(A, 'c1').get()).exists);
  });

  // T3
  await likeDoc('c1', A).delete();
  await run('c1', A, change(true, false));
  await check('T3 ўчди → кўзгу ўчади', async () => {
    assert.strictEqual((await mirrorDoc(A, 'c1').get()).exists, false);
  });

  // T4
  await check('T4 такрор «ўчди» → noop, кўзгу йўқлигича', async () => {
    assert.strictEqual(await mirror.reconcileLikeMirror(db, 'c1', A), 'noop');
    await run('c1', A, change(true, false));
    assert.strictEqual((await mirrorDoc(A, 'c1').get()).exists, false);
  });

  // T5b — лайк йўқ, лекин кечиккан «яратилди» воқеаси келди
  await check('T5b тартибсиз: эски «яратилди» воқеаси лайк йўқ пайтда → кўзгу ЯРАТИЛМАЙДИ', async () => {
    await run('c1', A, change(false, true));
    assert.strictEqual((await mirrorDoc(A, 'c1').get()).exists, false);
  });

  // T8 / T9
  await likeDoc('c1', A9).set({ createdAt: admin.firestore.FieldValue.serverTimestamp() });
  await likeDoc('c1', B).set({ createdAt: admin.firestore.FieldValue.serverTimestamp() });
  await mirrorDoc(B, 'c2').set({ clipId: 'c2', createdAt: admin.firestore.Timestamp.fromMillis(1) });
  await run('c1', A9, change(false, true));
  await check('T8 9 хонали (эски APK) likerId → кўзгу айнан users/{9 хона} остида', async () => {
    assert.ok((await mirrorDoc(A9, 'c1').get()).exists);
    assert.strictEqual((await mirrorDoc(`998${A9}`, 'c1').get()).exists, false);
  });
  await check('T9 бошқа фойдаланувчи кўзгусига тегмайди (B ҳали воқеасиз, c2 кўзгуси ўзгармади)', async () => {
    assert.strictEqual((await mirrorDoc(B, 'c1').get()).exists, false);
    const c2 = await mirrorDoc(B, 'c2').get();
    assert.ok(c2.exists && c2.data().createdAt.toMillis() === 1);
  });

  // T10 — параллел икки чақирув
  await check('T10 бир вақтда икки воқеа (B) → битта кўзгу, хатосиз', async () => {
    const res = await Promise.all([
      mirror.reconcileLikeMirror(db, 'c1', B),
      mirror.reconcileLikeMirror(db, 'c1', B),
    ]);
    assert.deepStrictEqual(res.slice().sort(), ['mirrored', 'noop']);
    const all = await db.collection(`users/${B}/liked_tv_clips`).get();
    assert.deepStrictEqual(all.docs.map((d) => d.id).sort(), ['c1', 'c2']);
  });

  // T7
  await check('T7 tv_clip_stats/c1 ва tv_clips/c1 ўзгармади (ҳисоблагичга тегилмайди)', async () => {
    const [clip, stats] = await Promise.all([db.doc('tv_clips/c1').get(), db.doc('tv_clip_stats/c1').get()]);
    assert.ok(stats.updateTime.isEqual(statsBefore.updateTime), 'stats ёзилди');
    assert.strictEqual(stats.data().likeCount, 5);
    assert.ok(clip.updateTime.isEqual(clipBefore.updateTime), 'клип ёзилди');
    assert.strictEqual(clip.data().likeCount, 3);
  });

  await check('T10b нотўғри параметр → ёзув йўқ, хато ташламайди', async () => {
    await fns.onTvClipLikeWritten.run(change(false, true), { params: { clipId: '', likerId: A } });
    const users = await db.collection('users').listDocuments();
    const paths = [];
    for (const u of users) for (const d of await u.collection('liked_tv_clips').listDocuments()) paths.push(d.path);
    assert.deepStrictEqual(paths.sort(), [
      `users/${A9}/liked_tv_clips/c1`, `users/${B}/liked_tv_clips/c1`, `users/${B}/liked_tv_clips/c2`,
    ]);
  });

  await check('T12 соф: planMirror жадвали, eventKind, scrub (телефон думи), mirrorData шакли', async () => {
    assert.strictEqual(mirror.planMirror(true, false), 'set');
    assert.strictEqual(mirror.planMirror(false, true), 'delete');
    assert.strictEqual(mirror.planMirror(true, true), null);
    assert.strictEqual(mirror.planMirror(false, false), null);
    assert.strictEqual(mirror.eventKind(change(false, true)), 'create');
    assert.strictEqual(mirror.eventKind(change(true, false)), 'delete');
    assert.strictEqual(mirror.eventKind(change(true, true)), 'update');
    assert.strictEqual(mirror.scrub(`users/${A}/liked_tv_clips/c1 failed`), 'users/***2233/liked_tv_clips/c1 failed');
    const ts = admin.firestore.Timestamp.fromMillis(42);
    assert.deepStrictEqual(mirror.mirrorData('cX', { createTime: ts }), { clipId: 'cX', createdAt: ts });
    assert.strictEqual(mirror.MIRROR_COLLECTION, 'liked_tv_clips');
  });

  await clearAll();
  console.log(`\n${pass}/${pass + failCount} tv_liked_mirror checks passed.`);
  process.exit(failCount ? 1 : 0);
}

main().catch((e) => {
  console.error('FATAL', e);
  process.exit(1);
});
