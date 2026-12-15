/**
 * `queue/{driverId}` rules + тартиб калитлари қўриқчиси — охиригача (эга 2026-12-15, 4-тўлқин).
 *
 * Жонли rules манбаи бу реподаги `firestore.rules` ЭМАС (эскирган) — `rules-liked` worktree
 * нусхасида (жонли c3cab244 = 35123258) ишга туширинг:
 *   $env:AVA_RULES_PATH="D:\projects\ava_gurlan\.claude\worktrees\rules-liked\firestore.rules"
 *   firebase emulators:exec --only firestore --project demo-w4rules \
 *     "node test/queue_sort_key_guard_rules.test.js"
 *
 * Клиент ёзуви ҲАҚИҚИЙ rules орқали (rules-unit-testing), кейин ўша ҳужжатнинг ҳақиқий
 * before/after snapshot'и билан `onMarshrutQueueWrite` (Admin SDK, rules'сиз):
 *  O. Эски APK'нинг ҲАР БИР `queue` ёзуви (кодда топилган айнан шакли) — rules рухсат беради
 *     ва қўриқчи ҳеч нарсани ўзгартирмайди (онлайн/оффлайн, рўйхат, қабул/рад ишлайди).
 *  N. Янги илова (serverTimestamp) — худди шундай.
 *  X. Бошқа фойдаланувчи (йўловчи/бошқа ҳайдовчи/кирмаган) ёза олмайди (ўзгармаган қоида).
 *  T. Бузиш: 1-босқичда rules ҚАБУЛ қилади (эски APK бузилмасин) — қўриқчи ЗАРАРСИЗЛАНТИРАДИ.
 *  P. `queue_positions/alone` (маҳаллий навбат ўрни): get isAuth, list/ёзиш ёпиқ — мавжуд
 *     `queue_positions/{docId}` қоидаси қамрайди, rules patch керак эмас.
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

const PROJECT = process.env.GCLOUD_PROJECT || 'demo-w4rules';
process.env.GCLOUD_PROJECT = PROJECT;
process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8080';
process.env.FUNCTIONS_EMULATOR = 'true';

const fns = require('../index.js');
const admin = require('firebase-admin');

const RULES_PATH = process.env.AVA_RULES_PATH || path.join(__dirname, '..', '..', 'firestore.rules');
const [HOST, PORT] = process.env.FIRESTORE_EMULATOR_HOST.split(':');

const DRIVER = '998905556601';
const LOCAL = '998905556602';
const PASSENGER = '998905556699';
const OTHER_DRIVER = '998905556698';
const ADMIN_PHONE = '998901112233';

const adb = admin.firestore();
const aQ = (id) => adb.collection('queue').doc(id);
const ago = (ms) => CTimestamp.fromMillis(Date.now() - ms);

async function main() {
  const testEnv = await initializeTestEnvironment({
    projectId: PROJECT,
    firestore: { rules: fs.readFileSync(RULES_PATH, 'utf8'), host: HOST, port: Number(PORT) },
  });
  const results = [];
  const check = async (name, fn) => {
    try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
      results.push(false); console.log(`FAIL - ${name} :: ${e && e.message}`);
    }
  };

  await testEnv.clearFirestore();
  const seedQueue = (id, data) => testEnv.withSecurityRulesDisabled((ctx) =>
    ctx.firestore().collection('queue').doc(id).set(data));
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await db.collection('users').doc(ADMIN_PHONE).set({ role: 'admin' });
    for (const [p, acc] of [[DRIVER, 'accD'], [LOCAL, 'accL'], [OTHER_DRIVER, 'accO']]) {
      await db.collection('users').doc(p).set({ accountId: acc });
      await db.collection('provider_capabilities').doc(acc).set({
        identity: { accountId: acc, primaryUid: p },
        taxi: { active: true, taxiTypes: ['marshrut', 'alone'] },
        status: { taxi: 'verified' },
      });
    }
    await db.collection('users').doc(PASSENGER).set({});
    await db.collection('queue_positions').doc('alone').set({ order: [LOCAL], count: 1 });
  });
  const ctxFor = (p) => testEnv.authenticatedContext(`uid_${p}`, { phone_number: `+${p}` }).firestore();
  const driver = ctxFor(DRIVER);
  const local = ctxFor(LOCAL);
  const passenger = ctxFor(PASSENGER);
  const other = ctxFor(OTHER_DRIVER);
  const adminDb = ctxFor(ADMIN_PHONE);
  const anon = testEnv.unauthenticatedContext().firestore();

  /**
   * Клиент ёзуви rules орқали → trigger ҳақиқий before/after билан.
   * Қайтаради: { corrected: bool, data } (corrected — қўриқчи `queue` ҳужжатини ўзгартирдими).
   */
  async function writeThenGuard(id, clientWrite) {
    const before = await aQ(id).get();
    await assertSucceeds(clientWrite());
    const after = await aQ(id).get();
    await fns.onMarshrutQueueWrite.run({ before, after },
      { params: { driverId: id }, eventId: `r_${id}_${Date.now()}` });
    const cur = await aQ(id).get();
    return { corrected: !cur.updateTime.isEqual(after.updateTime), data: cur.data() };
  }
  const q = (db, id) => db.collection('queue').doc(id);

  // Бошланғич ҳолат: marshrut ҳайдовчи бугун рўйхатдан ўтган, ҳали онлайн эмас.
  await seedQueue(DRIVER, {
    driverId: DRIVER, driverName: 'Ali', driverPhone: DRIVER, car: 'Damas', plate: '01A123BC',
    taxiType: 'marshrut', from: 'A', to: 'B', stops: ['A', 'B'], direction: 'forward', seats: 7,
    seatsLeft: 7, scheduleId: 'S1', date: '2026-12-15', startTime: '07:00', isActive: false,
    todayTrips: 2, todayRejects: 1, todayTimeouts: 0,
  });

  // ── O. Эски APK ёзувлари (айнан шакллар; файл:қатор — ilova d99f1e2f) ──
  const oldApk = [
    ['O1 goOnline (marshrut_driver_repository.dart:430, телефон вақти)', () => q(driver, DRIVER).set({
      isActive: true, dispatchTimeoutStreak: 0, autoPausedReason: deleteField(), autoPausedAt: deleteField(),
      plannedStartAt: ago(3 * 3600 * 1000), actualOnlineAt: ago(2000), queueEligibleAt: ago(2000),
      lat: 41.55, lng: 60.63, updatedAt: serverTimestamp() }, { merge: true })],
    ['O2 heartbeat (d20bc7de гача, ҳар 30 с)', () => q(driver, DRIVER).set({
      lat: 41.56, lng: 60.64, updatedAt: serverTimestamp(), lastSeenAt: serverTimestamp() }, { merge: true })],
    ['O3 acceptMarshrutRide (rides_repository.dart:1179 + :1219)', () => q(driver, DRIVER).set({
      seatsLeft: 6, isActive: true, todayTrips: increment(1), dispatchTimeoutStreak: 0,
      lastAcceptedAt: serverTimestamp(), updatedAt: serverTimestamp() }, { merge: true })],
    ['O4 rejectRide → _applyDispatchPolicy (rides_repository.dart:1344)', () => q(driver, DRIVER).set({
      dispatchRejectCount: increment(1), todayRejects: increment(1), lastRejectedAt: serverTimestamp(),
      updatedAt: serverTimestamp() }, { merge: true })],
    ['O5 timeout (ҳайдовчи tx, rides_repository.dart:1387)', () => q(driver, DRIVER).set({
      dispatchTimeoutStreak: 1, dispatchTimeoutCount: increment(1), todayTimeouts: increment(1),
      lastTimeoutAt: serverTimestamp(), updatedAt: serverTimestamp() }, { merge: true })],
    ['O6 ўрин қайтди (_writeMarshrutSeatInTransaction, :1006)', () => q(driver, DRIVER).set({
      seatsLeft: 7, isActive: true, updatedAt: serverTimestamp() }, { merge: true })],
    ['O7 acceptRide marshrut (rides_repository.dart:1602)', () => q(driver, DRIVER).set({
      seatsLeft: 6, updatedAt: serverTimestamp() }, { merge: true })],
    ['O8 _resetDriverDispatchStats (:1429)', () => q(driver, DRIVER).set({
      dispatchTimeoutStreak: 0, updatedAt: serverTimestamp() }, { merge: true })],
    ['O9 syncCarFields (marshrut_driver_repository.dart:113)', () => q(driver, DRIVER).set({
      car: 'Damas', plate: '01A124BC', seats: 7, seatsLeft: 6, updatedAt: serverTimestamp() }, { merge: true })],
    ['O10 switchDirection (:581)', () => q(driver, DRIVER).update({ direction: 'backward', seatsLeft: 7, isActive: true })],
    ['O11 reactivateAutoPaused (:466)', () => q(driver, DRIVER).set({
      isActive: true, dispatchTimeoutStreak: 0, autoPausedReason: deleteField(), autoPausedAt: deleteField(),
      reactivatedAt: serverTimestamp(), updatedAt: serverTimestamp() }, { merge: true })],
    ['O12 goOffline (:491)', () => q(driver, DRIVER).update({
      isActive: false, actualOnlineAt: deleteField(), queueEligibleAt: deleteField() })],
  ];
  for (const [name, w] of oldApk) {
    await check(`${name} — rules рухсат; қўриқчи тегмайди`, async () => {
      const r = await writeThenGuard(DRIVER, w);
      assert.strictEqual(r.corrected, false);
    });
  }
  await check('O13 ҳисоблагичлар ҳалол ўсди (2+1, 1+1, 0+1)', async () => {
    const d = (await aQ(DRIVER).get()).data();
    assert.deepStrictEqual([d.todayTrips, d.todayRejects, d.todayTimeouts], [3, 2, 1]);
  });
  await check('O14 register (марказий batch, :339) — ЯНГИ жадвал + ҳисоблагичлар 0, режа КЕЛАЖАКДА → тегмайди', async () => {
    await testEnv.withSecurityRulesDisabled((ctx) => ctx.firestore().collection('schedules').doc('S2')
      .set({ driverId: DRIVER, taxiType: 'marshrut', date: '2026-12-15', isActive: true }));
    const fut = CTimestamp.fromMillis(Date.now() + 3600 * 1000);
    const r = await writeThenGuard(DRIVER, () => q(driver, DRIVER).set({
      driverId: DRIVER, driverName: 'Ali', driverPhone: DRIVER, car: 'Damas', plate: '01A123BC',
      taxiType: 'marshrut', from: 'A', to: 'B', stops: ['A', 'B'], direction: 'forward', seats: 7,
      seatsLeft: 7, scheduleId: 'S2', date: '2026-12-15', startTime: '08:00', plannedStartAt: fut,
      queueEligibleAt: fut, todayTrips: 0, todayRejects: 0, todayTimeouts: 0, isActive: false,
      expiresAt: CTimestamp.fromMillis(Date.now() + 12 * 3600 * 1000) }));
    assert.strictEqual(r.corrected, false);
    assert.strictEqual(r.data.todayTrips, 0);
  });

  // Маҳаллий ҳайдовчи: «ИШНИ БОШЛАШ» → join → leave (эски APK).
  await check('O15 registerDriverSchedule (schedules_repository.dart:330, create) — rules рухсат; тегмайди', async () => {
    await testEnv.withSecurityRulesDisabled((ctx) => ctx.firestore().collection('schedules').doc('L1')
      .set({ driverId: LOCAL, taxiType: 'alone', date: '2026-12-15', isActive: true }));
    const r = await writeThenGuard(LOCAL, () => q(local, LOCAL).set({
      driverId: LOCAL, driverName: 'Vali', driverPhone: LOCAL, car: 'Cobalt', plate: '01B', taxiType: 'alone',
      from: '', to: '', stops: [], scheduleId: 'L1', seats: 1, seatsLeft: 1, date: '2026-12-15',
      onlineAt: serverTimestamp(), isActive: true, expiresAt: CTimestamp.fromMillis(Date.now() + 8 * 3600 * 1000) }));
    assert.strictEqual(r.corrected, false);
  });
  await check('O16 join (queue_repository.dart:200, full set, қайта киришда onlineAt ортга) — тегмайди', async () => {
    const r = await writeThenGuard(LOCAL, () => q(local, LOCAL).set({
      driverId: LOCAL, driverName: 'Vali', driverPhone: LOCAL, car: 'Cobalt', plate: '01B', taxiType: 'alone',
      from: '', to: '', scheduleId: 'L1', seats: 1, seatsLeft: 1, date: '2026-12-15',
      onlineAt: ago(3 * 3600 * 1000), actualOnlineAt: ago(1500), queueEligibleAt: ago(1500),
      todayTrips: 0, todayRejects: 0, todayTimeouts: 0, isActive: true, lat: null, lng: null }));
    assert.strictEqual(r.corrected, false);
  });
  await check('O17 decrementSeats/incrementSeats/leave (queue_repository.dart:67–142) — тегмайди', async () => {
    for (const w of [
      () => q(local, LOCAL).update({ seatsLeft: increment(-1) }),
      () => q(local, LOCAL).set({ seatsLeft: increment(1), isActive: true }, { merge: true }),
      () => q(local, LOCAL).update({ isActive: false }),
    ]) {
      assert.strictEqual((await writeThenGuard(LOCAL, w)).corrected, false);
    }
  });

  // ── N. Янги илова ─────────────────────────────────────────────────────
  await check('N1 янги goOnline (queue: serverTimestamp) / join (serverTimestamp) — rules рухсат; тегмайди', async () => {
    let r = await writeThenGuard(DRIVER, () => q(driver, DRIVER).set({
      isActive: true, dispatchTimeoutStreak: 0, autoPausedReason: deleteField(), autoPausedAt: deleteField(),
      actualOnlineAt: serverTimestamp(), queueEligibleAt: serverTimestamp(), updatedAt: serverTimestamp() },
    { merge: true }));
    assert.strictEqual(r.corrected, false);
    r = await writeThenGuard(LOCAL, () => q(local, LOCAL).set({
      driverId: LOCAL, taxiType: 'alone', scheduleId: 'L1', seats: 1, seatsLeft: 1, date: '2026-12-15',
      onlineAt: ago(1000), actualOnlineAt: serverTimestamp(), queueEligibleAt: serverTimestamp(),
      todayTrips: 0, todayRejects: 0, todayTimeouts: 0, isActive: true, lat: 41.5, lng: 60.6 }));
    assert.strictEqual(r.corrected, false);
  });

  // ── X. Бегона ёзув (ўзгармаган қоида) ─────────────────────────────────
  await check('X1 йўловчи / бошқа ҳайдовчи / кирмаган — бошқанинг queue ҳужжатига ёза олмайди', async () => {
    await assertFails(q(passenger, DRIVER).update({ queueEligibleAt: ago(3600 * 1000) }));
    await assertFails(q(other, DRIVER).set({ todayTrips: 0 }, { merge: true }));
    await assertFails(q(anon, DRIVER).update({ isActive: false }));
  });

  // ── T. Бузиш — 1-босқичда rules қабул қилади, қўриқчи зарарсизлантиради ──
  await check('T1 queueEligibleAt/actualOnlineAt ни 1 соат олдинга → ёзув вақтига қайтарилади', async () => {
    const t0 = Date.now();
    const r = await writeThenGuard(DRIVER, () => q(driver, DRIVER).update({
      queueEligibleAt: ago(3600 * 1000), actualOnlineAt: ago(3600 * 1000) }));
    assert.strictEqual(r.corrected, true);
    assert.ok(r.data.queueEligibleAt.toMillis() >= t0 - 1000);
    assert.ok(r.data.actualOnlineAt.toMillis() >= t0 - 1000);
  });
  await check('T2 todayTrips/todayRejects/todayTimeouts → 0 (merge) → тикланади', async () => {
    await testEnv.withSecurityRulesDisabled((ctx) => ctx.firestore().collection('queue').doc(DRIVER)
      .set({ todayTrips: 4, todayRejects: 2, todayTimeouts: 1 }, { merge: true }));
    const r = await writeThenGuard(DRIVER, () => q(driver, DRIVER).set({
      todayTrips: 0, todayRejects: 0, todayTimeouts: 0 }, { merge: true }));
    assert.strictEqual(r.corrected, true);
    assert.deepStrictEqual([r.data.todayTrips, r.data.todayRejects, r.data.todayTimeouts], [4, 2, 1]);
  });
  await check('T3 full set ҳисоблагичларсиз (жадвал ўша) → тикланади', async () => {
    const r = await writeThenGuard(DRIVER, () => q(driver, DRIVER).set({
      driverId: DRIVER, taxiType: 'marshrut', scheduleId: 'S2', isActive: true,
      queueEligibleAt: serverTimestamp(), actualOnlineAt: serverTimestamp() }));
    assert.strictEqual(r.corrected, true);
    assert.strictEqual(r.data.todayTrips, 4);
  });
  await check('T4 тури бузилган (йўловчи иловасини cast хатосига туширувчи) → rules рад этади (тип patch, эга 2026-12-15) ёки қўриқчи тузатади', async () => {
    // Тип patch'и (`queue_type_validation_rules.patch`) жонли бўлса — rules рад этади (queue_type_rules.test.js);
    // ундан олдинги rules'да — қабул қилинади ва қўриқчи зарарсизлантиради.
    const before = await aQ(DRIVER).get();
    try {
      await q(driver, DRIVER).update({ queueEligibleAt: 'x', todayTrips: 'abc' });
    } catch (e) {
      assert.ok(/PERMISSION_DENIED|permission-denied/i.test(String((e && (e.code || e.message)) || e)));
      return; // тип patch'и бор rules — рад этилди
    }
    const after = await aQ(DRIVER).get();
    await fns.onMarshrutQueueWrite.run({ before, after },
      { params: { driverId: DRIVER }, eventId: `r_t4_${Date.now()}` });
    const cur = await aQ(DRIVER).get();
    assert.ok(!cur.updateTime.isEqual(after.updateTime), 'тузатилди');
    assert.strictEqual(typeof cur.data().todayTrips, 'number');
    assert.ok(cur.data().queueEligibleAt && typeof cur.data().queueEligibleAt.toMillis === 'function');
  });

  // ── P. queue_positions/alone ──────────────────────────────────────────
  const pos = (db) => db.collection('queue_positions').doc('alone');
  await check('P1 кирган ҳайдовчи `queue_positions/alone` ни ўқийди', () => assertSucceeds(pos(local).get()));
  await check('P2 кирмаган ўқий олмайди', () => assertFails(pos(anon).get()));
  await check('P3 list ёпиқ', () => assertFails(local.collection('queue_positions').get()));
  await check('P4 ҳайдовчи / admin клиенти ёза олмайди (фақат CF)', async () => {
    await assertFails(pos(local).set({ order: [LOCAL] }));
    await assertFails(pos(local).update({ count: 0 }));
    await assertFails(pos(adminDb).set({ order: [] }));
    await assertFails(local.collection('queue_positions').doc('alone_meta').set({ basedOnReadTime: null }));
    await assertFails(pos(local).delete());
  });

  await testEnv.cleanup();
  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
