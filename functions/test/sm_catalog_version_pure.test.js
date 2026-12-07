/**
 * СМ каталоги «ўзгариш белгиси» (эга 2026-12-07, вариант A) — соф қарорлар: каталог ўзгардими, бирлаштириш/тезлик.
 *
 *   node functions/test/sm_catalog_version_pure.test.js
 */
'use strict';
const assert = require('assert');
const admin = require('firebase-admin');
const V = require('../sm_catalog_version');

const { Timestamp, GeoPoint } = admin.firestore;
let pass = 0;
let failCount = 0;
function check(name, fn) {
  try { fn(); pass += 1; console.log(`PASS - ${name}`); } catch (e) {
    failCount += 1; console.log(`FAIL - ${name} :: ${e.message}`);
  }
}

const base = () => ({
  smGroupId: 'potato', name: 'Картошка', price: 5000, stock: 100, smStatus: 'active', smModeration: 'approved',
  imageUrls: ['a.jpg'], smVariety: { id: 'v1', names: { uz_Cyrl: 'Нав' } }, priceUpdatedAt: Timestamp.fromMillis(1000),
});

check('P1 мусбат: нарх, қолдиқ, ҳолат, кўриниш (smDeleted/модерация), расм, ичма-ич майдон — ўзгарди', () => {
  for (const patch of [
    { price: 5100 }, { smStatus: 'hidden' }, { smStatus: 'out_of_stock' }, { smAutoOutOfStock: true }, { smDeleted: true }, { smModeration: 'pending' },
    { imageUrls: ['b.jpg'] }, { smVariety: { id: 'v1', names: { uz_Cyrl: 'Бошқа' } } }, { priceUpdatedAt: Timestamp.fromMillis(2000) },
    { smSpecial: { untilMs: 5 } }, { sortOrder: 3 },
  ]) {
    assert.strictEqual(V.catalogChanged(base(), { ...base(), ...patch }), true, JSON.stringify(Object.keys(patch)));
  }
  const noPrice = base();
  delete noPrice.price;
  assert.strictEqual(V.catalogChanged(base(), noPrice), true, 'майдон ўчирилди');
});

check('P1b қолдиқ (эга 2026-12-07): фақат stock/smStockBase — ўзгармади; 0 га тушиб ҳолат out_of_stock бўлса / қайтса — ўзгарди', () => {
  assert.strictEqual(V.catalogChanged(base(), { ...base(), stock: 99 }), false, 'stock 100 → 99');
  assert.strictEqual(V.catalogChanged(base(), { ...base(), stock: 0 }), false, 'чегара: 0, лекин ҳолат ўзгармади');
  assert.strictEqual(V.catalogChanged(base(), { ...base(), stock: 40, smStockBase: 40, smLowStockAlerted: false }), false, 'ҳамкор қолдиғи');
  const out = { ...base(), stock: 0, smStatus: 'out_of_stock', smAutoOutOfStock: true };
  assert.strictEqual(V.catalogChanged(base(), out), true, 'чегара: 0 + out_of_stock');
  assert.strictEqual(V.catalogChanged(out, { ...base(), stock: 10, smAutoOutOfStock: false }), true, 'out_of_stock → active');
  assert.strictEqual(V.catalogChanged(base(), { ...base(), stock: 99, price: 1 }), true, 'қолдиқ + нарх');
});

check('P2 каталогга кириш/чиқиш: яратиш, ўчириш, smGroupId қўйилди/олинди — ўзгарди', () => {
  assert.strictEqual(V.catalogChanged(null, base()), true);
  assert.strictEqual(V.catalogChanged(base(), null), true);
  assert.strictEqual(V.catalogChanged({ name: 'Эски' }, base()), true);
  assert.strictEqual(V.catalogChanged(base(), { ...base(), smGroupId: '' }), true);
});

check('P3 манфий: шовқин майдонлари (soldToday, smWaitCount, smLowStockAlerted, акция ҳисоби, updatedAt) — ўзгармади', () => {
  for (const f of V.NOISE_FIELDS) {
    assert.strictEqual(V.catalogChanged({ ...base(), [f]: 1 }, { ...base(), [f]: 2 }), false, f);
  }
  assert.strictEqual(V.catalogChanged({ ...base(), soldToday: 3, updatedAt: Timestamp.fromMillis(1) }, { ...base(), soldToday: 0, updatedAt: Timestamp.fromMillis(2) }), false);
  assert.strictEqual(V.catalogChanged(base(), base()), false, 'бир хил');
  assert.strictEqual(V.catalogChanged({ ...base(), soldToday: 3, price: 1 }, { ...base(), soldToday: 0, price: 2 }), true, 'шовқин + нарх — ўзгарди');
});

check('P4 манфий: супермаркетга алоқасиз platform_products (smGroupId йўқ / бўш / сатр эмас) — ўзгармади', () => {
  assert.strictEqual(V.catalogChanged({ name: 'Нон', price: 1 }, { name: 'Нон', price: 2 }), false);
  assert.strictEqual(V.catalogChanged(null, { name: 'Нон' }), false);
  assert.strictEqual(V.catalogChanged({ smGroupId: '' }, null), false);
  assert.strictEqual(V.catalogChanged({ smGroupId: 5, price: 1 }, { smGroupId: 5, price: 2 }), false);
  assert.strictEqual(V.isSmDoc({ smGroupId: 'x' }), true);
});

check('P5 sameValue: Timestamp/GeoPoint isEqual, массив тартиби, null≠йўқ', () => {
  assert.ok(V.sameValue(Timestamp.fromMillis(5), Timestamp.fromMillis(5)));
  assert.ok(!V.sameValue(Timestamp.fromMillis(5), Timestamp.fromMillis(6)));
  assert.ok(V.sameValue(new GeoPoint(41, 60), new GeoPoint(41, 60)));
  assert.ok(!V.sameValue([1, 2], [2, 1]));
  assert.ok(!V.sameValue(null, undefined));
  assert.ok(!V.sameValue({ a: 1 }, { a: 1, b: undefined }));
  assert.ok(V.sameValue(NaN, NaN));
});

check('P6 planBump: белги ўзгаришдан КЕЙИН оширилган — skip; чегара: updatedAt == changeMs — skip ЭМАС (яхлитлаш)', () => {
  const T = 1_800_000_000_000;
  assert.deepStrictEqual(V.planBump({ version: 7, updatedAtMs: T + 1 }, T, T + 10_000, 2000), { action: 'skip' });
  assert.notStrictEqual(V.planBump({ version: 7, updatedAtMs: T }, T, T + 10_000, 2000).action, 'skip', 'бир хил мс — ошириш керак');
  assert.deepStrictEqual(V.planBump({ version: 7, updatedAtMs: T - 5 }, T, T + 10_000, 2000), { action: 'bump' });
  assert.deepStrictEqual(V.planBump(null, T, T, 2000), { action: 'bump' }, 'ҳужжат йўқ');
  assert.deepStrictEqual(V.planBump({ version: 7, updatedAtMs: T + 50 }, null, T + 10_000, 2000), { action: 'bump' }, 'ўчириш (changeMs null) — ўтказилмайди');
});

check('P7 planBump тезлик чегараси: охирги оширишдан < 2 с — wait (≤ 2 с), ≥ 2 с — bump; minGap 0 — дарҳол', () => {
  const T = 1_800_000_000_000;
  const w = V.planBump({ version: 1, updatedAtMs: T }, T + 100, T + 500, 2000);
  assert.deepStrictEqual(w, { action: 'wait', waitMs: 1500 });
  assert.deepStrictEqual(V.planBump({ version: 1, updatedAtMs: T }, T + 100, T + 2000, 2000), { action: 'bump' }, 'чегара 2000 — bump');
  assert.strictEqual(V.planBump({ version: 1, updatedAtMs: T }, T + 100, T + 1999, 2000).action, 'wait');
  assert.deepStrictEqual(V.planBump({ version: 1, updatedAtMs: T }, T + 100, T + 500, 0), { action: 'bump' });
  const skew = V.planBump({ version: 1, updatedAtMs: T + 9000 }, T + 100, T, 2000);
  assert.ok(skew.action === 'skip', 'белги ўзгаришдан кейин — соат фарқидан қатъи назар skip');
  const skew2 = V.planBump({ version: 1, updatedAtMs: T + 9000 }, null, T, 2000);
  assert.deepStrictEqual(skew2, { action: 'wait', waitMs: 2000 }, 'соат орқада — кутиш ≤ minGap');
});

check('P8 changeMillisOf: янгилаш — commit вақти; ўчириш/йўқ — null', () => {
  assert.strictEqual(V.changeMillisOf({ after: { exists: true, updateTime: Timestamp.fromMillis(1234) } }), 1234);
  assert.strictEqual(V.changeMillisOf({ after: { exists: false } }), null);
  assert.strictEqual(V.changeMillisOf({}), null);
  assert.deepStrictEqual([...V.MARK_DOC], ['settings', 'sm_catalog_version']);
});

console.log(`\n${pass} passed, ${failCount} failed`);
process.exit(failCount ? 1 : 0);
