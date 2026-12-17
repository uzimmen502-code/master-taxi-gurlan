/**
 * price_search.js — AVA Супермаркет манбаи (эга 2026-12-18), соф қисм: сотувда фильтри (буюртма йўли / sm_price_index
 * предикати), вилоят (OFFER_REGION_MISMATCH), харидор нархи (smBuyerPrice — AVA устамаси билан), энг кам миқдор ва
 * бирлик нархи (basisOf = SmOffer.unitPriceOfPack), етказиш ҳақи = priceSupermarketOrder (settings/app %), деҳқон
 * шартномаси (ёпиқ режим / хўжалик вилояти / feeBps), телефон ва ҳамкор калити чиқмаслиги, 3 манба аралаш тартиби.
 *
 *   node functions/test/price_search_sm_pure.test.js
 */
'use strict';
const assert = require('assert');
const ps = require('../price_search');
const sm = require('../supermarket');
const farmerDirect = require('../sm_farmer_direct');

let passed = 0;
let failed = 0;
function check(name, fn) {
  try { fn(); passed += 1; console.log(`PASS - ${name}`); } catch (e) { failed += 1; console.error(`FAIL - ${name}\n  ${e.stack}`); }
}

const KEY = 'a1b2c3d4e5f60718'; // ҳамкор шаффоф калити (телефон эмас)
const FEE = Object.freeze({ percent: 10, bps: 1000, version: 4 });
const offer = (over = {}) => ({
  smGroupId: 'apple', smStatus: 'active', price: 10000, smBuyerPrice: 11000, stock: 50, unit: 'kg', qtyStep: 1,
  name: 'Олма Голден', searchTokens: ['olma', 'олма'], smPartnerKey: KEY, smRegionId: 'xorazm',
  imageUrls: ['https://firebasestorage.googleapis.com/a.jpg'], weighed: false, ...over,
});
const ctxOf = (over = {}) => ({
  feeConfig: FEE, farmer: null, contracted: new Set(), farmRegions: new Map(), buyerRegionId: 'xorazm', groupUnits: {}, ...over,
});
const FARMER = (stage) => farmerDirect.farmerSettingsOf({
  stage, testerIds: [], groupIds: ['rice'], feeBps: 500, priceGraceMin: 30, prepHours: 24,
});

check('сотувда: оддий таклиф → шакл (source/kind, харидор нархи, энг кам миқдор, ҳақ — priceSupermarketOrder)', () => {
  const o = ps.supermarketOfferFrom('ps_x_1', offer(), ctxOf());
  assert.ok(o);
  assert.strictEqual(o.source, 'platform_products');
  assert.strictEqual(o.kind, 'supermarket');
  assert.strictEqual(o.price, 11000, 'харидор нархи — smBuyerPrice (AVA устамаси билан), ҳамкор нархи эмас');
  assert.strictEqual(o.qtyMilli, 1000);
  assert.strictEqual(o.qty, 1);
  assert.strictEqual(o.goodsTotal, 11000);
  assert.strictEqual(o.delivery.method, 'supermarket');
  assert.strictEqual(o.delivery.fee, 1100, '10 % (settings/app.platformDeliveryFeePercent)');
  assert.strictEqual(o.delivery.reason, null);
  assert.strictEqual(o.delivery.tariffVersion, 4);
  const same = sm.priceSupermarketOrder({ items: [{ productId: 'p', qMilli: 1000 }], products: { p: { ...offer(), price: 11000 } }, feeBp: 1000 });
  assert.strictEqual(o.goodsTotal, same.goods);
  assert.strictEqual(o.delivery.fee, same.fee);
  assert.strictEqual(o.smGroupId, 'apple');
  assert.strictEqual(o.unit, 'kg');
  assert.deepStrictEqual(o.unitPrice, { unit: 'kg', price: 11000 });
  assert.strictEqual(o.photoUrl, 'https://firebasestorage.googleapis.com/a.jpg');
  // smBuyerPrice йўқ (эски / устамасиз) — price
  assert.strictEqual(ps.supermarketOfferFrom('p2', offer({ smBuyerPrice: undefined }), ctxOf()).price, 10000);
});

check('сотувда эмас → null: намуна, ўчирилган, out_of_stock/hidden, гуруҳсиз, нархсиз, қолдиқ < қадам, smMinQty > қолдиқ', () => {
  const none = (over, why) => assert.strictEqual(ps.supermarketOfferFrom('p', offer(over), ctxOf()), null, why);
  none({ smSample: true }, 'намуна');
  none({ smDeleted: true }, 'ўчирилган');
  none({ smStatus: 'out_of_stock' }, 'out_of_stock');
  none({ smStatus: 'hidden' }, 'hidden (тўхтатилган ҳамкор fan-out)');
  none({ smGroupId: '' }, 'гуруҳсиз');
  none({ price: 0, smBuyerPrice: 0 }, 'нархсиз');
  none({ stock: 0.5, qtyStep: 1 }, 'қолдиқ 0.5 < қадам 1 (буюртмада OUT_OF_STOCK)');
  none({ stock: 3, smMinQty: 5 }, 'ҳамкор энг кам миқдори 5 > қолдиқ 3 (MIN_QTY)');
  assert.strictEqual(ps.supermarketOfferFrom('p', offer(), ctxOf({ feeConfig: null })), null, 'етказиш % созланмаган — буюртма йўқ');
  assert.strictEqual(ps.supermarketOfferFrom('p', null, ctxOf()), null);
});

check('чегара: қолдиқ = энг кам миқдор — сотувда; энг кам миқдор smMinQty бўлса товар суммаси шундан', () => {
  assert.ok(ps.supermarketOfferFrom('p', offer({ stock: 1 }), ctxOf()), 'қолдиқ айнан 1 = қадам');
  const m = ps.supermarketOfferFrom('p', offer({ stock: 10, smMinQty: 5 }), ctxOf());
  assert.strictEqual(m.qtyMilli, 5000);
  assert.strictEqual(m.goodsTotal, 55000);
  assert.strictEqual(m.delivery.fee, 5500);
});

check('вилоят (OFFER_REGION_MISMATCH): ҳамкор таклифи фақат харидор хизмат вилоятида; вилоятсиз эски таклиф ўтади', () => {
  assert.ok(ps.supermarketOfferFrom('p', offer(), ctxOf({ buyerRegionId: 'xorazm' })));
  assert.strictEqual(ps.supermarketOfferFrom('p', offer(), ctxOf({ buyerRegionId: 'toshkent_shahri' })), null);
  assert.strictEqual(ps.supermarketOfferFrom('p', offer(), ctxOf({ buyerRegionId: '' })), null, 'харидор вилояти номаълум');
  assert.ok(ps.supermarketOfferFrom('p', offer({ smRegionId: undefined }), ctxOf({ buyerRegionId: 'toshkent_shahri' })), 'вилояти ёзилмаган эски ҳамкор таклифи');
  assert.ok(ps.supermarketOfferFrom('p', offer({ smPartnerKey: undefined, smRegionId: 'andijon' }), ctxOf()), 'калитсиз (ҳамкорсиз) таклифга вилоят шарти йўқ — буюртма йўли каби');
});

check('бирлик нархи: қадоқ 1.5 л → литр нархи (unitPriceOfPack формуласи); бирлик йўқ — гуруҳ бирлиги; қадам 0.5', () => {
  const pack = ps.supermarketOfferFrom('p', offer({ unit: 'pack', packQty: 1.5, packUnit: 'l', smBuyerPrice: 15000 }), ctxOf());
  assert.strictEqual(pack.unit, 'pack');
  assert.deepStrictEqual(pack.unitPrice, { unit: 'l', price: 10000 });
  const odd = ps.supermarketOfferFrom('p', offer({ unit: 'pack', packQty: 0.7, packUnit: 'l', smBuyerPrice: 10001 }), ctxOf());
  assert.strictEqual(odd.unitPrice.price, Math.floor((10001 * 1000 + 350) / 700), 'round_half_up(price × 1000 / packQtyMilli)');
  assert.strictEqual(ps.supermarketOfferFrom('p', offer({ unit: 'pack' }), ctxOf()).unitPrice, null, 'ўлчамсиз қадоқ — солиштирилмайди');
  const noUnit = ps.supermarketOfferFrom('p', offer({ unit: undefined }), ctxOf({ groupUnits: { apple: 'kg' } }));
  assert.strictEqual(noUnit.unit, 'kg');
  assert.deepStrictEqual(noUnit.unitPrice, { unit: 'kg', price: 11000 });
  const half = ps.supermarketOfferFrom('p', offer({ qtyStep: 0.5, smBuyerPrice: 12001 }), ctxOf());
  assert.strictEqual(half.qtyMilli, 500);
  assert.strictEqual(half.qty, 0.5);
  assert.strictEqual(half.goodsTotal, sm.lineTotalOf(12001, 500), 'round_half_up(12001 × 0.5) = 6001');
  assert.strictEqual(half.goodsTotal, 6001);
  assert.ok(Number.isInteger(half.goodsTotal) && Number.isInteger(half.delivery.fee), 'пул — бутун');
  const w = ps.supermarketOfferFrom('p', offer({ weighed: true }), ctxOf());
  assert.strictEqual(w.weighed, true, 'тортиладиган — тахминий');
  assert.strictEqual(w.goodsTotal, 11000, 'тортиш ушлаб туриши нархга қўшилмайди');
});

check('деҳқон: режим ҳамма учун очиқ эмас + шартнома кучда → йўқ; шартномасиз → оддий қатор (оддий %)', () => {
  const rice = offer({ smGroupId: 'rice', name: 'Гуруч' });
  const contracted = new Set([KEY]);
  const farmRegions = new Map([[KEY, 'xorazm']]);
  for (const stage of ['off', 'internal']) {
    assert.strictEqual(ps.supermarketOfferFrom('r', rice, ctxOf({ farmer: FARMER(stage), contracted, farmRegions })), null, `stage ${stage}`);
    const plain = ps.supermarketOfferFrom('r', rice, ctxOf({ farmer: FARMER(stage) }));
    assert.ok(plain, `шартномасиз — оддий (${stage})`);
    assert.strictEqual(plain.delivery.fee, 1100);
  }
  assert.strictEqual(ps.supermarketOfferFrom('r', rice, ctxOf()).delivery.fee, 1100, 'деҳқон созламаси йўқ — оддий');
});

check('деҳқон: public + шартнома кучда → AVA хизмат ҳақи feeBps; хўжалик вилояти бошқа → йўқ (REGION_NOT_SERVED)', () => {
  const rice = offer({ smGroupId: 'rice', name: 'Гуруч' });
  const contracted = new Set([KEY]);
  const o = ps.supermarketOfferFrom('r', rice, ctxOf({ farmer: FARMER('public'), contracted, farmRegions: new Map([[KEY, 'xorazm']]) }));
  assert.ok(o);
  assert.strictEqual(o.delivery.fee, 550, '11000 × 5 %');
  assert.strictEqual(ps.supermarketOfferFrom('r', rice, ctxOf({ farmer: FARMER('public'), contracted, farmRegions: new Map([[KEY, 'toshkent_shahri']]) })), null);
  assert.strictEqual(ps.supermarketOfferFrom('r', rice, ctxOf({ farmer: FARMER('public'), contracted, farmRegions: new Map() })), null, 'хўжалик вилояти номаълум');
  // Деҳқон гуруҳи эмас — шартнома бўлса ҳам оддий қатор.
  assert.strictEqual(ps.supermarketOfferFrom('a', offer(), ctxOf({ farmer: FARMER('internal'), contracted })).delivery.fee, 1100);
});

check('махфийлик: телефон йўқ (ownerPhone null), ҳамкор исми ва калити жавобда йўқ', () => {
  const o = ps.supermarketOfferFrom('ps_x_1', offer({ ownerPhone: '998901234567', sellerId: '998901234567', companyName: 'Ҳамкор МЧЖ' }), ctxOf());
  const pub = ps.publicOffer({ ...o, total: 12100, matchedAll: true });
  assert.strictEqual(pub.ownerPhone, null);
  assert.strictEqual(pub.sellerName, '');
  assert.strictEqual(pub.sellerDistrictId, null);
  const json = JSON.stringify(pub);
  assert.ok(!json.includes('998901234567'), 'телефон чиқмайди');
  assert.ok(!json.includes(KEY), 'smPartnerKey чиқмайди');
  assert.ok(!json.includes('Ҳамкор МЧЖ'), 'ҳамкор номи чиқмайди');
});

check('publicOffer шакли: SM майдонлари; чакана/улгуржида null/false (эски илова учун қўшимча майдонлар)', () => {
  const o = ps.supermarketOfferFrom('ps_x_1', offer({ unit: 'pack', packQty: 1, packUnit: 'kg', packLabel: '1 кг' }), ctxOf());
  const pub = ps.publicOffer({ ...o, total: o.goodsTotal + o.delivery.fee, sellerRegionId: 'xorazm', matchedAll: true });
  assert.deepStrictEqual(Object.keys(pub).sort(), [
    'businessId', 'delivery', 'goodsTotal', 'id', 'kind', 'listedAt', 'matchedAll', 'moq', 'ownerPhone', 'packLabel', 'packsCount',
    'photoUrl', 'price', 'priceFrom', 'priceUnit', 'qty', 'qtyMilli', 'sellerDistrictId', 'sellerName', 'sellerRegionId', 'smGroupId',
    'source', 'sponsored', 'title', 'total', 'totalFrom', 'unit', 'unitPrice', 'weighed',
  ].sort());
  assert.strictEqual(pub.packLabel, '1 кг');
  assert.strictEqual(pub.moq, null);
  assert.strictEqual(pub.total, 12100);
  assert.strictEqual(pub.totalFrom, false);
  assert.deepStrictEqual(pub.delivery, { fee: 1100, method: 'supermarket', fromPrice: false, estimate: true, reason: null, tariffVersion: 4 });
  const r = ps.retailOfferFrom('t1', { status: 'active', title: 'Олма', price: 9000, ownerPhone: '998900000001' }, Date.now());
  const rp = ps.publicOffer({ ...r, delivery: { fee: null, method: null, reason: 'x', tariffVersion: null }, total: null });
  assert.strictEqual(rp.smGroupId, null);
  assert.strictEqual(rp.qtyMilli, null);
  assert.strictEqual(rp.unitPrice, null);
  assert.strictEqual(rp.weighed, false);
});

check('тартиб: 3 манба аралаш — жами бўйича ўсиш, етказиш нархисизлар охирида (товар суммаси бўйича)', () => {
  const smA = { ...ps.supermarketOfferFrom('smA', offer({ smBuyerPrice: 9000 }), ctxOf()) };
  smA.total = smA.goodsTotal + smA.delivery.fee; // 9900
  const retail = { id: 'r1', kind: 'retail', goodsTotal: 8000, total: 14000 };
  const ws = { id: 'w1', kind: 'wholesale', goodsTotal: 40000, total: 46000 };
  const smB = { ...ps.supermarketOfferFrom('smB', offer({ smBuyerPrice: 20000 }), ctxOf()) };
  smB.total = smB.goodsTotal + smB.delivery.fee; // 22000
  const noFee = { id: 'r2', kind: 'retail', goodsTotal: 100, total: null };
  assert.deepStrictEqual(ps.rankOffers([ws, noFee, smB, retail, smA]).map((x) => x.id), ['smA', 'r1', 'smB', 'w1', 'r2']);
});

console.log(`\n${passed} passed, ${failed} failed`);
process.exit(failed ? 1 : 0);
