/**
 * «Тилла бозори» (эга 2026-12-18, D1–D16; майдон шартномаси — .claude/agent_specs/gold_market_B.md) — СОФ қоидалар.
 *
 * Эълонлар — мавжуд `tv_shop_items` (`market: 'gold'`); модерация, муддат, тозалаш — мавжуд модуллар
 * (market_moderation.js, shop_item_purge.js). Бу файлда фақат тиллага хос текширувлар (I/O йўқ, тестланади):
 *   - `validateGoldListing` — ҳужжат шакли: бўлим, attrs (ТАКСОНОМИЯДАН — ягона манба, 7-банд), вазн мажбурий,
 *     сотувчи исми, мўлжал, расм рўйхатлари (1..7, `photoThumbs`/`photoZoom` — `photoUrls` билан бир хил узунлик),
 *     нарх (0 — фақат `priceUnit: 'negotiable'`, мавжуд «Келишилади» кўриниши). Хато → диагностика коди (25-банд).
 *   - Кунлик чек (D9): `server_config/gold_market.dailyListingLimit` (сукут 10) + ҳисоб ҳужжати
 *     `market_daily_caps/{market}_{sha256(телефон)[:24]}_{кун}` (ID'да телефон йўқ). Транзакцияда, ҳужжат ID рўйхати
 *     билан — қайта етказилган триггер иккинчи марта санамайди (21, 22-банд).
 *   - Такрор огоҳлантириш: ўша сотувчи, ўша ном (нормал шакл) + ўша вазн → `duplicateOf` (фақат белги, блок эмас).
 *   - «…сўмдан» (D14): бўлим бўйича энг кам фаол нарх ва сон (`computeCategoryStats`).
 *   - Тўлов хуки (кейинги босқич): `server_config/gold_market.sellerFeeStage` off|internal|pilot|public (сукут off) —
 *     фақат ўқилади ва логга ёзилади, тўлов мантиғи ЙЎҚ.
 */
'use strict';

const crypto = require('crypto');
const path = require('path');
// Тошкент куни `yyyy-mm-dd` — privacy_contact.js кунлик чегараси билан бир хил манба.
const { dayKeyOf } = require('./family_links');

const GOLD_MARKET = 'gold';
const CONFIG_DOC = Object.freeze(['server_config', 'gold_market']);
const CAPS_COLLECTION = 'market_daily_caps';
const STATS_COLLECTION = 'market_stats';
/** «…сўмдан» статистикаси ёзиладиган бозорлар (ҳозир фақат тилла). */
const STATS_MARKETS = Object.freeze([GOLD_MARKET]);
const STATS_VERSION = 1;

/** D9 (эга 2026-12-18): кунига 10 та янги тилла эълони; админ `dailyListingLimit` 1..100 билан ўзгартиради. */
const DEFAULT_DAILY_LIMIT = 10;
const MAX_DAILY_LIMIT = 100;
const FEE_STAGES = Object.freeze(['off', 'internal', 'pilot', 'public']);

const TITLE_MIN = 2;
const TITLE_MAX = 200;
const SELLER_NAME_MAX = 60;
const LANDMARK_MAX = 120;
const PHOTOS_MAX = 7;
const PHOTO_URL_MAX = 1000;
const PRICE_MAX = 999999999;
const DAY_MS = 24 * 60 * 60 * 1000;
const ITEM_ID_RE = /^[a-z][a-z_]{1,29}$/;

/**
 * Занжир узунлиги бўлимга қараб (шартнома): бўйин 30..120 см, билак 14..30 см. Таксономияда битта майдон (14..120) —
 * бўлимга хос чегара шу ерда (таксономия шаклида бўлим бўйича min/max йўқ).
 */
const CHAIN_LEN_RANGE = Object.freeze({ neck_chains: [30, 120], bracelet_chains: [14, 30] });

const has = (o, k) => o != null && Object.prototype.hasOwnProperty.call(o, k);
const isPlain = (v) => v != null && typeof v === 'object' && !Array.isArray(v)
  && (Object.getPrototypeOf(v) === Object.prototype || Object.getPrototypeOf(v) === null);
const str = (v) => (typeof v === 'string' ? v.trim() : '');

function isGold(d) {
  return !!d && d.market === GOLD_MARKET;
}

/** `server_config/gold_market` → {dailyListingLimit, sellerFeeStage}; йўқ/нотўғри — сукут (10, 'off'). */
function goldConfigOf(data) {
  const d = data || {};
  const lim = d.dailyListingLimit;
  return {
    dailyListingLimit: Number.isSafeInteger(lim) && lim >= 1 && lim <= MAX_DAILY_LIMIT ? lim : DEFAULT_DAILY_LIMIT,
    sellerFeeStage: FEE_STAGES.includes(d.sellerFeeStage) ? d.sellerFeeStage : 'off',
  };
}

const fail = (code, field) => ({ ok: false, code, ...(field ? { field } : {}) });

/**
 * attrs'ни таксономия бозори таърифига қарши текширади (тоза). [marketDef] — `taxonomy/markets.markets.<id>` шакли.
 * → {ok:true} | {ok:false, code: GOLD_ATTRS_INVALID|GOLD_ATTR_UNKNOWN|GOLD_ATTR_INVALID|GOLD_ATTR_REQUIRED, field}.
 */
function validateAttrsForMarket(marketDef, category, attrs) {
  const fields = Array.isArray(marketDef && marketDef.fields) ? marketDef.fields : [];
  const applies = (f) => !Array.isArray(f.categories) || f.categories.length === 0 || f.categories.includes(category);
  const a = attrs === undefined ? {} : attrs;
  if (!isPlain(a)) return fail('GOLD_ATTRS_INVALID', 'attrs');
  for (const key of Object.keys(a)) {
    const f = fields.find((x) => x && x.key === key);
    if (!f || !applies(f)) return fail('GOLD_ATTR_UNKNOWN', key);
    const v = a[key];
    if (v === null || v === undefined) return fail('GOLD_ATTR_INVALID', key);
    let ok = false;
    switch (f.type) {
      case 'int':
        ok = Number.isSafeInteger(v) && (!Number.isInteger(f.min) || v >= f.min) && (!Number.isInteger(f.max) || v <= f.max);
        break;
      case 'select':
        ok = typeof v === 'string' && Array.isArray(f.options) && f.options.some((o) => o && o.id === v);
        break;
      case 'text':
        ok = typeof v === 'string' && (!Number.isInteger(f.maxLen) || v.length <= f.maxLen);
        break;
      case 'bool':
        ok = typeof v === 'boolean';
        break;
      case 'date':
        ok = typeof v === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(v);
        break;
      default:
        ok = false;
    }
    if (!ok) return fail('GOLD_ATTR_INVALID', key);
  }
  for (const f of fields) {
    if (f && f.required === true && applies(f) && !has(a, f.key)) return fail('GOLD_ATTR_REQUIRED', f.key);
  }
  return { ok: true };
}

function urlListOk(list, min, max) {
  return Array.isArray(list) && list.length >= min && list.length <= max
    && list.every((u) => typeof u === 'string' && u.trim().length > 0 && u.length <= PHOTO_URL_MAX);
}

/**
 * Тилла эълони шакли (тоза). [goldDef] — таксономиядаги `gold` бозори таърифи (жонли ҳужжат ёки v7 файл).
 * → {ok:true} | {ok:false, code, field?}. Кодлар: GOLD_CATEGORY_INVALID, GOLD_TITLE_INVALID, GOLD_PRICE_INVALID,
 * GOLD_PRICE_UNIT_INVALID, GOLD_PHOTOS_INVALID, GOLD_PHOTO_SIZES_INVALID, GOLD_SELLER_NAME_INVALID,
 * GOLD_LANDMARK_INVALID, GOLD_ATTRS_INVALID, GOLD_ATTR_UNKNOWN, GOLD_ATTR_INVALID, GOLD_ATTR_REQUIRED.
 */
function validateGoldListing(d, goldDef) {
  const x = d || {};
  const def = goldDef || {};
  const cats = Array.isArray(def.categories) ? def.categories.map((c) => c && c.id) : [];
  const category = typeof x.category === 'string' ? x.category : '';
  if (!category || !cats.includes(category)) return fail('GOLD_CATEGORY_INVALID', 'category');

  const title = str(x.title);
  if (title.length < TITLE_MIN || title.length > TITLE_MAX) return fail('GOLD_TITLE_INVALID', 'title');

  const units = Array.isArray(def.priceUnits) && def.priceUnits.length ? def.priceUnits : [''];
  const unit = x.priceUnit === undefined ? '' : x.priceUnit;
  if (typeof unit !== 'string' || !units.includes(unit)) return fail('GOLD_PRICE_UNIT_INVALID', 'priceUnit');
  // Нарх ≥ 0 (эга), 0 — фақат «Келишилади» (мавжуд formatOfferPrice: price <= 0 + negotiable). Бошқача 0 — нархсиз эълон.
  if (!Number.isSafeInteger(x.price) || x.price < 0 || x.price > PRICE_MAX) return fail('GOLD_PRICE_INVALID', 'price');
  if (x.price === 0 && unit !== 'negotiable') return fail('GOLD_PRICE_INVALID', 'price');

  // D11: 1..7 расм; 3 ўлчам — бир хил тартиб ва узунлик (бўлса).
  if (!urlListOk(x.photoUrls, 1, PHOTOS_MAX)) return fail('GOLD_PHOTOS_INVALID', 'photoUrls');
  for (const k of ['photoThumbs', 'photoZoom']) {
    if (x[k] == null) continue; // йўқ — эски экранлар `photoUrls`дан фойдаланади
    if (!urlListOk(x[k], x.photoUrls.length, x.photoUrls.length)) return fail('GOLD_PHOTO_SIZES_INVALID', k);
  }

  // D7: сотувчи исми 1..60 (профилдан, таҳрирланади). D6: оммавий мўлжал ихтиёрий, ≤120.
  const seller = typeof x.sellerName === 'string' ? x.sellerName.trim() : '';
  if (seller.length < 1 || seller.length > SELLER_NAME_MAX) return fail('GOLD_SELLER_NAME_INVALID', 'sellerName');
  if (x.landmark != null && (typeof x.landmark !== 'string' || x.landmark.trim().length > LANDMARK_MAX)) {
    return fail('GOLD_LANDMARK_INVALID', 'landmark');
  }

  const a = validateAttrsForMarket(def, category, x.attrs);
  if (!a.ok) return a;
  const range = CHAIN_LEN_RANGE[category];
  const len = x.attrs && x.attrs.chain_len_cm;
  if (range && len !== undefined && (len < range[0] || len > range[1])) return fail('GOLD_ATTR_INVALID', 'chain_len_cm');
  return { ok: true };
}

/** Кунлик чек ҳужжати ID'си (телефон очиқ турмайди). */
function capDocId(market, phone12, day) {
  const h = crypto.createHash('sha256').update(String(phone12 || '')).digest('hex').slice(0, 24);
  return `${market}_${h}_${day}`;
}

/**
 * Кунлик чек қарори (тоза). [capData] — ҳисоб ҳужжати (йўқ — null). → {action, items}:
 *   'already' — шу эълон аллақачон саналган (қайта етказилган триггер; ёзув йўқ);
 *   'claim'   — ўрин бор: [items] = янги рўйхат (ёзилади);
 *   'over'    — чек тўлган.
 */
function decideDailySlot(capData, itemId, limit) {
  const items = capData && Array.isArray(capData.items) ? capData.items.filter((s) => typeof s === 'string') : [];
  if (items.includes(itemId)) return { action: 'already', items };
  if (items.length >= limit) return { action: 'over', items };
  return { action: 'claim', items: [...items, itemId] };
}

/** Ном солиштириш шакли: кичик ҳарф, ортиқча бўшлиқсиз, апостроф турлари бир хил. */
function normalizeTitle(s) {
  return String(s == null ? '' : s).toLowerCase().replace(/[‘’ʻʼ`´]/g, "'").replace(/\s+/g, ' ').trim();
}

/**
 * Такрор эълон (тоза): [candidates] = [{id, data}] — ўша сотувчининг ўша вазнли тилла эълонлари (сўров натижаси).
 * Ўзи, ўчирилган ва рад этилганлар ҳисобланмайди. → биринчи мос ID ёки null.
 */
function findDuplicateId(selfId, doc, candidates) {
  const t = normalizeTitle(doc && doc.title);
  const w = doc && doc.attrs ? doc.attrs.weight_mg : undefined;
  if (!t || !Number.isSafeInteger(w)) return null;
  for (const c of candidates || []) {
    const d = (c && c.data) || {};
    if (!c || c.id === selfId || d.status === 'deleted' || d.status === 'rejected') continue;
    if (d.market !== GOLD_MARKET || !d.attrs || d.attrs.weight_mg !== w) continue;
    if (normalizeTitle(d.title) === t) return c.id;
  }
  return null;
}

/**
 * «…сўмдан» (D14, тоза): фаол эълон ёзувлари → {count, categories: {<id>: {minPrice, count}}}.
 * minPrice — нархи > 0 бўлганлар ичида энг ками (0 = нархли эълон йўқ, «…сўмдан» кўрсатилмайди).
 */
function computeCategoryStats(entries) {
  const categories = {};
  let count = 0;
  for (const e of entries || []) {
    const c = e && typeof e.category === 'string' ? e.category : '';
    if (!ITEM_ID_RE.test(c)) continue;
    count += 1;
    const s = categories[c] || (categories[c] = { minPrice: 0, count: 0 });
    s.count += 1;
    const p = e.price;
    if (Number.isSafeInteger(p) && p > 0 && (s.minPrice === 0 || p < s.minPrice)) s.minPrice = p;
  }
  return { count, categories };
}

/** Статистика ҳужжати мазмуни (вақтсиз; хеш шундан). */
function buildStatsDoc(market, stats) {
  const sorted = {};
  for (const k of Object.keys(stats.categories || {}).sort()) sorted[k] = stats.categories[k];
  return { v: STATS_VERSION, market, count: stats.count || 0, categories: sorted };
}

// ── Рад этиш матни (3 тил, 25-банд: фойдаланувчига — матн, ички — код) ──
const REJECT_MESSAGES = Object.freeze({
  invalid: {
    uz_Cyrl: 'Эълон маълумотлари нотўғри ёки тўлиқ эмас (бўлим, вазн, суратлар ёки нарх). Текшириб, эълонни қайта жойлаштиринг.',
    uz_Latn: "E'lon ma'lumotlari notöğri yoki töliq emas (bölim, vazn, suratlar yoki narx). Tekşirib, e'lonni qayta joylaştiring.",
    ru: 'Данные объявления неверны или неполны (раздел, вес, фото или цена). Проверьте и разместите объявление заново.',
  },
  daily_limit: {
    uz_Cyrl: 'Бир кунда {limit} тадан ортиқ тилла эълони жойлаб бўлмайди. Эртага қайта уриниб кўринг.',
    uz_Latn: "Bir kunda {limit} tadan ortiq tilla e'loni joylab bölmaydi. Ertaga qayta urinib köring.",
    ru: 'Нельзя разместить больше {limit} объявлений о золоте в день. Попробуйте завтра.',
  },
});

function rejectMessage(code, lang, params = {}) {
  const set = code === 'GOLD_DAILY_LIMIT' ? REJECT_MESSAGES.daily_limit : REJECT_MESSAGES.invalid;
  const t = set[lang] || set.uz_Cyrl;
  return t.replace(/\{(\w+)\}/g, (_, k) => (params[k] === undefined ? '' : String(params[k])));
}

// ── Таксономия таърифи: жонли `taxonomy/markets` (60 с кеш) → бўлмаса v7 файл (ягона мазмун) ──
let bundled = null;
function bundledGoldDef() {
  if (!bundled) {
    // eslint-disable-next-line global-require
    const v7 = require(path.join(__dirname, 'tools', 'data', 'market_taxonomy_v7.json'));
    bundled = v7.markets[GOLD_MARKET];
  }
  return bundled;
}

/** Жонли ҳужжатдан тилла таърифи ёки null (тоза). */
function goldDefFromTaxonomy(data) {
  const m = data && isPlain(data.markets) ? data.markets[GOLD_MARKET] : null;
  return isPlain(m) && Array.isArray(m.categories) && Array.isArray(m.fields) ? m : null;
}

module.exports = {
  GOLD_MARKET,
  CONFIG_DOC,
  CAPS_COLLECTION,
  STATS_COLLECTION,
  STATS_MARKETS,
  STATS_VERSION,
  DEFAULT_DAILY_LIMIT,
  MAX_DAILY_LIMIT,
  FEE_STAGES,
  CHAIN_LEN_RANGE,
  SELLER_NAME_MAX,
  LANDMARK_MAX,
  PHOTOS_MAX,
  DAY_MS,
  isGold,
  dayKeyOf,
  goldConfigOf,
  validateAttrsForMarket,
  validateGoldListing,
  capDocId,
  decideDailySlot,
  normalizeTitle,
  findDuplicateId,
  computeCategoryStats,
  buildStatsDoc,
  rejectMessage,
  REJECT_MESSAGES,
  bundledGoldDef,
  goldDefFromTaxonomy,
};
