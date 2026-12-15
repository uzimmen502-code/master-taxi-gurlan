/**
 * HISOBNI O'CHIRISH — yakuniy qadamlar: ochiq kontent, provayder/chat, shaxsiy maydonlarni tozalash
 * (`account_deletion_content.js`), Firestore Emulator.
 *
 *   firebase emulators:exec --only firestore --project demo-acct-del-content \
 *     "node test/account_deletion_content_cf.test.js"
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-acct-del-content';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const admin = require('firebase-admin');
admin.initializeApp({ projectId: process.env.GCLOUD_PROJECT });
const db = admin.firestore();
const core = require('../account_deletion_core');
const { createAccountDeletion } = require('../account_deletion');
const { createHider } = require('../account_deletion_hide');

const U = '998901112233';
const U9 = '901112233';
const OTHER = '998907776655';
const DAY = 24 * 60 * 60 * 1000;
const T0 = 1_800_000_000_000;
let T = T0;
const storage = [];
const storagePaths = [];

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.message}`);
  }
};
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
const exists = async (p) => (await db.doc(p).get()).exists;
const data = async (p) => (await db.doc(p).get()).data();
const count = async (p) => (await db.collection(p).get()).size;
const svc = () => createAccountDeletion({
  db, admin, now: () => T, log: () => {},
  auth: { getUserByPhoneNumber: async () => { const e = new Error('nf'); e.code = 'auth/user-not-found'; throw e; }, deleteUser: async () => {} },
  hiders: [createHider({ db, admin })],
  deleteStoragePrefix: async (p) => { storage.push(p); },
  deleteStoragePath: async (p) => { storagePaths.push(p); },
});
const step = (s, name) => s.STEPS.find((x) => x.name === name);

async function seed() {
  T = T0;
  storage.length = 0;
  storagePaths.length = 0;
  await clearEmulator();
  await db.collection('settings').doc('account_deletion').set({ enabled: true });
  await db.collection('users').doc(U).set({ role: 'user', phone: `+${U}`, realtyOwnerKey: 'rk1', bonusBalance: 0 });
  await db.collection('users').doc(OTHER).set({ role: 'user', phone: `+${OTHER}`, bonusBalance: 0 });
  // ochiq kontent
  await db.collection('ads').doc('a1').set({ ownerId: U, status: 'active' });
  await db.collection('ads').doc('a4').set({ authorPhone: U9, status: 'active', type: 'work' });
  await db.collection('ads').doc('aX').set({ ownerId: OTHER, status: 'active' });
  await db.collection('tv_clips').doc('c1').set({ ownerPhone: U, status: 'active' });
  await db.collection('tv_clips').doc('c1').collection('comments').doc('k1').set({ authorPhone: OTHER, text: 'zo\'r' });
  await db.collection('tv_clips').doc('c3').set({ ownerPhone: U9, status: 'active' });
  await db.collection('tv_clips').doc('cX').set({ ownerPhone: OTHER, status: 'active' });
  await db.collection('tv_shop_items').doc('i1').set({ ownerPhone: U, status: 'active' });
  await db.collection('tv_shop_items').doc('iX').set({ ownerPhone: OTHER, status: 'active' });
  await db.collection('businesses').doc('b1').set({ ownerId: U, name: 'Avto' });
  await db.collection('businesses').doc('bX').set({ ownerId: OTHER, name: 'Boshqa' });
  await db.collection('yuk_listings').doc('y1').set({ ownerId: U, status: 'active' });
  await db.collection('yuk_local_drivers').doc('yl1').set({ ownerId: U });
  await db.collection('realty_listings').doc('r1').set({ ownerKey: 'rk1', status: 'active' });
  await db.collection('realty_listings').doc('r1').collection('private').doc('detail').set({ phone: U, lat: 41.1 });
  await db.collection('realty_listings').doc('rX').set({ ownerKey: 'rk_other', status: 'active' });
  await db.collection('wholesale_products').doc('w1').set({ sellerId: U, status: 'active' });
  await db.collection('wholesale_products').doc('wX').set({ sellerId: OTHER, status: 'active' });
  await db.collection('tv_shops').doc(U).set({ ownerPhone: U, name: 'Do\'kon' });
  // aniq olib ketish nuqtasi — private (ega 2026-11-16); U9 — virtual ota (eski 9 raqamli id)
  await db.collection('tv_shops').doc(U).collection('private').doc('pickup').set({ lat: 41.84, lng: 60.39, address: 'aniq' });
  await db.collection('tv_shops').doc(U9).collection('private').doc('pickup').set({ lat: 41.84, lng: 60.39, address: 'eski' });
  await db.collection('tv_shops').doc(OTHER).collection('private').doc('pickup').set({ lat: 41.5, lng: 60.6, address: 'begona' });
  await db.collection('tv_public_profiles').doc(U).set({ name: 'Ali' });
  await db.collection('tv_public_profiles').doc(U).collection('followers').doc(OTHER).set({ at: 1 });
  await db.collection('tv_public_profiles').doc(OTHER).set({ name: 'Vali' });
  await db.collection('wholesale_sellers').doc(U).set({ phone: U, address: 'Gurlan' });
  await db.collection('ev_charging_stations').doc('e1').set({ createdBy: U, isActive: true, name: 'Stansiya' });
  await db.collection('ev_charging_stations').doc('e2').set({ createdBy: OTHER, isActive: true });
  // provayder va chat
  await db.collection('drivers').doc(U).set({ name: 'Ali', fcmToken: 't' });
  await db.collection('drivers').doc(OTHER).set({ name: 'Vali' });
  await db.collection('queue').doc(U).set({ driverPhone: U, isActive: true });
  await db.collection('driver_requests').doc(U).set({ passport: 'AA123' });
  await db.collection('couriers').doc(U).set({ name: 'Ali' });
  await db.collection('intercity_drivers').doc(U).set({ isActive: true });
  await db.collection('intercity_drivers').doc(U).collection('clients').doc(OTHER).set({ n: 1 });
  await db.collection('provider_presence').doc(U).set({ isOnline: false });
  await db.collection('schedules').doc('s1').set({ driverId: U, isActive: true });
  await db.collection('schedules').doc('sX').set({ driverId: OTHER, isActive: true });
  await db.collection('support_chats').doc(U).set({ userPhone: U });
  await db.collection('support_chats').doc(U).collection('messages').doc('m1').set({ text: 'salom' });
  await db.collection('support_chats').doc(OTHER).set({ userPhone: OTHER });
  await db.collection('relatives').doc(U).collection('people').doc('p1').set({ name: 'Aka', phone: '998900000001' }); // virtual ota
  // yozuvlar (shaxsiy maydonlar)
  await db.collection('orders').doc('o1').set({ userPhone: U, status: 'completed', userName: 'Ali', address: 'Gurlan 5', note: 'eshik', total: 10000, phone: U });
  await db.collection('orders').doc('oX').set({ userPhone: OTHER, status: 'completed', userName: 'Vali', address: 'Xiva' });
  await db.collection('trips').doc('t1').set({ userPhone: U, status: 'completed', userName: 'Ali', fromAddr: 'A', toAddr: 'B', acceptedDriverName: 'Haydovchi', acceptedDriverPhone: OTHER, price: 5000 });
  await db.collection('trips').doc('t2').set({ userPhone: OTHER, driverId: U, status: 'completed', userName: 'Vali', fromAddr: 'C', acceptedDriverName: 'Ali', acceptedDriverPhone: U, acceptedDriverCar: 'Damas', acceptedDriverPlate: '90A' });
  await db.collection('trips').doc('t3').set({ userPhone: OTHER, acceptedDriverId: U, status: 'completed', acceptedDriverName: 'Ali', acceptedDriverPhone: U });
  await db.collection('restaurant_bookings').doc('rb1').set({ userPhone: U, status: 'completed', userName: 'Ali' });
  await db.collection('wallet_topup_requests').doc('tp1').set({ uid: U, status: 'credited', amount: 50000, telegramUserId: '1', telegramChatId: '2', telegramUsername: 'ali' });
  await db.collection('wallet_withdraw_requests').doc('wd1').set({ uid: U, status: 'paid', amount: 20000, payoutCardNumber: '8600123412341234', payoutCardHolder: 'ALI', telegramUserId: '1' });
}

async function main() {
  await seed();

  await check('K1 to\'liq ijro: ochiq kontent o\'chadi, begonaniki qoladi, ost-kolleksiyalar bilan', async () => {
    const s = svc();
    await s.request(U);
    T = T0 + 11 * DAY;
    const r = await s.execute(U);
    assert.strictEqual(r.status, 'DONE', JSON.stringify(r));
    for (const p of ['ads/a1', 'ads/a4', 'tv_clips/c1', 'tv_clips/c1/comments/k1', 'tv_clips/c3', 'tv_shop_items/i1', 'businesses/b1',
      'yuk_listings/y1', 'yuk_local_drivers/yl1', 'realty_listings/r1', 'realty_listings/r1/private/detail', 'wholesale_products/w1',
      `tv_shops/${U}`, `tv_shops/${U}/private/pickup`, `tv_shops/${U9}/private/pickup`,
      `tv_public_profiles/${U}`, `tv_public_profiles/${U}/followers/${OTHER}`, `wholesale_sellers/${U}`]) {
      assert.strictEqual(await exists(p), false, `${p} o'chmadi`);
    }
    for (const p of ['ads/aX', 'tv_clips/cX', 'tv_shop_items/iX', 'businesses/bX', 'realty_listings/rX', 'wholesale_products/wX',
      `tv_shops/${OTHER}/private/pickup`, `tv_public_profiles/${OTHER}`, `drivers/${OTHER}`, 'schedules/sX', `support_chats/${OTHER}`, 'orders/oX']) {
      assert.strictEqual(await exists(p), true, `begona ${p} o'chib ketdi`);
    }
  });

  await check('K2 Storage prefikslari (ikki shakl) so\'raladi', () => {
    for (const p of [`ads/${U}/`, `ads/${U9}/`, `wholesale_products/${U}/`, `profiles/${U}/`, `relatives/${U}/`,
      `tv_clips/${U}/`, `tv_profile/${U}/`, `tv_shop/${U}/`]) {
      assert.ok(storage.includes(p), `${p} yo'q: ${storage.join(',')}`);
    }
  });

  await check('K2b telefonsiz uid papkalari (ega 2026-12-15): tv_clips_u/<uid>/, tv_profile_u/<uid>/ so\'raladi; Auth yozuvi yo\'q — so\'ralmaydi', async () => {
    const UID = 'Xq7PzR2mK9bT4wLs8VnD3cYh1J0a';
    assert.ok(!storage.some((p) => p.startsWith('tv_clips_u/') || p.startsWith('tv_profile_u/')),
      `Auth yozuvi yo'q — uid papka so'ralmasin: ${storage.join(',')}`);
    const prefixes = [];
    const withUid = createAccountDeletion({
      db, admin, now: () => T, log: () => {},
      auth: { getUserByPhoneNumber: async (e164) => ({ uid: e164 === `+${U}` ? UID : 'boshqa' }), deleteUser: async () => {} },
      hiders: [createHider({ db, admin })],
      deleteStoragePrefix: async (p) => { prefixes.push(p); },
      deleteStoragePath: async () => {},
    });
    const identity = await core.resolveIdentity(db, U);
    await step(withUid, 'delete_public_content').run({ identity, uid: U });
    assert.ok(prefixes.includes(`tv_clips_u/${UID}/`) && prefixes.includes(`tv_profile_u/${UID}/`), prefixes.join(','));
    // Махфийлик 2-қисм S1 (эга 2026-12-15): кўчирилган маҳсулот расмлари ҳам.
    assert.ok(prefixes.includes(`tv_shop_u/${UID}/`), prefixes.join(','));
    assert.ok(!prefixes.some((p) => p.includes('boshqa')));
  });

  await check('K3 EV stansiya: qoladi, egalik olinadi, yashirilgan bo\'lsa qayta faol; begonaniki tegilmaydi', async () => {
    const e1 = await data('ev_charging_stations/e1');
    assert.strictEqual(e1.createdBy, '');
    assert.strictEqual(e1.isActive, true);
    assert.ok(!('hiddenByAccountDeletion' in e1));
    assert.strictEqual(e1.name, 'Stansiya');
    assert.strictEqual((await data('ev_charging_stations/e2')).createdBy, OTHER);
  });

  await check('K4 provayder/chat/qarindosh: o\'chadi (virtual ota ost-kolleksiyasi ham), begonaniki qoladi', async () => {
    for (const p of [`drivers/${U}`, `queue/${U}`, `driver_requests/${U}`, `couriers/${U}`, `intercity_drivers/${U}`,
      `intercity_drivers/${U}/clients/${OTHER}`, `provider_presence/${U}`, 'schedules/s1', `support_chats/${U}`,
      `support_chats/${U}/messages/m1`, `relatives/${U}/people/p1`]) {
      assert.strictEqual(await exists(p), false, `${p} o'chmadi`);
    }
  });

  await check('K5 yozuvlar anonimlashadi: shaxsiy maydonlar ketadi, moliyaviy kalit va summalar qoladi', async () => {
    const o = await data('orders/o1');
    for (const f of ['userName', 'address', 'note']) assert.ok(!(f in o), `orders.${f} qoldi`);
    assert.strictEqual(o.userPhone, U);
    assert.strictEqual(o.total, 10000);
    const t1 = await data('trips/t1');
    for (const f of ['userName', 'fromAddr', 'toAddr']) assert.ok(!(f in t1), `trips.t1.${f} qoldi`);
    assert.strictEqual(t1.acceptedDriverName, 'Haydovchi'); // begona haydovchi ma'lumoti tegilmadi
    assert.strictEqual(t1.price, 5000);
    const t2 = await data('trips/t2');
    for (const f of ['acceptedDriverName', 'acceptedDriverPhone', 'acceptedDriverCar', 'acceptedDriverPlate']) {
      assert.ok(!(f in t2), `trips.t2.${f} qoldi`);
    }
    assert.strictEqual(t2.userName, 'Vali'); // yo'lovchining (begona) ismi tegilmadi
    assert.ok(!('acceptedDriverName' in (await data('trips/t3'))));
    assert.ok(!('userName' in (await data('restaurant_bookings/rb1'))));
    const tp = await data('wallet_topup_requests/tp1');
    assert.ok(!('telegramUsername' in tp) && !('telegramChatId' in tp) && tp.amount === 50000);
    const wd = await data('wallet_withdraw_requests/wd1');
    assert.ok(!('payoutCardNumber' in wd) && !('payoutCardHolder' in wd) && wd.amount === 20000);
    // begona yozuv tegilmadi
    assert.strictEqual((await data('orders/oX')).address, 'Xiva');
  });

  await check('K6 qadamlarni qayta ishga tushirish (idempotent): xato yo\'q, 2-marta o\'zgarish 0', async () => {
    const s = svc();
    const identity = await core.resolveIdentity(db, U);
    const a = await step(s, 'anonymize_records').run({ identity, uid: U });
    assert.deepStrictEqual(Object.values(a).reduce((x, y) => x + y, 0), 0);
    const b = await step(s, 'delete_public_content').run({ identity, uid: U });
    assert.strictEqual(b.ads + b.tvClips + b.businesses + b.realty, 0);
    await step(s, 'delete_provider_and_support').run({ identity, uid: U });
    await step(s, 'release_ev_stations').run({ identity, uid: U });
  });

  await check('K7 sahifalash: 450 ta e\'lon va 450 ta buyurtma — hammasi o\'chadi/tozalanadi (kursor adashmaydi)', async () => {
    await seed();
    for (let i = 0; i < 450; i += 400) {
      const b = db.batch();
      for (let j = i; j < Math.min(i + 400, 450); j++) {
        b.set(db.collection('ads').doc(`bulk${j}`), { ownerId: U, status: 'active' });
        b.set(db.collection('orders').doc(`bo${j}`), { userPhone: U, status: 'completed', userName: 'Ali', address: 'x' });
      }
      await b.commit();
    }
    const s = svc();
    const identity = await core.resolveIdentity(db, U);
    const del = await step(s, 'delete_public_content').run({ identity, uid: U });
    assert.ok(del.ads >= 451, `o'chirilgan e'lonlar: ${del.ads}`);
    assert.strictEqual((await db.collection('ads').where('ownerId', '==', U).get()).size, 0);
    const an = await step(s, 'anonymize_records').run({ identity, uid: U });
    assert.ok(an.orders >= 451, `tozalangan buyurtmalar: ${an.orders}`);
    const left = (await db.collection('orders').where('userPhone', '==', U).get()).docs.filter((d) => 'userName' in d.data() || 'address' in d.data());
    assert.strictEqual(left.length, 0);
    assert.strictEqual((await db.collection('ads').doc('aX').get()).exists, true);
  });

  // S2 (audit 2026-12-07): jamoa a'zosi kompaniya kalitini ulashadi (`addRealtyTeamMember`) — uning hisobi
  // o'chirilsa kompaniya e'lonlari o'chmasligi va so'rov paytida yashirilmasligi kerak.
  await check('K8 S2 jamoa a\'zosi o\'chirilsa kompaniya e\'lonlari QOLADI (yashirilmaydi ham); a\'zo jamoadan chiqadi', async () => {
    await seed();
    await db.collection('users').doc(U).set({ role: 'user', phone: `+${U}`, realtyOwnerKey: 'rk_company', realtyTeamOwner: OTHER, bonusBalance: 0 });
    await db.collection('users').doc(OTHER).set({ role: 'user', phone: `+${OTHER}`, realtyOwnerKey: 'rk_company', bonusBalance: 0 });
    await db.collection('realty_listings').doc('rC1').set({ ownerKey: 'rk_company', status: 'active' });
    await db.collection('realty_listings').doc('rC2').set({ ownerKey: 'rk_company', status: 'active' });
    assert.deepStrictEqual((await core.resolveIdentity(db, U)).realtyOwnerKeys, []);
    const s = svc();
    await s.request(U);
    for (const id of ['rC1', 'rC2']) {
      const d = await data(`realty_listings/${id}`);
      assert.strictEqual(d.status, 'active', `${id} so'rovda yashirildi`);
      assert.ok(!('hiddenByAccountDeletion' in d));
    }
    T = T0 + 11 * DAY;
    assert.strictEqual((await s.execute(U)).status, 'DONE');
    for (const id of ['rC1', 'rC2']) assert.strictEqual((await data(`realty_listings/${id}`)).status, 'active', `${id} o'chdi`);
    const shell = await data(`users/${U}`);
    assert.ok(!('realtyOwnerKey' in shell) && !('realtyTeamOwner' in shell), 'a\'zo jamoada qoldi');
    assert.strictEqual((await data(`users/${OTHER}`)).realtyOwnerKey, 'rk_company'); // kompaniya egasi tegilmadi
  });

  await check('K9 S2 chegara: realtyTeamOwner = o\'zi (9 xonali shakl) yoki yo\'q — o\'z kaliti hisoblanadi; buzuq qiymat — kalit olinmaydi', async () => {
    await seed();
    await db.collection('users').doc(U).set({ role: 'user', phone: `+${U}`, realtyOwnerKey: 'rk1', realtyTeamOwner: U9 });
    assert.deepStrictEqual((await core.resolveIdentity(db, U)).realtyOwnerKeys, ['rk1']);
    await db.collection('users').doc(U).set({ role: 'user', phone: `+${U}`, realtyOwnerKey: 'rk1', realtyTeamOwner: '' });
    assert.deepStrictEqual((await core.resolveIdentity(db, U)).realtyOwnerKeys, ['rk1']);
    await db.collection('users').doc(U).set({ role: 'user', phone: `+${U}`, realtyOwnerKey: 'rk1', realtyTeamOwner: 'xyz' });
    assert.deepStrictEqual((await core.resolveIdentity(db, U)).realtyOwnerKeys, []);
  });

  // S4 (audit 2026-12-07): o'qituvchi profili (tutors.js) hisob o'chirilganda.
  const TS = admin.firestore.Timestamp;
  const tutorProfile = (id) => ({
    tutorId: id, fullName: 'Ali Valiyev', photoUrl: `https://x/profiles/${id}/t.jpg`, centerKind: 'center', centerName: 'Bilim',
    telegram: { kind: 'public', username: 'ali_math', url: 'https://t.me/ali_math' }, phone: id, certificates: [{ subject: 'math', score: 'C1' }],
    tg: { status: 'ok', subscribers: 120 }, tgNextCheckAt: TS.fromMillis(T0), subjects: ['math'], scope: 'district', districtId: 'd1',
    adminState: 'active', ownerState: 'active', listed: true, freeMonths: 3, freeUntil: TS.fromMillis(T0 + 90 * DAY), freeEndsOn: '2027-03-15', paidUntil: null,
  });
  await check('K10 S4 o\'qituvchi: karta/telefon/statistika o\'chadi, profildan PII olinadi, bepul davr qoladi; begonaniki tegilmaydi; takror — 0', async () => {
    await seed();
    for (const id of [U, OTHER]) {
      await db.collection('tutor_profiles').doc(id).set(tutorProfile(id));
      await db.collection('tutor_cards').doc(id).set({ tutorId: id, fullName: 'X', listKeys: ['math|all'] });
      await db.collection('tutor_contacts').doc(id).set({ phone: id });
      await db.collection('tutor_stats').doc(id).set({ views: 5 });
    }
    const s = svc();
    await s.request(U);
    T = T0 + 11 * DAY;
    assert.strictEqual((await s.execute(U)).status, 'DONE');
    for (const p of [`tutor_cards/${U}`, `tutor_contacts/${U}`, `tutor_stats/${U}`]) assert.strictEqual(await exists(p), false, `${p} qoldi`);
    const p = await data(`tutor_profiles/${U}`);
    for (const f of ['fullName', 'photoUrl', 'centerName', 'telegram', 'phone', 'certificates', 'tg', 'tgNextCheckAt']) {
      assert.ok(!(f in p), `tutor_profiles.${f} qoldi`);
    }
    assert.strictEqual(p.ownerState, 'deleted');
    assert.strictEqual(p.listed, false);
    assert.strictEqual(p.freeUntil.toMillis(), T0 + 90 * DAY, 'bepul davr (telefonga bir marta) yo\'qoldi');
    assert.strictEqual(p.freeEndsOn, '2027-03-15');
    assert.ok(p.piiRedactedAt);
    const ev = (await db.collection('tutor_events').where('tutorId', '==', U).get()).docs.map((d) => d.data());
    assert.strictEqual(ev.length, 1);
    assert.strictEqual(ev[0].type, 'account_deleted');
    assert.ok(ev[0].fields.includes('fullName') && !JSON.stringify(ev[0]).includes('Ali Valiyev'), 'hodisada PII qiymati');
    // begona
    assert.strictEqual((await data(`tutor_profiles/${OTHER}`)).fullName, 'Ali Valiyev');
    for (const p2 of [`tutor_cards/${OTHER}`, `tutor_contacts/${OTHER}`, `tutor_stats/${OTHER}`]) assert.strictEqual(await exists(p2), true);
    // takror
    const identity = await core.resolveIdentity(db, U);
    const again = await step(s, 'redact_tutor_profile').run({ identity, uid: U });
    assert.deepStrictEqual(again, { profiles: 0, cards: 0, contacts: 0, stats: 0 });
    assert.strictEqual((await db.collection('tutor_events').where('tutorId', '==', U).get()).size, 1);
  });

  await check('K11 S4 chegara: o\'qituvchi profili yo\'q — xato yo\'q, 0; o\'zi o\'chirgan (ownerState deleted) lekin PII bor — tozalanadi', async () => {
    await seed();
    const s = svc();
    const identity = await core.resolveIdentity(db, U);
    assert.deepStrictEqual(await step(s, 'redact_tutor_profile').run({ identity, uid: U }), { profiles: 0, cards: 0, contacts: 0, stats: 0 });
    await db.collection('tutor_profiles').doc(U).set({ ...tutorProfile(U), ownerState: 'deleted', listed: false });
    const r = await step(s, 'redact_tutor_profile').run({ identity, uid: U });
    assert.strictEqual(r.profiles, 1);
    assert.ok(!('fullName' in (await data(`tutor_profiles/${U}`))));
  });

  // Эга 2026-12-07: гилам/сут/мой буюртмаларидан шахсий майдонлар (телефон ҳам) олинади, ёзув ва пул қолади.
  const carpet = (phone, extra = {}) => ({
    customerId: phone, customerPhone: phone, customerName: 'Ali', pickupAddress: 'Gurlan, Navoiy 5', note: 'eshik oldida',
    pickupLat: 41.84, pickupLng: 60.39, carpetCount: 3, finalPrice: 45000, status: 'completed', pickupCourierId: OTHER,
    returnCourierId: OTHER, courierPayout: 4500, regionId: 'xorazm', districtId: 'gurlan', priceMode: 'admin', ...extra,
  });
  const agro = (phone, extra = {}) => ({
    customerId: phone, customerPhone: phone, customerName: 'Ali', pickupAddress: 'Gurlan 7', note: 'n', productType: 'milk',
    literCount: 20, finalPrice: 60000, status: 'completed', pickupCourierId: OTHER, ...extra,
  });
  const oil = (phone, extra = {}) => ({
    uid: phone, phone, name: 'Ali', vehicleId: 'v1', vehicleLabel: 'Cobalt · oq · 90A123BC', packageId: 'p1',
    servicePointId: 's1', serviceName: 'Moy markazi', slotAt: TS.fromMillis(T0), status: 'done', priceFrom: 250000, ...extra,
  });
  await check('K12 хизмат буюртмалари: телефон/исм/манзил/нуқта/изоҳ/машина рақами олинади; пул, ҳолат, курьер, ҳудуд қолади; бегона ва фаол — тегилмайди', async () => {
    await seed();
    await db.collection('carpet_wash_orders').doc('cw1').set(carpet(U));
    await db.collection('carpet_wash_orders').doc('cw9').set(carpet(U9, { customerId: U9, customerPhone: '' })); // eski 9 xonali ID
    await db.collection('carpet_wash_orders').doc('cwX').set(carpet(OTHER));
    await db.collection('agro_pickup_orders').doc('ag1').set(agro(U));
    await db.collection('agro_pickup_orders').doc('agActive').set(agro(U, { status: 'accepted' }));
    await db.collection('oil_change_bookings').doc('ob1').set(oil(U));
    await db.collection('oil_change_bookings').doc('obX').set(oil(OTHER));
    const s = svc();
    const identity = await core.resolveIdentity(db, U);
    const r = await step(s, 'redact_service_orders').run({ identity, uid: U });
    assert.deepStrictEqual(r, { carpet: 2, agro: 1, oil: 1, skippedActive: 1 });
    for (const id of ['cw1', 'cw9']) {
      const c = await data(`carpet_wash_orders/${id}`);
      for (const f of ['customerPhone', 'customerId', 'customerName', 'pickupAddress', 'note', 'pickupLat', 'pickupLng']) {
        assert.ok(!(f in c), `carpet ${id}.${f} qoldi`);
      }
      assert.strictEqual(c.finalPrice, 45000);
      assert.strictEqual(c.courierPayout, 4500);
      assert.strictEqual(c.status, 'completed');
      assert.strictEqual(c.pickupCourierId, OTHER);
      assert.strictEqual(c.districtId, 'gurlan');
      assert.strictEqual(c.carpetCount, 3);
      assert.ok(c.piiRedactedAt);
    }
    const a = await data('agro_pickup_orders/ag1');
    assert.ok(!('customerPhone' in a) && !('pickupAddress' in a) && !('customerName' in a));
    assert.strictEqual(a.finalPrice, 60000);
    assert.strictEqual(a.literCount, 20);
    assert.strictEqual((await data('agro_pickup_orders/agActive')).customerPhone, U, 'faol buyurtma tegildi');
    const o = await data('oil_change_bookings/ob1');
    for (const f of ['uid', 'phone', 'name', 'vehicleLabel']) assert.ok(!(f in o), `oil.${f} qoldi`);
    assert.strictEqual(o.priceFrom, 250000);
    assert.strictEqual(o.status, 'done');
    assert.strictEqual(o.servicePointId, 's1');
    // begona
    assert.strictEqual((await data('carpet_wash_orders/cwX')).customerName, 'Ali');
    assert.strictEqual((await data('oil_change_bookings/obX')).phone, OTHER);
    // takror — 0 (faol buyurtma hamon o'tkaziladi)
    const again = await step(s, 'redact_service_orders').run({ identity, uid: U });
    assert.deepStrictEqual(again, { carpet: 0, agro: 0, oil: 0, skippedActive: 1 });
  });

  // Эга 2026-12-07 «ҳа»: давра албоми — ўзи юклаган суратлар (файл + ёзув), чиққан давраларда ҳам.
  await check('K13 давра албоми: ўз суратлари (аъзо ва чиққан давра) ўчади + файллари; бегона суратлар, давра ва бегонага ишора қилувчи файл — қолади', async () => {
    await seed();
    await db.collection('circles').doc('c1').set({ title: 'Sinf', ownerId: OTHER, memberCount: 2 });
    await db.collection('circles').doc('c1').collection('members').doc(U).set({ userId: U });
    await db.collection('circles').doc('c2').set({ title: 'Kurs', ownerId: OTHER, memberCount: 1 }); // U chiqqan
    const al = (c) => db.collection('circles').doc(c).collection('album');
    const fileUrl = (p) => `https://firebasestorage.googleapis.com/v0/b/demo.appspot.com/o/${encodeURIComponent(p)}?alt=media`;
    await al('c1').doc('mine1').set({ uploaderId: U, url: fileUrl('circles/c1/album/m1.jpg'), storagePath: 'circles/c1/album/m1.jpg' });
    await al('c2').doc('mine2').set({ uploaderId: U, url: fileUrl('circles/c2/album/m2.jpg'), storagePath: '' }); // eski: faqat URL
    await al('c1').doc('theirs').set({ uploaderId: OTHER, url: fileUrl('circles/c1/album/t.jpg'), storagePath: 'circles/c1/album/t.jpg' });
    // U yozgan, lekin begona faylga ishora qiladi (boshqa davra / bir davradagi begona fayl)
    await al('c1').doc('evil1').set({ uploaderId: U, storagePath: 'circles/c2/album/zz.jpg' });
    await al('c1').doc('evil2').set({ uploaderId: U, storagePath: 'circles/c1/album/t.jpg' });
    const s = svc();
    const identity = await core.resolveIdentity(db, U);
    const r = await step(s, 'delete_circle_album_photos').run({ identity, uid: U });
    assert.strictEqual(r.photos, 4, JSON.stringify(r));
    assert.strictEqual(r.files, 2, JSON.stringify(r));
    assert.strictEqual(r.filesKept, 1, JSON.stringify(r));
    assert.deepStrictEqual([...storagePaths].sort(), ['circles/c1/album/m1.jpg', 'circles/c2/album/m2.jpg']);
    for (const p of ['circles/c1/album/mine1', 'circles/c2/album/mine2', 'circles/c1/album/evil1', 'circles/c1/album/evil2']) {
      assert.strictEqual(await exists(p), false, `${p} qoldi`);
    }
    assert.strictEqual(await exists('circles/c1/album/theirs'), true, 'begona surat o\'chdi');
    assert.strictEqual(await exists('circles/c1'), true);
    assert.strictEqual(await exists('circles/c2'), true);
    const again = await step(s, 'delete_circle_album_photos').run({ identity, uid: U });
    assert.deepStrictEqual(again, { photos: 0, files: 0, filesKept: 0, skipped: 0 });
  });
}

main().then(() => {
  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed}/${results.length} passed`);
  process.exit(failed ? 1 : 0);
}).catch((e) => { console.error(e); process.exit(1); });
