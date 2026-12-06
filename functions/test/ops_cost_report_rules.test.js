/**
 * «Харажатлар ҳисоботи» — Firestore rules (эга 2026-12-06): `ops_daily_reports`, `ops_budget_state`,
 * `ops_budget_events` ва меъёр конфиги `server_config/ops_cost_report` — клиентга ЁПИҚ (ҳатто
 * superadmin ва эга рақами ҳам тўғридан-тўғри ўқий/ёза олмайди; фақат CF ва `getOpsCostReport`).
 *
 *   firebase emulators:exec --only firestore --project demo-ops-cost-rules \
 *     "node functions/test/ops_cost_report_rules.test.js"
 */
'use strict';
const path = require('path');
const fs = require('fs');
const { initializeTestEnvironment, assertFails } = require('@firebase/rules-unit-testing');

const RULES_PATH = path.join(__dirname, '..', '..', 'firestore.rules');
const EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
const [HOST, PORT] = EMULATOR_HOST.split(':');

const SUPER = '998901110001';
const ADMIN = '998901110002';
const FINANCE = '998901110004';
const USER = '998901110005';
const OWNER = '998912778777';
const DOCS = [
  ['ops_daily_reports', '2026-12-05'],
  ['ops_budget_state', '2026-12_budget-1'],
  ['ops_budget_events', 'msg-1'],
  ['server_config', 'ops_cost_report'],
];

async function main() {
  const testEnv = await initializeTestEnvironment({
    projectId: 'demo-ops-cost-rules',
    firestore: { rules: fs.readFileSync(RULES_PATH, 'utf8'), host: HOST, port: Number(PORT) },
  });
  const results = [];
  async function check(name, fn) {
    try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
      results.push(false); console.log(`FAIL - ${name} :: ${e.message}`);
    }
  }
  await testEnv.clearFirestore();
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await db.collection('users').doc(SUPER).set({ role: 'superadmin' });
    await db.collection('users').doc(ADMIN).set({ role: 'admin' });
    await db.collection('users').doc(FINANCE).set({ role: 'finance' });
    await db.collection('users').doc(USER).set({ role: 'user' });
    await db.collection('users').doc(OWNER).set({ role: 'superadmin' });
    for (const [c, id] of DOCS) await db.collection(c).doc(id).set({ date: '2026-12-05', costMinor: 100 });
  });
  const as = (p) => testEnv.authenticatedContext(`uid_${p}`, { phone_number: `+${p}` }).firestore();
  const who = [['anon', testEnv.unauthenticatedContext().firestore()], ...[SUPER, ADMIN, FINANCE, USER, OWNER].map((p) => [p, as(p)])];

  await check('R1 ҳеч ким ўқий олмайди (get) — superadmin ва эга рақами ҳам', async () => {
    for (const [, db] of who) for (const [c, id] of DOCS) await assertFails(db.collection(c).doc(id).get());
  });
  await check('R2 рўйхат (list/query) ҳам ёпиқ', async () => {
    for (const [, db] of who) {
      for (const [c] of DOCS) await assertFails(db.collection(c).limit(5).get());
    }
  });
  await check('R3 ёзиш (create/update/delete) ёпиқ', async () => {
    for (const [, db] of who) {
      for (const [c, id] of DOCS) {
        await assertFails(db.collection(c).doc(`${id}_new`).set({ costMinor: 1 }));
        await assertFails(db.collection(c).doc(id).set({ costMinor: 999 }, { merge: true }));
        await assertFails(db.collection(c).doc(id).delete());
      }
    }
  });

  await testEnv.cleanup();
  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed}/${results.length} passed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
