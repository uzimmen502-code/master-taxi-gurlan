/**
 * K1/K2 (аудит, эга 2026-12-07): ҳисоблагичлар алоҳида ҳужжатда — Firestore rules.
 *
 *   tv_clip_stats/{clipId}          — кўриш / лайк / изоҳ / намуна статистикаси (дельта)
 *   wholesale_product_stats/{id}    — улгуржи маҳсулот кўришлари
 *   tv_clips/{id}/views/{viewer}    — `viewedAt` фақат сервер вақти (24 соат қоидаси шунга таянади)
 *
 * Транзакциялар `lib/features/tv_market/repositories/tv_clips_repository.dart` даги янги
 * `recordView` / `toggleLike` / `_addComment` / `recordPlaybackStats` нинг АЙНАН шакли.
 * Эски илова (≤140) шакллари — клип ҳужжатига ёзиш — ҳам текширилади (орқага мослик).
 *
 *   firebase emulators:exec --only firestore --project demo-tv-clip-stats \
 *     "node test/tv_clip_stats_rules.test.js"
 */
'use strict';
const fs = require('fs');
const path = require('path');
const {initializeTestEnvironment, assertSucceeds, assertFails} = require('@firebase/rules-unit-testing');
const {serverTimestamp, increment, Timestamp} = require('firebase/firestore');

const RULES_PATH = process.env.RULES_FILE || process.env.RULES_PATH ||
  path.join(__dirname, '..', '..', 'firestore.rules');
const [HOST, PORT] = (process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080').split(':');

const OWNER = '998901112233';
const VIEWER = '998907778899';
const OTHER = '998905556677';
const ADMIN = '998900000001';

async function main() {
  const env = await initializeTestEnvironment({
    projectId: 'demo-tv-clip-stats',
    firestore: {rules: fs.readFileSync(RULES_PATH, 'utf8'), host: HOST, port: Number(PORT)},
  });
  console.log(`rules: ${RULES_PATH}`);
  const results = [];
  async function check(name, fn) {
    try {
      await fn();
      results.push(true);
      console.log(`PASS - ${name}`);
    } catch (e) {
      results.push(false);
      console.log(`FAIL - ${name} :: ${e.message}`);
    }
  }
  const as = (phone) => env.authenticatedContext('uid_' + phone, {phone_number: '+' + phone}).firestore();
  const anon = () => env.unauthenticatedContext().firestore();
  const viewer = as(VIEWER);

  async function seed(fn) {
    await env.clearFirestore();
    await env.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      await db.doc(`users/${ADMIN}`).set({phone: ADMIN, role: 'admin'});
      await db.doc('tv_clips/c1').set({
        ownerPhone: OWNER, status: 'active', category: 'product', title: 't',
        viewCount: 5, likeCount: 2, commentCount: 1,
      });
      await db.doc('wholesale_products/p1').set({sellerId: OWNER, status: 'active', views: 3, title: 'p'});
      await db.doc('wholesale_products/p2').set({sellerId: OWNER, status: 'inactive', views: 0, title: 'p'});
      if (fn) await fn(db);
    });
  }
  const hoursAgo = (h) => Timestamp.fromMillis(Date.now() - h * 3600000);

  // ── Янги илова транзакциялари (Dart коди билан бир хил шакл) ──
  function recordViewTx(db, viewerId, clipId = 'c1') {
    const viewRef = db.doc(`tv_clips/${clipId}/views/${viewerId}`);
    const statsRef = db.doc(`tv_clip_stats/${clipId}`);
    return db.runTransaction(async (tx) => {
      const snap = await tx.get(viewRef);
      if (snap.exists) tx.update(viewRef, {viewedAt: serverTimestamp()});
      else tx.set(viewRef, {viewedAt: serverTimestamp()});
      tx.set(statsRef, {viewCount: increment(1)}, {merge: true});
    });
  }
  function toggleLikeTx(db, likerId, clipId = 'c1') {
    const likeRef = db.doc(`tv_clips/${clipId}/likes/${likerId}`);
    const statsRef = db.doc(`tv_clip_stats/${clipId}`);
    return db.runTransaction(async (tx) => {
      const snap = await tx.get(likeRef);
      if (snap.exists) {
        tx.delete(likeRef);
        tx.set(statsRef, {likeCount: increment(-1)}, {merge: true});
        return false;
      }
      tx.set(likeRef, {createdAt: serverTimestamp()});
      tx.set(statsRef, {likeCount: increment(1)}, {merge: true});
      return true;
    });
  }
  function addCommentTx(db, author, {statsCommentId} = {}) {
    const commentRef = db.collection('tv_clips/c1/comments').doc();
    const statsRef = db.doc('tv_clip_stats/c1');
    return db.runTransaction(async (tx) => {
      tx.set(commentRef, {
        authorPhone: author, authorName: 'A', type: 'quick', key: 'price', createdAt: serverTimestamp(),
      });
      tx.set(statsRef, {commentCount: increment(1), lastCommentId: statsCommentId || commentRef.id}, {merge: true});
    });
  }
  const playback = (extra = {}) => ({playbackStats: {
    views: increment(1), watchedMs: increment(2400), bufferMs: increment(0), bufferEvents: increment(0),
    completedViews: increment(1), updatedAt: serverTimestamp(), ...extra,
  }});

  // ═════ Кўриш ═════
  await seed();
  await check('V1 биринчи кўриш: views яратилади + stats.viewCount = 1 (ҳужжат йўқ эди)',
      () => assertSucceeds(recordViewTx(viewer, VIEWER)));
  await check('V1b шу заҳоти такрор кўриш (24 соат ўтмаган) — РАД',
      () => assertFails(recordViewTx(viewer, VIEWER)));

  await seed(async (db) => {
    await db.doc(`tv_clips/c1/views/${VIEWER}`).set({viewedAt: hoursAgo(25)});
    await db.doc('tv_clip_stats/c1').set({viewCount: 7});
  });
  await check('V2 25 соатдан кейин қайта кўриш, мавжуд stats ҳужжати +1',
      () => assertSucceeds(recordViewTx(viewer, VIEWER)));

  await seed(async (db) => {
    await db.doc(`tv_clips/c1/views/${VIEWER}`).set({viewedAt: hoursAgo(23)});
  });
  await check('V3 чегара: 23 соат олдин кўрилган — РАД', () => assertFails(recordViewTx(viewer, VIEWER)));

  await seed();
  await check('V4 views ҳужжатисиз ёлғиз +1 — РАД',
      () => assertFails(viewer.doc('tv_clip_stats/c1').set({viewCount: increment(1)}, {merge: true})));
  await check('V5 +2 — РАД', () => assertFails(viewer.runTransaction(async (tx) => {
    const ref = viewer.doc(`tv_clips/c1/views/${VIEWER}`);
    await tx.get(ref);
    tx.set(ref, {viewedAt: serverTimestamp()});
    tx.set(viewer.doc('tv_clip_stats/c1'), {viewCount: increment(2)}, {merge: true});
  })));
  await check('V6 бегона номидан (views/OTHER) кўриш — РАД', () => assertFails(recordViewTx(viewer, OTHER)));
  await check('V7 мавжуд бўлмаган клип учун stats яратиб бўлмайди',
      () => assertFails(recordViewTx(viewer, VIEWER, 'nope')));
  await check('V8 аноним ёза олмайди', () => assertFails(recordViewTx(anon(), VIEWER)));
  await check('V9 views: мижоз соати билан (serverTimestamp эмас) — РАД',
      () => assertFails(viewer.doc(`tv_clips/c1/views/${VIEWER}`).set({viewedAt: new Date()})));
  await seed(async (db) => {
    await db.doc(`tv_clips/c1/views/${VIEWER}`).set({viewedAt: hoursAgo(1)});
  });
  await check('V10 views: ўтган сана ёзиб 24 соатни айланиш — РАД',
      () => assertFails(viewer.doc(`tv_clips/c1/views/${VIEWER}`).update({viewedAt: hoursAgo(48)})));

  // ═════ Лайк ═════
  await seed();
  await check('L1 лайк: likes яратилади + stats.likeCount = 1', () => assertSucceeds(toggleLikeTx(viewer, VIEWER)));
  await check('L2 лайкни олиш: likes ўчади + stats.likeCount = 0', () => assertSucceeds(toggleLikeTx(viewer, VIEWER)));
  await seed(async (db) => {
    await db.doc(`tv_clips/c1/likes/${VIEWER}`).set({createdAt: hoursAgo(100)});
  });
  await check('L3 эски иловада босилган лайкни олиш: stats.likeCount = -1 (дельта, ҳужжат йўқ эди)',
      () => assertSucceeds(toggleLikeTx(viewer, VIEWER)));
  await seed();
  await check('L4 likes ҳужжатисиз +1 — РАД',
      () => assertFails(viewer.doc('tv_clip_stats/c1').set({likeCount: increment(1)}, {merge: true})));
  await check('L5 likes яратмасдан -1 — РАД',
      () => assertFails(viewer.doc('tv_clip_stats/c1').set({likeCount: increment(-1)}, {merge: true})));
  await check('L6 likes яратиб -1 (тескари белги) — РАД', () => assertFails(viewer.runTransaction(async (tx) => {
    const ref = viewer.doc(`tv_clips/c1/likes/${VIEWER}`);
    await tx.get(ref);
    tx.set(ref, {createdAt: serverTimestamp()});
    tx.set(viewer.doc('tv_clip_stats/c1'), {likeCount: increment(-1)}, {merge: true});
  })));
  await check('L7 лайк + кўриш бир ёзувда (икки гуруҳ) — РАД', () => assertFails(viewer.runTransaction(async (tx) => {
    const ref = viewer.doc(`tv_clips/c1/likes/${VIEWER}`);
    await tx.get(ref);
    tx.set(ref, {createdAt: serverTimestamp()});
    tx.set(viewer.doc('tv_clip_stats/c1'), {likeCount: increment(1), viewCount: increment(1)}, {merge: true});
  })));

  // ═════ Изоҳ ═════
  await seed();
  await check('C1 изоҳ + stats.commentCount = 1 (lastCommentId = янги изоҳ)',
      () => assertSucceeds(addCommentTx(viewer, VIEWER)));
  await check('C2 lastCommentId МАВЖУД изоҳга ишора қилса — РАД', async () => {
    let existing = '';
    await env.withSecurityRulesDisabled(async (ctx) => {
      existing = (await ctx.firestore().collection('tv_clips/c1/comments').get()).docs[0].id;
    });
    if (!existing) throw new Error('seed: izoh yo\'q');
    await assertFails(addCommentTx(viewer, VIEWER, {statsCommentId: existing}));
  });
  await check('C3 изоҳсиз ёлғиз commentCount +1 — РАД', () => assertFails(viewer.doc('tv_clip_stats/c1')
      .set({commentCount: increment(1), lastCommentId: 'ghost'}, {merge: true})));

  // ═════ Намуна статистика (playbackStats) ═════
  await seed();
  await check('P1 намуна статистика: янги ҳужжат', () => assertSucceeds(
      viewer.doc('tv_clip_stats/c1').set(playback(), {merge: true})));
  await check('P2 намуна статистика: мавжуд ҳужжатга қўшилади', () => assertSucceeds(
      viewer.doc('tv_clip_stats/c1').set(playback({errors: increment(1)}), {merge: true})));
  await check('P3 камайтириш — РАД', () => assertFails(
      viewer.doc('tv_clip_stats/c1').set(playback({views: increment(-5)}), {merge: true})));
  await check('P4 нотаниш калит — РАД', () => assertFails(
      viewer.doc('tv_clip_stats/c1').set(playback({injected: 1}), {merge: true})));
  await check('P5 updatedAt мижоз соати — РАД', () => assertFails(
      viewer.doc('tv_clip_stats/c1').set(playback({updatedAt: new Date(0)}), {merge: true})));

  // ═════ Ўқиш / ўчириш ═════
  await check('R1 ҳамма ўқийди (get + documentId in)', async () => {
    await assertSucceeds(anon().doc('tv_clip_stats/c1').get());
    await assertSucceeds(anon().collection('tv_clip_stats').where('__name__', 'in', ['c1', 'c2']).get());
  });
  await check('R2 оддий фойдаланувчи ўчира олмайди', () => assertFails(viewer.doc('tv_clip_stats/c1').delete()));
  await check('R3 админ ўчира олади', () => assertSucceeds(as(ADMIN).doc('tv_clip_stats/c1').delete()));
  await check('R4 ихтиёрий майдон ёзиб бўлмайди', () => assertFails(
      viewer.doc('tv_clip_stats/c2').set({viewCount: 99999})));

  // ═════ Эски илова (≤140) — клип ҳужжатига ёзиш ҳали ишлайди ═════
  await seed();
  await check('O1 эски илова: viewCount +1 клипда (views ҳужжати билан, serverTimestamp)',
      () => assertSucceeds(viewer.runTransaction(async (tx) => {
        const ref = viewer.doc(`tv_clips/c1/views/${VIEWER}`);
        await tx.get(ref);
        tx.set(ref, {viewedAt: serverTimestamp()});
        tx.update(viewer.doc('tv_clips/c1'), {viewCount: increment(1)});
      })));
  await check('O2 эски илова: likeCount +1 клипда', () => assertSucceeds(viewer.runTransaction(async (tx) => {
    const ref = viewer.doc(`tv_clips/c1/likes/${VIEWER}`);
    await tx.get(ref);
    await tx.get(viewer.doc('tv_clips/c1'));
    tx.set(ref, {createdAt: serverTimestamp()});
    tx.update(viewer.doc('tv_clips/c1'), {likeCount: increment(1)});
  })));
  await check('O3 эски илова: playbackStats клипда',
      () => assertSucceeds(viewer.doc('tv_clips/c1').update({'playbackStats.views': increment(1)})));
  await check('O4 эски илова: commentCount +1 клипда',
      () => assertSucceeds(viewer.doc('tv_clips/c1').update({commentCount: increment(1)})));

  // ═════ K2: улгуржи маҳсулот кўришлари ═════
  await seed();
  await check('W1 фаол маҳсулот: stats.views = 1 (ҳужжат йўқ эди)', () => assertSucceeds(
      viewer.doc('wholesale_product_stats/p1').set({views: increment(1)}, {merge: true})));
  await check('W2 яна +1', () => assertSucceeds(
      viewer.doc('wholesale_product_stats/p1').set({views: increment(1)}, {merge: true})));
  await check('W3 +2 — РАД', () => assertFails(
      viewer.doc('wholesale_product_stats/p1').set({views: increment(2)}, {merge: true})));
  await check('W4 фаол бўлмаган маҳсулот — РАД', () => assertFails(
      viewer.doc('wholesale_product_stats/p2').set({views: increment(1)}, {merge: true})));
  await check('W5 мавжуд бўлмаган маҳсулот — РАД', () => assertFails(
      viewer.doc('wholesale_product_stats/nope').set({views: increment(1)}, {merge: true})));
  await check('W6 бошқа майдон — РАД', () => assertFails(
      viewer.doc('wholesale_product_stats/p1').set({views: increment(1), x: 1}, {merge: true})));
  await check('W7 аноним — РАД', () => assertFails(
      anon().doc('wholesale_product_stats/p1').set({views: increment(1)}, {merge: true})));
  await check('W8 ўқиш: эга ва админ — ҳа, бегона — йўқ', async () => {
    await assertSucceeds(as(OWNER).doc('wholesale_product_stats/p1').get());
    await assertSucceeds(as(ADMIN).doc('wholesale_product_stats/p1').get());
    await assertFails(viewer.doc('wholesale_product_stats/p1').get());
  });
  await check('W9 эски илова: маҳсулотдаги views +1 ҳали ишлайди', () => assertSucceeds(
      viewer.doc('wholesale_products/p1').update({views: increment(1)})));

  await env.cleanup();
  const failed = results.filter((r) => !r).length;
  console.log(`\n${results.length - failed}/${results.length} tv_clip_stats/wholesale_product_stats rules checks passed.`);
  if (failed) process.exitCode = 1;
}

main().catch((e) => {
  console.error('FATAL', e);
  process.exitCode = 1;
});
