/**
 * `tools/migrate_tv_media_phone_free.js` — махфийлик 2-қисм S1 (эга 2026-12-15): uid манбаи (Identity Toolkit REST
 * `accounts:lookup` — фойдаланувчи ADC, ва firebase-admin захира), `users.authUid` текшируви, дўкон маҳсулоти расмлари
 * (`tv_shop/` → `tv_shop_u/`), progress/resume, verify (метадата + token), rollback.
 * Firestore + Storage + Auth ЭМУЛЯТОРЛАРИ (ҳақиқий Storage амаллари: copy/setMetadata/getMetadata):
 *
 *   firebase emulators:exec --only firestore,storage,auth --project demo-<id> --config <cfg> \
 *     "node test/migrate_tv_media_phone_free_s1_cf.test.js"
 */
'use strict';
const assert = require('assert');
const fs = require('fs');
const path = require('path');

for (const k of ['FIRESTORE_EMULATOR_HOST', 'FIREBASE_STORAGE_EMULATOR_HOST', 'FIREBASE_AUTH_EMULATOR_HOST']) {
  if (!process.env[k]) throw new Error(`${k} yo'q — emulators:exec --only firestore,storage,auth bilan ishga tushiring`);
}
const PROJECT = process.env.GCLOUD_PROJECT || '';
if (!/^demo-/.test(PROJECT)) throw new Error('demo-* loyiha kerak');

const admin = require('firebase-admin');
const B = `${PROJECT}.appspot.com`;
if (!admin.apps.length) admin.initializeApp({projectId: PROJECT, storageBucket: B});
const db = admin.firestore();
const bucket = admin.storage().bucket(B);
const tool = require('../tools/migrate_tv_media_phone_free');
const {shopItemMediaRelocated, planShopItemWrite} = require('../market_moderation');
const {tvClipMediaRelocated} = require('../tv_clip_moderation');

const A = '998911000021'; // Auth бор
const D = '998911000022'; // Auth бор
const C = '998911000023'; // Auth йўқ
const M = '998911000024'; // Auth бор, users.authUid бошқа
const UID_A = 'Ua7PzR2mK9bT4wLs8VnD3cYh1J0a';
const UID_D = 'Ud5NcE1rQ8tW3yUi6oPa2sDf7GhK';
const UID_M = 'Um3QwE4rT5yU6iO7pA8sD9fG0hJk';
const url = (p, token = 'old') => `https://firebasestorage.googleapis.com/v0/b/${B}/o/${encodeURIComponent(p)}?alt=media&token=${token}`;
const get = async (p) => (await db.doc(p).get()).data();
const ts = (ms) => ({toMillis: () => ms});

const results = [];
const check = async (name, fn) => {
  try {
    await fn();
    results.push(true);
    console.log(`PASS - ${name}`);
  } catch (e) {
    results.push(false);
    console.log(`FAIL - ${name} :: ${e.stack || e.message}`);
  }
};

async function clearFirestore() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${PROJECT}/databases/(default)/documents`, {method: 'DELETE'});
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
async function putObject(p, body) {
  await bucket.file(p).save(Buffer.from(body), {
    resumable: false,
    metadata: {contentType: 'image/jpeg', cacheControl: 'public, max-age=31536000, immutable',
      metadata: {firebaseStorageDownloadTokens: 'old'}},
  });
}
async function ensureAuthUser(uid, phone) {
  try {
    await admin.auth().createUser({uid, phoneNumber: `+${phone}`});
  } catch (e) {
    if (!/already|exists/i.test(String(e.code || e.message))) throw e;
  }
}
function cleanupFiles() {
  const dir = path.join(__dirname, '..', 'tools', 'backup');
  if (!fs.existsSync(dir)) return;
  for (const f of fs.readdirSync(dir)) {
    if (f.startsWith(`tv_media_phone_free_${PROJECT}_`)) fs.unlinkSync(path.join(dir, f));
  }
}

/** Сохта fetch: сўровларни ёзиб олади, [respond] жавоб беради. */
function fakeFetch(respond) {
  const calls = [];
  const fn = async (u, init) => {
    const body = JSON.parse(init.body);
    calls.push({url: u, method: init.method, headers: init.headers, body});
    const r = await respond(body, calls.length);
    return {ok: r.status === 200, status: r.status, json: async () => r.json};
  };
  fn.calls = calls;
  return fn;
}

async function main() {
  cleanupFiles();
  await ensureAuthUser(UID_A, A);
  await ensureAuthUser(UID_D, D);
  await ensureAuthUser(UID_M, M);
  const ops = tool.gcsOps(bucket);
  const logs = [];
  const log = (l) => logs.push(String(l));
  const authLookup = await tool.buildAuthLookup({project: PROJECT, auth: 'auto'}, admin);
  const deps = {db, admin, auth: authLookup, ops, log};
  const args = (extra = {}) => ({project: PROJECT, bucket: B, only: 'all', limit: Infinity, apply: false,
    allowProduction: false, resume: false, ...extra});

  await check('U1 REST accounts:lookup — URL/usul/sarlavhalar (Bearer + x-goog-user-project), tana phoneNumber[], 100 tadan', async () => {
    const phones = Array.from({length: 250}, (_, i) => `99890${String(1000000 + i)}`);
    const f = fakeFetch((body) => ({status: 200, json: {kind: 'identitytoolkit#GetAccountInfoResponse',
      users: body.phoneNumber.slice(0, 2).map((p, i) => ({localId: `uid_${p.slice(-4)}_${i}`, phoneNumber: p}))
        .concat([{localId: 'begona_uid', phoneNumber: '+998999999999'}])}}));
    const src = tool.restAuthLookup({project: 'master-taxi-gurlan', quotaProject: 'master-taxi-gurlan',
      getAccessToken: async () => 'tok123', fetchImpl: f});
    const stats = {};
    const map = await tool.uidsForPhones(src, phones, stats);
    assert.strictEqual(f.calls.length, 3);
    assert.deepStrictEqual(f.calls.map((c) => c.body.phoneNumber.length), [100, 100, 50]);
    const c0 = f.calls[0];
    assert.strictEqual(c0.url, 'https://identitytoolkit.googleapis.com/v1/projects/master-taxi-gurlan/accounts:lookup');
    assert.strictEqual(c0.method, 'POST');
    assert.strictEqual(c0.headers.authorization, 'Bearer tok123');
    assert.strictEqual(c0.headers['x-goog-user-project'], 'master-taxi-gurlan');
    assert.strictEqual(c0.headers['content-type'], 'application/json');
    assert.ok(c0.body.phoneNumber.every((p) => /^\+\d{12}$/.test(p)), 'E.164');
    assert.deepStrictEqual(Object.keys(c0.body), ['phoneNumber']);
    assert.strictEqual(map.size, 6, 'har chaqiruvdan 2 ta; so\'ralmagan raqam qabul qilinmaydi');
    assert.ok(!map.has('998999999999'));
    assert.strictEqual(stats.uidLookupCalls, 3);
  });

  await check('U2 REST: 503 → qayta urinish → OK; 403 → AUTH_LOOKUP_HTTP_403 (raqam yashirin); users yo\'q → bo\'sh', async () => {
    const sleeps = [];
    const f = fakeFetch((body, n) => (n === 1 ? {status: 503, json: {}} : {status: 200,
      json: {users: [{localId: UID_A, phoneNumber: body.phoneNumber[0]}]}}));
    const src = tool.restAuthLookup({project: 'p', quotaProject: 'p', getAccessToken: async () => 't', fetchImpl: f,
      sleep: async (ms) => sleeps.push(ms)});
    assert.deepStrictEqual([...(await tool.uidsForPhones(src, [A])).entries()], [[A, UID_A]]);
    assert.deepStrictEqual(sleeps, [500]);
    const denied = tool.restAuthLookup({project: 'p', quotaProject: 'p', getAccessToken: async () => 't',
      fetchImpl: fakeFetch(() => ({status: 403, json: {error: {message: `PERMISSION_DENIED +${A}`, status: 'PERMISSION_DENIED'}}}))});
    await assert.rejects(() => tool.uidsForPhones(denied, [A]), (e) => /^AUTH_LOOKUP_HTTP_403/.test(e.message)
      && !e.message.includes(A) && e.message.includes('***0021'));
    const empty = tool.restAuthLookup({project: 'p', getAccessToken: async () => 't',
      fetchImpl: fakeFetch(() => ({status: 200, json: {kind: 'x'}}))});
    assert.strictEqual((await tool.uidsForPhones(empty, [A])).size, 0);
    const noQuota = fakeFetch(() => ({status: 200, json: {}}));
    await tool.uidsForPhones(tool.restAuthLookup({project: 'p', getAccessToken: async () => 't', fetchImpl: noQuota}), [A]);
    assert.ok(!('x-goog-user-project' in noQuota.calls[0].headers), 'kvota loyihasi berilmasa — sarlavha yo\'q');
  });

  await check('U3 HAQIQIY REST shakli: Auth emulatoridagi accounts:lookup (Bearer owner) = firebase-admin getUsers (zaxira)', async () => {
    const rest = await tool.buildAuthLookup({project: PROJECT, auth: 'rest'}, admin);
    assert.strictEqual(rest.source, 'rest');
    const viaRest = await tool.uidsForPhones(rest, [A, D, C]);
    const viaAdmin = await tool.uidsForPhones(admin.auth(), [A, D, C]);
    assert.deepStrictEqual([...viaRest.entries()].sort(), [[A, UID_A], [D, UID_D]]);
    assert.deepStrictEqual([...viaAdmin.entries()].sort(), [...viaRest.entries()].sort());
    assert.strictEqual(authLookup.source, 'admin', 'auto + emulator → firebase-admin');
  });

  await check('U4 buildAuthLookup: Firestore emulatorida Auth emulatori yo\'q — RAD (haqiqiy Auth\'ga ketmaydi); --auth noto\'g\'ri — rad', async () => {
    await assert.rejects(() => tool.buildAuthLookup({project: PROJECT, auth: 'auto'}, admin,
        {FIRESTORE_EMULATOR_HOST: 'x'}), /FIREBASE_AUTH_EMULATOR_HOST/);
    await assert.rejects(() => tool.buildAuthLookup({project: PROJECT, auth: 'magic'}, admin, {}), /--auth/);
    class UserRefreshClient {}
    class JWT {}
    assert.strictEqual(tool.isUserCredentialClient(new UserRefreshClient()), true);
    assert.strictEqual(tool.isUserCredentialClient(new JWT()), false);
    const a = tool.parseArgs(['--project', 'p', '--auth', 'rest', '--quota-project', 'q', '--resume', '--only', 'shop_items',
      '--moderation-guard-deployed']);
    assert.deepStrictEqual([a.auth, a.quotaProject, a.resume, a.only, a.moderationGuardDeployed], ['rest', 'q', true, 'shop_items', true]);
    assert.deepStrictEqual([tool.parseArgs(['--project', 'p']).auth, tool.parseArgs(['--project', 'p']).resume], ['auto', false]);
  });

  // ── Klip/profil: haqiqiy Storage emulatori ──
  const CV = `tv_clips/${A}/1_v.mp4`;
  const CP = `tv_clips/${A}/poster_1_v.jpg`;
  const CP2 = `tv_clips/${D}/poster_2_v.jpg`;
  const CPM = `tv_clips/${M}/poster_3_v.jpg`;
  const AV = `tv_profile/${A}/avatar_1.jpg`;
  const SHOPP = `tv_shop/${A}/item_shop_as_poster.jpg`;
  async function seedClips() {
    await clearFirestore();
    for (const [p, b] of [[CV, 'video-bytes'], [CP, 'poster-a'], [CP2, 'poster-d'], [CPM, 'poster-m'], [AV, 'avatar-a'], [SHOPP, 'shop-p']]) {
      await putObject(p, b);
    }
    await db.doc('tv_clips/a1').set({ownerPhone: A, status: 'active', title: 'Olma', videoUrl: url(CV), posterUrl: url(CP)});
    await db.doc('tv_clips/d1').set({ownerPhone: D, status: 'active', posterUrl: url(CP2)});
    await db.doc('tv_clips/m1').set({ownerPhone: M, status: 'active', posterUrl: url(CPM)});
    await db.doc('tv_clips/s1').set({ownerPhone: A, status: 'active', posterUrl: url(SHOPP)});
    await db.doc(`users/${M}`).set({phone: M, authUid: 'BoshqaUid0000000000000000001'});
    await db.doc(`users/${A}`).set({phone: A, authUid: UID_A});
    await db.doc(`tv_public_profiles/${A}`).set({name: 'Ali', photoUrl: url(AV)});
  }

  let clipBackup = null;
  await check('C1 users.authUid farqli → ko\'chirilmaydi (uidMismatch); teng/yo\'q → ko\'chadi; tv_shop/ dagi klip posteri — klipda TEGILMAYDI', async () => {
    await seedClips();
    const dry = await tool.migrate(deps, args({only: 'clips', clipFields: ['posterUrl']}));
    assert.deepStrictEqual([dry.clipsToMove, dry.uidMismatch, dry.copied, dry.backup], [2, 1, 0, null]);
    assert.strictEqual(fs.existsSync(tool.progressPathOf(args({only: 'clips', clipFields: ['posterUrl']}))), false, 'dry-run progress yozmaydi');
    assert.ok(tool.planClip('s1', {ownerPhone: A, posterUrl: url(SHOPP)}, () => UID_A).skip === 'nothing_to_move');
    assert.ok(tool.planClip('x', {ownerPhone: A, posterUrl: url(AV)}, () => UID_A).skip === 'nothing_to_move');
    assert.ok(!logs.some((l) => l.includes(A) || l.includes(D) || l.includes(M)), 'logda telefon yo\'q');
  });

  await check('C2 APPLY --posters-only --limit 1 → bitta; --resume → qolgani, O\'SHA backup; haqiqiy Storage: nusxa + yangi token, eski fayl qoladi', async () => {
    logs.length = 0;
    const a = args({only: 'clips', clipFields: ['posterUrl'], apply: true, limit: 1});
    const s1 = await tool.migrate(deps, a);
    assert.deepStrictEqual([s1.clipsToMove, s1.copied, s1.docsUpdated], [1, 1, 1]);
    const a1 = await get('tv_clips/a1');
    assert.ok(a1.posterUrl.includes(encodeURIComponent(`tv_clips_u/${UID_A}/poster_1_v.jpg`)));
    assert.strictEqual(a1.videoUrl, url(CV), 'posters-only — video joyida');
    assert.strictEqual((await get('tv_clips/d1')).posterUrl, url(CP2), 'limit: d1 navbat kutadi');
    const prog = JSON.parse(fs.readFileSync(tool.progressPathOf(a), 'utf8'));
    assert.strictEqual(prog.cursors.tv_clips, 'a1');
    assert.strictEqual(prog.backup, s1.backup);
    const s2 = await tool.migrate(deps, {...a, limit: Infinity, resume: true});
    assert.deepStrictEqual([s2.clipsToMove, s2.copied, s2.uidMismatch, s2.backup], [1, 1, 1, s1.backup]);
    assert.ok((await get('tv_clips/d1')).posterUrl.includes(encodeURIComponent(`tv_clips_u/${UID_D}/`)));
    assert.strictEqual((await get('tv_clips/m1')).posterUrl, url(CPM), 'uid farqli — tegilmadi');
    const [exists] = await bucket.file(CP).exists();
    assert.ok(exists, 'eski fayl O\'CHIRILMADI');
    const [meta] = await bucket.file(`tv_clips_u/${UID_A}/poster_1_v.jpg`).getMetadata();
    assert.ok(meta.metadata.firebaseStorageDownloadTokens.split(',').includes(tool.tokenOfUrl(a1.posterUrl)));
    assert.notStrictEqual(tool.tokenOfUrl(a1.posterUrl), 'old', 'URL\'da manbaning eski tokeni emas — yangisi');
    assert.strictEqual(meta.md5Hash, (await bucket.file(CP).getMetadata())[0].md5Hash);
    assert.strictEqual(tvClipMediaRelocated({ownerPhone: A, status: 'active', title: 'Olma', videoUrl: url(CV), posterUrl: url(CP)}, a1), true);
    const s3 = await tool.migrate(deps, {...a, limit: Infinity, resume: true});
    assert.deepStrictEqual([s3.clipsScanned, s3.copied], [0, 0], 'tugagan faza --resume da qayta skanerlanmaydi');
    clipBackup = s1.backup;
    const lines = fs.readFileSync(clipBackup, 'utf8').trim().split('\n');
    assert.strictEqual(lines.length, 3, 'sarlavha + 2 yozuv (bitta fayl)');
    assert.ok(!logs.some((l) => l.includes(A) || l.includes(D) || l.includes(M)), 'logda telefon yo\'q');
  });

  await check('C3 verify (haqiqiy metadata): hujjat yangi URL\'da, md5/hajm teng, URL tokeni obyektda; token buzilsa — objectBad', async () => {
    const v = await tool.verify(deps, {project: PROJECT, verify: clipBackup});
    assert.deepStrictEqual([v.records, v.docOk, v.docOther, v.objectOk, v.objectBad, v.tokenBad], [2, 2, 0, 2, 0, 0]);
    // URL tokeni obyektda yo'q (masalan, kimdir tokenni almashtirgan) → objectBad + tokenBad.
    const dPath = `tv_clips_u/${UID_D}/poster_2_v.jpg`;
    const tokenGone = {...ops, async meta(p) {
      const m = await ops.meta(p);
      return p === dPath ? {...m, token: 'boshqa', tokens: ['boshqa']} : m;
    }};
    const bad = await tool.verify({...deps, ops: tokenGone}, {project: PROJECT, verify: clipBackup});
    assert.deepStrictEqual([bad.objectBad, bad.tokenBad], [1, 1]);
    // Haqiqiy obyekt mazmuni boshqacha (md5 farq) → objectBad.
    await bucket.file(dPath).save(Buffer.from('boshqa-mazmun'), {resumable: false, metadata: {contentType: 'image/jpeg'}});
    const bad2 = await tool.verify(deps, {project: PROJECT, verify: clipBackup});
    assert.strictEqual(bad2.objectBad, 1);
    process.exitCode = 0;
  });

  await check('C4 rollback: dry-run — hech narsa; apply — eski URL\'lar qaytadi (yangi belgi bilan)', async () => {
    const dry = await tool.rollback(deps, {project: PROJECT, rollback: clipBackup, apply: false});
    assert.deepStrictEqual([dry.restored, dry.planned], [0, 2]);
    assert.ok((await get('tv_clips/a1')).posterUrl.includes('tv_clips_u'));
    const r = await tool.rollback(deps, {project: PROJECT, rollback: clipBackup, apply: true});
    assert.strictEqual(r.restored, 2);
    assert.deepStrictEqual([(await get('tv_clips/a1')).posterUrl, (await get('tv_clips/d1')).posterUrl], [url(CP), url(CP2)]);
  });

  // ── Do'kon mahsuloti rasmlari ──
  const S1 = `tv_shop/${A}/item_1.jpg`;
  const S2 = `tv_shop/${A}/item_2.jpg`;
  const S3 = `tv_shop/${D}/item_3.jpg`;
  const ADM = `tv_shop/998900000001/item_adm.jpg`; // admin yuklagan (begona papka)
  const EXT = 'https://example.com/x.jpg';
  const ADS = url(`ads/${A}/old_ad.jpg`);
  let itemBefore = null;
  async function seedShop() {
    await clearFirestore();
    for (const [p, b] of [[S1, 'i1'], [S2, 'i2'], [S3, 'i3'], [ADM, 'adm']]) await putObject(p, b);
    itemBefore = {ownerPhone: A, status: 'active', title: 'Olma', price: 5000, moderatedAt: admin.firestore.Timestamp.fromMillis(5000),
      photoUrls: [url(S1), EXT, url(S2), url(ADM)], photoUrl: url(S1),
      importImages: [{src: 'https://src/1.jpg', url: url(S1)}, {src: 'https://src/9.jpg', url: EXT}]};
    await db.doc('tv_shop_items/i1').set(itemBefore);
    await db.doc('tv_shop_items/i2').set({ownerPhone: D, status: 'expired', title: 'Nok', photoUrls: [url(S3)], photoUrl: url(S3)});
    await db.doc('tv_shop_items/i3').set({ownerPhone: C, status: 'active', title: 'X', photoUrls: [url(`tv_shop/${C}/n.jpg`)]});
    await db.doc('tv_shop_items/i4').set({ownerPhone: A, status: 'active', title: 'Y', photoUrls: [ADS]});
  }

  let shopBackup = null;
  await check('S1 shop_items DRY RUN: hech narsa yozilmaydi; sonlar (uid yo\'q, ads/ papkasi alohida); --only all mahsulotga tegmaydi', async () => {
    await seedShop();
    const dry = await tool.migrate(deps, args({only: 'shop_items'}));
    assert.deepStrictEqual([dry.shopItemsScanned, dry.shopItemsToMove, dry.shopItemsNoUid, dry.shopItemsOtherPhoneFolders,
      dry.objects, dry.missingObjects, dry.copied, dry.backup], [4, 2, 1, 1, 4, 0, 0, null]);
    assert.deepStrictEqual((await get('tv_shop_items/i1')).photoUrls, itemBefore.photoUrls);
    const all = await tool.migrate(deps, args({only: 'all', apply: true}));
    assert.strictEqual(all.shopItemsScanned, 0, '--only all = klip+profil');
    assert.deepStrictEqual((await get('tv_shop_items/i1')).photoUrls, itemBefore.photoUrls);
  });

  await check('S2 production\'da --only shop_items --apply — --moderation-guard-deployed\'siz RAD', async () => {
    const saved = process.env.FIREBASE_STORAGE_EMULATOR_HOST;
    delete process.env.FIREBASE_STORAGE_EMULATOR_HOST;
    try {
      await assert.rejects(() => tool.migrate(deps, args({only: 'shop_items', apply: true, allowProduction: true})),
          /moderation-guard-deployed/);
    } finally {
      process.env.FIREBASE_STORAGE_EMULATOR_HOST = saved;
    }
    assert.deepStrictEqual((await get('tv_shop_items/i1')).photoUrls, itemBefore.photoUrls);
  });

  await check('S3 APPLY --limit 1: photoUrls (tartib), photoUrl, importImages[].url — uid papkaga; boshqa URL\'lar joyida; mediaRelocatedAt; moderatsiya triggeri «ko\'chirish» deb biladi', async () => {
    logs.length = 0;
    const a = args({only: 'shop_items', apply: true, limit: 1});
    const s = await tool.migrate(deps, a);
    shopBackup = s.backup;
    assert.deepStrictEqual([s.shopItemsToMove, s.copied, s.docsUpdated, s.failed], [1, 3, 1, 0]);
    const i1 = await get('tv_shop_items/i1');
    const enc = (p) => encodeURIComponent(p);
    assert.ok(i1.photoUrls[0].includes(enc(`tv_shop_u/${UID_A}/item_1.jpg`)));
    assert.strictEqual(i1.photoUrls[1], EXT);
    assert.ok(i1.photoUrls[2].includes(enc(`tv_shop_u/${UID_A}/item_2.jpg`)));
    assert.ok(i1.photoUrls[3].includes(enc(`tv_shop_u/${UID_A}/item_adm.jpg`)), 'begona papka — EGANING uid papkasiga');
    assert.strictEqual(i1.photoUrl, i1.photoUrls[0]);
    assert.deepStrictEqual(i1.importImages.map((x) => x.src), ['https://src/1.jpg', 'https://src/9.jpg']);
    assert.strictEqual(i1.importImages[0].url, i1.photoUrls[0]);
    assert.strictEqual(i1.importImages[1].url, EXT);
    assert.ok(!JSON.stringify(i1.photoUrls).includes(A) && !i1.photoUrl.includes(A));
    assert.ok(i1.photoUrls.filter((u) => u.includes('tv_shop_u')).every((u) => tool.tokenOfUrl(u) !== 'old'), 'yangi token');
    assert.ok(i1.mediaRelocatedAt && typeof i1.mediaRelocatedAt.toMillis === 'function');
    assert.strictEqual(i1.status, 'active');
    assert.strictEqual(shopItemMediaRelocated(itemBefore, i1), true);
    assert.strictEqual(planShopItemWrite(itemBefore, i1, Date.now()), null, 'edit_pending YO\'Q');
    for (const p of [S1, S2, ADM]) assert.ok((await bucket.file(p).exists())[0], `${p} o'chmasin`);
    assert.strictEqual((await get('tv_shop_items/i2')).photoUrl, url(S3), 'limit');
    const recs = fs.readFileSync(shopBackup, 'utf8').trim().split('\n').slice(1).map((l) => JSON.parse(l));
    assert.deepStrictEqual(recs.map((r) => r.kind), ['shop_item', 'shop_item', 'shop_item', 'shop_item_doc']);
    assert.deepStrictEqual(recs[3].before.photoUrls, itemBefore.photoUrls, 'asl holat backup\'da');
    assert.ok(!logs.some((l) => l.includes(A) || l.includes(D)), 'logda telefon yo\'q');
  });

  await check('S4 --resume → i2 (expired qoladi), o\'sha backup; qayta ishga tushirish — 0 o\'zgarish; verify', async () => {
    const a = args({only: 'shop_items', apply: true, resume: true});
    const s = await tool.migrate(deps, a);
    assert.deepStrictEqual([s.shopItemsToMove, s.copied, s.shopItemsNoUid, s.backup], [1, 1, 1, shopBackup]);
    const i2 = await get('tv_shop_items/i2');
    assert.ok(i2.photoUrl.includes(encodeURIComponent(`tv_shop_u/${UID_D}/item_3.jpg`)));
    assert.strictEqual(i2.status, 'expired');
    assert.strictEqual(planShopItemWrite({ownerPhone: D, status: 'expired', title: 'Nok', photoUrls: [url(S3)], photoUrl: url(S3)}, i2, Date.now()), null);
    const again = await tool.migrate(deps, args({only: 'shop_items', apply: true}));
    assert.deepStrictEqual([again.shopItemsToMove, again.copied, again.docsUpdated], [0, 0, 0]);
    const v = await tool.verify(deps, {project: PROJECT, verify: shopBackup});
    assert.deepStrictEqual([v.records, v.docOk, v.docOther, v.objectOk, v.objectBad], [4, 4, 0, 4, 0]);
  });

  await check('S5 orada ega rasmni almashtirgan bo\'lsa — o\'sha rasmga tegilmaydi; qolgani ko\'chadi', async () => {
    await seedShop();
    // Ҳужжат режаси (скан) олингандан кейин, транзакциядан олдин эга расмларни алмаштиради (S2 метадатаси сўралганда).
    let raced = false;
    const racing = {...ops, async meta(p) {
      if (p === S2 && !raced) {
        raced = true;
        await db.doc('tv_shop_items/i1').update({photoUrls: [url(S1), url(`tv_shop/${A}/new.jpg`)]});
      }
      return ops.meta(p);
    }};
    const s = await tool.migrate({...deps, ops: racing}, args({only: 'shop_items', apply: true, limit: 1}));
    const i1 = await get('tv_shop_items/i1');
    assert.ok(i1.photoUrls[0].includes('tv_shop_u'));
    assert.strictEqual(i1.photoUrls[1], url(`tv_shop/${A}/new.jpg`), 'ega qo\'ygan URL saqlandi');
    assert.strictEqual(s.docsUpdated, 1);
  });

  await check('S6 rollback (shop): asl qiymatlar to\'liq qaytadi (photoUrls/photoUrl/importImages), yozuv ham «ko\'chirish»', async () => {
    const moved = await get('tv_shop_items/i1');
    // S5 dagi holat emas — S3/S4 backup'ini toza ma'lumotga qo'llash uchun qaytadan ko'chiramiz.
    await seedShop();
    const s = await tool.migrate(deps, args({only: 'shop_items', apply: true}));
    const before = await get('tv_shop_items/i1');
    const r = await tool.rollback(deps, {project: PROJECT, rollback: s.backup, apply: true});
    assert.deepStrictEqual([r.restored, r.skipped], [2, 0]);
    const i1 = await get('tv_shop_items/i1');
    assert.deepStrictEqual([i1.photoUrls, i1.photoUrl, i1.importImages],
        [itemBefore.photoUrls, itemBefore.photoUrl, itemBefore.importImages]);
    assert.strictEqual(shopItemMediaRelocated(before, i1), true, 'rollback yozuvi ham qayta moderatsiyasiz');
    assert.ok(moved.photoUrls[0].includes('tv_shop_u'));
    const r2 = await tool.rollback(deps, {project: PROJECT, rollback: s.backup, apply: true});
    assert.deepStrictEqual([r2.restored, r2.skipped], [0, 2], 'ikkinchi rollback — idempotent');
  });

  await check('S7 moderatsiya himoyasi soxta belgiga ishonmaydi: boshqa nomli fayl + mediaRelocatedAt → edit_pending', async () => {
    const b = {status: 'active', title: 'Olma', moderatedAt: ts(5), photoUrls: [url(S1)], photoUrl: url(S1)};
    const a = {...b, photoUrls: [url(`tv_shop_u/${UID_A}/item_X.jpg`)], photoUrl: url(`tv_shop_u/${UID_A}/item_X.jpg`), mediaRelocatedAt: ts(9)};
    assert.deepStrictEqual(planShopItemWrite(b, a, Date.now()), {kind: 'edit_pending', fromStatus: 'active'});
  });

  cleanupFiles();
  const failed = results.filter((r) => !r).length;
  console.log(`\n${results.length - failed}/${results.length} migrate_tv_media_phone_free S1 CF checks passed.`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => {
  console.error('FATAL', e);
  process.exit(1);
});
