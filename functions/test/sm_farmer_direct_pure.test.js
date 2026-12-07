/**
 * «Гуруч — деҳқондан тўғридан-тўғри» (эга 2026-11-29) — тоза функциялар: node test/sm_farmer_direct_pure.test.js
 */
'use strict';
const assert = require('assert');
const fd = require('../sm_farmer_direct');
const sm = require('../supermarket');

const results = [];
const check = (name, fn) => {
  try { fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) { results.push(false); console.log(`FAIL - ${name} :: ${e.message}`); }
};

const SETTINGS = { stage: 'internal', testerIds: ['998901112233'], groupIds: ['rice'], feeBps: 1000, priceGraceMin: 30, prepHours: 24 };
const CONTRACT = {
  sellerType: 'farmer', farmName: 'Олтин Шоли фермер хўжалиги', contractNo: 'AVA-001', signedAt: '2026-11-01', validUntil: '2027-10-31',
  committedKg: 5000, grownArea: 'Гурлан, Навбаҳор МФЙ', status: 'active',
  pickup: { districtId: 'gurlan', address: 'Навбаҳор МФЙ, 12-уй, омбор', lat: 41.84, lng: 60.39 },
};

// ── созламалар ──
check('созлама: тўғри шакл ўтади', () => assert.strictEqual(fd.validateFarmerSettings(SETTINGS).ok, true));
check('созлама: 10 % = 1000 bps; 50 % дан юқори — рад', () => {
  assert.strictEqual(fd.validateFarmerSettings({ ...SETTINGS, feeBps: 5001 }).ok, false);
  assert.strictEqual(fd.validateFarmerSettings({ ...SETTINGS, feeBps: 0 }).ok, true);
});
check('созлама: нотўғри stage / бўш гуруҳ / номаълум калит — рад', () => {
  assert.strictEqual(fd.validateFarmerSettings({ ...SETTINGS, stage: 'pilot' }).ok, false);
  assert.strictEqual(fd.validateFarmerSettings({ ...SETTINGS, groupIds: [] }).ok, false);
  assert.strictEqual(fd.validateFarmerSettings({ ...SETTINGS, extra: 1 }).ok, false);
});
check('созлама: ҳужжат йўқ/бузуқ → null (OFF, тахмин йўқ)', () => {
  assert.strictEqual(fd.farmerSettingsOf(null), null);
  assert.strictEqual(fd.farmerSettingsOf({ stage: 'public' }), null);
  assert.strictEqual(fd.farmerSettingsOf({ ...SETTINGS, version: 3, updatedBy: 'x' }).version, 3);
});
check('очиқлик: off — ҳеч ким; internal — admin/тестер; public — ҳамма', () => {
  assert.strictEqual(fd.farmerDirectOpen(null, { uid: '998901112233', role: 'admin' }), false);
  assert.strictEqual(fd.farmerDirectOpen({ ...SETTINGS, stage: 'off' }, { role: 'admin' }), false);
  assert.strictEqual(fd.farmerDirectOpen(SETTINGS, { uid: '998900000000', role: 'user' }), false);
  assert.strictEqual(fd.farmerDirectOpen(SETTINGS, { uid: '998901112233', role: 'user' }), true);
  assert.strictEqual(fd.farmerDirectOpen(SETTINGS, { uid: '998900000000', role: 'admin' }), true);
  assert.strictEqual(fd.farmerDirectOpen({ ...SETTINGS, stage: 'public' }, { uid: '998900000000', role: 'user' }), true);
});

// ── шартнома ──
check('шартнома: тўғри шакл ўтади', () => assert.deepStrictEqual(fd.validateContract(CONTRACT), { ok: true, errors: [] }));
check('шартнома: харита нуқтаси ШАРТ (мажбурият 2)', () => {
  const r = fd.validateContract({ ...CONTRACT, pickup: { ...CONTRACT.pickup, lat: 0, lng: 0 } });
  assert.strictEqual(r.ok, false);
  assert.ok(r.errors.some((e) => e.startsWith('PICKUP_POINT_INVALID')));
});
check('шартнома: муддат имзодан олдин / нотўғри сана / ҳажм 0 — рад', () => {
  assert.strictEqual(fd.validateContract({ ...CONTRACT, validUntil: '2026-10-01' }).ok, false);
  assert.strictEqual(fd.validateContract({ ...CONTRACT, signedAt: '2026-02-30' }).ok, false);
  assert.strictEqual(fd.validateContract({ ...CONTRACT, committedKg: 0 }).ok, false);
  assert.strictEqual(fd.validateContract({ ...CONTRACT, sellerType: 'agent' }).ok, false);
  assert.strictEqual(fd.validateContract({ ...CONTRACT, scanUrl: 'http://x' }).ok, false);
});
check('шартнома кучда: active + имзо ≤ бугун ≤ муддат (чегаралар киради)', () => {
  assert.strictEqual(fd.contractActive(CONTRACT, '2026-11-29'), true);
  assert.strictEqual(fd.contractActive(CONTRACT, '2026-11-01'), true);
  assert.strictEqual(fd.contractActive(CONTRACT, '2027-10-31'), true);
  assert.strictEqual(fd.contractActive(CONTRACT, '2027-11-01'), false);
  assert.strictEqual(fd.contractActive(CONTRACT, '2026-10-31'), false);
  assert.strictEqual(fd.contractActive({ ...CONTRACT, status: 'suspended' }, '2026-11-29'), false);
  assert.strictEqual(fd.contractActive(null, '2026-11-29'), false);
});
check('сотувчи нусхаси: рақам/скан/манзил ЙЎҚ (40-банд), contract белгиси', () => {
  const s = fd.sellerSnapshot({ ...CONTRACT, scanUrl: 'https://s/x.pdf', pickup: { ...CONTRACT.pickup, regionId: 'xorazm' } }, '2026-11-29');
  assert.deepStrictEqual(Object.keys(s).sort(), ['contract', 'contractUntil', 'districtId', 'farmName', 'grownArea', 'regionId', 'type']);
  assert.strictEqual(s.contract, true);
  assert.strictEqual(s.regionId, 'xorazm');
  assert.ok(!JSON.stringify(s).includes('AVA-001') && !JSON.stringify(s).includes('омбор'));
});

// ── таклиф қўшимчалари ──
check('қадоқлар: 1,2,3,5,10 кг ўтади; камаювчи/такрор/7 та — рад', () => {
  assert.deepStrictEqual(fd.validateOfferExtras({ smPacks: [1, 2, 3, 5, 10], smMinQty: 1, smHarvestYear: 2026 }, { stepMilli: 1000 }), []);
  assert.ok(fd.validateOfferExtras({ smPacks: [5, 3] }).length);
  assert.ok(fd.validateOfferExtras({ smPacks: [1, 1] }).length);
  assert.ok(fd.validateOfferExtras({ smPacks: [1, 2, 3, 4, 5, 6, 7] }).length);
  assert.ok(fd.validateOfferExtras({ smPacks: [1.5] }, { stepMilli: 1000 }).length, 'qtyStep каррали эмас');
  assert.ok(fd.validateOfferExtras({ smHarvestYear: 1999 }).length);
});
check('validateOffer: деҳқон майдонлари OFFER_KEYS да ва текширилади', () => {
  const base = { smGroupId: 'rice', smVariety: { id: 'lazer', names: { uz_Cyrl: 'Лазер', uz_Latn: 'Lazer', ru: 'Лазер' } }, stock: 500, smStatus: 'active', price: 18000, qtyStep: 1 };
  assert.strictEqual(sm.validateOffer({ ...base, smPacks: [1, 2, 5, 10], smMinQty: 2, smHarvestYear: 2026 }).ok, true);
  assert.strictEqual(sm.validateOffer({ ...base, smPacks: [10, 5] }).ok, false);
});

// ── нарх кафолати (мажбурият 4, 30 дақиқа) ──
const NOW = Date.UTC(2026, 10, 29, 8, 0);
const G = { current: 20000, prev: 18000, changedAtMs: NOW - 10 * 60000, nowMs: NOW, graceMin: 30 };
check('кафолат: кўрган = жорий → жорий', () => assert.deepStrictEqual(fd.resolveSeenPrice({ ...G, seen: 20000 }), { ok: true, price: 20000, honoredOld: false }));
check('кафолат: seen йўқ → жорий (эски клиент)', () => assert.strictEqual(fd.resolveSeenPrice({ ...G, seen: null }).price, 20000));
check('кафолат: нарх ошди, 10 дақиқа ичида — ЭСКИ нархда (деҳқон мажбурияти)', () => assert.deepStrictEqual(fd.resolveSeenPrice({ ...G, seen: 18000 }), { ok: true, price: 18000, honoredOld: true }));
check('кафолат: чегара — роппа-роса 30 дақиқа киради, 30 дақ + 1 мс — PRICE_CHANGED', () => {
  assert.strictEqual(fd.resolveSeenPrice({ ...G, seen: 18000, changedAtMs: NOW - 30 * 60000 }).ok, true);
  assert.strictEqual(fd.resolveSeenPrice({ ...G, seen: 18000, changedAtMs: NOW - 30 * 60000 - 1 }).code, 'PRICE_CHANGED');
});
check('кафолат: ўзбошимча паст нарх (олдинги нарх эмас) — PRICE_CHANGED', () => assert.strictEqual(fd.resolveSeenPrice({ ...G, seen: 1000 }).code, 'PRICE_CHANGED'));
check('кафолат: нарх тушди → жорий (харидор фойдасига)', () => assert.deepStrictEqual(fd.resolveSeenPrice({ ...G, current: 17000, seen: 18000 }), { ok: true, price: 17000, honoredOld: false }));

// ── буюртма режаси ──
const P = {
  r1: { smPartnerKey: 'k1', smGroupId: 'rice' }, r2: { smPartnerKey: 'k1', smGroupId: 'rice' },
  r3: { smPartnerKey: 'k2', smGroupId: 'rice' }, oil: { smPartnerKey: 'k1', smGroupId: 'sunflower_oil' }, a: { smGroupId: 'flour' },
};
const it = (...ids) => ids.map((productId) => ({ productId }));
const plan = (ids, s = SETTINGS) => { const r = fd.planFarmerOrder(it(...ids), P, s); return { farmer: r.farmer, keys: r.partnerKeys, ids: [...r.farmerIds] }; };
check('режа: деҳқон қатори йўқ — оддий буюртма', () => assert.deepStrictEqual(plan(['a', 'oil']), { farmer: false, keys: [], ids: [] }));
check('режа (эга: сават бўлинмайди): гуруч + бошқа + икки деҳқон — БИТТА буюртма, деҳқон қаторлари белгиланади', () => {
  assert.deepStrictEqual(plan(['r1', 'a', 'r3', 'r2', 'oil']), { farmer: true, keys: ['k1', 'k2'], ids: ['r1', 'r3', 'r2'] });
});
check('режа: созлама OFF (null) — деҳқон буюртмаси эмас (эски йўл)', () => assert.deepStrictEqual(plan(['r1'], null), { farmer: false, keys: [], ids: [] }));
// Эга 2026-12-07 «гуруч ҳам оддий маҳсулот»: шартнома ихтиёрий — фақат кучдаги шартномали ҳамкор қатори деҳқон қатори.
const planC = (ids, keys) => { const r = fd.planFarmerOrder(it(...ids), P, SETTINGS, new Set(keys)); return { farmer: r.farmer, keys: r.partnerKeys, ids: [...r.farmerIds] }; };
check('режа (12-07): шартномали k1 — деҳқон қатори; шартномасиз k2 гуручи — ОДДИЙ қатор', () => {
  assert.deepStrictEqual(planC(['r1', 'r3', 'a'], ['k1']), { farmer: true, keys: ['k1'], ids: ['r1'] });
});
check('режа (12-07, чегара): ҳеч кимда шартнома йўқ — гуруч ҳам оддий буюртма', () => {
  assert.deepStrictEqual(planC(['r1', 'r3'], []), { farmer: false, keys: [], ids: [] });
});
check('режа (12-07): шартнома бошқа гуруҳ қаторини деҳқон қилмайди (ёғ — оддий)', () => {
  assert.deepStrictEqual(planC(['oil', 'r2'], ['k1']), { farmer: true, keys: ['k1'], ids: ['r2'] });
});

// ── хизмат ҳақи бўлаклари (битта буюртма) ──
check('computeCharge: деҳқон қатори йўқ — эски сон шакли айнан (регрессия)', () => {
  const lines = [{ total: 18000 }, { total: 9001 }];
  assert.deepStrictEqual(sm.computeCharge(lines, 200), { goods: 27001, extras: 0, fee: 540, target: 27541 });
  const obj = sm.computeCharge(lines, { bp: 200, farmerBp: 1000 });
  assert.deepStrictEqual([obj.goods, obj.fee, obj.target], [27001, 540, 27541], 'farmer қатори йўқ — бир хил');
});
check('computeCharge: аралаш — оддий 2 %, деҳқон 10 %, ҳар бўлак алоҳида яхлитланади; олинган қатор ҳисобга кирмайди', () => {
  const lines = [{ total: 18000 }, { total: 90000, farmer: true }, { total: 36000, farmer: true }, { total: 5000, removed: true, farmer: true }];
  const c = sm.computeCharge(lines, { bp: 200, farmerBp: 1000 });
  assert.deepStrictEqual([c.goods, c.feeRegular, c.feeFarmer, c.fee, c.target], [144000, 360, 12600, 12960, 156960]);
});
check('feeSpecOfOrder: эски буюртма — сон; деҳқон қаторли — объект', () => {
  assert.strictEqual(sm.feeSpecOfOrder({ deliveryFeePercent: 2 }), 200);
  assert.deepStrictEqual(sm.feeSpecOfOrder({ deliveryFeePercent: 2, farmerFeePercent: 10 }), { bp: 200, farmerBp: 1000 });
});
check('priceSupermarketOrder: farmerIds қаторларини белгилайди ва ҳақни бўлаклаб ҳисоблайди', () => {
  const prod = (price, extra = {}) => ({ smGroupId: 'g', smStatus: 'active', price, stock: 100, qtyStep: 1, unit: 'kg', ...extra });
  const r = sm.priceSupermarketOrder({
    items: [{ productId: 'f', qMilli: 2000 }, { productId: 'r', qMilli: 5000 }],
    products: { f: prod(9000), r: prod(18000, { smPartnerKey: 'k1' }) },
    feeBp: { bp: 200, farmerBp: 1000 },
    hold: 1000,
    farmerIds: new Set(['r']),
  });
  assert.deepStrictEqual([r.lines[0].farmer, r.lines[1].farmer, r.goods, r.fee, r.hold], [undefined, true, 108000, 9360, 117360]);
});
check('энг кам миқдор: 2 кг минимум — 1 кг рад, 2 кг ўтади', () => {
  assert.deepStrictEqual(fd.minQtyProblem({ smMinQty: 2 }, 1000), { code: 'MIN_QTY', min: 2 });
  assert.strictEqual(fd.minQtyProblem({ smMinQty: 2 }, 2000), null);
  assert.strictEqual(fd.minQtyProblem({}, 1000), null);
});
check('10 % хизмат ҳақи харидорга: 5 кг × 18 000 = 90 000 + 9 000 = 99 000 (мавжуд computeCharge)', () => {
  const c = sm.computeCharge([{ total: 90000, weighed: false }], 1000);
  assert.deepStrictEqual({ goods: c.goods, fee: c.fee, target: c.target }, { goods: 90000, fee: 9000, target: 99000 });
});
check('махсус таклиф: муддат ичида — кучда, ўтган — йўқ', () => {
  assert.strictEqual(fd.specialActive({ untilMs: NOW + 1 }, NOW), true);
  assert.strictEqual(fd.specialActive({ untilMs: NOW }, NOW), false);
  assert.strictEqual(fd.specialActive(null, NOW), false);
});
check('хабарлар: янги кодлар 3 тилда', () => {
  for (const code of ['FARMER_CONTRACT_REQUIRED', 'PROFILE_INCOMPLETE', 'FARMER_DIRECT_CLOSED', 'FARMER_CONTRACT_INACTIVE', 'REGION_NOT_SERVED', 'PRICE_CHANGED', 'MIN_QTY', 'CONTRACT_INVALID', 'SELLER_NOT_FOUND']) {
    const m = sm.messagesOf(code);
    assert.ok(m.uz_Cyrl && m.uz_Latn && m.ru && m.uz_Cyrl !== sm.messagesOf('INTERNAL').uz_Cyrl, code);
  }
});

// ── оммавий оферта (эга 2026-11-29) ──
const DET = { sellerType: 'farmer', farmName: 'Олтин Шоли', grownArea: 'Гурлан, Навбаҳор', committedKg: 3000, pickup: CONTRACT.pickup };
check('оферта: маълумот тўғри — ўтади; етиштирилган жой / харита нуқтаси / номаълум калит — рад', () => {
  assert.deepStrictEqual(fd.validateOfferDetails(DET), { ok: true, errors: [] });
  assert.strictEqual(fd.validateOfferDetails({ ...DET, grownArea: '' }).ok, false);
  assert.strictEqual(fd.validateOfferDetails({ ...DET, pickup: { ...DET.pickup, lat: 0, lng: 0 } }).ok, false);
  assert.strictEqual(fd.validateOfferDetails({ ...DET, contractNo: 'X' }).ok, false);
});
check('оферта: муддатсиз шартнома (validUntil бўш) — бекор қилингунча кучда', () => {
  const c = { ...CONTRACT, validUntil: '' };
  assert.strictEqual(fd.validateContract(c).ok, true);
  assert.strictEqual(fd.contractActive(c, '2099-01-01'), true);
  assert.strictEqual(fd.contractActive({ ...c, status: 'ended' }, '2026-12-01'), false);
  assert.strictEqual(fd.contractActive({ ...c, signedAt: '2026-12-01' }, '2026-11-30'), false);
});
check('оферта матни: 3 тил, бир хил банд сони, 15 % огоҳлантириш бор; рақам детерминистик', () => {
  const n = fd.OFFER_TEXT.uz_Cyrl.length;
  assert.ok(n >= 9 && fd.OFFER_TEXT.uz_Latn.length === n && fd.OFFER_TEXT.ru.length === n);
  assert.ok(fd.OFFER_TEXT.uz_Cyrl.some((s) => s.includes('15 %')));
  assert.ok(!/[а-яё]/i.test(fd.OFFER_TEXT.uz_Latn.join(' ')), 'lotin matnda kirill harfi yöq');
  assert.strictEqual(fd.offerContractNo('e501c2ee0799e7e1'), 'OF-E501C2EE');
});

// ── топшириш муддати (мажбурият 7) ──
const ts = (ms) => ({ toMillis: () => ms });
const T0 = Date.UTC(2026, 10, 29, 6, 0);
const O = (extra) => ({ smPrepState: 'waiting', status: 'new', smPrepDeadline: ts(T0 + 24 * 3600000), ...extra });
check('муддат: эрта — ҳеч нарса; 2 соат қолди — remind (бир марта); ўтди — overdue (бир марта)', () => {
  assert.strictEqual(fd.prepAction(O(), T0), null);
  assert.strictEqual(fd.prepAction(O(), T0 + 22 * 3600000), 'remind');
  assert.strictEqual(fd.prepAction(O({ smPrepReminded: true }), T0 + 23 * 3600000), null);
  assert.strictEqual(fd.prepAction(O({ smPrepReminded: true }), T0 + 24 * 3600000 + 1), 'overdue');
  assert.strictEqual(fd.prepAction(O({ smPrepState: 'overdue' }), T0 + 30 * 3600000), null);
});
check('муддат: курьер олди (courier_picked / in_delivery) — handed; бекор — cancelled; кечиккан ҳам handed бўлади', () => {
  assert.strictEqual(fd.prepAction(O({ fulfillmentStatus: 'courier_picked' }), T0), 'handed');
  assert.strictEqual(fd.prepAction(O({ status: 'in_delivery' }), T0), 'handed');
  assert.strictEqual(fd.prepAction(O({ status: 'cancelled' }), T0), 'cancelled');
  assert.strictEqual(fd.prepAction(O({ smPrepState: 'overdue', fulfillmentStatus: 'courier_picked' }), T0 + 30 * 3600000), 'handed');
  assert.strictEqual(fd.prepAction(O({ status: 'ready' }), T0 + 24 * 3600000 + 1), 'overdue', 'ready — ҳали курьерга топширилмаган');
  assert.strictEqual(fd.prepAction({ status: 'new' }, T0), null, 'деҳқон буюртмаси эмас');
});


// ── оферта профилдан (эга 2026-11-29) ──
check('профил → оферта: ном, мақом (Оптовик → қайта сотувчи), етиштирилган жой, олиш жойи; етишмаса — missing', () => {
  const s = { companyName: 'Олтин Шоли', sellerType: 'manufacturer', address: 'Навбаҳор МФЙ, омбор', districtId: 'gurlan', lat: 41.85, lng: 60.4 };
  const r = fd.offerDetailsFromProfile(s, { nameUz: 'Гурлан тумани' }, { nameUz: 'Хоразм вилояти' });
  assert.deepStrictEqual(r.missing, []);
  assert.deepStrictEqual(r.details, { sellerType: 'farmer', farmName: 'Олтин Шоли', grownArea: 'Гурлан тумани, Хоразм вилояти', pickup: { districtId: 'gurlan', address: 'Навбаҳор МФЙ, омбор', lat: 41.85, lng: 60.4 } });
  assert.strictEqual(fd.validateOfferDetails(r.details).ok, true, 'ҳажм ихтиёрий');
  assert.strictEqual(fd.offerDetailsFromProfile({ ...s, sellerType: 'wholesaler' }, {}, {}).details.sellerType, 'reseller');
  assert.strictEqual(fd.offerDetailsFromProfile({ ...s, companyName: '', ownerName: 'Ali Valiyev' }, {}, {}).details.farmName, 'Ali Valiyev');
  assert.deepStrictEqual(fd.offerDetailsFromProfile({ companyName: 'X' }, null, null).missing.sort(), ['address', 'district', 'location', 'name']);
});

const failed = results.filter((x) => !x).length;
console.log(`\n${results.length - failed} passed, ${failed} failed`);
process.exit(failed ? 1 : 0);
