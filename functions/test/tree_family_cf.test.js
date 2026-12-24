/**
 * Шажара: қўшиш, таҳрир, никоҳ, вафот + тарих v2 ва Undo v2 (S1 §8, §9, §11, §16 T-ADD/T-UPD/T-MAR/T-DEC; эга 2026-12-24
 * «розиман», «ҳа, албатта бошла») — ҲАҚИҚИЙ index.js экспорти `.run()` орқали, Firestore Emulator устида.
 *
 *   firebase emulators:exec --only firestore --project demo-family-s1-view --config <scratch>/firebase.json
 *     "node <abs>/functions/test/tree_family_cf.test.js"
 *
 * Триггерлар Firestore'дагидек эмуляция қилинади ([drain]): шахсий ёзув ўзгарса — `onRelativePersonWrite` ва
 * `onRelativeBirthdayIndex` ҲАҚИҚИЙ (before, after) билан, каскад тинчигунча.
 *
 * Қулф:
 *   A*  addTreeRelative: ҳар чип (ота, она + эр-хотин, ака/ука/опа/сингил + ёш факти, ўғил/қиз + иккинчи ота-она, турмуш
 *       ўртоғи + ажрашган/марҳум), «Бошқалар» (бошқа anchor), placeholder яратиш ва тўлдириш (ҳамма ака-укаларга),
 *       existingNodeId боғлаш (цикл, ака-ука ота-онаси зид/бўш, placeholder бирлаштириш), TREE_RELATION_TAKEN,
 *       TREE_SPOUSE_EXISTS, TREE_ANCHOR_GENDER_REQUIRED, TREE_GENDER_ROLE_CONFLICT, TREE_CYCLE, TREE_NAME_REQUIRED,
 *       TREE_ALREADY_IN_TREE, TREE_SIBLING_PARENTS_CONFLICT, TREE_NOT_MEMBER; телефон фақат шахсий ёзувда; S0 қулфи; бир
 *       opId — бир тугун; икки параллел «ота» — биттаси; тарих v2 (changes матнсиз) ва Undo v2 (конфликт билан)
 *   U*  updateTreePerson: қисман таҳрир, S0 қулфи, TREE_GENDER_ROLE_CONFLICT, TREE_STALE, placeholder исм олади, нусхалар,
 *       тарих type:'edit' + legacy data, Undo
 *   M*  setTreeMarriage: ажрашиш (болалар ва компонент сақланади, «Мен» spouseId), remove, marry, бевалик, эски saveTreeNode
 *       spouseId (pastMarriages ёзилмайди, тарихга тушади), Undo
 *   D*  setTreePersonDeceased: исталган аъзо (аккаунтли ҳам, ўзини ҳам), нусхалар, туғилган кун индекси ва ўз индекси ўчади
 *       ва тикланади, таклифлар бекор, янгиси рад (TREE_NODE_DECEASED), аккаунт эгасига хабар, Undo
 *   D5-6 ўчириш (§9.4): тарих v2 delete (бир марта, телефонсиз, undoable:false), pending таклиф бекор, бошқалар боғланган
 *       тугун қолади (TREE_KEEP_SHARED_ON_DELETE)
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:19520';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-family-s1-view';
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
    results.push(false); console.log(`FAIL - ${name} :: ${e && e.stack ? e.stack.split('\n').slice(0, 5).join(' | ') : e}`);
  }
};
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
let logs = [];
async function run(fn) {
  const orig = { log: console.log, warn: console.warn, error: console.error };
  const grab = (...a) => { logs.push(a.map((x) => (typeof x === 'string' ? x : JSON.stringify(x))).join(' ')); };
  console.log = grab; console.warn = grab; console.error = grab;
  try { return await fn(); } finally { Object.assign(console, orig); }
}

const V = '998904440001'; // оила боши (cmp_V)
const M = '998904440002'; // шу оила аъзоси (синглиси, ўз ҳисоби бор)
const X = '998904440009'; // бошқа оила (cmp_X)
const R = '998904440011'; // AVA'да бор, шажарада йўқ (бошқа оила)
const R9 = '904440012'; // эски 9 хонали users ҳужжати
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });
const day = (s) => TS.fromDate(new Date(`${s}T00:00:00Z`));
const get = async (p) => { const s = await db.doc(p).get(); return s.exists ? s.data() : undefined; };
const ms = (t) => (t && typeof t.toMillis === 'function' ? t.toMillis() : t);
const snapOf = (d, id) => ({ exists: d != null, id, data: () => d });
let opSeq = 0;
const op = () => `op_test_${Date.now().toString(36)}_${(opSeq += 1)}`;
async function expectCode(promise, code) {
  let err = null;
  try { await promise; } catch (e) { err = e; }
  assert.ok(err, `${code} kutilgan edi, xato yo'q`);
  assert.strictEqual((err.details && err.details.code) || err.message, code, `kod: ${err.message}`);
  if (err.details && err.details.messages) {
    for (const l of ['uz_Cyrl', 'uz_Latn', 'ru']) assert.ok(String(err.details.messages[l] || '').length > 3, `${code} ${l} matni yo'q`);
  }
  return err;
}

// ── Триггер эмуляцияси ──
const MAX_ROUNDS = 6;
async function peopleState() {
  const snap = await db.collectionGroup('people').get();
  const m = new Map();
  for (const d of snap.docs) {
    if (!/^relatives\/[^/]+\/people\/[^/]+$/.test(d.ref.path)) continue;
    m.set(d.ref.path, { data: d.data(), ut: d.updateTime.toMillis() * 1e6 + (d.updateTime.nanoseconds % 1e6) });
  }
  return m;
}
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
      const change = { before: snapOf(o ? o.data : null, pid), after: snapOf(v ? v.data : null, pid) };
      await run(() => fns.onRelativePersonWrite.run(change, { params: { uid, pid } }));
      await run(() => fns.onRelativeBirthdayIndex.run(change, { params: { ownerId: uid, personId: pid } }));
    }
    before = cur;
  }
}
async function pump(action) {
  const prev = await peopleState();
  const result = await action();
  await drain(prev);
  return result;
}
const call = (name, data, p) => pump(() => run(() => fns[name].run(data, ctxOf(p))));
const add = (p, data) => call('addTreeRelative', { opId: op(), ...data }, p);
const upd = (p, data) => call('updateTreePerson', { opId: op(), ...data }, p);
const marry = (p, data) => call('setTreeMarriage', { opId: op(), ...data }, p);
const dec = (p, data) => call('setTreePersonDeceased', { opId: op(), ...data }, p);
const undo = (p, historyId) => call('undoTreeOperation', { historyId }, p);
const view = (p) => run(() => fns.getFamilyView.run({}, ctxOf(p)));
const codeIn = async (p, id) => { const r = await view(p); const x = r.rows.find((y) => y.id === id); return x ? x.code : undefined; };
const hist = async (id) => get(`tree_history/${id}`);
const node = (id) => get(`tree_persons/${id}`);
const rec = (uid, id) => get(`relatives/${uid}/people/${id}`);

async function seed() {
  await clearEmulator();
  logs = [];
  const w = (p, d) => db.doc(p).set(d);
  const n = (id, d) => w(`tree_persons/${id}`, { fullName: '', photoUrl: '', photoPath: '', gender: '', birthDate: null, fatherId: null,
    motherId: null, spouseId: null, componentId: 'cmp_V', updatedAt: FV.serverTimestamp(), ...d });
  // S1 Q7 (эга 12-24 «ҳа»): таклиф юборувчи рақами тасдиқланган (D3 — TREE_NODE_DECEASED ҳақида).
  await w(`users/${V}`, { name: 'Vali Karimov', phone: `+${V}`, gender: 'male', birthDate: '1990-05-05', appLang: 'uz_Cyrl',
    treeComponentId: 'cmp_V', treePersonId: 'selfV', treeBackfillV: 1, phoneVerified: true, phoneVerifiedPhone: V });
  await n('selfV', { fullName: 'Vali Karimov', gender: 'male', birthDate: day('1990-05-05'), claimedBy: V, ownerUid: V, createdBy: V });
  await w(`relatives/${V}/people/selfV`, { fullName: 'Vali Karimov', isSelf: true, relationDegree: 'Мен', phone: `+${V}`,
    gender: 'male', birthDate: day('1990-05-05') });
  await w(`users/${M}`, { name: 'Malika Karimova', phone: `+${M}`, gender: 'female', birthDate: '1993-01-01', appLang: 'uz_Latn',
    treeComponentId: 'cmp_V', treePersonId: 'selfM', treeBackfillV: 1 });
  await n('selfM', { fullName: 'Malika Karimova', gender: 'female', birthDate: day('1993-01-01'), claimedBy: M, ownerUid: M, createdBy: M });
  await w(`relatives/${M}/people/selfM`, { fullName: 'Malika Karimova', isSelf: true, relationDegree: 'Мен', phone: `+${M}`,
    gender: 'female', birthDate: day('1993-01-01') });
  await n('nX0', { fullName: 'Jinssiz', ownerUid: V }); // жинси кўрсатилмаган
  await w(`relatives/${V}/people/nX0`, { fullName: 'Jinssiz', relationDegree: '' });
  await w(`users/${X}`, { name: 'Xorij', phone: `+${X}`, treeComponentId: 'cmp_X', treePersonId: 'selfX', treeBackfillV: 1 });
  await w('tree_persons/selfX', { fullName: 'Xorij', claimedBy: X, ownerUid: X, componentId: 'cmp_X', updatedAt: FV.serverTimestamp() });
  await w(`users/${R}`, { name: 'Rustam', phone: `+${R}`, treeComponentId: `cmp_${R}`, treePersonId: 'selfR' });
  await w(`users/${R9}`, { name: 'Eski Hisob' });
}

async function main() {
  // ════════════════════ T-ADD ════════════════════
  await seed();
  let F = ''; let Mo = ''; let B = ''; let U1 = ''; let phM = ''; let phF = ''; let W = ''; let S = '';

  await check('A1 «ота» (янги): anchor=«Мен», тугун + шахсий ёзув (relationDegree), «Мен» нусхаси, тарих v2 (матнсиз), tree_ops', async () => {
    const opId = op();
    const r = await call('addTreeRelative', { opId, relation: 'father', fullName: 'Karim Valiyev', birthYear: 1960 }, V);
    F = r.nodeId;
    assert.ok(r.ok && F && r.historyId);
    assert.deepStrictEqual(r.placeholderIds, []);
    assert.ok(r.touchedIds.includes(F) && r.touchedIds.includes('selfV'));
    const f = await node(F);
    assert.deepStrictEqual([f.fullName, f.gender, f.birthYear, f.ownerUid, f.componentId, f.createdBy, f.isPlaceholder],
      ['Karim Valiyev', 'male', 1960, V, 'cmp_V', V, undefined]);
    assert.ok(!('phone' in f));
    assert.ok(f.updatedAt && f.createdAt);
    assert.strictEqual((await node('selfV')).fatherId, F);
    const pr = await rec(V, F);
    assert.deepStrictEqual([pr.fullName, pr.gender, pr.relationDegree, pr.birthYear, pr.fatherId || null], ['Karim Valiyev', 'male', 'Ота', 1960, null]);
    assert.strictEqual((await rec(V, 'selfV')).fatherId, F, '«Мен» нусхаси (I4)');
    const h = await hist(r.historyId);
    assert.deepStrictEqual([h.type, h.v, h.kind, h.undoable, h.undone, h.actorUid, h.actorNodeId, h.opId, h.componentId],
      ['add', 2, 'add_relative', true, false, V, 'selfV', opId, 'cmp_V']);
    assert.deepStrictEqual(h.relation, { anchorId: 'selfV', code: 'father' });
    assert.ok(h.changes.some((c) => c.nodeId === 'selfV' && c.field === 'fatherId' && c.before === null && c.after === F));
    assert.ok(h.changes.some((c) => c.nodeId === F && c.field === 'gender' && c.after === 'male'));
    const nameCh = h.changes.find((c) => c.nodeId === F && c.field === 'fullName');
    assert.ok(nameCh && !('before' in nameCh) && !('after' in nameCh), 'matn changes ichida');
    assert.ok(!JSON.stringify(h.changes).includes('Karim'), 'ism changes ichida');
    assert.ok(typeof h.summary === 'string' && h.summary.length > 3);
    const t = await get(`tree_ops/${V}_${opId}`);
    assert.deepStrictEqual([t.kind, t.historyId, t.result.nodeId], ['add_relative', r.historyId, F]);
    assert.strictEqual(await codeIn(V, F), 'father');
  });

  await check('A2 «она» + marryOtherParent: эр-хотин деб белгиланади (иккала томон), отанинг нусхаси ҳам', async () => {
    const r = await add(V, { relation: 'mother', fullName: 'Zuhra Karimova', marryOtherParent: true });
    Mo = r.nodeId;
    assert.strictEqual(r.marriedOtherParent, true);
    const [mo, f, me] = await Promise.all([node(Mo), node(F), node('selfV')]);
    assert.deepStrictEqual([mo.gender, mo.spouseId, f.spouseId, me.motherId], ['female', F, Mo, Mo]);
    assert.strictEqual((await rec(V, F)).spouseId, Mo);
    assert.strictEqual(await codeIn(V, Mo), 'mother');
  });

  await check('A3 бир opId — бир тугун (идемпотент: сақланган натижа)', async () => {
    const opId = op();
    const r1 = await call('addTreeRelative', { opId, relation: 'younger_sister', fullName: 'Kenja Singil' }, V);
    const r2 = await call('addTreeRelative', { opId, relation: 'younger_sister', fullName: 'Kenja Singil' }, V);
    assert.strictEqual(r2.nodeId, r1.nodeId);
    assert.strictEqual(r2.historyId, r1.historyId);
    const same = (await db.collection('tree_persons').where('fullName', '==', 'Kenja Singil').get()).size;
    assert.strictEqual(same, 1);
    assert.strictEqual((await db.collection('tree_history').where('opId', '==', opId).get()).size, 1);
    const s = await node(r1.nodeId);
    assert.deepStrictEqual([s.fatherId, s.motherId, s.youngerThanIds, s.gender], [F, Mo, ['selfV'], 'female']);
    assert.strictEqual(await codeIn(V, r1.nodeId), 'younger_sister');
    // Фақат янги тугун (ва ёзувчининг шахсий ёзуви) — type 'create' (S0 Undo мос).
    const h = await hist(r1.historyId);
    assert.deepStrictEqual([h.type, h.data], ['create', { nodeId: r1.nodeId, ownerUid: V }]);
  });

  await check('A4 «ака» (ота-она бор): placeholder йўқ, olderThanIds=[anchor], код elder_brother', async () => {
    const r = await add(V, { relation: 'elder_brother', fullName: 'Bobur Karimov' });
    B = r.nodeId;
    const b = await node(B);
    assert.deepStrictEqual([b.fatherId, b.motherId, b.olderThanIds, b.gender, r.placeholderIds.length], [F, Mo, ['selfV'], 'male', 0]);
    assert.strictEqual(await codeIn(V, B), 'elder_brother');
  });

  await check('A5 «Бошқалар» (anchor=ота) + «ака»: ота-онаси йўқ → 2 placeholder (ota+P), амаки коди', async () => {
    const r = await add(V, { relation: 'elder_brother', anchorId: F, fullName: 'Amaki Valiyev' });
    U1 = r.nodeId;
    assert.strictEqual(r.placeholderIds.length, 2);
    const [f, u] = await Promise.all([node(F), node(U1)]);
    assert.ok(f.fatherId && f.motherId);
    assert.deepStrictEqual([u.fatherId, u.motherId, u.olderThanIds], [f.fatherId, f.motherId, [F]]);
    phM = f.fatherId; phF = f.motherId;
    const [pm, pf] = await Promise.all([node(phM), node(phF)]);
    assert.deepStrictEqual([pm.fullName, pm.gender, pm.isPlaceholder, pm.ownerUid, pm.componentId], ['', 'male', true, undefined, 'cmp_V']);
    assert.deepStrictEqual([pf.gender, pf.isPlaceholder], ['female', true]);
    assert.strictEqual(await rec(V, phM), undefined, 'placeholder — shaxsiy yozuvsiz');
    assert.strictEqual((await rec(V, U1)).relationDegree, '', 'anchor «Мен» emas');
    const v = await view(V);
    const row = (id) => v.rows.find((x) => x.id === id);
    assert.deepStrictEqual([row(U1).code, row(U1).side, row(U1).group], ['paternal_uncle', 'father', 'amaki']);
    assert.deepStrictEqual([row(phM).code, row(phM).hidden], ['grandfather', true]);
  });

  await check('A6 placeholder тўлдирилади (id ўзгармайди) — ҳамма ака-укаларга етади; шахсий ёзув яратилади', async () => {
    const r = await add(V, { relation: 'father', anchorId: F, fullName: 'Vali Bobo', isDeceased: true, deathYear: 1995 });
    assert.strictEqual(r.nodeId, phM);
    const g = await node(phM);
    assert.deepStrictEqual([g.fullName, g.isPlaceholder, g.ownerUid, g.isDeceased, g.deathYear], ['Vali Bobo', false, V, true, 1995]);
    assert.strictEqual((await node(U1)).fatherId, phM, 'amaki ham shu otaga');
    const pr = await rec(V, phM);
    assert.deepStrictEqual([pr.fullName, pr.isDeceased, pr.deathYear], ['Vali Bobo', true, 1995]);
    const v = await view(V);
    const row = v.rows.find((x) => x.id === phM);
    assert.deepStrictEqual([row.code, row.hidden, row.isDeceased], ['grandfather', undefined, true]);
  });

  await check('A7 «ота» банд (ҳақиқий одам) — TREE_RELATION_TAKEN {existingId}', async () => {
    const e = await expectCode(add(V, { relation: 'father', fullName: 'Boshqa Ota' }), 'TREE_RELATION_TAKEN');
    assert.strictEqual(e.details.existingId, F);
  });

  await check('A8 турмуш ўртоғи (жинс — тескари) ва ўғил (otherParentId) — type create; қиз otherParentId берилмаса (Q4 — клиент)', async () => {
    const r = await add(V, { relation: 'spouse', fullName: 'Nilufar' });
    W = r.nodeId;
    const [w, me] = await Promise.all([node(W), node('selfV')]);
    assert.deepStrictEqual([w.gender, w.spouseId, me.spouseId], ['female', 'selfV', W]);
    assert.strictEqual((await rec(V, 'selfV')).spouseId, W, '«Мен».spouseId (саватча)');
    assert.strictEqual(await codeIn(V, W), 'wife');
    const s = await add(V, { relation: 'son', fullName: 'Sardor', otherParentId: W, birthDateMs: Date.UTC(2015, 0, 1) });
    S = s.nodeId;
    const sn = await node(S);
    assert.deepStrictEqual([sn.fatherId, sn.motherId, sn.gender], ['selfV', W, 'male']);
    assert.strictEqual((await hist(s.historyId)).type, 'create');
    const d = await add(V, { relation: 'daughter', fullName: 'Qizcha' });
    assert.deepStrictEqual([(await node(d.nodeId)).fatherId, (await node(d.nodeId)).motherId], ['selfV', null]);
  });

  await check('A9 ўғил: иккинчи ота-она жинси бир хил — TREE_GENDER_ROLE_CONFLICT; anchor жинси номаълум — ANCHOR_GENDER_REQUIRED', async () => {
    await expectCode(add(V, { relation: 'son', fullName: 'Bola', otherParentId: B }), 'TREE_GENDER_ROLE_CONFLICT');
    await expectCode(add(V, { relation: 'daughter', fullName: 'Bola', anchorId: 'nX0' }), 'TREE_ANCHOR_GENDER_REQUIRED');
  });

  await check('A10 тирик турмуш ўртоғи бор — TREE_SPOUSE_EXISTS; endPrevious:divorced — эски никоҳ иккала томонда ёпилади', async () => {
    const a1 = (await add(V, { relation: 'spouse', anchorId: U1, fullName: 'Kelinoyi' })).nodeId;
    await expectCode(add(V, { relation: 'spouse', anchorId: U1, fullName: 'Ikkinchi' }), 'TREE_SPOUSE_EXISTS');
    const a2 = (await add(V, { relation: 'spouse', anchorId: U1, fullName: 'Ikkinchi', endPrevious: 'divorced' })).nodeId;
    const [u, o, n2] = await Promise.all([node(U1), node(a1), node(a2)]);
    assert.deepStrictEqual([u.spouseId, n2.spouseId, o.spouseId], [a2, U1, null]);
    assert.deepStrictEqual(u.pastMarriages.map((e) => [e.spouseId, e.status]), [[a1, 'divorced']]);
    assert.deepStrictEqual(o.pastMarriages.map((e) => [e.spouseId, e.status]), [[U1, 'divorced']]);
  });

  await check('A11 TREE_NAME_REQUIRED: исм ҳам телефон ҳам йўқ, 1 ҳарф, 101 ҳарф', async () => {
    await expectCode(add(V, { relation: 'younger_brother' }), 'TREE_NAME_REQUIRED');
    await expectCode(add(V, { relation: 'younger_brother', fullName: 'A' }), 'TREE_NAME_REQUIRED');
    await expectCode(add(V, { relation: 'younger_brother', fullName: 'A'.repeat(101) }), 'TREE_NAME_REQUIRED');
    const ok = await add(V, { relation: 'younger_brother', fullName: 'Ab' });
    assert.ok(ok.nodeId, 'chegara: 2 harf');
  });

  await check('A12 телефон: шажарадаги одам — TREE_ALREADY_IN_TREE {nodeId}; AVA\'да бор — onAva; йўқ — исмсиз тугун; телефон фақат шахсий ёзувда', async () => {
    const e = await expectCode(add(V, { relation: 'younger_brother', phone: `+${M}` }), 'TREE_ALREADY_IN_TREE');
    assert.strictEqual(e.details.nodeId, 'selfM');
    const e2 = await expectCode(add(V, { relation: 'younger_brother', phone: V }), 'TREE_ALREADY_IN_TREE');
    assert.strictEqual(e2.details.nodeId, 'selfV');
    const r = await add(V, { relation: 'younger_brother', phone: R });
    assert.deepStrictEqual([r.onAva, r.inviteSuggested], [true, true]);
    const n = await node(r.nodeId);
    assert.deepStrictEqual([n.fullName, n.isPlaceholder, n.gender], ['', false, 'male']);
    assert.ok(!JSON.stringify(n).includes(R.slice(3)), 'telefon tugunda');
    assert.strictEqual((await rec(V, r.nodeId)).phone, `+${R}`);
    const r9 = await add(V, { relation: 'younger_brother', phone: `998${R9}`, fullName: 'Eski' });
    assert.strictEqual(r9.onAva, true, '9 xonali users');
    const r0 = await add(V, { relation: 'younger_brother', phone: '998904449999', fullName: 'Yoq' });
    assert.deepStrictEqual([r0.onAva, r0.inviteSuggested], [false, true]);
    assert.strictEqual((await get('tree_link_invites/x')), undefined);
    assert.strictEqual((await db.collection('tree_link_invites').get()).size, 0, 'taklif avtomatik yuborilmaydi');
  });

  await check('A13 бегона anchor — TREE_NOT_MEMBER; noto\'g\'ri relation — TREE_INVALID_REQUEST', async () => {
    await expectCode(add(V, { relation: 'father', anchorId: 'selfX', fullName: 'Begona' }), 'TREE_NOT_MEMBER');
    await expectCode(add(X, { relation: 'son', anchorId: 'selfV', fullName: 'Begona' }), 'TREE_NOT_MEMBER');
    await expectCode(add(V, { relation: 'uncle', fullName: 'Amaki' }), 'TREE_INVALID_REQUEST');
    await expectCode(call('addTreeRelative', { relation: 'son', fullName: 'Opsiz' }, V), 'TREE_INVALID_REQUEST');
  });

  await check('A14 S0 қулфи: claimed тугунга (синглиси) боғланиш ёзилади, исми ўзгармайди; унинг «Мен» нусхаси ҳам', async () => {
    const r = await add(V, { relation: 'spouse', anchorId: 'selfM', fullName: 'Pochcha' });
    const m = await node('selfM');
    assert.deepStrictEqual([m.spouseId, m.fullName, m.claimedBy], [r.nodeId, 'Malika Karimova', M]);
    assert.strictEqual((await rec(M, 'selfM')).spouseId, r.nodeId, 'claimer «Мен» nusxasi (I4)');
  });

  await check('A15 existingNodeId: «ота» боғлаш (type relation); цикл — TREE_CYCLE; ака-ука ота-онаси зид / бўш', async () => {
    await db.doc('tree_persons/nY').set({ fullName: 'Yetim', gender: 'male', componentId: 'cmp_V', ownerUid: V, updatedAt: FV.serverTimestamp() });
    await db.doc('tree_persons/nZf').set({ fullName: 'Boshqa Ota', gender: 'male', componentId: 'cmp_V', ownerUid: V, updatedAt: FV.serverTimestamp() });
    await db.doc('tree_persons/nZ').set({ fullName: 'Begona Aka', gender: 'male', fatherId: 'nZf', componentId: 'cmp_V', ownerUid: V,
      updatedAt: FV.serverTimestamp() });
    const r = await add(V, { relation: 'father', anchorId: 'nY', existingNodeId: 'nZf' });
    assert.strictEqual(r.nodeId, 'nZf');
    assert.strictEqual((await node('nY')).fatherId, 'nZf');
    const h = await hist(r.historyId);
    assert.deepStrictEqual([h.type, h.kind], ['relation', 'set_relation']);
    await expectCode(add(V, { relation: 'father', anchorId: F, existingNodeId: 'selfV' }), 'TREE_CYCLE');
    await expectCode(add(V, { relation: 'son', anchorId: 'selfV', existingNodeId: F }), 'TREE_CYCLE');
    await expectCode(add(V, { relation: 'younger_brother', anchorId: 'selfV', existingNodeId: 'nZ' }), 'TREE_SIBLING_PARENTS_CONFLICT');
    await db.doc('tree_persons/nE').set({ fullName: 'Eski Uka', gender: 'male', componentId: 'cmp_V', ownerUid: V, updatedAt: FV.serverTimestamp() });
    await add(V, { relation: 'younger_brother', anchorId: 'selfV', existingNodeId: 'nE' });
    const e = await node('nE');
    assert.deepStrictEqual([e.fatherId, e.motherId, e.youngerThanIds], [F, Mo, ['selfV']]);
  });

  await check('A16 existingNodeId + placeholder слот: placeholder ўша одамга бирлаштирилади (redirect, ҳамма болалари)', async () => {
    await db.doc('tree_persons/nGm').set({ fullName: 'Buvi Haqiqiy', gender: 'female', componentId: 'cmp_V', ownerUid: V, updatedAt: FV.serverTimestamp() });
    const r = await add(V, { relation: 'mother', anchorId: U1, existingNodeId: 'nGm' });
    assert.strictEqual(r.nodeId, 'nGm');
    const [f, u] = await Promise.all([node(F), node(U1)]);
    assert.deepStrictEqual([f.motherId, u.motherId], ['nGm', 'nGm']);
    assert.strictEqual(await node(phF), undefined, 'placeholder o\'chdi');
    assert.strictEqual((await get(`tree_redirects/${phF}`)).to, 'nGm');
    assert.strictEqual(await codeIn(V, 'nGm'), 'grandmother');
  });

  await check('A17 икки параллел «ота» (ҳар хил opId) — биттаси ютади, иккинчиси TREE_RELATION_TAKEN', async () => {
    await db.doc('tree_persons/nP').set({ fullName: 'Parallel', gender: 'male', componentId: 'cmp_V', ownerUid: V, updatedAt: FV.serverTimestamp() });
    const settle = (p) => p.then((x) => ({ ok: true, x }), (e) => ({ ok: false, e }));
    // Битта run() (иккита параллел run() console'ни алмаштириб, қайтармай қўярди — натижа сатрлари йўқоларди).
    const [a, b] = await run(() => Promise.all([
      settle(fns.addTreeRelative.run({ opId: op(), relation: 'father', anchorId: 'nP', fullName: 'Ota Bir' }, ctxOf(V))),
      settle(fns.addTreeRelative.run({ opId: op(), relation: 'father', anchorId: 'nP', fullName: 'Ota Ikki' }, ctxOf(V))),
    ]));
    assert.strictEqual([a, b].filter((x) => x.ok).length, 1, JSON.stringify([a.ok, b.ok, (a.e || b.e || {}).message]));
    const lost = a.ok ? b : a;
    assert.strictEqual(lost.e.details.code, 'TREE_RELATION_TAKEN');
    const dads = (await db.collection('tree_persons').where('fullName', 'in', ['Ota Bir', 'Ota Ikki']).get()).size;
    assert.strictEqual(dads, 1);
  });

  await check('A18 Undo v2: қўшиш қайтарилади (тугунлар, placeholder, anchor, шахсий ёзув); такрор — alreadyUndone; кейинги ўзгариш — TREE_UNDO_CONFLICT', async () => {
    await db.doc('tree_persons/nQ').set({ fullName: 'Qaytar', gender: 'male', componentId: 'cmp_V', ownerUid: V, updatedAt: FV.serverTimestamp() });
    const r = await add(V, { relation: 'elder_brother', anchorId: 'nQ', fullName: 'Qaytar Aka' });
    assert.strictEqual(r.placeholderIds.length, 2);
    const u = await undo(V, r.historyId);
    assert.strictEqual(u.ok, true);
    assert.strictEqual(await node(r.nodeId), undefined);
    for (const p of r.placeholderIds) assert.strictEqual(await node(p), undefined);
    const q = await node('nQ');
    assert.deepStrictEqual([q.fatherId || null, q.motherId || null], [null, null]);
    assert.strictEqual(await rec(V, r.nodeId), undefined);
    assert.strictEqual((await hist(r.historyId)).undone, true);
    assert.strictEqual((await undo(V, r.historyId)).alreadyUndone, true);
    const undoEntry = (await db.collection('tree_history').where('kind', '==', 'undo').get()).docs.map((d) => d.data());
    assert.ok(undoEntry.some((x) => x.undoOf === r.historyId && x.undoable === false));
    // Конфликт: қўшилган тугун кейин таҳрирланди.
    const r2 = await add(V, { relation: 'younger_brother', anchorId: 'nQ', fullName: 'Keyin Tahrir' });
    await upd(V, { nodeId: r2.nodeId, birthYear: 2001 });
    const e = await expectCode(undo(V, r2.historyId), 'TREE_UNDO_CONFLICT');
    assert.ok(Array.isArray(e.details.fields) && e.details.fields.length);
    // Конфликт: яратилган отага кейин бошқа фарзанд боғланди.
    await db.doc('tree_persons/nQ2').set({ fullName: 'Qaytar2', gender: 'male', componentId: 'cmp_V', ownerUid: V, updatedAt: FV.serverTimestamp() });
    const r3 = await add(V, { relation: 'father', anchorId: 'nQ2', fullName: 'Yangi Ota' });
    await add(V, { relation: 'son', anchorId: r3.nodeId, fullName: 'Ikkinchi Bola' });
    await expectCode(undo(V, r3.historyId), 'TREE_UNDO_CONFLICT');
    assert.ok(await node(r3.nodeId), 'ota o\'chmadi');
  });

  await check('A19 Undo v2 (fixer): кейин альбомга расм қўшилган ёки relationDegree/side ўзгарган шахсий ёзув — TREE_UNDO_CONFLICT, ёзув ва альбом қолади', async () => {
    await db.doc('tree_persons/nAl').set({ fullName: 'Albom', gender: 'male', componentId: 'cmp_V', ownerUid: V, updatedAt: FV.serverTimestamp() });
    const r = await add(V, { relation: 'son', anchorId: 'nAl', fullName: 'Albom Bola', otherParentId: '' });
    await db.doc(`relatives/${V}/people/${r.nodeId}/photos/p1`).set({ url: 'https://x/p1.jpg', createdAt: FV.serverTimestamp() });
    const e = await expectCode(undo(V, r.historyId), 'TREE_UNDO_CONFLICT');
    assert.ok(e.details.fields.includes('photos'), JSON.stringify(e.details.fields));
    assert.ok(await rec(V, r.nodeId), 'yozuv joyida');
    assert.ok(await get(`relatives/${V}/people/${r.nodeId}/photos/p1`), 'albom joyida');
    // relationDegree / side ўзгарган — конфликт (расм йўқ).
    const r2 = await add(V, { relation: 'son', anchorId: 'nAl', fullName: 'Daraja Bola', otherParentId: '' });
    await db.doc(`relatives/${V}/people/${r2.nodeId}`).set({ relationDegree: 'Жиян', side: 'paternal' }, { merge: true });
    await pump(async () => null);
    const e2 = await expectCode(undo(V, r2.historyId), 'TREE_UNDO_CONFLICT');
    assert.ok(e2.details.fields.includes('relationDegree') && e2.details.fields.includes('side'), JSON.stringify(e2.details.fields));
    // Чегара: ўзгармаган ёзув — Undo ўтади.
    const r3 = await add(V, { relation: 'son', anchorId: 'nAl', fullName: 'Toza Bola', otherParentId: '' });
    assert.strictEqual((await undo(V, r3.historyId)).ok, true);
    assert.strictEqual(await rec(V, r3.nodeId), undefined);
  });

  // ════════════════════ T-UPD ════════════════════
  await check('U1 қисман таҳрир: бошқа майдонлар ўзгармайди; нусха; тарих type:edit + legacy data; Undo', async () => {
    const before = await node(F);
    const r = await upd(V, { nodeId: F, birthYear: 1961 });
    assert.deepStrictEqual(r.changed, ['birthYear']);
    const f = await node(F);
    assert.deepStrictEqual([f.birthYear, f.fullName, f.gender, f.spouseId, f.fatherId], [1961, before.fullName, 'male', before.spouseId, before.fatherId]);
    assert.strictEqual((await rec(V, F)).birthYear, 1961);
    const h = await hist(r.historyId);
    assert.deepStrictEqual([h.type, h.kind, h.v, h.data.nodeId, h.data.ownerUid, h.data.before], ['edit', 'edit', 2, F, V, { birthYear: 1960 }]);
    assert.ok(h.changes.some((c) => c.field === 'birthYear' && c.before === 1960 && c.after === 1961));
    await undo(V, r.historyId);
    assert.strictEqual((await node(F)).birthYear, 1960);
    assert.strictEqual((await rec(V, F)).birthYear, 1960);
  });

  await check('U2 S0 қулфи: claimed (бошқа одам) исми — TREE_CLAIMED_LOCKED; бир хил қиймат — ўзгариш йўқ, тарих йўқ', async () => {
    await expectCode(upd(V, { nodeId: 'selfM', fullName: 'Boshqa Ism' }), 'TREE_CLAIMED_LOCKED');
    await expectCode(upd(V, { nodeId: 'selfM', birthYear: 1990 }), 'TREE_CLAIMED_LOCKED');
    const n0 = (await db.collection('tree_history').get()).size;
    const r = await upd(V, { nodeId: 'selfM', fullName: 'Malika Karimova' });
    assert.deepStrictEqual(r.changed, []);
    assert.strictEqual((await db.collection('tree_history').get()).size, n0);
    // Ўзиники — ўзгартира олади.
    const own = await upd(M, { nodeId: 'selfM', birthYear: 1993 });
    assert.deepStrictEqual(own.changed, ['birthYear']);
  });

  await check('U3 жинс: кимнингдир отаси — female рад (TREE_GENDER_ROLE_CONFLICT); жинссиз ота — male рухсат', async () => {
    await expectCode(upd(V, { nodeId: F, gender: 'female' }), 'TREE_GENDER_ROLE_CONFLICT');
    await expectCode(upd(V, { nodeId: F, gender: '' }), 'TREE_GENDER_ROLE_CONFLICT');
    await db.doc('tree_persons/nX0').update({ gender: '' });
    await db.doc('tree_persons/nKid').set({ fullName: 'Kid', fatherId: 'nX0', componentId: 'cmp_V', ownerUid: V, updatedAt: FV.serverTimestamp() });
    const r = await upd(V, { nodeId: 'nX0', gender: 'male' });
    assert.deepStrictEqual(r.changed, ['gender']);
  });

  await check('U4 TREE_STALE: expectedUpdatedAtMs мос эмас — рад; кўринишдаги updatedAtMs — ўтади', async () => {
    await expectCode(upd(V, { nodeId: B, birthYear: 1984, expectedUpdatedAtMs: 1000 }), 'TREE_STALE');
    const row = (await view(V)).rows.find((x) => x.id === B);
    const r = await upd(V, { nodeId: B, birthYear: 1984, expectedUpdatedAtMs: row.updatedAtMs });
    assert.deepStrictEqual(r.changed, ['birthYear']);
  });

  await check('U5 placeholder исм олади: isPlaceholder:false, эгаси чақирувчи, шахсий ёзуви яратилади', async () => {
    const r = await add(V, { relation: 'younger_sister', anchorId: W, fullName: 'Qaynsingil' });
    const phDad = (await node(W)).fatherId;
    assert.ok(r.placeholderIds.includes(phDad));
    const u = await upd(V, { nodeId: phDad, fullName: 'Qaynota Aka' });
    assert.ok(u.changed.includes('fullName'));
    const n = await node(phDad);
    assert.deepStrictEqual([n.fullName, n.isPlaceholder, n.ownerUid], ['Qaynota Aka', false, V]);
    assert.strictEqual((await rec(V, phDad)).fullName, 'Qaynota Aka');
    assert.strictEqual(await codeIn(V, phDad), 'father_in_law');
  });

  // ════════════════════ T-MAR ════════════════════
  await check('M1 ажрашиш: spouseId тозаланади, pastMarriages (endDate) иккаласида, болалар иккала ота-она билан, «Мен».spouseId', async () => {
    const r = await marry(V, { aId: 'selfV', bId: W, action: 'divorce', dateMs: Date.UTC(2024, 5, 1) });
    const [me, w, s] = await Promise.all([node('selfV'), node(W), node(S)]);
    assert.deepStrictEqual([me.spouseId || null, w.spouseId || null], [null, null]);
    assert.deepStrictEqual(me.pastMarriages.map((e) => [e.spouseId, e.status, ms(e.endDate)]), [[W, 'divorced', Date.UTC(2024, 5, 1)]]);
    assert.deepStrictEqual(w.pastMarriages.map((e) => [e.spouseId, e.status]), [['selfV', 'divorced']]);
    assert.deepStrictEqual([s.fatherId, s.motherId, w.componentId], ['selfV', W, 'cmp_V']);
    assert.strictEqual((await rec(V, 'selfV')).spouseId || null, null);
    const h = await hist(r.historyId);
    assert.deepStrictEqual([h.type, h.kind], ['marriage', 'marriage_divorce']);
    assert.strictEqual(await codeIn(V, W), 'ex_wife');
    assert.strictEqual(await codeIn(V, S), 'son');
  });

  await check('M2 ажрашиш никоҳсиз — TREE_STALE; бегона — TREE_NOT_MEMBER', async () => {
    await expectCode(marry(V, { aId: 'selfV', bId: W, action: 'divorce' }), 'TREE_STALE');
    await expectCode(marry(V, { aId: 'selfV', bId: 'selfX', action: 'marry' }), 'TREE_NOT_MEMBER');
  });

  await check('M3 Undo ажрашиш — никоҳ тикланади; marry (мавжуд одам) ва remove (маълумот хатоси)', async () => {
    const r = await marry(V, { aId: 'selfV', bId: W, action: 'marry' });
    assert.strictEqual((await node('selfV')).spouseId, W);
    assert.strictEqual(await codeIn(V, W), 'wife');
    const rm = await marry(V, { aId: 'selfV', bId: W, action: 'remove' });
    const [me, w] = await Promise.all([node('selfV'), node(W)]);
    assert.deepStrictEqual([me.spouseId || null, w.spouseId || null], [null, null]);
    assert.ok(!(me.pastMarriages || []).some((e) => e.spouseId === W) && !(w.pastMarriages || []).some((e) => e.spouseId === 'selfV'));
    await undo(V, rm.historyId);
    assert.strictEqual((await node('selfV')).spouseId, W);
    assert.ok(r.historyId);
  });

  await check('M4 бевалик: марҳум турмуш ўртоғи — «хотин» + isDeceased; қайта уйланиш — pastMarriages{widowed} иккаласида', async () => {
    await dec(V, { nodeId: W, isDeceased: true, deathYear: 2025 });
    const v = await view(V);
    const wr = v.rows.find((x) => x.id === W);
    assert.deepStrictEqual([wr.code, wr.isDeceased, wr.deathYear], ['wife', true, 2025]);
    const r = await add(V, { relation: 'spouse', fullName: 'Ikkinchi Xotin' });
    const [me, w] = await Promise.all([node('selfV'), node(W)]);
    assert.strictEqual(me.spouseId, r.nodeId);
    assert.ok(me.pastMarriages.some((e) => e.spouseId === W && e.status === 'widowed'));
    assert.ok(w.pastMarriages.some((e) => e.spouseId === 'selfV' && e.status === 'widowed'));
    assert.strictEqual(w.spouseId || null, null);
    assert.strictEqual(await codeIn(V, r.nodeId), 'wife');
  });

  await check('M5 эски saveTreeNode spouseId ўзгариши — қабул, pastMarriages ёзилмайди, тарихга тушади (legacy_save)', async () => {
    const t = await node(U1);
    const r = await call('saveTreeNode', { nodeId: U1, fullName: t.fullName, gender: 'male', fatherId: t.fatherId, motherId: t.motherId,
      spouseId: null }, V);
    assert.strictEqual(r.ok, true);
    const u = await node(U1);
    assert.strictEqual(u.spouseId || null, null);
    assert.deepStrictEqual(u.pastMarriages.map((e) => e.status), ['divorced'], 'yangi pastMarriages yozilmadi');
    const h = (await db.collection('tree_history').where('kind', '==', 'legacy_save').get()).docs.map((d) => d.data());
    assert.ok(h.some((x) => x.type === 'edit' && x.v === 2 && x.changes.some((c) => c.nodeId === U1 && c.field === 'spouseId')));
  });

  // ════════════════════ T-DEC ════════════════════
  await check('D1 вафот: исталган аъзо, аккаунтли тугун ҳам; нусхалар; ўз туғилган куни индекси ўчади; аккаунт эгасига хабар', async () => {
    // «Мен» ёзуви ўзгарди → ўз туғилган куни индекси (holiday.js) бор.
    await pump(() => db.doc(`relatives/${M}/people/selfM`).set({ notes: 'indeks' }, { merge: true }));
    assert.ok(await get(`holiday_self_birthday_index/${M}`), "o'z indeksi (oldin) yo'q");
    const r = await dec(V, { nodeId: 'selfM', isDeceased: true, deathYear: 2026 });
    const m = await node('selfM');
    assert.deepStrictEqual([m.isDeceased, m.deathYear, m.claimedBy, m.fullName], [true, 2026, M, 'Malika Karimova']);
    const mr = await rec(M, 'selfM');
    assert.deepStrictEqual([mr.isDeceased, mr.deathYear], [true, 2026]);
    assert.strictEqual(await get(`holiday_self_birthday_index/${M}`), undefined, "o'z indeksi o'chmadi");
    const h = await hist(r.historyId);
    assert.deepStrictEqual([h.type, h.kind, h.data.nodeId], ['edit', 'mark_deceased', 'selfM']);
    const news = (await db.collection('admin_news').where('targetUserId', '==', M).get()).docs.map((d) => d.data());
    const push = news.find((x) => x.source === 'tree_deceased_marked');
    assert.ok(push, `xabar yo'q: ${JSON.stringify(news.map((x) => x.source))}`);
    assert.ok(/Vali/.test(push.body) && !/[А-Яа-яЎўҚқҒғҲҳ]/.test(push.title + push.body), 'uz_Latn matni (appLang)');
  });

  await check('D2 қариндош туғилган кун индекси: вафот — ўчади, тирик деб белгилаш — тикланади; Undo ҳам тиклайди', async () => {
    await upd(V, { nodeId: B, birthDateMs: Date.UTC(1985, 2, 3) - 5 * 3600 * 1000 });
    const idx = `holiday_birthday_index/${V}_${B}`;
    const has = async () => !!(await get(idx));
    assert.ok(await has(), 'indeks yo\'q (oldin)');
    const r = await dec(V, { nodeId: B, isDeceased: true });
    assert.strictEqual(await has(), false, 'vafot — indeks o\'chmadi');
    assert.strictEqual((await rec(V, B)).isDeceased, true);
    await dec(V, { nodeId: B, isDeceased: false });
    assert.strictEqual(await has(), true, 'tirik — indeks tiklanmadi');
    const r2 = await dec(V, { nodeId: B, isDeceased: true, deathDateMs: Date.UTC(2020, 0, 1) });
    assert.strictEqual(await has(), false);
    await undo(V, r2.historyId);
    assert.strictEqual(await has(), true, 'undo — indeks tiklanmadi');
    const b = await node(B);
    assert.ok(b.isDeceased !== true && !b.deathDate);
    assert.ok(r.historyId);
  });

  await check('D3 таклифлар: шу тугундан pending — cancelled; янги таклиф — TREE_NODE_DECEASED; бегона — TREE_NOT_MEMBER', async () => {
    await db.doc('tree_link_invites/invB').set({ fromUid: V, fromComponentId: 'cmp_V', fromNodeId: B, toUid: '998904440077',
      toPhone: '998904440077', status: 'pending', createdAt: FV.serverTimestamp() });
    const r = await dec(M, { nodeId: B, isDeceased: true });
    assert.strictEqual(r.cancelledInvites, 1);
    assert.strictEqual((await get('tree_link_invites/invB')).status, 'cancelled');
    await expectCode(call('sendTreeLinkInvite', { nodeId: B, toPhone: '998904440078' }, V), 'TREE_NODE_DECEASED');
    await expectCode(dec(X, { nodeId: B, isDeceased: false }), 'TREE_NOT_MEMBER');
  });

  await check('D4 ўзини белгилаш мумкин; бир хил қиймат — тарих йўқ (идемпотент)', async () => {
    const r = await dec(M, { nodeId: 'selfM', isDeceased: false });
    assert.strictEqual((await node('selfM')).isDeceased, false);
    const n0 = (await db.collection('tree_history').get()).size;
    const again = await dec(M, { nodeId: 'selfM', isDeceased: false });
    assert.deepStrictEqual([again.ok, again.historyId || null], [true, null]);
    assert.strictEqual((await db.collection('tree_history').get()).size, n0);
    assert.ok(r.historyId);
  });

  // ════════════════════ T-DEL (§9.4) ════════════════════
  await check('D5 ўчириш: эгаси ўчиради — тугун ўчади, pending таклиф бекор, тарих v2 delete (undoable:false, телефонсиз); Undo рад', async () => {
    const r = await add(V, { relation: 'son', fullName: 'Ochiriladi', phone: '998904449998' });
    await db.doc('tree_link_invites/invDel').set({ fromUid: V, fromComponentId: 'cmp_V', fromNodeId: r.nodeId, toUid: '998904449998',
      toPhone: '998904449998', status: 'pending', createdAt: FV.serverTimestamp() });
    const del = await call('deleteRelativePerson', { personId: r.nodeId }, V);
    assert.strictEqual(del.ok, true);
    assert.strictEqual(await node(r.nodeId), undefined);
    assert.strictEqual((await get('tree_link_invites/invDel')).status, 'cancelled');
    const hs = (await db.collection('tree_history').where('type', '==', 'delete').get()).docs
      .filter((x) => (x.data().data || {}).nodeId === r.nodeId);
    assert.strictEqual(hs.length, 1, 'tarix bir marta (trigger + callable)');
    const h = hs[0].data();
    assert.deepStrictEqual([h.v, h.kind, h.undoable, h.data.mode], [2, 'delete', false, 'deleted']);
    assert.ok(!JSON.stringify(h).includes('4449998'), 'telefon tarixda');
    await assert.rejects(undo(V, hs[0].id), (e) => /qaytarib/.test(e.message));
  });

  await check('D6 ўчириш: бошқа одам боғланган тугун қолади (TREE_KEEP_SHARED_ON_DELETE, Q6) — фақат эгалик олинади', async () => {
    const r = await add(V, { relation: 'father', anchorId: 'selfM', fullName: 'Umumiy Ota' });
    assert.strictEqual((await node('selfM')).fatherId, r.nodeId);
    await call('deleteRelativePerson', { personId: r.nodeId }, V);
    const g = await node(r.nodeId);
    assert.ok(g, 'tugun o\'chdi');
    assert.deepStrictEqual([g.ownerUid, g.fullName, (await node('selfM')).fatherId], [undefined, 'Umumiy Ota', r.nodeId]);
    assert.strictEqual(await rec(V, r.nodeId), undefined);
    const h = (await db.collection('tree_history').where('type', '==', 'delete').get()).docs.map((x) => x.data())
      .find((x) => x.data.nodeId === r.nodeId);
    assert.deepStrictEqual([h.data.mode, h.data.shared], ['unowned', true]);
  });

  const passed = results.filter(Boolean).length;
  console.log(`\n${passed} passed, ${results.length - passed} failed`);
  process.exit(passed === results.length ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
