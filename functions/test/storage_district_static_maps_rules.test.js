/**
 * storage.rules — `district_static_maps/{kind}/{fileName}` (эга 2026-12-06): ўқиш фақат кирган
 * фойдаланувчига (аввалги `evStaticMap` ID токен талаби каби); ёзиш/ўчириш ҳеч кимга (фақат
 * `districtStaticMapsDaily`, Admin SDK).
 *
 * Storage + Firestore emulator БИРГА (алоҳида config, портлар > 15000):
 *   firebase emulators:exec --config <cfg> --only firestore,storage \
 *     --project demo-storage-dsm "node functions/test/storage_district_static_maps_rules.test.js"
 */
'use strict';
const fs = require('fs');
const path = require('path');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');

const ROOT = path.join(__dirname, '..', '..');
const [FS_HOST, FS_PORT] = (process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18180').split(':');
const [ST_HOST, ST_PORT] = (process.env.FIREBASE_STORAGE_EMULATOR_HOST || '127.0.0.1:19199').split(':');

const USER = '998911000001';
const ADMIN = '998901110000';
const FILE = 'district_static_maps/realty/gurlan.png';

const results = [];
async function check(name, fn) {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.message}`);
  }
}

async function main() {
  const env = await initializeTestEnvironment({
    projectId: process.env.GCLOUD_PROJECT || 'demo-storage-dsm',
    firestore: { rules: fs.readFileSync(path.join(ROOT, 'firestore.rules'), 'utf8'), host: FS_HOST, port: Number(FS_PORT) },
    storage: { rules: fs.readFileSync(path.join(ROOT, 'storage.rules'), 'utf8'), host: ST_HOST, port: Number(ST_PORT) },
  });
  await env.withSecurityRulesDisabled(async (ctx) => {
    await ctx.firestore().collection('users').doc(ADMIN).set({ role: 'admin' });
    await ctx.storage().ref(FILE).put(new Uint8Array([0x89, 0x50, 0x4e, 0x47]), { contentType: 'image/png' });
  });

  const as = (p) => env.authenticatedContext(`uid_${p}`, { phone_number: `+${p}` }).storage();
  const anonSession = () => env.authenticatedContext('anon1', {}).storage();
  const unauth = () => env.unauthenticatedContext().storage();
  const png = new Uint8Array(1024);
  const put = (st, p) => st.ref(p).put(png, { contentType: 'image/png' });

  await check('кирган (телефонли ва аноним сессия) — ўқийди', async () => {
    await assertSucceeds(as(USER).ref(FILE).getDownloadURL());
    await assertSucceeds(anonSession().ref(FILE).getMetadata());
  });
  await check('кирмаган — ўқиёлмайди', async () => {
    await assertFails(unauth().ref(FILE).getDownloadURL());
    await assertFails(unauth().ref(FILE).getMetadata());
  });
  await check('ҳеч ким ёзолмайди/ўчиролмайди — фойдаланувчи, админ (каталог роли), кирмаган', async () => {
    await assertFails(put(as(USER), FILE));
    await assertFails(put(as(USER), 'district_static_maps/realty/new.png'));
    await assertFails(put(as(ADMIN), FILE));
    await assertFails(put(unauth(), FILE));
    await assertFails(as(USER).ref(FILE).delete());
    await assertFails(as(ADMIN).ref(FILE).delete());
  });
  await check('чуқурроқ йўл қоидага тушмайди (умумий deny)', async () => {
    await assertFails(as(USER).ref('district_static_maps/realty/x/y.png').getMetadata());
  });

  await env.cleanup();
  const passed = results.filter(Boolean).length;
  console.log(`\n${passed}/${results.length} passed`);
  process.exit(passed === results.length ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
