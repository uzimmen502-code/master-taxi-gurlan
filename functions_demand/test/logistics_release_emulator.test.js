/**
 * «Қайта топшираман» (`releaseLogisticsLeg`, эга 2026-12-17) — ҲАҚИҚИЙ Firestore транзакцияси билан
 * (Emulator, Admin SDK).
 *
 *   npm --prefix functions_demand run test:release-tx
 *
 * Қулфланади:
 *   - қайтаргандан кейин икки янги курьер параллел олади — АЙНАН битта ғолиб;
 *   - ўша курьер икки марта параллел қайтаради — битта ёзув (бири idempotent), битта аудит, хабар такрорсиз;
 *   - қайтариш ‖ ўша курьернинг посилкани олиши — фақат биттаси ўтади, ҳолат изчил;
 *   - қулфланган занжир: қайтариш ‖ янги курьер олиши — эски курьер ҳеч қачон қолмайди, олинса занжир тўлиқ;
 *   - админ ‖ админ ва админ ‖ курьер қайтариши — битта қайта очиш, «курьер алмашмоқда» бир мартадан.
 */
'use strict';
const assert = require('assert');
const admin = require('firebase-admin');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-release-tx';
admin.initializeApp({ projectId: process.env.GCLOUD_PROJECT });
const db = admin.firestore();

const api = require('../api/logistics');
const config = require('../core/config');
const tariffCore = require('../core/tariff');
const {
  OWNER, K1, F1, ctx, seed, orderPayload, deps, fund, PHOTO,
} = require('./helpers/logistics_harness');
const { resetEmulator, retryOnEmulatorClosedTx, installEmulatorClosedTxRetry } = require('./helpers/emulator_hooks');

installEmulatorClosedTxRetry();

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push({ name, pass: true }); console.log(`PASS - ${name}`); } catch (e) {
    results.push({ name, pass: false }); console.log(`FAIL - ${name} :: ${e.stack || e.message}`);
  }
};
// Параллел чақирувларда ҳам console АСЛ ҳолига қайтадиган мавжуд ёрдамчи.
const { quiet: quietRun } = require('./helpers/wholesale_flow');

const RCPT = '998905556677';
const K3 = '998906660303';
const K4 = '998906660404';
const courierCap = (uid) => ({
  identity: { accountId: `acc${uid}`, primaryUid: uid },
  courier: { active: true, regionIds: ['xorazm'], districtIds: ['gurlan'], acceptsParcels: true, scopes: ['district', 'region'] },
  status: { courier: 'approved' },
  review: { courierScopes: { region: { status: 'approved' } } },
});
const CHAIN_CFG = {
  enabled: true,
  matchingEnabled: true,
  pushEnabled: false,
  logistics: {
    stage: 'public',
    chainMode: 'assemble_all',
    chainAssemblyHours: 48,
    transferPoints: { regions: { toshkent_shahri: { districtId: 'yunusobod', addressText: 'Yunusobod bekat' } } },
  },
};

async function reset(extra = {}) {
  config.clearCache(); tariffCore.clearCache();
  await resetEmulator(db, seed({
    [`users/${RCPT}`]: { name: 'Olim' },
    [`users/${K3}`]: { accountId: `acc${K3}` },
    [`users/${K4}`]: { accountId: `acc${K4}` },
    [`provider_capabilities/acc${K3}`]: courierCap(K3),
    [`provider_capabilities/acc${K4}`]: courierCap(K4),
    ...extra,
  }));
}
const leg = async (id) => (await db.collection('demands').doc(id).get()).data();
const ship = async (id) => (await db.collection('shipments').doc(id).get()).data();
const settle = (p) => p.then((v) => ({ ok: true, v }), (e) => ({ ok: false, e }));
const accept = (legId, p) => retryOnEmulatorClosedTx(() => quietRun(() => api.makeAcceptLeg(deps(db))({ legId }, ctx(p))));
const release = (legId, p) => retryOnEmulatorClosedTx(() => quietRun(() => api.makeReleaseLogisticsLeg(deps(db))({ legId }, ctx(p))));
const reasonOf = (r) => (((r.e || {}).details) || {}).reason;
async function countDocs(col, prefix) {
  const s = await db.collection(col).get();
  return s.docs.filter((d) => d.id.startsWith(prefix)).length;
}

let seq = 0;
async function oneLegAccepted() {
  seq += 1;
  const r = await quietRun(() => api.makeCreateLogisticsOrder(deps(db))(
    orderPayload({ clientRequestId: `req-release-tx-${String(seq).padStart(4, '0')}` }), ctx(OWNER),
  ));
  const shipmentId = r.shipmentIds[0];
  await quietRun(() => fund(db, shipmentId));
  const legId = (await ship(shipmentId)).legIds[0];
  await accept(legId, K1);
  return { shipmentId, legId };
}

(async () => {
  await check('қайтарилгач K3 ‖ K4 параллел олади — АЙНАН битта ғолиб (3 раунд)', async () => {
    await reset();
    for (let round = 0; round < 3; round += 1) {
      const { legId } = await oneLegAccepted();
      const rel = await release(legId, K1);
      assert.strictEqual(rel.idempotent, false);
      const [a, b] = await Promise.all([settle(accept(legId, K3)), settle(accept(legId, K4))]);
      assert.strictEqual([a, b].filter((x) => x.ok).length, 1, `g'oliblar: ${[a, b].map((x) => x.ok)} ${[a, b].map(reasonOf)}`);
      const winner = a.ok ? K3 : K4;
      const l = await leg(legId);
      assert.strictEqual(l.status, 'accepted');
      assert.strictEqual(l.assignment.providerId, winner);
    }
  });

  await check('ўша курьер икки марта параллел қайтаради — битта ёзув, битта аудит, хабар такрорсиз', async () => {
    await reset();
    const { shipmentId, legId } = await oneLegAccepted();
    const [a, b] = await Promise.all([settle(release(legId, K1)), settle(release(legId, K1))]);
    assert.ok(a.ok && b.ok, `${reasonOf(a)} ${reasonOf(b)} ${(a.e || b.e || {}).message}`);
    assert.deepStrictEqual([a.v.idempotent, b.v.idempotent].sort(), [false, true]);
    const l = await leg(legId);
    assert.deepStrictEqual([l.status, l.assignment.providerId, l.reopenCount], ['active', null, 1]);
    assert.strictEqual(await countDocs('logistics_audit', `leg_release_${legId}_`), 1);
    assert.strictEqual(await countDocs('admin_news', `parcelStep_${shipmentId}_${legId}_changing_`), 2, 'jo\'natuvchi + qabul qiluvchi, bir martadan');
  });

  await check('қайтариш ‖ ўша курьер посилкани олиши — фақат биттаси, ҳолат изчил (3 раунд)', async () => {
    await reset();
    for (let round = 0; round < 3; round += 1) {
      const { shipmentId, legId } = await oneLegAccepted();
      const sec = await quietRun(() => api.makeGetShipmentSecrets(deps(db))({ shipmentId }, ctx(OWNER)));
      const scan = () => retryOnEmulatorClosedTx(() => quietRun(() => api.makeScanHandover(deps(db))({
        legId, code: sec.handoverCode, photoUrls: PHOTO,
      }, ctx(K1))));
      const [rel, sc] = await Promise.all([settle(release(legId, K1)), settle(scan())]);
      assert.strictEqual([rel, sc].filter((x) => x.ok).length, 1, `natija: release=${rel.ok}/${reasonOf(rel)} scan=${sc.ok}/${reasonOf(sc)}`);
      const l = await leg(legId);
      const s = await ship(shipmentId);
      if (sc.ok) {
        assert.strictEqual(reasonOf(rel), 'leg_picked_up');
        assert.deepStrictEqual([l.status, l.assignment.providerId, s.status], ['in_progress', K1, 'in_transit']);
      } else {
        assert.ok(['not_assigned', 'leg_not_accepted'].includes(reasonOf(sc)), reasonOf(sc));
        assert.deepStrictEqual([l.status, l.assignment.providerId, s.status], ['active', null, 'ready']);
        assert.strictEqual(s.currentCustodian.kind, 'sender', 'posilka jo\'natuvchida qoldi');
      }
    }
  });

  await check('қулфланган занжир: K1 қайтариш ‖ K3 олиш — K1 ҳеч қачон қолмайди; олинса занжир тўлиқ (3 раунд)', async () => {
    await reset({ 'module_config/logistics_all': CHAIN_CFG, 'geo_districts/yunusobod': { regionId: 'toshkent_shahri' } });
    for (let round = 0; round < 3; round += 1) {
      seq += 1;
      const r = await quietRun(() => api.makeCreateLogisticsOrder(deps(db))(orderPayload({
        clientRequestId: `req-release-chain-${String(seq).padStart(4, '0')}`,
        destination: { regionId: 'toshkent_shahri', districtId: 'chilonzor', lat: 41.28, lng: 69.2, addressText: 'Chilonzor 9' },
        parcels: [{ actualWeightG: 5000, lengthCm: 50, widthCm: 40, heightCm: 40, declaredValue: 150000 }],
      }), ctx(OWNER)));
      const shipmentId = r.shipmentIds[0];
      await quietRun(() => fund(db, shipmentId));
      const { legIds } = await ship(shipmentId);
      await accept(legIds[1], F1);
      await accept(legIds[2], F1);
      await accept(legIds[0], K1);
      assert.strictEqual((await ship(shipmentId)).chain.state, 'locked');
      const [rel, acc] = await Promise.all([settle(release(legIds[0], K1)), settle(accept(legIds[0], K3))]);
      assert.ok(rel.ok, `release: ${reasonOf(rel)} ${(rel.e || {}).message}`);
      const l = await leg(legIds[0]);
      const s = await ship(shipmentId);
      assert.notStrictEqual(l.assignment.providerId, K1, 'qaytargan kuryer qolmaydi');
      assert.ok(!s.assignedProviderIds.includes(K1));
      assert.strictEqual(s.chain.state, 'locked');
      if (acc.ok) {
        assert.deepStrictEqual([l.status, l.assignment.providerId, s.chain.claimed], ['accepted', K3, 3]);
      } else {
        assert.deepStrictEqual([l.status, l.assignment.providerId, s.chain.claimed], ['active', null, 2]);
        const again = await accept(legIds[0], K3);
        assert.deepStrictEqual(again.chain, { state: 'locked', claimed: 3, legCount: 3 });
      }
    }
  });

  // Эга 2026-12-17: админ курьерни олиб ташлаганда ҳам «курьер алмашмоқда» — ҳодиса учун БИР марта.
  await check('қулфланган занжир: админ ‖ админ ва админ ‖ курьер «Қайта топшираман» — битта қайта очиш, «курьер алмашмоқда» жўнатувчи + қабул қилувчига бир мартадан (3 раунд)', async () => {
    await reset({ 'module_config/logistics_all': CHAIN_CFG, 'geo_districts/yunusobod': { regionId: 'toshkent_shahri' } });
    const adminReopen = (shipmentId, legId) => retryOnEmulatorClosedTx(() => quietRun(() => api.makeAdminReopenChainLeg(deps(db))(
      { shipmentId, legId, reason: 'kuryer kasal' }, ctx('998909990000'))));
    for (let round = 0; round < 3; round += 1) {
      seq += 1;
      const r = await quietRun(() => api.makeCreateLogisticsOrder(deps(db))(orderPayload({
        clientRequestId: `req-admin-reopen-${String(seq).padStart(4, '0')}`,
        destination: { regionId: 'toshkent_shahri', districtId: 'chilonzor', lat: 41.28, lng: 69.2, addressText: 'Chilonzor 9' },
        parcels: [{ actualWeightG: 5000, lengthCm: 50, widthCm: 40, heightCm: 40, declaredValue: 150000 }],
      }), ctx(OWNER)));
      const shipmentId = r.shipmentIds[0];
      await quietRun(() => fund(db, shipmentId));
      const { legIds } = await ship(shipmentId);
      await accept(legIds[1], F1);
      await accept(legIds[2], F1);
      await accept(legIds[0], K1);
      // round 0: админ ‖ админ; round 1–2: админ ‖ курьернинг ўзи.
      const second = round === 0 ? adminReopen(shipmentId, legIds[0]) : release(legIds[0], K1);
      const [a, b] = await Promise.all([settle(adminReopen(shipmentId, legIds[0])), settle(second)]);
      assert.ok(a.ok || b.ok, `${reasonOf(a)} ${reasonOf(b)}`);
      const l = await leg(legIds[0]);
      assert.deepStrictEqual([l.status, l.assignment.providerId, l.reopenCount], ['active', null, 1], 'bitta qayta ochish');
      const s = await ship(shipmentId);
      assert.deepStrictEqual([s.chain.state, s.chain.claimed], ['locked', 2]);
      const ch = (await db.collection('admin_news').get()).docs
        .filter((d) => d.id.startsWith(`parcelStep_${shipmentId}_${legIds[0]}_changing_`));
      assert.deepStrictEqual(ch.map((d) => d.data().targetUserId).sort(), [OWNER, RCPT].sort(), 'jo\'natuvchi + qabul qiluvchi, bir martadan');
      assert.ok(ch.every((d) => d.id.includes('_changing_r1_')));
    }
  });

  const failed = results.filter((r) => !r.pass).length;
  console.log(`\n${results.length - failed}/${results.length} o'tdi`);
  process.exit(failed ? 1 : 0);
})();
