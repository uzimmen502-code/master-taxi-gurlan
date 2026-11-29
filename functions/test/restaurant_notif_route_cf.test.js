/**
 * KAFE-RESTORAN — ega qarorlari 2026-11-29 (audit):
 *   (2) kuryerga olishdan OLDIN restoran → mijoz nuqtasi (eng kam oshkoralik);
 *   (3) hamma restoran xabari 3 tilda, qabul qiluvchi `appLang` iga qarab; rad sababi — KOD.
 * HAQIQIY `functions/index.js` callable'lari `.run()` orqali, Firestore Emulator.
 *
 *   firebase emulators:exec --only firestore --project demo-rest-notif \
 *     "node functions/test/restaurant_notif_route_cf.test.js"
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-rest-notif';
process.env.FUNCTIONS_EMULATOR = 'true';
process.env.DIRECTIONS_API_KEY = '';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) {
  throw new Error(`demo-* loyiha kerak, berilgan: ${process.env.GCLOUD_PROJECT}`);
}

const fns = require('../index');
const admin = require('firebase-admin');
const ledger = require('../settlement_ledger');
const ro = require('../restaurant_orders');
const i18n = require('../notif_i18n');

const db = admin.firestore();

const OWNER = '998911000001';
const CUSTOMER = '998912000001';
const COURIER_A = '998913000001'; // approved
const COURIER_T = '998913000002'; // trial (ishlaydi, lekin admin tasdiqlamagan)
const ADMIN = '998915000001';
const ACC = { [COURIER_A]: 'accNOTIF00000000A', [COURIER_T]: 'accNOTIF00000000T' };

const R_LOC = { lat: 41.8406, lng: 60.3917 }; // Gurlan
const C_LOC = { lat: 41.858637, lng: 60.391712 }; // ~2 km shimolda (6 xonali — yaxlitlash ko'rinsin)
const TARIFF = { base: 5000, perKm: 1500, nightCoef: 1.5, nightStart: 23, nightEnd: 6, roadFactor: 1.3, maxKm: 15, version: 1 };

const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });
const call = (name, data, who) => fns[name].run(data, ctxOf(who));

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.stack || e.message}`);
  }
};

async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${
    process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
async function topUp(uid, amount, key) {
  await ledger.postEntry(db, {
    idempotencyKey: `topup:${uid}:${key}`, kind: 'test_topup',
    legs: [{ account: 'admin_clearing', dr: amount }, { account: ledger.passengerCreditAccount(uid), cr: amount }],
  });
}
async function seedCourier(phone, status, appLang) {
  await db.collection('users').doc(phone).set({ role: 'user', accountId: ACC[phone], bonusBalance: 0, ...(appLang ? { appLang } : {}) });
  await db.collection('provider_capabilities').doc(ACC[phone]).set({
    identity: { accountId: ACC[phone], primaryUid: phone },
    courier: { active: true }, status: { courier: status },
  });
}
const order = async (id) => (await db.collection('orders').doc(id).get()).data() || {};
/** `notifyUserInApp` yozgan «Хабарлар» yozuvlari: shu foydalanuvchi + shu buyurtma (yaratilish tartibida). */
async function news(uid, orderId) {
  const s = await db.collection('admin_news').where('targetUserId', '==', uid).where('orderId', '==', orderId).get();
  return s.docs.map((d) => d.data()).sort((a, b) => (a.createdAt?.toMillis?.() || 0) - (b.createdAt?.toMillis?.() || 0));
}
let seq = 0;
const key = () => `notif_test_${Date.now()}_${seq += 1}`;

async function reset() {
  await clearEmulator();
  await db.collection('module_config').doc('restaurants_all').set({ restaurants: { stage: 'public', testerIds: [] } });
  await db.collection('settings').doc('restaurant_delivery').set(TARIFF);
  await db.collection('settings').doc('app').set({ restaurantAutoApprove: true });
  // Tillar: ega — uz_Latn (yangi harflar), mijoz — ru, kuryer A — sozlanmagan (= uz_Cyrl).
  await db.collection('users').doc(OWNER).set({ role: 'user', name: 'Ega', bonusBalance: 0, appLang: 'uz_Latn' });
  await db.collection('users').doc(CUSTOMER).set({ role: 'user', name: 'Mijoz Ismi', bonusBalance: 0, appLang: 'ru' });
  await db.collection('users').doc(ADMIN).set({ role: 'admin', bonusBalance: 0 });
  await seedCourier(COURIER_A, 'approved');
  await seedCourier(COURIER_T, 'trial', 'ru');
  await topUp(OWNER, 100000, 'o');
  await topUp(CUSTOMER, 100000, 'c');
}

async function registerRestaurant() {
  const r = await call('restaurantRegister', {
    name: 'Gurlan osh', legalType: 'yatt', address: 'Gurlan, markaz', ...R_LOC,
    delivery: { mode: 'ava_courier', pickup: true }, payment: { prepay: true, cash: true, cardNumber: '8600123412341234', cardHolder: 'OSHPAZ' },
    prepTimeMin: 25, minOrderAmount: 10000,
  }, OWNER);
  await db.collection('restaurants').doc(r.restaurantId).collection('menu_items').doc('osh')
    .set({ name: 'Osh', price: 40000, available: true, categoryId: 'c1', sort: 1 });
  return r.restaurantId;
}
const place = async (rid) => (await call('placeRestaurantOrder', {
  idempotencyKey: key(), restaurantId: rid, items: [{ itemId: 'osh', qty: 1 }],
  fulfillmentMode: 'delivery', foodPaymentMethod: 'prepay', deliveryPaymentMethod: 'wallet',
  address: 'Mijoz uyi, 5-xonadon', ...C_LOC, note: 'eshik oldida',
}, CUSTOMER)).orderId;

async function main() {
  await reset();
  const rid = await registerRestaurant();

  // ── (3) Xabarlar tili ────────────────────────────────────────────────
  let o1;
  await check('N1 yangi buyurtma: egaga uz_Latn (yangi harflar, eski «so\'m»/«o\'» yo\'q)', async () => {
    o1 = await place(rid);
    const n = await news(OWNER, o1);
    assert.strictEqual(n.length, 1, JSON.stringify(n));
    assert.strictEqual(n[0].title, '🍽 Yangi buyurtma');
    assert.ok(/^40 000 söm · 5 daqiqada qabul qiling$/.test(n[0].body.replace(/\s/g, ' ')), n[0].body);
    assert.strictEqual(n[0].orderType, 'restaurant');
  });

  await check('N2 qabul: mijozga ru; kuryer olishi: egaga uz_Latn, mijozga ru', async () => {
    await call('restaurantAcceptOrder', { orderId: o1, prepTimeMin: 20 }, OWNER);
    let c = await news(CUSTOMER, o1);
    assert.deepStrictEqual(c.map((x) => [x.title, x.body]), [['✅ Заказ принят', 'Готовится, ~20 мин']]);
    await call('courierClaimRestaurantOrder', { orderId: o1 }, COURIER_A);
    c = await news(CUSTOMER, o1);
    assert.deepStrictEqual(c.map((x) => x.title), ['✅ Заказ принят', '🛵 Курьер найден']);
    const o = await news(OWNER, o1);
    assert.deepStrictEqual(o.map((x) => x.title), ['🍽 Yangi buyurtma', '🛵 Kuryer biriktirildi']);
  });

  await check('N3 tayyor: kuryerga (appLang yo\'q) — uz_Cyrl standart', async () => {
    await call('restaurantMarkReady', { orderId: o1 }, OWNER);
    const k = await news(COURIER_A, o1);
    assert.deepStrictEqual(k.map((x) => [x.title, x.body]), [['🍽 Буюртма тайёр', 'Ресторандан олиб кетишингиз мумкин']]);
  });

  await check('N4 restoran rad: KOD `busy` + izoh → rejectReasonCode/rejectReason; mijozga ru sabab; kuryerga uz_Cyrl', async () => {
    await call('restaurantRejectOrder', { orderId: o1, reasonCode: 'busy', reason: 'Bugun to\'y' }, OWNER);
    const od = await order(o1);
    assert.deepStrictEqual([od.restaurantStatus, od.rejectReasonCode, od.rejectReason], ['rejected', 'busy', 'Bugun to\'y']);
    const c = await news(CUSTOMER, o1);
    assert.deepStrictEqual(c[c.length - 1].title, 'Заказ отклонён');
    assert.strictEqual(c[c.length - 1].body, 'Ресторан сейчас занят: «Bugun to\'y»');
    const k = await news(COURIER_A, o1);
    assert.deepStrictEqual(k[k.length - 1].title, 'Буюртма бекор бўлди');
  });

  await check('N5 eski ilova (faqat matn) va noto\'g\'ri kod → `other`; izohsiz — faqat tarjima', async () => {
    const o2 = await place(rid);
    await call('restaurantRejectOrder', { orderId: o2, reason: 'Gaz yo\'q' }, OWNER);
    let od = await order(o2);
    assert.deepStrictEqual([od.rejectReasonCode, od.rejectReason], ['other', 'Gaz yo\'q']);
    const o3 = await place(rid);
    await call('restaurantRejectOrder', { orderId: o3, reasonCode: 'hack<script>' }, OWNER);
    od = await order(o3);
    assert.deepStrictEqual([od.rejectReasonCode, od.rejectReason], ['other', '']);
    const c = await news(CUSTOMER, o3);
    assert.strictEqual(c[c.length - 1].body, 'Ресторан не смог принять заказ');
  });

  await check('N6 mijoz bekor: kod `customer_cancelled`, rejectReason bo\'sh (avval xom «Mijoz bekor qildi»); egaga uz_Latn', async () => {
    const o4 = await place(rid);
    await call('customerCancelRestaurantOrder', { orderId: o4 }, CUSTOMER);
    const od = await order(o4);
    assert.deepStrictEqual([od.restaurantStatus, od.rejectReasonCode, od.rejectReason], ['cancelled', 'customer_cancelled', '']);
    const n = await news(OWNER, o4);
    assert.deepStrictEqual(n[n.length - 1].body, 'Mijoz buyurtmani bekor qildi');
  });

  await check('N7 admin bekor: kod `admin_cancelled`; izoh mijozga sabab bilan (ru), izohsiz — tarjima', async () => {
    const o5 = await place(rid);
    await call('adminCancelRestaurantOrder', { orderId: o5 }, ADMIN);
    const od = await order(o5);
    assert.deepStrictEqual([od.rejectReasonCode, od.rejectReason], ['admin_cancelled', '']);
    const c = await news(CUSTOMER, o5);
    assert.deepStrictEqual(c.map((x) => [x.title, x.body]), [['Заказ отменён', 'Администратор отменил заказ']]);
    const o6 = await place(rid);
    await call('adminCancelRestaurantOrder', { orderId: o6, reason: 'Dublikat' }, ADMIN);
    assert.strictEqual((await news(CUSTOMER, o6))[0].body, 'Администратор отменил заказ: «Dublikat»');
    const n = await news(OWNER, o6);
    assert.deepStrictEqual([n[n.length - 1].title, n[n.length - 1].body], ['Buyurtma bekor qilindi (admin)', 'Administrator buyurtmani bekor qildi: «Dublikat»']);
  });

  await check('N8 taymaut: kod `timeout`, mijozga ru', async () => {
    const o7 = await place(rid);
    await db.collection('orders').doc(o7).update({ acceptDeadlineAt: admin.firestore.Timestamp.fromMillis(Date.now() - 60000) });
    await fns.expireUnacceptedRestaurantOrders.run({});
    const od = await order(o7);
    assert.deepStrictEqual([od.restaurantStatus, od.rejectReason, od.rejectReasonCode], ['rejected', 'timeout', 'timeout']);
    const c = await news(CUSTOMER, o7);
    assert.deepStrictEqual(c.map((x) => x.title), ['Ресторан не ответил']);
  });

  await check('N9 kuryer taklifi matni (FCM) — kuryer tilida, yangi lotin harflari, vykup va mijozgacha masofa', async () => {
    const latn = ro.courierOfferText('uz_Latn', { stage: 'ready', name: 'Gurlan osh', km: '1.2', fee: 8000, tripKm: '2.6', buyoutAmount: 40000 });
    assert.strictEqual(latn.title, '🍽 Tayyor buyurtma — kuryer kerak');
    assert.strictEqual(latn.body.replace(/\s/g, ' '), 'Gurlan osh · 1.2 km · yetkaziş 8 000 söm · mijozgaça 2.6 km · naqd (vykup 40 000 söm)');
    const ru = ro.courierOfferText('ru', { stage: 'accepted', name: '', km: '3.0', fee: 6000, tripKm: null, buyoutAmount: 0 });
    assert.deepStrictEqual([ru.title, ru.body.replace(/\s/g, ' ')], ['🍽 Новый заказ из ресторана', 'Ресторан · 3.0 км · доставка 6 000 сум']);
    const cyr = ro.courierOfferText('xx', { stage: 'accepted', name: 'Osh', km: '1.0', fee: 5000, tripKm: '2.0', buyoutAmount: 0 });
    assert.strictEqual(cyr.body.replace(/\s/g, ' '), 'Osh · 1.0 км · етказиш 5 000 сўм · мижозгача 2.0 км', 'номаълум тил — uz_Cyrl');
  });

  await check('N10 barcha `rest_*` xabarlari va bo\'laklari 3 tilda; uz_Latn da eski yozuv (o\' g\' sh ch) yo\'q', async () => {
    const old = /o'|g'|o‘|g‘|sh|ch/i;
    for (const [k, v] of Object.entries(i18n.MESSAGES).filter(([x]) => x.startsWith('rest_'))) {
      for (const l of i18n.LANGS) assert.ok(v[l] && v[l].title && typeof v[l].body === 'string', `${k}.${l}`);
      assert.ok(!old.test(`${v.uz_Latn.title} ${v.uz_Latn.body}`), `${k}: ${v.uz_Latn.title} ${v.uz_Latn.body}`);
    }
    for (const [k, v] of Object.entries(i18n.REST_FRAGMENTS)) {
      for (const l of i18n.LANGS) assert.ok(typeof v[l] === 'string' && v[l], `${k}.${l}`);
      assert.ok(!old.test(v.uz_Latn), `${k}: ${v.uz_Latn}`);
    }
    for (const code of ro.REJECT_REASON_CODES) assert.ok(i18n.REST_FRAGMENTS[`reason_${code}`], `reason_${code}`);
  });

  // ── (2) Kuryerga olishdan oldin restoran → mijoz nuqtasi ─────────────
  let o8;
  await check('D1 approved kuryer + joylashuv + radius ichida: mijoz nuqtasi ~110 m (3 xona), telefon/ism/manzil/izoh YO\'Q', async () => {
    o8 = await place(rid);
    await call('restaurantAcceptOrder', { orderId: o8 }, OWNER);
    const l = await call('listNearbyRestaurantOrders', { ...R_LOC }, COURIER_A);
    const x = l.orders.find((y) => y.id === o8);
    assert.ok(x, 'ro\'yxatda');
    assert.deepStrictEqual([x.dropLat, x.dropLng, x.dropHidden], [41.859, 60.392, undefined]);
    assert.deepStrictEqual([x.restaurantLat, x.restaurantLng], [R_LOC.lat, R_LOC.lng]);
    assert.ok(Number.isInteger(x.distanceMeters) && x.distanceMeters > 0, 'restoran → mijoz masofasi');
    for (const f of ['userPhone', 'phone', 'userName', 'address', 'note', 'lat', 'lng', 'items']) {
      assert.ok(!(f in x), `proeksiyada ${f} bo'lmasligi kerak`);
    }
    assert.ok(!JSON.stringify(x).includes(CUSTOMER.slice(3)), 'telefon raqami hech qayerda yo\'q');
    assert.ok(!JSON.stringify(x).includes('5-xonadon'), 'matnli manzil yo\'q');
  });

  await check('D2 joylashuv yuborilmasa — nuqta yo\'q (dropHidden), ro\'yxat ishlaydi', async () => {
    const l = await call('listNearbyRestaurantOrders', {}, COURIER_A);
    const x = l.orders.find((y) => y.id === o8);
    assert.ok(x);
    assert.deepStrictEqual([x.dropLat, x.dropLng, x.dropHidden], [undefined, undefined, true]);
  });

  await check('D3 tasdiqlanmagan (trial) kuryer — ro\'yxatni ko\'radi, lekin mijoz nuqtasi yo\'q', async () => {
    const l = await call('listNearbyRestaurantOrders', { ...R_LOC }, COURIER_T);
    const x = l.orders.find((y) => y.id === o8);
    assert.ok(x, 'trial kuryer ham ro\'yxatni ko\'radi (olish huquqi o\'zgarmadi)');
    assert.deepStrictEqual([x.dropLat, x.dropHidden], [undefined, true]);
  });

  await check('D4 radiusdan tashqari kuryer — buyurtma umuman ko\'rinmaydi; kuryer bo\'lmagan — rad', async () => {
    const far = await call('listNearbyRestaurantOrders', { lat: 41.3, lng: 69.2 }, COURIER_A);
    assert.ok(!far.orders.find((y) => y.id === o8));
    await assert.rejects(call('listNearbyRestaurantOrders', { ...R_LOC }, CUSTOMER), (e) => e.code === 'permission-denied');
  });

  await check('D5 olingandan keyin ro\'yxatdan chiqadi (aniq nuqta faqat buyurtma ishtirokchisiga)', async () => {
    await call('courierClaimRestaurantOrder', { orderId: o8 }, COURIER_A);
    const l = await call('listNearbyRestaurantOrders', { ...R_LOC }, COURIER_T);
    assert.ok(!l.orders.find((y) => y.id === o8));
  });

  const passed = results.filter(Boolean).length;
  console.log(`\n${passed}/${results.length} passed`);
  process.exit(passed === results.length ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
