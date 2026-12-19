/**
 * Шаҳарлараро аниқ ёш (эга 2026-12-19) — ҲАҚИҚИЙ `functions/index.js`: `intercityCreateBooking`,
 * `intercityCancelBooking`, `intercityCompleteBooking` (callable) ва `onIntercityBookingCreated` /
 * `onIntercityBookingUpdated` (trigger) `.run()` орқали, Firestore Emulator.
 *
 *   firebase emulators:exec --only firestore --project demo-ic-age-cf \
 *     "node functions/test/intercity_age_cf.test.js"
 *
 * Қулфланади:
 *   A1  бронь эгасининг ёши СЕРВЕР `users/{caller}` дан (birthDate + showAge); клиент юборган
 *       `userBirthDate` ёшга таъсир қилмайди; бронга фақат `userAge` (йил), сана эмас
 *   A2  розилик йўқ/false, сана йўқ/нотўғри, 18 дан кичик → `userAge` ёзилмайди (бронь барибир яратилади)
 *   A3  9 хонали мерос `users` ҳужжати ҳам ўқилади
 *   A4  `passengerAges` — pending+confirmed бронлардан, ўсиш тартибида, maleCount/femaleCount билан бир ёзувда
 *   A5  бекор/якун → чиқади; trigger қайта ишласа (retry) икки марта санамайди
 *   A6  эски бронь (`userAge` йўқ) / нотўғри қиймат санамайди; туғилган сана рейс ҳужжатига ёзилмайди
 */
'use strict';
process.env.TZ = 'UTC';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-ic-age-cf';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index');
const admin = require('firebase-admin');
const db = admin.firestore();

const D = '998901110001'; // ҳайдовчи
const P1 = '998905550001';
const P2 = '998905550002';
const P3 = '998905550003';
const P4 = '998905550004';

const ctxOf = (phone) => ({ auth: { uid: `uid_${phone}`, token: { phone_number: `+${phone}` } } });
const call = (name, data, phone) => fns[name].run(data, ctxOf(phone));

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.message}`);
  }
};
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${
    process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
const get = async (path) => (await db.doc(path).get()).data();

/** Бугун (Тошкент) айнан [age] ёшда: туғилган куни бир ой олдин ўтган. */
function bornYearsAgo(age) {
  const t = new Date(Date.now() + 5 * 3600 * 1000);
  t.setUTCMonth(t.getUTCMonth() - 1);
  const y = t.getUTCFullYear() - age;
  const mm = String(t.getUTCMonth() + 1).padStart(2, '0');
  const dd = String(Math.min(t.getUTCDate(), 28)).padStart(2, '0');
  return `${y}-${mm}-${dd}`;
}

async function seedDriver(over = {}) {
  await db.collection('intercity_drivers').doc(D).set({
    name: 'Karim', phone: D, phoneDigits: D, seats: 4, seatCapacity: 4, price: 100000, isActive: true,
    from: 'Gurlan', to: 'Toshkent', routeLabel: 'Gurlan → Toshkent', ...over,
  });
}
const seedUser = (id, data) => db.collection('users').doc(id).set({ phone: id, ...data });

async function book(phone, extra = {}) {
  const r = await call('intercityCreateBooking', {
    driverId: D, passengers: 1, pricePerSeat: 100000, userName: 'Y', userGender: 'female',
    userBirthDate: '1950-01-01', fromCity: 'Gurlan', toCity: 'Toshkent', ...extra,
  }, phone);
  assert.strictEqual(r.ok, true, JSON.stringify(r));
  return r.bookingId;
}
async function runCreated(bookingId) {
  const snap = await db.collection('intercity_bookings').doc(bookingId).get();
  await fns.onIntercityBookingCreated.run(snap, { params: { bookingId } });
}
async function runUpdated(bookingId, beforeData) {
  const after = await db.collection('intercity_bookings').doc(bookingId).get();
  const before = { data: () => beforeData, id: bookingId };
  await fns.onIntercityBookingUpdated.run({ before, after }, { params: { bookingId } });
}

(async () => {
  await clearEmulator();
  await seedDriver();

  // ══ A1 / A2 / A3: бронь ёзуви ═══════════════════════════════════════
  await check('A1: розилик + сана → userAge серверда users ҳужжатидан (клиент санаси 1950 эмас)', async () => {
    await seedUser(P1, { showAge: true, birthDate: bornYearsAgo(30) });
    const id = await book(P1, { userBirthDate: '1950-01-01' });
    const b = await get(`intercity_bookings/${id}`);
    assert.strictEqual(b.userAge, 30);
    assert.ok(Number.isInteger(b.userAge));
    assert.ok(!('userAgeRange' in b));
  });
  await check('A2: showAge false → userAge йўқ, бронь яратилди', async () => {
    await seedUser(P2, { showAge: false, birthDate: bornYearsAgo(40) });
    const id = await book(P2);
    const b = await get(`intercity_bookings/${id}`);
    assert.strictEqual(b.status, 'pending');
    assert.ok(!('userAge' in b));
  });
  await check('A2: розилик майдони йўқ (ҳеч сўралмаган) ёки эски showAgeRange → userAge йўқ', async () => {
    for (const data of [{ birthDate: bornYearsAgo(40) }, { showAgeRange: true, birthDate: bornYearsAgo(40) }]) {
      await clearEmulator(); await seedDriver();
      await seedUser(P3, data);
      const id = await book(P3);
      assert.ok(!('userAge' in (await get(`intercity_bookings/${id}`))), JSON.stringify(data));
    }
  });
  await check('A2: розилик бор, лекин сана йўқ / нотўғри / 17 ёш → userAge йўқ', async () => {
    for (const [phone, bd] of [[P1, undefined], [P2, '1990-02-30'], [P3, bornYearsAgo(17)]]) {
      await clearEmulator(); await seedDriver();
      await seedUser(phone, bd === undefined ? { showAge: true } : { showAge: true, birthDate: bd });
      const id = await book(phone);
      assert.ok(!('userAge' in (await get(`intercity_bookings/${id}`))), String(bd));
    }
  });
  await check('A2: users ҳужжати умуман йўқ → бронь яратилади, userAge йўқ', async () => {
    await clearEmulator(); await seedDriver();
    const id = await book(P4);
    assert.ok(!('userAge' in (await get(`intercity_bookings/${id}`))));
  });
  await check('A3: 9 хонали мерос users ҳужжати ҳам ўқилади', async () => {
    await clearEmulator(); await seedDriver();
    await seedUser(P2.slice(3), { showAge: true, birthDate: bornYearsAgo(60) });
    const id = await book(P2);
    assert.strictEqual((await get(`intercity_bookings/${id}`)).userAge, 60);
  });

  // ══ A4 / A5 / A6: рейс ҳужжатидаги рўйхат ═══════════════════════════
  await clearEmulator(); await seedDriver({ seats: 4 });
  await seedUser(P1, { showAge: true, birthDate: bornYearsAgo(41) });
  await seedUser(P2, { showAge: true, birthDate: bornYearsAgo(25) });
  await seedUser(P3, { showAge: false, birthDate: bornYearsAgo(20) });
  let ids = [];
  await check('A4: 3 бронь (2 розиликли) → passengerAges [25, 41] (ўсиш тартиби), maleCount/femaleCount ҳам', async () => {
    ids = [await book(P1), await book(P2, { userGender: 'male' }), await book(P3)];
    for (const id of ids) await runCreated(id);
    const d = await get(`intercity_drivers/${D}`);
    assert.deepStrictEqual(d.passengerAges, [25, 41]);
    assert.strictEqual(d.femaleCount, 2); assert.strictEqual(d.maleCount, 1);
    assert.ok(d.genderUpdatedAt);
  });
  await check('A6: рейс ҳужжатида туғилган сана йўқ (фақат ёшлар рўйхати)', async () => {
    const d = await get(`intercity_drivers/${D}`);
    const json = JSON.stringify(d);
    for (const bad of ['birthDate', 'userBirthDate', bornYearsAgo(41), bornYearsAgo(25), '1950-01-01']) {
      assert.ok(!json.includes(bad), bad);
    }
    assert.ok(d.passengerAges.every((a) => Number.isInteger(a) && a >= 18 && a <= 99));
  });
  await check('A5: trigger қайта ишласа (retry) — рўйхат ўзгармайди', async () => {
    await runCreated(ids[0]); await runCreated(ids[0]);
    assert.deepStrictEqual((await get(`intercity_drivers/${D}`)).passengerAges, [25, 41]);
  });
  await check('A5: йўловчи бекор қилди → 25 чиқади', async () => {
    const before = await get(`intercity_bookings/${ids[1]}`);
    const r = await call('intercityCancelBooking', { bookingId: ids[1] }, P2);
    assert.strictEqual(r.ok, true);
    await runUpdated(ids[1], before);
    await runUpdated(ids[1], before); // retry
    const d = await get(`intercity_drivers/${D}`);
    assert.deepStrictEqual(d.passengerAges, [41]);
    assert.strictEqual(d.maleCount, 0);
  });
  await check('A5: ҳайдовчи якунлади → бўш рўйхат', async () => {
    const before = await get(`intercity_bookings/${ids[0]}`);
    const r = await call('intercityCompleteBooking', { bookingId: ids[0] }, D);
    assert.strictEqual(r.ok, true);
    await runUpdated(ids[0], before);
    assert.deepStrictEqual((await get(`intercity_drivers/${D}`)).passengerAges, []);
  });
  await check('A6: эски бронь (userAge йўқ) ва нотўғри қиймат санамайди', async () => {
    await db.collection('intercity_bookings').doc('legacy1').set({
      driverId: D, userPhone: P4, status: 'confirmed', passengers: 2, userGender: 'male', userBirthDate: '1990-01-01',
    });
    await db.collection('intercity_bookings').doc('legacy2').set({
      driverId: D, userPhone: P4, status: 'pending', passengers: 1, userAge: 15,
    });
    await runCreated('legacy1');
    const d = await get(`intercity_drivers/${D}`);
    assert.deepStrictEqual(d.passengerAges, []);
    assert.strictEqual(d.maleCount, 2);
  });

  const passed = results.filter(Boolean).length;
  console.log(`\n${passed}/${results.length} passed`);
  process.exit(passed === results.length ? 0 : 1);
})().catch((e) => { console.error(e); process.exit(1); });
