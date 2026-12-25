/**
 * Шажара улаш йўли: тинчиш (quiescence) ва ўқиш сони (S1 §16 T-QUI, §19; эга 2026-12-24 «розиман», «ҳа, албатта бошла»)
 * — ҲАҚИҚИЙ index.js экспорти `.run()` орқали, Firestore Emulator устида.
 *
 *   firebase emulators:exec --only firestore --project demo-family-s1-link --config <scratch>/firebase.json
 *     "node <abs>/functions/test/tree_quiescence_cf.test.js"
 *
 * T-QUI (shop_search_index.test.js L1 намунаси): ҳар операциядан кейин `onRelativePersonWrite`, `onRelativeBirthdayIndex`
 * (relatives/{uid}/people/{pid}) ва `onUserProfileReady` (users/{uid}) 3 айланишда ишга туширилади — 1-айланиш операция
 * ёзувларига, кейингилари — олдинги айланиш ёзувларига ва ўзгарган ҳамма ҳужжатнинг ЖОРИЙ ҳолатига (қайта етказиш). 2-айланишдан
 * бошлаб `tree_persons`, шахсий ёзувлар (`relatives/*\/people/*`) ва `users` ёзилмайди (updateTime ўзгармайди).
 *
 * Қулф:
 *   Q0  `tree_*`, `family_links`, `family_link_state`, `family_invites` коллекцияларида триггер ЙЎҚ (сикл манбаи бўлолмайди)
 *   Q1  sendTreeLinkInvite (AVA push) — тинчийди
 *   Q2  sendTreeLinkInvite (Telegram) — тинчийди
 *   Q3  respondTreeLinkInvite claim (компонент ютилади, «Мен» кўчади, бонус) — тинчийди
 *   Q4  undoTreeOperation (claim) — тинчийди
 *   Q5  янги фойдаланувчи (шажараси йўқ) Telegram токени билан claim — тинчийди
 *   Q6  FamilyLinks respondRelativeInvite hook (жуфт шажарага жойлашади) — тинчийди
 *   Q7  миграция воситаси --apply ва --rollback-run --apply — тинчийди
 *   R1  treeInvitePage — 1 ўқиш (§10.2)
 *   R2  getTreeInvite (token) ≤ 6 ўқиш, ёзув йўқ
 *   R3  sendTreeLinkInvite (AVA, кеш нусха қурилган — илова шажара экранидан юборади) ≤ 30 ўқиш; оила катталиги (5 → 65 тугун)
 *       ўқишни оширмайди (relationCode кеш нусхадан)
 *   R4  claim (янги фойдаланувчи: шажара яратиш + бонус билан) ≤ 72 ўқиш — ўлчанган қиймат қулфланди (§19 «~40-60» — INFERRED
 *       баҳо; фарқ: ensureTreeForUid + бонус, очиқ масала); таклиф қилувчи оиласи 5 → 65 тугун бўлса ҳам ўқиш ва ўқилган
 *       `tree_persons` сони ўзгармайди (фақат кичик томон).
 *       Аудит тузатишлари (fixer 2026-12-24): 70 → 71 — T1'да иккала компонент ижараси (+2, F1), T2'да users «Мен» текшируви
 *       (+1, F1), таклиф қилувчи CRM нусхасининг Undo учун олдинги ҳолати (+1, F5); олиб ташланди: cB аъзолари сўрови,
 *       T1'дан кейин таклифни қайта ўқиш, restamp бошидаги қулф транзакцияси (−3)
 *       Аудит 2 (fix2 2026-12-24): 71 → 72 — бонус link транзакцияси таклиф ҳали `accepted`лигини қайта ўқийди (+1, A2-4:
 *       Undo пойгасида фаол link қолмасин). Компонент ҳажмига боғлиқ эмас (5 → 65 тугунда ҳам 72).
 *       «AVA оилавий бонус» (2026-12-24): 72 → 73 — treeBonusStep `incentive_programs/ava_family_bonus` конфигини бир марта
 *       ўқийди (двигател танлови; recordTreeLink шу қийматни қайта ишлатади). Компонент ҳажмига боғлиқ эмас.
 *       Ёзув тўсиғи (эга 2026-12-25 «шу версияда қил»): 73 → 74 — T1'дан кейин таклиф 1 марта ўқилади (тўсиқ учун
 *       `updateTime`; транзакция уни қайтармайди). Кейинги ёзувлар шу вақтни занжирлаб боради — бошқа ўқиш йўқ.
 *       Компонент ҳажмига боғлиқ эмас.
 *       «Мен» пойгаси (эга 2026-12-25 «160 дан олдин тузат»): 74 → 75 — «Мен» тугуни энди транзакцияда яратилади
 *       (tree_core.ensureSelfNode: users қайта ўқилади, +1) — фақат шажараси ЙЎҚ одамда, умрида бир марта; шажараси бор
 *       одамда ўқиш ўзгармаган (tree_ensure_reads_cf, R1–R3). Компонент ҳажмига боғлиқ эмас.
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

// ── Ўқиш ҳисоблагичи (tree_view_reads_cf намунаси: DocRef/getAll/Query/Aggregate/Transaction) ──
const meter = { on: false, reads: 0, nodeDocs: 0, writes: 0, by: {} };
const tally = (col, k) => { meter.by[col] = (meter.by[col] || 0) + k; };
(() => {
  const DocRef = Object.getPrototypeOf(db.doc('x/y'));
  const QueryProto = Object.getPrototypeOf(Object.getPrototypeOf(db.collection('x')));
  const AggProto = Object.getPrototypeOf(db.collection('x').count());
  const FsProto = Object.getPrototypeOf(db);
  const BatchProto = Object.getPrototypeOf(db.batch());
  const TxProto = require('@google-cloud/firestore/build/src/transaction').Transaction.prototype;
  const origDocGet = DocRef.get;
  const origGetAll = FsProto.getAll;
  const origQueryGet = QueryProto.get;
  const origAggGet = AggProto.get;
  const origTxGet = TxProto.get;
  const origTxGetAll = TxProto.getAll;
  const origCommit = BatchProto.commit;
  let inner = 0;
  const colOf = (q) => (q && q._queryOptions && q._queryOptions.collectionId) || '?';
  DocRef.get = function patchedDocGet(...a) {
    if (meter.on && !inner) { meter.reads += 1; tally(this.parent.id, 1); if (this.parent.id === 'tree_persons') meter.nodeDocs += 1; }
    inner += 1;
    try { return origDocGet.apply(this, a); } finally { inner -= 1; }
  };
  FsProto.getAll = function patchedGetAll(...a) {
    if (meter.on && !inner) {
      const refs = a.filter((x) => x && typeof x.path === 'string' && typeof x.collection === 'function');
      meter.reads += refs.length;
      for (const r of refs) tally(r.parent.id, 1);
      meter.nodeDocs += refs.filter((r) => r.parent.id === 'tree_persons').length;
    }
    return origGetAll.apply(this, a);
  };
  QueryProto.get = async function patchedQueryGet(...a) {
    const snap = await origQueryGet.apply(this, a);
    if (meter.on) { meter.reads += Math.max(1, snap.size); tally(`q:${colOf(this)}`, Math.max(1, snap.size)); if (colOf(this) === 'tree_persons') meter.nodeDocs += snap.size; }
    return snap;
  };
  AggProto.get = async function patchedAggGet(...a) {
    const snap = await origAggGet.apply(this, a);
    if (meter.on) { meter.reads += 1; tally(`count:${colOf(this._query)}`, 1); }
    return snap;
  };
  TxProto.get = async function patchedTxGet(ref) {
    const res = await origTxGet.call(this, ref);
    if (meter.on) {
      if (res && typeof res.size === 'number') {
        meter.reads += Math.max(1, res.size);
        tally(`tq:${colOf(ref)}`, Math.max(1, res.size));
        if (colOf(ref) === 'tree_persons') meter.nodeDocs += res.size;
      } else {
        meter.reads += 1;
        tally(`t:${ref && ref.parent ? ref.parent.id : '?'}`, 1);
        if (ref && ref.parent && ref.parent.id === 'tree_persons') meter.nodeDocs += 1;
      }
    }
    return res;
  };
  TxProto.getAll = async function patchedTxGetAll(...a) {
    const res = await origTxGetAll.apply(this, a);
    if (meter.on) {
      meter.reads += res.length;
      for (const x of res) tally(`t:${x.ref.parent.id}`, 1);
      meter.nodeDocs += res.filter((s) => s.ref.parent.id === 'tree_persons').length;
    }
    return res;
  };
  BatchProto.commit = function patchedCommit(...a) {
    if (meter.on) meter.writes += (this._ops || []).length;
    return origCommit.apply(this, a);
  };
})();
function startMeter() { Object.assign(meter, { on: true, reads: 0, nodeDocs: 0, writes: 0, by: {} }); }
function stopMeter() { meter.on = false; return { reads: meter.reads, nodeDocs: meter.nodeDocs, writes: meter.writes, by: { ...meter.by } }; }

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

const V = '998905660001'; // таклиф қилувчи оила боши (cmp_V)
const M = '998905660002'; // шу оила аъзоси
const N = '998905660003'; // таклиф қилинган (ўз оиласи cmp_N)
const U = '998905660004'; // янги фойдаланувчи (шажараси йўқ)
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });
const day = (s) => TS.fromDate(new Date(`${s}T00:00:00Z`));
const get = async (p) => { const s = await db.doc(p).get(); return s.exists ? s.data() : undefined; };
const snapOf = (d, id) => ({ exists: d != null, id, data: () => d });
const VERIFIED = (p) => ({ phoneVerified: true, phoneVerifiedPhone: p, phoneVerifiedMethod: 'telegram_contact' });
const tokenOf = (url) => String(url).split('/i/')[1];

// ── Тинчиш ўлчови ──
const PEOPLE_RE = /^relatives\/[^/]+\/people\/[^/]+$/;
const USER_RE = /^users\/[^/]+$/;
const utKey = (t) => t.toMillis() * 1e6 + (t.nanoseconds % 1e6);
async function stateOf() {
  const m = new Map();
  for (const c of ['tree_persons', 'users']) {
    for (const d of (await db.collection(c).get()).docs) m.set(d.ref.path, { data: d.data(), ut: utKey(d.updateTime) });
  }
  for (const d of (await db.collectionGroup('people').get()).docs) {
    if (PEOPLE_RE.test(d.ref.path)) m.set(d.ref.path, { data: d.data(), ut: utKey(d.updateTime) });
  }
  return m;
}
function diffOf(a, b) {
  const out = [];
  for (const [p, v] of b) { const o = a.get(p); if (!o || o.ut !== v.ut) out.push([p, o || null, v]); }
  for (const [p, o] of a) if (!b.has(p)) out.push([p, o, null]);
  return out;
}
const triggerable = (p) => PEOPLE_RE.test(p) || USER_RE.test(p);
async function fire([p, o, v]) {
  if (PEOPLE_RE.test(p)) {
    const [, uid, , pid] = p.split('/');
    const change = { before: snapOf(o ? o.data : null, pid), after: snapOf(v ? v.data : null, pid) };
    await run(() => fns.onRelativePersonWrite.run(change, { params: { uid, pid } }));
    await run(() => fns.onRelativeBirthdayIndex.run(change, { params: { ownerId: uid, personId: pid } }));
  } else if (USER_RE.test(p)) {
    const uid = p.split('/')[1];
    const change = { before: snapOf(o ? o.data : null, uid), after: snapOf(v ? v.data : null, uid) };
    await run(() => fns.onUserProfileReady.run(change, { params: { uid } }));
  }
}
/**
 * [action]'ни бажаради ва триггерларни 3 айланиш юргизади. Қайтаради: ҳар айланишда ёзилган йўллар
 * (`tree_persons`/шахсий ёзувлар/`users`) — [r1, r2, r3].
 */
async function quiesce(action) {
  const prev = await stateOf();
  const result = await action();
  let cur = await stateOf();
  let events = diffOf(prev, cur).filter((e) => triggerable(e[0]));
  const touched = new Set(events.map((e) => e[0]));
  const rounds = [];
  for (let r = 1; r <= 3; r += 1) {
    for (const e of events) await fire(e);
    const next = await stateOf();
    const changed = diffOf(cur, next);
    rounds.push(changed.map((e) => e[0]).sort());
    events = changed.filter((e) => triggerable(e[0]));
    // Қайта етказиш (at-least-once): ўзгарган ҳамма ҳужжат жорий ҳолати билан яна бир бор.
    for (const p of touched) if (!events.some((e) => e[0] === p) && next.has(p)) events.push([p, next.get(p), next.get(p)]);
    for (const e of events) touched.add(e[0]);
    cur = next;
  }
  return { result, rounds };
}
function assertQuiet(q, label) {
  assert.deepStrictEqual(q.rounds[1], [], `${label}: 2-aylanishda yozuv bor: ${q.rounds[1].join(', ')}`);
  assert.deepStrictEqual(q.rounds[2], [], `${label}: 3-aylanishda yozuv bor: ${q.rounds[2].join(', ')}`);
}

/** Тинч ҳолатга келтириш (seed'дан кейинги кўзгу/индекс ёзувлари ўлчовга аралашмасин). */
async function settle() {
  await quiesce(async () => null);
}

async function seed({ extraV = 0 } = {}) {
  await clearEmulator();
  logs = [];
  const w = (p, d) => db.doc(p).set(d);
  const n = (id, d) => w(`tree_persons/${id}`, { fullName: '', photoUrl: '', photoPath: '', gender: '', birthDate: null, fatherId: null,
    motherId: null, spouseId: null, updatedAt: FV.serverTimestamp(), ...d });
  await w(`users/${V}`, { name: 'Vali Karimov', phone: `+${V}`, gender: 'male', birthDate: '1990-05-05', appLang: 'uz_Cyrl',
    treeComponentId: 'cmp_V', treePersonId: 'selfV', treeBackfillV: 1, ...VERIFIED(V) });
  await n('selfV', { fullName: 'Vali Karimov', gender: 'male', birthDate: day('1990-05-05'), fatherId: 'nVf', motherId: 'nVm',
    claimedBy: V, ownerUid: V, createdBy: V, componentId: 'cmp_V' });
  await w(`relatives/${V}/people/selfV`, { fullName: 'Vali Karimov', isSelf: true, relationDegree: 'Мен', gender: 'male',
    birthDate: day('1990-05-05'), fatherId: 'nVf', motherId: 'nVm' });
  await n('nVf', { fullName: 'Karim Valiyev', gender: 'male', spouseId: 'nVm', ownerUid: V, componentId: 'cmp_V' });
  await w(`relatives/${V}/people/nVf`, { fullName: 'Karim Valiyev', gender: 'male', relationDegree: 'Ота', spouseId: 'nVm' });
  await n('nVm', { fullName: 'Zuhra Karimova', gender: 'female', spouseId: 'nVf', ownerUid: V, componentId: 'cmp_V' });
  await w(`relatives/${V}/people/nVm`, { fullName: 'Zuhra Karimova', gender: 'female', relationDegree: 'Она', spouseId: 'nVf' });
  await n('nN', { fullName: 'Nodir Karimov', gender: 'male', birthDate: day('1995-07-07'), fatherId: 'nVf', motherId: 'nVm',
    ownerUid: V, componentId: 'cmp_V' });
  await w(`relatives/${V}/people/nN`, { fullName: 'Nodir Karimov', gender: 'male', relationDegree: 'Ука', phone: `+${N}`,
    notes: 'V izohi', birthDate: day('1995-07-07'), fatherId: 'nVf', motherId: 'nVm' });
  await n('nU', { fullName: 'Umid Karimov', gender: 'male', fatherId: 'nVf', motherId: 'nVm', ownerUid: V, componentId: 'cmp_V' });
  await w(`relatives/${V}/people/nU`, { fullName: 'Umid Karimov', gender: 'male', relationDegree: 'Ука', fatherId: 'nVf', motherId: 'nVm' });
  // Катта оила (R3/R4): V'нинг қўшимча фарзандлари — фақат тугун (CRM ёзувисиз).
  for (let i = 0; i < extraV; i += 1) await n(`nVk${i}`, { fullName: `Farzand ${i}`, gender: 'male', fatherId: 'selfV', ownerUid: V, componentId: 'cmp_V' });
  await w(`users/${M}`, { name: 'Malika Karimova', phone: `+${M}`, gender: 'female', appLang: 'uz_Latn', treeComponentId: 'cmp_V',
    treePersonId: 'selfM', treeBackfillV: 1, ...VERIFIED(M) });
  await n('selfM', { fullName: 'Malika Karimova', gender: 'female', fatherId: 'nVf', motherId: 'nVm', claimedBy: M, ownerUid: M,
    createdBy: M, componentId: 'cmp_V' });
  await w(`relatives/${M}/people/selfM`, { fullName: 'Malika Karimova', isSelf: true, relationDegree: 'Мен', fatherId: 'nVf', motherId: 'nVm' });
  await w(`users/${N}`, { name: 'Nodir', phone: `+${N}`, gender: 'male', appLang: 'ru', treeComponentId: 'cmp_N', treePersonId: 'selfN',
    treeBackfillV: 1, ...VERIFIED(N) });
  await n('selfN', { fullName: 'Nodir', gender: 'male', fatherId: 'nNf', claimedBy: N, ownerUid: N, createdBy: N, componentId: 'cmp_N' });
  await w(`relatives/${N}/people/selfN`, { fullName: 'Nodir', isSelf: true, relationDegree: 'Мен', gender: 'male', fatherId: 'nNf',
    notes: 'mening izohim' });
  await n('nNf', { fullName: 'Nodirning otasi', gender: 'male', ownerUid: N, componentId: 'cmp_N' });
  await w(`relatives/${N}/people/nNf`, { fullName: 'Nodirning otasi', gender: 'male', relationDegree: 'Ота', notes: 'N izohi' });
  await n('nNs', { fullName: 'Nodirning o\'g\'li', gender: 'male', fatherId: 'selfN', ownerUid: N, componentId: 'cmp_N' });
  await w(`relatives/${N}/people/nNs`, { fullName: 'Nodirning o\'g\'li', gender: 'male', relationDegree: 'Ўғил', fatherId: 'selfN' });
  // U — янги фойдаланувчи: фақат профил (шажара, рўйхат йўқ).
  await w(`users/${U}`, { name: 'Umid', phone: `+${U}`, gender: 'male', appLang: 'uz_Cyrl', ...VERIFIED(U) });
  await settle();
}
/** FamilyLinks жуфти учун: N'нинг ўз отаси (nNf) V'нинг ота-онасига зид бўлмасин (SIBLING_PARENTS) — боғланиш узилади. */
async function detachNFather() {
  await db.doc('tree_persons/selfN').set({ fatherId: null }, { merge: true });
  await db.doc(`relatives/${N}/people/selfN`).set({ fatherId: null }, { merge: true });
  await settle();
}
const sendQ = (p, data) => quiesce(() => run(() => fns.sendTreeLinkInvite.run({ phoneVerifyAware: true, ...data }, ctxOf(p))));
const respondQ = (p, data) => quiesce(() => run(() => fns.respondTreeLinkInvite.run({ phoneVerifyAware: true, accept: true, ...data }, ctxOf(p))));

async function main() {
  await check('Q0 tree_*, family_links, family_link_state, family_invites kolleksiyalarida trigger yo\'q', async () => {
    const bad = [];
    let total = 0;
    for (const [k, v] of Object.entries(fns)) {
      const t = v && v.__endpoint && v.__endpoint.eventTrigger;
      if (!t) continue;
      total += 1;
      const res = String((t.eventFilters && t.eventFilters.resource) || (t.eventFilterPathPatterns && t.eventFilterPathPatterns.document) || '');
      if (/documents\/(tree_[a-z_]+|family_links|family_link_state|family_invites)\//.test(res)) bad.push(`${k} ${res}`);
    }
    assert.ok(total > 10, `triggerlar topilmadi (${total})`);
    assert.deepStrictEqual(bad, []);
  });

  await check('Q1 sendTreeLinkInvite (AVA push) - tinchiydi', async () => {
    await seed();
    const q = await sendQ(M, { nodeId: 'nN', toPhone: `+${N}` });
    assert.strictEqual(q.result.ok, true);
    assertQuiet(q, 'send ava');
    assert.deepStrictEqual(q.rounds[0], [], 'send tree_persons/shaxsiy yozuvga tegmaydi');
  });

  await check('Q2 sendTreeLinkInvite (Telegram) - tinchiydi', async () => {
    await seed();
    const q = await sendQ(V, { nodeId: 'nN', channel: 'telegram' });
    assert.ok(tokenOf(q.result.url));
    assertQuiet(q, 'send telegram');
  });

  await check('Q3 respondTreeLinkInvite claim (komponent yutiladi, «Мен» ko\'chadi, bonus) - tinchiydi', async () => {
    await seed();
    const s = (await sendQ(M, { nodeId: 'nN', toPhone: `+${N}` })).result;
    const q = await respondQ(N, { inviteId: s.inviteId });
    assert.deepStrictEqual([q.result.status, q.result.personId], ['accepted', 'nN']);
    assertQuiet(q, 'claim');
    assert.strictEqual((await get(`users/${N}`)).treeComponentId, 'cmp_V');
  });

  await check('Q4 undoTreeOperation (claim) - tinchiydi', async () => {
    await seed();
    const s = (await sendQ(M, { nodeId: 'nN', toPhone: `+${N}` })).result;
    await respondQ(N, { inviteId: s.inviteId });
    const h = (await db.collection('tree_history').where('type', '==', 'claim').get()).docs[0];
    const q = await quiesce(() => run(() => fns.undoTreeOperation.run({ historyId: h.id }, ctxOf(V))));
    assert.strictEqual(q.result.ok, true, JSON.stringify(q.result));
    assertQuiet(q, 'undo claim');
    assert.strictEqual((await get(`users/${N}`)).treeComponentId, 'cmp_N');
  });

  await check('Q5 yangi foydalanuvchi (shajarasi yo\'q) Telegram tokeni bilan claim - tinchiydi', async () => {
    await seed();
    const s = (await sendQ(V, { nodeId: 'nU', channel: 'telegram' })).result;
    const q = await respondQ(U, { token: tokenOf(s.url) });
    assert.deepStrictEqual([q.result.status, q.result.personId], ['accepted', 'nU']);
    assertQuiet(q, 'claim new user');
  });

  await check('Q6 FamilyLinks respondRelativeInvite hook (juft shajaraga joylashadi) - tinchiydi', async () => {
    await seed();
    await detachNFather();
    const inv = (await quiesce(() => run(() => fns.inviteRelative.run({ relation: 'brother', name: 'Nodir', phone: `+${N}` }, ctxOf(V))))).result;
    const q = await quiesce(() => run(() => fns.respondRelativeInvite.run({ inviteId: inv.inviteId, accept: true }, ctxOf(N))));
    assert.deepStrictEqual([q.result.ok, q.result.result], [true, 'accepted']);
    const pk = [V, N].sort().join('_');
    assert.strictEqual((await get(`family_links/${pk}`)).treePlacement.status, 'placed', JSON.stringify((await get(`family_links/${pk}`)).treePlacement));
    assertQuiet(q, 'family links hook');
  });

  await check('Q7 migratsiya vositasi --apply va --rollback-run --apply - tinchiydi', async () => {
    await seed();
    // FamilyLinks жуфти (hook'сиз — тасдиқланмаган N), кейин тасдиқлаб миграция.
    await detachNFather();
    await db.doc(`users/${N}`).set({ phoneVerified: false }, { merge: true });
    await settle();
    const inv = (await quiesce(() => run(() => fns.inviteRelative.run({ relation: 'brother', name: 'Nodir', phone: `+${N}` }, ctxOf(V))))).result;
    await quiesce(() => run(() => fns.respondRelativeInvite.run({ inviteId: inv.inviteId, accept: true }, ctxOf(N))));
    await db.doc(`users/${N}`).set(VERIFIED(N), { merge: true });
    await settle();
    const deps = tool.makeDeps(PROJECT, { admin });
    const q = await quiesce(() => run(() => tool.runPlace(deps, { project: PROJECT, apply: true })));
    assert.strictEqual(q.result.byStatus.placed, 1, JSON.stringify(q.result.rows));
    assertQuiet(q, 'migration apply');
    const rb = await quiesce(() => run(() => tool.runRollback(deps, { project: PROJECT, rollbackRun: q.result.runId, apply: true })));
    assert.strictEqual(rb.result.rolledBack, 1, JSON.stringify(rb.result));
    assertQuiet(rb, 'migration rollback');
    const bdir = path.join(__dirname, '..', 'tools', 'backup');
    if (fs.existsSync(bdir)) for (const f of fs.readdirSync(bdir)) if (f.startsWith(`fl2tree_${PROJECT}`)) fs.unlinkSync(path.join(bdir, f));
  });

  await check('R1 treeInvitePage - 1 o\'qish', async () => {
    await seed();
    const s = (await sendQ(V, { nodeId: 'nN', channel: 'telegram' })).result;
    const out = { status: 0, headers: {}, body: '' };
    const res = { set(k, v) { out.headers[k.toLowerCase()] = v; return this; }, status(c) { out.status = c; return this; },
      send(b) { out.body = String(b); return this; } };
    const req = { path: `/i/${tokenOf(s.url)}`, query: {}, get: () => 'uz' };
    startMeter();
    await run(() => fns.treeInvitePage(req, res));
    const m = stopMeter();
    assert.ok(out.body.includes('Vali'), 'sahifa ismi');
    assert.deepStrictEqual([m.reads, m.writes], [1, 0]);
  });

  await check('R2 getTreeInvite (token) <= 6 o\'qish, yozuv yo\'q', async () => {
    await seed();
    const s = (await sendQ(V, { nodeId: 'nN', channel: 'telegram' })).result;
    startMeter();
    const p = await run(() => fns.getTreeInvite.run({ token: tokenOf(s.url) }, ctxOf(N)));
    const m = stopMeter();
    assert.strictEqual(p.inviterFirstName, 'Vali');
    assert.ok(m.reads <= 6, `reads ${m.reads}`);
    assert.strictEqual(m.writes, 0);
  });

  const sendCost = async (extraV) => {
    await seed({ extraV });
    // Илова таклифни шажара экранидан юборади — кеш нусха аввал қурилган (getFamilyView).
    await run(() => fns.getFamilyView.run({}, ctxOf(M)));
    startMeter();
    const r = await run(() => fns.sendTreeLinkInvite.run({ phoneVerifyAware: true, nodeId: 'nN', toPhone: `+${N}` }, ctxOf(M)));
    const m = stopMeter();
    assert.strictEqual(r.ok, true);
    return m;
  };
  await check('R3 sendTreeLinkInvite (AVA) <= 30 o\'qish; oila kattaligi (5 -> 65 tugun) o\'qishni oshirmaydi', async () => {
    const small = await sendCost(0);
    const big = await sendCost(60);
    assert.ok(small.reads <= 30, `reads ${small.reads} ${JSON.stringify(small.by)}`);
    assert.strictEqual(big.reads, small.reads, `small ${JSON.stringify(small)}, big ${JSON.stringify(big)}`);
    console.log(`  R3 send: reads=${small.reads} nodeDocs=${small.nodeDocs} writes=${small.writes}`);
  });

  const claimCost = async (extraV) => {
    await seed({ extraV });
    const s = (await sendQ(V, { nodeId: 'nU', channel: 'telegram' })).result;
    startMeter();
    const r = await run(() => fns.respondTreeLinkInvite.run({ phoneVerifyAware: true, accept: true, token: tokenOf(s.url) }, ctxOf(U)));
    const m = stopMeter();
    assert.deepStrictEqual([r.status, r.personId], ['accepted', 'nU']);
    return m;
  };
  await check('R4 claim (yangi foydalanuvchi, bonus bilan) <= 75 o\'qish; taklif qiluvchi oilasi 5 -> 65 tugun - o\'qish o\'zgarmaydi', async () => {
    const small = await claimCost(0);
    const big = await claimCost(60);
    assert.ok(small.reads <= 75, `reads ${small.reads} ${JSON.stringify(small.by)} big ${big.reads} ${JSON.stringify(big.by)}`);
    assert.deepStrictEqual([big.reads, big.nodeDocs], [small.reads, small.nodeDocs], `small ${JSON.stringify(small)}, big ${JSON.stringify(big)}`);
    console.log(`  R4 claim: reads=${small.reads} nodeDocs=${small.nodeDocs} writes=${small.writes}`);
  });

  await clearEmulator();
  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
