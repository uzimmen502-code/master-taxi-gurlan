/**
 * `queue/{driverId}` — майдон ТУРЛАРИ ва ЧЕГАРАЛАРИ (эга 2026-12-15, «ҳа, тузат»; rules patch
 * `queue_type_validation_rules.patch`, репо илдизида).
 *
 * Жонли rules манбаи бу реподаги `firestore.rules` ЭМАС (эскирган) — patch `rules-liked` worktree
 * нусхасига (жонли c3cab244 = 35123258) қўлланган файлда ишга туширинг:
 *   $env:AVA_RULES_PATH="<patched>\firestore.rules"
 *   firebase emulators:exec --only firestore --project demo-qtypes "node test/queue_type_rules.test.js"
 *
 *  O. Эски APK'нинг ҲАР БИР `queue` ёзуви (кодда топилган айнан шакли; queue_sort_key_guard_rules
 *     O1–O17 билан бир хил рўйхат + admin ёзувлари) — РУХСАТ.
 *  N. Янги илова ёзувлари (serverTimestamp, кўчирилган кунлик ҳисоблагичлар) — РУХСАТ.
 *  W. Нотўғри тур / чегарадан ташқари (ҳар бир текшириладиган майдон) — РАД (update, create, admin).
 *  L. Ҳужжатда қолган эски бузуқ қиймат бошқа ёзувни бузмайди; уни ўчириш/тузатиш — рухсат;
 *     бошқа бузуқ қийматга алмаштириш — рад.
 *  X. Бегона ёзув (йўловчи / бошқа ҳайдовчи / кирмаган) — аввалгидек рад.
 */
'use strict';
const path = require('path');
const fs = require('fs');
const assert = require('assert');
const {
  initializeTestEnvironment,
  assertSucceeds,
  assertFails,
} = require('@firebase/rules-unit-testing');
const { increment, serverTimestamp, deleteField, Timestamp: CTimestamp } = require('firebase/firestore');

const PROJECT = process.env.GCLOUD_PROJECT || 'demo-qtypes';
process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8080';
const RULES_PATH = process.env.AVA_RULES_PATH || path.join(__dirname, '..', '..', 'firestore.rules');
const [HOST, PORT] = process.env.FIRESTORE_EMULATOR_HOST.split(':');

const DRIVER = '998905557701';
const LOCAL = '998905557702';
const NEWBIE = '998905557703';
const PASSENGER = '998905557799';
const OTHER_DRIVER = '998905557798';
const ADMIN_PHONE = '998901117733';

const ago = (ms) => CTimestamp.fromMillis(Date.now() - ms);
const ahead = (ms) => CTimestamp.fromMillis(Date.now() + ms);

/** Эски APK marshrut `register` (marshrut_driver_repository.dart:346, ilova c80b7153) — full set. */
function registerPayload(id, over = {}) {
  return {
    driverId: id, driverName: 'Ali', driverPhone: id, car: 'Damas', plate: '01A123BC',
    taxiType: 'marshrut', from: 'Ёрмиш МФЙ', to: 'Гурлан бозори', stops: ['Ёрмиш МФЙ', 'Обод МФЙ', 'Гурлан бозори'],
    direction: 'forward', seats: 6, seatsLeft: 6, scheduleId: 'S1', date: '2026-12-15', startTime: '07:00',
    plannedStartAt: ahead(3600 * 1000), queueEligibleAt: ahead(3600 * 1000),
    todayTrips: 0, todayRejects: 0, todayTimeouts: 0, isActive: false, expiresAt: ahead(12 * 3600 * 1000),
    ...over,
  };
}

async function main() {
  const testEnv = await initializeTestEnvironment({
    projectId: PROJECT,
    firestore: { rules: fs.readFileSync(RULES_PATH, 'utf8'), host: HOST, port: Number(PORT) },
  });
  console.log(`rules: ${RULES_PATH}`);
  const results = [];
  const check = async (name, fn) => {
    try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
      results.push(false); console.log(`FAIL - ${name} :: ${e && e.message}`);
    }
  };

  await testEnv.clearFirestore();
  const seed = (id, data) => testEnv.withSecurityRulesDisabled((ctx) =>
    ctx.firestore().collection('queue').doc(id).set(data));
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await db.collection('users').doc(ADMIN_PHONE).set({ role: 'admin' });
    for (const [p, acc] of [[DRIVER, 'accD'], [LOCAL, 'accL'], [NEWBIE, 'accN'], [OTHER_DRIVER, 'accO']]) {
      await db.collection('users').doc(p).set({ accountId: acc });
      await db.collection('provider_capabilities').doc(acc).set({
        identity: { accountId: acc, primaryUid: p },
        taxi: { active: true, taxiTypes: ['marshrut', 'alone', 'intercity'] },
        status: { taxi: 'verified' },
      });
    }
    await db.collection('users').doc(PASSENGER).set({});
  });
  const ctxFor = (p) => testEnv.authenticatedContext(`uid_${p}`, { phone_number: `+${p}` }).firestore();
  const driver = ctxFor(DRIVER);
  const local = ctxFor(LOCAL);
  const newbie = ctxFor(NEWBIE);
  const passenger = ctxFor(PASSENGER);
  const other = ctxFor(OTHER_DRIVER);
  const adminDb = ctxFor(ADMIN_PHONE);
  const anon = testEnv.unauthenticatedContext().firestore();
  const q = (db, id) => db.collection('queue').doc(id);

  // ── O. Эски APK ёзувлари — РУХСАТ ──────────────────────────────────────
  await check('O0 register (create, full set) — рухсат', () => assertSucceeds(q(driver, DRIVER).set(registerPayload(DRIVER))));
  const oldApk = [
    ['O1 goOnline (телефон вақти, delete)', () => q(driver, DRIVER).set({
      isActive: true, dispatchTimeoutStreak: 0, autoPausedReason: deleteField(), autoPausedAt: deleteField(),
      plannedStartAt: ago(3 * 3600 * 1000), actualOnlineAt: ago(2000), queueEligibleAt: ago(2000),
      lat: 41.55, lng: 60.63, updatedAt: serverTimestamp() }, { merge: true })],
    ['O2 heartbeat (d20bc7de гача)', () => q(driver, DRIVER).set({
      lat: 41.56, lng: 60.64, updatedAt: serverTimestamp(), lastSeenAt: serverTimestamp() }, { merge: true })],
    ['O3a acceptMarshrutRide (+1)', () => q(driver, DRIVER).set({
      seatsLeft: 5, isActive: true, todayTrips: increment(1), updatedAt: serverTimestamp() }, { merge: true })],
    ['O3b acceptMarshrutRide (streak 0)', () => q(driver, DRIVER).set({
      dispatchTimeoutStreak: 0, lastAcceptedAt: serverTimestamp(), updatedAt: serverTimestamp() }, { merge: true })],
    ['O4 rejectRide → _applyDispatchPolicy', () => q(driver, DRIVER).set({
      dispatchRejectCount: increment(1), todayRejects: increment(1), lastRejectedAt: serverTimestamp(),
      updatedAt: serverTimestamp() }, { merge: true })],
    ['O5 timeout (ҳайдовчи tx, avto-pauza)', () => q(driver, DRIVER).set({
      dispatchTimeoutStreak: 3, dispatchTimeoutCount: increment(1), todayTimeouts: increment(1),
      lastTimeoutAt: serverTimestamp(), updatedAt: serverTimestamp(), isActive: false,
      autoPausedReason: 'dispatch_timeout_streak', autoPausedAt: serverTimestamp() }, { merge: true })],
    ['O6 ўрин қайтди (_writeMarshrutSeatInTransaction)', () => q(driver, DRIVER).set({
      seatsLeft: 6, isActive: true, updatedAt: serverTimestamp() }, { merge: true })],
    ['O7 acceptRide marshrut (0 ўрин → isActive:false)', () => q(driver, DRIVER).set({
      seatsLeft: 0, isActive: false, updatedAt: serverTimestamp() }, { merge: true })],
    ['O8 _resetDriverDispatchStats', () => q(driver, DRIVER).set({
      dispatchTimeoutStreak: 0, updatedAt: serverTimestamp() }, { merge: true })],
    ['O9 syncCarFields', () => q(driver, DRIVER).set({
      car: 'Damas', plate: '01A124BC', seats: 6, seatsLeft: 5, updatedAt: serverTimestamp() }, { merge: true })],
    ['O10 switchDirection', () => q(driver, DRIVER).update({ direction: 'backward', seatsLeft: 6, isActive: true })],
    ['O11 reactivateAutoPaused', () => q(driver, DRIVER).set({
      isActive: true, dispatchTimeoutStreak: 0, autoPausedReason: deleteField(), autoPausedAt: deleteField(),
      reactivatedAt: serverTimestamp(), updatedAt: serverTimestamp() }, { merge: true })],
    ['O12 goOffline (delete)', () => q(driver, DRIVER).update({
      isActive: false, actualOnlineAt: deleteField(), queueEligibleAt: deleteField() })],
    ['O13 register қайта (full set, янги жадвал, ҳисоблагичлар 0)', () => q(driver, DRIVER).set(
      registerPayload(DRIVER, { scheduleId: 'S2', startTime: '08:00' }))],
  ];
  for (const [name, w] of oldApk) await check(`${name} — рухсат`, () => assertSucceeds(w()));

  await check('O14 registerDriverSchedule (create, alone, stops: [], onlineAt serverTimestamp) — рухсат', () =>
    assertSucceeds(q(local, LOCAL).set({
      driverId: LOCAL, driverName: 'Vali', driverPhone: LOCAL, car: 'Cobalt', plate: '01B', taxiType: 'alone',
      from: '', to: '', stops: [], scheduleId: 'L1', seats: 1, seatsLeft: 1, date: '2026-12-15',
      onlineAt: serverTimestamp(), isActive: true, expiresAt: ahead(8 * 3600 * 1000) })));
  await check('O15 join (full set, lat/lng: null, onlineAt ортга) — рухсат', () =>
    assertSucceeds(q(local, LOCAL).set({
      driverId: LOCAL, driverName: 'Vali', driverPhone: LOCAL, car: 'Cobalt', plate: '01B', taxiType: 'alone',
      from: '', to: '', scheduleId: 'L1', seats: 1, seatsLeft: 1, date: '2026-12-15',
      onlineAt: ago(3 * 3600 * 1000), plannedStartAt: ago(3600 * 1000), actualOnlineAt: ago(1500),
      queueEligibleAt: ago(1500), todayTrips: 0, todayRejects: 0, todayTimeouts: 0, isActive: true,
      lat: null, lng: null })));
  await check('O16 decrementSeats / incrementSeats / leave — рухсат', async () => {
    await assertSucceeds(q(local, LOCAL).update({ seatsLeft: increment(-1) }));
    await assertSucceeds(q(local, LOCAL).set({ seatsLeft: increment(1), isActive: true }, { merge: true }));
    await assertSucceeds(q(local, LOCAL).update({ isActive: false }));
  });
  await check('O17 intercity registerDriverSchedule (stops 4 та, from/to матн) — рухсат', () =>
    assertSucceeds(q(other, OTHER_DRIVER).set({
      driverId: OTHER_DRIVER, driverName: 'Sardor', driverPhone: '+998 90 555 77 98', car: 'Cobalt', plate: '90A777AA',
      taxiType: 'intercity', from: 'Гурлан', to: 'Тошкент', stops: ['Гурлан', 'Урганч', 'Бухоро', 'Тошкент'],
      scheduleId: 'I1', seats: 4, seatsLeft: 4, date: '2026-12-16', onlineAt: serverTimestamp(), isActive: true,
      expiresAt: ahead(36 * 3600 * 1000) })));
  await check('O18 admin: intercity toggle / reactivateAutoPausedDriver — рухсат', async () => {
    await assertSucceeds(q(adminDb, OTHER_DRIVER).set({ isActive: false, updatedAt: serverTimestamp() }, { merge: true }));
    await assertSucceeds(q(adminDb, DRIVER).set({
      isActive: true, dispatchTimeoutStreak: 0, autoPausedReason: deleteField(), autoPausedAt: deleteField(),
      reactivatedAt: serverTimestamp(), updatedAt: serverTimestamp() }, { merge: true }));
  });
  const stops32 = Array.from({ length: 32 }, (_, i) => `МФЙ ${i}`);
  await check('O19 32 бекатли маршрут (чегарада) merge — рухсат', () => assertSucceeds(q(driver, DRIVER).set({
    stops: stops32 }, { merge: true })));
  await check('O20 энг оғир ёзув: 32 бекат + ҳамма майдон, full set (update) ва create — рухсат (rules ифода чегараси)', async () => {
    await assertSucceeds(q(driver, DRIVER).set(registerPayload(DRIVER, {
      stops: stops32, scheduleId: 'S9', lat: 41.5, lng: 60.6, price: 7000, onlineAt: ago(1000),
      actualOnlineAt: ago(500) })));
    await assertSucceeds(q(newbie, NEWBIE).set(registerPayload(NEWBIE, {
      stops: stops32, lat: 41.5, lng: 60.6, price: 7000, onlineAt: ago(1000), actualOnlineAt: ago(500) })));
    await testEnv.withSecurityRulesDisabled((ctx) => ctx.firestore().collection('queue').doc(NEWBIE).delete());
  });
  await check('O21 бошқа (текширилмайдиган) майдонлар: эски/номаълум турлар чекланмайди (date, seats, isActive …)', () =>
    assertSucceeds(q(driver, DRIVER).set({ date: '2026-12-15', seats: 6, isActive: true, startTime: '07:00',
      dispatchTimeoutStreak: 0, someLegacyField: 'x' }, { merge: true })));

  // ── B. Бутун batch (rules ифода чегараси batch'да ҳам етарлими) ─────────────────────────
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await db.collection('drivers').doc(DRIVER).set({ phone: DRIVER, name: 'Ali', taxiType: 'marshrut' });
    await db.collection('drivers').doc(LOCAL).set({ phone: LOCAL, name: 'Vali', taxiType: 'alone' });
    await db.collection('schedules').doc('S_OLD_B').set({ driverId: DRIVER, taxiType: 'marshrut',
      date: '2026-12-15', isActive: true, seats: 6 });
  });
  await check('B1 register batch (эски old schedule off + profile + drivers + янги schedule + queue, 32 бекат) — рухсат', async () => {
    const b = driver.batch();
    const ts = ahead(3600 * 1000);
    b.update(driver.collection('schedules').doc('S_OLD_B'), { isActive: false });
    b.set(driver.collection('users').doc(DRIVER).collection('driverProfiles').doc('marshrut'), {
      uid: DRIVER, driverName: 'Ali', driverPhone: DRIVER, carModel: 'Damas', plate: '01A123BC', seats: 6,
      stops: stops32, startTime: '07:00', updatedAt: serverTimestamp() });
    b.set(driver.collection('drivers').doc(DRIVER), {
      name: 'Ali', phone: DRIVER, car: 'Damas', plate: '01A123BC', taxiType: 'marshrut', seats: 6, stops: stops32,
      isOnline: false, isAvailable: true, seatsLeft: 6, startTime: '07:00', plannedStartAt: ts,
      todayTrips: 0, todayRejects: 0, todayTimeouts: 0, todayFrom: 'A', todayTo: 'B', updatedAt: serverTimestamp() },
    { merge: true });
    b.set(driver.collection('schedules').doc('S_NEW_B'), {
      driverId: DRIVER, driverName: 'Ali', driverPhone: DRIVER, car: 'Damas', plate: '01A123BC', taxiType: 'marshrut',
      date: '2026-12-15', from: 'A', to: 'B', stops: stops32, direction: 'forward', seats: 6, seatsLeft: 6,
      startTime: '07:00', plannedStartAt: ts, queueEligibleAt: ts, todayTrips: 0, todayRejects: 0, todayTimeouts: 0,
      isActive: true, expiresAt: ahead(12 * 3600 * 1000), createdAt: serverTimestamp() });
    b.set(driver.collection('queue').doc(DRIVER), registerPayload(DRIVER, { stops: stops32, scheduleId: 'S_NEW_B' }));
    await assertSucceeds(b.commit());
  });
  await check('B2 registerDriverSchedule batch (schedule + queue + drivers merge) — рухсат', async () => {
    const b = local.batch();
    b.set(local.collection('schedules').doc('L_NEW_B'), {
      driverId: LOCAL, driverName: 'Vali', driverPhone: LOCAL, car: 'Cobalt', plate: '01B', taxiType: 'alone',
      date: '2026-12-15', from: '', to: '', stops: [], direction: '', seats: 1, seatsLeft: 1, isActive: true,
      expiresAt: ahead(8 * 3600 * 1000), createdAt: serverTimestamp(), startTime: '08:00', endTime: '20:00' });
    b.set(local.collection('queue').doc(LOCAL), {
      driverId: LOCAL, driverName: 'Vali', driverPhone: LOCAL, car: 'Cobalt', plate: '01B', taxiType: 'alone',
      from: '', to: '', stops: [], scheduleId: 'L_NEW_B', seats: 1, seatsLeft: 1, date: '2026-12-15',
      onlineAt: serverTimestamp(), isActive: true, expiresAt: ahead(8 * 3600 * 1000),
      todayTrips: 0, todayRejects: 0, todayTimeouts: 0 });
    b.set(local.collection('drivers').doc(LOCAL), { isAvailable: true, todayFrom: '', todayTo: '', seatsLeft: 1,
      updatedAt: serverTimestamp() }, { merge: true });
    await assertSucceeds(b.commit());
  });

  // ── N. Янги илова ───────────────────────────────────────────────────────
  await check('N1 goOnline (queue: serverTimestamp) — рухсат', () => assertSucceeds(q(driver, DRIVER).set({
    isActive: true, dispatchTimeoutStreak: 0, autoPausedReason: deleteField(), autoPausedAt: deleteField(),
    actualOnlineAt: serverTimestamp(), queueEligibleAt: serverTimestamp(), lat: 41.5, lng: 60.6,
    updatedAt: serverTimestamp() }, { merge: true })));
  await check('N2 register шу кунда — кунлик ҳисоблагичлар КЎЧИРИЛДИ (3/1/2), queueEligibleAt serverTimestamp — рухсат', () =>
    assertSucceeds(q(driver, DRIVER).set(registerPayload(DRIVER, {
      scheduleId: 'S3', queueEligibleAt: serverTimestamp(), todayTrips: 3, todayRejects: 1, todayTimeouts: 2 }))));
  await check('N3 registerDriverSchedule — ҳисоблагичлар билан — рухсат', () => assertSucceeds(q(local, LOCAL).set({
    driverId: LOCAL, driverName: 'Vali', driverPhone: LOCAL, car: 'Cobalt', plate: '01B', taxiType: 'alone',
    from: '', to: '', stops: [], scheduleId: 'L2', seats: 1, seatsLeft: 1, date: '2026-12-15',
    onlineAt: serverTimestamp(), isActive: true, expiresAt: ahead(8 * 3600 * 1000),
    todayTrips: 0, todayRejects: 0, todayTimeouts: 0 })));
  await check('N4 join (serverTimestamp, ҳисоблагичлар сақланди) — рухсат', () => assertSucceeds(q(local, LOCAL).set({
    driverId: LOCAL, driverName: 'Vali', driverPhone: LOCAL, car: 'Cobalt', plate: '01B', taxiType: 'alone',
    from: '', to: '', scheduleId: 'L2', seats: 1, seatsLeft: 1, date: '2026-12-15', onlineAt: ago(1000),
    actualOnlineAt: serverTimestamp(), queueEligibleAt: serverTimestamp(), todayTrips: 0, todayRejects: 0,
    todayTimeouts: 0, isActive: true, lat: 41.5, lng: 60.6 })));

  // ── W. Нотўғри тур / чегара — РАД ───────────────────────────────────────
  const NaNv = Number.NaN;
  // Эски парсер cast қиладиган ҳар майдон (21 + stops): тури; сонлар — NaN/±Infinity; ҳисоблагичлар ≥ 0.
  const bad = [
    ['driverName', 5], ['driverPhone', true], ['car', { a: 1 }], ['plate', ['x']], ['taxiType', 1], ['from', 2],
    ['to', 3], ['direction', 1], ['scheduleId', 7], ['driverName', 'x'.repeat(2001)],
    ['scheduleId', 'a/b'], ['scheduleId', '..'], ['scheduleId', '__x__'],
    ['stops', 'Ёрмиш МФЙ'], ['stops', [1]], ['stops', ['A', null]], ['stops', ['A', 5]], ['stops', [{ a: 'A' }]],
    ['stops', [...Array.from({ length: 13 }, (_, i) => `S${i}`), 7]], ['stops', { a: 'A' }],
    ['stops', Array.from({ length: 33 }, (_, i) => `S${i}`)],
    ['seatsLeft', '4'], ['seatsLeft', NaNv], ['price', '7000'], ['price', NaNv], ['price', Infinity],
    ['todayTrips', 'abc'], ['todayTrips', -1], ['todayTrips', NaNv], ['todayTrips', Infinity],
    ['todayRejects', true], ['todayRejects', -2], ['todayTimeouts', [1]], ['todayTimeouts', -0.5],
    ['lat', 'x'], ['lat', NaNv], ['lng', -Infinity], ['lng', { v: 1 }],
    ['onlineAt', 'x'], ['plannedStartAt', 5], ['actualOnlineAt', '2026-12-15'], ['queueEligibleAt', {}],
    ['expiresAt', 'tomorrow'], ['expiresAt', true],
    // Очиқ null — фақат lat/lng'да рухсат (join); бошқаларда ҳалол ёзув null ёзмайди (census тасдиқлайди).
    ['driverName', null], ['scheduleId', null], ['todayTrips', null], ['price', null], ['expiresAt', null],
    ['queueEligibleAt', null], ['stops', null],
  ];
  for (const [f, v] of bad) {
    const label = typeof v === 'string' && v.length > 20 ? `"${v.slice(0, 3)}…"(${v.length})`
      : Array.isArray(v) && v.length > 5 ? `[${v.length} та]` : JSON.stringify(v) || String(v);
    await check(`W ${f}=${label} — ҳайдовчи merge РАД`, () => assertFails(q(driver, DRIVER).set({ [f]: v }, { merge: true })));
  }
  await check('W create: бузуқ stops / expiresAt билан янги ҳужжат — РАД; тўғриси — рухсат', async () => {
    await assertFails(q(newbie, NEWBIE).set(registerPayload(NEWBIE, { stops: ['A', 1] })));
    await assertFails(q(newbie, NEWBIE).set(registerPayload(NEWBIE, { expiresAt: 'x' })));
    await assertFails(q(newbie, NEWBIE).set(registerPayload(NEWBIE, { todayTrips: NaNv })));
    await assertSucceeds(q(newbie, NEWBIE).set(registerPayload(NEWBIE)));
  });
  await check('W full set (update) бузуқ seatsLeft билан — РАД', () =>
    assertFails(q(driver, DRIVER).set(registerPayload(DRIVER, { seatsLeft: 'six' }))));
  await check('W admin ҳам тур чегарасидан ўтолмайди', async () => {
    await assertFails(q(adminDb, DRIVER).set({ driverName: 5 }, { merge: true }));
    await assertFails(q(adminDb, 'ADMIN_NEW').set({ driverId: 'ADMIN_NEW', taxiType: 'marshrut', stops: [1] }));
  });

  // ── L. Ҳужжатда қолган эски бузуқ қиймат ─────────────────────────────────
  await check('L1 эски бузуқ driverName (5) / todayTrips ("x") бор — бошқа майдон ёзуви рухсат', async () => {
    await seed(DRIVER, registerPayload(DRIVER, { driverName: 5, todayTrips: 'x' }));
    await assertSucceeds(q(driver, DRIVER).set({ isActive: true, lat: 41.5, lng: 60.6,
      updatedAt: serverTimestamp() }, { merge: true }));
    await assertSucceeds(q(driver, DRIVER).update({ isActive: false, actualOnlineAt: deleteField() }));
  });
  await check('L2 эски бузуқ қийматни ЎЧИРИШ ёки тузатиш — рухсат', async () => {
    await assertSucceeds(q(driver, DRIVER).update({ driverName: deleteField() }));
    await assertSucceeds(q(driver, DRIVER).update({ todayTrips: 2 }));
  });
  await check('L3 бузуқни БОШҚА бузуққа алмаштириш — РАД', async () => {
    await seed(DRIVER, registerPayload(DRIVER, { driverName: 5 }));
    await assertFails(q(driver, DRIVER).update({ driverName: 6 }));
  });
  await check('L4 сақланган NaN ҳисоблагич: increment (NaN+1 = NaN, «ўзгармаган») ўтади — rules эски маълумотни ТУЗАТМАЙДИ (census non_finite санайди)', async () => {
    await seed(DRIVER, registerPayload(DRIVER, { todayTrips: NaNv }));
    await assertSucceeds(q(driver, DRIVER).set({ todayTrips: increment(1) }, { merge: true }));
    await assertSucceeds(q(driver, DRIVER).update({ todayTrips: 0 }));
    await seed(DRIVER, registerPayload(DRIVER));
  });

  // ── X. Бегона ёзув (ўзгармаган қоида) ───────────────────────────────────
  await check('X1 йўловчи / бошқа ҳайдовчи / кирмаган — бошқанинг queue ҳужжатига ёза олмайди', async () => {
    await assertFails(q(passenger, DRIVER).update({ isActive: false }));
    await assertFails(q(other, DRIVER).set({ todayTrips: 0 }, { merge: true }));
    await assertFails(q(anon, DRIVER).update({ isActive: false }));
    await assertFails(q(passenger, PASSENGER).set(registerPayload(PASSENGER)));
  });
  await check('X2 ўқиш ўзгармади: кирган — рухсат, кирмаган — рад', async () => {
    await assertSucceeds(q(passenger, DRIVER).get());
    await assertFails(q(anon, DRIVER).get());
  });

  await testEnv.cleanup();
  const failed = results.filter((x) => !x).length;
  assert.ok(results.length > 0);
  console.log(`\n${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
