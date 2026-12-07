/**
 * Диспетчер доираси «A» + «эски ҳужжат роли» тешиги + туғилган сана қулфи — firestore.rules (эга 2026-12-07).
 *
 *   firebase emulators:exec --only firestore --project demo-dispatcher-scope-rules "node test/dispatcher_scope_rules.test.js"
 *   (RULES_PATH — бошқа файл, масалан stripped build)
 *
 * Қулфланади:
 *   D  dispatcher — фақат буюртма ва курьер (orders, order_courier_live, delivery_routes, couriers,
 *      provider_presence / capabilities / documents ўқиш, users битта ҳужжат); бошқа админ бўлимлари — рад
 *   L  `callerPanelRole`: канон (998…) ҳужжат бор бўлса эски 9 хонали ҳужжатдаги рол ҳисобга олинмайди
 *   B  users.birthDate — эгаси фақат бўш бўлса ёзади; админ ўзгартиради
 *   S  settings/birthday_bonus ва settings/app.birthdayBonusAmount — клиентдан ёзилмайди (фақат CF)
 */
'use strict';
const path = require('path');
const fs = require('fs');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');

const RULES_PATH = process.env.RULES_PATH || path.join(__dirname, '..', '..', 'firestore.rules');
const [HOST, PORT] = (process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8080').split(':');

const ADMIN = '998907000001';
const SUPER = '998907000002';
const DISP = '998907000003';
const COURIER = '998907000004';
const CUSTOMER = '998907000005';
const OTHER = '998907000006';
const BYPASS = '998907000007'; // канон ҳужжатда user, эски 9 хонали ҳужжатда admin
const BYPASS_SUPER = '998907000008'; // канон ҳужжатда user, эски 9 хонали ҳужжатда superadmin
const LEGACY_ONLY = '998907000009'; // фақат эски 9 хонали ҳужжат (admin) — орқага мослик
const TSUSER = '998907000010'; // эски Timestamp birthDate

async function main() {
  const testEnv = await initializeTestEnvironment({
    projectId: process.env.GCLOUD_PROJECT || 'demo-dispatcher-scope-rules',
    firestore: { rules: fs.readFileSync(RULES_PATH, 'utf8'), host: HOST, port: Number(PORT) },
  });
  console.log(`rules: ${RULES_PATH}`);
  const results = [];
  const check = async (n, fn) => {
    try { await fn(); results.push(true); console.log(`PASS - ${n}`); } catch (e) { results.push(false); console.log(`FAIL - ${n} :: ${e.message}`); }
  };
  const ctx = (phone) => testEnv.authenticatedContext(`uid_${phone}`, { phone_number: `+${phone}` }).firestore();
  const adm = ctx(ADMIN);
  const sup = ctx(SUPER);
  const disp = ctx(DISP);
  const cust = ctx(CUSTOMER);
  const other = ctx(OTHER);

  await testEnv.clearFirestore();
  await testEnv.withSecurityRulesDisabled(async (c) => {
    const db = c.firestore();
    await db.doc(`users/${ADMIN}`).set({ role: 'admin' });
    await db.doc(`users/${SUPER}`).set({ role: 'superadmin' });
    await db.doc(`users/${DISP}`).set({ role: 'dispatcher' });
    await db.doc(`users/${COURIER}`).set({ role: 'user', name: 'Kuryer' });
    await db.doc(`users/${CUSTOMER}`).set({ role: 'user', name: 'Mijoz', birthDate: '1990-05-10' });
    await db.doc(`users/${OTHER}`).set({ role: 'user', name: 'Boshqa' });
    await db.doc(`users/${BYPASS}`).set({ role: 'user' });
    await db.doc(`users/${BYPASS.slice(3)}`).set({ role: 'admin' });
    await db.doc(`users/${BYPASS_SUPER}`).set({ role: 'user' });
    await db.doc(`users/${BYPASS_SUPER.slice(3)}`).set({ role: 'superadmin' });
    await db.doc(`users/${LEGACY_ONLY.slice(3)}`).set({ role: 'admin' });
    await db.doc(`users/${TSUSER}`).set({ role: 'user', birthDate: new Date('1985-03-03T00:00:00Z') });
    await db.doc('orders/o1').set({ userPhone: CUSTOMER, type: 'bread', status: 'new', fulfillmentStatus: 'pending' });
    await db.doc('order_courier_live/o1').set({ orderId: 'o1', lat: 41, lng: 60 });
    await db.doc('delivery_routes/r1').set({ courierId: COURIER, status: 'ready', orderIds: ['o1'] });
    await db.doc(`couriers/${COURIER}`).set({ isOnline: true, name: 'K', phone: COURIER });
    await db.doc(`provider_presence/${COURIER}`).set({ isOnline: true });
    await db.doc('provider_capabilities/acc1').set({ status: { courier: 'approved' } });
    await db.doc(`courier_documents/${COURIER}`).set({ passport: 'x' });
    await db.doc('carpet_wash_orders/w1').set({ customerPhone: CUSTOMER, status: 'new' });
    await db.doc('trips/t1').set({ taxiType: 'local', status: 'searching', userPhone: CUSTOMER });
    await db.doc('intercity_trips/i1').set({ from: 'a' });
    await db.doc('payout_requests/p1').set({ userPhone: CUSTOMER, amount: 1000, status: 'pending' });
    await db.doc('support_chats/s1').set({ userPhone: CUSTOMER });
    await db.doc('birthdate_change_requests/b1').set({ userId: CUSTOMER, status: 'pending' });
    await db.doc('settings/app').set({ x: 1, birthdayBonusAmount: 10000 });
    await db.doc('geo_regions/r1').set({ name: 'X' });
    await db.doc(`admin_section_grants/${DISP}`).set({ sections: ['all_orders'] });
    await db.doc('order_index/o1').set({ orderId: 'o1' });
  });

  // ── D. dispatcher: буюртма ва курьер — ҳа ─────────────────────────────
  await check('D1 dispatcher: buyurtmani o\'qiydi va status maydonlarini yozadi', async () => {
    await assertSucceeds(disp.doc('orders/o1').get());
    await assertSucceeds(disp.collection('orders').where('status', '==', 'new').get());
    await assertSucceeds(disp.doc('orders/o1').update({ status: 'accepted', updatedAt: new Date() }));
  });
  await check('D2 dispatcher: kuryer jonli joyi, reys (o\'qish/yaratish/yangilash), couriers', async () => {
    await assertSucceeds(disp.doc('order_courier_live/o1').get());
    await assertSucceeds(disp.doc('delivery_routes/r1').get());
    await assertSucceeds(disp.doc('delivery_routes/r2').set({ courierId: COURIER, status: 'ready', orderIds: [] }));
    await assertSucceeds(disp.doc('delivery_routes/r1').update({ status: 'active' }));
    await assertSucceeds(disp.doc(`couriers/${COURIER}`).get());
    await assertSucceeds(disp.doc(`couriers/${COURIER}`).update({ isOnline: false }));
  });
  await check('D3 dispatcher: provider_presence / capabilities / courier_documents — faqat o\'qish', async () => {
    await assertSucceeds(disp.doc(`provider_presence/${COURIER}`).get());
    await assertSucceeds(disp.doc('provider_capabilities/acc1').get());
    await assertSucceeds(disp.doc(`courier_documents/${COURIER}`).get());
    await assertFails(disp.doc('provider_capabilities/acc1').update({ status: { courier: 'suspended' } }));
    await assertFails(disp.doc(`courier_documents/${COURIER}`).delete());
    await assertFails(disp.doc(`provider_presence/${COURIER}`).delete());
  });
  await check('D4 dispatcher: users — bitta hujjat (get) ha, ro\'yxat (list) yo\'q, yozish yo\'q', async () => {
    await assertSucceeds(disp.doc(`users/${COURIER}`).get());
    await assertFails(disp.collection('users').limit(10).get());
    await assertFails(disp.doc(`users/${CUSTOMER}`).update({ name: 'X' }));
  });
  await check('D5 dispatcher: gilam buyurtmasi (isStaff) va «Barcha buyurtmalar» (grant bilan) — ha', async () => {
    await assertSucceeds(disp.doc('carpet_wash_orders/w1').get());
    await assertSucceeds(disp.doc('order_index/o1').get());
  });
  await check('D6 dispatcher: boshqa admin bo\'limlari — rad (geo, settings, payout, support, birthdate so\'rovi, taksi)', async () => {
    await assertFails(disp.doc('geo_regions/r1').update({ name: 'Y' }));
    await assertFails(disp.doc('settings/app').set({ y: 1 }, { merge: true }));
    await assertFails(disp.doc('payout_requests/p1').get());
    await assertFails(disp.doc('support_chats/s1').get());
    await assertFails(disp.doc('birthdate_change_requests/b1').get());
    await assertFails(disp.doc('birthdate_change_requests/b1').update({ status: 'approved' }));
    await assertFails(disp.doc('trips/t1').get());
    await assertFails(disp.doc('intercity_trips/i1').get());
    await assertFails(disp.doc('orders/o1/payment_events/e1').get());
    await assertFails(disp.doc('orders/o1/private/courier_payout').get());
  });
  await check('D7 admin/superadmin — o\'zgarmadi (to\'liq)', async () => {
    await assertSucceeds(adm.doc('geo_regions/r1').update({ name: 'Y' }));
    await assertSucceeds(adm.collection('users').limit(10).get());
    await assertSucceeds(adm.doc('payout_requests/p1').get());
    await assertSucceeds(adm.doc('trips/t1').get());
    await assertSucceeds(adm.doc('orders/o1').get());
    await assertSucceeds(sup.doc('settings/anomaly_settings').set({ a: 1 }, { merge: true }));
  });

  // ── L. Эски ҳужжат роли тешиги ───────────────────────────────────────
  await check('L1 kanon hujjatda user + eski 9 xonali hujjatda admin — admin EMAS', async () => {
    const b = ctx(BYPASS);
    await assertFails(b.doc('geo_regions/r1').update({ name: 'Z' }));
    await assertFails(b.collection('users').limit(5).get());
    await assertFails(b.doc('orders/o1').get());
  });
  await check('L2 kanon hujjatda user + eski hujjatda superadmin — superadmin EMAS', async () => {
    await assertFails(ctx(BYPASS_SUPER).doc('settings/anomaly_settings').set({ a: 2 }, { merge: true }));
  });
  await check('L3 faqat eski 9 xonali hujjat (kanon yo\'q) — eski rol ishlaydi (orqaga moslik)', async () => {
    await assertSucceeds(ctx(LEGACY_ONLY).doc('geo_regions/r1').update({ name: 'W' }));
  });

  // ── B. Туғилган сана қулфи ────────────────────────────────────────────
  await check('B1 egasi: bo\'sh birthDate ni bir marta yozadi', async () => {
    await assertSucceeds(other.doc(`users/${OTHER}`).set({ birthDate: '1995-01-02' }, { merge: true }));
  });
  await check('B2 egasi: mavjud birthDate ni o\'zgartira olmaydi (bonus «oynasi»ni tanlash yopiq)', async () => {
    await assertFails(other.doc(`users/${OTHER}`).set({ birthDate: '1995-12-07' }, { merge: true }));
    await assertFails(cust.doc(`users/${CUSTOMER}`).update({ birthDate: '' }));
    await assertFails(ctx(TSUSER).doc(`users/${TSUSER}`).update({ birthDate: '2000-12-07' }));
  });
  await check('B3 egasi: o\'sha qiymat qayta (onboarding merge) va boshqa maydonlar — ha', async () => {
    await assertSucceeds(cust.doc(`users/${CUSTOMER}`).set({ birthDate: '1990-05-10', name: 'Yangi' }, { merge: true }));
    await assertSucceeds(cust.doc(`users/${CUSTOMER}`).update({ gender: 'male' }));
  });
  await check('B4 admin: birthDate ni o\'zgartiradi (so\'rovni tasdiqlash); dispatcher — yo\'q', async () => {
    await assertSucceeds(adm.doc(`users/${CUSTOMER}`).set({ birthDate: '1990-05-11' }, { merge: true }));
    await assertFails(disp.doc(`users/${CUSTOMER}`).set({ birthDate: '1990-05-12' }, { merge: true }));
  });

  // ── S. Бонус суммаси — фақат CF ──────────────────────────────────────
  await check('S1 settings/birthday_bonus: admin ham yozolmaydi; settings/app.birthdayBonusAmount ham', async () => {
    await assertFails(adm.doc('settings/birthday_bonus').set({ amount: 999999, version: 9 }));
    await assertFails(adm.doc('settings/app').set({ birthdayBonusAmount: 999999 }, { merge: true }));
  });
  await check('S2 settings/app boshqa kalitlari — admin yozadi (regressiya yo\'q)', async () => {
    await assertSucceeds(adm.doc('settings/app').set({ y: 2 }, { merge: true }));
    await assertSucceeds(cust.doc('settings/app').get());
  });

  await testEnv.cleanup();
  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
