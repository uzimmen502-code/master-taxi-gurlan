/**
 * Насаб дарахти ўқишлари (эга 2026-12-15, 3-тўлқин «тузат») — rules ЎЗГАРМАЙДИ, лекин илова энди
 * redirect'ларни ҳар id га алоҳида `get()` ўрнига битта `whereIn(documentId)` сўрови (30 тагача) билан ўқийди.
 * Бу тест жонли rules шу сўровга (list) рухсат беришини қулфлайди:
 *   R1 — кирган фойдаланувчи: tree_redirects `documentId in [...30]` — ўтади, фақат мавжуд redirect'лар келади;
 *   R2 — кирмаган: рад;
 *   R3 — мижоз tree_redirects'га ёза олмайди (ўзгармаган);
 *   R4 — tree_persons: ўз компоненти сўрови ўтади, бошқа компонент — рад (ўзгармаган).
 *
 *   RULES_FILE=<жонли rules нусхаси> firebase emulators:exec --only firestore --project demo-w3family \
 *     "node test/tree_reads_rules.test.js"
 */
'use strict';
const fs = require('fs');
const path = require('path');
const {
  initializeTestEnvironment, assertSucceeds, assertFails,
} = require('@firebase/rules-unit-testing');
const firebase = require('firebase/compat/app');
require('firebase/compat/firestore');

const RULES_PATH = process.env.RULES_FILE || path.join(__dirname, '..', '..', 'firestore.rules');
const [HOST, PORT] = (process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080').split(':');

// Синов рақамлари (ҳақиқий эмас).
const ME = '998900000101';
const OTHER = '998900000202';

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

async function main() {
  const env = await initializeTestEnvironment({
    projectId: process.env.GCLOUD_PROJECT || 'demo-w3family',
    firestore: {rules: fs.readFileSync(RULES_PATH, 'utf8'), host: HOST, port: Number(PORT)},
  });
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await db.doc(`users/${ME}`).set({treeComponentId: `cmp_${ME}`, treePersonId: 'self_me'});
    await db.doc(`users/${OTHER}`).set({treeComponentId: `cmp_${OTHER}`, treePersonId: 'self_other'});
    await db.doc('tree_persons/self_me').set({fullName: 'Мен', componentId: `cmp_${ME}`, claimedBy: ME, ownerUid: ME});
    await db.doc('tree_persons/n1').set({fullName: 'Ота', componentId: `cmp_${ME}`, ownerUid: ME});
    await db.doc('tree_persons/x1').set({fullName: 'Бегона', componentId: `cmp_${OTHER}`, ownerUid: OTHER});
    await db.doc('tree_redirects/old1').set({to: 'n1'});
    await db.doc('tree_redirects/old2').set({to: 'self_me'});
  });

  const as = (p) => env.authenticatedContext(`uid_${p}`, {phone_number: `+${p}`}).firestore();
  const unauth = () => env.unauthenticatedContext().firestore();
  const docId = firebase.firestore.FieldPath.documentId();
  const ids30 = ['old1', 'old2', ...Array.from({length: 28}, (_, i) => `none${i}`)];

  await check('R1 кирган: tree_redirects documentId in [30] — ўтади, фақат мавжудлари', async () => {
    const snap = await assertSucceeds(as(ME).collection('tree_redirects').where(docId, 'in', ids30).get());
    const got = Object.fromEntries(snap.docs.map((d) => [d.id, d.data().to]));
    if (JSON.stringify(got) !== JSON.stringify({old1: 'n1', old2: 'self_me'})) {
      throw new Error(`натижа: ${JSON.stringify(got)}`);
    }
  });

  await check('R2 кирмаган: tree_redirects сўрови рад', async () => {
    await assertFails(unauth().collection('tree_redirects').where(docId, 'in', ids30).get());
  });

  await check('R3 мижоз tree_redirects га ёза олмайди', async () => {
    await assertFails(as(ME).doc('tree_redirects/new1').set({to: 'n1'}));
    await assertFails(as(ME).doc('tree_redirects/old1').delete());
  });

  await check('R4 tree_persons: ўз компоненти — ўтади; бегона компонент — рад', async () => {
    const snap = await assertSucceeds(
      as(ME).collection('tree_persons').where('componentId', '==', `cmp_${ME}`).get());
    if (snap.size !== 2) throw new Error(`ўз компоненти: ${snap.size}`);
    await assertFails(as(ME).collection('tree_persons').where('componentId', '==', `cmp_${OTHER}`).get());
  });

  await env.cleanup();
  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed}/${results.length} tree reads rules checks passed.`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => {
  console.error('FATAL', e);
  process.exit(1);
});
