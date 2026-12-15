/**
 * Навбат тартиб калитлари қўриқчиси (эга 2026-12-15, «тузат», 4-тўлқин).
 *
 *   firebase emulators:exec --only firestore --project demo-w4guard \
 *     "node test/queue_sort_key_guard_cf.test.js"
 *
 * Rules (`queue/{id}` update = isOwner) ҳайдовчига ўз `queueEligibleAt`/`todayTrips`… калитларини
 * ёзишга рухсат беради. Эски APK'лар уларни ҳалол ёзгани учун rules'да қатъий таъқиқ ҳозир мумкин
 * эмас → сервер ҳалол клиент ёза олмайдиган қийматни ЗАРАРСИЗЛАНТИРАДИ:
 *  P. Соф аниқлаш (`detectSortKeyTamper`) — ҳалол/бузилган қийматлар, чегаралар.
 *  H. Эски APK ва янги илованинг ҲАҚИҚИЙ ёзувлари — ҳеч нарса тузатилмайди.
 *  T. Бузиш — тузатилади; тузатишдан кейин навбат тартиби тоза қийматдан.
 *  R. Қайта рўйхатдан ўтиш (янги ўз жадвали) — ҳисоблагичлар нолланиши қабул қилинади;
 *     эски/бегона/йўқ жадвал билан — тикланади. R5–R9 (эга 2026-12-15, «тузат»): нолланиш ФАҚАТ
 *     янги Тошкент кунида — олдинги жадвал шу кунда яратилган бўлса тикланади.
 *  I. Идемпотентлик, параллел ёзув, цикл йўқлиги.
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-w4guard';
process.env.FUNCTIONS_EMULATOR = 'true';

const fns = require('../index.js');
const admin = require('firebase-admin');
const lib = require('../marshrut_queue_position');

const db = admin.firestore();
const { Timestamp, FieldValue } = admin.firestore;

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e && e.stack ? e.stack.split('\n').slice(0, 3).join(' | ') : e}`);
  }
};

async function wipe(col) {
  const s = await db.collection(col).get();
  await Promise.all(s.docs.map((d) => d.ref.delete()));
}
async function resetAll() {
  await Promise.all(['queue', 'queue_positions', 'schedules', 'drivers'].map(wipe));
}

const SKEW = lib.CLOCK_SKEW_MS;
const nowTs = (deltaMs = 0) => Timestamp.fromMillis(Date.now() + deltaMs);
const qRef = (id) => db.collection('queue').doc(id);
const sRef = (id) => db.collection('schedules').doc(id);
const D = '998901112201';
const D2 = '998901112202';
const OTHER = '998901112299';

/** Эски APK: marshrut ҳайдовчи онлайн (goOnline) — фаол ҳужжат. */
function activeMarshrut(id, over = {}) {
  return {
    driverId: id, driverName: 'Ali', driverPhone: id, car: 'Damas', plate: '01A123BC',
    taxiType: 'marshrut', from: 'A', to: 'B', stops: ['A', 'B'], direction: 'forward',
    seats: 7, seatsLeft: 7, scheduleId: 'S_OLD', date: '2026-12-15',
    queueEligibleAt: nowTs(-3600 * 1000), actualOnlineAt: nowTs(-3600 * 1000),
    todayTrips: 3, todayRejects: 1, todayTimeouts: 1, isActive: true, ...over,
  };
}

/** Trigger'ни ҳақиқий before/after билан; тузатиш ёзуви бўлса уни ҳам (кейинги event) — ≤ 3 қадам. */
async function writeAndChain(id, mutate) {
  const ref = qRef(id);
  let before = await ref.get();
  await mutate(ref);
  let after = await ref.get();
  let rounds = 0;
  for (; rounds < 3; rounds++) {
    await fns.onMarshrutQueueWrite.run({ before, after },
      { params: { driverId: id }, eventId: `e_${id}_${Date.now()}_${rounds}` });
    const cur = await ref.get();
    const changed = cur.exists !== after.exists
      || (cur.exists && !cur.updateTime.isEqual(after.updateTime));
    if (!changed) break;
    before = after;
    after = cur;
  }
  return { rounds, data: (await ref.get()).data() };
}

const ms = (t) => t.toMillis();
const order = async (type = 'marshrut') => {
  const s = await db.collection('queue_positions').doc(type).get();
  return s.exists ? s.data().order : null;
};

async function main() {
  // ── P. Соф аниқлаш ────────────────────────────────────────────────────
  const commit = Date.now();
  const at = (deltaMs) => Timestamp.fromMillis(commit + deltaMs);
  await check('P1 эски APK goOnline (телефон вақти, бир неча сония олдин) — ҳалол', async () => {
    assert.strictEqual(lib.detectSortKeyTamper({ isActive: false },
      { isActive: true, queueEligibleAt: at(-3000), actualOnlineAt: at(-3000) }, commit), null);
  });
  await check('P2 чегара: CLOCK_SKEW−1с — ҳалол; CLOCK_SKEW+1с — ортга сурилган', async () => {
    assert.strictEqual(lib.detectSortKeyTamper({}, { queueEligibleAt: at(-SKEW + 1000) }, commit), null);
    const r = lib.detectSortKeyTamper({}, { queueEligibleAt: at(-SKEW - 1000) }, commit);
    assert.deepStrictEqual(r.timestamps, ['queueEligibleAt']);
    assert.strictEqual(r.reasons.queueEligibleAt, 'backdated');
  });
  await check('P3 келажак вақт (режа) / ўзгармаган эски қиймат / ўчириш / null — тегилмайди', async () => {
    assert.strictEqual(lib.detectSortKeyTamper({}, { queueEligibleAt: at(3600 * 1000) }, commit), null);
    const old = at(-5 * 3600 * 1000);
    assert.strictEqual(lib.detectSortKeyTamper({ queueEligibleAt: old, actualOnlineAt: old },
      { queueEligibleAt: old, actualOnlineAt: old, lat: 41.5 }, commit), null, 'heartbeat');
    assert.strictEqual(lib.detectSortKeyTamper({ queueEligibleAt: old }, {}, commit), null, 'goOffline delete');
    assert.strictEqual(lib.detectSortKeyTamper({ queueEligibleAt: old }, { queueEligibleAt: null }, commit), null);
  });
  await check('P4 тури бузилган вақт → type', async () => {
    const r = lib.detectSortKeyTamper({}, { actualOnlineAt: '2020-01-01', onlineAt: 5 }, commit);
    assert.deepStrictEqual(r.timestamps.sort(), ['actualOnlineAt', 'onlineAt']);
    assert.strictEqual(r.reasons.onlineAt, 'type');
  });
  await check('P5 onlineAt ортга (join қайта кириш) — ҳалол', async () => {
    assert.strictEqual(lib.detectSortKeyTamper({}, { onlineAt: at(-6 * 3600 * 1000) }, commit), null);
  });
  await check('P6 ҳисоблагич: +1 / ўзгармаган — ҳалол; камайиш / олиб ташлаш → decreased; сон эмас → type', async () => {
    assert.strictEqual(lib.detectSortKeyTamper({ todayTrips: 2 }, { todayTrips: 3 }, commit), null);
    assert.strictEqual(lib.detectSortKeyTamper({ todayTrips: 2 }, { todayTrips: 2, lat: 1 }, commit), null);
    assert.strictEqual(lib.detectSortKeyTamper({}, { todayTrips: 0 }, commit), null, 'йўқ → 0');
    const r = lib.detectSortKeyTamper({ todayTrips: 4, todayRejects: 2, todayTimeouts: 1 },
      { todayTrips: 0, todayTimeouts: 1, todayRejects: 'x' }, commit);
    assert.deepStrictEqual(r.decreased, ['todayTrips']);
    assert.deepStrictEqual(r.counters, ['todayRejects']);
    const full = lib.detectSortKeyTamper({ todayTrips: 4 }, { isActive: true }, commit);
    assert.deepStrictEqual(full.decreased, ['todayTrips'], 'full set майдонни олиб ташлади');
  });
  await check('P8 манфий ҳисоблагич (create ҳам, янги кун ҳам) → ҳар доим counters (тикланади)', async () => {
    const r = lib.detectSortKeyTamper(null, { todayTrips: -100, todayRejects: 0 }, commit);
    assert.deepStrictEqual(r.counters, ['todayTrips']);
    assert.strictEqual(r.reasons.todayTrips, 'negative');
    assert.deepStrictEqual(r.decreased, []);
    const u = lib.detectSortKeyTamper({ todayTimeouts: 3 }, { todayTimeouts: -1 }, commit);
    assert.deepStrictEqual([u.counters, u.decreased], [['todayTimeouts'], []]);
  });
  await check('P7 create (before йўқ): ортга сурилган вақт → тузатилади; ҳисоблагич камаймайди', async () => {
    const r = lib.detectSortKeyTamper(null, { queueEligibleAt: at(-3600 * 1000), todayTrips: 0 }, commit);
    assert.deepStrictEqual(r.timestamps, ['queueEligibleAt']);
    assert.deepStrictEqual(r.decreased, []);
    assert.strictEqual(lib.detectSortKeyTamper(null, null, commit), null, 'ўчириш');
  });

  // ── H. Ҳалол ёзувлар — ҳеч нарса тузатилмайди ─────────────────────────
  await resetAll();
  await check('H1 эски APK marshrut оқими: goOnline → accept(+1) → reject(+1) → timeout(сервер +1) → heartbeat → offline', async () => {
    await qRef(D).set(activeMarshrut(D, { isActive: false, queueEligibleAt: null, actualOnlineAt: null }));
    const steps = [
      (r) => r.set({ isActive: true, dispatchTimeoutStreak: 0, autoPausedReason: FieldValue.delete(),
        actualOnlineAt: nowTs(-2000), queueEligibleAt: nowTs(-2000), lat: 41.5, lng: 60.6,
        updatedAt: FieldValue.serverTimestamp() }, { merge: true }),
      (r) => r.set({ seatsLeft: 6, isActive: true, todayTrips: FieldValue.increment(1),
        updatedAt: FieldValue.serverTimestamp() }, { merge: true }),
      (r) => r.set({ dispatchRejectCount: FieldValue.increment(1), todayRejects: FieldValue.increment(1),
        lastRejectedAt: FieldValue.serverTimestamp() }, { merge: true }),
      (r) => r.set({ dispatchTimeoutStreak: 1, todayTimeouts: FieldValue.increment(1),
        lastTimeoutAt: FieldValue.serverTimestamp() }, { merge: true }),
      (r) => r.set({ lat: 41.51, lng: 60.61, lastSeenAt: FieldValue.serverTimestamp(),
        updatedAt: FieldValue.serverTimestamp() }, { merge: true }),
      (r) => r.update({ isActive: false, actualOnlineAt: FieldValue.delete(), queueEligibleAt: FieldValue.delete() }),
    ];
    for (const s of steps) {
      const r = await writeAndChain(D, s);
      assert.strictEqual(r.rounds, 0, 'тузатиш ёзуви бўлмади');
    }
    const d = (await qRef(D).get()).data();
    assert.deepStrictEqual([d.todayTrips, d.todayRejects, d.todayTimeouts], [4, 2, 2]);
  });
  await check('H2 янги илова: serverTimestamp() — тузатилмайди', async () => {
    const r = await writeAndChain(D, (ref) => ref.set({ isActive: true,
      actualOnlineAt: FieldValue.serverTimestamp(), queueEligibleAt: FieldValue.serverTimestamp() }, { merge: true }));
    assert.strictEqual(r.rounds, 0);
  });
  await check('H3 эски APK маҳаллий join (full set, қайта киришда onlineAt ортга, ҳисоблагичлар жадвалдан) — тузатилмайди', async () => {
    await qRef(D2).set({ driverId: D2, taxiType: 'alone', isActive: false, scheduleId: 'L1', todayTrips: 0 });
    const r = await writeAndChain(D2, (ref) => ref.set({
      driverId: D2, driverName: 'Vali', driverPhone: D2, car: 'Cobalt', plate: '01B', taxiType: 'alone',
      from: '', to: '', scheduleId: 'L1', seats: 1, seatsLeft: 1, date: '2026-12-15',
      onlineAt: nowTs(-4 * 3600 * 1000), actualOnlineAt: nowTs(-1500), queueEligibleAt: nowTs(-1500),
      todayTrips: 0, todayRejects: 0, todayTimeouts: 0, isActive: true, lat: null, lng: null,
    }));
    assert.strictEqual(r.rounds, 0);
    assert.deepStrictEqual(await order('alone'), [D2]);
  });
  await check('H4 эски APK register: режа вақти КЕЛАЖАКДА — тегилмайди; ЎТГАН (кечикиб рўйхат) — isActive:false ҳужжатда вақт тузатилади (косметик)', async () => {
    const batch1 = db.batch();
    batch1.set(sRef('S_FUT'), { driverId: D, taxiType: 'marshrut', createdAt: FieldValue.serverTimestamp() });
    const fut = nowTs(2 * 3600 * 1000);
    const r1 = await writeAndChain(D, async (ref) => {
      batch1.set(ref, { driverId: D, taxiType: 'marshrut', scheduleId: 'S_FUT', plannedStartAt: fut,
        queueEligibleAt: fut, todayTrips: 0, todayRejects: 0, todayTimeouts: 0, isActive: false });
      await batch1.commit();
    });
    assert.strictEqual(r1.rounds, 0);
    const batch2 = db.batch();
    batch2.set(sRef('S_PAST'), { driverId: D, taxiType: 'marshrut', createdAt: FieldValue.serverTimestamp() });
    const past = nowTs(-3 * 3600 * 1000);
    const t0 = Date.now();
    const r2 = await writeAndChain(D, async (ref) => {
      batch2.set(ref, { driverId: D, taxiType: 'marshrut', scheduleId: 'S_PAST', plannedStartAt: past,
        queueEligibleAt: past, todayTrips: 0, todayRejects: 0, todayTimeouts: 0, isActive: false });
      await batch2.commit();
    });
    assert.strictEqual(r2.rounds, 1);
    assert.ok(ms(r2.data.queueEligibleAt) >= t0 - 1000, 'ёзув вақтига');
    assert.strictEqual(r2.data.isActive, false);
    assert.strictEqual(ms(r2.data.plannedStartAt), ms(past), 'режа вақти ўзи ўзгармайди');
  });

  // ── T. Бузиш → зарарсизлантириш ───────────────────────────────────────
  await resetAll();
  await check('T1 фаол ҳайдовчи queueEligibleAt ни 1 соат олдинга ёзади → ёзув вақтига; навбатда олдинга ўтмайди', async () => {
    await qRef('A1').set(activeMarshrut('A1', { queueEligibleAt: nowTs(-600 * 1000), todayTrips: 0, todayRejects: 0, todayTimeouts: 0 }));
    await qRef(D).set(activeMarshrut(D, { queueEligibleAt: nowTs(-60 * 1000), todayTrips: 0, todayRejects: 0, todayTimeouts: 0 }));
    await lib.recomputeMarshrutQueueOrder({ db, admin });
    assert.deepStrictEqual(await order(), ['A1', D]);
    const t0 = Date.now();
    const r = await writeAndChain(D, (ref) => ref.update({ queueEligibleAt: nowTs(-3600 * 1000) }));
    assert.strictEqual(r.rounds, 1, 'битта тузатиш ёзуви; унинг event\'и тоза (тартиб ҳисобланади)');
    assert.ok(ms(r.data.queueEligibleAt) >= t0 - 1000);
    assert.deepStrictEqual(await order(), ['A1', D], 'олдинга ўта олмади');
  });
  await check('T2 todayTrips/todayRejects/todayTimeouts ни 0 га (merge) → олдинги қийматлар тикланади', async () => {
    await qRef(D).set(activeMarshrut(D, { todayTrips: 5, todayRejects: 2, todayTimeouts: 3, queueEligibleAt: nowTs(-60 * 1000) }));
    const r = await writeAndChain(D, (ref) => ref.set({ todayTrips: 0, todayRejects: 0, todayTimeouts: 0 }, { merge: true }));
    assert.deepStrictEqual([r.data.todayTrips, r.data.todayRejects, r.data.todayTimeouts], [5, 2, 3]);
  });
  await check('T3 full set ҳисоблагичларсиз, ЎША жадвал билан → тикланади', async () => {
    await qRef(D).set(activeMarshrut(D, { todayTrips: 4, queueEligibleAt: nowTs(-60 * 1000), actualOnlineAt: nowTs(-60 * 1000) }));
    const r = await writeAndChain(D, (ref) => ref.set({ driverId: D, taxiType: 'marshrut', scheduleId: 'S_OLD',
      isActive: true, queueEligibleAt: nowTs(-60 * 1000), actualOnlineAt: nowTs(-60 * 1000) }));
    assert.strictEqual(r.data.todayTrips, 4);
    assert.strictEqual(r.data.todayRejects, 1);
  });
  await check('T4 тури бузилган: queueEligibleAt="x", todayTrips="abc" → Timestamp / сон (йўловчи иловаси cast хатосига тушмайди)', async () => {
    await qRef(D).set(activeMarshrut(D, { todayTrips: 2, queueEligibleAt: nowTs(-60 * 1000) }));
    const r = await writeAndChain(D, (ref) => ref.update({ queueEligibleAt: 'x', todayTrips: 'abc' }));
    assert.ok(r.data.queueEligibleAt instanceof Timestamp);
    assert.strictEqual(r.data.todayTrips, 2);
  });
  await check('T5 create (биринчи ёзув) ортга сурилган вақт билан → тузатилади', async () => {
    const t0 = Date.now();
    const r = await writeAndChain('NEW1', (ref) => ref.set(activeMarshrut('NEW1', {
      queueEligibleAt: nowTs(-24 * 3600 * 1000), actualOnlineAt: nowTs(-24 * 3600 * 1000) })));
    assert.ok(ms(r.data.queueEligibleAt) >= t0 - 1000);
    assert.ok(ms(r.data.actualOnlineAt) >= t0 - 1000);
  });

  await check('T6 create манфий ҳисоблагич (янги ўз жадвали билан ҳам) → 0 га тикланади; навбатда олдинга ўтмайди', async () => {
    await sRef('S_NEG').set({ driverId: 'NEG1', taxiType: 'marshrut' });
    const r = await writeAndChain('NEG1', (ref) => ref.set(activeMarshrut('NEG1', {
      scheduleId: 'S_NEG', todayTrips: -100, todayRejects: -5, todayTimeouts: 0 })));
    assert.strictEqual(r.rounds, 1);
    assert.deepStrictEqual([r.data.todayTrips, r.data.todayRejects], [0, 0]);
  });

  // ── R. Қайта рўйхатдан ўтиш ───────────────────────────────────────────
  await resetAll();
  await check('R1 register: ЯНГИ ўз жадвали шу batch\'да → ҳисоблагичлар 0 қабул қилинади', async () => {
    await qRef(D).set(activeMarshrut(D, { todayTrips: 6, todayRejects: 2, queueEligibleAt: nowTs(-60 * 1000) }));
    const batch = db.batch();
    batch.set(sRef('S_NEW'), { driverId: D, taxiType: 'marshrut', createdAt: FieldValue.serverTimestamp() });
    const fut = nowTs(3600 * 1000);
    const r = await writeAndChain(D, async (ref) => {
      batch.set(ref, { driverId: D, taxiType: 'marshrut', scheduleId: 'S_NEW', plannedStartAt: fut,
        queueEligibleAt: fut, todayTrips: 0, todayRejects: 0, todayTimeouts: 0, isActive: false });
      await batch.commit();
    });
    assert.strictEqual(r.rounds, 0);
    assert.deepStrictEqual([r.data.todayTrips, r.data.todayRejects], [0, 0]);
  });
  await check('R2 registerDriverSchedule (full set, ҳисоблагичлар йўқ) + янги жадвал → қабул қилинади', async () => {
    await qRef(D2).set({ driverId: D2, taxiType: 'marshrut', scheduleId: 'X', todayTrips: 3, isActive: false });
    const batch = db.batch();
    batch.set(sRef('L_NEW'), { driverId: D2, taxiType: 'alone', createdAt: FieldValue.serverTimestamp() });
    const r = await writeAndChain(D2, async (ref) => {
      batch.set(ref, { driverId: D2, taxiType: 'alone', scheduleId: 'L_NEW', seats: 1, seatsLeft: 1,
        onlineAt: FieldValue.serverTimestamp(), isActive: true });
      await batch.commit();
    });
    assert.strictEqual(r.data.todayTrips, undefined);
  });
  await check('R3 бегона ҳайдовчининг янги жадвали / йўқ жадвал → тикланади', async () => {
    await sRef('S_FOREIGN').set({ driverId: OTHER, taxiType: 'marshrut' });
    await qRef(D).set(activeMarshrut(D, { todayTrips: 5, queueEligibleAt: nowTs(-60 * 1000) }));
    let r = await writeAndChain(D, (ref) => ref.update({ scheduleId: 'S_FOREIGN', todayTrips: 0 }));
    assert.strictEqual(r.data.todayTrips, 5);
    r = await writeAndChain(D, (ref) => ref.update({ scheduleId: 'S_MISSING', todayTrips: 0 }));
    assert.strictEqual(r.data.todayTrips, 5);
  });
  await check('R4 эски (5 дақ.дан олдин яратилган) ўз жадвали → тикланади (ёзув вақти сохта: +10 дақ)', async () => {
    await sRef('S_MINE_OLD').set({ driverId: D, taxiType: 'marshrut' });
    const fresh = await lib.resolveSortKeyPlan({
      db, driverId: D, before: { scheduleId: 'S_OLD', todayTrips: 5 }, after: { scheduleId: 'S_MINE_OLD', todayTrips: 0 },
      commitMs: Date.now(), plan: lib.detectSortKeyTamper({ todayTrips: 5 }, { todayTrips: 0 }, Date.now()),
    });
    assert.strictEqual(fresh.resetAccepted, true, 'ҳозиргина яратилган — қабул');
    const late = Date.now() + 10 * 60 * 1000;
    const stale = await lib.resolveSortKeyPlan({
      db, driverId: D, before: { scheduleId: 'S_OLD', todayTrips: 5 }, after: { scheduleId: 'S_MINE_OLD', todayTrips: 0 },
      commitMs: late, plan: lib.detectSortKeyTamper({ todayTrips: 5 }, { todayTrips: 0 }, late),
    });
    assert.strictEqual(stale.resetAccepted, false);
    assert.deepStrictEqual(stale.counters, ['todayTrips']);
  });

  // ── R5–R9. Эга 2026-12-15 («тузат»): ноллаш ФАҚАТ ЯНГИ Тошкент кунида ─────────────────────
  await check('R5 соф қоида counterResetAllowed: янги кун / шу кун / чегара (Тошкент 00:00) / олдинги йўқ', async () => {
    const commitMs = Date.UTC(2026, 11, 15, 7, 0); // Тошкент 12:00, 15-дек.
    const fresh = { driverId: D, createMs: commitMs - 1000 };
    const allow = (prev, next = fresh) => lib.counterResetAllowed({ driverId: D, next, prev, commitMs });
    assert.strictEqual(allow({ createMs: commitMs - 24 * 3600 * 1000 }), true, 'кеча яратилган → янги кун');
    assert.strictEqual(allow({ createMs: Date.UTC(2026, 11, 15, 2, 0) }), false, 'бугун 07:00 → шу кун');
    assert.strictEqual(allow({ createMs: Date.UTC(2026, 11, 14, 18, 59, 59) }), true, 'Тошкент 14-дек 23:59:59');
    assert.strictEqual(allow({ createMs: Date.UTC(2026, 11, 14, 19, 0, 0) }), false, 'Тошкент 15-дек 00:00:00');
    assert.strictEqual(allow(null), true, 'олдинги жадвал йўқ');
    assert.strictEqual(allow({ createMs: null }), true, 'createTime номаълум');
    assert.strictEqual(allow({ createMs: commitMs + 3600 * 1000 }), false, 'келажак (соат) — шу кун деб');
    // Янги жадвал шарти ўзгармади.
    assert.strictEqual(allow(null, null), false, 'янги жадвал йўқ');
    assert.strictEqual(allow(null, { driverId: OTHER, createMs: commitMs }), false, 'бегона');
    assert.strictEqual(allow(null, { driverId: D, createMs: commitMs - lib.RESET_WINDOW_MS - 1 }), false, 'эски');
    assert.strictEqual(allow(null, { driverId: D, createMs: null }), false, 'createTime йўқ');
  });
  await resetAll();
  await check('R6 эски APK шу КУНДА қайта рўйхат (олдинги жадвал бугун) — ҳисоблагичлар 0 → ТИКЛАНАДИ', async () => {
    await sRef('S_TODAY').set({ driverId: D, taxiType: 'marshrut', createdAt: FieldValue.serverTimestamp() });
    await qRef(D).set(activeMarshrut(D, { scheduleId: 'S_TODAY', todayTrips: 6, todayRejects: 2, todayTimeouts: 1,
      queueEligibleAt: nowTs(-60 * 1000) }));
    const batch = db.batch();
    batch.update(sRef('S_TODAY'), { isActive: false });
    batch.set(sRef('S_REREG'), { driverId: D, taxiType: 'marshrut', createdAt: FieldValue.serverTimestamp() });
    const fut = nowTs(3600 * 1000);
    const r = await writeAndChain(D, async (ref) => {
      batch.set(ref, { driverId: D, taxiType: 'marshrut', scheduleId: 'S_REREG', plannedStartAt: fut,
        queueEligibleAt: fut, todayTrips: 0, todayRejects: 0, todayTimeouts: 0, isActive: false });
      await batch.commit();
    });
    assert.strictEqual(r.rounds, 1, 'битта тузатиш ёзуви');
    assert.deepStrictEqual([r.data.todayTrips, r.data.todayRejects, r.data.todayTimeouts], [6, 2, 1]);
    assert.strictEqual(r.data.scheduleId, 'S_REREG', 'янги жадвал сақланди');
  });
  await check('R7 эски APK registerDriverSchedule шу кунда (ҳисоблагичсиз full set) → тикланади', async () => {
    await sRef('L_REREG').set({ driverId: D, taxiType: 'alone', createdAt: FieldValue.serverTimestamp() });
    const r = await writeAndChain(D, (ref) => ref.set({ driverId: D, taxiType: 'alone', scheduleId: 'L_REREG',
      seats: 1, seatsLeft: 1, onlineAt: FieldValue.serverTimestamp(), isActive: true }));
    assert.deepStrictEqual([r.data.todayTrips, r.data.todayRejects, r.data.todayTimeouts], [6, 2, 1]);
  });
  await check('R8 янги илова шу кунда қайта рўйхат (ҳисоблагичлар КЎЧИРИЛДИ) → тузатиш йўқ', async () => {
    await sRef('S_REREG2').set({ driverId: D, taxiType: 'marshrut', createdAt: FieldValue.serverTimestamp() });
    const fut = nowTs(3600 * 1000);
    const r = await writeAndChain(D, (ref) => ref.set({ driverId: D, taxiType: 'marshrut', scheduleId: 'S_REREG2',
      plannedStartAt: fut, queueEligibleAt: fut, todayTrips: 6, todayRejects: 2, todayTimeouts: 1, isActive: false }));
    assert.strictEqual(r.rounds, 0);
    assert.deepStrictEqual([r.data.todayTrips, r.data.todayRejects, r.data.todayTimeouts], [6, 2, 1]);
  });
  await check('R9 яроқсиз scheduleId (\'/\' бор) — қўриқчи йиқилмайди: олдинги яроқсиз → йўқ каби; янги яроқсиз → тикланади', async () => {
    await qRef(D).set(activeMarshrut(D, { scheduleId: 'a/b', todayTrips: 4, queueEligibleAt: nowTs(-60 * 1000) }));
    await sRef('S_AFTER_BAD').set({ driverId: D, taxiType: 'marshrut' });
    let r = await writeAndChain(D, (ref) => ref.update({ scheduleId: 'S_AFTER_BAD', todayTrips: 0 }));
    assert.strictEqual(r.data.todayTrips, 0, 'олдинги ўқиб бўлмайди → ўтган кун каби');
    await qRef(D).set(activeMarshrut(D, { scheduleId: 'S_AFTER_BAD', todayTrips: 4, queueEligibleAt: nowTs(-60 * 1000) }));
    r = await writeAndChain(D, (ref) => ref.update({ scheduleId: 'x/y', todayTrips: 0 }));
    assert.strictEqual(r.data.todayTrips, 4);
  });

  // ── I. Идемпотентлик / параллел / цикл ────────────────────────────────
  await resetAll();
  await check('I1 бир хил event икки марта → иккинчиси ҳеч нарса ўзгартирмайди (ҳисоблагич икки баравар бўлмайди)', async () => {
    await qRef(D).set(activeMarshrut(D, { todayTrips: 5, queueEligibleAt: nowTs(-60 * 1000) }));
    const before = await qRef(D).get();
    await qRef(D).update({ todayTrips: 0 });
    const after = await qRef(D).get();
    const ctx = { params: { driverId: D }, eventId: 'dup-1' };
    await fns.onMarshrutQueueWrite.run({ before, after }, ctx);
    const t1 = (await qRef(D).get()).updateTime;
    await fns.onMarshrutQueueWrite.run({ before, after }, ctx);
    const cur = await qRef(D).get();
    assert.strictEqual(cur.data().todayTrips, 5);
    assert.ok(cur.updateTime.isEqual(t1), 'иккинчи чақирув ёзмади');
  });
  await check('I2 бузишдан кейин ҳалол goOffline (вақт ўчирилди) → қўриқчи эски бузилган вақтни ТИРИЛТИРМАЙДИ', async () => {
    await qRef(D).set(activeMarshrut(D, { queueEligibleAt: nowTs(-60 * 1000) }));
    const before = await qRef(D).get();
    await qRef(D).update({ queueEligibleAt: nowTs(-3600 * 1000) });
    const after = await qRef(D).get();
    await qRef(D).update({ isActive: false, queueEligibleAt: FieldValue.delete(), actualOnlineAt: FieldValue.delete() });
    await fns.onMarshrutQueueWrite.run({ before, after }, { params: { driverId: D }, eventId: 'race-1' });
    const d = (await qRef(D).get()).data();
    assert.strictEqual(d.queueEligibleAt, undefined);
    assert.strictEqual(d.isActive, false);
  });
  await check('I3 бузиш + шу орада accept (+1) → max(жорий, олдинги) (ортиқча камаймайди, икки баравар ҳам эмас)', async () => {
    await qRef(D).set(activeMarshrut(D, { todayTrips: 5, queueEligibleAt: nowTs(-60 * 1000) }));
    const before = await qRef(D).get();
    await qRef(D).update({ todayTrips: 0 });
    const after = await qRef(D).get();
    await qRef(D).update({ todayTrips: FieldValue.increment(1) });
    await fns.onMarshrutQueueWrite.run({ before, after }, { params: { driverId: D }, eventId: 'race-2' });
    assert.strictEqual((await qRef(D).get()).data().todayTrips, 5);
  });
  await check('I4 бузиш + шу орада қайта рўйхат (жадвал алмашди) → ҳисоблагичларга тегилмайди', async () => {
    await qRef(D).set(activeMarshrut(D, { todayTrips: 5, queueEligibleAt: nowTs(-60 * 1000) }));
    const before = await qRef(D).get();
    await qRef(D).update({ todayTrips: 0 });
    const after = await qRef(D).get();
    await qRef(D).update({ scheduleId: 'S_REREG', todayTrips: 0 });
    await fns.onMarshrutQueueWrite.run({ before, after }, { params: { driverId: D }, eventId: 'race-3' });
    assert.strictEqual((await qRef(D).get()).data().todayTrips, 0);
  });
  await check('I5 цикл йўқ: тузатиш ёзувининг ўз event\'и тоза (≤ 2 қадамда барқарор)', async () => {
    await qRef(D).set(activeMarshrut(D, { todayTrips: 5, queueEligibleAt: nowTs(-60 * 1000) }));
    const r = await writeAndChain(D, (ref) => ref.update({ queueEligibleAt: nowTs(-7200 * 1000), todayTrips: 0 }));
    assert.ok(r.rounds <= 2, `rounds=${r.rounds}`);
    const after = (await qRef(D).get()).data();
    assert.strictEqual(lib.detectSortKeyTamper(after, after, Date.now()), null);
  });
  await check('I6 сервер ёзувлари (timeout +1, auto-pause, нарх, revoke) — тузатилмайди', async () => {
    await qRef(D).set(activeMarshrut(D, { queueEligibleAt: nowTs(-60 * 1000) }));
    for (const s of [
      (r) => r.set({ dispatchTimeoutStreak: 3, todayTimeouts: FieldValue.increment(1), isActive: false,
        autoPausedReason: 'dispatch_timeout_streak', autoPausedAt: FieldValue.serverTimestamp() }, { merge: true }),
      (r) => r.set({ price: 7000, updatedAt: FieldValue.serverTimestamp() }, { merge: true }),
      (r) => r.set({ isActive: false, revokedAt: FieldValue.serverTimestamp(), revokedReason: 'x' }, { merge: true }),
    ]) {
      const r = await writeAndChain(D, s);
      assert.strictEqual(r.rounds, 0);
    }
  });

  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
