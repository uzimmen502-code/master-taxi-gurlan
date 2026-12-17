/**
 * «Бугун AVA'да» (эга 2026-12-17) — firestore.rules: district_digest / district_digest_meta — тизимга кирган ҳар ким
 * (аноним сессия ҳам) битта ҳужжатни ўқийди (get), рўйхат — фақат админ, ҳеч ким ёзмайди; daily_digest_state ва
 * соатлик пақирлар — клиентга ёпиқ; settings/daily_digest (тестер телефонлари) — фақат админ ўқийди, клиентдан ҳеч
 * ким ёзмайди.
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
const HOUR = 'daily_digest_state/main/hours/492000';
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
    await db.doc(STATE).set({ hashes: { gurlan: 'abc' }, cursorHour: 492000, hours: [492000] });
    await db.doc(HOUR).set({ hour: 492000, districts: { gurlan: counts } });
    await db.doc(CFG).set({ stage: 'internal', internalPhones: [USER], version: 1 });
    await db.doc('settings/app').set({ platformDeliveryFeePercent: 2 });
  });

  await check('DR1 мусбат: фойдаланувчи, админ ва аноним сессия туман ва мамлакат дайжестини id бўйича ўқийди', async () => {
    for (const db of [ctx(USER), ctx(ADMIN), anonSession()]) {
      await assertSucceeds(db.doc(DIST).get());
      await assertSucceeds(db.doc(NAT).get());
      await assertSucceeds(db.doc('district_digest/xiva').get()); // йўқ ҳужжат — илова учун «янгилик йўқ»
    }
  });

  await check('DR2 манфий: тизимга кирмаган — дайжестни ўқий олмайди', async () => {
    await assertFails(noAuth().doc(DIST).get());
    await assertFails(noAuth().doc(NAT).get());
  });

  await check('DR3 рўйхат (206 ўқиш): фойдаланувчи/аноним — йўқ, админ — бор', async () => {
    await assertFails(ctx(USER).collection('district_digest').get());
    await assertFails(anonSession().collection('district_digest').get());
    await assertFails(ctx(USER).collection('district_digest_meta').get());
    await assertSucceeds(ctx(ADMIN).collection('district_digest').get());
  });

  await check('DR4 манфий: фойдаланувчи, админ, superadmin дайжестни ёза/ўчира олмайди — фақат сервер', async () => {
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

  await check('DR5 ҳолат ҳужжати ва соатлик пақирлар (lease, курсор, хешлар) — клиентга ёпиқ (админ ҳам)', async () => {
    for (const p of [USER, ADMIN, SUPER]) {
      await assertFails(ctx(p).doc(STATE).get());
      await assertFails(ctx(p).doc(STATE).set({ leaseUntil: null }));
      await assertFails(ctx(p).doc(HOUR).get());
      await assertFails(ctx(p).doc(HOUR).set({ hour: 1 }));
      await assertFails(ctx(p).collection('daily_digest_state/main/hours').get());
    }
  });

  await check('DR6 settings/daily_digest (тестер телефонлари): фойдаланувчи/аноним ўқимайди; админ ўқийди; ҳеч ким ёзмайди; бошқа созлама — аввалгидек', async () => {
    await assertFails(ctx(USER).doc(CFG).get());
    await assertFails(anonSession().doc(CFG).get());
    await assertFails(noAuth().doc(CFG).get());
    await assertSucceeds(ctx(ADMIN).doc(CFG).get());
    for (const p of [USER, ADMIN, SUPER]) {
      await assertFails(ctx(p).doc(CFG).update({ stage: 'public' }));
      await assertFails(ctx(p).doc(CFG).set({ stage: 'public' }));
      await assertFails(ctx(p).doc(CFG).delete());
    }
    await assertSucceeds(ctx(USER).doc('settings/app').get());
    await assertSucceeds(ctx(ADMIN).doc('settings/app').update({ someAdminFlag: true }));
  });

  await check('DR7 shop_stats_total (кўришлар «жами», эга 2026-12-17): ҳеч ким ўқимайди/ёзмайди (эга ҳам — getMyDigest орқали); кунлик shop_stats — аввалгидек', async () => {
    await testEnv.withSecurityRulesDisabled(async (c) => {
      await c.firestore().doc(`shop_stats_total/${USER}`).set({ ownerPhone: USER, shopViews: 5, productViews: 1, throughDay: '20261216' });
      await c.firestore().doc(`shop_stats/${USER}_20261217`).set({ ownerPhone: USER, day: '20261217', shopViews: 2 });
    });
    for (const db of [ctx(USER), ctx(ADMIN), ctx(SUPER), anonSession(), noAuth()]) {
      await assertFails(db.doc(`shop_stats_total/${USER}`).get());
      await assertFails(db.collection('shop_stats_total').get());
      await assertFails(db.doc(`shop_stats_total/${USER}`).set({ shopViews: 999999 }));
      await assertFails(db.doc(`shop_stats_total/${USER}`).update({ shopViews: 999999 }));
      await assertFails(db.doc(`shop_stats_total/${USER}`).delete());
    }
    await assertSucceeds(ctx(USER).doc(`shop_stats/${USER}_20261217`).get());
    await assertFails(ctx(ADMIN).doc(`shop_stats/${USER}_20261217`).get());
  });

  await testEnv.cleanup();
  const ok = results.filter(Boolean).length;
  console.log(`\n${ok} passed, ${results.length - ok} failed`);
  process.exit(ok === results.length ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
