/**
 * Posilka kuzatuvi, bog'lash, eslatma, jo'natuvchi nuqtasi, kuryerga oldindan marshrut
 * (ega 2026-11-29) — HAQIQIY Firestore (Emulator, Admin SDK).
 *
 *   npm --prefix functions_demand run test:parcel-track-tx
 *
 * Qulflanadi (fake'da ko'rinmaydigan qismlar: haqiqiy so'rov `recipient.phone ==` +
 * `orderBy(createdAt)`, haqiqiy tranzaksiya, `Timestamp`):
 *   - buyurtma (ro'yxatdan o'tgan) → `private/recipient_link`, shipment'da telefon yo'q; eslatma;
 *   - LAZY bog'lash so'rov orqali, yangisi birinchi, takrorsiz;
 *   - to'lov → qabul qiluvchi xabari bir marta (trigger takrori);
 *   - jo'natuvchi + qabul qiluvchi nuqtasi → LEG-1 kuryeri olishda FROM→TO (haqiqiy tranzaksiya);
 *   - olgach: qabul qiluvchi kuryer joyini ko'radi (presence `Timestamp`); telefon faqat `legs[].phone`
 *     (LEG kuryeri, ega 2026-12-17), jo'natuvchi telefoni yo'q;
 *   - poyga: setRecipientLocation ‖ scanHandover — kuryerdagi marshrut saqlangan nuqta bilan bir xil.
 */
'use strict';
const assert = require('assert');
const admin = require('firebase-admin');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-parcel-track-tx';
admin.initializeApp({ projectId: process.env.GCLOUD_PROJECT });
const db = admin.firestore();

const api = require('../api/logistics');
const config = require('../core/config');
const tariffCore = require('../core/tariff');
const {
  OWNER, K1, NOW, ctx, seed, orderPayload, deps, fund, PHOTO,
} = require('./helpers/logistics_harness');
const { resetEmulator, retryOnEmulatorClosedTx } = require('./helpers/emulator_hooks');

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push({ name, pass: true }); console.log(`PASS - ${name}`); } catch (e) {
    results.push({ name, pass: false }); console.log(`FAIL - ${name} :: ${e.stack || e.message}`);
  }
};

const RCPT = '998905556677';
const R_PIN = { lat: 41.856, lng: 60.391 };
const S_PIN = { lat: 41.841, lng: 60.385 };
const settle = (p) => p.then((v) => ({ ok: true, v }), (e) => ({ ok: false, e }));
const docData = async (p) => { const s = await db.doc(p).get(); return s.exists ? s.data() : undefined; };
const at = (ms) => new Date(NOW.getTime() + ms);

async function reset(extra) {
  config.clearCache(); tariffCore.clearCache();
  await resetEmulator(db, seed(extra));
}

(async () => {
  await check('ro\'yxatdan o\'tgan qabul qiluvchi: link yopiq qatlamda, shipment\'da telefon yo\'q; jo\'natuvchi eslatmasi', async () => {
    await reset({ [`users/${RCPT}`]: { name: 'Olim' } });
    const r = await api.makeCreateLogisticsOrder(deps(db))(orderPayload({ clientRequestId: 'req-ptrack-0001' }), ctx(OWNER));
    const sid = r.shipmentIds[0];
    const link = await docData(`shipments/${sid}/private/recipient_link`);
    assert.deepStrictEqual([link.recipientId, link.via], [RCPT, 'order']);
    const ship = await docData(`shipments/${sid}`);
    assert.ok(!JSON.stringify(ship).includes(RCPT));
    assert.strictEqual(r.recipientRegistered, undefined);
    const hint = await docData(`admin_news/parcelTrackHint_${r.orderId}`);
    assert.strictEqual(hint.targetUserId, OWNER);
    assert.ok(hint.i18n.ru.body.includes('Если получатель зарегистрирован'));
  });

  await check('LAZY bog\'lash: haqiqiy so\'rov (recipient.phone + createdAt desc), yangisi birinchi, takrorsiz', async () => {
    await reset();
    const create = (id, now) => api.makeCreateLogisticsOrder(deps(db, now))(orderPayload({ clientRequestId: id }), ctx(OWNER));
    const a = await create('req-ptrack-lazy-01', at(0));
    const b = await create('req-ptrack-lazy-02', at(60000));
    const out = await api.makeListIncomingParcels(deps(db, at(120000)))({}, ctx(RCPT));
    assert.deepStrictEqual(out.parcels.map((p) => p.shipmentId), [b.shipmentIds[0], a.shipmentIds[0]], 'yangisi birinchi');
    for (const sid of [a.shipmentIds[0], b.shipmentIds[0]]) {
      const l = await docData(`shipments/${sid}/private/recipient_link`);
      assert.deepStrictEqual([l.recipientId, l.via], [RCPT, 'lazy']);
    }
    const t0 = (await docData(`shipments/${a.shipmentIds[0]}/private/recipient_link`)).linkedAt.toMillis();
    await api.makeListIncomingParcels(deps(db, at(999999)))({}, ctx(RCPT));
    assert.strictEqual((await docData(`shipments/${a.shipmentIds[0]}/private/recipient_link`)).linkedAt.toMillis(), t0);
    assert.ok(!JSON.stringify(out).includes(OWNER));
  });

  await check('to\'lov → qabul qiluvchi xabari bir marta; LEG-1 kuryeri olishda FROM→TO; olgach kuryer joyi', async () => {
    await reset({ [`users/${RCPT}`]: { name: 'Olim' } });
    const d = deps(db);
    const r = await api.makeCreateLogisticsOrder(d)(orderPayload({
      clientRequestId: 'req-ptrack-flow-01',
      senderLocation: S_PIN,
      recipient: { name: 'Olim aka', phone: '+998905556677', location: R_PIN },
    }), ctx(OWNER));
    const sid = r.shipmentIds[0];
    await fund(db, sid);
    const newsId = `admin_news/parcelIncoming_${r.orderId}_${RCPT}`;
    const n1 = await docData(newsId);
    assert.strictEqual(n1.targetUserId, RCPT);
    const ship = await docData(`shipments/${sid}`);
    await api.makeOnShipmentFunded(deps(db, at(5000)))({ paymentStatus: 'pending' }, ship, sid);
    assert.strictEqual((await docData(newsId)).createdAt.toMillis(), n1.createdAt.toMillis(), 'takror yozilmadi');

    const legId = ship.legIds[0];
    await retryOnEmulatorClosedTx(() => api.makeAcceptLeg(d)({ legId }, ctx(K1)));
    const c = (await docData(`demand_matches/${legId}_${K1}`)).contactUnlocked;
    assert.deepStrictEqual(c.route, { from: { lat: 41.841, lng: 60.385 }, to: { lat: 41.856, lng: 60.391 }, source: 'map_pin' });
    assert.deepStrictEqual([c.pickupLat, c.pickupLng], [41.841, 60.385]);
    assert.strictEqual(c.recipientPhone, undefined);

    await db.doc(`provider_presence/${K1}`).set({
      providerId: K1, isOnline: true, lat: 41.85, lng: 60.39, updatedAt: admin.firestore.Timestamp.fromDate(at(-60000)),
    });
    const sec = await api.makeGetShipmentSecrets(d)({ shipmentId: sid }, ctx(OWNER));
    await retryOnEmulatorClosedTx(() => api.makeScanHandover(d)({ legId, code: sec.handoverCode, photoUrls: PHOTO }, ctx(K1)));
    const one = await api.makeListIncomingParcels(d)({ shipmentId: sid }, ctx(RCPT));
    assert.strictEqual(one.parcels[0].inDelivery, true);
    assert.deepStrictEqual([one.parcels[0].courier.lat, one.parcels[0].courier.lng], [41.85, 60.39]);
    // Эга 2026-12-17: битта посилка режимида `legs[].phone` — LEG курьерининг телефони (боғланган қабул
    // қилувчига); бошқа ҳеч қаерда курьер ёки жўнатувчи рақами йўқ.
    assert.deepStrictEqual(one.parcels[0].legs.map((l) => l.phone), [K1]);
    const { legs: _legs, ...rest } = one.parcels[0];
    assert.ok(!JSON.stringify(rest).includes(K1) && !JSON.stringify(one).includes(OWNER));
    const pins = await api.makeGetShipmentPins(d)({ shipmentId: sid }, ctx(RCPT));
    assert.deepStrictEqual(pins, { sender: null, recipient: { lat: 41.856, lng: 60.391 } });
  });

  await check('poyga: setRecipientLocation ‖ acceptLeg (LEG-1) — kuryerdagi route.to = saqlangan nuqta (5 raund)', async () => {
    await reset();
    for (let round = 0; round < 5; round += 1) {
      const d = deps(db);
      const r = await api.makeCreateLogisticsOrder(d)(orderPayload({
        clientRequestId: `req-ptrack-race-${String(round).padStart(4, '0')}`,
        senderLocation: S_PIN,
        recipient: { name: 'Olim aka', phone: '+998905556677', location: R_PIN },
      }), ctx(OWNER));
      const sid = r.shipmentIds[0];
      await fund(db, sid);
      const legId = (await docData(`shipments/${sid}`)).legIds[0];
      const NEW = { lat: [41.7, 41.71, 41.72, 41.73, 41.74][round], lng: 60.5 };
      const [setR, accR] = await Promise.all([
        settle(retryOnEmulatorClosedTx(() => api.makeSetRecipientLocation(d)({ orderId: r.orderId, location: NEW }, ctx(OWNER)))),
        settle(retryOnEmulatorClosedTx(() => api.makeAcceptLeg(d)({ legId }, ctx(K1)))),
      ]);
      assert.ok(setR.ok, `set: ${setR.e && setR.e.message}`);
      assert.ok(accR.ok, `accept: ${accR.e && accR.e.message}`);
      const stored = await docData(`shipments/${sid}/private/recipient_location`);
      const c = (await docData(`demand_matches/${legId}_${K1}`)).contactUnlocked;
      assert.strictEqual(stored.lat, NEW.lat);
      assert.strictEqual(c.route.to.lat, stored.lat, 'kuryer eskirgan nuqtani ko\'rmaydi');
    }
  });

  const failed = results.filter((r) => !r.pass).length;
  console.log(`\n${results.length - failed}/${results.length} o'tdi`);
  process.exit(failed ? 1 : 0);
})();
