'use strict';
/**
 * AVA AI — асосий асбоблар (эга 2026-12-15, AI-1; шартнома §3, §5). Ҳаммаси ФАҚАТ ЎҚИЙДИ.
 *
 *   ava.modules_open  — фаол туманда очиқ хизматлар (id + номи `lang`да + бош нишони).
 *   ava.open          — исталган шартнома нишони учун `open` карточкаси (модел нишон id + параметр беради;
 *                       текширувчи рухсат/мажбурий параметр/модулни назорат қилади; id-параметр шу навбатда асбоб
 *                       натижасида кўринган бўлиши шарт — модел id ўйлаб топмасин).
 *   search.catalog    — очиқ `search_index` (index.js `upsertSearchIndexEntry` ёзади): `active == true` +
 *                       `searchTokens array-contains-any` (композит индекс firestore.indexes.json:315
 *                       active ASC + searchTokens CONTAINS — илова search_index_repository.dart билан бир хил).
 *   my.wallet_balance — ўз `users/{uid}` ҳужжатидан ФАҚАТ bonusBalance + incentiveBalance (бутун сўм).
 *
 * Кимлик — фақат `ctx.uid` (токен). Телефон/манзил моделга бермаймиз (search_index `target.ownerPhone` — ташланади).
 */

const C = require('../contract');
const i18n = require('../i18n');
const { ID_PARAMS } = require('../cards');
const { buildSearchIndexTokens } = require('../../search_tokens');

/** Модул → бош нишони (шартнома §3). Нишонсиз модул рўйхатда номи билан қолади. */
const MODULE_HOME_TARGET = Object.freeze({
  local_taxi: { id: 'local_taxi.home' },
  intercity: { id: 'intercity.search' },
  marshrut: { id: 'marshrut.home' },
  yuk_local: { id: 'yuk_local.home' },
  yuk_intercity: { id: 'yuk_intercity.home' },
  supermarket: { id: 'supermarket.home' },
  restaurants: { id: 'restaurants.list' },
  wholesale_market: { id: 'wholesale.home' },
  cheap_products_home: { id: 'aralash.home' },
  // «Бозорлар» — илова kHomeMarketEntries.taxonomyMarketId (home_markets_block.dart).
  electronics_market: { id: 'market.home', params: { marketId: 'electronics' } },
  appliances_market: { id: 'market.home', params: { marketId: 'appliances' } },
  farm_market: { id: 'market.home', params: { marketId: 'farm' } },
  meat_market: { id: 'market.home', params: { marketId: 'meat' } },
  livestock_market: { id: 'market.home', params: { marketId: 'livestock' } },
  auto_market: { id: 'market.home', params: { marketId: 'auto' } },
  // Тилла бозори (2026-12-18): илова `openMarket('gold')` → тилла экранлари (P2). Модул ёпиқ бўлса рўйхатда йўқ.
  gold_market: { id: 'market.home', params: { marketId: 'gold' } },
  realty: { id: 'realty.home' },
  jobs: { id: 'jobs.home' },
  tutors: { id: 'tutors.home' },
  car_insurance: { id: 'car_insurance.home' },
  logistics: { id: 'logistics.home' },
  demand_intent: { id: 'demand.composer' },
  bread: { id: 'bread.home' },
  carpet_wash: { id: 'carpet.home' },
  milk: { id: 'milk.home' },
  oil_change: { id: 'oil_change.home' },
  circles: { id: 'relatives.home' },
  ev_charging: { id: 'ev.map' },
});

/** Очиқ хизматлар (сервер жадвалидаги тартибда). */
function openModules(ctx) {
  const out = [];
  for (const id of Object.keys(i18n.MODULE_NAMES)) {
    if (!ctx.isModuleOpen(id)) continue;
    const row = { id, name: i18n.moduleName(id, ctx.lang) };
    const tgt = MODULE_HOME_TARGET[id];
    if (tgt) row.target = tgt.params ? { id: tgt.id, params: { ...tgt.params } } : { id: tgt.id };
    out.push(row);
  }
  return out;
}

const modulesOpen = {
  id: 'ava.modules_open',
  kind: 'read',
  level: 0,
  modules: [],
  stageMin: 'public',
  description: 'List AVA services that are open for this user in their current district (id, localized name, and the '
    + 'navigation target to open it). Use it before suggesting a service you are not sure is available.',
  parameters: { type: 'object', properties: {}, additionalProperties: false },
  handler: async (ctx) => ({ data: { district: ctx.districtId || null, services: openModules(ctx) } }),
};

const TARGET_IDS = Object.freeze(Object.keys(C.TARGETS));

/** Модел сарлавҳа бермаса: модул номи; модулсиз нишонлар — ҳамён / буюртмалар / бозор номи. */
function defaultTitle(targetId, def, params, lang) {
  if (targetId === 'price_search.home') return i18n.t(lang, 'price_search_title'); // chatgpt модули — шу чатнинг ўзи
  if (def.module) return i18n.moduleName(def.module, lang) || 'AVA';
  if (targetId === 'wallet.home') return i18n.t(lang, 'wallet_title');
  if (targetId === 'market.home') {
    const m = Object.keys(MODULE_HOME_TARGET).find((k) => {
      const tg = MODULE_HOME_TARGET[k];
      return tg.id === 'market.home' && tg.params && tg.params.marketId === params.marketId;
    });
    return (m && i18n.moduleName(m, lang)) || 'AVA';
  }
  return i18n.t(lang, 'orders_title');
}

const avaOpen = {
  id: 'ava.open',
  kind: 'navigate',
  level: 2,
  modules: [],
  stageMin: 'public',
  description: 'Show the user a card with an «Open» button that opens an AVA screen. Pass a target id and its params. '
    + 'Object ids (orderId, itemId, restaurantId, listingId, groupId, productId, adId, bookingId, tripId, marketId …) '
    + 'must come from earlier tool results in this conversation turn — never invent them. Opening never creates '
    + 'an order or payment. Params: intercity.search {from, to} (city names), aralash.home / price_search.home {query}, '
    + 'jobs.home {kind: ad|service}, tutors.home {subject}, demand.composer {intent}.',
  parameters: {
    type: 'object',
    properties: {
      target: { type: 'string', enum: TARGET_IDS, description: 'Navigation target id.' },
      params: {
        type: 'object',
        description: 'Target params (strings). Only params allowed for this target are kept.',
        additionalProperties: { type: 'string' },
      },
      title: { type: 'string', description: 'Short card title in the user language (≤ 60 chars). Optional.' },
    },
    required: ['target'],
    additionalProperties: false,
  },
  handler: async (ctx, args) => {
    const id = String(args.target || '');
    const def = Object.prototype.hasOwnProperty.call(C.TARGETS, id) ? C.TARGETS[id] : null;
    if (!def) throw Object.assign(new Error('target'), { code: 'TARGET_UNKNOWN' });
    if (def.module && !ctx.isModuleOpen(def.module)) throw Object.assign(new Error('closed'), { code: 'MODULE_CLOSED' });
    const raw = args.params && typeof args.params === 'object' && !Array.isArray(args.params) ? args.params : {};
    const params = {};
    for (const key of def.params) {
      if (raw[key] == null || raw[key] === '') continue;
      const v = String(raw[key]).trim();
      // id-параметр — фақат шу навбатда асбоб натижасида кўринган қиймат (модел id ўйлаб топмасин; §5 «ids exist»).
      if (ID_PARAMS.has(key) && !(ctx.seenIds && ctx.seenIds.has(v))) {
        throw Object.assign(new Error('id'), { code: 'ID_NOT_FROM_TOOLS' });
      }
      params[key] = v;
    }
    for (const key of def.req || []) {
      if (!params[key]) throw Object.assign(new Error('param'), { code: 'PARAM_REQUIRED' });
    }
    const title = String(args.title || '').trim() || defaultTitle(id, def, params, ctx.lang);
    return {
      data: { opened: id },
      cards: [{ type: 'open', title, target: { id, params } }],
    };
  },
};

/** search_index ёзуви → шартнома нишони (телефонсиз). Номаълум тур → null. */
function entryTarget(e) {
  const sid = String(e.sourceId || '');
  const title = String(e.title || '').slice(0, 80);
  switch (e.type) {
    case 'service': {
      const tgt = MODULE_HOME_TARGET[e.moduleId === 'platform' ? 'wholesale_market' : e.moduleId];
      return tgt ? { id: tgt.id, params: { ...(tgt.params || {}) } } : null;
    }
    case 'intercity_route': {
      const g = e.geo || {};
      return { id: 'intercity.search', params: { ...(g.from ? { from: String(g.from) } : {}), ...(g.to ? { to: String(g.to) } : {}) } };
    }
    case 'local_place': return { id: 'local_taxi.home', params: {} };
    case 'platform_product': return { id: 'wholesale.home', params: {} };
    case 'market_ad':
    case 'shop': return title ? { id: 'aralash.home', params: { query: title } } : null;
    case 'shop_item': return sid ? { id: 'shop.item', params: { itemId: sid } } : null;
    case 'job': return sid ? { id: 'jobs.home', params: { adId: sid } } : null;
    case 'bread_product': return sid ? { id: 'bread.home', params: { productId: sid } } : null;
    case 'yuk_listing': return sid ? { id: 'yuk_intercity.home', params: { listingId: sid } } : null;
    case 'restaurant': return sid ? { id: 'restaurant.page', params: { restaurantId: sid } } : null;
    default: return null;
  }
}

const SEARCH_MAX = 8;
const SEARCH_FETCH = 60;

const searchCatalog = {
  id: 'search.catalog',
  kind: 'read',
  level: 1,
  modules: [],
  stageMin: 'public',
  description: 'Search the public AVA catalog index (services, shop items, restaurants, bread, jobs, cargo listings, '
    + 'intercity routes). Returns up to 8 compact results with a navigation target each. Prices, when present, are the '
    + 'listed catalog price in UZS; the final price is shown in the app.',
  parameters: {
    type: 'object',
    properties: {
      query: { type: 'string', description: 'Search words in any script (2–80 chars).' },
      limit: { type: 'integer', minimum: 1, maximum: SEARCH_MAX },
    },
    required: ['query'],
    additionalProperties: false,
  },
  handler: async (ctx, args) => {
    const query = String(args.query || '').replace(/\s+/g, ' ').trim().slice(0, 80);
    if (query.length < 2) throw Object.assign(new Error('query'), { code: 'QUERY_TOO_SHORT' });
    const limit = Math.min(SEARCH_MAX, Math.max(1, Number.isInteger(args.limit) ? args.limit : 6));
    const tokens = buildSearchIndexTokens(query).slice(0, 10); // array-contains-any ≤ 10 (Firestore)
    if (!tokens.length) return { data: { query, results: [] } };
    const snap = await ctx.db.collection('search_index')
      .where('active', '==', true)
      .where('searchTokens', 'array-contains-any', tokens)
      .limit(SEARCH_FETCH)
      .get();
    const tokenSet = new Set(tokens);
    const scored = [];
    for (const doc of snap.docs) {
      const e = doc.data() || {};
      const target = entryTarget(e);
      if (!target) continue;
      const def = C.TARGETS[target.id];
      if (def.module && !ctx.isModuleOpen(def.module)) continue;
      const hits = (Array.isArray(e.searchTokens) ? e.searchTokens : []).filter((x) => tokenSet.has(x)).length;
      const row = {
        type: String(e.type || ''),
        title: String(e.title || '').slice(0, 120),
        target,
      };
      const sub = String(e.subtitle || '').slice(0, 120);
      if (sub) row.subtitle = sub;
      if (Number.isSafeInteger(e.price) && e.price > 0) row.price = e.price;
      if (def.module) row.module = def.module;
      scored.push({ row, score: hits * 100 + (Number(e.priorityBoost) || 0) });
    }
    scored.sort((a, b) => b.score - a.score || a.row.title.localeCompare(b.row.title));
    return { data: { query, results: scored.slice(0, limit).map((x) => x.row) } };
  },
};

const TASHKENT_OFFSET_MS = 5 * 60 * 60 * 1000;
const LEDGER_LIMIT = 10;
const CODE_RE = /^[A-Za-z0-9_]{1,40}$/;

/**
 * Ҳамён тарихи қатори → моделга хавфсиз қисм (Қ3 «Пулим нимага ечилди?», лид 2026-12-15). Ёзувчи —
 * settlement_ledger.js (`walletPost` → mirrorWalletInTx: type, amount, createdAt, + module/refType/debitCredit/meta/
 * note/createdBy; эски `postEntry`: type, amount, refType, refId, meta). Фақат тур, бутун сумма, debit/credit,
 * модул, refType ва Тошкент КУНИ. refId, meta, note, createdBy — ЙЎҚ (қарама-қарши томон телефони/номи бўлиши мумкин).
 */
function ledgerRow(x) {
  const ms = x && x.createdAt && typeof x.createdAt.toMillis === 'function' ? x.createdAt.toMillis() : 0;
  const row = {
    type: CODE_RE.test(String(x.type || '')) ? String(x.type) : 'other',
    amount: Number.isSafeInteger(x.amount) ? x.amount : null,
    day: ms ? new Date(ms + TASHKENT_OFFSET_MS).toISOString().slice(0, 10) : null,
  };
  if (x.debitCredit === 'debit' || x.debitCredit === 'credit') row.debitCredit = x.debitCredit;
  if (typeof x.module === 'string' && /^[a-z0-9_]{1,40}$/.test(x.module)) row.module = x.module;
  if (typeof x.refType === 'string' && CODE_RE.test(x.refType)) row.refType = x.refType;
  return row;
}

const walletBalance = {
  id: 'my.wallet_balance',
  kind: 'read',
  level: 1,
  modules: [],
  stageMin: 'public',
  description: 'Read the current user\'s AVA wallet balance, AVA bonus (integers, UZS) and their last 10 wallet history '
    + 'entries (type, amount — negative or debitCredit "debit" means money left the wallet —, module, refType, day). '
    + 'Use it for questions like "why was money taken from my wallet?". Nothing else is returned.',
  parameters: { type: 'object', properties: {}, additionalProperties: false },
  handler: async (ctx) => {
    const userDoc = ctx.db.collection('users').doc(ctx.uid);
    const snap = await userDoc.get();
    const u = snap.exists ? (snap.data() || {}) : {};
    const bonusBalance = Number.isSafeInteger(u.bonusBalance) ? u.bonusBalance : 0;
    const incentiveBalance = Number.isSafeInteger(u.incentiveBalance) ? u.incentiveBalance : 0;
    // Илова ҳам шу сўровни ишлатади (user_repository.dart: orderBy createdAt desc + limit) — бир майдонли
    // автоматик индекс, композит индекс керак эмас.
    let recent = [];
    let recentUnavailable = false;
    try {
      const led = await userDoc.collection('wallet_ledger').orderBy('createdAt', 'desc').limit(LEDGER_LIMIT).get();
      recent = led.docs.map((d) => ledgerRow(d.data() || {}));
    } catch (e) {
      recentUnavailable = true;
      if (ctx.log) ctx.log({ action: 'aiTool', tool: 'my.wallet_balance', result: 'partial', errorCode: 'WALLET_LEDGER_READ_FAILED' });
    }
    const cur = i18n.t(ctx.lang, 'currency');
    return {
      data: { bonusBalance, incentiveBalance, currency: 'UZS', recent, ...(recentUnavailable ? { recentUnavailable } : {}) },
      cards: [{
        type: 'open',
        title: i18n.t(ctx.lang, 'wallet_title'),
        lines: [
          { label: i18n.t(ctx.lang, 'wallet_main'), value: `${i18n.formatAmount(bonusBalance)} ${cur}`, amount: bonusBalance },
          ...(incentiveBalance > 0
            ? [{ label: i18n.t(ctx.lang, 'wallet_bonus'), value: `${i18n.formatAmount(incentiveBalance)} ${cur}`, amount: incentiveBalance }]
            : []),
        ],
        target: { id: 'wallet.home', params: {} },
      }],
    };
  },
};

module.exports = [modulesOpen, avaOpen, searchCatalog, walletBalance];
module.exports.MODULE_HOME_TARGET = MODULE_HOME_TARGET;
module.exports.entryTarget = entryTarget;
module.exports.ledgerRow = ledgerRow;
