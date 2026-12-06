/**
 * storage.rules — `tv_clips/{ownerPhone}/{fileName}` (аудит 2026-12-07): ёзиш фақат ўз телефон папкасига
 * (12/9 рақамли алиас), видео `video/*` < 400MB, постер `image/*` < 8MB; ўчириш — эга ёки админ;
 * ўқиш — ҳаммага (лента). Аввал ҳар қандай кирган фойдаланувчи бегона папкага ёзиб/ўчирарди.
 *
 *   firebase emulators:exec --config <cfg> --only firestore,storage \
 *     --project demo-storage-tv-clips "node functions/test/storage_tv_clips_rules.test.js"
 */
'use strict';
const fs = require('fs');
const path = require('path');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');

const ROOT = path.join(__dirname, '..', '..');
const [FS_HOST, FS_PORT] = (process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18180').split(':');
const [ST_HOST, ST_PORT] = (process.env.FIREBASE_STORAGE_EMULATOR_HOST || '127.0.0.1:19199').split(':');

const OWNER = '998911000011';
const OTHER = '998911000012';
const ADMIN = '998901110010';
const CLIP = `tv_clips/${OWNER}/1700000000000_abcd1234.mp4`;
const POSTER = `tv_clips/${OWNER}/poster_1700000000000_abcd1234.jpg`;

const results = [];
async function check(name, fn) {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.message}`);
  }
}

async function main() {
  const env = await initializeTestEnvironment({
    projectId: process.env.GCLOUD_PROJECT || 'demo-storage-tv-clips',
    firestore: { rules: fs.readFileSync(path.join(ROOT, 'firestore.rules'), 'utf8'), host: FS_HOST, port: Number(FS_PORT) },
    storage: { rules: fs.readFileSync(path.join(ROOT, 'storage.rules'), 'utf8'), host: ST_HOST, port: Number(ST_PORT) },
  });
  const seed = async () => env.withSecurityRulesDisabled(async (ctx) => {
    await ctx.firestore().collection('users').doc(ADMIN).set({ role: 'admin' });
    await ctx.storage().ref(CLIP).put(new Uint8Array(16), { contentType: 'video/mp4' });
    await ctx.storage().ref(POSTER).put(new Uint8Array(16), { contentType: 'image/jpeg' });
  });
  await seed();

  const as = (p) => env.authenticatedContext(`uid_${p}`, { phone_number: `+${p}` }).storage();
  const anonSession = () => env.authenticatedContext('anon1', {}).storage();
  const unauth = () => env.unauthenticatedContext().storage();
  const put = (st, p, type, size = 1024) => st.ref(p).put(new Uint8Array(size), { contentType: type });

  await check('ўқиш ҳаммага (лента, кирмаган ҳам)', async () => {
    await assertSucceeds(unauth().ref(CLIP).getDownloadURL());
    await assertSucceeds(as(OTHER).ref(POSTER).getMetadata());
  });
  await check('эга: ўз папкасига видео (video/mp4, video/mov — илова `video/$ext`) ва постер (image/jpeg) ёзади; 9 рақамли папка ҳам', async () => {
    await assertSucceeds(put(as(OWNER), `tv_clips/${OWNER}/1_a.mp4`, 'video/mp4'));
    await assertSucceeds(put(as(OWNER), `tv_clips/${OWNER}/1_b.mov`, 'video/mov'));
    await assertSucceeds(put(as(OWNER), `tv_clips/${OWNER}/poster_1_a.jpg`, 'image/jpeg'));
    await assertSucceeds(put(as(OWNER), `tv_clips/${OWNER.slice(3)}/1_c.mp4`, 'video/mp4'));
  });
  await check('бегона фойдаланувчи, аноним сессия, кирмаган — бегона папкага ЁЗОЛМАЙДИ', async () => {
    await assertFails(put(as(OTHER), `tv_clips/${OWNER}/evil.mp4`, 'video/mp4'));
    await assertFails(put(as(OTHER), CLIP, 'video/mp4')); // устидан ёзиш
    await assertFails(put(anonSession(), `tv_clips/${OWNER}/evil.mp4`, 'video/mp4'));
    await assertFails(put(unauth(), `tv_clips/${OWNER}/evil.mp4`, 'video/mp4'));
    await assertFails(put(as(ADMIN), `tv_clips/${OWNER}/admin.mp4`, 'video/mp4')); // админ ҳам бегона папкага ёзмайди
  });
  await check('тур ва ҳажм: видео/расм бўлмаган — рад; постер ≥ 8MB — рад, 8MB дан кам — ўтади', async () => {
    await assertFails(put(as(OWNER), `tv_clips/${OWNER}/x.html`, 'text/html'));
    await assertFails(put(as(OWNER), `tv_clips/${OWNER}/x.apk`, 'application/vnd.android.package-archive'));
    await assertFails(put(as(OWNER), `tv_clips/${OWNER}/big.jpg`, 'image/jpeg', 8 * 1024 * 1024));
    await assertSucceeds(put(as(OWNER), `tv_clips/${OWNER}/ok.jpg`, 'image/jpeg', 8 * 1024 * 1024 - 1));
    await assertSucceeds(put(as(OWNER), `tv_clips/${OWNER}/mid.mp4`, 'video/mp4', 9 * 1024 * 1024)); // видеога 8MB чегара эмас
  });
  await check('ўчириш: бегона ва аноним — рад; эга ва админ — ўтади', async () => {
    await assertFails(as(OTHER).ref(CLIP).delete());
    await assertFails(anonSession().ref(CLIP).delete());
    await assertFails(unauth().ref(CLIP).delete());
    await assertSucceeds(as(OWNER).ref(CLIP).delete());
    await assertSucceeds(as(ADMIN).ref(POSTER).delete());
  });

  await env.cleanup();
  const passed = results.filter(Boolean).length;
  console.log(`\n${passed}/${results.length} passed`);
  process.exit(passed === results.length ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
