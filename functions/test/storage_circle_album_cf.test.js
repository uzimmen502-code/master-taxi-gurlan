/**
 * Давра албоми — юкловчи ўз суратини ўчиради, даврадан чиққандан кейин ҳам (эга 2026-12-07): ҲАҚИҚИЙ `index.js`
 * (`listMyCircleAlbumPhotos`, `deleteMyCircleAlbumPhoto`), Firestore + Storage emulator (Admin SDK).
 *
 *   firebase emulators:exec --config <cfg> --only firestore,storage \
 *     --project demo-circle-album "node functions/test/storage_circle_album_cf.test.js"
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18180';
process.env.FIREBASE_STORAGE_EMULATOR_HOST = process.env.FIREBASE_STORAGE_EMULATOR_HOST || '127.0.0.1:19199';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-circle-album';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');
const BUCKET = `${process.env.GCLOUD_PROJECT}.appspot.com`;
process.env.FIREBASE_CONFIG = JSON.stringify({ projectId: process.env.GCLOUD_PROJECT, storageBucket: BUCKET });
process.env.FUNCTIONS_EMULATOR = 'true';

const fns = require('../index.js');
const admin = require('firebase-admin');
const db = admin.firestore();
const bucket = admin.storage().bucket();

const U = '998901112233';
const OTHER = '998907776655';
const ctx = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });
const url = (p) => `https://firebasestorage.googleapis.com/v0/b/${BUCKET}/o/${encodeURIComponent(p)}?alt=media&token=t`;

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.stack || e.message}`);
  }
};
const put = (p) => bucket.file(p).save(Buffer.from([0xff, 0xd8, 0xff, 0xe0]), { contentType: 'image/jpeg', resumable: false });
const has = async (p) => (await bucket.file(p).exists())[0];
const album = (c) => db.collection('circles').doc(c).collection('album');
const del = (data, who = U) => fns.deleteMyCircleAlbumPhoto.run(data, ctx(who));
async function codeOf(promise) {
  try { await promise; return 'OK'; } catch (e) { return `${e.code}:${(e.details && e.details.code) || ''}`; }
}

async function main() {
  // c1 — U a'zo; c2 — U chiqqan (members hujjati yo'q).
  await db.collection('circles').doc('c1').set({ title: 'Sinfdoshlar', ownerId: OTHER });
  await db.collection('circles').doc('c1').collection('members').doc(U).set({ userId: U });
  await db.collection('circles').doc('c2').set({ title: 'Kursdoshlar', ownerId: OTHER });
  for (const p of ['circles/c1/album/a.jpg', 'circles/c2/album/b.jpg', 'circles/c2/album/legacy.jpg', 'circles/c2/album/theirs.jpg']) await put(p);
  await album('c1').doc('pa').set({ uploaderId: U, url: url('circles/c1/album/a.jpg'), storagePath: 'circles/c1/album/a.jpg', createdAt: admin.firestore.Timestamp.fromMillis(2000) });
  await album('c2').doc('pb').set({ uploaderId: U, url: url('circles/c2/album/b.jpg'), storagePath: 'circles/c2/album/b.jpg', createdAt: admin.firestore.Timestamp.fromMillis(3000) });
  await album('c2').doc('plegacy').set({ uploaderId: U, url: url('circles/c2/album/legacy.jpg'), storagePath: '' });
  await album('c2').doc('ptheirs').set({ uploaderId: OTHER, url: url('circles/c2/album/theirs.jpg'), storagePath: 'circles/c2/album/theirs.jpg' });
  // U yozgan, lekin begona faylga ishora qiladi
  await album('c2').doc('pevil').set({ uploaderId: U, storagePath: 'circles/c2/album/theirs.jpg' });

  await check('A1 рўйхат: ўз суратлари барча давраларда (чиққанида ҳам, member:false), бегонаники йўқ, янгиси биринчи', async () => {
    const r = await fns.listMyCircleAlbumPhotos.run({}, ctx(U));
    const ids = r.items.map((i) => i.photoId);
    assert.deepStrictEqual([...ids].sort(), ['pa', 'pb', 'pevil', 'plegacy']);
    assert.strictEqual(ids[0], 'pb');
    const pb = r.items.find((i) => i.photoId === 'pb');
    assert.strictEqual(pb.circleTitle, 'Kursdoshlar');
    assert.strictEqual(pb.member, false);
    assert.strictEqual(r.items.find((i) => i.photoId === 'pa').member, true);
    assert.strictEqual(r.truncated, false);
  });
  await check('A2 чиққан фойдаланувчи ўз суратини ўчиради: файл ва ёзув ўчади', async () => {
    const r = await del({ circleId: 'c2', photoId: 'pb' });
    assert.deepStrictEqual(r, { ok: true, file: 'deleted' });
    assert.strictEqual(await has('circles/c2/album/b.jpg'), false);
    assert.strictEqual((await album('c2').doc('pb').get()).exists, false);
  });
  await check('A3 эски юклаш (storagePath йўқ, фақат URL) — файл URL\'дан топилиб ўчади', async () => {
    assert.strictEqual((await del({ circleId: 'c2', photoId: 'plegacy' })).file, 'deleted');
    assert.strictEqual(await has('circles/c2/album/legacy.jpg'), false);
  });
  await check('A4 бегона суратни ўчириш — NOT_YOUR_PHOTO, файл ва ёзув қолади (аъзо бўлмаган ва аъзо ҳам)', async () => {
    assert.strictEqual(await codeOf(del({ circleId: 'c2', photoId: 'ptheirs' })), 'permission-denied:NOT_YOUR_PHOTO');
    assert.strictEqual(await has('circles/c2/album/theirs.jpg'), true);
    assert.strictEqual((await album('c2').doc('ptheirs').get()).exists, true);
  });
  await check('A5 ўз ёзуви бегона файлга ишора қилса — ёзув ўчади, файл ҚОЛАДИ (kept_shared)', async () => {
    assert.strictEqual((await del({ circleId: 'c2', photoId: 'pevil' })).file, 'kept_shared');
    assert.strictEqual(await has('circles/c2/album/theirs.jpg'), true);
    assert.strictEqual((await album('c2').doc('pevil').get()).exists, false);
  });
  await check('A6 бошқа давра йўли (circles/c2/... ёзуви c1 да) ёки бошқа папка — файл тегилмайди', async () => {
    await put('circles/c2/album/x.jpg');
    await put(`profiles/${OTHER}/p.jpg`);
    await album('c1').doc('pcross').set({ uploaderId: U, storagePath: 'circles/c2/album/x.jpg' });
    await album('c1').doc('pprof').set({ uploaderId: U, storagePath: `profiles/${OTHER}/p.jpg` });
    assert.strictEqual((await del({ circleId: 'c1', photoId: 'pcross' })).file, 'none');
    assert.strictEqual((await del({ circleId: 'c1', photoId: 'pprof' })).file, 'none');
    assert.strictEqual(await has('circles/c2/album/x.jpg'), true);
    assert.strictEqual(await has(`profiles/${OTHER}/p.jpg`), true);
  });
  await check('A7 идемпотент: ўчирилганни қайта — alreadyDeleted; аъзо ҳам ўз суратини ўчира олади', async () => {
    assert.deepStrictEqual(await del({ circleId: 'c2', photoId: 'pb' }), { ok: true, alreadyDeleted: true });
    assert.strictEqual((await del({ circleId: 'c1', photoId: 'pa' })).file, 'deleted');
    assert.strictEqual(await has('circles/c1/album/a.jpg'), false);
  });
  await check('A8 кирмаган / нотўғри ID — рад', async () => {
    assert.strictEqual(await codeOf(fns.deleteMyCircleAlbumPhoto.run({ circleId: 'c1', photoId: 'pa' }, {})), 'unauthenticated:AUTH_REQUIRED');
    assert.strictEqual(await codeOf(fns.listMyCircleAlbumPhotos.run({}, {})), 'unauthenticated:AUTH_REQUIRED');
    assert.strictEqual(await codeOf(del({ circleId: '../x', photoId: 'pa' })), 'invalid-argument:INVALID_ID');
    assert.strictEqual(await codeOf(del({ circleId: 'c1', photoId: 'a/b' })), 'invalid-argument:INVALID_ID');
  });
  await check('A9 бегона фойдаланувчи рўйхати — U суратлари кўринмайди', async () => {
    const r = await fns.listMyCircleAlbumPhotos.run({}, ctx(OTHER));
    assert.deepStrictEqual(r.items.map((i) => i.photoId), ['ptheirs']);
  });
}

main().then(() => {
  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed}/${results.length} passed`);
  process.exit(failed ? 1 : 0);
}).catch((e) => { console.error(e); process.exit(1); });
