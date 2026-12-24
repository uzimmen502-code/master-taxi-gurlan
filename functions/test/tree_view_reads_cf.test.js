/**
 * Шажара кўриниши `getFamilyView` ва кеш нусха (S1 §7, §16 T-FP/T-VIEW; эга 2026-12-24 «розиман», «ҳа, албатта бошла»)
 * — ҲАҚИҚИЙ index.js экспорти `.run()` орқали, Firestore Emulator устида.
 *
 *   firebase emulators:exec --only firestore --project demo-family-s1-view --config <scratch>/firebase.json
 *     "node <abs>/functions/test/tree_view_reads_cf.test.js"
 *
 * Ўқиш ҳисоблагичи (tree_ensure_reads_cf намунаси + транзакция ва `count()`): `DocumentReference.get` (1),
 * `Firestore.getAll` (сўралган ҳужжатлар), `Query.get` (max(1, ҳужжатлар)), `AggregateQuery.get` (1),
 * `Transaction.get/getAll` (ҳужжатлар / max(1, сўров натижаси)). `tree_persons` ҳужжатлари алоҳида санайди.
 * Триггерлар Firestore'дагидек эмуляция қилинади (tree_mirror_cf.test.js [drain] намунаси).
 *
 * Қулф:
 *   V1  биринчи очилиш: тўлиқ қуриш — қаторлар (код/томон/гуруҳ, исм/сурат/вафот), placeholder `hidden`, телефон/claimedBy/
 *       ownerUid ЙЎҚ; `tree_components/{cid}` meta + snap бўлаклари ёзилди
 *   V2  `knownFp` мос — `notModified`, ≤ 4 ўқиш (users, meta, count, delta), ёзув йўқ
 *   V3  `knownFp`сиз, кеш яроқли — снапшотдан (тугун ҳужжатлари ўқилмайди), жавоб V1 билан бир хил
 *   V4  битта тугун ўзгарди — delta (1 тугун) + снапшот, fp ўзгарди, янги нусха CAS билан сақланди, эски бўлак ўчди
 *   V5  тугун ўчирилди — count фарқи → тўлиқ қайта қуриш
 *   V6  ҲАР ёзиш йўлидан кейин fp ўзгаради: триггер, syncSelf, ensureTreeForUid, backfill, saveTreeNode яратиш, addRelativePerson,
 *       merge, undo, claim, deleteRelativePerson, FamilyLinks ensurePerson (inviteRelative)
 *   V7  эскирган CAS (buildId ўзгарган) — сақланмайди, бўлаклари қолмайди
 *   V8  lease бошқада ва кеш эскирган — `stale:true` эски нусхадан (тугунлар ўқилмайди); lease тугагач — тўлиқ қуриш
 *   V9  авлодлар (`generationsRootId`): gen рақамлари, жуфтлар, fp илдизга боғлиқ
 *   V10 «Мен» тугуни компонентда йўқ — `selfMissing`
 *   V11 redirect: бирлаштирилган id'га ишора — кеш қурилганда ҳал қилинади (ота коди тўғри)
 *   V12 янги фойдаланувчи (шажараси йўқ) — шажара яратилади, қатор фақат «Мен»
 *   V13 катта компонент (2001 тугун, узун исмлар) — бир неча бўлак, `TREE_COMPONENT_LARGE` лог, кейин notModified ≤ 4 ўқиш
 *   V14 қатор боғланишлари (S2 «Ота-онаси», чип яшириш): fatherId/motherId (placeholder ҳам — `hidden` билан), ҳозирги
 *       spouseId, pairIds (ажрашган ҳам); ҳисоб — фақат `claimed: bool`; uid/телефон ЙЎҚ; қўшимча ўқиш йўқ (V2/V3 бюджети)
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:19520';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-family-s1-view';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index.js');
const admin = require('firebase-admin');
const functions = require('firebase-functions');

const db = admin.firestore();
const TS = admin.firestore.Timestamp;
const FV = admin.firestore.FieldValue;

// ── Ўқиш ҳисоблагичи ──
const meter = { on: false, reads: 0, nodeDocs: 0, docGets: [], queries: [] };
(() => {
  const DocRef = Object.getPrototypeOf(db.doc('x/y'));
  const QueryProto = Object.getPrototypeOf(Object.getPrototypeOf(db.collection('x')));
  const AggProto = Object.getPrototypeOf(db.collection('x').count());
  const FsProto = Object.getPrototypeOf(db);
  const TxProto = (() => {
    const tr = require('@google-cloud/firestore/build/src/transaction');
    return tr.Transaction.prototype;
  })();
  const origDocGet = DocRef.get;
  const origGetAll = FsProto.getAll;
  const origQueryGet = QueryProto.get;
  const origAggGet = AggProto.get;
  const origTxGet = TxProto.get;
  const origTxGetAll = TxProto.getAll;
  let inner = 0;
  const colOf = (q) => (q && q._queryOptions && q._queryOptions.collectionId) || '?';
  DocRef.get = function patchedDocGet(...a) {
    if (meter.on && !inner) { meter.reads += 1; meter.docGets.push(this.path); if (this.parent.id === 'tree_persons') meter.nodeDocs += 1; }
    inner += 1;
    try { return origDocGet.apply(this, a); } finally { inner -= 1; }
  };
  FsProto.getAll = function patchedGetAll(...a) {
    if (meter.on && !inner) {
      const refs = a.filter((x) => x && typeof x.path === 'string' && typeof x.collection === 'function');
      meter.reads += refs.length;
      meter.nodeDocs += refs.filter((r) => r.parent.id === 'tree_persons').length;
    }
    return origGetAll.apply(this, a);
  };
  QueryProto.get = async function patchedQueryGet(...a) {
    const snap = await origQueryGet.apply(this, a);
    if (meter.on) {
      meter.reads += Math.max(1, snap.size);
      meter.queries.push(colOf(this));
      if (colOf(this) === 'tree_persons') meter.nodeDocs += snap.size;
    }
    return snap;
  };
  AggProto.get = async function patchedAggGet(...a) {
    const snap = await origAggGet.apply(this, a);
    if (meter.on) { meter.reads += 1; meter.queries.push(`count:${colOf(this._query)}`); }
    return snap;
  };
  TxProto.get = async function patchedTxGet(ref) {
    const res = await origTxGet.call(this, ref);
    if (meter.on) {
      if (res && typeof res.size === 'number') {
        meter.reads += Math.max(1, res.size);
        if (colOf(ref) === 'tree_persons') meter.nodeDocs += res.size;
      } else {
        meter.reads += 1;
        if (ref && ref.parent && ref.parent.id === 'tree_persons') meter.nodeDocs += 1;
      }
    }
    return res;
  };
  TxProto.getAll = async function patchedTxGetAll(...a) {
    const res = await origTxGetAll.apply(this, a);
    if (meter.on) {
      meter.reads += res.length;
      meter.nodeDocs += res.filter((s) => s.ref.parent.id === 'tree_persons').length;
    }
    return res;
  };
})();
function startMeter() { Object.assign(meter, { on: true, reads: 0, nodeDocs: 0, docGets: [], queries: [] }); }
function stopMeter() { meter.on = false; return { reads: meter.reads, nodeDocs: meter.nodeDocs, docGets: [...meter.docGets], queries: [...meter.queries] }; }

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

/** Функция логлари йиғилади (экранга чиқмайди). */
let logs = [];
async function run(fn) {
  const orig = { log: console.log, warn: console.warn, error: console.error };
  const grab = (...a) => { logs.push(a.map((x) => (typeof x === 'string' ? x : JSON.stringify(x))).join(' ')); };
  console.log = grab; console.warn = grab; console.error = grab;
  try { return await fn(); } finally { Object.assign(console, orig); }
}
const logHas = (code) => logs.some((l) => l.includes(code));

const V = '998903330001'; // оила боши (cmp_V)
const M = '998903330002'; // шу оила аъзоси (синглиси, ўз ҳисоби бор)
const N = '998903330005'; // таклиф қилинган (рақами тасдиқланган)
const U = '998903330007'; // янги фойдаланувчи
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });
const day = (s) => TS.fromDate(new Date(`${s}T00:00:00Z`));
const get = async (p) => { const s = await db.doc(p).get(); return s.exists ? s.data() : undefined; };
const call = (name, data, p) => run(() => fns[name].run(data, ctxOf(p)));
const view = (p, data = {}) => call('getFamilyView', data, p);
const rowOf = (r, id) => (r.rows || []).find((x) => x.id === id);
const snapOf = (d, id) => ({ exists: d != null, id, data: () => d });

// ── Триггер эмуляцияси (tree_mirror_cf.test.js намунаси) ──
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
async function pump(action) {
  const prev = await peopleState();
  const result = await action();
  await drain(prev);
  return result;
}
async function profileChange(uid, patch) {
  return pump(async () => {
    const before = (await db.doc(`users/${uid}`).get()).data() || null;
    await db.doc(`users/${uid}`).set(patch, { merge: true });
    const after = (await db.doc(`users/${uid}`).get()).data();
    await run(() => fns.onUserProfileReady.run({ before: snapOf(before, uid), after: snapOf(after, uid) }, { params: { uid } }));
  });
}

/**
 * Оила V: «Мен» (эр, 1990), ота nVf, она nVm, акаси nB (1985), синглиси M (selfM, 1992, ўз ҳисоби), хотини nW, ўғли nS;
 * отасининг отаси — номаълум (placeholder nGp). Шахсий ёзувларда телефонлар бор (жавобга чиқмаслиги керак).
 */
async function seed() {
  await clearEmulator();
  logs = [];
  const w = (p, d) => db.doc(p).set(d);
  const node = (id, d) => w(`tree_persons/${id}`, {
    fullName: '', photoUrl: '', photoPath: '', gender: '', birthDate: null, fatherId: null, motherId: null, spouseId: null,
    componentId: 'cmp_V', updatedAt: FV.serverTimestamp(), ...d,
  });
  // S1 Q7 / §22а-1 (эга 12-24 «ҳа»): таклиф юборувчи ва бирлаштириш орқали ҳисобни кўчирувчи рақами тасдиқланган.
  await w(`users/${V}`, { name: 'Vali Karimov', phone: `+${V}`, gender: 'male', birthDate: '1990-05-05', photoUrl: 'pV',
    treeComponentId: 'cmp_V', treePersonId: 'selfV', treeBackfillV: 1, phoneVerified: true, phoneVerifiedPhone: V });
  await node('selfV', { fullName: 'Vali Karimov', gender: 'male', photoUrl: 'pV', birthDate: day('1990-05-05'), fatherId: 'nVf',
    motherId: 'nVm', spouseId: 'nW', claimedBy: V, ownerUid: V, createdBy: V });
  await w(`relatives/${V}/people/selfV`, { fullName: 'Vali Karimov', isSelf: true, relationDegree: 'Мен', phone: `+${V}`,
    gender: 'male', photoUrl: 'pV', birthDate: day('1990-05-05'), fatherId: 'nVf', motherId: 'nVm', spouseId: 'nW' });
  await node('nVf', { fullName: 'Karim Valiyev', gender: 'male', fatherId: 'nGp', motherId: null, spouseId: 'nVm', ownerUid: V });
  await w(`relatives/${V}/people/nVf`, { fullName: 'Karim Valiyev', gender: 'male', relationDegree: 'Ота', phone: '+998903339991',
    fatherId: 'nGp', spouseId: 'nVm' });
  await node('nVm', { fullName: 'Zuhra Karimova', gender: 'female', spouseId: 'nVf', ownerUid: V, isDeceased: true, deathYear: 2020 });
  await w(`relatives/${V}/people/nVm`, { fullName: 'Zuhra Karimova', gender: 'female', relationDegree: 'Она', spouseId: 'nVf' });
  await node('nGp', { fullName: '', gender: 'male', isPlaceholder: true });
  await node('nB', { fullName: 'Bobur Karimov', gender: 'male', birthDate: day('1985-03-03'), fatherId: 'nVf', motherId: 'nVm', ownerUid: V });
  await w(`relatives/${V}/people/nB`, { fullName: 'Bobur Karimov', gender: 'male', relationDegree: 'Ака', phone: '+998903339992',
    birthDate: day('1985-03-03'), fatherId: 'nVf', motherId: 'nVm', notes: 'shaxsiy izoh' });
  await node('nW', { fullName: 'Nilufar', gender: 'female', photoUrl: 'pW', spouseId: 'selfV', ownerUid: V });
  await w(`relatives/${V}/people/nW`, { fullName: 'Nilufar', gender: 'female', relationDegree: 'Хотин', spouseId: 'selfV', phone: '+998903339993' });
  await node('nS', { fullName: 'Sardor', gender: 'male', fatherId: 'selfV', motherId: 'nW', ownerUid: V, birthDate: day('2015-01-01') });
  await w(`relatives/${V}/people/nS`, { fullName: 'Sardor', gender: 'male', relationDegree: 'Ўғил', fatherId: 'selfV', motherId: 'nW',
    birthDate: day('2015-01-01') });
  await w(`users/${M}`, { name: 'Malika', phone: `+${M}`, gender: 'female', treeComponentId: 'cmp_V', treePersonId: 'selfM', treeBackfillV: 1 });
  await node('selfM', { fullName: 'Malika', gender: 'female', birthDate: day('1992-09-09'), fatherId: 'nVf', motherId: 'nVm',
    claimedBy: M, ownerUid: M, createdBy: M });
  await w(`relatives/${M}/people/selfM`, { fullName: 'Malika', isSelf: true, relationDegree: 'Мен', phone: `+${M}`, gender: 'female',
    birthDate: day('1992-09-09'), fatherId: 'nVf', motherId: 'nVm' });
}
const NODE_IDS = ['selfV', 'nVf', 'nVm', 'nGp', 'nB', 'nW', 'nS', 'selfM'];

async function main() {
  await seed();
  let fp1 = '';
  let rows1 = null;

  await check('V1 биринчи очилиш: тўлиқ қуриш — кодлар, кўриниш майдонлари, placeholder hidden, PII йўқ; meta + snap ёзилди', async () => {
    const r = await view(V);
    assert.strictEqual(r.ok, true);
    assert.strictEqual(r.componentId, 'cmp_V');
    assert.strictEqual(r.selfId, 'selfV');
    assert.ok(!r.notModified && !r.stale && !r.selfMissing);
    assert.ok(typeof r.fp === 'string' && r.fp.length >= 16, r.fp);
    assert.deepStrictEqual(r.rows.map((x) => x.id).sort(), [...NODE_IDS].sort());
    const code = (id) => rowOf(r, id).code;
    assert.deepStrictEqual(NODE_IDS.map(code),
      ['self', 'father', 'mother', 'grandfather', 'elder_brother', 'wife', 'son', 'younger_sister']);
    assert.deepStrictEqual([rowOf(r, 'nGp').side, rowOf(r, 'nGp').group], ['father', 'grandparents']);
    const me = rowOf(r, 'selfV');
    assert.deepStrictEqual([me.isSelf, me.claimed, me.name, me.photoUrl, me.gender], [true, true, 'Vali Karimov', 'pV', 'male']);
    assert.strictEqual(me.birthMs, day('1990-05-05').toMillis());
    assert.ok(Number.isFinite(me.updatedAtMs) && me.updatedAtMs > 0);
    const mom = rowOf(r, 'nVm');
    assert.deepStrictEqual([mom.isDeceased, mom.deathYear, mom.claimed, mom.isSelf], [true, 2020, false, false]);
    const sis = rowOf(r, 'selfM');
    assert.deepStrictEqual([sis.claimed, sis.isSelf, sis.isDeceased], [true, false, false]);
    const ph = rowOf(r, 'nGp');
    assert.deepStrictEqual([ph.isPlaceholder, ph.hidden, ph.name], [true, true, '']);
    assert.strictEqual(rowOf(r, 'nB').hidden, undefined);
    // PII (§40): телефон, claimedBy, ownerUid жавобда ЙЎҚ.
    const json = JSON.stringify(r);
    assert.ok(!/9989033/.test(json), 'telefon javobda');
    assert.ok(!/claimedBy|ownerUid|"phone"|notes|relationDegree/.test(json), 'maxfiy maydon javobda');
    const meta = await get('tree_components/cmp_V');
    assert.ok(meta, 'meta yozilmadi');
    assert.deepStrictEqual([meta.schemaV, meta.nodeCount, meta.parts >= 1, typeof meta.buildId], [1, 8, true, 'string']);
    assert.ok(meta.maxUpdatedAt && typeof meta.maxUpdatedAt.toMillis === 'function');
    assert.ok(!meta.lease || meta.lease.until.toMillis() <= Date.now() || !meta.lease.by, 'lease olinmagan');
    const parts = (await db.collection('tree_components/cmp_V/snap').get()).docs;
    assert.strictEqual(parts.length, meta.parts);
    const stored = parts.flatMap((d) => d.data().nodes);
    assert.strictEqual(stored.length, 8);
    assert.ok(stored.every((x) => typeof x.i === 'string'), 'ixcham qator');
    fp1 = r.fp;
    rows1 = r.rows;
  });

  await check('V14 қатор боғланишлари: fatherId/motherId, spouseId, pairIds; claimed bool; uid/телефон йўқ', async () => {
    const r = { rows: rows1 };
    const pick = (id) => { const x = rowOf(r, id); return [x.fatherId, x.motherId, x.spouseId, x.pairIds]; };
    assert.deepStrictEqual(pick('selfV'), ['nVf', 'nVm', 'nW', ['nW']]);
    assert.deepStrictEqual(pick('nVf'), ['nGp', undefined, 'nVm', ['nVm']]);
    assert.deepStrictEqual(pick('nVm'), [undefined, undefined, 'nVf', ['nVf']]);
    assert.deepStrictEqual(pick('nS'), ['selfV', 'nW', undefined, undefined]);
    assert.deepStrictEqual(pick('selfM'), ['nVf', 'nVm', undefined, undefined]);
    assert.deepStrictEqual(pick('nGp'), [undefined, undefined, undefined, undefined]);
    assert.strictEqual(rowOf(r, 'nGp').hidden, true);
    assert.deepStrictEqual(['selfV', 'selfM', 'nB'].map((id) => rowOf(r, id).claimed), [true, true, false]);
    const json = JSON.stringify(rows1);
    assert.ok(!/uid_|9989033|claimedBy|ownerUid|"uid"|"phone"/.test(json), 'PII javobda');
  });

  await check('V2 knownFp мос — notModified, ≤ 4 ўқиш (users, meta, count, delta), ёзув йўқ', async () => {
    const metaUt = (await db.doc('tree_components/cmp_V').get()).updateTime.toMillis();
    startMeter();
    const r = await view(V, { knownFp: fp1 });
    const m = stopMeter();
    assert.deepStrictEqual([r.ok, r.notModified, r.fp, r.componentId, r.selfId], [true, true, fp1, 'cmp_V', 'selfV']);
    assert.strictEqual(r.rows, undefined);
    assert.ok(m.reads <= 4, `o'qishlar ${m.reads}: ${JSON.stringify(m)}`);
    assert.strictEqual(m.nodeDocs, 0);
    assert.strictEqual((await db.doc('tree_components/cmp_V').get()).updateTime.toMillis(), metaUt, 'meta yozildi');
  });

  await check('V3 knownFp берилмаган, кеш яроқли — снапшотдан (тугун ҳужжатлари ўқилмайди), жавоб V1 билан бир хил', async () => {
    startMeter();
    const r = await view(V);
    const m = stopMeter();
    assert.strictEqual(r.fp, fp1);
    assert.deepStrictEqual(r.rows, rows1);
    assert.strictEqual(m.nodeDocs, 0, JSON.stringify(m));
    const meta = await get('tree_components/cmp_V');
    assert.ok(m.reads <= 4 + meta.parts, `o'qishlar ${m.reads}`);
  });

  await check('V4 битта тугун ўзгарди — delta + снапшот, fp ўзгарди, CAS билан сақланди, эски бўлак ўчди', async () => {
    const meta0 = await get('tree_components/cmp_V');
    await pump(() => call('saveTreeNode', { nodeId: 'nB', fullName: 'Bobur Aliyev', gender: 'male', birthDateMs: day('1985-03-03').toMillis(),
      fatherId: 'nVf', motherId: 'nVm' }, V));
    startMeter();
    const r = await view(V, { knownFp: fp1 });
    const m = stopMeter();
    assert.ok(!r.notModified);
    assert.notStrictEqual(r.fp, fp1);
    assert.strictEqual(rowOf(r, 'nB').name, 'Bobur Aliyev');
    assert.strictEqual(rowOf(r, 'nB').code, 'elder_brother');
    assert.strictEqual(m.nodeDocs, 1, `faqat o'zgargan tugun: ${JSON.stringify(m)}`);
    const meta1 = await get('tree_components/cmp_V');
    assert.notStrictEqual(meta1.buildId, meta0.buildId);
    assert.strictEqual(meta1.nodeCount, 8);
    assert.ok(meta1.maxUpdatedAt.toMillis() > meta0.maxUpdatedAt.toMillis());
    const ids = (await db.collection('tree_components/cmp_V/snap').get()).docs.map((d) => d.id);
    assert.ok(ids.every((id) => id.startsWith(meta1.buildId)), `eski bo'lak qoldi: ${ids}`);
    // Кейинги очилиш — яна notModified.
    startMeter();
    const r2 = await view(V, { knownFp: r.fp });
    const m2 = stopMeter();
    assert.strictEqual(r2.notModified, true);
    assert.ok(m2.reads <= 4);
    fp1 = r.fp;
  });

  await check('V5 тугун ўчирилди — count фарқи → тўлиқ қайта қуриш', async () => {
    await pump(() => call('deleteRelativePerson', { personId: 'nS' }, V));
    assert.strictEqual(await get('tree_persons/nS'), undefined);
    startMeter();
    const r = await view(V, { knownFp: fp1 });
    const m = stopMeter();
    assert.notStrictEqual(r.fp, fp1);
    assert.strictEqual(rowOf(r, 'nS'), undefined);
    assert.ok(m.nodeDocs >= 7, `to'liq o'qish kutilgan: ${JSON.stringify(m)}`);
    assert.strictEqual((await get('tree_components/cmp_V')).nodeCount, 7);
    fp1 = r.fp;
  });

  // ── V6: ҳар ёзиш йўлидан кейин fp ўзгаради ──
  const fpChanges = async (label, action, verify) => {
    const before = await view(V);
    const nm = await view(V, { knownFp: before.fp });
    assert.strictEqual(nm.notModified, true, `${label}: oldin notModified`);
    await action();
    const after = await view(V, { knownFp: before.fp });
    assert.ok(!after.notModified, `${label}: notModified qaytdi`);
    assert.notStrictEqual(after.fp, before.fp, `${label}: fp o'zgarmadi`);
    if (verify) await verify(after);
  };

  await check('V6a триггер (эски рўйхат таҳрири) → fp ўзгарди', async () => {
    await fpChanges('trigger', () => pump(() => db.doc(`relatives/${V}/people/nW`).set({ fullName: 'Nilufar Karimova' }, { merge: true })),
      (r) => assert.strictEqual(rowOf(r, 'nW').name, 'Nilufar Karimova'));
  });
  await check('V6b syncSelf (профил исми) → fp ўзгарди', async () => {
    await fpChanges('syncSelf', () => profileChange(V, { name: 'Vali Karimovich' }),
      (r) => assert.strictEqual(rowOf(r, 'selfV').name, 'Vali Karimovich'));
  });
  await check('V6c ensureTreeForUid (аъзонинг «Мен» тугуни йўқ эди) → fp ўзгарди', async () => {
    await db.doc(`users/${M}`).update({ treePersonId: FV.delete() });
    await fpChanges('ensureTreeForUid', () => pump(() => call('addRelativePerson', { fullName: 'Malikaning dugonasi' }, M)), async (r) => {
      const u = await get(`users/${M}`);
      assert.ok(u.treePersonId && u.treePersonId !== 'selfM');
      assert.ok(rowOf(r, u.treePersonId), 'yangi «Мен» tuguni ko\'rinishda');
    });
  });
  await check('V6d backfill (ensureMyTree, тугуни йўқ ёзув) → fp ўзгарди', async () => {
    await db.doc(`relatives/${V}/people/nOrphan`).set({ fullName: 'Eski yozuv', gender: 'male', relationDegree: 'Тоға' });
    await db.doc(`users/${V}`).update({ treeBackfillV: FV.delete() });
    await fpChanges('backfill', () => call('ensureMyTree', {}, V), (r) => assert.ok(rowOf(r, 'nOrphan')));
  });
  await check('V6e saveTreeNode яратиш → fp ўзгарди', async () => {
    let id = '';
    await fpChanges('saveTreeNode', async () => { id = (await pump(() => call('saveTreeNode', { fullName: 'Yangi Odam', gender: 'female' }, V))).nodeId; },
      (r) => assert.strictEqual(rowOf(r, id).name, 'Yangi Odam'));
  });
  await check('V6f addRelativePerson (+триггер) → fp ўзгарди', async () => {
    let id = '';
    await fpChanges('addRelativePerson', async () => {
      id = (await pump(() => call('addRelativePerson', { fullName: 'Amaki Karimov', gender: 'male', fatherId: 'nGp' }, V))).personId;
    }, (r) => assert.strictEqual(rowOf(r, id).code, 'paternal_uncle'));
  });
  let mergeHistoryId = '';
  await check('V6g mergeTreePersons → fp ўзгарди', async () => {
    await db.doc('tree_persons/nB2').set({ fullName: 'Bobur', gender: 'male', fatherId: 'nVf', componentId: 'cmp_V', ownerUid: V,
      updatedAt: FV.serverTimestamp() });
    await db.doc(`relatives/${V}/people/nB2`).set({ fullName: 'Bobur', gender: 'male', fatherId: 'nVf' });
    await fpChanges('merge', () => pump(() => call('mergeTreePersons', { keepId: 'nB', mergeId: 'nB2' }, V)),
      (r) => assert.strictEqual(rowOf(r, 'nB2'), undefined));
    mergeHistoryId = (await db.collection('tree_history').where('type', '==', 'merge').get()).docs[0].id;
  });
  await check('V6h undoTreeOperation (merge) → fp ўзгарди', async () => {
    await fpChanges('undo', () => pump(() => call('undoTreeOperation', { historyId: mergeHistoryId }, V)),
      (r) => assert.ok(rowOf(r, 'nB2')));
  });
  await check('V6i claim (respondTreeLinkInvite) → fp ўзгарди', async () => {
    await db.doc(`users/${N}`).set({ name: 'Nodir', phone: `+${N}`, gender: 'male', phoneVerified: true, phoneVerifiedPhone: N,
      phoneVerifiedMethod: 'telegram_contact' });
    await db.doc('tree_persons/nN').set({ fullName: 'Nodir', gender: 'male', fatherId: 'nVf', componentId: 'cmp_V', ownerUid: V,
      updatedAt: FV.serverTimestamp() });
    await db.doc(`relatives/${V}/people/nN`).set({ fullName: 'Nodir', gender: 'male', fatherId: 'nVf' });
    await db.doc('tree_link_invites/invN').set({ fromUid: V, fromComponentId: 'cmp_V', fromNodeId: 'nN', fromName: 'Vali',
      nodeName: 'Nodir', toPhone: N, toUid: N, status: 'pending' });
    let personId = '';
    await fpChanges('claim', async () => {
      personId = (await pump(() => call('respondTreeLinkInvite', { inviteId: 'invN', accept: true, phoneVerifyAware: true }, N))).personId;
    }, (r) => assert.ok(rowOf(r, personId) && rowOf(r, personId).claimed));
  });
  await check('V6j deleteRelativePerson → fp ўзгарди', async () => {
    await fpChanges('delete', () => pump(() => call('deleteRelativePerson', { personId: 'nOrphan' }, V)),
      (r) => assert.strictEqual(rowOf(r, 'nOrphan'), undefined));
  });
  await check('V6k FamilyLinks ensurePerson (inviteRelative) → fp ўзгарди', async () => {
    await fpChanges('familyLinks', () => pump(() => call('inviteRelative', { name: 'Ukam', phone: '998903339994', relation: 'brother' }, V)),
      (r) => assert.ok(r.rows.some((x) => x.name === 'Ukam'), 'FamilyLinks yozuvi ko\'rinishda'));
  });

  await check('V7 эскирган CAS (buildId ўзгарган) — сақланмайди, бўлаклари қолмайди', async () => {
    const core = require('../tree_core').makeTreeCore({
      db, admin, functions, canonicalUid: (v) => String(v || '').replace(/\D/g, ''), isUserProfileReady: () => true,
    });
    const meta0 = await get('tree_components/cmp_V');
    const res = await core.saveViewBuild('cmp_V', {
      expectBuildId: 'eskirgan', nodes: [{ i: 'zz', n: 'Soxta' }], maxUpdatedAt: TS.now(),
    });
    assert.strictEqual(res.saved, false);
    const meta1 = await get('tree_components/cmp_V');
    assert.strictEqual(meta1.buildId, meta0.buildId);
    const ids = (await db.collection('tree_components/cmp_V/snap').get()).docs.map((d) => d.id);
    assert.ok(ids.every((id) => id.startsWith(meta0.buildId)), `begona bo'lak qoldi: ${ids}`);
  });

  await check('V8 lease бошқада ва кеш эскирган — stale эски нусхадан (тугун ўқилмайди); lease тугагач — тўлиқ қуриш', async () => {
    const r0 = await view(V);
    const metaRef = db.doc('tree_components/cmp_V');
    await metaRef.update({ lease: { until: TS.fromMillis(Date.now() + 30000), by: 'boshqa_sorov' } });
    await db.doc('tree_persons/nB2').delete(); // to'g'ridan-to'g'ri o'chirish: count o'zgaradi
    startMeter();
    const r1 = await view(V);
    const m = stopMeter();
    assert.strictEqual(r1.stale, true);
    assert.strictEqual(r1.fp, r0.fp);
    assert.ok(rowOf(r1, 'nB2'), 'eski nusxa');
    assert.strictEqual(m.nodeDocs, 0, JSON.stringify(m));
    // Клиентда шу эски нусха бор (knownFp) — қайта юборилмайди: notModified + stale (кейинроқ қайта сўрайди).
    const r1b = await view(V, { knownFp: r0.fp });
    assert.deepStrictEqual([r1b.notModified, r1b.stale, r1b.rows], [true, true, undefined]);
    await metaRef.update({ lease: { until: TS.fromMillis(Date.now() - 1000), by: 'boshqa_sorov' } });
    const r2 = await view(V, { knownFp: r0.fp });
    assert.ok(!r2.stale && !r2.notModified);
    assert.strictEqual(rowOf(r2, 'nB2'), undefined);
    assert.notStrictEqual(r2.fp, r0.fp);
  });

  await check('V9 авлодлар: gen рақамлари, жуфтлар; fp илдизга боғлиқ', async () => {
    const plain = await view(V);
    const r = await view(V, { generationsRootId: 'nGp' });
    assert.notStrictEqual(r.fp, plain.fp);
    const g = new Map(r.generations.map((x) => [x.id, x]));
    assert.deepStrictEqual(['nGp', 'nVf', 'selfV', 'nB', 'selfM'].map((id) => g.get(id).gen), [0, 1, 2, 2, 2]);
    assert.strictEqual(g.get('nVm').gen, 1);
    assert.strictEqual(g.get('nVm').isDescendant, false);
    assert.ok(g.get('nVf').pairIds.includes('nVm'));
    assert.deepStrictEqual(g.get('selfV').parentIds.sort(), ['nVf', 'nVm']);
    assert.deepStrictEqual([g.get('nGp').hidden, g.get('nVm').isDeceased, g.get('selfV').name], [true, true, 'Vali Karimovich']);
    const nm = await view(V, { generationsRootId: 'nGp', knownFp: r.fp });
    assert.strictEqual(nm.notModified, true);
    const other = await view(V, { generationsRootId: 'nVf', knownFp: r.fp });
    assert.ok(!other.notModified, 'boshqa ildiz — boshqa fp');
  });

  await check('V10 «Мен» тугуни компонентда йўқ — selfMissing', async () => {
    await db.doc('tree_persons/selfQ').set({ fullName: 'Q', componentId: 'cmp_Q', claimedBy: '998903330009', updatedAt: FV.serverTimestamp() });
    await db.doc('users/998903330009').set({ name: 'Qodir', treeComponentId: 'cmp_V', treePersonId: 'selfQ', treeBackfillV: 1 });
    const r = await view('998903330009');
    assert.strictEqual(r.selfMissing, true);
    assert.strictEqual(r.componentId, 'cmp_V');
    assert.ok(r.rows.length >= 7);
    assert.ok(r.rows.every((x) => x.isSelf === false));
  });

  await check('V11 redirect: бирлаштирилган id\'га ишора — кеш қурилганда ҳал қилинади', async () => {
    await db.doc('tree_redirects/nOldDad').set({ to: 'nVf' });
    await db.doc('tree_persons/nC').set({ fullName: 'Kenja', gender: 'male', fatherId: 'nOldDad', componentId: 'cmp_V', ownerUid: V,
      birthDate: day('2000-01-01'), updatedAt: FV.serverTimestamp() });
    const r = await view(V);
    assert.ok(rowOf(r, 'nC'), `nC yo'q: ${JSON.stringify(r.rows.map((x) => x.id))} ${logs.slice(-3).join(' || ')}`);
    assert.strictEqual(rowOf(r, 'nC').code, 'younger_brother', JSON.stringify(rowOf(r, 'nC')));
  });

  await check('V12 янги фойдаланувчи — шажара яратилади, қатор фақат «Мен»', async () => {
    await db.doc(`users/${U}`).set({ name: 'Umid Yangi', phone: `+${U}`, gender: 'male' });
    const r = await view(U);
    assert.strictEqual(r.componentId, `cmp_${U}`);
    assert.strictEqual(r.rows.length, 1);
    assert.deepStrictEqual([r.rows[0].code, r.rows[0].isSelf, r.rows[0].name], ['self', true, 'Umid Yangi']);
    assert.strictEqual((await get(`users/${U}`)).treePersonId, r.selfId);
  });

  await check('V13 катта компонент (2001 тугун) — бир неча бўлак, TREE_COMPONENT_LARGE, кейин notModified ≤ 4 ўқиш', async () => {
    const L = '998903330011';
    await db.doc(`users/${L}`).set({ name: 'Katta Oila', treeComponentId: 'cmp_L', treePersonId: 'L0', treeBackfillV: 1 });
    const long = 'Ism'.padEnd(400, 'x');
    for (let i = 0; i < 2001; i += 400) {
      const b = db.batch();
      for (let j = i; j < Math.min(i + 400, 2001); j++) {
        b.set(db.doc(`tree_persons/L${j}`), { fullName: `${long}${j}`, gender: j % 2 ? 'female' : 'male', componentId: 'cmp_L',
          fatherId: j > 0 ? `L${Math.floor((j - 1) / 3)}` : null, claimedBy: j === 0 ? L : '', updatedAt: FV.serverTimestamp() });
      }
      await b.commit();
    }
    logs = [];
    const r = await view(L);
    assert.strictEqual(r.rows.length, 2001);
    assert.ok(logHas('TREE_COMPONENT_LARGE'), 'log yo\'q');
    const meta = await get('tree_components/cmp_L');
    assert.ok(meta.parts >= 2, `bo'laklar ${meta.parts}`);
    startMeter();
    const r2 = await view(L, { knownFp: r.fp });
    const m = stopMeter();
    assert.strictEqual(r2.notModified, true);
    assert.ok(m.reads <= 4, `o'qishlar ${m.reads}`);
    startMeter();
    const r3 = await view(L);
    const m3 = stopMeter();
    assert.strictEqual(r3.rows.length, 2001);
    assert.strictEqual(m3.nodeDocs, 0);
  });

  const passed = results.filter(Boolean).length;
  console.log(`\n${passed} passed, ${results.length - passed} failed`);
  process.exit(passed === results.length ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
