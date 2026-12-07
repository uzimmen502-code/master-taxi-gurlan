/**
 * СМ каталоги «ўзгариш белгиси» (эга 2026-12-07, вариант A) — firestore.rules: settings/sm_catalog_version
 * тизимга кирган фойдаланувчи ўқийди; ҳеч ким (админ ҳам) ёзмайди/ўчирмайди — фақат сервер.
 *
 *   firebase emulators:exec --only firestore --project demo-sm-catalog-version-rules "node test/sm_catalog_version_rules.test.js"
 */
'use strict';
const path = require('path');
const fs = require('fs');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');

const RULES_PATH = process.env.RULES_PATH || path.join(__dirname, '..', '..', 'firestore.rules');
const [HOST, PORT] = (process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8080').split(':');
const USER = '998901000001';
const ADMIN = '998909990001';
const SUPER = '998909990002';
const DOC = 'settings/sm_catalog_version';

async function main() {
  const testEnv = await initializeTestEnvironment({
    projectId: 'demo-sm-catalog-version-rules',
    firestore: { rules: fs.readFileSync(RULES_PATH, 'utf8'), host: HOST, port: Number(PORT) },
  });
  console.log(`rules: ${RULES_PATH}`);
  const results = [];
  const check = async (n, fn) => {
    try { await fn(); results.push(true); console.log(`PASS - ${n}`); } catch (e) { results.push(false); console.log(`FAIL - ${n} :: ${e.message}`); }
  };
  const ctx = (phone) => testEnv.authenticatedContext(`uid_${phone}`, { phone_number: `+${phone}` }).firestore();
  const anon = () => testEnv.unauthenticatedContext().firestore();

  await testEnv.clearFirestore();
  await testEnv.withSecurityRulesDisabled(async (c) => {
    const db = c.firestore();
    await db.doc(`users/${USER}`).set({ role: 'user' });
    await db.doc(`users/${ADMIN}`).set({ role: 'admin' });
    await db.doc(`users/${SUPER}`).set({ role: 'superadmin' });
    await db.doc(DOC).set({ version: 1765000000000, reason: 'offer' });
    await db.doc('settings/app').set({ platformDeliveryFeePercent: 2 });
  });

  await check('RV1 мусбат: тизимга кирган фойдаланувчи (ва админ) белгини ўқийди', async () => {
    await assertSucceeds(ctx(USER).doc(DOC).get());
    await assertSucceeds(ctx(ADMIN).doc(DOC).get());
  });

  await check('RV2 манфий: кирмаган (аноним) — ўқий олмайди; бошқа оммавий settings ҳужжати аввалгидек очиқ (регрессия йўқ)', async () => {
    await assertFails(anon().doc(DOC).get());
    await assertSucceeds(anon().doc('settings/app').get());
  });

  await check('RV3 манфий: фойдаланувчи белгини ёза/ошира/яратмайди/ўчирмайди', async () => {
    const db = ctx(USER);
    await assertFails(db.doc(DOC).update({ version: 1765000000001 }));
    await assertFails(db.doc(DOC).set({ version: 1 }));
    await assertFails(db.doc(DOC).delete());
  });

  await check('RV4 манфий (чегара): админ ва superadmin ҳам тўғридан-тўғри ёзмайди — фақат сервер (Admin SDK)', async () => {
    for (const p of [ADMIN, SUPER]) {
      await assertFails(ctx(p).doc(DOC).update({ version: 1 }));
      await assertFails(ctx(p).doc(DOC).set({ version: 2 }));
      await assertFails(ctx(p).doc(DOC).delete());
    }
    await assertSucceeds(ctx(ADMIN).doc('settings/app').update({ someAdminFlag: true }), 'бошқа созламалар — аввалгидек');
  });

  await testEnv.cleanup();
  const ok = results.filter(Boolean).length;
  console.log(`\n${ok} passed, ${results.length - ok} failed`);
  process.exit(ok === results.length ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
