/**
 * Махфийлик 2-қисм (эга 2026-12-15) — ҲАҚИҚИЙ index.js экспортлари, Firestore + Auth Emulator.
 *   revealContact, tvFollow, getMyActorAlias, resolveShopLink.ownerUid, getRestaurantsAccess({features}),
 *   adminSetRestaurantBookings (S3), adminSetShopStatus (S2), tutors v2 (S4), ownerUid муҳри (onTvClipSocialPublish,
 *   onShopItemModeration), uid кўзгулари (onTvPublicProfileMirror, onTvShopMirror).
 *
 *   firebase emulators:exec --only firestore,auth --project demo-privacy2-srv --config <cfg> "node test/privacy2_cf.test.js"
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18741';
process.env.FIREBASE_AUTH_EMULATOR_HOST = process.env.FIREBASE_AUTH_EMULATOR_HOST || '127.0.0.1:19741';
require('../../functions_demand/test/helpers/emulator_hooks').installEmulatorClosedTxRetry();
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-privacy2-srv';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index');
const admin = require('firebase-admin');

const db = admin.firestore();
const auth = admin.auth();
const OWNER = '998911000041';
const VIEWER = '998911000042';
const V2 = '998911000043';
const ADMIN = '998901110040';
const NOAUTH = '998911000049'; // Auth'да йўқ
const U = { [OWNER]: 'OwnerUid0000000000000000041', [VIEWER]: 'ViewerUid000000000000000042', [V2]: 'ViewerTwo00000000000000043', [ADMIN]: 'AdminUid000000000000000040' };

const ctxOf = (p) => ({ auth: { uid: U[p] || `uid_${p}`, token: { phone_number: `+${p}` } } });
const anonCtx = { auth: { uid: 'AnonSession00000000000001', token: {} } };
const call = (name, data, who) => fns[name].run(data, typeof who === 'string' ? ctxOf(who) : (who || {}));
const get = async (p) => { const s = await db.doc(p).get(); return s.exists ? s.data() : null; };
const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) { results.push(false); console.log(`FAIL - ${name} :: ${e.stack || e.message}`); }
};
async function expectCode(promise, code) {
  await assert.rejects(promise, (e) => { assert.strictEqual((e.details && e.details.code) || e.message, code); return true; });
}
async function clearEmulators() {
  const p = process.env.GCLOUD_PROJECT;
  let r = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${p}/databases/(default)/documents`, { method: 'DELETE' });
  if (!r.ok) throw new Error(`firestore clear ${r.status}`);
  r = await fetch(`http://${process.env.FIREBASE_AUTH_EMULATOR_HOST}/emulator/v1/projects/${p}/accounts`, { method: 'DELETE' });
  if (!r.ok) throw new Error(`auth clear ${r.status}`);
}
const missing = { exists: false, data: () => undefined };
const createdChange = async (path) => ({ before: missing, after: await db.doc(path).get() });
const auditCount = async () => (await db.collection('contact_reveals').get()).size;

async function main() {
  await clearEmulators();
  for (const p of [OWNER, VIEWER, V2, ADMIN]) await auth.createUser({ uid: U[p], phoneNumber: `+${p}` });
  await db.doc(`users/${ADMIN}`).set({ role: 'admin', phone: ADMIN });
  await db.doc(`users/${OWNER}`).set({ role: 'user', phone: OWNER });
  await db.doc(`users/${VIEWER}`).set({ role: 'user', phone: VIEWER });
  await db.doc('settings/privacy').set({ revealDailyLimit: 3 });
  await db.doc('settings/app').set({ tvAutoApprove: false });
  await db.doc('tv_clips/c1').set({ ownerPhone: OWNER, status: 'active', showPhone: true, title: 'a' });
  await db.doc('tv_clips/c2').set({ ownerPhone: OWNER, status: 'active', title: 'b' });
  await db.doc('tv_clips/c3').set({ ownerPhone: OWNER, status: 'active', title: 'c' });
  await db.doc('tv_clips/c4').set({ ownerPhone: OWNER, status: 'active', title: 'd' });
  await db.doc('tv_clips/c_hidden').set({ ownerPhone: OWNER, status: 'active', showPhone: false });
  await db.doc('tv_clips/c_pending').set({ ownerPhone: OWNER, status: 'pending' });
  await db.doc('tv_shop_items/i1').set({ ownerPhone: OWNER, status: 'active', title: 'Olma' });
  await db.doc(`tv_shops/${OWNER}`).set({ ownerPhone: OWNER, name: 'Dokon', publicId: 'AbCdEfGh23', status: 'active' });
  await db.doc('ads/a1').set({ type: 'cheap_product', status: 'active', ownerId: OWNER, phone: '' });
  await db.doc(`tv_public_profiles/${OWNER}`).set({ name: 'Kanal', followerCount: 0, totalViewCount: 0 });

  // ── revealContact ──
  await check('R1 kirmagan — UNAUTHENTICATED; anonim — PHONE_LOGIN_REQUIRED; noto‘g‘ri so‘rov — INVALID_REQUEST', async () => {
    await expectCode(call('revealContact', { kind: 'clip', id: 'c1' }), 'UNAUTHENTICATED');
    await expectCode(call('revealContact', { kind: 'clip', id: 'c1' }, anonCtx), 'PHONE_LOGIN_REQUIRED');
    await expectCode(call('revealContact', { kind: 'nope', id: 'c1' }, VIEWER), 'INVALID_REQUEST');
    await expectCode(call('revealContact', { kind: 'clip', id: 'a/b' }, VIEWER), 'INVALID_REQUEST');
  });
  await check('R2 faol klip — telefon; audit (faqat dumlar); takror — bepul, hisob o‘zgarmaydi, yangi audit yo‘q', async () => {
    const r = await call('revealContact', { kind: 'clip', id: 'c1' }, VIEWER);
    assert.deepStrictEqual([r.ok, r.phone, r.own, r.free, r.used, r.limit], [true, OWNER, false, false, 1, 3]);
    const audits = (await db.collection('contact_reveals').get()).docs.map((d) => d.data());
    assert.strictEqual(audits.length, 1);
    assert.deepStrictEqual([audits[0].kind, audits[0].targetId, audits[0].callerTail, audits[0].ownerTail, audits[0].callerUid],
      ['clip', 'c1', `***${VIEWER.slice(-4)}`, `***${OWNER.slice(-4)}`, U[VIEWER]]);
    assert.ok(!JSON.stringify(audits[0]).includes(OWNER) && !JSON.stringify(audits[0]).includes(VIEWER), 'auditda to‘liq telefon yo‘q');
    const again = await call('revealContact', { kind: 'clip', id: 'c1' }, VIEWER);
    assert.deepStrictEqual([again.phone, again.free, again.used], [OWNER, true, 1]);
    assert.strictEqual(await auditCount(), 1);
  });
  await check('R3 yashirin / faol emas / yo‘q — kodlar; hisob oshmaydi', async () => {
    await expectCode(call('revealContact', { kind: 'clip', id: 'c_hidden' }, VIEWER), 'CONTACT_HIDDEN');
    await expectCode(call('revealContact', { kind: 'clip', id: 'c_pending' }, VIEWER), 'TARGET_INACTIVE');
    await expectCode(call('revealContact', { kind: 'clip', id: 'zzz' }, VIEWER), 'TARGET_NOT_FOUND');
    await expectCode(call('revealContact', { kind: 'shop', id: 'NoSuchOwnerUid000000000000' }, VIEWER), 'TARGET_NOT_FOUND');
    const r = await call('revealContact', { kind: 'clip', id: 'c1' }, VIEWER);
    assert.strictEqual(r.used, 1);
  });
  await check('R4 shop_item / shop (ownerUid) / ad — telefon; chegara 3 — 4-chisi REVEAL_LIMIT (resetAtMs); takror bepul qoladi', async () => {
    assert.strictEqual((await call('revealContact', { kind: 'shop_item', id: 'i1' }, VIEWER)).phone, OWNER);
    assert.strictEqual((await call('revealContact', { kind: 'shop', id: U[OWNER] }, VIEWER)).phone, OWNER);
    await assert.rejects(call('revealContact', { kind: 'ad', id: 'a1' }, VIEWER), (e) => {
      assert.strictEqual(e.details.code, 'REVEAL_LIMIT');
      assert.strictEqual(e.details.limit, 3);
      assert.ok(e.details.resetAtMs > Date.now());
      assert.ok(e.details.messages && e.details.messages.ru);
      return true;
    });
    const again = await call('revealContact', { kind: 'shop_item', id: 'i1' }, VIEWER);
    assert.deepStrictEqual([again.free, again.used], [true, 3]);
    assert.strictEqual(await auditCount(), 3);
  });
  await check('R5 o‘z kontenti — own:true, hisoblanmaydi; channel (ownerUid) — telefon', async () => {
    const own = await call('revealContact', { kind: 'clip', id: 'c2' }, OWNER);
    assert.deepStrictEqual([own.own, own.used], [true, 0]);
    const ch = await call('revealContact', { kind: 'channel', id: U[OWNER] }, V2);
    assert.deepStrictEqual([ch.phone, ch.free, ch.used], [OWNER, false, 1]);
    assert.strictEqual((await call('revealContact', { kind: 'ad', id: 'a1' }, V2)).phone, OWNER);
  });
  await check('R6 parallel: chegaraga 1 qolganda ikki xil nishon bir vaqtda — faqat bittasi o‘tadi', async () => {
    const rs = await Promise.allSettled([
      call('revealContact', { kind: 'clip', id: 'c3' }, V2),
      call('revealContact', { kind: 'clip', id: 'c4' }, V2),
    ]);
    const ok = rs.filter((r) => r.status === 'fulfilled');
    const bad = rs.filter((r) => r.status === 'rejected');
    assert.strictEqual(ok.length, 1, JSON.stringify(rs.map((r) => r.status)));
    assert.strictEqual(bad[0].reason.details.code, 'REVEAL_LIMIT');
    const day = Object.values((await db.collection('contact_reveal_limits').get()).docs
      .filter((d) => d.id.startsWith(U[V2])).map((d) => d.data().count));
    assert.deepStrictEqual(day, [3]);
  });
  await check('R7 hisoblagich/belgi hujjatlari ID’sida telefon yo‘q', async () => {
    const ids = [...(await db.collection('contact_reveal_limits').get()).docs, ...(await db.collection('contact_reveal_marks').get()).docs]
      .map((d) => d.id).join(' ');
    for (const p of [OWNER, VIEWER, V2]) assert.ok(!ids.includes(p.slice(3)), p);
  });

  // ── tvFollow ──
  await check('F1 tvFollow: get → follow → follow (idempotent) → unfollow; eski ilova hujjatlari (followers/{tel}, followerCount)', async () => {
    assert.deepStrictEqual(await call('tvFollow', { ownerUid: U[OWNER], op: 'get' }, VIEWER), { ok: true, following: false, followerCount: 0 });
    assert.deepStrictEqual(await call('tvFollow', { ownerUid: U[OWNER], op: 'follow' }, VIEWER), { ok: true, following: true, followerCount: 1 });
    assert.deepStrictEqual(await call('tvFollow', { ownerUid: U[OWNER], op: 'follow' }, VIEWER), { ok: true, following: true, followerCount: 1 });
    assert.ok(await get(`tv_public_profiles/${OWNER}/followers/${VIEWER}`));
    assert.strictEqual((await get(`tv_public_profiles/${OWNER}`)).followerCount, 1);
    assert.deepStrictEqual(await call('tvFollow', { ownerUid: U[OWNER], op: 'unfollow' }, VIEWER), { ok: true, following: false, followerCount: 0 });
    assert.deepStrictEqual(await call('tvFollow', { ownerUid: U[OWNER], op: 'unfollow' }, VIEWER), { ok: true, following: false, followerCount: 0 });
    assert.strictEqual((await get(`tv_public_profiles/${OWNER}`)).followerCount, 0);
  });
  await check('F2 tvFollow: o‘ziga — SELF_FOLLOW; noma’lum uid — OWNER_NOT_FOUND; anonim — PHONE_LOGIN_REQUIRED', async () => {
    await expectCode(call('tvFollow', { ownerUid: U[OWNER], op: 'follow' }, OWNER), 'SELF_FOLLOW');
    await expectCode(call('tvFollow', { ownerUid: 'NoSuchOwnerUid000000000000', op: 'get' }, VIEWER), 'OWNER_NOT_FOUND');
    await expectCode(call('tvFollow', { ownerUid: U[OWNER], op: 'get' }, anonCtx), 'PHONE_LOGIN_REQUIRED');
    await expectCode(call('tvFollow', { ownerUid: U[OWNER], op: 'x' }, VIEWER), 'INVALID_REQUEST');
  });

  // ── ownerUid muhri (mavjud triggerlar ichida) ──
  await check('S1 onTvClipSocialPublish yaratilishda ownerUid yozadi; users.authUid ham (hujjat bor); takror voqea — o‘zgarishsiz', async () => {
    await db.doc('tv_clips/n1').set({ ownerPhone: OWNER, status: 'pending', title: 'yangi' });
    await fns.onTvClipSocialPublish.run(await createdChange('tv_clips/n1'), { params: { clipId: 'n1' } });
    assert.strictEqual((await get('tv_clips/n1')).ownerUid, U[OWNER]);
    assert.strictEqual((await get(`users/${OWNER}`)).authUid, U[OWNER]);
    const s1 = await db.doc('tv_clips/n1').get();
    await fns.onTvClipSocialPublish.run({ before: s1, after: s1 }, { params: { clipId: 'n1' } });
    assert.ok((await db.doc('tv_clips/n1').get()).updateTime.isEqual(s1.updateTime), 'qayta yozilmadi');
  });
  await check('S2 muhr: ownerUid bor (yangi APK) — tegilmaydi; Auth’da yo‘q telefon — yozilmaydi', async () => {
    await db.doc('tv_clips/n2').set({ ownerPhone: OWNER, ownerUid: U[OWNER], status: 'pending' });
    const before = await db.doc('tv_clips/n2').get();
    await fns.onTvClipSocialPublish.run({ before: missing, after: before }, { params: { clipId: 'n2' } });
    assert.ok((await db.doc('tv_clips/n2').get()).updateTime.isEqual(before.updateTime));
    await db.doc('tv_clips/n3').set({ ownerPhone: NOAUTH, status: 'pending' });
    await fns.onTvClipSocialPublish.run(await createdChange('tv_clips/n3'), { params: { clipId: 'n3' } });
    assert.ok(!('ownerUid' in (await get('tv_clips/n3'))));
  });
  await check('S3 onShopItemModeration: yaratilish — pending + ownerUid BITTA yozuvda', async () => {
    await db.doc('tv_shop_items/n1').set({ ownerPhone: OWNER, status: 'active', title: 'Nok', price: 1 });
    await fns.onShopItemModeration.run(await createdChange('tv_shop_items/n1'), { params: { itemId: 'n1' } });
    const d = await get('tv_shop_items/n1');
    assert.deepStrictEqual([d.status, d.ownerUid, d.moderationReason], ['pending', U[OWNER], 'new']);
  });

  // ── uid ko'zgulari ──
  await check('M1 onTvPublicProfileMirror: ko‘zgu (telefonsiz), aloqasiz o‘zgarish — yozuv yo‘q, manba o‘chdi — ko‘zgu o‘chdi', async () => {
    await db.doc(`tv_public_profiles/${OWNER}`).set({ name: 'Kanal', photoUrl: `https://x/o/tv_profile%2F${OWNER}%2Fa.jpg?t`, followerCount: 2, totalViewCount: 9 });
    await fns.onTvPublicProfileMirror.run(await createdChange(`tv_public_profiles/${OWNER}`), { params: { phone: OWNER } });
    const m = await get(`tv_public_profiles_u/${U[OWNER]}`);
    assert.deepStrictEqual([m.name, m.photoUrl, m.followerCount, m.totalViewCount], ['Kanal', '', 2, 9]);
    assert.ok(!JSON.stringify(m).includes(OWNER.slice(3)));
    const s0 = await db.doc(`tv_public_profiles/${OWNER}`).get();
    await db.doc(`tv_public_profiles/${OWNER}`).update({ deletedViewCount: 5 });
    const mBefore = await db.doc(`tv_public_profiles_u/${U[OWNER]}`).get();
    await fns.onTvPublicProfileMirror.run({ before: s0, after: await db.doc(`tv_public_profiles/${OWNER}`).get() }, { params: { phone: OWNER } });
    assert.ok((await db.doc(`tv_public_profiles_u/${U[OWNER]}`).get()).updateTime.isEqual(mBefore.updateTime));
    const s1 = await db.doc(`tv_public_profiles/${OWNER}`).get();
    await db.doc(`tv_public_profiles/${OWNER}`).delete();
    await fns.onTvPublicProfileMirror.run({ before: s1, after: missing }, { params: { phone: OWNER } });
    assert.strictEqual(await get(`tv_public_profiles_u/${U[OWNER]}`), null);
  });
  await check('M2 onTvShopMirror: name/status/publicId; blockedBy/ownerPhone yo‘q', async () => {
    await db.doc(`tv_shops/${OWNER}`).set({ ownerPhone: OWNER, name: 'Dokon', publicId: 'AbCdEfGh23', status: 'blocked', blockedBy: ADMIN, blockReason: 'x' });
    await fns.onTvShopMirror.run(await createdChange(`tv_shops/${OWNER}`), { params: { phone: OWNER } });
    const m = await get(`tv_shops_u/${U[OWNER]}`);
    assert.deepStrictEqual([m.name, m.status, m.publicId], ['Dokon', 'blocked', 'AbCdEfGh23']);
    assert.ok(!('blockedBy' in m) && !('ownerPhone' in m) && !('blockReason' in m));
    await db.doc(`tv_shops/${OWNER}`).update({ status: 'active', blockedBy: admin.firestore.FieldValue.delete() });
  });

  // ── resolveShopLink ──
  await check('L1 resolveShopLink: ownerUid qo‘shildi; ownerPhone eski APK uchun qoladi', async () => {
    const r = await call('resolveShopLink', { publicId: 'AbCdEfGh23' });
    assert.deepStrictEqual([r.available, r.ownerUid, r.ownerPhone], [true, U[OWNER], OWNER]);
  });

  // ── S2 actor alias ──
  let aliasA = '';
  await check('A1 getMyActorAlias: admin — adm_… (barqaror); oddiy foydalanuvchi — rad', async () => {
    aliasA = (await call('getMyActorAlias', {}, ADMIN)).alias;
    assert.ok(/^adm_[0-9a-f]{12}$/.test(aliasA), aliasA);
    assert.strictEqual((await call('getMyActorAlias', {}, ADMIN)).alias, aliasA);
    assert.strictEqual((await get(`users/${ADMIN}`)).actorAlias, aliasA);
    await assert.rejects(call('getMyActorAlias', {}, VIEWER));
  });
  await check('A2 adminSetShopStatus: tv_shops.blockedBy — tahallus; admin_audit — haqiqiy raqam', async () => {
    await call('adminSetShopStatus', { ownerPhone: OWNER, status: 'blocked', reason: 'tekshiruv' }, ADMIN);
    assert.strictEqual((await get(`tv_shops/${OWNER}`)).blockedBy, aliasA);
    const audits = (await db.collection('admin_audit').where('kind', '==', 'shop_block').get()).docs.map((d) => d.data());
    assert.strictEqual(audits[0].actor, ADMIN);
    await call('adminSetShopStatus', { ownerPhone: OWNER, status: 'active', reason: 'tekshirildi' }, ADMIN);
  });

  // ── S3 restoran sinovchilari ──
  await check('B1 adminSetRestaurantBookings: public — ommaviy testerIds [], maxfiy ro‘yxat to‘liq, updatedBy tahallus', async () => {
    await call('adminSetRestaurantBookings', { stage: 'public', testerIds: [VIEWER], reason: 'r' }, ADMIN);
    const pub = await get('settings/restaurant_bookings');
    assert.deepStrictEqual([pub.stage, pub.testerIds, pub.updatedBy], ['public', [], aliasA]);
    assert.deepStrictEqual((await get('server_config/restaurant_testers')).bookings, [VIEWER]);
    assert.deepStrictEqual((await get('restaurant_bookings_history/v1')).testerIds, [VIEWER], 'tarix (admin) to‘liq');
  });
  await check('B2 internal — ommaviy ro‘yxat to‘liq (eski APK); takror (o‘zgarishsiz) — versiya oshmaydi', async () => {
    const r = await call('adminSetRestaurantBookings', { stage: 'internal', reason: 'r' }, ADMIN);
    assert.strictEqual(r.version, 2);
    assert.deepStrictEqual((await get('settings/restaurant_bookings')).testerIds, [VIEWER]);
    const again = await call('adminSetRestaurantBookings', { stage: 'internal', reason: 'r' }, ADMIN);
    assert.deepStrictEqual([again.changed, again.version], [false, 2]);
  });
  await check('B3 adminSetRestaurantSections: public — ommaviy [] / maxfiy to‘liq', async () => {
    await call('adminSetRestaurantSections', { sections: { cheap: 'public' }, testerIds: [VIEWER], reason: 'r' }, ADMIN);
    assert.deepStrictEqual((await get('settings/restaurant_sections')).testerIds, []);
    assert.deepStrictEqual((await get('server_config/restaurant_testers')).sections, [VIEWER]);
    assert.deepStrictEqual((await get('server_config/restaurant_testers')).bookings, [VIEWER], 'boshqa tur saqlandi (merge)');
  });
  await check('B4 getRestaurantsAccess({features}) — sinovchi bron ko‘radi, boshqasi yo‘q; features’siz — eski javob', async () => {
    await db.doc('module_config/restaurants_all').set({ restaurants: { stage: 'public', testerIds: [] } });
    // Ommaviy ro'yxatni ataylab bo'shatamiz: server maxfiy hujjatdan o'qishi shart.
    await db.doc('settings/restaurant_bookings').update({ testerIds: [] });
    const t = await call('getRestaurantsAccess', { features: true }, VIEWER);
    assert.deepStrictEqual([t.allowed, t.bookings, t.sections], [true, true, ['cheap']]);
    const o = await call('getRestaurantsAccess', { features: true }, V2);
    assert.deepStrictEqual([o.bookings, o.sections], [false, ['cheap']]);
    assert.deepStrictEqual(Object.keys(await call('getRestaurantsAccess', {}, V2)).sort(), ['allowed', 'stage']);
  });

  // ── S4 tutors v2 ──
  await check('T1 tutorSaveProfile: v1 + v2 karta/kontakt (tutorId = cardId, telefon yo‘q); tutorTrack cardId bilan; yashirish — ikkalasi o‘chadi', async () => {
    await db.doc('geo_districts/gurlan').set({ regionId: 'xorazm' });
    const PROFILE = {
      fullName: 'Алиев Вали', photoUrl: '', subjects: ['math'], titles: [], centerKind: 'independent', centerName: '',
      scope: 'district', districtId: 'gurlan', lessonMode: 'both', prices: { individualOffline: 50000 }, telegram: '', phone: '+998 91 100 00 99',
    };
    const r = await call('tutorSaveProfile', { profile: PROFILE }, OWNER);
    assert.strictEqual(r.listed, true);
    const p = await get(`tutor_profiles/${OWNER}`);
    assert.ok(/^tc_[0-9a-f]{24}$/.test(p.cardId), p.cardId);
    const v2 = await get(`tutor_cards_v2/${p.cardId}`);
    assert.strictEqual(v2.tutorId, p.cardId);
    assert.ok(!JSON.stringify(v2).includes(OWNER.slice(3)), 'v2 kartada egasi raqami yo‘q');
    assert.ok(await get(`tutor_cards/${OWNER}`), 'v1 (eski APK) ham');
    assert.ok(await get(`tutor_contacts_v2/${p.cardId}`));
    await call('tutorSaveProfile', { profile: { ...PROFILE, fullName: 'Алиев Вали 2' } }, OWNER);
    assert.strictEqual((await get(`tutor_profiles/${OWNER}`)).cardId, p.cardId, 'cardId barqaror');
    const t = await call('tutorTrack', { kind: 'view', tutorId: p.cardId }, VIEWER);
    assert.strictEqual(t.counted, true);
    assert.strictEqual((await get(`tutor_stats/${OWNER}`)).views, 1);
    assert.strictEqual((await call('tutorTrack', { kind: 'view', tutorId: p.cardId }, OWNER)).counted, false, 'o‘zi');
    await call('adminTutorSetState', { tutorId: OWNER, state: 'hidden', reason: 'tolov' }, ADMIN);
    assert.strictEqual(await get(`tutor_cards_v2/${p.cardId}`), null);
    assert.strictEqual(await get(`tutor_contacts_v2/${p.cardId}`), null);
    assert.strictEqual(await get(`tutor_cards/${OWNER}`), null);
  });

  // ── marshrut taklifi pushi (эга 2026-12-15 «ҳа»: qabulgacha yo'lovchi raqami yo'q — sukut) ──
  await check('P1 onMarshrutTripCreate: push matni va data.userPhone’da yo‘lovchi raqami YO‘Q; tripId bor (ilova faqat shuni o‘qiydi)', async () => {
    const sent = [];
    // FCM эмулятори йўқ — `admin.messaging` (getter) шу тест вақтида сохта юборувчи билан алмаштирилади.
    Object.defineProperty(admin, 'messaging', {
      configurable: true, value: () => ({ send: async (m) => { sent.push(m); return 'id'; } }),
    });
    try {
      await db.doc(`users/${V2}`).set({ fcmToken: 'tok_driver' }, { merge: true });
      await db.doc('trips/t1').set({ taxiType: 'marshrut', status: 'pending', targetDriverId: V2, userPhone: VIEWER,
        pickupMfy: 'Gurlan', dropoffMfy: 'Urganch', offerTimeoutSeconds: 30 });
      await fns.onMarshrutTripCreate.run(await db.doc('trips/t1').get(), { params: { tripId: 't1' } });
    } finally {
      delete admin.messaging;
    }
    assert.strictEqual(sent.length, 1);
    const m = sent[0];
    assert.ok(!JSON.stringify(m).includes(VIEWER.slice(3)), JSON.stringify(m));
    assert.strictEqual(m.data.userPhone, '');
    assert.strictEqual(m.data.tripId, 't1');
    assert.strictEqual(m.notification.body, 'Gurlan → Urganch');
  });

  const failed = results.filter((r) => !r).length;
  console.log(`\n${results.length - failed}/${results.length} privacy2 CF checks passed.`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => {
  console.error('FATAL', e);
  process.exit(1);
});
