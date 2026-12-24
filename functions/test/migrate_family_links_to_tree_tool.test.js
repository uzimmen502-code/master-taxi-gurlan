/**
 * FamilyLinks → шажара: CLI миграция воситаси ва respond() hook'и (S1 §10.5, §12, §16 T-MIG; эга 2026-12-24 «розиман»,
 * «ҳа, албатта бошла») — Firestore Emulator устида; триггерлар ([drain]) каскад тинчигунча эмуляция қилинади.
 *
 *   firebase emulators:exec --only firestore --project demo-family-s1-link --config <scratch>/firebase.json
 *     "node <abs>/functions/test/migrate_family_links_to_tree_tool.test.js"
 *
 * Қулф:
 *   M1  --count ва DRY RUN — 0 ёзув (ҳамма ҳужжатлар updateTime ўзгармайди), режа синфлари
 *   M2  ҳар 7 муносабат (ота, она, ака-ука, опа-сингил, ўғил, қиз, турмуш ўртоғи) жойлашади; verify 0 фарқ; E рўйхатидаги
 *       I ёзуви (dE) I «Мен»ига бирлашади (эслатма учун ёзув кўчади, linkPairKey сақланади); бонус берилмайди
 *   M3  конфликтлар — ёзувсиз: CONFLICT_SLOT (слотда бошқа одам), CONFLICT_SPOUSE, CONFLICT_GENDER, CONFLICT_CLAIMED;
 *       слотдаги ўша одам (исм+жинс) — бирлаштирилади
 *   M4  тасдиқланмаган рақам → WAITING_PHONE (Q5), тузилма ёзилмайди
 *   M5  қайта юриш — 0 ўзгариш; --resume охирги жуфтдан давом этади
 *   M6  --rollback-run тиклайди (компонентлар, E «Мен»и, dE ёзуви); қайта --apply яна жойлаштиради
 *   M7  respond() hook: иккала рақам тасдиқланган — шажарага ёзилади; тасдиқланмаган — waiting_phone; respond жавоби ўзгармайди
 *   M8  --restore (охирги чора): claim accepted бўлса рад (F7) — аввал --rollback-run, кейин тиклайди; production'да
 *       --apply --confirm-production'сиз рад
 *   Аудит тузатишлари (fixer 2026-12-24; асос 1f8ffcf2'да қизил):
 *   M9  F6 узилиш: claim осилса ensureMyTree давом эттиради (бонус йўқ); claim'дан кейин узилса treePlacement in_progress
 *       + historyId, қайта юриш қолган қадамларни бажаради, --rollback-run ҳаммасини қайтаради
 *   M10 F8 mergeSlot rollback аввалдан бор keep ёзувини ўчирмайди, ютилган ёзувни тўлиқ тиклайди
 *   M11 F10 LINK_ONLY: claim муваффақиятсиз — яратилган тугун ўчади, қайта юриш ортиқча нусха қилмайди
 *   M12 F3 hook чегараси тарихни ҳам ҳисоблайди — COMPONENT_LARGE → queued
 */
'use strict';
const assert = require('assert');
const fs = require('fs');
const path = require('path');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:19530';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-family-s1-link';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');
const PROJECT = process.env.GCLOUD_PROJECT;

const fns = require('../index.js');
const admin = require('firebase-admin');
const tool = require('../tools/migrate_family_links_to_tree');

const db = admin.firestore();
const TS = admin.firestore.Timestamp;
const FV = admin.firestore.FieldValue;
const deps = tool.makeDeps(PROJECT, { admin });

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e && e.stack ? e.stack.split('\n').slice(0, 5).join(' | ') : e}`);
  }
};
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
let logs = [];
async function run(fn) {
  const orig = { log: console.log, warn: console.warn, error: console.error };
  const grab = (...a) => { logs.push(a.map((x) => (typeof x === 'string' ? x : JSON.stringify(x))).join(' ')); };
  console.log = grab; console.warn = grab; console.error = grab;
  try { return await fn(); } finally { Object.assign(console, orig); }
}
const get = async (p) => { const s = await db.doc(p).get(); return s.exists ? s.data() : undefined; };
const snapOf = (d, id) => ({ exists: d != null, id, data: () => d });
const VERIFIED = (p) => ({ phoneVerified: true, phoneVerifiedPhone: p, phoneVerifiedMethod: 'telegram_contact' });
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });

// ── Триггер эмуляцияси ──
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
  let before = prev;
  for (let rounds = 1; ; rounds += 1) {
    const cur = await peopleState();
    const changed = [];
    for (const [p, v] of cur) { const o = before.get(p); if (!o || o.ut !== v.ut) changed.push([p, o || null, v]); }
    for (const [p, o] of before) if (!cur.has(p)) changed.push([p, o, null]);
    if (!changed.length) return rounds - 1;
    if (rounds > 6) throw new Error(`trigger sikli: ${changed.map((c) => c[0]).join(', ')}`);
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
  const r = await run(action);
  await drain(prev);
  return r;
}
/// Ҳамма ҳужжатлар → updateTime (0 ёзув текшируви).
async function allDocs() {
  const out = new Map();
  const walk = async (ref) => {
    const cols = await ref.listCollections();
    for (const c of cols) {
      const s = await c.get();
      for (const d of s.docs) {
        out.set(d.ref.path, d.updateTime.toMillis() * 1e6 + (d.updateTime.nanoseconds % 1e6));
        await walk(d.ref);
      }
    }
  };
  await walk(db);
  return out;
}
const sameDocs = (a, b) => a.size === b.size && [...a].every(([k, v]) => b.get(k) === v);
const place = (args) => pump(() => tool.runPlace(deps, { project: PROJECT, ...args }));

const REVERSE = { father: 'son', mother: 'son', brother: 'brother', sister: 'brother', son: 'father', daughter: 'father', spouse: 'spouse' };
const GENDER_OF = { father: 'male', mother: 'female', brother: 'male', sister: 'female', son: 'male', daughter: 'female', spouse: 'female' };
let seq = 0;
/// FamilyLinks чиқиши каби жуфт (I = эркак, E — rel бўйича): иккала шажара (I: cmp_I, E: cmp_E), I рўйхатида E ёзуви
/// (dI + тугун), E рўйхатида I ёзуви (dE + тугун, linkPairKey). Қайтаради: { I, E, pk, sI, sE, dI, dE }.
async function seedPair(rel, { eGender = GENDER_OF[rel], verified = true, noDI = false } = {}) {
  seq += 1;
  const I = `99890770${String(seq).padStart(3, '0')}1`;
  const E = `99890770${String(seq).padStart(3, '0')}2`;
  const pk = [I, E].sort().join('_');
  const w = (p, d) => db.doc(p).set(d);
  const n = (id, d) => w(`tree_persons/${id}`, { fullName: '', photoUrl: '', photoPath: '', gender: '', birthDate: null, fatherId: null,
    motherId: null, spouseId: null, updatedAt: FV.serverTimestamp(), ...d });
  const sI = `sI${seq}`;
  const sE = `sE${seq}`;
  const dI = `dI${seq}`;
  const dE = `dE${seq}`;
  const spouse = rel === 'spouse';
  await w(`users/${I}`, { name: `Ilhom${seq} Karimov`, gender: 'male', treeComponentId: `cmp_${I}`, treePersonId: sI, treeBackfillV: 1, ...VERIFIED(I) });
  await w(`users/${E}`, { name: `Erkin${seq}`, gender: eGender, treeComponentId: `cmp_${E}`, treePersonId: sE, treeBackfillV: 1,
    ...(verified ? VERIFIED(E) : {}) });
  await n(sI, { fullName: `Ilhom${seq} Karimov`, gender: 'male', claimedBy: I, ownerUid: I, createdBy: I, componentId: `cmp_${I}`,
    spouseId: spouse ? dI : null });
  await w(`relatives/${I}/people/${sI}`, { fullName: `Ilhom${seq} Karimov`, isSelf: true, relationDegree: 'Мен', gender: 'male', spouseId: spouse ? dI : null });
  await n(sE, { fullName: `Erkin${seq}`, gender: eGender, claimedBy: E, ownerUid: E, createdBy: E, componentId: `cmp_${E}`, spouseId: spouse ? dE : null });
  await w(`relatives/${E}/people/${sE}`, { fullName: `Erkin${seq}`, isSelf: true, relationDegree: 'Мен', gender: eGender, spouseId: spouse ? dE : null });
  if (!noDI) {
    await n(dI, { fullName: `Erkin${seq}`, ownerUid: I, componentId: `cmp_${I}`, spouseId: spouse ? sI : null });
    await w(`relatives/${I}/people/${dI}`, { fullName: `Erkin${seq}`, relationDegree: rel, phone: `+${E}`, linkPairKey: pk, spouseId: spouse ? sI : null });
  }
  await n(dE, { fullName: `Ilhom${seq}`, ownerUid: E, componentId: `cmp_${E}`, spouseId: spouse ? sE : null });
  await w(`relatives/${E}/people/${dE}`, { fullName: `Ilhom${seq}`, relationDegree: REVERSE[rel], linkPairKey: pk, notes: 'E eslatmasi',
    spouseId: spouse ? sE : null });
  const kind = spouse ? 'spouse' : 'relative';
  await w(`family_invites/${I}_${E}`, { kind, relation: rel, reverse: REVERSE[rel], fromKey: I, toKey: E, fromUid: I, toUid: E, pairKey: pk,
    name: `Erkin${seq}`, personId: noDI ? '' : dI, status: 'accepted' });
  await w(`family_links/${pk}`, { keys: [I, E].sort(), kind, rel: { [I]: rel, [E]: REVERSE[rel] }, status: 'active', inviteId: `${I}_${E}` });
  return { I, E, pk, sI, sE, dI, dE };
}
const relOf = async (p) => {
  const uI = await get(`users/${p.I}`);
  const uE = await get(`users/${p.E}`);
  const a = await get(`tree_persons/${uI.treePersonId}`);
  const b = await get(`tree_persons/${uE.treePersonId}`);
  return require('../tree_fl_place').structuralRel({ id: uI.treePersonId, ...a }, { id: uE.treePersonId, ...b });
};

async function main() {
  await check('M1 --count va DRY RUN - 0 yozuv; reja sinflari', async () => {
    await clearEmulator();
    const p1 = await seedPair('father');
    const p2 = await seedPair('spouse');
    const before = await allDocs();
    const c = await run(() => tool.runCount(deps));
    assert.deepStrictEqual([c.activeFamilyLinks, c.pendingTreeInvites, c.phoneVerifiedUsers], [2, 0, 4]);
    assert.ok(c.treePersons >= 8);
    const r = await place({});
    assert.deepStrictEqual([r.apply, r.total, r.byClass.CLAIM], [false, 2, 2], JSON.stringify(r));
    assert.ok(sameDocs(before, await allDocs()), 'DRY RUN hech narsa yozmadi');
    assert.strictEqual((await get(`family_links/${p1.pk}`)).treePlacement, undefined);
    assert.ok(p2.pk);
  });

  await check('M2 har 7 munosabat joylashadi; verify 0 farq; dE I «Мен»iga birlashadi; bonus yo\'q', async () => {
    await clearEmulator();
    const pairs = {};
    for (const rel of ['father', 'mother', 'brother', 'sister', 'son', 'daughter', 'spouse']) pairs[rel] = await seedPair(rel);
    await db.doc('incentive_grants/pre1').set({ programId: 'relative_link', amount: 1 });
    const g0 = (await db.collection('incentive_grants').get()).size;
    const r = await place({ apply: true });
    assert.strictEqual(r.byStatus.placed, 7, JSON.stringify(r.rows));
    const want = { father: 'father', mother: 'mother', brother: 'sibling', sister: 'sibling', son: 'child', daughter: 'child', spouse: 'spouse' };
    for (const [rel, p] of Object.entries(pairs)) {
      assert.strictEqual(await relOf(p), want[rel], rel);
      const tpl = (await get(`family_links/${p.pk}`)).treePlacement;
      assert.deepStrictEqual([tpl.status, tpl.runId, tpl.historyIds.length >= 2], ['placed', r.runId, true], rel);
      // X (dI) омон қолди ва E'ники; E «Мен»и (sE) dI'га ўтди; I'нинг CRM ёзуви қолди.
      const uE = await get(`users/${p.E}`);
      assert.deepStrictEqual([uE.treePersonId, uE.treeComponentId], [p.dI, `cmp_${p.I}`], rel);
      assert.strictEqual((await get(`relatives/${p.I}/people/${p.dI}`)).phone, `+${p.E}`, rel);
      // E рўйхатидаги I ёзуви (dE) I «Мен»ига кўчди — linkPairKey ва эслатма сақланди; dE тугуни йўқ, redirect бор.
      const moved = await get(`relatives/${p.E}/people/${p.sI}`);
      assert.deepStrictEqual([moved && moved.linkPairKey, moved && moved.notes], [p.pk, 'E eslatmasi'], rel);
      assert.strictEqual(await get(`relatives/${p.E}/people/${p.dE}`), undefined, rel);
      assert.strictEqual(await get(`tree_persons/${p.dE}`), undefined, rel);
      assert.strictEqual((await get(`tree_redirects/${p.dE}`)).to, p.sI, rel);
      assert.strictEqual((await get(`tree_link_invites/fl_${p.pk}`)).status, 'accepted', rel);
      assert.strictEqual((await get(`tree_link_invites/fl_${p.pk}`)).bonus.state, 'skipped', rel);
    }
    assert.strictEqual((await db.collection('incentive_grants').get()).size, g0, 'bonus berilmadi');
    const v = await run(() => tool.runVerify(deps, { project: PROJECT }));
    assert.deepStrictEqual([v.checked, v.bad], [7, 0], JSON.stringify(v.rows));
    // Ака-ука: умумий placeholder ота; турмуш ўртоғи: иккала spouseId.
    const b = pairs.brother;
    const fI = (await get(`tree_persons/${b.sI}`)).fatherId;
    assert.ok(fI && (await get(`tree_persons/${fI}`)).isPlaceholder === true);
    const s = pairs.spouse;
    assert.deepStrictEqual([(await get(`tree_persons/${s.sI}`)).spouseId, (await get(`tree_persons/${s.dI}`)).spouseId], [s.dI, s.sI]);
    assert.ok(!logs.some((l) => l.includes('placeFamilyLink') && /\d{12}/.test(l)), 'log telefonsiz');
  });

  await check('M3 konfliktlar - yozuvsiz (SLOT, SPOUSE, GENDER, CLAIMED); slotdagi o\'sha odam - birlashtiriladi', async () => {
    await clearEmulator();
    const slot = await seedPair('father');
    await db.doc('tree_persons/zF').set({ fullName: 'Boshqa Ota', gender: 'male', componentId: `cmp_${slot.I}`, ownerUid: slot.I });
    await db.doc(`tree_persons/${slot.sI}`).set({ fatherId: 'zF' }, { merge: true });
    const sp = await seedPair('spouse');
    await db.doc('tree_persons/zW').set({ fullName: 'Boshqa Xotin', gender: 'female', componentId: `cmp_${sp.I}`, ownerUid: sp.I });
    await db.doc(`tree_persons/${sp.sI}`).set({ spouseId: 'zW' }, { merge: true });
    const gen = await seedPair('father', { eGender: 'female' });
    const cl = await seedPair('son');
    await db.doc(`tree_persons/${cl.dI}`).set({ claimedBy: '998900000000' }, { merge: true });
    const before = await allDocs();
    const r = await place({ apply: true });
    const cls = Object.fromEntries(r.rows.map((x) => [x.pairKey, x.cls]));
    assert.deepStrictEqual([cls[slot.pk], cls[sp.pk], cls[gen.pk], cls[cl.pk]],
      ['CONFLICT_SLOT', 'CONFLICT_SPOUSE', 'CONFLICT_GENDER', 'CONFLICT_CLAIMED'], JSON.stringify(r.rows));
    const after = await allDocs();
    for (const [k, v] of after) {
      if (k.startsWith('family_links/')) continue; // фақат treePlacement (конфликт рўйхати)
      assert.strictEqual(before.get(k), v, `o'zgardi: ${k}`);
    }
    assert.strictEqual((await get(`family_links/${slot.pk}`)).treePlacement.status, 'conflict');
    // Слотда ўша одам (исм + жинс) — бирлаштирилади.
    await clearEmulator();
    const m = await seedPair('father');
    await db.doc('tree_persons/zSame').set({ fullName: `Erkin${seq}`, gender: 'male', componentId: `cmp_${m.I}`, ownerUid: m.I });
    await db.doc(`relatives/${m.I}/people/zSame`).set({ fullName: `Erkin${seq}`, relationDegree: 'Ота', notes: 'I izohi' });
    await db.doc(`tree_persons/${m.sI}`).set({ fatherId: 'zSame' }, { merge: true });
    const r2 = await place({ apply: true });
    assert.strictEqual(r2.byStatus.placed, 1, JSON.stringify(r2.rows));
    assert.strictEqual((await get(`tree_persons/${m.sI}`)).fatherId, m.dI);
    assert.strictEqual(await get('tree_persons/zSame'), undefined);
    assert.strictEqual((await get(`relatives/${m.I}/people/${m.dI}`)).notes, 'I izohi', 'I CRM izohi saqlandi');
  });

  await check('M4 tasdiqlanmagan raqam -> WAITING_PHONE (Q5), tuzilma yozilmaydi', async () => {
    await clearEmulator();
    const p = await seedPair('brother', { verified: false });
    const r = await place({ apply: true });
    assert.deepStrictEqual([r.rows[0].status, r.rows[0].cls], ['waiting_phone', 'WAITING_PHONE']);
    assert.strictEqual((await get(`users/${p.E}`)).treeComponentId, `cmp_${p.E}`);
    assert.strictEqual((await get(`family_links/${p.pk}`)).treePlacement.status, 'waiting_phone');
  });

  await check('M5 qayta yurish - 0 o\'zgarish; --resume oxirgi juftdan davom', async () => {
    await clearEmulator();
    const a = await seedPair('father');
    const b = await seedPair('mother');
    const r1 = await place({ apply: true, limit: 1 });
    assert.strictEqual(r1.total, 1);
    const r2 = await place({ apply: true, resume: true });
    assert.deepStrictEqual([r2.runId, r2.total, r2.byStatus.placed], [r1.runId, 1, 1], JSON.stringify(r2));
    const before = await allDocs();
    const r3 = await place({ apply: true });
    assert.deepStrictEqual(r3.byStatus, { placed_already: 2 });
    assert.ok(sameDocs(before, await allDocs()), 'qayta yurish hech narsa yozmadi');
    assert.ok(a.pk && b.pk);
  });

  await check('M6 --rollback-run tiklaydi (komponentlar, E «Мен»i, dE yozuvi); qayta --apply yana joylashtiradi', async () => {
    await clearEmulator();
    const p = await seedPair('son');
    const r = await place({ apply: true });
    assert.strictEqual(r.byStatus.placed, 1);
    const dry = await pump(() => tool.runRollback(deps, { project: PROJECT, rollbackRun: r.runId }));
    assert.deepStrictEqual([dry.pairs, dry.rolledBack], [1, 0]);
    const rb = await pump(() => tool.runRollback(deps, { project: PROJECT, rollbackRun: r.runId, apply: true }));
    assert.deepStrictEqual([rb.rolledBack, rb.conflicts], [1, 0], JSON.stringify(rb.rows));
    const uE = await get(`users/${p.E}`);
    assert.deepStrictEqual([uE.treePersonId, uE.treeComponentId], [p.sE, `cmp_${p.E}`]);
    assert.strictEqual((await get(`tree_persons/${p.sE}`)).claimedBy, p.E);
    assert.strictEqual((await get(`tree_persons/${p.dI}`)).claimedBy, undefined);
    assert.strictEqual((await get(`tree_persons/${p.dE}`)).componentId, `cmp_${p.E}`);
    assert.strictEqual((await get(`relatives/${p.E}/people/${p.dE}`)).notes, 'E eslatmasi');
    assert.strictEqual(await get(`relatives/${p.E}/people/${p.sI}`), undefined);
    assert.strictEqual((await get(`tree_persons/${p.dI}`)).fatherId, null, 'munosabat qaytdi');
    assert.strictEqual((await get(`family_links/${p.pk}`)).treePlacement.status, 'rolled_back');
    const again = await place({ apply: true });
    assert.strictEqual(again.byStatus.placed, 1, JSON.stringify(again.rows));
    assert.strictEqual(await relOf(p), 'child');
  });

  await check('M7 respond() hook: ikkala raqam tasdiqlangan - shajaraga yoziladi; tasdiqlanmagan - waiting_phone; javob o\'zgarmaydi', async () => {
    for (const ok of [true, false]) {
      await clearEmulator();
      const I = '998907779001';
      const E = '998907779002';
      await db.doc(`users/${I}`).set({ name: 'Ilhom Hook', gender: 'male', ...VERIFIED(I) });
      await db.doc(`users/${E}`).set({ name: 'Erkin Hook', gender: 'male', ...(ok ? VERIFIED(E) : {}) });
      await pump(() => fns.ensureMyTree.run({}, ctxOf(I)));
      await pump(() => fns.ensureMyTree.run({}, ctxOf(E)));
      const inv = await pump(() => fns.inviteRelative.run({ relation: 'brother', name: 'Erkin', phone: `+${E}` }, ctxOf(I)));
      const r = await pump(() => fns.respondRelativeInvite.run({ inviteId: inv.inviteId, accept: true }, ctxOf(E)));
      assert.deepStrictEqual([r.ok, r.result], [true, 'accepted']);
      const pk = [I, E].sort().join('_');
      const tpl = (await get(`family_links/${pk}`)).treePlacement;
      if (ok) {
        assert.strictEqual(tpl.status, 'placed', JSON.stringify(tpl));
        const uI = await get(`users/${I}`);
        const uE = await get(`users/${E}`);
        assert.strictEqual(uI.treeComponentId, uE.treeComponentId);
        assert.strictEqual(await relOf({ I, E }), 'sibling');
        assert.strictEqual((await db.collection(`relatives/${E}/people`).where('linkPairKey', '==', pk).get()).size, 1);
      } else {
        assert.strictEqual(tpl.status, 'waiting_phone');
        assert.notStrictEqual((await get(`users/${I}`)).treeComponentId, (await get(`users/${E}`)).treeComponentId);
      }
    }
  });

  await check('M8 --restore backupdan tiklaydi; production\'da --apply --confirm-production\'siz rad', async () => {
    await clearEmulator();
    const p = await seedPair('father');
    const r = await place({ apply: true });
    assert.ok(r.backupFile && fs.existsSync(r.backupFile), 'backup fayli');
    const lines = fs.readFileSync(r.backupFile, 'utf8').split('\n').filter(Boolean);
    assert.ok(lines.length >= 5);
    const dry = await run(() => tool.runRestore(deps, { project: PROJECT, restore: r.backupFile }));
    assert.strictEqual(dry.applied, 0);
    // F7 (fixer): claim ҳали `accepted` — хом before-image ярим ҳолат берарди (икки isSelf) → рад; аввал --rollback-run.
    const blocked = await run(() => tool.runRestore(deps, { project: PROJECT, restore: r.backupFile, apply: true }));
    assert.deepStrictEqual([blocked.applied, blocked.blocked], [0, 1], JSON.stringify(blocked));
    assert.strictEqual((await get(`users/${p.E}`)).treeComponentId, `cmp_${p.I}`, 'tegilmadi');
    await pump(() => tool.runRollback(deps, { project: PROJECT, rollbackRun: r.runId, apply: true }));
    await pump(() => tool.runRestore(deps, { project: PROJECT, restore: r.backupFile, apply: true }));
    assert.deepStrictEqual([(await get(`users/${p.E}`)).treeComponentId, (await get(`tree_persons/${p.sE}`)).claimedBy], [`cmp_${p.E}`, p.E]);
    assert.strictEqual((await db.collection(`relatives/${p.E}/people`).where('isSelf', '==', true).get()).size, 1, 'bitta isSelf');
    assert.strictEqual((await get(`tree_persons/${p.dE}`)).componentId, `cmp_${p.E}`, 'E oilasi o\'z joyida');
    fs.unlinkSync(r.backupFile);
    const prog = path.join(path.dirname(r.backupFile), `fl2tree_${PROJECT}.progress.json`);
    if (fs.existsSync(prog)) fs.unlinkSync(prog);
    // Production ҳимояси (main): эмулятор йўқ + --apply + тасдиқсиз — рад (тармоққа чиқмасдан).
    const { execFileSync } = require('child_process');
    let msg = '';
    try {
      execFileSync(process.execPath, [require.resolve('../tools/migrate_family_links_to_tree'), '--project', 'prod-x', '--apply'],
        { env: { ...process.env, FIRESTORE_EMULATOR_HOST: '' }, stdio: 'pipe' });
    } catch (e) { msg = String(e.stderr || e.message); }
    assert.ok(/confirm-production/.test(msg), msg.slice(0, 300));
  });

  // ════════════════════ Аудит топилмалари (fixer, 2026-12-24) ════════════════════
  await check('M9 (F6) claim\'dan keyin uzilish: treePlacement in_progress + claim historyId; qayta --apply qolgan qadamlarni bajaradi; --rollback-run hammasini qaytaradi', async () => {
    // (а) claim ўртасида узилиш (claiming): ensureMyTree (E) давом эттиради — бонус йўқ (MIGRATION), жойлаштириш ҳам тугайди.
    await clearEmulator();
    const pa = await seedPair('sister');
    const g0 = (await db.collection('incentive_grants').get()).size;
    const proto = admin.firestore.WriteBatch.prototype;
    const orig = proto.commit;
    // T1'дан кейинги биринчи batch (қайта белгилаш) йиқилади — claim `claiming`да қолади.
    let fired = false;
    const flDoc = db.doc(`tree_link_invites/fl_${pa.pk}`);
    proto.commit = async function commit(...a) {
      if (!fired && ((await flDoc.get()).data() || {}).status === 'claiming') { fired = true; throw new Error('uzilish'); }
      return orig.apply(this, a);
    };
    try { await run(() => deps.core.placeFamilyLinkInTree(pa.pk, { apply: true, runId: 'rM9a' })); } catch (e) { /* uzilish */ } finally { proto.commit = orig; }
    assert.strictEqual((await get(`tree_link_invites/fl_${pa.pk}`)).status, 'claiming');
    await pump(() => fns.ensureMyTree.run({}, ctxOf(pa.E)));
    const fa = await get(`tree_link_invites/fl_${pa.pk}`);
    assert.deepStrictEqual([fa.status, (fa.bonus || {}).code], ['accepted', 'MIGRATION'], JSON.stringify(fa.bonus));
    assert.strictEqual((await db.collection('incentive_grants').get()).size, g0, 'bonus berilmadi');
    assert.strictEqual(((await get(`family_links/${pa.pk}`)).treePlacement || {}).status, 'placed');
    assert.strictEqual(await relOf(pa), 'sibling');
    // (б) claim'дан кейин узилиш.
    await clearEmulator();
    const p = await seedPair('brother');
    let crashed = false;
    try {
      await pump(() => deps.core.placeFamilyLinkInTree(p.pk, { apply: true, runId: 'rM9',
        onStep: (s) => { if (s === 'claim') throw new Error('uzilish'); } }));
    } catch (e) { crashed = true; }
    assert.ok(crashed, 'uzilish simulyatsiyasi');
    const t1 = (await get(`family_links/${p.pk}`)).treePlacement;
    assert.deepStrictEqual([t1.status, t1.runId, (t1.historyIds || []).length], ['in_progress', 'rM9', 1], JSON.stringify(t1));
    const r = await place({ apply: true, pair: p.pk });
    assert.strictEqual(r.rows[0].status, 'placed', JSON.stringify(r.rows));
    assert.strictEqual(await relOf(p), 'sibling');
    assert.strictEqual(await get(`tree_persons/${p.dE}`), undefined, 'dE birlashdi');
    const t2 = (await get(`family_links/${p.pk}`)).treePlacement;
    assert.ok(t2.historyIds.length >= 3 && t2.historyIds[0] === t1.historyIds[0], JSON.stringify(t2));
    const rb = await pump(() => tool.runRollback(deps, { project: PROJECT, rollbackRun: t2.runId, apply: true }));
    assert.deepStrictEqual([rb.rolledBack, rb.conflicts], [1, 0], JSON.stringify(rb.rows));
    const uE = await get(`users/${p.E}`);
    assert.deepStrictEqual([uE.treePersonId, uE.treeComponentId], [p.sE, `cmp_${p.E}`]);
    assert.strictEqual((await get(`tree_persons/${p.dE}`)).componentId, `cmp_${p.E}`);
  });

  await check('M10 (F8) mergeSlot rollback: I\'ning mavjud CRM yozuvi (dI) joyida qoladi, birlashtirilgan yozuv (zSame) qaytadi, X egasi o\'zgarmaydi', async () => {
    await clearEmulator();
    const m = await seedPair('father');
    await db.doc('tree_persons/zSame').set({ fullName: `Erkin${seq}`, gender: 'male', componentId: `cmp_${m.I}`, ownerUid: m.I });
    await db.doc(`relatives/${m.I}/people/zSame`).set({ fullName: `Erkin${seq}`, relationDegree: 'Ота', notes: 'I izohi' });
    await db.doc(`relatives/${m.I}/people/zSame/photos/z1`).set({ url: 'https://x/z1.jpg' });
    await db.doc(`tree_persons/${m.sI}`).set({ fatherId: 'zSame' }, { merge: true });
    const r = await place({ apply: true });
    assert.strictEqual(r.byStatus.placed, 1, JSON.stringify(r.rows));
    assert.ok(await get(`relatives/${m.I}/people/${m.dI}/photos/z1`), 'albom ko\'chdi');
    const rb = await pump(() => tool.runRollback(deps, { project: PROJECT, rollbackRun: r.runId, apply: true }));
    assert.deepStrictEqual([rb.rolledBack, rb.conflicts], [1, 0], JSON.stringify(rb.rows));
    const dI = await get(`relatives/${m.I}/people/${m.dI}`);
    assert.ok(dI, 'I CRM yozuvi joyida');
    assert.deepStrictEqual([dI.phone, dI.notes || ''], [`+${m.E}`, ''], JSON.stringify(dI));
    assert.strictEqual((await get(`relatives/${m.I}/people/zSame`)).notes, 'I izohi');
    assert.ok(await get(`relatives/${m.I}/people/zSame/photos/z1`), 'albom qaytdi');
    assert.strictEqual(await get(`relatives/${m.I}/people/${m.dI}/photos/z1`), undefined);
    assert.strictEqual((await get(`tree_persons/${m.dI}`)).ownerUid, m.I, 'X egasi saqlandi');
    assert.ok(await get('tree_persons/zSame'));
  });

  await check('M11 (F10) LINK_ONLY: claim muvaffaqiyatsiz - yaratilgan tugun o\'chiriladi; qayta yurish ortiqcha nusxa yaratmaydi', async () => {
    await clearEmulator();
    const p = await seedPair('brother', { noDI: true });
    await db.doc(`tree_persons/${p.sE}`).set({ claimedBy: '998900000001', createdBy: '998900000001' }, { merge: true });
    const eName = `Erkin${seq}`;
    const strays = async () => (await db.collection('tree_persons').where('componentId', '==', `cmp_${p.I}`).get()).docs
      .filter((d) => d.data().fullName === eName).length;
    for (let i = 0; i < 2; i += 1) {
      const r = await place({ apply: true });
      assert.strictEqual(r.rows[0].status, 'conflict', JSON.stringify(r.rows));
      assert.strictEqual(await strays(), 0, `yurish ${i + 1}: ortiqcha tugun`);
    }
    await db.doc(`tree_persons/${p.sE}`).set({ claimedBy: p.E, createdBy: p.E }, { merge: true });
    const ok = await place({ apply: true });
    assert.strictEqual(ok.rows[0].status, 'placed', JSON.stringify(ok.rows));
    const comp = (await get(`users/${p.E}`)).treeComponentId;
    const mine = (await db.collection('tree_persons').where('componentId', '==', comp).get()).docs
      .filter((d) => d.data().createdBy === p.I && !d.data().isPlaceholder && d.id !== p.sI);
    assert.strictEqual(mine.length, 1, `E uchun bitta tugun: ${mine.map((d) => d.id)}`);
    assert.strictEqual(mine[0].data().claimedBy, p.E);
  });

  await check('M12 (F3) hook chegarasi tarix va users sonini ham hisoblaydi (tugunlar kam, tarix ko\'p - queued); chegara ichida - joylashadi', async () => {
    await clearEmulator();
    const p = await seedPair('father');
    const b = db.batch();
    for (let i = 0; i < 10; i += 1) b.set(db.doc(`tree_history/hE${i}`), { type: 'edit', componentId: `cmp_${p.E}`, actorUid: p.E, summary: 'x', data: {} });
    await b.commit();
    const q = await pump(() => deps.core.placeFamilyLinkInTree(p.pk, { apply: true, runId: 'rM12', maxAbsorb: 5 }));
    assert.deepStrictEqual([q.status, q.code], ['queued', 'COMPONENT_LARGE'], JSON.stringify(q));
    assert.strictEqual((await get(`users/${p.E}`)).treeComponentId, `cmp_${p.E}`);
    const ok = await pump(() => deps.core.placeFamilyLinkInTree(p.pk, { apply: true, runId: 'rM12', maxAbsorb: 20 }));
    assert.strictEqual(ok.status, 'placed', JSON.stringify(ok));
  });

  // Тест backup/прогресс файллари (фақат шу demo лойиҳаники) тозаланади.
  const bdir = path.join(__dirname, '..', 'tools', 'backup');
  if (fs.existsSync(bdir)) for (const f of fs.readdirSync(bdir)) if (f.startsWith(`fl2tree_${PROJECT}`)) fs.unlinkSync(path.join(bdir, f));
  const passed = results.filter(Boolean).length;
  console.log(`\n${passed} passed, ${results.length - passed} failed`);
  process.exit(passed === results.length ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
