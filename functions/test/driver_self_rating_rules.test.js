/**
 * Haydovchi O'Z reytingini o'zi yoza olmasin (ega qarori 2026-12-06:
 * «фақат Ҳайдовчининг ўз рейтингини ўзи ёзишини чекла, қолгани ўз ҳолича қолсин»).
 *
 *   firebase emulators:exec --only firestore --project demo-drv-rating \
 *     "node functions/test/driver_self_rating_rules.test.js"
 *   RULES_FILE=<abs>/build/firestore_rules/firestore.rules — deploy nusxasi bilan.
 *
 * Teshik: `drivers/{id}` va `intercity_drivers/{id}` egasi (isOwner) yozuvida
 * reyting maydonlari cheklanmagan edi — haydovchi `avgRating: 5` yozib, yo'lovchi
 * ro'yxatida (reyting bo'yicha saralash, `intercity_taxi_controller.dart`) birinchi
 * chiqa olardi.
 *
 * Reyting kalitlari: server yozadi `avgRating` `ratingSum` `totalRatings`
 * (functions/index.js: `updateDriverRating` → drivers, `updateIntercityDriverRating`
 * → intercity_drivers; Admin SDK — qoidadan o'tmaydi); ilova o'qiydi `rating`
 * `ratingCount` (`driver_model.dart`, `driver_stats.dart`, `intercity_ride.dart`).
 * Istisno: `intercity_drivers.rating = 4.5` — ilova boshlang'ich qiymati
 * (`schedules_repository.dart` registerDriverSchedule, set merge).
 *
 * Guruhlar:
 *   H — teshik (eski qoidada O'TIB ketardi; yangi qoidada RAD bo'lishi shart).
 *   R — ilovaning qonuniy yozuvlari (o'tishi SHART).
 *   A — admin yo'li (o'zgarmagan).
 *   U — o'zgarmagan himoyalar (eski qoidada ham RAD).
 */
'use strict';
const path = require('path');
const fs = require('fs');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');
const { increment, serverTimestamp, deleteField, arrayUnion } = require('firebase/firestore');

const RULES_PATH = process.env.RULES_FILE
  ? path.resolve(process.env.RULES_FILE)
  : path.join(__dirname, '..', '..', 'firestore.rules');
const [HOST, PORT] = (process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080').split(':');

const ADMIN = '998909990001';
/** Mahalliy / marshrut haydovchi (`drivers`). */
const DRV = '998902000011';
/** Hali `drivers` hujjati yo'q haydovchi (yaratish). */
const DRV_NEW = '998902000012';
/** Shaharlararo haydovchi (`intercity_drivers`). */
const IC = '998907776655';
/** Hali `intercity_drivers` hujjati yo'q haydovchi. */
const IC_NEW = '998907776656';
/** Begona foydalanuvchi. */
const OTHER = '998903000001';

/** Har bir kalit uchun hujumchi qiymati. */
const RATING_ATTACK = {
  rating: 5,
  ratingCount: 999,
  avgRating: 5,
  ratingSum: 4995,
  totalRatings: 999,
};

async function main() {
  console.log(`rules: ${RULES_PATH}`);
  const testEnv = await initializeTestEnvironment({
    projectId: 'rules-test-drv-rating',
    firestore: { rules: fs.readFileSync(RULES_PATH, 'utf8'), host: HOST, port: Number(PORT) },
  });
  const results = [];
  const record = (n, p, d) => { results.push({ n, p }); console.log(`${p ? 'PASS' : 'FAIL'} - ${n}${d ? ' :: ' + d : ''}`); };
  const check = async (n, fn) => { try { await fn(); record(n, true); } catch (e) { record(n, false, e.message); } };

  const now = () => new Date();
  const icListing = (over = {}) => ({
    name: 'Vali', phone: `+${IC}`, phoneDigits: IC, car: 'Cobalt', plate: '90A777AA',
    seatCapacity: 4, seats: 4, price: 70000, hour: 8, minute: 0, scheduleDate: '2026-12-07',
    from: 'Gurlan', to: 'Toshkent', stops: [], routeLabel: 'Gurlan → Toshkent',
    isActive: true, isOnPanel: true, billingTripId: 'tPub', ...over,
  });

  /**
   * `driverOver` / `icOver` — seed hujjatiga qo'shimcha (yoki `undefined` bilan
   * kalitni olib tashlash).
   */
  const seed = async ({ driverOver = {}, icOver = {} } = {}) => {
    await testEnv.clearFirestore();
    await testEnv.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      await db.collection('users').doc(ADMIN).set({ role: 'admin' });
      await db.collection('users').doc(OTHER).set({ role: 'user' });
      // `drivers/{id}` — server (Admin SDK) bahosi bilan.
      const d = {
        name: 'Ali', phone: `+${DRV}`, car: 'Cobalt', plate: '90A123AA',
        taxiType: 'alone', isOnline: true, isAvailable: true, isBusy: false,
        lat: 41.84, lng: 60.39, seats: 4, seatsLeft: 4, todayTrips: 1,
        avgRating: 3.2, ratingSum: 16, totalRatings: 5,
        ...driverOver,
      };
      Object.keys(d).forEach((k) => d[k] === undefined && delete d[k]);
      await db.collection('drivers').doc(DRV).set(d);
      // `intercity_drivers/{id}` — ilova `rating: 4.5` + server bahosi.
      const ic = icListing({ rating: 4.5, avgRating: 3.4, ratingSum: 17, totalRatings: 5, ...icOver });
      Object.keys(ic).forEach((k) => ic[k] === undefined && delete ic[k]);
      await db.collection('intercity_drivers').doc(IC).set(ic);
      await db.collection('taxi_trips').doc('tPub').set({ driverUid: IC, status: 'published' });
      await db.collection('taxi_trips').doc('tPubNew').set({ driverUid: IC_NEW, status: 'published' });
    });
  };

  const ctxFor = (p) => testEnv.authenticatedContext(`uid_${p}`, { phone_number: '+' + p }).firestore();
  const drvDb = ctxFor(DRV);
  const drvNewDb = ctxFor(DRV_NEW);
  const icDb = ctxFor(IC);
  const icNewDb = ctxFor(IC_NEW);
  const otherDb = ctxFor(OTHER);
  const adminDb = ctxFor(ADMIN);
  const drv = (db, id = DRV) => db.collection('drivers').doc(id);
  const ic = (db, id = IC) => db.collection('intercity_drivers').doc(id);

  // ════════════════ drivers ════════════════
  await seed();
  for (const [k, v] of Object.entries(RATING_ATTACK)) {
    await check(`H-D update: haydovchi o'z drivers.${k} ni o'zgartira olmaydi`,
      () => assertFails(drv(drvDb).update({ [k]: v, updatedAt: now() })));
  }
  await check('H-D set merge: avgRating oddiy ish maydonlari orasida yashirilgan -> RAD',
    () => assertFails(drv(drvDb).set({ isOnline: true, lat: 41.85, lng: 60.4, avgRating: 5, updatedAt: now() }, { merge: true })));
  await check('H-D delete: avgRating ni o\'chira olmaydi (past bahoni yashirish)',
    () => assertFails(drv(drvDb).update({ avgRating: deleteField(), ratingSum: deleteField(), totalRatings: deleteField() })));
  await check('H-D increment: totalRatings/ratingSum ni oshira olmaydi',
    () => assertFails(drv(drvDb).update({ totalRatings: increment(100), ratingSum: increment(500) })));
  for (const [k, v] of Object.entries(RATING_ATTACK)) {
    await check(`H-D create: yangi haydovchi o'z hujjatini ${k} bilan yarata olmaydi`,
      () => assertFails(drv(drvNewDb, DRV_NEW).set({ name: 'Yangi', phone: `+${DRV_NEW}`, car: 'Nexia', [k]: v })));
  }

  // R — ilova yozuvlari (lib/…).
  await seed();
  await check('R-D background_gps_service: lat/lng/updatedAt (update)',
    () => assertSucceeds(drv(drvDb).update({ lat: 41.86, lng: 60.41, updatedAt: serverTimestamp() })));
  await check('R-D marshrut heartbeat: isOnline/lastSeenAt/lat/lng (update)',
    () => assertSucceeds(drv(drvDb).update({
      isOnline: true, updatedAt: serverTimestamp(), lastSeenAt: serverTimestamp(), lat: 41.87, lng: 60.42,
    })));
  await check('R-D rides_repository reject: todayRejects increment (set merge)',
    () => assertSucceeds(drv(drvDb).set({ todayRejects: increment(1), updatedAt: serverTimestamp() }, { merge: true })));
  await check('R-D rides_repository accept: todayTrips increment + isBusy (set merge)',
    () => assertSucceeds(drv(drvDb).set({ todayTrips: increment(1), isBusy: true, updatedAt: serverTimestamp() }, { merge: true })));
  await check('R-D marshrut ro\'yxatdan o\'tish: to\'liq profil (set merge)',
    () => assertSucceeds(drv(drvDb).set({
      name: 'Ali', phone: `+${DRV}`, car: 'Damas', plate: '95A123BB', taxiType: 'marshrut',
      seats: 7, stops: ['Gurlan', 'Urganch'], isOnline: false, isAvailable: true, seatsLeft: 7,
      startTime: '08:00', plannedStartAt: now(), todayTrips: 0, todayRejects: 0, todayTimeouts: 0,
      todayFrom: 'Gurlan', todayTo: 'Urganch', updatedAt: serverTimestamp(),
    }, { merge: true })));
  await check('R-D marshrut goOffline: isOnline false + FieldValue.delete (update)',
    () => assertSucceeds(drv(drvDb).update({
      isOnline: false, actualOnlineAt: deleteField(), queueEligibleAt: deleteField(), updatedAt: serverTimestamp(),
    })));
  await check('R-D schedules_repository: isAvailable/todayFrom/todayTo/seatsLeft (set merge)',
    () => assertSucceeds(drv(drvDb).set({
      isAvailable: true, todayFrom: 'Gurlan', todayTo: 'Urganch', seatsLeft: 4, updatedAt: serverTimestamp(),
    }, { merge: true })));
  await check('R-D submitDriverApplication: mavjud hujjatga profil (set merge)',
    () => assertSucceeds(drv(drvDb).set({
      name: 'Ali', phone: `+${DRV}`, car: 'Cobalt', plate: '90A123AA', taxiType: 'alone',
      taxiTypes: arrayUnion('alone'), updatedAt: serverTimestamp(),
    }, { merge: true })));
  await check('R-D submitDriverApplication: YANGI hujjat yaratish (reytingsiz)',
    () => assertSucceeds(drv(drvNewDb, DRV_NEW).set({
      name: 'Yangi', phone: `+${DRV_NEW}`, car: 'Nexia', plate: '90B111BB', taxiType: 'intercity',
      taxiTypes: arrayUnion('intercity'), routeFrom: 'Gurlan', routeTo: 'Toshkent',
      updatedAt: serverTimestamp(),
    }, { merge: true })));
  await check('R-D chegaraviy: o\'zgarmagan avgRating qiymati bilan merge — affectedKeys\'ga tushmaydi',
    () => assertSucceeds(drv(drvDb).set({ isOnline: true, avgRating: 3.2, updatedAt: now() }, { merge: true })));

  // A — admin.
  await seed();
  await check('A-D admin drivers reyting maydonlarini tuzatadi',
    () => assertSucceeds(drv(adminDb).update({ avgRating: 4.1, ratingSum: 41, totalRatings: 10, rating: 4.1, ratingCount: 10 })));
  await check('A-D admin drivers hujjatini reyting bilan yaratadi',
    () => assertSucceeds(drv(adminDb, DRV_NEW).set({ name: 'Admin qo\'shdi', phone: `+${DRV_NEW}`, rating: 0, ratingCount: 0 })));

  // U — o'zgarmagan himoyalar.
  await seed();
  await check('U-D begona foydalanuvchi drivers.avgRating ni o\'zgartira olmaydi',
    () => assertFails(drv(otherDb).update({ avgRating: 1 })));
  await check('U-D haydovchi o\'z approvalStatus ini yoza olmaydi',
    () => assertFails(drv(drvDb).update({ approvalStatus: 'approved' })));

  // ════════════════ intercity_drivers ════════════════
  await seed();
  for (const [k, v] of Object.entries(RATING_ATTACK)) {
    await check(`H-I update: haydovchi o'z intercity_drivers.${k} ni o'zgartira olmaydi`,
      () => assertFails(ic(icDb).update({ [k]: v, updatedAt: now() })));
  }
  await check('H-I registerDriverSchedule shakli, lekin rating: 5 -> RAD',
    () => assertFails(ic(icDb).set(icListing({ rating: 5, updatedAt: serverTimestamp() }), { merge: true })));
  await check('H-I avgRating ni o\'chira olmaydi (`avgRating ?? rating` -> 4.5 ga tushish)',
    () => assertFails(ic(icDb).update({ avgRating: deleteField(), updatedAt: now() })));
  await check('H-I rating ni o\'chira olmaydi',
    () => assertFails(ic(icDb).update({ rating: deleteField(), updatedAt: now() })));
  await check('H-I create: yangi e\'lon rating: 5 bilan -> RAD',
    () => assertFails(ic(icNewDb, IC_NEW).set(icListing({
      phone: `+${IC_NEW}`, phoneDigits: IC_NEW, billingTripId: 'tPubNew', rating: 5,
    }))));
  for (const k of ['ratingCount', 'avgRating', 'ratingSum', 'totalRatings']) {
    await check(`H-I create: yangi e'lon ${k} bilan -> RAD`,
      () => assertFails(ic(icNewDb, IC_NEW).set(icListing({
        phone: `+${IC_NEW}`, phoneDigits: IC_NEW, billingTripId: 'tPubNew', rating: 4.5, [k]: RATING_ATTACK[k],
      }))));
  }
  await check('H-I create: nofaol (billing gate\'siz) hujjat avgRating bilan -> RAD',
    () => assertFails(ic(icNewDb, IC_NEW).set({ autoAcceptBookings: true, avgRating: 5, updatedAt: now() }, { merge: true })));

  // R — ilova yozuvlari.
  await seed();
  await check('R-I registerDriverSchedule: aynan ilova shakli (rating 4.5 o\'zgarmagan, set merge)',
    () => assertSucceeds(ic(icDb).set(icListing({ rating: 4.5, updatedAt: serverTimestamp() }), { merge: true })));
  await check('R-I panel: isOnPanel / autoAcceptBookings / tripStatus / ko\'chirish / yopish',
    async () => {
      await assertSucceeds(ic(icDb).set({ isOnPanel: false, updatedAt: serverTimestamp() }, { merge: true }));
      await assertSucceeds(ic(icDb).update({ autoAcceptBookings: true, updatedAt: serverTimestamp() }));
      await assertSucceeds(ic(icDb).update({ tripStatus: 'in_progress', tripStartedAt: serverTimestamp(), updatedAt: serverTimestamp() }));
      await assertSucceeds(ic(icDb).set({ scheduleDate: '2026-12-08', hour: 15, minute: 30, updatedAt: serverTimestamp() }, { merge: true }));
      await assertSucceeds(ic(icDb).set({ isActive: false, isOnPanel: false, updatedAt: serverTimestamp() }, { merge: true }));
    });
  await seed({ icOver: { rating: undefined } });
  await check('R-I eski hujjatda rating yo\'q — registerDriverSchedule 4.5 yozadi',
    () => assertSucceeds(ic(icDb).set(icListing({ rating: 4.5, updatedAt: serverTimestamp() }), { merge: true })));
  await seed({ icOver: { rating: 5 } });
  await check('R-I chegaraviy: buzilgan rating (5) ni ilova 4.5 ga qaytaradi',
    () => assertSucceeds(ic(icDb).set(icListing({ rating: 4.5, updatedAt: serverTimestamp() }), { merge: true })));
  await check('H-I chegaraviy: rating ni 4.5 dan boshqa qiymatga (4.6) o\'zgartirish -> RAD',
    () => assertFails(ic(icDb).update({ rating: 4.6 })));
  await seed();
  await check('R-I registerDriverSchedule: YANGI e\'lon yaratish (rating 4.5, published reys)',
    () => assertSucceeds(ic(icNewDb, IC_NEW).set(icListing({
      phone: `+${IC_NEW}`, phoneDigits: IC_NEW, billingTripId: 'tPubNew', rating: 4.5, updatedAt: serverTimestamp(),
    }), { merge: true })));
  await seed();
  await check('R-I setDriverAutoAccept: hujjat yo\'q — set merge (reytingsiz)',
    () => assertSucceeds(ic(icNewDb, IC_NEW).set({ autoAcceptBookings: true, updatedAt: serverTimestamp() }, { merge: true })));

  // A — admin.
  await seed();
  await check('A-I admin intercity reytingini tuzatadi',
    () => assertSucceeds(ic(adminDb).update({ avgRating: 4.8, ratingSum: 48, totalRatings: 10, rating: 3 })));
  await check('A-I admin yangi haydovchi qo\'shadi (intercity_admin_screen shakli, rating 4.5)',
    () => assertSucceeds(ic(adminDb, IC_NEW).set({
      name: 'Admin', phone: `+${IC_NEW}`, phoneDigits: IC_NEW, plate: '90C222CC', from: 'Gurlan', to: 'Toshkent',
      routeLabel: 'Gurlan → Toshkent', price: 70000, seatCapacity: 4, seats: 4, hour: 8,
      scheduleDate: '2026-12-07', isActive: true, isOnPanel: false, rating: 4.5, parcel: false,
      createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
    })));

  // U — o'zgarmagan himoyalar.
  await seed();
  await check('U-I begona foydalanuvchi intercity avgRating ni o\'zgartira olmaydi',
    () => assertFails(ic(otherDb).update({ avgRating: 1 })));

  await testEnv.cleanup();
  const failed = results.filter((r) => !r.p);
  const groups = {};
  for (const r of results) {
    const g = r.n.split(' ')[0];
    groups[g] = groups[g] || { pass: 0, fail: 0 };
    groups[g][r.p ? 'pass' : 'fail'] += 1;
  }
  console.log('\nby group:', JSON.stringify(groups));
  console.log(`${results.length - failed.length}/${results.length} driver self-rating rules checks passed.`);
  if (failed.length) { console.log('FAILED:', failed.map((f) => f.n).join(' | ')); process.exitCode = 1; }
}
main().catch((e) => { console.error('FATAL', e); process.exitCode = 1; });
