/**
 * «AVA ҳамкори» (эга 2026-12-03) — callable'лар, ҲАҚИҚИЙ `functions/index.js`, Firestore Emulator.
 *
 *   firebase emulators:exec --only firestore --project demo-sm-partners "node test/sm_partners_cf.test.js"
 */
'use strict';
const TEST_IMG = 'https://firebasestorage.googleapis.com/v0/b/demo.appspot.com/o/wholesale_products%2Foffer.jpg?alt=media&token=t'; // ҳамкор расми фақат AVA омборидан (эга 2026-12-03)
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18451';
require('../../functions_demand/test/helpers/emulator_hooks').installEmulatorClosedTxRetry();
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-sm-partners';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index');
const admin = require('firebase-admin');
const TAX = require('../tools/data/supermarket_taxonomy_v1.json');
const moduleGate = require('../module_gate');
const { PARTNER_OFFER_VERSION } = require('../sm_partners');

const db = admin.firestore();
const ADMIN = '998915000001';
const BUYER = '998912000001'; // Хоразм, Гурлан
const FAR = '998912000003'; // Тошкент
const P1 = '998913000001'; // эски тасдиқланган Улгуржи сотувчиси
const P2 = '998913000002'; // янги фойдаланувчи
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });
const call = (name, data, who) => fns[name].run(data, who ? ctxOf(who) : {});

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.message}`);
  }
};
async function expectCode(promise, code) {
  await assert.rejects(promise, (e) => {
    const got = (e.details && e.details.code) || e.message;
    assert.strictEqual(got, code, `kod ${got}: ${e.message}`);
    return true;
  });
}
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
const get = async (path) => (await db.doc(path).get()).data();
const audits = async (kind) => (await db.collection('admin_audit').where('kind', '==', kind).get()).docs.map((d) => d.data());
const variety = (id, c) => ({ id, names: { uz_Cyrl: c, uz_Latn: c, ru: c } });
const ADDR = { districtId: 'gurlan', mahalla: 'Navoiy', street: 'Mustaqillik', house: '12', phone: '901234567', lat: 41.84, lng: 60.39 };
const ADDR_FAR = { ...ADDR, districtId: 'chilonzor', lat: 41.28, lng: 69.2 };
const order = (rid, items, address = ADDR) => ({ clientRequestId: rid, items, address });
const REG = (x = {}) => ({
  legalStatus: 'farm', stir: '305123456', companyName: 'Олтин Шоли ф/х', ownerName: 'Алиев Вали', regionId: 'xorazm', districtId: 'gurlan',
  address: 'Навбаҳор МФЙ, 5-уй', lat: 41.84, lng: 60.39, directions: ['food'], ...x,
});
const register = (who, reg = REG(), v = PARTNER_OFFER_VERSION) => call('partnerRegisterSupermarket', { registration: reg, offerVersion: v, accept: true }, who);
const OFFER = (groupId, price = 6000) => ({ imageUrl: TEST_IMG, smGroupId: groupId, smVariety: variety('v1', 'Нав'), stock: 50, smStatus: 'active', price });

async function main() {
  await clearEmulator();
  await db.doc(`users/${ADMIN}`).set({ role: 'admin', districtId: 'gurlan' });
  await db.doc(`users/${BUYER}`).set({ role: 'user', bonusBalance: 1000000, districtId: 'gurlan' });
  await db.doc(`users/${FAR}`).set({ role: 'user', bonusBalance: 1000000, districtId: 'chilonzor' });
  await db.doc(`users/${P1}`).set({ role: 'user', districtId: 'gurlan' });
  await db.doc(`users/${P2}`).set({ role: 'user', districtId: 'gurlan' });
  await db.doc(`wholesale_sellers/${P1}`).set({ approvalStatus: 'approved', companyName: 'Ферма ММ', ownerName: 'Вали', districtId: 'gurlan', regionId: 'xorazm', address: 'Эски манзил 1', lat: 41.8, lng: 60.3, sellerType: 'yatt' });
  await db.doc('geo_districts/gurlan').set({ regionId: 'xorazm', nameUz: 'Гурлан тумани' });
  await db.doc('geo_regions/xorazm').set({ nameUz: 'Хоразм вилояти' });
  await db.doc('geo_districts/chilonzor').set({ regionId: 'toshkent_sh' });
  await db.doc('settings/app').set({ platformDeliveryFeePercent: 2, platformDeliveryFeeVersion: 3 });
  await db.doc('config/module_defaults').set({ enforce: true, modules: { supermarket: 'enabled' } });
  moduleGate.resetCache();
  await call('adminSetSupermarketTaxonomy', { taxonomy: TAX, expectedVersion: 0 }, ADMIN);
  // Йўналишлар (тест учун тўғридан-тўғри): озиқ-овқат — қолганлари, маиший — household.
  const cats = TAX.categories.map((c) => c.id);
  await db.doc('taxonomy/supermarket').update({
    departments: [
      { id: 'food', order: 1, names: { uz_Cyrl: 'Озиқ-овқат', uz_Latn: 'Oziq-ovqat', ru: 'Продукты' }, categoryIds: cats.filter((c) => c !== 'household') },
      { id: 'household_chem', order: 2, names: { uz_Cyrl: 'Тозалаш', uz_Latn: 'Tozalaş', ru: 'Чистящие' }, categoryIds: ['household'] },
    ],
  });
  // «Намуна»лар (эски AVA маҳсулотлари): картошка ва гуруч.
  for (const [id, g] of [['smp_potato', 'potato'], ['smp_rice', 'rice'], ['smp_flour', 'flour']]) {
    await call('adminUpsertSupermarketOffer', { productId: id, offer: OFFER(g, 5000) }, ADMIN);
  }
  await call('adminSetSupermarketSample', { productIds: ['smp_potato', 'smp_rice', 'smp_flour'], sample: true }, ADMIN);

  await check('R1 рўйхатдан ўтиш саҳифаси: ҳамкор эмас — none, оферта 3 тилда, Улгуржи профилидан олдиндан тўлдириш (мақомсиз), супермаркет очиқ', async () => {
    const g = await call('partnerGetSmRegistration', {}, P1);
    assert.deepStrictEqual([g.state, g.partner, g.offerVersion, g.supermarketOpen], ['none', null, PARTNER_OFFER_VERSION, true]);
    assert.strictEqual(g.text.ru.length, g.text.uz_Cyrl.length);
    assert.deepStrictEqual([g.prefill.companyName, g.prefill.districtId, g.prefill.lat, 'legalStatus' in g.prefill], ['Ферма ММ', 'gurlan', 41.8, false]);
    assert.strictEqual((await call('getSupermarketAccess', {}, P1)).partnerState, 'none');
  });

  await check('R2 эски тасдиқланган Улгуржи сотувчиси рўйхатдан ўтмагунча сота олмайди (эга: мақом янгидан, оферта)', async () => {
    await expectCode(call('partnerUpsertSupermarketOffer', { sku: 'k-1', offer: OFFER('potato') }, P1), 'PARTNER_NOT_APPROVED');
    await expectCode(call('partnerListSupermarketOffers', {}, P1), 'PARTNER_NOT_APPROVED');
  });

  await check('R3 «Ҳамкор бўлиш»: эски оферта — рад; жой йўқ / туман-вилоят мос эмас — REGISTRATION_INVALID; тўғри — ДАРҲОЛ фаол, тарих, аудит', async () => {
    await expectCode(register(P2, REG(), 'partner-offer-v0'), 'OFFER_VERSION_CHANGED');
    await expectCode(call('partnerRegisterSupermarket', { registration: REG(), offerVersion: PARTNER_OFFER_VERSION }, P2), 'OFFER_VERSION_CHANGED');
    await expectCode(register(P2, REG({ lat: null, lng: null })), 'REGISTRATION_INVALID');
    await expectCode(register(P2, REG({ regionId: 'toshkent_sh' })), 'REGISTRATION_INVALID');
    await expectCode(register(P2, REG({ directions: ['perfume'] })), 'REGISTRATION_INVALID');
    await assert.rejects(register(null), (e) => e.code === 'unauthenticated');
    const r = await register(P2);
    assert.deepStrictEqual([r.state, r.partnerId, r.version], ['active', P2, 1]);
    const d = await get(`sm_partners/${P2}`);
    assert.deepStrictEqual([d.status, d.legalStatus, d.phone, d.regionId, d.acceptance.offerVersion, d.acceptance.method], ['active', 'farm', P2, 'xorazm', PARTNER_OFFER_VERSION, 'in_app_offer']);
    assert.ok((await db.doc(`sm_partners/${P2}/history/v1`).get()).exists);
    assert.strictEqual((await audits('sm_partner_registered')).length, 1);
    assert.strictEqual((await call('getSupermarketAccess', {}, P2)).partnerState, 'active');
    const again = await register(P2, REG({ directions: ['food', 'household_chem'] }));
    assert.strictEqual(again.version, 2, 'қайта юбориш — янгиланади, иккинчи ҳамкор яратилмайди');
    assert.strictEqual((await db.collection('sm_partners').get()).size, 1);
  });

  let pidP2;
  await check('R4 ҳамкор таклифи: вилоят ҳамкордан ёзилади; танланмаган йўналиш — DIRECTION_NOT_SELECTED', async () => {
    await register(P1, REG({ legalStatus: 'yatt', companyName: 'Ферма ММ', directions: ['food'] }));
    await expectCode(call('partnerUpsertSupermarketOffer', { sku: 'soap-1', offer: OFFER('soap') }, P1), 'DIRECTION_NOT_SELECTED');
    const r = await call('partnerUpsertSupermarketOffer', { sku: 'kart-1', offer: OFFER('potato') }, P2);
    pidP2 = r.productId;
    const d = await get(`platform_products/${pidP2}`);
    assert.deepStrictEqual([d.smRegionId, d.smModeration, d.smStatus], ['xorazm', 'pending', 'hidden']);
  });

  await check('R4b оферта бир марта (эга 2026-12-08): эски версияни қабул қилган ҳамкор тўсилмайди — сотади, хабар белгиси; маълумот янгиласа версия сақланади; жорийни ихтиёрий қабул қилса — янгиланади', async () => {
    const accOld = { method: 'in_app_offer', offerVersion: 'partner-offer-v0', acceptedBy: P1, acceptedAtMs: 1 };
    await db.doc(`sm_partners/${P1}`).update({ acceptance: accOld });
    const acc = await call('getSupermarketAccess', {}, P1);
    assert.deepStrictEqual([acc.partnerState, acc.newerOfferAvailable], ['active', true]);
    const g = await call('partnerGetSmRegistration', {}, P1);
    assert.deepStrictEqual([g.state, g.offerAcceptedVersion, g.newerOfferAvailable, g.partner.offerAcceptedVersion, g.partner.newerOfferAvailable], ['active', 'partner-offer-v0', true, 'partner-offer-v0', true]);
    const o = await call('partnerUpsertSupermarketOffer', { sku: 'once-1', offer: OFFER('potato') }, P1);
    assert.ok(o.ok && o.productId, 'эски версия билан ҳам сотади');
    // Маълумотни янгилаш — қайта қабулсиз (accept/offerVersion юборилмаган ёки эски) — версия v0 сақланади.
    const r1 = await call('partnerRegisterSupermarket', { registration: REG({ legalStatus: 'yatt', companyName: 'Ферма ММ 2' }) }, P1);
    assert.deepStrictEqual([r1.state, r1.offerAcceptedVersion, r1.newerOfferAvailable], ['active', 'partner-offer-v0', true]);
    const r2 = await register(P1, REG({ legalStatus: 'yatt', companyName: 'Ферма ММ 2' }), 'partner-offer-v0');
    assert.strictEqual(r2.offerAcceptedVersion, 'partner-offer-v0');
    assert.deepStrictEqual((await get(`sm_partners/${P1}`)).acceptance, accOld, 'қабул ёзуви ўзгармади');
    // Жорий версияни ўзи қабул қилса — янгиланади, хабар йўқолади.
    const r3 = await register(P1, REG({ legalStatus: 'yatt', companyName: 'Ферма ММ' }));
    assert.deepStrictEqual([r3.offerAcceptedVersion, r3.newerOfferAvailable], [PARTNER_OFFER_VERSION, false]);
    assert.strictEqual((await call('getSupermarketAccess', {}, P1)).newerOfferAvailable, false);
    // Қабул ёзуви умуман йўқ ҳамкор — тўсилади (янги сотувчи каби).
    await db.doc(`sm_partners/${P1}`).update({ acceptance: admin.firestore.FieldValue.delete() });
    assert.strictEqual((await call('getSupermarketAccess', {}, P1)).partnerState, 'offer_update');
    await expectCode(call('partnerUpsertSupermarketOffer', { sku: 'once-2', offer: OFFER('potato') }, P1), 'PARTNER_NOT_APPROVED');
    await expectCode(call('partnerRegisterSupermarket', { registration: REG({ legalStatus: 'yatt', companyName: 'Ферма ММ' }) }, P1), 'OFFER_VERSION_CHANGED');
    await register(P1, REG({ legalStatus: 'yatt', companyName: 'Ферма ММ', directions: ['food'] }));
    await call('partnerDeleteSupermarketOffer', { sku: 'once-1' }, P1);
  });

  await check('R5 «Намуна»: ҳақиқий маҳсулот сотувга чиққанда — битта намуна кетади (аввал шу гуруҳдан), бир таклиф учун бир марта; тугагач — хато йўқ', async () => {
    await call('adminModerateSupermarketOffer', { productId: pidP2, decision: 'approve' }, ADMIN);
    let d = await get(`platform_products/${pidP2}`);
    assert.deepStrictEqual([d.smStatus, d.smSampleRetireDone, d.smRetiredSampleId], ['active', true, 'smp_potato']);
    assert.deepStrictEqual([(await get('platform_products/smp_potato')).smStatus, (await get('platform_products/smp_rice')).smStatus], ['hidden', 'active']);
    // Қайта сақлаш (нарх) — яна намуна кетмайди.
    await call('adminSetSupermarketPartnerAutoApprove', { enabled: true }, ADMIN);
    await call('partnerUpsertSupermarketOffer', { sku: 'kart-1', offer: OFFER('potato', 6100) }, P2);
    assert.strictEqual((await get('platform_products/smp_rice')).smStatus, 'active');
    // Бошқа гуруҳ (шу гуруҳда намуна йўқ) — исталган намуна.
    const r2 = await call('partnerUpsertSupermarketOffer', { sku: 'piyoz-1', offer: OFFER('onion') }, P2);
    d = await get(`platform_products/${r2.productId}`);
    assert.ok(['smp_rice', 'smp_flour'].includes(d.smRetiredSampleId));
    const r3 = await call('partnerUpsertSupermarketOffer', { sku: 'sabzi-1', offer: OFFER('carrot') }, P2);
    assert.ok(['smp_rice', 'smp_flour'].includes((await get(`platform_products/${r3.productId}`)).smRetiredSampleId));
    const r4 = await call('partnerUpsertSupermarketOffer', { sku: 'pomidor-1', offer: OFFER('tomato') }, P2);
    d = await get(`platform_products/${r4.productId}`);
    assert.deepStrictEqual([d.smStatus, d.smRetiredSampleId], ['active', null], 'намуна қолмади — таклиф барибир чиқади');
    const left = (await db.collection('platform_products').where('smSample', '==', true).where('smStatus', '==', 'active').get()).size;
    assert.strictEqual(left, 0);
    assert.strictEqual((await audits('supermarket_sample_retired')).length, 3);
    await call('adminSetSupermarketPartnerAutoApprove', { enabled: false }, ADMIN);
  });

  await check('R6 вилоят бўйича: бошқа вилоят харидори — OFFER_REGION_MISMATCH; шу вилоят — буюртма, ставка муҳри partner_lines да', async () => {
    await expectCode(call('placeSupermarketOrder', order('req-sp-far001', [{ productId: pidP2, qty: 1 }], ADDR_FAR), FAR), 'OFFER_REGION_MISMATCH');
    await expectCode(call('adminSetSmCommissionRates', { expectedVersion: 0, rates: { defaultBps: 1000, departments: { food: 800 }, categories: {}, groups: { potato: 10.5 }, partners: {} } }, ADMIN), 'RATES_INVALID');
    await assert.rejects(call('adminSetSmCommissionRates', { expectedVersion: 0, rates: { defaultBps: 1000, departments: {}, categories: {}, groups: {}, partners: {} } }, BUYER), (e) => e.code === 'permission-denied');
    const s = await call('adminSetSmCommissionRates', { expectedVersion: 0, rates: { defaultBps: 1000, departments: { food: 800 }, categories: {}, groups: {}, partners: { [P2]: 500 } } }, ADMIN);
    assert.strictEqual(s.version, 1);
    await expectCode(call('adminSetSmCommissionRates', { expectedVersion: 0, rates: { defaultBps: 900, departments: {}, categories: {}, groups: {}, partners: {} } }, ADMIN), 'SETTINGS_VERSION_CONFLICT');
    assert.ok((await db.doc('sm_commission_history/v1').get()).exists);
    assert.strictEqual((await audits('sm_commission_set')).length, 1);
    const o = await call('placeSupermarketOrder', order('req-sp-ok0001', [{ productId: pidP2, qty: 2 }]), BUYER);
    const pl = await get(`orders/${o.orderId}/private/partner_lines`);
    assert.deepStrictEqual([pl.commissionVersion, pl.lines[0].sellerId, pl.lines[0].commissionBps, pl.lines[0].commissionLevel], [1, P2, 500, 'partner']);
    const od = await get(`orders/${o.orderId}`);
    assert.strictEqual(JSON.stringify(od).includes('commission'), false, 'ички ставка мижоз буюртмасида йўқ (14-банд)');
    // Ставка ўзгарса — эски буюртма ўзгармайди.
    await call('adminSetSmCommissionRates', { expectedVersion: 1, rates: { defaultBps: 1000, departments: { food: 800 }, categories: {}, groups: {}, partners: {} } }, ADMIN);
    assert.strictEqual((await get(`orders/${o.orderId}/private/partner_lines`)).lines[0].commissionBps, 500);
    const o2 = await call('placeSupermarketOrder', order('req-sp-ok0002', [{ productId: pidP2, qty: 1 }]), BUYER);
    const pl2 = await get(`orders/${o2.orderId}/private/partner_lines`);
    assert.deepStrictEqual([pl2.commissionVersion, pl2.lines[0].commissionBps, pl2.lines[0].commissionLevel], [2, 800, 'department']);
  });

  await check('R7 ҳамкорга кўриниш: ставкалари (фақат ўзиники), ҳолат; админ рўйхати ва сонлари; оддий фойдаланувчига — рад', async () => {
    const g = await call('partnerGetSmRegistration', {}, P2);
    assert.deepStrictEqual([g.state, g.partner.companyName, g.rates.partnerBps, g.rates.departments.food], ['active', 'Олтин Шоли ф/х', null, 800]);
    const l = await call('adminListSmPartners', {}, ADMIN);
    assert.deepStrictEqual([l.counts.total, l.counts.active, l.counts.suspended], [2, 2, 0]);
    // Номлар (эга 2026-12-03): ички id эмас.
    const p2 = l.partners.find((x) => x.partnerId === P2);
    assert.deepStrictEqual([p2.districtName, p2.regionName, p2.directionNames], ['Гурлан тумани', 'Хоразм вилояти', ['Озиқ-овқат', 'Тозалаш']]);
    await assert.rejects(call('adminListSmPartners', {}, P2), (e) => e.code === 'permission-denied');
    const c = await call('adminGetSmCommission', {}, ADMIN);
    assert.deepStrictEqual([c.rates.version, c.departments.length, c.partners.length > 0], [2, 2, true]);
  });

  await check('R8 тўхтатиш: сабабсиз — рад; тўхтатилса таклифлар яширилади, ҳамкор сота олмайди ва ўзини қайта ёқолмайди; фаоллаштириш тиклайди', async () => {
    await expectCode(call('adminSetSmPartnerStatus', { partnerId: P2, status: 'suspended', reason: '' }, ADMIN), 'REASON_REQUIRED');
    const s = await call('adminSetSmPartnerStatus', { partnerId: P2, status: 'suspended', reason: 'Сифат шикояти' }, ADMIN);
    assert.strictEqual(s.changed, true);
    assert.deepStrictEqual([(await get(`platform_products/${pidP2}`)).smStatus, (await get(`platform_products/${pidP2}`)).smPartnerSuspended], ['hidden', true]);
    await expectCode(call('partnerUpsertSupermarketOffer', { sku: 'kart-1', offer: OFFER('potato') }, P2), 'PARTNER_SUSPENDED');
    await expectCode(register(P2), 'PARTNER_SUSPENDED');
    assert.strictEqual((await call('getSupermarketAccess', {}, P2)).partnerState, 'suspended');
    assert.strictEqual((await call('adminSetSmPartnerStatus', { partnerId: P2, status: 'suspended', reason: 'Яна' }, ADMIN)).changed, false, 'такрор — noop');
    await call('adminSetSmPartnerStatus', { partnerId: P2, status: 'active' }, ADMIN);
    assert.strictEqual((await get(`platform_products/${pidP2}`)).smStatus, 'active');
    assert.strictEqual((await audits('sm_partner_status_set')).length, 2);
  });

  // ── 2-босқич (эга 2026-12-03, вариант «а»): ҳамкор бўлаклари, олиш нуқталари, «Тайёр» → АВТО «Тайёр» ──
  let ordId;
  let ordWeighId;
  await check('R9 буюртма: ҳар ҳамкорга бўлак, курьерга ҳар ҳамкорнинг олиш нуқтаси (харитадан), ҳамкорларга хабар; ички маълумот оммавий ҳужжатда йўқ', async () => {
    await call('adminSetSupermarketPartnerAutoApprove', { enabled: true }, ADMIN);
    const a = await call('partnerUpsertSupermarketOffer', { sku: 'un-1', offer: OFFER('flour', 9000) }, P1);
    const b = await call('partnerUpsertSupermarketOffer', { sku: 'guruch-1', offer: OFFER('rice', 18000) }, P2);
    const o = await call('placeSupermarketOrder', order('req-sp-parts01', [{ productId: a.productId, qty: 2 }, { productId: b.productId, qty: 1 }]), BUYER);
    ordId = o.orderId;
    const od = await get(`orders/${ordId}`);
    assert.deepStrictEqual([od.status, od.smParts.length, od.smPartsReady, od.smPartnerKeys.length], ['new', 2, 0, 2]);
    // Эга 2026-12-03: олиш нуқталари харидорга кўринмасин — private/sm_pickups; буюртмада фақат сони ва ~1 км нуқта.
    const pk = (await get(`orders/${ordId}/private/sm_pickups`)).pickups;
    assert.deepStrictEqual(pk.map((p) => [p.label, p.address, p.itemsCount]).sort(), [['Олтин Шоли ф/х', 'Навбаҳор МФЙ, 5-уй', 1], ['Ферма ММ', 'Навбаҳор МФЙ, 5-уй', 1]].sort());
    assert.deepStrictEqual([od.smPickups, od.smPickupCount, od.smOriginApprox], [undefined, 2, { lat: 41.84, lng: 60.39 }]);
    assert.strictEqual(JSON.stringify(od.smParts).includes(P1) || JSON.stringify(pk).includes(P1), false, 'ҳамкор телефони йўқ');
    assert.strictEqual(JSON.stringify(od).includes('Навбаҳор МФЙ'), false, 'ҳамкор манзили харидор ўқийдиган ҳужжатда йўқ');
    const news = (await db.collection('admin_news').where('source', '==', 'sm_partner_order').where('orderId', '==', ordId).get()).docs.map((d) => d.data().targetUserId).sort();
    assert.deepStrictEqual(news, [P1, P2].sort());
    // Тортиладиган маҳсулот (картошка) — авто «Тайёр» кутмайди (R11).
    const w = await call('placeSupermarketOrder', order('req-sp-parts02', [{ productId: pidP2, qty: 1 }]), BUYER);
    ordWeighId = w.orderId;
    await call('adminSetSupermarketPartnerAutoApprove', { enabled: false }, ADMIN);
  });

  await check('R10 ҳамкор рўйхати: фақат ўз қаторлари, харидор маълумоти йўқ; «Тайёр»: биринчиси → accepted, иккинчиси → АВТО ready; такрор — ўзгармайди; бегона — рад', async () => {
    const l1 = await call('partnerListSupermarketOrders', {}, P1);
    const v = l1.orders.find((x) => x.orderId === ordId);
    assert.deepStrictEqual([v.lines.length, v.lines[0].name.length > 0, v.ready, v.partsTotal, l1.pending >= 1], [1, true, false, 2, true]);
    assert.strictEqual(JSON.stringify(l1).includes(BUYER) || JSON.stringify(l1).includes('Mustaqillik'), false, '40-банд');
    await assert.rejects(call('partnerMarkSupermarketPartReady', { orderId: ordId }, BUYER), (e) => e.code === 'permission-denied');
    const r1 = await call('partnerMarkSupermarketPartReady', { orderId: ordId }, P1);
    assert.deepStrictEqual([r1.status, r1.readyCount, r1.autoReady], ['accepted', 1, false]);
    assert.strictEqual((await get(`orders/${ordId}`)).fulfillmentStatus, 'confirmed', 'мавжуд ҳолат патчи');
    const again = await call('partnerMarkSupermarketPartReady', { orderId: ordId }, P1);
    assert.strictEqual(again.already, true);
    const r2 = await call('partnerMarkSupermarketPartReady', { orderId: ordId }, P2);
    assert.deepStrictEqual([r2.status, r2.readyCount, r2.autoReady], ['ready', 2, true]);
    const od = await get(`orders/${ordId}`);
    assert.deepStrictEqual([od.status, od.smAutoReady, od.smParts.every((p) => p.ready === true)], ['ready', true, true]);
    assert.strictEqual((await audits('sm_partner_part_ready')).length, 2);
    await expectCode(call('partnerMarkSupermarketPartReady', { orderId: 'nope_order_1' }, P1), 'ORDER_NOT_FOUND');
  });

  await check('R11 тортиладиган (эга 2026-12-03 «авто чиқсин»): вазнсиз — WEIGHTS_REQUIRED; чегарадан ортиқ/бегона — рад; вазн билан — ҳисоб, фарқ ҳамёнга, АВТО ready; бекор қилинган — рад', async () => {
    await expectCode(call('partnerMarkSupermarketPartReady', { orderId: ordWeighId }, P2), 'WEIGHTS_REQUIRED');
    const v = (await call('partnerListSupermarketOrders', {}, P2)).orders.find((x) => x.orderId === ordWeighId);
    assert.deepStrictEqual([v.lines[0].weighed, v.lines[0].qty, v.lines[0].maxQty > v.lines[0].qty], [true, 1, true], 'ҳамкорга энг кўп вазн кўринади');
    await expectCode(call('partnerMarkSupermarketPartReady', { orderId: ordWeighId, weights: [{ productId: pidP2, actualQty: 5 }] }, P2), 'ACTUAL_QTY_OVER_LIMIT');
    await expectCode(call('partnerMarkSupermarketPartReady', { orderId: ordWeighId, weights: [{ productId: 'smp_rice', actualQty: 1 }] }, P2), 'OFFER_NOT_OWNED');
    const before = (await get(`orders/${ordWeighId}`)).balanceApplied;
    const r = await call('partnerMarkSupermarketPartReady', { orderId: ordWeighId, weights: [{ productId: pidP2, actualQty: 0.8 }] }, P2);
    assert.deepStrictEqual([r.status, r.autoReady, r.weighRefund > 0], ['ready', true, true]);
    const od = await get(`orders/${ordWeighId}`);
    assert.deepStrictEqual([od.items[0].actualQty, od.smWeighPending, od.balanceApplied < before], [0.8, false, true]);
    assert.ok((await audits('supermarket_weigh_settle')).some((a) => a.actorRole === 'partner'), 'аудит: ҳамкор тортди');
    await db.doc(`orders/${ordWeighId}`).update({ status: 'rejected' });
    await db.doc(`orders/${ordWeighId}`).update({ smParts: [{ partnerKey: (await get(`orders/${ordWeighId}`)).smPartnerKeys[0], productIds: [pidP2], ready: false }] });
    await expectCode(call('partnerMarkSupermarketPartReady', { orderId: ordWeighId }, P2), 'ORDER_STATE_LOCKED');
  });

  await check('R12 мануал режим (эга 2026-12-03 «авто/мануал»): ҳамма тайёр — буюртма accepted да қолади, smAllPartsReady, диспетчерга хабар; авто қайтарилса — яна авто', async () => {
    await assert.rejects(call('adminSetSmPartnerFlow', { autoReady: false }, P1), (e) => e.code === 'permission-denied');
    await expectCode(call('adminSetSmPartnerFlow', { autoReady: 'no' }, ADMIN), 'INVALID_REQUEST');
    const s = await call('adminSetSmPartnerFlow', { autoReady: false }, ADMIN);
    assert.deepStrictEqual([s.changed, s.version], [true, 1]);
    assert.strictEqual((await call('adminSetSmPartnerFlow', { autoReady: false }, ADMIN)).changed, false, 'такрор — noop');
    assert.deepStrictEqual((await call('adminListSmPartners', {}, ADMIN)).flow, { autoReady: false, lowStockPct: 20, version: 1 });
    await call('adminSetSupermarketPartnerAutoApprove', { enabled: true }, ADMIN);
    const b = await call('partnerUpsertSupermarketOffer', { sku: 'guruch-2', offer: OFFER('rice', 17000) }, P2);
    const o = await call('placeSupermarketOrder', order('req-sp-manual1', [{ productId: b.productId, qty: 1 }]), BUYER);
    const r = await call('partnerMarkSupermarketPartReady', { orderId: o.orderId }, P2);
    assert.deepStrictEqual([r.status, r.autoReady, r.allReady, r.needsDispatcher], ['accepted', false, true, true]);
    const od = await get(`orders/${o.orderId}`);
    assert.deepStrictEqual([od.status, od.smAllPartsReady, od.smAutoReady], ['accepted', true, undefined]);
    const news = (await db.collection('admin_news').where('source', '==', 'sm_parts_ready').where('orderId', '==', o.orderId).get()).docs.map((d) => d.data().targetUserId);
    assert.deepStrictEqual(news, [ADMIN], 'диспетчер/админга хабар');
    assert.strictEqual((await audits('sm_partner_flow_set')).length, 1);
    await call('adminSetSmPartnerFlow', { autoReady: true }, ADMIN);
    await call('adminSetSupermarketPartnerAutoApprove', { enabled: false }, ADMIN);
  });

  await check('R13 етишмовчилик (эга 2026-12-03 «белгиласин»): ҳамкор ўз қаторини белгилайди → мижозга хабар; жавобгача «Тайёр» йўқ; бегона қатор — рад; мижоз камайтирса — «Тайёр» → авто', async () => {
    await call('adminSetSupermarketPartnerAutoApprove', { enabled: true }, ADMIN);
    const a = await call('partnerUpsertSupermarketOffer', { sku: 'un-2', offer: OFFER('flour', 9000) }, P1);
    const b = await call('partnerUpsertSupermarketOffer', { sku: 'guruch-3', offer: OFFER('rice', 16000) }, P2);
    const o = await call('placeSupermarketOrder', order('req-sp-short01', [{ productId: a.productId, qty: 3 }, { productId: b.productId, qty: 1 }]), BUYER);
    await expectCode(call('partnerReportSupermarketShortage', { orderId: o.orderId, productId: b.productId, availableQty: 0 }, P1), 'OFFER_NOT_OWNED');
    await expectCode(call('partnerReportSupermarketShortage', { orderId: o.orderId, productId: a.productId, availableQty: 3 }, P1), 'AVAILABLE_QTY_INVALID');
    const s = await call('partnerReportSupermarketShortage', { orderId: o.orderId, productId: a.productId, availableQty: 1 }, P1);
    assert.strictEqual(s.changed, true);
    const od = await get(`orders/${o.orderId}`);
    assert.deepStrictEqual([od.smShortagePending, od.items.find((l) => l.productId === a.productId).shortage.state], [true, 'pending']);
    assert.ok((await db.collection('admin_news').where('source', '==', 'supermarket_shortage').where('orderId', '==', o.orderId).get()).size >= 1, 'мижозга хабар');
    await expectCode(call('partnerMarkSupermarketPartReady', { orderId: o.orderId }, P1), 'LINE_SHORTAGE_PENDING');
    await call('partnerMarkSupermarketPartReady', { orderId: o.orderId }, P2); // бошқаси тайёр — аммо етишмовчилик кутилмоқда
    assert.strictEqual((await get(`orders/${o.orderId}`)).status, 'accepted');
    await call('respondSupermarketShortage', { orderId: o.orderId, productId: a.productId, choice: 'reduce', clientRequestId: 'resp-short-0001' }, BUYER);
    const r = await call('partnerMarkSupermarketPartReady', { orderId: o.orderId }, P1);
    assert.deepStrictEqual([r.status, r.autoReady], ['ready', true]);
    await call('adminSetSupermarketPartnerAutoApprove', { enabled: false }, ADMIN);
  });

  await check('R13b аудит «тузат» (эга 2026-12-03): бошқа ҳамкордан алмаштириш — ўша ҳамкорга бўлак, олиш нуқтаси ва хабар; эски ҳамкорга «харидор жавоб берди»; янги ҳамкор «Тайёр» → авто', async () => {
    await call('adminSetSupermarketPartnerAutoApprove', { enabled: true }, ADMIN);
    const a = await call('partnerUpsertSupermarketOffer', { sku: 'un-sub1', offer: OFFER('flour', 9000) }, P1);
    const b = await call('partnerUpsertSupermarketOffer', { sku: 'guruch-sub1', offer: OFFER('rice', 9500) }, P2);
    const o = await call('placeSupermarketOrder', order('req-sp-subst01', [{ productId: a.productId, qty: 1 }]), BUYER);
    const od0 = await get(`orders/${o.orderId}`);
    assert.deepStrictEqual([od0.smPartnerKeys.length, od0.smParts.length], [1, 1]);
    await call('adminReportSupermarketShortage', { orderId: o.orderId, productId: a.productId, availableQty: 0, substitutes: [b.productId] }, ADMIN);
    await call('respondSupermarketShortage', { orderId: o.orderId, productId: a.productId, choice: 'substitute', offerId: b.productId, clientRequestId: 'resp-subst-0001' }, BUYER);
    const od = await get(`orders/${o.orderId}`);
    assert.deepStrictEqual([od.smPartnerKeys.length, od.smParts.length, od.smParts[1].ready, od.smParts[1].productIds], [2, 2, false, [b.productId]]);
    const pk = (await get(`orders/${o.orderId}/private/sm_pickups`)).pickups;
    assert.strictEqual(pk.length, 2, 'курьерга янги ҳамкор нуқтаси');
    const added = (await db.collection('admin_news').where('source', '==', 'sm_partner_added').where('orderId', '==', o.orderId).get()).docs.map((d) => d.data().targetUserId);
    assert.deepStrictEqual(added, [P2]);
    const answered = (await db.collection('admin_news').where('source', '==', 'sm_partner_shortage_answer').where('orderId', '==', o.orderId).get()).docs.map((d) => d.data().targetUserId);
    assert.deepStrictEqual(answered, [P1]);
    const l2 = (await call('partnerListSupermarketOrders', {}, P2)).orders.find((x) => x.orderId === o.orderId);
    assert.ok(l2 && l2.lines.length === 1, 'янги ҳамкор буюртмани кўради');
    const r = await call('partnerMarkSupermarketPartReady', { orderId: o.orderId }, P2);
    assert.deepStrictEqual([r.status, r.autoReady], ['ready', true], 'эски ҳамкор маҳсулоти алмаштирилган — кутилмайди');
    await call('adminSetSupermarketPartnerAutoApprove', { enabled: false }, ADMIN);
  });

  await check('R14 «келганда хабар беринг» + қолдиқ огоҳлантириши (эга 2026-12-03): сотувдаги — рад; тугаган — навбат (тўловсиз, такрор — бир марта); ҳамкор 20 % га тушса ва тугаса — хабар; миқдор киритилса — навбатга хабар', async () => {
    await call('adminSetSupermarketPartnerAutoApprove', { enabled: true }, ADMIN);
    const r = await call('partnerUpsertSupermarketOffer', { sku: 'un-low', offer: { ...OFFER('flour', 8000), stock: 10 } }, P1);
    const pid = r.productId;
    assert.strictEqual((await get(`platform_products/${pid}`)).smStockBase, 10, 'база — киритилган миқдор');
    await expectCode(call('smWaitlistSubscribe', { productId: pid }, FAR), 'ALREADY_AVAILABLE');
    // 10 → 8 (20 % = 2 дан юқори) — йўқ; 8 → 2 — «камайди»; trigger'ни қўлда чақирамиз (эмуляторда триггер йўқ).
    const fire = async (beforeStock, afterStock) => {
      const ref = db.doc(`platform_products/${pid}`);
      const cur = (await ref.get()).data();
      const after = { ...cur, stock: afterStock, smStatus: afterStock > 0 ? 'active' : 'out_of_stock' };
      await ref.update({ stock: afterStock, smStatus: after.smStatus });
      const snap = (d) => ({ data: () => d, ref, exists: true });
      await fns.onSupermarketStockChange.run({ before: snap({ ...cur, stock: beforeStock }), after: snap(after) }, { params: { productId: pid } });
    };
    await fire(10, 8);
    await fire(8, 2);
    const low = (await db.collection('admin_news').where('source', '==', 'sm_partner_stock').get()).docs.map((d) => d.data());
    assert.deepStrictEqual([low.length, low[0].targetUserId], [1, P1]);
    assert.strictEqual((await get(`platform_products/${pid}`)).smLowStockAlerted, true);
    await fire(2, 0);
    assert.strictEqual((await db.collection('admin_news').where('source', '==', 'sm_partner_stock').get()).size, 2, '«тугади» хабари');
    const s1 = await call('smWaitlistSubscribe', { productId: pid }, FAR);
    const s2 = await call('smWaitlistSubscribe', { productId: pid }, FAR);
    assert.deepStrictEqual([s1.added, s2.added], [true, false]);
    assert.strictEqual((await get(`platform_products/${pid}`)).smWaitCount, 1);
    assert.strictEqual((await call('partnerListSupermarketOffers', {}, P1)).offers.find((o) => o.productId === pid).smWaitCount, 1, 'ҳамкорга кўринади');
    // Ҳамкор миқдорни қайта киритади → навбатдагиларга хабар, навбат ёпилади, база янгиланади.
    await call('partnerUpsertSupermarketOffer', { sku: 'un-low', offer: { ...OFFER('flour', 8000), stock: 50 } }, P1);
    const now = await get(`platform_products/${pid}`);
    assert.deepStrictEqual([now.smStockBase, now.smLowStockAlerted], [50, false]);
    await fns.onSupermarketStockChange.run({
      before: { data: () => ({ ...now, stock: 0, smStatus: 'out_of_stock' }) }, after: { data: () => now, ref: db.doc(`platform_products/${pid}`) },
    }, { params: { productId: pid } });
    const back = (await db.collection('admin_news').where('source', '==', 'sm_back_in_stock').get()).docs.map((d) => d.data().targetUserId);
    assert.deepStrictEqual(back, [FAR]);
    assert.deepStrictEqual([(await get(`sm_stock_waitlist/${pid}_${FAR}`)).active, (await get(`platform_products/${pid}`)).smWaitCount], [false, 0]);
    await call('adminSetSupermarketPartnerAutoApprove', { enabled: false }, ADMIN);
  });

  await check('R15 етишмовчилик 0 — «қолмаган» хабари; харидор «олиб ташлаш + келганда хабар» — навбатга; фоиз админда (1..90)', async () => {
    await call('adminSetSupermarketPartnerAutoApprove', { enabled: true }, ADMIN);
    const a = await call('partnerUpsertSupermarketOffer', { sku: 'un-3', offer: OFFER('flour', 9000) }, P1);
    const b = await call('partnerUpsertSupermarketOffer', { sku: 'guruch-4', offer: OFFER('rice', 16000) }, P2);
    const o = await call('placeSupermarketOrder', order('req-sp-none001', [{ productId: a.productId, qty: 2 }, { productId: b.productId, qty: 1 }]), BUYER);
    await call('partnerReportSupermarketShortage', { orderId: o.orderId, productId: a.productId, availableQty: 0 }, P1);
    const msg = (await db.collection('admin_news').where('source', '==', 'supermarket_shortage').where('orderId', '==', o.orderId).get()).docs[0].data();
    assert.ok(/қолмаган|qolmagan|нет/i.test(msg.title), msg.title);
    await call('respondSupermarketShortage', { orderId: o.orderId, productId: a.productId, choice: 'remove', clientRequestId: 'resp-none-0001', notifyWhenBack: true }, BUYER);
    assert.strictEqual((await get(`sm_stock_waitlist/${a.productId}_${BUYER}`)).active, true);
    await expectCode(call('adminSetSmPartnerFlow', { lowStockPct: 95 }, ADMIN), 'INVALID_REQUEST');
    const f = await call('adminSetSmPartnerFlow', { lowStockPct: 30 }, ADMIN);
    assert.deepStrictEqual([f.lowStockPct, f.autoReady], [30, true]);
    assert.deepStrictEqual([(await get(`platform_products/${a.productId}`)).stock, (await get(`platform_products/${a.productId}`)).smStatus], [0, 'out_of_stock'],
      'эга 2026-12-03 аудит: «қолмаган» — таклиф қолдиғи ҳам 0, бошқалар буюртма бермайди');
    await call('adminSetSupermarketPartnerAutoApprove', { enabled: false }, ADMIN);
  });

  // ══════════ Эга 2026-12-03: харидор оқими ва ҳамкор тузатишлари ══════════
  const COURIER = '998914000001';
  await db.doc(`users/${COURIER}`).set({ role: 'user', accountId: 'acc_c1', bonusBalance: 0 });
  await db.doc('provider_capabilities/acc_c1').set({ identity: { accountId: 'acc_c1', primaryUid: COURIER }, courier: { active: true }, status: { courier: 'approved' } });
  const toArrived = async (oid) => {
    await db.doc(`orders/${oid}`).update({ status: 'in_delivery', fulfillmentStatus: 'arrived', courierId: COURIER, deliveryRouteId: `r_${oid}` });
    await db.doc(`delivery_routes/r_${oid}`).set({ courierId: COURIER, status: 'active', orders: [oid], currentIndex: 0 });
  };
  const submit = (oid, deliveryCode) => call('courierSubmitPayment', { orderId: oid, courierPhone: COURIER, lines: [], ...(deliveryCode !== undefined ? { deliveryCode } : {}) }, COURIER);

  await check('R16 нарх ошди: харидор кўрган нархдан қиммат — PRICE_CHANGED (жимгина ечилмайди); арзонлашса — арзон нархда; seenPrice йўқ (эски клиент) — аввалгидек', async () => {
    await call('adminSetSupermarketPartnerAutoApprove', { enabled: true }, ADMIN);
    const a = await call('partnerUpsertSupermarketOffer', { sku: 'un-price', offer: OFFER('flour', 9000) }, P1);
    await call('partnerUpsertSupermarketOffer', { sku: 'un-price', offer: OFFER('flour', 9500) }, P1);
    await expectCode(call('placeSupermarketOrder', order('req-price-up01', [{ productId: a.productId, qty: 1, seenPrice: 9000 }]), BUYER), 'PRICE_CHANGED');
    const cheaper = await call('placeSupermarketOrder', order('req-price-dn01', [{ productId: a.productId, qty: 1, seenPrice: 9900 }]), BUYER);
    assert.strictEqual(cheaper.itemsTotal, 9500, 'арзон (жорий) нарх');
    const legacy = await call('placeSupermarketOrder', order('req-price-lg01', [{ productId: a.productId, qty: 1 }]), BUYER);
    assert.strictEqual(legacy.itemsTotal, 9500);
  });

  let codeOrder;
  await check('R17 топшириш коди: харидор олади, бегона — рад; курьер кодсиз/нотўғри — рад; тўғри — етказилди; 5 хато — қулф', async () => {
    const a = await call('partnerUpsertSupermarketOffer', { sku: 'un-code', offer: OFFER('flour', 9000) }, P1);
    const o = await call('placeSupermarketOrder', order('req-code-0001', [{ productId: a.productId, qty: 1 }]), BUYER);
    codeOrder = o.orderId;
    const od = await get(`orders/${codeOrder}`);
    assert.strictEqual(od.smDeliveryCodeRequired, true);
    assert.strictEqual(JSON.stringify(od).includes((await get(`orders/${codeOrder}/private/sm_delivery`)).secret), false, 'сир буюртмада йўқ');
    const { code } = await call('smGetDeliveryCode', { orderId: codeOrder }, BUYER);
    assert.match(code, /^\d{6}$/);
    await assert.rejects(call('smGetDeliveryCode', { orderId: codeOrder }, FAR), (e) => e.code === 'permission-denied');
    await toArrived(codeOrder);
    await expectCode(submit(codeOrder), 'DELIVERY_CODE_REQUIRED');
    const wrong = String((Number(code) + 1) % 1000000).padStart(6, '0');
    await expectCode(submit(codeOrder, wrong), 'DELIVERY_CODE_INVALID');
    assert.strictEqual((await get(`orders/${codeOrder}/private/sm_delivery`)).fails, 1);
    const r = await submit(codeOrder, code);
    assert.strictEqual(r.ok, true);
    assert.deepStrictEqual([(await get(`orders/${codeOrder}`)).status, (await get(`orders/${codeOrder}`)).fulfillmentStatus], ['delivered', 'completed']);
    assert.strictEqual((await call('smGetDeliveryCode', { orderId: codeOrder }, BUYER)).code, null, 'етказилгандан кейин код кўрсатилмайди');
    // Қулф: 5 хато.
    const o2 = await call('placeSupermarketOrder', order('req-code-0002', [{ productId: a.productId, qty: 1 }]), BUYER);
    await toArrived(o2.orderId);
    const c2 = (await call('smGetDeliveryCode', { orderId: o2.orderId }, BUYER)).code;
    const w2 = String((Number(c2) + 7) % 1000000).padStart(6, '0');
    for (let i = 0; i < 4; i += 1) await expectCode(submit(o2.orderId, w2), 'DELIVERY_CODE_INVALID');
    await expectCode(submit(o2.orderId, w2), 'DELIVERY_CODE_LOCKED');
    await expectCode(submit(o2.orderId, c2), 'DELIVERY_CODE_LOCKED', 'қулф вақтида тўғри код ҳам ўтмайди');
    // Эски буюртма (код талаб қилинмаган) — кодсиз якунланади (26-банд).
    const o3 = await call('placeSupermarketOrder', order('req-code-0003', [{ productId: a.productId, qty: 1 }]), BUYER);
    await db.doc(`orders/${o3.orderId}`).update({ smDeliveryCodeRequired: admin.firestore.FieldValue.delete() });
    await toArrived(o3.orderId);
    assert.strictEqual((await submit(o3.orderId)).ok, true);
  });

  await check('R18 совға: олувчи AVA фойдаланувчиси бўлмаса — GIFT_RECIPIENT_NOT_USER; бўлса — у ҳам кодни кўради', async () => {
    const a = await call('partnerUpsertSupermarketOffer', { sku: 'un-gift', offer: OFFER('flour', 9000) }, P1);
    const gift = (phone) => ({ recipientName: 'Онам', recipientPhone: phone, message: 'Табриклайман' });
    await expectCode(call('placeSupermarketOrder', { ...order('req-gift-0001', [{ productId: a.productId, qty: 1 }]), gift: gift('998919999999') }, BUYER), 'GIFT_RECIPIENT_NOT_USER');
    const o = await call('placeSupermarketOrder', { ...order('req-gift-0002', [{ productId: a.productId, qty: 1 }]), gift: gift(FAR) }, BUYER);
    assert.match((await call('smGetDeliveryCode', { orderId: o.orderId }, FAR)).code, /^\d{6}$/);
  });

  await check('R19 тортиш: харидорга якуний сумма + қайтим хабари (бир марта); ҳамкор тўлови ёзуви якуний миқдор/суммада', async () => {
    const w = await call('partnerUpsertSupermarketOffer', { sku: 'kart-w2', offer: OFFER('potato', 10000) }, P2);
    const o = await call('placeSupermarketOrder', order('req-weigh-n01', [{ productId: w.productId, qty: 2 }]), BUYER);
    await call('partnerMarkSupermarketPartReady', { orderId: o.orderId, weights: [{ productId: w.productId, actualQty: 1.5 }] }, P2);
    const news = (await db.collection('admin_news').where('source', '==', 'supermarket_weighed').where('orderId', '==', o.orderId).get()).docs.map((d) => d.data());
    assert.strictEqual(news.length, 1);
    const od = await get(`orders/${o.orderId}`);
    assert.ok(news[0].body.includes(String(od.total).replace(/\B(?=(\d{3})+(?!\d))/g, ' ')) && /қайтарилди/.test(news[0].body), news[0].body);
    const pl = (await get(`orders/${o.orderId}/private/partner_lines`)).lines[0];
    assert.deepStrictEqual([pl.qty, pl.total, pl.finalQty, pl.finalTotal], [2, 20000, 1.5, 15000]);
  });

  await check('R20 ҳамкор: «янги» артикул мавжудни устидан ёзмайди (SKU_EXISTS); ташқи расм — рад; миқдорни ўзгартирмаса — сотилгани тикланмайди', async () => {
    await expectCode(call('partnerUpsertSupermarketOffer', { sku: 'un-code', offer: OFFER('flour', 1), createOnly: true }, P1), 'SKU_EXISTS');
    await expectCode(call('partnerUpsertSupermarketOffer', { sku: 'un-ext', offer: { ...OFFER('flour'), imageUrl: 'https://evil.example/x.jpg' } }, P1), 'IMAGE_URL_INVALID');
    const a = await call('partnerUpsertSupermarketOffer', { sku: 'un-stock', offer: { ...OFFER('flour', 9000), stock: 10 } }, P1);
    await call('placeSupermarketOrder', order('req-stock-0001', [{ productId: a.productId, qty: 3 }]), BUYER);
    assert.strictEqual((await get(`platform_products/${a.productId}`)).stock, 7);
    await call('partnerUpsertSupermarketOffer', { sku: 'un-stock', offer: { ...OFFER('flour', 9100), stock: 10 }, stockSeen: 10 }, P1);
    assert.deepStrictEqual([(await get(`platform_products/${a.productId}`)).stock, (await get(`platform_products/${a.productId}`)).price], [7, 9100], 'кўрилган миқдор ўзгармаган — жорий 7 сақланди');
    await call('partnerUpsertSupermarketOffer', { sku: 'un-stock', offer: { ...OFFER('flour', 9100), stock: 25 }, stockSeen: 10 }, P1);
    assert.strictEqual((await get(`platform_products/${a.productId}`)).stock, 25, 'ҳамкор янги миқдор киритди');
    await call('partnerUpsertSupermarketOffer', { sku: 'un-stock', offer: { ...OFFER('flour', 9100), stock: 0 } }, P1);
    assert.strictEqual((await get(`platform_products/${a.productId}`)).smStatus, 'out_of_stock', '0 — «фаол» бўлиб қолмайди');
  });

  await check('R21 қайта текширув: қўлда режимда тасдиқланган маҳсулот номи/расми ўзгарса — «текширувда»; фақат нарх — ўзгармайди', async () => {
    const a = await call('partnerUpsertSupermarketOffer', { sku: 'un-mod', offer: OFFER('flour', 9000) }, P1);
    await call('adminSetSupermarketPartnerAutoApprove', { enabled: false }, ADMIN);
    await call('partnerUpsertSupermarketOffer', { sku: 'un-mod', offer: OFFER('flour', 9300) }, P1);
    assert.deepStrictEqual([(await get(`platform_products/${a.productId}`)).smModeration, (await get(`platform_products/${a.productId}`)).smStatus], ['approved', 'active']);
    // Эга 2026-12-08: фақат миқдор, ҳамда нарх + миқдор бирга — ҳам қайта текширувсиз, дарҳол сотувда.
    await call('partnerUpsertSupermarketOffer', { sku: 'un-mod', offer: { ...OFFER('flour', 9300), stock: 40 }, stockSeen: 50 }, P1);
    await call('partnerUpsertSupermarketOffer', { sku: 'un-mod', offer: { ...OFFER('flour', 9400), stock: 30 }, stockSeen: 40 }, P1);
    const pq = await get(`platform_products/${a.productId}`);
    assert.deepStrictEqual([pq.smModeration, pq.smStatus, pq.price, pq.stock], ['approved', 'active', 9400, 30]);
    // Расм ўзгарса — қайта текширув (чегара: бошқа ҳар қандай мазмун майдони).
    await call('partnerUpsertSupermarketOffer', { sku: 'un-mod', offer: { ...OFFER('flour', 9400), stock: 30, imageUrl: TEST_IMG.replace('offer.jpg', 'offer2.jpg') } }, P1);
    assert.deepStrictEqual([(await get(`platform_products/${a.productId}`)).smModeration, (await get(`platform_products/${a.productId}`)).smStatus], ['pending', 'hidden']);
    await call('adminModerateSupermarketOffer', { productId: a.productId, decision: 'approve' }, ADMIN);
    await call('partnerUpsertSupermarketOffer', { sku: 'un-mod', offer: { ...OFFER('flour', 9300), name: 'Бошқа ном ун' } }, P1);
    assert.deepStrictEqual([(await get(`platform_products/${a.productId}`)).smModeration, (await get(`platform_products/${a.productId}`)).smStatus], ['pending', 'hidden']);
    await call('adminSetSupermarketPartnerAutoApprove', { enabled: true }, ADMIN);
  });

  await check('R22 ўчириш: каталогдан ва ҳамкор рўйхатидан йўқолади, ҳужжат қолади, буюртма бериб бўлмайди; такрор — идемпотент', async () => {
    const a = await call('partnerUpsertSupermarketOffer', { sku: 'un-del', offer: OFFER('flour', 9000) }, P1);
    const r = await call('partnerDeleteSupermarketOffer', { sku: 'un-del' }, P1);
    assert.strictEqual(r.already, false);
    assert.strictEqual((await call('partnerDeleteSupermarketOffer', { sku: 'un-del' }, P1)).already, true);
    const d = await get(`platform_products/${a.productId}`);
    assert.deepStrictEqual([d.smDeleted, d.smStatus], [true, 'hidden']);
    assert.strictEqual((await call('partnerListSupermarketOffers', {}, P1)).offers.some((o) => o.productId === a.productId), false);
    await expectCode(call('placeSupermarketOrder', order('req-del-00001', [{ productId: a.productId, qty: 1 }]), BUYER), 'PRODUCT_UNAVAILABLE');
    await assert.rejects(call('partnerDeleteSupermarketOffer', { sku: 'un-del' }, P2), (e) => e.code === 'permission-denied');
  });

  await check('R23 тўхтатилган ҳамкор: яшириш ярим қолса ҳам буюртма рад; жараёндаги буюртмасини «Тайёр» қила олади; қайта чақирув яширишни тугатади', async () => {
    const a = await call('partnerUpsertSupermarketOffer', { sku: 'un-susp', offer: OFFER('flour', 9000) }, P1);
    const o = await call('placeSupermarketOrder', order('req-susp-0001', [{ productId: a.productId, qty: 1 }]), BUYER);
    await call('adminSetSmPartnerStatus', { partnerId: P1, status: 'suspended', reason: 'Сифат шикояти' }, ADMIN);
    await db.doc(`platform_products/${a.productId}`).update({ smStatus: 'active', smPartnerSuspended: false }); // яшириш «ярим қолди»
    await expectCode(call('placeSupermarketOrder', order('req-susp-0002', [{ productId: a.productId, qty: 1 }]), BUYER), 'PRODUCT_UNAVAILABLE');
    const r = await call('partnerMarkSupermarketPartReady', { orderId: o.orderId }, P1);
    assert.ok(['accepted', 'ready'].includes(r.status), 'бажарилмаган буюртма охирига етказилади (оферта 9)');
    await call('adminSetSmPartnerStatus', { partnerId: P1, status: 'suspended', reason: 'Сифат шикояти' }, ADMIN);
    assert.strictEqual((await get(`platform_products/${a.productId}`)).smStatus, 'hidden', 'қайта чақирув — яшириш тугади');
    assert.strictEqual((await call('partnerGetSmRegistration', {}, P1)).partner.statusReason, 'Сифат шикояти');
    await call('adminSetSmPartnerStatus', { partnerId: P1, status: 'active' }, ADMIN);
  });

  await check('R24 ҳамкорликдан чиқиш: бажарилмаган буюртма бўлса — рад; бўлмаса — left, маҳсулотлар яширилади; қайта рўйхат — тикланади', async () => {
    const a = await call('partnerUpsertSupermarketOffer', { sku: 'kart-leave', offer: OFFER('potato', 8000) }, P2);
    const o = await call('placeSupermarketOrder', order('req-leave-0001', [{ productId: a.productId, qty: 1 }]), BUYER);
    await expectCode(call('partnerLeaveSupermarket', {}, P2), 'PARTNER_HAS_ACTIVE_ORDERS');
    const key2 = (await get(`orders/${o.orderId}`)).smPartnerKeys[0];
    for (const d of (await db.collection('orders').where('smPartnerKeys', 'array-contains', key2).get()).docs) await d.ref.update({ status: 'cancelled' });
    const l = await call('partnerLeaveSupermarket', {}, P2);
    assert.strictEqual(l.changed, true);
    assert.strictEqual((await call('partnerLeaveSupermarket', {}, P2)).changed, false);
    assert.deepStrictEqual([(await get(`sm_partners/${P2}`)).status, (await get(`platform_products/${a.productId}`)).smStatus], ['left', 'hidden']);
    assert.strictEqual((await call('getSupermarketAccess', {}, P2)).partnerState, 'left');
    await expectCode(call('partnerUpsertSupermarketOffer', { sku: 'kart-leave', offer: OFFER('potato') }, P2), 'PARTNER_LEFT');
    await register(P2, REG({ directions: ['food', 'household_chem'] }));
    assert.strictEqual((await get(`platform_products/${a.productId}`)).smStatus, 'active', 'қайтгач — тикланди');
  });

  await check('R25 рўйхатдан ўтиш саҳифаси: туман номаълум — «очилмаган» ёзуви йўқ (null); танланган туман бўйича жавоб', async () => {
    const NEW = '998913000009';
    await db.doc(`users/${NEW}`).set({ role: 'user' });
    assert.strictEqual((await call('partnerGetSmRegistration', {}, NEW)).supermarketOpen, null);
    assert.strictEqual((await call('partnerGetSmRegistration', { districtId: 'gurlan' }, NEW)).supermarketOpen, true);
    await db.doc('config/module_defaults').set({ enforce: true, modules: { supermarket: 'hidden' } });
    moduleGate.resetCache();
    assert.strictEqual((await call('partnerGetSmRegistration', { districtId: 'gurlan' }, NEW)).supermarketOpen, false);
    await db.doc('config/module_defaults').set({ enforce: true, modules: { supermarket: 'enabled' } });
    moduleGate.resetCache();
  });

  await check('R26 эга 2026-12-03: энг кам буюртма барча ҳамкорларга — минимумдан кам — MIN_QTY; тенг — буюртма; бизнес профилидан олдиндан тўлдириш', async () => {
    await call('adminSetSupermarketPartnerAutoApprove', { enabled: true }, ADMIN);
    const a = await call('partnerUpsertSupermarketOffer', { sku: 'un-min1', offer: { ...OFFER('flour', 9000), smMinQty: 3 } }, P1);
    await expectCode(call('placeSupermarketOrder', order('req-sp-min0001', [{ productId: a.productId, qty: 1 }]), BUYER), 'MIN_QTY');
    const ok = await call('placeSupermarketOrder', order('req-sp-min0002', [{ productId: a.productId, qty: 3 }]), BUYER);
    assert.ok(ok.orderId);
    await call('adminSetSupermarketPartnerAutoApprove', { enabled: false }, ADMIN);
    const NEW = '998913000011';
    await db.doc(`users/${NEW}`).set({ role: 'user' });
    await db.doc('businesses/biz_min_1').set({ ownerId: NEW, category: 'manufacturing', name: 'Гурлан Ун Заводи', address: 'Саноат 7', lat: 41.85, lng: 60.4, regionId: 'xorazm', districtId: 'gurlan', status: 'active' });
    const r = await call('partnerGetSmRegistration', { businessId: 'biz_min_1' }, NEW);
    assert.deepStrictEqual([r.prefill.companyName, r.prefill.address, r.prefill.businessId], ['Гурлан Ун Заводи', 'Саноат 7', 'biz_min_1']);
    const other = await call('partnerGetSmRegistration', { businessId: 'biz_min_1' }, P2);
    assert.notStrictEqual((other.prefill || {}).businessId, 'biz_min_1', 'бегона бизнес — олинмайди');
  });

  await check('R27 эга 2026-12-04 «секин очилади»: 12/9 хонали id битта сўровда — 9 хонали эски Улгуржи ва ҳамкор ҳужжати топилади; бизнес профили ва туман жавоби бирга', async () => {
    const OLD = '998913000012';
    await db.doc(`users/${OLD}`).set({ role: 'user' });
    await db.doc(`wholesale_sellers/${OLD.slice(3)}`).set({ approvalStatus: 'approved', companyName: 'Эски Ферма', ownerName: 'Ҳасан Акаев', districtId: 'gurlan', regionId: 'xorazm', address: 'Эски 9', lat: 41.8, lng: 60.3, sellerType: 'yatt' });
    await db.doc('businesses/biz_old_1').set({ ownerId: OLD, category: 'retail', name: 'Эски Дўкон', address: 'Бозор 3', lat: 41.86, lng: 60.41, regionId: 'xorazm', districtId: 'gurlan', status: 'active' });
    const r = await call('partnerGetSmRegistration', {}, OLD);
    assert.deepStrictEqual(
      [r.state, r.supermarketOpen, r.prefill.companyName, r.prefill.ownerName, r.prefill.businessId],
      ['none', true, 'Эски Дўкон', 'Ҳасан Акаев', 'biz_old_1'],
    );
    await register(OLD, REG({ businessId: 'biz_old_1' }));
    assert.ok((await get(`sm_partners/${OLD.slice(3)}`)), 'ҳамкор калити — мавжуд 9 хонали Улгуржи id');
    const p = await call('partnerGetSmRegistration', {}, OLD);
    assert.deepStrictEqual([p.state, p.partner.partnerId, p.prefill, p.supermarketOpen], ['active', OLD.slice(3), null, true]);
  });

  await check('R28 эга 2026-12-04 «супермаркет экранлари секин»: requirePartner ва userDocRef 12/9 хонали id битта сўровда — 9 хонали ҳамкор рўйхат ва буюртмаларини кўради; 9 хонали users — туман ва вилоят', async () => {
    const OLD = '998913000012'; // R27: 9 хонали id билан ҳамкор
    assert.strictEqual((await call('partnerListSupermarketOffers', {}, OLD)).partnerKey.length > 0, true);
    assert.strictEqual((await call('partnerListSupermarketOrders', {}, OLD)).ok, true);
    const U9 = '998913000013';
    await db.doc(`users/${U9.slice(3)}`).set({ role: 'user', districtId: 'gurlan' });
    const a = await call('getSupermarketAccess', {}, U9);
    assert.deepStrictEqual([a.districtId, a.regionId, a.allowed, a.partnerState], ['gurlan', 'xorazm', true, 'none']);
    await expectCode(call('partnerListSupermarketOffers', {}, U9), 'PARTNER_NOT_APPROVED');
    await expectCode(call('partnerListSupermarketOrders', {}, U9), 'PARTNER_NOT_APPROVED');
  });

  // Эга 2026-12-22 (тезлик): дарвоза `users`ни қайта ўқимайди (чақирувчи ўқиган ҳужжатдан geo), config/module_defaults
  // олдиндан параллел — натижа эски йўл (geo'сиз supermarketGate) билан АЙНАН бир хил бўлиши шарт.
  await check('R29 эга 2026-12-22: partnerGetSmRegistration / getSupermarketAccess / placeSupermarketOrder — дарвоза ичида users ва module_defaults ўқилмайди; натижа эски йўл билан бир хил (МФЙ, фақат МФЙ, ҳужжатсиз, 9 хонали, 12+9, нотўғри шаклдаги туман)', async () => {
    const sm = require('../supermarket');
    const origOpenFor = moduleGate.moduleOpenFor;
    let gateReads = null;
    const gateCalls = [];
    // Дарвоза ўқишларини ёзиб олувчи ўрам (supermarket.js `moduleGate.moduleOpenFor`ни чақириш пайтида олади).
    moduleGate.moduleOpenFor = (realDb, moduleId, userId, opts) => {
      const spy = {
        collection: (c) => ({ doc: (id) => ({ get: async () => { if (gateReads) gateReads.push(`${c}/${id}`); return realDb.collection(c).doc(id).get(); } }) }),
      };
      return origOpenFor(spy, moduleId, userId, opts).then((r) => { gateCalls.push({ userId, opts, r }); return r; });
    };
    const run = async (fn) => {
      moduleGate.resetCache();
      gateReads = [];
      gateCalls.length = 0;
      let out = null;
      let err = null;
      try { out = await fn(); } catch (e) { err = (e.details && e.details.code) || e.message; }
      const reads = gateReads;
      gateReads = null;
      return { out, err, reads, calls: gateCalls.slice() };
    };
    const noGateUserOrDefaultsRead = (r, label) => assert.deepStrictEqual(
      r.reads.filter((x) => x.startsWith('users/') || x === 'config/module_defaults'), [], `${label}: дарвоза ичида users/module_defaults ўқилди`,
    );
    const UA = '998914000101'; // туман gz_open + МФЙ area_gz_hidden (supermarket hidden)
    const UB = '998914000102'; // фақат МФЙ area_gz_open → service_areas → gz_open
    const UC = '998914000103'; // users ҳужжати йўқ
    const UD = '998914000104'; // фақат эски 9 хонали ҳужжат (gz_open)
    const UE = '998914000105'; // 12 хоналиси gz_closed, 9 хоналиси gz_open — 12 хоналиси устун
    try {
      await db.doc(`users/${UA}`).set({ role: 'user', districtId: 'gz_open', serviceAreaId: 'area_gz_hidden' });
      await db.doc(`users/${UB}`).set({ role: 'user', serviceAreaId: 'area_gz_open' });
      await db.doc(`users/${UD.slice(3)}`).set({ role: 'user', districtId: 'gz_open' });
      await db.doc(`users/${UE}`).set({ role: 'user', districtId: 'gz_closed' });
      await db.doc(`users/${UE.slice(3)}`).set({ role: 'user', districtId: 'gz_open' });
      await db.doc('geo_district_modules/gz_open').set({ modules: { supermarket: 'enabled' }, manualModules: ['supermarket'] });
      await db.doc('service_area_modules/area_gz_hidden').set({ modules: { supermarket: 'hidden' }, manualModules: ['supermarket'] });
      await db.doc('service_area_modules/area_gz_open').set({ modules: { supermarket: 'enabled' }, manualModules: ['supermarket'] });
      await db.doc('service_areas/area_gz_open').set({ districtId: 'gz_open' });
      await db.doc('config/module_defaults').set({ enforce: true, modules: { supermarket: 'hidden' } });

      // [uid, фаол туман, кутилган]; 'gz-hy' — DISTRICT_RE ўтади, activeDistrictFrom эмас → профил тумани ишлайди.
      const cases = [
        [UA, 'gz_open', false], [UA, 'gz_closed', false], [UA, 'gz-hy', false],
        [UB, 'gz_open', true], [UB, 'gz_closed', false], [UB, 'gz-hy', true],
        [UC, 'gz_open', true], [UC, 'gz_closed', false], [UC, 'gz-hy', false],
        [UD, 'gz-hy', true], [UD, 'gz_closed', false],
        [UE, 'gz-hy', false], [UE, 'gz_open', true],
      ];
      for (const [uid, d, want] of cases) {
        const label = `${uid.slice(-3)}/${d}`;
        const b = await run(() => sm.supermarketGate(db, { uid, districtId: d, requireDistrict: true, nowMs: Date.now(), role: 'user' }));
        assert.strictEqual(b.out.allowed, want, `эски йўл ${label}`);
        assert.ok(b.reads.some((x) => x.startsWith('users/')), `${label}: эски йўл users ўқийди (ўрам ишлайди)`);
        const r = await run(() => call('partnerGetSmRegistration', { districtId: d }, uid));
        assert.strictEqual(r.err, null, `${label}: ${r.err}`);
        assert.strictEqual(r.out.supermarketOpen, want, `partnerGetSmRegistration ${label}`);
        assert.strictEqual(r.calls.length, 1);
        assert.ok(r.calls[0].opts.geo, `${label}: geo берилган`);
        noGateUserOrDefaultsRead(r, `partnerGetSmRegistration ${label}`);
        const a = await run(() => call('getSupermarketAccess', { districtId: d }, uid));
        assert.strictEqual(a.err, null, `${label}: ${a.err}`);
        assert.strictEqual(a.out.allowed, want, `getSupermarketAccess ${label}`);
        noGateUserOrDefaultsRead(a, `getSupermarketAccess ${label}`);
      }

      // Нега serviceAreaId ҳам берилади: фақат туман берилса UA (фаол = яшаш тумани, МФЙ hidden) НОТЎҒРИ «очиқ» бўларди.
      moduleGate.resetCache();
      assert.strictEqual((await origOpenFor(db, 'supermarket', UA, { activeDistrictId: 'gz_open', geo: { districtId: 'gz_open', serviceAreaId: '' } })).open, true);

      // users ўқиш хатоси → geo йўқ → дарвоза аввалгидек ўзи ўқийди (натижа ўша). Фақат БИРИНЧИ users getAll (userDocRef)
      // йиқилади: DocumentReference.get() ҳам ичида getAll — дарвозанинг ўз ўқиши ўтсин.
      const origGetAll = db.getAll;
      let failUsersOnce = true;
      db.getAll = function (...refs) {
        if (failUsersOnce && refs[0] && String(refs[0].path).startsWith('users/')) {
          failUsersOnce = false;
          return Promise.reject(new Error('UNAVAILABLE: test'));
        }
        return origGetAll.apply(this, refs);
      };
      try {
        const f = await run(() => call('partnerGetSmRegistration', { districtId: 'gz_open' }, UA));
        assert.strictEqual(f.err, null, String(f.err));
        assert.strictEqual(f.out.supermarketOpen, false);
        assert.strictEqual(failUsersOnce, false, 'userDocRef хатоси ҳақиқатан юз берди');
        assert.ok(!f.calls[0].opts.geo, 'хатода geo берилмайди');
        assert.ok(f.reads.some((x) => x.startsWith('users/')), 'дарвоза users ни ўзи ўқиди');
      } finally { db.getAll = origGetAll; }

      // prefetchDefaults хатони ютади (асосий ўқиш — moduleOpenFor ичида, FAIL-OPEN).
      const broken = { collection: () => ({ doc: () => ({ get: async () => { throw new Error('UNAVAILABLE: test'); } }) }) };
      assert.strictEqual(await moduleGate.prefetchDefaults(broken, Date.now()), undefined);

      // Буюртма: манзил тумани = яшаш тумани (МФЙ hidden) → MODULE_CLOSED; дарвоза users ўқимайди.
      const addr = { ...ADDR, districtId: 'gz_open' };
      const o1 = await run(() => call('placeSupermarketOrder', order('req-geo-00001', [{ productId: 'smp_potato', qty: 1 }], addr), UA));
      assert.strictEqual(o1.err, 'MODULE_CLOSED');
      assert.strictEqual(o1.calls[0].r.open, false);
      assert.ok(o1.reads.every((x) => !x.startsWith('users/')), 'буюртма: дарвоза users ўқимайди');
      const o2 = await run(() => call('placeSupermarketOrder', order('req-geo-00002', [{ productId: 'smp_potato', qty: 1 }], addr), UB));
      assert.notStrictEqual(o2.err, 'MODULE_CLOSED');
      assert.strictEqual(o2.calls[0].r.open, true);
      assert.ok(o2.reads.every((x) => !x.startsWith('users/')), 'буюртма: дарвоза users ўқимайди');
    } finally {
      moduleGate.moduleOpenFor = origOpenFor;
      await db.doc('config/module_defaults').set({ enforce: true, modules: { supermarket: 'enabled' } });
      moduleGate.resetCache();
    }
  });

  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
