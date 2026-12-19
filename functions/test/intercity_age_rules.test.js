/**
 * Шаҳарлараро аниқ ёш ва сервер йиғиндилари (эга 2026-12-19) — Firestore rules.
 *
 *   firebase emulators:exec --only firestore --project demo-ic-age-rules \
 *     "node functions/test/intercity_age_rules.test.js"
 *
 * Розилик йўқ (эга 2026-12-19 «Фойдаланувчилар розилигини ҳам олиб ташла»).
 * Қулфланади:
 *   D  `intercity_drivers.driverAge` — фақат эгаси: 18..99 бутун сон ёки ўчириш; 17 / 100 / каср / сатр / бегона — рад
 *   S  `maleCount` `femaleCount` `genderUpdatedAt` `passengerAges` — ФАҚАТ сервер: эгаси ошира/камайтира/
 *      ўчира/яратишда қўша олмайди; ўзгармаган қиймат (эски APK set-merge) ўтади; Admin SDK ва админ йўли ўзгармади
 *   L  эски APK ёзувлари (registerDriverSchedule set merge, панел, ёпиш, кўчириш, autoAccept, startTrip) ўтади
 */
'use strict';
const path = require('path');
const fs = require('fs');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');
const { deleteField, serverTimestamp } = require('firebase/firestore');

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
  const listing = (over = {}) => ({
    name: 'D', phone: DRIVER, phoneDigits: DRIVER, seats: 3, seatCapacity: 4, price: 70000,
    from: 'Xorazm', to: 'Toshkent', hour: 8, minute: 0, scheduleDate: '2026-12-20',
    isActive: true, isOnPanel: true, billingTripId: 'tPub', rating: 4.5, ...over,
  });

  async function seed({ rideOver = {}, noRide = false } = {}) {
    await testEnv.clearFirestore();
    await testEnv.withSecurityRulesDisabled(async (c) => {
      const f = c.firestore();
      await f.collection('users').doc(ADMIN).set({ phone: ADMIN, role: 'admin' });
      await f.collection('users').doc(DRIVER).set({ phone: DRIVER, birthDate: '1985-05-05', name: 'Karim' });
      await f.collection('taxi_trips').doc('tPub').set({ driverUid: DRIVER, status: 'published' });
      await f.collection('taxi_trips').doc('tPub2').set({ driverUid: DRIVER, status: 'published' });
      if (!noRide) {
        await f.collection('intercity_drivers').doc(DRIVER).set(listing({
          maleCount: 1, femaleCount: 1, passengerAges: [25, 41], genderUpdatedAt: new Date(), ...rideOver,
        }));
      }
    });
  }

  // ══ D: driverAge ═════════════════════════════════════════════════════
  await check('D1: эгаси 18, 38, 99 ёза олади (розилик талаб қилинмайди)', async () => {
    await seed();
    for (const a of [18, 38, 99]) {
      await assertSucceeds(ride(dbD).update({ driverAge: a, updatedAt: new Date() }));
    }
  });
  await check('D2: нотўғри қиймат → РАД (17, 100, 0, -5, 38.5, "38", null, {}, [38])', async () => {
    await seed();
    for (const v of [17, 100, 0, -5, 38.5, '38', null, {}, [38]]) {
      await assertFails(ride(dbD).update({ driverAge: v }));
    }
  });
  await check('D3: ўчириш (FieldValue.delete) — РУХСАТ (сана йўқ/18 дан кичик бўлиб қолса)', async () => {
    await seed({ rideOver: { driverAge: 38 } });
    await assertSucceeds(ride(dbD).update({ driverAge: deleteField() }));
  });
  await check('D4: БЕГОНА бировнинг рейсига ёш ёза олмайди', async () => {
    await seed();
    await assertFails(ride(dbO).update({ driverAge: 30 }));
    await assertFails(ride(dbO).set({ driverAge: 30 }, { merge: true }));
    await assertFails(ride(dbO).update({ driverAge: deleteField() }));
  });
  await check('D5: янги ҳужжат: тўғри ёш — РУХСАТ; 17 — РАД; ёшсиз — РУХСАТ', async () => {
    await seed({ noRide: true });
    await assertFails(ride(dbD).set(listing({ driverAge: 17 })));
    await assertSucceeds(ride(dbD).set(listing({ driverAge: 38 })));
    await seed({ noRide: true });
    await assertSucceeds(ride(dbD).set(listing()));
  });

  // ══ S: сервер йиғиндилари (maleCount/femaleCount/genderUpdatedAt/passengerAges) ═══
  await check('S1: эгаси femaleCount ошира олмайди, maleCount камайтира олмайди', async () => {
    await seed();
    await assertFails(ride(dbD).update({ femaleCount: 3 }));
    await assertFails(ride(dbD).update({ maleCount: 0 }));
    await assertFails(ride(dbD).set({ femaleCount: 2, updatedAt: new Date() }, { merge: true }));
    await assertFails(ride(dbD).update({ maleCount: 0, femaleCount: 0 }));
  });
  await check('S2: эгаси йиғиндиларни ўчира олмайди, genderUpdatedAt ёза олмайди', async () => {
    await seed();
    await assertFails(ride(dbD).update({ maleCount: deleteField() }));
    await assertFails(ride(dbD).update({ femaleCount: deleteField() }));
    await assertFails(ride(dbD).update({ genderUpdatedAt: serverTimestamp() }));
    await assertFails(ride(dbD).update({ genderUpdatedAt: deleteField() }));
  });
  await check('S3: эгаси passengerAges ёза / ўзгартира / ўчира олмайди', async () => {
    await seed();
    await assertFails(ride(dbD).update({ passengerAges: [25, 41, 30] }));
    await assertFails(ride(dbD).update({ passengerAges: [] }));
    await assertFails(ride(dbD).update({ passengerAges: deleteField() }));
    await assertFails(ride(dbD).set({ passengerAges: [20] }, { merge: true }));
  });
  await check('S4: янги ҳужжатда йиғиндилар (ҳатто 0) — РАД', async () => {
    await seed({ noRide: true });
    await assertFails(ride(dbD).set(listing({ maleCount: 0 })));
    await assertFails(ride(dbD).set(listing({ femaleCount: 2 })));
    await assertFails(ride(dbD).set(listing({ passengerAges: [] })));
    await assertFails(ride(dbD).set(listing({ genderUpdatedAt: new Date() })));
  });
  await check('S5: ўзгармаган қиймат (set merge шу сонлар билан) — РУХСАТ (affectedKeys ичига тушмайди)', async () => {
    await seed();
    await assertSucceeds(ride(dbD).set({ maleCount: 1, femaleCount: 1, updatedAt: new Date() }, { merge: true }));
  });
  await check('S6: бегона ҳам — РАД', async () => {
    await seed();
    await assertFails(ride(dbO).update({ femaleCount: 4 }));
    await assertFails(ride(dbO).update({ passengerAges: [30] }));
  });
  await check('S7: сервер (Admin SDK — rules четлаб ўтилади) ва админ йўли ўзгармади', async () => {
    await seed();
    await testEnv.withSecurityRulesDisabled(async (c) => {
      await c.firestore().collection('intercity_drivers').doc(DRIVER)
        .update({ maleCount: 2, femaleCount: 0, passengerAges: [33], genderUpdatedAt: new Date() });
    });
    await assertSucceeds(ride(dbA).update({ maleCount: 0, femaleCount: 0 }));
  });

  // ══ L: эски APK ёзувлари (янги майдонлар бор ҳужжатда) ════════════════
  await check('L1: registerDriverSchedule set-merge шакли (янги рейс tPub2) — РУХСАТ', async () => {
    await seed({ rideOver: { driverAge: 45, isActive: false } });
    await assertSucceeds(ride(dbD).set({
      name: 'D', phone: DRIVER, phoneDigits: DRIVER, car: 'Nexia', plate: '90A123BC', seatCapacity: 4, seats: 4,
      price: 80000, hour: 9, minute: 30, scheduleDate: '2026-12-21', isActive: true, isOnPanel: true,
      billingTripId: 'tPub2', rating: 4.5, from: 'Xorazm', to: 'Toshkent', stops: ['Xorazm', 'Toshkent'],
      routeLabel: 'Xorazm → Toshkent', updatedAt: new Date(),
    }, { merge: true }));
  });
  await check('L2: панел / кўчириш / ёпиш патчлари — РУХСАТ', async () => {
    await seed({ rideOver: { driverAge: 45 } });
    await assertSucceeds(ride(dbD).set({ isOnPanel: false, updatedAt: new Date() }, { merge: true }));
    await assertSucceeds(ride(dbD).set({ scheduleDate: '2026-12-22', hour: 7, minute: 0 }, { merge: true }));
    await assertSucceeds(ride(dbD).set({ isActive: false, isOnPanel: false, updatedAt: new Date() }, { merge: true }));
  });
  await check('L3: autoAccept / startTrip / closeExpired (batch.update) — РУХСАТ', async () => {
    await seed();
    await assertSucceeds(ride(dbD).update({ autoAcceptBookings: true, updatedAt: new Date() }));
    await assertSucceeds(ride(dbD).update({ tripStatus: 'in_progress', tripStartedAt: new Date(), updatedAt: new Date() }));
    await assertSucceeds(ride(dbD).update({ isActive: false, updatedAt: new Date() }));
  });
  await check('L4: админ (тўлиқ set, «Haydovchi qöşiş») — аввалгидек РУХСАТ', async () => {
    await seed();
    await assertSucceeds(ride(dbA).set({ name: 'X', phone: DRIVER, isActive: true, rating: 4.5 }));
  });

  await testEnv.cleanup();
  const passed = results.filter(Boolean).length;
  console.log(`\n${passed}/${results.length} passed`);
  process.exit(passed === results.length ? 0 : 1);
})().catch((e) => { console.error(e); process.exit(1); });
