/**
 * «Нарх воситалари» 1-босқич (эга 2026-12-13) — firestore.rules: sm_price_index / sm_price_index_groups — тизимга кирган
 * фойдаланувчи ўқийди, ҳеч ким ёзмайди; кунлик нусха (days) — фақат сервер; sm_price_flags — фақат админ ўқийди;
 * settings/sm_price_index (шубҳали нарх чегараси) — клиентдан ҳеч ким ёзмайди (админ ҳам — audit'сиз ўзгармасин).
 *
 *   firebase emulators:exec --only firestore --project demo-sm-price-index-rules "node test/sm_price_index_rules.test.js"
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
const REGION = 'sm_price_index/xorazm';
const DAY = 'sm_price_index/xorazm/days/2026-12-14';
const GROUP = 'sm_price_index_groups/rice';
const FLAG = 'sm_price_flags/p_typo';
const CFG = 'settings/sm_price_index';

async function main() {
  const testEnv = await initializeTestEnvironment({
    projectId: 'demo-sm-price-index-rules',
    firestore: { rules: fs.readFileSync(RULES_PATH, 'utf8'), host: HOST, port: Number(PORT) },
  });
  console.log(`rules: ${RULES_PATH}`);
  const results = [];
  const check = async (n, fn) => {
    try { await fn(); results.push(true); console.log(`PASS - ${n}`); } catch (e) { results.push(false); console.log(`FAIL - ${n} :: ${e.message}`); }
  };
  const ctx = (phone) => testEnv.authenticatedContext(`uid_${phone}`, { phone_number: `+${phone}` }).firestore();
  const anon = () => testEnv.unauthenticatedContext().firestore();
  const row = { g: 'rice', v: '', u: 'kg', p: 16000, n: 3, id: 'p1' };

  await testEnv.clearFirestore();
  await testEnv.withSecurityRulesDisabled(async (c) => {
    const db = c.firestore();
    await db.doc(`users/${USER}`).set({ role: 'user' });
    await db.doc(`users/${ADMIN}`).set({ role: 'admin' });
    await db.doc(`users/${SUPER}`).set({ role: 'superadmin' });
    await db.doc(REGION).set({ regionId: 'xorazm', day: '2026-12-14', schema: 1, rows: [row], lowDataBelow: 2 });
    await db.doc(DAY).set({ regionId: 'xorazm', day: '2026-12-14', schema: 1, rows: [row] });
    await db.doc(GROUP).set({ groupId: 'rice', day: '2026-12-14', schema: 1, rows: [{ ...row, r: 'xorazm' }], lowDataBelow: 2 });
    await db.doc(FLAG).set({ productId: 'p_typo', status: 'open', active: true, price: 1600, medianX2: 32500 });
    await db.doc(CFG).set({ outlierPct: 50 });
    await db.doc('settings/app').set({ platformDeliveryFeePercent: 2 });
    await db.doc('platform_products/p1').set({ smGroupId: 'rice', price: 16000 });
  });

  await check('RP1 мусбат: тизимга кирган фойдаланувчи ва админ вилоят ва гуруҳ индексини ўқийди', async () => {
    for (const p of [USER, ADMIN]) {
      await assertSucceeds(ctx(p).doc(REGION).get());
      await assertSucceeds(ctx(p).doc(GROUP).get());
    }
    await assertSucceeds(ctx(USER).collection('sm_price_index').get());
  });

  await check('RP2 манфий: кирмаган (аноним) — индексни ўқий олмайди; каталог (platform_products) аввалгидек очиқ', async () => {
    await assertFails(anon().doc(REGION).get());
    await assertFails(anon().doc(GROUP).get());
    await assertSucceeds(anon().doc('platform_products/p1').get());
  });

  await check('RP3 манфий: фойдаланувчи, админ, superadmin индексни ёза/ўчира олмайди — фақат сервер', async () => {
    for (const p of [USER, ADMIN, SUPER]) {
      const db = ctx(p);
      await assertFails(db.doc(REGION).update({ rows: [] }));
      await assertFails(db.doc(REGION).set({ rows: [{ ...row, p: 1 }] }));
      await assertFails(db.doc(REGION).delete());
      await assertFails(db.doc('sm_price_index/fargona').set({ rows: [] }));
      await assertFails(db.doc(GROUP).update({ rows: [] }));
      await assertFails(db.doc(GROUP).delete());
    }
  });

  await check('RP4 кунлик нусха (days) — фақат сервер: ўқиш ҳам, ёзиш ҳам йўқ (админ ҳам)', async () => {
    for (const p of [USER, ADMIN]) {
      await assertFails(ctx(p).doc(DAY).get());
      await assertFails(ctx(p).doc(DAY).set({ rows: [] }));
      await assertFails(ctx(p).doc(DAY).delete());
    }
  });

  await check('RP5 шубҳали нархлар (sm_price_flags): фойдаланувчи ва аноним ўқимайди; админ/superadmin ўқийди; ҳеч ким ёзмайди', async () => {
    await assertFails(ctx(USER).doc(FLAG).get());
    await assertFails(anon().doc(FLAG).get());
    await assertSucceeds(ctx(ADMIN).doc(FLAG).get());
    await assertSucceeds(ctx(SUPER).doc(FLAG).get());
    for (const p of [USER, ADMIN, SUPER]) {
      await assertFails(ctx(p).doc(FLAG).update({ status: 'ok' }));
      await assertFails(ctx(p).doc('sm_price_flags/new').set({ status: 'open' }));
      await assertFails(ctx(p).doc(FLAG).delete());
    }
  });

  await check('RP6 settings/sm_price_index: админ ва superadmin ҳам ёзмайди (аудитсиз чегара ўзгармасин); бошқа созлама — аввалгидек', async () => {
    for (const p of [ADMIN, SUPER]) {
      await assertFails(ctx(p).doc(CFG).update({ outlierPct: 10 }));
      await assertFails(ctx(p).doc(CFG).set({ outlierPct: 90 }));
    }
    await assertFails(ctx(USER).doc(CFG).set({ enabled: false }));
    await assertSucceeds(ctx(ADMIN).doc('settings/app').update({ someAdminFlag: true }), 'бошқа созламалар — аввалгидек');
  });

  await testEnv.cleanup();
  const ok = results.filter(Boolean).length;
  console.log(`\n${ok} passed, ${results.length - ok} failed`);
  process.exit(ok === results.length ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
