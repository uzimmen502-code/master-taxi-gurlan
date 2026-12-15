/**
 * Махфийлик 2-қисм (эга 2026-12-15, «ҳа»): firestore.rules + storage.rules (docs/privacy2_contract.md).
 *   • users: `authUid`, `actorAlias` — фақат сервер (эга ҳам, админ ҳам клиентдан ёзолмайди);
 *   • tv_clips / tv_shop_items: `ownerUid` — яратишда фақат ўзиники, кейин қулф; эгалик DUAL (телефон ЁКИ uid);
 *   • comments: янги APK `authorUid` (телефонсиз), эски APK `authorPhone`; ўчириш — муаллиф (иккала йўл) / админ;
 *   • tv_shop_items `mediaRelocatedAt` — фақат сервер (медиа кўчириш воситаси);
 *   • uid кўзгулари (tv_public_profiles_u, tv_shops_u): get ҳаммага, list админ, ёзиш йўқ;
 *   • contact_reveals (админ ўқийди), contact_reveal_limits/marks, server_config — клиентга ёпиқ;
 *   • tutor_cards_v2 / tutor_contacts_v2 — v1 билан бир хил;
 *   • storage `tv_shop_u/{uid}/` — `tv_profile_u` билан бир хил.
 * Эски APK ёзувлари (телефон йўли) ўзгармаганини ҳам текширади.
 *
 *   RULES_FILE=<rules-liked>\firestore.rules STORAGE_RULES_FILE=<rules-liked>\storage.rules \
 *   firebase emulators:exec --only firestore,storage --project demo-<id> --config <cfg> "node test/privacy_wave2_rules.test.js"
 */
'use strict';
const fs = require('fs');
const path = require('path');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');
const { serverTimestamp } = require('firebase/firestore');

const ROOT = path.join(__dirname, '..', '..');
const FS_RULES = process.env.RULES_FILE || path.join(ROOT, 'firestore.rules');
const STORAGE_RULES = process.env.STORAGE_RULES_FILE || path.join(ROOT, 'storage.rules');
const [FS_HOST, FS_PORT] = (process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18180').split(':');
const ST = process.env.FIREBASE_STORAGE_EMULATOR_HOST;

const OWNER = '998911000031';
const OTHER = '998911000032';
const ADMIN = '998901110030';
const UID = 'Ow9PzR2mK9bT4wLs8VnD3cYh1J0a';
const UID_OTHER = 'Ot5NcE1rQ8tW3yUi6oPa2sDf7GhK';
const UID_ADMIN = 'Ad9MnB2vC5xZ8lK1jH4gF7dS0aQw';
const CARD = 'tc_0123456789abcdef01234567';

const results = [];
async function check(name, fn) {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.message}`);
  }
}

async function main() {
  const env = await initializeTestEnvironment({
    projectId: process.env.GCLOUD_PROJECT || 'demo-privacy2-srv',
    firestore: { rules: fs.readFileSync(FS_RULES, 'utf8'), host: FS_HOST, port: Number(FS_PORT) },
    ...(ST ? { storage: { rules: fs.readFileSync(STORAGE_RULES, 'utf8'), host: ST.split(':')[0], port: Number(ST.split(':')[1]) } } : {}),
  });
  console.log(`rules: ${FS_RULES}${ST ? ` + ${STORAGE_RULES}` : ' (storage emulator yo\'q — S-checks skipped)'}`);

  await env.clearFirestore(); // бошқа сюиталар шу лойиҳада бўлса — бир хил ID'лар тўқнашмасин
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await db.collection('users').doc(ADMIN).set({ role: 'admin', phone: ADMIN });
    await db.collection('users').doc(OWNER).set({ role: 'user', phone: OWNER, name: 'Ega', authUid: UID });
    await db.collection('settings').doc('app').set({ tvAutoApprove: false });
    await db.collection('tv_clips').doc('c_old').set({ ownerPhone: OWNER, status: 'active', category: 'product', title: 'Eski' });
    await db.collection('tv_clips').doc('c_uid').set({
      ownerPhone: OWNER, ownerUid: UID, status: 'active', category: 'product', title: 'Muhrlangan' });
    // Cutoff'dan keyingi shakl: telefon yo'q, faqat uid.
    await db.collection('tv_clips').doc('c_nophone').set({ ownerUid: UID, status: 'active', category: 'product', title: 'Uid' });
    await db.collection('tv_clips').doc('c_uid').collection('comments').doc('k_old')
      .set({ authorPhone: OTHER, authorName: 'B', type: 'text', text: 'eski' });
    await db.collection('tv_clips').doc('c_uid').collection('comments').doc('k_new')
      .set({ authorUid: UID_OTHER, authorName: 'B', type: 'text', text: 'yangi' });
    await db.collection('tv_clips').doc('c_uid').collection('comments').doc('k_empty')
      .set({ authorPhone: '', authorName: 'X', type: 'text', text: 'bo\'sh' });
    await db.collection('tv_shop_items').doc('i_uid').set({
      ownerPhone: OWNER, ownerUid: UID, title: 'Qo\'y', description: '', price: 100, photoUrls: [], clipIds: [],
      kind: 'product', status: 'active', viewCount: 0 });
    await db.collection('tv_shop_items').doc('i_nophone').set({
      ownerUid: UID, title: 'Uid', description: '', price: 100, photoUrls: [], clipIds: [], kind: 'product', status: 'active' });
    await db.collection('tv_public_profiles_u').doc(UID).set({ name: 'Ega kanali', photoUrl: '', totalViewCount: 3, followerCount: 1 });
    await db.collection('tv_shops_u').doc(UID).set({ name: 'Ega dokoni', status: 'active', publicId: 'AbCdEfGh23' });
    await db.collection('contact_reveals').doc('r1').set({ kind: 'clip', targetId: 'c_uid', callerUid: UID_OTHER });
    await db.collection('contact_reveal_limits').doc(`${UID_OTHER}_2026-12-15`).set({ count: 1 });
    await db.collection('contact_reveal_marks').doc('m1').set({ at: new Date() });
    await db.collection('server_config').doc('restaurant_testers').set({ sections: [OWNER], bookings: [OWNER] });
    await db.collection('tutor_cards_v2').doc(CARD).set({ tutorId: CARD, fullName: 'Ustoz', listKeys: ['math'] });
    await db.collection('tutor_contacts_v2').doc(CARD).set({ phone: '+998911000099' });
  });

  const ctxOf = (uid, phone) => env.authenticatedContext(uid, phone ? { phone_number: `+${phone}` } : {});
  const owner = () => ctxOf(UID, OWNER).firestore();
  const other = () => ctxOf(UID_OTHER, OTHER).firestore();
  const admin = () => ctxOf(UID_ADMIN, ADMIN).firestore();
  const anonSameUid = () => ctxOf(UID, null).firestore();
  const unauth = () => env.unauthenticatedContext().firestore();

  // ── users: authUid / actorAlias ──
  await check('U1 egasi users yaratishda authUid/actorAlias yozolmaydi; oddiy yaratish — ha (eski oqim)', async () => {
    await assertFails(other().collection('users').doc(OTHER).set({ phone: OTHER, authUid: UID_OTHER }));
    await assertFails(other().collection('users').doc(OTHER).set({ phone: OTHER, actorAlias: 'adm_0123456789ab' }));
    await assertSucceeds(other().collection('users').doc(OTHER).set({ phone: OTHER, name: 'B' }, { merge: true }));
  });
  await check('U2 egasi authUid/actorAlias ni o‘zgartirolmaydi/qo‘sholmaydi/o‘chirolmaydi; boshqa maydon — ha', async () => {
    await assertFails(owner().collection('users').doc(OWNER).update({ authUid: UID_OTHER }));
    await assertFails(other().collection('users').doc(OTHER).update({ authUid: UID_OTHER }));
    await assertFails(owner().collection('users').doc(OWNER).update({ actorAlias: 'adm_0123456789ab' }));
    const { deleteField } = require('firebase/firestore');
    await assertFails(owner().collection('users').doc(OWNER).update({ authUid: deleteField() }));
    await assertSucceeds(owner().collection('users').doc(OWNER).update({ name: 'Ega 2' }));
    await assertSucceeds(owner().collection('users').doc(OWNER).set({ fcmToken: 't1' }, { merge: true }));
  });
  await check('U3 admin ham klientdan authUid yozolmaydi (faqat Admin SDK)', () =>
    assertFails(admin().collection('users').doc(OWNER).update({ authUid: 'x' })));

  // ── tv_clips: ownerUid ──
  const clip = (extra = {}) => ({
    ownerPhone: OWNER, ownerName: 'Ali', title: 'Olma', category: 'product', status: 'pending',
    createdAt: serverTimestamp(), ...extra,
  });
  const clips = (db) => db.collection('tv_clips');
  await check('C1 yaratish: ownerUid o‘ziniki — ha; begona — yo‘q; ownerUid’siz (eski APK) — ha', async () => {
    await assertSucceeds(clips(owner()).doc('n1').set(clip({ ownerUid: UID })));
    await assertFails(clips(owner()).doc('n2').set(clip({ ownerUid: UID_OTHER })));
    await assertSucceeds(clips(owner()).doc('n3').set(clip()));
  });
  await check('C2 tahrir: ownerUid qo‘shish/almashtirish — yo‘q; oddiy tahrir (server muhri bor) — ha', async () => {
    await assertFails(clips(owner()).doc('c_old').update({ ownerUid: UID }));
    await assertFails(clips(owner()).doc('c_uid').update({ ownerUid: UID_OTHER }));
    await assertSucceeds(clips(owner()).doc('c_uid').update({ title: 'Yangi nom' }));
  });
  await check('C3 uid bo‘yicha egalik (telefonsiz hujjat): egasi tahrirlaydi; begona/anonim boshqa uid — yo‘q', async () => {
    await assertSucceeds(clips(owner()).doc('c_nophone').update({ title: 'Uid 2' }));
    await assertFails(clips(other()).doc('c_nophone').update({ title: 'X' }));
    await assertFails(clips(other()).doc('c_uid').update({ title: 'X' }));
  });
  await check('C4 o‘chirish: uid egasi — ha; begona — yo‘q; eski telefon egasi — ha', async () => {
    await assertFails(clips(other()).doc('c_nophone').delete());
    await assertSucceeds(clips(owner()).doc('c_nophone').delete());
    await assertSucceeds(clips(owner()).doc('n3').delete());
  });

  // ── comments ──
  const cm = (db) => db.collection('tv_clips').doc('c_uid').collection('comments');
  await check('K1 yangi APK: authorUid (o‘ziniki), authorPhone’siz — ha', () =>
    assertSucceeds(cm(other()).doc('k1').set({ authorUid: UID_OTHER, authorName: 'B', type: 'text', text: 'zo\'r' })));
  await check('K2 begona authorUid — yo‘q; anonim (telefonsiz) o‘z uid’i bilan — yo‘q', async () => {
    await assertFails(cm(other()).doc('k2').set({ authorUid: UID, authorName: 'B', type: 'text', text: 'x' }));
    await assertFails(cm(anonSameUid()).doc('k3').set({ authorUid: UID, authorName: 'A', type: 'text', text: 'x' }));
  });
  await check('K3 eski APK: authorPhone (o‘ziniki) — ha; authorPhone + begona authorUid — yo‘q; ikkalasi o‘ziniki — ha', async () => {
    await assertSucceeds(cm(other()).doc('k4').set({ authorPhone: OTHER, authorName: 'B', type: 'quick', key: 'price' }));
    await assertFails(cm(other()).doc('k5').set({ authorPhone: OTHER, authorUid: UID, authorName: 'B', type: 'text', text: 'x' }));
    await assertSucceeds(cm(other()).doc('k6').set({ authorPhone: OTHER, authorUid: UID_OTHER, authorName: 'B', type: 'text', text: 'y' }));
    await assertFails(cm(other()).doc('k7').set({ authorPhone: OWNER, authorName: 'B', type: 'text', text: 'x' }));
  });
  await check('K4 o‘chirish: muallif uid bo‘yicha — ha; begona — yo‘q; eski telefon bo‘yicha — ha; bo‘sh authorPhone’ni anonim — yo‘q', async () => {
    await assertFails(cm(owner()).doc('k_new').delete());
    await assertSucceeds(cm(other()).doc('k_new').delete());
    await assertFails(cm(owner()).doc('k_old').delete());
    await assertSucceeds(cm(other()).doc('k_old').delete());
    await assertFails(cm(anonSameUid()).doc('k_empty').delete());
    await assertSucceeds(cm(admin()).doc('k_empty').delete());
  });
  await check('K5 o‘qish — hammaga (avvalgidek)', () => assertSucceeds(cm(unauth()).get()));

  // ── tv_shop_items ──
  const item = (extra = {}) => ({
    ownerPhone: OWNER, title: 'Qo\'y', description: '', price: 3500000, photoUrls: [], clipIds: [],
    kind: 'product', status: 'active', viewCount: 0, ...extra,
  });
  const items = (db) => db.collection('tv_shop_items');
  await check('I1 yaratish: ownerUid o‘ziniki — ha; begona — yo‘q; ownerUid’siz — ha', async () => {
    await assertSucceeds(items(owner()).doc('j1').set(item({ ownerUid: UID })));
    await assertFails(items(owner()).doc('j2').set(item({ ownerUid: UID_OTHER })));
    await assertSucceeds(items(owner()).doc('j3').set(item()));
  });
  await check('I2 tahrir: ownerUid almashtirish/qo‘shish — yo‘q; oddiy tahrir — ha; uid egasi (telefonsiz hujjat) — ha', async () => {
    await assertFails(items(owner()).doc('i_uid').update({ ownerUid: UID_OTHER }));
    await assertFails(items(owner()).doc('j3').update({ ownerUid: UID }));
    await assertSucceeds(items(owner()).doc('i_uid').update({ title: 'Qo\'y 2' }));
    await assertSucceeds(items(owner()).doc('i_nophone').update({ title: 'Uid 2' }));
    await assertFails(items(other()).doc('i_nophone').update({ title: 'X' }));
  });
  await check('I3 mediaRelocatedAt — klient yozolmaydi (yaratish ham, tahrir ham)', async () => {
    await assertFails(items(owner()).doc('j4').set(item({ mediaRelocatedAt: serverTimestamp() })));
    await assertFails(items(owner()).doc('i_uid').update({ mediaRelocatedAt: serverTimestamp() }));
  });
  await check('I4 o‘chirish: uid egasi — ha; begona — yo‘q', async () => {
    await assertFails(items(other()).doc('i_nophone').delete());
    await assertSucceeds(items(owner()).doc('i_nophone').delete());
  });

  // ── uid ko'zgulari ──
  await check('M1 tv_public_profiles_u / tv_shops_u: get hammaga (kirmagan ham)', async () => {
    await assertSucceeds(unauth().collection('tv_public_profiles_u').doc(UID).get());
    await assertSucceeds(unauth().collection('tv_shops_u').doc(UID).get());
  });
  await check('M2 list — faqat admin', async () => {
    await assertFails(unauth().collection('tv_public_profiles_u').get());
    await assertFails(other().collection('tv_shops_u').get());
    await assertSucceeds(admin().collection('tv_public_profiles_u').get());
  });
  await check('M3 yozish — hech kim (egasi ham, admin ham)', async () => {
    await assertFails(owner().collection('tv_public_profiles_u').doc(UID).set({ name: 'X' }));
    await assertFails(owner().collection('tv_shops_u').doc(UID).update({ status: 'active' }));
    await assertFails(admin().collection('tv_shops_u').doc(UID).delete());
  });

  // ── reveal audit / hisoblagichlar / server_config ──
  await check('R1 contact_reveals: admin o‘qiydi; foydalanuvchi — yo‘q; yozish — yo‘q', async () => {
    await assertSucceeds(admin().collection('contact_reveals').doc('r1').get());
    await assertFails(other().collection('contact_reveals').doc('r1').get());
    await assertFails(other().collection('contact_reveals').get());
    await assertFails(admin().collection('contact_reveals').doc('r2').set({ kind: 'clip' }));
  });
  await check('R2 contact_reveal_limits/marks va server_config/restaurant_testers — hech kimga', async () => {
    await assertFails(other().collection('contact_reveal_limits').doc(`${UID_OTHER}_2026-12-15`).get());
    await assertFails(other().collection('contact_reveal_limits').doc(`${UID_OTHER}_2026-12-15`).set({ count: 0 }));
    await assertFails(admin().collection('contact_reveal_marks').doc('m1').get());
    await assertFails(admin().collection('server_config').doc('restaurant_testers').get());
    await assertFails(owner().collection('server_config').doc('restaurant_testers').get());
  });

  // ── tutors v2 ──
  await check('T1 tutor_cards_v2: o‘qish hammaga (get+list); yozish — yo‘q', async () => {
    await assertSucceeds(unauth().collection('tutor_cards_v2').doc(CARD).get());
    await assertSucceeds(unauth().collection('tutor_cards_v2').where('listKeys', 'array-contains-any', ['math']).get());
    await assertFails(owner().collection('tutor_cards_v2').doc(CARD).set({ fullName: 'X' }));
  });
  await check('T2 tutor_contacts_v2: get — telefon bilan kirgan; anonim/kirmagan — yo‘q; list — yo‘q', async () => {
    await assertSucceeds(other().collection('tutor_contacts_v2').doc(CARD).get());
    await assertFails(anonSameUid().collection('tutor_contacts_v2').doc(CARD).get());
    await assertFails(unauth().collection('tutor_contacts_v2').doc(CARD).get());
    await assertFails(other().collection('tutor_contacts_v2').get());
  });

  // ── storage: tv_shop_u ──
  if (ST) {
    const sCtx = (uid, phone) => env.authenticatedContext(uid, phone ? { phone_number: `+${phone}` } : {}).storage();
    const sOwner = () => sCtx(UID, OWNER);
    const put = (s, p, type, size = 1024) => s.ref(p).put(new Uint8Array(size), { contentType: type });
    const FILE = `tv_shop_u/${UID}/shop_1.jpg`;
    await env.withSecurityRulesDisabled(async (ctx) => {
      await ctx.storage().ref(FILE).put(new Uint8Array(16), { contentType: 'image/jpeg' });
    });
    await check('S1 tv_shop_u: egasi (uid + telefon) rasm yuklaydi; begona/admin/anonim — yo‘q', async () => {
      await assertSucceeds(put(sOwner(), `tv_shop_u/${UID}/p_2.jpg`, 'image/jpeg'));
      await assertFails(put(sCtx(UID_OTHER, OTHER), `tv_shop_u/${UID}/x.jpg`, 'image/jpeg'));
      await assertFails(put(sCtx(UID_ADMIN, ADMIN), `tv_shop_u/${UID}/x.jpg`, 'image/jpeg'));
      await assertFails(put(sCtx(UID, null), `tv_shop_u/${UID}/x.jpg`, 'image/jpeg'));
      await assertFails(put(env.unauthenticatedContext().storage(), `tv_shop_u/${UID}/x.jpg`, 'image/jpeg'));
    });
    await check('S2 tv_shop_u: video / ≥8MB — yo‘q', async () => {
      await assertFails(put(sOwner(), `tv_shop_u/${UID}/v.mp4`, 'video/mp4'));
      await assertFails(put(sOwner(), `tv_shop_u/${UID}/big.jpg`, 'image/jpeg', 8 * 1024 * 1024 + 1));
    });
    await check('S3 tv_shop_u: get hammaga; list — hech kimga', async () => {
      await assertSucceeds(env.unauthenticatedContext().storage().ref(FILE).getDownloadURL());
      await assertFails(env.unauthenticatedContext().storage().ref(`tv_shop_u/${UID}`).listAll());
      await assertFails(sOwner().ref(`tv_shop_u/${UID}`).listAll());
    });
    await check('S4 tv_shop_u: o‘chirish — begona yo‘q; admin ha; egasi ha', async () => {
      await assertFails(sCtx(UID_OTHER, OTHER).ref(FILE).delete());
      await assertSucceeds(sCtx(UID_ADMIN, ADMIN).ref(FILE).delete());
      await assertSucceeds(sOwner().ref(`tv_shop_u/${UID}/p_2.jpg`).delete());
    });
    await check('S5 regressiya: eski tv_shop/<telefon>/ — egasi yozadi, begona yo‘q', async () => {
      await assertSucceeds(put(sOwner(), `tv_shop/${OWNER}/a.jpg`, 'image/jpeg'));
      await assertFails(put(sCtx(UID_OTHER, OTHER), `tv_shop/${OWNER}/b.jpg`, 'image/jpeg'));
    });
  }

  const failed = results.filter((r) => !r).length;
  console.log(`\n${results.length - failed}/${results.length} privacy_wave2_rules checks passed.`);
  await env.cleanup();
  process.exit(failed ? 1 : 0);
}

main().catch((e) => {
  console.error('FATAL', e);
  process.exit(1);
});
