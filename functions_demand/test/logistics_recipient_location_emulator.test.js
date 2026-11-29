/**
 * Qabul qiluvchi XARITA NUQTASI (ega 2026-11-29) — HAQIQIY Firestore tranzaksiyasi
 * bilan (Emulator, Admin SDK).
 *
 *   npm --prefix functions_demand run test:recipient-loc-tx
 *
 * Qulflanadi:
 *   - createLogisticsOrder nuqta bilan: koordinata FAQAT `shipments/{id}/private/recipient_location`,
 *     ochiq hujjatlarda (ORDER, shipment, LEG) yo'q; nuqtasiz — private hujjat yo'q;
 *   - poyga: `setRecipientLocation` ‖ oxirgi LEG `scanHandover` (5 raund) — yoki yangi nuqta
 *     saqlangan VA kuryer uni oldi, yoki o'zgartirish `recipient_location_locked` bilan rad
 *     VA kuryer eski nuqtani oldi. Hech qachon «saqlandi, lekin kuryerda eskisi» emas.
 */
'use strict';
const assert = require('assert');
const admin = require('firebase-admin');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-recipient-loc-tx';
admin.initializeApp({ projectId: process.env.GCLOUD_PROJECT });
const db = admin.firestore();

const api = require('../api/logistics');
const config = require('../core/config');
const tariffCore = require('../core/tariff');
const {
  OWNER, K1, ctx, seed, orderPayload, deps, fund, PHOTO,
} = require('./helpers/logistics_harness');
const { resetEmulator, retryOnEmulatorClosedTx } = require('./helpers/emulator_hooks');

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push({ name, pass: true }); console.log(`PASS - ${name}`); } catch (e) {
    results.push({ name, pass: false }); console.log(`FAIL - ${name} :: ${e.stack || e.message}`);
  }
};

const PIN = { lat: 41.856, lng: 60.391 };
const NEW_PIN = { lat: 41.7, lng: 60.5 };
const settle = (p) => p.then((v) => ({ ok: true, v }), (e) => ({ ok: false, e }));

async function reset() {
  config.clearCache(); tariffCore.clearCache();
  await resetEmulator(db, seed());
}
const docData = async (p) => { const s = await db.doc(p).get(); return s.exists ? s.data() : undefined; };

(async () => {
  await check('nuqta faqat private qatlamda; nuqtasiz buyurtmada private hujjat yo\'q', async () => {
    await reset();
    const create = api.makeCreateLogisticsOrder(deps(db));
    const r = await create(orderPayload({
      clientRequestId: 'req-rloc-tx-0001',
      recipient: { name: 'Olim aka', phone: '+998905556677', location: PIN },
    }), ctx(OWNER));
    const sid = r.shipmentIds[0];
    const loc = await docData(`shipments/${sid}/private/recipient_location`);
    assert.strictEqual(loc.lat, 41.856);
    assert.strictEqual(loc.source, 'map_pin');
    const ship = await docData(`shipments/${sid}`);
    assert.strictEqual(ship.recipientLocationMeta.set, true);
    const order = await docData(`logistics_orders/${r.orderId}`);
    const leg = await docData(`demands/${ship.legIds[0]}`);
    for (const [n, d] of [['shipment', ship], ['order', order], ['leg', leg]]) {
      assert.ok(!JSON.stringify(d).includes('41.856'), `${n} hujjatida nuqta yo'q`);
    }
    const r2 = await create(orderPayload({ clientRequestId: 'req-rloc-tx-0002' }), ctx(OWNER));
    assert.strictEqual(await docData(`shipments/${r2.shipmentIds[0]}/private/recipient_location`), undefined);
  });

  await check('poyga: setRecipientLocation ‖ scanHandover (oxirgi LEG) — natija izchil (5 raund)', async () => {
    await reset();
    for (let round = 0; round < 5; round += 1) {
      const d = deps(db);
      const r = await api.makeCreateLogisticsOrder(d)(orderPayload({
        clientRequestId: `req-rloc-race-${String(round).padStart(4, '0')}`,
        recipient: { name: 'Olim aka', phone: '+998905556677', location: PIN },
      }), ctx(OWNER));
      const sid = r.shipmentIds[0];
      await fund(db, sid);
      const legId = (await docData(`shipments/${sid}`)).legIds[0];
      await retryOnEmulatorClosedTx(() => api.makeAcceptLeg(d)({ legId }, ctx(K1)));
      const sec = await api.makeGetShipmentSecrets(d)({ shipmentId: sid }, ctx(OWNER));
      const [setR, scanR] = await Promise.all([
        settle(retryOnEmulatorClosedTx(() => api.makeSetRecipientLocation(d)({ orderId: r.orderId, location: NEW_PIN }, ctx(OWNER)))),
        settle(retryOnEmulatorClosedTx(() => api.makeScanHandover(d)({ legId, code: sec.handoverCode, photoUrls: PHOTO }, ctx(K1)))),
      ]);
      assert.ok(scanR.ok, `scan: ${scanR.e && scanR.e.message}`);
      const c = (await docData(`demand_matches/${legId}_${K1}`)).contactUnlocked;
      const stored = await docData(`shipments/${sid}/private/recipient_location`);
      if (setR.ok) {
        assert.strictEqual(stored.lat, NEW_PIN.lat, 'saqlangan = yangi');
        assert.strictEqual(c.dropoffLat, NEW_PIN.lat, 'kuryer yangi nuqtani oldi');
      } else {
        assert.strictEqual(setR.e.details.reason, 'recipient_location_locked', setR.e.message);
        assert.strictEqual(stored.lat, PIN.lat, 'saqlangan = eski');
        assert.strictEqual(c.dropoffLat, PIN.lat, 'kuryer eski nuqtani oldi');
      }
      assert.strictEqual(c.dropoffSource, 'map_pin');
      console.log(`  raund ${round}: ${setR.ok ? 'set birinchi' : 'scan birinchi (locked)'}`);
    }
  });

  const failed = results.filter((r) => !r.pass).length;
  console.log(`\n${results.length - failed}/${results.length} o'tdi`);
  process.exit(failed ? 1 : 0);
})();
