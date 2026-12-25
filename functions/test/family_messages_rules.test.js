/**
 * S5 «AVA оилавий тармоғи» — Firestore rules (спец S5 §10.1; эга 2026-12-24 §17а/§17б CONFIRMED).
 *
 *   RULES_FILE=<path> INDEXES_FILE=<path> firebase emulators:exec --only firestore --project demo-family-s5 \
 *     "node functions/test/family_messages_rules.test.js"
 *
 *   P* фаол олувчи (ва муаллиф) ўқийди      N* active:false / бегона / кирмаган — рад
 *   W* мижоз фақат ўз `readAt`ини ёзади      C* хизмат коллекциялари ёпиқ
 *   S* settings/family_network — фақат админ ўқийди, ҳеч ким ёзмайди; бошқа settings ўзгармаган
 *   IX индекслар (uid, sentAt DESC) · (state, leaseUntil) · (status, remind, eventDay)
 */
'use strict';
const fs = require('fs');
const path = require('path');
const assert = require('assert');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');
const firebase = require('firebase/compat/app');
require('firebase/compat/firestore');

const ROOT = path.join(__dirname, '..', '..');
const RULES_PATH = process.env.RULES_FILE || path.join(ROOT, 'firestore.rules');
const INDEXES_PATH = process.env.INDEXES_FILE || path.join(ROOT, 'firestore.indexes.json');
const [HOST, PORT] = (process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:19580').split(':');

const AUTHOR = '998900000501';
const REC = '998900000502';
const GONE = '998900000503'; // олиб ташланган олувчи
const STRANGER = '998900000504';
const ADMIN = '998900000505';
const MID = 'msg1';
const FV = firebase.firestore.FieldValue;

const results = [];
async function check(name, fn) {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) { results.push(false); console.log(`FAIL - ${name} :: ${e.message}`); }
}

async function main() {
  const env = await initializeTestEnvironment({
    projectId: process.env.GCLOUD_PROJECT || 'demo-family-s5',
    firestore: { rules: fs.readFileSync(RULES_PATH, 'utf8'), host: HOST, port: Number(PORT) },
  });
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await db.doc(`users/${ADMIN}`).set({ role: 'admin' });
    await db.doc(`family_messages/${MID}`).set({ type: 'wedding', title: 'Тўй', status: 'active', version: 1 });
    await db.doc(`family_messages/${MID}/server/meta`).set({ authorUid: AUTHOR });
    await db.doc(`family_messages/${MID}/history/h1`).set({ v: 1, kind: 'create' });
    await db.doc(`family_messages/${MID}/photos/p1`).set({ path: `family_albums/${MID}/abcd/p1.jpg` });
    const rec = (uid, d) => db.doc(`family_message_recipients/${MID}_${uid}`).set({ messageId: MID, uid, nodeId: `n${uid}`, active: true, readAt: null, notifiedV: 1, confirmed: false, sentAt: new Date(), ...d });
    await rec(AUTHOR, { role: 'author' });
    await rec(REC, { role: 'recipient' });
    await rec(GONE, { role: 'recipient', active: false });
    for (const c of ['family_notify_jobs/j1', 'family_confirm_digest/d1', `family_settings/${REC}`, `family_robot_daily/2027-01-01_${REC}`, 'family_robot_runs/2027-01-01', 'family_robot_marks/m1']) {
      await db.doc(c).set({ x: 1, uid: REC });
    }
    await db.doc('settings/family_network').set({ stages: { messages: 'internal' }, internalPhones: [REC] });
    await db.doc('settings/app').set({ x: 1 });
  });
  const as = (p) => env.authenticatedContext(`uid_${p}`, { phone_number: `+${p}` }).firestore();
  const anon = () => env.authenticatedContext('anon1', {}).firestore();
  const unauth = () => env.unauthenticatedContext().firestore();

  await check('P1 фаол олувчи ва муаллиф: хабар, тарих, расм рўйхати ўқилади', async () => {
    for (const p of [AUTHOR, REC]) {
      await assertSucceeds(as(p).doc(`family_messages/${MID}`).get());
      await assertSucceeds(as(p).collection(`family_messages/${MID}/history`).get());
      await assertSucceeds(as(p).collection(`family_messages/${MID}/photos`).orderBy('path').limit(30).get());
    }
  });
  await check('N1 active:false, бегона, телефонсиз ва кирмаган — хабар/тарих/расм рад', async () => {
    for (const db of [as(GONE), as(STRANGER), anon(), unauth()]) {
      await assertFails(db.doc(`family_messages/${MID}`).get());
      await assertFails(db.collection(`family_messages/${MID}/history`).get());
      await assertFails(db.collection(`family_messages/${MID}/photos`).get());
    }
  });
  await check('N2 family_messages list (ҳамма хабарлар) ва server/meta — ҳатто муаллифга рад; ёзиш — рад', async () => {
    await assertFails(as(AUTHOR).collection('family_messages').get());
    await assertFails(as(AUTHOR).doc(`family_messages/${MID}/server/meta`).get());
    await assertFails(as(AUTHOR).doc(`family_messages/${MID}`).update({ title: 'x' }));
    await assertFails(as(AUTHOR).doc('family_messages/new1').set({ title: 'x' }));
    await assertFails(as(REC).doc(`family_messages/${MID}/photos/p2`).set({ path: 'x' }));
    await assertFails(as(REC).doc(`family_messages/${MID}/history/h2`).set({ v: 2 }));
  });
  await check('P2 ўз олувчи ёзуви: get ва `uid == me` рўйхати (sentAt desc, limit 20); бегона ёзув/умумий рўйхат — рад', async () => {
    await assertSucceeds(as(REC).doc(`family_message_recipients/${MID}_${REC}`).get());
    await assertSucceeds(as(REC).collection('family_message_recipients').where('uid', '==', REC).orderBy('sentAt', 'desc').limit(20).get());
    await assertSucceeds(as(GONE).doc(`family_message_recipients/${MID}_${GONE}`).get()); // ўз ёзуви (рўйхатда «олиб ташланган»)
    await assertFails(as(REC).doc(`family_message_recipients/${MID}_${AUTHOR}`).get());
    await assertFails(as(REC).collection('family_message_recipients').where('messageId', '==', MID).get());
    await assertFails(as(STRANGER).collection('family_message_recipients').get());
    await assertFails(unauth().doc(`family_message_recipients/${MID}_${REC}`).get());
  });
  await check('W1 мижоз фақат ўз `readAt`ини (== request.time) ёзади', async () => {
    await assertSucceeds(as(REC).doc(`family_message_recipients/${MID}_${REC}`).update({ readAt: FV.serverTimestamp() }));
    await assertFails(as(REC).doc(`family_message_recipients/${MID}_${REC}`).update({ readAt: new Date(2020, 1, 1) }));
    await assertFails(as(REC).doc(`family_message_recipients/${MID}_${REC}`).update({ confirmed: true }));
    await assertFails(as(REC).doc(`family_message_recipients/${MID}_${REC}`).update({ active: false, readAt: FV.serverTimestamp() }));
    await assertFails(as(GONE).doc(`family_message_recipients/${MID}_${GONE}`).update({ active: true }));
    await assertFails(as(REC).doc(`family_message_recipients/${MID}_${AUTHOR}`).update({ readAt: FV.serverTimestamp() }));
    await assertFails(as(STRANGER).doc(`family_message_recipients/${MID}_${STRANGER}`).set({ messageId: MID, uid: STRANGER, active: true }));
    await assertFails(as(REC).doc(`family_message_recipients/${MID}_${REC}`).delete());
  });
  await check('C1 хизмат коллекциялари (job, хулоса, созлама, робот) — эгасига ҳам, админга ҳам ёпиқ', async () => {
    for (const p of ['family_notify_jobs/j1', 'family_confirm_digest/d1', `family_settings/${REC}`, `family_robot_daily/2027-01-01_${REC}`, 'family_robot_runs/2027-01-01', 'family_robot_marks/m1']) {
      await assertFails(as(REC).doc(p).get());
      await assertFails(as(ADMIN).doc(p).get());
      await assertFails(as(REC).doc(p).set({ x: 2 }));
    }
  });
  await check('S1 settings/family_network: фойдаланувчи (internalPhones рўйхатидаги ҳам) ва кирмаган — рад, админ — ўқийди, ёзиш — ҳеч ким', async () => {
    await assertFails(as(REC).doc('settings/family_network').get());
    await assertFails(unauth().doc('settings/family_network').get());
    await assertSucceeds(as(ADMIN).doc('settings/family_network').get());
    await assertFails(as(ADMIN).doc('settings/family_network').set({ stages: { messages: 'public' } }));
    await assertFails(as(ADMIN).doc('settings/family_network').update({ internalPhones: [] }));
    await assertSucceeds(as(REC).doc('settings/app').get()); // регрессия: бошқа созлама ўзгармаган
  });
  await check('IX индекслар: recipients (uid, sentAt DESC), jobs (state, leaseUntil), messages (status, remind, eventDay)', async () => {
    const ix = JSON.parse(fs.readFileSync(INDEXES_PATH, 'utf8')).indexes;
    const has = (g, f) => ix.some((x) => x.collectionGroup === g && JSON.stringify(x.fields.map((y) => [y.fieldPath, y.order])) === JSON.stringify(f));
    assert.ok(has('family_message_recipients', [['uid', 'ASCENDING'], ['sentAt', 'DESCENDING']]));
    assert.ok(has('family_notify_jobs', [['state', 'ASCENDING'], ['leaseUntil', 'ASCENDING']]));
    assert.ok(has('family_messages', [['status', 'ASCENDING'], ['remind', 'ASCENDING'], ['eventDay', 'ASCENDING']]));
  });

  await env.cleanup();
  const passed = results.filter(Boolean).length;
  console.log(`\n${passed}/${results.length} passed`);
  process.exit(passed === results.length ? 0 : 1);
}
main().catch((e) => { console.error(e); process.exit(1); });
