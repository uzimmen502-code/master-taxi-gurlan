/**
 * Server Storage'дан ўчирганда фақат ЎЗ папкаси (аудит 2026-12-07): ҲАҚИҚИЙ `index.js` функциялари,
 * Firestore + Storage emulator (Admin SDK).
 *   S1 `deleteDatingProfile` — ҳужжатдаги бегона `photos[].path` (бошқанинг `dating/…`, `tv_clips/…`) ЎЧМАЙДИ,
 *      ўз `dating/{uid}/…` файллари ўчади.
 *   S7 `deleteRelativePerson` — қариндош албоми файллари (`storagePath` ёки эски URL) Storage'дан ўчади;
 *      бегона йўл ва асосий сурат (`photoUrl`) тегилмайди.
 *
 *   firebase emulators:exec --config <cfg> --only firestore,storage \
 *     --project demo-storage-owned-del "node functions/test/storage_owned_delete_cf.test.js"
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18180';
process.env.FIREBASE_STORAGE_EMULATOR_HOST = process.env.FIREBASE_STORAGE_EMULATOR_HOST || '127.0.0.1:19199';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-storage-owned-del';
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

async function main() {
  await check('S7 qarindosh o\'chirilsa albom fayllari (storagePath va eski URL) o\'chadi; begona yo\'l va asosiy surat qoladi', async () => {
    const own1 = `relatives/${U}/a1.jpg`;
    const own2 = `relatives/${U}/a2_legacy.jpg`;
    const main = `relatives/${U}/main.jpg`;
    const victim = `relatives/${OTHER}/victim.jpg`;
    const victim2 = `dating/${OTHER}/x.jpg`;
    for (const p of [own1, own2, main, victim, victim2]) await put(p);
    const person = db.collection('relatives').doc(U).collection('people').doc('p1');
    await person.set({ fullName: 'Aka', photoUrl: url(main), photoPath: main });
    await person.collection('photos').doc('a1').set({ url: url(own1), storagePath: own1 });
    await person.collection('photos').doc('a2').set({ url: url(own2), storagePath: '' });
    await person.collection('photos').doc('a3').set({ url: url(victim), storagePath: victim });
    await person.collection('photos').doc('a4').set({ url: url(victim2), storagePath: victim2 });
    const r = await fns.deleteRelativePerson.run({ personId: 'p1' }, ctx(U));
    assert.strictEqual(r.ok, true);
    assert.strictEqual(await has(own1), false, 'albom fayli qoldi');
    assert.strictEqual(await has(own2), false, 'eski (URL) albom fayli qoldi');
    assert.strictEqual(await has(main), true, 'asosiy surat o\'chib ketdi');
    assert.strictEqual(await has(victim), true, 'BEGONA fayl o\'chib ketdi');
    assert.strictEqual(await has(victim2), true, 'BEGONA fayl o\'chib ketdi');
    assert.strictEqual((await person.get()).exists, false);
    assert.strictEqual((await person.collection('photos').get()).size, 0);
  });

  await check('S7 chegara: albomsiz qarindosh va qayta chaqiruv — xato yo\'q', async () => {
    const person = db.collection('relatives').doc(U).collection('people').doc('p2');
    await person.set({ fullName: 'Opa' });
    assert.strictEqual((await fns.deleteRelativePerson.run({ personId: 'p2' }, ctx(U))).ok, true);
    assert.strictEqual((await fns.deleteRelativePerson.run({ personId: 'p2' }, ctx(U))).alreadyDeleted, true);
  });

  await check('S1 deleteDatingProfile: o\'z dating/{uid}/ fayllari o\'chadi, hujjatdagi BEGONA yo\'llar qoladi', async () => {
    const own = `dating/${U}/p1.jpg`;
    const ownExtra = `dating/${U}/p2_not_in_doc.jpg`;
    const victim = `dating/${OTHER}/victim.jpg`;
    const clip = `tv_clips/${OTHER}/v.mp4`;
    for (const p of [own, ownExtra, victim, clip]) await put(p);
    await db.collection('dating_profiles').doc(U).set({
      userId: U, status: 'approved',
      photos: [{ url: url(own), path: own }, { url: url(victim), path: victim }, { url: url(clip), path: clip },
        { url: url(victim), path: `dating/${U}/../${OTHER}/victim.jpg` }],
    });
    const r = await fns.deleteDatingProfile.run({}, ctx(U));
    assert.strictEqual(r.ok, true);
    assert.strictEqual(await has(own), false);
    assert.strictEqual(await has(ownExtra), false, 'prefiks tozalash ishlamadi');
    assert.strictEqual(await has(victim), true, 'BEGONA dating fayli o\'chib ketdi');
    assert.strictEqual(await has(clip), true, 'BEGONA klip fayli o\'chib ketdi');
    assert.strictEqual((await db.collection('dating_profiles').doc(U).get()).exists, false);
  });
}

main().then(() => {
  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed}/${results.length} passed`);
  process.exit(failed ? 1 : 0);
}).catch((e) => { console.error(e); process.exit(1); });
