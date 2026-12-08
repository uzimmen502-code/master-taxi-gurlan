'use strict';
/**
 * «AVA устамаси» (эга 2026-12-07) — супермаркет маҳсулотига AVA устамаси (харидор нархи = ҳамкор нархи + устама).
 *
 * Қарорлар (эга 2026-12-07, CONFIRMED):
 *  - Устама ФОИЗДА (сақланади bps — 1 % = 100, бутун сон); даражалар: маҳсулот > гуруҳ > категория > йўқ (0).
 *  - Якуний нарх ФАҚАТ ЮҚОРИГА 100 сўмгача яхлитланади; устама йўқ/0 — ҳамкор нархи ўзгармайди (яхлитланмайди).
 *  - Воситачилик ҳақи (sm_commission) ўзгармайди — ҳамкор нархидан; устама — AVA даромади, алоҳида.
 *  - Ҳамкор устамани ҲЕЧ ҚАЧОН кўрмайди: созлама `settings/sm_markup` — клиент на ўқийди, на ёзади (фақат CF).
 *    Таклиф ҳужжатида фақат якуний харидор нархи (`smBuyerPrice`) — кўрсатиш учун.
 *  - Тарих коллекцияси ЙЎҚ (эга 2026-12-07): фақат жорий ҳужжат + версия қулфи; ҳар ўзгариш — admin_audit'да
 *    битта қатор (ким, қачон, нима, эски % → янги %). Буюртма қатори нусхаси (private/sm_markup) — ўзгармас.
 */

const MARKUP_DOC = Object.freeze(['settings', 'sm_markup']);
// Сотувчи даражаси (эга 2026-12-08, CONFIRMED): маҳсулот > СОТУВЧИ > гуруҳ > категория. `sellers` калити — ҳамкор
// калити (smPartnerKey, sha256 бўлаги; таклифда бор — буюртмада қўшимча ўқиш йўқ), телефон эмас.
const LEVELS = Object.freeze(['products', 'sellers', 'groups', 'categories']);
const LEVEL_NAME = Object.freeze({ products: 'product', sellers: 'seller', groups: 'group', categories: 'category' });
// Юқори чегара 1000 % (эга 2026-12-08, CONFIRMED; аввал PROPOSED 100 %) — хато киритишдан ҳимоя.
const MARKUP_MAX_BPS = 100000;
// PROPOSED: ҳужжат ҳажми (1 MB) учун чегаралар.
const ENTRIES_MAX = Object.freeze({ products: 10000, sellers: 5000, groups: 2000, categories: 500 });
const CHANGES_MAX = 200; // битта чақирувда (ҳар бирига битта admin_audit ёзуви, транзакция ≤ 500 ёзиш)
const KEY_RE = /^[A-Za-z0-9_-]{1,64}$/;
const ROUND_TO = 100; // сўм — фақат юқорига (эга)

const isPlainObject = (v) => v != null && typeof v === 'object' && !Array.isArray(v);
const bpsOk = (v) => Number.isInteger(v) && v >= 0 && v <= MARKUP_MAX_BPS;

/** Сақланган ҳужжат → тоза созлама (йўқ — бўш, версия 0). */
function markupOf(doc) {
  const d = isPlainObject(doc) ? doc : {};
  const out = { version: Number.isInteger(d.version) ? d.version : 0 };
  for (const lvl of LEVELS) {
    out[lvl] = {};
    if (isPlainObject(d[lvl])) for (const [k, v] of Object.entries(d[lvl])) if (bpsOk(v)) out[lvl][k] = v;
  }
  return out;
}

/** Маҳсулот учун устама: маҳсулот > сотувчи > гуруҳ > категория; йўқ → {bps:0, level:'none'}. */
function resolveMarkup(cfg, { productId, sellerKey, groupId, categoryId }) {
  const c = cfg || {};
  for (const [lvl, id] of [['products', productId], ['sellers', sellerKey], ['groups', groupId], ['categories', categoryId]]) {
    if (id && c[lvl] && bpsOk(c[lvl][id])) return { bps: c[lvl][id], level: LEVEL_NAME[lvl] };
  }
  return { bps: 0, level: 'none' };
}

/**
 * Якуний харидор нархи (бутун): bps ≤ 0 — ҳамкор нархи; акс ҳолда ceil(p × (10000 + bps) / 10000 / 100) × 100.
 * Бутун арифметика: p ≤ 999 999 999, bps ≤ 100000 → кўпайтма ≤ 1.1e14 < 2^53.
 */
function finalPriceOf(partnerPrice, bps) {
  if (!Number.isInteger(partnerPrice) || partnerPrice <= 0) return partnerPrice;
  if (!Number.isInteger(bps) || bps <= 0) return partnerPrice;
  const unit = 10000 * ROUND_TO;
  return Math.floor((partnerPrice * (10000 + bps) + unit - 1) / unit) * ROUND_TO;
}

/** Таклиф учун якуний нарх (созлама + ҳужжат). */
function buyerPriceFor(cfg, productId, d) {
  const x = d || {};
  const m = resolveMarkup(cfg, { productId, sellerKey: x.smPartnerKey, groupId: x.smGroupId, categoryId: x.smCategoryId });
  return { ...m, finalPrice: finalPriceOf(x.price, m.bps) };
}

/**
 * Буюртма транзакцияси учун: таклиф нархини ХАРИДОР нархига ўгиради (ҳужжатга ЁЗИЛМАЙДИ — фақат хотирада).
 * `_partnerPrice`, `_partnerPrevPrice`, `_markup` — ички калитлар (priceSupermarketOrder ҳамкор нархини шундан олади).
 * smPrevPrice ҳам харидор нархига (деҳқон «кўрган нарх» кафолати — харидор кўрган нарх билан солиштирилади).
 */
function applyMarkupToOffer(cfg, productId, d) {
  if (!d || !Number.isInteger(d.price) || d.price <= 0) return d;
  const m = resolveMarkup(cfg, { productId, sellerKey: d.smPartnerKey, groupId: d.smGroupId, categoryId: d.smCategoryId });
  const out ={ ...d, price: finalPriceOf(d.price, m.bps), _partnerPrice: d.price, _markup: m };
  if (Number.isInteger(d.smPrevPrice) && d.smPrevPrice > 0) {
    out._partnerPrevPrice = d.smPrevPrice;
    out.smPrevPrice = finalPriceOf(d.smPrevPrice, m.bps);
  }
  return out;
}

/** Буюртма қатори нусхаси (ўзгармас, private/sm_markup). */
function markupLineOf(productId, d, finalPrice) {
  const partnerPrice = Number.isInteger(d && d._partnerPrice) ? d._partnerPrice : finalPrice;
  const m = (d && d._markup) || { bps: 0, level: 'none' };
  return { productId, partnerPrice, markupBps: m.bps, markupLevel: m.level, markupAmount: finalPrice - partnerPrice, finalPrice };
}

/**
 * Ўзгаришлар рўйхати: [{level, id, bps|null}] (null — олиб ташлаш). known: { products:Set|[], groups:[], categories:[] }.
 * → {ok, errors}
 */
function validateChanges(changes, known = {}) {
  const errors = [];
  const err = (code, p) => { if (errors.length < 50) errors.push(p ? `${code} ${p}` : code); };
  if (!Array.isArray(changes) || changes.length === 0) return { ok: false, errors: ['CHANGES_EMPTY'] };
  if (changes.length > CHANGES_MAX) return { ok: false, errors: ['CHANGES_TOO_MANY'] };
  const seen = new Set();
  changes.forEach((c, i) => {
    if (!isPlainObject(c)) { err('CHANGE_NOT_OBJECT', String(i)); return; }
    for (const k of Object.keys(c)) if (!['level', 'id', 'bps'].includes(k)) err('UNKNOWN_KEY', `${i}.${k}`.slice(0, 80));
    if (!LEVELS.includes(c.level)) { err('LEVEL_INVALID', String(i)); return; }
    if (typeof c.id !== 'string' || !KEY_RE.test(c.id)) { err('KEY_INVALID', String(i)); return; }
    const key = `${c.level}.${c.id}`;
    if (seen.has(key)) err('DUPLICATE', key.slice(0, 80));
    seen.add(key);
    const ids = known[c.level];
    const has = ids instanceof Set ? ids.has(c.id) : (Array.isArray(ids) && ids.includes(c.id));
    if (!has) err('KEY_UNKNOWN', key.slice(0, 80));
    if (c.bps !== null && !bpsOk(c.bps)) err('MARKUP_INVALID', key.slice(0, 80));
  });
  return { ok: errors.length === 0, errors };
}

/**
 * Админ экранидаги фоиз (сон, ≤ 2 каср, масалан 12.5) → bps (бутун); null → null (олиб ташлаш); нотўғри → undefined.
 * Пул эмас — фоиз; сақлаш доим бутун bps.
 */
function pctToBps(pct) {
  if (pct === null) return null;
  if (typeof pct !== 'number' || !Number.isFinite(pct)) return undefined;
  const bps = Math.round(pct * 100);
  if (Math.abs(pct * 100 - bps) > 1e-6 || !bpsOk(bps)) return undefined;
  return bps;
}

/** Ўзгаришларни қўллаш (соф). → { next (тоза созлама, версиясиз), diffs: [{level,id,before,after}] (фақат ўзгарганлари) }. */
function applyChanges(cur, changes) {
  const next = {};
  for (const lvl of LEVELS) next[lvl] = { ...((cur && cur[lvl]) || {}) };
  const diffs = [];
  for (const c of changes) {
    const before = bpsOk(next[c.level][c.id]) ? next[c.level][c.id] : null;
    const after = c.bps === null ? null : c.bps;
    if (before === after) continue;
    if (after === null) delete next[c.level][c.id];
    else next[c.level][c.id] = after;
    diffs.push({ level: c.level, id: c.id, before, after });
  }
  const tooMany = LEVELS.find((lvl) => Object.keys(next[lvl]).length > ENTRIES_MAX[lvl]) || null;
  return { next, diffs, tooMany };
}

module.exports = {
  MARKUP_DOC, LEVELS, LEVEL_NAME, MARKUP_MAX_BPS, ENTRIES_MAX, CHANGES_MAX, ROUND_TO,
  bpsOk, pctToBps, markupOf, resolveMarkup, finalPriceOf, buyerPriceFor, applyMarkupToOffer, markupLineOf, validateChanges, applyChanges,
};
