/**
 * Шажара хавфсизлиги S0 (эга 2026-12-24 «буни чекла», «йўқ», «телефон рақамини текшириш тизимда бор» + «ҳа») —
 * ҲАҚИҚИЙ index.js экспорти `.run()` орқали, Firestore Emulator устида.
 *
 *   firebase emulators:exec --only firestore --project demo-treesec --config <scratch>/firebase.json
 *     "node <abs>/functions/test/tree_security_cf.test.js"
 *
 * Қулф (аудит 2026-12-24 §3):
 *   H1  бегона тугун id / redirect id орқали `relatives/{мен}/people/{id}` → триггер бегона тугунга ЁЗМАЙДИ;
 *       оила аъзоси (эгаси эмас) таҳрири ишлайди, лекин эгалик ўтмайди; янги тугун — эгаси ёзувчи
 *   H1b ensureMyTree backfill'и бегона тугуннинг бўш майдонларини тўлдирмайди
 *   H2  бегона `users.treePersonId` + ensureMyTree / onUserProfileReady / addRelativePerson / saveTreeNode / улаш
 *       таклифини қабул қилиш → тугун ўзгармайди; янги фойдаланувчи — «Мен» яратилади; merge/undo'дан кейин
 *       `treePersonId` ўтиши ишлайди
 *   L   AVA ҳисобига уланган (claimedBy) тугун: исм/сана (+ расм/жинс, PROPOSED) фақат ўзи; боғланишлар — оила
 *       (триггер, saveTreeNode, undo edit, merge)
 *   P   улаш таклифини қабул қилиш — телефон тасдиғи МАЖБУРИЙ (gateStage'дан қатъи назар); рад этиш — тасдиқсиз
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:19480';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-treesec';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index.js');
const admin = require('firebase-admin');

const db = admin.firestore();
const TS = admin.firestore.Timestamp;

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e && e.stack ? e.stack.split('\n').slice(0, 4).join(' | ') : e}`);
  }
};
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}

/** Функция логлари йиғилади (экранга чиқмайди): структурали log кодини текшириш учун. */
let logs = [];
async function run(fn) {
  const orig = { log: console.log, warn: console.warn, error: console.error };
  const grab = (...a) => { logs.push(a.map((x) => (typeof x === 'string' ? x : JSON.stringify(x))).join(' ')); };
  console.log = grab; console.warn = grab; console.error = grab;
  try { return await fn(); } finally { Object.assign(console, orig); }
}
const logHas = (code) => logs.some((l) => l.includes(code));

const V = '998901110001'; // оила боши (cmp_V)
const M = '998901110002'; // шу оила аъзоси (cmp_V)
const B = '998901110003'; // шу оила аъзоси, ўз ҳисоби бор (cmp_V)
const N = '998901110005'; // таклиф қилинган (ҳисоби бор)
const Y = '998901110008'; // ҳужумчининг шериги (cmp_Y)
const X = '998901110009'; // ҳужумчи (cmp_X)
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });
const day = (s) => TS.fromDate(new Date(`${s}T00:00:00Z`));
const get = async (p) => { const s = await db.doc(p).get(); return s.exists ? s.data() : undefined; };
const ms = (t) => (t && typeof t.toMillis === 'function' ? t.toMillis() : t);

async function seed() {
  await clearEmulator();
  logs = [];
  const w = (p, d) => db.doc(p).set(d);
  // Оила V: «Мен» (ҳисобга уланган) + ота (уланмаган).
  await w(`users/${V}`, { name: 'Vali Karimov', phone: `+${V}`, gender: 'male', birthDate: '1990-05-05',
    photoUrl: 'pV', treeComponentId: 'cmp_V', treePersonId: 'selfV', treeBackfillV: 1 });
  await w('tree_persons/selfV', { fullName: 'Vali Karimov', gender: 'male', photoUrl: 'pV', photoPath: '',
    birthDate: day('1990-05-05'), fatherId: null, motherId: null, spouseId: null,
    claimedBy: V, ownerUid: V, componentId: 'cmp_V' });
  await w(`relatives/${V}/people/selfV`, { fullName: 'Vali Karimov', isSelf: true, relationDegree: 'Мен',
    phone: `+${V}`, address: 'Gurlan', gender: 'male', photoUrl: 'pV', birthDate: day('1990-05-05') });
  await w('tree_persons/nVf', { fullName: 'Karim Valiyev', gender: 'male', photoUrl: '', photoPath: '',
    birthDate: null, fatherId: null, motherId: null, spouseId: null, ownerUid: V, componentId: 'cmp_V' });
  await w(`relatives/${V}/people/nVf`, { fullName: 'Karim Valiyev', gender: 'male', relationDegree: 'Ота',
    phone: '+998901119999', notes: 'shaxsiy izoh' });
  // M — шу оила аъзоси.
  await w(`users/${M}`, { name: 'Malika', phone: `+${M}`, treeComponentId: 'cmp_V', treePersonId: 'selfM', treeBackfillV: 1 });
  await w('tree_persons/selfM', { fullName: 'Malika', claimedBy: M, ownerUid: M, componentId: 'cmp_V' });
  await w(`relatives/${M}/people/selfM`, { fullName: 'Malika', isSelf: true, relationDegree: 'Мен' });
  // X — ҳужумчи (бошқа оила).
  await w(`users/${X}`, { name: 'Xaker', phone: `+${X}`, treeComponentId: 'cmp_X', treePersonId: 'selfX', treeBackfillV: 1 });
  await w('tree_persons/selfX', { fullName: 'Xaker', claimedBy: X, ownerUid: X, componentId: 'cmp_X' });
  await w(`relatives/${X}/people/selfX`, { fullName: 'Xaker', isSelf: true, relationDegree: 'Мен' });
  // Бирлаштирилган эски id → V оиласидаги ота (ҳамма ўқийди).
  await w('tree_redirects/rOld', { to: 'nVf' });
}

async function seedB() {
  const w = (p, d) => db.doc(p).set(d);
  await w(`users/${B}`, { name: 'Bobur Aliyev', phone: `+${B}`, treeComponentId: 'cmp_V', treePersonId: 'selfB', treeBackfillV: 1 });
  await w('tree_persons/selfB', { fullName: 'Bobur Aliyev', gender: 'male', photoUrl: '', photoPath: '', birthDate: null,
    fatherId: null, motherId: null, spouseId: null, claimedBy: B, ownerUid: B, componentId: 'cmp_V' });
  await w(`relatives/${B}/people/selfB`, { fullName: 'Bobur Aliyev', isSelf: true, relationDegree: 'Мен' });
  // V нинг B учун ёзуви (уланмаган такрор).
  await w('tree_persons/nB', { fullName: 'Bobur', gender: 'male', photoUrl: 'pB', photoPath: '', birthDate: day('1985-03-03'),
    fatherId: 'nVf', motherId: null, spouseId: null, ownerUid: V, componentId: 'cmp_V' });
  await w(`relatives/${V}/people/nB`, { fullName: 'Bobur', relationDegree: 'Ука', fatherId: 'nVf' });
}

const snapOf = (d, id) => ({ exists: d != null, id, data: () => d });
const relWrite = (uid, pid, data) => run(() => fns.onRelativePersonWrite.run(
  { before: snapOf(null, pid), after: snapOf(data, pid) }, { params: { uid, pid } }));
const call = (name, data, p) => run(() => fns[name].run(data, ctxOf(p)));
async function rejects(promise) {
  try { await promise; } catch (e) { return e; }
  throw new Error('rad etilishi kerak edi');
}
const UNTOUCHED_NVF = (n) => assert.deepStrictEqual(
  [n.fullName, n.gender, n.birthDate, n.photoUrl, n.fatherId, n.ownerUid, n.componentId, n.claimedBy],
  ['Karim Valiyev', 'male', null, '', null, V, 'cmp_V', undefined]);
const UNTOUCHED_SELFV = (n) => assert.deepStrictEqual(
  [n.fullName, n.gender, ms(n.birthDate), n.photoUrl, n.ownerUid, n.componentId, n.claimedBy],
  ['Vali Karimov', 'male', ms(day('1990-05-05')), 'pV', V, 'cmp_V', V]);
function assertLocked(e) {
  assert.strictEqual(e.code, 'permission-denied', String(e.code));
  assert.strictEqual(e.details && e.details.code, 'TREE_CLAIMED_LOCKED', JSON.stringify(e.details));
  for (const l of ['uz_Cyrl', 'uz_Latn', 'ru']) assert.ok(String(e.details.messages[l] || '').length > 10, l);
}

async function main() {
  // ── H1: триггер ──
  await check('H1a begona tugun id (trigger): hech narsa yozilmaydi (ism, sana, ota, ega, komponent)', async () => {
    await seed();
    await relWrite(X, 'nVf', { fullName: 'HACK', gender: 'female', birthDate: day('2000-01-01'), fatherId: 'selfX', photoUrl: 'h' });
    UNTOUCHED_NVF(await get('tree_persons/nVf'));
    await relWrite(X, 'selfV', { fullName: 'HACK', birthDate: day('2000-01-01'), fatherId: 'selfX' });
    UNTOUCHED_SELFV(await get('tree_persons/selfV'));
    assert.strictEqual((await get('tree_persons/selfV')).fatherId, null);
    assert.ok(logHas('TREE_FOREIGN_NODE'), 'log TREE_FOREIGN_NODE');
  });

  await check('H1b redirect id (trigger): omon qolgan begona tugunga yozilmaydi', async () => {
    await seed();
    await relWrite(X, 'rOld', { fullName: 'HACK2', fatherId: 'selfX', birthDate: day('2000-01-01') });
    UNTOUCHED_NVF(await get('tree_persons/nVf'));
    assert.strictEqual(await get('tree_persons/rOld'), undefined);
    assert.ok(logHas('TREE_FOREIGN_NODE'));
  });

  await check('H1c egasi tahriri (trigger) ishlaydi; oila a\'zosi tahriri yoziladi, lekin egalik o\'tmaydi', async () => {
    await seed();
    await relWrite(V, 'nVf', { fullName: 'Karim Valiyev', gender: 'male', birthDate: day('1960-02-02') });
    let n = await get('tree_persons/nVf');
    assert.deepStrictEqual([ms(n.birthDate), n.ownerUid, n.componentId], [ms(day('1960-02-02')), V, 'cmp_V']);
    await relWrite(M, 'nVf', { fullName: 'Karim ota', gender: 'male', fatherId: 'nGf' });
    n = await get('tree_persons/nVf');
    assert.deepStrictEqual([n.fullName, n.fatherId, n.ownerUid, n.componentId], ['Karim ota', 'nGf', V, 'cmp_V']);
    assert.ok(!logHas('TREE_FOREIGN_NODE'));
  });

  await check('H1d yangi tugun (trigger): yaratiladi, egasi = yozuvchi, uning komponenti', async () => {
    await seed();
    await relWrite(X, 'newX1', { fullName: 'Yangi', gender: 'male' });
    const n = await get('tree_persons/newX1');
    assert.deepStrictEqual([n.fullName, n.ownerUid, n.componentId], ['Yangi', X, 'cmp_X']);
  });

  await check('L1 claimed tugun (trigger, oila a\'zosi): ism/sana/rasm/jins yozilmaydi, bog\'lanishlar yoziladi', async () => {
    await seed();
    await relWrite(M, 'selfV', { fullName: 'Boshqa', gender: 'female', birthDate: day('2001-01-01'), photoUrl: 'pX',
      photoPath: 'relatives/x.jpg', fatherId: 'nVf', motherId: 'nVm' });
    const n = await get('tree_persons/selfV');
    UNTOUCHED_SELFV(n);
    assert.deepStrictEqual([n.fatherId, n.motherId, n.photoPath], ['nVf', 'nVm', '']);
  });

  await check('L2 redirect o\'z oilasi ichida (trigger): omon qolgan claimed tugunga faqat bog\'lanishlar', async () => {
    await seed();
    await db.doc('tree_redirects/rIn').set({ to: 'selfV' });
    await relWrite(M, 'rIn', { fullName: 'X', birthDate: day('2001-01-01'), fatherId: 'nVf' });
    const n = await get('tree_persons/selfV');
    UNTOUCHED_SELFV(n);
    assert.strictEqual(n.fatherId, 'nVf');
  });

  await check('H1e ensureMyTree backfill: begona tugunning bo\'sh maydonlari to\'ldirilmaydi; o\'z yangi tugunlari - ha', async () => {
    await seed();
    await db.doc(`users/${X}`).set({ treeBackfillV: 0 }, { merge: true });
    await db.doc(`relatives/${X}/people/nVf`).set({ fullName: 'HACK', gender: 'female', birthDate: day('2000-01-01'),
      fatherId: 'selfX', photoUrl: 'hackp' });
    await db.doc(`relatives/${X}/people/oX1`).set({ fullName: 'O\'z qarindoshi', gender: 'male' });
    await call('ensureMyTree', {}, X);
    UNTOUCHED_NVF(await get('tree_persons/nVf'));
    const o = await get('tree_persons/oX1');
    assert.deepStrictEqual([o.fullName, o.ownerUid, o.componentId], ['O\'z qarindoshi', X, 'cmp_X']);
  });

  // ── H2: users.treePersonId ──
  await check('H2a begona treePersonId + ensureMyTree: begona tugun o\'zgarmaydi, shaxsiy yozuv yaratilmaydi', async () => {
    await seed();
    await db.doc(`users/${X}`).set({ treePersonId: 'selfV' }, { merge: true });
    await call('ensureMyTree', {}, X);
    UNTOUCHED_SELFV(await get('tree_persons/selfV'));
    assert.strictEqual(await get(`relatives/${X}/people/selfV`), undefined);
    await db.doc(`users/${X}`).set({ treePersonId: 'nVf' }, { merge: true });
    await call('ensureMyTree', {}, X);
    UNTOUCHED_NVF(await get('tree_persons/nVf'));
    assert.strictEqual(await get(`relatives/${X}/people/nVf`), undefined);
    assert.ok(logHas('TREE_SELF_FOREIGN'), 'log TREE_SELF_FOREIGN');
  });

  await check('H2b onUserProfileReady: begona treePersonId bilan profil o\'zgarsa - tugun o\'zgarmaydi', async () => {
    await seed();
    const before = { name: 'Xaker', phone: `+${X}`, treeComponentId: 'cmp_X', treePersonId: 'nVf' };
    const after = { ...before, name: 'Karim Valiyev ozgardi', birthDate: '2000-01-01' };
    await db.doc(`users/${X}`).set(after);
    await run(() => fns.onUserProfileReady.run({ before: snapOf(before, X), after: snapOf(after, X) }, { params: { uid: X } }));
    UNTOUCHED_NVF(await get('tree_persons/nVf'));
    assert.ok(logHas('TREE_SELF_FOREIGN'));
  });

  // ensureTreeForUid ҳам «Мен»ни синхронлайди — addRelativePerson / saveTreeNode ҳам шу йўл (deploy рўйхатида бўлиши шарт).
  await check('H2f begona treePersonId + addRelativePerson / saveTreeNode (ensureTreeForUid): begona tugun o\'zgarmaydi', async () => {
    await seed();
    await db.doc(`users/${X}`).set({ treePersonId: 'selfV' }, { merge: true });
    const r1 = await call('addRelativePerson', { fullName: 'Yangi qarindosh' }, X);
    assert.strictEqual(r1.ok, true);
    UNTOUCHED_SELFV(await get('tree_persons/selfV'));
    const r2 = await call('saveTreeNode', { fullName: 'Yana biri', gender: 'male' }, X);
    assert.strictEqual(r2.ok, true);
    UNTOUCHED_SELFV(await get('tree_persons/selfV'));
    assert.strictEqual(await get(`relatives/${X}/people/selfV`), undefined);
    assert.ok(logHas('TREE_SELF_FOREIGN'));
  });

  await check('H2c begona treePersonId + ulash taklifini qabul qilish: rad (TREE_SELF_FOREIGN), tugun o\'zgarmaydi', async () => {
    await seed();
    await db.doc(`users/${Y}`).set({ name: 'Yordamchi', treeComponentId: 'cmp_Y', treePersonId: 'selfY', treeBackfillV: 1 });
    await db.doc('tree_persons/selfY').set({ fullName: 'Yordamchi', claimedBy: Y, ownerUid: Y, componentId: 'cmp_Y' });
    await db.doc('tree_persons/pY').set({ fullName: 'Xaker', ownerUid: Y, componentId: 'cmp_Y' });
    await db.doc(`relatives/${Y}/people/pY`).set({ fullName: 'Xaker' });
    await db.doc(`users/${X}`).set({ treePersonId: 'nVf', phoneVerified: true, phoneVerifiedPhone: X }, { merge: true });
    await db.doc('tree_link_invites/invXY').set({ fromUid: Y, fromComponentId: 'cmp_Y', fromNodeId: 'pY', fromName: 'Y',
      nodeName: 'Xaker', toPhone: X, toUid: X, status: 'pending' });
    const e = await rejects(call('respondTreeLinkInvite', { inviteId: 'invXY', accept: true }, X));
    assert.strictEqual(e.details && e.details.code, 'TREE_SELF_FOREIGN', `${e.code} ${e.message}`);
    UNTOUCHED_NVF(await get('tree_persons/nVf'));
    assert.strictEqual((await get('tree_link_invites/invXY')).status, 'pending');
    assert.ok(await get('tree_persons/pY'), 'placeholder joyida');
  });

  await check('H2d yangi foydalanuvchi ensureMyTree: «Мен» yaratiladi; profil o\'zgarsa o\'z tuguni yangilanadi', async () => {
    await seed();
    const U = '998901110006';
    await db.doc(`users/${U}`).set({ name: 'Nodira', phone: `+${U}`, gender: 'female' });
    const r = await call('ensureMyTree', {}, U);
    const n = await get(`tree_persons/${r.personId}`);
    assert.deepStrictEqual([n.fullName, n.claimedBy, n.ownerUid, n.componentId], ['Nodira', U, U, `cmp_${U}`]);
    assert.strictEqual((await get(`users/${U}`)).treePersonId, r.personId);
    assert.strictEqual((await get(`relatives/${U}/people/${r.personId}`)).isSelf, true);
    await db.doc(`users/${U}`).set({ name: 'Nodira Karimova' }, { merge: true });
    await call('ensureMyTree', {}, U);
    assert.strictEqual((await get(`tree_persons/${r.personId}`)).fullName, 'Nodira Karimova');
    assert.ok(!logHas('TREE_SELF_FOREIGN'));
  });

  await check('H2e merge (claimer o\'zi) treePersonId\'ni ko\'chiradi -> ensureMyTree yangi tugunni yozadi; undo -> qaytadi', async () => {
    await seed();
    await seedB();
    await call('mergeTreePersons', { keepId: 'nB', mergeId: 'selfB' }, B);
    assert.strictEqual((await get(`users/${B}`)).treePersonId, 'nB');
    assert.strictEqual((await get('tree_persons/nB')).claimedBy, B);
    await db.doc(`users/${B}`).set({ name: 'Bobur Aliyev Yangi' }, { merge: true });
    await call('ensureMyTree', {}, B);
    assert.strictEqual((await get('tree_persons/nB')).fullName, 'Bobur Aliyev Yangi');
    const h = (await db.collection('tree_history').where('type', '==', 'merge').get()).docs[0];
    await call('undoTreeOperation', { historyId: h.id }, V);
    assert.strictEqual((await get(`users/${B}`)).treePersonId, 'selfB');
    assert.strictEqual((await get('tree_persons/selfB')).claimedBy, B);
    await db.doc(`users/${B}`).set({ name: 'Bobur Qaytdi' }, { merge: true });
    await call('ensureMyTree', {}, B);
    assert.strictEqual((await get('tree_persons/selfB')).fullName, 'Bobur Qaytdi');
    assert.ok(!logHas('TREE_SELF_FOREIGN'), logs.filter((l) => l.includes('TREE_')).join(' / '));
  });

  // ── L: saveTreeNode ──
  const editV = (over = {}) => ({ nodeId: 'selfV', fullName: 'Karimov Vali', firstName: 'Vali', lastName: 'Karimov',
    patronymic: '', gender: 'male', photoUrl: 'pV', photoPath: '',
    birthDateMs: Date.UTC(1990, 4, 4, 19, 0, 0), // 1990-05-05 Тошкент ярим кечаси (илова маҳаллий вақтда қайта ўқийди)
    fatherId: null, motherId: null, spouseId: null, ...over });

  await check('L3 saveTreeNode: claimed tugun ismini boshqa odam o\'zgartirsa - TREE_CLAIMED_LOCKED (3 til), o\'zgarmaydi', async () => {
    await seed();
    assertLocked(await rejects(call('saveTreeNode', editV({ fullName: 'Boshqa Odam', firstName: 'Odam', lastName: 'Boshqa' }), M)));
    UNTOUCHED_SELFV(await get('tree_persons/selfV'));
    assert.strictEqual((await get(`relatives/${V}/people/selfV`)).fullName, 'Vali Karimov');
  });

  await check('L4 saveTreeNode: claimed tugun sanasini boshqa odam o\'zgartirsa - TREE_CLAIMED_LOCKED', async () => {
    await seed();
    assertLocked(await rejects(call('saveTreeNode', editV({ birthDateMs: Date.UTC(2001, 0, 1) }), M)));
    assertLocked(await rejects(call('saveTreeNode', editV({ birthDateMs: null }), M)));
    UNTOUCHED_SELFV(await get('tree_persons/selfV'));
  });

  await check('L5 saveTreeNode: faqat bog\'lanishlar (eski ilova: «Фамилия Исм», mahalliy sana, photoPath bo\'sh) - o\'tadi', async () => {
    await seed();
    const r = await call('saveTreeNode', editV({ fatherId: 'nVf' }), M);
    assert.strictEqual(r.ok, true);
    const n = await get('tree_persons/selfV');
    UNTOUCHED_SELFV(n);
    assert.deepStrictEqual([n.fatherId, n.firstName, n.lastName], ['nVf', undefined, undefined]);
    const rel = await get(`relatives/${V}/people/selfV`);
    assert.deepStrictEqual([rel.fullName, ms(rel.birthDate), rel.fatherId, rel.firstName], ['Vali Karimov', ms(day('1990-05-05')), 'nVf', undefined]);
    const h = (await db.collection('tree_history').where('type', '==', 'edit').get()).docs.map((d) => d.data());
    assert.strictEqual(h.length, 1);
  });

  await check('L6 saveTreeNode: claimer o\'zi ism/sanani o\'zgartiradi - o\'tadi; claimed bo\'lmagan tugun - oila a\'zosi o\'zgartiradi', async () => {
    await seed();
    await call('saveTreeNode', editV({ fullName: 'Vali Karimov Jr', birthDateMs: Date.UTC(1991, 0, 1) }), V);
    const n = await get('tree_persons/selfV');
    assert.deepStrictEqual([n.fullName, ms(n.birthDate)], ['Vali Karimov Jr', Date.UTC(1991, 0, 1)]);
    await call('saveTreeNode', { nodeId: 'nVf', fullName: 'Karim Valiyev aka', gender: 'male', birthDateMs: Date.UTC(1960, 0, 1) }, M);
    const f = await get('tree_persons/nVf');
    assert.deepStrictEqual([f.fullName, ms(f.birthDate), f.ownerUid], ['Karim Valiyev aka', Date.UTC(1960, 0, 1), V]);
  });

  // ── L: undoTreeOperation (edit) ──
  const editHistory = (id, before) => db.doc(`tree_history/${id}`).set({ type: 'edit', componentId: 'cmp_V', actorUid: M,
    summary: 'x', undone: false, data: { nodeId: 'selfV', ownerUid: V, before: { fullName: 'Vali Karimov', gender: 'male',
      photoUrl: 'pV', photoPath: '', birthDate: day('1990-05-05'), fatherId: null, motherId: null, spouseId: null, ...before } } });

  await check('L7 undo edit: claimed tugun ismini/sanasini qaytarsa (boshqa odam) - TREE_CLAIMED_LOCKED; claimer o\'zi - o\'tadi', async () => {
    await seed();
    await editHistory('hE1', { fullName: 'Eski Ism' });
    await editHistory('hE3', { birthDate: day('1970-01-01') });
    assertLocked(await rejects(call('undoTreeOperation', { historyId: 'hE1' }, M)));
    assertLocked(await rejects(call('undoTreeOperation', { historyId: 'hE3' }, M)));
    UNTOUCHED_SELFV(await get('tree_persons/selfV'));
    assert.strictEqual((await get('tree_history/hE1')).undone, false);
    await call('undoTreeOperation', { historyId: 'hE1' }, V);
    assert.strictEqual((await get('tree_persons/selfV')).fullName, 'Eski Ism');
  });

  await check('L8 undo edit: faqat bog\'lanishlar farq qilsa (boshqa odam) - o\'tadi', async () => {
    await seed();
    await db.doc('tree_persons/selfV').set({ fatherId: 'nVf' }, { merge: true });
    await editHistory('hE2', {});
    await call('undoTreeOperation', { historyId: 'hE2' }, M);
    const n = await get('tree_persons/selfV');
    UNTOUCHED_SELFV(n);
    assert.strictEqual(n.fatherId, null);
    assert.strictEqual((await get('tree_history/hE2')).undone, true);
  });

  // ── L: mergeTreePersons ──
  await check('L9 merge: boshqa odamga ulangan tugun (mergeId) yo\'qolmaydi - rad; treePersonId ko\'chmaydi', async () => {
    await seed();
    await seedB();
    assertLocked(await rejects(call('mergeTreePersons', { keepId: 'nB', mergeId: 'selfB' }, M)));
    assert.ok(await get('tree_persons/selfB'));
    assert.strictEqual((await get(`users/${B}`)).treePersonId, 'selfB');
    assert.strictEqual(await get('tree_redirects/selfB'), undefined);
  });

  await check('L10 merge: keep = claimed tugun - sana/rasm to\'ldirilmaydi, bog\'lanishlar - ha', async () => {
    await seed();
    await seedB();
    await call('mergeTreePersons', { keepId: 'selfB', mergeId: 'nB' }, M);
    const k = await get('tree_persons/selfB');
    assert.deepStrictEqual([k.fullName, k.birthDate, k.photoUrl, k.fatherId, k.claimedBy], ['Bobur Aliyev', null, '', 'nVf', B]);
    assert.strictEqual(await get('tree_persons/nB'), undefined);
    assert.strictEqual((await get('tree_redirects/nB')).to, 'selfB');
  });

  await check('L11 merge: ikki xil claimer - rad (avvalgidek)', async () => {
    await seed();
    await seedB();
    const e = await rejects(call('mergeTreePersons', { keepId: 'selfB', mergeId: 'selfV' }, M));
    assert.strictEqual(e.code, 'failed-precondition');
    assert.ok(await get('tree_persons/selfV'));
  });

  // ── P: улаш таклифини қабул қилиш — телефон тасдиғи ──
  async function seedInvite() {
    await db.doc(`users/${N}`).set({ name: 'Nodir', phone: `+${N}` });
    await db.doc('tree_persons/nN').set({ fullName: 'Nodir', gender: 'male', birthDate: day('1995-07-07'),
      fatherId: 'nVf', ownerUid: V, componentId: 'cmp_V' });
    await db.doc(`relatives/${V}/people/nN`).set({ fullName: 'Nodir', relationDegree: 'Жиян', fatherId: 'nVf' });
    await db.doc('tree_link_invites/invN').set({ fromUid: V, fromComponentId: 'cmp_V', fromNodeId: 'nN',
      fromName: 'Vali Karimov', nodeName: 'Nodir', toPhone: N, toUid: N, status: 'pending' });
  }

  await check('P1 link accept: telefon tasdiqlanmagan - PHONE_NOT_VERIFIED (darvoza OFF bo\'lsa ham), taklif pending', async () => {
    await seed();
    await seedInvite();
    const e = await rejects(call('respondTreeLinkInvite', { inviteId: 'invN', accept: true }, N));
    assert.strictEqual(e.code, 'failed-precondition', `${e.code} ${e.message}`);
    assert.strictEqual(e.details && e.details.code, 'PHONE_NOT_VERIFIED', JSON.stringify(e.details));
    assert.strictEqual(e.details.action, 'telegram_phone_verify');
    for (const l of ['uz_Cyrl', 'uz_Latn', 'ru']) assert.ok(String(e.details.messages[l] || '').length > 10, l);
    assert.strictEqual((await get('tree_link_invites/invN')).status, 'pending');
    assert.ok(await get('tree_persons/nN'));
    // Сохта тасдиқ (бошқа рақам) ҳам ўтмайди; darvoza public бўлса ҳам — шу.
    await db.doc('settings/phone_verification').set({ gateStage: 'public' });
    await db.doc(`users/${N}`).set({ phoneVerified: true, phoneVerifiedPhone: '998901119999' }, { merge: true });
    const e2 = await rejects(call('respondTreeLinkInvite', { inviteId: 'invN', accept: true }, N));
    assert.strictEqual(e2.details && e2.details.code, 'PHONE_NOT_VERIFIED');
  });

  await check('P2 link decline: tasdiqsiz o\'tadi', async () => {
    await seed();
    await seedInvite();
    const r = await call('respondTreeLinkInvite', { inviteId: 'invN', accept: false }, N);
    assert.strictEqual(r.status, 'declined');
    assert.strictEqual((await get('tree_link_invites/invN')).status, 'declined');
  });

  await check('P3 link accept: tasdiqlangan - o\'tadi; keyin ensureMyTree o\'z «Мен»ini sinxronlaydi', async () => {
    await seed();
    await seedInvite();
    await db.doc(`users/${N}`).set({ phoneVerified: true, phoneVerifiedPhone: N, phoneVerifiedMethod: 'telegram_contact' }, { merge: true });
    const r = await call('respondTreeLinkInvite', { inviteId: 'invN', accept: true }, N);
    assert.strictEqual(r.status, 'accepted');
    const self = await get(`tree_persons/${r.personId}`);
    assert.deepStrictEqual([self.claimedBy, self.componentId, self.fatherId], [N, 'cmp_V', 'nVf']);
    assert.strictEqual(await get('tree_persons/nN'), undefined);
    await db.doc(`users/${N}`).set({ name: 'Nodir Valiyev' }, { merge: true });
    await call('ensureMyTree', {}, N);
    assert.strictEqual((await get(`tree_persons/${r.personId}`)).fullName, 'Nodir Valiyev');
    assert.ok(!logHas('TREE_SELF_FOREIGN'));
  });

  await clearEmulator();
  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
