'use strict';
/**
 * AVA AI — карточка текширувчи ва тозаловчи (эга 2026-12-15; шартнома §2, §5).
 *
 * Карточка фақат СЕРВЕРДА ясалади (асбоб натижасидан) ва сақлашдан олдин шу ердан ўтади. Нотўғриси ТАШЛАНАДИ
 * (логга ёзилади), ҳеч қачон юборилмайди. Қоидалар:
 *   • type / target.id / action.id — фақат contract.js'даги id'лар;
 *   • target.params — фақат рухсат этилган калитлар, мажбурийлари бор; id-параметр шакли [A-Za-z0-9_-]{1,128};
 *   • модул (target ёки action'дан) шу фойдаланувчи учун ОЧИҚ (fail-closed дарвоза харитаси);
 *   • сумма (lines/total/rows/expected) — фақат БУТУН сон (8-банд), каср/матн → карточка ташланади;
 *   • ≤ 4 карточка / хабар, ≤ 8 қатор / карточка; матнлар тозаланади ва қисқартирилади;
 *   • `action.idemKey` = `ai_<16 hex>` СЕРВЕРДА (асбоб берган қиймат эътиборсиз), `state: 'new'`;
 *   • `expiresAt` — келажакдаги ms (≤ 7 кун); квота асбоби (kind 'quote') карточкасида мажбурий.
 */

const crypto = require('crypto');
const C = require('./contract');

const ID_VALUE_RE = /^[A-Za-z0-9_-]{1,128}$/;
const MODULE_ID_RE = /^[a-z0-9_]{1,40}$/;
/** Қиймати объект id'си бўлган target параметрлари (қолганлари — эркин матн). */
const ID_PARAMS = Object.freeze(new Set([
  'listingId', 'groupId', 'weeklyListId', 'listId', 'occasionId', 'marketId', 'restaurantId', 'itemId',
  'productId', 'adId', 'orderId', 'bookingId', 'tripId',
]));
/** Эркин матн параметрлари учун рухсат этилган қийматлар (бўлса). */
const PARAM_ENUMS = Object.freeze({ kind: Object.freeze(['ad', 'service']) });
/** action.payload'дан доим олиб ташланадиган калитлар: idempotency/кимлик майдонларини илова ўзи қўяди (§4.2). */
const PAYLOAD_DROP_KEYS = Object.freeze(new Set([
  'idempotencyKey', 'clientRequestId', 'uid', 'userId', 'phone', 'userPhone', 'phoneNumber', 'callerPhone',
  'userName', 'userGender', 'userBirthDate', 'ownerPhone', 'customerPhone',
]));
const MAX_EXPIRES_MS = 7 * 24 * 60 * 60 * 1000;
const TEXT_MAX = Object.freeze({ title: 80, subtitle: 120, note: 240, label: 40, value: 60, param: 80 });

/** `ai_<16 hex>` — карточка яратилганда бир марта (§4). */
function newIdemKey() {
  return `ai_${crypto.randomBytes(8).toString('hex')}`;
}

/** Бошқарув белгиларисиз, бир қаторли, қисқартирилган матн; бўш → ''. */
function cleanText(v, max) {
  if (v == null) return '';
  if (typeof v !== 'string' && typeof v !== 'number') return '';
  const s = String(v).replace(/[\u0000-\u001f\u007f]+/g, ' ').replace(/\s+/g, ' ').trim();
  return s.length > max ? `${s.slice(0, max - 1).trimEnd()}…` : s;
}

const isPlainObject = (v) => v != null && typeof v === 'object' && !Array.isArray(v);
const isInt = (v) => Number.isSafeInteger(v);

class CardError extends Error {
  constructor(code) { super(code); this.code = code; }
}
const fail = (code) => { throw new CardError(code); };

function moduleOk(moduleId, isModuleOpen) {
  if (moduleId == null) return true; // шартномада модулсиз нишон/амал (wallet.home, orders.all, order.cancel)
  return typeof isModuleOpen === 'function' && isModuleOpen(moduleId) === true;
}

/** target → тоза { id, params } ёки CardError. */
function sanitizeTarget(raw, opts) {
  if (!isPlainObject(raw)) fail('TARGET_INVALID');
  const id = String(raw.id || '');
  const def = Object.prototype.hasOwnProperty.call(C.TARGETS, id) ? C.TARGETS[id] : null;
  if (!def) fail('TARGET_UNKNOWN');
  if (!moduleOk(def.module, opts.isModuleOpen)) fail('MODULE_CLOSED');
  const params = {};
  const src = isPlainObject(raw.params) ? raw.params : {};
  for (const key of def.params) {
    if (!Object.prototype.hasOwnProperty.call(src, key)) continue;
    const v = src[key];
    if (v == null || v === '') continue;
    if (typeof v !== 'string' && !(typeof v === 'number' && Number.isSafeInteger(v))) fail('TARGET_PARAM_TYPE');
    if (ID_PARAMS.has(key)) {
      const s = String(v).trim();
      if (!ID_VALUE_RE.test(s)) fail('TARGET_PARAM_ID');
      params[key] = s;
    } else {
      const s = cleanText(v, TEXT_MAX.param);
      if (!s) continue;
      if (PARAM_ENUMS[key] && !PARAM_ENUMS[key].includes(s)) fail('TARGET_PARAM_ENUM');
      params[key] = s;
    }
  }
  for (const key of def.req || []) {
    if (!Object.prototype.hasOwnProperty.call(params, key)) fail('TARGET_PARAM_REQUIRED');
  }
  return { id, params };
}

/**
 * JSON-хавфсиз нусха: чуқурлик ≤ 4, калит ≤ 40, массив ≤ 100, матн ≤ 2000, сон чекли.
 * Чегаралар мавжуд схемалар билан бир хил: demand_input матни ≤ 2000, sm_lists items ≤ 100.
 */
function cleanJson(v, depth) {
  if (depth > 4) fail('PAYLOAD_TOO_DEEP');
  if (v == null) return null;
  if (typeof v === 'string') return v.length > 2000 ? fail('PAYLOAD_STRING_TOO_LONG') : v;
  if (typeof v === 'number') return Number.isFinite(v) ? v : fail('PAYLOAD_NUMBER');
  if (typeof v === 'boolean') return v;
  if (Array.isArray(v)) {
    if (v.length > 100) fail('PAYLOAD_ARRAY_TOO_LONG');
    return v.map((x) => cleanJson(x, depth + 1));
  }
  if (isPlainObject(v)) {
    const keys = Object.keys(v);
    if (keys.length > 40) fail('PAYLOAD_TOO_MANY_KEYS');
    const out = {};
    for (const k of keys) {
      if (depth === 0 && PAYLOAD_DROP_KEYS.has(k)) continue;
      if (!/^[A-Za-z0-9_]{1,40}$/.test(k)) fail('PAYLOAD_KEY');
      out[k] = cleanJson(v[k], depth + 1);
    }
    return out;
  }
  return fail('PAYLOAD_TYPE');
}

/** action → тоза { id, payload, idemKey, expected? } ёки CardError. */
function sanitizeAction(raw, opts) {
  if (!isPlainObject(raw)) fail('ACTION_INVALID');
  const id = String(raw.id || '');
  const def = Object.prototype.hasOwnProperty.call(C.ACTIONS, id) ? C.ACTIONS[id] : null;
  if (!def) fail('ACTION_UNKNOWN');
  if (!moduleOk(def.module, opts.isModuleOpen)) fail('MODULE_CLOSED');
  const payload = isPlainObject(raw.payload) ? cleanJson(raw.payload, 0) : {};
  const out = { id, payload, idemKey: newIdemKey() };
  if (raw.expected != null) {
    if (!isPlainObject(raw.expected) || !isInt(raw.expected.amount) || raw.expected.amount < 0) fail('AMOUNT_NOT_INT');
    out.expected = { amount: raw.expected.amount };
  }
  return out;
}

function sanitizeLines(raw) {
  if (raw == null) return null;
  if (!Array.isArray(raw)) fail('LINES_INVALID');
  const out = [];
  for (const l of raw.slice(0, C.LIMITS.maxRowsPerCard)) {
    if (!isPlainObject(l)) fail('LINE_INVALID');
    const label = cleanText(l.label, TEXT_MAX.label);
    if (!label) fail('LINE_LABEL_REQUIRED');
    const line = { label };
    const value = cleanText(l.value, TEXT_MAX.value);
    if (value) line.value = value;
    if (l.amount != null) {
      if (!isInt(l.amount)) fail('AMOUNT_NOT_INT');
      line.amount = l.amount;
    }
    out.push(line);
  }
  return out.length ? out : null;
}

function sanitizeExpires(raw, opts) {
  if (raw == null) {
    if (opts.requireExpiresAt) fail('EXPIRES_REQUIRED');
    return null;
  }
  const now = Number(opts.nowMs) || Date.now();
  if (!isInt(raw) || raw <= now || raw > now + MAX_EXPIRES_MS) fail('EXPIRES_INVALID');
  return raw;
}

/** Қатор (compare/status/plan). Нотўғри қатор — ташланади (null), карточка эмас. */
function sanitizeRow(raw, opts, usedRowIds, index) {
  try {
    if (!isPlainObject(raw)) fail('ROW_INVALID');
    const title = cleanText(raw.title, TEXT_MAX.title);
    if (!title) fail('ROW_TITLE_REQUIRED');
    let id = String(raw.id || '');
    if (!C.LIMITS.cardIdRe.test(id) || usedRowIds.has(id)) id = `r${index + 1}`;
    while (usedRowIds.has(id)) id = `${id}_`;
    const row = { id, title, state: 'new' };
    const subtitle = cleanText(raw.subtitle, TEXT_MAX.subtitle);
    if (subtitle) row.subtitle = subtitle;
    const value = cleanText(raw.value, TEXT_MAX.value);
    if (value) row.value = value;
    if (raw.amount != null) {
      if (!isInt(raw.amount)) fail('AMOUNT_NOT_INT');
      row.amount = raw.amount;
    }
    if (raw.badge != null) {
      if (!C.ROW_BADGES.includes(raw.badge)) fail('ROW_BADGE');
      row.badge = raw.badge;
    }
    if (raw.target != null) row.target = sanitizeTarget(raw.target, opts);
    if (raw.action != null) row.action = sanitizeAction(raw.action, opts);
    usedRowIds.add(id);
    return { row };
  } catch (e) {
    if (e instanceof CardError) return { error: e.code };
    throw e;
  }
}

/**
 * Битта карточка. → { card } ёки { error }.
 * opts: { isModuleOpen(moduleId) → bool, nowMs, requireExpiresAt, id (сервер берадиган id) }
 */
function sanitizeCard(raw, opts = {}) {
  try {
    if (!isPlainObject(raw)) fail('CARD_INVALID');
    const type = String(raw.type || '');
    if (!C.CARD_TYPES.includes(type)) fail('CARD_TYPE_UNKNOWN');
    const title = cleanText(raw.title, TEXT_MAX.title);
    if (!title) fail('CARD_TITLE_REQUIRED');
    const card = { id: opts.id || 'c1', type, title, state: 'new' };
    const target = raw.target != null ? sanitizeTarget(raw.target, opts) : null;
    const action = raw.action != null ? sanitizeAction(raw.action, opts) : null;
    if (type === 'open' && !target) fail('OPEN_NEEDS_TARGET');
    if (type === 'confirm' && !action) fail('CONFIRM_NEEDS_ACTION');
    // Модул: нишон ёки амалдан (асбоб берган `module` эмас); иккаласи модулсиз бўлса — асбоб бергани (шакли тўғри бўлса).
    const derived = (target && C.TARGETS[target.id].module) || (action && C.ACTIONS[action.id].module) || null;
    const given = typeof raw.module === 'string' && MODULE_ID_RE.test(raw.module) ? raw.module : null;
    const module = derived || given;
    if (module) {
      if (!moduleOk(module, opts.isModuleOpen)) fail('MODULE_CLOSED');
      card.module = module;
    }
    const subtitle = cleanText(raw.subtitle, TEXT_MAX.subtitle);
    if (subtitle) card.subtitle = subtitle;
    const note = cleanText(raw.note, TEXT_MAX.note);
    if (note) card.note = note;
    const lines = sanitizeLines(raw.lines);
    if (lines) card.lines = lines;
    if (raw.total != null) {
      if (!isPlainObject(raw.total) || !isInt(raw.total.amount) || raw.total.amount < 0) fail('AMOUNT_NOT_INT');
      const cur = raw.total.currency == null ? 'UZS' : raw.total.currency;
      if (cur !== 'UZS') fail('CURRENCY');
      card.total = { amount: raw.total.amount, currency: 'UZS' };
    }
    if (target) card.target = target;
    if (action) card.action = action;
    if (raw.rows != null) {
      if (!Array.isArray(raw.rows)) fail('ROWS_INVALID');
      const used = new Set();
      const rows = [];
      raw.rows.slice(0, C.LIMITS.maxRowsPerCard).forEach((r, i) => {
        const res = sanitizeRow(r, opts, used, i);
        if (res.row) rows.push(res.row);
        else if (typeof opts.onDrop === 'function') opts.onDrop({ level: 'row', error: res.error });
      });
      if (rows.length) card.rows = rows;
    }
    if (['compare', 'status', 'plan'].includes(type) && !(card.rows && card.rows.length)) fail('ROWS_REQUIRED');
    const exp = sanitizeExpires(raw.expiresAt, opts);
    if (exp != null) card.expiresAt = exp;
    return { card };
  } catch (e) {
    if (e instanceof CardError) return { error: e.code };
    throw e;
  }
}

/**
 * Асбоб карточкалари → тоза рўйхат. [startIndex] — шу хабарда аввал қабул қилинган карточкалар сони
 * (id `c<n>` ва ≤ 4 чегараси бутун хабар бўйича). → { cards, dropped: [{index, error}] }
 */
function sanitizeCards(rawCards, opts = {}) {
  const start = Number.isSafeInteger(opts.startIndex) ? opts.startIndex : 0;
  const cards = [];
  const dropped = [];
  const list = Array.isArray(rawCards) ? rawCards : (rawCards == null ? [] : [rawCards]);
  list.forEach((raw, index) => {
    if (start + cards.length >= C.LIMITS.maxCardsPerMessage) {
      dropped.push({ index, error: 'TOO_MANY_CARDS' });
      return;
    }
    const res = sanitizeCard(raw, { ...opts, id: `c${start + cards.length + 1}` });
    if (res.card) cards.push(res.card);
    else dropped.push({ index, error: res.error });
  });
  return { cards, dropped };
}

module.exports = {
  ID_PARAMS,
  PAYLOAD_DROP_KEYS,
  TEXT_MAX,
  newIdemKey,
  cleanText,
  sanitizeTarget,
  sanitizeAction,
  sanitizeCard,
  sanitizeCards,
};
