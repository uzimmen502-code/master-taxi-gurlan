/**
 * S0 шажара хавфсизлиги (эга 2026-12-24 «буни чекла», аудит H2): `users/{uid}.treePersonId` — ФАҚАТ СЕРВЕР.
 *
 * Тешик: `treePersonId` rules'да ҳимояланмаган эди. Эгаси ўз ҳужжатига бегона оиланинг тугун id'сини
 * ёзиб `ensureMyTree` (ёки профил trigger'и) ишга тушса, сервер шу тугунни «Мен» деб қайта ёзарди
 * (`syncSelfRelativePerson`: исм, расм, туғилган сана). Илова бу майдонни ҲЕЧ ҚАЧОН ёзмайди — фақат
 * ўқийди (`lib/repositories/tree_repository.dart` 24, `git log -S treePersonId -- lib/` → фақат af59064d).
 * Сервер ёзувлари (ensureMyTree, ensureTreeForUid, mergeTreePersons, undoTreeOperation) — Admin SDK,
 * rules уларга таъсир қилмайди. `treeComponentId` аввалдан шундай қулфланган (audit_2026_10_31 H2).
 *
 *   P1 одатий профил янгиланиши (исм) — ўтади
 *   P2 FCM `set(merge)` (илова fcm_service шакли) — ўтади
 *   P3 ўша `treePersonId` қийматини ўзгартирмасдан қайта юбориш — ўтади (чегара: affectedKeys'да йўқ)
 *   P4 янги ҳужжат `treePersonId`'сиз create (онбординг) — ўтади
 *   N1 эгаси `update` бегона тугун id'си — рад
 *   N2 эгаси `set(merge)` бегона тугун id'си — рад
 *   N3 эгаси `treePersonId`'ни ўчиради (FieldValue.delete) — рад
 *   N4 `treePersonId` йўқ ҳужжатга биринчи ёзув — рад (чегара)
 *   N5 create `treePersonId` билан — рад
 *   N6 create `treePersonId: ''` — рад (чегара: бўш қиймат ҳам калит)
 *   N7 админ клиенти `treePersonId` ёзади — рад (фақат сервер; `treeComponentId` каби)
 *   N8 бошқа фойдаланувчи ҳужжатига `treePersonId` — рад
 *   R1 `treeComponentId` — рад (регрессия, ўзгармаган)
 *
 *   RULES_FILE=<path> firebase emulators:exec --only firestore --project demo-treerules \
 *     "node functions/test/tree_person_id_rules.test.js"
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
const ME = '998900000301';
const OTHER = '998900000302';
const NEWBIE = '998900000303';
const ADMIN = '998900000304';
const FRESH_OK = '998900000305';
const FRESH_BAD = '998900000306';
const FRESH_EMPTY = '998900000307';
const FOREIGN_NODE = 'self_other';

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
    projectId: 'demo-treerules',
    firestore: {rules: fs.readFileSync(RULES_PATH, 'utf8'), host: HOST, port: Number(PORT)},
  });

  async function seed() {
    await env.clearFirestore();
    await env.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      await db.doc(`users/${ME}`).set({
        phone: ME, role: 'user', name: 'Мен', treeComponentId: `cmp_${ME}`, treePersonId: 'self_me',
      });
      await db.doc(`users/${OTHER}`).set({
        phone: OTHER, role: 'user', name: 'Бегона', treeComponentId: `cmp_${OTHER}`, treePersonId: FOREIGN_NODE,
      });
      await db.doc(`users/${NEWBIE}`).set({phone: NEWBIE, role: 'user', name: 'Янги'});
      await db.doc(`users/${ADMIN}`).set({phone: ADMIN, role: 'admin'});
      await db.doc('tree_persons/self_me').set({fullName: 'Мен', componentId: `cmp_${ME}`, claimedBy: ME, ownerUid: ME});
      await db.doc(`tree_persons/${FOREIGN_NODE}`).set({
        fullName: 'Бегона', componentId: `cmp_${OTHER}`, claimedBy: OTHER, ownerUid: OTHER,
      });
    });
  }
  const as = (p) => env.authenticatedContext(`uid_${p}`, {phone_number: `+${p}`}).firestore();
  const del = firebase.firestore.FieldValue.delete;
  const now = new Date();

  // ── Қонуний оқимлар (ўтиши шарт) ──
  await seed();
  await check('P1 одатий профил янгиланиши (исм) — ўтади', () =>
    assertSucceeds(as(ME).doc(`users/${ME}`).update({name: 'Мен 2', updatedAt: now})));
  await check('P2 FCM set(merge) — ўтади', () =>
    assertSucceeds(as(ME).doc(`users/${ME}`).set(
      {phone: `+${ME}`, phoneDigits: ME, fcmToken: 't1', appLang: 'uz', updatedAt: now}, {merge: true})));
  await check('P3 ўша treePersonId қайта юборилади (ўзгармаган) — ўтади', () =>
    assertSucceeds(as(ME).doc(`users/${ME}`).update({treePersonId: 'self_me', name: 'Мен 3'})));
  await check('P4 янги ҳужжат treePersonId\'сиз create — ўтади', () =>
    assertSucceeds(as(FRESH_OK).doc(`users/${FRESH_OK}`).set(
      {phone: `+${FRESH_OK}`, name: 'Янги', gender: 'male', updatedAt: now}, {merge: true})));

  // ── Ҳужум ва чегаралар (рад этилиши шарт) ──
  await seed();
  await check('N1 эгаси update treePersonId = бегона тугун — рад', () =>
    assertFails(as(ME).doc(`users/${ME}`).update({treePersonId: FOREIGN_NODE})));
  await check('N2 эгаси set(merge) treePersonId = бегона тугун — рад', () =>
    assertFails(as(ME).doc(`users/${ME}`).set({treePersonId: FOREIGN_NODE, fcmToken: 't2'}, {merge: true})));
  await check('N3 эгаси treePersonId\'ни ўчиради — рад', () =>
    assertFails(as(ME).doc(`users/${ME}`).update({treePersonId: del()})));
  await check('N4 treePersonId йўқ ҳужжатга биринчи ёзув — рад', () =>
    assertFails(as(NEWBIE).doc(`users/${NEWBIE}`).update({treePersonId: FOREIGN_NODE})));
  await check('N5 create treePersonId билан — рад', () =>
    assertFails(as(FRESH_BAD).doc(`users/${FRESH_BAD}`).set(
      {phone: `+${FRESH_BAD}`, name: 'Ҳужум', treePersonId: FOREIGN_NODE})));
  await check('N6 create treePersonId: \'\' — рад', () =>
    assertFails(as(FRESH_EMPTY).doc(`users/${FRESH_EMPTY}`).set(
      {phone: `+${FRESH_EMPTY}`, name: 'Бўш', treePersonId: ''})));
  await check('N7 админ клиенти бировнинг treePersonId\'сини ёзади — рад', () =>
    assertFails(as(ADMIN).doc(`users/${ME}`).update({treePersonId: FOREIGN_NODE})));
  await check('N8 бошқа фойдаланувчи ҳужжатига treePersonId — рад', () =>
    assertFails(as(ME).doc(`users/${OTHER}`).update({treePersonId: 'self_me'})));
  await check('R1 treeComponentId — рад (ўзгармаган)', () =>
    assertFails(as(ME).doc(`users/${ME}`).update({treeComponentId: `cmp_${OTHER}`})));

  // Рад этилган ёзувлардан кейин ҳужжат ўзгармаганини исботлаш.
  await check('X1 рад этилгандан кейин users/ME.treePersonId ўзгармаган', async () => {
    let got;
    await env.withSecurityRulesDisabled(async (ctx) => {
      got = (await ctx.firestore().doc(`users/${ME}`).get()).data().treePersonId;
    });
    if (got !== 'self_me') throw new Error(`treePersonId = ${JSON.stringify(got)}`);
  });

  await env.cleanup();
  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed}/${results.length} passed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => {
  console.error('FATAL', e);
  process.exit(1);
});
