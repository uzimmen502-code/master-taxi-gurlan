/**
 * «AVA Супермаркет» — тоза функциялар (эмуляторсиз): node test/supermarket_pure.test.js
 */
'use strict';
const assert = require('assert');
const sm = require('../supermarket');
const TAX = require('../tools/data/supermarket_taxonomy_v1.json');
const SETTINGS = require('../tools/data/supermarket_settings_v1.json');

const results = [];
const check = (name, fn) => {
  try { fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) { results.push(false); console.log(`FAIL - ${name} :: ${e.message}`); }
};
const clone = (o) => JSON.parse(JSON.stringify(o));

const BEEF = { smGroupId: 'beef', smStatus: 'active', price: 80000, qtyStep: 0.5, stock: 10, unit: 'kg', weighed: true, name: 'Мол гўшти', smVariety: { id: 'lean' } };
const MILK = { smGroupId: 'milk', smStatus: 'active', price: 12000, qtyStep: 1, stock: 5, unit: 'l', weighed: false, name: 'Сут' };
const price = (items, products = { beef: BEEF, milk: MILK }) => sm.priceSupermarketOrder({
  items: items.map(([productId, qty]) => ({ productId, qMilli: sm.toMilli(qty) })), products, feeBp: 1100, weighHoldPercent: 10,
});

check('P1 toMilli: каср 3 хонагача, бошқаси null', () => {
  assert.strictEqual(sm.toMilli(1.5), 1500);
  assert.strictEqual(sm.toMilli(0.1 + 0.2), 300);
  assert.strictEqual(sm.toMilli(2), 2000);
  assert.strictEqual(sm.toMilli(1.2345), null);
  assert.strictEqual(sm.toMilli('1'), null);
  assert.strictEqual(sm.toMilli(NaN), null);
  assert.strictEqual(sm.toMilli(Infinity), null);
});

check('P2 қатор суммаси бутун, round half up', () => {
  assert.strictEqual(sm.lineTotalOf(35000, 1500), 52500);
  assert.strictEqual(sm.lineTotalOf(333, 500), 167); // 166.5 → 167
  assert.strictEqual(sm.lineTotalOf(333, 499), 166); // 166.167
  assert.ok(Number.isInteger(sm.lineTotalOf(12345, 1333)));
});

check('P3 тортиш ушлаб туриши = half_up(10%) (эга 2026-11-28; аввал ceil), бутун; 0% → 0', () => {
  assert.strictEqual(sm.holdExtraOf(52500, 10), 5250);
  assert.strictEqual(sm.holdExtraOf(52501, 10), 5250); // 5250.1 → 5250 (аввал ceil 5251)
  assert.strictEqual(sm.holdExtraOf(52505, 10), 5251); // 5250.5 → 5251
  assert.strictEqual(sm.holdExtraOf(52501, { bps: 1000, rounding: 'ceil' }), 5251, 'эски буюртма — ceil');
  assert.strictEqual(sm.holdExtraOf(9, 10), 1);
  assert.strictEqual(sm.holdExtraOf(52500, 0), 0);
});

check('P4 етказиш ҳақи: жонли platformDeliveryFeeFromSettings билан бир хил (fail closed, bps, версия)', () => {
  assert.strictEqual(sm.feeBpOf(11), 1100);
  assert.strictEqual(sm.feeBpOf(undefined), 0);
  assert.strictEqual(sm.feeBpOf(150), 10000);
  assert.strictEqual(sm.feeOf(100000, 1100), 11000);
  assert.strictEqual(sm.feeOf(12345, 1100), 1358); // 1357.95
  for (const g of [1, 99, 12345, 144000, 999999, 7777777]) {
    for (const pct of [0, 5, 11, 12.5]) assert.strictEqual(sm.feeOf(g, sm.feeBpOf(pct)), Math.round(g * pct / 100), `${g} ${pct}`);
  }
  assert.strictEqual(sm.feeConfigFromApp({}), null);
  assert.strictEqual(sm.feeConfigFromApp({ platformDeliveryFeePercent: -1 }), null);
  assert.strictEqual(sm.feeConfigFromApp({ platformDeliveryFeePercent: '' }), null);
  assert.strictEqual(sm.feeConfigFromApp({ platformDeliveryFeePercent: null }), null);
  assert.deepStrictEqual(sm.feeConfigFromApp({ platformDeliveryFeePercent: 11, platformDeliveryFeeVersion: 3 }), { percent: 11, bps: 1100, version: 3 });
  assert.deepStrictEqual(sm.feeConfigFromApp({ platformDeliveryFeePercent: '11' }), { percent: 11, bps: 1100, version: 0 });
  assert.deepStrictEqual(sm.feeConfigFromApp({ platformDeliveryFeePercent: 200 }), { percent: 100, bps: 10000, version: 0 });
  assert.deepStrictEqual(sm.feeConfigFromApp({ platformDeliveryFeePercent: 0 }), { percent: 0, bps: 0, version: 0 });
});

check('P5 қайта нархлаш: goods + ceil10%(тортиладиган) + fee(goods) = hold', () => {
  const r = price([['beef', 1.5], ['milk', 2]]);
  assert.ok(r.ok, JSON.stringify(r));
  assert.deepStrictEqual([r.goods, r.extras, r.fee, r.hold], [144000, 12000, 15840, 171840]);
  const beef = r.lines[0];
  assert.deepStrictEqual([beef.total, beef.holdExtra, beef.qty, beef.unit, beef.smUnit, beef.weighed], [120000, 12000, 1.5, 'кг', 'kg', true]);
  assert.strictEqual(r.lines[1].holdExtra, 0);
  assert.deepStrictEqual(r.stockOps, [{ productId: 'beef', newStockMilli: 8500 }, { productId: 'milk', newStockMilli: 3000 }]);
  assert.ok([r.goods, r.extras, r.fee, r.hold].every(Number.isInteger));
});

check('P6 қадам / stock / ҳолат текшируви (+ чегара: qty == stock)', () => {
  assert.strictEqual(price([['beef', 1.3]]).code, 'QTY_STEP_INVALID');
  assert.strictEqual(price([['milk', 1.5]]).code, 'QTY_STEP_INVALID');
  assert.ok(price([['milk', 5]]).ok);
  const oos = price([['milk', 6]]);
  assert.deepStrictEqual([oos.code, oos.details.available], ['OUT_OF_STOCK', 5]);
  assert.strictEqual(price([['x', 1]]).code, 'PRODUCT_NOT_FOUND');
  assert.strictEqual(price([['milk', 1]], { milk: { ...MILK, smStatus: 'hidden' } }).code, 'PRODUCT_UNAVAILABLE');
  assert.strictEqual(price([['milk', 1]], { milk: { ...MILK, smGroupId: undefined } }).code, 'PRODUCT_UNAVAILABLE');
  assert.strictEqual(price([['milk', 1]], { milk: { ...MILK, smStatus: 'out_of_stock' } }).code, 'OUT_OF_STOCK');
  assert.strictEqual(price([['milk', 1]], { milk: { ...MILK, price: 0 } }).code, 'PRICE_MISSING');
  assert.strictEqual(price([['milk', 1]], { milk: { ...MILK, price: 1200.5 } }).code, 'PRICE_MISSING');
  assert.strictEqual(price([['milk', 1]], { milk: { ...MILK, stock: undefined } }).code, 'OUT_OF_STOCK');
});

check('P7 тортиш: ≤ qty×1.10; такрор — ўзгармайди; бошқа қиймат — LINE_ALREADY_SETTLED', () => {
  const lines = price([['beef', 1.5], ['milk', 2]]).lines;
  const ok = sm.applyWeights(lines, [{ productId: 'beef', actualQty: 1.65 }], 10);
  assert.ok(ok.ok && ok.changed);
  assert.deepStrictEqual([ok.lines[0].finalTotal, ok.stockDeltas.beef], [132000, -150]);
  assert.strictEqual(sm.applyWeights(lines, [{ productId: 'beef', actualQty: 1.651 }], 10).code, 'ACTUAL_QTY_OVER_LIMIT');
  assert.strictEqual(sm.applyWeights(lines, [{ productId: 'beef', actualQty: 0 }], 10).code, 'ACTUAL_QTY_INVALID');
  assert.strictEqual(sm.applyWeights(lines, [{ productId: 'milk', actualQty: 2 }], 10).code, 'LINE_NOT_WEIGHED');
  assert.strictEqual(sm.applyWeights(lines, [{ productId: 'zz', actualQty: 1 }], 10).code, 'LINE_NOT_FOUND');
  const again = sm.applyWeights(ok.lines, [{ productId: 'beef', actualQty: 1.65 }], 10);
  assert.ok(again.ok && !again.changed);
  assert.strictEqual(sm.applyWeights(ok.lines, [{ productId: 'beef', actualQty: 1.4 }], 10).code, 'LINE_ALREADY_SETTLED');
});

check('P8 ҳисоб-китоб: кам тортилди → фарқ қайтади; кўп → ушлангандан ОШМАЙДИ', () => {
  const r = price([['beef', 1.5], ['milk', 2]]);
  const less = sm.applyWeights(r.lines, [{ productId: 'beef', actualQty: 1.4 }], 10);
  const c1 = sm.computeCharge(less.lines, 1100);
  assert.deepStrictEqual([c1.goods, c1.extras, c1.fee, c1.target], [136000, 0, 14960, 150960]);
  assert.deepStrictEqual(sm.adjustment(r.hold, c1.target), { next: 150960, refund: 20880, capDiscount: 0 });
  const more = sm.applyWeights(r.lines, [{ productId: 'beef', actualQty: 1.65 }], 10);
  const c2 = sm.computeCharge(more.lines, 1100);
  assert.strictEqual(c2.target, 173160);
  assert.deepStrictEqual(sm.adjustment(r.hold, c2.target), { next: 171840, refund: 0, capDiscount: 1320 });
});

check('P9 қаторни олиш: қатор + унинг ушлаши + fee улуши қайтади', () => {
  const r = price([['beef', 1.5], ['milk', 2]]);
  const removedMilk = r.lines.map((l) => (l.productId === 'milk' ? { ...l, removed: { reason: 'x' } } : l));
  const c = sm.computeCharge(removedMilk, 1100);
  assert.deepStrictEqual([c.goods, c.extras, c.fee, c.target], [120000, 12000, 13200, 145200]);
  assert.strictEqual(sm.adjustment(r.hold, c.target).refund, 26640);
  const removedBeef = r.lines.map((l) => (l.productId === 'beef' ? { ...l, removed: { reason: 'x' } } : l));
  assert.strictEqual(sm.adjustment(r.hold, sm.computeCharge(removedBeef, 1100).target).refund, 171840 - (24000 + 2640));
});

// Эга 2026-11-28: дарвоза ФАҚАТ модул созламаси (module_gate ҳолати); settings stage/testers/districts йўқ.
check('P10 дарвоза: enabled — очиқ; hidden/coming_soon/soon — MODULE_CLOSED; бўш туман — DISTRICT_REQUIRED; fail-open unknown', () => {
  assert.deepStrictEqual(sm.gateFromModuleStatus('enabled', { districtId: 'gurlan', requireDistrict: true }).allowed, true);
  for (const st of ['hidden', 'coming_soon', 'soon']) {
    assert.strictEqual(sm.gateFromModuleStatus(st, { districtId: 'gurlan', requireDistrict: true }).reason, 'MODULE_CLOSED', st);
  }
  assert.strictEqual(sm.gateFromModuleStatus('enabled', { districtId: '', requireDistrict: true }).reason, 'DISTRICT_REQUIRED');
  assert.strictEqual(sm.gateFromModuleStatus('enabled', { districtId: '', requireDistrict: false }).allowed, true);
  assert.strictEqual(sm.gateFromModuleStatus('unknown', { districtId: 'gurlan', requireDistrict: true }).allowed, true);
  assert.ok(sm.messagesOf ? sm.messagesOf('MODULE_CLOSED').uz_Latn : true);
  assert.strictEqual(typeof sm.gateDecision, 'undefined', 'эски stage/testers дарвозаси олиб ташланди');
  // «Админ устун бўлсин» (эга 2026-11-28): admin/superadmin ёпиқ модулда ҳам; оддий — йўқ; туман шарти қолади.
  for (const st of ['hidden', 'coming_soon']) {
    assert.strictEqual(sm.gateFromModuleStatus(st, { districtId: 'gurlan', requireDistrict: true, role: 'admin' }).allowed, true, st);
    assert.strictEqual(sm.gateFromModuleStatus(st, { districtId: 'gurlan', requireDistrict: true, role: 'superadmin' }).allowed, true, st);
    assert.strictEqual(sm.gateFromModuleStatus(st, { districtId: 'gurlan', requireDistrict: true, role: 'dispatcher' }).reason, 'MODULE_CLOSED', st);
  }
  assert.strictEqual(sm.gateFromModuleStatus('hidden', { districtId: '', requireDistrict: true, role: 'admin' }).reason, 'DISTRICT_REQUIRED');
});

check('P10b созлама (эга 2026-11-28): stage/testerIds/districtIds/slots/cutoffMin ихтиёрий; юборилса — аввалгидек текширилади', () => {
  assert.ok(sm.validateSupermarketSettings({ weighHoldPercent: 10 }).ok);
  assert.ok(sm.validateSupermarketSettings({ weighHoldPercent: 10, courierPayout: { mode: 'percent', percent: 50 } }).ok);
  assert.ok(!sm.validateSupermarketSettings({ weighHoldPercent: 10, stage: 'on' }).ok);
  assert.ok(!sm.validateSupermarketSettings({ weighHoldPercent: 10, cutoffMin: 9999 }).ok);
  assert.ok(!sm.validateSupermarketSettings({}).ok, 'weighHoldPercent шарт');
});

check('P11 вақт оралиқлари: Тошкент вақти, cutoff, эртага — ҳаммаси', () => {
  const at = (h, m) => Date.UTC(2026, 10, 20, h - 5, m); // Тошкент соати → UTC
  const a = sm.availableSlots(SETTINGS, at(8, 0));
  assert.deepStrictEqual(a.today.map((s) => s.id), ['morning', 'afternoon', 'evening']);
  assert.strictEqual(a.today[0].date, '2026-11-20');
  assert.strictEqual(a.tomorrow[0].date, '2026-11-21');
  assert.deepStrictEqual(sm.availableSlots(SETTINGS, at(9, 0)).today.map((s) => s.id), ['morning', 'afternoon', 'evening']); // 540 ≤ 600−60
  assert.deepStrictEqual(sm.availableSlots(SETTINGS, at(9, 1)).today.map((s) => s.id), ['afternoon', 'evening']);
  assert.deepStrictEqual(sm.availableSlots(SETTINGS, at(23, 30)).today, []);
  assert.strictEqual(sm.availableSlots(SETTINGS, at(23, 30)).tomorrow.length, 3);
  assert.strictEqual(sm.availableSlots(SETTINGS, Date.UTC(2026, 10, 20, 19, 30)).tomorrow[0].date, '2026-11-22'); // Тошкент 00:30 21-нояб.
});

check('P12 seed таксономия: 9 бўлим / 90 гуруҳ, валид, uz_Latn янги алифбода', () => {
  assert.deepStrictEqual(sm.validateSupermarketTaxonomy(TAX), { ok: true, errors: [] });
  assert.strictEqual(TAX.categories.length, 9);
  assert.strictEqual(TAX.categories.reduce((n, c) => n + c.groups.length, 0), 90);
  const latn = [];
  for (const c of TAX.categories) { latn.push(c.names.uz_Latn); for (const g of c.groups) latn.push(g.names.uz_Latn); }
  for (const s of latn) assert.ok(!/o'|g'|sh|ch|ʻ/i.test(s), `эски лотин: ${s}`);
  const ids = TAX.categories.map((c) => c.id);
  assert.ok(ids.includes('household'));
  const beef = sm.findGroup(TAX, 'beef');
  assert.deepStrictEqual([beef.category.id, beef.group.unit, beef.group.step, beef.group.weighed], ['meat_fish', 'kg', 0.5, true]);
});

check('P13 таксономия валидатори — салбий ҳолатлар', () => {
  const t = clone(TAX);
  t.categories[1].groups[0].id = 'beef'; // такрор (бошқа бўлимда)
  t.categories[0].groups[1].unit = 'ton';
  t.categories[0].groups[2].step = 0;
  delete t.categories[2].names.ru;
  t.categories[3].groups[0].extra = 1;
  t.categories[4].groups[0].step = 0.0001;
  const v = sm.validateSupermarketTaxonomy(t);
  for (const e of ['GROUP_ID_DUPLICATE categories[1].groups[0].id', 'UNIT_INVALID categories[0].groups[1].unit',
    'STEP_INVALID categories[0].groups[2].step', 'NAME_MISSING categories[2].names.ru',
    'UNKNOWN_KEY categories[3].groups[0].extra', 'STEP_INVALID categories[4].groups[0].step']) {
    assert.ok(v.errors.includes(e), `${e} :: ${JSON.stringify(v.errors)}`);
  }
  assert.strictEqual(sm.validateSupermarketTaxonomy({ categories: [] }).ok, false);
  assert.strictEqual(sm.validateSupermarketTaxonomy(null).ok, false);
});

check('P13b гуруҳ расми imageV (эга 2026-12-22): мусбат бутун — қабул, бошқаси рад; imageUrl ҳам қолади', () => {
  const t = clone(TAX);
  t.categories[0].groups[0].imageV = 1766400000000;
  t.categories[0].groups[1].imageUrl = 'https://firebasestorage.googleapis.com/v0/b/x/o/a.jpg?alt=media';
  assert.deepStrictEqual(sm.validateSupermarketTaxonomy(t), { ok: true, errors: [] });
  for (const bad of [0, -5, 1.5, '1766400000000', null, Number.MAX_SAFE_INTEGER + 2]) {
    const b = clone(TAX);
    b.categories[0].groups[0].imageV = bad;
    assert.ok(sm.validateSupermarketTaxonomy(b).errors.includes('IMAGE_V_INVALID categories[0].groups[0].imageV'), `${bad}`);
  }
});

check('P14 созламалар валидатори', () => {
  assert.ok(sm.validateSupermarketSettings(SETTINGS).ok);
  const bad = { ...clone(SETTINGS), stage: 'beta', testerIds: ['12345'], weighHoldPercent: 10.5, cutoffMin: -1, x: 1 };
  bad.slots[0].endMin = 500;
  const v = sm.validateSupermarketSettings(bad);
  for (const e of ['STAGE_INVALID stage', 'TESTER_INVALID testerIds[0]', 'WEIGH_HOLD_PERCENT_INVALID weighHoldPercent',
    'CUTOFF_INVALID cutoffMin', 'UNKNOWN_KEY x', 'SLOT_END_INVALID slots[0].endMin']) {
    assert.ok(v.errors.includes(e), `${e} :: ${JSON.stringify(v.errors)}`);
  }
  assert.ok(!sm.validateSupermarketSettings({ ...clone(SETTINGS), weighHoldPercent: 51 }).ok);
  assert.ok(sm.validateSupermarketSettings({ ...clone(SETTINGS), weighHoldPercent: 50 }).ok);
});

check('P15 таклиф/харид нархи валидатори', () => {
  const o = { smGroupId: 'beef', smVariety: { id: 'lean', names: { uz_Cyrl: 'Лаҳм', uz_Latn: 'Lahm', ru: 'Постная' } }, stock: 12.5, smStatus: 'active', price: 85000 };
  assert.ok(sm.validateOffer(o).ok, JSON.stringify(sm.validateOffer(o)));
  const v = sm.validateOffer({ ...o, price: 85000.5, stock: -1, smStatus: 'on', unit: 'ton', packLabel: 'x'.repeat(41), role: 'admin' });
  for (const e of ['PRICE_INVALID offer.price', 'STOCK_INVALID offer.stock', 'SM_STATUS_INVALID offer.smStatus',
    'UNIT_INVALID offer.unit', 'PACK_LABEL_INVALID offer.packLabel', 'UNKNOWN_KEY offer.role']) assert.ok(v.errors.includes(e), e);
  assert.ok(sm.validateOffer({ ...o, packQty: 1.5, packUnit: 'l' }).ok);
  const pv = sm.validateOffer({ ...o, packQty: 0, packUnit: 'm' });
  assert.ok(pv.errors.includes('PACK_QTY_INVALID offer.packQty') && pv.errors.includes('PACK_UNIT_INVALID offer.packUnit'), JSON.stringify(pv.errors));
  assert.ok(sm.validateOffer({ ...o, packQty: 2 }).errors.includes('PACK_UNIT_INVALID offer.packUnit'));
  assert.ok(sm.validateOffer({ ...o, packUnit: 'kg' }).errors.includes('PACK_QTY_INVALID offer.packQty'));
  assert.ok(sm.validateCost({ purchasePrice: 70000, supplier: 'Бозор' }).ok);
  assert.ok(!sm.validateCost({ purchasePrice: 70000.5, supplier: 'Бозор' }).ok);
});

check('P16 қидирув токенлари: синоним + кирилл/лотин folding', () => {
  const g = sm.findGroup(TAX, 'beef');
  const tokens = sm.offerSearchTokens({ name: 'Мол гўшти', variety: { names: { uz_Cyrl: 'Лаҳм', uz_Latn: 'Lahm', ru: 'Постная' } }, group: g.group, category: g.category });
  for (const t of ['мол', 'mol', 'гўшти', "go'shti", 'лаҳм']) assert.ok(tokens.includes(t), `${t} :: ${tokens.join(',')}`);
  assert.ok(tokens.length <= 60);
  const p = sm.findGroup(TAX, 'potato');
  const t2 = sm.offerSearchTokens({ name: 'Картошка', variety: { names: { uz_Cyrl: 'Маҳаллий', uz_Latn: 'Mahalliy', ru: 'Местный' } }, group: p.group, category: p.category });
  assert.ok(t2.includes('картофель') && t2.includes('kartoshka'));
});

check('P17 хато хабарлари ва ҳамён изоҳлари — ҳар код учун 3 тил', () => {
  for (const k of Object.keys(sm.REFUND_NOTES)) for (const l of sm.LANGS) assert.ok(sm.REFUND_NOTES[k].messages[l], `${k}.${l}`);
  assert.deepStrictEqual([...sm.OPERATOR_ROLES], ['admin', 'superadmin', 'dispatcher']);
  for (const code of Object.keys(sm.MSG)) {
    const m = sm.messagesOf(code);
    for (const l of sm.LANGS) assert.ok(m[l] && m[l].length > 3, `${code}.${l}`);
    assert.ok(!/o'|g'/.test(m.uz_Latn), `${code} uz_Latn эски алифбо`);
  }
  assert.deepStrictEqual(sm.messagesOf('NOPE'), sm.messagesOf('INTERNAL'));
});

check('P11b ҳамкор модели (эга 2026-11-28): калит шаффоф/детерминистик, ID префикси, ҳолат модерация бўйича, қайта модерация; намуна нишони', () => {
  const k = sm.partnerKeyOf('998901234567');
  assert.strictEqual(k, sm.partnerKeyOf('998901234567'));
  assert.ok(/^[0-9a-f]{16}$/.test(k) && !k.includes('901234567'));
  assert.notStrictEqual(k, sm.partnerKeyOf('998901234568'));
  assert.strictEqual(sm.partnerProductId('998901234567', 'kart-1'), `ps_${k}_kart-1`);
  for (const bad of ['', 'a b', 'x'.repeat(41), 'a/b']) assert.strictEqual(sm.partnerProductId('998901234567', bad), '', bad);
  assert.deepStrictEqual(['pending', 'rejected', 'approved'].map((m) => sm.effectiveSmStatus(m, 'active')), ['hidden', 'hidden', 'active']);
  assert.strictEqual(sm.effectiveSmStatus('approved', 'out_of_stock'), 'out_of_stock');
  assert.strictEqual(sm.effectiveSmStatus('approved', 'weird'), 'hidden');
  assert.deepStrictEqual([sm.nextModeration(null, false), sm.nextModeration(null, true), sm.nextModeration('rejected', false), sm.nextModeration('approved', false), sm.nextModeration('pending', true)], ['pending', 'approved', 'pending', 'approved', 'pending']);
  const r = sm.priceSupermarketOrder({ items: [{ productId: 's1', qMilli: 1000 }], products: { s1: { smSample: true, smGroupId: 'g', smStatus: 'active', price: 100, stock: 5 } }, feeBp: 1100, weighHoldPercent: 10 });
  assert.deepStrictEqual([r.ok, r.code], [false, 'SAMPLE_NOT_FOR_SALE']);
  const ok = sm.priceSupermarketOrder({ items: [{ productId: 'p1', qMilli: 2000 }], products: { p1: { smPartnerKey: k, smGroupId: 'g', smStatus: 'active', price: 100, stock: 5 } }, feeBp: 1100, weighHoldPercent: 10 });
  assert.deepStrictEqual(ok.partnerLines, [{ productId: 'p1', partnerKey: k, partnerPrice: 100, qty: 2, total: 200 }]);
  assert.strictEqual(JSON.stringify(ok.lines).includes(k), false, 'мижоз қаторида ҳамкор калити йўқ');
  const { isSampleTarget } = require('../tools/mark_supermarket_samples');
  assert.deepStrictEqual([isSampleTarget({ smGroupId: 'g' }), isSampleTarget({ smGroupId: 'g', smPartnerKey: k }), isSampleTarget({}), isSampleTarget({ smGroupId: 'g', smSample: true }), isSampleTarget({ smGroupId: 'g', smSample: true }, true)], [true, false, false, false, true]);
});

check('P14 0.01 % аниқлик (эга 2026-11-28): weighHoldBps / courierPayout.percentBps — янги ва эски майдонлар, чегаралар', () => {
  const ok = (o) => sm.validateSupermarketSettings(o);
  assert.ok(ok({ weighHoldBps: 1250 }).ok, 'янги bps');
  assert.ok(ok({ weighHoldBps: 0 }).ok && ok({ weighHoldBps: 5000 }).ok, 'чегара 0 / 5000');
  assert.ok(ok({ weighHoldPercent: 10 }).ok, 'эски % ҳали ўқилади');
  assert.ok(ok({ weighHoldPercent: 12, weighHoldBps: 1200 }).ok, 'иккаласи мос');
  assert.ok(ok({ weighHoldPercent: 12, weighHoldBps: 1250 }).errors.includes('WEIGH_HOLD_MISMATCH weighHoldBps'));
  assert.ok(ok({ weighHoldBps: 5001 }).errors.includes('WEIGH_HOLD_BPS_INVALID weighHoldBps'));
  assert.ok(ok({ weighHoldBps: 12.5 }).errors.includes('WEIGH_HOLD_BPS_INVALID weighHoldBps'));
  assert.ok(ok({ weighHoldBps: 1000, courierPayout: { mode: 'percent', percentBps: 1250 } }).ok);
  assert.ok(ok({ weighHoldBps: 1000, courierPayout: { mode: 'percent', percentBps: 10000 } }).ok);
  assert.ok(ok({ weighHoldBps: 1000, courierPayout: { mode: 'percent', percentBps: 10001 } }).errors.includes('COURIER_PAYOUT_PERCENT_BPS_INVALID courierPayout.percentBps'));
  assert.ok(ok({ weighHoldBps: 1000, courierPayout: { mode: 'percent', percent: 12, percentBps: 1200 } }).errors.includes('COURIER_PAYOUT_PERCENT_AMBIGUOUS courierPayout.percentBps'));
  assert.ok(ok({ weighHoldBps: 1000, courierPayout: { mode: 'fixed', fixedAmount: 1, percentBps: 5 } }).errors.includes('UNKNOWN_KEY courierPayout.percentBps'));
  // Нарх: 12.5 % ушлаш, ярмидан юқорига; чегара (миқдор) — floor(q × 1.125).
  const r = sm.priceSupermarketOrder({ items: [{ productId: 'beef', qMilli: 1500 }], products: { beef: BEEF }, feeBp: 1100, hold: { bps: 1250, rounding: 'half_up' } });
  assert.strictEqual(r.lines[0].holdExtra, 15000); // 120000 × 12.5 %
  assert.strictEqual(sm.applyWeights(r.lines, [{ productId: 'beef', actualQty: 1.688 }], { bps: 1250, rounding: 'half_up' }).code, 'ACTUAL_QTY_OVER_LIMIT');
  assert.strictEqual(sm.applyWeights(r.lines, [{ productId: 'beef', actualQty: 1.687 }], { bps: 1250, rounding: 'half_up' }).ok, true);
});

check('P15 расм мажбурий (эга 2026-12-01): юборилган расм ёки эски расм; бўш рўйхат/бўш ҳавола — йўқ', () => {
  const U = 'https://x/a.jpg';
  assert.strictEqual(sm.offerHasPhoto({ imageUrls: [U], imageUrl: U }, null), true, 'янги таклиф расм билан');
  assert.strictEqual(sm.offerHasPhoto({}, null), false, 'янги таклиф расмсиз');
  assert.strictEqual(sm.offerHasPhoto({ imageUrls: [], imageUrl: '' }, null), false, 'бўш');
  assert.strictEqual(sm.offerHasPhoto({}, { imageUrl: U }), true, 'таҳрир: расм юборилмади — эскиси қолади');
  assert.strictEqual(sm.offerHasPhoto({}, { imageUrls: [U] }), true);
  assert.strictEqual(sm.offerHasPhoto({ imageUrls: [], imageUrl: '' }, { imageUrl: U }), false, 'таҳрир: расм ўчирилди');
  assert.strictEqual(sm.offerHasPhoto({}, { imageUrl: '' }), false, 'эски расмсиз таклифни таҳрирлаш — расм керак');
  assert.strictEqual(sm.offerHasPhoto({ imageUrls: ['', U] }, null), true);
  assert.strictEqual(sm.messagesOf('PHOTO_REQUIRED').uz_Cyrl.length > 0, true, '3 тилли матн бор');
  assert.ok(sm.messagesOf('PHOTO_REQUIRED').uz_Latn && sm.messagesOf('PHOTO_REQUIRED').ru);
});

check('P16 йўналишлар (эга 2026-12-01): шакл, 3 тил, ҳар категория ≤1 йўналишда, номаълум категория; keepDepartments', () => {
  const N = { uz_Cyrl: 'А', uz_Latn: 'A', ru: 'А' };
  const cats = [{ id: 'meat' }, { id: 'dairy' }, { id: 'household' }];
  const ok = sm.validateSupermarketDepartments([
    { id: 'food', order: 0, names: N, categoryIds: ['meat', 'dairy'], icon: 'food', imageUrl: 'https://x/f.jpg' },
    { id: 'perfume', order: 1, names: N, categoryIds: [] },
  ], cats);
  assert.ok(ok.ok, JSON.stringify(ok.errors));
  const v = (list) => sm.validateSupermarketDepartments(list, cats).errors;
  assert.deepStrictEqual(v([]), ['DEPARTMENTS_EMPTY departments']);
  assert.deepStrictEqual(v(Array.from({ length: 13 }, (_, i) => ({ id: `d${i}x`, order: i, names: N, categoryIds: [] }))), ['DEPARTMENTS_TOO_MANY departments']);
  assert.ok(v([{ id: 'a1', order: 0, names: N, categoryIds: ['meat'] }, { id: 'b1', order: 1, names: N, categoryIds: ['meat'] }])
    .includes('CATEGORY_IN_TWO_DEPARTMENTS departments[1].categoryIds[0]'));
  assert.ok(v([{ id: 'a1', order: 0, names: N, categoryIds: ['ghost'] }]).includes('CATEGORY_UNKNOWN departments[0].categoryIds[0]'));
  assert.ok(v([{ id: 'a1', order: 0, names: { uz_Cyrl: 'А' }, categoryIds: [] }]).includes('NAME_MISSING departments[0].names.uz_Latn'));
  assert.ok(v([{ id: 'a1', order: 0, names: N, categoryIds: [] }, { id: 'a1', order: 1, names: N, categoryIds: [] }]).includes('DEPARTMENT_ID_DUPLICATE departments[1].id'));
  assert.ok(v([{ id: 'a1', order: 0, names: N, categoryIds: [], imageUrl: 'http://x' }]).includes('IMAGE_URL_INVALID departments[0].imageUrl'));
  assert.ok(v([{ id: 'a1', order: 0, names: N, categoryIds: [], role: 'admin' }]).includes('UNKNOWN_KEY departments[0].role'));
  assert.ok(v([{ id: 'a1', order: -1, names: N, categoryIds: [] }]).includes('ORDER_INVALID departments[0].order'));
  assert.deepStrictEqual(sm.keepDepartments({ version: 3, categories: [], departments: [1], departmentsVersion: 2 }), { departments: [1], departmentsVersion: 2 });
  assert.deepStrictEqual(sm.keepDepartments({ version: 3 }), {});
  assert.deepStrictEqual(sm.keepDepartments(null), {});
});

check('P17 таксономия расми (эга 2026-12-01): категория/гуруҳ imageUrl ихтиёрий, фақат https', () => {
  const t = clone(TAX);
  t.categories[0].imageUrl = 'https://x/cat.jpg';
  t.categories[0].groups[0].imageUrl = 'https://x/g.jpg';
  assert.ok(sm.validateSupermarketTaxonomy(t).ok, JSON.stringify(sm.validateSupermarketTaxonomy(t).errors));
  t.categories[0].groups[0].imageUrl = 'http://x/g.jpg';
  assert.ok(sm.validateSupermarketTaxonomy(t).errors.includes('IMAGE_URL_INVALID categories[0].groups[0].imageUrl'));
  t.categories[0].groups[0].imageUrl = '';
  t.categories[0].imageUrl = 5;
  assert.ok(sm.validateSupermarketTaxonomy(t).errors.includes('IMAGE_URL_INVALID categories[0].imageUrl'));
});

check('P18 гуруҳ хусусиятлари таърифи (эга 2026-12-01): шакл, турлар, select вариантлари, такрор калит', () => {
  const N = { uz_Cyrl: 'А', uz_Latn: 'A', ru: 'А' };
  const t = clone(TAX);
  const ok = [
    { key: 'cut', names: N, type: 'select', required: true, options: [{ id: 'leg', names: N }, { id: 'ribs', names: N }] },
    { key: 'fat_pct', names: N, type: 'number', unit: '%' },
    { key: 'best_before', names: N, type: 'date', required: true },
    { key: 'origin', names: N, type: 'text' },
  ];
  t.categories[0].groups[0].attrs = ok;
  assert.ok(sm.validateSupermarketTaxonomy(t).ok, JSON.stringify(sm.validateSupermarketTaxonomy(t).errors));
  const errs = (attrs) => { const x = clone(TAX); x.categories[0].groups[0].attrs = attrs; return sm.validateSupermarketTaxonomy(x).errors.join('|'); };
  assert.ok(errs([{ key: 'a1', names: N, type: 'color' }]).includes('ATTR_TYPE_INVALID'));
  assert.ok(errs([{ key: 'a1', names: N, type: 'select', options: [{ id: 'x1', names: N }] }]).includes('ATTR_OPTIONS_INVALID'), '≥2 вариант');
  assert.ok(errs([{ key: 'a1', names: N, type: 'text' }, { key: 'a1', names: N, type: 'text' }]).includes('ATTR_KEY_DUPLICATE'));
  assert.ok(errs([{ key: 'a1', names: N, type: 'text', unit: 'kg' }]).includes('ATTR_UNIT_INVALID'), 'unit фақат number');
  assert.ok(errs([{ key: 'a1', names: { uz_Cyrl: 'А' }, type: 'text' }]).includes('NAME_MISSING'));
});

check('P18b гуруҳ навлари (эга 2026-12-02): ихтиёрий; {id, names 3 тил}; такрор id, номаълум калит, кўпи 40', () => {
  const N = (s) => ({ uz_Cyrl: s, uz_Latn: s, ru: s });
  const errs = (v) => { const x = clone(TAX); x.categories[0].groups[0].varieties = v; return sm.validateSupermarketTaxonomy(x).errors.join('|'); };
  assert.strictEqual(errs(undefined), '', 'йўқ — эски ҳужжатлар');
  assert.strictEqual(errs([{ id: 'kenja', names: N('Кенжа') }, { id: 'nukus', names: N('Нукус') }]), '');
  assert.strictEqual(errs([]), '', 'бўш рўйхат');
  assert.ok(errs([{ id: 'kenja', names: N('А') }, { id: 'kenja', names: N('Б') }]).includes('VARIETY_ID_DUPLICATE'));
  assert.ok(errs([{ id: 'Kenja', names: N('А') }]).includes('VARIETY_ID_INVALID'));
  assert.ok(errs([{ id: 'kenja', names: { uz_Cyrl: 'Кенжа' } }]).includes('NAME_MISSING'));
  assert.ok(errs([{ id: 'kenja', names: N('А'), color: 'x' }]).includes('UNKNOWN_KEY'));
  assert.ok(errs('kenja').includes('VARIETIES_INVALID'));
  assert.strictEqual(errs(Array.from({ length: 40 }, (_, i) => ({ id: `v${i}x`, names: N(`Н${i}`) }))), '', '40 — чегара');
  assert.ok(errs(Array.from({ length: 41 }, (_, i) => ({ id: `v${i}x`, names: N(`Н${i}`) }))).includes('VARIETIES_INVALID'));
});

check('P19 таклиф хусусиятлари: нормаллаштириш, мажбурий, номаълум калит, нотўғри қиймат; таърифсиз гуруҳ — null', () => {
  const N = { uz_Cyrl: 'А', uz_Latn: 'A', ru: 'А' };
  const defs = [
    { key: 'cut', names: N, type: 'select', required: true, options: [{ id: 'leg', names: N }, { id: 'ribs', names: N }] },
    { key: 'fat_pct', names: N, type: 'number', unit: '%' },
    { key: 'best_before', names: N, type: 'date', required: true },
    { key: 'origin', names: N, type: 'text' },
  ];
  const r = sm.checkOfferAttrs(defs, { cut: 'leg', fat_pct: '3,2', best_before: '2026-12-31', origin: '  Хоразм ' });
  assert.deepStrictEqual(r, { ok: true, attrs: { cut: 'leg', fat_pct: 3.2, best_before: '2026-12-31', origin: 'Хоразм' }, errors: [] });
  assert.deepStrictEqual(sm.checkOfferAttrs(defs, { cut: 'leg' }).errors, ['ATTR_REQUIRED best_before']);
  assert.ok(sm.checkOfferAttrs(defs, { cut: 'neck', best_before: '2026-12-31' }).errors.includes('ATTR_VALUE_INVALID cut'));
  assert.ok(sm.checkOfferAttrs(defs, { cut: 'leg', best_before: '2026-02-30' }).errors.includes('ATTR_VALUE_INVALID best_before'), 'мавжуд бўлмаган сана');
  assert.ok(sm.checkOfferAttrs(defs, { cut: 'leg', best_before: '2026-12-31', fat_pct: -1 }).errors.includes('ATTR_VALUE_INVALID fat_pct'));
  assert.ok(sm.checkOfferAttrs(defs, { cut: 'leg', best_before: '2026-12-31', role: 'admin' }).errors.includes('ATTR_UNKNOWN role'));
  assert.deepStrictEqual(sm.checkOfferAttrs([], { any: 1 }), { ok: true, attrs: null, errors: [] }, 'таърифсиз гуруҳ');
  assert.deepStrictEqual(sm.checkOfferAttrs(undefined, undefined), { ok: true, attrs: null, errors: [] });
  // validateOffer: шакл.
  const o = { smGroupId: 'beef', smVariety: { id: 'lean', names: N }, stock: 1, smStatus: 'active', price: 1000 };
  assert.ok(sm.validateOffer({ ...o, smAttrs: { cut: 'leg' } }).ok);
  assert.ok(sm.validateOffer({ ...o, smAttrs: { cut: { x: 1 } } }).errors.includes('ATTRS_INVALID offer.smAttrs'));
});

check('P20 attrs маълумот файли: 14 гуруҳ, prod v2 таксономиясига қўйилганда текширувдан ўтади', () => {
  const { expandAttrs, planAttrs } = require('../tools/sm_apply_attrs');
  const attrs = expandAttrs(require('../tools/data/supermarket_attrs_v1.json'));
  assert.strictEqual(Object.keys(attrs).length, 14);
  const p = planAttrs(require('./fixtures/sm_taxonomy_prod_v2_2026-12-01.json'), attrs);
  assert.deepStrictEqual([p.problems, p.missing], [[], []]);
  assert.strictEqual(p.changed.length, 14);
  assert.deepStrictEqual(attrs.beef.filter((a) => a.required).map((a) => a.key), ['cut', 'bone', 'state']);
  assert.strictEqual(planAttrs({ categories: p.categories }, attrs).changed.length, 0, 'такрор — ўзгариш йўқ');
});

const passed = results.filter(Boolean).length;
console.log(`\n${passed}/${results.length} passed`);
process.exit(passed === results.length ? 0 : 1);
