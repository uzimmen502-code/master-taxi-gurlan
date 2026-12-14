/**
 * AVAGram лайк кўзгуси (эга 2026-12-15) — `users/{userId}/liked_tv_clips/{clipId}` Firestore rules.
 *
 * Кўзгуни фақат сервер ёзади (`onTvClipLikeWritten` trigger, tools/backfill_liked_tv_clips.js — Admin SDK).
 * Клиент: эгаси ўқийди (битта ҳужжат ва `documentId in` сўрови — илова айнан шу шаклда ўқийди), бошқа
 * ҳеч ким ўқимайди; ҳеч ким ёзмайди (эгаси ҳам, админ ҳам). Манба — `tv_clips/{clipId}/likes` ўзгармаган.
 *
 *   firebase emulators:exec --only firestore --project demo-likes \
 *     "node test/liked_tv_clips_rules.test.js"
 */
'use strict';
const fs = require('fs');
const path = require('path');
const {initializeTestEnvironment, assertSucceeds, assertFails} = require('@firebase/rules-unit-testing');
const firebase = require('firebase/compat/app');
require('firebase/compat/firestore');

const RULES_PATH = process.env.RULES_FILE || process.env.RULES_PATH ||
  path.join(__dirname, '..', '..', 'firestore.rules');
const [HOST, PORT] = (process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080').split(':');
const PROJECT = process.env.GCLOUD_PROJECT || 'demo-likes';

const OWNER = '998901112233';
const OWNER9 = '901112233';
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
  const anon = () => env.unauthenticatedContext().firestore();
  const mirror = (db, user, clipId) => db.doc(`users/${user}/liked_tv_clips/${clipId}`);
  const docId = firebase.firestore.FieldPath.documentId();
  const inQuery = (db, user, ids) => db.collection(`users/${user}/liked_tv_clips`).where(docId, 'in', ids);
  const ts = firebase.firestore.Timestamp.fromMillis(1_800_000_000_000);

  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await db.doc(`users/${ADMIN}`).set({phone: ADMIN, role: 'admin'});
    await db.doc(`users/${OWNER}`).set({phone: OWNER});
    await db.doc('tv_clips/c1').set({ownerPhone: OTHER, status: 'active', title: 't', likeCount: 1});
    await db.doc(`tv_clips/c1/likes/${OWNER}`).set({createdAt: ts});
    await mirror(db, OWNER, 'c1').set({clipId: 'c1', createdAt: ts});
    await mirror(db, OWNER, 'c2').set({clipId: 'c2', createdAt: ts});
  });

  const owner = as(OWNER);
  await check('R1 эгаси битта ҳужжатни ўқийди', () => assertSucceeds(mirror(owner, OWNER, 'c1').get()));
  await check('R2 эгаси `documentId in` сўрови (илова шакли) — 2 та топилади', async () => {
    const snap = await assertSucceeds(inQuery(owner, OWNER, ['c1', 'c2', 'c3']).get());
    if (snap.size !== 2) throw new Error(`size=${snap.size}`);
  });
  await check('R3 эгаси (9 хонали токен) ўз кўзгусини ўқийди (isOwner 9/12 шакли)',
      () => assertSucceeds(mirror(as(OWNER9), OWNER, 'c1').get()));
  await check('R4 бегона фойдаланувчи битта ҳужжатни ўқиёлмайди — РАД',
      () => assertFails(mirror(as(OTHER), OWNER, 'c1').get()));
  await check('R5 бегона фойдаланувчи сўров билан ўқиёлмайди — РАД',
      () => assertFails(inQuery(as(OTHER), OWNER, ['c1', 'c2']).get()));
  await check('R6 аноним ўқиёлмайди — РАД', () => assertFails(mirror(anon(), OWNER, 'c1').get()));
  await check('R7 эгаси кўзгу ЯРАТОЛМАЙДИ (фақат сервер) — РАД',
      () => assertFails(mirror(owner, OWNER, 'c9').set({clipId: 'c9', createdAt: ts})));
  await check('R8 эгаси кўзгуни ЎЗГАРТИРОЛМАЙДИ — РАД',
      () => assertFails(mirror(owner, OWNER, 'c1').update({clipId: 'x'})));
  await check('R9 эгаси кўзгуни ЎЧИРОЛМАЙДИ — РАД', () => assertFails(mirror(owner, OWNER, 'c1').delete()));
  await check('R10 админ ҳам ёзолмайди (фақат Admin SDK) — РАД',
      () => assertFails(mirror(as(ADMIN), OWNER, 'c9').set({clipId: 'c9'})));
  await check('R11 бегона бировга кўзгу ёзолмайди — РАД',
      () => assertFails(mirror(as(OTHER), OWNER, 'c9').set({clipId: 'c9'})));
  await check('R12 манба ўзгармаган: эгаси ўз `likes` ҳужжатини ўқийди',
      () => assertSucceeds(owner.doc(`tv_clips/c1/likes/${OWNER}`).get()));

  await env.cleanup();
  const failed = results.filter((r) => !r).length;
  console.log(`\n${results.length - failed}/${results.length} liked_tv_clips rules checks passed.`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => {
  console.error('FATAL', e);
  process.exit(1);
});
