/**
 * «AVA устамаси» (эга 2026-12-07) — firestore.rules: settings/sm_markup (клиент на ўқийди, на ёзади — админ ҳам фақат CF),
 * platform_products.smBuyerPrice (клиент ёзмайди), orders/{id}/private/sm_markup (фақат админ ўқийди).
 *
 *   firebase emulators:exec --only firestore --project demo-sm-markup-rules "node test/sm_markup_rules.test.js"
 */
'use strict';
const path = require('path');
const fs = require('fs');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');

const RULES_PATH = process.env.RULES_PATH || path.join(__dirname, '..', '..', 'firestore.rules');
const [HOST, PORT] = (process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:15780').split(':');
const BUYER = '998901000001';
const PARTNER = '998913000002';
const ADMIN = '998909990001';

async function main() {
  const testEnv = await initializeTestEnvironment({
    projectId: 'demo-sm-markup-rules',
    firestore: { rules: fs.readFileSync(RULES_PATH, 'utf8'), host: HOST, port: Number(PORT) },
  });
  const results = [];
  const check = async (n, fn) => {
    try { await fn(); results.push(true); console.log(`PASS - ${n}`); } catch (e) { results.push(false); console.log(`FAIL - ${n} :: ${e.message}`); }
  };
  const ctx = (phone) => testEnv.authenticatedContext(`uid_${phone}`, { phone_number: `+${phone}` }).firestore();

  await testEnv.clearFirestore();
  await testEnv.withSecurityRulesDisabled(async (c) => {
    const db = c.firestore();
    await db.doc(`users/${ADMIN}`).set({ role: 'admin' });
    for (const p of [BUYER, PARTNER]) await db.doc(`users/${p}`).set({ role: 'user' });
    await db.doc('settings/sm_markup').set({ version: 1, groups: { potato: 1500 }, products: {}, categories: {} });
    await db.doc('platform_products/ps_k_1').set({ smGroupId: 'potato', price: 10050, smBuyerPrice: 11600, smPartnerKey: 'k' });
    await db.doc('orders/o1').set({ type: 'platform', subtype: 'supermarket', userPhone: BUYER, status: 'new' });
    await db.doc('orders/o1/private/sm_markup').set({ markupVersion: 1, lines: [{ productId: 'ps_k_1', markupBps: 1500 }] });
  });

  await check('R1 settings/sm_markup: харидор, ҳамкор, АДМИН — ўқий олмайди (фақат CF adminGetSmMarkup)', async () => {
    for (const p of [BUYER, PARTNER, ADMIN]) await assertFails(ctx(p).doc('settings/sm_markup').get());
    await assertFails(testEnv.unauthenticatedContext().firestore().doc('settings/sm_markup').get());
  });
  await check('R2 settings/sm_markup: ҳеч ким тўғридан-тўғри ёзмайди (админ ҳам)', async () => {
    for (const p of [BUYER, ADMIN]) await assertFails(ctx(p).doc('settings/sm_markup').set({ version: 2, groups: { potato: 0 } }));
  });
  await check('R3 таклиф: ўқиш очиқ (харидор нархи кўрсатилади); smBuyerPrice — админ клиенти ҳам ёзмайди/яратмайди', async () => {
    await assertSucceeds(ctx(BUYER).doc('platform_products/ps_k_1').get());
    await assertFails(ctx(ADMIN).doc('platform_products/ps_k_1').update({ smBuyerPrice: 10050 }));
    await assertFails(ctx(ADMIN).doc('platform_products/new_x').set({ name: 'x', price: 100, smBuyerPrice: 100 }));
    await assertFails(ctx(BUYER).doc('platform_products/ps_k_1').update({ smBuyerPrice: 1 }));
  });
  await check('R4 orders/o1/private/sm_markup: харидор — рад, админ — ўқийди, ёзиш — ҳеч ким', async () => {
    await assertFails(ctx(BUYER).doc('orders/o1/private/sm_markup').get());
    await assertSucceeds(ctx(ADMIN).doc('orders/o1/private/sm_markup').get());
    await assertFails(ctx(ADMIN).doc('orders/o1/private/sm_markup').set({ lines: [] }));
  });

  await testEnv.cleanup();
  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}
main().catch((e) => { console.error(e); process.exit(1); });
