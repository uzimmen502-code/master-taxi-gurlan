/**
 * `yuk_local_cargo` («Юким бор», эга 2026-12-20) + меҳмон ПИИ қулфи.
 *   firebase emulators:exec --only firestore --project demo-rules-test \
 *     "node functions/test/yuk_local_cargo_rules.test.js"
 *
 * Қулфланади:
 *   - ўқиш: телефонли фойдаланувчи — ҳа; аноним меҳмон / тизимсиз — йўқ (рақам ҳужжатда)
 *   - яратиш/ўзгартириш: клиентдан ҲЕЧ КИМ (эгаси ҳам) — фақат сервер callable
 *   - ўчириш: эгаси — ҳа; бегона — йўқ
 *   - `yuk_local_drivers`: меҳмон ҳали ҳам тўғри ўқий олмайди (у callable орқали, ПИИсиз)
 */
'use strict';
const path = require('path');
const fs = require('fs');
const {
  initializeTestEnvironment, assertSucceeds, assertFails,
} = require('@firebase/rules-unit-testing');
const { Timestamp } = require('firebase/firestore');

const RULES_PATH = process.env.RULES_FILE || path.join(__dirname, '..', '..', 'firestore.rules');
const EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
const [HOST, PORT] = EMULATOR_HOST.split(':');

const OWNER = '998915000001';
const STRANGER = '998915000002';
const D = 24 * 3600 * 1000;

async function main() {
  console.log(`rules: ${RULES_PATH}`);
  const testEnv = await initializeTestEnvironment({
    projectId: 'rules-test-yuk-local-cargo',
    firestore: { rules: fs.readFileSync(RULES_PATH, 'utf8'), host: HOST, port: Number(PORT) },
  });
  const results = [];
  async function check(name, fn) {
    try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
      results.push(false); console.log(`FAIL - ${name} :: ${e.message}`);
    }
  }
  const as = (phone) => testEnv.authenticatedContext(`uid_${phone}`, { phone_number: `+${phone}` }).firestore();
  const anon = () => testEnv.authenticatedContext('anon_uid', { firebase: { sign_in_provider: 'anonymous' } }).firestore();
  const nobody = () => testEnv.unauthenticatedContext().firestore();

  const now = Date.now();
  const cargo = (over = {}) => ({
    type: 'cargo', scope: 'local', ownerId: OWNER, ownerName: 'Ali', phone: `+${OWNER}`, status: 'active',
    cargo: 'Ун', unit: 'kg', weight: 500, from: 'Бозор', fromLat: 41.85, fromLng: 60.39, to: 'Маҳалла',
    departDate: '2026-12-21', districtId: 'gurlan', regionId: 'xorazm',
    createdAt: Timestamp.fromMillis(now), updatedAt: Timestamp.fromMillis(now),
    expiresAt: Timestamp.fromMillis(now + 5 * D),
    ...over,
  });

  await testEnv.clearFirestore();
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    for (const u of [OWNER, STRANGER]) await db.doc(`users/${u}`).set({ role: 'user' });
    await db.doc('yuk_local_cargo/c1').set(cargo());
    await db.doc('yuk_local_cargo/c2').set(cargo());
    await db.doc('yuk_local_drivers/d1').set({ ownerId: OWNER, phone: `+${OWNER}`, districtId: 'gurlan' });
  });

  await check('ўқиш: телефонли машина эгаси — get ва туман рўйхати', async () => {
    await assertSucceeds(as(STRANGER).doc('yuk_local_cargo/c1').get());
    await assertSucceeds(as(STRANGER).collection('yuk_local_cargo').where('districtId', 'in', ['gurlan']).get());
  });
  await check('ўқиш: аноним меҳмон — йўқ (рақам ҳужжатда)', async () => {
    await assertFails(anon().doc('yuk_local_cargo/c1').get());
    await assertFails(anon().collection('yuk_local_cargo').where('districtId', '==', 'gurlan').get());
  });
  await check('ўқиш: тизимсиз — йўқ', async () => {
    await assertFails(nobody().doc('yuk_local_cargo/c1').get());
  });
  await check('яратиш: клиентдан эгаси ҳам — йўқ (фақат сервер)', async () => {
    await assertFails(as(OWNER).doc('yuk_local_cargo/c3').set(cargo()));
  });
  await check('ўзгартириш: эгаси ҳам — йўқ (масалан муддат ёки рақам)', async () => {
    await assertFails(as(OWNER).doc('yuk_local_cargo/c1').update({ expiresAt: Timestamp.fromMillis(now + 90 * D) }));
    await assertFails(as(OWNER).doc('yuk_local_cargo/c1').update({ cargo: 'Бошқа' }));
  });
  await check('ўчириш: бегона — йўқ; аноним — йўқ', async () => {
    await assertFails(as(STRANGER).doc('yuk_local_cargo/c1').delete());
    await assertFails(anon().doc('yuk_local_cargo/c1').delete());
  });
  await check('ўчириш: эгаси — ҳа', async () => {
    await assertSucceeds(as(OWNER).doc('yuk_local_cargo/c2').delete());
  });
  await check('yuk_local_drivers: меҳмон тўғри ўқий олмайди (ПИИ — callable орқали)', async () => {
    await assertFails(anon().doc('yuk_local_drivers/d1').get());
    await assertFails(anon().collection('yuk_local_drivers').where('districtId', '==', 'gurlan').get());
  });

  await testEnv.cleanup();
  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
