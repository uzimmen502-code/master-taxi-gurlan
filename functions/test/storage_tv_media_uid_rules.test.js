/**
 * Телефонсиз юклаш папкалари (эга 2026-12-15 «ҳа, қил»: оммавий AVAGram лентасида телефон бўлмасин) — storage.rules
 * `tv_clips_u/{uid}/`, `tv_profile_u/{uid}/` ва firestore.rules `tvClipOwnMediaUrlOk` (uid URL) + `mediaRelocatedAt`
 * қулфи. Rules ўзгариши ПАТЧ сифатида (жонли rules манбаи — бошқа worktree): патчни қўллаб, шу тестни ишга туширинг.
 *
 *   STORAGE_RULES_FILE=<патчланган storage.rules> RULES_FILE=<патчланган firestore.rules> \
 *   firebase emulators:exec --only firestore,storage --project demo-<id> --config <cfg> \
 *     "node test/storage_tv_media_uid_rules.test.js"
 */
'use strict';
const fs = require('fs');
const path = require('path');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');
const { serverTimestamp } = require('firebase/firestore');

const ROOT = path.join(__dirname, '..', '..');
const STORAGE_RULES = process.env.STORAGE_RULES_FILE || path.join(ROOT, 'storage.rules');
const FS_RULES = process.env.RULES_FILE || path.join(ROOT, 'firestore.rules');
const [FS_HOST, FS_PORT] = (process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18180').split(':');
const [ST_HOST, ST_PORT] = (process.env.FIREBASE_STORAGE_EMULATOR_HOST || '127.0.0.1:19199').split(':');

const OWNER = '998911000011';
const OTHER = '998911000012';
const ADMIN = '998901110010';
const UID = 'Xq7PzR2mK9bT4wLs8VnD3cYh1J0a';
const UID_OTHER = 'Bv5NcE1rQ8tW3yUi6oPa2sDf7GhK';
const UID_ADMIN = 'Ad9MnB2vC5xZ8lK1jH4gF7dS0aQw';
const CLIP = `tv_clips_u/${UID}/1734264000000_abcd1234.mp4`;
const AVATAR = `tv_profile_u/${UID}/avatar_1_ab.jpg`;

const results = [];
async function check(name, fn) {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.message}`);
  }
}

const dl = (p) => 'https://firebasestorage.googleapis.com/v0/b/master-taxi-gurlan.firebasestorage.app/o/' +
  `${encodeURIComponent(p)}?alt=media&token=t`;

async function main() {
  const env = await initializeTestEnvironment({
    projectId: process.env.GCLOUD_PROJECT || 'demo-tv-media-uid',
    firestore: { rules: fs.readFileSync(FS_RULES, 'utf8'), host: FS_HOST, port: Number(FS_PORT) },
    storage: { rules: fs.readFileSync(STORAGE_RULES, 'utf8'), host: ST_HOST, port: Number(ST_PORT) },
  });
  await env.withSecurityRulesDisabled(async (ctx) => {
    await ctx.firestore().collection('users').doc(ADMIN).set({ role: 'admin' });
    await ctx.firestore().collection('settings').doc('app').set({ tvAutoApprove: false });
    await ctx.storage().ref(CLIP).put(new Uint8Array(16), { contentType: 'video/mp4' });
    await ctx.storage().ref(AVATAR).put(new Uint8Array(16), { contentType: 'image/jpeg' });
  });

  const ctxOf = (uid, phone) => env.authenticatedContext(uid, phone ? { phone_number: `+${phone}` } : {});
  const owner = () => ctxOf(UID, OWNER);
  const other = () => ctxOf(UID_OTHER, OTHER);
  const admin = () => ctxOf(UID_ADMIN, ADMIN);
  const anonSameUid = () => ctxOf(UID, null); // аноним сессия: uid тенг, телефон токени йўқ
  const unauth = () => env.unauthenticatedContext();
  const put = (c, p, type, size = 1024) => c.storage().ref(p).put(new Uint8Array(size), { contentType: type });

  // ── Storage ──
  await check('S1 egasi (uid + telefon tokeni): tv_clips_u/<uid>/ — video (mp4/mov) va poster; tv_profile_u/<uid>/ — rasm', async () => {
    await assertSucceeds(put(owner(), `tv_clips_u/${UID}/1_a.mp4`, 'video/mp4'));
    await assertSucceeds(put(owner(), `tv_clips_u/${UID}/1_b.mov`, 'video/mov'));
    await assertSucceeds(put(owner(), `tv_clips_u/${UID}/poster_1_a.jpg`, 'image/jpeg'));
    await assertSucceeds(put(owner(), `tv_profile_u/${UID}/avatar_2.jpg`, 'image/jpeg'));
  });
  await check('S2 begona uid papkasiga — yo‘q (boshqa foydalanuvchi, admin ham yozmaydi)', async () => {
    await assertFails(put(other(), `tv_clips_u/${UID}/x.mp4`, 'video/mp4'));
    await assertFails(put(other(), `tv_profile_u/${UID}/x.jpg`, 'image/jpeg'));
    await assertFails(put(admin(), `tv_clips_u/${UID}/x.mp4`, 'video/mp4'));
  });
  await check('S3 anonim sessiya (uid teng, telefon tokeni yo‘q) va kirmagan — yo‘q', async () => {
    await assertFails(put(anonSameUid(), `tv_clips_u/${UID}/x.mp4`, 'video/mp4'));
    await assertFails(put(unauth(), `tv_clips_u/${UID}/x.mp4`, 'video/mp4'));
    await assertFails(put(anonSameUid(), `tv_profile_u/${UID}/x.jpg`, 'image/jpeg'));
  });
  await check('S4 tur/hajm: matn fayli — yo‘q; rasm ≥ 8MB — yo‘q (poster ham, avatar ham); avatar video — yo‘q', async () => {
    await assertFails(put(owner(), `tv_clips_u/${UID}/x.txt`, 'text/plain'));
    await assertFails(put(owner(), `tv_clips_u/${UID}/big.jpg`, 'image/jpeg', 8 * 1024 * 1024 + 1));
    await assertFails(put(owner(), `tv_profile_u/${UID}/big.jpg`, 'image/jpeg', 8 * 1024 * 1024 + 1));
    await assertFails(put(owner(), `tv_profile_u/${UID}/v.mp4`, 'video/mp4'));
  });
  await check('S5 o‘qish (get) — hammaga (lenta); papka RO‘YXATI (list) — hech kimga (uid lentada ochiq)', async () => {
    await assertSucceeds(unauth().storage().ref(CLIP).getDownloadURL());
    await assertSucceeds(other().storage().ref(AVATAR).getMetadata());
    await assertFails(unauth().storage().ref(`tv_clips_u/${UID}`).listAll());
    await assertFails(owner().storage().ref(`tv_clips_u/${UID}`).listAll());
    await assertFails(other().storage().ref(`tv_profile_u/${UID}`).listAll());
  });
  await check('S6 o‘chirish — egasi yoki admin; begona/anonim — yo‘q', async () => {
    await assertFails(other().storage().ref(CLIP).delete());
    await assertFails(anonSameUid().storage().ref(AVATAR).delete());
    await assertSucceeds(admin().storage().ref(AVATAR).delete());
    await assertSucceeds(owner().storage().ref(CLIP).delete());
  });
  await check('S7 regressiya: eski telefon papkasi avvalgidek (tv_clips/<telefon>/ — egasi yozadi, begona yo‘q)', async () => {
    await assertSucceeds(put(owner(), `tv_clips/${OWNER}/9_a.mp4`, 'video/mp4'));
    await assertFails(put(other(), `tv_clips/${OWNER}/9_b.mp4`, 'video/mp4'));
  });

  // ── Firestore: tv_clips — uid URL'и, `mediaRelocatedAt` қулфи ──
  const clip = (extra = {}) => ({
    ownerPhone: OWNER, ownerName: 'Ali', title: 'Olma', category: 'product', status: 'pending',
    videoUrl: dl(`tv_clips_u/${UID}/1_a.mp4`), posterUrl: dl(`tv_clips_u/${UID}/poster_1_a.jpg`),
    createdAt: serverTimestamp(), ...extra,
  });
  const clips = (c) => c.firestore().collection('tv_clips');
  await env.withSecurityRulesDisabled(async (ctx) => {
    await ctx.firestore().collection('tv_clips').doc('old').set({
      ownerPhone: OWNER, status: 'active', category: 'product', title: 'Eski',
      videoUrl: dl(`tv_clips/${OWNER}/1_x.mp4`), posterUrl: dl(`tv_clips/${OWNER}/poster_1_x.jpg`),
    });
  });
  await check('F1 egasi o‘z uid papkasidagi video/poster bilan klip yaratadi', () =>
    assertSucceeds(clips(owner()).doc('n1').set(clip())));
  await check('F2 BEGONA uid papkasidagi fayl bilan — yo‘q (video ham, poster ham)', async () => {
    await assertFails(clips(owner()).doc('n2').set(clip({ videoUrl: dl(`tv_clips_u/${UID_OTHER}/1_a.mp4`) })));
    await assertFails(clips(owner()).doc('n3').set(clip({ posterUrl: dl(`tv_clips_u/${UID_OTHER}/p.jpg`) })));
    // Бошқа одам ўз номидан, лекин БИЗНИНГ uid папкамиздаги файл билан — йўқ.
    await assertFails(clips(other()).doc('n4').set(clip({ ownerPhone: OTHER })));
  });
  await check('F3 regressiya: telefon papkasi URL’i bilan yaratish avvalgidek', () =>
    assertSucceeds(clips(owner()).doc('n5').set(clip({
      videoUrl: dl(`tv_clips/${OWNER}/1_a.mp4`), posterUrl: dl(`tv_clips/${OWNER}/p.jpg`) }))));
  await check('F4 mediaRelocatedAt — klient YOZOLMAYDI (yaratishda ham, tahrirda ham)', async () => {
    await assertFails(clips(owner()).doc('n6').set(clip({ mediaRelocatedAt: serverTimestamp() })));
    await assertFails(clips(owner()).doc('old').update({ mediaRelocatedAt: serverTimestamp(),
      videoUrl: dl(`tv_clips_u/${UID}/1_x.mp4`) }));
  });
  await check('F5 egasi tahrirda posterni o‘z uid papkasiga almashtiradi — ha; begona uid papkasiga — yo‘q', async () => {
    await assertSucceeds(clips(owner()).doc('old').update({ posterUrl: dl(`tv_clips_u/${UID}/poster_2.jpg`) }));
    await assertFails(clips(owner()).doc('old').update({ posterUrl: dl(`tv_clips_u/${UID_OTHER}/poster_2.jpg`) }));
  });
  await check('F6 anonim sessiya (telefon tokeni yo‘q) uid URL’i bilan ham yaratolmaydi', () =>
    assertFails(clips(anonSameUid()).doc('n7').set(clip())));

  const failed = results.filter((r) => !r).length;
  console.log(`\n${results.length - failed}/${results.length} storage_tv_media_uid_rules checks passed.`);
  await env.cleanup();
  process.exit(failed ? 1 : 0);
}

main().catch((e) => {
  console.error('FATAL', e);
  process.exit(1);
});
