/**
 * Лента builder'и ҳужжатлари (1-тўлқин, эга 2026-12-14) — Firestore rules: `server_config/tv_feed_meta`
 * (саҳифа хешлари, имзо) ва `server_config/tv_feed_dirty` (клип ўзгариш белгиси) — клиентга ЁПИҚ.
 * Клиент белгини ёза олса, builder'ни керагидан кўп ишлатар (ёки мета орқали скипни бузар эди).
 * Фақат Admin SDK (builder, `onTvClipSocialPublish`).
 *
 *   firebase emulators:exec --only firestore --project demo-tv-feed-rules \
 *     "node test/tv_feed_meta_rules.test.js"
 */
'use strict';
const path = require('path');
const fs = require('fs');
const { initializeTestEnvironment, assertFails } = require('@firebase/rules-unit-testing');

const RULES_PATH = path.join(__dirname, '..', '..', 'firestore.rules');
const EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
const [HOST, PORT] = EMULATOR_HOST.split(':');
const PROJECT = process.env.GCLOUD_PROJECT || 'demo-tv-feed-rules';

const SUPER = '998901110001';
const ADMIN = '998901110002';
const USER = '998901110005';
const DOCS = [['server_config', 'tv_feed_meta'], ['server_config', 'tv_feed_dirty']];

async function main() {
  const testEnv = await initializeTestEnvironment({
    projectId: PROJECT,
    firestore: { rules: fs.readFileSync(RULES_PATH, 'utf8'), host: HOST, port: Number(PORT) },
  });
  const results = [];
  async function check(name, fn) {
    try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
      results.push(false); console.log(`FAIL - ${name} :: ${e.message}`);
    }
  }
  await testEnv.clearFirestore();
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await db.collection('users').doc(SUPER).set({ role: 'superadmin' });
    await db.collection('users').doc(ADMIN).set({ role: 'admin' });
    await db.collection('users').doc(USER).set({ role: 'user' });
    await db.doc('server_config/tv_feed_meta').set({ v: 1, marker: '1|1', pages: { 'feed/v1/g/all/p1.json': 'h' } });
    await db.doc('server_config/tv_feed_dirty').set({ seq: 1 });
  });
  const as = (p) => testEnv.authenticatedContext(`uid_${p}`, { phone_number: `+${p}` }).firestore();
  const who = [testEnv.unauthenticatedContext().firestore(), ...[SUPER, ADMIN, USER].map(as)];

  await check('R1 hech kim o‘qiy olmaydi (get/list) — superadmin ham', async () => {
    for (const db of who) {
      for (const [c, id] of DOCS) await assertFails(db.collection(c).doc(id).get());
      await assertFails(db.collection('server_config').limit(5).get());
    }
  });
  await check('R2 yozish (set/merge/delete) yopiq — belgini klient oshira olmaydi', async () => {
    for (const db of who) {
      for (const [c, id] of DOCS) {
        await assertFails(db.collection(c).doc(id).set({ seq: 99 }, { merge: true }));
        await assertFails(db.collection(c).doc(id).delete());
      }
    }
  });

  await testEnv.cleanup();
  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed}/${results.length} passed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
