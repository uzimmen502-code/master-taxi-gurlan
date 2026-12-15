/**
 * AVA AI домен воситалари (functions/ava_ai/tools/*.js) — соф тестлар, хотирадаги Firestore тақлиди (эмулятор шарт эмас).
 * Текширилади: эгалик, ҳолат фильтри, PII тозалиги (моделга кетадиган `data`), карточка шакли (шартнома §2–§4),
 * сўровлар фақат МАВЖУД индекслар бўйича (firestore.indexes.json), эски нарх қидируви жавоби ўзгармаган, origin 'ai'.
 *
 * Ишлатиш: node test/ava_ai_tools.test.js
 */
'use strict';

const assert = require('assert');
const { makeDb, FakeTs, queryIndexed, loadIndexes } = require('./helpers/ai_fake_db');
const contract = require('../ava_ai/contract');
const moduleGate = require('../module_gate');
const sm = require('../supermarket');
const { buildSearchTokens, shopItemTokens } = require('../market_search_tokens');
const priceSearchLib = require('../price_search');
const geoHash = require('../geo_hash');
const reports = require('../supermarket_reports');
const ordersTools = require('../ava_ai/tools/orders');
const commerceTools = require('../ava_ai/tools/commerce');
const actionTools = require('../ava_ai/tools/actions');
const planTools = require('../ava_ai/tools/plan');
const { t: tx, T: TEXTS, LANGS } = require('../ava_ai/domain/texts');

const ME = '998901112233';
const ME9 = '901112233';
const OTHER = '998904445566';
const NOW = Date.UTC(2026, 11, 15, 7, 0); // 12:00 Тошкент
const DAY = 86400000;
const ts = (ms) => new FakeTs(ms);
const INDEXES = loadIndexes();
const ALL_TOOLS = [...ordersTools, ...commerceTools, ...actionTools, ...planTools];
const tool = (id) => { const d = ALL_TOOLS.find((x) => x.id === id); currentKind = d ? d.kind : null; return d; };

// ── Карточка шартномаси (§2) — srv-core валидаторидан мустақил ──
const CARD_KEYS = ['id', 'type', 'module', 'title', 'subtitle', 'note', 'lines', 'total', 'target', 'action', 'rows', 'expiresAt', 'state'];
const ROW_KEYS = ['id', 'title', 'subtitle', 'value', 'amount', 'badge', 'target', 'action', 'state'];
const FORBIDDEN_PAYLOAD = ['clientRequestId', 'idempotencyKey', 'userName', 'userGender', 'userBirthDate', 'phone', 'userPhone', 'uid'];

function assertTarget(tg) {
  const def = contract.TARGETS[tg.id];
  assert.ok(def, `unknown target ${tg.id}`);
  for (const [k, v] of Object.entries(tg.params || {})) {
    assert.ok(def.params.includes(k), `param ${tg.id}.${k}`);
    assert.strictEqual(typeof v, 'string');
  }
  for (const r of def.req || []) assert.ok(tg.params && tg.params[r], `required ${tg.id}.${r}`);
}
function assertAction(a) {
  assert.ok(contract.ACTIONS[a.id], `unknown action ${a.id}`);
  assert.ok(a.payload && typeof a.payload === 'object');
  assert.ok(!('idemKey' in a) || a.idemKey === '', 'idemKey is srv-core\'s');
  for (const k of FORBIDDEN_PAYLOAD) assert.ok(!(k in a.payload), `payload must not carry ${k}`);
  if (a.expected) assert.ok(Number.isInteger(a.expected.amount));
}
// srv-core карточка валидатори (ava_ai/cards.js) — merge'дан кейин шу ерда бўлади; ҳозир AI_CARDS_PATH орқали қўшни нусха.
let srvCards = null;
try { srvCards = require(process.env.AI_CARDS_PATH || '../ava_ai/cards'); } catch (_) { srvCards = null; }
let currentKind = null;
function assertCard(c) {
  if (srvCards) {
    const r = srvCards.sanitizeCard(c, { isModuleOpen: () => true, nowMs: NOW, requireExpiresAt: currentKind === 'quote' });
    assert.ok(r.card, `srv-core validator dropped card ${c.id}: ${r.error}`);
    if (c.rows) assert.strictEqual((r.card.rows || []).length, c.rows.length, `srv-core dropped rows of ${c.id}`);
  }
  if (currentKind === 'quote') assert.ok(Number.isFinite(c.expiresAt), `quote card ${c.id} needs expiresAt`);
  if (c.type === 'open') assert.ok(c.target, 'open needs target');
  if (c.type === 'confirm') assert.ok(c.action, 'confirm needs action');
  if (['compare', 'status', 'plan'].includes(c.type)) assert.ok(c.rows && c.rows.length, `${c.type} needs rows`);
  for (const k of Object.keys(c)) assert.ok(CARD_KEYS.includes(k), `card key ${k}`);
  for (const [k, v] of Object.entries(c)) assert.ok(v !== undefined, `undefined ${k}`);
  assert.ok(contract.LIMITS.cardIdRe.test(c.id), `card id ${c.id}`);
  assert.ok(contract.CARD_TYPES.includes(c.type));
  assert.ok(typeof c.title === 'string' && c.title.length > 0);
  assert.ok(!/\{\w+\}/.test(c.title), 'unfilled template');
  assert.ok(c.state === undefined || contract.CARD_STATES.includes(c.state));
  if (c.target) assertTarget(c.target);
  if (c.action) assertAction(c.action);
  if (c.rows) {
    assert.ok(['compare', 'status', 'plan'].includes(c.type), `rows on ${c.type}`);
    assert.ok(c.rows.length <= contract.LIMITS.maxRowsPerCard);
    const ids = new Set();
    for (const r of c.rows) {
      for (const k of Object.keys(r)) assert.ok(ROW_KEYS.includes(k), `row key ${k}`);
      assert.ok(typeof r.id === 'string' && !ids.has(r.id)); ids.add(r.id);
      assert.ok(typeof r.title === 'string' && r.title.length);
      if (r.badge !== undefined) assert.ok(contract.ROW_BADGES.includes(r.badge));
      if (r.amount !== undefined) assert.ok(Number.isInteger(r.amount));
      if (r.target) assertTarget(r.target);
      if (r.action) assertAction(r.action);
    }
  }
  for (const l of c.lines || []) {
    assert.ok(typeof l.label === 'string' && l.label.length);
    if (l.amount !== undefined) assert.ok(Number.isInteger(l.amount));
  }
  if (c.total) { assert.ok(Number.isInteger(c.total.amount)); assert.strictEqual(c.total.currency, 'UZS'); }
  const priced = !!c.total || (c.action && c.action.expected) || (c.rows || []).some((r) => r.action && r.action.expected);
  if (priced) assert.ok(Number.isFinite(c.expiresAt), 'priced card needs expiresAt');
}
function assertNoPii(data, needles) {
  const s = JSON.stringify(data);
  for (const n of needles) assert.ok(!s.includes(n), `PII leak: ${n}`);
}
function assertQueriesIndexed(db) {
  for (const q of db.queries) assert.ok(queryIndexed(q, INDEXES), `query needs a new index: ${JSON.stringify(q)}`);
}

// ── Seed ──
function baseDb() {
  moduleGate.resetCache();
  const db = makeDb();
  db.seed('config/module_defaults', {
    enforce: true,
    modules: {
      supermarket: 'enabled', tv_market: 'enabled', wholesale_market: 'enabled', restaurants: 'enabled', intercity: 'enabled',
      realty: 'enabled', demand_intent: 'enabled', chatgpt: 'enabled', local_taxi: 'enabled', marshrut: 'enabled',
    },
  });
  db.seed(`users/${ME}`, { districtId: 'gurlan', regionId: 'xorazm', role: 'user', name: 'Мен', address: { lat: 41.84, lng: 60.39, mfy: 'Навоий МФЙ', street: 'Пахтакор', house: '7' } });
  db.seed('geo_districts/gurlan', { regionId: 'xorazm' });
  db.seed('settings/app', { platformDeliveryFeePercent: 10, platformDeliveryFeeVersion: 1, realtyAlertMaxActive: 3 });
  db.seed('settings/supermarket', { weighHoldBps: 1000 });
  db.seed('settings/sm_markup', { version: 1, groups: { rice: 1000 } });
  const offer = (name, extra) => ({ smStatus: 'active', smGroupId: 'rice', price: 12000, stock: 100, unit: 'kg', qtyStep: 1, name, searchTokens: buildSearchTokens([name]), ...extra });
  db.seed('platform_products/prod_p1', offer('Гуруч Лазер', {}));
  db.seed('platform_products/prod_p2', offer('Гуруч арзон', { price: 9000, smPartnerKey: 'k1', smRegionId: 'toshkent' }));
  db.seed('platform_products/prod_p3', offer('Гуруч намуна', { price: 5000, smSample: true }));
  db.seed('platform_products/prod_p4', offer('Гуруч тугаган', { price: 6000, stock: 0 }));
  db.seed('platform_products/prod_p5', offer('Гуруч девзира', { price: 11000, weighed: true, qtyStep: 0.5, smPartnerKey: 'k2', smRegionId: 'xorazm' }));
  db.seed('platform_products/prod_p6', offer('Сут 1 л', { smGroupId: 'milk', price: 9000, unit: 'piece' }));
  return db;
}
const ctxOf = (db, extra = {}) => ({ db, uid: ME, phone: ME, districtId: 'gurlan', cfg: {}, lang: 'uz_Cyrl', now: NOW, log: () => {}, ...extra });

const tests = [];
const test = (name, fn) => tests.push({ name, fn });

// ══════════════════════ таърифлар ══════════════════════

function assertStrictSchema(s, where) {
  if (s.type === 'object' || (Array.isArray(s.type) && s.type.includes('object'))) {
    assert.strictEqual(s.additionalProperties, false, `${where}: additionalProperties false`);
    assert.deepStrictEqual([...(s.required || [])].sort(), Object.keys(s.properties || {}).sort(), `${where}: all properties required (strict)`);
    for (const [k, v] of Object.entries(s.properties || {})) assertStrictSchema(v, `${where}.${k}`);
  }
  if (s.items) assertStrictSchema(s.items, `${where}[]`);
}

test('tool defs: shape, unique ids, strict-compatible schemas', () => {
  const ids = new Set();
  for (const d of ALL_TOOLS) {
    assert.ok(!ids.has(d.id), d.id); ids.add(d.id);
    assert.ok(/^[a-z_]+\.[a-z_]+$/.test(d.id), d.id);
    assert.ok(['read', 'quote', 'navigate', 'prepare', 'call', 'plan'].includes(d.kind));
    assert.ok(Number.isInteger(d.level) && d.level >= 0 && d.level <= 4);
    assert.ok(Array.isArray(d.modules));
    assert.strictEqual(d.stageMin, 'public', 'srv-core: internal = testers only');
    assert.ok(typeof d.description === 'string' && d.description.length > 20);
    assert.strictEqual(typeof d.handler, 'function');
    assertStrictSchema(d.parameters, d.id);
  }
  assert.ok(!ids.has('core'), 'core.js belongs to srv-core');
  assert.strictEqual(ALL_TOOLS.length, 15);
});

test('texts: every key has 3 languages and fills vars', () => {
  for (const [k, row] of Object.entries(TEXTS)) {
    assert.strictEqual(row.length, 3, k);
    for (const s of row) assert.ok(typeof s === 'string' && s.length, k);
  }
  for (const l of LANGS) assert.ok(!tx(l, 'sm_title', { q: 'x' }).includes('{'));
  assert.strictEqual(tx('xx', 'svc_supermarket'), TEXTS.svc_supermarket[0]);
});

// ══════════════════════ my.orders_active ══════════════════════

function seedOrders(db) {
  const c = (h) => ts(NOW - h * 3600000);
  db.seed('trips/t1', { userPhone: ME, taxiType: 'local', status: 'searching', expiresAt: ts(NOW + 600000), createdAt: c(1), fromAddr: 'Уйим, Пахтакор 7' });
  db.seed('trips/t2', { userPhone: OTHER, taxiType: 'local', status: 'searching', createdAt: c(1) });
  db.seed('trips/t3', { userPhone: ME9, taxiType: 'marshrut', status: 'accepted', createdAt: c(2) });
  db.seed('trips/t4', { userPhone: ME, taxiType: 'local', status: 'completed', createdAt: c(3) });
  db.seed('trips/t5', { userPhone: ME, taxiType: 'local', status: 'searching', expiresAt: ts(NOW - 1000), createdAt: c(4) });
  db.seed('intercity_bookings/b1', { userPhone: ME, status: 'confirmed', createdAt: c(5), totalAmount: 120000, driverName: 'Алишер', driverPhone: '998907777777' });
  db.seed('intercity_bookings/b2', { userPhone: ME, status: 'cancelled', createdAt: c(5) });
  db.seed('orders/o1', { type: 'platform', subtype: 'supermarket', userPhone: ME, status: 'new', total: 50000, createdAt: c(6), address: 'Пахтакор 7' });
  db.seed('orders/o2', { type: 'restaurant', userPhone: ME, restaurantStatus: 'placed', status: 'new', itemsTotal: 70000, deliveryFee: 9000, createdAt: c(7) });
  db.seed('orders/o3', { type: 'platform', subtype: 'supermarket', userPhone: ME, status: 'delivered', createdAt: c(8) });
  db.seed('orders/o4', { type: 'platform', subtype: 'supermarket', userPhone: OTHER, status: 'new', createdAt: c(1) });
  db.seed('wholesale_orders/w1', { buyerId: ME, status: 'placed', createdAt: c(9) });
  db.seed('demands/d1', { ownerId: ME, status: 'active', createdAt: c(10), timeWindow: { expiresAt: ts(NOW + DAY) } });
  db.seed('insurance_requests/i1', { uid: ME, status: 'requested', price: 300000, createdAt: c(11) });
  db.seed('carpet_wash_orders/cw1', { customerPhone: ME, status: 'completed', createdAt: c(12) });
}

test('my.orders_active: own active only, statuses, targets, PII-free, indexed', async () => {
  const db = baseDb();
  seedOrders(db);
  const res = await tool('my.orders_active').handler(ctxOf(db), { filter: 'all' });
  assert.strictEqual(res.data.ok, true);
  const ids = res.data.orders.map((o) => o.id);
  assert.deepStrictEqual(ids, ['t1', 't3', 'b1', 'o1', 'o2', 'w1', 'd1', 'i1']);
  assert.deepStrictEqual(res.data.orders.map((o) => o.module), ['local_taxi', 'marshrut', 'intercity', 'supermarket', 'restaurants', 'wholesale_market', 'demand_intent', 'car_insurance']);
  assert.strictEqual(res.data.orders[2].amount, 120000);
  assert.strictEqual(res.data.orders[4].amount, 79000);
  assert.strictEqual(res.data.orders[0].createdDay, '2026-12-15');
  const card = res.cards[0];
  assertCard(card);
  assert.strictEqual(card.type, 'status');
  assert.deepStrictEqual(card.rows.map((r) => r.target && r.target.id), ['order.local_taxi', 'marshrut.home', 'order.intercity', 'order.supermarket', 'order.restaurant', 'order.wholesale', undefined, 'car_insurance.home']);
  assert.strictEqual(card.rows[0].title, 'Маҳаллий такси');
  assert.strictEqual(card.rows[0].subtitle, 'Ҳайдовчи қидирилмоқда');
  assertNoPii(res.data, [ME, ME9, OTHER, 'Пахтакор', 'Алишер', '998907777777', '41.84']);
  assertQueriesIndexed(db);
  assert.ok(db.queries.every((q) => !q.limit || q.limit <= 5));
});

test('my.orders_active: filter + empty + language', async () => {
  const db = baseDb();
  seedOrders(db);
  const res = await tool('my.orders_active').handler(ctxOf(db, { lang: 'ru' }), { filter: 'taxi' });
  assert.deepStrictEqual(res.data.orders.map((o) => o.id), ['t1', 't3', 'b1']);
  assert.strictEqual(res.cards[0].rows[0].title, 'Местное такси');
  const empty = await tool('my.orders_active').handler(ctxOf(baseDb(), { lang: 'uz_Latn' }), { filter: 'all' });
  assert.strictEqual(empty.data.count, 0);
  assert.strictEqual(empty.cards[0].title, TEXTS.orders_none[1]);
  assertCard(empty.cards[0]);
});

test('my.orders_active: old (>30 d) orders skipped; bread legacy type', async () => {
  const db = baseDb();
  db.seed('orders/old', { type: 'platform', subtype: 'supermarket', userPhone: ME, status: 'new', createdAt: ts(NOW - 40 * DAY) });
  db.seed('orders/br', { userPhone: `+${ME}`, status: 'accepted', createdAt: ts(NOW - 3600000) });
  const res = await tool('my.orders_active').handler(ctxOf(db), { filter: 'other' });
  assert.deepStrictEqual(res.data.orders.map((o) => [o.id, o.module]), [['br', 'bread']]);
  assert.strictEqual(res.cards[0].rows[0].target.id, 'orders.all');
});

// ══════════════════════ sm.search ══════════════════════

test('sm.search: sellable + region + markup price; checkout = placeSupermarketOrder math', async () => {
  const db = baseDb();
  const res = await tool('sm.search').handler(ctxOf(db), { query: 'guruch', qty: 2 });
  assert.strictEqual(res.data.ok, true);
  // p2 (бошқа вилоят), p3 (намуна), p4 (қолдиқ 0) — чиқмайди; нарх = устама +10 %, 100 га юқорига.
  assert.deepStrictEqual(res.data.results.map((r) => [r.productId, r.price]), [['prod_p5', 12100], ['prod_p1', 13200]]);
  // p5 тортиладиган, қадам 0.5: 2 кг → goods 24200, fee 10 % = 2420, ушлаб туриш 10 % = 2420.
  assert.deepStrictEqual(res.data.checkout, { productId: 'prod_p5', qty: 2, goods: 24200, deliveryFee: 2420, weighHold: 2420, total: 29040 });
  const card = res.cards[0];
  assertCard(card);
  assert.strictEqual(card.type, 'compare');
  assert.deepStrictEqual(card.action.payload, { items: [{ productId: 'prod_p5', qtyMilli: 2000 }], origin: 'ai' });
  assert.strictEqual(card.action.expected.amount, 29040);
  assert.strictEqual(card.total.amount, 29040);
  assert.strictEqual(card.rows[0].badge, 'best');
  assert.deepStrictEqual(card.rows[0].target, { id: 'supermarket.group', params: { groupId: 'rice' } });
  assert.ok(card.note.includes('Тортиладиган'));
  // Ўша сумма — ҳақиқий priceSupermarketOrder (устама қўлланган таклиф) билан.
  const smMarkup = require('../sm_markup');
  const applied = smMarkup.applyMarkupToOffer(smMarkup.markupOf({ groups: { rice: 1000 } }), 'prod_p5', db.read('platform_products/prod_p5'));
  const ref = sm.priceSupermarketOrder({ items: [{ productId: 'prod_p5', qMilli: 2000 }], products: { prod_p5: applied }, feeBp: 1000, hold: sm.holdSpecOfSettings({ weighHoldBps: 1000 }) });
  assert.strictEqual(ref.hold, 29040);
  assertNoPii(res.data, [ME, ME9, '41.84', 'k2']);
  assertQueriesIndexed(db);
  const q = db.queries.find((x) => x.collection === 'platform_products');
  assert.deepStrictEqual(q.filters, [{ field: 'smStatus', op: '==' }, { field: 'searchTokens', op: 'array-contains' }]);
});

test('sm.search: Cyrillic query, qty rounds up to step, unknown region excludes region-tagged offers', async () => {
  const db = baseDb();
  db.seed('geo_districts/gurlan', {}); // вилоят номаълум
  const res = await tool('sm.search').handler(ctxOf(db), { query: 'гуруч', qty: null });
  assert.deepStrictEqual(res.data.results.map((r) => r.productId), ['prod_p1']);
  assert.deepStrictEqual(res.cards[0].action.payload.items, [{ productId: 'prod_p1', qtyMilli: 1000 }]);
  const res2 = await tool('sm.search').handler(ctxOf(baseDb()), { query: 'guruch', qty: 1.2 });
  assert.deepStrictEqual(res2.cards[0].action.payload.items, [{ productId: 'prod_p5', qtyMilli: 1500 }]);
});

test('sm.search: stock too low → no action; no district → open card; nothing found', async () => {
  const db = baseDb();
  const res = await tool('sm.search').handler(ctxOf(db), { query: 'guruch', qty: 500 });
  assert.ok(!res.cards[0].action);
  assert.ok(res.cards[0].note.includes(TEXTS.sm_stock_low[0]));
  const db2 = baseDb();
  db2.seed(`users/${ME}`, { role: 'user' });
  const r2 = await tool('sm.search').handler(ctxOf(db2, { districtId: '' }), { query: 'guruch', qty: null });
  assert.strictEqual(r2.data.reason, 'district_required');
  assertCard(r2.cards[0]);
  const r3 = await tool('sm.search').handler(ctxOf(baseDb()), { query: 'олма', qty: null });
  assert.deepStrictEqual(r3.data.results, []);
  assertCard(r3.cards[0]);
});

// ══════════════════════ price.compare ══════════════════════

function seedMarket(db) {
  db.seed('tv_shop_items/s1', { status: 'active', market: '', kind: 'product', title: 'Гуруч девзира бозордан', description: '', price: 15000, createdAt: ts(NOW - 3600000), districtId: 'gurlan', regionId: 'xorazm', ownerPhone: '998906666666', ownerName: 'Ҳасан ака', searchTokens: shopItemTokens({ title: 'Гуруч девзира бозордан' }) });
  db.seed('settings/assistant', { priceSearchStage: 'public' });
}

test('price.compare: Plus user gets SM + market rows; legacy price search output has no SM offers', async () => {
  const db = baseDb();
  seedMarket(db);
  db.seed(`users/${ME}`, { ...db.read(`users/${ME}`), assistantPaidUntil: ts(NOW + DAY) });
  const res = await tool('price.compare').handler(ctxOf(db), { query: 'guruch' });
  assert.strictEqual(res.data.marketSources, 'ok');
  const src = res.data.results.map((r) => `${r.source}:${r.id}`);
  assert.ok(src.includes('supermarket:prod_p5') && src.includes('supermarket:prod_p1') && src.includes('market:s1'), src.join());
  // СМ қатори: 1 қадам (p5: 0.5 кг) товар + етказиш.
  const p5 = res.data.results.find((r) => r.id === 'prod_p5');
  assert.deepStrictEqual([p5.goods, p5.deliveryFee, p5.total], [6050, 605, 6655]);
  // Етказиш номаълум бозор қатори охирида, кулранг.
  const card = res.cards[0];
  assertCard(card);
  assert.strictEqual(card.rows[0].badge, 'best');
  const last = card.rows[card.rows.length - 1];
  assert.strictEqual(last.target.id, 'shop.item');
  assert.strictEqual(last.badge, 'gray');
  assertNoPii(res.data, ['Ҳасан', '998906666666', ME, '41.84']);
  // ЭСКИ ҳисоб (assistantPriceSearch ишлатадиган) — ўша базада СМ таклифи йўқ, шакл ўзгармаган.
  const legacy = await priceSearchLib.createPriceSearch({ db, now: () => new Date(NOW) }).search({ query: 'guruch', buyer: { districtId: 'gurlan' } });
  assert.deepStrictEqual(legacy.offers.map((o) => o.id), ['s1']);
  assert.deepStrictEqual(Object.keys(legacy.offers[0]).sort(), ['businessId', 'delivery', 'goodsTotal', 'id', 'kind', 'listedAt', 'matchedAll', 'moq', 'ownerPhone', 'packLabel', 'packsCount', 'photoUrl', 'price', 'priceFrom', 'priceUnit', 'qty', 'sellerDistrictId', 'sellerName', 'sellerRegionId', 'source', 'sponsored', 'title', 'total', 'totalFrom', 'unit'].sort());
  assertQueriesIndexed(db);
});

test('price.compare: Plus talab qilinmaydi (ega S3); priceSearchStage off → faqat SM (fail-closed)', async () => {
  const db = baseDb();
  seedMarket(db);
  const res = await tool('price.compare').handler(ctxOf(db), { query: 'guruch' });
  assert.strictEqual(res.data.marketSources, 'ok', 'Plus\'siz ham bozor/ulgurji manbasi');
  assert.ok(res.data.results.some((r) => r.source !== 'supermarket'), 'bozor taklifi bor');
  db.seed('settings/assistant', { priceSearchStage: 'off' });
  const r2 = await tool('price.compare').handler(ctxOf(db), { query: 'guruch' });
  assert.strictEqual(r2.data.marketSources, 'stage_off');
  // Модул ёпиқ (конфиг йўқ = unknown) → AI учун ёпиқ: ҳеч қайси манба йўқ.
  const db3 = baseDb();
  db3._store.delete('config/module_defaults');
  moduleGate.resetCache();
  const r3 = await tool('price.compare').handler(ctxOf(db3), { query: 'guruch' });
  assert.deepStrictEqual([r3.data.results.length, r3.data.marketSources], [0, 'closed']);
});

// ══════════════════════ holiday.basket_build ══════════════════════

function seedHoliday(db) {
  db.seed('holiday_occasions/birthday', { id: 'birthday', kind: 'birthday', stage: 'public', order: 1, names: { uz_Cyrl: 'Туғилган кун', uz_Latn: 'Tuğilgan kun', ru: 'День рождения' } });
  db.seed('holiday_occasions/secret', { id: 'secret', kind: 'holiday', stage: 'internal', order: 2, names: { uz_Cyrl: 'Ички' } });
  db.seed('holiday_baskets/bd_simple', { id: 'bd_simple', occasionId: 'birthday', tier: 'simple', active: true, baseGuests: 4, names: { uz_Cyrl: 'Оддий' }, items: [{ groupId: 'rice', qtyPerGuest: 0.5 }, { groupId: 'milk', qty: 2 }] });
  db.seed('holiday_baskets/sec_b', { id: 'sec_b', occasionId: 'secret', tier: 'simple', active: true, baseGuests: 2, names: { uz_Cyrl: 'Махфий' }, items: [{ groupId: 'rice', qty: 1 }] });
  db.seed('taxonomy/supermarket', { categories: [{ id: 'food', groups: [{ id: 'rice', unit: 'kg' }, { id: 'milk', unit: 'piece' }] }] });
}

test('holiday.basket_build: list visible baskets, then build with checkout prefill', async () => {
  const db = baseDb();
  seedHoliday(db);
  const list = await tool('holiday.basket_build').handler(ctxOf(db), { basket_id: null, occasion_id: null, guests: null, budget: null });
  assert.deepStrictEqual(list.data.baskets.map((b) => b.basketId), ['bd_simple']);
  assertCard(list.cards[0]);
  assert.deepStrictEqual(list.cards[0].rows[0].target, { id: 'holiday.basket', params: { occasionId: 'birthday' } });
  const res = await tool('holiday.basket_build').handler(ctxOf(db), { basket_id: 'bd_simple', occasion_id: null, guests: 6, budget: null });
  assert.strictEqual(res.data.ok, true);
  assert.strictEqual(res.data.guests, 6);
  const card = res.cards[0];
  assertCard(card);
  assert.strictEqual(card.type, 'confirm');
  assert.deepStrictEqual(card.action.payload, { basketId: 'bd_simple', guests: 6 });
  assert.strictEqual(card.action.expected.amount, res.data.total);
  assert.strictEqual(card.total.amount, res.data.goods + res.data.deliveryFee);
  // Махфий (internal) байрам — оддий фойдаланувчига йўқ.
  const denied = await tool('holiday.basket_build').handler(ctxOf(db), { basket_id: 'sec_b', occasion_id: null, guests: null, budget: null });
  assert.deepStrictEqual(denied.data, { ok: false, reason: 'NOT_AVAILABLE' });
  assertQueriesIndexed(db);
});

// ══════════════════════ restaurant.find ══════════════════════

function seedRestaurants(db, stage = 'public') {
  db.seed('module_config/restaurants_all', { restaurants: { stage, testerIds: [] } });
  const dish = (rid, iid, name, price, rname, lat, lng) => db.seed(`restaurant_dish_index/${rid}_${iid}`, {
    restaurantId: rid, itemId: iid, name, price, sections: ['all', 'national'], restaurantName: rname,
    restaurantLat: lat, restaurantLng: lng, geo4: geoHash.encode(lat, lng, 4),
  });
  dish('r1', 'm1', 'Палов', 35000, 'Навруз кафеси', 41.845, 60.395);
  dish('r1', 'm2', 'Сомса', 8000, 'Навруз кафеси', 41.845, 60.395);
  dish('demo1', 'm1', 'Палов намуна', 30000, 'Намуна кафе', 41.842, 60.392);
  dish('demo1', 'm2', 'Сомса намуна', 5000, 'Намуна кафе', 41.842, 60.392);
  dish('far', 'm1', 'Палов', 20000, 'Узоқ ош', 43.0, 62.0);
  db.seed('restaurants/r1', { status: 'approved', name: 'Навруз кафеси', ownerUid: '998900000009' });
  db.seed('restaurants/r1/menu_items/m1', { name: 'Палов', price: 35000, available: true });
  db.seed('restaurants/r1/menu_items/m2', { name: 'Сомса', price: 8000, available: true, qtyTiers: [{ minQty: 5, price: 7000 }] });
  db.seed('restaurants/demo1', { status: 'approved', isDemo: true, name: 'Намуна кафе' });
  db.seed('restaurants/demo1/menu_items/m1', { name: 'Палов намуна', price: 30000 });
}

test('restaurant.find: nearby matches, demo skipped for checkout, menu prices + tiers', async () => {
  const db = baseDb();
  seedRestaurants(db);
  const res = await tool('restaurant.find').handler(ctxOf(db), { query: 'палов', items: [{ name: 'палов', qty: 2 }, { name: 'somsa', qty: 5 }], restaurant_id: null });
  assert.strictEqual(res.data.ok, true);
  assert.ok(!res.data.restaurants.some((r) => r.restaurantId === 'far'), 'radius 20 km');
  assert.deepStrictEqual(res.data.checkout, { restaurantId: 'r1', itemsTotal: 2 * 35000 + 5 * 7000, items: [{ itemId: 'm1', qty: 2 }, { itemId: 'm2', qty: 5 }], belowMinOrder: false });
  const co = res.cards[0];
  assertCard(co);
  assert.strictEqual(co.action.id, 'restaurant.checkout');
  assert.deepStrictEqual(co.action.payload, { restaurantId: 'r1', items: [{ itemId: 'm1', qty: 2 }, { itemId: 'm2', qty: 5 }] });
  assertCard(res.cards[1]);
  assert.strictEqual(res.cards[1].rows[0].target.id, 'restaurant.page');
  assertNoPii(res.data, ['41.84', '998900000009', ME]);
  assertQueriesIndexed(db);
});

test('restaurant.find: internal stage blocks non-tester; no saved GPS → open card', async () => {
  const db = baseDb();
  seedRestaurants(db, 'internal');
  const res = await tool('restaurant.find').handler(ctxOf(db), { query: 'палов', items: null, restaurant_id: null });
  assert.deepStrictEqual(res.data, { ok: false, reason: 'MODULE_INTERNAL_ONLY' });
  const db2 = baseDb();
  seedRestaurants(db2);
  db2.seed(`users/${ME}`, { districtId: 'gurlan' });
  const r2 = await tool('restaurant.find').handler(ctxOf(db2), { query: 'палов', items: null, restaurant_id: null });
  assert.strictEqual(r2.data.reason, 'location_unknown');
  assertCard(r2.cards[0]);
  assert.strictEqual(r2.cards[0].target.id, 'restaurants.list');
});

// ══════════════════════ intercity.drivers ══════════════════════

test('intercity.drivers: route segment, seats, own ad excluded, payload fields, no driver PII', async () => {
  const db = baseDb();
  const today = '2026-12-15';
  const d = (id, extra) => db.seed(`intercity_drivers/${id}`, { isActive: true, scheduleDate: today, price: 250000, seats: 3, hour: 20, minute: 30, phone: '998907777777', name: 'Алишер', car: 'Cobalt', plate: '90A123AA', ...extra });
  d('dr1', { stops: ['Хоразм • Гурлан', 'Урганч', 'Тошкент ш.'] });
  d('dr2', { stops: ['Хоразм • Гурлан', 'Тошкент ш.'], phone: ME, price: 100 });
  d('dr3', { stops: ['Гурлан', 'Тошкент'], seats: 1 });
  d('dr4', { stops: ['Тошкент ш.', 'Хоразм • Гурлан'] });
  d('dr5', { from: 'Гурлан', to: 'Тошкент', hour: 6, minute: 0, price: 230000 });
  d('dr6', { stops: ['Гурлан', 'Тошкент'], scheduleDate: '2026-12-16' });
  const res = await tool('intercity.drivers').handler(ctxOf(db), { from: 'Gurlan', to: 'Toshkent', date: 'today', passengers: 2 });
  assert.deepStrictEqual(res.data.rides.map((r) => r.driverId), ['dr5', 'dr1']);
  const card = res.cards[0];
  assertCard(card);
  const a = card.rows[1].action;
  assert.strictEqual(a.id, 'intercity.book');
  assert.deepStrictEqual(Object.keys(a.payload).sort(), ['departureTimeMs', 'driverId', 'fromCity', 'passengers', 'pricePerSeat', 'toCity']);
  assert.deepStrictEqual(a.payload, { driverId: 'dr1', passengers: 2, pricePerSeat: 250000, fromCity: 'Gurlan', toCity: 'Toshkent', departureTimeMs: Date.UTC(2026, 11, 15, 15, 30) });
  assert.strictEqual(a.expected.amount, 500000);
  assert.strictEqual(card.rows[0].badge, 'best');
  assert.deepStrictEqual(card.target, { id: 'intercity.search', params: { from: 'Gurlan', to: 'Toshkent' } });
  assertNoPii({ data: res.data, card }, ['Алишер', '998907777777', '90A123AA', ME]);
  assertQueriesIndexed(db);
  const tomorrow = await tool('intercity.drivers').handler(ctxOf(db), { from: 'Гурлан', to: 'Тошкент', date: 'tomorrow', passengers: null });
  assert.deepStrictEqual(tomorrow.data.rides.map((r) => r.driverId), ['dr6']);
});

// ══════════════════════ wholesale.find ══════════════════════

test('wholesale.find: pack + tier price, china/own excluded, checkout payload', async () => {
  const db = baseDb();
  const w = (id, extra) => db.seed(`wholesale_products/${id}`, { status: 'active', title: 'Ун 50 кг', searchTokens: buildSearchTokens(['Ун 50 кг']), sellerId: '998905555555', sellerCompanyName: 'Ун савдо', unit: 'қоп', ...extra });
  w('w1', { packs: [{ id: 'p1', label: '50 кг қоп', priceTiers: [{ minQty: 10, price: 300000 }, { minQty: 50, price: 280000 }], minOrderQty: 10 }] });
  w('w2', { market: 'china', priceTiers: [{ minQty: 1, price: 1000 }] });
  w('w3', { sellerId: ME, priceTiers: [{ minQty: 1, price: 2000 }] });
  w('w4', { priceTiers: [{ minQty: 1, price: 320000 }] });
  const res = await tool('wholesale.find').handler(ctxOf(db), { query: 'ун', qty: null });
  assert.deepStrictEqual(res.data.results.map((r) => [r.productId, r.packId, r.qty, r.unitPrice, r.goods]), [['w1', 'p1', 10, 300000, 3000000], ['w4', 'default', 1, 320000, 320000]]);
  assertCard(res.cards[0]);
  assert.deepStrictEqual(res.cards[0].rows[0].action.payload, { productId: 'w1', packId: 'p1', qty: 10 });
  const r50 = await tool('wholesale.find').handler(ctxOf(db), { query: 'ун', qty: 50 });
  assert.strictEqual(r50.data.results[0].unitPrice, 280000);
  assertNoPii(res.data, ['998905555555', ME]);
  assertQueriesIndexed(db);
});

// ══════════════════════ actions ══════════════════════

test('demand.prepare_create: schema fields only, location from own address, address required', async () => {
  const db = baseDb();
  const res = await tool('demand.prepare_create').handler(ctxOf(db), { module: 'service', title: 'Сантехник керак', text: 'Эртага кран тузатиш', description: null, when: 'today', budget_max: 100000, quantity: null });
  const card = res.cards[0];
  assertCard(card);
  assert.strictEqual(card.action.id, 'demand.create');
  const p = card.action.payload;
  assert.deepStrictEqual(Object.keys(p).sort(), ['budget', 'input', 'location', 'module', 'timeWindow', 'title']);
  const schema = require('../../functions_demand/core/schemas/demand_input.schema.json');
  for (const k of Object.keys(p)) assert.ok(schema.properties[k], `schema has ${k}`);
  for (const k of Object.keys(p.input)) assert.ok(schema.properties.input.properties[k]);
  assert.deepStrictEqual(p.location, { lat: 41.84, lng: 60.39 });
  assertNoPii(res.data, ['41.84', 'Пахтакор', ME]);
  const db2 = baseDb();
  db2.seed(`users/${ME}`, { regionId: 'xorazm' });
  const r2 = await tool('demand.prepare_create').handler(ctxOf(db2), { module: 'service', title: 'Сантехник керак', text: 'x', description: null, when: null, budget_max: null, quantity: null });
  assert.strictEqual(r2.data.reason, 'address_required');
  assert.deepStrictEqual(r2.cards[0].target, { id: 'demand.composer', params: { intent: 'x' } }, 'intent = user\'s own text');
  const r3 = await tool('demand.prepare_create').handler(ctxOf(db), { module: 'courier', title: 'abc', text: 'x', description: null, when: null, budget_max: null, quantity: null });
  assert.strictEqual(r3.data.reason, 'module_not_supported');
});

test('sm.prepare_waitlist: only when not on sale', async () => {
  const db = baseDb();
  const avail = await tool('sm.prepare_waitlist').handler(ctxOf(db), { product_id: 'prod_p1' });
  assert.strictEqual(avail.data.reason, 'ALREADY_AVAILABLE');
  assert.ok(!avail.cards[0].action);
  const res = await tool('sm.prepare_waitlist').handler(ctxOf(db), { product_id: 'prod_p4' });
  assertCard(res.cards[0]);
  assert.deepStrictEqual(res.cards[0].action, { id: 'sm.waitlist', payload: { productId: 'prod_p4' } });
  assert.strictEqual((await tool('sm.prepare_waitlist').handler(ctxOf(db), { product_id: 'prod_p3' })).data.reason, 'PRODUCT_NOT_FOUND');
});

test('realty.prepare_alert: own address or user coords, never guessed; radius + limit validated', async () => {
  const db = baseDb();
  const res = await tool('realty.prepare_alert').handler(ctxOf(db), { deal: 'rent', radius_km: 3, rooms_min: 2, rooms_max: null, price_max: 3000000, lat: null, lng: null });
  assertCard(res.cards[0]);
  assert.deepStrictEqual(res.cards[0].action.payload, { deal: 'rent', lat: 41.84, lng: 60.39, radiusKm: 3, roomsMin: 2, priceMax: 3000000 });
  assert.strictEqual(res.data.location, 'saved_address');
  assertNoPii(res.data, ['41.84']);
  assert.strictEqual((await tool('realty.prepare_alert').handler(ctxOf(db), { deal: 'rent', radius_km: 7, rooms_min: null, rooms_max: null, price_max: null, lat: null, lng: null })).data.reason, 'radius_invalid');
  const db2 = baseDb();
  db2.seed(`users/${ME}`, { districtId: 'gurlan' });
  const r2 = await tool('realty.prepare_alert').handler(ctxOf(db2), { deal: 'sale', radius_km: 5, rooms_min: null, rooms_max: null, price_max: null, lat: null, lng: null });
  assert.strictEqual(r2.data.reason, 'location_required');
  assert.ok(!r2.cards[0].action);
  const r3 = await tool('realty.prepare_alert').handler(ctxOf(db2), { deal: 'sale', radius_km: 5, rooms_min: null, rooms_max: null, price_max: null, lat: 41.5, lng: 60.6 });
  assert.strictEqual(r3.cards[0].action.payload.lat, 41.5);
  for (let i = 0; i < 3; i += 1) db.seed(`realty_alerts/a${i}`, { ownerId: ME, status: 'active', expiresAt: ts(NOW + DAY) });
  const r4 = await tool('realty.prepare_alert').handler(ctxOf(db), { deal: 'rent', radius_km: 3, rooms_min: null, rooms_max: null, price_max: null, lat: null, lng: null });
  assert.deepStrictEqual(r4.data, { ok: false, reason: 'alert_limit_reached', limit: 3 });
  assertQueriesIndexed(db);
});

test('sm.prepare_list_save: group from offer, taxonomy check, contract item shape', async () => {
  const db = baseDb();
  seedHoliday(db);
  const res = await tool('sm.prepare_list_save').handler(ctxOf(db), { name: 'Ҳафталик', items: [{ group_id: null, variety_id: null, offer_id: 'prod_p1', qty: 2 }, { group_id: 'milk', variety_id: null, offer_id: null, qty: 1.5 }] });
  assertCard(res.cards[0]);
  assert.deepStrictEqual(res.cards[0].action.payload, { name: 'Ҳафталик', items: [{ groupId: 'rice', offerId: 'prod_p1', qty: 2 }, { groupId: 'milk', qty: 1.5 }] });
  assert.strictEqual((await tool('sm.prepare_list_save').handler(ctxOf(db), { name: 'x', items: [{ group_id: 'nope', variety_id: null, offer_id: null, qty: 1 }] })).data.reason, 'group_not_found');
  assert.strictEqual((await tool('sm.prepare_list_save').handler(ctxOf(db), { name: 'x', items: [{ group_id: null, variety_id: null, offer_id: 'prod_p3', qty: 1 }] })).data.reason, 'offer_not_found');
});

test('cancels: ownership and existing state rules (SM only new, restaurant only placed, intercity active)', async () => {
  const db = baseDb();
  seedOrders(db);
  db.seed('orders/o6', { type: 'platform', subtype: 'supermarket', userPhone: ME, status: 'accepted', createdAt: ts(NOW) });
  db.seed('orders/o7', { type: 'restaurant', userPhone: ME, restaurantStatus: 'accepted' });
  const ok = await tool('order.prepare_cancel').handler(ctxOf(db), { order_id: 'o1' });
  assertCard(ok.cards[0]);
  assert.deepStrictEqual(ok.cards[0].action, { id: 'order.cancel', payload: { orderId: 'o1', reason: 'ai_user' } });
  assert.strictEqual((await tool('order.prepare_cancel').handler(ctxOf(db), { order_id: 'o6' })).data.reason, 'SUPERMARKET_CANCEL_ONLY_NEW');
  assert.strictEqual((await tool('order.prepare_cancel').handler(ctxOf(db), { order_id: 'o4' })).data.reason, 'not_found', 'other user\'s order looks absent');
  assert.strictEqual((await tool('order.prepare_cancel').handler(ctxOf(db), { order_id: 'o2' })).data.reason, 'not_supermarket');
  const rc = await tool('restaurant.prepare_cancel').handler(ctxOf(db), { order_id: 'o2' });
  assertCard(rc.cards[0]);
  assert.deepStrictEqual(rc.cards[0].action, { id: 'restaurant.cancel', payload: { orderId: 'o2' } });
  assert.strictEqual((await tool('restaurant.prepare_cancel').handler(ctxOf(db), { order_id: 'o7' })).data.reason, 'CANCEL_NOT_ALLOWED');
  const ic = await tool('intercity.prepare_cancel').handler(ctxOf(db), { booking_id: 'b1' });
  assertCard(ic.cards[0]);
  assert.deepStrictEqual(ic.cards[0].action, { id: 'intercity.cancel', payload: { bookingId: 'b1' } });
  assert.strictEqual((await tool('intercity.prepare_cancel').handler(ctxOf(db), { booking_id: 'b2' })).data.reason, 'not_active');
  assert.strictEqual((await tool('intercity.prepare_cancel').handler(ctxOf(db, { phone: OTHER, uid: OTHER }), { booking_id: 'b1' })).data.reason, 'not_found');
  assertNoPii(ic.data, ['Алишер', '998907777777', ME]);
});

// ══════════════════════ plan.compose ══════════════════════

test('plan.compose: tool step uses server card action, target validated, closed module skipped', async () => {
  const db = baseDb();
  const res = await tool('plan.compose').handler(ctxOf(db), {
    title: 'Туғилган кун',
    steps: [
      { title: 'Гуруч олиш', tool_id: 'sm.search', tool_args_json: JSON.stringify({ query: 'guruch', qty: 1 }), target_id: null, target_params: null },
      { title: 'Такси', tool_id: null, tool_args_json: null, target_id: 'local_taxi.home', target_params: [] },
      { title: 'Ёмон нишон', tool_id: null, tool_args_json: null, target_id: 'admin.panel', target_params: null },
      { title: 'Парам хато', tool_id: null, tool_args_json: null, target_id: 'supermarket.group', target_params: [{ key: 'evil', value: 'x' }] },
      { title: 'Ёпиқ модул', tool_id: null, tool_args_json: null, target_id: 'jobs.home', target_params: null },
      { title: 'Меҳмонларни чақириш', tool_id: null, tool_args_json: null, target_id: null, target_params: null },
    ],
  });
  const card = res.cards[0];
  assertCard(card);
  assert.strictEqual(card.type, 'plan');
  assert.deepStrictEqual(card.rows.map((r) => r.title), ['Гуруч олиш', 'Такси', 'Меҳмонларни чақириш']);
  assert.strictEqual(card.rows[0].action.id, 'sm.checkout');
  assert.strictEqual(card.rows[0].action.payload.origin, 'ai');
  assert.deepStrictEqual(card.rows[1].target, { id: 'local_taxi.home', params: {} });
  assert.ok(!card.rows[2].target && !card.rows[2].action);
  assert.deepStrictEqual(res.data.steps.filter((s) => !s.ok).map((s) => s.reason), ['target_unknown', 'target_params_invalid', 'module_closed']);
  assert.ok(Number.isFinite(card.expiresAt));
  const bad = await tool('plan.compose').handler(ctxOf(db), { title: null, steps: [{ title: 'x', tool_id: 'order.prepare_cancel', tool_args_json: '{}', target_id: null, target_params: null }] });
  assert.strictEqual(bad.data.reason, 'no_valid_steps');
});

// ══════════════════════ origin 'ai' ══════════════════════

test("SM origin 'ai' accepted; reports count new origins without NaN", () => {
  assert.ok(sm.ORDER_ORIGINS.includes('ai'));
  assert.ok(sm.ORDER_ORIGINS.includes('holiday'));
  const { stats } = reports.aggregateDailyStats([
    { subtype: 'supermarket', smOrigin: 'ai', status: 'new', items: [] },
    { subtype: 'supermarket', smOrigin: 'holiday', status: 'new', items: [] },
    { subtype: 'supermarket', smOrigin: 'weekly', status: 'new', items: [] },
  ]);
  assert.deepStrictEqual(stats.byOrigin, { catalog: 0, quick: 0, weekly: 1, reorder: 0, unknown: 0, ai: 1, holiday: 1 });
});

// ══════════════════════ runner ══════════════════════

(async () => {
  let pass = 0;
  let fail = 0;
  for (const tt of tests) {
    try {
      await tt.fn();
      pass += 1;
      console.log(`  ok  ${tt.name}`);
    } catch (e) {
      fail += 1;
      console.log(`  FAIL ${tt.name}\n    ${(e && e.stack) || e}`);
    }
  }
  console.log(`\nava_ai_tools: ${pass} passed, ${fail} failed${srvCards ? ' (incl. srv-core sanitizeCard)' : ''}`);
  process.exit(fail ? 1 : 0);
})();
