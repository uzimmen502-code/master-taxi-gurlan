/**
 * AVAGram лайк кўзгуси backfill (эга 2026-12-15) — functions/tools/backfill_liked_tv_clips.js, Firestore Emulator.
 *
 *   firebase emulators:exec --only firestore --project demo-likes --config <cfg> "node test/backfill_liked_tv_clips_cf.test.js"
 *
 * Қулф:
 *   B1 DRY RUN ҳеч нарса ёзмайди (кўзгу сони ўзгармайди, backup файли йўқ), «кўзгуси йўқ» тўғри санайди
 *   B2 APPLY — ҳамма tv_clips лайклари кўзгуланади (бир нечта саҳифа, 9 хонали ID ҳам), createdAt = лайк createTime
 *   B3 мавжуд (триггер ёзган) кўзгуга тегилмайди; бошқа ота остидаги `likes` эътиборсиз
 *   B4 қайта APPLY → no-op (ёзув 0, янги backup йўқ); кейинги DRY RUN → «кўзгуси йўқ = 0»
 *   B5 транзакция: режадан кейин олинган лайк ёзилмайди (триггер билан пойга йўқ)
 *   B6 ROLLBACK: DRY RUN ҳеч нарса ўчирмайди; APPLY — фақат восита ёзганлари ўчади, бошқа кўзгу ва `likes` қолади
 *   B7 `--project` мажбурий, аргументлар, йўл таҳлили
 *   PRUNE (эга 2026-12-15): P1 DRY RUN ёзмайди; P2 APPLY — фақат манбасиз кўзгулар ўчади (backup тўлиқ маълумот
 *   билан, likes/stats/бошқа ота тегилмайди); P3 қайта — no-op; P4 транзакция: орада лайк қайтса ўчмайди;
 *   P5 ROLLBACK — йўқлари асл маълумот билан тикланади, борига тегилмайди, қайта — 0; P6 кодлаш; P7 аргументлар
 */
'use strict';
const assert = require('assert');
const fs = require('fs');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-likes';
const PROJECT = process.env.GCLOUD_PROJECT;

const admin = require('firebase-admin');
admin.initializeApp({ projectId: PROJECT });
const db = admin.firestore();
const tool = require('../tools/backfill_liked_tv_clips');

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

const A = '998901112233';
const A9 = '901112244';
const B = '998907778899';
const BIG = 650; // > 2 × PAGE — саҳифалаш текширилади
const bigLiker = (i) => `99890${String(i).padStart(7, '0')}`;
const mirrorDoc = (liker, clipId) => db.doc(`users/${liker}/liked_tv_clips/${clipId}`);
const mirrorCount = async () => (await db.collectionGroup('liked_tv_clips').count().get()).data().count;
const quiet = async (fn) => {
  const orig = console.log;
  console.log = () => {};
  try { return await fn(); } finally { console.log = orig; }
};
const backups = [];

async function clearAll() {
  for (const p of ['tv_clips', 'users', 'posts']) await db.recursiveDelete(db.collection(p));
}

async function seed() {
  await clearAll();
  const ts = admin.firestore.FieldValue.serverTimestamp();
  await db.doc('tv_clips/c1').set({ title: 'c1' });
  await db.doc('tv_clips/c1/likes/' + A).set({ createdAt: ts });
  await db.doc('tv_clips/c1/likes/' + B).set({ createdAt: ts });
  await db.doc('tv_clips/c2/likes/' + A).set({ likedAt: ts, fromAnonMerge: true }); // ота клип ҳужжатисиз ҳам
  await db.doc('tv_clips/c3/likes/' + A9).set({}); // эски APK: майдонсиз, 9 хона
  // Триггер аллақачон ёзган кўзгу — тегилмаслиги керак.
  await mirrorDoc(A, 'c2').set({ clipId: 'c2', createdAt: admin.firestore.Timestamp.fromMillis(7) });
  // Бошқа ота остидаги `likes` (tv_clips эмас) — эътиборсиз.
  await db.doc('posts/p1/likes/' + A).set({ x: 1 });
  for (let i = 0; i < BIG; i += 200) {
    const b = db.batch();
    for (let j = i; j < Math.min(BIG, i + 200); j += 1) b.set(db.doc(`tv_clips/cbig/likes/${bigLiker(j)}`), { createdAt: ts });
    await b.commit();
  }
}

async function main() {
  await seed();
  const tvLikes = 4 + BIG;

  await check('B7 --project мажбурий; аргументлар; йўл таҳлили', async () => {
    await assert.rejects(tool.main([]), /--project/);
    await assert.rejects(tool.main(['--project', PROJECT, '--rollback']), /--rollback/);
    assert.deepStrictEqual(tool.parseArgs(['--project', 'p', '--apply']),
      { apply: true, project: 'p', rollback: undefined, prune: false });
    assert.deepStrictEqual(tool.parseArgs(['--project', 'p']).apply, false);
    assert.deepStrictEqual(tool.parseLikePath(`tv_clips/c1/likes/${A}`), { clipId: 'c1', likerId: A });
    assert.strictEqual(tool.parseLikePath(`posts/p1/likes/${A}`), null);
    assert.strictEqual(tool.parseLikePath(`a/b/tv_clips/c1/likes/${A}`), null);
  });

  await check('B1 DRY RUN — ҳеч нарса ёзилмайди, «кўзгуси йўқ» = барча tv лайклар − 1 мавжуд', async () => {
    const before = await mirrorCount();
    const r = await quiet(() => tool.main(['--project', PROJECT]));
    assert.strictEqual(r.tvLikes, tvLikes);
    assert.strictEqual(r.otherLikes, 1);
    assert.strictEqual(r.missing, tvLikes - 1);
    assert.strictEqual(r.written, 0);
    assert.strictEqual(r.backup, null);
    assert.strictEqual(await mirrorCount(), before);
    assert.strictEqual(before, 1);
  });

  let applied = null;
  await check('B2 APPLY — ҳамма tv лайклар кўзгуланди (саҳифалар, 9 хона), createdAt = createTime, текширув тўлиқ', async () => {
    applied = await quiet(() => tool.main(['--project', PROJECT, '--apply']));
    if (applied.backup) backups.push(applied.backup);
    assert.strictEqual(applied.written, tvLikes - 1);
    assert.strictEqual(applied.verified, tvLikes - 1);
    assert.strictEqual(applied.failedChunks, 0);
    assert.strictEqual(applied.mirrorsTotal, tvLikes);
    assert.strictEqual(await mirrorCount(), tvLikes);
    for (const [liker, clip] of [[A, 'c1'], [B, 'c1'], [A9, 'c3'], [bigLiker(0), 'cbig'], [bigLiker(BIG - 1), 'cbig']]) {
      const [m, l] = await Promise.all([mirrorDoc(liker, clip).get(), db.doc(`tv_clips/${clip}/likes/${liker}`).get()]);
      assert.ok(m.exists, `${clip}/${liker.slice(-4)} йўқ`);
      assert.strictEqual(m.data().clipId, clip);
      assert.ok(m.data().createdAt.isEqual(l.createTime), 'createdAt ≠ createTime');
    }
    const lines = fs.readFileSync(applied.backup, 'utf8').trim().split('\n');
    assert.strictEqual(lines.length, 1 + tvLikes - 1, 'backup қаторлари');
  });

  await check('B3 мавжуд кўзгуга тегилмади; бошқа отадаги `likes` учун кўзгу йўқ', async () => {
    const m = await mirrorDoc(A, 'c2').get();
    assert.strictEqual(m.data().createdAt.toMillis(), 7);
    assert.strictEqual((await mirrorDoc(A, 'p1').get()).exists, false);
  });

  await check('B4 қайта APPLY → no-op (ёзув 0, backup йўқ); DRY RUN → кўзгуси йўқ = 0', async () => {
    const r = await quiet(() => tool.main(['--project', PROJECT, '--apply']));
    assert.strictEqual(r.missing, 0);
    assert.strictEqual(r.written, 0);
    assert.strictEqual(r.backup, null);
    const d = await quiet(() => tool.main(['--project', PROJECT]));
    assert.strictEqual(d.missing, 0);
    assert.strictEqual(await mirrorCount(), tvLikes);
  });

  await check('B5 транзакция: режадан кейин олинган лайк ёзилмайди, борлари ёзилади', async () => {
    await db.doc('tv_clips/c9/likes/' + A).set({});
    await db.doc('tv_clips/c9/likes/' + B).set({});
    const pairs = [{ clipId: 'c9', likerId: A }, { clipId: 'c9', likerId: B }];
    const missing = await tool.missingMirrors(db, pairs);
    assert.strictEqual(missing.length, 2);
    await db.doc('tv_clips/c9/likes/' + B).delete(); // фойдаланувчи орада лайкни олди
    const written = await tool.mirrorChunk(db, missing);
    assert.deepStrictEqual(written, [{ clipId: 'c9', likerId: A }]);
    assert.ok((await mirrorDoc(A, 'c9').get()).exists);
    assert.strictEqual((await mirrorDoc(B, 'c9').get()).exists, false);
  });

  await check('B6 ROLLBACK: DRY RUN ўчирмайди; APPLY — фақат восита ёзганлари, бошқа кўзгу ва likes қолади', async () => {
    const dry = await quiet(() => tool.main(['--project', PROJECT, '--rollback', applied.backup]));
    assert.strictEqual(dry.planned, tvLikes - 1);
    assert.strictEqual(await mirrorCount(), tvLikes + 1); // + B5 c9/A
    const r = await quiet(() => tool.main(['--project', PROJECT, '--rollback', applied.backup, '--apply']));
    assert.strictEqual(r.done, tvLikes - 1);
    assert.strictEqual(r.failedChunks, 0);
    const left = (await db.collectionGroup('liked_tv_clips').get()).docs.map((d) => d.ref.path).sort();
    assert.deepStrictEqual(left, [`users/${A}/liked_tv_clips/c2`, `users/${A}/liked_tv_clips/c9`]);
    assert.strictEqual((await db.collectionGroup('likes').count().get()).data().count, tvLikes + 1 + 1); // + posts, + c9/A
    await assert.rejects(tool.main(['--project', 'other-project', '--rollback', applied.backup]), /boshqa/);
  });

  // ── PRUNE (эга 2026-12-15 «ҳа, қўш»): манбаси йўқ кўзгуларни ўчириш ──
  const K9_TS = new admin.firestore.Timestamp(1700000000, 123456000);
  const orphanLiker = (i) => `99893${String(i).padStart(7, '0')}`;
  const mirrorPaths = async () => (await db.collectionGroup('liked_tv_clips').get()).docs.map((d) => d.ref.path).sort();
  async function seedPrune() {
    await clearAll();
    for (const p of ['tv_clip_stats']) await db.recursiveDelete(db.collection(p));
    await db.doc(`tv_clips/k1/likes/${A}`).set({});
    await db.doc(`tv_clips/k2/likes/${B}`).set({});
    await mirrorDoc(A, 'k1').set({ clipId: 'k1', createdAt: admin.firestore.Timestamp.fromMillis(11) });
    await mirrorDoc(B, 'k2').set({ clipId: 'k2', createdAt: admin.firestore.Timestamp.fromMillis(22) });
    await mirrorDoc(A, 'k9').set({ clipId: 'k9', createdAt: K9_TS }); // манбаси йўқ
    await mirrorDoc(A9, 'k3').set({ clipId: 'k3', createdAt: admin.firestore.Timestamp.fromMillis(33) }); // 9 хона, манбасиз
    await db.doc('posts/p1/liked_tv_clips/x').set({ y: 1 }); // бошқа ота — эътиборсиз
    await db.doc('tv_clip_stats/k9').set({ likeCount: 3 });
    for (let i = 0; i < BIG; i += 200) {
      const b = db.batch();
      for (let j = i; j < Math.min(BIG, i + 200); j += 1) {
        b.set(mirrorDoc(orphanLiker(j), 'kbig'), { clipId: 'kbig', createdAt: admin.firestore.Timestamp.fromMillis(j) });
      }
      await b.commit();
    }
  }
  await seedPrune();
  const ORPHANS = 2 + BIG;
  const KEEP = [`posts/p1/liked_tv_clips/x`, `users/${A}/liked_tv_clips/k1`, `users/${B}/liked_tv_clips/k2`].sort();

  await check('P1 PRUNE DRY RUN — hech narsa o\'chmaydi, backup yo\'q; manbasiz = 2 + 650 (sahifalar)', async () => {
    const before = await mirrorCount();
    const r = await quiet(() => tool.main(['--project', PROJECT, '--prune']));
    assert.deepStrictEqual([r.mirrors, r.otherMirrors, r.orphans, r.deleted, r.backup], [ORPHANS + 2, 1, ORPHANS, 0, null]);
    assert.strictEqual(await mirrorCount(), before);
  });

  let pruned = null;
  await check('P2 PRUNE APPLY — faqat manbasizlar o\'chdi (9 xona ham); likes, tv_clip_stats, boshqa ota tegilmadi; tekshiruv', async () => {
    pruned = await quiet(() => tool.main(['--project', PROJECT, '--prune', '--apply']));
    if (pruned.backup) backups.push(pruned.backup);
    assert.deepStrictEqual([pruned.deleted, pruned.verified, pruned.failedChunks, pruned.skippedInTx], [ORPHANS, ORPHANS, 0, 0]);
    assert.deepStrictEqual(await mirrorPaths(), KEEP);
    assert.strictEqual((await db.collectionGroup('likes').count().get()).data().count, 2);
    assert.strictEqual((await db.doc('tv_clip_stats/k9').get()).data().likeCount, 3);
    const lines = fs.readFileSync(pruned.backup, 'utf8').trim().split('\n');
    assert.strictEqual(lines.length, 1 + ORPHANS, 'backup qatorlari');
    assert.strictEqual(JSON.parse(lines[0]).kind, 'liked_tv_clips_prune');
    const k9 = lines.slice(1).map((l) => JSON.parse(l)).find((x) => x.clipId === 'k9');
    assert.deepStrictEqual(k9, { clipId: 'k9', likerId: A, data: { clipId: 'k9', createdAt: { __ts: [1700000000, 123456000] } } });
  });

  await check('P3 qayta PRUNE APPLY → no-op (o\'chirish 0, backup yo\'q); DRY RUN → manbasiz = 0', async () => {
    const r = await quiet(() => tool.main(['--project', PROJECT, '--prune', '--apply']));
    assert.deepStrictEqual([r.orphans, r.deleted, r.backup], [0, 0, null]);
    assert.strictEqual((await quiet(() => tool.main(['--project', PROJECT, '--prune']))).orphans, 0);
  });

  await check('P4 tranzaksiya: rejadan keyin layk qaytsa — ko\'zgu O\'CHMAYDI; manbasizi o\'chadi', async () => {
    await mirrorDoc(A, 'k5').set({ clipId: 'k5', createdAt: admin.firestore.Timestamp.fromMillis(5) });
    await mirrorDoc(B, 'k6').set({ clipId: 'k6', createdAt: admin.firestore.Timestamp.fromMillis(6) });
    const plan = await tool.orphanMirrors(db, [{ clipId: 'k5', likerId: A, data: {} }, { clipId: 'k6', likerId: B, data: {} }]);
    assert.strictEqual(plan.length, 2);
    await db.doc(`tv_clips/k5/likes/${A}`).set({}); // foydalanuvchi orada layk bosdi
    const deleted = await tool.pruneChunk(db, plan);
    assert.deepStrictEqual(deleted, [{ clipId: 'k6', likerId: B }]);
    assert.ok((await mirrorDoc(A, 'k5').get()).exists);
    await db.doc(`tv_clips/k5/likes/${A}`).delete();
    await mirrorDoc(A, 'k5').delete();
  });

  await check('P5 PRUNE ROLLBACK: DRY RUN yozmaydi; APPLY — yo\'qlari ASL ma\'lumot bilan tiklanadi, bori tegilmaydi; qayta → 0', async () => {
    // Orada trigger k9 ni qayta yozgan (yangi layk) — rollback uni ustidan yozmasin.
    await mirrorDoc(A, 'k9').set({ clipId: 'k9', createdAt: admin.firestore.Timestamp.fromMillis(99) });
    const dry = await quiet(() => tool.main(['--project', PROJECT, '--rollback', pruned.backup]));
    assert.strictEqual(dry.planned, ORPHANS - 1);
    assert.strictEqual(await mirrorCount(), KEEP.length + 1);
    const r = await quiet(() => tool.main(['--project', PROJECT, '--rollback', pruned.backup, '--apply']));
    assert.deepStrictEqual([r.done, r.failedChunks], [ORPHANS - 1, 0]);
    assert.strictEqual(await mirrorCount(), KEEP.length + ORPHANS);
    assert.strictEqual((await mirrorDoc(A, 'k9').get()).data().createdAt.toMillis(), 99);
    const k3 = (await mirrorDoc(A9, 'k3').get()).data();
    assert.deepStrictEqual([k3.clipId, k3.createdAt.toMillis()], ['k3', 33]);
    const big = (await mirrorDoc(orphanLiker(7), 'kbig').get()).data();
    assert.ok(big.createdAt.isEqual(admin.firestore.Timestamp.fromMillis(7)));
    assert.strictEqual((await db.collectionGroup('likes').count().get()).data().count, 2, 'likes tegilmadi');
    const again = await quiet(() => tool.main(['--project', PROJECT, '--rollback', pruned.backup, '--apply']));
    assert.strictEqual(again.planned, 0);
  });

  await check('P6 backup kodlash: Timestamp (nanosekund) aniq qaytadi; noma\'lum tur — xato (yozuvdan oldin)', async () => {
    const data = { clipId: 'z', createdAt: K9_TS, nested: { list: [1, 'a', null, K9_TS] } };
    const back = tool.decodeValue(JSON.parse(JSON.stringify(tool.encodeValue(data))), admin.firestore.Timestamp);
    assert.ok(back.createdAt.isEqual(K9_TS));
    assert.ok(back.nested.list[3].isEqual(K9_TS));
    assert.deepStrictEqual(back.nested.list.slice(0, 3), [1, 'a', null]);
    assert.throws(() => tool.encodeValue({ g: new admin.firestore.GeoPoint(1, 2) }), /BACKUP_UNSUPPORTED_VALUE/);
  });

  await check('P7 argumentlar: --prune bayrog\'i; --prune + --rollback birga emas; ko\'zgu yo\'li tahlili', async () => {
    assert.strictEqual(tool.parseArgs(['--project', 'p', '--prune']).prune, true);
    await assert.rejects(tool.main(['--project', PROJECT, '--prune', '--rollback', pruned.backup]), /birga emas/);
    assert.deepStrictEqual(tool.parseMirrorPath(`users/${A}/liked_tv_clips/c1`), { clipId: 'c1', likerId: A });
    assert.strictEqual(tool.parseMirrorPath('posts/p1/liked_tv_clips/x'), null);
    assert.strictEqual(tool.parseMirrorPath(`a/b/users/${A}/liked_tv_clips/c1`), null);
    await assert.rejects(tool.main(['--project', 'other-project', '--rollback', pruned.backup]), /boshqa/);
  });

  await clearAll();
  await db.recursiveDelete(db.collection('tv_clip_stats'));
  for (const f of backups) { try { fs.unlinkSync(f); } catch (_) { /* йўқ */ } }
  console.log(`\n${pass}/${pass + failCount} backfill_liked_tv_clips checks passed.`);
  process.exit(failCount ? 1 : 0);
}

main().catch((e) => {
  console.error('FATAL', e);
  process.exit(1);
});
