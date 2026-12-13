/**
 * sm_price_index.js — соф қисм (эга 2026-12-13, «Нарх воситалари» 1-босқич): созлама, сана, солиштириш асоси (қадоқ
 * паритети илова билан), медиана, «50 %дан ортиқ арзон» чегараси, энг арзон танлови, навлар, тарих (p1/p7).
 *
 *   node functions/test/sm_price_index_pure.test.js
 */
'use strict';
const assert = require('assert');
const X = require('../sm_price_index');

let passed = 0;
let failed = 0;
function check(name, fn) {
  try { fn(); passed += 1; console.log(`PASS - ${name}`); } catch (e) { failed += 1; console.error(`FAIL - ${name}\n  ${e.stack}`); }
}

const CFG = X.configOf(null);
const UNITS = { rice: 'kg', egg: 'piece', oil: 'l', onion: 'kg' };
const offer = (id, x = {}) => ({
  id,
  data: { smGroupId: 'rice', smStatus: 'active', price: 16000, stock: 50, smRegionId: 'xorazm', unit: 'kg', ...x },
});
const build = (offers, cfg = CFG) => X.buildIndex({ offers, groupUnits: UNITS, cfg });
const row = (rows, x) => rows.find((r) => Object.entries(x).every(([k, v]) => r[k] === v));

check('C1 configOf: йўқ — DEFAULTS (50 %, маълумот кам < 2, 30 кун, ёқилган)', () => {
  assert.deepStrictEqual(X.configOf(undefined), { enabled: true, outlierPct: 50, lowDataBelow: 2, historyDays: 30, problems: [] });
  assert.deepStrictEqual(X.configOf({ enabled: false, outlierPct: 40, lowDataBelow: 3, historyDays: 14 }),
    { enabled: false, outlierPct: 40, lowDataBelow: 3, historyDays: 14, problems: [] });
});

check('C2 configOf: нотўғри қиймат — DEFAULT + problems (сатр, каср, чегарадан ташқари)', () => {
  const c = X.configOf({ enabled: 'yes', outlierPct: '50', lowDataBelow: 0, historyDays: 7.5 });
  assert.strictEqual(c.enabled, true);
  assert.strictEqual(c.outlierPct, 50);
  assert.strictEqual(c.lowDataBelow, 2);
  assert.strictEqual(c.historyDays, 30);
  assert.deepStrictEqual(c.problems, ['enabled', 'outlierPct', 'lowDataBelow', 'historyDays']);
  assert.deepStrictEqual(X.configOf({ outlierPct: 0 }).problems, ['outlierPct']);
  assert.deepStrictEqual(X.configOf({ outlierPct: 91 }).problems, ['outlierPct']);
  assert.strictEqual(X.configOf({ outlierPct: 90 }).outlierPct, 90);
  assert.strictEqual(X.configOf({ outlierPct: 1 }).outlierPct, 1);
});

check('D1 addDays / dayKeyOf: ой, йил, кабиса чегаралари; Тошкент санаси (UTC+5)', () => {
  assert.strictEqual(X.addDays('2026-03-01', -1), '2026-02-28');
  assert.strictEqual(X.addDays('2028-02-28', 1), '2028-02-29');
  assert.strictEqual(X.addDays('2026-12-31', 1), '2027-01-01');
  assert.strictEqual(X.addDays('2026-12-14', -30), '2026-11-14');
  // 02:50 Тошкент = 21:50 UTC олдинги кун → Тошкент санаси.
  assert.strictEqual(X.dayKeyOf(Date.UTC(2026, 11, 13, 21, 50)), '2026-12-14');
  assert.strictEqual(X.dayKeyOf(Date.UTC(2026, 11, 13, 18, 59)), '2026-12-13');
});

check('B1 basisOf: оддий бирлик — ўз нархи; unit йўқ — гуруҳ бирлиги; номаълум/йўқ — солиштирилмайди', () => {
  assert.deepStrictEqual(X.basisOf({ unit: 'kg' }, 'piece', 16000), { u: 'kg', p: 16000 });
  assert.deepStrictEqual(X.basisOf({}, 'kg', 16000), { u: 'kg', p: 16000 });
  assert.deepStrictEqual(X.basisOf({ unit: '' }, 'piece', 1500), { u: 'piece', p: 1500 });
  assert.deepStrictEqual(X.basisOf({ unit: 'sack' }, 'kg', 1), { skip: 'UNKNOWN_UNIT' });
  assert.deepStrictEqual(X.basisOf({}, '', 1), { skip: 'NO_UNIT' });
  assert.deepStrictEqual(X.basisOf({}, undefined, 1), { skip: 'NO_UNIT' });
});

// Паритет вектори — test/features/supermarket/sm_price_index_test.dart (SmOffer.unitPriceOfPack) билан БИР ХИЛ.
const PACK_VECTORS = [
  // [price, packQty, packUnit, expected per-unit]
  [47999, 5, 'kg', 9600], // 9599.8 → 9600 (ярмидан юқорига)
  [10000, 0.75, 'l', 13333], // 13333.33 → 13333
  [9000, 0.5, 'kg', 18000],
  [12500, 10, 'piece', 1250],
  [1, 3, 'kg', 0], // 0.33 → 0 (Dart: (1×1000 + 1500) ~/ 3000 = 0)
  [5000, 2.5, 'kg', 2000],
  [7, 0.002, 'kg', 3500],
];
check('B2 basisOf: қадоқ — 1 packUnit нархи, иловадаги unitPriceOfPack формуласи (паритет вектори)', () => {
  for (const [price, packQty, packUnit, want] of PACK_VECTORS) {
    assert.deepStrictEqual(X.basisOf({ unit: 'pack', packQty, packUnit }, 'kg', price), { u: packUnit, p: want }, `${price}/${packQty}${packUnit}`);
  }
});

check('B3 basisOf: ўлчамсиз/нотўғри қадоқ — солиштирилмайди (кг нархи билан аралашмайди)', () => {
  for (const d of [{ unit: 'pack' }, { unit: 'pack', packQty: 0, packUnit: 'kg' }, { unit: 'pack', packQty: 2, packUnit: 'g' },
    { unit: 'pack', packQty: -1, packUnit: 'kg' }, { unit: 'pack', packQty: 0.0001, packUnit: 'kg' }]) {
    assert.deepStrictEqual(X.basisOf(d, 'kg', 10000), { skip: 'PACK_WITHOUT_SIZE' }, JSON.stringify(d));
  }
});

check('B3b basisOf: packQty сон эмас (сатр/boolean/null) — солиштирилмайди (илова `is num`, сервер текшируви билан бир хил)', () => {
  // Регрессия (2026-12-13): аввал Number(packQty) — '2' → 2, true → 1 қабул қилинарди; илова бу таклифга бирлик нархи
  // ҳисобламайди ва сервер ёзувида PACK_QTY_INVALID. Индекс илова кўрсатмайдиган нархни «энг арзон» қилмасин.
  for (const packQty of ['2', '0.5', true, null, [], {}, NaN, Infinity]) {
    assert.deepStrictEqual(X.basisOf({ unit: 'pack', packQty, packUnit: 'kg' }, 'kg', 10000), { skip: 'PACK_WITHOUT_SIZE' }, String(packQty));
  }
});

check('M1 medianX2 / isOutlier: тоқ, жуфт, битта; айнан 50 % — шубҳали ЭМАС, ундан арзон — шубҳали', () => {
  assert.strictEqual(X.medianX2([5]), 10);
  assert.strictEqual(X.medianX2([1, 2, 9]), 4);
  assert.strictEqual(X.medianX2([1, 2, 9, 10]), 11);
  // M = 16000 → чегара 8000.
  assert.strictEqual(X.isOutlier(8000, 32000, 50), false);
  assert.strictEqual(X.isOutlier(7999, 32000, 50), true);
  assert.strictEqual(X.isOutlier(16000, 32000, 50), false);
  // pct 30 → чегара 11200.
  assert.strictEqual(X.isOutlier(11200, 32000, 30), false);
  assert.strictEqual(X.isOutlier(11199, 32000, 30), true);
});

check('I1 энг арзон (ўртача эмас), таклифлар сони, тенг нархда кичик id; гуруҳ ҳужжати — ўша қатор', () => {
  const out = build([offer('o3', { price: 17000 }), offer('o2', { price: 16500 }), offer('o1', { price: 16500 }), offer('o4', { price: 18000 })]);
  assert.deepStrictEqual(out.regions.xorazm, [{ g: 'rice', v: '', u: 'kg', p: 16500, n: 4, id: 'o1' }]);
  assert.deepStrictEqual(out.groups.rice, [{ r: 'xorazm', v: '', u: 'kg', p: 16500, n: 4, id: 'o1' }]);
  assert.strictEqual(out.stats.sellable, 4);
  assert.deepStrictEqual(out.flags, []);
});

check('I2 сотувда бўлмаганлар кирмайди: намуна, ўчирилган, қолдиқ 0/йўқ, hidden/out_of_stock, нарх 0, гуруҳсиз', () => {
  const out = build([
    offer('ok', { price: 20000 }),
    offer('sample', { price: 100, smSample: true }),
    offer('deleted', { price: 100, smDeleted: true }),
    offer('nostock', { price: 100, stock: 0 }),
    offer('nostock2', { price: 100, stock: undefined }),
    offer('hidden', { price: 100, smStatus: 'hidden' }),
    offer('oos', { price: 100, smStatus: 'out_of_stock' }),
    offer('free', { price: 0 }),
    offer('nogroup', { price: 100, smGroupId: '' }),
  ]);
  assert.deepStrictEqual(out.regions.xorazm, [{ g: 'rice', v: '', u: 'kg', p: 20000, n: 1, id: 'ok' }]);
  assert.strictEqual(out.stats.offers, 9);
  assert.strictEqual(out.stats.sellable, 1);
});

check('I3 харидор нархи (smBuyerPrice — «AVA ҳақи билан»); нотўғри smBuyerPrice — price', () => {
  const out = build([offer('a', { price: 15000, smBuyerPrice: 15800 }), offer('b', { price: 15500, smBuyerPrice: 0 }),
    offer('c', { price: 15700, smBuyerPrice: 15600.5 })]);
  assert.deepStrictEqual(out.regions.xorazm, [{ g: 'rice', v: '', u: 'kg', p: 15500, n: 3, id: 'b' }]);
});

check('I4 вилоятсиз таклиф кирмайди (тахмин йўқ) — noRegion санади; вилоятлар алоҳида', () => {
  const out = build([offer('x1', { price: 16000 }), offer('f1', { price: 15000, smRegionId: 'fargona' }),
    offer('n1', { price: 1000, smRegionId: '' }), offer('n2', { price: 1000, smRegionId: undefined }), offer('n3', { price: 1000, smRegionId: 'bad id!' })]);
  assert.deepStrictEqual(Object.keys(out.regions).sort(), ['fargona', 'xorazm']);
  assert.strictEqual(out.regions.fargona[0].p, 15000);
  assert.strictEqual(out.stats.noRegion, 3);
  assert.deepStrictEqual(out.groups.rice.map((r) => r.r), ['fargona', 'xorazm']);
});

check('I5 ҳар хил бирлик аралашмайди: кг ва 5 кг қоп (кг нархи) бирга, дона — алоҳида қатор; ўлчамсиз қадоқ — йўқ', () => {
  const out = build([
    offer('kg1', { price: 16000 }),
    offer('bag5', { price: 75000, unit: 'pack', packQty: 5, packUnit: 'kg' }), // 15000 / кг
    offer('pc1', { price: 900, unit: 'piece' }),
    offer('pack?', { price: 10, unit: 'pack' }),
  ]);
  assert.deepStrictEqual(out.regions.xorazm, [
    { g: 'rice', v: '', u: 'kg', p: 15000, n: 2, id: 'bag5' },
    { g: 'rice', v: '', u: 'piece', p: 900, n: 1, id: 'pc1' },
  ]);
  assert.strictEqual(out.stats.notComparable, 1);
});

check('O1 «50 %дан ортиқ арзон» — индексга кирмайди, flags га тушади (медиана, сон, чегара сақланади)', () => {
  const out = build([offer('a', { price: 16000 }), offer('b', { price: 16500 }), offer('c', { price: 17000 }), offer('typo', { price: 1600 })]);
  // Медиана (1600, 16000, 16500, 17000) = (16000 + 16500) / 2 = 16250 → чегара 8125.
  assert.deepStrictEqual(out.regions.xorazm, [{ g: 'rice', v: '', u: 'kg', p: 16000, n: 3, id: 'a' }]);
  assert.deepStrictEqual(out.flags, [{ productId: 'typo', groupId: 'rice', regionId: 'xorazm', unit: 'kg', varietyId: '', price: 1600,
    offerPrice: 1600, medianX2: 32500, offers: 4, outlierPct: 50 }]);
  assert.strictEqual(out.stats.outliers, 1);
});

check('O2 чегара: айнан ярми — қолади; бир сўм арзон — шубҳали; чегара созламадан (30 %)', () => {
  const base = [offer('a', { price: 16000 }), offer('b', { price: 16000 }), offer('c', { price: 16000 })];
  assert.strictEqual(build([...base, offer('half', { price: 8000 })]).flags.length, 0); // M = 16000, 8000 = 50 %
  const f = build([...base, offer('low', { price: 7999 })]).flags;
  assert.deepStrictEqual(f.map((x) => x.productId), ['low']);
  const c30 = X.configOf({ outlierPct: 30 });
  assert.deepStrictEqual(build([...base, offer('d', { price: 11199 })], c30).flags.map((x) => x.productId), ['d']);
  assert.strictEqual(build([...base, offer('e', { price: 11200 })], c30).flags.length, 0);
});

check('O3 битта таклиф — ҳеч қачон шубҳали эмас; қиммат таклиф шубҳали эмас (фақат арзон томон)', () => {
  assert.strictEqual(build([offer('only', { price: 10 })]).flags.length, 0);
  const out = build([offer('a', { price: 16000 }), offer('b', { price: 16000 }), offer('huge', { price: 160000 })]);
  assert.strictEqual(out.flags.length, 0);
  assert.strictEqual(out.regions.xorazm[0].n, 3);
});

check('O4 медиана гуруҳ × вилоят × бирлик бўйича — барча навлар ва қадоқлар (1 кг нархида) бирга', () => {
  const out = build([
    offer('v1a', { price: 16000, smVariety: { id: 'lazer' } }),
    offer('v1b', { price: 16400, smVariety: { id: 'lazer' } }),
    offer('v2a', { price: 7000, smVariety: { id: 'arzon' } }),
    offer('bag', { price: 40000, unit: 'pack', packQty: 5, packUnit: 'kg' }), // 8000 / кг
  ]);
  // Медиана (7000, 8000, 16000, 16400) = (8000 + 16000) / 2 = 12000 → чегара 6000 → ҳеч бири шубҳали эмас.
  assert.deepStrictEqual(out.flags, []);
  assert.deepStrictEqual(out.regions.xorazm[0], { g: 'rice', v: '', u: 'kg', p: 7000, n: 4, id: 'v2a' });
});

check('O4b қадоқсиз: медиана (7000, 16000, 16400) = 16000 → 7000 < 8000 — арзон нав ҳам шубҳали (эга қоидаси — гуруҳ медианаси)', () => {
  const out = build([
    offer('v1a', { price: 16000, smVariety: { id: 'lazer' } }),
    offer('v1b', { price: 16400, smVariety: { id: 'lazer' } }),
    offer('v2a', { price: 7000, smVariety: { id: 'arzon' } }),
  ]);
  assert.deepStrictEqual(out.flags.map((f) => f.productId), ['v2a']);
  assert.deepStrictEqual(out.flags[0].varietyId, 'arzon');
  assert.deepStrictEqual(out.regions.xorazm.map((r) => [r.v, r.p, r.n]), [['', 16000, 2], ['lazer', 16000, 2]]);
});

check('V1 навлар: умумий қатор (v \'\') + ҳар нав; навсиз таклиф фақат умумийда; нотўғри нав id — навсиз', () => {
  const out = build([
    offer('l1', { price: 16500, smVariety: { id: 'lazer', names: { uz_Cyrl: 'Лазер' } } }),
    offer('l2', { price: 17000, smVariety: { id: 'lazer' } }),
    offer('d1', { price: 18000, smVariety: { id: 'devzira' } }),
    offer('none', { price: 15900 }),
    offer('bad', { price: 19000, smVariety: { id: 'bad id' } }),
  ]);
  assert.deepStrictEqual(out.regions.xorazm, [
    { g: 'rice', v: '', u: 'kg', p: 15900, n: 5, id: 'none' },
    { g: 'rice', v: 'devzira', u: 'kg', p: 18000, n: 1, id: 'd1' },
    { g: 'rice', v: 'lazer', u: 'kg', p: 16500, n: 2, id: 'l1' },
  ]);
});

check('R1 детерминизм: кириш тартиби бошқа — натижа айнан бир хил (қайта ишга тушиш хавфсиз)', () => {
  const list = [offer('a', { price: 16000, smVariety: { id: 'lazer' } }), offer('b', { price: 16000, smRegionId: 'fargona' }),
    offer('c', { price: 900, unit: 'piece', smGroupId: 'egg' }), offer('d', { price: 1000, unit: 'piece', smGroupId: 'egg' }),
    offer('e', { price: 100, smGroupId: 'egg', unit: 'piece' }), offer('f', { price: 9800, unit: 'l', smGroupId: 'oil' })];
  const a = build(list);
  const b = build(list.slice().reverse());
  assert.deepStrictEqual(a, b);
  assert.deepStrictEqual(Object.keys(a.groups).sort(), ['egg', 'oil', 'rice']);
});

check('H1 withHistory: кечаги (p1) ва 7 кун олдинги (p7) — фақат айнан шу гуруҳ/нав/бирлик учун', () => {
  const today = [{ g: 'rice', v: '', u: 'kg', p: 16000, n: 3, id: 'a' }, { g: 'rice', v: 'lazer', u: 'kg', p: 16500, n: 2, id: 'b' },
    { g: 'egg', v: '', u: 'piece', p: 900, n: 1, id: 'c' }];
  const prev = [{ g: 'rice', v: '', u: 'kg', p: 17000, n: 2 }, { g: 'egg', v: '', u: 'kg', p: 1, n: 1 }];
  const prev7 = [{ g: 'rice', v: 'lazer', u: 'kg', p: 18000, n: 1 }, { g: 'rice', u: 'kg', p: 16800, n: 1 }];
  assert.deepStrictEqual(X.withHistory(today, prev, prev7), [
    { g: 'rice', v: '', u: 'kg', p: 16000, n: 3, id: 'a', p1: 17000, p7: 16800 },
    { g: 'rice', v: 'lazer', u: 'kg', p: 16500, n: 2, id: 'b', p7: 18000 },
    { g: 'egg', v: '', u: 'piece', p: 900, n: 1, id: 'c' },
  ]);
  assert.deepStrictEqual(X.withHistory(today, undefined, null).map((r) => Object.keys(r).length), [6, 6, 6]);
});

check('G1 groupUnitsOf: таксономия → {гуруҳ: бирлик}; бузуқ шакл — бўш', () => {
  const tax = { categories: [{ id: 'c1', groups: [{ id: 'rice', unit: 'kg' }, { id: 'egg', unit: 'piece' }, { id: 'x' }] }, { id: 'c2' }] };
  assert.deepStrictEqual(X.groupUnitsOf(tax), { rice: 'kg', egg: 'piece', x: '' });
  assert.deepStrictEqual(X.groupUnitsOf(null), {});
  assert.deepStrictEqual(X.groupUnitsOf({ categories: 'x' }), {});
});

check('S1 тунги жадвал 02:50 (Тошкент) ва схема 1; коллекция номлари', () => {
  assert.strictEqual(X.SCHEDULE, '50 2 * * *');
  assert.strictEqual(X.SCHEMA, 1);
  assert.deepStrictEqual([X.INDEX, X.GROUPS, X.FLAGS, X.CONFIG_DOC.join('/')], ['sm_price_index', 'sm_price_index_groups', 'sm_price_flags', 'settings/sm_price_index']);
});

console.log(`\n${passed} passed, ${failed} failed`);
if (failed) process.exit(1);
