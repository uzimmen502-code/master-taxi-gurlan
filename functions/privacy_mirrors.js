/**
 * Махфийлик 2-қисм (эга 2026-12-15, «ҳа»): телефонсиз оммавий калит `ownerUid` (docs/privacy2_contract.md §2–3).
 *
 * 1) `ownerUid` муҳри — эски APK (≤147) `tv_clips` / `tv_shop_items`ни `ownerUid`сиз яратади; сервер уни ЯРАТИЛИШДА
 *    бир марта ёзади (мавжуд триггерлар ичида: `onTvClipSocialPublish`, `onShopItemModeration` — янги триггер йўқ).
 *    Янги APK ўзи ёзади (rules: фақат `request.auth.uid`). Мавжуд ҳужжатлар — tools/backfill_privacy2.js.
 *    Ҳалқа йўқ: муҳр фақат `before` йўқ (яратилиш) воқеасида ва `ownerUid` бўш бўлса; ўз ёзуви — update воқеаси.
 *
 * 2) uid-калитли кўзгулар (фақат сервер ёзади, rules: get ҳамма, list админ, ёзиш йўқ):
 *      tv_public_profiles/{телефон} → tv_public_profiles_u/{ownerUid}  {name, photoUrl, totalViewCount, followerCount}
 *      tv_shops/{телефон}           → tv_shops_u/{ownerUid}            {name, status, publicId, areaLat, areaLng,
 *                                                                        showExactLocation, createdAt}
 *    Ҳақиқат манбаи — телефон калитли ҳужжат (cutoff'гача). Кўзгу манбадан ТРАНЗАКЦИЯДА қайта ўқиб ясалади (тартибсиз
 *    воқеалар эски ҳолатни ёзиб қўймасин); кўзгуга кирмайдиган майдон ўзгарса — ёзув йўқ (37-банд).
 *    Телефонли матн/URL кўзгуга ТУШМАЙДИ (лента v2 қоидаси: tv_feed.js isPhonePathMediaUrl/textHasOwnerPhone).
 */
'use strict';

const tvFeed = require('./tv_feed');
const fnCaps = require('./function_caps');
const { phone12 } = require('./owner_uid');
const { isPublicId } = require('./shop_links');

const PROFILES = 'tv_public_profiles';
const SHOPS = 'tv_shops';
const PROFILES_U = 'tv_public_profiles_u';
const SHOPS_U = 'tv_shops_u';

const str = (v, max) => (typeof v === 'string' ? v.trim().slice(0, max) : '');
const int = (v) => (Number.isSafeInteger(v) && v >= 0 ? v : 0);
const num = (v) => (typeof v === 'number' && Number.isFinite(v) ? v : null);

/** Исм: телефонга ўхшаган ёки эга рақами бор матн — '' (лента v2 `feedOwnerName` + `textHasOwnerPhone`). */
function cleanName(v, phone) {
  const s = tvFeed.feedOwnerName(str(v, 80));
  return s && !tvFeed.textHasOwnerPhone(s, phone) ? s : '';
}

/** URL: йўлида телефон бўлса — '' (эски `tv_profile/<телефон>/…` расмлари кўчирилгунча кўзгуда йўқ). */
function cleanUrl(v, phone) {
  const s = str(v, 500);
  return s && !tvFeed.isPhonePathMediaUrl(s) && !tvFeed.textHasOwnerPhone(s, phone) ? s : '';
}

/** `tv_public_profiles/{phone}` → кўзгу (тоза). */
function profileMirrorOf(d, phone) {
  const x = d || {};
  return {
    name: cleanName(x.name, phone),
    photoUrl: cleanUrl(x.photoUrl, phone),
    totalViewCount: int(x.totalViewCount),
    followerCount: int(x.followerCount),
  };
}

/** `tv_shops/{phone}` → кўзгу (тоза). Блок сабаби/актори, эга рақами, пикап — ЙЎҚ. */
function shopMirrorOf(d, phone) {
  const x = d || {};
  const out = {
    name: cleanName(x.name, phone),
    status: x.status === 'blocked' ? 'blocked' : 'active',
    publicId: isPublicId(x.publicId) ? x.publicId : '',
    showExactLocation: x.showExactLocation === true,
    createdAt: x.createdAt && typeof x.createdAt.toMillis === 'function' ? x.createdAt : null,
  };
  const lat = num(x.areaLat);
  const lng = num(x.areaLng);
  if (lat !== null && lng !== null && lat >= -90 && lat <= 90 && lng >= -180 && lng <= 180) {
    out.areaLat = lat;
    out.areaLng = lng;
  }
  return out;
}

/** Кўзгу қийматлари бир хилми (Timestamp — миллисекунд бўйича). */
function sameMirror(a, b) {
  const norm = (o) => JSON.stringify(Object.keys(o || {}).sort().map((k) => {
    const v = o[k];
    return [k, v && typeof v.toMillis === 'function' ? v.toMillis() : v];
  }));
  return norm(a) === norm(b);
}

/** Яратилиш воқеасида муҳр керакми (тоза): эски APK ҳужжати — `ownerPhone` бор, `ownerUid` йўқ. */
function needsOwnerUidStamp(before, after) {
  if (before || !after) return false;
  return !str(after.ownerUid, 128) && !!phone12(after.ownerPhone);
}

/**
 * @param {{db: object, admin: object, ownerUidSvc: object, log?: function}} deps
 */
function createPrivacyOwner(deps) {
  const { db, admin, ownerUidSvc } = deps;
  const log = deps.log || ((o) => console.log(JSON.stringify({ module: 'privacy_owner', ...o })));

  /**
   * Яратилган `tv_clips`/`tv_shop_items` ҳужжатига `ownerUid` (транзакция: ҳали бўш ва эга ўша бўлса). Хато ташламайди.
   * @return {Promise<string>} 'stamped' | 'skip' | 'no_uid' | 'changed' | 'error'
   */
  async function stampOwnerUidOnCreate(snap) {
    const d = (snap && snap.exists && snap.data()) || null;
    if (!needsOwnerUidStamp(null, d)) return 'skip';
    const phone = phone12(d.ownerPhone);
    try {
      const uid = await ownerUidSvc.uidForPhone(phone);
      if (!uid) {
        log({ action: 'stamp_owner_uid', collection: snap.ref.parent.id, docId: snap.id, result: 'no_uid', userTail: phone.slice(-4) });
        return 'no_uid';
      }
      const out = await db.runTransaction(async (t) => {
        const cur = await t.get(snap.ref);
        if (!cur.exists) return 'changed';
        const c = cur.data() || {};
        if (str(c.ownerUid, 128) || phone12(c.ownerPhone) !== phone) return 'changed';
        t.update(snap.ref, { ownerUid: uid });
        return 'stamped';
      });
      log({ action: 'stamp_owner_uid', collection: snap.ref.parent.id, docId: snap.id, result: out });
      return out;
    } catch (e) {
      console.error(JSON.stringify({ module: 'privacy_owner', action: 'stamp_owner_uid', docId: snap.id, result: 'error',
        errorCode: 'OWNER_UID_STAMP_FAILED', message: String((e && e.message) || e).slice(0, 200) }));
      return 'error';
    }
  }

  /**
   * Кўзгуни манбадан қайта ясайди (транзакция). Манба йўқ — кўзгу ўчади. Қайтаради: 'set' | 'same' | 'deleted' | 'no_uid'.
   * @param {'profile'|'shop'} kind
   * @param {string} phoneId манба ҳужжат ID'си.
   */
  async function syncMirror(kind, phoneId) {
    const phone = phone12(phoneId);
    if (!phone || phone !== String(phoneId)) return 'skip';
    const uid = await ownerUidSvc.uidForPhone(phone);
    if (!uid) return 'no_uid';
    const srcRef = db.collection(kind === 'profile' ? PROFILES : SHOPS).doc(phone);
    const dstRef = db.collection(kind === 'profile' ? PROFILES_U : SHOPS_U).doc(uid);
    const build = kind === 'profile' ? profileMirrorOf : shopMirrorOf;
    return db.runTransaction(async (t) => {
      const [src, dst] = await Promise.all([t.get(srcRef), t.get(dstRef)]);
      if (!src.exists) {
        if (!dst.exists) return 'same';
        t.delete(dstRef);
        return 'deleted';
      }
      const next = build(src.data() || {}, phone);
      if (dst.exists) {
        const prev = { ...(dst.data() || {}) };
        delete prev.updatedAt;
        if (sameMirror(prev, next)) return 'same';
      }
      t.set(dstRef, { ...next, updatedAt: admin.firestore.FieldValue.serverTimestamp() });
      return 'set';
    });
  }

  return { stampOwnerUidOnCreate, syncMirror };
}

/** Триггерлар: `onTvPublicProfileMirror`, `onTvShopMirror` (1-авлод, бошқа tv триггерлари каби; retry йўқ). */
function attachPrivacyMirrors(exportsObj, deps) {
  const { functions } = deps;
  const svc = deps.privacyOwner || createPrivacyOwner(deps);
  const handler = (kind) => async (change, context) => {
    const before = change.before.exists ? (change.before.data() || {}) : null;
    const after = change.after.exists ? (change.after.data() || {}) : null;
    const phone = String(context.params.phone || '');
    const build = kind === 'profile' ? profileMirrorOf : shopMirrorOf;
    // Кўзгуга кирмайдиган майдон ўзгарди (масалан `deletedViewCount`, `updatedAt`) — ўқиш ҳам, ёзув ҳам йўқ.
    if (before && after && sameMirror(build(before, phone), build(after, phone))) return null;
    try {
      const result = await svc.syncMirror(kind, phone);
      console.log(JSON.stringify({ module: 'privacy_mirrors', action: `mirror_${kind}`, result }));
    } catch (e) {
      console.error(JSON.stringify({ module: 'privacy_mirrors', action: `mirror_${kind}`, result: 'error',
        errorCode: 'MIRROR_SYNC_FAILED', message: String((e && e.message) || e).slice(0, 200) }));
    }
    return null;
  };
  exportsObj.onTvPublicProfileMirror = functions.runWith(fnCaps.trigger()).firestore
    .document(`${PROFILES}/{phone}`).onWrite(handler('profile'));
  exportsObj.onTvShopMirror = functions.runWith(fnCaps.trigger()).firestore
    .document(`${SHOPS}/{phone}`).onWrite(handler('shop'));
  return svc;
}

module.exports = {
  createPrivacyOwner, attachPrivacyMirrors,
  profileMirrorOf, shopMirrorOf, sameMirror, needsOwnerUidStamp, cleanName, cleanUrl,
  PROFILES, SHOPS, PROFILES_U, SHOPS_U,
};
