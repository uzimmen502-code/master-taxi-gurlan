/**
 * K1 (аудит, эга 2026-12-07): `tv_clip_stats` йиғиш (fold) ва ўқувчилар — Firestore Emulator.
 * ҲАҚИҚИЙ `functions/index.js` (`reconcileTvProfileViews`, `onTvClipDeleted`) + `tv_clip_stats.js`.
 *
 *   firebase emulators:exec --only firestore --project demo-tv-clip-stats-cf \
 *     "node test/tv_clip_stats_cf.test.js"
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-tv-clip-stats-cf';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index');
const admin = require('firebase-admin');
const stats = require('../tv_clip_stats');

const db = admin.firestore();
const clips = db.collection('tv_clips');
const statsCol = db.collection('tv_clip_stats');
const OWNER = '998912000001';

const results = [];
const check = async (name, fn) => {
  try {
    await fn();
    results.push(true);
    console.log(`PASS - ${name}`);
  } catch (e) {
    results.push(false);
    console.log(`FAIL - ${name} :: ${e.stack || e.message}`);
  }
};

async function wipe(name) {
  const snap = await db.collection(name).get();
  await Promise.all(snap.docs.map((d) => d.ref.delete()));
}
async function reset() {
  for (const c of ['tv_clips', 'tv_clip_stats', 'tv_public_profiles']) await wipe(c);
}
const data = async (ref) => (await ref.get()).data();

async function main() {
  await reset();
  await check('F1 йиғиш: кўриш/лайк/изоҳ/playback клипга ўтади, stats ўчади, ЖАМИ ўзгармайди', async () => {
    await clips.doc('a').set({ownerPhone: OWNER, status: 'active', viewCount: 10, likeCount: 2,
      commentCount: 1, playbackStats: {views: 3, watchedMs: 900}});
    await statsCol.doc('a').set({viewCount: 4, likeCount: -1, commentCount: 2, lastCommentId: 'x',
      playbackStats: {views: 1, watchedMs: 100, errors: 1}});
    const before = stats.mergeTvClipCounts(await data(clips.doc('a')), await data(statsCol.doc('a')));
    const r = await stats.foldTvClipStats(db, admin);
    assert.strictEqual(r.folded, 1);
    assert.strictEqual(r.done, true);
    const c = await data(clips.doc('a'));
    assert.deepStrictEqual([c.viewCount, c.likeCount, c.commentCount], [14, 1, 3]);
    assert.deepStrictEqual([c.playbackStats.views, c.playbackStats.watchedMs, c.playbackStats.errors], [4, 1000, 1]);
    assert.ok(c.playbackStats.updatedAt && c.playbackStats.updatedAt.toMillis, 'updatedAt server vaqti');
    assert.strictEqual((await statsCol.doc('a').get()).exists, false);
    assert.deepStrictEqual(stats.mergeTvClipCounts(c, undefined), before);
  });

  await check('F2 такрор юриш — ҳеч нарса ўзгармайди (идемпотент)', async () => {
    const r = await stats.foldTvClipStats(db, admin);
    assert.deepStrictEqual([r.folded, r.noop, r.orphan, r.done], [0, 0, 0, true]);
    assert.strictEqual((await data(clips.doc('a'))).viewCount, 14);
  });

  await check('F3 етим stats (клип ўчирилган) — ўчирилади', async () => {
    await statsCol.doc('gone').set({viewCount: 5});
    const r = await stats.foldTvClipStats(db, admin);
    assert.strictEqual(r.orphan, 1);
    assert.strictEqual((await statsCol.doc('gone').get()).exists, false);
  });

  await check('F4 чегара: лайк 0 + (-1) — клип 0 қолади, stats ўчади', async () => {
    await clips.doc('b').set({ownerPhone: OWNER, status: 'active', likeCount: 0});
    await statsCol.doc('b').set({likeCount: -1});
    const r = await stats.foldTvClipStats(db, admin);
    assert.strictEqual(r.noop, 1);
    assert.strictEqual((await data(clips.doc('b'))).likeCount, 0);
    assert.strictEqual((await statsCol.doc('b').get()).exists, false);
  });

  await check('F5 вақт тугаган (deadline ўтган) — ҳеч нарса йиғилмайди, done=false, сон йўқолмайди', async () => {
    await statsCol.doc('a').set({viewCount: 2});
    const r = await stats.foldTvClipStats(db, admin, {deadlineMs: 1});
    assert.deepStrictEqual([r.folded, r.done], [0, false]);
    assert.strictEqual((await data(statsCol.doc('a'))).viewCount, 2);
    const m = await stats.readTvClipStatsMap(db);
    assert.strictEqual(m.get('a').viewCount, 2);
    await statsCol.doc('a').delete();
  });

  await reset();
  await check('F6 reconcileTvProfileViews: аввал йиғади, кейин профиль жами (дельталар билан)', async () => {
    await db.collection('tv_public_profiles').doc(OWNER).set({name: 'A', totalViewCount: 15, deletedViewCount: 0});
    await clips.doc('r1').set({ownerPhone: OWNER, status: 'active', viewCount: 10});
    await clips.doc('r2').set({ownerPhone: OWNER, status: 'active', viewCount: 5});
    await statsCol.doc('r1').set({viewCount: 3});
    await statsCol.doc('r2').set({viewCount: 1, likeCount: 1});
    await fns.reconcileTvProfileViews.run({}, {});
    const p = await data(db.collection('tv_public_profiles').doc(OWNER));
    assert.strictEqual(p.totalViewCount, 19);
    assert.strictEqual((await data(clips.doc('r1'))).viewCount, 13);
    assert.strictEqual((await data(clips.doc('r2'))).likeCount, 1);
    assert.strictEqual((await statsCol.get()).size, 0);
  });

  await reset();
  await check('F7 onTvClipDeleted: йиғилмаган кўришлар ҳам deletedViewCount\'га, stats ўчади', async () => {
    await db.collection('tv_public_profiles').doc(OWNER).set({name: 'A', deletedViewCount: 1});
    await clips.doc('d1').set({ownerPhone: OWNER, status: 'active', viewCount: 4});
    await statsCol.doc('d1').set({viewCount: 6});
    const snap = await clips.doc('d1').get();
    await clips.doc('d1').delete();
    await fns.onTvClipDeleted.run(snap, {params: {clipId: 'd1'}});
    assert.strictEqual((await data(db.collection('tv_public_profiles').doc(OWNER))).deletedViewCount, 11);
    assert.strictEqual((await statsCol.doc('d1').get()).exists, false);
  });

  await check('F8 onTvClipDeleted: stats йўқ — аввалгидек (фақат клипнинг сони)', async () => {
    await clips.doc('d2').set({ownerPhone: OWNER, status: 'active', viewCount: 2});
    const snap = await clips.doc('d2').get();
    await clips.doc('d2').delete();
    await fns.onTvClipDeleted.run(snap, {params: {clipId: 'd2'}});
    assert.strictEqual((await data(db.collection('tv_public_profiles').doc(OWNER))).deletedViewCount, 13);
  });

  const failed = results.filter((r) => !r).length;
  console.log(`\n${results.length - failed}/${results.length} tv_clip_stats CF checks passed.`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => {
  console.error('FATAL', e);
  process.exit(1);
});
