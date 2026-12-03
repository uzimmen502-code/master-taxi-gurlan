/**
 * Эга ўз объектини ёпиши/яшириши/ўчириши (эга 2026-12-03, «ўчириш» вазифалари 1, 2, 3, 5, 7, 9) — ҲАҚИҚИЙ
 * `functions/index.js` callable/триггерлари `.run()` орқали, Firestore Emulator.
 *
 *   firebase emulators:exec --only firestore --project demo-owner-controls "node test/owner_delete_controls_cf.test.js"
 *
 * Қулфланади:
 *   - restaurantOwnerClose: эгалик, фаол буюртма/брон тўсиғи, юмшоқ `closed`, audit, идемпотент; `restaurant:{rid}`
 *     вакансиялари `completed` (12-03 давоми);
 *   - deleteMyBusiness: уланган ресторан бирга ёпилади (вакансиялари ҳам) ёки фаол буюртмада объект ҲАМ ўчмайди;
 *   - businessProductsCascade: объект вакансиялари `completed`;
 *   - tutorSetMyProfileState / tutorDeleteMyProfile: карточка олинади/қайтади, audit, қайта рўйхат;
 *   - wholesaleSellerSetSelling: очиқ буюртма тўсиғи, маҳсулотлар яширилади/тикланади (таҳрирлангани — pending);
 *   - evStationOwnerDelete: эгалик, `isActive: false`, audit, идемпотент;
 *   - realty расм йўли (соф): фақат ўз bucket'имиз ва эганинг папкаси.
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
require('../../functions_demand/test/helpers/emulator_hooks').installEmulatorClosedTxRetry();
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-owner-controls';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index');
const admin = require('firebase-admin');
const { ownAdsImageObjectOf } = require('../realty_guards');
const { pausePatchOf, resumePatchOf } = require('../wholesale_seller_pause');

const db = admin.firestore();
const FV = admin.firestore.FieldValue;
const OWNER = '998911000001';
const STRANGER = '998914000001';
const T1 = '998912000001';
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });
const call = (name, data, who) => fns[name].run(data, typeof who === 'string' ? ctxOf(who) : (who || {}));

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.stack || e.message}`);
  }
};
async function expectCode(promise, code) {
  await assert.rejects(promise, (e) => {
    assert.strictEqual((e.details && e.details.code) || e.message, code, `kod: ${e.message}`);
    return true;
  });
}
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${
    process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
const get = async (p) => { const s = await db.doc(p).get(); return s.exists ? s.data() : null; };
const audits = async (kind) => (await db.collection('admin_audit').where('kind', '==', kind).get()).docs.map((d) => d.data());
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function seedRestaurant(id, over = {}) {
  await db.doc(`restaurants/${id}`).set({ name: `R ${id}`, status: 'approved', ownerUid: OWNER, ...over });
  await db.doc(`restaurants/${id}/members/${over.ownerUid || OWNER}`).set({ role: 'owner' });
}

async function main() {
  await clearEmulator();
  for (const u of [OWNER, STRANGER, T1]) await db.doc(`users/${u}`).set({ role: 'user' });
  await db.doc('geo_districts/gurlan').set({ regionId: 'xorazm' });

  // ── 1. Ресторанни ёпиш ─────────────────────────────────────────────
  await check('R1 restaurantOwnerClose: бегона — NOT_RESTAURANT_OWNER; йўқ — RESTAURANT_NOT_FOUND; кирмаган — AUTH_REQUIRED', async () => {
    await seedRestaurant('rst_r1');
    await expectCode(call('restaurantOwnerClose', { restaurantId: 'rst_r1' }, STRANGER), 'NOT_RESTAURANT_OWNER');
    await expectCode(call('restaurantOwnerClose', { restaurantId: 'rst_none' }, OWNER), 'RESTAURANT_NOT_FOUND');
    await expectCode(call('restaurantOwnerClose', { restaurantId: 'rst_r1' }), 'AUTH_REQUIRED');
    assert.strictEqual((await get('restaurants/rst_r1')).status, 'approved');
  });

  await check('R2 фаол буюртма ва стол брони — ёпилмайди, audit йўқ; тугагач — closed, тарих сақланади, қайта — changed:false', async () => {
    await db.doc('orders/o_r1').set({ type: 'restaurant', restaurantId: 'rst_r1', restaurantStatus: 'accepted' });
    await expectCode(call('restaurantOwnerClose', { restaurantId: 'rst_r1' }, OWNER), 'RESTAURANT_HAS_ACTIVE_ORDERS');
    await db.doc('orders/o_r1').update({ restaurantStatus: 'delivered' });
    await db.doc('restaurant_bookings/b_r1').set({ restaurantId: 'rst_r1', status: 'confirmed' });
    await expectCode(call('restaurantOwnerClose', { restaurantId: 'rst_r1' }, OWNER), 'RESTAURANT_HAS_ACTIVE_BOOKINGS');
    assert.strictEqual((await get('restaurants/rst_r1')).status, 'approved');
    assert.strictEqual((await audits('restaurant_owner_close')).length, 0);
    await db.doc('restaurant_bookings/b_r1').update({ status: 'completed' });
    const r = await call('restaurantOwnerClose', { restaurantId: 'rst_r1' }, OWNER);
    assert.deepStrictEqual([r.ok, r.changed, r.status], [true, true, 'closed']);
    const d = await get('restaurants/rst_r1');
    assert.deepStrictEqual([d.status, d.closedBy, d.closedVia], ['closed', OWNER, 'owner']);
    assert.ok(await get('orders/o_r1'), 'buyurtma tarixi qoladi');
    const again = await call('restaurantOwnerClose', { restaurantId: 'rst_r1' }, OWNER);
    assert.strictEqual(again.changed, false);
    const a = await audits('restaurant_owner_close');
    assert.strictEqual(a.length, 1);
    assert.deepStrictEqual([a[0].actor, a[0].target, a[0].from, a[0].to], [OWNER, 'rst_r1', 'approved', 'closed']);
    const listed = await db.collection('restaurants').where('status', '==', 'approved').get();
    assert.ok(!listed.docs.some((x) => x.id === 'rst_r1'), 'xaridor ro\'yxatida yo\'q');
  });

  await check('R4 restaurantOwnerClose: `restaurant:{rid}` вакансиялари completed (employer_closed); блокланган/бошқа — ўзгармайди; қайта чақирув каскадни тугатади', async () => {
    await seedRestaurant('rst_v1');
    const vac = (id, status, key) => db.doc(`ads/${id}`).set({ type: 'work', status, authorPhone: OWNER, vacancy: { employerKey: key } });
    await vac('rv_1', 'active', 'restaurant:rst_v1');
    await vac('rv_2', 'pending', 'restaurant:rst_v1');
    await vac('rv_3', 'blocked', 'restaurant:rst_v1');
    await vac('rv_4', 'active', 'restaurant:rst_other');
    await vac('rv_5', 'active', 'business:rst_v1');
    // Тўсиқ бўлса — вакансиялар ҳам ўзгармайди.
    await db.doc('orders/o_v1').set({ type: 'restaurant', restaurantId: 'rst_v1', restaurantStatus: 'accepted' });
    await expectCode(call('restaurantOwnerClose', { restaurantId: 'rst_v1' }, OWNER), 'RESTAURANT_HAS_ACTIVE_ORDERS');
    assert.strictEqual((await get('ads/rv_1')).status, 'active');
    await db.doc('orders/o_v1').update({ restaurantStatus: 'delivered' });
    // Бегона — вакансияларга тегилмайди.
    await expectCode(call('restaurantOwnerClose', { restaurantId: 'rst_v1' }, STRANGER), 'NOT_RESTAURANT_OWNER');
    assert.strictEqual((await get('ads/rv_1')).status, 'active');
    const r = await call('restaurantOwnerClose', { restaurantId: 'rst_v1' }, OWNER);
    assert.strictEqual(r.changed, true);
    const v1 = await get('ads/rv_1');
    assert.deepStrictEqual([v1.status, v1.closedReason], ['completed', 'employer_closed']);
    assert.ok(v1.closedAt);
    assert.strictEqual((await get('ads/rv_2')).status, 'completed');
    assert.strictEqual((await get('ads/rv_3')).status, 'blocked');
    assert.strictEqual((await get('ads/rv_4')).status, 'active');
    assert.strictEqual((await get('ads/rv_5')).status, 'active');
    // Ярим қолган каскад (масалан, хато): қайта чақирув changed:false, лекин вакансияни ёпади.
    await vac('rv_6', 'inactive', 'restaurant:rst_v1');
    const again = await call('restaurantOwnerClose', { restaurantId: 'rst_v1' }, OWNER);
    assert.strictEqual(again.changed, false);
    assert.strictEqual((await get('ads/rv_6')).status, 'completed');
    assert.strictEqual((await audits('restaurant_owner_close')).filter((x) => x.target === 'rst_v1').length, 1);
  });

  await check('R3 рад этилган ресторан — RESTAURANT_INVALID_TRANSITION; тўхтатилган (suspended) — ёпилади', async () => {
    await seedRestaurant('rst_rej', { status: 'rejected' });
    await expectCode(call('restaurantOwnerClose', { restaurantId: 'rst_rej' }, OWNER), 'RESTAURANT_INVALID_TRANSITION');
    await seedRestaurant('rst_sus', { status: 'suspended' });
    assert.strictEqual((await call('restaurantOwnerClose', { restaurantId: 'rst_sus' }, OWNER)).changed, true);
    assert.strictEqual((await get('restaurants/rst_sus')).status, 'closed');
  });

  // ── 1б. «Менинг бизнесим» объектини ўчириш + уланган ресторан ──────────
  await check('B1 deleteMyBusiness: уланган ресторанда фаол буюртма — объект ҲАМ ўчмайди; тугагач — объект ўчади, ресторан closed', async () => {
    await seedRestaurant('rst_b1');
    await db.doc('businesses/biz_b1').set({ ownerId: OWNER, category: 'food', status: 'active', name: 'Kafe', restaurantId: 'rst_b1' });
    await db.doc('orders/o_b1').set({ type: 'restaurant', restaurantId: 'rst_b1', restaurantStatus: 'placed' });
    await expectCode(call('deleteMyBusiness', { businessId: 'biz_b1' }, OWNER), 'RESTAURANT_HAS_ACTIVE_ORDERS');
    assert.ok(await get('businesses/biz_b1'), 'obyekt qoladi');
    assert.strictEqual((await get('restaurants/rst_b1')).status, 'approved');
    await db.doc('orders/o_b1').update({ restaurantStatus: 'cancelled' });
    const r = await call('deleteMyBusiness', { businessId: 'biz_b1' }, OWNER);
    assert.deepStrictEqual([r.deleted, r.restaurantClosed], [true, true]);
    assert.strictEqual(await get('businesses/biz_b1'), null);
    const d = await get('restaurants/rst_b1');
    assert.deepStrictEqual([d.status, d.closedVia], ['closed', 'business_delete']);
    const a = (await audits('restaurant_owner_close')).find((x) => x.target === 'rst_b1');
    assert.strictEqual(a.businessId, 'biz_b1');
    const again = await call('deleteMyBusiness', { businessId: 'biz_b1' }, OWNER);
    assert.strictEqual(again.deleted, false);
  });

  await check('B3 deleteMyBusiness: уланган ресторан ёпилса — унинг вакансиялари completed; жавоб шакли ўзгармаган', async () => {
    await seedRestaurant('rst_b3');
    await db.doc('businesses/biz_b3').set({ ownerId: OWNER, category: 'food', status: 'active', name: 'Kafe 3', restaurantId: 'rst_b3' });
    await db.doc('ads/rb_1').set({ type: 'work', status: 'active', authorPhone: OWNER, vacancy: { employerKey: 'restaurant:rst_b3' } });
    await db.doc('ads/rb_2').set({ type: 'work', status: 'active', authorPhone: OWNER, vacancy: { employerKey: 'restaurant:rst_x' } });
    const r = await call('deleteMyBusiness', { businessId: 'biz_b3' }, OWNER);
    assert.deepStrictEqual(Object.keys(r).sort(), ['deleted', 'ok', 'restaurantClosed']);
    assert.deepStrictEqual([r.deleted, r.restaurantClosed], [true, true]);
    const v = await get('ads/rb_1');
    assert.deepStrictEqual([v.status, v.closedReason], ['completed', 'employer_closed']);
    assert.strictEqual((await get('ads/rb_2')).status, 'active');
  });

  await check('B2 deleteMyBusiness: ресторансиз объект — аввалгидек; бегона — BUSINESS_NOT_OWNER', async () => {
    await db.doc('businesses/biz_b2').set({ ownerId: OWNER, category: 'retail', status: 'active', name: 'Do\'kon' });
    await expectCode(call('deleteMyBusiness', { businessId: 'biz_b2' }, STRANGER), 'BUSINESS_NOT_OWNER');
    const r = await call('deleteMyBusiness', { businessId: 'biz_b2' }, OWNER);
    assert.deepStrictEqual([r.deleted, r.restaurantClosed], [true, false]);
  });

  // ── 7. Объект ўчганда вакансиялари ёпилади ─────────────────────────
  await check('V1 businessProductsCascade: `business:{id}` вакансиялари completed; блокланган/бошқа иш берувчи — ўзгармайди; қайта — 0', async () => {
    await db.doc('ads/vac_1').set({ type: 'work', status: 'active', authorPhone: OWNER, vacancy: { employerKey: 'business:biz_fac' } });
    await db.doc('ads/vac_2').set({ type: 'work', status: 'blocked', authorPhone: OWNER, vacancy: { employerKey: 'business:biz_fac' } });
    await db.doc('ads/vac_3').set({ type: 'work', status: 'active', authorPhone: OWNER, vacancy: { employerKey: 'business:other' } });
    await db.doc('ads/vac_4').set({ type: 'work', status: 'inactive', authorPhone: OWNER, vacancy: { employerKey: 'business:biz_fac' } });
    await fns.businessProductsCascade.run({ data: () => ({ ownerId: OWNER }) }, { params: { businessId: 'biz_fac' } });
    assert.strictEqual((await get('ads/vac_1')).status, 'completed');
    assert.strictEqual((await get('ads/vac_1')).closedReason, 'employer_deleted');
    assert.strictEqual((await get('ads/vac_2')).status, 'blocked');
    assert.strictEqual((await get('ads/vac_3')).status, 'active');
    assert.strictEqual((await get('ads/vac_4')).status, 'completed');
  });

  // ── 2. Ўқитувчи ───────────────────────────────────────────────────
  const PROFILE = {
    fullName: 'Алиев Вали', photoUrl: '', subjects: ['math'], titles: [], centerKind: 'independent', centerName: '',
    scope: 'district', districtId: 'gurlan', lessonMode: 'offline', prices: { individualOffline: 50000 }, telegram: '', phone: '901234567',
  };
  await check('T1 tutorSetMyProfileState: hidden — карточка ва телефон олинади, audit; такрор — changed:false; active — қайтади', async () => {
    await call('tutorSaveProfile', { profile: PROFILE }, T1);
    assert.ok(await get(`tutor_cards/${T1}`));
    await expectCode(call('tutorSetMyProfileState', { state: 'hidden' }), 'UNAUTHENTICATED');
    await expectCode(call('tutorSetMyProfileState', { state: 'deleted' }, T1), 'INVALID_REQUEST');
    await expectCode(call('tutorSetMyProfileState', { state: 'hidden' }, STRANGER), 'TUTOR_NOT_FOUND');
    const h = await call('tutorSetMyProfileState', { state: 'hidden' }, T1);
    assert.deepStrictEqual([h.changed, h.listed], [true, false]);
    assert.strictEqual(await get(`tutor_cards/${T1}`), null);
    assert.strictEqual(await get(`tutor_contacts/${T1}`), null);
    assert.strictEqual((await get(`tutor_profiles/${T1}`)).ownerState, 'hidden');
    assert.strictEqual((await call('tutorSetMyProfileState', { state: 'hidden' }, T1)).changed, false);
    assert.strictEqual((await audits('tutor_owner_state')).length, 1);
    // Профилни таҳрирлаш яширинни очмайди.
    await call('tutorSaveProfile', { profile: { ...PROFILE, fullName: 'Алиев Вали Ака' } }, T1);
    assert.strictEqual(await get(`tutor_cards/${T1}`), null);
    const a = await call('tutorSetMyProfileState', { state: 'active' }, T1);
    assert.deepStrictEqual([a.changed, a.listed], [true, true]);
    assert.ok(await get(`tutor_cards/${T1}`));
    assert.ok(await get(`tutor_contacts/${T1}`));
  });

  await check('T2 tutorDeleteMyProfile: юмшоқ (профил қолади, карточка йўқ), audit; ҳолатни ўзгартириш — TUTOR_NOT_FOUND; қайта рўйхат — очилади, бепул давр ўзгармайди', async () => {
    const before = await get(`tutor_profiles/${T1}`);
    const r = await call('tutorDeleteMyProfile', {}, T1);
    assert.strictEqual(r.changed, true);
    assert.strictEqual(await get(`tutor_cards/${T1}`), null);
    const p = await get(`tutor_profiles/${T1}`);
    assert.deepStrictEqual([p.ownerState, p.listed], ['deleted', false]);
    assert.strictEqual((await call('tutorDeleteMyProfile', {}, T1)).changed, false);
    assert.strictEqual((await audits('tutor_owner_delete')).length, 1);
    await expectCode(call('tutorSetMyProfileState', { state: 'active' }, T1), 'TUTOR_NOT_FOUND');
    await expectCode(call('tutorDeleteMyProfile', {}, STRANGER), 'TUTOR_NOT_FOUND');
    const s = await call('tutorSaveProfile', { profile: PROFILE }, T1);
    assert.deepStrictEqual([s.created, s.listed], [false, true]);
    const p2 = await get(`tutor_profiles/${T1}`);
    assert.strictEqual(p2.ownerState, 'active');
    assert.strictEqual(p2.freeEndsOn, before.freeEndsOn);
    assert.ok(await get(`tutor_cards/${T1}`));
  });

  // ── 3. Улгуржи сотувчи ────────────────────────────────────────────
  await check('W1 wholesaleSellerSetSelling: сотувчи эмас — WHOLESALE_SELLER_NOT_FOUND; нотўғри — INVALID_REQUEST; очиқ буюртма — тўхтамайди', async () => {
    await db.doc(`wholesale_sellers/${OWNER}`).set({ phone: OWNER, companyName: 'Opt', approvalStatus: 'approved' });
    await db.doc('wholesale_products/wp1').set({ sellerId: OWNER, status: 'active', title: 'A' });
    await db.doc('wholesale_products/wp2').set({ sellerId: OWNER, status: 'pending', title: 'B' });
    await db.doc('wholesale_products/wp3').set({ sellerId: OWNER, status: 'inactive', title: 'C' });
    await db.doc('wholesale_products/wp5').set({ sellerId: OWNER, status: 'active', title: 'E' });
    await db.doc('wholesale_products/wp4').set({ sellerId: STRANGER, status: 'active', title: 'D' });
    await db.doc('wholesale_orders/wo1').set({ sellerId: OWNER, status: 'in_delivery' });
    await expectCode(call('wholesaleSellerSetSelling', { selling: false }, STRANGER), 'WHOLESALE_SELLER_NOT_FOUND');
    await expectCode(call('wholesaleSellerSetSelling', { selling: 'no' }, OWNER), 'INVALID_REQUEST');
    await expectCode(call('wholesaleSellerSetSelling', { selling: false }, OWNER), 'WHOLESALE_SELLER_HAS_OPEN_ORDERS');
    assert.strictEqual((await get('wholesale_products/wp1')).status, 'active');
    assert.notStrictEqual((await get(`wholesale_sellers/${OWNER}`)).sellingPaused, true);
  });

  await check('W2 тўхтатиш: active/pending → inactive (белги билан), эга яширгани ва бегона маҳсулот ўзгармайди; audit; такрор — changed:false', async () => {
    await db.doc('wholesale_orders/wo1').update({ status: 'delivered' });
    const r = await call('wholesaleSellerSetSelling', { selling: false }, OWNER);
    assert.deepStrictEqual([r.changed, r.selling, r.products], [true, false, 3]);
    assert.strictEqual((await get(`wholesale_sellers/${OWNER}`)).sellingPaused, true);
    const p1 = await get('wholesale_products/wp1');
    assert.deepStrictEqual([p1.status, p1.sellerPausePrevStatus], ['inactive', 'active']);
    assert.strictEqual((await get('wholesale_products/wp2')).sellerPausePrevStatus, 'pending');
    assert.strictEqual((await get('wholesale_products/wp3')).sellerPausePrevStatus, undefined);
    assert.strictEqual((await get('wholesale_products/wp4')).status, 'active');
    const again = await call('wholesaleSellerSetSelling', { selling: false }, OWNER);
    assert.deepStrictEqual([again.changed, again.products], [false, 0]);
    assert.strictEqual((await audits('wholesale_seller_selling')).length, 1);
  });

  await check('W3 қайта бошлаш: белгилилар тикланади; тўхтатилгандан кейин таҳрирланган фаол маҳсулот — pending; эга яширгани — inactive', async () => {
    await sleep(30);
    await db.doc('wholesale_products/wp1').update({ title: 'A2', updatedAt: FV.serverTimestamp() });
    const r = await call('wholesaleSellerSetSelling', { selling: true }, OWNER);
    assert.deepStrictEqual([r.changed, r.selling, r.products], [true, true, 3]);
    assert.strictEqual((await get('wholesale_products/wp1')).status, 'pending');
    assert.strictEqual((await get('wholesale_products/wp2')).status, 'pending');
    const p5 = await get('wholesale_products/wp5');
    assert.deepStrictEqual([p5.status, p5.sellerPausePrevStatus, p5.sellerPausedAt], ['active', undefined, undefined]);
    assert.strictEqual((await get('wholesale_products/wp3')).status, 'inactive');
    assert.strictEqual((await get(`wholesale_sellers/${OWNER}`)).sellingPaused, false);
    assert.strictEqual((await audits('wholesale_seller_selling')).length, 2);
  });

  await check('W4 соф: pausePatchOf/resumePatchOf чегаралари', async () => {
    const F = { serverTimestamp: () => 'TS', delete: () => 'DEL' };
    assert.strictEqual(pausePatchOf({ status: 'inactive' }, F), null);
    assert.strictEqual(pausePatchOf({ status: 'active', sellerPausePrevStatus: 'active' }, F), null);
    assert.deepStrictEqual(pausePatchOf({ status: 'pending' }, F), { status: 'inactive', sellerPausePrevStatus: 'pending', sellerPausedAt: 'TS' });
    assert.strictEqual(resumePatchOf({ status: 'inactive' }, F), null);
    assert.deepStrictEqual(resumePatchOf({ status: 'active', sellerPausePrevStatus: 'active' }, F), { sellerPausePrevStatus: 'DEL', sellerPausedAt: 'DEL' });
    assert.strictEqual(resumePatchOf({ status: 'inactive', sellerPausePrevStatus: 'weird' }, F).status, 'pending');
  });

  // ── 5. EV станция ────────────────────────────────────────────────
  await check('E1 evStationOwnerDelete: бегона/йўқ — EV_STATION_NOT_FOUND; эга — isActive:false, ҳужжат қолади, audit (refund 0); такрор — changed:false', async () => {
    await db.doc('ev_charging_stations/ev1').set({ createdBy: OWNER, isActive: true, listingType: 'paid', paidAmount: 350000 });
    await expectCode(call('evStationOwnerDelete', { stationId: 'ev1' }, STRANGER), 'EV_STATION_NOT_FOUND');
    await expectCode(call('evStationOwnerDelete', { stationId: 'ev_none' }, OWNER), 'EV_STATION_NOT_FOUND');
    await expectCode(call('evStationOwnerDelete', { stationId: '' }, OWNER), 'EV_STATION_ID_REQUIRED');
    const r = await call('evStationOwnerDelete', { stationId: 'ev1' }, OWNER);
    assert.strictEqual(r.changed, true);
    const s = await get('ev_charging_stations/ev1');
    assert.deepStrictEqual([s.isActive, s.ownerDeletedBy, s.paidAmount], [false, OWNER, 350000]);
    assert.ok(s.ownerDeletedAt);
    assert.strictEqual((await call('evStationOwnerDelete', { stationId: 'ev1' }, OWNER)).changed, false);
    const a = await audits('ev_station_owner_delete');
    assert.deepStrictEqual([a.length, a[0].refund, a[0].actor], [1, 0, OWNER]);
  });

  // ── 9. Кўчмас мулк расмлари (соф) ─────────────────────────────────
  await check('S1 ownAdsImageObjectOf: ўз bucket + `ads/{эга}/…` → {bucket,path}; бегона папка/bucket/хост — null', async () => {
    const B = 'demo-owner-controls.firebasestorage.app';
    const url = (bucket, p) => `https://firebasestorage.googleapis.com/v0/b/${bucket}/o/${encodeURIComponent(p)}?alt=media&token=x`;
    const canon = (x) => String(x).replace(/\D/g, '').replace(/^(\d{9})$/, '998$1');
    assert.deepStrictEqual(ownAdsImageObjectOf(url(B, `ads/${OWNER}/r1.jpg`), OWNER, canon, [B]), { bucket: B, path: `ads/${OWNER}/r1.jpg` });
    assert.deepStrictEqual(ownAdsImageObjectOf(url(B, 'ads/911000001/r1.jpg'), OWNER, canon, [B]).path, 'ads/911000001/r1.jpg');
    assert.strictEqual(ownAdsImageObjectOf(url(B, `ads/${STRANGER}/r1.jpg`), OWNER, canon, [B]), null);
    assert.strictEqual(ownAdsImageObjectOf(url('evil.appspot.com', `ads/${OWNER}/r1.jpg`), OWNER, canon, [B]), null);
    assert.strictEqual(ownAdsImageObjectOf(url(B, `profiles/${OWNER}/r1.jpg`), OWNER, canon, [B]), null);
    assert.strictEqual(ownAdsImageObjectOf(`https://example.com/v0/b/${B}/o/ads%2F${OWNER}%2Fx.jpg`, OWNER, canon, [B]), null);
    assert.strictEqual(ownAdsImageObjectOf('not a url', OWNER, canon, [B]), null);
  });

  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed}/${results.length} passed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
