/**
 * Qabul qiluvchi XARITA NUQTASI (ega 2026-11-29) — FakeFirestore.
 *
 *   node functions_demand/test/logistics_recipient_location.test.js
 *
 * Qulflanadi:
 *   - validatsiya: son, diapazon, O'zbekiston chegarasi, 6 xona yaxlitlash; null = yo'q
 *   - saqlash joyi: FAQAT `shipments/{id}/private/recipient_location`; ORDER'da, shipment
 *     `destination`ida va LEG hujjatida koordinata YO'Q; shipment'da PII'siz meta
 *   - narx O'ZGARMAYDI (zona matritsadan)
 *   - nuqtasiz buyurtma — shakl o'zgarmagan (meta/private hujjat yo'q)
 *   - oxirgi LEG kuryeri nuqtani FAQAT posilkani olgach oladi (2-pog'ona, dropoffSource)
 *   - getRecipientLocation: egasi / admin / oxirgi LEG (in_progress) — ha; begona, accepted kuryer — yo'q
 *   - setRecipientLocation: egasi o'zgartiradi/o'chiradi, tarix; idempotent; begona — rad;
 *     oxirgi LEG olingandan keyin — `recipient_location_locked`; bog'langan qabul qiluvchi — rad
 *     (ega 2026-11-29: nuqtani faqat jo'natuvchi qo'yadi)
 */
const assert = require('assert');
const api = require('../api/logistics');
const tariffCore = require('../core/tariff');
const config = require('../core/config');
const {
  OWNER, K1, F1, ADMIN, ctx, makeDb, seed, orderPayload, deps, fund, PHOTO, legOf,
} = require('./helpers/logistics_harness');

let passed = 0;
const tests = [];
function ok(name, fn) { tests.push({ name, fn }); }

const PIN = { lat: 41.8561234567, lng: 60.3912345678, accuracy: 7.6 };
const STRANGER = '998907770007';

function fresh(extra) {
  const db = makeDb(seed(extra)); config.clearCache(); tariffCore.clearCache();
  return db;
}
const withPin = (over = {}) => orderPayload({
  recipient: { name: 'Olim aka', phone: '+998905556677', location: PIN }, ...over,
});
const locOf = (db, shipmentId) => db.docs.get(`shipments/${shipmentId}/private/recipient_location`);

// ═══════════════════════════════════════════════════════════════════════
ok('validatsiya: null/undefined = yo\'q; diapazon, tur, chegara; 6 xona', async () => {
  const v = api.validateRecipientLocation;
  assert.strictEqual(v(undefined), null);
  assert.strictEqual(v(null), null);
  const r = v(PIN);
  assert.strictEqual(r.lat, 41.856123);
  assert.strictEqual(r.lng, 60.391235);
  assert.strictEqual(r.accuracyM, 8);
  assert.strictEqual(r.geohash.length, 9);
  const bad = (x, reason) => assert.throws(() => v(x), (e) => e.code === 'invalid-argument' && e.details.reason === reason);
  bad('41,60', 'recipient_location_invalid');
  bad([41, 60], 'recipient_location_invalid');
  bad({ lat: '41.8', lng: '60.3' }, 'recipient_location_invalid');
  bad({ lat: 41.8 }, 'recipient_location_invalid');
  bad({ lat: NaN, lng: 60 }, 'recipient_location_invalid');
  bad({ lat: 91, lng: 60 }, 'recipient_location_invalid');
  bad({ lat: 41, lng: 181 }, 'recipient_location_invalid');
  bad({ lat: 0, lng: 0 }, 'recipient_location_outside');
  bad({ lat: 55.75, lng: 37.62 }, 'recipient_location_outside'); // Moskva
  bad({ lat: 37.0, lng: 66 }, 'recipient_location_outside'); // chegara tagida
  // Chegara ichida (Termiz, Nukus, Andijon) — o'tadi.
  assert.ok(v({ lat: 37.22, lng: 67.28 }));
  assert.ok(v({ lat: 42.46, lng: 59.6 }));
  assert.ok(v({ lat: 40.78, lng: 72.34 }));
  // Noto'g'ri accuracy — e'tiborsiz (null), nuqta o'tadi.
  assert.strictEqual(v({ lat: 41.5, lng: 60.6, accuracy: -3 }).accuracyM, null);
});

ok('buyurtma nuqta bilan: faqat private qatlamda; ORDER/destination/LEG\'da yo\'q; narx o\'zgarmaydi', async () => {
  const db = fresh();
  const plain = await api.makeCreateLogisticsOrder(deps(db))(orderPayload({ clientRequestId: 'req-nopin-0001' }), ctx(OWNER));
  const r = await api.makeCreateLogisticsOrder(deps(db))(withPin(), ctx(OWNER));
  assert.strictEqual(r.total, plain.total, 'koordinata narxga ta\'sir qilmaydi');
  const sid = r.shipmentIds[0];
  const ship = db.dump('shipments')[sid];
  assert.strictEqual(ship.priceSnapshot.zone, db.dump('shipments')[plain.shipmentIds[0]].priceSnapshot.zone);
  const loc = locOf(db, sid);
  assert.strictEqual(loc.lat, 41.856123);
  assert.strictEqual(loc.lng, 60.391235);
  assert.strictEqual(loc.source, 'map_pin');
  assert.strictEqual(loc.setBy, OWNER);
  assert.strictEqual(loc.setByRole, 'sender');
  assert.strictEqual(loc.revision, 1);
  assert.deepStrictEqual(ship.recipientLocationMeta, { set: true, source: 'map_pin', updatedAt: deps(db).now() });
  // Ochiq hujjatlarda pin koordinatasi YO'Q.
  const json = (o) => JSON.stringify(o);
  assert.ok(!json(ship).includes('41.856123'), 'shipment hujjatida pin yo\'q');
  assert.notStrictEqual(ship.destination.lat, 41.856123, 'destination pin bilan almashtirilmaydi');
  const order = db.dump('logistics_orders')[r.orderId];
  assert.deepStrictEqual(Object.keys(order.recipient).sort(), ['name', 'phone'], 'ORDER\'da nuqta yo\'q');
  const leg = db.dump('demands')[ship.legIds[0]];
  assert.ok(!json(leg).includes('41.856123'), 'LEG hujjatida pin yo\'q');
});

ok('nuqtasiz buyurtma: shakl o\'zgarmagan (meta va private hujjat yo\'q)', async () => {
  const db = fresh();
  const r = await api.makeCreateLogisticsOrder(deps(db))(orderPayload(), ctx(OWNER));
  const sid = r.shipmentIds[0];
  assert.strictEqual(db.dump('shipments')[sid].recipientLocationMeta, undefined);
  assert.strictEqual(locOf(db, sid), undefined);
});

ok('noto\'g\'ri nuqta — buyurtma yaratilmaydi', async () => {
  const db = fresh();
  await assert.rejects(
    () => api.makeCreateLogisticsOrder(deps(db))(withPin({
      recipient: { name: 'Olim aka', phone: '+998905556677', location: { lat: 55.75, lng: 37.62 } },
    }), ctx(OWNER)),
    (e) => e.details.reason === 'recipient_location_outside',
  );
  assert.strictEqual(Object.keys(db.dump('shipments') || {}).length, 0);
  assert.strictEqual(Object.keys(db.dump('logistics_orders') || {}).length, 0);
});

ok('yagona LEG kuryeri: accepted — oldindan marshrut (route.to = pin, ega 2026-11-29), dropoff hali yo\'q; olgach — dropoffLat/Lng = pin', async () => {
  const db = fresh();
  const d = deps(db);
  const r = await api.makeCreateLogisticsOrder(d)(withPin(), ctx(OWNER));
  const sid = r.shipmentIds[0];
  const legId = legOf(db, sid)[0];
  await fund(db, sid);
  await api.makeAcceptLeg(d)({ legId }, ctx(K1));
  const m1 = db.dump('demand_matches')[`${legId}_${K1}`];
  // Ega 2026-11-29: «тизим курьерга олдиндан жўнатма қаердан ва қаергача эканлигини кўрсатиб турсин» —
  // LEG-1 (bu yerda yagona) kuryeri olishdan OLDIN ham nuqtani ko'radi; telefon jadvali o'zgarmagan.
  assert.deepStrictEqual(m1.contactUnlocked.route, { from: null, to: { lat: 41.856123, lng: 60.391235 }, source: 'map_pin' });
  assert.strictEqual(m1.contactUnlocked.dropoffLat, undefined, '2-pog\'ona maydonlari hali yo\'q');
  assert.strictEqual(m1.contactUnlocked.recipientPhone, undefined, 'qabul qiluvchi telefoni hali YOPIQ');
  // accepted kuryer callable orqali ham ololmaydi.
  await assert.rejects(() => api.makeGetRecipientLocation(d)({ shipmentId: sid }, ctx(K1)),
    (e) => e.code === 'permission-denied');
  const sec = await api.makeGetShipmentSecrets(d)({ shipmentId: sid }, ctx(OWNER));
  await api.makeScanHandover(d)({ legId, code: sec.handoverCode, photoUrls: PHOTO }, ctx(K1));
  const m2 = db.dump('demand_matches')[`${legId}_${K1}`];
  assert.strictEqual(m2.contactUnlocked.stage, 2);
  assert.strictEqual(m2.contactUnlocked.dropoffLat, 41.856123);
  assert.strictEqual(m2.contactUnlocked.dropoffLng, 60.391235);
  assert.strictEqual(m2.contactUnlocked.dropoffSource, 'map_pin');
  const g = await api.makeGetRecipientLocation(d)({ shipmentId: sid }, ctx(K1));
  assert.strictEqual(g.set, true);
  assert.strictEqual(g.lat, 41.856123);
  // Olingandan keyin o'zgartirib bo'lmaydi.
  await assert.rejects(
    () => api.makeSetRecipientLocation(d)({ orderId: r.orderId, location: { lat: 41.6, lng: 60.6 } }, ctx(OWNER)),
    (e) => e.details.reason === 'recipient_location_locked',
  );
  await assert.rejects(
    () => api.makeSetRecipientLocation(d)({ shipmentId: sid, location: null }, ctx(OWNER)),
    (e) => e.details.reason === 'recipient_location_locked',
  );
  // Yetkazilgach kontakt yopiladi (mavjud qoida) — pin ham.
  await api.makeConfirmDelivery(d)({ legId, deliveryCode: sec.deliveryCode, photoUrls: PHOTO }, ctx(K1));
  assert.strictEqual(db.dump('demand_matches')[`${legId}_${K1}`].contactUnlocked, null);
});

ok('nuqtasiz jo\'natmada 2-pog\'ona avvalgidek (destination koordinatasi, dropoffSource yo\'q)', async () => {
  const db = fresh();
  const d = deps(db);
  const r = await api.makeCreateLogisticsOrder(d)(orderPayload(), ctx(OWNER));
  const sid = r.shipmentIds[0];
  const legId = legOf(db, sid)[0];
  await fund(db, sid);
  await api.makeAcceptLeg(d)({ legId }, ctx(K1));
  const sec = await api.makeGetShipmentSecrets(d)({ shipmentId: sid }, ctx(OWNER));
  await api.makeScanHandover(d)({ legId, code: sec.handoverCode, photoUrls: PHOTO }, ctx(K1));
  const c = db.dump('demand_matches')[`${legId}_${K1}`].contactUnlocked;
  assert.strictEqual(c.dropoffLat, 41.85);
  assert.strictEqual(c.dropoffSource, undefined);
});

ok('getRecipientLocation: egasi, admin — ha; begona — yo\'q; nuqta yo\'q → set:false', async () => {
  const db = fresh();
  const d = deps(db);
  const r = await api.makeCreateLogisticsOrder(d)(withPin(), ctx(OWNER));
  const sid = r.shipmentIds[0];
  const get = api.makeGetRecipientLocation(d);
  const own = await get({ shipmentId: sid }, ctx(OWNER));
  assert.deepStrictEqual(
    { set: own.set, lat: own.lat, lng: own.lng, source: own.source, accuracyM: own.accuracyM },
    { set: true, lat: 41.856123, lng: 60.391235, source: 'map_pin', accuracyM: 8 },
  );
  assert.strictEqual(typeof own.updatedAt, 'string');
  assert.strictEqual((await get({ shipmentId: sid }, ctx(ADMIN))).set, true);
  await assert.rejects(() => get({ shipmentId: sid }, ctx(STRANGER)), (e) => e.code === 'permission-denied');
  await assert.rejects(() => get({ shipmentId: sid }, {}), (e) => e.code === 'unauthenticated');
  await assert.rejects(() => get({ shipmentId: 'nope' }, ctx(OWNER)), (e) => e.code === 'not-found');
  const r2 = await api.makeCreateLogisticsOrder(d)(orderPayload({ clientRequestId: 'req-nopin-0002' }), ctx(OWNER));
  assert.deepStrictEqual(await get({ shipmentId: r2.shipmentIds[0] }, ctx(OWNER)), { set: false });
});

ok('setRecipientLocation: qo\'shish, o\'zgartirish (tarix), idempotent, o\'chirish; begona rad', async () => {
  const db = fresh();
  const d = deps(db);
  const r = await api.makeCreateLogisticsOrder(d)(orderPayload({
    parcels: [
      { actualWeightG: 800, lengthCm: 20, widthCm: 15, heightCm: 10, declaredValue: 150000 },
      { actualWeightG: 900, lengthCm: 20, widthCm: 15, heightCm: 10, declaredValue: 150000 },
    ],
  }), ctx(OWNER));
  const set = api.makeSetRecipientLocation(d);
  await assert.rejects(() => set({ orderId: r.orderId }, ctx(OWNER)), (e) => e.details.reason === 'recipient_location_invalid');
  await assert.rejects(() => set({ orderId: r.orderId, location: { lat: 0, lng: 0 } }, ctx(OWNER)),
    (e) => e.details.reason === 'recipient_location_outside');
  await assert.rejects(() => set({ orderId: r.orderId, location: PIN }, ctx(STRANGER)), (e) => e.code === 'permission-denied');
  await assert.rejects(() => set({ shipmentId: r.shipmentIds[0], location: PIN }, ctx(K1)), (e) => e.code === 'permission-denied');

  const a = await set({ orderId: r.orderId, location: PIN }, ctx(OWNER));
  assert.deepStrictEqual([a.set, a.changed], [true, 2], 'buyurtmaning ikkala jo\'natmasi');
  for (const sid of r.shipmentIds) {
    assert.strictEqual(locOf(db, sid).lat, 41.856123);
    assert.strictEqual(db.dump('shipments')[sid].recipientLocationMeta.set, true);
  }
  const same = await set({ orderId: r.orderId, location: PIN }, ctx(OWNER));
  assert.strictEqual(same.unchanged, true, 'o\'sha nuqta — yozuvsiz');
  assert.strictEqual(locOf(db, r.shipmentIds[0]).revision, 1);

  await set({ shipmentId: r.shipmentIds[0], location: { lat: 41.7, lng: 60.5 } }, ctx(OWNER));
  const moved = locOf(db, r.shipmentIds[0]);
  assert.strictEqual(moved.lat, 41.7);
  assert.strictEqual(moved.revision, 2);
  assert.strictEqual(moved.history.length, 1);
  assert.strictEqual(moved.history[0].lat, 41.856123, 'oldingi qiymat tarixda');

  const cl = await set({ shipmentId: r.shipmentIds[0], location: null }, ctx(OWNER));
  assert.strictEqual(cl.set, false);
  const cleared = locOf(db, r.shipmentIds[0]);
  assert.strictEqual(cleared.lat, null);
  assert.strictEqual(cleared.history[0].lat, 41.7);
  assert.strictEqual(db.dump('shipments')[r.shipmentIds[0]].recipientLocationMeta.set, false);
  assert.deepStrictEqual(await api.makeGetRecipientLocation(d)({ shipmentId: r.shipmentIds[0] }, ctx(OWNER)), { set: false });
  // Ikkinchi jo'natma tegilmagan.
  assert.strictEqual(locOf(db, r.shipmentIds[1]).lat, 41.856123);
});

ok('setRecipientLocation: bekor qilingan jo\'natma — locked; bog\'langan qabul qiluvchi — faqat O\'QIYDI (ega 2026-11-29)', async () => {
  const db = fresh();
  const d = deps(db);
  const r = await api.makeCreateLogisticsOrder(d)(withPin(), ctx(OWNER));
  const sid = r.shipmentIds[0];
  // Bog'langan qabul qiluvchi — ikkala shakl: Ulgurji `recipientId` va oddiy posilka `private/recipient_link`.
  await db.collection('shipments').doc(sid).update({ recipientId: F1 });
  // «почта жўнатувчининг ўзи қўяди» — qabul qiluvchi o'zgartira olmaydi.
  await assert.rejects(
    () => api.makeSetRecipientLocation(d)({ shipmentId: sid, location: { lat: 41.71, lng: 60.51 } }, ctx(F1)),
    (e) => e.code === 'permission-denied',
  );
  assert.strictEqual(locOf(db, sid).lat, 41.856123, 'nuqta o\'zgarmagan');
  assert.strictEqual((await api.makeGetRecipientLocation(d)({ shipmentId: sid }, ctx(F1))).lat, 41.856123);
  // Qabul qiluvchi buyurtma bo'yicha (orderId) ishlay olmaydi — u jo'natuvchiniki.
  await assert.rejects(() => api.makeSetRecipientLocation(d)({ orderId: r.orderId, location: PIN }, ctx(F1)),
    (e) => e.code === 'permission-denied');
  await api.makeCancelLogisticsOrder(d)({ orderId: r.orderId }, ctx(OWNER));
  await assert.rejects(() => api.makeSetRecipientLocation(d)({ shipmentId: sid, location: PIN }, ctx(OWNER)),
    (e) => e.details.reason === 'recipient_location_locked');
});

(async () => {
  for (const t of tests) {
    try {
      await t.fn();
      passed += 1;
      console.log(`  ok  ${t.name}`);
    } catch (e) {
      console.error(`FAIL  ${t.name}\n${e.stack}`);
      process.exitCode = 1;
    }
  }
  console.log(`\n${passed} test o'tdi.`);
})();
