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
// Ҳар таклиф — АЛОҲИДА сотувчи (smPartnerKey `s_<id>`), бошқача берилмаса: эга 2026-12-14 (1-савол) медиана сотувчи
// бўйича ва камида 2 сотувчи шарти билан — шундай маълумотда медиана аввалгидек «ҳар таклиф бир марта». Калитсиз
// (админ/эски, битта сотувчи '') таклиф керак бўлса — `smPartnerKey: undefined`.
const offer = (id, x = {}) => ({
  id,
  data: { smGroupId: 'rice', smStatus: 'active', price: 16000, stock: 50, smRegionId: 'xorazm', unit: 'kg', smPartnerKey: `s_${id}`, ...x },
});
const build = (offers, cfg = CFG) => X.buildIndex({ offers, groupUnits: UNITS, cfg });
const row = (rows, x) => rows.find((r) => Object.entries(x).every(([k, v]) => r[k] === v));

check('C1 configOf: йўқ — DEFAULTS (50 %, маълумот кам < 2, 30 кун, ёқилган; 2 сотувчи, навда 3 таклиф, чиқарилган гуруҳ йўқ)', () => {
  // 2026-12-14: minSellers (1-савол), varietyMinOffers (5-савол), excludeGroupIds (2-савол) қўшилди.
  const base = { enabled: true, outlierPct: 50, lowDataBelow: 2, historyDays: 30, minSellers: 2, varietyMinOffers: 3, excludeGroupIds: [], problems: [] };
  assert.deepStrictEqual(X.configOf(undefined), base);
  assert.deepStrictEqual(X.configOf({ enabled: false, outlierPct: 40, lowDataBelow: 3, historyDays: 14, minSellers: 3, varietyMinOffers: 4, excludeGroupIds: ['grain_other'] }),
    { enabled: false, outlierPct: 40, lowDataBelow: 3, historyDays: 14, minSellers: 3, varietyMinOffers: 4, excludeGroupIds: ['grain_other'], problems: [] });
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
  assert.deepStrictEqual(out.regions.xorazm, [{ g: 'rice', v: '', u: 'kg', p: 16500, n: 4, s: 4, id: 'o1' }]);
  assert.deepStrictEqual(out.groups.rice, [{ r: 'xorazm', v: '', u: 'kg', p: 16500, n: 4, s: 4, id: 'o1' }]);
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
  assert.deepStrictEqual(out.regions.xorazm, [{ g: 'rice', v: '', u: 'kg', p: 20000, n: 1, s: 1, id: 'ok' }]);
  assert.strictEqual(out.stats.offers, 9);
  assert.strictEqual(out.stats.sellable, 1);
});

check('I3 харидор нархи (smBuyerPrice — «AVA ҳақи билан»); нотўғри smBuyerPrice — price', () => {
  const out = build([offer('a', { price: 15000, smBuyerPrice: 15800 }), offer('b', { price: 15500, smBuyerPrice: 0 }),
    offer('c', { price: 15700, smBuyerPrice: 15600.5 })]);
  assert.deepStrictEqual(out.regions.xorazm, [{ g: 'rice', v: '', u: 'kg', p: 15500, n: 3, s: 3, id: 'b' }]);
});

check('I4 вилоятсиз таклиф кирмайди (тахмин йўқ) — noRegion санади; вилоятлар алоҳида', () => {
  const out = build([offer('x1', { price: 16000 }), offer('f1', { price: 15000, smRegionId: 'fargona' }),
    offer('n1', { price: 1000, smRegionId: '' }), offer('n2', { price: 1000, smRegionId: undefined }), offer('n3', { price: 1000, smRegionId: 'bad id!' })]);
  assert.deepStrictEqual(Object.keys(out.regions).sort(), ['fargona', 'xorazm']);
  assert.strictEqual(out.regions.fargona[0].p, 15000);
  assert.strictEqual(out.stats.noRegion, 3);
  assert.deepStrictEqual(out.groups.rice.map((r) => r.r), ['fargona', 'xorazm']);
});

check('I5 ҳар хил бирлик аралашмайди: кг ва 5 кг қоп (кг нархи) бирга; гуруҳ бирлигидан бошқаси (дона) — кирмайди (9-савол); ўлчамсиз қадоқ — йўқ', () => {
  // 2026-12-14 (9-савол): аввал дона таклифи алоҳида қатор эди ({u:'piece'}); энди гуруҳ бутун мамлакатда битта
  // бирликда (гуруч — кг), дона таклифи индексга ҳам, медианага ҳам кирмайди — unitMismatch.
  const out = build([
    offer('kg1', { price: 16000 }),
    offer('bag5', { price: 75000, unit: 'pack', packQty: 5, packUnit: 'kg' }), // 15000 / кг
    offer('pc1', { price: 900, unit: 'piece' }),
    offer('pack?', { price: 10, unit: 'pack' }),
  ]);
  assert.deepStrictEqual(out.regions.xorazm, [
    { g: 'rice', v: '', u: 'kg', p: 15000, n: 2, s: 2, id: 'bag5' },
  ]);
  assert.strictEqual(out.stats.notComparable, 1);
  assert.strictEqual(out.stats.unitMismatch, 1);
});

check('O1 «50 %дан ортиқ арзон» — индексга кирмайди, flags га тушади (медиана, сон, чегара сақланади)', () => {
  const out = build([offer('a', { price: 16000 }), offer('b', { price: 16500 }), offer('c', { price: 17000 }), offer('typo', { price: 1600 })]);
  // Медиана (1600, 16000, 16500, 17000) = (16000 + 16500) / 2 = 16250 → чегара 8125.
  assert.deepStrictEqual(out.regions.xorazm, [{ g: 'rice', v: '', u: 'kg', p: 16000, n: 3, s: 3, id: 'a' }]);
  // 2026-12-14: белгига тўплам тури (basis) ва ундаги турли сотувчилар сони (sellers) қўшилди.
  assert.deepStrictEqual(out.flags, [{ productId: 'typo', groupId: 'rice', regionId: 'xorazm', unit: 'kg', varietyId: '', price: 1600,
    offerPrice: 1600, medianX2: 32500, offers: 4, sellers: 4, basis: 'group', outlierPct: 50 }]);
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
  assert.deepStrictEqual(out.regions.xorazm[0], { g: 'rice', v: '', u: 'kg', p: 7000, n: 4, s: 4, id: 'v2a' });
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
    { g: 'rice', v: '', u: 'kg', p: 15900, n: 5, s: 5, id: 'none' },
    { g: 'rice', v: 'devzira', u: 'kg', p: 18000, n: 1, s: 1, id: 'd1' },
    { g: 'rice', v: 'lazer', u: 'kg', p: 16500, n: 2, s: 2, id: 'l1' },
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
  const today = [{ g: 'rice', v: '', u: 'kg', p: 16000, n: 3, s: 3, id: 'a' }, { g: 'rice', v: 'lazer', u: 'kg', p: 16500, n: 2, s: 2, id: 'b' },
    { g: 'egg', v: '', u: 'piece', p: 900, n: 1, s: 1, id: 'c' }];
  const prev = [{ g: 'rice', v: '', u: 'kg', p: 17000, n: 2 }, { g: 'egg', v: '', u: 'kg', p: 1, n: 1 }];
  const prev7 = [{ g: 'rice', v: 'lazer', u: 'kg', p: 18000, n: 1 }, { g: 'rice', u: 'kg', p: 16800, n: 1 }];
  assert.deepStrictEqual(X.withHistory(today, prev, prev7), [
    { g: 'rice', v: '', u: 'kg', p: 16000, n: 3, s: 3, id: 'a', p1: 17000, p7: 16800 },
    { g: 'rice', v: 'lazer', u: 'kg', p: 16500, n: 2, s: 2, id: 'b', p7: 18000 },
    { g: 'egg', v: '', u: 'piece', p: 900, n: 1, s: 1, id: 'c' },
  ]);
  assert.deepStrictEqual(X.withHistory(today, undefined, null).map((r) => Object.keys(r).length), [7, 7, 7]);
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
    offer('minqAva', { price: 11500, stock: 3, qtyStep: 1, smMinQty: 5, smPartnerKey: undefined }), // ҳамкорсиз: минимум буюртмада текширилмайди — бор
    offer('odd', { price: 10500, stock: 3, qtyStep: 2, smMinQty: 3, smPartnerKey: 'p1' }), // энг кичик рухсат 4 — йўқ
  ]);
  assert.deepStrictEqual(out.regions.xorazm, [{ g: 'rice', v: '', u: 'kg', p: 11500, n: 4, s: 4, id: 'minqAva' }]);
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
    offer('farmNoKey', { price: 12400, smPartnerKey: undefined }), // ҳамкорсиз — бор
    offer('eggFarm', { smGroupId: 'egg', unit: 'piece', price: 900, smPartnerKey: 'p_farm' }), // деҳқон гуруҳи эмас — бор
  ];
  const run = (farmer, keys = contracted) => X.buildIndex({ offers: list, groupUnits: UNITS, cfg: CFG, farmer, contracted: keys });
  const closed = run(FARMER);
  assert.deepStrictEqual(closed.regions.xorazm, [
    { g: 'egg', v: '', u: 'piece', p: 900, n: 1, s: 1, id: 'eggFarm' },
    { g: 'rice', v: '', u: 'kg', p: 12100, n: 3, s: 3, id: 'farmEnded' },
  ]);
  assert.strictEqual(closed.stats.farmerClosed, 3);
  // off — ҳеч кимга очиқ эмас (farmerDirectOpen false) — ҳам ёпиқ.
  assert.deepStrictEqual(run({ ...FARMER, stage: 'off' }).regions.xorazm[1], { g: 'rice', v: '', u: 'kg', p: 12100, n: 3, s: 3, id: 'farmEnded' });
  // public — ҳамма учун очиқ; созлама йўқ/бузуқ (null) — деҳқон режими йўқ, таклиф оддий (сервер ҳам шундай).
  const open = { g: 'rice', v: '', u: 'kg', p: 11900, n: 6, s: 6, id: 'farmStale' };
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
  assert.deepStrictEqual(peer.regions.xorazm, [{ g: 'rice', v: '', u: 'kg', p: 16000, n: 1, s: 1, id: 'b' }]);
  assert.deepStrictEqual(peer.flags.map((f) => f.productId), ['typo']);
  assert.deepStrictEqual([...peer.judged].sort(), ['b', 'typo']);
  // Тузатилган нарх қўшни билан — нормал: индексга қайтади, judged ичида (runPriceIndex белгини ёпади).
  const fixed = run([offer('typo', { price: 15800 }), offer('b', { price: 16000 })]);
  assert.deepStrictEqual(fixed.regions.xorazm, [{ g: 'rice', v: '', u: 'kg', p: 15800, n: 2, s: 2, id: 'typo' }]);
  assert.deepStrictEqual(fixed.flags, []);
  assert.deepStrictEqual([...fixed.judged].sort(), ['b', 'typo']);
  // Белгисиз таклифлар — аввалгидек (битта таклиф ҳам баҳоланган ҳисобланади).
  const plain = run([offer('x', { price: 10 })]);
  assert.deepStrictEqual(plain.regions.xorazm, [{ g: 'rice', v: '', u: 'kg', p: 10, n: 1, s: 1, id: 'x' }]);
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
  assert.deepStrictEqual(fixed.regions.xorazm, [{ g: 'rice', v: '', u: 'kg', p: 16200, n: 1, s: 1, id: 'typo' }]);
  assert.deepStrictEqual(fixed.groups.rice, [{ r: 'xorazm', v: '', u: 'kg', p: 16200, n: 1, s: 1, id: 'typo' }]);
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
  assert.deepStrictEqual(two.regions.xorazm, [{ g: 'rice', v: '', u: 'kg', p: 16200, n: 1, s: 1, id: 'typo' }]);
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
  assert.deepStrictEqual(main[0].built.regions.xorazm, [{ g: 'rice', v: '', u: 'kg', p: 4000, n: 2, s: 2, id: 'B' }]);
  assert.deepStrictEqual(main[0].built.flags, []);
  assert.deepStrictEqual([...main[0].next.keys()], []);
  for (const s of main.slice(1)) assert.strictEqual(snap(s.built), snap(main[0].built));
  // 2) Тескари: иккаласи ҳам ўз асосига кўра нормал, лекин жорий медианага кўра B (3000) шубҳали — биринчи ишдаёқ
  // белгиланади (асоси 13000), A қолади; кейингиларида ўзгармайди (аввал: биринчиси p 3000, иккинчиси p 10000).
  const rev = runs([offer('A', { price: 10000 }), offer('B', { price: 3000 })], new Map([['A', ref(20000)], ['B', ref(12000)]]));
  assert.deepStrictEqual(rev[0].built.regions.xorazm, [{ g: 'rice', v: '', u: 'kg', p: 10000, n: 1, s: 1, id: 'A' }]);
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
    { g: 'constructor', v: '', u: 'piece', p: 5000, n: 2, s: 2, id: 'c1' },
    { g: 'hasOwnProperty', v: '', u: 'piece', p: 700, n: 1, s: 1, id: 'h1' },
    { g: 'rice', v: '', u: 'kg', p: 16000, n: 1, s: 1, id: 'ok' },
    { g: 'toString', v: '', u: 'kg', p: 800, n: 1, s: 1, id: 't1' },
  ]);
  assert.deepStrictEqual(out.regions.constructor, [{ g: 'rice', v: '', u: 'kg', p: 15000, n: 1, s: 1, id: 'r1' }]);
  assert.strictEqual(out.stats.noRegion, 2);
  assert.deepStrictEqual(Object.keys(out.groups).sort(), ['constructor', 'hasOwnProperty', 'rice', 'toString']);
  assert.deepStrictEqual(Object.keys(out.regions).sort(), ['constructor', 'xorazm']);
});

check('K1 ҳисоб қоидаси калити: версия + outlierPct + minSellers + varietyMinOffers (тарих фақат шу калит тенг бўлса солиштирилади)', () => {
  // 2026-12-14: калитга minSellers ва varietyMinOffers қўшилди (қайси таклиф киришини ўзгартиради); excludeGroupIds — йўқ.
  assert.strictEqual(X.ruleKeyOf(CFG), `${X.INDEX_RULES}:50:2:3`);
  assert.strictEqual(X.ruleKeyOf(X.configOf({ outlierPct: 30 })), `${X.INDEX_RULES}:30:2:3`);
  assert.strictEqual(X.ruleKeyOf(X.configOf({ minSellers: 3 })), `${X.INDEX_RULES}:50:3:3`);
  assert.strictEqual(X.ruleKeyOf(X.configOf({ varietyMinOffers: 4 })), `${X.INDEX_RULES}:50:2:4`);
  assert.strictEqual(X.ruleKeyOf(X.configOf({ excludeGroupIds: ['grain_other'] })), X.ruleKeyOf(CFG));
  // 3 — SRV-HELD-1, SRV-FARMER-1; 4 — белгилилар ячейкаси жорий медиана билан (SRV-HELD-2); 5 — эга қарорлари 2026-12-14.
  assert.strictEqual(X.INDEX_RULES, 5);
  assert.strictEqual(X.APP_CATALOG_LIMIT, 2000);
});

check('S1 тунги жадвал 02:50 (Тошкент) ва схема 1; коллекция номлари', () => {
  assert.strictEqual(X.SCHEDULE, '50 2 * * *');
  assert.strictEqual(X.SCHEMA, 1);
  assert.deepStrictEqual([X.INDEX, X.GROUPS, X.FLAGS, X.CONFIG_DOC.join('/')], ['sm_price_index', 'sm_price_index_groups', 'sm_price_flags', 'settings/sm_price_index']);
  assert.deepStrictEqual([X.MODULE_DEFAULTS_DOC.join('/'), X.SM_MODULE_ID], ['config/module_defaults', 'supermarket']);
});

// ── Эга қарорлари 2026-12-14 ──

check('C3 configOf: minSellers 2..20, varietyMinOffers 2..50, excludeGroupIds (≤ 200 id, ҳар бири тўғри) — чегаралар; хато — сукут + problems', () => {
  const ok = X.configOf({ minSellers: 2, varietyMinOffers: 2 });
  assert.deepStrictEqual([ok.minSellers, ok.varietyMinOffers, ok.problems], [2, 2, []]);
  const hi = X.configOf({ minSellers: 20, varietyMinOffers: 50 });
  assert.deepStrictEqual([hi.minSellers, hi.varietyMinOffers, hi.problems], [20, 50, []]);
  for (const [raw, key] of [[{ minSellers: 1 }, 'minSellers'], [{ minSellers: 21 }, 'minSellers'], [{ minSellers: '2' }, 'minSellers'], [{ minSellers: 2.5 }, 'minSellers'],
    [{ varietyMinOffers: 1 }, 'varietyMinOffers'], [{ varietyMinOffers: 51 }, 'varietyMinOffers'], [{ varietyMinOffers: null }, 'varietyMinOffers']]) {
    const c = X.configOf(raw);
    assert.deepStrictEqual(c.problems, [key], JSON.stringify(raw));
    assert.strictEqual(c[key], X.DEFAULTS[key], JSON.stringify(raw));
  }
  const ids = (n) => Array.from({ length: n }, (_, i) => `g${i}`);
  assert.deepStrictEqual(X.configOf({ excludeGroupIds: ids(200) }).excludeGroupIds, ids(200));
  assert.deepStrictEqual(X.configOf({ excludeGroupIds: [] }).problems, []);
  for (const bad of [ids(201), 'grain_other', ['ok_id', 'bad id'], ['__x__'], [1], [''], null, { a: 1 }]) {
    const c = X.configOf({ excludeGroupIds: bad });
    assert.deepStrictEqual([c.excludeGroupIds, c.problems], [[], ['excludeGroupIds']], JSON.stringify(bad).slice(0, 40));
  }
  // Сукут массиви музлатилган — қайтган рўйхат нусха (чақирувчи ўзгартирса DEFAULTS бузилмайди).
  const c = X.configOf(null);
  c.excludeGroupIds.push('x');
  assert.deepStrictEqual(X.configOf(null).excludeGroupIds, []);
});

check('Q1a медиана СОТУВЧИ бўйича: битта сотувчининг кўп қиммат таклифи медианани сурмайди; сотувчининг энг арзони олинади', () => {
  // Таклиф бўйича медиана (9000, 10500, 20000 × 5) = 20000 → чегара 10000 → 9000 шубҳали бўларди.
  const a = (i, p) => offer(`a${i}`, { price: p, smPartnerKey: 'A' });
  const many = [offer('b', { price: 9000 }), offer('c', { price: 10500 }), a(0, 20000), a(1, 20000), a(2, 20000), a(3, 20000), a(4, 20000)];
  const out = build(many);
  // Сотувчи бўйича: A 20000, b 9000, c 10500 → медиана 10500 → чегара 5250 → ҳеч ким шубҳали эмас.
  assert.deepStrictEqual(out.flags, []);
  assert.deepStrictEqual(out.regions.xorazm, [{ g: 'rice', v: '', u: 'kg', p: 9000, n: 7, s: 3, id: 'b' }]);
  // Манфий назорат: ўша нархлар, ҳар таклиф алоҳида сотувчи — таклиф бўйича медиана, 9000 шубҳали.
  const distinct = build(many.map((o) => offer(o.id, { price: o.data.price })));
  assert.deepStrictEqual(distinct.flags.map((f) => [f.productId, f.medianX2, f.sellers, f.offers]), [['b', 40000, 7, 7]]);
  // Сотувчининг ўз қиммат таклифлари унинг хато арзон таклифини яширмайди (медианада A — энг арзони, 1000).
  const typo = build([a(0, 30000), a(1, 1000), offer('b', { price: 16000 }), offer('c', { price: 16500 })]);
  assert.deepStrictEqual(typo.flags.map((f) => [f.productId, f.medianX2, f.sellers, f.offers]), [['a1', 32000, 3, 4]]);
  assert.deepStrictEqual(typo.regions.xorazm, [{ g: 'rice', v: '', u: 'kg', p: 16000, n: 3, s: 3, id: 'b' }]);
});

check('Q1b тўпламда сотувчи < 2 — текширув йўқ (текширувсиз киради); айнан 2 — текширилади; калитсиз таклифлар — битта сотувчи', () => {
  const one = build([offer('t', { price: 1000, smPartnerKey: 'A' }), offer('n', { price: 20000, smPartnerKey: 'A' })]);
  assert.deepStrictEqual(one.flags, []);
  assert.deepStrictEqual(one.regions.xorazm, [{ g: 'rice', v: '', u: 'kg', p: 1000, n: 2, s: 1, id: 't' }]);
  assert.deepStrictEqual([one.stats.unchecked, one.stats.outliers, one.stats.held], [2, 0, 0]);
  assert.deepStrictEqual([...one.judged].sort(), ['n', 't']);
  // Калитсиз (йўқ, '', бўш жой) — битта сотувчи '' (INFERRED): уч таклиф ҳам текширувсиз.
  const legacy = build([offer('t', { price: 1000, smPartnerKey: undefined }), offer('n', { price: 20000, smPartnerKey: '' }),
    offer('m', { price: 21000, smPartnerKey: '  ' })]);
  assert.deepStrictEqual([legacy.flags, legacy.stats.unchecked], [[], 3]);
  // Чегара: иккинчи сотувчи — текширув бор: A (1000, 20000) → 1000; B 21000 → медиана 11000 → чегара 5500.
  const twoList = [offer('t', { price: 1000, smPartnerKey: 'A' }), offer('n', { price: 20000, smPartnerKey: 'A' }), offer('b', { price: 21000, smPartnerKey: 'B' })];
  const two = build(twoList);
  assert.deepStrictEqual(two.flags.map((f) => [f.productId, f.sellers, f.offers, f.medianX2, f.basis]), [['t', 2, 3, 22000, 'group']]);
  assert.deepStrictEqual(two.regions.xorazm, [{ g: 'rice', v: '', u: 'kg', p: 20000, n: 2, s: 2, id: 'n' }]);
  assert.strictEqual(two.stats.unchecked, 0);
  // minSellers созламадан: 3 бўлса — 2 сотувчи кам, текширув йўқ.
  assert.deepStrictEqual(build(twoList, X.configOf({ minSellers: 3 })).flags, []);
  assert.strictEqual(X.sellerKeyOf({ smPartnerKey: ' p1 ' }), 'p1');
  assert.deepStrictEqual([X.sellerKeyOf({}), X.sellerKeyOf({ smPartnerKey: 7 }), X.sellerKeyOf(null)], ['', '', '']);
});

check('Q1d қаторда сотувчилар сони `s` (SRV-Q1-LOWDATA): битта сотувчининг 2 таклифи — n 2, s 1 (текширилмаган нарх ажралади)', () => {
  // Битта сотувчи (1000 хато, 20000) — тўплам текширилмайди (1-савол), n 2 ≥ lowDataBelow: аввал қатор «маълумот кам» эмас
  // ва текширилмаган эди. s 1 < minSellers — илова «маълумот кам» деб кўрсатиши учун (PROPOSED, эга қарори керак).
  const one = build([offer('typo', { price: 1000, smPartnerKey: 'A' }), offer('real', { price: 20000, smPartnerKey: 'A' })]);
  assert.deepStrictEqual(one.regions.xorazm, [{ g: 'rice', v: '', u: 'kg', p: 1000, n: 2, s: 1, id: 'typo' }]);
  assert.deepStrictEqual(one.groups.rice, [{ r: 'xorazm', v: '', u: 'kg', p: 1000, n: 2, s: 1, id: 'typo' }]);
  // Чегара: иккинчи сотувчи — s 2 (айнан minSellers), текширув бор (typo белгиланади).
  const two = build([offer('typo', { price: 1000, smPartnerKey: 'A' }), offer('real', { price: 20000, smPartnerKey: 'A' }),
    offer('b', { price: 21000, smPartnerKey: 'B' })]);
  assert.deepStrictEqual([two.regions.xorazm, two.flags.map((f) => f.productId)],
    [[{ g: 'rice', v: '', u: 'kg', p: 20000, n: 2, s: 2, id: 'real' }], ['typo']]);
  // Нав қатори — фақат шу нав таклифлари сотувчилари; кунлик нусхада s йўқ (тарих солиштирмаси ўзгармайди).
  const v = build([offer('a', { smVariety: { id: 'lazer' } }), offer('b', { smVariety: { id: 'lazer' }, smPartnerKey: 's_a' }), offer('c')]);
  assert.deepStrictEqual(v.regions.xorazm.map((r) => [r.v, r.n, r.s]), [['', 3, 2], ['lazer', 2, 1]]);
  assert.deepStrictEqual(X.withHistory(one.regions.xorazm, [{ g: 'rice', v: '', u: 'kg', p: 20000, n: 1 }], [])[0],
    { g: 'rice', v: '', u: 'kg', p: 1000, n: 2, s: 1, id: 'typo', p1: 20000 });
});

check('Q1c битта сотувчи тўпламидаги белгили таклиф — белги кечасидаги медианага: ҳали арзон — ушланади, тузатилса — қайтади', () => {
  const held = new Set(['t']);
  const heldRefs = new Map([['t', { r: 'xorazm', g: 'rice', u: 'kg', mX2: 32000 }]]); // медиана 16000 → чегара 8000
  const run = (p) => X.buildIndex({ offers: [offer('t', { price: p, smPartnerKey: 'A' }), offer('n', { price: 20000, smPartnerKey: 'A' })],
    groupUnits: UNITS, cfg: CFG, held, heldRefs });
  const still = run(1000);
  assert.deepStrictEqual(still.regions.xorazm, [{ g: 'rice', v: '', u: 'kg', p: 20000, n: 1, s: 1, id: 'n' }]);
  assert.deepStrictEqual([still.stats.held, still.stats.unchecked, still.flags.length, still.judged.has('t')], [1, 1, 0, false]);
  const fixed = run(9000);
  assert.deepStrictEqual(fixed.regions.xorazm, [{ g: 'rice', v: '', u: 'kg', p: 9000, n: 2, s: 1, id: 't' }]);
  assert.deepStrictEqual([fixed.stats.held, fixed.flags.length, fixed.judged.has('t')], [0, 0, true]); // белги 'normal' билан ёпилади
  // Чегара: айнан ярми (8000) — қайтади; бир сўм арзон — ушланади.
  assert.strictEqual(run(8000).judged.has('t'), true);
  assert.strictEqual(run(7999).stats.held, 1);
});

// 5-савол: нав «ўз тўплами» — камида 3 таклиф ва 2 сотувчи. Навсиз C1..C3 — ҳар бири алоҳида сотувчи.
const CHEAP = () => [offer('C1', { price: 10000 }), offer('C2', { price: 11000 }), offer('C3', { price: 12000 })];
const lazer = (id, price, seller) => offer(id, { price, smPartnerKey: seller, smVariety: { id: 'lazer' } });

check('Q5a нав ячейкада 3 таклиф ва 2 сотувчи — НАВ медианаси (variety); навга кирмаганлар — гуруҳ медианаси', () => {
  const out = build([lazer('L1', 30000, 's1'), lazer('L2', 31000, 's1'), lazer('L3', 9000, 's2'), ...CHEAP()]);
  // Нав: s1 30000, s2 9000 → M2 39000 → чегара 9750 → L3 шубҳали. Гуруҳ медианаси (9000, 10000, 11000, 12000, 30000)
  // = 11000 бўлганда L3 шубҳали эмас эди.
  assert.deepStrictEqual(out.flags.map((f) => [f.productId, f.basis, f.sellers, f.offers, f.medianX2, f.varietyId]),
    [['L3', 'variety', 2, 3, 39000, 'lazer']]);
  assert.deepStrictEqual(out.regions.xorazm, [
    { g: 'rice', v: '', u: 'kg', p: 10000, n: 5, s: 4, id: 'C1' },
    { g: 'rice', v: 'lazer', u: 'kg', p: 30000, n: 2, s: 1, id: 'L1' },
  ]);
});

check('Q5b нав 2 таклифли — гуруҳ медианаси; 3 таклиф лекин 1 сотувчи — гуруҳ медианаси; varietyMinOffers созламадан', () => {
  const twoOffers = [lazer('L1', 30000, 's1'), lazer('L3', 9000, 's2'), ...CHEAP()];
  assert.deepStrictEqual(build(twoOffers).flags, []);
  // 3 таклиф, 1 сотувчи — нав ўз тўплами ЭМАС (minSellers, PROPOSED). Нарх икки ҳолатни ажратади (SRV-Q5-TEST-WEAK, текширув
  // 2026-12-14): гуруҳ тўплами — s1 энг арзони 4000, C1..C3 → медиана 10500 → чегара 5250 → L3 шубҳали (basis 'group');
  // нав ўз тўплами бўлганда эди — битта сотувчи, ишончсиз, L3 текширувсиз кирарди (белги йўқ).
  const oneSeller = build([lazer('L1', 30000, 's1'), lazer('L2', 31000, 's1'), lazer('L3', 4000, 's1'), ...CHEAP()]);
  assert.deepStrictEqual(oneSeller.flags.map((f) => [f.productId, f.basis, f.medianX2, f.sellers, f.offers]), [['L3', 'group', 21000, 4, 6]]);
  assert.deepStrictEqual([oneSeller.stats.unchecked, oneSeller.stats.outliers], [0, 1]);
  assert.deepStrictEqual(oneSeller.regions.xorazm.map((r) => [r.v, r.p, r.n]), [['', 10000, 5], ['lazer', 30000, 2]]);
  // Назорат: 9000 — гуруҳ медианаси билан ҳам нормал (тўплам тури бу нархда фарқ қилмайди).
  assert.deepStrictEqual(build([lazer('L1', 30000, 's1'), lazer('L2', 31000, 's1'), lazer('L3', 9000, 's1'), ...CHEAP()]).flags, []);
  // Чегара созламадан: varietyMinOffers 4 — 3 таклифли нав ўз тўплами эмас; 2 — 2 таклифли нав ўз тўплами.
  const three = [lazer('L1', 30000, 's1'), lazer('L2', 31000, 's1'), lazer('L3', 9000, 's2'), ...CHEAP()];
  assert.deepStrictEqual(build(three, X.configOf({ varietyMinOffers: 4 })).flags, []);
  assert.deepStrictEqual(build(twoOffers, X.configOf({ varietyMinOffers: 2 })).flags.map((f) => [f.productId, f.basis, f.medianX2]), [['L3', 'variety', 39000]]);
});

check('Q5c гуруҳ тўплами медиана ва ишонч учун нав таклифларини ҳам олади, лекин фақат навга кирмаганларни баҳолайди', () => {
  // Нав (1000, 1000, 1100; 3 сотувчи) — ўзи баҳоланади. Навсиз N1 3000: навсиз медиана (3000, 10000, 10500) = 10000 бўлса
  // шубҳали эди; гуруҳ тўплами барча сотувчилар бўйича (1000, 1000, 1100, 3000, 10000, 10500) → 2050 → чегара 1025 — йўқ.
  const list = [lazer('L1', 1000, 'a'), lazer('L2', 1000, 'b'), lazer('L3', 1100, 'c'),
    offer('N1', { price: 3000 }), offer('N2', { price: 10000 }), offer('N3', { price: 10500 })];
  const out = build(list);
  assert.deepStrictEqual(out.flags, []);
  assert.deepStrictEqual(out.regions.xorazm[0], { g: 'rice', v: '', u: 'kg', p: 1000, n: 6, s: 6, id: 'L1' });
  // Ишонч: навсизлар ҳаммаси белгили (асоси нормал эмас), нав аъзолари белгисиз — гуруҳ тўплами ишончли: N лар жорий
  // медиана билан баҳоланади (нормал — белги ёпилади).
  const held = new Set(['N1', 'N2', 'N3']);
  const ref = { r: 'xorazm', g: 'rice', u: 'kg', mX2: 400000 };
  const heldRefs = new Map([['N1', ref], ['N2', ref], ['N3', ref]]);
  const h = X.buildIndex({ offers: list, groupUnits: UNITS, cfg: CFG, held, heldRefs });
  assert.deepStrictEqual([h.flags, h.stats.held, [...h.judged].sort()], [[], 0, ['L1', 'L2', 'L3', 'N1', 'N2', 'N3']]);
});

check('Q9a canonicalUnitOf: таксономия бирлиги (маълум, pack эмас) — таклифсиз ҳам; pack/йўқ/номаълум — СОТУВЧИЛАР кўпчилиги, тенгда таклифлар, кейин алифбо', () => {
  // counts: бирлик → {sellers, offers} (SRV-Q9-ONE-SELLER-FLIP, текширув 2026-12-14: аввал фақат таклифлар сони эди).
  const m = (o) => new Map(Object.entries(o).map(([u, [sellers, offers]]) => [u, { sellers, offers }]));
  assert.strictEqual(X.canonicalUnitOf('kg', m({ piece: [9, 9] })), 'kg');
  assert.strictEqual(X.canonicalUnitOf('g', m({ kg: [5, 5] })), 'g');
  assert.strictEqual(X.canonicalUnitOf('bunch', new Map()), 'bunch');
  assert.strictEqual(X.canonicalUnitOf('pack', m({ kg: [2, 2], piece: [1, 1] })), 'kg');
  assert.strictEqual(X.canonicalUnitOf('pack', m({ piece: [2, 2], kg: [1, 1] })), 'piece');
  assert.strictEqual(X.canonicalUnitOf('pack', m({ l: [1, 1], kg: [1, 1] })), 'kg'); // тенг — алифбо
  assert.strictEqual(X.canonicalUnitOf('', m({ piece: [2, 2], kg: [1, 1] })), 'piece');
  assert.strictEqual(X.canonicalUnitOf(undefined, m({ l: [1, 1] })), 'l');
  assert.strictEqual(X.canonicalUnitOf('sack', m({ l: [1, 1] })), 'l'); // номаълум таксономия бирлиги
  assert.strictEqual(X.canonicalUnitOf('pack', new Map()), '');
  // Сотувчилар устун: битта сотувчининг 6 таклифи 5 сотувчини енгмайди; сотувчилар тенг — таклифлар; улар ҳам тенг — алифбо.
  assert.strictEqual(X.canonicalUnitOf('pack', m({ piece: [1, 6], kg: [5, 5] })), 'kg');
  assert.strictEqual(X.canonicalUnitOf('pack', m({ kg: [2, 2], piece: [2, 3] })), 'piece');
  assert.strictEqual(X.canonicalUnitOf('pack', m({ piece: [2, 3], kg: [2, 3] })), 'kg');
});

check('Q9c битта сотувчи бошқа бирликдаги кўп SKU билан гуруҳ бирлигини бутун мамлакатда алмаштира олмайди (SRV-Q9-ONE-SELLER-FLIP)', () => {
  const fl = (id, x) => offer(id, { smGroupId: 'flour', unit: 'pack', ...x });
  const REG = ['xorazm', 'fargona', 'andijon', 'namangan', 'buxoro'];
  const base = REG.map((r, i) => fl(`k${i}`, { price: 9000, packQty: 1, packUnit: 'kg', smRegionId: r }));
  const spam = Array.from({ length: 6 }, (_, i) => fl(`p${i}`, { price: 5000 + i, packQty: 10, packUnit: 'piece', smPartnerKey: 'S' }));
  const run = (offers) => X.buildIndex({ offers, groupUnits: { ...UNITS, flour: 'pack' }, cfg: CFG });
  const out = run([...base, ...spam]);
  // Аввал (таклифлар бўйича): дона 6 > кг 5 — фақат Хоразм дона қатори қоларди, 5 вилоят кг қатори йўқоларди.
  assert.deepStrictEqual(out.groups.flour.map((r) => [r.r, r.u, r.n]), [...REG].sort().map((r) => [r, 'kg', 1]));
  assert.strictEqual(out.stats.unitMismatch, 6);
  // Манфий назорат: дона 6 ТУРЛИ сотувчидан — сотувчилар кўпчилиги дона (6 > 5).
  const many = run([...base, ...spam.map((o) => fl(o.id, { ...o.data, smPartnerKey: `s_${o.id}` }))]);
  assert.deepStrictEqual([many.groups.flour.map((r) => [r.r, r.u]), many.stats.unitMismatch], [[['xorazm', 'piece']], 5]);
});

check('Q9b гуруҳ бирлиги бутун мамлакатда битта: таксономия бирлиги; қадоқ packUnit бўйича киради; бошқа бирлик — unitMismatch', () => {
  const units = { ...UNITS, flour: 'pack' };
  const run = (offers) => X.buildIndex({ offers, groupUnits: units, cfg: CFG });
  // Гуруч (кг): кг таклифи ва 5 кг қоп киради; дона таклифлари кўп бўлса ҳам кирмайди (таксономия устун).
  const rice = run([offer('kg1', { price: 16000 }), offer('bag', { price: 75000, unit: 'pack', packQty: 5, packUnit: 'kg', smRegionId: 'fargona' }),
    offer('pc1', { price: 900, unit: 'piece' }), offer('pc2', { price: 950, unit: 'piece', smRegionId: 'fargona' })]);
  assert.deepStrictEqual(rice.groups.rice, [
    { r: 'fargona', v: '', u: 'kg', p: 15000, n: 1, s: 1, id: 'bag' },
    { r: 'xorazm', v: '', u: 'kg', p: 16000, n: 1, s: 1, id: 'kg1' },
  ]);
  assert.strictEqual(rice.stats.unitMismatch, 2);
  // Ун (гуруҳ бирлиги 'pack'): кўпчилик кг-қадоқ (2 та, икки вилоятда) — дона-қадоқ кирмайди.
  const fl = (id, x) => offer(id, { smGroupId: 'flour', unit: 'pack', ...x });
  const flour = run([fl('f1', { price: 9000, packQty: 1, packUnit: 'kg' }), fl('f2', { price: 20000, packQty: 2, packUnit: 'kg', smRegionId: 'fargona' }),
    fl('f3', { price: 5000, packQty: 10, packUnit: 'piece' })]);
  assert.deepStrictEqual(flour.groups.flour, [
    { r: 'fargona', v: '', u: 'kg', p: 10000, n: 1, s: 1, id: 'f2' },
    { r: 'xorazm', v: '', u: 'kg', p: 9000, n: 1, s: 1, id: 'f1' },
  ]);
  assert.strictEqual(flour.stats.unitMismatch, 1);
  // Медианага ҳам кирмайди: дона таклифи (жуда арзон «бирлик нархи») кг ячейкасидаги медианани сурмайди.
  const med = run([offer('a', { price: 16000 }), offer('b', { price: 16500 }), offer('c', { price: 17000 }),
    offer('p1', { price: 100, unit: 'piece' }), offer('p2', { price: 100, unit: 'piece' }), offer('p3', { price: 100, unit: 'piece' })]);
  assert.deepStrictEqual([med.flags, med.stats.unitMismatch, med.regions.xorazm.length], [[], 3, 1]);
  // Таксономияда йўқ гуруҳ — таклифлар кўпчилиги (дона 2, кг 1).
  const misc = run([offer('m1', { smGroupId: 'misc', unit: 'piece', price: 500 }), offer('m2', { smGroupId: 'misc', unit: 'piece', price: 600 }),
    offer('m3', { smGroupId: 'misc', unit: 'kg', price: 700 })]);
  assert.deepStrictEqual(misc.regions.xorazm, [{ g: 'misc', v: '', u: 'piece', p: 500, n: 2, s: 2, id: 'm1' }]);
  assert.strictEqual(misc.stats.unitMismatch, 1);
});

// 3-савол: туманлар (geo_districts) ва модул қатламлари.
const DISTRICTS = [
  { id: 'gurlan', regionId: 'xorazm' }, { id: 'urganch', regionId: 'xorazm', active: true },
  { id: 'fargona_sh', regionId: 'fargona' }, { id: 'quvasoy', regionId: 'fargona' },
  { id: 'nukus', regionId: 'qoraqalpogiston' },
  { id: 'chust', regionId: 'namangan', active: false }, // нофаол — сервер дарвозаси каби ҳисобга олинади (SRV-Q3-INACTIVE)
  { id: 'noregion', regionId: '' },
];
const SM_ON = { manualModules: ['supermarket'], modules: { supermarket: { status: 'enabled' } } };
const SM_OFF = { manualModules: ['supermarket'], modules: { supermarket: { status: 'hidden' } } };
const regionsOf = (x) => {
  const s = X.openRegionsOf({ serviceRegions: { overrides: {} }, districts: DISTRICTS, ...x });
  return s === null ? null : [...s].sort();
};

check('Q3a openRegionsOf: config/module_defaults йўқ — null (фильтр йўқ, fail-open); бўш ҳужжат — ҳақиқий созлама', () => {
  assert.strictEqual(regionsOf({ defaultsDoc: null }), null);
  assert.strictEqual(regionsOf({ defaultsDoc: undefined }), null);
  assert.deepStrictEqual(regionsOf({ defaultsDoc: {} }), []);
});

check('Q3b enforce=true: сукут очиқ — вилояти бор туманли вилоятлар; туман override ёпади; бутун вилоят ёпилса — вилоят ёпиқ', () => {
  const on = { enforce: true, modules: { supermarket: { status: 'enabled' } } };
  // namangan — фақат нофаол туман (active:false), лекин сервер дарвозаси (module_gate, supermarket.serviceRegionOfDistrict)
  // `active`ни текширмайди — харидор у ерда сота олади, вилоят очиқ (SRV-Q3-INACTIVE, текширув 2026-12-14).
  assert.deepStrictEqual(regionsOf({ defaultsDoc: on }), ['fargona', 'namangan', 'qoraqalpogiston', 'xorazm']);
  assert.deepStrictEqual(regionsOf({ defaultsDoc: on, districtModules: { fargona_sh: SM_OFF } }), ['fargona', 'namangan', 'qoraqalpogiston', 'xorazm']);
  assert.deepStrictEqual(regionsOf({ defaultsDoc: on, districtModules: { fargona_sh: SM_OFF, quvasoy: SM_OFF, chust: SM_OFF } }), ['qoraqalpogiston', 'xorazm']);
  // coming_soon / soon — очиқ эмас (фақат 'enabled').
  assert.deepStrictEqual(regionsOf({ defaultsDoc: { enforce: true, modules: { supermarket: 'coming_soon' } } }), []);
});

check('Q3c туман override вилоятни очади (фақат manualModules даги калит); нофаол (active:false) туман ҳам очади — сервер дарвозаси каби', () => {
  const off = { enforce: true, modules: { supermarket: { status: 'hidden' } } };
  assert.deepStrictEqual(regionsOf({ defaultsDoc: off }), []);
  assert.deepStrictEqual(regionsOf({ defaultsDoc: off, districtModules: { gurlan: SM_ON } }), ['xorazm']); // gurlan'да active йўқ
  assert.deepStrictEqual(regionsOf({ defaultsDoc: off, districtModules: { gurlan: { modules: { supermarket: 'enabled' } } } }), []); // manualModules'сиз
  assert.deepStrictEqual(regionsOf({ defaultsDoc: off, districtModules: { chust: SM_ON } }), ['namangan']); // нофаол туман — active текширилмайди
  assert.deepStrictEqual(regionsOf({ defaultsDoc: off, districtModules: { noregion: SM_ON } }), []); // вилоятсиз туман
});

check('Q3d МФЙ (service_area) override вилоятни очади (нофаол МФЙ ҳам — сервер дарвозаси каби); тумани йўқ ёки бошқа модул — йўқ', () => {
  const off = { enforce: true, modules: { supermarket: { status: 'hidden' } } };
  assert.deepStrictEqual(regionsOf({ defaultsDoc: off, areas: [{ districtId: 'nukus', data: SM_ON }] }), ['qoraqalpogiston']);
  assert.deepStrictEqual(regionsOf({ defaultsDoc: off, areas: [{ districtId: 'nukus', active: false, data: SM_ON }] }), ['qoraqalpogiston']);
  assert.deepStrictEqual(regionsOf({ defaultsDoc: off, areas: [{ districtId: 'unknown_d', data: SM_ON }, { districtId: '', data: SM_ON }, null] }), []);
  assert.deepStrictEqual(regionsOf({ defaultsDoc: off, areas: [{ districtId: 'nukus', data: { manualModules: ['taxi'], modules: { taxi: 'enabled' } } }] }), []);
  // МФЙ ёпиқ, туман очиқ — туманнинг ўзи вилоятни очади; МФЙ очиқ, туман ёпиқ — МФЙ очади.
  assert.deepStrictEqual(regionsOf({ defaultsDoc: off, districtModules: { nukus: SM_ON }, areas: [{ districtId: 'nukus', data: SM_OFF }] }), ['qoraqalpogiston']);
  assert.deepStrictEqual(regionsOf({ defaultsDoc: off, districtModules: { nukus: SM_OFF }, areas: [{ districtId: 'nukus', data: SM_ON }] }), ['qoraqalpogiston']);
  // Нофаол туман МФЙси ҳам очади (active текширилмайди).
  assert.deepStrictEqual(regionsOf({ defaultsDoc: off, areas: [{ districtId: 'chust', data: SM_ON }] }), ['namangan']);
});

check('Q3e хизмат вилояти бириктириши (settings/sm_service_regions): туман бошқа вилоятни очади, ўзиникини эмас', () => {
  const off = { enforce: true, modules: { supermarket: { status: 'hidden' } } };
  const sr = { overrides: { gurlan: 'qoraqalpogiston' } };
  assert.deepStrictEqual(regionsOf({ defaultsDoc: off, serviceRegions: sr, districtModules: { gurlan: SM_ON } }), ['qoraqalpogiston']);
  assert.deepStrictEqual(regionsOf({ defaultsDoc: off, serviceRegions: sr, districtModules: { gurlan: SM_ON, urganch: SM_ON } }), ['qoraqalpogiston', 'xorazm']);
  // Вилояти йўқ туман бириктирилган бўлса ҳам очмайди — supermarket.serviceRegionOfDistrict каби (таклифи вилоятсиз).
  assert.deepStrictEqual(regionsOf({ defaultsDoc: off, serviceRegions: { overrides: { noregion: 'xorazm' } }, districtModules: { noregion: SM_ON } }), []);
});

check('Q3f enforce=false (клиент kill-switch’и): модул бирор қатламда БОР бўлса — ҳолатидан қатъи назар очиқ; ҳеч қаерда йўқ — ёпиқ', () => {
  assert.deepStrictEqual(regionsOf({ defaultsDoc: { modules: { supermarket: { status: 'hidden' } } } }), ['fargona', 'namangan', 'qoraqalpogiston', 'xorazm']);
  assert.deepStrictEqual(regionsOf({ defaultsDoc: { enforce: false, modules: {} } }), []);
  assert.deepStrictEqual(regionsOf({ defaultsDoc: { enforce: false, modules: { taxi: 'enabled' } }, districtModules: { quvasoy: SM_OFF } }), ['fargona']);
  assert.deepStrictEqual(regionsOf({ defaultsDoc: { enforce: false, modules: {} }, areas: [{ districtId: 'gurlan', data: SM_OFF }] }), ['xorazm']);
});

check('Q3g buildIndex: модул ёпиқ вилоят таклифи кирмайди (regionClosed), медианага ҳам; openRegions null — фильтр йўқ', () => {
  const list = [offer('x1', { price: 16000 }), offer('f1', { price: 15000, smRegionId: 'fargona' }), offer('f2', { price: 100, smRegionId: 'fargona' })];
  const open = X.buildIndex({ offers: list, groupUnits: UNITS, cfg: CFG, openRegions: new Set(['xorazm']) });
  assert.deepStrictEqual(Object.keys(open.regions), ['xorazm']);
  assert.deepStrictEqual([open.stats.regionClosed, open.stats.sellable, open.flags.length], [2, 3, 0]);
  const all = X.buildIndex({ offers: list, groupUnits: UNITS, cfg: CFG, openRegions: null });
  assert.deepStrictEqual(Object.keys(all.regions).sort(), ['fargona', 'xorazm']);
  assert.strictEqual(all.stats.regionClosed, 0);
  assert.deepStrictEqual(X.buildIndex({ offers: list, groupUnits: UNITS, cfg: CFG, openRegions: new Set() }).regions, Object.create(null));
});

check('Q2 excludeGroupIds: рўйхатдаги гуруҳ таклифлари кирмайди (excludedGroup) — медианага ҳам; бўш рўйхат — ўзгариш йўқ', () => {
  const list = [offer('r1', { price: 16000 }), offer('e1', { smGroupId: 'egg', unit: 'piece', price: 1300 }), offer('e2', { smGroupId: 'egg', unit: 'piece', price: 100 }),
    offer('e3', { smGroupId: 'egg', unit: 'piece', price: 1400 })];
  const base = build(list);
  assert.deepStrictEqual(Object.keys(base.groups).sort(), ['egg', 'rice']);
  assert.strictEqual(base.flags.length, 1); // e2 — тухум медианасидан арзон
  const ex = build(list, X.configOf({ excludeGroupIds: ['egg'] }));
  assert.deepStrictEqual(Object.keys(ex.groups), ['rice']);
  assert.deepStrictEqual([ex.stats.excludedGroup, ex.flags.length, ex.regions.xorazm.length], [3, 0, 1]);
  assert.deepStrictEqual(build(list, X.configOf({ excludeGroupIds: ['grain_other'] })).groups.egg, base.groups.egg);
});

const F = (x = {}) => ({ productId: 'x', groupId: 'rice', regionId: 'xorazm', unit: 'kg', varietyId: '', price: 1000, offerPrice: 1000,
  medianX2: 32000, offers: 3, sellers: 3, basis: 'group', outlierPct: 50, ...x });
const D = '2026-12-15';

check('Q8a planFlagWrite: янги белги — open, firstDay/episodeDay, тарих [flagged]; очиқ белги, қарор йўқ — ўзгармайди', () => {
  const p = X.planFlagWrite(null, F(), D);
  assert.deepStrictEqual(p, { set: { ...F(), active: true, lastDay: D, status: 'open', firstDay: D, episodeDay: D,
    history: [{ day: D, event: 'flagged', price: 1000 }] }, del: [], create: true });
  // Очиқ, status 'open', нарх ўзгарган ҳам — қарор йўқ: status ва тарих тегилмайди (в).
  const open = X.planFlagWrite({ active: true, status: 'open', offerPrice: 900, history: [{ day: 'd0', event: 'flagged', price: 900 }] }, F(), D);
  assert.deepStrictEqual(open, { set: { ...F(), active: true, lastDay: D }, del: [], create: false });
});

check('Q8b (в) админ қарори бор, очиқ белги, нарх ўша — қарор сақланади; (б) нарх ўзгарди — яна open, reviewedBy/reviewedAt ўчади, тарих price_changed', () => {
  const prev = { active: true, status: 'ok', reviewedBy: '998909990001', reviewedAt: 't', offerPrice: 1000, history: [{ day: 'd0', event: 'flagged', price: 1000 }] };
  assert.deepStrictEqual(X.planFlagWrite(prev, F(), D), { set: { ...F(), active: true, lastDay: D }, del: [], create: false });
  const changed = X.planFlagWrite(prev, F({ offerPrice: 1200, price: 1200 }), D);
  assert.deepStrictEqual(changed.del, ['reviewedBy', 'reviewedAt']);
  assert.strictEqual(changed.set.status, 'open');
  assert.deepStrictEqual(changed.set.history, [{ day: 'd0', event: 'flagged', price: 1000 },
    { day: D, event: 'price_changed', price: 1200, prevStatus: 'ok', prevBy: '998909990001', prevAt: 't' }]);
  // Сақланган offerPrice йўқ — қарор қайси нархга эканлиги номаълум: қайта очилади.
  const noPrice = X.planFlagWrite({ active: true, status: 'confirmed' }, F(), D);
  assert.deepStrictEqual([noPrice.set.status, noPrice.del, noPrice.set.history.map((h) => [h.event, h.prevStatus, h.prevBy])],
    ['open', ['reviewedBy', 'reviewedAt'], [['price_changed', 'confirmed', undefined]]]);
});

check('Q8c (а) ёпилган белги қайта шубҳали — янги давр: open; қарор бўлса reviewedBy/reviewedAt ўчади; тарих reflagged', () => {
  const prev = { active: false, status: 'ok', reviewedBy: '998909990001', clearedDay: 'd1', clearReason: 'normal', offerPrice: 1000,
    history: [{ day: 'd0', event: 'flagged', price: 1000 }, { day: 'd1', event: 'cleared', reason: 'normal', price: 16000 }] };
  const p = X.planFlagWrite(prev, F(), D);
  assert.deepStrictEqual(p.del, ['clearedDay', 'clearReason', 'reviewedBy', 'reviewedAt']);
  assert.deepStrictEqual([p.set.status, p.set.episodeDay, p.set.active, p.create], ['open', D, true, false]);
  // reviewedAt йўқ — prevAt ҳам йўқ (тўқиб чиқарилмайди).
  assert.deepStrictEqual(p.set.history[2], { day: D, event: 'reflagged', price: 1000, prevStatus: 'ok', prevBy: '998909990001' });
  // Қарор вақти сақланади (SRV-Q8-AUDIT): reviewedAt ўчирилади — тарихда prevAt қолади.
  assert.deepStrictEqual(X.planFlagWrite({ ...prev, reviewedAt: 'ts1' }, F(), D).set.history[2],
    { day: D, event: 'reflagged', price: 1000, prevStatus: 'ok', prevBy: '998909990001', prevAt: 'ts1' });
  // Аввалги ҳолат 'open' (қарор йўқ) — reviewed майдонлари тегилмайди, тарихда аввалги қарор йўқ.
  const fresh = X.planFlagWrite({ ...prev, status: 'open', reviewedBy: undefined }, F(), D);
  assert.deepStrictEqual(fresh.del, ['clearedDay', 'clearReason']);
  assert.deepStrictEqual(fresh.set.history[2], { day: D, event: 'reflagged', price: 1000 });
});

check('Q8d тарих: энг кўпи 10 ёзув, эскиси тушади; бузуқ ёзувлар ташланади; planFlagClear — ёпиш ёзуви, админ қарори тегилмайди', () => {
  const ten = Array.from({ length: 10 }, (_, i) => ({ day: `d${i}`, event: 'flagged' }));
  const h = X.appendHistory(ten, { day: 'new', event: 'reflagged' });
  assert.deepStrictEqual([h.length, h[0].day, h[9].day], [X.HISTORY_MAX, 'd1', 'new']);
  assert.deepStrictEqual(X.appendHistory([1, null, 'x', { day: 'a' }], { day: 'b' }), [{ day: 'a' }, { day: 'b' }]);
  assert.deepStrictEqual(X.appendHistory(undefined, { day: 'b' }), [{ day: 'b' }]);
  assert.strictEqual(X.appendHistory(ten.slice(0, 9), { day: 'z' }).length, 10); // 9 + 1 — ҳеч нарса тушмайди
  assert.deepStrictEqual(X.planFlagClear({ status: 'ok', history: ten }, 'normal', D, 16000),
    { active: false, clearedDay: D, clearReason: 'normal', history: [...ten.slice(1), { day: D, event: 'cleared', reason: 'normal', price: 16000 }] });
  assert.deepStrictEqual(X.planFlagClear({}, 'gone', D, undefined).history, [{ day: D, event: 'cleared', reason: 'gone' }]);
});

const H = (x = {}) => ({ productId: 'x', regionId: 'xorazm', groupId: 'rice', unit: 'kg', price: 1200, offerPrice: 1200, ...x });

check('Q8e ушланган белги (SRV-Q8-HELD): нарх ўша — ёзув йўқ; ўзгарди — offerPrice/price янгиланади; қарор бор — (б): open, тарих price_changed', () => {
  const prev = { active: true, status: 'ok', reviewedBy: '998909990001', reviewedAt: 'ts1', regionId: 'xorazm', groupId: 'rice', unit: 'kg',
    medianX2: 32000, price: 1000, offerPrice: 1000, lastDay: 'd0', history: [{ day: 'd0', event: 'flagged', price: 1000 }] };
  // Нарх ўзгармаган — ҳеч нарса ёзилмайди (шу кун қайта ишлаш ҳам — 21-банд).
  assert.strictEqual(X.planHeldFlagWrite(prev, H({ price: 1000, offerPrice: 1000 }), D), null);
  // (б): қарор бор, нарх ўзгарди — open, reviewedBy/reviewedAt ўчади, тарихда аввалги қарор (вақти билан).
  // Белги кечасидаги асос (medianX2, regionId, groupId, unit) ва lastDay ТЕГИЛМАЙДИ (SRV-HELD-1; баҳоланмади).
  assert.deepStrictEqual(X.planHeldFlagWrite(prev, H(), D), {
    set: { price: 1200, offerPrice: 1200, status: 'open',
      history: [prev.history[0], { day: D, event: 'price_changed', price: 1200, prevStatus: 'ok', prevBy: '998909990001', prevAt: 'ts1' }] },
    del: ['reviewedBy', 'reviewedAt'] });
  // Очиқ (қарорсиз) белги — фақат нарх янгиланади: кейин админ шу нархга қарор қилса, эртасига «нарх ўзгарди» деб
  // нотўғри қайта очилмайди.
  assert.deepStrictEqual(X.planHeldFlagWrite({ ...prev, status: 'open', reviewedBy: undefined, reviewedAt: undefined }, H(), D),
    { set: { price: 1200, offerPrice: 1200 }, del: [] });
  // Таклиф бошқа ячейкага кўчган (бирлик бошқа) — `price` белги ячейкаси бирлигида эмас: фақат offerPrice.
  assert.deepStrictEqual(X.planHeldFlagWrite({ ...prev, status: 'open' }, H({ unit: 'piece', price: 120 }), D), { set: { offerPrice: 1200 }, del: [] });
  // Ёпилган ёки бузуқ белги — ушланган ҳисобланмайди (ёзув йўқ).
  assert.strictEqual(X.planHeldFlagWrite({ ...prev, active: false }, H(), D), null);
  assert.strictEqual(X.planHeldFlagWrite(null, H(), D), null);
});

check('Q8f buildIndex ушланганларни қайтаради (heldOffers): ҳозирги нарх ва ячейка — белги ёзуви учун; баҳоланганлар — йўқ', () => {
  const held = new Set(['t']);
  const heldRefs = new Map([['t', { r: 'xorazm', g: 'rice', u: 'kg', mX2: 32000 }]]);
  const run = (p) => X.buildIndex({ offers: [offer('t', { price: p, smPartnerKey: 'A' }), offer('n', { price: 20000, smPartnerKey: 'A' })],
    groupUnits: UNITS, cfg: CFG, held, heldRefs });
  assert.deepStrictEqual(run(1200).heldOffers, [{ productId: 't', regionId: 'xorazm', groupId: 'rice', unit: 'kg', price: 1200, offerPrice: 1200 }]);
  assert.deepStrictEqual(run(9000).heldOffers, []); // асосига кўра нормал — қўйиб юборилди
});

check('I12 ячейка тўплами чети (кўзғалмас нуқта, сақланадиган ҳолат): 1-ишда «белгиланди», 2-ишда «ушланди» — қаторлар ва белги асослари ўзгармайди', () => {
  // Нав «lazer» (s1 × 2, s2; 3 таклиф, 2 сотувчи — ўз тўплами) — ҳаммаси белгили, асоси нормал эмас (ишончсиз). Навсиз b
  // (s3, 1000) — белгисиз, ячейка тўпламининг ягона гувоҳи. 1-иш: ячейка медианаси (1000, 10000, 10000) → b шубҳали —
  // белгиланади (асос 20000). 2-иш: гувоҳ йўқ — ячейка тўплами ишончсиз, b ушланади (белгиси 1-иш ёзгани қолади).
  const offers = [lazer('L1', 10000, 's1'), lazer('L2', 10000, 's1'), lazer('L3', 10000, 's2'), offer('b', { price: 1000, smPartnerKey: 's3' }),
    offer('e', { smGroupId: 'egg', unit: 'piece', price: 900 })];
  const stale = { r: 'xorazm', g: 'rice', u: 'kg', mX2: 100000 };
  let active = new Map([['L1', stale], ['L2', stale], ['L3', stale]]);
  const runs = [];
  for (let i = 0; i < 3; i += 1) {
    const built = X.buildIndex({ offers, groupUnits: UNITS, cfg: CFG, held: new Set(active.keys()), heldRefs: active });
    const next = new Map(active);
    for (const id of built.judged) next.delete(id);
    for (const f of built.flags) next.set(f.productId, { r: f.regionId, g: f.groupId, u: f.unit, mX2: f.medianX2 });
    active = next;
    runs.push({ built, state: JSON.stringify([...active].sort(([a], [b]) => (a < b ? -1 : 1))) });
  }
  // Ячейка тўплами белгиси — offers/sellers БУТУН ячейка бўйича (нав аъзолари ҳам; SRV-FLAG-META-TEST): L1..L3 + b = 4
  // таклиф, s1..s3 = 3 сотувчи; баҳоланганлар (фақат b) бўйича эмас.
  assert.deepStrictEqual(runs[0].built.flags.map((f) => [f.productId, f.basis, f.medianX2, f.offers, f.sellers]), [['b', 'group', 20000, 4, 3]]);
  assert.deepStrictEqual([runs[1].built.flags, runs[1].built.stats.held], [[], 4]);
  for (const r of runs.slice(1)) {
    assert.strictEqual(r.state, runs[0].state);
    assert.deepStrictEqual(r.built.regions, runs[0].built.regions);
    assert.deepStrictEqual(r.built.groups, runs[0].built.groups);
  }
  assert.deepStrictEqual(runs[0].built.regions.xorazm, [{ g: 'egg', v: '', u: 'piece', p: 900, n: 1, s: 1, id: 'e' }]);
});

check('I13 кўзғалмас нуқта — сотувчилар ва навлар билан 20 000 та тасодифий ячейка (қатъий seed): сақланадиган ҳолат 1-ишдан кейин ўзгармайди', () => {
  // Сақланадиган ҳолат: вилоят/гуруҳ қаторлари ва очиқ белгилар (асоси билан) — runPriceIndex ёзадиган нарса. Тасниф
  // (белгиланди/ушланди) 2-ишда фақат I12 четида ўзгариши мумкин: 2-ишда янги белги йўқ, 1-иш белгиси эса ушланади;
  // 3-иш — 2-ишнинг айнан ўзи. Тасодиф — mulberry32 (I11 даги LCG нинг кетма-кет чиқишлари боғлиқ: I12 чети 20 000
  // ҳолатда ҳам учрамади).
  let a = 20261214;
  const rnd = (n) => {
    a = (a + 0x6D2B79F5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return Math.floor((((t ^ (t >>> 14)) >>> 0) / 4294967296) * n);
  };
  const seen = { flips: 0, variety: 0, held: 0, unchecked: 0 };
  for (let k = 0; k < 20000; k += 1) {
    const cfg = X.configOf({ outlierPct: [30, 50, 70][rnd(3)], minSellers: 2 + rnd(2), varietyMinOffers: 2 + rnd(3) });
    const n = 1 + rnd(8);
    const offers = [];
    let active = new Map();
    for (let i = 0; i < n; i += 1) {
      const id = `o${i}`;
      const v = rnd(3);
      offers.push(offer(id, { price: 1000 + rnd(19001), smPartnerKey: ['', 'A', 'B', 'C'][rnd(4)] || undefined, smVariety: v ? { id: `v${v}` } : undefined }));
      const kind = rnd(4); // 0 — белгисиз; 1 — асос шу ячейка; 2 — асос бошқа бирлик; 3 — асос йўқ
      if (kind) active.set(id, kind === 3 ? undefined : { r: 'xorazm', g: 'rice', u: kind === 1 ? 'kg' : 'piece', mX2: 2 * (1000 + rnd(19001)) });
    }
    const states = [];
    const built = [];
    for (let i = 0; i < 3; i += 1) {
      const refs = new Map([...active].filter(([, x]) => x));
      const b = X.buildIndex({ offers, groupUnits: UNITS, cfg, held: new Set(active.keys()), heldRefs: refs });
      const next = new Map(active);
      for (const id of b.judged) next.delete(id);
      for (const f of b.flags) next.set(f.productId, { r: f.regionId, g: f.groupId, u: f.unit, mX2: f.medianX2 });
      active = next;
      states.push(JSON.stringify({ regions: b.regions, groups: b.groups, active: [...active].sort(([x], [y]) => (x < y ? -1 : 1)) }));
      built.push(b);
    }
    assert.strictEqual(states[1], states[0], `case ${k}`);
    assert.strictEqual(states[2], states[0], `case ${k}`);
    const f = built.map((b) => b.flags.map((x) => JSON.stringify(x)));
    assert.deepStrictEqual(f[2], f[1], `case ${k}`);
    if (JSON.stringify(f[1]) !== JSON.stringify(f[0])) {
      seen.flips += 1;
      assert.ok(f[1].every((x) => f[0].includes(x)), `case ${k}: 2-ишда янги белги`);
      const still = new Set(built[1].flags.map((x) => x.productId));
      for (const x of built[0].flags) assert.ok(still.has(x.productId) || !built[1].judged.has(x.productId), `case ${k}: ${x.productId}`);
    }
    if (built[0].flags.some((x) => x.basis === 'variety')) seen.variety += 1;
    if (built[0].stats.held) seen.held += 1;
    if (built[0].stats.unchecked) seen.unchecked += 1;
  }
  // Тасодифий тўплам барча йўлларни қамрасин (акс ҳолда тест фақат осон ҳолатларни текширади).
  for (const [k, v] of Object.entries(seen)) assert.ok(v > 0, `${k} учрамади`);
});

// ── «Гурландан» белгиси (эга 2026-12-17): энг арзон таклиф сотувчисининг тумани `d` ──
const smx = require('../supermarket');
const KEY = (sellerId) => smx.partnerKeyOf(sellerId);
const DISTRICTS_OF = X.sellerDistrictsOf([
  { id: '998901110001', districtId: 'gurlan' },
  { id: '998901110002', districtId: 'urganch' },
  { id: '998901110003' }, // туман йўқ (эски ҳужжат)
  { id: '998901110004', districtId: 'Bad District!' }, // нотўғри шакл
]);
const pOffer = (id, sellerId, price) => offer(id, { price, smPartnerKey: sellerId ? KEY(sellerId) : undefined });

check('GD1 sellerDistrictsOf: калит — partnerKeyOf(ҳамкор id) (таклифдаги smPartnerKey); туман йўқ/нотўғри — киритилмайди', () => {
  assert.strictEqual(DISTRICTS_OF.size, 2);
  assert.strictEqual(DISTRICTS_OF.get(KEY('998901110001')), 'gurlan');
  assert.strictEqual(DISTRICTS_OF.get(KEY('998901110002')), 'urganch');
  assert.strictEqual(DISTRICTS_OF.has(KEY('998901110003')), false);
  assert.strictEqual(DISTRICTS_OF.has(KEY('998901110004')), false);
  assert.strictEqual(X.sellerDistrictsOf(null).size, 0);
  assert.strictEqual(X.sellerDistrictsOf([null, { districtId: 'gurlan' }]).size, 0, 'id йўқ — йўқ');
  // Сотувчи id (телефон) натижада йўқ — фақат шаффоф калит ва туман.
  for (const [k, v] of DISTRICTS_OF) { assert.ok(/^[0-9a-f]{16}$/.test(k)); assert.ok(!/998/.test(v)); }
});

check('GD2 энг арзон сотувчи тумани — вилоят ВА гуруҳ қаторида `d` (қатор `id` таклифиники)', () => {
  const out = X.buildIndex({ offers: [pOffer('a', '998901110002', 16000), pOffer('b', '998901110001', 15000)], groupUnits: UNITS, cfg: CFG,
    sellerDistricts: DISTRICTS_OF });
  const r = row(out.regions.xorazm, { v: '' });
  assert.strictEqual(r.id, 'b');
  assert.strictEqual(r.d, 'gurlan');
  const g = row(out.groups.rice, { r: 'xorazm', v: '' });
  assert.strictEqual(g.d, 'gurlan');
  assert.deepStrictEqual(X.withHistory([r], [], []).map((x) => x.d), ['gurlan'], 'p1/p7 қўшилганда ҳам сақланади');
});

check('GD3 тенг нарх — кичик таклиф id танланади ва `d` ўша таклиф сотувчисиники (детерминистик)', () => {
  const a = pOffer('a1', '998901110002', 15000);
  const b = pOffer('b1', '998901110001', 15000);
  for (const offers of [[a, b], [b, a]]) {
    const out = X.buildIndex({ offers, groupUnits: UNITS, cfg: CFG, sellerDistricts: DISTRICTS_OF });
    const r = row(out.regions.xorazm, { v: '' });
    assert.strictEqual(r.id, 'a1');
    assert.strictEqual(r.d, 'urganch');
  }
});

check('GD4 сотувчи тумани йўқ / нотўғри / калитсиз таклиф / sellerDistricts берилмаган — `d` майдони ЙЎҚ', () => {
  const cases = [
    [pOffer('c', '998901110003', 14000), pOffer('z', '998901110001', 16000)], // туман йўқ
    [pOffer('c', '998901110004', 14000), pOffer('z', '998901110001', 16000)], // нотўғри туман
    [pOffer('c', null, 14000), pOffer('z', '998901110001', 16000)], // калитсиз (админ/эски)
    [pOffer('c', '998901119999', 14000), pOffer('z', '998901110001', 16000)], // ҳамкор ҳужжати йўқ
  ];
  for (const offers of cases) {
    const out = X.buildIndex({ offers, groupUnits: UNITS, cfg: CFG, sellerDistricts: DISTRICTS_OF });
    const r = row(out.regions.xorazm, { v: '' });
    assert.strictEqual(r.id, 'c');
    assert.strictEqual(Object.prototype.hasOwnProperty.call(r, 'd'), false);
    assert.strictEqual(Object.prototype.hasOwnProperty.call(row(out.groups.rice, { r: 'xorazm', v: '' }), 'd'), false);
  }
  const plain = build([pOffer('a', '998901110001', 15000), pOffer('b', '998901110002', 16000)]);
  assert.strictEqual(Object.prototype.hasOwnProperty.call(row(plain.regions.xorazm, { v: '' }), 'd'), false, 'эски чақирув — ўзгармайди');
});

check('GD5 `d` индексга кириш қоидасини ўзгартирмайди: d сиз натижа билан бир хил (фақат d қўшилади)', () => {
  const offers = [pOffer('a', '998901110001', 15000), pOffer('b', '998901110002', 16000), offer('c', { price: 17000, smVariety: { id: 'lazer' } })];
  const withD = X.buildIndex({ offers, groupUnits: UNITS, cfg: CFG, sellerDistricts: DISTRICTS_OF });
  const without = build(offers);
  const drop = (rows) => rows.map(({ d, ...x }) => x); // eslint-disable-line no-unused-vars
  assert.deepStrictEqual(drop(withD.regions.xorazm), without.regions.xorazm);
  assert.deepStrictEqual(drop(withD.groups.rice), without.groups.rice);
  assert.deepStrictEqual(withD.stats, without.stats);
  // Нав қатори (лазер) — ўз энг арзони (c, калит s_c — ҳамкор ҳужжати йўқ): d йўқ.
  assert.strictEqual(Object.prototype.hasOwnProperty.call(row(withD.regions.xorazm, { v: 'lazer' }), 'd'), false);
  assert.strictEqual(X.INDEX_RULES, 5, 'кириш қоидаси ўзгармади — версия оширилмайди (тарих p1/p7 узилмайди)');
});

console.log(`\n${passed} passed, ${failed} failed`);
if (failed) process.exit(1);
