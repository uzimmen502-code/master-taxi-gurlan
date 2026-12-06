/**
 * storage.rules — `logistics/{uploaderId}/{fileName}` (S3, аудит 2026-12-07): handover далил расмини SDK
 * орқали фақат юкловчининг ўзи ва админ ўқийди. Буюртма тарафлари сервер сақлаган download URL (token)
 * орқали кўради — у Storage қоидасини четлаб ўтади (кўриш бузилмайди). Ёзиш/ўчириш қоидаси ўзгармаган.
 *
 * Storage + Firestore emulator БИРГА (алоҳида config, портлар > 15000):
 *   firebase emulators:exec --config <cfg> --only firestore,storage \
 *     --project demo-storage-logistics "node functions/test/storage_logistics_rules.test.js"
 */
'use strict';
const fs = require('fs');
const path = require('path');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');

const ROOT = path.join(__dirname, '..', '..');
const [FS_HOST, FS_PORT] = (process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18180').split(':');
const [ST_HOST, ST_PORT] = (process.env.FIREBASE_STORAGE_EMULATOR_HOST || '127.0.0.1:19199').split(':');

const COURIER = '998911000001';
const OTHER = '998911000002';
const ADMIN = '998901110000';
const FINANCE = '998901110001';
const FILE = `logistics/${COURIER}/sh1_1700000000000_abc123.jpg`;
const FILE9 = `logistics/${COURIER.slice(3)}/sh1_old.jpg`; // эски 9 рақамли папка

const results = [];
async function check(name, fn) {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.message}`);
  }
}

async function main() {
  const env = await initializeTestEnvironment({
    projectId: process.env.GCLOUD_PROJECT || 'demo-storage-logistics',
    firestore: { rules: fs.readFileSync(path.join(ROOT, 'firestore.rules'), 'utf8'), host: FS_HOST, port: Number(FS_PORT) },
    storage: { rules: fs.readFileSync(path.join(ROOT, 'storage.rules'), 'utf8'), host: ST_HOST, port: Number(ST_PORT) },
  });
  const jpg = new Uint8Array([0xff, 0xd8, 0xff, 0xe0]);
  await env.withSecurityRulesDisabled(async (ctx) => {
    await ctx.firestore().collection('users').doc(ADMIN).set({ role: 'admin' });
    await ctx.firestore().collection('users').doc(FINANCE).set({ role: 'finance' });
    await ctx.firestore().collection('users').doc(OTHER).set({ role: 'user' });
    await ctx.storage().ref(FILE).put(jpg, { contentType: 'image/jpeg' });
    await ctx.storage().ref(FILE9).put(jpg, { contentType: 'image/jpeg' });
  });

  const as = (p) => env.authenticatedContext(`uid_${p}`, { phone_number: `+${p}` }).storage();
  const anonSession = () => env.authenticatedContext('anon1', {}).storage();
  const unauth = () => env.unauthenticatedContext().storage();
  const img = new Uint8Array(1024);
  const put = (st, p, type = 'image/jpeg') => st.ref(p).put(img, { contentType: type });

  await check('юкловчи ўз расмини ўқийди (getDownloadURL — илова юклагач шуни чақиради), 9 рақамли эски папкаси ҳам', async () => {
    await assertSucceeds(as(COURIER).ref(FILE).getDownloadURL());
    await assertSucceeds(as(COURIER).ref(FILE).getMetadata());
    await assertSucceeds(as(COURIER).ref(FILE9).getDownloadURL());
  });
  await check('админ ва каталог роли (finance) ўқийди', async () => {
    await assertSucceeds(as(ADMIN).ref(FILE).getDownloadURL());
    await assertSucceeds(as(FINANCE).ref(FILE).getMetadata());
  });
  await check('S3: бегона фойдаланувчи, аноним сессия, кирмаган — ЎҚИЁЛМАЙДИ (аввал кирганлар ўқирди)', async () => {
    await assertFails(as(OTHER).ref(FILE).getDownloadURL());
    await assertFails(as(OTHER).ref(FILE).getMetadata());
    await assertFails(anonSession().ref(FILE).getDownloadURL());
    await assertFails(unauth().ref(FILE).getDownloadURL());
  });
  await check('S3: бегона папкани рўйхатлаш (list) — рад; ўз папкаси — рухсат', async () => {
    await assertFails(as(OTHER).ref(`logistics/${COURIER}`).listAll());
    await assertFails(anonSession().ref(`logistics/${COURIER}`).listAll());
    await assertSucceeds(as(COURIER).ref(`logistics/${COURIER}`).listAll());
  });
  await check('ёзиш ўзгармаган: ўз папкаси, ≤8MB, фақат расм; бегона папка ва расм бўлмаган — рад; ўчириш ҳеч кимга', async () => {
    await assertSucceeds(put(as(COURIER), `logistics/${COURIER}/sh2_new.jpg`));
    await assertFails(put(as(OTHER), `logistics/${COURIER}/sh2_fake.jpg`));
    await assertFails(put(as(COURIER), `logistics/${COURIER}/doc.pdf`, 'application/pdf'));
    await assertFails(as(COURIER).ref(FILE).delete());
    await assertFails(as(ADMIN).ref(FILE).delete());
  });

  await env.cleanup();
  const passed = results.filter(Boolean).length;
  console.log(`\n${passed}/${results.length} passed`);
  process.exit(passed === results.length ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
