/**
 * «AVA устамаси» (эга 2026-12-07) — соф функциялар: яхлитлаш, даража устуворлиги, буюртма нархи, ҳамкор суммаси.
 *   node test/sm_markup_pure.test.js
 */
'use strict';
const assert = require('assert');
const mk = require('../sm_markup');
const sm = require('../supermarket');
const smPartners = require('../sm_partners');
const { NOISE_FIELDS } = require('../sm_catalog_version');

const results = [];
const check = (name, fn) => {
  try { fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) { results.push(false); console.log(`FAIL - ${name} :: ${e.message}`); }
};

check('M1 яхлитлаш: 10 000 +15 % = 11 500; 10 050 +15 % = 11 557.5 → 11 600 (фақат юқорига)', () => {
  assert.strictEqual(mk.finalPriceOf(10000, 1500), 11500);
  assert.strictEqual(mk.finalPriceOf(10050, 1500), 11600);
  assert.strictEqual(mk.finalPriceOf(10001, 1), 10100, 'энг кичик устама ҳам 100 гача юқорига');
  assert.strictEqual(mk.finalPriceOf(9900, 100), 10000, 'аниқ 100 каррали — ўзгармайди (9999 → 10000)');
});

check('M2 0 % / йўқ — ҳамкор нархи ЎЗГАРМАЙДИ (яхлитланмайди); нотўғри нарх — тегилмайди', () => {
  assert.strictEqual(mk.finalPriceOf(10050, 0), 10050);
  assert.strictEqual(mk.finalPriceOf(10050, undefined), 10050);
  assert.strictEqual(mk.finalPriceOf(0, 1500), 0);
  assert.strictEqual(mk.finalPriceOf(12.5, 1500), 12.5);
});

check('M3 чегара: 1000 % (MARKUP_MAX_BPS = 100000, эга 2026-12-08) — рухсат, 100001 — рад; манфий/каср — рад', () => {
  assert.strictEqual(mk.MARKUP_MAX_BPS, 100000);
  assert.strictEqual(mk.finalPriceOf(999999999, 100000), 10999999989 + 11, 'энг катта нарх × 11 — бутун, хавфсиз (100 гача юқорига)');
  assert.strictEqual(mk.finalPriceOf(10050, 100000), 110600, '10 050 × 11 = 110 550 → 110 600');
  const known = { products: new Set(['p1']), groups: ['g1'], categories: ['c1'] };
  assert.ok(mk.validateChanges([{ level: 'groups', id: 'g1', bps: 100000 }], known).ok);
  assert.ok(mk.validateChanges([{ level: 'groups', id: 'g1', bps: 10001 }], known).ok, '100.01 % — энди рухсат');
  for (const bps of [100001, -1, 12.5, '100']) assert.ok(!mk.validateChanges([{ level: 'groups', id: 'g1', bps }], known).ok, String(bps));
});

check('M4 текширув: номаълум id / даража / калит, такрор, бўш, 200 дан кўп — рад; null — олиб ташлаш', () => {
  const known = { products: new Set(['p1']), groups: ['g1'], categories: ['c1'] };
  assert.deepStrictEqual(mk.validateChanges([{ level: 'products', id: 'p2', bps: 100 }], known).errors, ['KEY_UNKNOWN products.p2']);
  assert.ok(!mk.validateChanges([{ level: 'partners', id: 'g1', bps: 100 }], known).ok);
  assert.ok(!mk.validateChanges([{ level: 'groups', id: 'g1', bps: 100, x: 1 }], known).ok);
  assert.ok(!mk.validateChanges([{ level: 'groups', id: 'g1', bps: 1 }, { level: 'groups', id: 'g1', bps: 2 }], known).ok);
  assert.deepStrictEqual(mk.validateChanges([], known).errors, ['CHANGES_EMPTY']);
  assert.deepStrictEqual(mk.validateChanges(Array(201).fill({ level: 'groups', id: 'g1', bps: 1 }), known).errors, ['CHANGES_TOO_MANY']);
  assert.ok(mk.validateChanges([{ level: 'categories', id: 'c1', bps: null }], known).ok);
});

check('M5b сотувчи даражаси (эга 2026-12-08): маҳсулот > сотувчи > гуруҳ > категория; калит — smPartnerKey', () => {
  const cfg = mk.markupOf({ products: { p1: 500 }, sellers: { k1: 800 }, groups: { g1: 1000 }, categories: { c1: 1500 } });
  const r = (productId, sellerKey, groupId, categoryId) => mk.resolveMarkup(cfg, { productId, sellerKey, groupId, categoryId });
  assert.deepStrictEqual(r('p1', 'k1', 'g1', 'c1'), { bps: 500, level: 'product' }, 'маҳсулот сотувчидан устун');
  assert.deepStrictEqual(r('p2', 'k1', 'g1', 'c1'), { bps: 800, level: 'seller' }, 'сотувчи гуруҳдан устун');
  assert.deepStrictEqual(r('p2', 'k1', 'g2', 'c2'), { bps: 800, level: 'seller' }, 'сотувчи категориядан устун');
  assert.deepStrictEqual(r('p2', 'k2', 'g1', 'c1'), { bps: 1000, level: 'group' }, 'бошқа сотувчи — гуруҳ');
  assert.deepStrictEqual(r('p2', null, 'g2', 'c1'), { bps: 1500, level: 'category' }, 'AVA (ҳамкорсиз) таклифи — сотувчи даражаси йўқ');
  assert.deepStrictEqual(mk.resolveMarkup(mk.markupOf({ sellers: { k1: 0 }, groups: { g1: 1000 } }), { productId: 'p9', sellerKey: 'k1', groupId: 'g1' }),
    { bps: 0, level: 'seller' }, 'сотувчига аниқ 0 % — гуруҳникини бекор қилади');
  assert.deepStrictEqual(mk.buyerPriceFor(cfg, 'p2', { price: 10050, smPartnerKey: 'k1', smGroupId: 'g1', smCategoryId: 'c1' }),
    { bps: 800, level: 'seller', finalPrice: 10900 }, '10 050 × 1.08 = 10 854 → 10 900 (юқорига)');
  const o = mk.applyMarkupToOffer(cfg, 'p2', { price: 10000, smPartnerKey: 'k1', smGroupId: 'g1' });
  assert.deepStrictEqual([o.price, o._partnerPrice, o._markup.level], [10800, 10000, 'seller']);
  assert.strictEqual(mk.ENTRIES_MAX.sellers, 5000);
  const known = { sellers: new Set(['k1']) };
  assert.ok(mk.validateChanges([{ level: 'sellers', id: 'k1', bps: 800 }], known).ok);
  assert.deepStrictEqual(mk.validateChanges([{ level: 'sellers', id: 'k2', bps: 800 }], known).errors, ['KEY_UNKNOWN sellers.k2']);
});

check('M5c фоиз → bps: 12.5 → 1250, 0 → 0, 1000 → 100000, null → null; 1000.01 / 1001 / манфий / 0.001 / сатр → undefined', () => {
  assert.deepStrictEqual([mk.pctToBps(12.5), mk.pctToBps(0), mk.pctToBps(1000), mk.pctToBps(100.01), mk.pctToBps(0.01), mk.pctToBps(null), mk.pctToBps(8.07)],
    [1250, 0, 100000, 10001, 1, null, 807]);
  for (const bad of [1000.01, 1001, -1, -0.01, 0.001, '10', undefined, NaN, Infinity]) assert.strictEqual(mk.pctToBps(bad), undefined, String(bad));
});

check('M5 устуворлик: маҳсулот > гуруҳ > категория > йўқ (0)', () => {
  const cfg = mk.markupOf({ version: 3, products: { p1: 500 }, groups: { g1: 1000 }, categories: { c1: 1500 } });
  assert.deepStrictEqual(mk.resolveMarkup(cfg, { productId: 'p1', groupId: 'g1', categoryId: 'c1' }), { bps: 500, level: 'product' });
  assert.deepStrictEqual(mk.resolveMarkup(cfg, { productId: 'p2', groupId: 'g1', categoryId: 'c1' }), { bps: 1000, level: 'group' });
  assert.deepStrictEqual(mk.resolveMarkup(cfg, { productId: 'p2', groupId: 'g2', categoryId: 'c1' }), { bps: 1500, level: 'category' });
  assert.deepStrictEqual(mk.resolveMarkup(cfg, { productId: 'p2', groupId: 'g2', categoryId: 'c2' }), { bps: 0, level: 'none' });
  assert.deepStrictEqual(mk.resolveMarkup(mk.markupOf({ products: { p1: 0 }, groups: { g1: 1000 } }), { productId: 'p1', groupId: 'g1' }),
    { bps: 0, level: 'product' }, 'маҳсулотга аниқ 0 % — гуруҳникини бекор қилади');
  assert.strictEqual(mk.markupOf(null).version, 0);
  assert.deepStrictEqual(mk.markupOf({ groups: { g1: 100001, g2: -5, g3: 200 } }).groups, { g3: 200 }, 'бузуқ қийматлар ташланади');
});

check('M6 applyChanges: фақат ўзгарганлар diff, бир хил қайта юбориш — diff йўқ (идемпотент), чегара', () => {
  const cur = mk.markupOf({ version: 1, groups: { g1: 1000 } });
  const a = mk.applyChanges(cur, [{ level: 'groups', id: 'g1', bps: 1000 }, { level: 'products', id: 'p1', bps: 200 }]);
  assert.deepStrictEqual(a.diffs, [{ level: 'products', id: 'p1', before: null, after: 200 }]);
  const b = mk.applyChanges(mk.markupOf({ ...a.next, version: 2 }), [{ level: 'products', id: 'p1', bps: null }]);
  assert.deepStrictEqual([b.diffs, b.next.products], [[{ level: 'products', id: 'p1', before: 200, after: null }], {}]);
  assert.strictEqual(mk.applyChanges(mk.markupOf({ ...a.next }), [{ level: 'products', id: 'p1', bps: 200 }]).diffs.length, 0);
  assert.deepStrictEqual(cur.groups, { g1: 1000 }, 'жорий ҳолат ўзгармайди (соф)');
});

const OFFER = (x = {}) => ({ smGroupId: 'potato', smCategoryId: 'veg', smStatus: 'active', price: 10050, stock: 100, unit: 'kg', qtyStep: 0.5, weighed: true, smPartnerKey: 'k1', ...x });

check('M7 priceSupermarketOrder: қатор — харидор нархи; ҳамкор қатори — ҳамкор нархи/суммаси; устама нусхаси', () => {
  const cfg = mk.markupOf({ version: 4, groups: { potato: 1500 } });
  const products = { p1: mk.applyMarkupToOffer(cfg, 'p1', OFFER()) };
  const r = sm.priceSupermarketOrder({ items: [{ productId: 'p1', qMilli: 1500 }], products, feeBp: 0, hold: { bps: 1000, rounding: 'half_up' } });
  assert.ok(r.ok);
  assert.deepStrictEqual([r.lines[0].price, r.lines[0].total], [11600, 17400], 'харидор: 11 600 × 1.5 кг');
  assert.deepStrictEqual([r.partnerLines[0].partnerPrice, r.partnerLines[0].total], [10050, 15075], 'ҳамкор: 10 050 × 1.5 кг');
  assert.deepStrictEqual(r.markupLines, [{ productId: 'p1', partnerPrice: 10050, markupBps: 1500, markupLevel: 'group', markupAmount: 1550, finalPrice: 11600 }]);
  assert.ok(!('_partnerPrice' in r.lines[0]) && !('markupBps' in r.lines[0]), 'харидор ўқийдиган қаторда устама йўқ');
});

check('M8 устамасиз — натижа айнан эски (орқага мослик): price = partnerPrice, суммалар бир хил', () => {
  const raw = OFFER();
  const a = sm.priceSupermarketOrder({ items: [{ productId: 'p1', qMilli: 1500 }], products: { p1: raw }, feeBp: 200, hold: { bps: 1000, rounding: 'half_up' } });
  const b = sm.priceSupermarketOrder({ items: [{ productId: 'p1', qMilli: 1500 }], products: { p1: mk.applyMarkupToOffer(mk.markupOf(null), 'p1', raw) }, feeBp: 200, hold: { bps: 1000, rounding: 'half_up' } });
  assert.deepStrictEqual(a.lines, b.lines);
  assert.deepStrictEqual(a.partnerLines, b.partnerLines);
  assert.deepStrictEqual([a.goods, a.fee, a.hold], [b.goods, b.fee, b.hold]);
  assert.deepStrictEqual(b.markupLines[0], { productId: 'p1', partnerPrice: 10050, markupBps: 0, markupLevel: 'none', markupAmount: 0, finalPrice: 10050 });
});

check('M9 деҳқон кафолати: smPrevPrice ҳам харидор нархига ўгирилади, ҳамкор эски нархи сақланади', () => {
  const cfg = mk.markupOf({ categories: { veg: 1000 } });
  const d = mk.applyMarkupToOffer(cfg, 'p1', OFFER({ price: 12000, smPrevPrice: 10000 }));
  assert.deepStrictEqual([d.price, d.smPrevPrice, d._partnerPrice, d._partnerPrevPrice], [13200, 11000, 12000, 10000]);
});

check('M10 syncPartnerLines: тортилган қатор — ҳамкор суммаси ҲАМКОР нархидан; устамасиз — эски', () => {
  const pl = [{ productId: 'p1', partnerPrice: 10050, qty: 1.5, total: 15075 }];
  const withMarkup = smPartners.syncPartnerLines(pl, [{ productId: 'p1', price: 11600, qty: 1.5, actualQty: 1.2, total: 17400, finalTotal: 13920 }]);
  assert.deepStrictEqual([withMarkup[0].finalQty, withMarkup[0].finalTotal], [1.2, 12060]);
  const plain = smPartners.syncPartnerLines([{ productId: 'p1', partnerPrice: 10050, qty: 1.5, total: 15075 }], [{ productId: 'p1', price: 10050, qty: 1.5, actualQty: 1.2, total: 15075, finalTotal: 12060 }]);
  assert.strictEqual(plain[0].finalTotal, 12060);
});

check('M11 buyerPriceOf: smBuyerPrice бўлса — у, йўқ/бузуқ — price; каталог белгиси шовқинида smBuyerPrice ЙЎҚ', () => {
  assert.strictEqual(sm.buyerPriceOf({ price: 10050, smBuyerPrice: 11600 }), 11600);
  assert.strictEqual(sm.buyerPriceOf({ price: 10050 }), 10050);
  assert.strictEqual(sm.buyerPriceOf({ price: 10050, smBuyerPrice: 0 }), 10050);
  assert.ok(Array.isArray(NOISE_FIELDS) && !NOISE_FIELDS.includes('smBuyerPrice') && !NOISE_FIELDS.includes('price'));
});

const failed = results.filter((x) => !x).length;
console.log(`\n${results.length - failed} passed, ${failed} failed`);
process.exit(failed ? 1 : 0);
