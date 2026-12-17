/**
 * «Бугун AVA'да» (эга 2026-12-17) — firestore.rules: district_digest / district_digest_meta — тизимга кирган ҳар ким
 * (аноним сессия ҳам) ўқийди, ҳеч ким ёзмайди; daily_digest_state — клиентга ёпиқ; settings/daily_digest (тестер
 * телефонлари) — фақат админ ўқийди, клиентдан ҳеч ким ёзмайди.
 *
 *   firebase emulators:exec --only firestore --project demo-daily-digest-rules "node test/daily_digest_rules.test.js"
 */
'use strict';
const path = require('path');
const fs = require('fs');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');

const RULES_PATH = process.env.RULES_PATH || path.join(__dirname, '..', '..', 'firestore.rules');
const [HOST, PORT] = (process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8080').split(':');
const USER = '998901000001';
const ADMIN = '998909990001';
const SUPER = '998909990002';
const DIST = 'district_digest/gurlan';
const NAT = 'district_digest_meta/national';
const STATE = 'daily_digest_state/main';
const CFG = 'settings/daily_digest';

async function main() {
  const testEnv = await initializeTestEnvironment({
    projectId: 'demo-daily-digest-rules',
    firestore: { rules: fs.readFileSync(RULES_PATH, 'utf8'), host: HOST, port: Number(PORT) },
  });
  console.log(`rules: ${RULES_PATH}`);
  const results = [];
  const check = async (n, fn) => {
    try { await fn(); results.push(true); console.log(`PASS - ${n}`); } catch (e) { results.push(false); console.log(`FAIL - ${n} :: ${e.message}`); }
  };
  const ctx = (phone) => testEnv.authenticatedContext(`uid_${phone}`, { phone_number: `+${phone}` }).firestore();
  const anonSession = () => testEnv.authenticatedContext('anon_uid_1', { firebase: { sign_in_provider: 'anonymous' } }).firestore();
  const noAuth = () => testEnv.unauthenticatedContext().firestore();
  const counts = { districtId: 'gurlan', schema: 1, windowHours: 24, news: { ads: 3 }, opportunities: { jobs: 2 } };

  await testEnv.clearFirestore();
  await testEnv.withSecurityRulesDisabled(async (c) => {
    const db = c.firestore();
    await db.doc(`users/${USER}`).set({ role: 'user' });
    await db.doc(`users/${ADMIN}`).set({ role: 'admin' });
    await db.doc(`users/${SUPER}`).set({ role: 'superadmin' });
    await db.doc(DIST).set(counts);
    await db.doc(NAT).set({ scope: 'national', schema: 1, news: {}, opportunities: { wholesale: 4 } });
    await db.doc(STATE).set({ hashes: { gurlan: 'abc' }, lastPeriodKey: 1 });
    await db.doc(CFG).set({ stage: 'internal', internalPhones: [USER], version: 1 });
    await db.doc('settings/app').set({ platformDeliveryFeePercent: 2 });
  });

  await check('DR1 мусбат: фойдаланувчи, админ ва аноним сессия туман ва мамлакат дайжестини ўқийди (рўйхат ҳам)', async () => {
    for (const db of [ctx(USER), ctx(ADMIN), anonSession()]) {
      await assertSucceeds(db.doc(DIST).get());
      await assertSucceeds(db.doc(NAT).get());
    }
    await assertSucceeds(ctx(USER).collection('district_digest').get());
  });

  await check('DR2 манфий: тизимга кирмаган — дайжестни ўқий олмайди', async () => {
    await assertFails(noAuth().doc(DIST).get());
    await assertFails(noAuth().doc(NAT).get());
  });

  await check('DR3 манфий: фойдаланувчи, админ, superadmin дайжестни ёза/ўчира олмайди — фақат сервер', async () => {
    for (const p of [USER, ADMIN, SUPER]) {
      const db = ctx(p);
      await assertFails(db.doc(DIST).update({ news: { ads: 999 } }));
      await assertFails(db.doc(DIST).set(counts));
      await assertFails(db.doc(DIST).delete());
      await assertFails(db.doc('district_digest/urganch').set(counts));
      await assertFails(db.doc(NAT).set({ news: {} }));
      await assertFails(db.doc(NAT).delete());
    }
    await assertFails(anonSession().doc('district_digest/xiva').set(counts));
  });

  await check('DR4 ҳолат ҳужжати (lease, хешлар) — клиентга ёпиқ (админ ҳам)', async () => {
    for (const p of [USER, ADMIN, SUPER]) {
      await assertFails(ctx(p).doc(STATE).get());
      await assertFails(ctx(p).doc(STATE).set({ leaseUntil: null }));
    }
  });

  await check('DR5 settings/daily_digest (тестер телефонлари): фойдаланувчи/аноним ўқимайди; админ ўқийди; ҳеч ким ёзмайди; бошқа созлама — аввалгидек', async () => {
    await assertFails(ctx(USER).doc(CFG).get());
    await assertFails(anonSession().doc(CFG).get());
    await assertFails(noAuth().doc(CFG).get());
    await assertSucceeds(ctx(ADMIN).doc(CFG).get());
    for (const p of [USER, ADMIN, SUPER]) {
      await assertFails(ctx(p).doc(CFG).update({ stage: 'public' }));
      await assertFails(ctx(p).doc(CFG).set({ stage: 'public' }));
      await assertFails(ctx(p).doc(CFG).delete());
    }
    await assertSucceeds(ctx(USER).doc('settings/app').get(), 'бошқа созламалар ўқилади — аввалгидек');
    await assertSucceeds(ctx(ADMIN).doc('settings/app').update({ someAdminFlag: true }), 'бошқа созламалар — аввалгидек');
  });

  await testEnv.cleanup();
  const ok = results.filter(Boolean).length;
  console.log(`\n${ok} passed, ${results.length - ok} failed`);
  process.exit(ok === results.length ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
