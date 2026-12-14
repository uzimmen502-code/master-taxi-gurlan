/**
 * «Бозорлар» — сийрак бозор учун СЕРВЕРДА тайёр рўйхат (эга 2026-12-15 «қўш»; тезлик аудити 12-14).
 *
 * МУАММО. Бозор экрани (`market_screen.dart`) эълонларни «ҳалқалар» бўйича ўқийди (туман → вилоят → бошқа 12–13
 * вилоят, `ring_query.dart`). Эълони кам бозорда биринчи саҳифа учун 15 тагача сўров кетади: ҳар бўш сўров ҳам
 * камида 1 ўқиш, жавоб эса ҳалқама-ҳалқа келади.
 *
 * ЕЧИМ. Сервер ҳар бозорнинг БАРЧА фаол эълонларини (энг кўпи [LIST_CAP] та) битта ҳужжатга ёзади:
 * `market_lists/{market}`. Илова бу ҳужжатни (1 ўқиш) олса ва у ТЎЛИҚ ва янги бўлса, ҳалқа сўровларини ўзи
 * ҳужжат ичида бажаради — Firestore сўрови билан бир хил филтр ва тартиб; бўлмаса — аввалги ҳалқа сўровлари.
 * Эълони кўп бозор (`complete: false`) — аввалгидек (зич бозорда биринчи ҳалқа саҳифани 1–2 сўровда тўлдиради).
 *
 * НЕГА R2/CDN ЭМАС (AVAGram лентасидан фарқи). Эга қоидаси: оммавий JSON'да шахсий маълумот (телефон) бўлмасин.
 * Эълон расми ва видео муқоваси Storage йўлида юкловчининг телефони бор (`tv_shop/{телефон}/…`,
 * `tv_storage_service.dart`) — муқовасиз рўйхат эса фойдасиз. Шунинг учун ҳужжат Firestore'да: ўқиш фақат тизимга
 * кирган фойдаланувчига (rules), ёзиш — фақат сервер. Ичида `ownerPhone`, `ownerName`, `description` ЙЎҚ
 * ([LIST_ENTRY_FIELDS] — оқ рўйхат); тафсилот экрани очилганда тўлиқ ҳужжатни барибир қайта ўқийди.
 *
 * БЕЛГИ + ЎТКАЗИБ ЮБОРИШ (AVAGram лентаси ғояси, `tv_feed_build.js` ўзгармади):
 *   - `onMarketListItemWrite` — эълон ёзилганда рўйхатга таъсир қилса (фаол эълон, оқ рўйхат майдони) —
 *     `server_config/market_lists_dirty.seq.{market}` +1;
 *   - `buildMarketLists` (5 дақиқада) — белги ва мета (2 ўқиш); ўзгарган бозоргина қайта қурилади (аввал `count()`,
 *     [LIST_CAP] дан кўп бўлса эълонлар ўқилмайди); мазмуни ўзгармаган бўлса ҳужжат қайта ёзилмайди.
 *   - `verifiedAt` — ҳар [STAMP_EVERY_MS] да белгиланади (сервер тирик: илова [CLIENT_MAX_AGE_MS] дан эски ҳужжатни
 *     ишлатмайди); тўлиқ қайта қуриш — ҳар [FULL_REBUILD_MS] (ўтказиб юборилган белгилар учун хавфсизлик).
 *
 * Бу файлда фақат СОФ қарорлар (тест: `test/market_lists_pure.test.js`); I/O — `market_lists_build.js`.
 */
'use strict';

const crypto = require('crypto');
const { stableStringify } = require('./market_taxonomy');

const LIST_COLLECTION = 'market_lists';
/** Ҳужжат схемаси версияси (илова бошқасини ишлатмайди). */
const LIST_VERSION = 1;
/**
 * Бир бозор рўйхатидаги энг кўп эълон (PROPOSED, эга тасдиқлаши керак): 200 × ~0,7–1,2 KB ≈ 140–240 KB (ҳужжат
 * чегараси 1 MiB). Ундан кўп — «зич» бозор, ҳужжат `complete: false`, илова аввалги сўровларга қайтади.
 */
const LIST_CAP = 200;
const META_COLLECTION = 'server_config';
const META_DOC = 'market_lists_meta';
const DIRTY_DOC = 'market_lists_dirty';
const META_VERSION = 1;
/** Тўлиқ қайта қуриш оралиғи (ўтказиб юборилган trigger воқеалари учун хавфсизлик). */
const FULL_REBUILD_MS = 6 * 60 * 60 * 1000;
/** `verifiedAt` белгиси оралиғи. */
const STAMP_EVERY_MS = 30 * 60 * 1000;
/** Илова шундан эски `verifiedAt`ли ҳужжатни ишлатмайди (Dart `MarketListSummary.maxAge` билан бир хил). */
const CLIENT_MAX_AGE_MS = 2 * 60 * 60 * 1000;
/** `taxonomy/markets` бозор id қоидаси (`market_taxonomy.js` MARKET_ID_RE) — белги майдони йўли учун ҳам хавфсиз. */
const MARKET_ID_RE = /^[a-z][a-z_]{1,29}$/;

/**
 * Рўйхат ёзувидаги майдонлар (оқ рўйхат). Карточка, филтр ва белги учун етарли; шахсий маълумот йўқ:
 * `ownerPhone`, `ownerName`, `description`, `businessId`, модерация/муддат майдонлари — ЁЗИЛМАЙДИ.
 * Расм — фақат муқова (`photoUrl`).
 */
const LIST_ENTRY_FIELDS = Object.freeze([
  'id', 'title', 'price', 'priceUnit', 'photoUrl', 'kind', 'market', 'category', 'attrs', 'imported',
  'districtId', 'districtLabel', 'regionId', 'createdAt', 'clipIds', 'video', 'promo', 'firstActiveAt', 'stockLeft',
]);

const isPlain = (v) => v != null && typeof v === 'object' && !Array.isArray(v) && Object.getPrototypeOf(v) === Object.prototype;
const str = (v) => (typeof v === 'string' ? v : '');

/** Муқова: `photoUrls`нинг биринчи бўш бўлмагани, бўлмаса `photoUrl` (Dart `TvShopItem.normalizePhotos` тартиби). */
function coverOf(d) {
  if (Array.isArray(d.photoUrls)) {
    for (const u of d.photoUrls) {
      const s = String(u == null ? '' : u).trim();
      if (s) return s;
    }
  }
  return str(d.photoUrl).trim();
}

/**
 * Эълон → рўйхат ёзуви. Қийматлар Firestore турида қолади (Timestamp ҳам) — илова уни `TvShopItem.fromMap` билан
 * ўқийди (ягона ўқиш қоидаси). Филтр майдонлари (`market`, `category`, `imported`, `districtId`) ХОМ ҳолида —
 * илова Firestore сўрови каби аниқ тенглик билан солиштиради.
 * @param {string} id ҳужжат id.
 * @param {object} data `tv_shop_items` ҳужжати.
 * @return {object}
 */
function itemToListEntry(id, data) {
  const d = data || {};
  const out = { id: String(id) };
  out.title = str(d.title);
  out.price = Number.isSafeInteger(d.price) ? d.price : 0;
  if (str(d.priceUnit)) out.priceUnit = d.priceUnit;
  const cover = coverOf(d);
  if (cover) out.photoUrl = cover;
  if (str(d.kind)) out.kind = d.kind;
  out.market = str(d.market);
  if (typeof d.category === 'string') out.category = d.category;
  if (isPlain(d.attrs)) out.attrs = d.attrs;
  if (typeof d.imported === 'boolean') out.imported = d.imported;
  out.districtId = str(d.districtId);
  if (str(d.districtLabel)) out.districtLabel = d.districtLabel;
  if (str(d.regionId)) out.regionId = d.regionId;
  if (d.createdAt != null) out.createdAt = d.createdAt;
  if (Array.isArray(d.clipIds) && d.clipIds.length) out.clipIds = d.clipIds.map((x) => String(x)).filter(Boolean).slice(0, 20);
  if (isPlain(d.video)) {
    const v = {};
    if (str(d.video.clipId)) v.clipId = d.video.clipId;
    if (str(d.video.posterUrl)) v.posterUrl = d.video.posterUrl;
    if (Number.isFinite(d.video.seconds)) v.seconds = d.video.seconds;
    if (v.clipId) out.video = v;
  }
  if (isPlain(d.promo)) {
    const p = {};
    for (const k of ['kind', 'percent', 'basePrice', 'until']) if (d.promo[k] != null) p[k] = d.promo[k];
    if (Object.keys(p).length) out.promo = p;
  }
  if (d.firstActiveAt != null) out.firstActiveAt = d.firstActiveAt;
  if (Number.isSafeInteger(d.stockLeft)) out.stockLeft = d.stockLeft;
  return out;
}

/** Эълон бозор рўйхатида бўладими: фаол ва тўғри бозор id'си. → бозор id ёки null. */
function listMarketOf(d) {
  if (!d || d.status !== 'active') return null;
  const m = typeof d.market === 'string' ? d.market : '';
  return MARKET_ID_RE.test(m) ? m : null;
}

function sameValue(a, b) {
  try {
    return stableStringify(a) === stableStringify(b);
  } catch (_) {
    return false;
  }
}

/**
 * Эълон ёзуви қайси бозор рўйхатларига таъсир қилади (белги ошириладиган бозорлар).
 * Рўйхатга кирди/чиқди/бозор алмашди — иккала бозор; иккала ҳолат ҳам бир бозорда фаол — фақат рўйхат ёзуви
 * (оқ рўйхат майдонлари) ўзгарса. Кўришлар сони, токенлар, модерация вақтлари каби майдонлар — таъсир қилмайди.
 * @param {object|null} before
 * @param {object|null} after
 * @return {string[]} бозор id'лари (тартибланган).
 */
function marketsTouched(before, after) {
  const mb = listMarketOf(before);
  const ma = listMarketOf(after);
  const out = new Set();
  if (mb && ma && mb === ma) {
    if (!sameValue(itemToListEntry('', before), itemToListEntry('', after))) out.add(ma);
  } else {
    if (mb) out.add(mb);
    if (ma) out.add(ma);
  }
  return [...out].sort();
}

function shortHash(s) {
  return crypto.createHash('sha256').update(s).digest('hex').slice(0, 20);
}

/**
 * Бозор ҳужжатининг мазмуни (вақт майдонларисиз). `count` — сервердаги фаол эълонлар сони (`count()`);
 * [entries] — `createdAt desc` тартибида (≤ cap + 1).
 */
function buildListDoc(market, entries, count, cap = LIST_CAP) {
  const list = Array.isArray(entries) ? entries : [];
  const complete = Number.isFinite(count) && count <= cap && list.length <= cap;
  return {
    v: LIST_VERSION,
    market,
    complete,
    cap,
    count: Number.isFinite(count) ? count : list.length,
    items: complete ? list : [],
  };
}

/** Мазмун хеши (`builtAt`/`verifiedAt` кирмайди). */
function listDocHash(doc) {
  return shortHash(stableStringify(doc));
}

/**
 * Белги ҳужжатидан бозор → seq.
 * @param {object|null} data `server_config/market_lists_dirty`.
 * @return {object}
 */
function seqsOf(data) {
  const out = {};
  const s = data && isPlain(data.seq) ? data.seq : {};
  for (const [k, v] of Object.entries(s)) if (MARKET_ID_RE.test(k) && Number.isFinite(Number(v))) out[k] = Number(v);
  return out;
}

/**
 * Шу юришда нима қилинади:
 *   full    — мета йўқ/эски версия ёки охирги тўлиқ қуришдан [fullEveryMs] ўтди: барча бозорлар;
 *   rebuild — белгиси ўзгарган бозорлар ([markets]); `stamp` — қолганларига `verifiedAt` вақти келдими;
 *   stamp   — ўзгариш йўқ, лекин `verifiedAt` вақти келди (ёзув фақат шу майдон);
 *   skip    — ҳеч нарса.
 * @param {{meta: object|null, seqs: object, nowMs: number, fullEveryMs?: number, stampEveryMs?: number}} o
 * @return {{action: string, reason: string, markets?: string[], stamp?: boolean}}
 */
function decideMarketListsRun(o) {
  const meta = o.meta || null;
  const nowMs = o.nowMs;
  const fullEveryMs = o.fullEveryMs || FULL_REBUILD_MS;
  const stampEveryMs = o.stampEveryMs || STAMP_EVERY_MS;
  if (!meta || meta.v !== META_VERSION) return { action: 'full', reason: 'no_meta' };
  const age = nowMs - (Number(meta.lastFullAtMs) || 0);
  if (!(age >= 0 && age < fullEveryMs)) return { action: 'full', reason: 'safety_interval' };
  const prev = isPlain(meta.seqs) ? meta.seqs : {};
  const seqs = o.seqs || {};
  const known = Array.isArray(meta.markets) ? meta.markets : [];
  const markets = Object.keys(seqs).filter((m) => seqs[m] !== prev[m] && known.includes(m)).sort();
  const sinceStamp = nowMs - (Number(meta.lastStampAtMs) || 0);
  const stamp = !(sinceStamp >= 0 && sinceStamp < stampEveryMs);
  if (markets.length) return { action: 'rebuild', reason: 'items_changed', markets, stamp };
  if (stamp) return { action: 'stamp', reason: 'stamp_due' };
  return { action: 'skip', reason: 'unchanged' };
}

module.exports = {
  LIST_COLLECTION,
  LIST_VERSION,
  LIST_CAP,
  META_COLLECTION,
  META_DOC,
  DIRTY_DOC,
  META_VERSION,
  FULL_REBUILD_MS,
  STAMP_EVERY_MS,
  CLIENT_MAX_AGE_MS,
  MARKET_ID_RE,
  LIST_ENTRY_FIELDS,
  itemToListEntry,
  listMarketOf,
  marketsTouched,
  buildListDoc,
  listDocHash,
  seqsOf,
  decideMarketListsRun,
};
