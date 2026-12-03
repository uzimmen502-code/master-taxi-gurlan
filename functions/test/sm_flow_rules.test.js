/**
 * AVA Супермаркет (эга 2026-12-03) — firestore.rules: орders/{id}/private/sm_pickups (ҳамкор олиш нуқталари — харидор
 * кўрмасин, фақат шу буюртма фаол маршрутидаги курьер ва админ), private/sm_delivery (топшириш коди сири — фақат админ),
 * settings/sm_commission ва sm_partner_flow (илова ўқимайди, тўғридан-тўғри ёзилмайди).
 *
 *   firebase emulators:exec --only firestore --project demo-sm-flow-rules "node test/sm_flow_rules.test.js"
 */
'use strict';
const path = require('path');
const fs = require('fs');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');

const RULES_PATH = process.env.RULES_PATH || path.join(__dirname, '..', '..', 'firestore.rules');
const [HOST, PORT] = (process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8080').split(':');
const BUYER = '998901000001';
const COURIER = '998902000001';
const OTHER_COURIER = '998902000002';
const ADMIN = '998909990001';

async function main() {
  const testEnv = await initializeTestEnvironment({
    projectId: 'demo-sm-flow-rules',
    firestore: { rules: fs.readFileSync(RULES_PATH, 'utf8'), host: HOST, port: Number(PORT) },
  });
  console.log(`rules: ${RULES_PATH}`);
  const results = [];
  const check = async (n, fn) => {
    try { await fn(); results.push(true); console.log(`PASS - ${n}`); } catch (e) { results.push(false); console.log(`FAIL - ${n} :: ${e.message}`); }
  };
  const ctx = (phone) => testEnv.authenticatedContext(`uid_${phone}`, { phone_number: `+${phone}` }).firestore();

  await testEnv.clearFirestore();
  await testEnv.withSecurityRulesDisabled(async (c) => {
    const db = c.firestore();
    await db.doc(`users/${ADMIN}`).set({ role: 'admin' });
    for (const p of [BUYER, COURIER, OTHER_COURIER]) await db.doc(`users/${p}`).set({ role: 'user' });
    await db.doc('orders/o1').set({ type: 'platform', subtype: 'supermarket', userPhone: BUYER, status: 'in_delivery', courierId: COURIER, deliveryRouteId: 'r1' });
    await db.doc('delivery_routes/r1').set({ courierId: COURIER, status: 'active', orders: ['o1'] });
    await db.doc('orders/o1/private/sm_pickups').set({ pickups: [{ label: 'Ферма', address: 'Навбаҳор', lat: 41.8, lng: 60.3 }] });
    await db.doc('orders/o1/private/sm_delivery').set({ secret: 'x'.repeat(32), fails: 0 });
    await db.doc('orders/o2').set({ type: 'platform', subtype: 'supermarket', userPhone: BUYER, status: 'ready' });
    await db.doc('orders/o2/private/sm_pickups').set({ pickups: [] });
    await db.doc('settings/sm_commission').set({ defaultBps: 500, partners: { 998913000001: 300 } });
    await db.doc('settings/sm_partner_flow').set({ autoReady: true });
  });

  await check('RL1 олиш нуқталари: харидор — йўқ; шу буюртма фаол маршрутидаги курьер — ҳа; бошқа курьер — йўқ; админ — ҳа', async () => {
    await assertFails(ctx(BUYER).doc('orders/o1/private/sm_pickups').get());
    await assertSucceeds(ctx(COURIER).doc('orders/o1/private/sm_pickups').get());
    await assertFails(ctx(OTHER_COURIER).doc('orders/o1/private/sm_pickups').get());
    await assertSucceeds(ctx(ADMIN).doc('orders/o1/private/sm_pickups').get());
    await assertFails(ctx(COURIER).doc('orders/o2/private/sm_pickups').get(), 'маршрутсиз буюртма');
    await assertFails(ctx(COURIER).doc('orders/o1/private/sm_pickups').set({ pickups: [] }), 'ёзиш — фақат CF');
  });

  await check('RL2 топшириш коди сири: харидор ҳам, курьер ҳам ўқимайди; админ — ҳа', async () => {
    await assertFails(ctx(BUYER).doc('orders/o1/private/sm_delivery').get());
    await assertFails(ctx(COURIER).doc('orders/o1/private/sm_delivery').get());
    await assertSucceeds(ctx(ADMIN).doc('orders/o1/private/sm_delivery').get());
  });

  await check('RL3 ставкалар ва ҳамкор оқими созламаси: фойдаланувчи ўқимайди; админ ҳам тўғридан-тўғри ёзмайди (фақат CF)', async () => {
    await assertFails(ctx(BUYER).doc('settings/sm_commission').get());
    await assertFails(ctx(BUYER).doc('settings/sm_partner_flow').get());
    await assertFails(ctx(ADMIN).doc('settings/sm_commission').set({ defaultBps: 0 }));
    await assertFails(ctx(ADMIN).doc('settings/sm_partner_flow').set({ autoReady: false }));
    await assertSucceeds(ctx(BUYER).doc('settings/app').get().catch(() => { throw new Error('settings/app ўқилиши керак'); }));
  });

  await check('RL4 харидор ўз буюртмасини ўқийди (жонли кузатиш учун get ўзгармаган)', async () => {
    await assertSucceeds(ctx(BUYER).doc('orders/o1').get());
  });

  await testEnv.cleanup();
  const failed = results.filter((x) => !x).length;
  console.log(`\nsm_flow_rules: ${results.length - failed}/${results.length} passed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
