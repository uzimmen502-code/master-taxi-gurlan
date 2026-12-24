/**
 * Шажара: шахсий нусхалар ↔ тугун синхрони (S1 §16 T-MIR; эга 2026-12-24 «розиман», «ҳа, албатта бошла») — ҲАҚИҚИЙ
 * index.js экспорти `.run()` орқали, Firestore Emulator устида.
 *
 *   firebase emulators:exec --only firestore --project demo-family-s1-core --config <scratch>/firebase.json
 *     "node <abs>/functions/test/tree_mirror_cf.test.js"
 *
 * Триггер Firestore'дагидек эмуляция қилинади ([drain]): амалдан олдин ва кейин `relatives/{uid}/people/{id}` ҳолати
 * (updateTime) солиштирилади, ўзгарган ҳар ҳужжат учун `onRelativePersonWrite` ҲАҚИҚИЙ (before, after) билан чақирилади,
 * триггернинг ўз ёзувлари (каскад) ҳам — тинчигунча; [MAX_ROUNDS]дан ошса — цикл (тест FAIL). Профил ўзгариши —
 * `users/{uid}` ёзилади ва `onUserProfileReady` (before, after) чақирилади.
 *
 * Қулф (bug аввал — асос кодда FAIL):
 *   MIR-a1/a2 claim ёки merge «Мен» тугунига ота берса — кейинги профил ёзуви боғланишни ўчирмайди (B14)
 *   MIR-b1/b2 янги иловадаги боғланишдан кейин эски `updatePersonCrm` ва эски рўйхат формаси боғланишни ўчирмайди
 *   MIR-c1/c2 мавжуд тугун учун шахсий ёзув ЯРАТИЛСА — null боғланиш ва исм ёзилмайди (фақат бўш жой тўлади)
 *   MIR-d1/d2 claimed тугун: эгасининг эски формаси CRM'ни сақлай олади (TREE_CLAIMED_LOCKED йўқ); эгасининг нусхаси
 *            claimer профилидаги исм/сана/расмни олади (I4); `ownerUid` ўзгармайди (I3)
 *   MIR-e    syncSelf diff: профил ўзгармаса — тугун ҳам, «Мен» ёзуви ҳам ёзилмайди; фақат манзил — тугун ёзилмайди
 *   MIR-e2   (салбий) эгалланган «Мен»ни қайтариб олишда тугундаги бегона боғланиш «Мен» ёзувига ўтмайди
 *   MIR-f1/f2 ҳамма нусхалар синхрон: saveTreeNode → claimer «Мен»и (саватча spouseId); триггер → эгасининг нусхаси
 *   MIR-g1..g5 saveTreeNode 3 томонлама: ўзгармаса — ёзув ва тарих йўқ; сана чегараси (12 соат); исм; расм+photoPath;
 *            placeholder'га исм → isPlaceholder:false
 *   MIR-h    saveTreeNode яратиш: тугун дарҳол (шахсий ёзув билан бирга), триггер — no-op
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:19500';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-family-s1-core';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index.js');
const admin = require('firebase-admin');

const db = admin.firestore();
const TS = admin.firestore.Timestamp;
const FV = admin.firestore.FieldValue;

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

/** Функция логлари йиғилади (экранга чиқмайди). */
let logs = [];
async function run(fn) {
  const orig = { log: console.log, warn: console.warn, error: console.error };
  const grab = (...a) => { logs.push(a.map((x) => (typeof x === 'string' ? x : JSON.stringify(x))).join(' ')); };
  console.log = grab; console.warn = grab; console.error = grab;
  try { return await fn(); } finally { Object.assign(console, orig); }
}

const V = '998902220001'; // оила боши (cmp_V)
const M = '998902220002'; // шу оила аъзоси (cmp_V)
const B = '998902220003'; // шу оила аъзоси, ўз ҳисоби бор (cmp_V)
const N = '998902220005'; // таклиф қилинган (рақами тасдиқланган)
const C = '998902220007'; // бошқа одам
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });
const day = (s) => TS.fromDate(new Date(`${s}T00:00:00Z`));
const get = async (p) => { const s = await db.doc(p).get(); return s.exists ? s.data() : undefined; };
const ms = (t) => (t && typeof t.toMillis === 'function' ? t.toMillis() : t);
const updTime = async (p) => { const s = await db.doc(p).get(); return s.exists ? s.updateTime.toMillis() : null; };
const H = 3600 * 1000;
/// Эски илова санани қурилма вақтида (Тошкент, UTC+5) ярим тунда сақлайди.
const tashkentMidnight = (y, m, d) => Date.UTC(y, m - 1, d) - 5 * H;

const snapOf = (d, id) => ({ exists: d != null, id, data: () => d });
const call = (name, data, p) => run(() => fns[name].run(data, ctxOf(p)));
async function rejects(promise) {
  try { await promise; } catch (e) { return e; }
  throw new Error('rad etilishi kerak edi');
}

// ── Триггер эмуляцияси ──
const MAX_ROUNDS = 5;
async function peopleState() {
  const snap = await db.collectionGroup('people').get();
  const m = new Map();
  for (const d of snap.docs) {
    if (!/^relatives\/[^/]+\/people\/[^/]+$/.test(d.ref.path)) continue;
    m.set(d.ref.path, { data: d.data(), ut: d.updateTime.toMillis() * 1e6 + (d.updateTime.nanoseconds % 1e6) });
  }
  return m;
}
/** [prev]дан кейинги ҳамма шахсий ёзув ўзгаришлари учун триггер (каскад билан). Қайтаради: айланишлар сони. */
async function drain(prev) {
  let rounds = 0;
  let before = prev;
  for (;;) {
    const cur = await peopleState();
    const changed = [];
    for (const [p, v] of cur) { const o = before.get(p); if (!o || o.ut !== v.ut) changed.push([p, o || null, v]); }
    for (const [p, o] of before) if (!cur.has(p)) changed.push([p, o, null]);
    if (!changed.length) return rounds;
    rounds += 1;
    if (rounds > MAX_ROUNDS) throw new Error(`trigger sikli: ${changed.map((c) => c[0]).join(', ')}`);
    for (const [p, o, v] of changed) {
      const [, uid, , pid] = p.split('/');
      await run(() => fns.onRelativePersonWrite.run(
        { before: snapOf(o ? o.data : null, pid), after: snapOf(v ? v.data : null, pid) }, { params: { uid, pid } }));
    }
    before = cur;
  }
}
/** Амал + унинг шахсий ёзувлари триггерлари. */
async function pump(action) {
  const prev = await peopleState();
  const result = await action();
  const rounds = await drain(prev);
  return { result, rounds };
}
/** Профил ўзгариши: users/{uid} ёзилади + onUserProfileReady(before, after) + триггерлар. */
async function profileChange(uid, patch) {
  return pump(async () => {
    const before = (await db.doc(`users/${uid}`).get()).data() || null;
    await db.doc(`users/${uid}`).set(patch, { merge: true });
    const after = (await db.doc(`users/${uid}`).get()).data();
    await run(() => fns.onUserProfileReady.run({ before: snapOf(before, uid), after: snapOf(after, uid) }, { params: { uid } }));
  });
}
/** Эски илова `updatePersonCrm` (клиент merge ёзуви — фақат CRM майдонлари). */
const oldCrm = (uid, pid, crm) => db.doc(`relatives/${uid}/people/${pid}`).set({
  phone: '', address: '', relationDegree: '', side: '', notes: '', ...crm, updatedAt: FV.serverTimestamp() }, { merge: true });
const crmOf = (d) => ({ phone: d.phone || '', address: d.address || '', relationDegree: d.relationDegree || '',
  side: d.side || '', notes: d.notes || '' });
/** Эски RelativeFormScreen → saveTreeNode тўплами (шахсий нусхадан): исм «Фамилия Исм Шариф», сана маҳаллий ярим тун. */
function oldForm(id, copy, over = {}) {
  let first = String(copy.firstName || '');
  let last = String(copy.lastName || '');
  let pat = String(copy.patronymic || '');
  if (!first.trim() && !last.trim()) {
    const w = String(copy.fullName || '').trim().split(/\s+/).filter(Boolean);
    first = w[0] || ''; last = w[1] || ''; pat = w.slice(2).join(' ');
  }
  const bd = copy.birthDate ? copy.birthDate.toDate() : null;
  const out = { nodeId: id, firstName: first, lastName: last, patronymic: pat, gender: copy.gender || '',
    photoUrl: copy.photoUrl || '', photoPath: copy.photoPath || '',
    birthDateMs: bd ? tashkentMidnight(bd.getUTCFullYear(), bd.getUTCMonth() + 1, bd.getUTCDate()) : null,
    fatherId: copy.fatherId || null, motherId: copy.motherId || null, spouseId: copy.spouseId || null, ...over };
  if (!('fullName' in over)) out.fullName = [out.lastName, out.firstName, out.patronymic].filter((x) => x).join(' ');
  return out;
}
const historyOf = async (type) => (await db.collection('tree_history').where('type', '==', type).get()).docs;

async function seed() {
  await clearEmulator();
  logs = [];
  const w = (p, d) => db.doc(p).set(d);
  // S1 Q7 / §22а-1 (эга 12-24 «ҳа»): таклиф юборувчи ва бирлаштириш орқали ҳисобни кўчирувчи рақами тасдиқланган.
  await w(`users/${V}`, { name: 'Vali Karimov', phone: `+${V}`, gender: 'male', birthDate: '1990-05-05', photoUrl: 'pV',
    address: 'Gurlan', treeComponentId: 'cmp_V', treePersonId: 'selfV', treeBackfillV: 1, phoneVerified: true, phoneVerifiedPhone: V });
  await w('tree_persons/selfV', { fullName: 'Vali Karimov', gender: 'male', photoUrl: 'pV', photoPath: '',
    birthDate: day('1990-05-05'), fatherId: 'nVf', motherId: null, spouseId: null, claimedBy: V, ownerUid: V,
    componentId: 'cmp_V', createdBy: V });
  await w(`relatives/${V}/people/selfV`, { fullName: 'Vali Karimov', isSelf: true, relationDegree: 'Мен', phone: `+${V}`,
    address: 'Gurlan', gender: 'male', photoUrl: 'pV', birthDate: day('1990-05-05'), fatherId: 'nVf' });
  await w('tree_persons/nVf', { fullName: 'Karim Valiyev', gender: 'male', photoUrl: '', photoPath: '', birthDate: null,
    fatherId: null, motherId: null, spouseId: null, ownerUid: V, componentId: 'cmp_V' });
  await w(`relatives/${V}/people/nVf`, { fullName: 'Karim Valiyev', gender: 'male', relationDegree: 'Ота', notes: 'shaxsiy' });
  await w('tree_persons/nGf', { fullName: 'Vali bobo', gender: 'male', photoUrl: '', photoPath: '', birthDate: null,
    fatherId: null, motherId: null, spouseId: null, ownerUid: V, componentId: 'cmp_V' });
  await w(`relatives/${V}/people/nGf`, { fullName: 'Vali bobo', gender: 'male', relationDegree: 'Бобо' });
  await w(`users/${M}`, { name: 'Malika', phone: `+${M}`, treeComponentId: 'cmp_V', treePersonId: 'selfM', treeBackfillV: 1 });
  await w('tree_persons/selfM', { fullName: 'Malika', gender: 'female', claimedBy: M, ownerUid: M, componentId: 'cmp_V' });
  await w(`relatives/${M}/people/selfM`, { fullName: 'Malika', isSelf: true, relationDegree: 'Мен' });
}

/** B — шу оилада ўз ҳисоби бор (selfB, отаси кўрсатилмаган); V'нинг B учун ёзуви nB (отаси nVf, санаси, расми). */
async function seedB() {
  const w = (p, d) => db.doc(p).set(d);
  await w(`users/${B}`, { name: 'Bobur', phone: `+${B}`, gender: 'male', treeComponentId: 'cmp_V', treePersonId: 'selfB',
    treeBackfillV: 1, phoneVerified: true, phoneVerifiedPhone: B }); // S1 §22а-1а: merge орқали ҳисоб кўчиши — тасдиқланган
  await w('tree_persons/selfB', { fullName: 'Bobur', gender: 'male', photoUrl: '', photoPath: '', birthDate: null,
    fatherId: null, motherId: null, spouseId: null, claimedBy: B, ownerUid: B, componentId: 'cmp_V', createdBy: B });
  await w(`relatives/${B}/people/selfB`, { fullName: 'Bobur', isSelf: true, relationDegree: 'Мен', gender: 'male',
    photoUrl: '', birthDate: null });
  await w('tree_persons/nB', { fullName: 'Bobur', gender: 'male', photoUrl: 'pB', photoPath: 'relatives/V/b.jpg',
    birthDate: day('1985-03-03'), fatherId: 'nVf', motherId: null, spouseId: null, ownerUid: V, componentId: 'cmp_V' });
  await w(`relatives/${V}/people/nB`, { fullName: 'Bobur', gender: 'male', relationDegree: 'Ука', notes: 'V izohi',
    photoUrl: 'pB', photoPath: 'relatives/V/b.jpg', birthDate: day('1985-03-03'), fatherId: 'nVf' });
}

/** N — янги фойдаланувчи (шажараси йўқ, рақами тасдиқланган); V'нинг N учун ёзуви nN (отаси nVf) + улаш таклифи. */
async function seedInviteN() {
  const w = (p, d) => db.doc(p).set(d);
  await w(`users/${N}`, { name: 'Nodir', phone: `+${N}`, gender: 'male', phoneVerified: true, phoneVerifiedPhone: N,
    phoneVerifiedMethod: 'telegram_contact' });
  await w('tree_persons/nN', { fullName: 'Nodir', gender: 'male', photoUrl: '', photoPath: '', birthDate: day('1995-07-07'),
    fatherId: 'nVf', motherId: null, spouseId: null, ownerUid: V, componentId: 'cmp_V' });
  await w(`relatives/${V}/people/nN`, { fullName: 'Nodir', gender: 'male', relationDegree: 'Ука', fatherId: 'nVf',
    birthDate: day('1995-07-07') });
  await w('tree_link_invites/invN', { fromUid: V, fromComponentId: 'cmp_V', fromNodeId: 'nN', fromName: 'Vali Karimov',
    nodeName: 'Nodir', toPhone: N, toUid: N, status: 'pending' });
}

async function main() {
  // ── а: claim / merge «Мен»га ота берса — профил ёзуви ўчирмайди ──
  await check('MIR-a1 claim «Мен» tuguniga ota berdi -> keyingi profil yozuvi (onUserProfileReady) otani o\'chirmaydi', async () => {
    await seed();
    await seedInviteN();
    await pump(() => call('ensureMyTree', {}, N));
    const selfN = (await get(`users/${N}`)).treePersonId;
    assert.ok(selfN);
    const { result: r } = await pump(() => call('respondTreeLinkInvite', { inviteId: 'invN', accept: true }, N));
    // S1 §10.3: таклиф қилинган тугун (nN, отаси nVf) омон қолади — «Мен» унга кўчади, selfN → nN redirect.
    assert.strictEqual(r.personId, 'nN');
    assert.strictEqual((await get(`tree_redirects/${selfN}`)).to, 'nN');
    const X = r.personId;
    assert.strictEqual((await get(`tree_persons/${X}`)).fatherId, 'nVf', 'claim otani berdi');
    const { rounds } = await profileChange(N, { name: 'Nodir Valiyev' });
    const n = await get(`tree_persons/${X}`);
    assert.deepStrictEqual([n.fullName, n.fatherId, n.claimedBy, n.componentId], ['Nodir Valiyev', 'nVf', N, 'cmp_V']);
    // «Мен» ёзуви ҳам тугундаги отани кўрсатади (I4) — кейинги тўлиқ ёзув ҳам ўчирмайди.
    assert.strictEqual((await get(`relatives/${N}/people/${X}`)).fatherId, 'nVf');
    assert.strictEqual((await get(`relatives/${N}/people/${X}`)).isSelf, true);
    assert.strictEqual(await get(`relatives/${N}/people/${selfN}`), undefined);
    assert.ok(rounds <= 2, `trigger aylanishi ${rounds}`);
  });

  await check('MIR-a2 merge «Мен» tuguniga ota berdi -> keyingi profil yozuvi otani o\'chirmaydi', async () => {
    await seed();
    await seedB();
    await pump(() => call('mergeTreePersons', { keepId: 'selfB', mergeId: 'nB' }, M));
    assert.strictEqual((await get('tree_persons/selfB')).fatherId, 'nVf', 'merge otani berdi');
    const { rounds } = await profileChange(B, { name: 'Bobur Aliyev' });
    const k = await get('tree_persons/selfB');
    assert.deepStrictEqual([k.fullName, k.fatherId, k.claimedBy, k.ownerUid], ['Bobur Aliyev', 'nVf', B, B]);
    assert.strictEqual((await get(`relatives/${B}/people/selfB`)).fatherId, 'nVf');
    assert.ok(rounds <= 2, `trigger aylanishi ${rounds}`);
  });

  // ── б: янги илова боғланишидан кейин эски CRM ва эски форма ──
  await check('MIR-b1 yangi ilova bog\'lanishi (server) -> eski updatePersonCrm (faqat CRM) tugunga tegmaydi', async () => {
    await seed();
    await db.doc('tree_persons/nVf').set({ fatherId: 'nGf' }, { merge: true });
    const t0 = await updTime('tree_persons/nVf');
    const { rounds } = await pump(() => oldCrm(V, 'nVf', { relationDegree: 'Ота', side: 'ota', notes: 'yangi izoh' }));
    const f = await get('tree_persons/nVf');
    assert.deepStrictEqual([f.fatherId, f.fullName, f.gender, f.ownerUid], ['nGf', 'Karim Valiyev', 'male', V]);
    assert.strictEqual(await updTime('tree_persons/nVf'), t0, 'tugun yozilmadi (CRM yozuvi)');
    assert.strictEqual((await get(`relatives/${V}/people/nVf`)).notes, 'yangi izoh');
    assert.strictEqual(rounds, 1);
  });

  await check('MIR-b2 yangi ilova bog\'lanishi -> eski ro\'yxat formasi (eski nusxadan) otani o\'chirmaydi; haqiqiy o\'zgarish yoziladi', async () => {
    await seed();
    await db.doc('tree_persons/nVf').set({ fatherId: 'nGf' }, { merge: true });
    const copy = await get(`relatives/${V}/people/nVf`);
    const p = oldForm('nVf', copy);
    assert.deepStrictEqual([p.fullName, p.fatherId], ['Valiyev Karim', null]);
    await pump(async () => {
      await call('saveTreeNode', p, V);
      await oldCrm(V, 'nVf', { ...crmOf(copy), notes: 'forma izohi' });
    });
    let f = await get('tree_persons/nVf');
    assert.deepStrictEqual([f.fatherId, f.fullName, f.ownerUid], ['nGf', 'Karim Valiyev', V]);
    assert.strictEqual((await get(`relatives/${V}/people/nVf`)).notes, 'forma izohi');
    // Ижобий: шу формада сана киритилди — ёзилади, ота сақланади; нусха тугун билан тенг (I4).
    await pump(() => call('saveTreeNode', { ...p, birthDateMs: tashkentMidnight(1960, 2, 2) }, V));
    f = await get('tree_persons/nVf');
    assert.deepStrictEqual([ms(f.birthDate), f.fatherId], [tashkentMidnight(1960, 2, 2), 'nGf']);
    const c = await get(`relatives/${V}/people/nVf`);
    assert.deepStrictEqual([ms(c.birthDate), c.fatherId], [tashkentMidnight(1960, 2, 2), 'nGf']);
  });

  // ── в: мавжуд тугун учун шахсий ёзув ЯРАТИЛСА ──
  await check('MIR-c1 merge -> «Мен» yozuvi boshqa tugunda yaratiladi (ensureMyTree) -> ota null bo\'lmaydi, ega o\'zgarmaydi', async () => {
    await seed();
    await seedB();
    await pump(() => call('mergeTreePersons', { keepId: 'nB', mergeId: 'selfB' }, B));
    assert.strictEqual((await get(`users/${B}`)).treePersonId, 'nB');
    const { rounds } = await pump(() => call('ensureMyTree', {}, B));
    const k = await get('tree_persons/nB');
    assert.deepStrictEqual([k.fatherId, k.claimedBy, k.ownerUid, k.componentId], ['nVf', B, V, 'cmp_V']);
    const me = await get(`relatives/${B}/people/nB`);
    assert.deepStrictEqual([me.isSelf, me.fatherId, me.fullName], [true, 'nVf', 'Bobur']);
    assert.ok(rounds <= 2, `trigger aylanishi ${rounds}`);
  });

  await check('MIR-c2 oila a\'zosi mavjud tugun id\'si bilan shaxsiy yozuv yaratadi -> faqat bo\'sh joy to\'ladi (ism/ota o\'zgarmaydi)', async () => {
    await seed();
    await db.doc('tree_persons/nVf').set({ fatherId: 'nGf' }, { merge: true });
    await pump(() => db.doc(`relatives/${M}/people/nVf`).set({ fullName: 'Karim', gender: 'male', relationDegree: 'Амаки',
      birthDate: day('1958-01-01'), fatherId: null }));
    const f = await get('tree_persons/nVf');
    assert.deepStrictEqual([f.fullName, f.fatherId, ms(f.birthDate), f.ownerUid], ['Karim Valiyev', 'nGf', ms(day('1958-01-01')), V]);
    // Кейинги ТАҲРИР (ёзув бор эди) — ўзгарган майдон ёзилади (эскидек, H1c).
    await pump(() => db.doc(`relatives/${M}/people/nVf`).set({ fullName: 'Karim aka' }, { merge: true }));
    assert.deepStrictEqual([(await get('tree_persons/nVf')).fullName, (await get('tree_persons/nVf')).fatherId], ['Karim aka', 'nGf']);
  });

  // ── г: claimed тугун — эгасининг эски формаси ──
  await check('MIR-d1 claimed tugun: claimer profili -> ega nusxasi yangilanadi (I4), ownerUid o\'zgarmaydi (I3); eganing eski formasi CRM saqlaydi', async () => {
    await seed();
    await seedB();
    await pump(() => call('mergeTreePersons', { keepId: 'nB', mergeId: 'selfB' }, B));
    await pump(() => call('ensureMyTree', {}, B));
    const { rounds } = await profileChange(B, { name: 'Bobur Aliyev', birthDate: '1985-03-10', photoUrl: 'pB2' });
    let k = await get('tree_persons/nB');
    assert.deepStrictEqual([k.fullName, ms(k.birthDate), k.photoUrl, k.claimedBy, k.ownerUid],
      ['Bobur Aliyev', ms(day('1985-03-10')), 'pB2', B, V]);
    let vc = await get(`relatives/${V}/people/nB`);
    assert.deepStrictEqual([vc.fullName, ms(vc.birthDate), vc.photoUrl, vc.relationDegree, vc.notes, vc.fatherId],
      ['Bobur Aliyev', ms(day('1985-03-10')), 'pB2', 'Ука', 'V izohi', 'nVf']);
    assert.ok(rounds <= 2, `trigger aylanishi ${rounds}`);
    // V эски формада фақат изоҳни ўзгартиради (форма нусхадан тўлади) — TREE_CLAIMED_LOCKED ЙЎҚ.
    const p = oldForm('nB', vc);
    await pump(async () => {
      await call('saveTreeNode', p, V);
      await oldCrm(V, 'nB', { ...crmOf(vc), notes: 'yangi izoh' });
    });
    k = await get('tree_persons/nB');
    assert.deepStrictEqual([k.fullName, ms(k.birthDate), k.photoUrl, k.fatherId, k.claimedBy, k.ownerUid],
      ['Bobur Aliyev', ms(day('1985-03-10')), 'pB2', 'nVf', B, V]);
    vc = await get(`relatives/${V}/people/nB`);
    assert.deepStrictEqual([vc.notes, vc.fullName], ['yangi izoh', 'Bobur Aliyev']);
  });

  await check('MIR-d2 claimed tugun, eganing nusxasi ESKIRGAN (deploydan oldingi) -> eski forma o\'tadi, faqat CRM; haqiqiy ism almashtirish - rad', async () => {
    await seed();
    await seedB();
    await db.doc('tree_persons/nB').set({ fullName: 'Bobur Aliyev', birthDate: day('1985-03-10'), photoUrl: 'pB2',
      claimedBy: B }, { merge: true });
    await db.doc(`users/${B}`).set({ name: 'Bobur Aliyev', birthDate: '1985-03-10', photoUrl: 'pB2', treePersonId: 'nB' },
      { merge: true });
    const vc = await get(`relatives/${V}/people/nB`); // eski: 'Bobur', 1985-03-03, pB
    const p = oldForm('nB', vc, { lastName: 'Aliyev' }); // eski forma familiyani majbur qiladi
    await pump(async () => {
      await call('saveTreeNode', p, V);
      await oldCrm(V, 'nB', { ...crmOf(vc), notes: 'izoh 2' });
    });
    const k = await get('tree_persons/nB');
    assert.deepStrictEqual([k.fullName, ms(k.birthDate), k.photoUrl, k.fatherId, k.ownerUid],
      ['Bobur Aliyev', ms(day('1985-03-10')), 'pB2', 'nVf', V]);
    assert.strictEqual((await get(`relatives/${V}/people/nB`)).notes, 'izoh 2');
    // Салбий: ҳақиқатан бошқа исм — S0 қулфи (3 тил).
    const e = await rejects(call('saveTreeNode', { ...p, fullName: 'Boshqa Odam', firstName: 'Odam', lastName: 'Boshqa' }, V));
    assert.strictEqual(e.details && e.details.code, 'TREE_CLAIMED_LOCKED', `${e.code} ${e.message}`);
    assert.strictEqual((await get('tree_persons/nB')).fullName, 'Bobur Aliyev');
  });

  // ── syncSelf diff ──
  await check('MIR-e syncSelf: profil o\'zgarmasa - tugun ham, «Мен» yozuvi ham yozilmaydi; faqat manzil - tugun yozilmaydi', async () => {
    await seed();
    await pump(() => call('ensureMyTree', {}, V));
    const n0 = await updTime('tree_persons/selfV');
    const r0 = await updTime(`relatives/${V}/people/selfV`);
    const { rounds } = await pump(() => call('ensureMyTree', {}, V));
    assert.strictEqual(await updTime('tree_persons/selfV'), n0, 'tugun yozilmadi');
    assert.strictEqual(await updTime(`relatives/${V}/people/selfV`), r0, '«Мен» yozuvi yozilmadi');
    assert.strictEqual(rounds, 0);
    await profileChange(V, { address: 'Urganch' });
    assert.strictEqual(await updTime('tree_persons/selfV'), n0, 'manzil - tugun yozilmadi');
    assert.strictEqual((await get(`relatives/${V}/people/selfV`)).address, 'Urganch');
    await profileChange(V, { name: 'Vali Karimov Jr' });
    const n = await get('tree_persons/selfV');
    assert.deepStrictEqual([n.fullName, n.fatherId, n.ownerUid, n.claimedBy], ['Vali Karimov Jr', 'nVf', V, V]);
  });

  // Салбий: «Мен» ёзувига тугун боғланишлари фақат ўз тугунидан — эгалланган тугунни қайтариб олишда (H2g) олинмайди.
  await check('MIR-e2 o\'z «Мен»ini qaytarib olish (H2g): egallangan tugundagi bog\'lanish «Мен» yozuviga o\'tmaydi', async () => {
    await seed();
    await db.doc('tree_persons/selfV').set({ fullName: 'Xaker', claimedBy: C, ownerUid: C, componentId: 'cmp_C',
      fatherId: 'nHack' }, { merge: true });
    await pump(() => call('ensureMyTree', {}, V));
    const n = await get('tree_persons/selfV');
    assert.deepStrictEqual([n.fullName, n.claimedBy, n.ownerUid, n.componentId], ['Vali Karimov', V, V, 'cmp_V']);
    assert.strictEqual((await get(`relatives/${V}/people/selfV`)).fatherId, 'nVf');
  });

  // ── ҳамма нусхалар синхрон ──
  await check('MIR-f1 saveTreeNode (ega) -> claimer «Мен» yozuvi ham spouseId\'ni oladi (savatcha)', async () => {
    await seed();
    await seedB();
    await pump(() => call('mergeTreePersons', { keepId: 'nB', mergeId: 'selfB' }, B));
    await pump(() => call('ensureMyTree', {}, B));
    await db.doc('tree_persons/nBw').set({ fullName: 'Dilnoza', gender: 'female', ownerUid: V, componentId: 'cmp_V' });
    const vc = await get(`relatives/${V}/people/nB`);
    const { rounds } = await pump(() => call('saveTreeNode', oldForm('nB', vc, { spouseId: 'nBw' }), V));
    assert.strictEqual((await get('tree_persons/nB')).spouseId, 'nBw');
    assert.strictEqual((await get(`relatives/${B}/people/nB`)).spouseId, 'nBw', 'claimer «Мен»');
    assert.strictEqual((await get(`relatives/${V}/people/nB`)).spouseId, 'nBw', 'ega nusxasi');
    assert.ok(rounds <= 2, `trigger aylanishi ${rounds}`);
  });

  await check('MIR-f2 trigger: oila a\'zosining yozuvi tugunni o\'zgartirsa - eganing nusxasi ham (I4), sikl yo\'q', async () => {
    await seed();
    await pump(() => db.doc(`relatives/${M}/people/nVf`).set({ fullName: 'Karim Valiyev', gender: 'male' }));
    const { rounds } = await pump(() => db.doc(`relatives/${M}/people/nVf`).set({ fatherId: 'nGf' }, { merge: true }));
    assert.strictEqual((await get('tree_persons/nVf')).fatherId, 'nGf');
    const vc = await get(`relatives/${V}/people/nVf`);
    assert.deepStrictEqual([vc.fatherId, vc.notes], ['nGf', 'shaxsiy']);
    assert.ok(rounds <= 2, `trigger aylanishi ${rounds}`);
  });

  // ── saveTreeNode 3 томонлама ──
  const seedPhoto = async () => {
    await db.doc('tree_persons/nVf').set({ birthDate: day('1960-02-02'), photoUrl: 'pF', photoPath: 'relatives/V/f.jpg' },
      { merge: true });
    await db.doc(`relatives/${V}/people/nVf`).set({ birthDate: day('1960-02-02'), photoUrl: 'pF',
      photoPath: 'relatives/V/f.jpg' }, { merge: true });
  };
  await check('MIR-g1 eski forma hech narsa o\'zgartirmasa (ism tartibi, mahalliy sana, photoPath bo\'sh) - tugun va tarix yozilmaydi', async () => {
    await seed();
    await seedPhoto();
    const t0 = await updTime('tree_persons/nVf');
    const p = oldForm('nVf', await get(`relatives/${V}/people/nVf`), { photoPath: '' });
    const r = await call('saveTreeNode', p, V);
    assert.strictEqual(r.ok, true);
    assert.strictEqual(await updTime('tree_persons/nVf'), t0, 'tugun yozilmadi');
    assert.strictEqual((await historyOf('edit')).length, 0, 'tarix yo\'q');
    assert.strictEqual((await get('tree_persons/nVf')).photoPath, 'relatives/V/f.jpg');
  });

  // Бир кун икки хил сақланади (сервер UTC ярим тун, эски илова — маҳаллий ярим тун); ±24 соат эмас: Тошкентда эртаси кун
  // (маҳаллий ярим тун) UTC ярим тундан атиги 19 соат кейин — ±24 соатда бу тузатиш йўқоларди.
  await check('MIR-g2 sana chegarasi (12 soat): 11:59 - o\'zgarish emas; 12:00 va ertasi kun (Toshkent) - yoziladi; oldingi kun - yoziladi', async () => {
    await seed();
    await seedPhoto();
    const base = Date.UTC(1960, 1, 2);
    const p = oldForm('nVf', await get(`relatives/${V}/people/nVf`));
    const cases = [
      [base + 12 * H - 60 * 1000, base], [base - 12 * H + 60 * 1000, base], [base + 12 * H, base + 12 * H],
      [tashkentMidnight(1960, 2, 3), tashkentMidnight(1960, 2, 3)], [tashkentMidnight(1960, 2, 1), tashkentMidnight(1960, 2, 1)],
    ];
    for (const [sent, want] of cases) {
      await seedPhoto();
      await call('saveTreeNode', { ...p, birthDateMs: sent }, V);
      assert.strictEqual(ms((await get('tree_persons/nVf')).birthDate), want, `yuborildi ${new Date(sent).toISOString()}`);
    }
  });

  await check('MIR-g3 ism haqiqatan o\'zgardi -> fullName + qismlar; tarix before - faqat o\'zgargan maydonlar', async () => {
    await seed();
    await seedPhoto();
    const p = oldForm('nVf', await get(`relatives/${V}/people/nVf`), { firstName: 'Karimjon' });
    assert.strictEqual(p.fullName, 'Valiyev Karimjon');
    await call('saveTreeNode', p, V);
    const f = await get('tree_persons/nVf');
    assert.deepStrictEqual([f.fullName, f.firstName, f.lastName, ms(f.birthDate), f.photoUrl],
      ['Valiyev Karimjon', 'Karimjon', 'Valiyev', ms(day('1960-02-02')), 'pF']);
    const [h] = await historyOf('edit');
    assert.deepStrictEqual(Object.keys(h.data().data.before).sort(), ['firstName', 'fullName', 'lastName', 'patronymic']);
    assert.strictEqual(h.data().data.before.fullName, 'Karim Valiyev');
    // Undo — фақат исм қайтади.
    await call('undoTreeOperation', { historyId: h.id }, V);
    const u = await get('tree_persons/nVf');
    assert.deepStrictEqual([u.fullName, ms(u.birthDate), u.photoUrl], ['Karim Valiyev', ms(day('1960-02-02')), 'pF']);
  });

  await check('MIR-g4 rasm o\'zgardi -> photoUrl + photoPath; rasm o\'zgarmasa bo\'sh photoPath yozilmaydi', async () => {
    await seed();
    await seedPhoto();
    const p = oldForm('nVf', await get(`relatives/${V}/people/nVf`));
    await call('saveTreeNode', { ...p, photoUrl: 'pF2', photoPath: 'relatives/V/f2.jpg' }, V);
    let f = await get('tree_persons/nVf');
    assert.deepStrictEqual([f.photoUrl, f.photoPath], ['pF2', 'relatives/V/f2.jpg']);
    const c = await get(`relatives/${V}/people/nVf`);
    assert.deepStrictEqual([c.photoUrl, c.photoPath], ['pF2', 'relatives/V/f2.jpg']);
    await call('saveTreeNode', { ...oldForm('nVf', c), photoPath: '', fatherId: 'nGf' }, V);
    f = await get('tree_persons/nVf');
    assert.deepStrictEqual([f.photoUrl, f.photoPath, f.fatherId], ['pF2', 'relatives/V/f2.jpg', 'nGf']);
  });

  await check('MIR-g5 placeholder (ism yo\'q) tuguniga ism yozilsa - isPlaceholder:false', async () => {
    await seed();
    await db.doc('tree_persons/nPh').set({ fullName: '', gender: 'female', isPlaceholder: true, photoUrl: '', photoPath: '',
      birthDate: null, fatherId: null, motherId: null, spouseId: null, componentId: 'cmp_V' });
    await call('saveTreeNode', { nodeId: 'nPh', fullName: 'Zuhra Karimova', gender: 'female' }, M);
    const n = await get('tree_persons/nPh');
    assert.deepStrictEqual([n.fullName, n.isPlaceholder, n.gender], ['Zuhra Karimova', false, 'female']);
  });

  await check('MIR-h saveTreeNode yaratish: tugun darhol (shaxsiy yozuv bilan), trigger - no-op', async () => {
    await seed();
    const prev = await peopleState();
    const r = await call('saveTreeNode', { fullName: 'Yangi Qarindosh', gender: 'female', fatherId: 'nVf' }, V);
    const n = await get(`tree_persons/${r.nodeId}`);
    assert.ok(n, 'tugun darhol bor');
    assert.deepStrictEqual([n.fullName, n.gender, n.fatherId, n.ownerUid, n.componentId], ['Yangi Qarindosh', 'female', 'nVf', V, 'cmp_V']);
    const rel = await get(`relatives/${V}/people/${r.nodeId}`);
    assert.deepStrictEqual([rel.fullName, rel.fatherId], ['Yangi Qarindosh', 'nVf']);
    const t0 = await updTime(`tree_persons/${r.nodeId}`);
    const rounds = await drain(prev);
    assert.strictEqual(rounds, 1);
    assert.strictEqual(await updTime(`tree_persons/${r.nodeId}`), t0, 'trigger tugunni qayta yozmadi');
    assert.strictEqual((await historyOf('create')).length, 1);
  });

  await clearEmulator();
  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
