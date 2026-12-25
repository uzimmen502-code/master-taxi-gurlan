/**
 * Сийрак бозорлар учун сервер рўйхати (эга 2026-12-15 «қўш», 3-тўлқин) — `market_lists/{marketId}` Firestore rules.
 *
 * Фақат сервер ёзади (`buildMarketLists`, Admin SDK). Клиент: тизимга кирган фойдаланувчи ўқийди (битта ҳужжат),
 * кирмаган ўқимайди; ҳеч ким ёзмайди (админ ҳам).
 *
 *   firebase emulators:exec --only firestore --project demo-mlists \
 *     "node test/market_lists_rules.test.js"
 */
'use strict';
const fs = require('fs');
const path = require('path');
const {initializeTestEnvironment, assertSucceeds, assertFails} = require('@firebase/rules-unit-testing');

const RULES_PATH = process.env.RULES_FILE || process.env.RULES_PATH ||
  path.join(__dirname, '..', '..', 'firestore.rules');
const [HOST, PORT] = (process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080').split(':');
const PROJECT = process.env.GCLOUD_PROJECT || 'demo-mlists';

const USER = '998901112233';
const ADMIN = '998900000001';

async function main() {
  const env = await initializeTestEnvironment({
    projectId: PROJECT,
    firestore: {rules: fs.readFileSync(RULES_PATH, 'utf8'), host: HOST, port: Number(PORT)},
  });
  console.log(`rules: ${RULES_PATH}`);
  const results = [];
  async function check(name, fn) {
    try {
      await fn();
      results.push(true);
      console.log(`PASS - ${name}`);
    } catch (e) {
      results.push(false);
      console.log(`FAIL - ${name} :: ${e.message}`);
    }
  }
  const as = (phone) => env.authenticatedContext('uid_' + phone, {phone_number: '+' + phone}).firestore();
  const anon = () => env.unauthenticatedContext().firestore();

  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await db.doc(`users/${ADMIN}`).set({phone: ADMIN, role: 'admin'});
    await db.doc(`users/${USER}`).set({phone: USER});
    await db.doc('market_lists/dehqon').set({v: 1, complete: true, items: []});
  });

  await check('тизимга кирган фойдаланувчи рўйхатни ўқийди', () => assertSucceeds(as(USER).doc('market_lists/dehqon').get()));
  await check('кирмаган фойдаланувчи ўқимайди', () => assertFails(anon().doc('market_lists/dehqon').get()));
  await check('фойдаланувчи ёзолмайди', () => assertFails(as(USER).doc('market_lists/dehqon').set({v: 1, items: []})));
  await check('админ ҳам ёзолмайди (фақат CF)', () => assertFails(as(ADMIN).doc('market_lists/dehqon').set({v: 1, items: []})));
  await check('фойдаланувчи ўчиролмайди', () => assertFails(as(USER).doc('market_lists/dehqon').delete()));

  await env.cleanup();
  const ok = results.filter(Boolean).length;
  console.log(`${ok}/${results.length} market_lists rules checks passed.`);
  process.exit(ok === results.length ? 0 : 1);
}

main().catch((e) => {
  console.error(e);
  process.exit(1);
});
