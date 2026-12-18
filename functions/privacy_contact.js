/**
 * Махфийлик 2-қисм (эга 2026-12-15, «ҳа»): бошқа одамнинг телефони фақат БОСИЛГАНДА, серверда, чекланган ҳолда.
 * Шартнома: docs/privacy2_contract.md §4.1–4.2.
 *
 *   revealContact({kind, id}) → {ok, phone, own, free, used, limit}
 *     kind: clip | shop_item | shop | channel | ad;  id: ҳужжат ID (clip/shop_item/ad) ёки эга `ownerUid` (shop/channel).
 *     Фақат телефон билан кирган сессия (аноним — рад). Мақсад фаол ва алоқага рухсат берилган (`showPhone`).
 *     Кунлик чегара (Тошкент куни): `settings/privacy.revealDailyLimit` — сукут 50 (эга 2026-12-18; аввал 30, 2026-12-15).
 *     24 соат ичида ўша мақсадни қайта очиш — бепул (ҳисобланмайди, ёзув йўқ). Ўз контенти — ҳисобланмайди.
 *     Ҳисоб — транзакцияда (`contact_reveal_limits/{uid}_{кун}`, белги `contact_reveal_marks/{hash}`): икки параллел
 *     чақирув чегарадан ошира олмайди, такрор чақирув икки марта санамайди (21, 22-банд).
 *     Аудит: ҳар САНАЛГАН очиш → `contact_reveals/{auto}` (фақат админ; телефонлар фақат охирги 4 рақам).
 *   tvFollow({ownerUid, op: get|follow|unfollow}) → {ok, following, followerCount}
 *     Эски илова ёзадиган АЙНАН ўша ҳужжатлар (tv_public_profiles/{эга}/followers/{мен} + followerCount ±1) — битта
 *     транзакцияда; такрор амал — ўзгаришсиз (идемпотент).
 *
 * Хато: HttpsError(status, uz_Cyrl матн, {code, messages:{uz_Cyrl, uz_Latn, ru}, ...}). Логда телефон тўлиқ йўқ.
 */
'use strict';

const crypto = require('crypto');
const { phone12 } = require('./owner_uid');
const { dayKeyOf } = require('./family_links');

const KINDS = Object.freeze(['clip', 'shop_item', 'shop', 'channel', 'ad']);
const FOLLOW_OPS = Object.freeze(['get', 'follow', 'unfollow']);
const ID_RE = /^[A-Za-z0-9_-]{1,128}$/;
/**
 * Кунига 50 та янги очиш — сукут 50 (эга 2026-12-18 «чекловни 50 тага ўзгартир»; аввал 30, 2026-12-15); ўша мақсадни
 * 24 соат ичида қайта очиш — бепул. Админ ўзгартирса — `settings/privacy.revealDailyLimit` (1..1000).
 */
const DEFAULT_DAILY_LIMIT = 50;
const MAX_DAILY_LIMIT = 1000;
const FREE_REPEAT_MS = 24 * 60 * 60 * 1000;
const DAY_MS = 24 * 60 * 60 * 1000;
const TZ_OFFSET_MS = 5 * 60 * 60 * 1000;
const AUDIT_TTL_MS = 180 * DAY_MS;
const SETTINGS_TTL_MS = 60 * 1000;
const CHANNEL_SCAN = 20;

const LIMITS = 'contact_reveal_limits';
const MARKS = 'contact_reveal_marks';
const AUDIT = 'contact_reveals';
const SETTINGS_DOC = ['settings', 'privacy'];

const MESSAGES = Object.freeze({
  UNAUTHENTICATED: {
    uz_Cyrl: 'Тизимга киринг.', uz_Latn: 'Tizimga kiring.', ru: 'Войдите в систему.',
  },
  PHONE_LOGIN_REQUIRED: {
    uz_Cyrl: 'Рақамни кўриш учун телефон рақамингиз билан киринг.',
    uz_Latn: 'Raqamni ko\'rish uchun telefon raqamingiz bilan kiring.',
    ru: 'Чтобы увидеть номер, войдите по номеру телефона.',
  },
  INVALID_REQUEST: {
    uz_Cyrl: 'Сўров нотўғри.', uz_Latn: 'So\'rov noto\'g\'ri.', ru: 'Неверный запрос.',
  },
  TARGET_NOT_FOUND: {
    uz_Cyrl: 'Эълон топилмади.', uz_Latn: 'E\'lon topilmadi.', ru: 'Объявление не найдено.',
  },
  TARGET_INACTIVE: {
    uz_Cyrl: 'Эълон ҳозир фаол эмас.', uz_Latn: 'E\'lon hozir faol emas.', ru: 'Объявление сейчас неактивно.',
  },
  CONTACT_HIDDEN: {
    uz_Cyrl: 'Эгаси рақамини яширган.', uz_Latn: 'Egasi raqamini yashirgan.', ru: 'Владелец скрыл номер.',
  },
  REVEAL_LIMIT: {
    uz_Cyrl: 'Бугун рақам кўриш чегарасига етдингиз. Эртага қайта уриниб кўринг.',
    uz_Latn: 'Bugun raqam ko\'rish chegarasiga yetdingiz. Ertaga qayta urinib ko\'ring.',
    ru: 'Сегодня лимит просмотра номеров исчерпан. Попробуйте завтра.',
  },
  OWNER_NOT_FOUND: {
    uz_Cyrl: 'Канал топилмади.', uz_Latn: 'Kanal topilmadi.', ru: 'Канал не найден.',
  },
  SELF_FOLLOW: {
    uz_Cyrl: 'Ўзингизга обуна бўла олмайсиз.', uz_Latn: 'O\'zingizga obuna bo\'la olmaysiz.', ru: 'Нельзя подписаться на себя.',
  },
});

const tail4 = (p) => `***${String(p || '').slice(-4)}`;
const msOf = (v) => (v && typeof v.toMillis === 'function' ? v.toMillis() : null);

/** `settings/privacy.revealDailyLimit` → 1..1000 бутун; йўқ/нотўғри — сукут 50 (эга 2026-12-18; аввал 30, 2026-12-15). */
function dailyLimitOf(settings) {
  const v = (settings || {}).revealDailyLimit;
  return Number.isSafeInteger(v) && v >= 1 && v <= MAX_DAILY_LIMIT ? v : DEFAULT_DAILY_LIMIT;
}

/** Тошкент кунининг охири (кейинги 00:00, мс). */
function resetAtMsOf(nowMs) {
  const local = nowMs + TZ_OFFSET_MS;
  return local - (local % DAY_MS) + DAY_MS - TZ_OFFSET_MS;
}

/** Белги ID'си — чақирувчи + мақсад (ID'да телефон ёки uid очиқ турмасин). */
function markIdOf(callerUid, kind, id) {
  return crypto.createHash('sha256').update(`${callerUid}|${kind}|${id}`).digest('hex').slice(0, 32);
}

/**
 * Мақсад ҳужжатидан алоқа (тоза). Қайтаради {phone} ёки {error: КОД}.
 * @param {'clip'|'shop_item'|'shop'|'ad'} kind
 * @param {object|null} d ҳужжат маълумоти (`null` — йўқ).
 * @param {number} nowMs
 */
function contactOf(kind, d, nowMs) {
  if (!d) return { error: 'TARGET_NOT_FOUND' };
  if (kind === 'clip') {
    const exp = msOf(d.expiresAt);
    if (d.status !== 'active' || (exp !== null && exp <= nowMs)) return { error: 'TARGET_INACTIVE' };
    if (d.showPhone === false) return { error: 'CONTACT_HIDDEN' };
    const phone = phone12(d.ownerPhone);
    return phone ? { phone } : { error: 'CONTACT_HIDDEN' };
  }
  if (kind === 'shop_item') {
    if (d.status !== 'active') return { error: 'TARGET_INACTIVE' };
    const phone = phone12(d.ownerPhone);
    return phone ? { phone } : { error: 'CONTACT_HIDDEN' };
  }
  if (kind === 'shop') {
    if (d.status === 'blocked') return { error: 'TARGET_INACTIVE' };
    return { phone: '' }; // телефон — uid'дан (чақирувчи қўяди)
  }
  if (kind === 'ad') {
    if (d.status !== 'active') return { error: 'TARGET_INACTIVE' };
    // Илова тартиби: `phone` (≥9 рақам) → `ownerId` (бозор) → `authorPhone` (иш) — ad_details_screen / ad_card.
    const phone = phone12(d.phone) || phone12(d.ownerId) || phone12(d.authorPhone);
    return phone ? { phone } : { error: 'CONTACT_HIDDEN' };
  }
  return { error: 'INVALID_REQUEST' };
}

/**
 * Канал (PROPOSED қоида): эганинг охирги фаол клипларидан камида биттаси `showPhone != false`.
 * @param {Array<object>} clips фаол клиплар маълумоти.
 */
function channelContactOf(clips, nowMs) {
  const live = (clips || []).filter((c) => {
    const exp = msOf(c.expiresAt);
    return c.status === 'active' && (exp === null || exp > nowMs);
  });
  if (!live.length) return { error: 'TARGET_INACTIVE' };
  return live.some((c) => c.showPhone !== false) ? { ok: true } : { error: 'CONTACT_HIDDEN' };
}

/**
 * `settings/privacy` (60 с кэш; ўқиш хатоси кэшланмайди). Майдонлар (docs/privacy2_contract.md §9):
 *   revealDailyLimit — сукут 50 (эга 2026-12-18; аввал 30, 2026-12-15) (CONFIRMED);
 *   marshrutPushNoPhone — сукут TRUE (эга 2026-12-15 «ҳа»: қабулгача пушда йўловчи рақами йўқ); `false` — фақат
 *   авария калити (аввалги хулқни қайтариш).
 */
function createPrivacySettings({ db, now = Date.now }) {
  let cache = { value: null, at: -Infinity };
  async function get() {
    if (now() - cache.at < SETTINGS_TTL_MS) return cache.value;
    const s = await db.collection(SETTINGS_DOC[0]).doc(SETTINGS_DOC[1]).get();
    cache = { value: s.exists ? (s.data() || {}) : {}, at: now() };
    return cache.value;
  }
  /**
   * Маршрут таклифи пушида йўловчи рақами ЙЎҚМИ (эга 2026-12-15 «ҳа» — сукут ҳа). Фақат аниқ `false` ёзилса —
   * рақам қайтади (авария калити). Ҳужжат йўқ ёки ўқиб бўлмаса — сукут (рақамсиз).
   */
  async function marshrutPushNoPhone() {
    try {
      return (await get()).marshrutPushNoPhone !== false;
    } catch (_) {
      return true;
    }
  }
  return { get, marshrutPushNoPhone, reset: () => { cache = { value: null, at: -Infinity }; } };
}

function attachPrivacyContact(exportsObj, deps) {
  const { functions, db, admin, callerPhone, canonicalUid, ownerUidSvc } = deps;
  const now = deps.nowMs || Date.now;
  const HttpsError = functions.https.HttpsError;
  const FV = admin.firestore.FieldValue;
  const TS = admin.firestore.Timestamp;
  const fail = (status, code, extra = {}) => new HttpsError(status, (MESSAGES[code] || {}).uz_Cyrl || code,
    { code, messages: MESSAGES[code] || null, ...extra });
  const log = (o) => console.log(JSON.stringify({ module: 'privacy_contact', ...o }));
  const privacySettings = deps.privacySettings || createPrivacySettings({ db, now });
  const settings = () => privacySettings.get();

  /** Фақат телефон билан кирган: {uid, phone}. */
  function requirePhoneCaller(context) {
    if (!context || !context.auth) throw fail('unauthenticated', 'UNAUTHENTICATED');
    const phone = phone12(canonicalUid(callerPhone(context)));
    if (!phone || !context.auth.uid) throw fail('unauthenticated', 'PHONE_LOGIN_REQUIRED');
    return { uid: String(context.auth.uid), phone };
  }

  async function targetPhone(kind, id, nowMs) {
    if (kind === 'shop' || kind === 'channel') {
      const phone = await ownerUidSvc.phoneForUid(id);
      if (!phone) return { error: 'TARGET_NOT_FOUND' };
      if (kind === 'shop') {
        const s = await db.collection('tv_shops').doc(phone).get();
        const r = contactOf('shop', s.exists ? (s.data() || {}) : null, nowMs);
        return r.error ? r : { phone };
      }
      const snap = await db.collection('tv_clips')
        .where('ownerPhone', 'in', [phone, phone.slice(3)])
        .where('status', '==', 'active')
        .limit(CHANNEL_SCAN)
        .get();
      const r = channelContactOf(snap.docs.map((d) => d.data() || {}), nowMs);
      return r.error ? r : { phone };
    }
    const col = kind === 'clip' ? 'tv_clips' : kind === 'shop_item' ? 'tv_shop_items' : 'ads';
    const s = await db.collection(col).doc(id).get();
    return contactOf(kind, s.exists ? (s.data() || {}) : null, nowMs);
  }

  exportsObj.revealContact = functions.https.onCall(async (data, context) => {
    const started = now();
    const caller = requirePhoneCaller(context);
    const kind = String((data && data.kind) || '');
    const id = String((data && data.id) || '').trim();
    if (!KINDS.includes(kind) || !ID_RE.test(id)) throw fail('invalid-argument', 'INVALID_REQUEST');
    const nowMs = now();
    const target = await targetPhone(kind, id, nowMs);
    if (target.error) {
      log({ action: 'revealContact', kind, targetId: id, result: 'denied', errorCode: target.error, userTail: tail4(caller.phone) });
      const status = target.error === 'TARGET_NOT_FOUND' ? 'not-found' : 'failed-precondition';
      throw fail(status, target.error);
    }
    const limit = dailyLimitOf(await settings());
    const day = dayKeyOf(nowMs);
    const limitRef = db.collection(LIMITS).doc(`${caller.uid}_${day}`);
    if (target.phone === caller.phone) {
      const l = await limitRef.get();
      log({ action: 'revealContact', kind, targetId: id, result: 'own', durationMs: now() - started });
      return { ok: true, phone: target.phone, own: true, free: true, used: Number((l.data() || {}).count) || 0, limit };
    }
    const markRef = db.collection(MARKS).doc(markIdOf(caller.uid, kind, id));
    const out = await db.runTransaction(async (t) => {
      const [m, l] = await t.getAll(markRef, limitRef);
      const used = Number((l.data() || {}).count) || 0;
      const markAt = m.exists ? msOf((m.data() || {}).at) : null;
      if (markAt !== null && nowMs - markAt < FREE_REPEAT_MS) return { free: true, used };
      if (used >= limit) return { limited: true, used };
      const expireAt = TS.fromMillis(nowMs + 2 * DAY_MS);
      t.set(limitRef, { count: used + 1, day, updatedAt: FV.serverTimestamp(), expireAt });
      t.set(markRef, { at: TS.fromMillis(nowMs), expireAt });
      t.set(db.collection(AUDIT).doc(), {
        kind, targetId: id, callerUid: caller.uid, callerTail: tail4(caller.phone), ownerTail: tail4(target.phone),
        day, at: FV.serverTimestamp(), expireAt: TS.fromMillis(nowMs + AUDIT_TTL_MS),
      });
      return { free: false, used: used + 1 };
    });
    if (out.limited) {
      log({ action: 'revealContact', kind, targetId: id, result: 'limit', used: out.used, limit, userTail: tail4(caller.phone) });
      throw fail('resource-exhausted', 'REVEAL_LIMIT', { limit, resetAtMs: resetAtMsOf(nowMs) });
    }
    log({ action: 'revealContact', kind, targetId: id, result: out.free ? 'free_repeat' : 'revealed', used: out.used, limit,
      userTail: tail4(caller.phone), ownerTail: tail4(target.phone), durationMs: now() - started });
    return { ok: true, phone: target.phone, own: false, free: out.free, used: out.used, limit };
  });

  exportsObj.tvFollow = functions.https.onCall(async (data, context) => {
    const caller = requirePhoneCaller(context);
    const ownerUid = String((data && data.ownerUid) || '').trim();
    const op = String((data && data.op) || '');
    if (!ID_RE.test(ownerUid) || !FOLLOW_OPS.includes(op)) throw fail('invalid-argument', 'INVALID_REQUEST');
    const owner = await ownerUidSvc.phoneForUid(ownerUid);
    if (!owner) throw fail('not-found', 'OWNER_NOT_FOUND');
    const targetRef = db.collection('tv_public_profiles').doc(owner);
    const followerRef = targetRef.collection('followers').doc(caller.phone);
    const count = (snap) => {
      const n = Number((snap.exists && (snap.data() || {}).followerCount) || 0);
      return Number.isSafeInteger(n) && n > 0 ? n : 0;
    };
    if (op === 'get') {
      const [f, p] = await db.getAll(followerRef, targetRef);
      return { ok: true, following: f.exists && owner !== caller.phone, followerCount: count(p) };
    }
    if (owner === caller.phone) throw fail('failed-precondition', 'SELF_FOLLOW');
    const out = await db.runTransaction(async (t) => {
      const [f, p] = await t.getAll(followerRef, targetRef);
      const n = count(p);
      if (op === 'follow') {
        if (f.exists) return { following: true, followerCount: n, changed: false };
        t.set(followerRef, { createdAt: FV.serverTimestamp() });
        if (p.exists) t.update(targetRef, { followerCount: FV.increment(1) });
        return { following: true, followerCount: p.exists ? n + 1 : n, changed: true };
      }
      if (!f.exists) return { following: false, followerCount: n, changed: false };
      t.delete(followerRef);
      if (p.exists && n > 0) t.update(targetRef, { followerCount: FV.increment(-1) });
      return { following: false, followerCount: p.exists && n > 0 ? n - 1 : n, changed: true };
    });
    log({ action: 'tvFollow', op, result: out.changed ? 'changed' : 'same', userTail: tail4(caller.phone) });
    return { ok: true, following: out.following, followerCount: out.followerCount };
  });
}

module.exports = {
  attachPrivacyContact, createPrivacySettings, contactOf, channelContactOf, dailyLimitOf, resetAtMsOf, markIdOf,
  KINDS, FOLLOW_OPS, DEFAULT_DAILY_LIMIT, FREE_REPEAT_MS, MESSAGES, LIMITS, MARKS, AUDIT,
};
