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

// ── Текширув тузатишлари (2026-12-14) ──

check('I6 буюртма қилиб бўладиган қолдиқ: қадамдан ёки ҳамкор smMinQty дан кам — индексга кирмайди (буюртма йўли билан бир хил)', () => {
  // Регрессия (server-index-2 / contract-parity-1): аввал фақат stock > 0 сўраларди — 0.5 кг қолдиқли (қадам 1 кг) таклиф
  // «энг арзон» бўлиб чиқарди, лекин буюртма OUT_OF_STOCK / QTY_STEP_INVALID; илова уни «Тугаган» деб кўрсатади.
  const out = build([
    offer('half', { price: 12000, stock: 0.5, qtyStep: 1 }), // 0.5 < 1 — йўқ
    offer('one', { price: 13000, stock: 1, qtyStep: 1 }), // айнан бир қадам — бор
    offer('nostep', { price: 12500, stock: 0.9 }), // qtyStep йўқ — 1 (priceSupermarketOrder) — йўқ
    offer('badstep', { price: 12600, stock: 0.9, qtyStep: 'x' }), // нотўғри қадам — 1 — йўқ
    offer('fine', { price: 13500, stock: 0.5, qtyStep: 0.5 }), // қадам 0.5 — бор
    offer('minq', { price: 11000, stock: 3, qtyStep: 1, smMinQty: 5, smPartnerKey: 'p1' }), // ҳамкор: минимум 5 > 3 — йўқ
    offer('minqok', { price: 14000, stock: 5, qtyStep: 1, smMinQty: 5, smPartnerKey: 'p1' }), // айнан 5 — бор
    offer('minqAva', { price: 11500, stock: 3, qtyStep: 1, smMinQty: 5 }), // ҳамкорсиз: минимум буюртмада текширилмайди — бор
    offer('odd', { price: 10500, stock: 3, qtyStep: 2, smMinQty: 3, smPartnerKey: 'p1' }), // энг кичик рухсат 4 — йўқ
  ]);
  assert.deepStrictEqual(out.regions.xorazm, [{ g: 'rice', v: '', u: 'kg', p: 11500, n: 4, id: 'minqAva' }]);
  assert.strictEqual(out.stats.sellable, 4);
  assert.deepStrictEqual(out.flags, []);
});

const FARMER = Object.freeze({ stage: 'internal', groupIds: ['rice'], testerIds: [], feeBps: 1000, priceGraceMin: 30, prepHours: 24, version: 3 });
const seller = (x = {}) => ({ type: 'farmer', farmName: 'Хўжалик', regionId: 'xorazm', districtId: 'gurlan', contract: true, contractUntil: '', ...x });
check('I7 шартномали деҳқон таклифи — оддий харидорга ёпиқ бўлса (stage public эмас) кирмайди (буюртма йўли кўзгуси, жонли шартнома)', () => {
  // Регрессия (contract-parity-2): сервер бундай таклифни FARMER_DIRECT_CLOSED билан рад этади — индекс уни «энг арзон»
  // қилмасин. SRV-FARMER-1 (2026-12-14): шартнома ЖОНЛИ (`contracted` — sm_farmer_contracts → contractActive, буюртма
  // йўли каби), таклифдаги smSeller нусхаси эмас: нусха ёзилган пайтда ҳисобланади ва signedAt келажакда бўлса эскиради.
  const contracted = new Set(['p_farm', 'p_f1', 'p_f4']);
  const list = [
    offer('shop', { price: 16000 }),
    offer('farm', { price: 12000, smPartnerKey: 'p_farm' }), // шартнома бугун кучда — ёпиқ — йўқ
    offer('farmStale', { price: 11900, smPartnerKey: 'p_f1', smSeller: seller({ contract: false }) }), // нусха эски, шартнома кучда — йўқ
    offer('farmEnded', { price: 12100, smPartnerKey: 'p_f2', smSeller: seller() }), // нусхада contract:true, жонли шартнома йўқ — бор
    offer('farmNoName', { price: 12300, smPartnerKey: 'p_f4', smSeller: seller({ farmName: ' ' }) }), // сервер farmName'га қарамайди — йўқ
    offer('farmNoKey', { price: 12400 }), // ҳамкорсиз — бор
    offer('eggFarm', { smGroupId: 'egg', unit: 'piece', price: 900, smPartnerKey: 'p_farm' }), // деҳқон гуруҳи эмас — бор
  ];
  const run = (farmer, keys = contracted) => X.buildIndex({ offers: list, groupUnits: UNITS, cfg: CFG, farmer, contracted: keys });
  const closed = run(FARMER);
  assert.deepStrictEqual(closed.regions.xorazm, [
    { g: 'egg', v: '', u: 'piece', p: 900, n: 1, id: 'eggFarm' },
    { g: 'rice', v: '', u: 'kg', p: 12100, n: 3, id: 'farmEnded' },
  ]);
  assert.strictEqual(closed.stats.farmerClosed, 3);
  // off — ҳеч кимга очиқ эмас (farmerDirectOpen false) — ҳам ёпиқ.
  assert.deepStrictEqual(run({ ...FARMER, stage: 'off' }).regions.xorazm[1], { g: 'rice', v: '', u: 'kg', p: 12100, n: 3, id: 'farmEnded' });
  // public — ҳамма учун очиқ; созлама йўқ/бузуқ (null) — деҳқон режими йўқ, таклиф оддий (сервер ҳам шундай).
  const open = { g: 'rice', v: '', u: 'kg', p: 11900, n: 6, id: 'farmStale' };
  assert.deepStrictEqual(run({ ...FARMER, stage: 'public' }).regions.xorazm[1], open);
  assert.deepStrictEqual(run(null).regions.xorazm[1], open);
  assert.strictEqual(run(null).stats.farmerClosed, 0);
  // Кучдаги шартнома йўқ — деҳқон гуруҳидаги ҳамкор таклифи ҳам оддий (эга 2026-12-07 «гуруч ҳам оддий маҳсулот»).
  assert.strictEqual(run(FARMER, new Set()).stats.farmerClosed, 0);
  assert.strictEqual(run(FARMER, undefined).stats.farmerClosed, 3);
  assert.strictEqual(X.buildIndex({ offers: list, groupUnits: UNITS, cfg: CFG, farmer: FARMER }).stats.farmerClosed, 0);
});

check('I8 белгиси очиқ (held) таклиф — ячейкада белгисиз таклиф бўлмаса БАҲОЛАНМАЙДИ ва индексга кирмайди', () => {
  // Регрессия (server-index-1): аввал якка қолган хато нарх ўз медианаси билан «нормал» чиқиб, белги ёпиларди ва
  // эртасига «▼93 %» кўринарди.
  const held = new Set(['typo', 'typo2']);
  const run = (offers) => X.buildIndex({ offers, groupUnits: UNITS, cfg: CFG, held });
  const alone = run([offer('typo', { price: 1000 })]);
  assert.strictEqual(alone.regions.xorazm, undefined);
  assert.deepStrictEqual(alone.flags, []);
  assert.deepStrictEqual([...alone.judged], []);
  assert.strictEqual(alone.stats.held, 1);
  // Иккита белгили таклиф бир-бирига солиштирилмайди.
  const two = run([offer('typo', { price: 1000 }), offer('typo2', { price: 1100 })]);
  assert.strictEqual(two.regions.xorazm, undefined);
  assert.deepStrictEqual([...two.judged], []);
  assert.strictEqual(two.stats.held, 2);
  // Белгисиз қўшни бор — одатдаги медиана қоидаси (ўзгармаган): (1000, 16000) → 8500 → 1000 < 4250 — яна шубҳали.
  const peer = run([offer('typo', { price: 1000 }), offer('b', { price: 16000 })]);
  assert.deepStrictEqual(peer.regions.xorazm, [{ g: 'rice', v: '', u: 'kg', p: 16000, n: 1, id: 'b' }]);
  assert.deepStrictEqual(peer.flags.map((f) => f.productId), ['typo']);
  assert.deepStrictEqual([...peer.judged].sort(), ['b', 'typo']);
  // Тузатилган нарх қўшни билан — нормал: индексга қайтади, judged ичида (runPriceIndex белгини ёпади).
  const fixed = run([offer('typo', { price: 15800 }), offer('b', { price: 16000 })]);
  assert.deepStrictEqual(fixed.regions.xorazm, [{ g: 'rice', v: '', u: 'kg', p: 15800, n: 2, id: 'typo' }]);
  assert.deepStrictEqual(fixed.flags, []);
  assert.deepStrictEqual([...fixed.judged].sort(), ['b', 'typo']);
  // Белгисиз таклифлар — аввалгидек (битта таклиф ҳам баҳоланган ҳисобланади).
  const plain = run([offer('x', { price: 10 })]);
  assert.deepStrictEqual(plain.regions.xorazm, [{ g: 'rice', v: '', u: 'kg', p: 10, n: 1, id: 'x' }]);
  assert.deepStrictEqual([...plain.judged], ['x']);
});

check('I9 белгили таклиф ёлғиз қолса — белги қўйилган кечадаги медианага солиштирилади: нархи тузатилса индексга қайтади', () => {
  // Регрессия (SRV-HELD-1, 2026-12-14): аввал ячейкада фақат белгилилар бўлса ҳеч ким баҳоланмасди — нархи тузатилган
  // таклиф ҳам индексга қайтмас, белгиси ёпилмасди (sm_price_flags'ни бошқа ҳеч ким ёзмайди).
  const held = new Set(['typo', 'typo2', 'moved', 'noref', 'otherRegion', 'otherGroup']);
  const ref = (x = {}) => ({ r: 'xorazm', g: 'rice', u: 'kg', mX2: 32000, ...x }); // медиана 16000
  const heldRefs = new Map([
    ['typo', ref()], ['typo2', ref()], ['moved', ref({ u: 'piece' })],
    ['otherRegion', ref({ r: 'fargona' })], ['otherGroup', ref({ g: 'onion' })],
  ]);
  const run = (offers, cfg = CFG) => X.buildIndex({ offers, groupUnits: UNITS, cfg, held, heldRefs });
  // Тузатилган нарх: 16200 ≥ 8000 — индексга киради, judged (runPriceIndex белгини 'normal' билан ёпади).
  const fixed = run([offer('typo', { price: 16200 })]);
  assert.deepStrictEqual(fixed.regions.xorazm, [{ g: 'rice', v: '', u: 'kg', p: 16200, n: 1, id: 'typo' }]);
  assert.deepStrictEqual(fixed.groups.rice, [{ r: 'xorazm', v: '', u: 'kg', p: 16200, n: 1, id: 'typo' }]);
  assert.deepStrictEqual([...fixed.judged], ['typo']);
  assert.deepStrictEqual(fixed.flags, []);
  assert.strictEqual(fixed.stats.held, 0);
  // Айнан ярми (8000) — шубҳали эмас (O2 қоидаси); бир сўм арзон — ушланади, индексда йўқ, белги очиқ.
  assert.deepStrictEqual([...run([offer('typo', { price: 8000 })]).judged], ['typo']);
  const still = run([offer('typo', { price: 7999 })]);
  assert.strictEqual(still.regions.xorazm, undefined);
  assert.deepStrictEqual([...still.judged], []);
  assert.deepStrictEqual(still.flags, []);
  assert.strictEqual(still.stats.held, 1);
  // Иккита белгили, бири ўз асосига кўра нормал (нархи тузатилган) — жорий медианага ишонса бўлади: БУТУН ячейка одатдаги
  // қоида билан баҳоланади (SRV-HELD-2, кўзғалмас нуқта — I10): (1100, 16200) → 8650 → 1100 < 4325 — шубҳали (белги
  // очиқ қолади, асоси бугунги медиана); 16200 — индексда.
  const two = run([offer('typo', { price: 16200 }), offer('typo2', { price: 1100 })]);
  assert.deepStrictEqual(two.regions.xorazm, [{ g: 'rice', v: '', u: 'kg', p: 16200, n: 1, id: 'typo' }]);
  assert.deepStrictEqual([...two.judged].sort(), ['typo', 'typo2']);
  assert.deepStrictEqual(two.flags.map((f) => [f.productId, f.medianX2]), [['typo2', 17300]]);
  assert.strictEqual(two.stats.held, 0);
  // Асос бошқа ячейкадан (бирлик ўзгарган) ёки асос йўқ — солиштириб бўлмайди: аввалги қарор (ушланади).
  const other = run([offer('moved', { price: 16200 }), offer('noref', { price: 16300 })]);
  assert.strictEqual(other.regions.xorazm, undefined);
  assert.deepStrictEqual([...other.judged], []);
  assert.strictEqual(other.stats.held, 2);
  // Асос бошқа вилоят ёки бошқа гуруҳ ячейкасидан (таклиф кўчирилган; SRV-TEST-2) — ҳам ушланади: эски ячейка
  // медианаси бу ячейка учун асос эмас. Ҳар бири алоҳида: вилоят ёки гуруҳ текшируви тушиб қолса — йиқилади.
  for (const id of ['otherRegion', 'otherGroup']) {
    const moved = run([offer(id, { price: 16200 })]);
    assert.strictEqual(moved.regions.xorazm, undefined, id);
    assert.deepStrictEqual([...moved.judged], [], id);
    assert.strictEqual(moved.stats.held, 1, id);
  }
  // Чегара — жорий созламадан (30 %: 11200 дан арзон — шубҳали).
  const cfg30 = X.configOf({ outlierPct: 30 });
  assert.deepStrictEqual([...run([offer('typo', { price: 11200 })], cfg30).judged], ['typo']);
  assert.strictEqual(run([offer('typo', { price: 11199 })], cfg30).stats.held, 1);
  // Белгисиз қўшни бор ячейка — жорий медиана (асос ишлатилмайди): (1000, 16000) → 8500 → 1000 шубҳали.
  const peer = run([offer('typo', { price: 1000 }), offer('b', { price: 16000 })]);
  assert.deepStrictEqual(peer.flags.map((f) => [f.productId, f.medianX2]), [['typo', 17000]]);
});

check('I10 белгилилар ячейкаси — кўзғалмас нуқта: биринчи ишга тушиш натижаси кейингиларида ўзгармайди (SRV-HELD-2)', () => {
  // Регрессия (SRV-HELD-2, 2026-12-14): f7dbb5e9 да тузатилган A белги асоси бўйича қайтарилиб, белгиси ёпиларди; шу
  // кунги қайта ишга тушишда (ёки эртасига) A «белгисиз» бўлиб, нархи ўзгармаган B жорий медиана билан қайта баҳоланар
  // ва қатор/белги ўзгарарди — нарх ўзгармасдан сохта «▼» (21-банд: қайта ишлаш бир хил натижа). runPriceIndex белги
  // ҳаёти: flags — очиқ (асос — шу кечанинг медианаси); judged, лекин flags да йўқ — ёпилади; қолганлари — ўзгармайди.
  const step = (offers, active) => {
    const built = X.buildIndex({ offers, groupUnits: UNITS, cfg: CFG, held: new Set(active.keys()), heldRefs: active });
    const next = new Map(active);
    for (const id of built.judged) next.delete(id);
    for (const f of built.flags) next.set(f.productId, { r: f.regionId, g: f.groupId, u: f.unit, mX2: f.medianX2 });
    return { built, next };
  };
  const snap = (b) => JSON.stringify({ regions: b.regions, groups: b.groups, flags: b.flags, judged: [...b.judged].sort() });
  const ref = (mX2) => ({ r: 'xorazm', g: 'rice', u: 'kg', mX2 });
  const runs = (offers, active, n = 3) => {
    const out = [];
    let cur = active;
    for (let i = 0; i < n; i += 1) {
      const s = step(offers, cur);
      out.push(s);
      cur = s.next;
    }
    return out;
  };
  // 1) A ва B медиана 10000 да белгиланган (C, D, E — 10000, бугун сотувда йўқ); A тузатилди (6000), B ўзгармади
  // (4000). A ўз асосига кўра нормал — ячейка жорий медиана билан: (4000, 6000) → 5000 → B ҳам нормал (одатдаги қоида).
  const main = runs([offer('A', { price: 6000 }), offer('B', { price: 4000 })], new Map([['A', ref(20000)], ['B', ref(20000)]]));
  assert.deepStrictEqual(main[0].built.regions.xorazm, [{ g: 'rice', v: '', u: 'kg', p: 4000, n: 2, id: 'B' }]);
  assert.deepStrictEqual(main[0].built.flags, []);
  assert.deepStrictEqual([...main[0].next.keys()], []);
  for (const s of main.slice(1)) assert.strictEqual(snap(s.built), snap(main[0].built));
  // 2) Тескари: иккаласи ҳам ўз асосига кўра нормал, лекин жорий медианага кўра B (3000) шубҳали — биринчи ишдаёқ
  // белгиланади (асоси 13000), A қолади; кейингиларида ўзгармайди (аввал: биринчиси p 3000, иккинчиси p 10000).
  const rev = runs([offer('A', { price: 10000 }), offer('B', { price: 3000 })], new Map([['A', ref(20000)], ['B', ref(12000)]]));
  assert.deepStrictEqual(rev[0].built.regions.xorazm, [{ g: 'rice', v: '', u: 'kg', p: 10000, n: 1, id: 'A' }]);
  assert.deepStrictEqual(rev[0].built.flags.map((f) => [f.productId, f.medianX2]), [['B', 13000]]);
  for (const s of rev.slice(1)) assert.strictEqual(snap(s.built), snap(rev[0].built));
  // 3) Бирортаси ҳам ўз асосига кўра нормал эмас — ҳеч ким баҳоланмайди, белгилар ўзгармайди (I8/I9 қоидаси).
  const stuck = runs([offer('A', { price: 1000 }), offer('B', { price: 1100 })], new Map([['A', ref(20000)], ['B', ref(20000)]]));
  assert.strictEqual(stuck[0].built.regions.xorazm, undefined);
  assert.deepStrictEqual([...stuck[0].built.judged], []);
  assert.strictEqual(stuck[0].built.stats.held, 2);
  assert.deepStrictEqual([...stuck[2].next.keys()].sort(), ['A', 'B']);
  for (const s of stuck.slice(1)) assert.strictEqual(snap(s.built), snap(stuck[0].built));
});

check('I11 кўзғалмас нуқта — 500 та тасодифий ячейка (қатъий seed): 1-иш натижаси 2- ва 3-ишда ўзгармайди (SRV-HELD-2)', () => {
  // Ҳар ҳолатда: 1–6 таклиф бир ячейкада, баъзилари белгили (асоси шу ячейка / бошқа бирлик / йўқ), чегара 30/50/70 %.
  // Белги ҳаёти I10 даги каби (runPriceIndex). Бир кунда қайта ишлаш ёки нарх ўзгармаган эртанги кун — бир хил натижа.
  let seed = 20261214;
  // Юқори битлар (LCG паст битлари қисқа даврли — ҳолатлар бир хил такрорланарди).
  const rnd = (n) => { seed = (seed * 1103515245 + 12345) % 2147483648; return Math.floor((seed / 2147483648) * n); };
  const snap = (b) => JSON.stringify({ regions: b.regions, flags: b.flags, judged: [...b.judged].sort(), held: b.stats.held });
  for (let k = 0; k < 500; k += 1) {
    const cfg = X.configOf({ outlierPct: [30, 50, 70][rnd(3)] });
    const n = 1 + rnd(6);
    const offers = [];
    let active = new Map();
    for (let i = 0; i < n; i += 1) {
      const id = `o${i}`;
      offers.push(offer(id, { price: 1000 + rnd(19001) }));
      const kind = rnd(4); // 0 — белгисиз; 1 — асос шу ячейка; 2 — асос бошқа бирлик; 3 — асос йўқ
      if (kind) active.set(id, kind === 3 ? undefined : { r: 'xorazm', g: 'rice', u: kind === 1 ? 'kg' : 'piece', mX2: 2 * (1000 + rnd(19001)) });
    }
    const states = [];
    for (let i = 0; i < 3; i += 1) {
      const refs = new Map([...active].filter(([, v]) => v));
      const built = X.buildIndex({ offers, groupUnits: UNITS, cfg, held: new Set(active.keys()), heldRefs: refs });
      states.push(snap(built));
      const next = new Map(active);
      for (const id of built.judged) next.delete(id);
      for (const f of built.flags) next.set(f.productId, { r: f.regionId, g: f.groupId, u: f.unit, mX2: f.medianX2 });
      active = next;
    }
    assert.strictEqual(states[1], states[0], `case ${k}`);
    assert.strictEqual(states[2], states[0], `case ${k}`);
  }
});

check('PF1 PRODUCT_FIELDS: ҳисоб ўқийдиган ҳар майдон select() рўйхатида, ортиқчаси йўқ (SRV-TEST-1)', () => {
  // runPriceIndex таклифларни `.select(...PRODUCT_FIELDS)` билан ўқийди: рўйхатда йўқ майдон production'да undefined
  // бўлади (масалан qtyStep/smMinQty — буюртма қилиб бўладиган қолдиқ қоидаси жимгина бузилади), соф тестлар эса тўлиқ
  // маълумот беради. Шу сабаб ҳисоб ўқиган майдонлар ёзиб олинади ва рўйхат билан солиштирилади.
  const seen = new Set();
  const spy = (o) => ({
    id: o.id,
    data: new Proxy(o.data, {
      get(t, k, r) { if (typeof k === 'string') seen.add(k); return Reflect.get(t, k, r); },
      has(t, k) { if (typeof k === 'string') seen.add(k); return Reflect.has(t, k); },
    }),
  });
  const list = [
    offer('a', { price: 16000, smBuyerPrice: 16500, qtyStep: 0.5, stock: 3, smVariety: { id: 'lazer' } }),
    offer('b', { price: 80000, unit: 'pack', packQty: 5, packUnit: 'kg', smPartnerKey: 'p1', smMinQty: 2, stock: 4 }),
    offer('c', { price: 12000, smPartnerKey: 'p_farm', stock: 9 }),
    offer('d', { price: 1000, stock: 9 }),
    offer('e', { price: 15000 }),
  ].map(spy);
  const out = X.buildIndex({ offers: list, groupUnits: UNITS, cfg: CFG, held: new Set(['zz']), farmer: FARMER, contracted: new Set(['p_farm']) });
  assert.strictEqual(out.stats.farmerClosed, 1);
  assert.strictEqual(out.stats.outliers, 1);
  assert.deepStrictEqual([...seen].filter((k) => !X.PRODUCT_FIELDS.includes(k)), [], 'select() да йўқ майдон ўқиляпти');
  assert.deepStrictEqual(X.PRODUCT_FIELDS.filter((k) => !seen.has(k)), [], 'ўқилмайдиган майдон select() да (ортиқча трафик, 37-банд)');
});

check('P1 id прототип калити бўлса ҳам ҳисоб йиқилмайди (constructor, hasOwnProperty); «__x__» — Firestore заҳираси, кирмайди', () => {
  // Регрессия (server-index-3): smGroupId 'constructor' (таксономия ID_RE рухсат беради) — groups[g].push TypeError, тунги
  // иш бутунлай ёзмасди.
  const units = X.groupUnitsOf({ categories: [{ id: 'toys', groups: [{ id: 'constructor', unit: 'piece' }, { id: 'rice', unit: 'kg' }] }] });
  const { unit, ...noUnit } = offer('c2', { smGroupId: 'constructor', price: 5200 }).data;
  const out = X.buildIndex({
    offers: [
      offer('c1', { smGroupId: 'constructor', unit: 'piece', price: 5000 }),
      { id: 'c2', data: noUnit }, // бирлик гуруҳдан (дона)
      offer('h1', { smGroupId: 'hasOwnProperty', unit: 'piece', price: 700 }),
      offer('t1', { smGroupId: 'toString', price: 800 }), // таксономияда йўқ, бирлиги ўзида (кг)
      offer('r1', { smRegionId: 'constructor', price: 15000 }),
      offer('r2', { smRegionId: '__proto__' }),
      offer('r3', { smRegionId: '__x__' }),
      offer('ok', { price: 16000 }),
    ],
    groupUnits: units,
    cfg: CFG,
  });
  assert.deepStrictEqual(out.regions.xorazm, [
    { g: 'constructor', v: '', u: 'piece', p: 5000, n: 2, id: 'c1' },
    { g: 'hasOwnProperty', v: '', u: 'piece', p: 700, n: 1, id: 'h1' },
    { g: 'rice', v: '', u: 'kg', p: 16000, n: 1, id: 'ok' },
    { g: 'toString', v: '', u: 'kg', p: 800, n: 1, id: 't1' },
  ]);
  assert.deepStrictEqual(out.regions.constructor, [{ g: 'rice', v: '', u: 'kg', p: 15000, n: 1, id: 'r1' }]);
  assert.strictEqual(out.stats.noRegion, 2);
  assert.deepStrictEqual(Object.keys(out.groups).sort(), ['constructor', 'hasOwnProperty', 'rice', 'toString']);
  assert.deepStrictEqual(Object.keys(out.regions).sort(), ['constructor', 'xorazm']);
});

check('K1 ҳисоб қоидаси калити: версия + outlierPct (тарих фақат шу калит тенг бўлса солиштирилади)', () => {
  assert.strictEqual(X.ruleKeyOf(CFG), `${X.INDEX_RULES}:50`);
  assert.strictEqual(X.ruleKeyOf(X.configOf({ outlierPct: 30 })), `${X.INDEX_RULES}:30`);
  // 3 — SRV-HELD-1, SRV-FARMER-1; 4 — белгилилар ячейкаси жорий медиана билан (SRV-HELD-2) (2026-12-14).
  assert.ok(Number.isInteger(X.INDEX_RULES) && X.INDEX_RULES >= 4);
  assert.strictEqual(X.APP_CATALOG_LIMIT, 2000);
});

check('S1 тунги жадвал 02:50 (Тошкент) ва схема 1; коллекция номлари', () => {
  assert.strictEqual(X.SCHEDULE, '50 2 * * *');
  assert.strictEqual(X.SCHEMA, 1);
  assert.deepStrictEqual([X.INDEX, X.GROUPS, X.FLAGS, X.CONFIG_DOC.join('/')], ['sm_price_index', 'sm_price_index_groups', 'sm_price_flags', 'settings/sm_price_index']);
});

console.log(`\n${passed} passed, ${failed} failed`);
if (failed) process.exit(1);
