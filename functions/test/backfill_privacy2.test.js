/**
 * tools/backfill_privacy2.js (махфийлик 2-қисм, эга 2026-12-15) — Firestore + Auth Emulator:
 * DRY RUN ёзмайди → APPLY (ҳар қадам) → текширув → такрор = 0 → ROLLBACK backup'дан тиклайди.
 *
 *   firebase emulators:exec --only firestore,auth --project demo-privacy2-srv --config <cfg> "node test/backfill_privacy2.test.js"
 */
'use strict';
const assert = require('assert');
const fs = require('fs');
const path = require('path');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18741';
process.env.FIREBASE_AUTH_EMULATOR_HOST = process.env.FIREBASE_AUTH_EMULATOR_HOST || '127.0.0.1:19741';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-privacy2-srv';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const admin = require('firebase-admin');
admin.initializeApp({ projectId: process.env.GCLOUD_PROJECT });
const db = admin.firestore();
const auth = admin.auth();
const tool = require('../tools/backfill_privacy2');
const { createOwnerUid } = require('../owner_uid');
const actorAliasLib = require('../actor_alias');

const A = '998911000051';
const B = '998911000052';
const ADM = '998901110050';
const GONE = '998911000059'; // users'да deleted:true
const UA = 'BfOwnerA00000000000000051';
const UB = 'BfOwnerB00000000000000052';
const UG = 'BfGone000000000000000059';
const PROJECT = process.env.GCLOUD_PROJECT;

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) { results.push(false); console.log(`FAIL - ${name} :: ${e.stack || e.message}`); }
};
const get = async (p) => { const s = await db.doc(p).get(); return s.exists ? s.data() : null; };
const quiet = () => {};

async function clear() {
  await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  await fetch(`http://${process.env.FIREBASE_AUTH_EMULATOR_HOST}/emulator/v1/projects/${PROJECT}/accounts`, { method: 'DELETE' });
}

async function seed() {
  await auth.createUser({ uid: UA, phoneNumber: `+${A}` });
  await auth.createUser({ uid: UB, phoneNumber: `+${B}` });
  await auth.createUser({ uid: UG, phoneNumber: `+${GONE}` });
  await db.doc(`users/${A}`).set({ phone: A, role: 'user' });
  await db.doc(`users/${B}`).set({ phone: B, role: 'user', authUid: UB });
  await db.doc(`users/${GONE}`).set({ deleted: true });
  await db.doc(`users/${ADM}`).set({ phone: ADM, role: 'admin' });
  await db.doc('tv_clips/c1').set({ ownerPhone: A, status: 'active', title: 'a' });
  await db.doc('tv_clips/c2').set({ ownerPhone: B, ownerUid: UB, status: 'active' });
  await db.doc('tv_clips/c3').set({ ownerPhone: '998911000058', status: 'active' }); // Auth'да йўқ
  await db.doc('tv_clips/c4').set({ ownerPhone: A, ownerUid: 'plantedForeignUid', status: 'active' }); // мижоз ёзган бегона uid
  await db.doc('tv_clips/c1/comments/k1').set({ authorPhone: B, authorName: 'B', type: 'text', text: 'x' });
  await db.doc('tv_clips/c1/comments/k2').set({ authorUid: UA, authorName: 'A', type: 'text', text: 'y' });
  await db.doc('tv_shop_items/i1').set({ ownerPhone: A, status: 'active', moderatedBy: ADM,
    promo: { kind: 'discount', approvedBy: ADM }, promoState: { status: 'active', decidedBy: ADM } });
  await db.doc('tv_shop_items/i2').set({ ownerPhone: A, status: 'active', moderatedBy: 'auto' });
  await db.doc(`tv_public_profiles/${A}`).set({ name: 'Kanal A', followerCount: 2, totalViewCount: 7,
    photoUrl: `https://x/o/tv_profile%2F${A}%2Fa.jpg?t` });
  await db.doc(`tv_shops/${A}`).set({ ownerPhone: A, name: 'Dokon A', status: 'active', publicId: 'AbCdEfGh23', blockedBy: ADM });
  await db.doc(`tutor_profiles/${A}`).set({ listed: true, fullName: 'Ustoz', subjects: ['math'], titles: [], centerKind: 'independent',
    scope: 'district', districtId: 'gurlan', lessonMode: 'both', prices: { individualOffline: 50000 }, phone: '+998911000099' });
  await db.doc(`tutor_profiles/${B}`).set({ listed: false, fullName: 'Yashirin' });
  await db.doc('settings/restaurant_bookings').set({ stage: 'public', testerIds: [A, B], updatedBy: ADM });
  await db.doc('settings/restaurant_sections').set({ sections: { cheap: 'internal' }, testerIds: [A] });
  await db.doc('restaurants/r1').set({ status: 'approved', approvedBy: ADM, name: 'Cafe' });
  await db.doc('module_config/restaurants_all').set({ restaurants: { stage: 'public' }, updatedBy: ADM });
}

const deps = () => ({ db, admin, auth, ownerUid: createOwnerUid({ db, auth }), actorAlias: actorAliasLib.createActorAlias({ db }) });
const args = (apply, extra = {}) => ({ project: PROJECT, apply, resume: false, limit: null, ...extra });

async function snapshotAll() {
  const out = {};
  for (const col of ['users', 'tv_clips', 'tv_shop_items', 'tv_public_profiles_u', 'tv_shops_u', 'tutor_profiles', 'tutor_cards_v2',
    'tutor_contacts_v2', 'settings', 'server_config', 'restaurants', 'module_config']) {
    for (const d of (await db.collection(col).get()).docs) out[d.ref.path] = d.updateTime.toMillis();
  }
  for (const d of (await db.collectionGroup('comments').get()).docs) out[d.ref.path] = d.updateTime.toMillis();
  return out;
}

async function main() {
  await clear();
  await seed();
  const created = [];
  const runStep = async (name, apply) => {
    const r = await tool.runStep(name, deps(), args(apply), quiet);
    if (r.backupFile) created.push(r.backupFile);
    return r;
  };

  await check('D1 DRY RUN (hamma qadam): hech narsa yozilmaydi; nomzodlar sanaladi', async () => {
    const before = await snapshotAll();
    const counts = {};
    for (const s of tool.STEPS) counts[s] = (await runStep(s, false)).candidates;
    assert.deepStrictEqual(await snapshotAll(), before);
    assert.deepStrictEqual(counts, {
      users_auth_uid: 1, clips_owner_uid: 2, items_owner_uid: 2, comments_author_uid: 1, profiles_mirror: 1, shops_mirror: 1,
      tutor_card_ids: 1, restaurant_testers: 2, actor_alias: 5, // ҳужжатлар сони (i1, tv_shops/A, settings, r1, module_config)
    });
  });

  await check('A1 APPLY users_auth_uid: A — yozildi; B (bor) / o‘chirilgan qobiq — tegilmadi', async () => {
    const r = await runStep('users_auth_uid', true);
    assert.deepStrictEqual([r.writtenDocs, r.verifiedBad, r.errors], [1, 0, 0]);
    assert.strictEqual((await get(`users/${A}`)).authUid, UA);
    assert.ok(!('authUid' in (await get(`users/${GONE}`))));
    assert.ok(r.backupFile && fs.existsSync(r.backupFile));
  });
  await check('A2 APPLY clips/items/comments ownerUid/authorUid; Auth’da yo‘q egasi — tegilmadi', async () => {
    for (const s of ['clips_owner_uid', 'items_owner_uid', 'comments_author_uid']) {
      const r = await runStep(s, true);
      assert.strictEqual(r.verifiedBad, 0, s);
    }
    assert.strictEqual((await get('tv_clips/c1')).ownerUid, UA);
    assert.strictEqual((await get('tv_clips/c4')).ownerUid, UA, 'бегона (мижоз ёзган) ownerUid алмаштирилди');
    assert.strictEqual((await get('tv_clips/c2')).ownerUid, UB, 'тўғри қиймат — тегилмади');
    assert.ok(!('ownerUid' in (await get('tv_clips/c3'))));
    assert.strictEqual((await get('tv_shop_items/i1')).ownerUid, UA);
    const k1 = await get('tv_clips/c1/comments/k1');
    assert.deepStrictEqual([k1.authorUid, k1.authorPhone], [UB, B], 'authorPhone o‘chirilmaydi (cutoff’gacha)');
  });
  await check('A3 APPLY ko‘zgular: telefonsiz; blockedBy yo‘q', async () => {
    await runStep('profiles_mirror', true);
    await runStep('shops_mirror', true);
    const p = await get(`tv_public_profiles_u/${UA}`);
    assert.deepStrictEqual([p.name, p.photoUrl, p.followerCount, p.totalViewCount], ['Kanal A', '', 2, 7]);
    const s = await get(`tv_shops_u/${UA}`);
    assert.deepStrictEqual([s.name, s.publicId, 'blockedBy' in s], ['Dokon A', 'AbCdEfGh23', false]);
  });
  await check('A4 APPLY tutor_card_ids: faqat ko‘rinadigan; cardId + v2 karta/kontakt', async () => {
    await runStep('tutor_card_ids', true);
    const cardId = (await get(`tutor_profiles/${A}`)).cardId;
    assert.ok(/^tc_[0-9a-f]{24}$/.test(cardId));
    assert.strictEqual((await get(`tutor_cards_v2/${cardId}`)).tutorId, cardId);
    assert.strictEqual((await get(`tutor_contacts_v2/${cardId}`)).phone, '+998911000099');
    assert.ok(!('cardId' in (await get(`tutor_profiles/${B}`))));
  });
  await check('A5 APPLY restaurant_testers: maxfiy hujjat to‘liq; public bosqichda ommaviy [] ; internal bosqichda — qoladi', async () => {
    await runStep('restaurant_testers', true);
    assert.deepStrictEqual(await get('server_config/restaurant_testers').then((d) => [d.bookings, d.sections]), [[A, B], [A]]);
    assert.deepStrictEqual((await get('settings/restaurant_bookings')).testerIds, []);
    assert.deepStrictEqual((await get('settings/restaurant_sections')).testerIds, [A]);
  });
  await check('A6 APPLY actor_alias: telefonlar → bitta adm_ tahallus (ichma-ich maydonlar ham); auto — tegilmadi', async () => {
    await runStep('actor_alias', true);
    const alias = (await get(`users/${ADM}`)).actorAlias;
    assert.ok(/^adm_[0-9a-f]{12}$/.test(alias));
    const i1 = await get('tv_shop_items/i1');
    assert.deepStrictEqual([i1.moderatedBy, i1.promo.approvedBy, i1.promoState.decidedBy, i1.promo.kind], [alias, alias, alias, 'discount']);
    assert.strictEqual((await get('tv_shop_items/i2')).moderatedBy, 'auto');
    for (const p of ['restaurants/r1', 'module_config/restaurants_all', 'settings/restaurant_bookings', `tv_shops/${A}`]) {
      assert.ok(!JSON.stringify(await get(p)).includes(ADM.slice(3)), p);
    }
  });
  await check('I1 takror APPLY (hamma qadam) — nomzod 0 (idempotent)', async () => {
    for (const s of tool.STEPS) {
      const r = await runStep(s, true);
      assert.strictEqual(r.candidates, 0, s);
    }
  });
  await check('RB1 ROLLBACK clips_owner_uid backup’i: ownerUid olib tashlanadi; DRY rollback — yozmaydi', async () => {
    const file = created.find((f) => path.basename(f).startsWith('privacy2_clips_owner_uid_'));
    assert.ok(file);
    await tool.rollback({ db, admin }, file, false, quiet);
    assert.strictEqual((await get('tv_clips/c1')).ownerUid, UA);
    await tool.rollback({ db, admin }, file, true, quiet);
    assert.ok(!('ownerUid' in (await get('tv_clips/c1'))));
    assert.strictEqual((await get('tv_clips/c2')).ownerUid, UB, 'backup’da yo‘q hujjat — tegilmadi');
  });
  await check('RB2 ROLLBACK ko‘zgu (yo‘q edi → o‘chadi) va restaurant_testers (eski ommaviy ro‘yxat qaytadi)', async () => {
    await tool.rollback({ db, admin }, created.find((f) => path.basename(f).startsWith('privacy2_profiles_mirror_')), true, quiet);
    assert.strictEqual(await get(`tv_public_profiles_u/${UA}`), null);
    await tool.rollback({ db, admin }, created.find((f) => path.basename(f).startsWith('privacy2_restaurant_testers_')), true, quiet);
    assert.deepStrictEqual((await get('settings/restaurant_bookings')).testerIds, [A, B]);
    assert.strictEqual(await get('server_config/restaurant_testers'), null);
  });
  await check('P1 --limit va progress fayli (resume uchun)', async () => {
    const r = await tool.runStep('clips_owner_uid', deps(), args(true, { limit: 1 }), quiet);
    if (r.backupFile) created.push(r.backupFile);
    assert.strictEqual(r.candidates, 1);
    const prog = path.join(__dirname, '..', 'tools', 'backup', `privacy2_clips_owner_uid_${PROJECT}.progress.json`);
    assert.ok(fs.existsSync(prog));
    created.push(prog);
  });

  for (const f of new Set(created)) { try { fs.unlinkSync(f); } catch (_) { /* noop */ } }
  for (const f of fs.readdirSync(path.join(__dirname, '..', 'tools', 'backup')).filter((n) => n.includes(`_${PROJECT}`))) {
    fs.unlinkSync(path.join(__dirname, '..', 'tools', 'backup', f));
  }
  const failed = results.filter((r) => !r).length;
  console.log(`\n${results.length - failed}/${results.length} backfill_privacy2 checks passed.`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => {
  console.error('FATAL', e);
  process.exit(1);
});
