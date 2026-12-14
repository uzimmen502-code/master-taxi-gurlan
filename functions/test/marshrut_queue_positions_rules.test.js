/**
 * `queue_positions/{docId}` — marshrut навбатидаги ўрин (сервер ҳисоблайди, эга 2026-12-15).
 *
 * Жонли rules манбаи бу реподаги `firestore.rules` ЭМАС (эскирган) — patch
 * `rules-liked` worktree'га қўлланган нусхада ишга туширинг:
 *   $env:AVA_RULES_PATH="<patched>\firestore.rules"
 *   firebase emulators:exec --only firestore --project demo-w3marshrut \
 *     "node test/marshrut_queue_positions_rules.test.js"
 *
 *  R1 кирган фойдаланувчи `marshrut` ҳужжатини ўқийди (ҳайдовчи ўз ўрнини топади).
 *  R2 кирмаган — ўқий олмайди.
 *  R3 рўйхат (list) — ёпиқ.
 *  R4 клиент (ҳатто ҳайдовчи, ҳатто admin) ёза олмайди — фақат Admin SDK (CF).
 */
'use strict';
const path = require('path');
const fs = require('fs');
const {
  initializeTestEnvironment,
  assertSucceeds,
  assertFails,
} = require('@firebase/rules-unit-testing');

const RULES_PATH = process.env.AVA_RULES_PATH || path.join(__dirname, '..', '..', 'firestore.rules');
const EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8080';
const [HOST, PORT] = EMULATOR_HOST.split(':');

const ADMIN_PHONE = '998901112233';
const DRIVER = '998905556677';

async function main() {
  const testEnv = await initializeTestEnvironment({
    projectId: 'demo-w3marshrut-rules',
    firestore: { rules: fs.readFileSync(RULES_PATH, 'utf8'), host: HOST, port: Number(PORT) },
  });
  const results = [];
  const check = async (name, fn) => {
    try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
      results.push(false); console.log(`FAIL - ${name} :: ${e.message}`);
    }
  };

  await testEnv.clearFirestore();
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await db.collection('users').doc(ADMIN_PHONE).set({ role: 'admin' });
    await db.collection('queue_positions').doc('marshrut').set({ order: [DRIVER], count: 1 });
  });

  const driver = testEnv.authenticatedContext(`uid_${DRIVER}`, { phone_number: `+${DRIVER}` }).firestore();
  const adminDb = testEnv.authenticatedContext(`uid_${ADMIN_PHONE}`, { phone_number: `+${ADMIN_PHONE}` }).firestore();
  const anon = testEnv.unauthenticatedContext().firestore();
  const pos = (db) => db.collection('queue_positions').doc('marshrut');

  await check('R1 кирган ҳайдовчи `queue_positions/marshrut` ни ўқийди', () => assertSucceeds(pos(driver).get()));
  await check('R2 кирмаган ўқий олмайди', () => assertFails(pos(anon).get()));
  await check('R3 list ёпиқ', () => assertFails(driver.collection('queue_positions').get()));
  await check('R4a ҳайдовчи ўзини олдинга ёза олмайди', () =>
    assertFails(pos(driver).set({ order: [DRIVER, 'x'], count: 2 })));
  await check('R4b ҳайдовчи update қила олмайди', () => assertFails(pos(driver).update({ count: 0 })));
  await check('R4c admin клиенти ҳам ёза олмайди (фақат CF)', () => assertFails(pos(adminDb).set({ order: [] })));
  await check('R4d meta ҳужжатини ҳам ёзиб бўлмайди', () =>
    assertFails(driver.collection('queue_positions').doc('marshrut_meta').set({ basedOnReadTime: null })));
  await check('R4e ўчириб бўлмайди', () => assertFails(pos(driver).delete()));

  await testEnv.cleanup();
  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
