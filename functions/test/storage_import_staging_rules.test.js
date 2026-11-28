/**
 * storage.rules — `import_staging/{uid}/{batchId}/{fileName}` («Расмларни оммавий юклаш», эга 2026-11-29):
 * фақат эгаси (папка = токендаги телефон), ≤ 10 МБ, image/jpeg|png|webp, папка = clientRequestId шакли; ўқиш ЁПИҚ.
 * Ҳамда: `wholesale_receipts` блоки (жонли ruleset e02d29aa билан тенглаштирилди) ишлайди.
 *
 *   firebase emulators:exec --config <cfg> --only firestore,storage \
 *     --project demo-storage-staging "node functions/test/storage_import_staging_rules.test.js"
 */
'use strict';
const fs = require('fs');
const path = require('path');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');

const ROOT = path.join(__dirname, '..', '..');
const [FS_HOST, FS_PORT] = (process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18180').split(':');
const [ST_HOST, ST_PORT] = (process.env.FIREBASE_STORAGE_EMULATOR_HOST || '127.0.0.1:19199').split(':');

const OWNER = '998911200001';
const OTHER = '998911200002';
const RID = 'bi-abcdefgh12';

const results = [];
async function check(name, fn) {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.message}`);
  }
}

async function main() {
  const env = await initializeTestEnvironment({
    projectId: process.env.GCLOUD_PROJECT || 'demo-storage-staging',
    firestore: { rules: fs.readFileSync(path.join(ROOT, 'firestore.rules'), 'utf8'), host: FS_HOST, port: Number(FS_PORT) },
    storage: { rules: fs.readFileSync(path.join(ROOT, 'storage.rules'), 'utf8'), host: ST_HOST, port: Number(ST_PORT) },
  });
  await env.withSecurityRulesDisabled(async (ctx) => {
    await ctx.storage().ref(`import_staging/${OWNER}/${RID}/seed.jpg`).put(new Uint8Array([1, 2, 3]), { contentType: 'image/jpeg' });
  });

  const as = (p) => env.authenticatedContext(`uid_${p}`, { phone_number: `+${p}` }).storage();
  const noPhone = () => env.authenticatedContext('anon_x', {}).storage();
  const unauth = () => env.unauthenticatedContext().storage();
  const img = new Uint8Array(1024);
  const put = (st, p, data = img, contentType = 'image/jpeg') => st.ref(p).put(data, { contentType });
  const base = `import_staging/${OWNER}/${RID}`;

  await check('egasi o\'z papkasiga JPG/PNG/WebP yuklaydi; qayta yuklash (retry) ham', async () => {
    await assertSucceeds(put(as(OWNER), `${base}/A-1.jpg`));
    await assertSucceeds(put(as(OWNER), `${base}/A-1_2.png`, img, 'image/png'));
    await assertSucceeds(put(as(OWNER), `${base}/A-1_3.webp`, img, 'image/webp'));
    await assertSucceeds(put(as(OWNER), `${base}/A-1.jpg`));
  });
  await check('boshqa telefon, telefonsiz token, loginsiz — rad', async () => {
    await assertFails(put(as(OTHER), `${base}/x.jpg`));
    await assertFails(put(noPhone(), `${base}/x.jpg`));
    await assertFails(put(unauth(), `${base}/x.jpg`));
    await assertFails(put(as(OWNER), `import_staging/${OWNER.slice(3)}/${RID}/x.jpg`), '9 xonali alias ham rad (server callerPhone bilan aynan)');
  });
  await check('tur / hajm / papka shakli: gif, zip, pdf, >10 MB, 0 bayt, qisqa batchId — rad; aynan 10 MB — o\'tadi', async () => {
    await assertFails(put(as(OWNER), `${base}/a.gif`, img, 'image/gif'));
    await assertFails(put(as(OWNER), `${base}/a.zip`, img, 'application/zip'));
    await assertFails(put(as(OWNER), `${base}/a.pdf`, img, 'application/pdf'));
    await assertFails(put(as(OWNER), `${base}/big.jpg`, new Uint8Array(10 * 1024 * 1024 + 1)));
    await assertFails(put(as(OWNER), `${base}/empty.jpg`, new Uint8Array(0)));
    await assertFails(put(as(OWNER), `import_staging/${OWNER}/short/a.jpg`));
    await assertSucceeds(put(as(OWNER), `${base}/max.jpg`, new Uint8Array(10 * 1024 * 1024)));
  });
  await check('o\'qish — hech kimga (egasi ham) yopiq', async () => {
    await assertFails(as(OWNER).ref(`${base}/seed.jpg`).getDownloadURL());
    await assertFails(unauth().ref(`${base}/seed.jpg`).getDownloadURL());
  });
  await check('o\'chirish — faqat egasi', async () => {
    await assertFails(as(OTHER).ref(`${base}/seed.jpg`).delete());
    await assertSucceeds(as(OWNER).ref(`${base}/seed.jpg`).delete());
  });
  await check('wholesale_receipts (jonli blok): xaridor o\'z papkasiga yuklaydi, begona — rad', async () => {
    await assertSucceeds(put(as(OWNER), `wholesale_receipts/${OWNER}/ord1/r.jpg`));
    await assertFails(put(as(OTHER), `wholesale_receipts/${OWNER}/ord1/r2.jpg`));
  });

  await env.cleanup();
  const passed = results.filter(Boolean).length;
  console.log(`\n${passed}/${results.length} passed`);
  process.exit(passed === results.length ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
