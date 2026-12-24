/**
 * Насаб дарахти: `ensureMyTree` ва `onRelativePersonWrite` ўқишлари (эга 2026-12-15 «ҳа, албатта») — ҲАҚИҚИЙ
 * index.js экспорти `.run()` орқали, Firestore Emulator устида. ЖАВОБ ВА ЁЗУВЛАР АВВАЛГИДЕК, ўқишлар камаяди.
 *
 *   firebase emulators:exec --only firestore --project demo-w4tree --config <cfg> "node test/tree_ensure_reads_cf.test.js"
 *
 * Ўқиш ҳисоблагичи: `DocumentReference.get` (1), `Firestore.getAll` (сўралган ҳужжатлар сони), `Query.get`
 * (max(1, ҳужжатлар)) — Firestore ҳисоб-китоби каби. Ёзувлар: `WriteBatch.commit` (doc.set ҳам шу орқали).
 *
 * Эски кодга солиштириш (бир марта, қўлда): 6f9a78b8 даги index.js'ни `functions/.w4_old_index.js` қилиб қўйиб,
 * `W4_COMPARE_OLD=1` билан ишга туширилса — бир хил маълумотда иккала нусха чақирилиб, жавоблар ва якуний ҳолат
 * (вақт майдонлари ва янги `treeBackfillV` белгисидан ташқари) `deepStrictEqual` билан солиштирилади.
 * Файлни commit ҚИЛМАНГ.
 *
 * Қулф:
 *   E1 биринчи чақирув (янги фойдаланувчи): жавоб, tree_persons (янги + бўш майдон тўлдириш), кузатувчилар, битта хабар
 *   E2 ўқишлар: қариндошлар рўйхати БИР марта, tree_persons — битта getAll, users/{uid} бир марта; белги ёзилди
 *      («Мен» синхрони — шахсий ёзув + тугун битта getAll, H2 эгалик текшируви 2026-12-24)
 *   E3 иккинчи чақирув: backfill ЙЎҚ (қариндошлар tree_persons'и ўқилмайди — фақат «Мен» тугуни, users/кузатувчиларга
 *      ёзув йўқ), жавоб аввалгидек; профил ўзгармаган — «Мен» синхрони ҳам ёзмайди (S1 diff, 2026-12-24; аввал 2 ёзув)
 *   E4 белги бор — йўқолган тугун тикланмайди (триггер вазифаси); белги версияси паст — тўлиқ backfill
 *   E5 кузатувчи backfill'и узилса — белги ёзилмайди, кейинги чақирув тўлиқ қайта ўтади
 *   E6 мавжуд treeComponentId/treePersonId: users/{uid} қайта ўқилмайди, «Мен» тугуни шу комплектда
 *   R1 onRelativePersonWrite: redirect'лар БИТТА getAll; redirect бор, омон қолган тугун БЕГОНА оилада — ёзилмайди
 *      (2026-12-24, аудит H1; аввал ёзиларди)
 *   R2 redirect йўқ — ўз тугуни, эга/комплект; ота-она redirect орқали; R3 такрор id бир марта ўқилади
 *   C1/C2 (ихтиёрий) эски код билан солиштириш — жавоблар ва ҳолат АЙНАН бир хил, ўқишлар кам
 *      (6f9a78b8 билан; 2026-12-24 дан кейин C2 R1 маълумотида фарқ қилади — хавфсизлик тузатиши)
 */
'use strict';
const assert = require('assert');
const fs = require('fs');
const path = require('path');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-w4tree';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index.js');
const admin = require('firebase-admin');

const db = admin.firestore();

// ── Эски нусха (ихтиёрий) ──
const OLD_FILE = path.join(__dirname, '..', '.w4_old_index.js');
let oldFns = null;
if (process.env.W4_COMPARE_OLD === '1' && fs.existsSync(OLD_FILE)) {
  const realInit = admin.initializeApp.bind(admin);
  admin.initializeApp = (...a) => (admin.apps.length ? admin.app() : realInit(...a));
  oldFns = require(OLD_FILE);
}

// ── Ўқиш/ёзув ҳисоблагичи ──
const meter = { on: false, reads: 0, docGets: [], getAll: [], queries: [], writes: [] };
(() => {
  const DocRef = Object.getPrototypeOf(db.doc('x/y'));
  const QueryProto = Object.getPrototypeOf(Object.getPrototypeOf(db.collection('x')));
  const FsProto = Object.getPrototypeOf(db);
  const BatchProto = Object.getPrototypeOf(db.batch());
  const origDocGet = DocRef.get;
  const origGetAll = FsProto.getAll;
  const origQueryGet = QueryProto.get;
  const origCommit = BatchProto.commit;
  let inDocGet = 0;
  DocRef.get = function patchedDocGet(...a) {
    if (meter.on) { meter.reads += 1; meter.docGets.push(this.path); }
    inDocGet += 1;
    try { return origDocGet.apply(this, a); } finally { inDocGet -= 1; }
  };
  FsProto.getAll = function patchedGetAll(...a) {
    if (meter.on && !inDocGet) {
      const refs = a.filter((x) => x && typeof x.path === 'string' && typeof x.collection === 'function');
      meter.reads += refs.length;
      meter.getAll.push(refs.map((r) => r.path));
    }
    return origGetAll.apply(this, a);
  };
  QueryProto.get = async function patchedQueryGet(...a) {
    const snap = await origQueryGet.apply(this, a);
    if (meter.on) {
      meter.reads += Math.max(1, snap.size);
      meter.queries.push(typeof this.path === 'string'
        ? this.path : `query:${(this._queryOptions && this._queryOptions.collectionId) || '?'}`);
    }
    return snap;
  };
  BatchProto.commit = function patchedCommit(...a) {
    if (meter.on) for (const op of (this._ops || [])) meter.writes.push(op.docPath);
    if (failWrite && (this._ops || []).some((op) => failWrite(op.docPath))) {
      failWrite = null;
      return Promise.reject(new Error('TEST_WRITE_FAILED'));
    }
    return origCommit.apply(this, a);
  };
})();
let failWrite = null; // (docPath) => boolean — E5: бир марта ёзув хатоси
function startMeter() {
  Object.assign(meter, { on: true, reads: 0, docGets: [], getAll: [], queries: [], writes: [] });
}
function stopMeter() {
  meter.on = false;
  return { reads: meter.reads, docGets: [...meter.docGets], getAll: meter.getAll.map((x) => [...x]),
    queries: [...meter.queries], writes: [...meter.writes] };
}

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
  const orig = console.log;
  console.log = () => {};
  try { return await fn(); } finally { console.log = orig; }
};

const O = '998901000001';
const R1 = '998901000011'; // рўйхатдан ўтган, профил тайёр, огоҳлантирилмаган → хабар
const R2 = '998901000012'; // рўйхатдан ўтмаган
const R3 = '998901000013'; // рўйхатдан ўтган, огоҳлантириш бор
const R4 = '998901000014'; // ҳужжат бор, профил тайёр эмас (исм < 2)
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });

async function seed({ existing = false } = {}) {
  await clearEmulator();
  await db.doc(`users/${O}`).set({
    name: 'Ota Test', phone: `+${O}`, gender: 'male',
    ...(existing ? { treeComponentId: 'cmp_X', treePersonId: 'SELFID' } : {}),
  });
  if (existing) {
    await db.doc('tree_persons/SELFID').set({ fullName: 'Ota Test', ownerUid: O, claimedBy: O, componentId: 'cmp_X' });
    await db.doc(`relatives/${O}/people/SELFID`).set({ fullName: 'Ota Test', isSelf: true, relationDegree: 'Мен' });
  }
  await db.doc(`users/${R1}`).set({ name: 'Aziz' });
  await db.doc(`users/${R3}`).set({ name: 'Vali' });
  await db.doc(`users/${R4}`).set({ name: 'X' });
  await db.doc(`users/${O}/relative_join_alerts/${R3}`).set({ type: 'owner_notified', targetPhone: R3 });
  const p = (id, d) => db.doc(`relatives/${O}/people/${id}`).set(d);
  await p('pA', { fullName: 'Aziz aka', phone: R1, gender: 'male', fatherId: 'pF' });
  await p('pB', { fullName: 'Bobur', phone: R2 });
  await p('pC', { fullName: 'Vali', phone: `+${R3}` });
  await p('pD', { fullName: 'Dup', phone: R1.slice(3) }); // R1 нинг 9 хонали шакли — бир хабар
  await p('pE', { fullName: 'Eski', photoUrl: 'u1', gender: 'female' });
  await p('pF', { fullName: 'Ota-ota', gender: 'male' });
  await p('pG', { fullName: 'Tayyor emas', phone: R4 });
  await p('pH', { fullName: 'O\'zim raqami', phone: O });
  // Мавжуд тугунлар: pE — бўш майдонлар тўлдирилади (photoUrl 'old' ўзгармайди), pF — тенг, ёзув йўқ.
  await db.doc('tree_persons/pE').set({ fullName: '', photoUrl: 'old', gender: '', ownerUid: O, componentId: 'cmp_O' });
  await db.doc('tree_persons/pF').set({
    fullName: 'Ota-ota', photoUrl: '', photoPath: '', gender: 'male', birthDate: null,
    fatherId: null, motherId: null, spouseId: null, ownerUid: O, componentId: 'cmp_O',
  });
}

const STRIP = new Set(['createdAt', 'updatedAt', 'notifiedAt', 'treeMigratedAt', 'treeBackfillV']);
function norm(v, selfId) {
  if (Array.isArray(v)) return v.map((x) => norm(x, selfId));
  if (v && typeof v === 'object') {
    if (typeof v.toMillis === 'function') return `TS:${v.toMillis()}`;
    const out = {};
    for (const k of Object.keys(v).sort()) if (!STRIP.has(k)) out[k] = norm(v[k], selfId);
    return out;
  }
  return typeof v === 'string' && selfId ? v.split(selfId).join('SELF') : v;
}
async function snapshot(selfId) {
  const col = async (q) => {
    const s = await q.get();
    return s.docs.map((d) => [d.ref.path.split(selfId || '\u0000').join('SELF'), norm(d.data(), selfId)])
      .sort((a, b) => a[0].localeCompare(b[0]));
  };
  const user = await db.doc(`users/${O}`).get();
  const news = (await db.collection('admin_news').get()).docs.map((d) => JSON.stringify(norm(d.data(), selfId))).sort();
  return {
    user: norm(user.data(), selfId),
    treePersons: await col(db.collection('tree_persons')),
    people: await col(db.collection(`relatives/${O}/people`)),
    watchers: await col(db.collectionGroup('entries')),
    alerts: await col(db.collection(`users/${O}/relative_join_alerts`)),
    news,
  };
}

/** Сценарий: seed → 1-чақирув → ҳолат → 2-чақирув → ҳолат (ўлчов билан). */
async function scenario(impl, opts = {}) {
  await seed(opts);
  startMeter();
  const r1 = await quiet(() => impl.ensureMyTree.run({}, ctxOf(O)));
  const m1 = stopMeter();
  const s1 = await snapshot(r1.personId);
  startMeter();
  const r2 = await quiet(() => impl.ensureMyTree.run({}, ctxOf(O)));
  const m2 = stopMeter();
  const s2 = await snapshot(r1.personId);
  return { r1, r2, s1, s2, m1, m2 };
}

const countPrefix = (list, prefix) => list.filter((p) => p.startsWith(prefix)).length;
const flatGetAll = (m) => m.getAll.flat();

async function main() {
  const fresh = await scenario(fns);
  const selfId = fresh.r1.personId;

  await check('E1 1-chaqiruv: javob; tree_persons yangi + bo\'sh maydon to\'ldirildi; kuzatuvchilar; BITTA xabar', async () => {
    assert.deepStrictEqual({ ...fresh.r1, personId: 'SELF' },
      { ok: true, componentId: `cmp_${O}`, personId: 'SELF', migrated: 7, relativesRegisteredNotified: 1 });
    const tp = Object.fromEntries(fresh.s1.treePersons);
    for (const id of ['pA', 'pB', 'pC', 'pD', 'pG', 'pH']) {
      assert.strictEqual(tp[`tree_persons/${id}`].ownerUid, O, id);
      assert.strictEqual(tp[`tree_persons/${id}`].componentId, `cmp_${O}`, id);
    }
    assert.strictEqual(tp['tree_persons/pA'].fatherId, 'pF');
    assert.deepStrictEqual([tp['tree_persons/pE'].fullName, tp['tree_persons/pE'].gender, tp['tree_persons/pE'].photoUrl],
      ['Eski', 'female', 'old']);
    assert.strictEqual(tp['tree_persons/SELF'].fullName, 'Ota Test');
    assert.deepStrictEqual(fresh.s1.watchers.map((w) => w[0]), [
      `relative_phone_watchers/${R1}/entries/${O}_pA`, `relative_phone_watchers/${R1}/entries/${O}_pD`,
      `relative_phone_watchers/${R2}/entries/${O}_pB`, `relative_phone_watchers/${R3}/entries/${O}_pC`,
      `relative_phone_watchers/${R4}/entries/${O}_pG`,
    ]);
    assert.deepStrictEqual(fresh.s1.alerts.map((a) => a[0]),
      [`users/${O}/relative_join_alerts/${R1}`, `users/${O}/relative_join_alerts/${R3}`]);
    assert.strictEqual(fresh.s1.alerts[0][1].personId, 'pA');
    assert.strictEqual(fresh.s1.news.length, 1);
    const u = (await db.doc(`users/${O}`).get()).data();
    assert.deepStrictEqual([u.treeComponentId, u.treePersonId, u.treeBackfillV, !!u.treeMigratedAt],
      [`cmp_${O}`, selfId, 1, true]);
  });

  await check('E2 1-chaqiruv o\'qishlari: ro\'yxat BIR marta, tree_persons bitta getAll, users/{uid} qayta o\'qilmaydi', async () => {
    const m = fresh.m1;
    assert.strictEqual(m.queries.filter((q) => q.endsWith(`relatives/${O}/people`)).length, 1, m.queries.join(', '));
    assert.strictEqual(countPrefix(m.docGets, 'tree_persons/'), 0, 'tree_persons alohida get');
    const treeGetAlls = m.getAll.filter((g) => g.some((p) => p.startsWith('tree_persons/')));
    // «Мен» синхрони: шахсий ёзув + тугун БИТТА getAll'да (H2 эгалик текшируви, эга 2026-12-24 «буни чекла»;
    // аввал шахсий ёзув алоҳида get эди — сўровлар сони ўзгармади, +1 ҳужжат).
    assert.deepStrictEqual(treeGetAlls[0].map((p) => p.split(selfId).join('SELF')),
      [`relatives/${O}/people/SELF`, 'tree_persons/SELF']);
    assert.strictEqual(treeGetAlls.length, 2);
    assert.strictEqual(treeGetAlls[1].length, 9); // 8 ta qarindosh + «Мен»
    // users/{O}: ensureMyTree 1 + xabar yuborish (notifyUserInApp, fcmToken) 1 — «Мен» sinxroni qayta o'qimaydi.
    assert.strictEqual(m.docGets.filter((p) => p === `users/${O}`).length, 2, m.docGets.join(', '));
    // Ogohlantirishlar: bitta getAll (R1, R2, R3, R4); users: ochiqlari bitta getAll (R1, R2, R4).
    const alertGets = m.getAll.filter((g) => g.some((p) => p.includes('/relative_join_alerts/')));
    assert.deepStrictEqual(alertGets.map((g) => g.length), [4]);
    console.log(`   1-chaqiruv: o'qish=${m.reads}, yozuv=${m.writes.length}`);
  });

  await check('E3 2-chaqiruv: backfill YO\'Q - tree_persons o\'qilmaydi, users/kuzatuvchilarga yozuv yo\'q; javob avvalgidek', async () => {
    assert.deepStrictEqual({ ...fresh.r2, personId: 'SELF' },
      { ok: true, componentId: `cmp_${O}`, personId: 'SELF', migrated: 0, relativesRegisteredNotified: 0 });
    const m = fresh.m2;
    // Фақат «Мен» тугуни (H2 эгалик текшируви, эга 2026-12-24) — қариндошлар тугунлари ўқилмайди.
    assert.strictEqual(countPrefix(m.docGets, 'tree_persons/'), 0);
    assert.deepStrictEqual(flatGetAll(m).filter((p) => p.startsWith('tree_persons/')).map((p) => p.split(selfId).join('SELF')),
      ['tree_persons/SELF']);
    assert.strictEqual(m.writes.filter((p) => p === `users/${O}` || p.startsWith('relative_phone_watchers/')).length, 0,
      m.writes.join(', '));
    // Профил ўзгармаган — «Мен» синхрони ҲЕЧ НАРСА ёзмайди (S1 syncSelf diff, эга 2026-12-24 «розиман»; аввал ҳар
    // чақирувда relatives/{O}/people/{self} + tree_persons/{self} `updatedAt` билан қайта ёзиларди ва триггер ишларди).
    assert.deepStrictEqual(m.writes, []);
    // users/O 1 + «Мен» 2 (шахсий ёзув + тугун, битта getAll) + ro'yxat 9 + ogohlantirish 4 + users (R2, R4) 2 = 18
    // + 1: узилган claim'ни давом эттириш сўрови (`tree_link_invites` toUid+claiming, бўш натижа = 1 ўқиш; S1 §10.3
    // PROPOSED, эга 2026-12-24 «розиман»).
    assert.strictEqual(m.reads, 19, JSON.stringify(m));
    assert.deepStrictEqual(m.queries.filter((q) => q.includes('tree_link_invites')).length, 1, m.queries.join(', '));
    assert.deepStrictEqual(norm(fresh.s2), norm(fresh.s1));
    console.log(`   2-chaqiruv: o'qish=${m.reads}, yozuv=${m.writes.length}`);
  });

  await check('E4 belgi bor - yo\'qolgan tugun tiklanmaydi (trigger vazifasi); versiya past - to\'liq backfill', async () => {
    await db.doc('tree_persons/pB').delete();
    const r = await quiet(() => fns.ensureMyTree.run({}, ctxOf(O)));
    assert.strictEqual(r.migrated, 0);
    assert.strictEqual((await db.doc('tree_persons/pB').get()).exists, false);
    await db.doc(`users/${O}`).set({ treeBackfillV: 0 }, { merge: true });
    const r2 = await quiet(() => fns.ensureMyTree.run({}, ctxOf(O)));
    assert.strictEqual(r2.migrated, 1);
    assert.strictEqual((await db.doc('tree_persons/pB').get()).data().fullName, 'Bobur');
    assert.strictEqual((await db.doc(`users/${O}`).get()).data().treeBackfillV, 1);
  });

  await check('E5 kuzatuvchi backfill\'i uzilsa - belgi yozilmaydi; keyingi chaqiruv to\'liq qayta o\'tadi', async () => {
    await seed();
    failWrite = (p) => p.startsWith(`relative_phone_watchers/${R2}/`);
    await assert.rejects(quiet(() => fns.ensureMyTree.run({}, ctxOf(O))), /TEST_WRITE_FAILED/);
    const u1 = (await db.doc(`users/${O}`).get()).data();
    assert.strictEqual(u1.treeBackfillV, undefined);
    assert.ok(u1.treePersonId, 'treePersonId avvalgidek backfill\'dan keyin yozilgan');
    const r = await quiet(() => fns.ensureMyTree.run({}, ctxOf(O)));
    assert.strictEqual(r.migrated, 0); // tugunlar 1-urinishda yozilgan
    assert.strictEqual((await db.doc(`users/${O}`).get()).data().treeBackfillV, 1);
    assert.ok((await db.doc(`relative_phone_watchers/${R2}/entries/${O}_pB`).get()).exists);
  });

  const existing = await scenario(fns, { existing: true });
  await check('E6 mavjud treeComponentId/treePersonId: users/{uid} qayta o\'qilmaydi, «Мен» shu komponentda', async () => {
    assert.deepStrictEqual(existing.r1,
      { ok: true, componentId: 'cmp_X', personId: 'SELFID', migrated: 7, relativesRegisteredNotified: 1 });
    assert.strictEqual(existing.m2.docGets.filter((p) => p === `users/${O}`).length, 1, existing.m2.docGets.join(', '));
    const self = (await db.doc('tree_persons/SELFID').get()).data();
    assert.deepStrictEqual([self.componentId, self.fullName, self.gender], ['cmp_X', 'Ota Test', 'male']);
    // Yangi tugunlar mavjud komponentda (avvalgidek).
    assert.strictEqual((await db.doc('tree_persons/pA').get()).data().componentId, 'cmp_X');
  });

  // ── onRelativePersonWrite ──
  const snapOf = (d) => ({ exists: d != null, data: () => d });
  const runWrite = (impl, pid, data) => impl.onRelativePersonWrite.run(
    { before: snapOf(null), after: snapOf(data) }, { params: { uid: O, pid } });
  async function triggerScenario(impl) {
    await clearEmulator();
    await db.doc(`users/${O}`).set({ name: 'Ota Test', treeComponentId: 'cmp_T' });
    await db.doc('tree_redirects/pR').set({ to: 'S1' });
    await db.doc('tree_redirects/fOld').set({ to: 'fNew' });
    await db.doc('tree_persons/S1').set({ fullName: 'Survivor', ownerUid: 'boshqa', claimedBy: 'boshqa', componentId: 'cmp_B' });
    const out = {};
    startMeter();
    await runWrite(impl, 'pR', { fullName: 'R', fatherId: 'fOld', motherId: 'm1', spouseId: null });
    out.m1 = stopMeter();
    startMeter();
    await runWrite(impl, 'pN', { fullName: 'N', fatherId: 'pR', gender: 'female' });
    out.m2 = stopMeter();
    startMeter();
    await runWrite(impl, 'pQ', { fullName: 'Q', fatherId: 'fOld', motherId: 'fOld', spouseId: 'pN' });
    out.m3 = stopMeter();
    out.nodes = (await db.collection('tree_persons').get()).docs.map((d) => [d.id, norm(d.data())])
      .sort((a, b) => a[0].localeCompare(b[0]));
    return out;
  }
  const trig = await triggerScenario(fns);
  const node = (id) => (trig.nodes.find((n) => n[0] === id) || [])[1];

  // 2026-12-24 (эга «буни чекла», аудит H1): S1 — БОШҚА оиланинг (cmp_B ≠ cmp_T) тугуни; аввал унга ёзиларди
  // (redirect орқали бегона тугунни ўзгартириш), энди ёзилмайди. Оила ичидаги redirect — tree_security_cf L2.
  await check('R1 redirect bor: BITTA getAll (3 id); omon qolgan tugun BEGONA oilada - yozilmaydi', async () => {
    assert.deepStrictEqual(trig.m1.getAll, [['tree_redirects/pR', 'tree_redirects/fOld', 'tree_redirects/m1']]);
    assert.strictEqual(countPrefix(trig.m1.docGets, 'tree_redirects/'), 0);
    // Мавжуд тугун + ёзувчининг оиласи (тугун бошқа одамники бўлгани учун) — эгалик текшируви.
    assert.deepStrictEqual(trig.m1.docGets, ['tree_persons/S1', `users/${O}`]);
    assert.deepStrictEqual(trig.m1.writes, []);
    const s1 = node('S1');
    assert.deepStrictEqual([s1.fullName, s1.fatherId, s1.motherId, s1.spouseId, s1.ownerUid, s1.componentId, s1.claimedBy],
      ['Survivor', undefined, undefined, undefined, 'boshqa', 'cmp_B', 'boshqa']);
    assert.strictEqual(node('pR'), undefined);
  });

  await check('R2 redirect yo\'q: o\'z tuguni, ega/komponent; otasi redirect orqali (pR → S1)', async () => {
    assert.deepStrictEqual(trig.m2.getAll, [['tree_redirects/pN', 'tree_redirects/pR']]);
    const n = node('pN');
    assert.deepStrictEqual([n.fullName, n.gender, n.fatherId, n.motherId, n.spouseId, n.ownerUid, n.componentId],
      ['N', 'female', 'S1', null, null, O, 'cmp_T']);
  });

  await check('R3 takror id (ota = ona) bir marta o\'qiladi, ikkalasi ham redirect qilinadi', async () => {
    assert.deepStrictEqual(trig.m3.getAll, [['tree_redirects/pQ', 'tree_redirects/fOld', 'tree_redirects/pN']]);
    const q = node('pQ');
    assert.deepStrictEqual([q.fatherId, q.motherId, q.spouseId], ['fNew', 'fNew', 'pN']);
  });

  await check('C1 (ixtiyoriy) eski ensureMyTree bilan solishtirish - javoblar va holat AYNAN bir xil, o\'qish kam', async () => {
    if (!oldFns) { console.log('   (W4_COMPARE_OLD yo\'q - o\'tkazildi)'); return; }
    for (const opts of [{}, { existing: true }]) {
      const n = opts.existing ? existing : await scenario(fns, opts);
      const o = await scenario(oldFns, opts);
      const strip = (r) => ({ ...r, personId: r.personId === 'SELFID' ? 'SELFID' : 'SELF' }); // yangi id tasodifiy
      assert.deepStrictEqual(strip(n.r1), strip(o.r1));
      assert.deepStrictEqual(strip(n.r2), strip(o.r2));
      assert.deepStrictEqual(n.s1, o.s1);
      assert.deepStrictEqual(n.s2, o.s2);
      assert.ok(n.m1.reads <= o.m1.reads && n.m2.reads < o.m2.reads, `${n.m1.reads}/${o.m1.reads} ${n.m2.reads}/${o.m2.reads}`);
      assert.ok(n.m2.writes.length < o.m2.writes.length);
      console.log(`   ${opts.existing ? 'mavjud' : 'yangi'}: 1-chaqiruv o'qish ${o.m1.reads} → ${n.m1.reads}, yozuv ${o.m1.writes.length} → ${n.m1.writes.length}; ` +
        `2-chaqiruv o'qish ${o.m2.reads} → ${n.m2.reads}, yozuv ${o.m2.writes.length} → ${n.m2.writes.length}`);
    }
  });

  await check('C2 (ixtiyoriy) eski onRelativePersonWrite bilan solishtirish - tugunlar AYNAN bir xil', async () => {
    if (!oldFns) { console.log('   (W4_COMPARE_OLD yo\'q - o\'tkazildi)'); return; }
    const o = await triggerScenario(oldFns);
    assert.deepStrictEqual(trig.nodes, o.nodes);
    console.log(`   o'qishlar: ${[o.m1, o.m2, o.m3].map((m) => m.reads).join('/')} → ${[trig.m1, trig.m2, trig.m3].map((m) => m.reads).join('/')}; ` +
      `chaqiruvlar: ${[o.m1, o.m2, o.m3].map((m) => m.docGets.length + m.getAll.length).join('/')} → ` +
      `${[trig.m1, trig.m2, trig.m3].map((m) => m.docGets.length + m.getAll.length).join('/')}`);
  });

  await clearEmulator();
  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
