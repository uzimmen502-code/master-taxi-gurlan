/**
 * `notifications` va `ride_requests` Firestore rules.
 *
 * Tarix:
 *   1. `read: if true` — 953 hujjat (2026-10-06) har kimga ochiq edi.
 *   2. `create` da auth yo'q edi, keyin `isAuth()` bo'ldi. Lekin ilova ANONIM
 *      sessiya ochadi (anon_session_service.dart `signInAnonymously`) — ya'ni
 *      har qanday sessiya istalgan raqamga ixtiyoriy matn yozardi, `onNotificationCreate`
 *      (functions/index.js) esa uni tekshirmay haqiqiy FCM push qilib yuborardi.
 *   3. 2026-12-06 (ega, 1-qadam): mijoz create faqat ilovadagi YAGONA yo'l uchun —
 *      shaharlararo haydovchi bronni qabul qilgach yo'lovchiga xabar
 *      (intercity_bookings_repository.dart `_writePassengerNotification`, APK 117…138).
 *      Telefon tokeni shart, kalitlar aynan ilova yozadigan to'plam, matn uzunligi
 *      chegaralangan, yuboruvchi = bron haydovchisi, qabul qiluvchi = bron yo'lovchisi.
 *   4. `ride_requests` — hech kim ishlatmaydi (lib/, functions/), lekin istalgan sessiya
 *      o'qib/yozardi → mijoz uchun to'liq yopildi.
 *
 * O'qish/yangilash EGASIGA bog'langan (fcm_service.dart startListeners:
 * where targetPhone == alias, sent == false). `phoneAliases()` 9 va 12 xonali
 * ikkala shaklni beradi, `isOwner()` ikkalasini ham qabul qiladi.
 *
 * Ishlatish: functions/ ichidan
 *   firebase emulators:exec --only firestore --project demo-notif-rules \
 *     "node test/notifications_rules.test.js"
 *   (boshqa qoida matnini sinash: RULES_FILE=<yo'l>, masalan build chiqishi yoki eski rules)
 */
'use strict';
const path = require('path');
const fs = require('fs');
const {
  initializeTestEnvironment,
  assertSucceeds,
  assertFails,
} = require('@firebase/rules-unit-testing');
const { serverTimestamp } = require('firebase/firestore');

const RULES_PATH = process.env.RULES_FILE || path.join(__dirname, '..', '..', 'firestore.rules');
const EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
const [HOST, PORT] = EMULATOR_HOST.split(':');

const ADMIN_PHONE = '998901112233';
const TARGET = '998905556677';
const TARGET9 = '905556677';
const STRANGER = '998904445566';
// Shaharlararo bron: haydovchi → yo'lovchi.
const DRIVER = '998907778899';
const PASSENGER = '998903334455';
const OTHER_PASSENGER = '998906667788';
const BOOKING = 'bkConfirmed01';
const BOOKING_DRIVER9 = 'bkDriver9form';
const BOOKING_OTHER = 'bkOtherDriver1';

const N_FOR_TARGET = 'n_target';
const N_FOR_TARGET9 = 'n_target9';

// Ilovadagi haqiqiy matnlar (assets/lang: pickup_accepted_title / intercity_pickup_request_body).
const APP_TEXTS = [
  ['Ҳайдовчи сўровингизни қабул қилди 🚖', 'Олиб кетиш манзилингизни киритинг'],
  ['Haydovçi sörovingizni qabul qildi 🚖', 'Olib ketiş manzilingizni kiriting'],
  ['Водитель принял ваш запрос 🚖', 'Укажите адрес посадки'],
  // OfflineL10n.tr kalit topilmasa kalitning o'zini qaytaradi.
  ['pickup_accepted_title', 'intercity_pickup_request_body'],
];
const TITLE_MAX = 80;
const BODY_MAX = 160;

function notif(targetPhone) {
  return {
    targetPhone,
    title: 'Buyurtma',
    body: 'Kuryer yo‘lda',
    sent: false,
    type: 'order_update',
    createdAt: new Date(),
  };
}

/** intercity_bookings_repository.dart `_writePassengerNotification` bilan AYNAN bir xil shakl. */
function appPayload(extra = {}) {
  return {
    targetPhone: PASSENGER,
    title: APP_TEXTS[0][0],
    body: APP_TEXTS[0][1],
    sent: false,
    type: 'intercity_pickup_request',
    bookingId: BOOKING,
    createdAt: serverTimestamp(),
    ...extra,
  };
}

async function main() {
  const testEnv = await initializeTestEnvironment({
    projectId: 'demo-notif-rules',
    firestore: {
      rules: fs.readFileSync(RULES_PATH, 'utf8'),
      host: HOST,
      port: Number(PORT),
    },
  });
  console.log(`rules: ${RULES_PATH}`);

  const results = [];
  function record(name, pass, detail) {
    results.push({name, pass, detail});
    console.log(`${pass ? 'PASS' : 'FAIL'} - ${name}${detail ? ' :: ' + detail : ''}`);
  }

  async function check(name, fn) {
    try {
      await fn();
      record(name, true);
    } catch (e) {
      record(name, false, e.message);
    }
  }

  async function seed() {
    await testEnv.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      await db.collection('users').doc(ADMIN_PHONE).set({role: 'admin'});
      await db.collection('notifications').doc(N_FOR_TARGET).set(notif(TARGET));
      // `phoneAliases()` 9 xonali shaklni ham beradi — eski yozuvlar shunday.
      await db.collection('notifications').doc(N_FOR_TARGET9).set(notif(TARGET9));
      // intercityCreateBooking shakli: userPhone = canonicalUid (12), driverId = haydovchi telefoni.
      await db.collection('intercity_bookings').doc(BOOKING).set({
        userPhone: PASSENGER, driverId: DRIVER, driverPhone: DRIVER, status: 'confirmed',
      });
      await db.collection('intercity_bookings').doc(BOOKING_DRIVER9).set({
        userPhone: PASSENGER, driverId: DRIVER.slice(3), status: 'confirmed',
      });
      await db.collection('intercity_bookings').doc(BOOKING_OTHER).set({
        userPhone: OTHER_PASSENGER, driverId: STRANGER, status: 'confirmed',
      });
      await db.collection('ride_requests').doc('rr1').set({status: 'open', phone: PASSENGER});
    });
  }

  function ctxFor(phone) {
    return testEnv.authenticatedContext(`uid_${phone}`, {
      phone_number: '+' + phone,
    });
  }

  const doc = (db, id) => db.collection('notifications').doc(id);
  const col = (db) => db.collection('notifications');

  await testEnv.clearFirestore();
  await seed();

  const unauth = testEnv.unauthenticatedContext().firestore();
  // Ilova `signInAnonymously()` sessiyasi: token bor, telefon yo'q.
  const anon = testEnv.authenticatedContext('anon_uid_1', {
    firebase: {sign_in_provider: 'anonymous'},
  }).firestore();
  const stranger = ctxFor(STRANGER).firestore();
  const target = ctxFor(TARGET).firestore();
  const adminDb = ctxFor(ADMIN_PHONE).firestore();
  const driver = ctxFor(DRIVER).firestore();
  const passenger = ctxFor(PASSENGER).firestore();

  // ── O'qish: begona ko'z ──────────────────────────────────────────────
  await check(
      'autentifikatsiyasiz xabarni o\'qiy olmaydi',
      () => assertFails(doc(unauth, N_FOR_TARGET).get()));

  await check(
      'begona foydalanuvchi birovning xabarini o\'qiy olmaydi',
      () => assertFails(doc(stranger, N_FOR_TARGET).get()));

  await check(
      'begona foydalanuvchi birovning xabarlarini so\'rov bilan ola olmaydi',
      () => assertFails(col(stranger)
          .where('targetPhone', '==', TARGET)
          .where('sent', '==', false).get()));

  // ── Yaratish: push-spam yo'llari (2026-12-06) ───────────────────────
  await check(
      'autentifikatsiyasiz xabar YARATA OLMAYDI',
      () => assertFails(col(unauth).doc('n_spam').set(notif(TARGET))));

  await check(
      'NEG anonim sessiya ilova shaklidagi xabarni ham YARATA OLMAYDI',
      () => assertFails(col(anon).add(appPayload())));

  await check(
      'NEG anonim sessiya ixtiyoriy matnli xabar yarata olmaydi (eski isAuth teshigi)',
      () => assertFails(col(anon).add(notif(TARGET))));

  await check(
      'NEG telefonli begona foydalanuvchi ixtiyoriy turdagi xabar yarata olmaydi',
      () => assertFails(col(stranger).doc('n_free').set(notif(TARGET))));

  await check(
      'NEG soxta yuboruvchi: bron haydovchisi bo\'lmagan telefon shu bron bo\'yicha yoza olmaydi',
      () => assertFails(col(stranger).add(appPayload())));

  await check(
      'NEG yo\'lovchi o\'zi (bron ishtirokchisi, lekin haydovchi emas) yoza olmaydi',
      () => assertFails(col(passenger).add(appPayload())));

  await check(
      'NEG haydovchi bron yo\'lovchisidan BOSHQA raqamga yoza olmaydi',
      () => assertFails(col(driver).add(appPayload({targetPhone: OTHER_PASSENGER}))));

  await check(
      'NEG haydovchi boshqa haydovchining broni orqali yoza olmaydi',
      () => assertFails(col(driver).add(appPayload({bookingId: BOOKING_OTHER, targetPhone: OTHER_PASSENGER}))));

  await check(
      'NEG mavjud bo\'lmagan bron — rad',
      () => assertFails(col(driver).add(appPayload({bookingId: 'noSuchBooking1'}))));

  await check(
      'NEG noto\'g\'ri bookingId shakli (yo\'l belgisi) — rad',
      () => assertFails(col(driver).add(appPayload({bookingId: 'a/b'}))));

  await check(
      'NEG ortiqcha kalit (screen / priority / listingId) — rad',
      async () => {
        await assertFails(col(driver).add(appPayload({screen: 'wallet'})));
        await assertFails(col(driver).add(appPayload({priority: 'high'})));
        await assertFails(col(driver).add(appPayload({listingId: 'x'})));
      });

  await check(
      'NEG boshqa tur (order_update / courier_arrived / intercity_booking_pending) — rad',
      async () => {
        await assertFails(col(driver).add(appPayload({type: 'order_update'})));
        await assertFails(col(driver).add(appPayload({type: 'courier_arrived'})));
        await assertFails(col(driver).add(appPayload({type: 'intercity_booking_pending'})));
      });

  await check(
      'NEG bookingId / createdAt / type yo\'q — rad',
      async () => {
        const noBooking = appPayload();
        delete noBooking.bookingId;
        await assertFails(col(driver).add(noBooking));
        const noCreated = appPayload();
        delete noCreated.createdAt;
        await assertFails(col(driver).add(noCreated));
        const noType = appPayload();
        delete noType.type;
        await assertFails(col(driver).add(noType));
      });

  await check(
      'NEG createdAt klient vaqti (serverTimestamp emas) — rad',
      () => assertFails(col(driver).add(appPayload({createdAt: new Date()}))));

  await check(
      `NEG sarlavha ${TITLE_MAX + 1} belgi — rad`,
      () => assertFails(col(driver).add(appPayload({title: 'Ж'.repeat(TITLE_MAX + 1)}))));

  await check(
      `NEG matn ${BODY_MAX + 1} belgi — rad`,
      () => assertFails(col(driver).add(appPayload({body: 'Ж'.repeat(BODY_MAX + 1)}))));

  await check(
      'NEG sarlavha/matn satr emas — rad',
      async () => {
        await assertFails(col(driver).add(appPayload({title: 12345})));
        await assertFails(col(driver).add(appPayload({body: ['x']})));
      });

  await check(
      'sent=true bilan yaratib bo\'lmaydi',
      () => assertFails(col(driver).add(appPayload({sent: true}))));

  await check(
      'majburiy maydonsiz yaratib bo\'lmaydi',
      () => assertFails(col(driver).doc('n_bad2')
          .set({targetPhone: PASSENGER, sent: false})));

  // ── Ilova oqimi ishlashda davom etsin ───────────────────────────────
  await check(
      'POS haydovchi ilovaning HAQIQIY to\'lovi bilan yo\'lovchiga yozadi (3 til + kalit fallback)',
      async () => {
        for (const [title, body] of APP_TEXTS) {
          await assertSucceeds(col(driver).add(appPayload({title, body})));
        }
      });

  await check(
      'POS 9 xonali targetPhone ham (notificationTargetPhone faqat raqam qoldiradi)',
      () => assertSucceeds(col(driver).add(appPayload({targetPhone: PASSENGER.slice(3)}))));

  await check(
      'POS bronda driverId 9 xonali shaklda — haydovchi baribir yozadi',
      () => assertSucceeds(col(driver).add(appPayload({bookingId: BOOKING_DRIVER9}))));

  await check(
      `POS chegara: sarlavha ${TITLE_MAX}, matn ${BODY_MAX} belgi (kirill) — o'tadi`,
      () => assertSucceeds(col(driver).add(appPayload({
        title: 'Ж'.repeat(TITLE_MAX), body: 'Ж'.repeat(BODY_MAX),
      }))));

  await check(
      'qabul qiluvchi o\'z xabarini o\'qiydi',
      () => assertSucceeds(doc(target, N_FOR_TARGET).get()));

  await check(
      'qabul qiluvchi o\'z xabarlarini so\'rov bilan oladi (fcm_service)',
      () => assertSucceeds(col(target)
          .where('targetPhone', '==', TARGET)
          .where('sent', '==', false).get()));

  await check(
      '9 xonali alias bo\'yicha ham o\'qiydi (phoneAliases)',
      () => assertSucceeds(col(target)
          .where('targetPhone', '==', TARGET9)
          .where('sent', '==', false).get()));

  // Crashlytics 0d969bb7: `phoneAliases()` `+998…` shaklni ham beradi, rules
  // uni rad etadi → har ishga tushishda fatal. Shuning uchun fcm_service
  // endi faqat raqamli alias'larni tinglaydi; bu holat qoida shu shaklni
  // HAQIQATAN rad etishini qayd etadi.
  await check(
      '`+998…` alias so\'rovi rad etiladi (fcm_service uni tinglamasligi kerak)',
      () => assertFails(col(target)
          .where('targetPhone', '==', '+' + TARGET)
          .where('sent', '==', false).get()));

  await check(
      'autentifikatsiyasiz birovning xabarini sent qila olmaydi',
      () => assertFails(doc(unauth, N_FOR_TARGET).update({sent: true})));

  await check(
      'begona foydalanuvchi birovning xabarini sent qila olmaydi',
      () => assertFails(doc(stranger, N_FOR_TARGET).update({sent: true})));

  await check(
      'qabul qiluvchi o\'z xabarini sent qiladi',
      () => assertSucceeds(doc(target, N_FOR_TARGET).update({sent: true})));

  await check(
      'admin xabarni o\'qiydi',
      () => assertSucceeds(doc(adminDb, N_FOR_TARGET9).get()));

  await check(
      'qabul qiluvchi xabar matnini o\'zgartira olmaydi',
      () => assertFails(doc(target, N_FOR_TARGET9).update({title: 'boshqa'})));

  await check(
      'hech kim o\'chira olmaydi, admin ham',
      () => assertFails(doc(adminDb, N_FOR_TARGET9).delete()));

  // ── ride_requests: mijoz uchun yopiq ────────────────────────────────
  await check(
      'NEG ride_requests: anonim / telefonli / admin o\'qiy olmaydi (get va list)',
      async () => {
        for (const db of [anon, stranger, adminDb]) {
          await assertFails(db.collection('ride_requests').doc('rr1').get());
          await assertFails(db.collection('ride_requests').limit(5).get());
        }
      });

  await check(
      'NEG ride_requests: yaratish / yangilash / o\'chirish — rad',
      async () => {
        for (const db of [anon, stranger]) {
          await assertFails(db.collection('ride_requests').add({status: 'open'}));
          await assertFails(db.collection('ride_requests').doc('rr1').update({status: 'x'}));
          await assertFails(db.collection('ride_requests').doc('rr1').delete());
        }
      });

  // ── user_notification_usage (sendUserNotification chegara hisobi): faqat server ──
  await check(
      'NEG user_notification_usage: mijoz o\'qiy/yoza olmaydi (o\'z hujjatini ham)',
      async () => {
        await assertFails(driver.collection('user_notification_usage').doc(DRIVER).get());
        await assertFails(driver.collection('user_notification_usage').doc(DRIVER).set({hourKey: 1, hourCount: 0}));
        await assertFails(anon.collection('user_notification_usage').doc(DRIVER).get());
      });

  await check(
      'NEG mijoz callable hujjati shaklini (source maydoni bilan) o\'zi yoza olmaydi',
      () => assertFails(col(driver).doc(`un_intercity_pickup_request_${BOOKING}`)
          .set(appPayload({source: 'sendUserNotification'}))));

  await testEnv.cleanup();

  const failed = results.filter((r) => !r.pass);
  console.log(`\n${results.length - failed.length}/${results.length} notifications rules checks passed.`);
  if (failed.length) {
    console.log('FAILED:', failed.map((f) => f.name).join(' | '));
    process.exitCode = 1;
  }
}

main().catch((e) => {
  console.error('FATAL', e);
  process.exitCode = 1;
});
