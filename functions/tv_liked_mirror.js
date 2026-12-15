/**
 * AVAGram лайк кўзгуси (эга 2026-12-15, «қил»).
 *
 * НИМА: `tv_clips/{clipId}/likes/{likerId}` (ҳақиқат манбаи: ҳисоблагич ва rules унга боғланган) нинг нусхаси —
 *   `users/{likerId}/liked_tv_clips/{clipId}` = `{ clipId, createdAt }`. Илова лента ойнасидаги лайк ҳолатини
 *   сақланганлар (`users/{uid}/saved_tv_clips`) каби 30 тадан БИТТА `documentId in` сўрови билан ўқисин
 *   (аввал ҳар клипга алоҳида ҳужжат ўқиш). `likerId` — `likes` ҳужжати ID'си айнан ўзи (иловада
 *   `canonicalPhoneId` = `users` ҳужжати ID'си; rules `phoneDocIdsMatch` 9/12 шаклини ҳам қабул қилади, кўзгу ўша
 *   шаклда ёзилади — илова бугун ҳам айнан шу ID билан `likes/{id}` ни ўқийди, маъно ўзгармайди).
 *
 * ТРИГГЕР `onTvClipLikeWritten` (likes onWrite): воқеа турига (яратилди/ўчди) ИШОНМАЙДИ — транзакцияда манба ва
 *   кўзгунинг ЖОРИЙ ҳолатини ўқиб, кўзгуни манбага тенглаштиради:
 *     манба бор, кўзгу йўқ → ёзилади;  манба йўқ, кўзгу бор → ўчирилади;  қолгани → ҳеч нарса (идемпотент).
 *   Сабаб: 1-авлод триггер воқеалари тартибсиз ва такрор келиши мумкин (лайк → лайкни олиш тез босилса, «ўчди»
 *   воқеаси «яратилди»дан олдин ишласа ҳам якуний ҳолат тўғри). Транзакция манба ҳужжатини қулфлайди — орада
 *   клиент лайкни ўзгартирса, у кейинги воқеада яна тенглаштирилади.
 *   Барча ёзувчиларни қамрайди: илова (ҳамма APK), `mergeAnonSession` (Admin SDK), `onTvClipDeleted`
 *   (recursiveDelete — кўзгу ҳам кетади). `tv_clip_stats`га ТЕГИЛМАЙДИ. Ўз ёзуви `users/...` остида — бу йўлда
 *   триггер йўқ, цикл йўқ.
 *
 * ЁЗИШ — фақат шу модул ва tools/backfill_liked_tv_clips.js (Admin SDK). Rules: кўзгуни фақат эгаси ўқийди,
 *   ҳеч ким ёзмайди (users/{userId}/liked_tv_clips; тест: functions/test/liked_tv_clips_rules.test.js).
 *
 * ҲИСОБНИ ЎЧИРИШ (эга 2026-12-15 «қўш»): [removeLikesOfLiker] — фойдаланувчи лайкларини кўзгу орқали топиб, иловадаги
 *   «лайкни олиш» (`toggleLike`) каби ўчиради: лайк ҳужжати + `tv_clip_stats.likeCount` −1 (ягона жой, триггер
 *   ҳисоблагичга ТЕГМАЙДИ) ва кўзгу. account_deletion.js `delete_tv_likes` қадами чақиради.
 */
'use strict';
const fnCaps = require('./function_caps'); // maxInstances чегаралари (эга 2026-12-06)
const { STATS_COLLECTION } = require('./tv_clip_stats');

const MIRROR_COLLECTION = 'liked_tv_clips';

const tail4 = (v) => String(v || '').replace(/\D/g, '').slice(-4);
/** Хато матнидаги йўлларда телефон бўлиши мумкин — фақат охирги 4 рақам қолади (PII минимал, 24-банд). */
const scrub = (s) => String(s || '').replace(/\d{7,}/g, (m) => `***${m.slice(-4)}`).slice(0, 300);

/** `tv_clips/{clipId}/likes/{likerId}` */
function likeRef(db, clipId, likerId) {
  return db.collection('tv_clips').doc(clipId).collection('likes').doc(likerId);
}

/** `users/{likerId}/liked_tv_clips/{clipId}` */
function mirrorRef(db, likerId, clipId) {
  return db.collection('users').doc(likerId).collection(MIRROR_COLLECTION).doc(clipId);
}

/**
 * Кўзгу ҳужжатининг ЯГОНА шакли (триггер ва backfill). `createdAt` — лайк ҳужжати яратилган сервер вақти
 * (`createTime`): клиент майдони (`createdAt`/`likedAt`, эски APK'ларда бошқача) эмас — уни клиент сохталаштира олмайди.
 */
function mirrorData(clipId, likeSnap) {
  return { clipId, createdAt: likeSnap.createTime };
}

/**
 * Тоза қарор: манба/кўзгу мавжудлигидан — 'set' | 'delete' | null (ҳеч нарса).
 * @param {boolean} likeExists
 * @param {boolean} mirrorExists
 */
function planMirror(likeExists, mirrorExists) {
  if (likeExists && !mirrorExists) return 'set';
  if (!likeExists && mirrorExists) return 'delete';
  return null;
}

/**
 * Битта (clipId, likerId) жуфти учун кўзгуни манбага тенглаштиради — транзакцияда (2 ўқиш, ≤ 1 ёзув).
 * @returns {Promise<'mirrored'|'unmirrored'|'noop'>}
 */
async function reconcileLikeMirror(db, clipId, likerId) {
  return db.runTransaction(async (t) => {
    const [like, mirror] = await t.getAll(likeRef(db, clipId, likerId), mirrorRef(db, likerId, clipId));
    const plan = planMirror(like.exists, mirror.exists);
    if (plan === 'set') {
      t.set(mirror.ref, mirrorData(clipId, like));
      return 'mirrored';
    }
    if (plan === 'delete') {
      t.delete(mirror.ref);
      return 'unmirrored';
    }
    return 'noop';
  });
}

/**
 * [likerId] нинг AVAGram лайкларини ўчиради (ҳисобни ўчириш, эга 2026-12-15). Топиш — кўзгу коллекцияси
 * (`users/{likerId}/liked_tv_clips`, ҳужжат ID бўйича саҳифалаб; лайклар бўйича индекс йўқ). Ҳар [chunk] та клип —
 * битта транзакция: лайк ҳужжати бор бўлса ўчади ва `tv_clip_stats/{clipId}` га `likeCount: increment(-1)` (иловадаги
 * `toggleLike` айнан шундай: rules −1 ни ўз лайк ҳужжатининг ўчишига боғлайди); кўзгу доим ўчади (триггер кейин
 * «noop» — манба ҳам, кўзгу ҳам йўқ). Лайк аллақачон йўқ (кўзгу ортиқча) — ҳисоблагичга тегилмайди.
 * Идемпотент: қайта юритилса кўзгу йўқ → 0 / 0. Транзакция: 100 ўқиш, ≤ 300 ёзув (100 increment).
 * @returns {Promise<{likes: number, mirrors: number}>} ўчган лайклар (= −1 лар) ва ўчган кўзгулар.
 */
async function removeLikesOfLiker(db, admin, likerId, { page = 200, chunk = 100 } = {}) {
  const FV = admin.firestore.FieldValue;
  const col = db.collection('users').doc(likerId).collection(MIRROR_COLLECTION);
  const out = { likes: 0, mirrors: 0 };
  let last = null;
  for (;;) {
    let q = col.orderBy(admin.firestore.FieldPath.documentId()).select().limit(page);
    if (last) q = q.startAfter(last);
    const snap = await q.get();
    const clipIds = snap.docs.map((d) => d.id);
    for (let i = 0; i < clipIds.length; i += chunk) {
      const part = clipIds.slice(i, i + chunk);
      out.likes += await db.runTransaction(async (t) => {
        const likes = await t.getAll(...part.map((clipId) => likeRef(db, clipId, likerId)));
        let removed = 0;
        part.forEach((clipId, k) => {
          if (likes[k].exists) {
            t.delete(likes[k].ref);
            t.set(db.collection(STATS_COLLECTION).doc(clipId), { likeCount: FV.increment(-1) }, { merge: true });
            removed += 1;
          }
          t.delete(mirrorRef(db, likerId, clipId));
        });
        return removed;
      });
      out.mirrors += part.length;
    }
    if (snap.size < page) break;
    last = snap.docs[snap.docs.length - 1];
  }
  return out;
}

/** Воқеа тури — фақат лог учун (қарор жорий ҳолатдан). */
function eventKind(change) {
  const before = !!(change && change.before && change.before.exists);
  const after = !!(change && change.after && change.after.exists);
  if (!before && after) return 'create';
  if (before && !after) return 'delete';
  return before ? 'update' : 'none';
}

function attachTvLikedMirror(exportsObj, deps) {
  const { functions, db } = deps;
  const log = (fields) => console.log(JSON.stringify({ module: 'tv_liked_mirror', ...fields }));

  // 1-авлод, maxInstances = TRIGGER; retry йўқ (лойиҳадаги бошқа триггерлар каби). Йўқолган воқеа (камдан-кам) —
  // tools/backfill_liked_tv_clips.js қайта ишга туширилса тузалади (идемпотент).
  exportsObj.onTvClipLikeWritten = functions.runWith(fnCaps.trigger()).firestore
    .document('tv_clips/{clipId}/likes/{likerId}')
    .onWrite(async (change, context) => {
      const clipId = String((context.params || {}).clipId || '');
      const likerId = String((context.params || {}).likerId || '');
      const base = { action: 'onTvClipLikeWritten', clipId, liker: tail4(likerId), event: eventKind(change) };
      if (!clipId || !likerId) {
        log({ ...base, result: 'skip', errorCode: 'LIKE_MIRROR_BAD_PARAMS' });
        return null;
      }
      const started = Date.now();
      try {
        const result = await reconcileLikeMirror(db, clipId, likerId);
        log({ ...base, result, duration: Date.now() - started });
      } catch (e) {
        console.error(JSON.stringify({
          module: 'tv_liked_mirror', ...base, result: 'error', errorCode: 'LIKE_MIRROR_WRITE_FAILED',
          duration: Date.now() - started, message: scrub((e && e.message) || e),
        }));
      }
      return null;
    });
}

module.exports = {
  attachTvLikedMirror,
  reconcileLikeMirror,
  removeLikesOfLiker,
  planMirror,
  mirrorData,
  mirrorRef,
  likeRef,
  eventKind,
  scrub,
  MIRROR_COLLECTION,
};
