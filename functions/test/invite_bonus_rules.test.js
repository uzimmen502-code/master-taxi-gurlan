/**
 * «Таклиф бонуси» — Firestore rules (functions/invite_bonus.js, эга 2026-12-26).
 *
 *   (RULES_FILE=build/firestore_rules/firestore.rules — deploy қилинадиган изоҳсиз нусха учун)
 *   firebase emulators:exec --only firestore --project demo-invite-bonus-rules \
 *     "node test/invite_bonus_rules.test.js"
 *
 * Қулфланади (эмуляторда, матн текшируви эмас): учта янги коллекция — `invite_bonus_codes`, `invite_bonus_owners`,
 * `invite_bonus_claims` — мижозга ТЎЛИҚ ёпиқ (эгаси, бошқа фойдаланувчи, админ, меҳмон; get/list/create/update/delete).
 * Конфиг (`incentive_programs/ava_invite_bonus`) — фақат админ ўқийди, ҳеч ким ёзмайди; грант ва журнал — фақат эгаси
 * (`where uid == ўз рақами`); `users.incentiveBalance` мижоздан ўзгармайди (мавжуд қоидалар — регрессия қулфи).
 */
'use strict';
const path = require('path');
const fs = require('fs');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');

const RULES_PATH = process.env.RULES_FILE
  ? path.resolve(process.env.RULES_FILE)
  : path.join(__dirname, '..', '..', 'firestore.rules');
const EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
const [HOST, PORT] = EMULATOR_HOST.split(':');

const INVITER = '998915100001';
const INVITEE = '998915100002';
const OTHER = '998915100003';
const ADMIN = '998915100009';
const CODE = 'abcdefghjk';
const GRANT = 'ava_invite_123456789012345';

async function main() {
  const testEnv = await initializeTestEnvironment({
    projectId: 'demo-invite-bonus-rules',
    firestore: { rules: fs.readFileSync(RULES_PATH, 'utf8'), host: HOST, port: Number(PORT) },
  });
  const results = [];
  async function check(name, fn) {
    try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
      results.push(false); console.log(`FAIL - ${name} :: ${e.message}`);
    }
  }
  const as = (phone) => testEnv.authenticatedContext(`uid_${phone}`, { phone_number: `+${phone}` }).firestore();
  const noAuth = () => testEnv.unauthenticatedContext().firestore();

  await testEnv.clearFirestore();
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await db.doc(`users/${ADMIN}`).set({ role: 'admin', phone: ADMIN });
    await db.doc(`users/${INVITER}`).set({ role: 'user', phone: INVITER, incentiveBalance: 10000 });
    await db.doc(`users/${INVITEE}`).set({ role: 'user', phone: INVITEE });
    await db.doc(`users/${OTHER}`).set({ role: 'user', phone: OTHER });
    await db.doc('incentive_programs/ava_invite_bonus').set({ kind: 'ava_invite_bonus', stage: 'public', version: 1, amount: 10000 });
    await db.doc('incentive_program_versions/ava_invite_bonus_v1').set({ version: 1, kind: 'config' });
    await db.doc(`invite_bonus_codes/${CODE}`).set({ code: CODE, ownerKey: INVITER, createdAtMs: 1 });
    await db.doc(`invite_bonus_owners/${INVITER}`).set({ personKey: INVITER, code: CODE, rewardedCount: 1, rewardedAmount: 10000 });
    await db.doc(`invite_bonus_claims/${INVITEE}`).set({ inviteeKey: INVITEE, inviterKey: INVITER, code: CODE, status: 'granted', grantId: GRANT });
    await db.doc(`incentive_grants/${GRANT}`).set({ uid: INVITER, programId: 'ava_invite_bonus', amount: 10000, remaining: 10000, status: 'active' });
    await db.doc(`incentive_ledger/grant_${GRANT}`).set({ type: 'grant', uid: INVITER, grantId: GRANT, amount: 10000 });
    await db.doc('incentive_budget_days/ava_invite_bonus_20261226').set({ grantedAmount: 10000 });
  });

  const everyone = [['эгаси (таклиф қилувчи)', () => as(INVITER)], ['таклиф қилинган', () => as(INVITEE)],
    ['бошқа фойдаланувчи', () => as(OTHER)], ['админ', () => as(ADMIN)], ['меҳмон', noAuth]];
  const closed = [
    ['invite_bonus_codes', CODE, 'ownerKey', INVITER],
    ['invite_bonus_owners', INVITER, 'personKey', INVITER],
    ['invite_bonus_claims', INVITEE, 'inviteeKey', INVITEE],
  ];

  for (const [col, id, field, value] of closed) {
    for (const [who, db] of everyone) {
      await check(`C ${col}: ${who} — get, list, where, create, update, delete ЁПИҚ`, async () => {
        await assertFails(db().doc(`${col}/${id}`).get());
        await assertFails(db().collection(col).get());
        await assertFails(db().collection(col).where(field, '==', value).get());
        await assertFails(db().doc(`${col}/new_doc`).set({ [field]: value }));
        await assertFails(db().doc(`${col}/${id}`).update({ rewardedCount: 99, status: 'granted' }));
        await assertFails(db().doc(`${col}/${id}`).delete());
      });
    }
  }

  await check('P1 конфиг: фақат админ ўқийди; фойдаланувчи ва меҳмон ўқимайди', async () => {
    await assertSucceeds(as(ADMIN).doc('incentive_programs/ava_invite_bonus').get());
    await assertFails(as(INVITER).doc('incentive_programs/ava_invite_bonus').get());
    await assertFails(noAuth().doc('incentive_programs/ava_invite_bonus').get());
  });
  await check('P2 конфиг, версия ва кунлик бюджет: ҳеч ким ёзмайди (админ ҳам — фақат callable)', async () => {
    for (const db of [as(ADMIN), as(INVITER)]) {
      await assertFails(db.doc('incentive_programs/ava_invite_bonus').update({ amount: 999999, stage: 'public' }));
      await assertFails(db.doc('incentive_program_versions/ava_invite_bonus_v2').set({ version: 2 }));
      await assertFails(db.doc('incentive_budget_days/ava_invite_bonus_20261226').set({ grantedAmount: 0 }));
    }
  });
  await check('G1 грант ва журнал: эгаси ўқийди (where uid == ўзи); бошқа одам ва таклиф қилинган ўқимайди', async () => {
    await assertSucceeds(as(INVITER).doc(`incentive_grants/${GRANT}`).get());
    const s = await assertSucceeds(as(INVITER).collection('incentive_grants').where('uid', '==', INVITER).get());
    if (s.size !== 1) throw new Error(`эгаси 1 та грант кўриши керак, кўрди: ${s.size}`);
    await assertSucceeds(as(INVITER).doc(`incentive_ledger/grant_${GRANT}`).get());
    await assertFails(as(INVITEE).doc(`incentive_grants/${GRANT}`).get());
    await assertFails(as(OTHER).doc(`incentive_grants/${GRANT}`).get());
    await assertFails(as(OTHER).collection('incentive_grants').where('uid', '==', INVITER).get());
  });
  await check('G2 грант ва журнал: мижоз ярата ҳам, ўзгартира ҳам олмайди (ўзига бонус ёзиб бўлмайди)', async () => {
    await assertFails(as(OTHER).doc('incentive_grants/ava_invite_999999999999999').set(
      { uid: OTHER, programId: 'ava_invite_bonus', amount: 10000, remaining: 10000, status: 'active' }));
    await assertFails(as(INVITER).doc(`incentive_grants/${GRANT}`).update({ remaining: 5000000 }));
    await assertFails(as(INVITER).doc('incentive_ledger/grant_fake').set({ type: 'grant', uid: INVITER, amount: 10000 }));
  });
  await check('U1 users.incentiveBalance: мижоз ўз балансини ўзгартира олмайди', async () => {
    await assertFails(as(INVITER).doc(`users/${INVITER}`).update({ incentiveBalance: 5000000 }));
    await assertFails(as(OTHER).doc(`users/${OTHER}`).update({ incentiveBalance: 10000 }));
  });

  await testEnv.cleanup();
  const passed = results.filter(Boolean).length;
  console.log(`\n${passed} passed, ${results.length - passed} failed`);
  process.exit(passed === results.length ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
