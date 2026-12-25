/**
 * S5 «AVA оилавий тармоғи» — альбомлар (8-босқич; эга 2026-12-24 §17а-6: олувчилар расм қўшади, ≤ 300 / ≤ 50 киши бошига).
 * ҲАҚИҚИЙ index.js callable'лари, Firestore + Storage Emulator (файллар Admin SDK билан юкланади — илова каби йўлга).
 *
 *   firebase emulators:exec --only firestore,storage --project demo-family-s5 --config <scratch>/firebase_storage.json
 *     "node <abs>/functions/test/family_album_storage_cf.test.js"
 *
 * Қулф:
 *   A1 олувчи ўз калити остидаги расмни қўшади: photos ҳужжати (URL ЙЎҚ, фақат path), photoCount, тарих; push ЙЎҚ
 *   A2 бир opId ×2 — бир марта; бир файл икки марта — бир расм
 *   A3 чегара: киши бошига (photosPerPerson) ва хабарга (photosPerMessage) — чегарагача ўтади, +1 — FAMILY_ALBUM_LIMIT
 *   A4 рад: олувчи эмас; бегона калит йўли; файл йўқ; расм эмас; 8 MB дан катта; номи нотўғри; альбом OFF; бекор хабар
 *   A5 ўчириш: юкловчи ва муаллиф — ҳа; бошқа олувчи — йўқ; файл ҳам ўчади
 *   A6 муқова `_tmp`дан хабар йўлига кўчади; бегона `_tmp` калити — рад
 *   A7 sweeper: 24 соатдан эски `_tmp` файллари ўчади
 *   A8 (M8, REVIEW_pre_C 2026-12-25) sweeper 200 дан ортиқ файлни саҳифалаб ўчиради; бир тик чегараси (сахифа) — давоми
 *      кейинги тикда (`family_sweep_state/tmp.pageToken`)
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:19580';
process.env.FIREBASE_STORAGE_EMULATOR_HOST = process.env.FIREBASE_STORAGE_EMULATOR_HOST || '127.0.0.1:19584';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-family-s5';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');
const BUCKET = `${process.env.GCLOUD_PROJECT}.appspot.com`;
process.env.FIREBASE_CONFIG = JSON.stringify({ projectId: process.env.GCLOUD_PROJECT, storageBucket: BUCKET });
process.env.FUNCTIONS_EMULATOR = 'true';

const fns = require('../index.js');
const admin = require('firebase-admin');
const functions = require('firebase-functions/v1');
const fcm = [];
Object.defineProperty(admin, 'messaging', { configurable: true, value: () => ({ send: async (m) => { fcm.push(m); return 'stub'; } }) });
const db = admin.firestore();
const FV = admin.firestore.FieldValue;
const bucket = admin.storage().bucket();
const FM = require('../family_messages');

const V = '998903470001'; // муаллиф
const W = '998903470002'; // олувчи
const S = '998903470003'; // олувчи
const O = '998903470009'; // бегона
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });
const call = (name, data, p) => fns[name].run(data, ctxOf(p));
const key = FM.uploaderKeyOf;

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e && e.stack ? e.stack.split('\n').slice(0, 4).join(' | ') : e}`);
  }
};
async function expectCode(promise, code) {
  await assert.rejects(promise, (e) => { const got = (e.details && e.details.code) || e.message; assert.strictEqual(got, code, `kod ${got}`); return true; });
}
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
let op = 0;
const opId = () => `op-al-${++op}`;
const JPG = Buffer.from([0xff, 0xd8, 0xff, 0xe0, 1, 2, 3, 4]);
const put = (p, type = 'image/jpeg', buf = JPG) => bucket.file(p).save(buf, { contentType: type, resumable: false });
const exists = async (p) => (await bucket.file(p).exists())[0];
let fileN = 0;
const fname = () => `img${String(++fileN).padStart(8, '0')}.jpg`;
async function upload(mid, who, n = 1) {
  const out = [];
  for (let i = 0; i < n; i++) { const name = fname(); await put(`family_albums/${mid}/${key(who)}/${name}`); out.push({ name }); }
  return out;
}

async function seed(extra = {}) {
  await clearEmulator();
  const node = (id, d) => db.doc(`tree_persons/${id}`).set({ fullName: '', gender: 'male', componentId: 'cmp_V', updatedAt: FV.serverTimestamp(), ...d });
  const user = (p, self, cid = 'cmp_V') => db.doc(`users/${p}`).set({ phone: `+${p}`, name: self, treeComponentId: cid, treePersonId: `n${self}`, fcmToken: `t${p}` });
  await user(V, 'V'); await user(W, 'W'); await user(S, 'S'); await user(O, 'O', 'cmp_O');
  await node('nF', { fullName: 'Ota' });
  await node('nV', { fullName: 'Vali', fatherId: 'nF', claimedBy: V });
  await node('nW', { fullName: 'Wali', fatherId: 'nF', claimedBy: W });
  await node('nS', { fullName: 'Sali', fatherId: 'nV', claimedBy: S });
  await node('nO', { fullName: 'Olim', claimedBy: O, componentId: 'cmp_O' });
  await db.doc('settings/family_network').set({ stages: { messages: 'public', albums: 'public', robotBirthdays: 'off', robotCeremonies: 'off' },
    internalPhones: [], pilotDistrictIds: [], ...extra });
}
async function newAlbum(extra = {}) {
  const r = await call('sendFamilyMessage', { opId: opId(), type: 'album', title: 'Тўйдан расмлар', sides: ['close'], ...extra }, V);
  const jobs = await db.collection('family_notify_jobs').where('messageId', '==', r.messageId).get();
  for (const j of jobs.docs) await fns.onFamilyNotifyJob.run(null, { params: { jobId: j.id } });
  return r.messageId;
}

async function main() {
  await seed();
  let mid;
  await check('A1 олувчи расм қўшади: path (URL йўқ), photoCount, тарих; push йўқ', async () => {
    mid = await newAlbum();
    const f = await upload(mid, W, 2);
    const n0 = fcm.length;
    const r = await call('addFamilyAlbumPhotos', { opId: opId(), messageId: mid, files: [{ ...f[0], caption: 'Келин' }, f[1]] }, W);
    assert.strictEqual(r.added, 2);
    const ps = (await db.collection(`family_messages/${mid}/photos`).get()).docs.map((d) => d.data());
    assert.strictEqual(ps.length, 2);
    assert.ok(ps.every((p) => p.path.startsWith(`family_albums/${mid}/${key(W)}/`) && !('url' in p) && !JSON.stringify(p).includes('http')));
    assert.ok(!JSON.stringify(ps).includes(W), 'телефон расм ҳужжатида');
    assert.strictEqual((await db.doc(`family_messages/${mid}`).get()).data().photoCount, 2);
    assert.strictEqual((await db.doc(`family_message_recipients/${mid}_${W}`).get()).data().photoCount, 2);
    const h = (await db.collection(`family_messages/${mid}/history`).where('kind', '==', 'photo_add').get()).size;
    assert.strictEqual(h, 1);
    assert.strictEqual(fcm.length, n0);
  });

  await check('A2 бир opId ×2 — бир марта; ўша файл қайта — янги расм йўқ', async () => {
    const f = await upload(mid, S, 1);
    const id = opId();
    await call('addFamilyAlbumPhotos', { opId: id, messageId: mid, files: f }, S);
    const again = await call('addFamilyAlbumPhotos', { opId: id, messageId: mid, files: f }, S);
    assert.strictEqual(again.replay, true);
    const third = await call('addFamilyAlbumPhotos', { opId: opId(), messageId: mid, files: f }, S);
    assert.strictEqual(third.added, 0);
    assert.strictEqual((await db.doc(`family_messages/${mid}`).get()).data().photoCount, 3);
  });

  await check('A3 чегара: киши бошига 3 / хабарга 5 (созлама) — чегарагача ўтади, +1 рад', async () => {
    await seed({ limits: { photosPerMessage: 5, photosPerPerson: 3 } });
    const m = await newAlbum();
    await call('addFamilyAlbumPhotos', { opId: opId(), messageId: m, files: await upload(m, W, 3) }, W);
    await expectCode(call('addFamilyAlbumPhotos', { opId: opId(), messageId: m, files: await upload(m, W, 1) }, W), 'FAMILY_ALBUM_LIMIT');
    await call('addFamilyAlbumPhotos', { opId: opId(), messageId: m, files: await upload(m, S, 2) }, S);
    await expectCode(call('addFamilyAlbumPhotos', { opId: opId(), messageId: m, files: await upload(m, V, 1) }, V), 'FAMILY_ALBUM_LIMIT');
    assert.strictEqual((await db.doc(`family_messages/${m}`).get()).data().photoCount, 5);
    await seed();
    mid = await newAlbum();
  });

  await check('A4 рад: олувчи эмас, бегона калит, файл йўқ, расм эмас, > 8 MB, ном, OFF, бекор', async () => {
    await put(`family_albums/${mid}/${key(O)}/aaaaaaaa.jpg`);
    await expectCode(call('addFamilyAlbumPhotos', { opId: opId(), messageId: mid, files: [{ name: 'aaaaaaaa.jpg' }] }, W), 'FAMILY_ALBUM_FILE_INVALID'); // файл O калити остида
    const own = await upload(mid, O, 1);
    // O'нинг ўз калити остида файл бор, лекин у олувчи эмас.
    await bucket.file(`family_albums/${mid}/${key(O)}/${own[0].name}`).exists();
    await expectCode(call('addFamilyAlbumPhotos', { opId: opId(), messageId: mid, files: own }, O), 'FAMILY_MSG_NOT_RECIPIENT');
    // W бегона (S) калити остидаги файлни ўзиники қилиб ололмайди.
    const sFile = await upload(mid, S, 1);
    await expectCode(call('addFamilyAlbumPhotos', { opId: opId(), messageId: mid, files: sFile }, W), 'FAMILY_ALBUM_FILE_INVALID');
    await expectCode(call('addFamilyAlbumPhotos', { opId: opId(), messageId: mid, files: [{ name: 'nofile000.jpg' }] }, W), 'FAMILY_ALBUM_FILE_INVALID');
    const txt = fname();
    await put(`family_albums/${mid}/${key(W)}/${txt}`, 'text/plain');
    await expectCode(call('addFamilyAlbumPhotos', { opId: opId(), messageId: mid, files: [{ name: txt }] }, W), 'FAMILY_ALBUM_FILE_INVALID');
    const big = fname();
    await put(`family_albums/${mid}/${key(W)}/${big}`, 'image/jpeg', Buffer.alloc(8 * 1024 * 1024 + 1));
    await expectCode(call('addFamilyAlbumPhotos', { opId: opId(), messageId: mid, files: [{ name: big }] }, W), 'FAMILY_ALBUM_FILE_INVALID');
    await expectCode(call('addFamilyAlbumPhotos', { opId: opId(), messageId: mid, files: [{ name: '../x.jpg' }] }, W), 'FAMILY_ALBUM_FILE_INVALID');
    await expectCode(call('addFamilyAlbumPhotos', { opId: opId(), messageId: mid, files: Array.from({ length: 21 }, () => ({ name: fname() })) }, W), 'FAMILY_MSG_INVALID');
    await db.doc('settings/family_network').set({ stages: { messages: 'public', albums: 'off', robotBirthdays: 'off', robotCeremonies: 'off' }, internalPhones: [], pilotDistrictIds: [] });
    await expectCode(call('addFamilyAlbumPhotos', { opId: opId(), messageId: mid, files: await upload(mid, W, 1) }, W), 'FAMILY_FEATURE_OFF');
    await db.doc('settings/family_network').set({ stages: { messages: 'public', albums: 'public', robotBirthdays: 'off', robotCeremonies: 'off' }, internalPhones: [], pilotDistrictIds: [] });
    const m2 = await newAlbum();
    await call('cancelFamilyMessage', { opId: opId(), messageId: m2 }, V);
    await expectCode(call('addFamilyAlbumPhotos', { opId: opId(), messageId: m2, files: await upload(m2, W, 1) }, W), 'FAMILY_MSG_CANCELLED');
  });

  await check('A5 ўчириш: юкловчи ва муаллиф — ҳа (файл ҳам); бошқа олувчи — йўқ', async () => {
    const f = await upload(mid, W, 2);
    const r = await call('addFamilyAlbumPhotos', { opId: opId(), messageId: mid, files: f }, W);
    const [p1, p2] = r.photoIds;
    await expectCode(call('removeFamilyAlbumPhoto', { opId: opId(), messageId: mid, photoId: p1 }, S), 'FAMILY_PERMISSION_DENIED');
    await call('removeFamilyAlbumPhoto', { opId: opId(), messageId: mid, photoId: p1 }, W);
    await call('removeFamilyAlbumPhoto', { opId: opId(), messageId: mid, photoId: p2 }, V);
    assert.strictEqual(await exists(`family_albums/${mid}/${key(W)}/${f[0].name}`), false);
    assert.strictEqual(await exists(`family_albums/${mid}/${key(W)}/${f[1].name}`), false);
    assert.strictEqual((await db.doc(`family_messages/${mid}`).get()).data().photoCount, 0);
    const again = await call('removeFamilyAlbumPhoto', { opId: opId(), messageId: mid, photoId: p1 }, W);
    assert.strictEqual(again.already, true);
  });

  await check('A6 муқова _tmp → хабар йўли; бегона _tmp калити — рад', async () => {
    const name = fname();
    await put(`family_albums/_tmp/${key(V)}/${name}`);
    const r = await call('sendFamilyMessage', { opId: opId(), type: 'wedding', title: 'Тўй', eventAtMs: Date.now() + 86400000 * 9,
      coverPath: `family_albums/_tmp/${key(V)}/${name}`, sides: ['close'] }, V);
    const m = (await db.doc(`family_messages/${r.messageId}`).get()).data();
    assert.strictEqual(m.coverPath, `family_albums/${r.messageId}/${key(V)}/cover_${name}`);
    assert.strictEqual(await exists(m.coverPath), true);
    await put(`family_albums/_tmp/${key(W)}/${name}`);
    await expectCode(call('sendFamilyMessage', { opId: opId(), type: 'wedding', title: 'Тўй', coverPath: `family_albums/_tmp/${key(W)}/${name}`, sides: ['close'] }, V),
      'FAMILY_MSG_INVALID');
  });

  await check('A7 sweeper: 24 соатдан эски _tmp файллари ўчади, янгиси қолади', async () => {
    const name = fname();
    await put(`family_albums/_tmp/${key(S)}/${name}`);
    const treeCore = require('../tree_core').makeTreeCore({ db, admin, functions, canonicalUid: (v) => String(v), isUserProfileReady: async () => true });
    const cfgApi = require('../family_config').attachFamilyConfig({}, { functions, db, admin, requireCallerRoles: async () => '0', callerUid: () => '0' });
    const mk = (nowMs) => FM.attachFamilyMessages({}, { functions, db, admin, fnCaps: require('../function_caps'), treeCore, datingCallerUid: () => '0',
      canonicalUid: (v) => String(v), notifyUserInApp: async () => null, phoneGate: null, cfgApi, nowMs: () => nowMs });
    await mk(Date.now()).runSweep();
    assert.strictEqual(await exists(`family_albums/_tmp/${key(S)}/${name}`), true);
    const r = await mk(Date.now() + 25 * 3600 * 1000).runSweep();
    assert.ok(r.tmpDeleted >= 1);
    assert.strictEqual(await exists(`family_albums/_tmp/${key(S)}/${name}`), false);
  });

  await check('A8 (M8) sweeper 200 дан ортиғини саҳифалайди; бир тикда 1 саҳифа бўлса — давоми кейинги тикда', async () => {
    const treeCore = require('../tree_core').makeTreeCore({ db, admin, functions, canonicalUid: (v) => String(v), isUserProfileReady: async () => true });
    const cfgApi = require('../family_config').attachFamilyConfig({}, { functions, db, admin, requireCallerRoles: async () => '0', callerUid: () => '0' });
    const mk = (nowMs, extra = {}) => FM.attachFamilyMessages({}, { functions, db, admin, fnCaps: require('../function_caps'), treeCore, datingCallerUid: () => '0',
      canonicalUid: (v) => String(v), notifyUserInApp: async () => null, phoneGate: null, cfgApi, nowMs: () => nowMs, ...extra });
    const fill = async (n) => {
      const names = [];
      for (let i = 0; i < n; i += 25) {
        await Promise.all(Array.from({ length: Math.min(25, n - i) }, async () => { const nm = fname(); names.push(nm); await put(`family_albums/_tmp/${key(S)}/${nm}`); }));
      }
      return names;
    };
    const left = async () => (await bucket.getFiles({ prefix: 'family_albums/_tmp/' }))[0].length;
    await fill(250);
    const r = await mk(Date.now() + 25 * 3600 * 1000).runSweep();
    assert.ok(r.tmpDeleted >= 250, `deleted ${r.tmpDeleted}`);
    assert.strictEqual(await left(), 0);
    await fill(250);
    const r1 = await mk(Date.now() + 25 * 3600 * 1000, { tmpSweepMaxPages: 1 }).runSweep();
    assert.strictEqual(r1.tmpDeleted, 200);
    assert.ok((await db.doc('family_sweep_state/tmp').get()).data().pageToken, 'давоми сақланмади');
    const r2 = await mk(Date.now() + 25 * 3600 * 1000, { tmpSweepMaxPages: 1 }).runSweep();
    assert.strictEqual(r2.tmpDeleted, 50);
    assert.strictEqual(await left(), 0);
    assert.strictEqual((await db.doc('family_sweep_state/tmp').get()).data().pageToken, null);
  });

  const passed = results.filter(Boolean).length;
  console.log(`\n${passed}/${results.length} passed`);
  process.exit(passed === results.length ? 0 : 1);
}
main().catch((e) => { console.error(e); process.exit(1); });
