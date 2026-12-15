/**
 * Marshrut навбатидаги ўрин СЕРВЕРДА (эга 2026-12-15, «тузат», 3-тўлқин).
 *
 *   firebase emulators:exec --only firestore --project demo-w3marshrut \
 *     "node test/marshrut_queue_position_cf.test.js"
 *
 * Текширилади:
 *  A. Тартиб қоидаси ilova `_compareFairQueueDocs` билан айнан бир хил (ўзгармади).
 *  B. Heartbeat/ўрин/streak ёзуви — trigger ҳеч нарса ёзмайди (ўқимасдан чиқади).
 *  C. Кириш/чиқиш — `queue_positions/marshrut.order` тўғри; тартиб тенг бўлса қайта ёзилмайди.
 *  D. Параллел кириш ва чиқишлар — охирги ҳолат ҳар доим тўғри; эски ҳисоб янгисини босмайди.
 *  E. Эскирган ҳайдовчи ОЛДИНГИ қоида билан тушади (`drivers.lastSeenAt` 3 дақ /
 *     `drivers.updatedAt` 2 дақ) — `queue.lastSeenAt` га қаралмайди, янги ilova heartbeat'и
 *     фақат `drivers` га ёзади.
 *  F. Эски ilova (heartbeat `queue` га ҳам) — ўрин ўзгармайди, янги ҳужжат пайдо бўлмайди.
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-w3marshrut';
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
  await Promise.all(['queue', 'queue_positions', 'drivers', 'trips'].map(wipe));
}

// 4-тўлқин (эга 2026-12-15): тартиб калитлари қўриқчиси ёзув вақтидан 2 дақ.дан кўп ОРТГА
// суриб ёзилган `queueEligibleAt`ни тузатади — шунинг учун тест вақтлари ҳозирдан КЕЙИН
// (аввал қатъий 06:00 UTC эди: кун давомида ишга туширилса «ортга сурилган» бўлиб қоларди).
const base = Math.floor(Date.now() / 1000) * 1000 + 3600 * 1000;
const at = (sec, nanos = 0) => new Timestamp(Math.floor(base / 1000) + sec, nanos);
const qRef = (id) => db.collection('queue').doc(id);
const stateRef = db.collection('queue_positions').doc('marshrut');
const metaRef = db.collection('queue_positions').doc('marshrut_meta');

function qDoc(id, over = {}) {
  return {
    driverId: id, taxiType: 'marshrut', isActive: true,
    queueEligibleAt: at(0), todayTrips: 0, todayRejects: 0, todayTimeouts: 0,
    seats: 7, seatsLeft: 7, ...over,
  };
}

/** Ҳақиқий trigger: ёзишдан олдинги/кейинги snapshot билан. */
async function writeAndTrigger(id, mutate) {
  const ref = qRef(id);
  const before = await ref.get();
  await mutate(ref);
  const after = await ref.get();
  await fns.onMarshrutQueueWrite.run({ before, after }, { params: { driverId: id }, eventId: `e_${id}_${Date.now()}` });
}

const order = async () => {
  const s = await stateRef.get();
  return s.exists ? s.data().order : null;
};

/** Жорий `queue` дан кутилган тартиб — ilova сўрови + қоидаси бўйича мустақил ҳисоб. */
async function expectedOrder() {
  const snap = await db.collection('queue').where('taxiType', '==', 'marshrut')
    .where('isActive', '==', true).get();
  return snap.docs.map((d) => ({ id: d.id, data: d.data() })).sort(lib.compareFairQueue).map((e) => e.id);
}

async function main() {
  // ── A. Тартиб қоидаси ─────────────────────────────────────────────────
  await check('A1 queueEligibleAt ↑, null охирида; nanos ҳам ҳисобга олинади', async () => {
    const list = [
      { id: 'a', data: qDoc('a', { queueEligibleAt: null }) },
      { id: 'b', data: qDoc('b', { queueEligibleAt: at(10, 5) }) },
      { id: 'c', data: qDoc('c', { queueEligibleAt: at(10, 1) }) },
      { id: 'd', data: qDoc('d', { queueEligibleAt: at(5) }) },
    ];
    assert.deepStrictEqual(list.sort(lib.compareFairQueue).map((e) => e.id), ['d', 'c', 'b', 'a']);
  });
  await check('A2 тенг вақтда: todayTrips ↑ → (rejects+timeouts) ↑ → actualOnlineAt ↑ → onlineAt ↑ → id ↑', async () => {
    const list = [
      { id: 'z1', data: qDoc('z1', { todayTrips: 2 }) },
      { id: 'z2', data: qDoc('z2', { todayTrips: 1, todayRejects: 1, todayTimeouts: 1 }) },
      { id: 'z3', data: qDoc('z3', { todayTrips: 1, todayRejects: 0, todayTimeouts: 1 }) },
      { id: 'z4', data: qDoc('z4', { todayTrips: 1, todayTimeouts: 1, actualOnlineAt: at(3) }) },
      { id: 'z5', data: qDoc('z5', { todayTrips: 1, todayRejects: 1, actualOnlineAt: at(1) }) },
      { id: 'z7', data: qDoc('z7', { todayTrips: 0, onlineAt: at(9) }) },
      { id: 'z6', data: qDoc('z6', { todayTrips: 0, onlineAt: at(9) }) },
      { id: 'z8', data: qDoc('z8', { todayTrips: 0, onlineAt: at(2) }) },
    ];
    // z8,z6,z7: trips 0 (onlineAt 2 < 9; z6/z7 тенг → id); keyin trips 1 misses 1:
    // z5 (actualOnline 1) < z4 (3) < z3 (null); keyin z2 (misses 2); oxirida z1 (trips 2).
    assert.deepStrictEqual(list.sort(lib.compareFairQueue).map((e) => e.id),
      ['z8', 'z6', 'z7', 'z5', 'z4', 'z3', 'z2', 'z1']);
  });
  await check('A3 майдон йўқ / нотўғри тур → 0 ёки null (Dart `?? 0`), каср → toInt', async () => {
    const list = [
      { id: 'p', data: { taxiType: 'marshrut', isActive: true, queueEligibleAt: at(1), todayTrips: 1.9 } },
      { id: 'q', data: { taxiType: 'marshrut', isActive: true, queueEligibleAt: at(1) } },
    ];
    assert.deepStrictEqual(list.sort(lib.compareFairQueue).map((e) => e.id), ['q', 'p']);
  });

  // ── B. Релевантлик ─────────────────────────────────────────────────────
  await check('B1 heartbeat (lat/lng/lastSeenAt/updatedAt), seatsLeft, streak — тартибга таъсир йўқ', async () => {
    const b = qDoc('x');
    assert.strictEqual(lib.isOrderRelevantChange(b, { ...b, lat: 41.8, lng: 60.4, lastSeenAt: at(99), updatedAt: at(99) }), false);
    assert.strictEqual(lib.isOrderRelevantChange(b, { ...b, seatsLeft: 3 }), false);
    assert.strictEqual(lib.isOrderRelevantChange(b, { ...b, dispatchTimeoutStreak: 2 }), false);
    assert.strictEqual(lib.isOrderRelevantChange(b, { ...b, todayRejects: 1, todayTimeouts: -1 }), false,
      'misses йиғиндиси ўзгармаса — тартиб ўзгармайди');
  });
  await check('B2 кириш/чиқиш/ўчириш/калит ўзгариши — релевант; бошқа taxiType — йўқ', async () => {
    const b = qDoc('x');
    assert.strictEqual(lib.isOrderRelevantChange(null, b), true);
    assert.strictEqual(lib.isOrderRelevantChange(b, null), true);
    assert.strictEqual(lib.isOrderRelevantChange(b, { ...b, isActive: false }), true);
    assert.strictEqual(lib.isOrderRelevantChange({ ...b, isActive: false }, b), true);
    assert.strictEqual(lib.isOrderRelevantChange(b, { ...b, queueEligibleAt: at(7) }), true);
    assert.strictEqual(lib.isOrderRelevantChange(b, { ...b, todayTimeouts: 1 }), true);
    assert.strictEqual(lib.isOrderRelevantChange(b, { ...b, taxiType: 'alone' }), true);
    const l = { ...b, taxiType: 'alone' };
    assert.strictEqual(lib.isOrderRelevantChange(l, { ...l, queueEligibleAt: at(9) }), false);
    assert.strictEqual(lib.isOrderRelevantChange({ ...b, isActive: false }, { ...b, isActive: false, lat: 1 }), false);
  });

  // ── C. Trigger: кириш, heartbeat, чиқиш ────────────────────────────────
  await resetAll();
  await check('C1 heartbeat ёзуви (эски ilova) — queue_positions ёзилмайди', async () => {
    await qRef('D1').set(qDoc('D1', { queueEligibleAt: at(1) }));
    await writeAndTrigger('D1', (r) => r.set({ lat: 41.8, lng: 60.4, lastSeenAt: FieldValue.serverTimestamp(),
      updatedAt: FieldValue.serverTimestamp() }, { merge: true }));
    assert.strictEqual((await stateRef.get()).exists, false);
    assert.strictEqual((await metaRef.get()).exists, false);
  });
  await check('C2 кириш (create) → order = [D1, D2] (вақт бўйича)', async () => {
    await writeAndTrigger('D2', (r) => r.set(qDoc('D2', { queueEligibleAt: at(2) })));
    assert.deepStrictEqual(await order(), ['D1', 'D2']);
    assert.strictEqual((await stateRef.get()).data().count, 2);
  });
  await check('C3 олдинроқ вақт билан кирган ҳайдовчи олдинга тушади', async () => {
    await writeAndTrigger('D0', (r) => r.set(qDoc('D0', { queueEligibleAt: at(0) })));
    assert.deepStrictEqual(await order(), ['D0', 'D1', 'D2']);
  });
  await check('C4 тартибга таъсир қилмайдиган калит ўзгариши → `unchanged`, ҳужжат ҚАЙТА ЁЗИЛМАЙДИ', async () => {
    const t1 = (await stateRef.get()).updateTime;
    await writeAndTrigger('D2', (r) => r.update({ todayTimeouts: 1 }));
    const t2 = (await stateRef.get()).updateTime;
    assert.ok(t1.isEqual(t2), 'state updateTime ўзгармаслиги керак');
    assert.deepStrictEqual(await order(), ['D0', 'D1', 'D2']);
  });
  await check('C5 чиқиш (isActive:false) ва ўчириш → рўйхатдан тушади', async () => {
    await writeAndTrigger('D0', (r) => r.update({ isActive: false }));
    assert.deepStrictEqual(await order(), ['D1', 'D2']);
    await writeAndTrigger('D1', (r) => r.delete());
    assert.deepStrictEqual(await order(), ['D2']);
  });
  await check('C6 бошқа taxiType ҳужжати навбатга кирмайди', async () => {
    await writeAndTrigger('L1', (r) => r.set(qDoc('L1', { taxiType: 'alone', queueEligibleAt: at(0) })));
    assert.deepStrictEqual(await order(), ['D2']);
  });
  await check('C7 қайта чақирув (retry) идемпотент', async () => {
    const before = await qRef('D2').get();
    await fns.onMarshrutQueueWrite.run({ before: await qRef('NONE').get(), after: before }, { params: { driverId: 'D2' } });
    await fns.onMarshrutQueueWrite.run({ before: await qRef('NONE').get(), after: before }, { params: { driverId: 'D2' } });
    assert.deepStrictEqual(await order(), ['D2']);
  });

  // ── D. Параллел кириш ва чиқишлар ──────────────────────────────────────
  for (let round = 1; round <= 3; round++) {
    await resetAll();
    await check(`D${round} 12 кириш + 5 чиқиш параллел (trigger'лар аралаш тартибда) → охирги тартиб тўғри`, async () => {
      const ids = Array.from({ length: 12 }, (_, i) => `P${String(i).padStart(2, '0')}`);
      // Олдиндан 5 таси навбатда.
      await Promise.all(ids.slice(0, 5).map((id, i) => qRef(id).set(qDoc(id, { queueEligibleAt: at(100 + i) }))));
      const leaves = ids.slice(0, 5);
      const joins = ids.slice(5);
      const ops = [
        ...joins.map((id, i) => () => writeAndTrigger(id, (r) => r.set(qDoc(id, {
          queueEligibleAt: at(50 + ((i * 7 + round) % 11)), todayTrips: i % 2 })))),
        ...leaves.map((id) => () => writeAndTrigger(id, (r) => r.update({ isActive: false }))),
      ];
      // Аралаш тартиб (детерминистик): ҳар раундда бошқача.
      const shuffled = ops.map((f, i) => ({ f, k: (i * (round + 3) * 7919) % 101 }))
        .sort((a, b) => a.k - b.k).map((x) => x.f);
      await Promise.all(shuffled.map((f) => f()));
      const exp = await expectedOrder();
      assert.strictEqual(exp.length, 7);
      assert.deepStrictEqual(await order(), exp);
    });
  }
  await check('D4 эски (кечиккан) ҳисоб янгисини БОСМАЙДИ — meta янгироқ бўлса `stale_skip`', async () => {
    const future = Timestamp.fromMillis(Date.now() + 3600 * 1000);
    await metaRef.set({ basedOnReadTime: future });
    const prev = await order();
    await writeAndTrigger('P05', (r) => r.update({ isActive: false }));
    const r = await lib.recomputeMarshrutQueueOrder({ db, admin });
    assert.strictEqual(r.result, 'stale_skip');
    assert.deepStrictEqual(await order(), prev, 'эски snapshot ёзилмади');
    await metaRef.delete();
    const r2 = await lib.recomputeMarshrutQueueOrder({ db, admin });
    assert.strictEqual(r2.result, 'written');
    assert.deepStrictEqual(await order(), await expectedOrder());
  });

  // ── E. Эскирган ҳайдовчи — олдинги қоида ──────────────────────────────
  await resetAll();
  const ago = (ms) => Timestamp.fromMillis(Date.now() - ms);
  async function seedDriver(id, { lastSeenMs, updatedMs, queueSeenMs }) {
    await db.collection('drivers').doc(id).set({
      taxiType: 'marshrut', isOnline: true, lastSeenAt: ago(lastSeenMs), updatedAt: ago(updatedMs),
    });
    await qRef(id).set(qDoc(id, { queueEligibleAt: at(id === 'S_NEW' ? 1 : 2),
      ...(queueSeenMs != null ? { lastSeenAt: ago(queueSeenMs), updatedAt: ago(queueSeenMs) } : {}) }));
  }
  await check('E1 marshrutDriverAutoOffline: drivers.lastSeenAt > 3 дақ → offline + queue.isActive=false → ўриндан тушади', async () => {
    // Янги ilova: heartbeat фақат drivers'га — queue.lastSeenAt эски, лекин drivers янги → ТУШМАЙДИ.
    await seedDriver('S_NEW', { lastSeenMs: 20 * 1000, updatedMs: 20 * 1000, queueSeenMs: 30 * 60 * 1000 });
    // Ҳақиқатан эскирган: drivers.lastSeenAt 4 дақ (updatedAt янги — cleanupStaleDrivers тегмасин).
    await seedDriver('S_OLD', { lastSeenMs: 4 * 60 * 1000, updatedMs: 30 * 1000 });
    await lib.recomputeMarshrutQueueOrder({ db, admin });
    assert.deepStrictEqual(await order(), ['S_NEW', 'S_OLD']);
    const before = await qRef('S_OLD').get();
    await fns.marshrutDriverAutoOffline.run({});
    const after = await qRef('S_OLD').get();
    assert.strictEqual(after.data().isActive, false);
    assert.strictEqual((await db.collection('drivers').doc('S_OLD').get()).data().isOnline, false);
    assert.strictEqual((await db.collection('drivers').doc('S_NEW').get()).data().isOnline, true,
      'queue.lastSeenAt эскиргани учун ТУШМАЙДИ — қоида drivers ҳужжатида');
    assert.strictEqual((await qRef('S_NEW').get()).data().isActive, true);
    await fns.onMarshrutQueueWrite.run({ before, after }, { params: { driverId: 'S_OLD' } });
    assert.deepStrictEqual(await order(), ['S_NEW']);
  });
  await check('E2 cleanupStaleDrivers: drivers.updatedAt > 2 дақ → ўриндан тушади; queue.updatedAt га қаралмайди', async () => {
    await seedDriver('S_UPD', { lastSeenMs: 10 * 1000, updatedMs: 3 * 60 * 1000, queueSeenMs: 10 * 1000 });
    await lib.recomputeMarshrutQueueOrder({ db, admin });
    assert.deepStrictEqual(await order(), ['S_NEW', 'S_UPD']);
    const before = await qRef('S_UPD').get();
    await fns.cleanupStaleDrivers.run({});
    const after = await qRef('S_UPD').get();
    assert.strictEqual(after.data().isActive, false);
    assert.strictEqual((await qRef('S_NEW').get()).data().isActive, true);
    await fns.onMarshrutQueueWrite.run({ before, after }, { params: { driverId: 'S_UPD' } });
    assert.deepStrictEqual(await order(), ['S_NEW']);
  });

  // ── F. Эски ilova ──────────────────────────────────────────────────────
  await check('F1 эски ilova heartbeat\'и (queue lat/lng/lastSeenAt) — тартиб ва meta ўзгармайди', async () => {
    const t1 = (await stateRef.get()).updateTime;
    const m1 = (await metaRef.get()).updateTime;
    for (let i = 0; i < 3; i++) {
      await writeAndTrigger('S_NEW', (r) => r.set({ lat: 41.8 + i / 1000, lng: 60.4, lastSeenAt: FieldValue.serverTimestamp(),
        updatedAt: FieldValue.serverTimestamp() }, { merge: true }));
    }
    assert.ok(t1.isEqual((await stateRef.get()).updateTime));
    assert.ok(m1.isEqual((await metaRef.get()).updateTime));
    assert.deepStrictEqual(await order(), ['S_NEW']);
  });

  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
