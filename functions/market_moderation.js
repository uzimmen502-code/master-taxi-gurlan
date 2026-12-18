/**
 * «Бозорлар» 2a-босқич (эга 2026-11-15): олдиндан модерация ва 30 кунлик муддат.
 *
 * Эга қарорлари (CONFIRMED, 2026-11-15):
 *   1. Муддат тугаса → `status: 'expired'` (бозордан яширинади, сотувчида қолади; янгилаш → `pending`). Ўчирилмайди.
 *   2. 30 кун ФАҚАТ: tv_shop_items, realty_listings, ads (type == 'cheap_product'). wholesale_products — муддатсиз.
 *   3. Мавжуд фаол эълонлар — `tools/migrate_market_expiry.js` (deploy санаси + 30 кун) + огоҳлантириш.
 *   4. Эга контентни таҳрирласа (CONTENT_FIELDS) `active`/`expired` → `pending`. Ўчириш (`deleted`) — модерациясиз.
 *   6. Барча бозорларда олдиндан модерация. `settings/app.tvAutoApprove`га (AVAGram клиплари) тегилмайди.
 *
 * Компонентлар:
 *   - `onShopItemModeration` (tv_shop_items onWrite): янги → `pending`; эга контент таҳрири → `pending`;
 *     админ бошқа йўл билан `active` қилганда (`tv_clips_moderation_screen`, `adminUpdateBusinessProduct`) муддат йўқ
 *     бўлса — `expiresAt` = +30 кун. Ўз ёзувларини ва админ таҳририни (moderatedAt / admin_audit) ўтказиб юборади.
 *     2026-11-19 (эга): `settings/app.shopItemAutoApprove == true` → янги / expired таҳрири / renew — дарҳол `active`
 *     (+30 кун, moderatedBy 'auto', moderationReason 'auto'); active таҳрири — active қолади. Калит 60 с кешланади.
 *   - `adminModerateListing` — approve/reject, транзакция + `admin_audit` (kind `listing_moderation`).
 *     2026-12-18 (эга, «Тилла бозори» round 2): ФАҚАТ тилла эълони (tv_shop_items, market 'gold') — `reject` фаол
 *     эълондан ҳам (бозордан олиш) ва янги қарор `block` (pending/active/rejected/expired/archived/sold → blocked);
 *     сабаб мажбурий, сотувчига хабар, аудит; мақсад ҳолатида бўлса — ўзгаришсиз `changed:false` (такрор чақирув).
 *     Бошқа бозорлар/коллекциялар — аввалгидек (`planAdminModeration`).
 *     2026-11-15 (эга): «админ тузатиб тасдиқлайди» — tv_shop_items учун ихтиёрий `edits` (фақат approve билан;
 *     title/description/price/priceUnit/category/attrs/imported/photoUrls-қисм-тўплам) ва `rejected → active`.
 *     Таҳрир + тасдиқ бир ёзувда (статус ўзгаради, moderatedAt янгиланади) — триггер уни эга таҳрири деб олмайди.
 *     Аудитда `edits: [{field, before, after}]` (сатрлар 300 белгигача).
 *   - `renewMarketListing` — эга: `expired → pending` (ads: муддати ўзи тугаган `inactive` → `pending`).
 *   - `marketListingsExpirySweep` (ҳар соат :10) — `active` + `expiresAt <= now` → `expired`; кейин Аралаш эълони
 *     3 ой қайта очилмаса — расмлари ўчади (эга 2026-12-07, expired_photo_purge.js; янгилаш — `PHOTOS_REQUIRED`).
 *   - `marketListingsExpiryWarning` (ҳар куни 10:00) — 24 соат ичида тугайдиганларга огоҳлантириш.
 *
 * МУҲИМ — эски (жонли) функциялар билан мослик (INFERRED/CONFIRMED коддан, 2026-11-15):
 *   - `realtyExpirySweep` (жонли манба 2026-09-28, main'дан ФАРҚЛИ — шунинг учун ўзгартирилмади) ҳар куни 00:20
 *     `expiresAt <= now` бўлган ҲАР ҚАНДАЙ realty ҳужжатини ЎЧИРАДИ. Шунинг учун бу ерда муддати тугаган ҳужжатдан
 *     `expiresAt` олиб ташланади (эски қиймат `expiresAtPrev`да) — эски сўров уни топмайди. Кўчмас мулк учун
 *     15 дақиқа олдиндан (`REALTY_DELETE_GUARD_MS`) — 00:10 даги ўтиш 00:20 гачагиларни ҳам қамрайди.
 *     `pending`/`blocked` ҳужжатлар ҳам ўчмасин деб уларда ҳам `expiresAt` олиб ташланади (статус ўзгармайди).
 *   - ads (cheap_product) муддати — `expirePendingTrips` (ҳар дақиқа) `inactive` + `autoExpiredAt` қилади ва
 *     `onAdUpdate` сотувчига хабар юборади. Бу мавжуд «expired» эквиваленти; бу ерда ads супурилмайди (пойга бўлмасин).
 *     ads approve/reject хабарини ҳам `onAdUpdate` юборади — бу ерда иккинчи push юборилмайди.
 */
'use strict';

const { stableStringify, PRICE_UNITS } = require('./market_taxonomy');
const fnCaps = require('./function_caps'); // maxInstances чегаралари (эга 2026-12-06)
const { normalizeLang, langOfPhone } = require('./notif_i18n');
const marketAdRetired = require('./market_ad_retired');
const moderationModes = require('./moderation_modes');
const realtyGuards = require('./realty_guards');
const { freeLimitFrom } = require('./realty_settings');
const photoPurge = require('./expired_photo_purge');
const shopPurge = require('./shop_item_purge');
// Махфийлик 2-қисм (эга 2026-12-15): яратилишда `ownerUid` муҳри (privacy_mirrors.js).
const { phone12 } = require('./owner_uid');
const { needsOwnerUidStamp } = require('./privacy_mirrors');
// «Тилла бозори» (эга 2026-12-18): шакл текшируви, такрор белгиси — соф қоидалар gold_market.js'да
// (кунлик чек йўқ — эга 2026-12-18 «чеклов олиб ташлансин»).
const gold = require('./gold_market');

/**
 * Расмлари 3 ойдан кейин ўчирилган эълон (эга 2026-12-07) расмсиз янгиланмайди — `PHOTOS_REQUIRED` (3 тил).
 * Соф: расмлари тозаланган ва ҳали янги расм қўшилмаган (`photoUrls`/`photoUrl`; ads — `imageUrls`).
 */
const PHOTOS_REQUIRED_MESSAGES = Object.freeze({
  uz_Cyrl: 'Эълон суратлари 3 ой ўтгани учун ўчирилган. Янгилаш учун суратларни қайта қўшинг.',
  uz_Latn: "E'lon suratlari 3 oy ötgani uçun öçirilgan. Yangilaş uçun suratlarni qayta qöşing.",
  ru: 'Фото объявления удалены, так как прошло 3 месяца. Чтобы продлить, добавьте фото заново.',
});
function needsPhotosToReopen(collection, d) {
  const x = d || {};
  return x[photoPurge.PURGED] != null && photoPurge.photoUrlsOf(collection, x).length === 0;
}

const MODULE = 'market_moderation';
const ADMIN_ROLES = Object.freeze(['admin', 'superadmin']);
const ADMIN_AUDIT = 'admin_audit';
const AUDIT_KIND = 'listing_moderation';

const EXPIRY_DAYS = 30;
const DAY_MS = 24 * 60 * 60 * 1000;
const REASON_MAX = 300;
const PAGE = 400;
const MAX_ROUNDS = 25;
const REALTY_DELETE_GUARD_MS = 15 * 60 * 1000;

const COLLECTIONS = Object.freeze(['tv_shop_items', 'wholesale_products', 'realty_listings', 'ads']);
/** Муддатли коллекциялар (эга қарори 2). */
const EXPIRING = Object.freeze(['tv_shop_items', 'realty_listings', 'ads']);
/**
 * Эга таҳрирлаганда қайта модерацияга тушадиган майдонлар (эга қарори 4).
 * 2026-11-20 (эга): нарх ўзгариши қайта модерация ЭМАС — price/priceUnit олиб ташланди (сервер чегирма ёзуви ҳам).
 */
const CONTENT_FIELDS = Object.freeze([
  'title', 'photoUrls', 'photoUrl', 'description', 'market', 'category', 'attrs', 'imported',
  // Тилла бозори (2026-12-18, P1-rules сўрови): сотувчи исми ва оммавий мўлжал — ҳам контент (бошқа бозорларда йўқ);
  // 320 / 1600 px рўйхатлари (rules уларни фақат photoUrls билан бирга ўзгартиради — аниқлик учун).
  'sellerName', 'landmark', 'photoThumbs', 'photoZoom',
]);
/** Расм рўйхатлари (сервер кўчириши текширувида жуфтма-жуфт солиштирилади). */
const PHOTO_LIST_FIELDS = Object.freeze(['photoUrls', 'photoThumbs', 'photoZoom']);
/** Контент таҳририда `pending`га қайтадиган ҳолатлар (эга қарори 4: active/expired). */
const EDIT_RESUBMIT_STATUSES = Object.freeze(['active', 'expired']);

/** Рад этилганда қайси статус (мавжуд луғат). */
const REJECT_STATUS = Object.freeze({
  tv_shop_items: 'rejected', // янги қиймат (бу коллекцияда аввал рад этиш йўқ эди)
  wholesale_products: 'inactive', // admin панелнинг мавжуд қиймати
  realty_listings: 'blocked', // adminSetRealtyStatus: active|pending|blocked
  ads: 'inactive', // adminUpdateMarketAdStatus: inactive + adminRejected
});

const MESSAGES = Object.freeze({
  listing_approved: {
    uz_Cyrl: { title: '✅ Эълонингиз тасдиқланди', body: '«{title}» бозорда кўринади. Муддати — 30 кун.' },
    uz_Latn: { title: '✅ E\'loningiz tasdiqlandi', body: '«{title}» bozorda körinadi. Muddati — 30 kun.' },
    ru: { title: '✅ Объявление одобрено', body: '«{title}» опубликовано на рынке. Срок — 30 дней.' },
  },
  listing_rejected: {
    uz_Cyrl: { title: '⛔ Эълон қабул қилинмади', body: '«{title}»: {reason}' },
    uz_Latn: { title: '⛔ E\'lon qabul qilinmadi', body: '«{title}»: {reason}' },
    ru: { title: '⛔ Объявление отклонено', body: '«{title}»: {reason}' },
  },
  // Тилла бозори (эга 2026-12-18, round 2): админ ФАОЛ эълонни рад этди (бозордан олди) ёки блоклади.
  listing_removed: {
    uz_Cyrl: { title: '⛔ Эълон бозордан олинди', body: '«{title}»: {reason}' },
    uz_Latn: { title: '⛔ E\'lon bozordan olindi', body: '«{title}»: {reason}' },
    ru: { title: '⛔ Объявление снято с рынка', body: '«{title}»: {reason}' },
  },
  listing_blocked: {
    uz_Cyrl: { title: '🚫 Эълон блокланди', body: '«{title}»: {reason}' },
    uz_Latn: { title: '🚫 E\'lon bloklandi', body: '«{title}»: {reason}' },
    ru: { title: '🚫 Объявление заблокировано', body: '«{title}»: {reason}' },
  },
  listing_expired: {
    uz_Cyrl: { title: '⏳ Эълон муддати тугади', body: '«{title}» бозордан олинди. Янгилаш учун эълонингизни очинг.' },
    uz_Latn: { title: '⏳ E\'lon muddati tugadi', body: '«{title}» bozordan olindi. Yangilaş uçun e\'loningizni oçing.' },
    ru: { title: '⏳ Срок объявления истёк', body: '«{title}» снято с рынка. Откройте объявление, чтобы продлить.' },
  },
  listing_expiry_warning: {
    uz_Cyrl: { title: '⏳ Эълон муддати тугаяпти', body: '«{title}» эртага бозордан олинади. Кейин уни янгилашингиз мумкин.' },
    uz_Latn: { title: '⏳ E\'lon muddati tugayapti', body: '«{title}» ertaga bozordan olinadi. Keyin uni yangilaşingiz mumkin.' },
    ru: { title: '⏳ Срок объявления заканчивается', body: '«{title}» завтра будет снято с рынка. Потом его можно продлить.' },
  },
});

function renderMessage(key, lang, params = {}) {
  const t = MESSAGES[key][normalizeLang(lang)];
  const fill = (s) => s.replace(/\{(\w+)\}/g, (_, k) => (params[k] === undefined ? '' : String(params[k])));
  return { title: fill(t.title), body: fill(t.body) };
}

// ───────────────────────── Тоза ёрдамчилар (тестланади) ─────────────────────────

const digitsOf = (v) => String(v == null ? '' : v).replace(/\D/g, '');
function canonPhone(v) {
  const d = digitsOf(v);
  return d.length === 9 ? `998${d}` : d;
}
function samePhone(a, b) {
  const x = canonPhone(a);
  return x.length >= 12 && x === canonPhone(b);
}

function millisOf(v) {
  if (v == null) return null;
  if (typeof v.toMillis === 'function') return v.toMillis();
  if (v instanceof Date) return v.getTime();
  if (typeof v === 'number') return v;
  return null;
}
function tsChanged(a, b) {
  return millisOf(a) !== millisOf(b);
}

/** Контент майдонларидан бирортаси ўзгардими (майдонни ўчириш ҳам ўзгариш; калит тартиби аҳамиятсиз). */
function contentChanged(before, after) {
  const b = before || {};
  const a = after || {};
  return CONTENT_FIELDS.some((k) => stableStringify(b[k]) !== stableStringify(a[k]));
}

/**
 * Маҳсулот расмлари телефонсиз папкага КЎЧИРИЛДИМИ (махфийлик 2-қисм S1, эга 2026-12-15,
 * `tools/migrate_tv_media_phone_free.js --only shop_items`): сервер АЙНИ файлни `tv_shop/<телефон>/<ном>` дан
 * `tv_shop_u/<uid>/<ном>` га нусхалаб, URL'ни алмаштирди — бу расм АЛМАШИШИ ЭМАС, қайта модерацияга туширилмайди
 * (акс ҳолда ҚЎЛДА режимда барча фаол эълонлар бозордан чиқарди, авто режимда expired эълон ўзи active бўларди).
 * Шартлар (ҳаммаси): `mediaRelocatedAt` — ЯНГИ Timestamp (фақат сервер ёзади — rules патчи PROPOSED:
 * `tvShopModerationKeys`га қўшилади); `photoUrls` узунлиги ва тартиби бир хил, ўзгарган ҳар элемент ва `photoUrl` —
 * айни номнинг бошқа илдизда кўриниши (`isMediaRelocationPair`, орқага қайтариш ҳам); бошқа контент майдонлари ўзгармаган.
 * @param {object} before
 * @param {object} after
 * @return {boolean}
 */
function shopItemMediaRelocated(before, after) {
  const { isMediaRelocationPair, TV_SHOP_UID_ROOT } = require('./tv_clip_media_path');
  const b = before || {};
  const a = after || {};
  const m = a.mediaRelocatedAt;
  if (!m || typeof m.toMillis !== 'function') return false;
  const pm = b.mediaRelocatedAt;
  if (pm && typeof pm.toMillis === 'function' && pm.toMillis() === m.toMillis()) return false;
  const others = CONTENT_FIELDS.filter((k) => k !== 'photoUrl' && !PHOTO_LIST_FIELDS.includes(k));
  if (others.some((k) => stableStringify(b[k]) !== stableStringify(a[k]))) return false;
  const pair = (x, y) => x === y || isMediaRelocationPair(x, y, 'tv_shop', TV_SHOP_UID_ROOT);
  let changed = 0;
  // photoUrls ва (Тилла бозори) 320/1600 px рўйхатлари — ҳар бири ўша узунликда, жуфтма-жуфт кўчирилган.
  for (const f of PHOTO_LIST_FIELDS) {
    const bl = Array.isArray(b[f]) ? b[f] : null;
    const al = Array.isArray(a[f]) ? a[f] : null;
    if (!bl !== !al) return false;
    if (!bl) continue;
    if (bl.length !== al.length) return false;
    for (let i = 0; i < bl.length; i += 1) {
      if (!pair(bl[i], al[i])) return false;
      if (bl[i] !== al[i]) changed += 1;
    }
  }
  if (b.photoUrl !== a.photoUrl) {
    if (typeof b.photoUrl !== 'string' || typeof a.photoUrl !== 'string' || !pair(b.photoUrl, a.photoUrl)) return false;
    changed += 1;
  }
  return changed > 0;
}

/** Янги ҳужжат: `active`/`pending`/статуссиз → `pending` (submittedAt билан). Бошқа ҳолат (масалан, `deleted`) — тегилмайди. */
function nextStatusOnCreate(data) {
  const d = data || {};
  if (d.submittedAt) return null; // аллақачон ишланган
  const st = d.status === undefined ? 'active' : d.status;
  return st === 'active' || st === 'pending' ? 'pending' : null;
}

/** `now`дан 30 кун кейинги сана. */
function expiryDate(nowMs) {
  return new Date((nowMs == null ? Date.now() : nowMs) + EXPIRY_DAYS * DAY_MS);
}

/**
 * Триггер режаси (тоза): `{ kind }` ёки null.
 *   create_pending — янги ҳужжат модерацияга;
 *   edit_pending   — эга active/expired ҳужжат контентини ўзгартирди;
 *   activate_stamp — ҳужжат `active`га ўтди, лекин яроқли `expiresAt` йўқ.
 */
function planShopItemWrite(before, after, nowMs) {
  if (!after) return null;
  if (!before) {
    // `ownerPhone`сиз ҳужжат — мижоз яратмаган (масалан, `tv_social_publish` merge'и) — тегилмайди.
    if (!digitsOf(after.ownerPhone)) return null;
    return nextStatusOnCreate(after) ? { kind: 'create_pending' } : null;
  }
  // Расмлари 3 ойдан кейин ўчирилган эълон (эга 2026-12-07): расмсиз таҳрир уни қайта очмайди (expired қолади);
  // сервернинг ўз тозалаш ёзуви ҳам шу ерда тўхтайди. Расм қўшилгач — одатдаги қайта юбориш.
  if (after.status === 'expired' && needsPhotosToReopen('tv_shop_items', after)) return null;
  if (before.status === after.status
      && EDIT_RESUBMIT_STATUSES.includes(after.status)
      && contentChanged(before, after)
      && !tsChanged(before.moderatedAt, after.moderatedAt)
      && !shopItemMediaRelocated(before, after)) { // сервер расмни телефонсиз папкага кўчирди (эга 2026-12-15)
    return { kind: 'edit_pending', fromStatus: after.status };
  }
  if (after.status === 'active' && before.status !== 'active') {
    const exp = millisOf(after.expiresAt);
    if (exp == null || exp <= nowMs) return { kind: 'activate_stamp' };
  }
  // Эга `renewMarketListing` орқали expired → pending қилди. Фақат авто-тасдиқ ёқилганда ишланади (ўчиқ — ёзув йўқ).
  if (before.status === 'expired' && after.status === 'pending' && after.moderationReason === 'renew') {
    return { kind: 'renew_pending' };
  }
  // Архивдан қайтариш (D8, эга 2026-12-18): `archived → pending` (эга ёзуви ёки `renewMarketListing`) — қайта модерация.
  if (before.status === 'archived' && after.status === 'pending') return { kind: 'unarchive_pending' };
  return null;
}

/** Тилла текшируви ишлайдиган режалар (activate_stamp — сервер/админ ўтиши, текширилмайди). */
const GOLD_PLANS = Object.freeze(['create_pending', 'edit_pending', 'renew_pending', 'unarchive_pending']);
const UNARCHIVE_REASON = 'unarchive';
const GOLD_CACHE_TTL_MS = 60 * 1000;

/**
 * Тилла эълонини сервер рад этиш патчи (тоза). [code] — диагностика (`rejectCode`), [reason] — эга тилидаги матн.
 * `submittedAt` — фақат яратилишда (модерация навбатига тушмаган эълон ҳам «юборилган» вақтини олсин).
 */
function buildGoldRejectPatch({ code, reason, fv, withSubmitted }) {
  return {
    status: 'rejected',
    rejectReason: reason,
    rejectCode: code,
    rejectedAt: fv.ts(),
    moderatedAt: fv.ts(),
    moderatedBy: AUTO_ACTOR,
    moderationReason: 'auto_invalid',
    ...(withSubmitted ? { submittedAt: fv.ts() } : {}),
  };
}

// ── Авто-тасдиқ (эга 2026-11-19): `settings/app.shopItemAutoApprove` ──
// true → эга эълони модерациясиз `active` (create / expired таҳрири / renew); active таҳрири — active қолади.
// Йўқ/false/бошқа тур → аввалги қўлда модерация. `marketAutoApprove` (ads cheap_product) — БОШҚА калит, тегилмайди.
// Калитни админ `adminSetModerationMode` (mode `shopItem`, audit) орқали ёзади (2026-11-28, аудит C-1).
const AUTO_APPROVE_KEY = 'shopItemAutoApprove';
const AUTO_APPROVE_TTL_MS = 60 * 1000;
const AUTO_ACTOR = 'auto';
/** attachMarketModeration ичида яратилади; тест (эмулятор) калитни ўзгартиргач `resetAutoApproveCache()`. */
let autoApproveCache = null;
function resetAutoApproveCache() {
  if (autoApproveCache) autoApproveCache.reset();
}
/** Тилла бозори кешлари (таксономия таърифи, `server_config/gold_market`); тест калитни ўзгартиргач чақиради. */
let goldDefCache = null;
let goldConfigCache = null;
function resetGoldCaches() {
  if (goldDefCache) goldDefCache.reset();
  if (goldConfigCache) goldConfigCache.reset();
}

/** Созламалар ҳужжатидан қиймат (тоза): фақат аниқ `true` ёқади. Ягона қоида — moderation_modes.js (`shopItem`). */
function shopItemAutoApproveOf(settings) {
  return moderationModes.isModeAuto(settings, 'shopItem');
}

/**
 * Авто-тасдиқ патчи (тоза): `buildModerationPatch` approve билан БИР ХИЛ майдонлар (status active, moderatedAt,
 * expiresAt +30 кун, эски муддат белгилари олинади) + submittedAt + moderationReason 'auto'; moderatedBy = 'auto'.
 */
function buildAutoApprovePatch({ nowMs, fv }) {
  return {
    ...buildModerationPatch('tv_shop_items', 'approve', { cur: {}, actor: AUTO_ACTOR, reason: null, nowMs, fv }),
    submittedAt: fv.ts(),
    moderationReason: 'auto',
  };
}

/** Оддий TTL кеш (тоза; `now` — тест учун). Хато бўлса кешланмайди. */
function createTtlCache(loader, ttlMs, now = () => Date.now()) {
  let value;
  let at = -Infinity;
  return {
    async get() {
      const t = now();
      if (t - at < ttlMs) return value;
      value = await loader();
      at = t;
      return value;
    },
    reset() { at = -Infinity; value = undefined; },
  };
}

/** Рад этиш сабаби: 1..300 белги, акс ҳолда null. */
function normalizeReason(v) {
  if (typeof v !== 'string') return null;
  const s = v.trim();
  return s.length >= 1 && s.length <= REASON_MAX ? s : null;
}

/**
 * Модерация патчи (тоза). `fv` — { ts(), del(), at(ms) } фабрикаси (тестда оддий қийматлар).
 */
function buildModerationPatch(collection, decision, { cur, actor, reason, nowMs, fv }) {
  const c = cur || {};
  const base = { moderatedAt: fv.ts(), moderatedBy: actor };
  if (decision === 'approve') {
    const p = { ...base, status: 'active', rejectReason: fv.del() };
    if (collection === 'tv_shop_items') {
      Object.assign(p, {
        expiresAt: fv.at(expiryDate(nowMs).getTime()),
        expiryWarnedAt: fv.del(), expiryWarnedFor: fv.del(), expiresAtPrev: fv.del(), expiredAt: fv.del(),
        rejectCode: fv.del(), // сервер рад этиш коди (Тилла бозори, 2026-12-18) — тасдиқланса олинади
      });
    } else if (collection === 'wholesale_products') {
      Object.assign(p, { publishedAt: fv.ts(), updatedAt: fv.ts() });
    } else if (collection === 'realty_listings') {
      // Пуллик даража (РЕКЛАМА/СРОЧНО) муддати узунроқ бўлса — объект умри шу (эга қарори 2026-10-02).
      let expMs = expiryDate(nowMs).getTime();
      const tierUntil = millisOf(c.tierUntil);
      if (c.tier && c.tier !== 'plain' && tierUntil && tierUntil > expMs) expMs = tierUntil;
      Object.assign(p, {
        expiresAt: fv.at(expMs), expiryWarnedAt: fv.del(), expiresAtPrev: fv.del(), expiredAt: fv.del(), updatedAt: fv.ts(),
      });
    } else if (collection === 'ads') {
      Object.assign(p, {
        publishedAt: fv.ts(), expiresAt: fv.at(expiryDate(nowMs).getTime()), adminRejected: false,
        expiryWarnedAt: fv.del(), expiryWarnedFor: fv.del(), updatedAt: fv.ts(),
      });
    }
    return p;
  }
  // reject | block (block — фақат тилла эълони, `planAdminModeration` текширади). Сабаб иккаласида ҳам `rejectReason`.
  const status = decision === 'block' ? BLOCK_STATUS : REJECT_STATUS[collection];
  const p = { ...base, status, rejectReason: reason, rejectedAt: fv.ts() };
  // Сервер авто-рад коди (Тилла бозори) админ қароридан кейин қолмайди (approve'даги каби).
  if (collection === 'tv_shop_items') p.rejectCode = fv.del();
  if (collection !== 'tv_shop_items') {
    p.adminNote = reason; // мавжуд UI шу майдонни кўрсатади
    p.updatedAt = fv.ts();
  }
  if (collection === 'ads') p.adminRejected = true;
  return p;
}

/**
 * Муддат супуриш режаси (тоза): `{ patch, notify }`. `expiresAt <= cutoff` бўлган ҲАР ҳужжат учун патч
 * қайтарилади (aks holda sahifalash to'xtab qolardi): `active` → `expired`; бошқалари — фақат `expiresAt` олинади.
 */
function planExpiry(collection, data, fv, nowMs = Date.now()) {
  const d = data || {};
  const keep = { expiresAt: fv.del(), expiresAtPrev: d.expiresAt == null ? null : d.expiresAt };
  if (d.status === 'active') {
    const patch = { ...keep, status: 'expired', expiredAt: fv.ts() };
    if (collection === 'realty_listings') patch.updatedAt = fv.ts();
    // Аралаш эълони (эга 2026-12-07): 3 ой ичида қайта очилмаса расмлари ўчади — муддат шу ерда (expired_photo_purge.js).
    if (photoPurge.photoPurgeEligible(collection, d)) patch[photoPurge.DUE] = fv.at(photoPurge.dueAtMs(nowMs));
    return { patch, notify: true };
  }
  return { patch: keep, notify: false };
}

/** Огоҳлантириш керакми (тоза): active, муддат (now, now+24h] ичида, шу муддат учун ҳали огоҳлантирилмаган. */
function needsExpiryWarning(data, nowMs) {
  const d = data || {};
  if (d.status !== 'active') return false;
  const exp = millisOf(d.expiresAt);
  if (exp == null || exp <= nowMs || exp > nowMs + DAY_MS) return false;
  return millisOf(d.expiryWarnedFor) !== exp;
}

// ── «Админ тузатиб тасдиқлайди» (эга 2026-11-15) ──
// Рад этилган tv_shop_items сотувчи томонидан қайта юборилмайди; админ модерация экранида тузатиб тасдиқлайди.
// Фақат tv_shop_items (ads/wholesale/realty — ҳозирча йўқ, EDITS_NOT_SUPPORTED). Расм фақат олиб ташланади.
const EDIT_COLLECTIONS = Object.freeze(['tv_shop_items']);
const EDITABLE_FIELDS = Object.freeze(['title', 'description', 'price', 'priceUnit', 'category', 'attrs', 'imported', 'photoUrls']);
/** approve қайси ҳолатлардан мумкин (рад этилганни тузатиб тасдиқлаш — фақат tv_shop_items). */
const APPROVE_FROM = Object.freeze({
  tv_shop_items: ['pending', 'rejected'],
  wholesale_products: ['pending'],
  realty_listings: ['pending'],
  ads: ['pending'],
});

// ── Тилла бозори (эга 2026-12-18, round 2): админ фаол эълонни бозордан олади / блоклайди ──
/** Админ қарорлари. `block` — фақат тилла эълони (tv_shop_items, market 'gold'). */
const ADMIN_DECISIONS = Object.freeze(['approve', 'reject', 'block']);
const BLOCK_STATUS = 'blocked';
/** Тилла эълонини рад этиш мумкин бўлган ҳолатлар (фаол эълонни бозордан олиш ҳам). */
const GOLD_REJECT_FROM = Object.freeze(['pending', 'active']);
/** Тилла эълонини блоклаш мумкин бўлган ҳолатлар (`deleted`дан эмас; `blocked` — ўзгаришсиз). */
const GOLD_BLOCK_FROM = Object.freeze(['pending', 'active', 'rejected', 'expired', 'archived', 'sold']);

/**
 * Админ модерация ўтиши (тоза). [cur] — жорий ҳужжат (транзакция ичида ўқилган).
 *   → {error: {status, code}}                     — рухсат йўқ (HttpsError'га айланади);
 *   → {noop: true, nextStatus}                     — тилла эълони аллақачон мақсад ҳолатида (ёзув/аудит/хабар йўқ);
 *   → {noop: false, nextStatus, notifyKey, dataType} — ёзилади.
 * Тилла бўлмаган ҳужжатлар — аввалгидек: approve APPROVE_FROM'дан, reject фақат pending'дан, block йўқ.
 */
function planAdminModeration(collection, decision, cur) {
  const c = cur || {};
  const st = String(c.status || '');
  const notPending = { error: { status: 'failed-precondition', code: 'LISTING_NOT_PENDING' } };
  const goldItem = collection === 'tv_shop_items' && gold.isGold(c);
  if (decision === 'approve') {
    if (!(APPROVE_FROM[collection] || []).includes(st)) return notPending;
    return { noop: false, nextStatus: 'active', notifyKey: 'listing_approved', dataType: 'listing_approved' };
  }
  if (decision === 'block') {
    if (!goldItem) return { error: { status: 'failed-precondition', code: 'DECISION_NOT_SUPPORTED' } };
    if (st === BLOCK_STATUS) return { noop: true, nextStatus: BLOCK_STATUS };
    if (!GOLD_BLOCK_FROM.includes(st)) return notPending;
    return { noop: false, nextStatus: BLOCK_STATUS, notifyKey: 'listing_blocked', dataType: 'listing_blocked' };
  }
  if (decision !== 'reject') return { error: { status: 'invalid-argument', code: 'DECISION_INVALID' } };
  const next = REJECT_STATUS[collection];
  if (goldItem) {
    if (st === next) return { noop: true, nextStatus: next };
    if (!GOLD_REJECT_FROM.includes(st)) return notPending;
    return {
      noop: false, nextStatus: next, dataType: 'listing_rejected',
      notifyKey: st === 'active' ? 'listing_removed' : 'listing_rejected',
    };
  }
  if (st !== 'pending') return notPending;
  return { noop: false, nextStatus: next, notifyKey: 'listing_rejected', dataType: 'listing_rejected' };
}

const AUDIT_VALUE_MAX = 300;
const ATTRS_MAX = 20;
const ATTR_KEY_MAX = 40;
const ATTR_STR_MAX = 200;

const editsError = (code, field) => Object.assign(new Error(code), { code, field });

function isPlainObj(v) {
  return v != null && typeof v === 'object' && !Array.isArray(v) && Object.getPrototypeOf(v) === Object.prototype;
}

/** Аудит учун қиймат: узун сатрлар 300 белгигача; undefined → null. */
function auditValue(v) {
  if (v === undefined) return null;
  if (typeof v === 'string') return v.length > AUDIT_VALUE_MAX ? `${v.slice(0, AUDIT_VALUE_MAX)}…` : v;
  if (Array.isArray(v)) return v.map(auditValue);
  if (isPlainObj(v)) {
    const o = {};
    Object.keys(v).forEach((k) => { o[k] = auditValue(v[k]); });
    return o;
  }
  return v;
}

/**
 * Админ таҳрирларини текшириш (тоза). Хато — `Error` (`code`: INVALID_EDITS | EDITS_NOT_SUPPORTED, `field`).
 * Қайтаради `{ patch, changes }`: patch — Firestore'га ёзиладиган майдонлар (фақат ҳақиқатан ўзгарганлари),
 * changes — `[{ field, before, after }]` (аудит учун, қисқартирилган).
 * `priceUnits` — market_taxonomy.PRICE_UNITS (rules билан бир хил рўйхат).
 */
function validateListingEdits(collection, edits, cur, priceUnits) {
  if (edits === undefined || edits === null) return { patch: {}, changes: [] };
  if (!EDIT_COLLECTIONS.includes(collection)) throw editsError('EDITS_NOT_SUPPORTED');
  if (!isPlainObj(edits)) throw editsError('INVALID_EDITS');
  const c = cur || {};
  const out = {};
  for (const k of Object.keys(edits)) {
    if (!EDITABLE_FIELDS.includes(k)) throw editsError('INVALID_EDITS', k);
    const v = edits[k];
    switch (k) {
      case 'title': {
        if (typeof v !== 'string') throw editsError('INVALID_EDITS', k);
        const s = v.trim();
        if (s.length < 1 || s.length > 200) throw editsError('INVALID_EDITS', k);
        out.title = s;
        break;
      }
      case 'description': {
        if (typeof v !== 'string') throw editsError('INVALID_EDITS', k);
        const s = v.trim();
        if (s.length > 2000) throw editsError('INVALID_EDITS', k);
        out.description = s;
        break;
      }
      case 'price':
        if (!Number.isSafeInteger(v) || v < 0 || v > 999999999) throw editsError('INVALID_EDITS', k);
        out.price = v;
        break;
      case 'priceUnit':
        if (typeof v !== 'string' || !priceUnits.includes(v)) throw editsError('INVALID_EDITS', k);
        out.priceUnit = v;
        break;
      case 'category': {
        if (typeof v !== 'string') throw editsError('INVALID_EDITS', k);
        const s = v.trim();
        // rules: category фақат market билан (tvShopItemShapeOk).
        if (s.length < 1 || s.length > 40 || !c.market) throw editsError('INVALID_EDITS', k);
        out.category = s;
        break;
      }
      case 'attrs': {
        if (!isPlainObj(v)) throw editsError('INVALID_EDITS', k);
        const keys = Object.keys(v);
        if (keys.length > ATTRS_MAX) throw editsError('INVALID_EDITS', k);
        for (const ak of keys) {
          const av = v[ak];
          const okVal = (typeof av === 'string' && av.length <= ATTR_STR_MAX)
            || (typeof av === 'number' && Number.isFinite(av)) || typeof av === 'boolean';
          if (!ak || ak.length > ATTR_KEY_MAX || !okVal) throw editsError('INVALID_EDITS', k);
        }
        out.attrs = v;
        break;
      }
      case 'imported':
        if (typeof v !== 'boolean') throw editsError('INVALID_EDITS', k);
        out.imported = v;
        break;
      case 'photoUrls': {
        // Фақат олиб ташлаш: жорий рўйхатнинг қисм-тўплами, такрорсиз, янги URL йўқ.
        const curList = Array.isArray(c.photoUrls) ? c.photoUrls : [];
        if (!Array.isArray(v) || v.some((u) => typeof u !== 'string' || !curList.includes(u))
            || new Set(v).size !== v.length) {
          throw editsError('INVALID_EDITS', k);
        }
        out.photoUrls = v;
        break;
      }
      default:
        throw editsError('INVALID_EDITS', k);
    }
  }
  const patch = {};
  const changes = [];
  for (const k of Object.keys(out)) {
    if (stableStringify(out[k]) === stableStringify(c[k])) continue; // ўзгармаган — ёзилмайди
    patch[k] = out[k];
    changes.push({ field: k, before: auditValue(c[k]), after: auditValue(out[k]) });
  }
  // Мижоз `photoUrl` = photos.first (tv_shop.dart) — муқова олиб ташланган расмга қолиб кетмасин.
  if (patch.photoUrls) {
    const first = patch.photoUrls.length ? patch.photoUrls[0] : '';
    if ((c.photoUrl || '') !== first) {
      patch.photoUrl = first;
      changes.push({ field: 'photoUrl', before: auditValue(c.photoUrl), after: first });
    }
    // Тилла бозори (2026-12-18): 320 / 1600 px рўйхатлари `photoUrls` тартибида — олиб ташланган расмнинг шу
    // ўлчамлари ҳам олинади (узунлиги мос келмаса — тегилмайди, хариталаб бўлмайди).
    const curUrls = Array.isArray(c.photoUrls) ? c.photoUrls : [];
    for (const k of ['photoThumbs', 'photoZoom']) {
      const list = c[k];
      if (!Array.isArray(list) || list.length !== curUrls.length) continue;
      const next = patch.photoUrls.map((u) => list[curUrls.indexOf(u)]);
      if (stableStringify(next) === stableStringify(list)) continue;
      patch[k] = next;
      changes.push({ field: k, before: auditValue(list), after: auditValue(next) });
    }
  }
  return { patch, changes };
}

function screenOf(collection) {
  if (collection === 'realty_listings') return 'realty_my';
  if (collection === 'ads') return 'my_ads';
  return 'news';
}

// ───────────────────────── Firebase қисми ─────────────────────────

function attachMarketModeration(exportsObj, deps) {
  const { functions, db, admin, requireCallerRoles, notifyUserInApp } = deps;
  const HttpsError = functions.https.HttpsError;
  const FV = admin.firestore.FieldValue;
  const fv = {
    ts: () => FV.serverTimestamp(),
    del: () => FV.delete(),
    at: (ms) => admin.firestore.Timestamp.fromMillis(ms),
  };
  const fail = (status, code, extra = {}) => new HttpsError(status, code, { code, ...extra });
  const log = (fields) => console.log(JSON.stringify({ module: MODULE, ...fields }));
  let pvSvc = null;
  const productVideo = () => (pvSvc || (pvSvc = require('./product_video').createProductVideoService({ db, admin })));

  function callerUid(context) {
    if (!context || !context.auth) throw fail('unauthenticated', 'AUTH_REQUIRED');
    const raw = (context.auth.token && context.auth.token.phone_number) || '';
    const uid = canonPhone(raw);
    if (uid.length < 12) throw fail('unauthenticated', 'PHONE_REQUIRED');
    return uid;
  }

  function parseTarget(data) {
    const d = data || {};
    const collection = String(d.collection || '');
    if (!COLLECTIONS.includes(collection)) throw fail('invalid-argument', 'COLLECTION_INVALID');
    const id = typeof d.id === 'string' ? d.id.trim() : '';
    if (!id || id.length > 128 || id.includes('/')) throw fail('invalid-argument', 'ID_INVALID');
    return { collection, id, ref: db.collection(collection).doc(id) };
  }

  /** Эълон эгасининг телефони (хабар учун). realty — ёпиқ `private/detail.ownerId`. */
  async function ownerPhoneOf(collection, ref, data) {
    const d = data || {};
    if (collection === 'tv_shop_items') return canonPhone(d.ownerPhone);
    if (collection === 'wholesale_products') return canonPhone(d.sellerId);
    if (collection === 'ads') return canonPhone(d.ownerId);
    try {
      const priv = await ref.collection('private').doc('detail').get();
      return canonPhone((priv.data() || {}).ownerId);
    } catch (e) {
      return '';
    }
  }

  async function notify(collection, id, phone, key, params, dataType) {
    if (!phone || phone.length < 12) return false;
    try {
      const lang = await langOfPhone(db, phone);
      const { title, body } = renderMessage(key, lang, params);
      await notifyUserInApp({
        userId: phone, title, body, category: 'info', source: 'listing_moderation', dataType,
        screen: screenOf(collection), extraData: { collection, listingId: String(id) },
      });
      return true;
    } catch (e) {
      log({ action: 'notify', collection, listingId: id, result: 'error', errorCode: 'NOTIFY_FAILED', error: String(e.message || e) });
      return false;
    }
  }

  const titleOf = (d) => String((d && d.title) || '').trim().slice(0, 60);

  // Авто-тасдиқ калити: инстансда 60 с кешланади (ҳар ёзувда settings/app ўқилмасин, 37-банд).
  // Ўқиш хатоси — қўлда модерация (хавфсиз йўл) ва кешланмайди.
  async function readAutoApprove() {
    try {
      return shopItemAutoApproveOf((await db.collection('settings').doc('app').get()).data());
    } catch (e) {
      log({ action: 'onShopItemModeration', result: 'error', errorCode: 'AUTO_APPROVE_READ_FAILED', error: String(e.message || e) });
      throw e;
    }
  }
  autoApproveCache = createTtlCache(readAutoApprove, AUTO_APPROVE_TTL_MS);
  const cache = autoApproveCache;
  async function autoApproveOn() {
    try {
      return await cache.get();
    } catch (e) {
      return false;
    }
  }

  // ── Тилла бозори (эга 2026-12-18): таксономия таърифи ва `server_config/gold_market` — 60 с кеш ──
  // Таъриф: жонли `taxonomy/markets` (ягона манба); ўқиш хатоси ёки ҳали `gold` йўқ — v7 файл (ўша мазмун).
  goldDefCache = createTtlCache(async () => {
    const snap = await db.collection('taxonomy').doc('markets').get();
    return gold.goldDefFromTaxonomy(snap.exists ? snap.data() : null);
  }, GOLD_CACHE_TTL_MS);
  goldConfigCache = createTtlCache(async () => {
    const snap = await db.collection(gold.CONFIG_DOC[0]).doc(gold.CONFIG_DOC[1]).get();
    return gold.goldConfigOf(snap.exists ? snap.data() : null);
  }, GOLD_CACHE_TTL_MS);
  const goldDefs = goldDefCache;
  const goldCfgs = goldConfigCache;
  async function goldDefinition() {
    try {
      const live = await goldDefs.get();
      if (live) return { def: live, source: 'taxonomy' };
    } catch (e) {
      log({ action: 'goldDefinition', result: 'error', errorCode: 'GOLD_TAXONOMY_READ_FAILED', error: String(e.message || e) });
    }
    return { def: gold.bundledGoldDef(), source: 'bundled_v7' };
  }
  async function goldConfig() {
    try {
      return await goldCfgs.get();
    } catch (e) {
      // Ўқиб бўлмаса — сукут (тўлов off).
      log({ action: 'goldConfig', result: 'error', errorCode: 'GOLD_CONFIG_READ_FAILED', error: String(e.message || e) });
      return gold.goldConfigOf(null);
    }
  }

  /** Ўша сотувчининг ўша вазнли тилла эълонлари ичида ўша ном (фақат белги; хато — белгисиз давом). */
  async function findGoldDuplicate(itemId, d) {
    const w = d.attrs && d.attrs.weight_mg;
    if (!Number.isSafeInteger(w) || !d.ownerPhone) return null;
    try {
      // Фақат тенглик филтрлари — ягона майдонли индекслар бирлашмаси (композит индекс шарт эмас).
      const snap = await db.collection('tv_shop_items').where('ownerPhone', '==', d.ownerPhone)
        .where('market', '==', gold.GOLD_MARKET).where('attrs.weight_mg', '==', w).limit(20).get();
      return gold.findDuplicateId(itemId, d, snap.docs.map((x) => ({ id: x.id, data: x.data() })));
    } catch (e) {
      log({ action: 'onShopItemModeration', itemId, result: 'error', errorCode: 'GOLD_DUPLICATE_CHECK_FAILED', error: String(e.message || e) });
      return null;
    }
  }

  /**
   * Транзакциядан ОЛДИН (ўқишлар): таъриф, янги эълонми (яратиш ёки бошқа бозордан gold'га ўтиш), созлама,
   * такрор белгиси, рад матни учун эга тили (фақат керак бўлиши мумкин бўлса).
   */
  async function prepareGold(plan, before, after, itemId) {
    const { def, source } = await goldDefinition();
    const newListing = plan.kind === 'create_pending' || (plan.kind === 'edit_pending' && !gold.isGold(before));
    const precheck = gold.validateGoldListing(after, def);
    const g = { def, source, newListing, precheck, cfg: null, dupOf: null, lang: 'uz_Cyrl' };
    if (newListing) {
      g.cfg = await goldConfig();
      // Тўлов хуки (кейинги босқич): фақат ўқилади; off бўлмаса ҳам ҳозир ҳеч нарса блокланмайди.
      if (g.cfg.sellerFeeStage !== 'off') {
        log({ action: 'onShopItemModeration', itemId, result: 'fee_stage_not_implemented', sellerFeeStage: g.cfg.sellerFeeStage });
      }
      if (precheck.ok) g.dupOf = await findGoldDuplicate(itemId, after);
    }
    if (!precheck.ok || newListing) g.lang = await langOfPhone(db, after.ownerPhone);
    return g;
  }

  /**
   * Транзакция ичида: жорий ҳужжат шакли (тоза текширув; кунлик чек йўқ — эга 2026-12-18).
   * → {reject: {code, field, reason}} | {extra: {duplicateOf?}} (такрор белгиси — фақат янги эълонда).
   */
  function goldGate(cur, g) {
    const v = gold.validateGoldListing(cur, g.def);
    if (!v.ok) {
      return { reject: { code: v.code, field: v.field || null, reason: gold.rejectMessage(v.code, g.lang) } };
    }
    return { extra: g.newListing && g.dupOf ? { duplicateOf: g.dupOf } : {} };
  }

  // ── 1. Триггер ──
  exportsObj.onShopItemModeration = functions.runWith(fnCaps.trigger()).firestore
    .document('tv_shop_items/{itemId}')
    .onWrite(async (change, context) => {
      // Маҳсулот видеоси (эга 2026-12-07): маҳсулот ўчирилса (юмшоқ `deleted` ёки қаттиқ) — унинг МАҲСУЛОТ
      // ВИДЕОЛАРИ (`productVideo == true`) ҳам ўчади. Эски (белгисиз) AVAGram клипларига тегилмайди. Фақат ўтишда.
      const wasDeleted = change.before.exists && (change.before.data() || {}).status === 'deleted';
      const nowDeleted = !change.after.exists || (change.after.data() || {}).status === 'deleted';
      if (change.before.exists && nowDeleted && !wasDeleted) {
        await productVideo().deleteProductClips('tv_shop_items', context.params.itemId, 'shop_item_deleted');
      }
      if (!change.after.exists) return null;
      const before = change.before.exists ? (change.before.data() || {}) : null;
      const after = change.after.data() || {};
      const plan = planShopItemWrite(before, after, Date.now());
      // Махфийлик 2-қисм (эга 2026-12-15): эски APK маҳсулотни `ownerUid`сиз яратади — яратилишда бир марта ёзилади.
      // Модерация режаси бор бўлса — ўша транзакциянинг ўзида (иккинчи ёзув йўқ), бўлмаса — алоҳида муҳр.
      let stampUid = '';
      if (!before && deps.privacyOwner && needsOwnerUidStamp(null, after)) {
        if (!plan || plan.kind !== 'create_pending') {
          await deps.privacyOwner.stampOwnerUidOnCreate(change.after);
        } else {
          try {
            stampUid = await deps.ownerUidSvc.uidForPhone(after.ownerPhone);
          } catch (e) {
            log({ action: 'onShopItemModeration', itemId: context.params.itemId, result: 'error', errorCode: 'OWNER_UID_LOOKUP_FAILED' });
          }
        }
      }
      if (!plan) return null;
      const itemId = context.params.itemId;
      const ref = change.after.ref;

      // activate_stamp калитга боғлиқ эмас — settings ўқилмайди.
      const auto = plan.kind === 'activate_stamp' ? false : await autoApproveOn();
      if (plan.kind === 'renew_pending' && !auto) return null; // қўлда режим: renew → pending қолади (аввалгидек)
      // Тилла бозори (эга 2026-12-18): шакл текшируви, такрор белгиси — фақат `market: 'gold'`.
      const g = gold.isGold(after) && GOLD_PLANS.includes(plan.kind) ? await prepareGold(plan, before, after, itemId) : null;
      if (plan.kind === 'edit_pending' && auto && plan.fromStatus === 'active' && !(g && (!g.precheck.ok || g.newListing))) {
        // Авто режим: active эълон таҳрири — active қолади, expiresAt ўзгармайди, ёзув йўқ.
        // (Тилла: нотўғри таҳрир ёки бошқа бозордан ўтиш — транзакцияга: рад / такрор белгиси.)
        log({ action: 'onShopItemModeration', itemId, plan: plan.kind, result: 'auto_keep_active' });
        return null;
      }

      // Админ CF таҳрири (`adminUpdateBusinessProduct`): ўша транзакцияда admin_audit ёзади, `at` == `updatedAt`.
      if (plan.kind === 'edit_pending' && after.updatedBy && tsChanged(before.updatedAt, after.updatedAt)) {
        const audits = await db.collection(ADMIN_AUDIT)
          .where('target', '==', itemId).where('kind', '==', 'business_product_update').get();
        const ua = millisOf(after.updatedAt);
        if (audits.docs.some((a) => millisOf((a.data() || {}).at) === ua)) {
          log({ action: 'onShopItemModeration', itemId, result: 'skip_admin_edit' });
          return null;
        }
      }

      let goldReject = null;
      const outcome = await db.runTransaction(async (t) => {
        goldReject = null;
        const snap = await t.get(ref);
        if (!snap.exists) return 'gone';
        const cur = snap.data() || {};
        // Тилла: жорий ҳужжат шакли текширилади. Рад — ягона ёзув (статус ўзгаради → кейинги триггерда режа йўқ,
        // цикл йўқ).
        const gate = (withSubmitted, extraPatch = {}) => {
          if (!g || !gold.isGold(cur)) return { extra: {} };
          const r = goldGate(cur, g);
          if (r.reject) {
            goldReject = r.reject;
            t.update(ref, { ...buildGoldRejectPatch({ code: r.reject.code, reason: r.reject.reason, fv, withSubmitted }), ...extraPatch });
          }
          return r;
        };
        if (plan.kind === 'create_pending') {
          const stamp = stampUid && !cur.ownerUid && phone12(cur.ownerPhone) === phone12(after.ownerPhone)
            ? { ownerUid: stampUid } : {};
          if (!nextStatusOnCreate(cur)) {
            if (!stamp.ownerUid) return 'noop';
            t.update(ref, stamp);
            return 'noop_owner_uid';
          }
          const gr = gate(true, stamp);
          if (gr.reject) return 'gold_rejected';
          if (auto) {
            t.update(ref, { ...buildAutoApprovePatch({ nowMs: Date.now(), fv }), ...stamp, ...gr.extra });
            return 'auto_active';
          }
          t.update(ref, { status: 'pending', submittedAt: fv.ts(), moderationReason: 'new', ...stamp, ...gr.extra });
          return 'pending';
        }
        if (plan.kind === 'edit_pending') {
          // Орада модерация бўлмаган ва ҳолат ўзгармаган бўлса (кейинги ёзув таҳрирни «яшира» олмасин).
          if (cur.status !== plan.fromStatus || tsChanged(cur.moderatedAt, after.moderatedAt)) return 'noop';
          const gr = gate(false);
          if (gr.reject) return 'gold_rejected';
          if (auto) {
            // expired шу ерга етади (active — юқорида; тилла: бошқа бозордан ўтган эълон ҳам): тасдиқ, янги 30 кун.
            t.update(ref, { ...buildAutoApprovePatch({ nowMs: Date.now(), fv }), ...gr.extra });
            return 'auto_active';
          }
          t.update(ref, {
            status: 'pending', submittedAt: fv.ts(), moderationReason: 'owner_edit', rejectReason: fv.del(), ...gr.extra,
          });
          return 'pending';
        }
        if (plan.kind === 'renew_pending') {
          // Орада админ тасдиқлаган/рад этган бўлса — тегилмайди.
          if (cur.status !== 'pending' || cur.moderationReason !== 'renew' || tsChanged(cur.moderatedAt, after.moderatedAt)) return 'noop';
          if (gate(false).reject) return 'gold_rejected';
          t.update(ref, buildAutoApprovePatch({ nowMs: Date.now(), fv }));
          return 'auto_active';
        }
        if (plan.kind === 'unarchive_pending') {
          // Архивдан қайтариш (D8): орада админ ёки бошқа ёзув ҳолатни ўзгартирган бўлса — тегилмайди.
          if (cur.status !== 'pending' || tsChanged(cur.moderatedAt, after.moderatedAt)) return 'noop';
          if (gate(false).reject) return 'gold_rejected';
          if (auto) {
            t.update(ref, buildAutoApprovePatch({ nowMs: Date.now(), fv }));
            return 'auto_active';
          }
          // `renewMarketListing` аллақачон белгилаган — ёзув йўқ (идемпотент); эга ўзи ёзган бўлса — навбат белгиси.
          if (cur.moderationReason === UNARCHIVE_REASON && cur.submittedAt) return 'noop';
          t.update(ref, { submittedAt: fv.ts(), moderationReason: UNARCHIVE_REASON, rejectReason: fv.del() });
          return 'pending';
        }
        // activate_stamp
        const exp = millisOf(cur.expiresAt);
        if (cur.status !== 'active' || (exp != null && exp > Date.now())) return 'noop';
        t.update(ref, {
          expiresAt: fv.at(expiryDate(Date.now()).getTime()),
          expiryWarnedAt: fv.del(), expiryWarnedFor: fv.del(), expiresAtPrev: fv.del(),
        });
        return 'stamped';
      });
      if (outcome === 'gold_rejected' && goldReject) {
        log({
          action: 'onShopItemModeration', itemId, plan: plan.kind, auto, result: outcome, market: gold.GOLD_MARKET,
          errorCode: goldReject.code, field: goldReject.field || null, taxonomySource: g.source,
        });
        await notify('tv_shop_items', itemId, canonPhone(after.ownerPhone), 'listing_rejected',
          { title: titleOf(after), reason: goldReject.reason }, 'listing_rejected');
        return null;
      }
      log({
        action: 'onShopItemModeration', itemId, plan: plan.kind, auto, result: outcome,
        ...(g ? { market: gold.GOLD_MARKET, taxonomySource: g.source, duplicateOf: g.dupOf || null } : {}),
      });
      return null;
    });

  // ── 2. Админ модерацияси ──
  exportsObj.adminModerateListing = functions.https.onCall(async (data, context) => {
    const started = Date.now();
    const actor = await requireCallerRoles(context, ADMIN_ROLES, 'Admin role required');
    const { collection, id, ref } = parseTarget(data);
    const decision = String((data && data.decision) || '');
    if (!ADMIN_DECISIONS.includes(decision)) throw fail('invalid-argument', 'DECISION_INVALID');
    // block — фақат тилла эълони (бозор транзакцияда текширилади).
    if (decision === 'block' && collection !== 'tv_shop_items') throw fail('invalid-argument', 'DECISION_NOT_SUPPORTED');
    let reason = null;
    if (decision !== 'approve') {
      reason = normalizeReason(data && data.reason);
      if (!reason) throw fail('invalid-argument', 'REASON_REQUIRED');
    }
    // «Админ тузатиб тасдиқлайди»: ихтиёрий `edits` фақат approve билан.
    const rawEdits = data ? data.edits : undefined;
    const hasEdits = rawEdits !== undefined && rawEdits !== null;
    if (hasEdits && decision !== 'approve') throw fail('invalid-argument', 'EDITS_REQUIRE_APPROVE');
    if (hasEdits && !EDIT_COLLECTIONS.includes(collection)) throw fail('invalid-argument', 'EDITS_NOT_SUPPORTED');
    if (hasEdits) {
      // Шакл (калитлар/турлар) — ҳужжатсиз олдиндан; photoUrls/category жорий ҳужжатга қарши транзакцияда.
      try {
        validateListingEdits(collection, rawEdits, { market: 'x', photoUrls: Array.isArray(rawEdits.photoUrls) ? rawEdits.photoUrls : [] }, PRICE_UNITS);
      } catch (e) {
        log({ action: 'adminModerateListing', collection, listingId: id, userId: actor, decision, result: 'error', errorCode: e.code || 'INVALID_EDITS', field: e.field || null });
        throw fail('invalid-argument', e.code || 'INVALID_EDITS', { field: e.field || null });
      }
    }
    let result;
    // S2 (эга 2026-12-15): эълонда (оммавий) — админ тахаллуси; admin_audit'да ҳақиқий рақам.
    const actorPublic = deps.actorAlias ? await deps.actorAlias.aliasOf(actor) : actor;
    // Тилла бозори (2026-12-18): нотўғри шаклдаги тилла эълони тасдиқланмайди (pending'да эга ўзгартирган бўлиши мумкин).
    const goldDefForApprove = collection === 'tv_shop_items' && decision === 'approve' ? (await goldDefinition()).def : null;
    try {
      result = await db.runTransaction(async (t) => {
        const snap = await t.get(ref);
        if (!snap.exists) throw fail('not-found', 'LISTING_NOT_FOUND');
        const cur = snap.data() || {};
        if (collection === 'ads' && cur.type !== 'cheap_product') throw fail('invalid-argument', 'COLLECTION_INVALID');
        const plan = planAdminModeration(collection, decision, cur);
        if (plan.error) throw fail(plan.error.status, plan.error.code, { status: String(cur.status || '') });
        // Тилла: аллақачон мақсад ҳолатида (такрор чақирув / икки админ бир вақтда) — ёзув, аудит, хабар йўқ.
        if (plan.noop) {
          return { noop: true, cur, nextStatus: plan.nextStatus, previousStatus: cur.status, editedFields: [], expiresAt: null };
        }
        let edit = { patch: {}, changes: [] };
        if (hasEdits) {
          try {
            edit = validateListingEdits(collection, rawEdits, cur, PRICE_UNITS);
          } catch (e) {
            throw fail('invalid-argument', e.code || 'INVALID_EDITS', { field: e.field || null });
          }
        }
        if (goldDefForApprove && gold.isGold({ ...cur, ...edit.patch })) {
          const gv = gold.validateGoldListing({ ...cur, ...edit.patch }, goldDefForApprove);
          if (!gv.ok) throw fail('failed-precondition', 'GOLD_LISTING_INVALID', { reason: gv.code, field: gv.field || null });
        }
        // Контент + статус БИТТА ёзувда: статус ўзгаради ва moderatedAt янгиланади — триггер (planShopItemWrite)
        // буни эга таҳрири деб ҳисобламайди (edit_pending фақат статус ўзгармаганда).
        const patch = {
          ...edit.patch,
          ...buildModerationPatch(collection, decision, { cur, actor: actorPublic, reason, nowMs: Date.now(), fv }),
        };
        // Ҳужжатга қўшимча «adminEdited*» майдони ёзилмайди (rules'да ҳимояланмаган бўлар эди) — тарих admin_audit'да.
        t.update(ref, patch);
        t.set(db.collection(ADMIN_AUDIT).doc(), {
          kind: AUDIT_KIND, collection, id, target: id, decision, actor, at: fv.ts(),
          previousStatus: String(cur.status || ''), nextStatus: patch.status, ...(reason ? { reason } : {}),
          ...(edit.changes.length ? { edits: edit.changes, editedFields: edit.changes.map((x) => x.field) } : {}),
        });
        const merged = { ...cur, ...edit.patch };
        return {
          cur: merged, nextStatus: patch.status, previousStatus: cur.status,
          editedFields: edit.changes.map((x) => x.field),
          expiresAt: patch.expiresAt ? millisOf(patch.expiresAt) : null,
          notifyKey: plan.notifyKey, dataType: plan.dataType,
        };
      });
    } catch (e) {
      const code = (e && e.details && e.details.code) || 'INTERNAL';
      log({ action: 'adminModerateListing', collection, listingId: id, userId: actor, decision, result: 'error', errorCode: code, duration: Date.now() - started });
      if (e instanceof HttpsError) throw e;
      throw fail('internal', 'MODERATION_WRITE_FAILED');
    }
    if (result.noop) {
      log({ action: 'adminModerateListing', collection, listingId: id, userId: actor, decision, result: 'noop', status: result.nextStatus, duration: Date.now() - started });
      return { ok: true, collection, id, status: result.nextStatus, changed: false, expiresAt: null, editedFields: [] };
    }
    // ads хабарини `onAdUpdate` юборади (иккинчи push бўлмасин).
    let notified = false;
    if (collection !== 'ads') {
      const phone = await ownerPhoneOf(collection, ref, result.cur);
      notified = await notify(collection, id, phone, result.notifyKey,
        { title: titleOf(result.cur), ...(reason ? { reason } : {}) }, result.dataType);
    }
    log({ action: 'adminModerateListing', collection, listingId: id, userId: actor, decision, result: 'ok', status: result.nextStatus, previousStatus: result.previousStatus, editedFields: result.editedFields, notified, duration: Date.now() - started });
    return { ok: true, collection, id, status: result.nextStatus, changed: true, expiresAt: result.expiresAt, editedFields: result.editedFields };
  });

  // ── 3. Эга: янгилаш ──
  async function isOwner(collection, ref, cur, uid) {
    if (collection === 'tv_shop_items') return samePhone(cur.ownerPhone, uid);
    if (collection === 'ads') return samePhone(cur.ownerId, uid);
    // realty: компания калити (`users/{uid}.realtyOwnerKey`) ёки ёпиқ ҳужжатдаги эга рақами.
    const key = String(cur.ownerKey || '');
    if (key) {
      const u = await db.collection('users').doc(uid).get();
      if (String((u.data() || {}).realtyOwnerKey || '') === key) return true;
    }
    const priv = await ref.collection('private').doc('detail').get();
    return samePhone((priv.data() || {}).ownerId, uid);
  }

  /**
   * Кўчмас мулк: муддати ўтган эълонни янгилаш ўрин эгаллайди (S8, аудит 2026-12-07). `expired` эълон банд
   * ўринлар саноғидан чиқарилгач (`realty_guards.countActiveFromDocs`), янгилаш ҳам эълон яратиш
   * (`submitRealtyListing`) каби лимитга бўйсунади — акс ҳолда бепул/пакет лимитидан янгилаш орқали ошиб
   * ўтиш мумкин бўларди. Лимит манбаи ўша: чақирувчининг пакети ёки `settings/app.realtyFreeLimit`.
   * Транзакция ичида (ўқишлар ёзувдан олдин): параллел янгилашда фақат лимитгача ўтади.
   */
  async function assertRealtySlotFree(t, cur, id, uid) {
    const key = String(cur.ownerKey || '');
    if (!key) return;
    const nowMs = Date.now();
    const [userSnap, appSnap, own] = await Promise.all([
      t.get(db.collection('users').doc(uid)),
      t.get(db.collection('settings').doc('app')),
      t.get(db.collection('realty_listings').where('ownerKey', '==', key).limit(realtyGuards.MAX_PRO_OBJECTS + 1)),
    ]);
    const pro = realtyGuards.activeProPlanOf(userSnap.data() || {}, nowMs);
    const limit = pro ? pro.objects : freeLimitFrom(appSnap.data() || {});
    const used = realtyGuards.countActiveFromDocs(own.docs.filter((d) => d.id !== id), nowMs);
    if (used >= limit) {
      log({ action: 'renewMarketListing', collection: 'realty_listings', listingId: id, userId: uid, result: 'error', errorCode: 'REALTY_SLOT_LIMIT', used, limit });
      throw fail('resource-exhausted', 'REALTY_SLOT_LIMIT', { limit, pro: pro !== null });
    }
  }

  exportsObj.renewMarketListing = functions.https.onCall(async (data, context) => {
    const started = Date.now();
    const uid = callerUid(context);
    const { collection, id, ref } = parseTarget(data);
    if (!EXPIRING.includes(collection)) throw fail('invalid-argument', 'COLLECTION_INVALID');
    const pre = await ref.get();
    if (!pre.exists) throw fail('not-found', 'LISTING_NOT_FOUND');
    if (collection === 'ads' && (pre.data() || {}).type !== 'cheap_product') throw fail('invalid-argument', 'COLLECTION_INVALID');
    if (!(await isOwner(collection, ref, pre.data() || {}, uid))) {
      log({ action: 'renewMarketListing', collection, listingId: id, userId: uid, result: 'error', errorCode: 'NOT_OWNER' });
      throw fail('permission-denied', 'NOT_OWNER');
    }
    // F-1 (ega 2026-11-28): eski «Аралаш» e'loni (`ads`) qayta joylashtirilmaydi — mahsulot «＋» orqali.
    if (collection === 'ads' && marketAdRetired.MARKET_ADS_RETIRED) {
      log({ action: 'renewMarketListing', collection, listingId: id, userId: uid, result: 'error', errorCode: marketAdRetired.MARKET_AD_RETIRED });
      throw marketAdRetired.marketAdRetiredError(HttpsError);
    }
    const out = await db.runTransaction(async (t) => {
      const snap = await t.get(ref);
      if (!snap.exists) throw fail('not-found', 'LISTING_NOT_FOUND');
      const cur = snap.data() || {};
      if (cur.status === 'pending') return { changed: false };
      // Тилла бозори (D8, эга 2026-12-18): маҳсулот архивдан қайтарилади — `archived → pending` (қайта модерация).
      const unarchive = collection === 'tv_shop_items' && cur.status === 'archived';
      const renewable = collection === 'ads'
        ? (cur.status === 'inactive' && !!cur.autoExpiredAt && cur.adminRejected !== true)
        : (cur.status === 'expired' || unarchive);
      if (!renewable) throw fail('failed-precondition', 'LISTING_NOT_EXPIRED', { status: String(cur.status || '') });
      // 3 ойдан кейин расмлари ўчирилган эълон (эга 2026-12-07) — аввал расм қўшилади (эга таҳрири орқали).
      if (needsPhotosToReopen(collection, cur)) {
        throw fail('failed-precondition', 'PHOTOS_REQUIRED', { messages: { ...PHOTOS_REQUIRED_MESSAGES } });
      }
      if (collection === 'realty_listings') await assertRealtySlotFree(t, cur, id, uid);
      const patch = collection === 'ads'
        // ads: `onAdUpdate` (`inactive → pending`) кутиш муддатини ўзи ёзади.
        ? { status: 'pending', updatedAt: fv.ts() }
        : { status: 'pending', submittedAt: fv.ts(), moderationReason: unarchive ? UNARCHIVE_REASON : 'renew', renewedAt: fv.ts() };
      if (collection === 'realty_listings') patch.updatedAt = fv.ts();
      t.update(ref, patch);
      return { changed: true, ...(unarchive ? { unarchived: true } : {}) };
    });
    log({ action: 'renewMarketListing', collection, listingId: id, userId: uid, result: 'ok', changed: out.changed, duration: Date.now() - started });
    return { ok: true, status: 'pending', ...out };
  });

  // ── 4. Муддат супуриш ──
  async function commitPage(collection, docs, plans) {
    const batch = db.batch();
    docs.forEach((doc, i) => batch.update(doc.ref, plans[i].patch, { lastUpdateTime: doc.updateTime }));
    try {
      await batch.commit();
      return docs.map(() => true);
    } catch (e) {
      // Орада ўзгарган ҳужжат(лар) бор — ҳар бирини транзакцияда қайта текшириб ёзамиз.
      log({ action: 'marketListingsExpirySweep', collection, result: 'batch_retry', error: String(e.message || e) });
      const done = [];
      for (let i = 0; i < docs.length; i += 1) {
        try {
          done.push(await db.runTransaction(async (t) => {
            const s = await t.get(docs[i].ref);
            if (!s.exists) return false;
            const cur = s.data() || {};
            const exp = millisOf(cur.expiresAt);
            if (exp == null || exp > millisOf(docs[i].data().expiresAt)) return false;
            const plan = planExpiry(collection, cur, fv);
            t.update(docs[i].ref, plan.patch);
            plans[i] = plan;
            return true;
          }));
        } catch (e2) {
          done.push(false);
        }
      }
      return done;
    }
  }

  async function sweepCollection(collection, cutoffMs) {
    const stats = { expired: 0, stripped: 0, notified: 0 };
    const cutoff = admin.firestore.Timestamp.fromMillis(cutoffMs);
    for (let round = 0; round < MAX_ROUNDS; round += 1) {
      const snap = await db.collection(collection)
        .where('expiresAt', '<=', cutoff).orderBy('expiresAt').limit(PAGE).get();
      if (snap.empty) break;
      const plans = snap.docs.map((doc) => planExpiry(collection, doc.data(), fv));
      const done = await commitPage(collection, snap.docs, plans);
      for (let i = 0; i < snap.docs.length; i += 1) {
        if (!done[i]) continue;
        if (!plans[i].notify) { stats.stripped += 1; continue; }
        stats.expired += 1;
        const d = snap.docs[i].data();
        const phone = await ownerPhoneOf(collection, snap.docs[i].ref, d);
        if (await notify(collection, snap.docs[i].id, phone, 'listing_expired', { title: titleOf(d) }, 'listing_expired')) {
          stats.notified += 1;
        }
      }
      if (snap.size < PAGE) break;
    }
    return stats;
  }

  // Аралаш эълони расмлари 3 ойдан кейин (эга 2026-12-07; expired_photo_purge.js). Тестда `deps.deleteStorageObject`.
  const expiredPhotos = photoPurge.createExpiredPhotoPurge({
    db, admin, canon: deps.canonicalUid, buckets: shopPurge.projectBuckets(admin),
    deleteObject: deps.deleteStorageObject || shopPurge.realDeleteObject(admin),
  });

  async function runExpirySweep(nowMs = Date.now()) {
    const out = {};
    out.tv_shop_items = await sweepCollection('tv_shop_items', nowMs);
    // realty: эски `realtyExpirySweep` (00:20) ўчирмасин — 15 дақиқа олдиндан.
    out.realty_listings = await sweepCollection('realty_listings', nowMs + REALTY_DELETE_GUARD_MS);
    // Расм тозалаш — муддат супуришидан КЕЙИН ва алоҳида: хатоси муддат ўтказишни тўхтатмайди.
    try {
      out.photoPurge = await expiredPhotos.runPhotoPurgeSweep();
    } catch (e) {
      log({ action: 'marketListingsExpirySweep', result: 'error', errorCode: 'PHOTO_PURGE_SWEEP_FAILED', error: String(e.message || e) });
    }
    return out;
  }

  exportsObj.marketListingsExpirySweep = functions
    .runWith(fnCaps.scheduler({ timeoutSeconds: 540 }))
    .pubsub.schedule('10 * * * *')
    .timeZone('Asia/Tashkent')
    .onRun(async () => {
      const started = Date.now();
      const stats = await runExpirySweep(started);
      log({ action: 'marketListingsExpirySweep', result: 'ok', stats, duration: Date.now() - started });
      return null;
    });

  // ── 5. Огоҳлантириш (realty — мавжуд `realtyExpiryWarning`, `expiryWarnedAt`; бу ерда йўқ) ──
  async function warnQuery(collection, query, nowMs) {
    let sent = 0;
    let last = null;
    for (let round = 0; round < MAX_ROUNDS; round += 1) {
      let q = query.orderBy('expiresAt').limit(PAGE);
      if (last) q = q.startAfter(last);
      const snap = await q.get();
      if (snap.empty) break;
      for (const doc of snap.docs) {
        const d = doc.data() || {};
        if (collection === 'ads' && d.type !== 'cheap_product') continue;
        if (!needsExpiryWarning(d, nowMs)) continue;
        try {
          // Аввал белги (транзакция) — қайта ишга тушса иккинчи хабар кетмасин.
          const claimed = await db.runTransaction(async (t) => {
            const s = await t.get(doc.ref);
            if (!s.exists || !needsExpiryWarning(s.data(), nowMs)) return false;
            t.update(doc.ref, { expiryWarnedAt: fv.ts(), expiryWarnedFor: s.data().expiresAt });
            return true;
          });
          if (!claimed) continue;
          const phone = await ownerPhoneOf(collection, doc.ref, d);
          if (await notify(collection, doc.id, phone, 'listing_expiry_warning', { title: titleOf(d) }, 'listing_expiry_warning')) sent += 1;
        } catch (e) {
          log({ action: 'marketListingsExpiryWarning', collection, listingId: doc.id, result: 'error', errorCode: 'WARN_FAILED', error: String(e.message || e) });
        }
      }
      last = snap.docs[snap.docs.length - 1];
      if (snap.size < PAGE) break;
    }
    return sent;
  }

  async function runExpiryWarning(nowMs = Date.now()) {
    const from = admin.firestore.Timestamp.fromMillis(nowMs);
    const to = admin.firestore.Timestamp.fromMillis(nowMs + DAY_MS);
    const tv = await warnQuery('tv_shop_items', db.collection('tv_shop_items')
      .where('expiresAt', '>', from).where('expiresAt', '<=', to), nowMs);
    // ads: мавжуд (status, expiresAt) индекси (`expirePendingTrips`); тур хотирада филтрланади.
    const ads = await warnQuery('ads', db.collection('ads').where('status', '==', 'active')
      .where('expiresAt', '>', from).where('expiresAt', '<=', to), nowMs);
    return { tv_shop_items: tv, ads };
  }

  exportsObj.marketListingsExpiryWarning = functions
    .runWith(fnCaps.scheduler({ timeoutSeconds: 540 }))
    .pubsub.schedule('0 10 * * *')
    .timeZone('Asia/Tashkent')
    .onRun(async () => {
      const started = Date.now();
      const sent = await runExpiryWarning(started);
      log({ action: 'marketListingsExpiryWarning', result: 'ok', sent, duration: Date.now() - started });
      return null;
    });

  // Тестлар учун (эмулятор): жадвални кутмасдан ишга тушириш.
  return { runExpirySweep, runExpiryWarning };
}

module.exports = {
  attachMarketModeration,
  contentChanged,
  nextStatusOnCreate,
  expiryDate,
  planShopItemWrite,
  shopItemMediaRelocated,
  shopItemAutoApproveOf,
  buildAutoApprovePatch,
  createTtlCache,
  resetAutoApproveCache,
  resetGoldCaches,
  buildGoldRejectPatch,
  GOLD_PLANS,
  UNARCHIVE_REASON,
  AUTO_APPROVE_KEY,
  AUTO_APPROVE_TTL_MS,
  normalizeReason,
  buildModerationPatch,
  validateListingEdits,
  auditValue,
  EDITABLE_FIELDS,
  EDIT_COLLECTIONS,
  APPROVE_FROM,
  ADMIN_DECISIONS,
  GOLD_REJECT_FROM,
  GOLD_BLOCK_FROM,
  planAdminModeration,
  planExpiry,
  needsPhotosToReopen,
  PHOTOS_REQUIRED_MESSAGES,
  needsExpiryWarning,
  renderMessage,
  samePhone,
  MESSAGES,
  CONTENT_FIELDS,
  EDIT_RESUBMIT_STATUSES,
  REJECT_STATUS,
  COLLECTIONS,
  EXPIRING,
  EXPIRY_DAYS,
  REALTY_DELETE_GUARD_MS,
  AUDIT_KIND,
};
