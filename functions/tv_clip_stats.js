/**
 * AVAGram клип ҳисоблагичлари — АЛОҲИДА ҳужжатда (аудит K1, эга 2026-12-07).
 *
 * МУАММО. Илгари ҳар кўриш/лайк/изоҳ/намуна-статистика `tv_clips/{id}` ҳужжатининг ўзига
 * ёзиларди. Шу ҳужжатнинг ҳар ўзгариши 5 та триггерни уйғотади: `onTvClipVideoReplacedV2` ва
 * `onTvClipBackfillRequested` (2-авлод, 4 GiB / 4 vCPU, maxInstances 3 — ҳақиқий transcode билан
 * БИР навбатда), `onTvClipRejected`, `onTvClipApproved`, `onTvClipSocialPublish`. Ҳаммаси дарҳол
 * қайтади, лекин ҳар бири пуллик чақирув.
 *
 * ЕЧИМ. Янги илова ҳисоблагичларни `tv_clip_stats/{clipId}`га ёзади (бу коллекцияда триггер йўқ):
 *   viewCount, likeCount, commentCount — ДЕЛЬТА (клип ҳужжатидаги қийматга ҚЎШИЛАДИ);
 *   likeCount манфий бўлиши мумкин: эски илова билан босилган лайк янги иловада олиб ташланса;
 *   playbackStats — `tv_clips.playbackStats` нинг ўша калитлари (намуна, фақат ошади);
 *   lastCommentId — rules изоҳ ҳисоблагичини ЯНГИ изоҳ ҳужжатига боғлаш учун.
 * Мавжуд статистика йўли (10 % намуна `playbackStats`) ҳам клип ҳужжатида эди — алоҳида ҳужжат
 * йўқ эди; шунинг учун у ҳам айни шу ҳужжатга кўчди (параллел тизим эмас, кўчириш).
 *
 * КЎРСАТИЛАДИГАН СОН = клип ҳужжати (эски иловалар ≤140 ҳали ҳам шунга ёзади + йиғилган қисм)
 * + `tv_clip_stats` (ҳали йиғилмаган дельта). Икки манба БИР-БИРИНИ ТАКРОРЛАМАЙДИ: ҳар воқеа
 * фақат битта иловадан, фақат битта ҳужжатга ёзилади — шунинг учун ЙИҒИНДИ (max эмас).
 *
 * ЙИҒИШ (fold). `reconcileTvProfileViews` кунда бир марта (03:30) ҳар stats ҳужжатини
 * транзакцияда клип ҳужжатига ўтказади ва stats ҳужжатини ўчиради. Шу билан:
 *   * эски иловалар, аналитика (`playbackStats`), audit скрипти — клип ҳужжатидан ≤1 кун кечикиш
 *     билан тўғри сонни кўради;
 *   * `tv_clip_stats` коллекцияси фақат охирги кун фаоллигини сақлайди (лента қурувчиси уни
 *     ҳар 5 дақиқада БУТУНЛАЙ ўқийди — кичик бўлиши керак);
 *   * клип ҳужжатига ёзув (5 триггер) — кўриш сонига эмас, клипга кунига ≤1 марта.
 * Транзакция дельтани битта атомар қадамда кўчиради — ЖАМИ сон йиғиш пайтида ҳам ўзгармайди.
 *
 * Бу файлда СОФ қарорлар + икки кичик I/O ёрдамчи. Тест: `test/tv_clip_stats.test.js`
 * (соф), `test/tv_clip_stats_cf.test.js` (Emulator).
 */
'use strict';

const STATS_COLLECTION = 'tv_clip_stats';

/** `tv_clips.playbackStats` калитлари (rules `tvClipPlaybackStatsOnly` билан бир хил). */
const PLAYBACK_KEYS = Object.freeze([
  'views', 'watchedMs', 'bufferMs', 'bufferEvents', 'firstFrameMsSum',
  'firstFrameSamples', 'completedViews', 'skippedViews', 'errors',
]);

/**
 * @param {*} v
 * @return {number} бутун сон; сон бўлмаса 0.
 */
function int(v) {
  const n = Math.trunc(Number(v));
  return Number.isFinite(n) ? n : 0;
}

/**
 * Кўрсатиладиган сонлар: клип ҳужжати + ҳали йиғилмаган дельта.
 * Кўриш ва изоҳ дельтаси rules бўйича манфий бўлолмайди (ҳимоя учун 0 дан пастга тушмайди);
 * лайк дельтаси манфий бўлиши мумкин, лекин ЖАМИ 0 дан кам кўрсатилмайди.
 * @param {object} clip `tv_clips/{id}` маълумоти.
 * @param {object=} stats `tv_clip_stats/{id}` маълумоти (йўқ бўлиши мумкин).
 * @return {{viewCount: number, likeCount: number, commentCount: number}}
 */
function mergeTvClipCounts(clip, stats) {
  const c = clip || {};
  const s = stats || {};
  return {
    viewCount: Math.max(0, int(c.viewCount) + Math.max(0, int(s.viewCount))),
    likeCount: Math.max(0, int(c.likeCount) + int(s.likeCount)),
    commentCount: Math.max(0, int(c.commentCount) + Math.max(0, int(s.commentCount))),
  };
}

/**
 * Лента JSON'и учун: клип маълумоти, сонлари жамланган + `statsMerged: true` белгиси.
 * Белги янги иловага «бу сонлар аллақачон тўлиқ, stats'ни яна қўшма» дейди (иккиланиб
 * кетмасин); эски иловалар белгини билмайди ва тўлиқ сонни шундайича кўрсатади.
 * @param {object} data клип маълумоти.
 * @param {object=} stats stats маълумоти.
 * @return {object} янги объект (асл маълумот ўзгармайди).
 */
function withMergedCounts(data, stats) {
  return {...(data || {}), ...mergeTvClipCounts(data, stats), statsMerged: true};
}

/**
 * Йиғиш режаси: клип ҳужжатига ёзиладиган МУТЛАҚ қийматлар (транзакция ичида ўқилган клипдан).
 * Мутлақ қиймат (increment эмас): лайк жами 0 дан пастга тушмаслиги учун чегараланади —
 * эски иловалар клипдаги `likeCount >= 0` га таянади.
 * @param {object} clip клип маълумоти (транзакцияда ўқилган).
 * @param {object} stats stats маълумоти.
 * @param {*=} serverTime `playbackStats.updatedAt` қиймати (I/O томони serverTimestamp беради).
 * @return {object|null} `update()` учун патч; ўзгариш йўқ бўлса `null`.
 */
function planTvClipStatsFold(clip, stats, serverTime = null) {
  const c = clip || {};
  const s = stats || {};
  const patch = {};
  const merged = mergeTvClipCounts(c, s);
  for (const f of ['viewCount', 'likeCount', 'commentCount']) {
    if (merged[f] !== int(c[f])) patch[f] = merged[f];
  }
  const sp = (s.playbackStats && typeof s.playbackStats === 'object') ? s.playbackStats : {};
  const cp = (c.playbackStats && typeof c.playbackStats === 'object') ? c.playbackStats : {};
  let playback = false;
  for (const k of PLAYBACK_KEYS) {
    const d = int(sp[k]);
    if (d <= 0) continue;
    patch[`playbackStats.${k}`] = Math.max(0, int(cp[k])) + d;
    playback = true;
  }
  if (playback && serverTime !== null) patch['playbackStats.updatedAt'] = serverTime;
  return Object.keys(patch).length > 0 ? patch : null;
}

/**
 * Лента ва бошқа серверда ўқувчилар учун: БАРЧА ҳали йиғилмаган stats (коллекция кичик — ҳар
 * кун йиғилади). Ўқиш хатоси — бўш харита (лента эски сонлар билан қурилаверади).
 * @param {object} db Firestore.
 * @return {Promise<Map<string, object>>} clipId → stats маълумоти.
 */
async function readTvClipStatsMap(db) {
  const out = new Map();
  try {
    const snap = await db.collection(STATS_COLLECTION)
        .select('viewCount', 'likeCount', 'commentCount').get();
    snap.forEach((d) => out.set(d.id, d.data() || {}));
  } catch (e) {
    console.error(JSON.stringify({
      action: 'tv_clip_stats_read', result: 'error', errorCode: e.code || '', message: e.message || String(e),
    }));
  }
  return out;
}

/**
 * Битта stats ҳужжатини клипга ўтказади (транзакция; такрор чақирувда хавфсиз — ҳужжат
 * ўчирилган бўлса ҳеч нарса қилмайди).
 * @param {object} db Firestore.
 * @param {object} admin firebase-admin.
 * @param {string} clipId клип id.
 * @return {Promise<string>} 'folded' | 'noop' | 'orphan' | 'missing'.
 */
async function foldOneTvClipStats(db, admin, clipId) {
  const statsRef = db.collection(STATS_COLLECTION).doc(clipId);
  const clipRef = db.collection('tv_clips').doc(clipId);
  return db.runTransaction(async (tx) => {
    const [statsSnap, clipSnap] = await Promise.all([tx.get(statsRef), tx.get(clipRef)]);
    if (!statsSnap.exists) return 'missing';
    if (!clipSnap.exists) {
      tx.delete(statsRef);
      return 'orphan';
    }
    const patch = planTvClipStatsFold(clipSnap.data() || {}, statsSnap.data() || {},
        admin.firestore.FieldValue.serverTimestamp());
    if (patch) tx.update(clipRef, patch);
    tx.delete(statsRef);
    return patch ? 'folded' : 'noop';
  });
}

/**
 * Барча stats ҳужжатларини йиғади. [deadlineMs] гача; улгурмаганлари кейинги юришда
 * (ўқувчилар уларни барибир қўшиб кўрсатади — сон йўқолмайди).
 * @param {object} db Firestore.
 * @param {object} admin firebase-admin.
 * @param {{deadlineMs?: number, page?: number}=} opts
 * @return {Promise<{folded: number, noop: number, orphan: number, failed: number, done: boolean}>}
 */
async function foldTvClipStats(db, admin, opts = {}) {
  const deadline = Number(opts.deadlineMs) || (Date.now() + 240000);
  const page = Number(opts.page) || 200;
  const res = {folded: 0, noop: 0, orphan: 0, failed: 0, done: false};
  let cursor = null;
  for (;;) {
    let q = db.collection(STATS_COLLECTION)
        .orderBy(admin.firestore.FieldPath.documentId()).limit(page);
    if (cursor) q = q.startAfter(cursor);
    const snap = await q.get();
    if (snap.empty) {
      res.done = true;
      break;
    }
    for (const doc of snap.docs) {
      if (Date.now() > deadline) return res;
      try {
        const r = await foldOneTvClipStats(db, admin, doc.id);
        if (r === 'folded') res.folded++;
        else if (r === 'orphan') res.orphan++;
        else res.noop++;
      } catch (e) {
        res.failed++;
        console.error(JSON.stringify({
          action: 'tv_clip_stats_fold', clipId: doc.id, result: 'error',
          errorCode: e.code || '', message: e.message || String(e),
        }));
      }
    }
    cursor = snap.docs[snap.docs.length - 1];
    if (snap.size < page) {
      res.done = true;
      break;
    }
  }
  return res;
}

module.exports = {
  STATS_COLLECTION,
  PLAYBACK_KEYS,
  mergeTvClipCounts,
  withMergedCounts,
  planTvClipStatsFold,
  readTvClipStatsMap,
  foldOneTvClipStats,
  foldTvClipStats,
};
