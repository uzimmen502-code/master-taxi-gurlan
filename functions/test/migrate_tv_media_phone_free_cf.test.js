/**
 * `tools/migrate_tv_media_phone_free.js` (эга 2026-12-15) — Firestore Emulator + СОХТА Storage/Auth.
 *
 *   firebase emulators:exec --only firestore --project demo-<id> --config <cfg> \
 *     "node test/migrate_tv_media_phone_free_cf.test.js"
 *
 * Текширилади: DRY RUN ҳеч нарса ёзмайди (сонлар ва ҳажм); APPLY — нусха (эски файл қолади, md5 тенг, янги token),
 * ҳужжат URL'и + `processedVideoUrl` + `mediaRelocatedAt`, маҳсулот белгиси, профил расми; uid'сиз эга — тегилмайди;
 * орада эга алмаштирган URL — тегилмайди; қайта ишга тушириш — 0 ўзгариш (идемпотент); `--limit`; verify; rollback;
 * эмуляторсиз `--apply` — рад. Натижадаги URL'ларда телефон йўқ.
 */
'use strict';
const assert = require('assert');
const fs = require('fs');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-tv-media-move';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');
// Восита ёзиш учун иккала эмулятор белгисини талаб қилади; Storage бу ерда сохта.
process.env.FIREBASE_STORAGE_EMULATOR_HOST = process.env.FIREBASE_STORAGE_EMULATOR_HOST || '127.0.0.1:1';

const admin = require('firebase-admin');
if (!admin.apps.length) admin.initializeApp({projectId: process.env.GCLOUD_PROJECT});
const db = admin.firestore();
const tool = require('../tools/migrate_tv_media_phone_free');
const {tvClipMediaRelocated} = require('../tv_clip_moderation');
const {feedJsonPhoneLeaks} = require('../tv_feed');

const B = 'master-taxi-gurlan.firebasestorage.app';
const A = '998911000011';
const C = '998911000013'; // Auth ёзуви йўқ
const UID_A = 'Xq7PzR2mK9bT4wLs8VnD3cYh1J0a';
const url = (p, token = 'old') => `https://firebasestorage.googleapis.com/v0/b/${B}/o/${encodeURIComponent(p)}?alt=media&token=${token}`;

/** Сохта bucket: path → {md5, size, contentType, token}. */
function fakeOps() {
  const objs = new Map();
  const calls = {copy: 0, setToken: 0};
  return {
    objs, calls,
    put(p, md5, size = 100) {
      objs.set(p, {md5, size, contentType: p.endsWith('.mp4') ? 'video/mp4' : 'image/jpeg', cacheControl: 'public', token: 'old'});
    },
    async meta(p) {
      const o = objs.get(p);
      return o ? {exists: true, ...o} : {exists: false};
    },
    async copy(from, to) {
      calls.copy++;
      objs.set(to, {...objs.get(from)});
    },
    async setToken(p, {token}) {
      calls.setToken++;
      objs.set(p, {...objs.get(p), token});
    },
  };
}
const fakeAuth = {
  async getUsers(ids) {
    return {users: ids.filter(({phoneNumber}) => phoneNumber === `+${A}`).map(({phoneNumber}) => ({phoneNumber, uid: UID_A}))};
  },
};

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

async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, {method: 'DELETE'});
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}

const V = `tv_clips/${A}/1734264000000_abcd1234.mp4`;
const P = `tv_clips/${A}/poster_1734264000000_abcd1234.jpg`;
const AV = `tv_profile/${A}/avatar_1_ab.jpg`;
const get = async (p) => (await db.doc(p).get()).data();

async function seed(ops) {
  await clearEmulator();
  ops.objs.clear();
  ops.put(V, 'md5v', 5000000);
  ops.put(P, 'md5p', 60000);
  ops.put(AV, 'md5a', 30000);
  ops.put(`tv_clips/${C}/x.mp4`, 'md5c', 1000);
  await db.doc('tv_clips/a1').set({ownerPhone: A, status: 'active', title: 'Olma', category: 'product',
    videoUrl: url(V), posterUrl: url(P), processedVideoUrl: url(V), shopItemId: 'item1',
    hlsUrl: 'https://video.ava-uz.com/processed/a1/r1/master.m3u8'});
  await db.doc('tv_clips/c1').set({ownerPhone: C, status: 'active', videoUrl: url(`tv_clips/${C}/x.mp4`)});
  await db.doc('tv_clips/r2').set({ownerPhone: A, status: 'active', videoUrl: 'https://video.ava-uz.com/processed/r2/r/720p.mp4'});
  await db.doc('tv_shop_items/item1').set({ownerPhone: A, video: {clipId: 'a1', posterUrl: url(P), seconds: 9}});
  await db.doc(`tv_public_profiles/${A}`).set({name: 'Ali', photoUrl: url(AV)});
}

async function main() {
  const ops = fakeOps();
  const deps = {db, admin, auth: fakeAuth, ops, log: () => {}};
  const args = (extra = {}) => ({project: process.env.GCLOUD_PROJECT, bucket: B, only: 'all', limit: Infinity,
    apply: false, allowProduction: false, ...extra});
  await seed(ops);
  let backup = null;

  await check('M1 parse/plan: telefon papkasi → uid papka (o‘sha nom); R2/uid papka/buzuq — yo‘q', async () => {
    assert.deepStrictEqual(tool.parsePhoneMedia(url(V)), {root: 'tv_clips', folder: A, name: '1734264000000_abcd1234.mp4', path: V});
    assert.strictEqual(tool.parsePhoneMedia('https://video.ava-uz.com/processed/a1/r1/720p.mp4'), null);
    assert.strictEqual(tool.parsePhoneMedia(url(`tv_clips_u/${UID_A}/a.mp4`)), null);
    assert.strictEqual(tool.parsePhoneMedia(url(`tv_clips/${A}/sub/a.mp4`)), null);
    assert.strictEqual(tool.targetPathOf(tool.parsePhoneMedia(url(AV)), UID_A), `tv_profile_u/${UID_A}/avatar_1_ab.jpg`);
    assert.strictEqual(tool.targetPathOf(tool.parsePhoneMedia(url(V)), 'a/b'), null);
    const plan = tool.planClip('a1', {ownerPhone: A, videoUrl: url(V), posterUrl: url(P)}, () => UID_A);
    assert.deepStrictEqual(plan.fields.map((f) => f.newPath),
        [`tv_clips_u/${UID_A}/1734264000000_abcd1234.mp4`, `tv_clips_u/${UID_A}/poster_1734264000000_abcd1234.jpg`]);
    assert.strictEqual(tool.planClip('c1', {ownerPhone: C, videoUrl: url(`tv_clips/${C}/x.mp4`)}, () => '').skip, 'no_auth_uid');
  });

  await check('M2 emulatorsiz --apply — RAD (production faqat --allow-production bilan)', async () => {
    assert.strictEqual(tool.writeAllowed({allowProduction: false}, {}), false);
    assert.strictEqual(tool.writeAllowed({allowProduction: false}, {FIRESTORE_EMULATOR_HOST: 'x'}), false);
    assert.strictEqual(tool.writeAllowed({allowProduction: true}, {}), true);
    assert.strictEqual(tool.writeAllowed({allowProduction: false},
        {FIRESTORE_EMULATOR_HOST: 'x', FIREBASE_STORAGE_EMULATOR_HOST: 'y'}), true);
  });

  await check('M3 DRY RUN — hech narsa yozilmaydi; sonlar va hajm (uid’siz ega alohida)', async () => {
    const s = await tool.migrate(deps, args());
    assert.deepStrictEqual([s.clipsToMove, s.clipsNoUid, s.profilesToMove, s.objects, s.bytes, s.copied, s.docsUpdated],
        [1, 1, 1, 3, 5090000, 0, 0]);
    assert.strictEqual(s.backup, null);
    assert.strictEqual(ops.calls.copy, 0);
    assert.strictEqual((await get('tv_clips/a1')).videoUrl, url(V));
  });

  await check('M4 APPLY — nusxa (eski fayl QOLADI, md5 teng, yangi token), hujjat + processedVideoUrl + mediaRelocatedAt, belgi, profil', async () => {
    const s = await tool.migrate(deps, args({apply: true}));
    backup = s.backup;
    assert.deepStrictEqual([s.copied, s.docsUpdated, s.badgesUpdated, s.failed], [3, 2, 1, 0]);
    const a1 = await get('tv_clips/a1');
    assert.ok(a1.videoUrl.includes(encodeURIComponent(`tv_clips_u/${UID_A}/1734264000000_abcd1234.mp4`)));
    assert.ok(a1.posterUrl.includes(encodeURIComponent(`tv_clips_u/${UID_A}/poster_`)));
    assert.strictEqual(a1.processedVideoUrl, a1.videoUrl);
    assert.ok(a1.mediaRelocatedAt && typeof a1.mediaRelocatedAt.toMillis === 'function');
    assert.ok(!a1.videoUrl.endsWith('token=old'), 'янги download token');
    assert.ok(ops.objs.has(V) && ops.objs.has(P) && ops.objs.has(AV), 'эски файллар ЎЧИРИЛМАДИ');
    assert.strictEqual(ops.objs.get(`tv_clips_u/${UID_A}/1734264000000_abcd1234.mp4`).md5, 'md5v');
    assert.strictEqual((await get('tv_shop_items/item1')).video.posterUrl, a1.posterUrl);
    assert.ok((await get(`tv_public_profiles/${A}`)).photoUrl.includes(encodeURIComponent(`tv_profile_u/${UID_A}/`)));
    assert.strictEqual((await get('tv_clips/c1')).videoUrl, url(`tv_clips/${C}/x.mp4`), 'uid’siz ega — tegilmadi');
    assert.deepStrictEqual(feedJsonPhoneLeaks([a1.videoUrl, a1.posterUrl, (await get(`tv_public_profiles/${A}`)).photoUrl], [A]), []);
    assert.ok(fs.existsSync(backup));
  });

  await check('M5 trigger himoyasi: bu yozuv onTvClipVideoReplacedV2 uchun "ko‘chirish" (qayta moderatsiya/transcode YO‘Q)', async () => {
    const before = {ownerPhone: A, status: 'active', title: 'Olma', videoUrl: url(V), posterUrl: url(P)};
    assert.strictEqual(tvClipMediaRelocated(before, await get('tv_clips/a1')), true);
  });

  await check('M6 qayta ishga tushirish — 0 o‘zgarish (idempotent), nusxa ham yo‘q', async () => {
    const copies = ops.calls.copy;
    const s = await tool.migrate(deps, args({apply: true}));
    assert.deepStrictEqual([s.clipsToMove, s.profilesToMove, s.docsUpdated, s.copied], [0, 0, 0, 0]);
    assert.strictEqual(ops.calls.copy, copies);
  });

  await check('M7 verify — hujjatlar yangi URL’da, obyektlar bor va md5 teng', async () => {
    const v = await tool.verify(deps, {project: process.env.GCLOUD_PROJECT, verify: backup});
    assert.deepStrictEqual([v.docOk, v.docOther, v.objectBad], [v.records, 0, 0]);
  });

  await check('M8 rollback — eski URL’lar qaytadi (yangi belgi bilan — qayta moderatsiyasiz), belgi va profil ham', async () => {
    const moved = await get('tv_clips/a1');
    const dry = await tool.rollback(deps, {project: process.env.GCLOUD_PROJECT, rollback: backup, apply: false});
    assert.strictEqual(dry.restored, 0);
    const r = await tool.rollback(deps, {project: process.env.GCLOUD_PROJECT, rollback: backup, apply: true});
    assert.strictEqual(r.restored, 4);
    const a1 = await get('tv_clips/a1');
    assert.deepStrictEqual([a1.videoUrl, a1.posterUrl, a1.processedVideoUrl], [url(V), url(P), url(V)]);
    assert.strictEqual(tvClipMediaRelocated(moved, a1), true, 'орқага қайтариш ҳам «кўчириш»');
    assert.strictEqual((await get('tv_shop_items/item1')).video.posterUrl, url(P));
    assert.strictEqual((await get(`tv_public_profiles/${A}`)).photoUrl, url(AV));
  });

  await check('M9 orada ega URL’ni almashtirgan bo‘lsa — hujjatga tegilmaydi (tranzaksiya)', async () => {
    await seed(ops);
    // Нусха ва backup'дан кейин, ҳужжат ёзилишидан олдин эга видеони алмаштирди — сохта ops copy'да симуляция.
    const racing = {...ops, async copy(from, to) {
      await ops.copy(from, to);
      if (from === V) await db.doc('tv_clips/a1').update({videoUrl: url(`tv_clips/${A}/new.mp4`)});
    }};
    const s = await tool.migrate({...deps, ops: racing}, args({apply: true, only: 'clips'}));
    const a1 = await get('tv_clips/a1');
    assert.strictEqual(a1.videoUrl, url(`tv_clips/${A}/new.mp4`), 'эга қўйган URL сақланди');
    assert.ok(a1.posterUrl.includes('tv_clips_u'), 'постер (ўзгармаган) кўчди');
    assert.strictEqual(s.docsSkippedChanged, 1);
  });

  await check('M10 --limit 0 emas, --limit 1: faqat bitta hujjat', async () => {
    await seed(ops);
    const s = await tool.migrate(deps, args({apply: true, limit: 1}));
    assert.strictEqual(s.clipsToMove + s.profilesToMove, 1);
    assert.strictEqual((await get(`tv_public_profiles/${A}`)).photoUrl, url(AV), 'профилга навбат етмади');
  });

  await check('M11 nishon obyekt boshqa tarkibli (md5 farq) — nusxa/hujjat yo‘q, xato hisoblanadi', async () => {
    await seed(ops);
    ops.put(`tv_clips_u/${UID_A}/1734264000000_abcd1234.mp4`, 'boshqa');
    const s = await tool.migrate(deps, args({apply: true, only: 'clips'}));
    assert.ok(s.failed >= 1);
    assert.strictEqual((await get('tv_clips/a1')).videoUrl, url(V));
    process.exitCode = 0;
  });

  await check('M12 --posters-only (1-bosqich): faqat poster ko‘chadi, xom video joyida; trigger uchun baribir "ko‘chirish"', async () => {
    await seed(ops);
    const before = await get('tv_clips/a1');
    const s = await tool.migrate(deps, args({apply: true, only: 'clips', clipFields: ['posterUrl']}));
    const a1 = await get('tv_clips/a1');
    assert.deepStrictEqual([s.copied, a1.videoUrl, a1.processedVideoUrl], [1, url(V), url(V)]);
    assert.ok(a1.posterUrl.includes('tv_clips_u'));
    assert.strictEqual(tvClipMediaRelocated(before, a1), true);
    assert.deepStrictEqual(tool.parseArgs(['--project', 'p', '--posters-only']).clipFields, ['posterUrl']);
  });

  for (const f of fs.readdirSync(require('path').join(__dirname, '..', 'tools', 'backup'))) {
    if (f.startsWith(`tv_media_phone_free_${process.env.GCLOUD_PROJECT}_`)) {
      fs.unlinkSync(require('path').join(__dirname, '..', 'tools', 'backup', f));
    }
  }
  const failed = results.filter((r) => !r).length;
  console.log(`\n${results.length - failed}/${results.length} migrate_tv_media_phone_free CF checks passed.`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => {
  console.error('FATAL', e);
  process.exit(1);
});
