/**
 * AVA Logistics — «OCHIQ HUDUD» darvozasi (ega 2026-12-17, CONFIRMED: hamma posilka jo'nata oladi, lekin FAQAT
 * ochiq hududlar orasida — jo'natish VA qabul tumani IKKALASIDA ham `logistics` moduli `enabled`).
 *
 *   node functions_demand/test/logistics_region_gate.test.js
 *
 * Qulflanadi:
 *   - `module_gate.moduleOpenInDistricts`: global / tuman override (`manualModules`) — ilova bilan bir xil hisob;
 *     `coming_soon` / `soon` / `hidden` — yopiq; FAIL-CLOSED: konfig yo'q, o'qilmadi, tuman bo'sh/noto'g'ri;
 *   - quoteLogisticsOrder / createLogisticsOrder: ikkala tuman ochiq — narx/buyurtma; jo'natish yoki qabul tumani
 *     yopiq — `failed-precondition` + `zone_not_found` (APK 148 matni bor) + `details.code` LOGISTICS_REGION_CLOSED
 *     + `side`; rad etilganda HECH NARSA yozilmaydi;
 *   - tartib: INTERNAL bosqichdagi begona — avvalgidek `module_internal_only` (bosqich mantiqi o'zgarmadi);
 *   - idempotent qayta urinish (o'sha `clientRequestId`) tuman keyin yopilsa ham — o'sha buyurtma, yangisi yo'q.
 * To'lov (eskrou, default codebase) — `functions/test/relay_escrow_cf.test.js`.
 */
const assert = require('assert');
const api = require('../api/logistics');
const tariffCore = require('../core/tariff');
const config = require('../core/config');
const gate = require('../core/module_gate');
const {
  OWNER, ctx, makeDb, seed, orderPayload, deps,
} = require('./helpers/logistics_harness');

const STRANGER = '998907770007';
const URGANCH = { regionId: 'xorazm', districtId: 'urganch_shahri', addressText: 'Urganch, Markaz 3' };

let passed = 0;
const tests = [];
function ok(name, fn) { tests.push({ name, fn }); }

/** Global holat + tuman override'lari (`manualModules` — admin «Ҳудудлар ва хизматлар» shakli). */
function modules(globalStatus, districts = {}) {
  const out = {
    'config/module_defaults': { enforce: true, modules: { logistics: { status: globalStatus } } },
  };
  for (const [id, status] of Object.entries(districts)) {
    out[`geo_district_modules/${id}`] = { modules: { logistics: { status } }, manualModules: ['logistics'] };
  }
  return out;
}
function fresh(extra) {
  config.clearCache(); tariffCore.clearCache();
  return makeDb(seed(extra)); // makeDb module_gate kesh'ini tozalaydi
}
/** Harness seed'i, lekin `config/module_defaults` UMUMAN yo'q. */
const withoutModuleDefaults = () => Object.fromEntries(Object.entries(seed()).filter(([k]) => k !== 'config/module_defaults'));
/** `config` kolleksiyasini o'qish — xato (vaqtinchalik Firestore nosozligi simulyatsiyasi). */
function breakConfigReads(db) {
  const real = db.collection.bind(db);
  db.collection = (name) => (name === 'config'
    ? { doc: () => ({ get: async () => { throw new Error('simulyatsiya: Firestore o\'qilmadi'); } }) }
    : real(name));
  return db;
}
const quote = (db, over, who = OWNER) => api.makeQuoteLogisticsOrder({ db })(orderPayload(over), ctx(who));
const create = (db, over, who = OWNER) => api.makeCreateLogisticsOrder(deps(db))(orderPayload(over), ctx(who));
const closed = (side) => (e) => e.code === 'failed-precondition' && e.details.reason === 'zone_not_found'
  && e.details.code === 'LOGISTICS_REGION_CLOSED' && e.details.side === side;
const count = (db, col) => Object.keys(db.dump(col) || {}).length;

// ── module_gate.moduleOpenInDistricts ────────────────────────────────
ok('moduleOpenInDistricts: global enabled — ikkala tuman ochiq; global hidden + tuman override enabled — faqat o\'sha tuman', async () => {
  let db = fresh(modules('enabled'));
  let r = await gate.moduleOpenInDistricts(db, 'logistics', ['gurlan', 'urganch_shahri']);
  assert.strictEqual(r.open, true);
  assert.deepStrictEqual(r.results.map((x) => [x.districtId, x.status, x.reason]),
    [['gurlan', 'enabled', null], ['urganch_shahri', 'enabled', null]]);

  db = fresh(modules('hidden', { gurlan: 'enabled' }));
  r = await gate.moduleOpenInDistricts(db, 'logistics', ['gurlan', 'urganch_shahri']);
  assert.strictEqual(r.open, false);
  assert.deepStrictEqual(r.results.map((x) => [x.open, x.status, x.reason]),
    [[true, 'enabled', null], [false, 'hidden', 'MODULE_CLOSED']]);
});

ok('moduleOpenInDistricts: chegara — coming_soon va soon YOPIQ (ko\'rinadi, lekin ochilmaydi)', async () => {
  for (const status of ['coming_soon', 'soon']) {
    const db = fresh(modules('enabled', { urganch_shahri: status }));
    const r = await gate.moduleOpenInDistricts(db, 'logistics', ['gurlan', 'urganch_shahri']);
    assert.strictEqual(r.open, false, status);
    assert.deepStrictEqual([r.results[1].status, r.results[1].reason], [status, 'MODULE_CLOSED'], status);
  }
});

ok('moduleOpenInDistricts: `manualModules`siz tuman hujjati — e\'tiborsiz (ilova bilan bir xil), global hal qiladi', async () => {
  const db = fresh({
    ...modules('hidden'),
    'geo_district_modules/gurlan': { modules: { logistics: { status: 'enabled' } } },
  });
  const r = await gate.moduleOpenInDistricts(db, 'logistics', ['gurlan']);
  assert.deepStrictEqual([r.open, r.results[0].status], [false, 'hidden']);
});

ok('moduleOpenInDistricts FAIL-CLOSED: konfig yo\'q, o\'qilmadi, tuman bo\'sh/noto\'g\'ri, bo\'sh ro\'yxat', async () => {
  let db = makeDb(withoutModuleDefaults());
  let r = await gate.moduleOpenInDistricts(db, 'logistics', ['gurlan']);
  assert.deepStrictEqual([r.open, r.results[0].reason], [false, 'CONFIG_MISSING']);
  // Taqqoslash: eski moduleOpenFor FAIL-OPEN qoladi (boshqa chaqiruvchilar uchun o'zgarmadi).
  assert.strictEqual((await gate.moduleOpenFor(db, 'logistics', '', { geo: { districtId: 'gurlan' } })).open, true);

  db = breakConfigReads(fresh(modules('enabled')));
  r = await gate.moduleOpenInDistricts(db, 'logistics', ['gurlan', 'gurlan']);
  assert.deepStrictEqual([r.open, r.results[0].reason, r.results[1].reason], [false, 'CONFIG_READ_FAILED', 'CONFIG_READ_FAILED']);

  db = fresh(modules('enabled'));
  r = await gate.moduleOpenInDistricts(db, 'logistics', ['gurlan', '']);
  assert.deepStrictEqual([r.open, r.results[1].reason], [false, 'DISTRICT_UNKNOWN']);
  r = await gate.moduleOpenInDistricts(db, 'logistics', [undefined, 'gur lan']);
  assert.deepStrictEqual(r.results.map((x) => x.reason), ['DISTRICT_UNKNOWN', 'DISTRICT_UNKNOWN']);
  assert.strictEqual((await gate.moduleOpenInDistricts(db, 'logistics', [])).open, false);
});

// ── narx / buyurtma ──────────────────────────────────────────────────
ok('ikkala tuman ochiq (global hidden, Gurlan + Urganch override enabled) — narx va buyurtma OK', async () => {
  const db = fresh(modules('hidden', { gurlan: 'enabled', urganch_shahri: 'enabled' }));
  const q = await quote(db, { destination: URGANCH });
  assert.ok(Number.isInteger(q.total) && q.total > 0);
  const r = await create(db, { destination: URGANCH });
  assert.strictEqual(r.duplicate, false);
  assert.strictEqual(r.shipmentIds.length, 1);
});

ok('jo\'natish tumani yopiq — narx ham, buyurtma ham rad (side=origin), HECH NARSA yozilmaydi', async () => {
  const db = fresh(modules('hidden', { urganch_shahri: 'enabled' }));
  await assert.rejects(() => quote(db, { destination: URGANCH }), closed('origin'));
  await assert.rejects(() => create(db, { destination: URGANCH }), closed('origin'));
  assert.strictEqual(count(db, 'shipments'), 0);
  assert.strictEqual(count(db, 'logistics_orders'), 0);
  assert.strictEqual(count(db, 'demand_idempotency'), 0);
});

ok('qabul tumani yopiq — rad (side=destination); ikkalasi yopiq — side=both', async () => {
  let db = fresh(modules('hidden', { gurlan: 'enabled' }));
  await assert.rejects(() => quote(db, { destination: URGANCH }), closed('destination'));
  await assert.rejects(() => create(db, { destination: URGANCH }), closed('destination'));
  assert.strictEqual(count(db, 'shipments'), 0);
  db = fresh(modules('hidden'));
  await assert.rejects(() => quote(db), closed('both'));
});

ok('chegara: qabul tumani coming_soon — yopiq hisoblanadi (rad)', async () => {
  const db = fresh(modules('enabled', { urganch_shahri: 'coming_soon' }));
  await assert.rejects(() => quote(db, { destination: URGANCH }), closed('destination'));
  // Taqqoslash: o'sha bazada Gurlan → Gurlan ochiq.
  assert.ok((await quote(db)).total > 0);
});

ok('konfig yo\'q / o\'qilmadi — rad (FAIL-CLOSED), buyurtma yozilmaydi', async () => {
  config.clearCache(); tariffCore.clearCache();
  let db = makeDb(withoutModuleDefaults());
  await assert.rejects(() => quote(db), closed('both'));
  await assert.rejects(() => create(db), closed('both'));
  assert.strictEqual(count(db, 'shipments'), 0);

  db = breakConfigReads(fresh(modules('enabled')));
  await assert.rejects(() => quote(db), closed('both'));
});

ok('tuman noma\'lum (nuqtada districtId yo\'q) — rad; nuqta tumani yo\'q bo\'lsa — avvalgidek geo_district_unknown', async () => {
  const db = fresh(modules('enabled'));
  await assert.rejects(() => quote(db, { destination: { regionId: 'xorazm', addressText: 'Xorazm' } }), closed('destination'));
  await assert.rejects(() => create(db, { origin: { regionId: 'xorazm', addressText: 'Xorazm' } }), closed('origin'));
  assert.strictEqual(count(db, 'shipments'), 0);
  await assert.rejects(() => quote(db, { destination: { regionId: 'xorazm', districtId: 'yoq_tuman' } }),
    (e) => e.details.reason === 'geo_district_unknown');
});

ok('tartib: INTERNAL bosqichda begona — avvalgidek module_internal_only (hudud holati oshkor qilinmaydi)', async () => {
  const db = fresh({
    ...modules('hidden'),
    'module_config/logistics_all': {
      enabled: true, matchingEnabled: true, pushEnabled: false, logistics: { stage: 'internal', testerIds: [OWNER] },
    },
  });
  await assert.rejects(() => quote(db, {}, STRANGER), (e) => e.code === 'unavailable' && e.details.reason === 'module_internal_only');
  // Sinovchi ham yopiq hududda narx ololmaydi (hudud qoidasi bosqichdan mustaqil).
  await assert.rejects(() => quote(db), closed('both'));
});

ok('idempotent qayta urinish: buyurtmadan keyin tuman yopilsa — o\'sha clientRequestId o\'sha buyurtmani qaytaradi, yangisi yo\'q', async () => {
  const db = fresh(modules('enabled'));
  const r1 = await create(db);
  await db.collection('geo_district_modules').doc('gurlan')
    .set({ modules: { logistics: { status: 'hidden' } }, manualModules: ['logistics'] });
  gate.resetCache();
  const r2 = await create(db);
  assert.deepStrictEqual([r2.duplicate, r2.orderId], [true, r1.orderId]);
  await assert.rejects(() => create(db, { clientRequestId: 'req-logistics-0002' }), closed('both'));
  assert.strictEqual(count(db, 'logistics_orders'), 1);
});

(async () => {
  for (const t of tests) {
    try { await t.fn(); passed += 1; console.log(`  OK  ${t.name}`); } catch (e) {
      console.error(`  XATO ${t.name}\n       ${e.stack || e.message}`);
      process.exitCode = 1;
    }
  }
  console.log(`\n${passed} test o'tdi.`);
})();
