/**
 * Махфийлик 2-қисм (эга 2026-12-15, «ҳа»): оммавий эга калити `ownerUid` = эга телефонининг Firebase Auth uid'и.
 * Шартнома: docs/privacy2_contract.md §1.
 *
 * Нега uid: тасодифий (телефон эмас), илова уни `currentUser.uid` сифатида билади, rules уни `request.auth.uid` билан
 * ҚЎШИМЧА ўқишсиз солиштиради. Илова ҳеч қачон харита олмайди — телефон ↔ uid фақат серверда:
 *   телефон → uid: `users/{998…}.authUid` (фақат сервер ёзади; rules клиентга ёпиқ), топилмаса Auth
 *                  `getUserByPhoneNumber` (Auth фойдаланувчиси ЯРАТИЛМАЙДИ) ва users ҳужжати бор бўлса ёзиб қўйилади;
 *   uid → телефон: Auth `getUser(uid).phoneNumber` (Firestore'да тескари харита йўқ).
 * Телефон алмашса — янги Auth фойдаланувчи = янги uid (index.js `authUserForPhoneDigits`); эски контент эски uid билан
 * қолади (бугун телефон калити каби). Аноним сессия uid'и телефонсиз — ҳеч қачон эга эмас.
 *
 * Кэш: инстанс ичида TTL (10 дақиқа; топилмаган — 1 дақиқа), тармоқ/квота хатоси кэшланмайди.
 * Логда телефон тўлиқ чиқмайди.
 */
'use strict';

const tvFeed = require('./tv_feed');

const PHONE12_RE = /^998\d{9}$/;
/** Firebase Auth uid: ҳарф/рақам/`_`/`-`, 128 гача (tv_feed.js OWNER_UID_RE билан бир хил). */
const UID_RE = /^[A-Za-z0-9_-]{1,128}$/;
/** Телефонга ўхшаган uid (эски қўлда яратилган фойдаланувчилар бўлса) — оммага ЧИҚАРИЛМАЙДИ. */
const PHONE_LIKE_RE = /^\+?\d{9,15}$/;
const CACHE_TTL_MS = 10 * 60 * 1000;
const MISS_TTL_MS = 60 * 1000;

/** 9 ёки 12 рақамли ўзбек рақами → `998XXXXXXXXX`; бошқа ҳолат — ''. */
function phone12(v) {
  const d = String(v == null ? '' : v).replace(/\D/g, '');
  if (d.length === 9) return `998${d}`;
  return PHONE12_RE.test(d) ? d : '';
}

/**
 * Оммага ёзса бўладиган uid'ми: шакли тўғри, телефонга ўхшамайди ва [phone] рақамини ўз ичига олмайди.
 * @param {*} uid
 * @param {*} [phone]
 * @return {boolean}
 */
function isPublicOwnerUid(uid, phone) {
  // Лента v2 билан бир хил қоида (tv_feed.js clipToFeedJsonV2): шакл + телефонга ўхшамайди + эга рақами йўқ.
  if (typeof uid !== 'string' || !UID_RE.test(uid) || PHONE_LIKE_RE.test(uid)) return false;
  return !(phone && tvFeed.textHasOwnerPhone(uid, phone));
}

/**
 * @param {{db: object, auth: object|function, now?: function}} deps `auth` — Admin Auth ёки уни қайтарувчи функция
 *   (index.js'да ленивый: эмулятор/тест муҳитида Auth керак бўлмаган йўлларда чақирилмайди).
 */
function createOwnerUid(deps) {
  const { db } = deps;
  const now = deps.now || Date.now;
  const authOf = () => (typeof deps.auth === 'function' ? deps.auth() : deps.auth);
  const byPhone = new Map();
  const byUid = new Map();

  const fresh = (hit) => hit && now() - hit.at < (hit.value ? CACHE_TTL_MS : MISS_TTL_MS);
  const remember = (map, key, value) => {
    if (map.size > 5000) map.clear();
    map.set(key, { value, at: now() });
  };

  /**
   * `users/{phone}.authUid`ни ёзади: фақат ҳужжат БОР (яратилмайди — onCreate триггерлари ва «янги фойдаланувчи»
   * текширувлари бузилмасин), ўчирилган қобиқ эмас ва қиймат бошқача бўлса. Қайтаради: ёзилдими.
   * @param {string} phone
   * @param {string} uid
   * @param {object} [knownSnap] аллақачон ўқилган users ҳужжати.
   */
  async function recordAuthUid(phone, uid, knownSnap) {
    const p = phone12(phone);
    if (!p || !isPublicOwnerUid(uid, p)) return false;
    const ref = db.collection('users').doc(p);
    const snap = knownSnap || await ref.get();
    if (!snap.exists) return false;
    const u = snap.data() || {};
    if (u.deleted === true || u.authUid === uid) return false;
    await ref.update({ authUid: uid });
    remember(byPhone, p, uid);
    return true;
  }

  /**
   * Телефон → оммавий uid ('' — топилмади ёки оммага яроқсиз).
   * @param {*} phone
   * @param {{lookupAuth?: boolean, record?: boolean}} [opts] `lookupAuth:false` — фақат users ҳужжати.
   */
  async function uidForPhone(phone, opts = {}) {
    const p = phone12(phone);
    if (!p) return '';
    const hit = byPhone.get(p);
    if (fresh(hit)) return hit.value;
    const snap = await db.collection('users').doc(p).get();
    const stored = snap.exists ? (snap.data() || {}).authUid : '';
    if (isPublicOwnerUid(stored, p)) {
      remember(byPhone, p, stored);
      return stored;
    }
    if (opts.lookupAuth === false) return '';
    let uid = '';
    try {
      const u = await authOf().getUserByPhoneNumber(`+${p}`);
      uid = u && u.uid ? String(u.uid) : '';
    } catch (e) {
      const code = (e && (e.code || (e.errorInfo && e.errorInfo.code))) || '';
      if (code !== 'auth/user-not-found') throw e;
    }
    if (!isPublicOwnerUid(uid, p)) {
      remember(byPhone, p, '');
      return '';
    }
    remember(byPhone, p, uid);
    if (opts.record !== false) {
      try {
        await recordAuthUid(p, uid, snap);
      } catch (e) {
        console.error(JSON.stringify({ module: 'owner_uid', action: 'record', result: 'error',
          errorCode: 'AUTH_UID_RECORD_FAILED', userTail: p.slice(-4), message: String((e && e.message) || e).slice(0, 160) }));
      }
    }
    return uid;
  }

  /** uid → `998…` телефон ('' — Auth фойдаланувчиси йўқ ёки телефонсиз/анонім). */
  async function phoneForUid(uid) {
    if (typeof uid !== 'string' || !UID_RE.test(uid)) return '';
    const hit = byUid.get(uid);
    if (fresh(hit)) return hit.value;
    let phone = '';
    try {
      const u = await authOf().getUser(uid);
      phone = phone12(u && u.phoneNumber);
    } catch (e) {
      const code = (e && (e.code || (e.errorInfo && e.errorInfo.code))) || '';
      if (code !== 'auth/user-not-found' && code !== 'auth/invalid-uid') throw e;
    }
    // Телефонли uid ҳам эга бўла олмайди (оммага чиқмайди) — тескари йўл ҳам ёпиқ.
    if (phone && !isPublicOwnerUid(uid, phone)) phone = '';
    remember(byUid, uid, phone);
    return phone;
  }

  function clearCache() {
    byPhone.clear();
    byUid.clear();
  }

  return { uidForPhone, phoneForUid, recordAuthUid, clearCache };
}

module.exports = { createOwnerUid, phone12, isPublicOwnerUid, UID_RE, CACHE_TTL_MS, MISS_TTL_MS };
