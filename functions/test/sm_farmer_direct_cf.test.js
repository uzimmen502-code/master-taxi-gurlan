/**
 * «Гуруч — деҳқондан тўғридан-тўғри» (эга 2026-11-29) — ҲАҚИҚИЙ `functions/index.js`, Firestore Emulator.
 *
 *   firebase emulators:exec --only firestore --project demo-smfarmer --config ../firebase.tests.json "node test/sm_farmer_direct_cf.test.js"
 */
'use strict';
// Эга 2026-12-01: таклифда камида 1 та расм мажбурий — тест таклифлари расм билан.
const TEST_IMG = 'https://firebasestorage.googleapis.com/v0/b/demo.appspot.com/o/wholesale_products%2Foffer.jpg?alt=media&token=t'; // ҳамкор расми фақат AVA омборидан (эга 2026-12-03)
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18311';
require('../../functions_demand/test/helpers/emulator_hooks').installEmulatorClosedTxRetry();
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-smfarmer';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index');
const admin = require('firebase-admin');
const TAX = require('../tools/data/supermarket_taxonomy_v4.json');
const moduleGate = require('../module_gate');
const { seedSmPartner } = require('./helpers/sm_partner_seed');

const db = admin.firestore();
const ADMIN = '998915000001';
const TESTER = '998912000001'; // харидор (Хоразм, Гурлан), тестер
const PLAIN = '998912000002'; // харидор, тестер ЭМАС
const FAR = '998912000003'; // харидор, Тошкент
const FARMER = '998913000001';
const FARMER2 = '998913000002'; // шартномасиз ҳамкор
const FARMER3 = '998913000003'; // ҳеч қачон шартнома тузмаган ҳамкор (эга 2026-12-07: гуруч — оддий маҳсулот)
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });
const call = (name, data, who) => fns[name].run(data, who ? ctxOf(who) : {});

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.message}`);
  }
};
async function expectCode(promise, code) {
  let caught;
  await assert.rejects(promise, (e) => {
    const got = (e.details && e.details.code) || e.message;
    assert.strictEqual(got, code, `kod ${got}: ${e.message}`);
    caught = e;
    return true;
  });
  return caught;
}
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
const get = async (path) => (await db.doc(path).get()).data();
const audits = async (kind) => (await db.collection('admin_audit').where('kind', '==', kind).get()).docs.map((d) => d.data());
const variety = (id, c, l, r) => ({ id, names: { uz_Cyrl: c, uz_Latn: l, ru: r } });
const ADDR = { districtId: 'gurlan', mahalla: 'Navoiy', street: 'Mustaqillik', house: '12', phone: '901234567', lat: 41.84, lng: 60.39 };
const ADDR_FAR = { ...ADDR, districtId: 'chilonzor', lat: 41.28, lng: 69.2 };
const order = (rid, items, extra = {}) => ({ clientRequestId: rid, items, address: ADDR, ...extra });
const tkDate = (offsetDays) => new Date(Date.now() + 5 * 3600000 + offsetDays * 86400000).toISOString().slice(0, 10);
const CONTRACT = () => ({
  sellerType: 'farmer', farmName: 'Олтин Шоли ф/х', contractNo: 'AVA-R-001', signedAt: tkDate(-10), validUntil: tkDate(300),
  committedKg: 5000, grownArea: 'Гурлан, Навбаҳор', status: 'active',
  pickup: { districtId: 'gurlan', address: 'Навбаҳор МФЙ, омбор', lat: 41.85, lng: 60.4 },
});
const SET = { stage: 'internal', testerIds: [TESTER], groupIds: ['rice'], feeBps: 1000, priceGraceMin: 30, prepHours: 24 };
const RICE = { imageUrl: TEST_IMG, smGroupId: 'rice', smVariety: variety('lazer', 'Лазер', 'Lazer', 'Лазер'), stock: 500, smStatus: 'active', price: 18000, qtyStep: 1, smPacks: [1, 2, 3, 5, 10], smMinQty: 2, smHarvestYear: 2026, description: 'Саралаган, синган дон 2 %' };

async function main() {
  await clearEmulator();
  await db.doc(`users/${ADMIN}`).set({ role: 'admin', districtId: 'gurlan' });
  await db.doc(`users/${TESTER}`).set({ role: 'user', bonusBalance: 1000000, districtId: 'gurlan', regionId: 'xorazm' });
  await db.doc(`users/${PLAIN}`).set({ role: 'user', bonusBalance: 1000000, districtId: 'gurlan' });
  await db.doc(`users/${FAR}`).set({ role: 'user', bonusBalance: 1000000, districtId: 'chilonzor' });
  await db.doc(`users/${FARMER}`).set({ role: 'user', districtId: 'gurlan', appLang: 'uz_Cyrl' });
  await db.doc(`wholesale_sellers/${FARMER}`).set({ approvalStatus: 'approved', companyName: 'Олтин Шоли' });
  await db.doc(`wholesale_sellers/${FARMER2}`).set({ approvalStatus: 'approved', companyName: 'Савдо ММ' });
  // Эга 2026-12-03: сотиш ҳуқуқи ва профиль — «AVA ҳамкори» (sm_partners); манзилсиз (профиль тўлиқ эмас ҳолатини текшириш учун).
  await seedSmPartner(db, FARMER, { companyName: 'Олтин Шоли', legalStatus: 'farm' });
  await seedSmPartner(db, FARMER2, { companyName: 'Савдо ММ', legalStatus: 'legal_entity' });
  await seedSmPartner(db, FARMER3, { companyName: 'Бозор савдо', legalStatus: 'yatt' });
  await db.doc('geo_districts/gurlan').set({ regionId: 'xorazm' });
  await db.doc('geo_districts/chilonzor').set({ regionId: 'toshkent_sh' });
  await db.doc('settings/app').set({ platformDeliveryFeePercent: 2, platformDeliveryFeeVersion: 3 });
  await db.doc('config/module_defaults').set({ enforce: true, modules: { supermarket: 'enabled' } });
  moduleGate.resetCache();
  await call('adminSetSupermarketTaxonomy', { taxonomy: TAX, expectedVersion: 0 }, ADMIN);
  // Оддий (деҳқон бўлмаган) таклиф — регрессия учун.
  await call('adminUpsertSupermarketOffer', { productId: 'flour_1kg_01', offer: { imageUrl: TEST_IMG, smGroupId: 'flour', smVariety: variety('oliy', 'Олий', 'Oliy', 'Высший'), stock: 100, smStatus: 'active', price: 9000 } }, ADMIN);

  await check('F1 созламалар: йўқ — OFF; user рад; admin v1 (аудит before/after); версия конфликти; access: admin/тестер очиқ, бошқа — ёпиқ', async () => {
    const off = await call('getSupermarketAccess', {}, TESTER);
    assert.deepStrictEqual(off.farmerDirect, { enabled: false, groupIds: [] });
    await assert.rejects(call('adminSetSmFarmerDirectSettings', { settings: SET, expectedVersion: 0 }, TESTER), (e) => e.code === 'permission-denied');
    await expectCode(call('adminSetSmFarmerDirectSettings', { settings: { ...SET, feeBps: 9000 }, expectedVersion: 0 }, ADMIN), 'SETTINGS_INVALID');
    const r = await call('adminSetSmFarmerDirectSettings', { settings: SET, expectedVersion: 0 }, ADMIN);
    assert.strictEqual(r.version, 1);
    await expectCode(call('adminSetSmFarmerDirectSettings', { settings: SET, expectedVersion: 0 }, ADMIN), 'SETTINGS_VERSION_CONFLICT');
    const a = await audits('sm_farmer_settings_set');
    assert.deepStrictEqual([a.length, a[0].before.feeBps, a[0].after.feeBps], [1, null, 1000]);
    const t = await call('getSupermarketAccess', {}, TESTER);
    assert.deepStrictEqual([t.farmerDirect.enabled, t.farmerDirect.feePercent, t.farmerDirect.priceGraceMin, t.farmerDirect.prepHours], [true, 10, 30, 24]);
    assert.strictEqual((await call('getSupermarketAccess', {}, PLAIN)).farmerDirect.enabled, false);
    assert.strictEqual((await call('getSupermarketAccess', {}, ADMIN)).farmerDirect.enabled, true);
  });

  let ricePid;
  let plainRicePid;
  await check('F2 (эга 2026-12-07) шартномасиз ҳамкор гуручни ОДДИЙ маҳсулот сифатида жойлайди (smSeller null); бошқа гуруҳга — ҳам', async () => {
    const plain = await call('partnerUpsertSupermarketOffer', { sku: 'rice-plain', offer: { ...RICE, price: 15000, smVariety: variety('kenja', 'Кенжа', 'Kenja', 'Кенжа') } }, FARMER3);
    plainRicePid = plain.productId;
    const pd = await get(`platform_products/${plainRicePid}`);
    assert.deepStrictEqual([pd.smGroupId, pd.smSeller, pd.price], ['rice', null, 15000]);
    await call('adminModerateSupermarketOffer', { productId: plainRicePid, decision: 'approve' }, ADMIN);
    assert.strictEqual((await get(`platform_products/${plainRicePid}`)).smStatus, 'active');
    const potato = await call('partnerUpsertSupermarketOffer', { sku: 'kart-1', offer: { imageUrl: TEST_IMG, smGroupId: 'potato', smVariety: variety('red', 'Қизил', 'Qizil', 'Красный'), stock: 50, smStatus: 'active', price: 6000 } }, FARMER);
    assert.ok(potato.productId.startsWith('ps_'));
    assert.strictEqual((await get(`platform_products/${potato.productId}`)).smSeller, null);
  });

  await check('F3 шартнома: user рад; нотўғри/номаълум сотувчи рад; admin v1 + тарих + аудит; таклифларга smSeller (рақам/манзилсиз)', async () => {
    await assert.rejects(call('adminUpsertSmFarmerContract', { sellerId: FARMER, contract: CONTRACT() }, TESTER), (e) => e.code === 'permission-denied');
    const bad = await expectCode(call('adminUpsertSmFarmerContract', { sellerId: FARMER, contract: { ...CONTRACT(), pickup: { ...CONTRACT().pickup, lat: 0, lng: 0 } } }, ADMIN), 'CONTRACT_INVALID');
    assert.ok(bad.details.errors.some((e) => e.startsWith('PICKUP_POINT_INVALID')));
    await expectCode(call('adminUpsertSmFarmerContract', { sellerId: '998919999999', contract: CONTRACT() }, ADMIN), 'SELLER_NOT_FOUND');
    const r = await call('adminUpsertSmFarmerContract', { sellerId: FARMER, contract: CONTRACT() }, ADMIN);
    assert.deepStrictEqual([r.version, r.offersUpdated], [1, 1]);
    const c = await get(`sm_farmer_contracts/${FARMER}`);
    assert.deepStrictEqual([c.pickup.regionId, c.obligationsVersion, c.updatedBy], ['xorazm', 'rice-v1', ADMIN]);
    assert.ok((await db.doc(`sm_farmer_contracts/${FARMER}/history/v1`).get()).exists);
    assert.strictEqual((await audits('sm_farmer_contract_set')).length, 1);
    const list = await call('adminListSmFarmerContracts', {}, ADMIN);
    assert.deepStrictEqual([list.contracts.length, list.contracts[0].active, list.sellers.length], [1, true, 3]);
  });

  await check('F4 шартномали деҳқон гуруч жойлайди; smSeller, қадоқлар, минимум, ҳосил йили; модерациядан сўнг сотувда', async () => {
    const r = await call('partnerUpsertSupermarketOffer', { sku: 'rice-1', offer: RICE }, FARMER);
    ricePid = r.productId;
    await call('adminModerateSupermarketOffer', { productId: ricePid, decision: 'approve' }, ADMIN);
    const d = await get(`platform_products/${ricePid}`);
    assert.deepStrictEqual([d.smStatus, d.smSeller.type, d.smSeller.farmName, d.smSeller.regionId, d.smSeller.contract], ['active', 'farmer', 'Олтин Шоли ф/х', 'xorazm', true]);
    assert.deepStrictEqual([d.smPacks, d.smMinQty, d.smHarvestYear], [[1, 2, 3, 5, 10], 2, 2026]);
    assert.ok(!JSON.stringify(d).includes('AVA-R-001') && !JSON.stringify(d).includes(FARMER), 'шартнома рақами/телефон оммавий ҳужжатда йўқ');
  });

  await check('F5 буюртма: тестер эмас — FARMER_DIRECT_CLOSED; минимумдан кам — MIN_QTY; бошқа вилоят — REGION_NOT_SERVED', async () => {
    await expectCode(call('placeSupermarketOrder', order('req-fd-closed1', [{ productId: ricePid, qty: 5 }]), PLAIN), 'FARMER_DIRECT_CLOSED');
    await expectCode(call('placeSupermarketOrder', order('req-fd-minqty1', [{ productId: ricePid, qty: 1 }]), TESTER), 'MIN_QTY');
    await db.doc('config/module_defaults').set({ enforce: true, modules: { supermarket: 'enabled' } });
    await expectCode(call('placeSupermarketOrder', order('req-fd-region1', [{ productId: ricePid, qty: 5 }], { address: ADDR_FAR }), TESTER), 'REGION_NOT_SERVED');
  });

  let orderId;
  await check('F6 муваффақиятли деҳқон буюртмаси: 5 кг × 18 000 = 90 000 + 10 % = 99 000 ҳамёндан; smFarmer, smPickup, топшириш муддати, тариф версияси; деҳқонга хабар (харидор PII йўқ)', async () => {
    const before = (await get(`users/${TESTER}`)).bonusBalance;
    const r = await call('placeSupermarketOrder', order('req-fd-ok-0001', [{ productId: ricePid, qty: 5, seenPrice: 18000 }]), TESTER);
    orderId = r.orderId;
    assert.deepStrictEqual([r.itemsTotal, r.deliveryFee, r.total, r.deliveryFeePercent, r.farmerFeePercent, r.farmer, r.tariffVersion], [90000, 9000, 99000, 2, 10, true, 'sm-farmer-v1']);
    assert.strictEqual((await get(`users/${TESTER}`)).bonusBalance, before - 99000);
    const o = await get(`orders/${orderId}`);
    const pk = (await get(`orders/${orderId}/private/sm_pickups`)).pickups;
    assert.deepStrictEqual([o.smFarmers[0].farmName, o.smFarmers[0].sellerType, pk[0].address, o.feeIncludesDelivery, o.farmerFeeVersion, o.feeBreakdown, o.items[0].farmer], ['Олтин Шоли ф/х', 'farmer', 'Навбаҳор МФЙ, омбор', true, 1, { regular: 0, farmer: 9000, farmerGoods: 90000 }, true]);
    const h = (o.smPrepDeadline.toMillis() - o.createdAt.toMillis()) / 3600000;
    assert.ok(h > 23.9 && h < 24.1, `муддат ${h} соат`);
    assert.strictEqual((await get(`platform_products/${ricePid}`)).stock, 495);
    const pl = await get(`orders/${orderId}/private/partner_lines`);
    assert.deepStrictEqual([pl.lines[0].sellerId, pl.lines[0].partnerPrice, pl.payoutStatus], [FARMER, 18000, 'postponed']);
    const notes = await db.collection('users').doc(FARMER).collection('notifications').get().catch(() => null);
    const inbox = notes && !notes.empty ? notes.docs.map((d) => d.data()) : [];
    if (inbox.length) assert.ok(!JSON.stringify(inbox).includes('901234567'), 'харидор телефони деҳқонга юборилмайди');
    // Такрор (idempotency).
    const again = await call('placeSupermarketOrder', order('req-fd-ok-0001', [{ productId: ricePid, qty: 5, seenPrice: 18000 }]), TESTER);
    assert.deepStrictEqual([again.duplicate, again.orderId], [true, orderId]);
    assert.strictEqual((await get(`users/${TESTER}`)).bonusBalance, before - 99000, 'икки марта ечилмади');
  });

  await check('F7 мажбурият 4: деҳқон нархни 20 000 га оширди — 30 дақ ичида эски нарх (18 000) билан; ўзбошимча нарх — PRICE_CHANGED; seenPrice йўқ — жорий', async () => {
    await call('partnerUpsertSupermarketOffer', { sku: 'rice-1', offer: { ...RICE, stock: 495, price: 20000 } }, FARMER);
    const d = await get(`platform_products/${ricePid}`);
    assert.deepStrictEqual([d.price, d.smPrevPrice, d.smStatus], [20000, 18000, 'active']);
    const r = await call('placeSupermarketOrder', order('req-fd-grace01', [{ productId: ricePid, qty: 2, seenPrice: 18000 }]), TESTER);
    assert.deepStrictEqual([r.itemsTotal, r.deliveryFee, r.total], [36000, 3600, 39600]);
    assert.deepStrictEqual((await get(`orders/${r.orderId}`)).smPriceHonored, [{ productId: ricePid, price: 18000, current: 20000 }]);
    const e = await expectCode(call('placeSupermarketOrder', order('req-fd-bogus01', [{ productId: ricePid, qty: 2, seenPrice: 1000 }]), TESTER), 'PRICE_CHANGED');
    assert.strictEqual(e.details.price, 20000);
    const cur = await call('placeSupermarketOrder', order('req-fd-curr001', [{ productId: ricePid, qty: 2 }]), TESTER);
    assert.strictEqual(cur.itemsTotal, 40000);
  });

  await check('F8 шартнома тўхтатилди — эга 2026-12-07: буюртма ОДДИЙ қатор (2 %, деҳқон шартларисиз), smSeller.contract=false, тарих v2; қайта фаол — деҳқон шартлари', async () => {
    const r = await call('adminUpsertSmFarmerContract', { sellerId: FARMER, contract: { ...CONTRACT(), status: 'suspended' } }, ADMIN);
    assert.strictEqual(r.version, 2);
    assert.strictEqual((await get(`platform_products/${ricePid}`)).smSeller.contract, false);
    const s = await call('placeSupermarketOrder', order('req-fd-susp001', [{ productId: ricePid, qty: 2 }]), TESTER);
    assert.deepStrictEqual([s.itemsTotal, s.deliveryFee, s.deliveryFeePercent, s.tariffVersion, s.farmer], [40000, 800, 2, 'sm-v1', undefined]);
    const so = await get(`orders/${s.orderId}`);
    assert.deepStrictEqual([so.smFarmers, so.smPrepState, so.farmerFeePercent, so.items[0].farmer], [undefined, undefined, undefined, undefined]);
    assert.ok((await db.doc(`sm_farmer_contracts/${FARMER}/history/v1`).get()).exists, 'эски ёзув тарихда қолди');
    await call('adminUpsertSmFarmerContract', { sellerId: FARMER, contract: CONTRACT() }, ADMIN);
    assert.strictEqual((await get(`platform_products/${ricePid}`)).smSeller.contract, true);
  });

  await check('F9 «АВА махсус таклифи»: user рад; admin қўяди (нарх, ҳажм, муддат, аудит); олиб ташлайди', async () => {
    const until = Date.now() + 7 * 86400000;
    await assert.rejects(call('adminSetSmSpecialOffer', { productId: ricePid, untilMs: until }, TESTER), (e) => e.code === 'permission-denied');
    await expectCode(call('adminSetSmSpecialOffer', { productId: ricePid, untilMs: Date.now() - 1 }, ADMIN), 'INVALID_REQUEST');
    await call('adminSetSmSpecialOffer', { productId: ricePid, untilMs: until, volume: 300, note: 'Ҳафта акцияси' }, ADMIN);
    const s = (await get(`platform_products/${ricePid}`)).smSpecial;
    assert.deepStrictEqual([s.untilMs, s.volume, s.price, s.note], [until, 300, 20000, 'Ҳафта акцияси']);
    await call('adminSetSmSpecialOffer', { productId: ricePid, untilMs: null }, ADMIN);
    assert.strictEqual((await get(`platform_products/${ricePid}`)).smSpecial, null);
    assert.strictEqual((await audits('sm_special_offer_set')).length, 2);
  });

  await check('F10 регрессия: оддий маҳсулот буюртмаси — мавжуд 2 % (settings/app), эски тариф версияси, smFarmer йўқ', async () => {
    const r = await call('placeSupermarketOrder', order('req-fd-plain01', [{ productId: 'flour_1kg_01', qty: 2 }]), PLAIN);
    assert.deepStrictEqual([r.itemsTotal, r.deliveryFee, r.deliveryFeePercent, r.tariffVersion, r.farmer], [18000, 360, 2, 'sm-v1', undefined]);
    const o = await get(`orders/${r.orderId}`);
    assert.deepStrictEqual([o.smFarmer, o.smPickup, o.feeIncludesDelivery], [undefined, undefined, undefined]);
  });

  await check('F11 админ эски экрани деҳқон қадоқларини ўчирмайди (юборилмаган қўшимча — ўзгармайди)', async () => {
    const d = await get(`platform_products/${ricePid}`);
    await call('adminUpsertSupermarketOffer', { productId: ricePid, offer: { imageUrl: TEST_IMG, smGroupId: 'rice', smVariety: d.smVariety, stock: d.stock, smStatus: 'active', price: d.price } }, ADMIN);
    const after = await get(`platform_products/${ricePid}`);
    assert.deepStrictEqual([after.smPacks, after.smMinQty, after.smHarvestYear, after.smSeller.contract], [[1, 2, 3, 5, 10], 2, 2026, true]);
  });

  await check('F12 оммавий оферта (маълумот ПРОФИЛДАН): профил тўлиқ эмас — PROFILE_INCOMPLETE; эски версия рад; тасдиқ — шартнома профил маълумоти билан (клиент юборгани эътиборсиз), acceptance.signed, тарих, аудит; энди гуруч жойлай олади', async () => {
    await db.doc(`users/${FARMER2}`).set({ role: 'user', districtId: 'gurlan' });
    await db.doc('geo_regions/xorazm').set({ nameUz: 'Хоразм вилояти' });
    await db.doc('geo_districts/gurlan').set({ regionId: 'xorazm', nameUz: 'Гурлан тумани' });
    const g = await call('partnerGetSmFarmerOffer', {}, FARMER2);
    assert.deepStrictEqual([g.offerVersion, g.contract, g.text.uz_Cyrl.length > 8, g.profile.missing.sort()], ['rice-offer-v1', null, true, ['address', 'district', 'location']]);
    const accept = (v = 'rice-offer-v1', who = FARMER2, extra = {}) => call('partnerAcceptSmFarmerOffer', { offerVersion: v, accept: true, ...extra }, who);
    await expectCode(accept(), 'PROFILE_INCOMPLETE');
    // Профиль — ҳамкор ҳужжатидан (эга 2026-12-03); деҳқон хўжалиги → «деҳқон».
    await db.doc(`sm_partners/${FARMER2}`).set({ address: 'Янгиобод МФЙ, 5-уй', districtId: 'gurlan', regionId: 'xorazm', lat: 41.83, lng: 60.38, legalStatus: 'dehqon' }, { merge: true });
    const g2 = await call('partnerGetSmFarmerOffer', {}, FARMER2);
    assert.deepStrictEqual([g2.profile.missing, g2.profile.farmName, g2.profile.sellerType, g2.profile.grownArea], [[], 'Савдо ММ', 'farmer', 'Гурлан тумани, Хоразм вилояти']);
    await expectCode(accept('rice-offer-v0'), 'OFFER_VERSION_CHANGED');
    await assert.rejects(accept('rice-offer-v1', TESTER), (e) => e.code === 'permission-denied');
    const r = await accept('rice-offer-v1', FARMER2, { details: { farmName: 'СОХТА', pickup: { districtId: 'chilonzor' } } });
    assert.ok(r.contractNo.startsWith('OF-'));
    const c = await get(`sm_farmer_contracts/${FARMER2}`);
    assert.deepStrictEqual([c.status, c.validUntil, c.pickup.regionId, c.acceptance.method, c.acceptance.offerVersion, c.acceptance.acceptedBy], ['active', '', 'xorazm', 'in_app_offer', 'rice-offer-v1', FARMER2]);
    assert.deepStrictEqual([c.farmName, c.pickup.address, c.acceptance.source, c.acceptance.signed.farmName], ['Савдо ММ', 'Янгиобод МФЙ, 5-уй', 'profile', 'Савдо ММ'], 'клиент юборган сохта маълумот ишлатилмади');
    assert.ok((await db.doc(`sm_farmer_contracts/${FARMER2}/history/v1`).get()).exists);
    assert.strictEqual((await audits('sm_farmer_offer_accepted')).length, 1);
    const again = await accept();
    assert.deepStrictEqual([again.contractNo, again.version], [r.contractNo, 2], 'рақам ўзгармайди, версия ошади');
    const up = await call('partnerUpsertSupermarketOffer', { sku: 'rice-y', offer: { ...RICE, smVariety: variety('alanga', 'Аланга', 'Alanga', 'Аланга') } }, FARMER2);
    assert.strictEqual((await get(`platform_products/${up.productId}`)).smSeller.contract, true);
    // Админ тўхтатса — ҳамкор ўзи қайта фаоллаштиролмайди.
    await call('adminUpsertSmFarmerContract', { sellerId: FARMER2, contract: { ...CONTRACT(), farmName: 'Янги Ҳаёт ф/х', status: 'suspended', validUntil: '' } }, ADMIN);
    await expectCode(accept(), 'CONTRACT_SUSPENDED');
  });

  await check('F13 топшириш муддати: smPrepState waiting; 2 соат қолса — эслатма (бир марта); ўтса — overdue + деҳқон ва админга хабар; курьер олса — handed', async () => {
    const r = await call('placeSupermarketOrder', order('req-fd-prep001', [{ productId: ricePid, qty: 2 }]), TESTER);
    const ref = db.doc(`orders/${r.orderId}`);
    assert.strictEqual((await ref.get()).data().smPrepState, 'waiting');
    const T = admin.firestore.Timestamp;
    await ref.update({ smPrepDeadline: T.fromMillis(Date.now() + 3600000) });
    await fns.smFarmerPrepWatch.run({});
    let o = (await ref.get()).data();
    assert.deepStrictEqual([o.smPrepState, o.smPrepReminded], ['waiting', true]);
    await fns.smFarmerPrepWatch.run({});
    await ref.update({ smPrepDeadline: T.fromMillis(Date.now() - 60000) });
    await fns.smFarmerPrepWatch.run({});
    o = (await ref.get()).data();
    assert.strictEqual(o.smPrepState, 'overdue');
    assert.ok(o.smPrepOverdueAt);
    await fns.smFarmerPrepWatch.run({});
    assert.strictEqual((await ref.get()).data().smPrepState, 'overdue', 'такрор — ўзгармайди');
    await ref.update({ fulfillmentStatus: 'courier_picked' });
    await fns.smFarmerPrepWatch.run({});
    o = (await ref.get()).data();
    assert.deepStrictEqual([o.smPrepState, !!o.smPrepHandedAt], ['handed', true]);
  });

  await check('F14 битта сават (эга: бўлинмайди): ун + гуруч — БИТТА буюртма; ҳақ бўлаклаб (ун 2 %, гуруч 10 %); қатор олинса — қайтим шу ставкалар билан', async () => {
    const before = (await get(`users/${TESTER}`)).bonusBalance;
    const r = await call('placeSupermarketOrder', order('req-fd-mix0001', [{ productId: 'flour_1kg_01', qty: 1 }, { productId: ricePid, qty: 2, seenPrice: 20000 }]), TESTER);
    // ун 9 000 → 2 % = 180; гуруч 2 × 20 000 = 40 000 → 10 % = 4 000; жами 49 000 + 4 180 = 53 180.
    assert.deepStrictEqual([r.itemsTotal, r.deliveryFee, r.total, r.feeBreakdown], [49000, 4180, 53180, { regular: 180, farmer: 4000, farmerGoods: 40000 }]);
    assert.strictEqual((await get(`users/${TESTER}`)).bonusBalance, before - 53180);
    const o = await get(`orders/${r.orderId}`);
    // Олиш нуқталари — private/sm_pickups (эга 2026-12-03: харидор кўрмасин); буюртмада сони.
    assert.deepStrictEqual([o.items.map((l) => l.farmer === true), o.deliveryFeePercent, o.farmerFeePercent, o.smFarmers.length, o.smPickupCount, o.smPickups],
      [[false, true], 2, 10, 1, 1, undefined]);
    assert.deepStrictEqual(o.smFarmers[0].productIds, [ricePid]);
    await call('adminRemoveSupermarketLine', { orderId: r.orderId, productId: 'flour_1kg_01', reason: 'Тугаган' }, ADMIN);
    // Қолди: гуруч 40 000 + 10 % = 44 000 → қайтим 9 180.
    assert.strictEqual((await get(`users/${TESTER}`)).bonusBalance, before - 44000);
  });

  await check('F15 (эга 2026-12-07) шартномасиз гуруч — оддий маҳсулот: тестер бўлмаган харидор ҳам олади (FARMER_DIRECT_CLOSED эмас), 2 %, sm-v1, деҳқон майдонларисиз', async () => {
    const before = (await get(`users/${PLAIN}`)).bonusBalance;
    const r = await call('placeSupermarketOrder', order('req-fd-plainrice1', [{ productId: plainRicePid, qty: 2, seenPrice: 15000 }]), PLAIN);
    // 2 × 15 000 = 30 000 → 2 % = 600.
    assert.deepStrictEqual([r.itemsTotal, r.deliveryFee, r.total, r.deliveryFeePercent, r.tariffVersion, r.farmer], [30000, 600, 30600, 2, 'sm-v1', undefined]);
    assert.strictEqual((await get(`users/${PLAIN}`)).bonusBalance, before - 30600);
    const o = await get(`orders/${r.orderId}`);
    assert.deepStrictEqual([o.smFarmers, o.smPrepState, o.farmerFeePercent, o.feeBreakdown, o.items[0].farmer], [undefined, undefined, undefined, undefined, undefined]);
    const pl = await get(`orders/${r.orderId}/private/partner_lines`);
    assert.strictEqual(pl.lines[0].sellerId, FARMER3, 'ҳамкор бўлаги — оддий ҳамкор йўли');
    // Энг кам миқдор ҳамма ҳамкорга (эга 2026-12-03) — оддий гуручда ҳам.
    await expectCode(call('placeSupermarketOrder', order('req-fd-plainrice2', [{ productId: plainRicePid, qty: 1 }]), PLAIN), 'MIN_QTY');
  });

  await check('F16 (эга 2026-12-07) битта сават: шартномали деҳқон гуручи (10 %) + шартномасиз гуруч (2 %) — деҳқон шартлари фақат шартномалига', async () => {
    const r = await call('placeSupermarketOrder', order('req-fd-mixrice01', [{ productId: ricePid, qty: 2, seenPrice: 20000 }, { productId: plainRicePid, qty: 2, seenPrice: 15000 }]), TESTER);
    // деҳқон 40 000 → 10 % = 4 000; оддий гуруч 30 000 → 2 % = 600.
    assert.deepStrictEqual([r.itemsTotal, r.deliveryFee, r.feeBreakdown, r.tariffVersion], [70000, 4600, { regular: 600, farmer: 4000, farmerGoods: 40000 }, 'sm-farmer-v1']);
    const o = await get(`orders/${r.orderId}`);
    assert.deepStrictEqual([o.items.map((l) => l.farmer === true), o.smFarmers.length, o.smFarmers[0].farmName, o.smFarmers[0].productIds], [[true, false], 1, 'Олтин Шоли ф/х', [ricePid]]);
  });

  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
