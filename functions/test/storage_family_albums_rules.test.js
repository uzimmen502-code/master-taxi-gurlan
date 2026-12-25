/**
 * storage.rules — S5 «AVA оилавий тармоғи» альбомлари `family_albums/{messageId}/{uploaderKey}/{fileName}`
 * (спец S5 §8, §10.2; эга 2026-12-24 §17а-6, §23 «битта нусха, рухсатли кириш»).
 *
 *   firebase emulators:exec --config <cfg> --only firestore,storage --project demo-family-s5 \
 *     "node functions/test/storage_family_albums_rules.test.js"
 *
 * Қулф:
 *   SA1 фаол олувчи ўқийди (getMetadata, getDownloadURL); active:false / бегона / кирмаган — рад
 *   SA2 олувчи янги расм юклайди (image/*, < 8MB, ном қолипи); бегона хабарга, расм эмас, катта, нотўғри ном/калит — рад
 *   SA3 `_tmp/` — фақат ЎЗ калити (sha256(телефон)[0:16]) остига юклайди, ҳеч ким ўқимайди; ўзгартириш ва ўчириш — рад
 *   SA6 (M8, REVIEW_pre_C 2026-12-25) бегона калит остига юклаш — рад (альбомда ҳам, `_tmp`да ҳам); телефонсиз — рад
 *   SA4 Маълум чеклов (ҳужжатлаштирилади): токенли download URL rules'ни четлаб ўтади — шунинг учун URL сақланмайди
 *   SA5 регрессия: 12-07 хавфсизлик тузатишлари (tv_clips эгаси, circles аъзоси) ўзгармаган
 */
'use strict';
const fs = require('fs');
const path = require('path');
const assert = require('assert');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');

const ROOT = path.join(__dirname, '..', '..');
const [FS_HOST, FS_PORT] = (process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:19580').split(':');
const [ST_HOST, ST_PORT] = (process.env.FIREBASE_STORAGE_EMULATOR_HOST || '127.0.0.1:19584').split(':');

const REC = '998911000101';
const GONE = '998911000102';
const STRANGER = '998911000103';
const MID = 'msgA1';
const KEY = 'ab12cd34ef56ab78';
const FILE = `family_albums/${MID}/${KEY}/photo0001.jpg`;
/** Сервер `uploaderKeyOf` ва илова `familyUploaderKey` билан бир хил: sha256(телефон) нинг 16 hex белгиси. */
/** Ҳар юриш — янги файл номлари (эмулятор Storage'и тозаланмайди; аввалги файл «устидан ёзиш» деб рад этилмасин). */
const RUN = Date.now().toString(36);
const keyOf = (p) => require('crypto').createHash('sha256').update(String(p)).digest('hex').slice(0, 16);

const results = [];
async function check(name, fn) {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) { results.push(false); console.log(`FAIL - ${name} :: ${e.message}`); }
}

const lbl = async (n, p) => { try { return await p; } catch (e) { throw new Error(`#${n}: ${e.message}`); } };

async function main() {
  const env = await initializeTestEnvironment({
    projectId: process.env.GCLOUD_PROJECT || 'demo-family-s5',
    firestore: { rules: fs.readFileSync(path.join(ROOT, 'firestore.rules'), 'utf8'), host: FS_HOST, port: Number(FS_PORT) },
    storage: { rules: fs.readFileSync(path.join(ROOT, 'storage.rules'), 'utf8'), host: ST_HOST, port: Number(ST_PORT) },
  });
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await db.doc(`family_message_recipients/${MID}_${REC}`).set({ messageId: MID, uid: REC, active: true });
    await db.doc(`family_message_recipients/${MID}_${GONE}`).set({ messageId: MID, uid: GONE, active: false });
    await db.doc('circles/c1/members/998911000201').set({ role: 'member' });
    await ctx.storage().ref(FILE).put(new Uint8Array(16), { contentType: 'image/jpeg' });
    await ctx.storage().ref(`family_albums/_tmp/${KEY}/cover0001.jpg`).put(new Uint8Array(16), { contentType: 'image/jpeg' });
  });
  const as = (p) => env.authenticatedContext(`uid_${p}`, { phone_number: `+${p}` }).storage();
  const anon = () => env.authenticatedContext('anon1', {}).storage();
  const unauth = () => env.unauthenticatedContext().storage();
  const put = (st, p, type = 'image/jpeg', size = 1024) => st.ref(p).put(new Uint8Array(size), { contentType: type });

  await check('SA1 фаол олувчи ўқийди; active:false / бегона / телефонсиз / кирмаган — рад', async () => {
    await assertSucceeds(as(REC).ref(FILE).getMetadata());
    await assertSucceeds(as(REC).ref(FILE).getDownloadURL());
    for (const st of [as(GONE), as(STRANGER), anon(), unauth()]) {
      await assertFails(st.ref(FILE).getMetadata());
      await assertFails(st.ref(FILE).getDownloadURL());
    }
  });
  await check('SA2 олувчи юклайди; бегона хабар, расм эмас, ≥ 8MB, нотўғри ном/калит — рад', async () => {
    await assertSucceeds(put(as(REC), `family_albums/${MID}/${keyOf(REC)}/photo0002_${RUN}.jpg`));
    await assertFails(put(as(STRANGER), `family_albums/${MID}/${KEY}/photo0003.jpg`));
    await assertFails(put(as(GONE), `family_albums/${MID}/${KEY}/photo0004.jpg`));
    await assertFails(put(as(REC), `family_albums/other/${KEY}/photo0005.jpg`));
    await assertFails(put(as(REC), `family_albums/${MID}/${KEY}/photo0006.jpg`, 'text/plain'));
    await assertFails(put(as(REC), `family_albums/${MID}/${KEY}/photo0007.jpg`, 'image/jpeg', 8 * 1024 * 1024));
    await assertFails(put(as(REC), `family_albums/${MID}/${KEY}/a.jpg`));
    await assertFails(put(as(REC), `family_albums/${MID}/${KEY}/photo0008.png`));
    await assertFails(put(as(REC), `family_albums/${MID}/NOTHEX0000000000/photo0009.jpg`));
  });
  await check('SA3 _tmp: юклаш — ҳа; ўқиш — ҳеч ким; устидан ёзиш ва ўчириш — рад (альбомда ҳам)', async () => {
    await lbl(1, assertSucceeds(put(as(STRANGER), `family_albums/_tmp/${keyOf(STRANGER)}/cover0002_${RUN}.jpg`)));
    await lbl(2, assertFails(as(STRANGER).ref(`family_albums/_tmp/${KEY}/cover0001.jpg`).getMetadata()));
    await lbl(3, assertFails(as(REC).ref(`family_albums/_tmp/${KEY}/cover0001.jpg`).getDownloadURL()));
    await lbl(4, assertFails(put(as(REC), `family_albums/_tmp/${KEY}/cover0001.jpg`))); // мавжуд файл — update
    await lbl(5, assertFails(put(as(REC), FILE))); // мавжуд альбом файли — update
    await lbl(6, assertFails(as(REC).ref(FILE).delete()));
    await lbl(7, assertFails(as(REC).ref(`family_albums/_tmp/${KEY}/cover0001.jpg`).delete()));
    await lbl(8, assertFails(as(REC).ref(`family_albums/${MID}/${KEY}`).listAll()));
  });
  await check('SA6 (M8) бегона калит остига юклаш — рад: альбомда ва _tmp да; телефонсиз — рад', async () => {
    await lbl(1, assertFails(put(as(REC), `family_albums/${MID}/${keyOf(STRANGER)}/photo0010.jpg`)));
    await lbl(2, assertFails(put(as(REC), `family_albums/${MID}/${KEY}/photo0011.jpg`)));
    await lbl(3, assertFails(put(as(STRANGER), `family_albums/_tmp/${keyOf(REC)}/cover0003.jpg`)));
    await lbl(4, assertFails(put(anon(), `family_albums/_tmp/${keyOf(REC)}/cover0004.jpg`)));
    await lbl(5, assertSucceeds(put(as(REC), `family_albums/_tmp/${keyOf(REC)}/cover0005_${RUN}.jpg`)));
  });
  await check('SA4 маълум чеклов: токенли URL rules\'ни четлаб ўтади (шу сабаб URL Firestore\'да сақланмайди)', async () => {
    const url = await as(REC).ref(FILE).getDownloadURL();
    const res = await fetch(url);
    assert.strictEqual(res.status, 200, 'токенли URL ишлайди — бу ҳужжатлаштирилган хулқ');
  });
  await check('SA5 регрессия: tv_clips бегона папка ва circles аъзо бўлмаган ёзиш — рад', async () => {
    await assertFails(put(as(REC), `tv_clips/${STRANGER}/1_a.mp4`, 'video/mp4'));
    await assertFails(put(as(REC), 'circles/c1/album/x.jpg'));
    await assertSucceeds(put(as('998911000201'), 'circles/c1/album/y.jpg'));
  });

  await env.cleanup();
  const passed = results.filter(Boolean).length;
  console.log(`\n${passed}/${results.length} passed`);
  process.exit(passed === results.length ? 0 : 1);
}
main().catch((e) => { console.error(e); process.exit(1); });
