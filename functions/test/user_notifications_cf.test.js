/**
 * `sendUserNotification` callable (functions/user_notifications.js) — HAQIQIY `functions/index.js`,
 * Firestore Emulator. FCM — stub (tarmoqqa chiqmaydi). Oxirida mavjud `onNotificationCreate`
 * trigger'i callable yozgan hujjatni haqiqatan push qilishi tekshiriladi.
 *
 *   firebase emulators:exec --only firestore --project demo-user-notif \
 *     "node test/user_notifications_cf.test.js"
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-user-notif';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index');
const admin = require('firebase-admin');
const un = require('../user_notifications');
const i18n = require('../notif_i18n');

const sent = [];
Object.defineProperty(admin, 'messaging', {
  configurable: true,
  value: () => ({
    send: async (m) => { sent.push(m); return 'stub-id'; },
  }),
});

const db = admin.firestore();
const DRIVER = '998914000001';
const PASSENGER = '998914000002';
const PASSENGER_LATN = '998914000003';
const STRANGER = '998914000004';
const DRIVER2 = '998914000005';
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });
const anonCtx = { auth: { uid: 'anon_1', token: { firebase: { sign_in_provider: 'anonymous' } } } };
const call = (data, who) => fns.sendUserNotification.run(data, ctxOf(who));
const T = 'intercity_pickup_request';

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.stack || e.message}`);
  }
};
async function expectCode(promise, code, status) {
  await assert.rejects(promise, (e) => {
    const got = (e.details && e.details.code) || e.message;
    assert.strictEqual(got, code, `kod ${got}: ${e.message}`);
    if (status) assert.strictEqual(e.code, status, `status ${e.code}`);
    const m = e.details && e.details.messages;
    assert.ok(m && m.uz_Cyrl && m.uz_Latn && m.ru, 'uch tilli xabar yo\'q');
    assert.strictEqual(e.message, m.uz_Cyrl);
    return true;
  });
}
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
const notifCount = async () => (await db.collection('notifications').get()).size;
const booking = (id, data) => db.collection('intercity_bookings').doc(id).set({
  userPhone: PASSENGER, driverId: DRIVER, driverPhone: DRIVER, status: 'confirmed', ...data,
});

async function main() {
  await clearEmulator();
  await db.collection('users').doc(DRIVER).set({ role: 'user', fcmToken: 'tok-driver' });
  await db.collection('users').doc(PASSENGER).set({ role: 'user', fcmToken: 'tok-pax', appLang: 'ru' });
  await db.collection('users').doc(PASSENGER_LATN).set({ role: 'user', fcmToken: 'tok-pax2', appLang: 'uz_Latn' });
  await booking('bk_ok', {});
  await booking('bk_latn', { userPhone: PASSENGER_LATN });
  await booking('bk_d9', { driverId: DRIVER.slice(3) }); // eski 9 xonali driverId shakli
  await booking('bk_pending', { status: 'pending' });
  await booking('bk_cancelled', { status: 'cancelled' });
  await booking('bk_nophone', { userPhone: '' });
  await booking('bk_other', { driverId: DRIVER2, driverPhone: DRIVER2 });

  await check('P1 sof: soatlik chegara, xabar ID, kodlar 3 tilda (uz_Latn yangi imlo), turlar ro\'yxati', () => {
    const h = 3600000 * 500;
    assert.deepStrictEqual(un.hourGate(null, h), { allowed: true, next: { hourKey: 500, hourCount: 1 } });
    assert.strictEqual(un.hourGate({ hourKey: 500, hourCount: un.LIMITS.perHour - 1 }, h).allowed, true);
    assert.strictEqual(un.hourGate({ hourKey: 500, hourCount: un.LIMITS.perHour }, h).allowed, false);
    assert.deepStrictEqual(un.hourGate({ hourKey: 499, hourCount: 999 }, h).next, { hourKey: 500, hourCount: 1 });
    assert.strictEqual(un.notificationIdOf(T, 'abc'), `un_${T}_abc`);
    for (const code of Object.keys(un.TEXT)) {
      const m = un.messagesOf(code);
      assert.ok(m.uz_Cyrl && m.uz_Latn && m.ru, code);
      assert.ok(!/o'|g'|sh|ch/i.test(m.uz_Latn), `${code}: uz_Latn eski imlo`);
      assert.ok(un.STATUS[code], `${code}: status yo'q`);
    }
    assert.deepStrictEqual(Object.keys(un.TYPES), [T]);
    for (const lang of i18n.LANGS) {
      const m = i18n.render(T, lang);
      assert.ok(m.title.length > 3 && m.title.length <= 80 && m.body.length > 3 && m.body.length <= 160, lang);
    }
  });

  await check('A1 auth: login yo\'q / anonim (telefonsiz) — PHONE_REQUIRED, yozuv yo\'q', async () => {
    await expectCode(fns.sendUserNotification.run({ type: T, bookingId: 'bk_ok' }, {}), 'PHONE_REQUIRED', 'unauthenticated');
    await expectCode(fns.sendUserNotification.run({ type: T, bookingId: 'bk_ok' }, anonCtx), 'PHONE_REQUIRED', 'unauthenticated');
    assert.strictEqual(await notifCount(), 0);
  });

  await check('V1 noma\'lum tur — TYPE_UNKNOWN; bookingId yo\'q/noto\'g\'ri — REF_INVALID', async () => {
    await expectCode(call({ type: 'order_update', bookingId: 'bk_ok' }, DRIVER), 'TYPE_UNKNOWN', 'invalid-argument');
    await expectCode(call({ type: 'courier_arrived', bookingId: 'bk_ok' }, DRIVER), 'TYPE_UNKNOWN');
    await expectCode(call({ type: '__proto__', bookingId: 'bk_ok' }, DRIVER), 'TYPE_UNKNOWN');
    await expectCode(call({ bookingId: 'bk_ok' }, DRIVER), 'TYPE_UNKNOWN');
    await expectCode(call({ type: T }, DRIVER), 'REF_INVALID', 'invalid-argument');
    await expectCode(call({ type: T, bookingId: 'a/b' }, DRIVER), 'REF_INVALID');
    await expectCode(call({ type: T, bookingId: 'x'.repeat(65) }, DRIVER), 'REF_INVALID');
    assert.strictEqual(await notifCount(), 0);
  });

  await check('N1 aloqasiz yuboruvchi: begona / yo\'lovchining o\'zi / boshqa haydovchining broni / yo\'q bron — NOT_ALLOWED', async () => {
    await expectCode(call({ type: T, bookingId: 'bk_ok' }, STRANGER), 'NOT_ALLOWED', 'permission-denied');
    await expectCode(call({ type: T, bookingId: 'bk_ok' }, PASSENGER), 'NOT_ALLOWED');
    await expectCode(call({ type: T, bookingId: 'bk_other' }, DRIVER), 'NOT_ALLOWED');
    await expectCode(call({ type: T, bookingId: 'no_such_booking' }, DRIVER), 'NOT_ALLOWED');
    assert.strictEqual(await notifCount(), 0);
  });

  await check('N2 bron holati confirmed emas — STATE_INVALID; yo\'lovchi raqami yo\'q — TARGET_INVALID', async () => {
    await expectCode(call({ type: T, bookingId: 'bk_pending' }, DRIVER), 'STATE_INVALID', 'failed-precondition');
    await expectCode(call({ type: T, bookingId: 'bk_cancelled' }, DRIVER), 'STATE_INVALID');
    await expectCode(call({ type: T, bookingId: 'bk_nophone' }, DRIVER), 'TARGET_INVALID', 'failed-precondition');
    assert.strictEqual(await notifCount(), 0);
  });

  await check('R1 ruxsat: bron haydovchisi → yo\'lovchiga; matn QABUL QILUVCHI tilida (ru); klient matni/raqami e\'tiborsiz', async () => {
    const res = await call({ type: T, bookingId: 'bk_ok', title: 'FISHING', body: 'link', targetPhone: STRANGER }, DRIVER);
    assert.deepStrictEqual(res, { ok: true, duplicate: false, notificationId: `un_${T}_bk_ok` });
    const snap = await db.collection('notifications').doc(res.notificationId).get();
    const d = snap.data();
    assert.deepStrictEqual(Object.keys(d).sort(), ['body', 'bookingId', 'createdAt', 'sent', 'source', 'targetPhone', 'title', 'type']);
    assert.strictEqual(d.targetPhone, PASSENGER);
    assert.strictEqual(d.type, T);
    assert.strictEqual(d.bookingId, 'bk_ok');
    assert.strictEqual(d.sent, false);
    assert.strictEqual(d.source, 'sendUserNotification');
    assert.deepStrictEqual({ title: d.title, body: d.body }, i18n.render(T, 'ru'));
    assert.ok(d.createdAt && typeof d.createdAt.toMillis === 'function');
    assert.strictEqual(await notifCount(), 1);
    const usage = (await db.collection(un.USAGE).doc(DRIVER).get()).data();
    assert.strictEqual(usage.hourCount, 1);
  });

  await check('R2 uz_Latn yo\'lovchi va bronda 9 xonali driverId — ham ishlaydi', async () => {
    await call({ type: T, bookingId: 'bk_latn' }, DRIVER);
    const d = (await db.collection('notifications').doc(`un_${T}_bk_latn`).get()).data();
    assert.deepStrictEqual({ title: d.title, body: d.body }, i18n.render(T, 'uz_Latn'));
    assert.strictEqual(d.targetPhone, PASSENGER_LATN);
    const r = await call({ type: T, bookingId: 'bk_d9' }, DRIVER);
    assert.strictEqual(r.duplicate, false);
  });

  await check('I1 idempotent: takror chaqiruv — duplicate, yangi hujjat yo\'q, chegara hisobi oshmaydi; begona takrorlasa NOT_ALLOWED', async () => {
    const before = await notifCount();
    const usageBefore = (await db.collection(un.USAGE).doc(DRIVER).get()).data().hourCount;
    const r1 = await call({ type: T, bookingId: 'bk_ok' }, DRIVER);
    const r2 = await call({ type: T, bookingId: 'bk_ok' }, DRIVER);
    assert.deepStrictEqual(r1, { ok: true, duplicate: true, notificationId: `un_${T}_bk_ok` });
    assert.deepStrictEqual(r2, r1);
    assert.strictEqual(await notifCount(), before);
    assert.strictEqual((await db.collection(un.USAGE).doc(DRIVER).get()).data().hourCount, usageBefore);
    await expectCode(call({ type: T, bookingId: 'bk_ok' }, STRANGER), 'NOT_ALLOWED');
  });

  await check('C1 parallel ikki chaqiruv (retry) — faqat bitta hujjat', async () => {
    await booking('bk_race', {});
    const rs = await Promise.all([call({ type: T, bookingId: 'bk_race' }, DRIVER), call({ type: T, bookingId: 'bk_race' }, DRIVER)]);
    assert.strictEqual(rs.filter((r) => r.duplicate === false).length, 1, JSON.stringify(rs));
    const q = await db.collection('notifications').where('bookingId', '==', 'bk_race').get();
    assert.strictEqual(q.size, 1);
  });

  await check(`L1 soatlik chegara: ${un.LIMITS.perHour}-chidan keyin RATE_LIMITED; boshqa haydovchi alohida`, async () => {
    await db.collection(un.USAGE).doc(DRIVER).delete();
    const ids = [];
    for (let i = 0; i <= un.LIMITS.perHour; i++) {
      const id = `bk_rl_${String(i).padStart(3, '0')}`;
      ids.push(id);
      await booking(id, {});
    }
    for (let i = 0; i < un.LIMITS.perHour; i++) {
      const r = await call({ type: T, bookingId: ids[i] }, DRIVER);
      assert.strictEqual(r.duplicate, false, ids[i]);
    }
    await expectCode(call({ type: T, bookingId: ids[un.LIMITS.perHour] }, DRIVER), 'RATE_LIMITED', 'resource-exhausted');
    assert.strictEqual((await db.collection('notifications').doc(`un_${T}_${ids[un.LIMITS.perHour]}`).get()).exists, false);
    // Allaqachon yuborilgan bron takrori chegarada ham duplicate qaytaradi (yangi yozuv emas).
    const again = await call({ type: T, bookingId: ids[0] }, DRIVER);
    assert.strictEqual(again.duplicate, true);
    await booking('bk_d2', { driverId: DRIVER2, driverPhone: DRIVER2 });
    const other = await call({ type: T, bookingId: 'bk_d2' }, DRIVER2);
    assert.strictEqual(other.duplicate, false);
  });

  await check('E1 mavjud onNotificationCreate callable yozgan hujjatni push qiladi (taxi_channel) va sent=true qiladi', async () => {
    sent.length = 0;
    const ref = db.collection('notifications').doc(`un_${T}_bk_ok`);
    await fns.onNotificationCreate.run(await ref.get(), { params: { notificationId: ref.id } });
    assert.strictEqual(sent.length, 1);
    const m = sent[0];
    assert.strictEqual(m.token, 'tok-pax');
    assert.deepStrictEqual(m.notification, i18n.render(T, 'ru'));
    assert.strictEqual(m.data.type, T);
    assert.strictEqual(m.data.bookingId, 'bk_ok');
    assert.strictEqual(m.data.screen, 'intercity');
    assert.strictEqual(m.android.notification.channelId, 'taxi_channel');
    assert.strictEqual((await ref.get()).data().sent, true);
  });

  const failed = results.filter((r) => !r).length;
  console.log(`\n${results.length - failed}/${results.length} user notifications CF checks passed.`);
  process.exitCode = failed ? 1 : 0;
}

main().then(() => process.exit(process.exitCode || 0)).catch((e) => {
  console.error('FATAL', e);
  process.exit(1);
});
