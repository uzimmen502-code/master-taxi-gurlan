/**
 * Шаҳарлараро ёш оралиғи (эга 2026-12-19) — Firestore rules.
 *
 *   firebase emulators:exec --only firestore --project demo-ic-age-rules \
 *     "node functions/test/intercity_age_range_rules.test.js"
 *
 * Қулфланади:
 *   U  `users/{uid}.showAgeRange` — фақат ЭГАСИ ва фақат bool (бегона, админ — йўқ); эски APK профил ёзуви ўтади
 *   D  `intercity_drivers.driverAgeRange` — эгаси: рўйхатдаги қиймат ФАҚАТ розилик билан, ўчириш — ҳар доим;
 *      нотўғри қиймат / бегона — рад
 *   P  `intercity_drivers.passengerAgeRanges` — клиент (эгаси ҳам) ёза/ўчира олмайди (фақат сервер)
 *   L  эски APK ёзувлари (registerDriverSchedule set merge, панел, ёпиш) янги майдонли ҳужжатда ҳам ўтади
 */
'use strict';
const path = require('path');
const fs = require('fs');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');
const { deleteField } = require('firebase/firestore');

const RULES_PATH = path.join(__dirname, '..', '..', 'firestore.rules');
const [HOST, PORT] = (process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080').split(':');

const DRIVER = '998907776655';
const OTHER = '998904445566';
const ADMIN = '998909990000';

(async () => {
  const testEnv = await initializeTestEnvironment({
    projectId: 'demo-ic-age-rules',
    firestore: { rules: fs.readFileSync(RULES_PATH, 'utf8'), host: HOST, port: Number(PORT) },
  });
  const results = [];
  const check = async (name, fn) => {
    try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
      results.push(false); console.log(`FAIL - ${name} :: ${e.message}`);
    }
  };
  const as = (phone) => testEnv.authenticatedContext(`uid_${phone}`, { phone_number: `+${phone}` }).firestore();
  const dbD = as(DRIVER);
  const dbO = as(OTHER);
  const dbA = as(ADMIN);
  const ride = (db, id = DRIVER) => db.collection('intercity_drivers').doc(id);
  const user = (db, id) => db.collection('users').doc(id);
  const listing = (over = {}) => ({
    name: 'D', phone: DRIVER, phoneDigits: DRIVER, seats: 3, seatCapacity: 4, price: 70000,
    from: 'Xorazm', to: 'Toshkent', hour: 8, minute: 0, scheduleDate: '2026-12-20',
    isActive: true, isOnPanel: true, billingTripId: 'tPub', rating: 4.5, ...over,
  });

  /** consent: true | false | 'absent' (майдон йўқ) | 'nodoc' (users ҳужжати йўқ). */
  async function seed({ consent = true, rideOver = {}, noRide = false } = {}) {
    await testEnv.clearFirestore();
    await testEnv.withSecurityRulesDisabled(async (c) => {
      const f = c.firestore();
      await f.collection('users').doc(ADMIN).set({ phone: ADMIN, role: 'admin' });
      await f.collection('users').doc(OTHER).set({ phone: OTHER, showAgeRange: true, birthDate: '1990-01-01' });
      if (consent !== 'nodoc') {
        const u = { phone: DRIVER, birthDate: '1985-05-05', name: 'Karim' };
        if (consent !== 'absent') u.showAgeRange = consent;
        await f.collection('users').doc(DRIVER).set(u);
      }
      await f.collection('taxi_trips').doc('tPub').set({ driverUid: DRIVER, status: 'published' });
      await f.collection('taxi_trips').doc('tPub2').set({ driverUid: DRIVER, status: 'published' });
      if (!noRide) {
        await f.collection('intercity_drivers').doc(DRIVER).set(listing({
          maleCount: 1, femaleCount: 1, passengerAgeRanges: { '25-34': 1 }, ...rideOver,
        }));
      }
    });
  }

  // ══ U: users.showAgeRange ═══════════════════════════════════════════
  await seed({ consent: 'absent' });
  await check('U1: эгаси true / false ёзади (set merge — профил ўчиргичи шакли)', async () => {
    await assertSucceeds(user(dbD, DRIVER).set({ showAgeRange: true }, { merge: true }));
    await assertSucceeds(user(dbD, DRIVER).set({ showAgeRange: false }, { merge: true }));
  });
  await check('U2: эгаси bool бўлмаган қиймат → РАД ("true", 1, null, {})', async () => {
    for (const v of ['true', 1, null, {}]) {
      await assertFails(user(dbD, DRIVER).set({ showAgeRange: v }, { merge: true }));
    }
  });
  await check('U3: эгаси майдонни ўчиради → РУХСАТ (кўрсатилмайди)', () =>
    assertSucceeds(user(dbD, DRIVER).update({ showAgeRange: deleteField() })));
  await check('U4: БЕГОНА бировнинг розилигини ёза олмайди', async () => {
    await assertFails(user(dbO, DRIVER).set({ showAgeRange: true }, { merge: true }));
    await assertFails(user(dbO, DRIVER).update({ showAgeRange: false }));
  });
  await check('U5: АДМИН ҳам розиликни ўзгартира олмайди, бошқа майдонлари эса аввалгидек', async () => {
    await seed({ consent: true });
    await assertFails(user(dbA, DRIVER).update({ showAgeRange: false }));
    await assertFails(user(dbA, DRIVER).update({ showAgeRange: deleteField() }));
    await assertSucceeds(user(dbA, DRIVER).update({ name: 'Karim aka' }));
  });
  await check('U6: эски APK профил ёзуви (розилик майдони бор ҳужжатда, унга тегмайди) → РУХСАТ', async () => {
    await assertSucceeds(user(dbD, DRIVER).set({ name: 'K', fcmToken: 't', appLang: 'uz' }, { merge: true }));
  });
  await check('U7: эгаси ҳужжат яратади: showAgeRange bool — РУХСАТ, сатр — РАД', async () => {
    await testEnv.clearFirestore();
    await assertFails(user(dbD, DRIVER).set({ phone: DRIVER, showAgeRange: 'yes' }));
    await assertSucceeds(user(dbD, DRIVER).set({ phone: DRIVER, showAgeRange: true }));
  });

  // ══ D: driverAgeRange ════════════════════════════════════════════════
  await check('D1: розилик бор — эгаси барча 5 оралиқни ёза олади', async () => {
    await seed({ consent: true });
    for (const r of ['18-24', '25-34', '35-44', '45-54', '55+']) {
      await assertSucceeds(ride(dbD).update({ driverAgeRange: r, updatedAt: new Date() }));
    }
  });
  await check('D2: нотўғри қиймат → РАД ("30-40", "55", 35, "", "35–44" en dash, {})', async () => {
    await seed({ consent: true });
    for (const v of ['30-40', '55', 35, '', '35–44', {}]) {
      await assertFails(ride(dbD).update({ driverAgeRange: v }));
    }
  });
  await check('D3: розилик ЙЎҚ (false / майдон йўқ / users ҳужжати йўқ) — қиймат ёзиш РАД', async () => {
    for (const consent of [false, 'absent', 'nodoc']) {
      await seed({ consent });
      await assertFails(ride(dbD).update({ driverAgeRange: '35-44' }));
      await assertFails(ride(dbD).set({ driverAgeRange: '35-44', updatedAt: new Date() }, { merge: true }));
    }
  });
  await check('D4: ўчириш (FieldValue.delete) — розиликсиз ҳам РУХСАТ', async () => {
    await seed({ consent: false, rideOver: { driverAgeRange: '35-44' } });
    await assertSucceeds(ride(dbD).update({ driverAgeRange: deleteField(), updatedAt: new Date() }));
  });
  await check('D5: БЕГОНА (розилиги бор) бировнинг рейсига ёза олмайди', async () => {
    await seed({ consent: true });
    await assertFails(ride(dbO).update({ driverAgeRange: '25-34' }));
    await assertFails(ride(dbO).set({ driverAgeRange: '25-34' }, { merge: true }));
  });
  await check('D6: янги ҳужжат: розилик билан оралиқ — РУХСАТ; розиликсиз ёки нотўғри — РАД', async () => {
    await seed({ consent: true, noRide: true });
    await assertFails(ride(dbD).set(listing({ driverAgeRange: '30-40' })));
    await assertSucceeds(ride(dbD).set(listing({ driverAgeRange: '35-44' })));
    await seed({ consent: false, noRide: true });
    await assertFails(ride(dbD).set(listing({ driverAgeRange: '35-44' })));
    await assertSucceeds(ride(dbD).set(listing()));
  });

  // ══ P: passengerAgeRanges ═══════════════════════════════════════════
  await check('P1: эгаси passengerAgeRanges ёза / ўзгартира / ўчира олмайди', async () => {
    await seed({ consent: true });
    await assertFails(ride(dbD).update({ passengerAgeRanges: { '25-34': 3 } }));
    await assertFails(ride(dbD).update({ passengerAgeRanges: {} }));
    await assertFails(ride(dbD).update({ passengerAgeRanges: deleteField() }));
    await assertFails(ride(dbD).set({ passengerAgeRanges: { '18-24': 1 } }, { merge: true }));
  });
  await check('P2: янги ҳужжат passengerAgeRanges билан — РАД', async () => {
    await seed({ consent: true, noRide: true });
    await assertFails(ride(dbD).set(listing({ passengerAgeRanges: { '25-34': 1 } })));
  });
  await check('P3: бегона ҳам — РАД', async () => {
    await seed({ consent: true });
    await assertFails(ride(dbO).update({ passengerAgeRanges: { '25-34': 9 } }));
  });

  // ══ L: эски APK ёзувлари (янги майдонлар бор ҳужжатда) ════════════════
  await check('L1: registerDriverSchedule set-merge шакли (янги рейс tPub2) — РУХСАТ, янги майдонлар сақланади', async () => {
    await seed({ consent: false, rideOver: { driverAgeRange: '45-54', isActive: false } });
    await assertSucceeds(ride(dbD).set({
      name: 'D', phone: DRIVER, phoneDigits: DRIVER, car: 'Nexia', plate: '90A123BC', seatCapacity: 4, seats: 4,
      price: 80000, hour: 9, minute: 30, scheduleDate: '2026-12-21', isActive: true, isOnPanel: true,
      billingTripId: 'tPub2', rating: 4.5, from: 'Xorazm', to: 'Toshkent', stops: ['Xorazm', 'Toshkent'],
      routeLabel: 'Xorazm → Toshkent', updatedAt: new Date(),
    }, { merge: true }));
  });
  await check('L2: панел/ёпиш/кўчириш патчлари — РУХСАТ', async () => {
    await seed({ consent: false, rideOver: { driverAgeRange: '45-54' } });
    await assertSucceeds(ride(dbD).set({ isOnPanel: false, updatedAt: new Date() }, { merge: true }));
    await assertSucceeds(ride(dbD).set({ scheduleDate: '2026-12-22', hour: 7, minute: 0 }, { merge: true }));
    await assertSucceeds(ride(dbD).set({ isActive: false, isOnPanel: false, updatedAt: new Date() }, { merge: true }));
  });
  await check('L3: админ (тўлиқ set, «Haydovchi qöşiş») — аввалгидек РУХСАТ', async () => {
    await seed({ consent: true });
    await assertSucceeds(ride(dbA).set({ name: 'X', phone: DRIVER, isActive: true, rating: 4.5 }));
  });

  await testEnv.cleanup();
  const passed = results.filter(Boolean).length;
  console.log(`\n${passed}/${results.length} passed`);
  process.exit(passed === results.length ? 0 : 1);
})().catch((e) => { console.error(e); process.exit(1); });
