/**
 * Ҳайдовчилик аризаси (эга 2026-12-15, махфийлик тўлқини) — `driver_requests/{id}` update фақат эгаси (телефон
 * токени = ҳужжат ID) ёки админ. Аввал аутентификациясиз эди: рақамни билган ҳар ким pending/rejected аризани
 * ўзгартира оларди. Эски рейтинг тўплами `ratings` — ёзиш ёпиқ, ўқиш фақат админ.
 *
 *   firebase emulators:exec --only firestore --project demo-drreq \
 *     "node test/driver_requests_owner_rules.test.js"
 */
'use strict';
const fs = require('fs');
const path = require('path');
const {initializeTestEnvironment, assertSucceeds, assertFails} = require('@firebase/rules-unit-testing');

const RULES_PATH = process.env.RULES_FILE || process.env.RULES_PATH ||
  path.join(__dirname, '..', '..', 'firestore.rules');
const [HOST, PORT] = (process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080').split(':');
const PROJECT = process.env.GCLOUD_PROJECT || 'demo-drreq';

const OWNER = '998901112233';
const OTHER = '998907778899';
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
  const anon = () => env.authenticatedContext('anon_x', {firebase: {sign_in_provider: 'anonymous'}}).firestore();
  const none = () => env.unauthenticatedContext().firestore();
  const base = {uid: OWNER, name: 'A', phone: OWNER, car: 'Cobalt', plate: '01A', taxiType: 'marshrut', status: 'pending'};

  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await db.doc(`users/${ADMIN}`).set({phone: ADMIN, role: 'admin'});
    await db.doc(`users/${OWNER}`).set({phone: OWNER});
    await db.doc(`driver_requests/${OWNER}`).set(base);
    await db.doc(`driver_requests/${OTHER}`).set({...base, uid: OTHER, phone: OTHER, status: 'rejected'});
  });

  const patch = {name: 'B', car: 'Nexia', updatedAt: new Date()};
  await check('эгаси pending аризасини янгилайди (эски APK тўлови)', () =>
    assertSucceeds(as(OWNER).doc(`driver_requests/${OWNER}`).set({...base, ...patch}, {merge: true})));
  await check('бегона (телефон билан) — рад', () =>
    assertFails(as(OTHER).doc(`driver_requests/${OWNER}`).set({...base, name: 'X'}, {merge: true})));
  await check('аноним — рад', () =>
    assertFails(anon().doc(`driver_requests/${OWNER}`).set({...base, name: 'X'}, {merge: true})));
  await check('кирмаган — рад', () =>
    assertFails(none().doc(`driver_requests/${OWNER}`).set({...base, name: 'X'}, {merge: true})));
  await check('rejected → pending қайта юбориш: эгаси — рухсат', () =>
    assertSucceeds(as(OTHER).doc(`driver_requests/${OTHER}`).set({...base, uid: OTHER, phone: OTHER, status: 'pending'}, {merge: true})));
  await check('админ — рухсат', () =>
    assertSucceeds(as(ADMIN).doc(`driver_requests/${OWNER}`).set({status: 'approved'}, {merge: true})));
  await check('ratings: ёзиш ёпиқ', () =>
    assertFails(as(OWNER).collection('ratings').add({driverId: OTHER, stars: 5, userPhone: OWNER})));
  await check('ratings: оддий фойдаланувчи ўқимайди', () =>
    assertFails(as(OWNER).collection('ratings').get()));

  await env.cleanup();
  const ok = results.filter(Boolean).length;
  console.log(`${ok}/${results.length} driver_requests owner rules checks passed.`);
  process.exit(ok === results.length ? 0 : 1);
}

main().catch((e) => {
  console.error(e);
  process.exit(1);
});
