/**
 * Шажара: «Мен» тугуни БИТТА бўлиши шарт — бир вақтдаги чақирувлар иккинчи нусха яратмасин (эга 2026-12-25
 * «160 дан олдин тузат»). ҲАҚИҚИЙ index.js экспортлари `.run()` орқали, Firestore Emulator устида.
 *
 *   firebase emulators:exec --only firestore --project demo-treeself --config <cfg> "node test/tree_self_race_cf.test.js"
 *
 * Symptom (production, 2026-12-25 фақат-ўқиш текшируви): шажара ишлатувчи 216 кишидан 90 тасида иккинчи «Мен» тугуни
 * (claimedBy = createdBy = ўзи, `isSelf` шахсий ёзуви бор, ҳеч кимга боғланмаган); ҳар бири ҳақиқий «Мен»дан 0–2 сония
 * фарқ билан яратилган. Root cause: `ensureTreeForUid` — «users ўқи → treePersonId йўқ → авто-id тугун яратиш →
 * users'га ёз» транзакциясиз эди (22-банд: read → check → write); рўйхатдан ўтишда `onUserProfileReady` триггери ва
 * илова чақируви (`ensureMyTree`) бир вақтда ишлаб, иккаласи ҳам тугун яратарди, users'га охиргиси ёзиларди.
 * Fix: биринчи яратиш — транзакцияда (users ҳужжати қайта ўқилади; ютқазган уриниш мавжуд id'ни олади).
 *
 * Қулф:
 *   S1 янги фойдаланувчи, `ensureMyTree` × 6 бир вақтда → битта «Мен» тугуни, битта `isSelf` ёзув, ҳамма жавобда бир id
 *   S2 рўйхатдан ўтиш пойгаси: `onUserProfileReady` × 2 + `ensureMyTree` × 2 + `getFamilyView` бир вақтда → битта тугун
 *   S3 кетма-кет такрор (идемпотентлик): 3 чақирув → ўша id, янги тугун ва users'га ортиқча ёзув йўқ
 *   S4 мавжуд `treePersonId` (эски фойдаланувчи): бир вақтдаги чақирувлар тугун яратмайди, id ўзгармайди
 *   S5 `treeComponentId` бор, `treePersonId` йўқ: комплект сақланади, битта тугун шу комплектда
 *   S6 users ҳужжати йўқ (чегара): бир вақтдаги чақирувлар — битта тугун (аввалгидек яратилади, лекин бир марта)
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-treeself';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index.js');
const admin = require('firebase-admin');

const db = admin.firestore();

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.stack || e.message}`);
  }
};
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
const quiet = async (fn) => {
  const orig = console.log; const origWarn = console.warn;
  console.log = () => {}; console.warn = () => {};
  try { return await fn(); } finally { console.log = orig; console.warn = origWarn; }
};
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });
const ensure = (p) => fns.ensureMyTree.run({}, ctxOf(p));

/** «Мен» ҳолати: шу одам эгаллаган тугунлар, `isSelf` шахсий ёзувлар, users'даги id. */
async function selfState(uid) {
  const [nodes, people, user] = await Promise.all([
    db.collection('tree_persons').where('claimedBy', '==', uid).get(),
    db.collection('relatives').doc(uid).collection('people').where('isSelf', '==', true).get(),
    db.doc(`users/${uid}`).get(),
  ]);
  return {
    nodeIds: nodes.docs.map((d) => d.id).sort(),
    selfRecordIds: people.docs.map((d) => d.id).sort(),
    treePersonId: (user.data() || {}).treePersonId || null,
    treeComponentId: (user.data() || {}).treeComponentId || null,
    userUpdateMs: user.exists ? user.updateTime.toMillis() : 0,
    nodes: nodes.docs.map((d) => d.data()),
  };
}
function assertSingleSelf(st, uid, label) {
  assert.strictEqual(st.nodeIds.length, 1, `${label}: «Мен» тугунлари ${st.nodeIds.length} та (1 бўлиши керак)`);
  assert.strictEqual(st.treePersonId, st.nodeIds[0], `${label}: users.treePersonId шу тугунни кўрсатиши керак`);
  assert.deepStrictEqual(st.selfRecordIds, st.nodeIds, `${label}: isSelf шахсий ёзув — фақат шу id'да`);
  assert.strictEqual(st.nodes[0].ownerUid, uid);
  assert.strictEqual(st.nodes[0].createdBy, uid);
  assert.strictEqual(st.nodes[0].componentId, st.treeComponentId, `${label}: тугун фойдаланувчи комплектида`);
}

async function main() {
  await check('S1 yangi foydalanuvchi: ensureMyTree x6 bir vaqtda - bitta «Men» tuguni', async () => {
    await clearEmulator();
    const U = '998902000001';
    await db.doc(`users/${U}`).set({ name: 'Ali Valiyev', phone: `+${U}`, gender: 'male' });
    const out = await quiet(() => Promise.all([1, 2, 3, 4, 5, 6].map(() => ensure(U))));
    const st = await selfState(U);
    assertSingleSelf(st, U, 'S1');
    assert.deepStrictEqual([...new Set(out.map((r) => r.personId))], [st.nodeIds[0]], 'ҳамма жавобда бир хил personId');
    assert.deepStrictEqual([...new Set(out.map((r) => r.componentId))], [`cmp_${U}`]);
    assert.strictEqual((await db.collection('tree_persons').get()).size, 1, 'бошқа тугун яратилмаган');
  });

  await check('S2 ro\'yxatdan o\'tish poygasi: trigger x2 + ensureMyTree x2 + getFamilyView - bitta tugun', async () => {
    await clearEmulator();
    const U = '998902000002';
    const ref = db.doc(`users/${U}`);
    const before = await ref.get(); // ҳали йўқ
    await ref.set({ name: 'Gulnora Karimova', phone: `+${U}`, gender: 'female' });
    const after = await ref.get();
    const trig = () => fns.onUserProfileReady.run({ before, after }, { params: { uid: U } });
    await quiet(() => Promise.all([trig(), ensure(U), trig(), ensure(U), fns.getFamilyView.run({}, ctxOf(U))]));
    const st = await selfState(U);
    assertSingleSelf(st, U, 'S2');
    assert.strictEqual((await db.collection('tree_persons').get()).size, 1);
    assert.strictEqual(st.nodes[0].fullName, 'Gulnora Karimova');
    assert.strictEqual(st.nodes[0].gender, 'female');
  });

  await check('S3 ketma-ket takror: o\'sha id, yangi tugun va users\'ga ortiqcha yozuv yo\'q', async () => {
    await clearEmulator();
    const U = '998902000003';
    await db.doc(`users/${U}`).set({ name: 'Sardor', phone: `+${U}` });
    const first = await quiet(() => ensure(U));
    const st1 = await selfState(U);
    assertSingleSelf(st1, U, 'S3-1');
    const second = await quiet(() => ensure(U));
    const third = await quiet(() => ensure(U));
    const st3 = await selfState(U);
    assertSingleSelf(st3, U, 'S3-3');
    assert.strictEqual(first.personId, st1.nodeIds[0]);
    assert.deepStrictEqual([second.personId, third.personId], [first.personId, first.personId]);
    assert.strictEqual(st3.userUpdateMs, st1.userUpdateMs, 'users ҳужжати қайта ёзилмаган');
  });

  await check('S4 mavjud treePersonId: bir vaqtdagi chaqiruvlar tugun yaratmaydi', async () => {
    await clearEmulator();
    const U = '998902000004';
    await db.doc(`users/${U}`).set({ name: 'Eski Foydalanuvchi', phone: `+${U}`, treeComponentId: 'cmp_OLD', treePersonId: 'SELF_OLD' });
    await db.doc('tree_persons/SELF_OLD').set({ fullName: 'Eski Foydalanuvchi', ownerUid: U, claimedBy: U, createdBy: U, componentId: 'cmp_OLD' });
    await db.doc(`relatives/${U}/people/SELF_OLD`).set({ fullName: 'Eski Foydalanuvchi', isSelf: true, relationDegree: 'Мен' });
    const out = await quiet(() => Promise.all([1, 2, 3, 4].map(() => ensure(U))));
    const st = await selfState(U);
    assert.deepStrictEqual(st.nodeIds, ['SELF_OLD']);
    assert.strictEqual(st.treePersonId, 'SELF_OLD');
    assert.deepStrictEqual(st.selfRecordIds, ['SELF_OLD']);
    assert.deepStrictEqual([...new Set(out.map((r) => r.personId))], ['SELF_OLD']);
    assert.strictEqual((await db.collection('tree_persons').get()).size, 1);
  });

  await check('S5 treeComponentId bor, treePersonId yo\'q: komplekt saqlanadi, bitta tugun', async () => {
    await clearEmulator();
    const U = '998902000005';
    await db.doc(`users/${U}`).set({ name: 'Komplekt Bor', phone: `+${U}`, treeComponentId: 'cmp_KEEP' });
    await quiet(() => Promise.all([1, 2, 3, 4].map(() => ensure(U))));
    const st = await selfState(U);
    assertSingleSelf(st, U, 'S5');
    assert.strictEqual(st.treeComponentId, 'cmp_KEEP');
    assert.strictEqual(st.nodes[0].componentId, 'cmp_KEEP');
  });

  await check('S6 users hujjati yo\'q: bir vaqtdagi chaqiruvlar - bitta tugun', async () => {
    await clearEmulator();
    const U = '998902000006';
    await quiet(() => Promise.all([1, 2, 3, 4].map(() => ensure(U))));
    const nodes = await db.collection('tree_persons').where('claimedBy', '==', U).get();
    assert.strictEqual(nodes.size, 1, `«Мен» тугунлари ${nodes.size} та`);
    const user = await db.doc(`users/${U}`).get();
    assert.strictEqual((user.data() || {}).treePersonId, nodes.docs[0].id);
    assert.strictEqual((await db.collection('tree_persons').get()).size, 1);
  });

  await clearEmulator();
  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
