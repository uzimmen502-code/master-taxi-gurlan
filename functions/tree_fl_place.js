/**
 * FamilyLinks → шажара жойлаштириш (S1 §10.5, §12; эга 2026-12-24 «розиман», «ҳа, албатта бошла»; K12: «тасдиқланган
 * family_links шажарага қариндошлиги бўйича ёзилади — тўғри жой, мавжуд дубликат билан бирлаштириб»).
 *
 * Битта ядро — FamilyLinks `respond()` hook'и (эски иловалар мажбурий янгиланишгача тасдиқлайверади) ва CLI миграция
 * воситаси (`tools/migrate_family_links_to_tree.js`) иккаласи `placeFamilyLinkInTree`ни чақиради.
 *
 * Жуфт (`family_links/{pairKey}`, фаол): таклиф қилувчи I, таклиф қилинган E, `rel[I]` — E I учун ким.
 *   1. Иккала рақам тасдиқланган (Q5, [TREE_FL_REQUIRE_BOTH_VERIFIED]) — акс ҳолда `WAITING_PHONE` (тузилма ёзилмайди).
 *   2. Режа (соф, [planPair]): PLACED_ALREADY · CLAIM (I рўйхатидаги E ёзуви dI → E олади) · LINK_ONLY (dI йўқ — I оиласида E
 *      учун тугун яратилиб, E уни олади) · SAME_COMPONENT_REVIEW · CONFLICT_SLOT · CONFLICT_GENDER · CONFLICT_SPOUSE ·
 *      CONFLICT_CYCLE · CONFLICT_CLAIMED · MISSING_USER · ERROR. Конфликтда ҲЕЧ НАРСА ёзилмайди (қўлда кўриш рўйхати).
 *   3. Бажариш: before-image backup ([onBackup]) → claim ядроси (`tree_link_invites/fl_<pairKey>`, `queued`, бонус ЙЎҚ —
 *      FamilyLinks'да берилган) → E рўйхатидаги I ёзуви (dE) I «Мен»ига бирлаштирилади (шахсий ёзув кўчади — эслатмалар
 *      сақланади) → `rel` бўйича боғланиш (ота/она — слот; ака-ука — умумий ота-она ёки placeholder ота; фарзанд — I жинси
 *      бўйича слот; турмуш ўртоғи — иккала `spouseId`) → `treePlacement:{status, code, runId, at, historyIds}`.
 *   Ҳар қадам тарих v2'да (claim — undoClaim; бирлаштириш ва боғланиш — undoV2) — `rollbackPair` тескари тартибда қайтаради.
 *
 * Боғлиқликлар: db, admin, core (tree_core API — claimCore, undoClaim, undoV2, …), phoneGate.
 */
'use strict';

/// Owner-dependent (Q5, §20.1; эга 12-24 «ҳа»): эски «Оила боғланиши» жуфтлиги шажарага фақат иккала томон рақамини
/// Telegram'да тасдиқлаган бўлса кўчади. `false` — тасдиқсиз ҳам (тавсия этилмайди: D-S3).
const TREE_FL_REQUIRE_BOTH_VERIFIED = true;
/// Hook'да кичик компонент шундан катта бўлса — `queued` (миграция воситаси жойлаштиради; §10.5).
const TREE_FL_HOOK_MAX_ABSORB = 500;
const PLAN = Object.freeze({
  PLACED_ALREADY: 'PLACED_ALREADY', CLAIM: 'CLAIM', LINK_ONLY: 'LINK_ONLY', SAME_COMPONENT_REVIEW: 'SAME_COMPONENT_REVIEW',
  CONFLICT_SLOT: 'CONFLICT_SLOT', CONFLICT_GENDER: 'CONFLICT_GENDER', CONFLICT_SPOUSE: 'CONFLICT_SPOUSE', CONFLICT_CYCLE: 'CONFLICT_CYCLE',
  CONFLICT_CLAIMED: 'CONFLICT_CLAIMED', MISSING_USER: 'MISSING_USER', WAITING_PHONE: 'WAITING_PHONE', ERROR: 'ERROR', QUEUED: 'QUEUED',
  SKIPPED: 'SKIPPED',
});
const APPLY_CLASSES = new Set([PLAN.CLAIM, PLAN.LINK_ONLY]);
const MALE_REL = new Set(['father', 'brother', 'son']);
const FEMALE_REL = new Set(['mother', 'sister', 'daughter']);
const LINK_FIELDS = ['fatherId', 'motherId', 'spouseId'];

/// Тузилмавий муносабат (соф): B A учун ким — 'father'|'mother'|'child'|'sibling'|'spouse'|null (жинссиз; §12.7 verify).
function structuralRel(a, b) {
  if (!a || !b || a.id === b.id) return null;
  if (a.fatherId === b.id) return 'father';
  if (a.motherId === b.id) return 'mother';
  if (b.fatherId === a.id || b.motherId === a.id) return 'child';
  if (a.spouseId === b.id && b.spouseId === a.id) return 'spouse';
  if ((a.fatherId && a.fatherId === b.fatherId) || (a.motherId && a.motherId === b.motherId)) return 'sibling';
  return null;
}
/// FamilyLinks `rel` → тузилмавий синф.
function relClass(rel) {
  if (rel === 'father' || rel === 'mother' || rel === 'spouse') return rel;
  if (['son', 'daughter', 'child'].includes(rel)) return 'child';
  if (['brother', 'sister', 'sibling'].includes(rel)) return 'sibling';
  return null;
}
const nameKey = (s) => [...new Set(String(s || '').trim().toLowerCase().split(/\s+/).filter(Boolean))].sort().join(' ');
const msOf = (v) => (v && typeof v.toMillis === 'function' ? v.toMillis() : null);
/// Слотдаги бошқа тугун шу одамми (исм калити + жинс тенг, саналар мос — бири бўш ёки бир кун).
function samePerson(z, want) {
  if (!z || !want || z.claimedBy || z.isPlaceholder) return false;
  if (!nameKey(z.fullName) || nameKey(z.fullName) !== nameKey(want.fullName)) return false;
  if (z.gender && want.gender && z.gender !== want.gender) return false;
  const a = msOf(z.birthDate);
  const b = msOf(want.birthDate);
  return a == null || b == null || Math.abs(a - b) < 36 * 3600 * 1000;
}
function ancestorOf(parents, anc, desc) {
  const seen = new Set();
  const stack = [desc];
  while (stack.length) {
    const x = stack.pop();
    for (const p of parents.get(x) || []) {
      if (p === anc) return true;
      if (!seen.has(p)) { seen.add(p); stack.push(p); }
    }
  }
  return false;
}

/**
 * Соф режа: [ctx] = { relI, cI, cE, sI, sE, X, D, Z?, uE, parents(Map) } (тугунлар — `{id, ...data}`).
 * Қайтаради: { cls, code?, setA, setB, placeholderFor?, mergeSlot? } — setA/setB: sI ва X тугунларига ёзиладиган боғланишлар.
 */
function planPair(ctx) {
  const { relI, sI, sE, X, D, slotNode, uE } = ctx;
  const rc = relClass(relI);
  if (!rc) return { cls: PLAN.ERROR, code: 'RELATION_UNKNOWN' };
  if (sI && sE && ctx.cI === ctx.cE) {
    return structuralRel(sI, sE) === rc ? { cls: PLAN.PLACED_ALREADY } : { cls: PLAN.SAME_COMPONENT_REVIEW, code: 'SAME_COMPONENT' };
  }
  let cls = PLAN.LINK_ONLY;
  if (X) {
    if (X.claimedBy) return { cls: X.claimedBy === ctx.E ? PLAN.SAME_COMPONENT_REVIEW : PLAN.CONFLICT_CLAIMED, code: 'NODE_CLAIMED' };
    if (X.isDeceased === true || X.isPlaceholder === true) return { cls: PLAN.CONFLICT_SLOT, code: 'NODE_NOT_CLAIMABLE' };
    if (X.componentId === ctx.cE) return { cls: PLAN.SAME_COMPONENT_REVIEW, code: 'NODE_IN_INVITEE_FAMILY' };
    if (X.componentId !== ctx.cI) return { cls: PLAN.SAME_COMPONENT_REVIEW, code: 'NODE_IN_OTHER_FAMILY' };
    cls = PLAN.CLAIM;
  }
  if (D && D.id !== (sI && sI.id) && D.claimedBy) return { cls: PLAN.CONFLICT_CLAIMED, code: 'DUPLICATE_CLAIMED' };
  // Claim'дан кейинги тахминий ҳолат: B = X (ёки янги тугун) + бўш боғланишлар E «Мен»идан; A = sI + бўш боғланишлар dE'дан.
  const xId = X ? X.id : '__new__';
  const map = (id) => (id && sE && id === sE.id ? xId : (id && D && id === D.id ? sI.id : id)) || null;
  const B = { id: xId, gender: (X && X.gender) || (sE && sE.gender) || String((uE && uE.gender) || ''),
    fullName: (X && X.fullName) || (uE && uE.name) || '', birthDate: (X && X.birthDate) || null };
  for (const f of LINK_FIELDS) {
    B[f] = map(X && X[f]) || map(sE && sE[f]) || null;
    if (B[f] === xId) B[f] = null;
  }
  const A = { id: sI.id, gender: sI.gender || '' };
  for (const f of LINK_FIELDS) {
    A[f] = map(sI[f]) || map(D && D[f]) || null;
    if (A[f] === sI.id) A[f] = null;
  }
  const setA = {};
  const setB = {};
  if (MALE_REL.has(relI) && B.gender === 'female') return { cls: PLAN.CONFLICT_GENDER, code: 'GENDER' };
  if (FEMALE_REL.has(relI) && B.gender === 'male') return { cls: PLAN.CONFLICT_GENDER, code: 'GENDER' };
  if (MALE_REL.has(relI) && !B.gender) setB.gender = 'male';
  if (FEMALE_REL.has(relI) && !B.gender) setB.gender = 'female';
  const parents = ctx.parents || new Map();
  let mergeSlot = null;
  let placeholderFor = null;
  const slot = (node, field, value, other) => {
    const cur = node[field];
    if (!cur || cur === value) return value !== cur ? 'set' : 'same';
    if (slotNode && slotNode.id === cur && samePerson(slotNode, other)) return 'merge';
    return 'conflict';
  };
  if (rc === 'father' || rc === 'mother') {
    const f = rc === 'father' ? 'fatherId' : 'motherId';
    const s = slot(A, f, xId, B);
    if (s === 'conflict') return { cls: PLAN.CONFLICT_SLOT, code: 'PARENT_SLOT' };
    if (s === 'merge') mergeSlot = { keep: xId, merge: A[f] };
    if (s !== 'same') setA[f] = xId;
    if (ancestorOf(parents, A.id, xId)) return { cls: PLAN.CONFLICT_CYCLE, code: 'CYCLE' };
  } else if (rc === 'child') {
    const g = sI.gender || '';
    if (!g) return { cls: PLAN.CONFLICT_GENDER, code: 'INVITER_GENDER' };
    const f = g === 'male' ? 'fatherId' : 'motherId';
    const s = slot(B, f, A.id, { fullName: sI.fullName, gender: g, birthDate: sI.birthDate });
    if (s === 'conflict') return { cls: PLAN.CONFLICT_SLOT, code: 'PARENT_SLOT' };
    if (s === 'merge') mergeSlot = { keep: A.id, merge: B[f] };
    if (s !== 'same') setB[f] = A.id;
    if (ancestorOf(parents, xId, A.id)) return { cls: PLAN.CONFLICT_CYCLE, code: 'CYCLE' };
  } else if (rc === 'sibling') {
    let any = false;
    for (const f of ['fatherId', 'motherId']) {
      if (A[f] && B[f] && A[f] !== B[f]) return { cls: PLAN.CONFLICT_SLOT, code: 'SIBLING_PARENTS' };
      if (A[f] && !B[f]) { setB[f] = A[f]; if (ancestorOf(parents, xId, A[f])) return { cls: PLAN.CONFLICT_CYCLE, code: 'CYCLE' }; }
      if (B[f] && !A[f]) { setA[f] = B[f]; if (ancestorOf(parents, A.id, B[f])) return { cls: PLAN.CONFLICT_CYCLE, code: 'CYCLE' }; }
      if (A[f] || B[f]) any = true;
    }
    if (!any) placeholderFor = 'fatherId';
  } else if (rc === 'spouse') {
    if ((A.spouseId && A.spouseId !== xId) || (B.spouseId && B.spouseId !== A.id)) return { cls: PLAN.CONFLICT_SPOUSE, code: 'SPOUSE' };
    if (A.spouseId !== xId) setA.spouseId = xId;
    if (B.spouseId !== A.id) setB.spouseId = A.id;
    if (B.gender && A.gender && B.gender === A.gender) return { cls: PLAN.CONFLICT_GENDER, code: 'GENDER' };
  }
  return { cls, setA, setB, placeholderFor, mergeSlot };
}

function makeFamilyLinkPlacer({ db, admin, core, phoneGate }) {
  const FV = admin.firestore.FieldValue;
  const ts = () => FV.serverTimestamp();
  const tp = (id) => db.collection('tree_persons').doc(id);
  const relCol = (u) => db.collection('relatives').doc(u).collection('people');
  const log = (o) => console.log(JSON.stringify({ module: 'tree', action: 'placeFamilyLink', ...o }));
  const tail = (v) => String(v || '').slice(-4);
  const nodeOf = async (id) => {
    if (!id) return null;
    const s = await tp(id).get();
    return s.exists ? { id: s.id, ...(s.data() || {}) } : null;
  };

  /// Жуфт маълумотлари (фақат ўқиш). [needTree] — users'да шажара йўқ (apply'да ensureTreeForUid яратади).
  async function loadPair(pairKey) {
    const ls = await db.collection('family_links').doc(pairKey).get();
    if (!ls.exists) return { early: { cls: PLAN.ERROR, code: 'LINK_NOT_FOUND' } };
    const link = ls.data() || {};
    if (link.status !== 'active') return { early: { cls: PLAN.SKIPPED, code: 'LINK_INACTIVE' }, link };
    if (link.source === 'tree') return { early: { cls: PLAN.PLACED_ALREADY, code: 'TREE_SOURCE' }, link };
    if (link.treePlacement && link.treePlacement.status === 'placed') return { early: { cls: PLAN.PLACED_ALREADY, code: 'PLACED' }, link };
    const is = link.inviteId ? await db.collection('family_invites').doc(link.inviteId).get() : null;
    const inv = is && is.exists ? (is.data() || {}) : null;
    if (!inv || !inv.fromKey || !inv.toKey) return { early: { cls: PLAN.ERROR, code: 'MISSING_INVITE' }, link };
    const I = inv.fromKey;
    const E = inv.toKey;
    const relI = (link.rel || {})[I];
    const [uIs, uEs] = await db.getAll(db.collection('users').doc(I), db.collection('users').doc(E));
    if (!uIs.exists || !uEs.exists) return { early: { cls: PLAN.MISSING_USER, code: 'MISSING_USER' }, link, I, E };
    if (TREE_FL_REQUIRE_BOTH_VERIFIED && phoneGate) {
      const [a, b] = await Promise.all([phoneGate.statusFor(I), phoneGate.statusFor(E)]);
      if (!a.verified || !b.verified) return { early: { cls: PLAN.WAITING_PHONE, code: 'PHONE_NOT_VERIFIED' }, link, I, E };
    }
    const uI = uIs.data() || {};
    const uE = uEs.data() || {};
    const ctx = { pairKey, link, inv, I, E, relI, uI, uE,
      cI: String(uI.treeComponentId || core.treeComponentIdFor(I)), cE: String(uE.treeComponentId || core.treeComponentIdFor(E)) };
    ctx.sI = await nodeOf(String(uI.treePersonId || ''));
    ctx.sE = await nodeOf(String(uE.treePersonId || ''));
    let dIid = '';
    if (inv.personId && (await relCol(I).doc(inv.personId).get()).exists) dIid = inv.personId;
    if (!dIid) {
      const q = await relCol(I).where('linkPairKey', '==', pairKey).limit(1).get();
      if (!q.empty) dIid = q.docs[0].id;
    }
    ctx.dIid = dIid;
    ctx.X = dIid ? await nodeOf(await core.resolveChain(dIid)) : null;
    const qe = await relCol(E).where('linkPairKey', '==', pairKey).limit(1).get();
    ctx.dEid = qe.empty ? '' : qe.docs[0].id;
    ctx.D = ctx.dEid ? await nodeOf(await core.resolveChain(ctx.dEid)) : null;
    if (ctx.D && ctx.sI && ctx.D.id === ctx.sI.id) ctx.D = null;
    if (ctx.D && ctx.X && ctx.D.id === ctx.X.id) ctx.D = null;
    return ctx;
  }

  /// Иккала компонентнинг ота-она харитаси (цикл текшируви учун). Тўғридан-тўғри ўқиш (`select`) — кеш нусха ЁЗИЛМАСИН
  /// (DRY RUN ҳеч нарса ёзмайди; миграция — кичик компонентлар).
  async function parentsOf(ctx) {
    const m = new Map();
    for (const cid of [...new Set([ctx.cI, ctx.cE])]) {
      const s = await db.collection('tree_persons').where('componentId', '==', cid).select('fatherId', 'motherId').get();
      for (const d of s.docs) m.set(d.id, [d.get('fatherId'), d.get('motherId')].filter(Boolean));
    }
    // E «Мен»и → X, dE → sI (claim ва бирлаштиришдан кейинги ҳолат).
    const xId = ctx.X ? ctx.X.id : '__new__';
    const ren = (id) => (ctx.sE && id === ctx.sE.id ? xId : (ctx.D && id === ctx.D.id ? ctx.sI.id : id));
    const out = new Map();
    for (const [k, v] of m) {
      const key = ren(k);
      out.set(key, [...new Set([...(out.get(key) || []), ...v.map(ren)])]);
    }
    return out;
  }

  async function planFor(ctx) {
    // Шажараси ҳали йўқ (DRY RUN — яратилмайди): синф X бор-йўқлигидан, тузилма текшируви apply'да.
    if (!ctx.sI) return { cls: ctx.X ? PLAN.CLAIM : PLAN.LINK_ONLY, code: 'NEEDS_TREE', setA: {}, setB: {} };
    const p0 = planPair({ ...ctx, parents: new Map() });
    // PARENT_SLOT — слотда бошқа тугун: у ўша одам бўлиши мумкин (бирлаштириш), шунинг учун слот тугуни билан қайта ҳисобланади.
    if (!APPLY_CLASSES.has(p0.cls) && p0.code !== 'PARENT_SLOT') return p0;
    // Слотдаги бошқа тугун (бирлаштириш номзоди) — ўқилади ва режа қайта ҳисобланади.
    const rc = relClass(ctx.relI);
    let slotId = '';
    if (rc === 'father' || rc === 'mother') slotId = ctx.sI[rc === 'father' ? 'fatherId' : 'motherId'] || '';
    if (rc === 'child' && ctx.X) slotId = ctx.X[ctx.sI.gender === 'male' ? 'fatherId' : 'motherId'] || '';
    const slotNode = slotId && slotId !== (ctx.X && ctx.X.id) && slotId !== ctx.sI.id ? await nodeOf(slotId) : null;
    return planPair({ ...ctx, slotNode, parents: await parentsOf(ctx) });
  }

  /// Placeholder'сиз бирлаштириш (миграция): [mergeId] → [keepId]; ҳаволалар (5 сўров + pastMarriages шериклари), keep'нинг
  /// бўш боғланишлари, redirect; [personalOwner] рўйхатидаги ёзув keep'га кўчади (эслатмалар сақланади). Тарих v2 `migrate`
  /// (undoV2 билан қайтади). Қайтаради: historyId.
  async function mergeIntoKeep(keepId, mergeId, { uid, personalOwner = '', cid }) {
    const col = db.collection('tree_persons');
    const qs = await Promise.all([
      ...LINK_FIELDS.map((f) => col.where(f, '==', mergeId).get()),
      ...['olderThanIds', 'youngerThanIds'].map((f) => col.where(f, 'array-contains', mergeId).get()),
    ]);
    const refIds = new Set();
    for (const q of qs) for (const d of q.docs) if (d.id !== keepId && d.id !== mergeId) refIds.add(d.id);
    const historyId = await db.runTransaction(async (t) => {
      const snaps = await t.getAll(tp(keepId), tp(mergeId), ...[...refIds].map(tp));
      const keep = snaps[0].exists ? (snaps[0].data() || {}) : null;
      const merge = snaps[1].exists ? (snaps[1].data() || {}) : null;
      if (!keep || !merge) return '';
      // Аудит 2 (fix2 2026-12-24): бошқа «Ҳа, бу менман» claim'идаги тугун (тирик қулф) бирлаштирилмайди — қадам
      // бажарилмаган ҳолда қолади (кейинги юриш давом эттиради).
      if (core.treeClaimLockLive(keep) || core.treeClaimLockLive(merge)) {
        throw core.treeError('TREE_CLAIM_IN_PROGRESS', {}, { action: 'flPlace.merge', uid, nodeId: mergeId });
      }
      const undoNodes = [{ id: mergeId, mode: 'delete', before: core.stripServerFields(merge) }];
      const changes = [{ nodeId: mergeId, field: 'exists', before: true, after: false }];
      const kp = {};
      for (const f of LINK_FIELDS) {
        const v = merge[f];
        if (!keep[f] && v && v !== keepId && v !== mergeId) kp[f] = v;
      }
      if (!keep.gender && merge.gender) kp.gender = merge.gender;
      if (!keep.birthDate && merge.birthDate && !core.treeClaimedByOther(keep, uid)) kp.birthDate = merge.birthDate;
      if (Object.keys(kp).length) {
        const before = {};
        for (const k of Object.keys(kp)) before[k] = keep[k] === undefined ? null : keep[k];
        t.set(tp(keepId), { ...kp, updatedAt: ts() }, { merge: true });
        undoNodes.push({ id: keepId, mode: 'update', before, after: { ...kp } });
        changes.push(...core.historyChangesOf(keepId, before, kp));
      }
      snaps.slice(2).forEach((s) => {
        if (!s.exists) return;
        const d = s.data() || {};
        const patch = core.swapRefs(d, s.id, mergeId, keepId);
        if (!Object.keys(patch).length) return;
        const before = {};
        for (const k of Object.keys(patch)) before[k] = d[k] === undefined ? null : d[k];
        t.set(s.ref, { ...patch, updatedAt: ts() }, { merge: true });
        undoNodes.push({ id: s.id, mode: 'update', before, after: patch });
        for (const k of Object.keys(patch)) if (LINK_FIELDS.includes(k)) changes.push(core.historyChange(s.id, k, d[k], patch[k]));
      });
      t.delete(tp(mergeId));
      t.set(db.collection('tree_redirects').doc(mergeId), { to: keepId, createdAt: ts() });
      return core.writeTreeHistoryV2(t, {
        type: 'migrate', kind: 'merge', componentId: cid, actorUid: uid, actorNodeId: keepId, opId: '',
        summary: `«${keep.fullName || merge.fullName || ''}» — такрор бирлаштирилди (оила боғланиши)`.slice(0, 300),
        changes, undo: { nodes: undoNodes, personal: [], redirects: [{ id: mergeId, to: keepId }] },
      });
    });
    if (!historyId) return '';
    const post = { personalMoves: [], personalRefs: [] };
    if (personalOwner) {
      // Аудит F8: кўчиш тафсилоти (created/filled/photoIds) — Undo аввалдан бор keep ёзувини кўчирмайди/ўчирмайди.
      const mv = await core.moveRelativeDoc(personalOwner, mergeId, keepId, { undoKey: historyId });
      if (mv) post.personalMoves.push(mv);
      const ch = await core.rewriteRelativePersonRefs(personalOwner, mergeId, keepId);
      if (ch.length) post.personalRefs.push({ changes: ch, fromId: mergeId, toId: keepId });
    }
    if (post.personalMoves.length || post.personalRefs.length) {
      await db.collection('tree_history').doc(historyId).set({ undo: post }, { merge: true });
    }
    return historyId;
  }

  /// `rel` бўйича боғланиш (битта транзакция; режадаги қийматлар ҳали ҳам мос бўлса). Тарих v2 `migrate`.
  async function linkRelation(ctx, plan, xId, cid) {
    const sId = ctx.sI.id;
    return db.runTransaction(async (t) => {
      const [as, bs] = await t.getAll(tp(sId), tp(xId));
      const a = as.exists ? (as.data() || {}) : null;
      const b = bs.exists ? (bs.data() || {}) : null;
      if (!a || !b) return { err: 'NODE_MISSING' };
      const setA = { ...plan.setA };
      const setB = { ...plan.setB };
      for (const [k, v] of Object.entries(setA)) if (k !== 'gender' && a[k] && a[k] !== v) return { err: 'CHANGED' };
      for (const [k, v] of Object.entries(setB)) if (k !== 'gender' && b[k] && b[k] !== v) return { err: 'CHANGED' };
      const undo = { nodes: [], personal: [], redirects: [] };
      const changes = [];
      // Қайта юриш (аудит F6): аввалги юриш placeholder'ни яратиб боғлаган бўлса — янгиси яратилмайди.
      const phDone = plan.placeholderFor && a[plan.placeholderFor] && a[plan.placeholderFor] === b[plan.placeholderFor];
      if (plan.placeholderFor && !phDone) {
        const phRef = db.collection('tree_persons').doc();
        const ph = { fullName: '', photoUrl: '', photoPath: '', gender: 'male', birthDate: null, fatherId: null, motherId: null,
          spouseId: null, isPlaceholder: true, componentId: cid, createdBy: ctx.E };
        t.set(phRef, { ...ph, createdAt: ts(), updatedAt: ts() });
        undo.nodes.push({ id: phRef.id, mode: 'create', after: { ...ph } });
        changes.push({ nodeId: phRef.id, field: 'exists', before: false, after: true });
        setA[plan.placeholderFor] = phRef.id;
        setB[plan.placeholderFor] = phRef.id;
      }
      const put = (id, cur, patch) => {
        const p = {};
        for (const [k, v] of Object.entries(patch)) if (!core.sameVal(cur[k], v)) p[k] = v;
        if (!Object.keys(p).length) return;
        const before = {};
        for (const k of Object.keys(p)) before[k] = cur[k] === undefined ? null : cur[k];
        t.set(tp(id), { ...p, updatedAt: ts() }, { merge: true });
        undo.nodes.push({ id, mode: 'update', before, after: p });
        changes.push(...core.historyChangesOf(id, before, p));
      };
      put(sId, a, setA);
      put(xId, b, setB);
      if (!changes.length) return { historyId: '' };
      const historyId = core.writeTreeHistoryV2(t, {
        type: 'migrate', kind: 'migrate_family_link', componentId: cid, actorUid: ctx.E, actorNodeId: xId, opId: '',
        summary: 'Оила боғланиши шажарага жойлаштирилди', relation: { anchorId: sId, code: ctx.relI }, changes, undo,
      });
      return { historyId, touched: [sId, xId] };
    });
  }

  async function writePlacement(pairKey, placement) {
    await db.collection('family_links').doc(pairKey).set({ treePlacement: { ...placement, at: ts() } }, { merge: true });
  }

  /**
   * Битта жуфт (§12): [apply] false — фақат режа (ҲЕЧ НАРСА ёзилмайди); [maxAbsorb] — ютиладиган компонент чегараси
   * (hook: 500 → `queued`; тугунлар + тарих + users — аудит F3); [onBackup](rows) — ёзувдан ОЛДИН тегиладиган ҳужжатлар
   * before-image'и (CLI NDJSON'га ёзади); [onStep](step) — ҳар қадам commit бўлгач ('claim', 'mergeD', 'mergeSlot', 'link').
   * Аудит F6 (fixer 2026-12-24): claim'дан ОЛДИН `treePlacement:{status:'in_progress', runId, plan, historyIds:[]}` ёзилади,
   * ҳар қадамнинг historyId'си commit бўлиши билан қўшилади; узилса қайта юриш режани ҚАЙТА ТУЗМАЙДИ — сақланган режа
   * бўйича қолган қадамлардан давом этади (`--rollback-run` ҳам шу historyIds'ни кўради).
   * Қайтаради: { pairKey, status:'placed'|'planned'|'waiting_phone'|'conflict'|'queued'|'skipped'|'error', code, cls, historyIds? }.
   */
  async function placeFamilyLinkInTree(pairKey, { apply = true, runId = '', maxAbsorb = Infinity, onBackup = null, onStep = null } = {}) {
    const started = Date.now();
    const ctx = await loadPair(pairKey);
    const done = async (status, cls, code, extra = {}) => {
      const out = { pairKey, status, cls, code: code || '', ...extra };
      const prev = (ctx.link && ctx.link.treePlacement) || {};
      const same = prev.status === status && prev.code === (code || cls) && !extra.historyIds;
      if (apply && ctx.link && !same && !['skipped', 'placed_already'].includes(status)) {
        await writePlacement(pairKey, { status, code: code || cls, runId, plan: FV.delete(),
          ...(extra.historyIds ? { historyIds: extra.historyIds } : {}),
          ...(extra.createdNodeId ? { createdNodeId: extra.createdNodeId } : {}) });
      }
      log({ result: status, cls, errorCode: code || undefined, runId, a: tail(ctx.I), b: tail(ctx.E), duration: Date.now() - started });
      return out;
    };
    if (ctx.early) {
      const e = ctx.early;
      if (e.cls === PLAN.PLACED_ALREADY) return done('placed_already', e.cls, e.code);
      if (e.cls === PLAN.SKIPPED) return done('skipped', e.cls, e.code);
      if (e.cls === PLAN.WAITING_PHONE) return done('waiting_phone', e.cls, e.code);
      return done(e.cls === PLAN.MISSING_USER ? 'conflict' : 'error', e.cls, e.code);
    }
    const prevTpl = (ctx.link && ctx.link.treePlacement) || {};
    const resume = apply && prevTpl.status === 'in_progress' && prevTpl.plan && prevTpl.plan.xId ? prevTpl : null;
    if (apply && (!ctx.sI || !ctx.sE)) {
      await core.ensureTreeForUid(ctx.I);
      await core.ensureTreeForUid(ctx.E);
      const re = await loadPair(pairKey);
      if (re.early) return done('error', PLAN.ERROR, re.early.code);
      Object.assign(ctx, re);
    }
    let plan;
    if (resume) {
      plan = resume.plan;
    } else {
      plan = await planFor(ctx);
      if (plan.cls === PLAN.PLACED_ALREADY) return done('placed', plan.cls, 'PLACED_ALREADY', { historyIds: [] });
      if (!APPLY_CLASSES.has(plan.cls)) return done('conflict', plan.cls, plan.code);
      const cnt = async (q) => Number(((await q.count().get()).data() || {}).count) || 0;
      const nX = await cnt(db.collection('tree_persons').where('componentId', '==', ctx.cI));
      const nE = await cnt(db.collection('tree_persons').where('componentId', '==', ctx.cE));
      let load = Math.min(nX, nE);
      // Аудит F3: hook чегараси қайта белгиланадиган ҲАММА ҳужжатлар (тугунлар + тарих + users) — claimCore кичик (тугунлар
      // бўйича) компонентни ютади; тарих таҳрирлар билан ўсади.
      if (Number.isFinite(maxAbsorb) && load <= maxAbsorb) {
        const small = nE <= nX ? ctx.cE : ctx.cI;
        load += await cnt(db.collection('tree_history').where('componentId', '==', small));
        load += await cnt(db.collection('users').where('treeComponentId', '==', small));
      }
      if (load > maxAbsorb) return done('queued', PLAN.QUEUED, 'COMPONENT_LARGE');
      if (!apply) return { pairKey, status: 'planned', cls: plan.cls, code: plan.code || '', plan };
    }

    // ── Бажариш ──
    if (onBackup && !resume) {
      const paths = [...new Set([ctx.sI && `tree_persons/${ctx.sI.id}`, ctx.sE && `tree_persons/${ctx.sE.id}`, ctx.X && `tree_persons/${ctx.X.id}`,
        ctx.D && `tree_persons/${ctx.D.id}`, plan.mergeSlot && `tree_persons/${plan.mergeSlot.merge}`, `users/${ctx.I}`, `users/${ctx.E}`,
        `family_links/${pairKey}`, ctx.dEid && `relatives/${ctx.E}/people/${ctx.dEid}`, ctx.sE && `relatives/${ctx.E}/people/${ctx.sE.id}`,
      ].filter(Boolean))];
      const snaps = await db.getAll(...paths.map((p) => db.doc(p)));
      await onBackup(snaps.map((s) => ({ path: s.ref.path, exists: s.exists, data: s.exists ? s.data() : null })));
    }
    const historyIds = resume ? [...(resume.historyIds || [])] : [];
    const stepsDone = new Set(resume ? (resume.steps || []) : []);
    let createdNodeId = resume ? String(resume.createdNodeId || '') : '';
    // Claim ядроси (бонус ЙЎҚ): `fl_<pairKey>` — `queued` ҳолатда эски илова рўйхатида кўринмайди (у `pending`ни ўқийди).
    const invRef = db.collection('tree_link_invites').doc(`fl_${pairKey}`);
    const fromName = String(ctx.uI.name || ctx.uI.fullName || '');
    const base = (xid) => ({ channel: 'familylinks', fromUid: ctx.I, fromComponentId: ctx.cI, fromNodeId: xid, fromName,
      nodeName: String((ctx.X && ctx.X.fullName) || ''), fromFirstName: fromName.split(/\s+/)[0] || '', toPhone: ctx.E, toUid: ctx.E,
      familyLinkPairKey: pairKey, status: 'queued', runId });
    const reset = ['undone', 'cancelled', 'expired', 'declined'];
    let xId = resume ? String(resume.plan.xId) : (ctx.X ? ctx.X.id : '');
    if (!xId) {
      // Аудит F10: I оиласида E учун тугун (dI йўқ) — аввалги уринишда яратилгани (таклифда `flCreatedNodeId`) қайта
      // ишлатилади; йўқ бўлса тугун ва таклиф БИТТА транзакцияда (таклифсиз осилган тугун қолмасин).
      const iv0 = (await invRef.get()).data() || null;
      const prev = iv0 && iv0.flCreatedNodeId ? await nodeOf(String(iv0.flCreatedNodeId)) : null;
      if (prev && !prev.claimedBy && prev.componentId === ctx.cI && (!iv0.status || iv0.status === 'queued' || reset.includes(iv0.status))) {
        xId = prev.id;
      } else {
        const ref = db.collection('tree_persons').doc();
        await db.runTransaction(async (t) => {
          const cur = await t.get(invRef);
          const st = cur.exists ? (cur.data() || {}).status : '';
          if (cur.exists && ['claiming', 'accepted'].includes(st)) throw new Error('FL_INVITE_BUSY');
          t.set(ref, { fullName: String(ctx.uE.name || ctx.uE.fullName || '').trim(), photoUrl: '', photoPath: '',
            gender: String(ctx.uE.gender || ''), birthDate: null, fatherId: null, motherId: null, spouseId: null,
            componentId: ctx.cI, createdBy: ctx.I, createdAt: ts(), updatedAt: ts() });
          t.set(invRef, { ...base(ref.id), flCreatedNodeId: ref.id, claim: FV.delete(), bonus: FV.delete(), updatedAt: ts(),
            ...(cur.exists ? {} : { createdAt: ts() }) }, { merge: true });
        }).catch((e) => { if (e && e.message === 'FL_INVITE_BUSY') return; throw e; });
        xId = ref.id;
      }
      createdNodeId = xId;
    }
    const fix = (o) => Object.fromEntries(Object.entries(o || {}).map(([k, v]) => [k, v === '__new__' ? xId : v]));
    const savedPlan = { cls: plan.cls, setA: fix(plan.setA), setB: fix(plan.setB), placeholderFor: plan.placeholderFor || null,
      mergeSlot: plan.mergeSlot ? { keep: plan.mergeSlot.keep === '__new__' ? xId : plan.mergeSlot.keep, merge: plan.mergeSlot.merge } : null, xId };
    const tplRef = db.collection('family_links').doc(pairKey);
    const mark = async (step, hid) => {
      stepsDone.add(step);
      if (hid) historyIds.push(hid);
      await tplRef.set({ treePlacement: { steps: FV.arrayUnion(step), ...(hid ? { historyIds: FV.arrayUnion(hid) } : {}) } }, { merge: true });
      if (onStep) await onStep(step);
    };
    if (!resume) {
      await writePlacement(pairKey, { status: 'in_progress', code: plan.cls, runId, plan: savedPlan, historyIds: [], steps: [],
        ...(createdNodeId ? { createdNodeId } : {}) });
    }
    const is = await invRef.get();
    if (!is.exists) await invRef.set({ ...base(xId), createdAt: ts() });
    else {
      const iv = is.data() || {};
      if (reset.includes(iv.status) || (iv.status === 'queued' && iv.fromNodeId !== xId)) {
        await invRef.set({ ...base(xId), claim: FV.delete(), bonus: FV.delete(), updatedAt: ts() }, { merge: true });
      }
    }
    if (!stepsDone.has('claim')) {
      let claim;
      try {
        claim = await core.claimCore({ uid: ctx.E, invRef, allowStatuses: ['queued'], bonus: false, action: 'migrateFamilyLink' });
      } catch (e) {
        const code = (e && e.details && e.details.code) || 'CLAIM_FAILED';
        const st = ((await invRef.get()).data() || {}).status;
        if (st === 'claiming' || st === 'accepted') {
          // T1 ўтган — claim давом этади (ensureMyTree / janitor / қайта юриш); `in_progress` режаси сақланади.
          log({ result: 'in_progress', cls: plan.cls, errorCode: code, runId, a: tail(ctx.I), b: tail(ctx.E), duration: Date.now() - started });
          return { pairKey, status: 'error', cls: PLAN.ERROR, code, historyIds };
        }
        await dropCreatedNode(invRef, createdNodeId);
        return done('conflict', PLAN.ERROR, code, { historyIds, createdNodeId });
      }
      if (claim.status !== 'accepted') {
        await dropCreatedNode(invRef, createdNodeId);
        return done('error', PLAN.ERROR, `CLAIM_${claim.status || 'FAILED'}`, { historyIds, createdNodeId });
      }
      const ci = ((await invRef.get()).data() || {}).claim || {};
      await mark('claim', ci.historyId && !historyIds.includes(ci.historyId) ? ci.historyId : '');
    }
    const cid = String((((await db.collection('users').doc(ctx.E).get()).data() || {}).treeComponentId) || ctx.cI);
    if (!stepsDone.has('mergeD')) {
      let h = '';
      if (ctx.D) {
        h = await mergeIntoKeep(ctx.sI.id, ctx.D.id, { uid: ctx.E, personalOwner: ctx.E, cid });
      } else if (ctx.dEid && ctx.dEid !== ctx.sI.id) {
        // E рўйхатидаги I ёзуви бор, тугуни ҳали йўқ (hook: respond() уни ҳозиргина яратди, триггер кейин ишлайди) —
        // ёзув тўғридан-тўғри I «Мен»ига кўчади (дубликат тугун пайдо бўлмасин; эслатмалар сақланади).
        await core.moveRelativeDoc(ctx.E, ctx.dEid, ctx.sI.id);
      }
      await mark('mergeD', h);
    }
    if (savedPlan.mergeSlot && !stepsDone.has('mergeSlot')) {
      const h = await mergeIntoKeep(savedPlan.mergeSlot.keep, savedPlan.mergeSlot.merge, { uid: ctx.E, personalOwner: ctx.I, cid });
      await mark('mergeSlot', h);
    }
    if (!stepsDone.has('link')) {
      const lr = await linkRelation(ctx, savedPlan, xId, cid);
      if (lr.err) return done('conflict', PLAN.CONFLICT_SLOT, lr.err, { historyIds, createdNodeId });
      await mark('link', lr.historyId || '');
      for (const id of lr.touched || []) await core.syncPersonalCopies(id, { actorUid: ctx.E });
    }
    return done('placed', plan.cls, plan.cls, { historyIds, createdNodeId });
  }

  /// Аудит F10: claim T1'гача йиқилди (таклиф ҳали `queued`) — шу юриш яратган тугун ўчирилади (ҳеч ким боғланмаган,
  /// эгалланмаган бўлса), таклифдан белги олинади: кейинги юриш янгисини транзакцияда яратади (осилган нусхалар йўқ).
  async function dropCreatedNode(invRef, nodeId) {
    if (!nodeId) return;
    const iv = (await invRef.get()).data() || {};
    if (iv.status && iv.status !== 'queued') return;
    const n = await nodeOf(nodeId);
    if (!n || n.claimedBy || n.ownerUid) return;
    const refs = await Promise.all(LINK_FIELDS.map((f) => db.collection('tree_persons').where(f, '==', nodeId).limit(1).get()));
    if (refs.some((q) => !q.empty)) return;
    await tp(nodeId).delete();
    await invRef.set({ flCreatedNodeId: FV.delete(), updatedAt: ts() }, { merge: true });
  }

  /// `--verify` (§12.7): бир компонент; тузилмавий муносабат rel'га мос; осилган id йўқ; бир одам — бир «Мен».
  async function verifyPair(pairKey) {
    const issues = [];
    const ls = await db.collection('family_links').doc(pairKey).get();
    const link = ls.exists ? (ls.data() || {}) : {};
    const inv = link.inviteId ? ((await db.collection('family_invites').doc(link.inviteId).get()).data() || {}) : {};
    const I = inv.fromKey;
    const E = inv.toKey;
    if (!I || !E) return { pairKey, ok: false, issues: ['MISSING_INVITE'] };
    const [uIs, uEs] = await db.getAll(db.collection('users').doc(I), db.collection('users').doc(E));
    const uI = uIs.data() || {};
    const uE = uEs.data() || {};
    if (!uI.treeComponentId || uI.treeComponentId !== uE.treeComponentId) issues.push('COMPONENT');
    const a = await nodeOf(uI.treePersonId);
    const b = await nodeOf(uE.treePersonId);
    if (!a || !b) issues.push('SELF_MISSING');
    else if (structuralRel(a, b) !== relClass((link.rel || {})[I])) issues.push('RELATION');
    for (const n of [a, b].filter(Boolean)) {
      for (const f of LINK_FIELDS) if (n[f] && !(await tp(n[f]).get()).exists) issues.push(`DANGLING_${f}`);
    }
    for (const [u, self] of [[I, uI.treePersonId], [E, uE.treePersonId]]) {
      const q = await db.collection('tree_persons').where('claimedBy', '==', u).limit(3).get();
      if (q.size !== 1 || q.docs[0].id !== self) issues.push('CLAIM_COUNT');
    }
    return { pairKey, ok: issues.length === 0, issues };
  }

  /// `--rollback-run` (§12.8): жуфтнинг `historyIds` тескари тартибда (v2 Undo / claim Undo); конфликтда тўхтайди.
  async function rollbackPair(pairKey, { apply = false } = {}) {
    const ls = await db.collection('family_links').doc(pairKey).get();
    const tpl = ((ls.data() || {}).treePlacement) || {};
    const all = [...(tpl.historyIds || [])];
    // Аудит F6: узилган юришда claim historyId'си treePlacement'га ёзилмай қолган бўлиши мумкин — таклифдан олинади.
    const flClaim = (((await db.collection('tree_link_invites').doc(`fl_${pairKey}`).get()).data() || {}).claim || {}).historyId;
    if (flClaim && !all.includes(flClaim)) all.unshift(flClaim);
    const ids = all.reverse();
    if (!apply) return { pairKey, status: 'planned', steps: ids.length };
    const inv = ((await db.collection('family_invites').doc(String((ls.data() || {}).inviteId || '-')).get()).data() || {});
    const E = inv.toKey;
    for (const id of ids) {
      const hRef = db.collection('tree_history').doc(id);
      const h = (await hRef.get()).data() || {};
      if (h.undone) continue;
      try {
        if (h.type === 'claim') await core.undoClaim({ uid: E, hRef });
        else await core.undoV2({ uid: E, myComp: h.componentId, hRef });
      } catch (e) {
        log({ result: 'rollback_conflict', errorCode: (e && e.details && e.details.code) || 'ROLLBACK_FAILED', a: tail(inv.fromKey), b: tail(E) });
        return { pairKey, status: 'conflict', code: (e && e.details && e.details.code) || 'ROLLBACK_FAILED', historyId: id };
      }
    }
    if (tpl.createdNodeId) {
      const n = await nodeOf(tpl.createdNodeId);
      const refs = n ? await Promise.all(LINK_FIELDS.map((f) => db.collection('tree_persons').where(f, '==', n.id).limit(1).get())) : [];
      if (n && !n.claimedBy && refs.every((q) => q.empty) && !n.fatherId && !n.motherId && !n.spouseId) await tp(n.id).delete();
    }
    await db.collection('family_links').doc(pairKey).set({ treePlacement: { status: 'rolled_back', runId: tpl.runId || '', at: ts() } },
      { merge: true });
    return { pairKey, status: 'rolled_back', steps: ids.length };
  }

  return { placeFamilyLinkInTree, verifyPair, rollbackPair, loadPair, planFor };
}

module.exports = {
  makeFamilyLinkPlacer, planPair, structuralRel, relClass, samePerson, PLAN, TREE_FL_REQUIRE_BOTH_VERIFIED, TREE_FL_HOOK_MAX_ABSORB,
};
