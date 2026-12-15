/**
 * Маҳаллий такси навбатидаги ўрин СЕРВЕРДА (эга 2026-12-15, «ҳа, тузат», 4-тўлқин).
 *
 *   firebase emulators:exec --only firestore --project demo-w4local \
 *     "node test/local_queue_position_cf.test.js"
 *
 * Аввал: ҳайдовчи бош экрани (`driver_home_controller.dart` `_listenQueue`) ҳар онлайн маҳаллий
 * ҳайдовчида БУТУН фаол навбатни (`queue` where taxiType==<сессия тури> && isActive==true) тинглар
 * эди. Сессия тури амалда ҳар доим `'alone'` (`taxi_type` prefs ҳеч қаерда ёзилмайди).
 * Энди сервер `queue_positions/alone` { order } ни ҳисоблайди (marshrut билан БИТТА модул/қоида).
 *
 *  A. Тартиб қоидаси ilova `QueueRepository.compareFairQueue` билан айнан бир хил (ўзгармади).
 *  B. Қайси тур қайта ҳисобланади: фақат тартибга таъсир қилган тур(лар).
 *  C. Trigger: кириш/чиқиш → `queue_positions/alone`; marshrut ҳужжатига тегилмайди.
 *  D. Параллел кириш/чиқиш → охирги тартиб тўғри; кечиккан эски ҳисоб `stale_skip`.
 *  E. Тур алмашиши (marshrut ↔ alone) — иккала ҳужжат ҳам янгиланади.
 *  F. Эски APK маҳаллий йўллари (registerDriverSchedule + join + leave) — тўғри тартиб.
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-w4local';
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
  await Promise.all(['queue', 'queue_positions', 'schedules'].map(wipe));
}

// Ҳозирдан кейинги вақтлар — қўриқчи (ортга сурилган вақт) аралашмасин.
const base = Math.floor(Date.now() / 1000) * 1000 + 3600 * 1000;
const at = (sec, nanos = 0) => new Timestamp(Math.floor(base / 1000) + sec, nanos);
const qRef = (id) => db.collection('queue').doc(id);
const aloneRef = db.collection('queue_positions').doc('alone');
const aloneMetaRef = db.collection('queue_positions').doc('alone_meta');
const marshRef = db.collection('queue_positions').doc('marshrut');

function lDoc(id, over = {}) {
  return {
    driverId: id, taxiType: 'alone', isActive: true, scheduleId: `L_${id}`,
    queueEligibleAt: at(0), actualOnlineAt: at(0), onlineAt: at(0),
    todayTrips: 0, todayRejects: 0, todayTimeouts: 0, seats: 1, seatsLeft: 1, ...over,
  };
}

async function writeAndTrigger(id, mutate) {
  const ref = qRef(id);
  const before = await ref.get();
  await mutate(ref);
  const after = await ref.get();
  await fns.onMarshrutQueueWrite.run({ before, after }, { params: { driverId: id }, eventId: `e_${id}_${Date.now()}` });
}

const order = async (ref = aloneRef) => {
  const s = await ref.get();
  return s.exists ? s.data().order : null;
};

/** Ilova сўрови + қоидаси бўйича мустақил ҳисоб. */
async function expectedOrder(type = 'alone') {
  const snap = await db.collection('queue').where('taxiType', '==', type).where('isActive', '==', true).get();
  return snap.docs.map((d) => ({ id: d.id, data: d.data() })).sort(lib.compareFairQueue).map((e) => e.id);
}

async function main() {
  // ── A. Қоида (Dart тестидаги айнан шу fixture: test/features/driver_home/local_queue_position_test.dart) ──
  await check('A1 ilova QueueRepository.compareFairQueue fixture — бир хил натижа', async () => {
    const list = [
      { id: 'z1', data: lDoc('z1', { todayTrips: 2 }) },
      { id: 'z2', data: lDoc('z2', { todayTrips: 1, todayRejects: 1, todayTimeouts: 1 }) },
      { id: 'z3', data: lDoc('z3', { todayTrips: 1, todayTimeouts: 1, actualOnlineAt: null }) },
      { id: 'z4', data: lDoc('z4', { todayTrips: 1, todayTimeouts: 1, actualOnlineAt: at(3) }) },
      { id: 'z5', data: lDoc('z5', { todayTrips: 1, todayRejects: 1, actualOnlineAt: at(1) }) },
      { id: 'z6', data: lDoc('z6', { actualOnlineAt: at(0), onlineAt: at(9) }) },
      { id: 'z8', data: lDoc('z8', { actualOnlineAt: at(0), onlineAt: at(2) }) },
      { id: 'z0', data: lDoc('z0', { queueEligibleAt: at(-5) }) },
      { id: 'zn', data: lDoc('zn', { queueEligibleAt: null }) },
    ];
    assert.deepStrictEqual(list.sort(lib.compareFairQueue).map((e) => e.id),
      ['z0', 'z8', 'z6', 'z5', 'z4', 'z3', 'z2', 'z1', 'zn']);
  });

  // ── B. Релевантлик (тур бўйича) ───────────────────────────────────────
  await check('B1 alone ёзуви — фақат alone; marshrut — фақат marshrut; heartbeat/ўрин — ҳеч бири', async () => {
    const l = lDoc('x');
    assert.deepStrictEqual(lib.orderRelevantTypes(null, l), ['alone']);
    assert.deepStrictEqual(lib.orderRelevantTypes(l, { ...l, isActive: false }), ['alone']);
    assert.deepStrictEqual(lib.orderRelevantTypes(l, { ...l, queueEligibleAt: at(7) }), ['alone']);
    assert.deepStrictEqual(lib.orderRelevantTypes(l, { ...l, seatsLeft: 0, lat: 1, updatedAt: at(9) }), []);
    const m = { ...l, taxiType: 'marshrut' };
    assert.deepStrictEqual(lib.orderRelevantTypes(m, { ...m, todayTrips: 1 }), ['marshrut']);
    assert.deepStrictEqual(lib.orderRelevantTypes(m, l), ['marshrut', 'alone'], 'тур алмашди');
    assert.deepStrictEqual(lib.orderRelevantTypes({ ...l, taxiType: 'intercity' }, { ...l, taxiType: 'intercity', onlineAt: at(5) }), []);
    assert.deepStrictEqual(lib.orderRelevantTypes({ ...l, isActive: false }, { ...l, isActive: false, onlineAt: at(5) }), []);
  });
  await check('B2 қўллаб-қувватланмаган тур — хато (жим ёзиб юбормайди)', async () => {
    await assert.rejects(() => lib.recomputeQueueOrder({ db, admin, taxiType: 'intercity' }), /UNSUPPORTED_TYPE/);
  });

  // ── C. Trigger ─────────────────────────────────────────────────────────
  await resetAll();
  await check('C1 кириш (create) → alone = [L1, L2]; marshrut ҳужжати пайдо бўлмайди', async () => {
    await writeAndTrigger('L1', (r) => r.set(lDoc('L1', { queueEligibleAt: at(1) })));
    await writeAndTrigger('L2', (r) => r.set(lDoc('L2', { queueEligibleAt: at(2) })));
    assert.deepStrictEqual(await order(), ['L1', 'L2']);
    assert.strictEqual((await aloneRef.get()).data().count, 2);
    assert.strictEqual((await marshRef.get()).exists, false);
  });
  await check('C2 тартибга таъсирсиз ёзув (seatsLeft/lat) → ўқиш ҳам, ёзиш ҳам йўқ', async () => {
    const t1 = (await aloneRef.get()).updateTime;
    const m1 = (await aloneMetaRef.get()).updateTime;
    await writeAndTrigger('L2', (r) => r.set({ seatsLeft: 0, lat: 41.5 }, { merge: true }));
    assert.ok(t1.isEqual((await aloneRef.get()).updateTime));
    assert.ok(m1.isEqual((await aloneMetaRef.get()).updateTime), 'meta ҳам тегилмади (сўров бўлмади)');
  });
  await check('C3 тартиб тенг қолса (калит ўзгарди, ўрин эмас) → state қайта ёзилмайди', async () => {
    const t1 = (await aloneRef.get()).updateTime;
    await writeAndTrigger('L2', (r) => r.update({ todayRejects: 1 }));
    assert.ok(t1.isEqual((await aloneRef.get()).updateTime));
    assert.deepStrictEqual(await order(), ['L1', 'L2']);
  });
  await check('C4 чиқиш (leave: isActive:false) → тушади; бошқа тур (intercity) кирмайди', async () => {
    await writeAndTrigger('L1', (r) => r.update({ isActive: false }));
    await writeAndTrigger('I1', (r) => r.set(lDoc('I1', { taxiType: 'intercity', queueEligibleAt: at(-9) })));
    assert.deepStrictEqual(await order(), ['L2']);
  });

  // ── D. Параллел ────────────────────────────────────────────────────────
  for (let round = 1; round <= 3; round++) {
    await resetAll();
    await check(`D${round} 12 кириш + 5 чиқиш параллел → охирги тартиб мустақил ҳисобга тенг`, async () => {
      const ids = Array.from({ length: 12 }, (_, i) => `P${String(i).padStart(2, '0')}`);
      await Promise.all(ids.slice(0, 5).map((id, i) => qRef(id).set(lDoc(id, { queueEligibleAt: at(100 + i) }))));
      const ops = [
        ...ids.slice(5).map((id, i) => () => writeAndTrigger(id, (r) => r.set(lDoc(id, {
          queueEligibleAt: at(50 + ((i * 5 + round) % 7)), todayTrips: (i + round) % 2 })))),
        ...ids.slice(0, 5).map((id) => () => writeAndTrigger(id, (r) => r.update({ isActive: false }))),
      ];
      const shuffled = ops.map((f, i) => ({ f, k: (i * (round + 5) * 7919) % 97 }))
        .sort((a, b) => a.k - b.k).map((x) => x.f);
      await Promise.all(shuffled.map((f) => f()));
      const exp = await expectedOrder();
      assert.strictEqual(exp.length, 7);
      assert.deepStrictEqual(await order(), exp);
    });
  }
  await check('D4 кечиккан эски ҳисоб янгисини босмайди (alone_meta янгироқ → stale_skip)', async () => {
    await aloneMetaRef.set({ basedOnReadTime: Timestamp.fromMillis(Date.now() + 3600 * 1000) });
    const prev = await order();
    await writeAndTrigger('P07', (r) => r.update({ isActive: false }));
    const r = await lib.recomputeQueueOrder({ db, admin, taxiType: 'alone' });
    assert.strictEqual(r.result, 'stale_skip');
    assert.deepStrictEqual(await order(), prev);
    await aloneMetaRef.delete();
    assert.strictEqual((await lib.recomputeQueueOrder({ db, admin, taxiType: 'alone' })).result, 'written');
    assert.deepStrictEqual(await order(), await expectedOrder());
  });
  await check('D5 қайта чақирув (retry) идемпотент', async () => {
    const snap = await qRef('P08').get();
    const none = await qRef('NONE').get();
    await fns.onMarshrutQueueWrite.run({ before: none, after: snap }, { params: { driverId: 'P08' } });
    await fns.onMarshrutQueueWrite.run({ before: none, after: snap }, { params: { driverId: 'P08' } });
    assert.deepStrictEqual(await order(), await expectedOrder());
  });

  // ── E. Тур алмашиши ────────────────────────────────────────────────────
  await resetAll();
  await check('E1 marshrut → alone: иккала ҳужжат ҳам янгиланади', async () => {
    await writeAndTrigger('M1', (r) => r.set(lDoc('M1', { taxiType: 'marshrut', queueEligibleAt: at(1) })));
    await writeAndTrigger('A1', (r) => r.set(lDoc('A1', { queueEligibleAt: at(5) })));
    assert.deepStrictEqual(await order(marshRef), ['M1']);
    assert.deepStrictEqual(await order(), ['A1']);
    await writeAndTrigger('M1', (r) => r.update({ taxiType: 'alone' }));
    assert.deepStrictEqual(await order(marshRef), []);
    assert.deepStrictEqual(await order(), ['M1', 'A1']);
  });

  // ── F. Эски APK маҳаллий йўллари ──────────────────────────────────────
  await resetAll();
  await check('F1 registerDriverSchedule (full set, onlineAt=serverTimestamp) → join (full set) → leave', async () => {
    // A1 олдин навбатда.
    await writeAndTrigger('A1', (r) => r.set(lDoc('A1', { queueEligibleAt: at(1), actualOnlineAt: at(1) })));
    // B1: «ИШНИ БОШЛАШ» — жадвал + queue (вақт калитларисиз, isActive:true).
    const batch = db.batch();
    batch.set(db.collection('schedules').doc('LB1'), { driverId: 'B1', taxiType: 'alone', createdAt: FieldValue.serverTimestamp() });
    await writeAndTrigger('B1', async (r) => {
      batch.set(r, { driverId: 'B1', taxiType: 'alone', scheduleId: 'LB1', seats: 1, seatsLeft: 1,
        onlineAt: FieldValue.serverTimestamp(), isActive: true, from: '', to: '', stops: [] });
      await batch.commit();
    });
    // queueEligibleAt йўқ → охирида (null охирида).
    assert.deepStrictEqual(await order(), ['A1', 'B1']);
    // join: queueEligibleAt = ҳозир (A1 дан кейин, чунки A1 = base+1с келажакда).
    await writeAndTrigger('B1', (r) => r.set(lDoc('B1', { scheduleId: 'LB1', queueEligibleAt: at(2), actualOnlineAt: at(2) })));
    assert.deepStrictEqual(await order(), ['A1', 'B1']);
    await writeAndTrigger('A1', (r) => r.update({ isActive: false }));
    assert.deepStrictEqual(await order(), ['B1']);
    const q = (await qRef('B1').get()).data();
    assert.strictEqual(q.todayTrips, 0, 'қўриқчи маҳаллий ҳисоблагичларга тегмади');
  });

  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
