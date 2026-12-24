/**
 * Шажара: ягона улаш йўли — «Ҳа, бу менман» claim ядроси ва унинг Undo'си (S1 §10.3, §11; эга 2026-12-24 «розиман»,
 * «ҳа, албатта бошла»).
 *
 * Пайвандлар 1-3, 7, 9 (ҳакамлар, PROPOSED): таклиф қилинган тугун X ОМОН ҚОЛАДИ, чақирувчининг «Мен» тугуни S унга
 * қўшилади; фақат КИЧИК компонент қайта белгиланади (≤ 400 лик бўлаклар, давом эттириладиган); таклиф қилувчининг CRM
 * ёзуви ва альбоми ЎЧМАЙДИ (`X.ownerUid` ўзгармайди — I3); тугун даражасидаги `claimLock` + транзакцияда `claiming`
 * ҳолати (бир тугунни икки таклиф бир вақтда ололмайди); ютилган компонент тарихи ҳам қайта белгиланади.
 *
 * Қадамлар (`tree_link_invites/{id}.claim.step`, ҳар бири идемпотент — узилса шу caller қайта чақирганда давом этади):
 *   1 T1 транзакция: текширувлар, `X.claimLock`, таклиф `claiming` + режа (absorbed/target/members)
 *   2 қайта белгилаш: тугунлар, users, tree_history (`absorbed → target`), кеш нусха ўчади
 *   3 S → X ҳаволалар: tree_persons (5 тенглик сўрови + pastMarriages шериклари), шахсий рўйхатлар, redirect'лар
 *   4 T2 транзакция: X.claimedBy, бўш боғланишлар S'дан, S ўчади, redirect S → X, users, тарих v2 `claim`
 *   5 «Мен» ёзуви S → X (аввал X яратилади, кейин S ўчади; photos нусхаланади), кейин таклиф `accepted`
 * Undo (`undoClaim`) ҳаммасини қайтаради (тугунлар/users/тарих absorbed'га, S тикланади, ҳаволалар X → S, «Мен» X → S).
 *
 * Боғлиқликлар: db, admin, functions, core (tree_core API), phoneGate (ихтиёрий — тестда йўқ бўлиши мумкин).
 */
'use strict';

const crypto = require('crypto');

/// Owner-dependent (Q1, §20.1; эга 12-24 эътироз билдирмади — сукут): Telegram ҳаволаси муддати (кун).
const TREE_INVITE_LINK_TTL_DAYS = 7;
/// Owner-dependent (Q7, §22а; эга 12-24 «ҳа»): таклиф юборувчи ҳам рақамини тасдиқлаган бўлиши шарт — юборишда ВА
/// қабулда (S0 даврида юборилган эски таклифлар ҳам). `false` — фақат қабул қилувчи тасдиқлайди (S0 хулқи).
const TREE_INVITER_VERIFY_REQUIRED = true;
/// claim қулфи муддати (§10.3 T1: +10 дақиқа). `started:true` қулфни муддати ўтса ҳам фақат ўз claim'и давом эттиради.
const TREE_CLAIM_LOCK_MS = 10 * 60 * 1000;
/// Қайта белгилаш бўлаги (Firestore batch ≤ 500 ёзув; + таклиф ҳужжати).
const TREE_RESTAMP_CHUNK = 400;
/// Ютилган компонентдаги шу турдаги тарих ёзувлари компонентга боғлиқ — қайта белгилангач `undoable:false` (§10.3-3).
const TREE_COMPONENT_BOUND_TYPES = Object.freeze(['link', 'merge', 'claim', 'delete', 'migrate']);
const CLAIM_STEP = Object.freeze({ T1: 1, RESTAMP: 2, REFS: 3, T2: 4, SELF: 5, DONE: 6 });
const TOKEN_RE = /^[A-Za-z0-9_-]{32}$/;
const ARRAY_REF_FIELDS = Object.freeze(['olderThanIds', 'youngerThanIds']);

/// Telegram таклиф токени: 24 тасодифий байт → base64url (32 белги). Сақланмайди — фақат sha256 (doc id `t_<hex>`).
function newInviteToken() {
  return crypto.randomBytes(24).toString('base64url');
}
function inviteTokenValid(token) {
  return typeof token === 'string' && TOKEN_RE.test(token);
}
function inviteDocIdForToken(token) {
  return `t_${crypto.createHash('sha256').update(String(token)).digest('hex')}`;
}

function makeTreeClaim({ db, admin, functions, core, phoneGate = null }) {
  const FV = admin.firestore.FieldValue;
  const TS = admin.firestore.Timestamp;
  const ts = () => FV.serverTimestamp();
  const tp = (id) => db.collection('tree_persons').doc(id);
  const relRef = (u, id) => db.collection('relatives').doc(u).collection('people').doc(id);
  const usersRef = (id) => db.collection('users').doc(id);
  const redirRef = (id) => db.collection('tree_redirects').doc(id);
  const { treeError, treeLogId, sameVal, TREE_LINK_FIELDS } = core;
  const log = (o) => console.log(JSON.stringify({ module: 'tree', ...o }));
  const msOf = (v) => (v && typeof v.toMillis === 'function' ? v.toMillis() : null);
  const compOf = (uid, u) => String((u && u.treeComponentId) || core.treeComponentIdFor(uid));

  /// redirect занжири охири (бирлаштирилган/claim қилинган id → омон қолган id; ≤ 6 қадам, цикл — тўхтайди).
  async function resolveChain(id) {
    let cur = id;
    const seen = new Set();
    for (let i = 0; i < 6 && cur && !seen.has(cur); i += 1) {
      seen.add(cur);
      const r = await redirRef(cur).get();
      const to = r.exists ? String((r.data() || {}).to || '') : '';
      if (!to || to === cur) return cur;
      cur = to;
    }
    return cur;
  }

  /// Тугун майдонидаги S ҳаволаларини X'га (ўзига ҳавола ташланади, такрор бирлашади).
  function swapRefs(d, id, S, X) {
    const patch = {};
    for (const f of TREE_LINK_FIELDS) if (d[f] === S) patch[f] = id === X ? null : X;
    for (const f of ARRAY_REF_FIELDS) {
      const list = Array.isArray(d[f]) ? d[f] : [];
      if (!list.includes(S)) continue;
      patch[f] = [...new Set(list.map((v) => (v === S ? X : v)).filter((v) => v && v !== id))];
    }
    if (Array.isArray(d.pastMarriages) && d.pastMarriages.some((e) => e && e.spouseId === S)) {
      patch.pastMarriages = d.pastMarriages.filter((e) => e && !(e.spouseId === S && id === X))
        .map((e) => (e.spouseId === S ? { ...e, spouseId: X } : e));
    }
    return patch;
  }

  /// claim ядроси (§10.3). [invRef] — `tree_link_invites/{id}`; [allowStatuses] — бошланғич ҳолатлар (`pending`; миграция —
  /// `queued`). Телефон тасдиғи (D-S3) ва таклиф юборувчи текшируви (Q7) — чақирувчи (respondTreeLinkInvite / миграция).
  /// Қайтаради: { status:'accepted', componentId, personId, conflicts, inviteId, fromUid, replay?, resumed?, alreadySelf? }
  /// ёки эски шакл учун { status } (таклиф ёпиқ ва ўзиники эмас — push таклифи).
  async function claimCore({ uid, invRef, allowStatuses = ['pending'], action = 'respondTreeLinkInvite', bonus = true }) {
    const started = Date.now();
    const me = await core.ensureTreeForUid(uid);
    let plan = null;
    let resumed = false;
    for (let attempt = 0; attempt < 3 && !plan; attempt += 1) {
      const is = await invRef.get();
      if (!is.exists) throw treeError('TREE_INVITE_NOT_FOUND', {}, { action, uid, nodeId: invRef.id });
      const inv = is.data() || {};
      const c = inv.claim || null;
      if (c && c.uid === uid && (inv.status === 'claiming' || inv.status === 'accepted')) {
        if (inv.status === 'accepted' || c.step >= CLAIM_STEP.DONE) {
          return { status: 'accepted', componentId: c.target, personId: inv.mergedInto || c.survivorId, conflicts: c.conflicts || [],
            inviteId: invRef.id, fromUid: inv.fromUid || '', replay: true };
        }
        plan = c;
        resumed = true;
        break;
      }
      if (!allowStatuses.includes(inv.status)) {
        if (inv.channel === 'telegram' && ['accepted', 'claiming'].includes(inv.status)) {
          throw treeError('TREE_INVITE_TAKEN', {}, { action, uid, nodeId: invRef.id });
        }
        if (inv.status === 'expired') throw treeError('TREE_INVITE_EXPIRED', {}, { action, uid, nodeId: invRef.id });
        return { status: inv.status || '' };
      }
      // Режа (B2): X — redirect орқали ЖОРИЙ тугун; `fromComponentId` ИШЛАТИЛМАЙДИ. Кичик компонент ютилади.
      const xId = await resolveChain(String(inv.fromNodeId || ''));
      const xs = xId ? await tp(xId).get() : null;
      if (!xs || !xs.exists) {
        await invRef.set({ status: 'cancelled', cancelledReason: 'node_missing', cancelledAt: ts() }, { merge: true });
        throw treeError('TREE_NODE_NOT_FOUND', {}, { action, uid, nodeId: xId });
      }
      const cX = String((xs.data() || {}).componentId || '');
      const cB = me.componentId;
      if (cX === cB) {
        throw treeError('TREE_ALREADY_IN_FAMILY', { selfId: me.selfId, nodeId: xId }, { action, uid, nodeId: xId });
      }
      const count = async (cid) => Number(((await db.collection('tree_persons').where('componentId', '==', cid).count().get())
        .data() || {}).count) || 0;
      const [nX, nB] = await Promise.all([count(cX), count(cB)]);
      const absorbed = nB <= nX ? cB : cX;
      const target = absorbed === cB ? cX : cB;
      const ms = await db.collection('users').where('treeComponentId', '==', cB).select().limit(2000).get();
      const members = [...new Set([uid, ...ms.docs.map((d) => d.id)])];
      const draft = { uid, survivorId: xId, victimId: me.selfId, cX, cB, absorbed, target, members, nAbsorbed: Math.min(nX, nB) };
      const t1 = await db.runTransaction(async (t) => {
        const [s1, x1, s2, u1, f1] = await t.getAll(invRef, tp(xId), tp(me.selfId), usersRef(uid), usersRef(String(inv.fromUid || '-')));
        const i1 = s1.exists ? (s1.data() || {}) : null;
        if (!i1 || i1.status !== inv.status || (i1.claim && i1.claim.uid !== uid && i1.status === 'claiming')) return { retry: true };
        const now = Date.now();
        if (msOf(i1.expiresAt) != null && msOf(i1.expiresAt) < now) {
          t.set(invRef, { status: 'expired', expiredAt: ts() }, { merge: true });
          return { err: 'TREE_INVITE_EXPIRED' };
        }
        const tg = i1.channel === 'telegram';
        if (String(i1.fromUid || '') === uid) return { err: 'TREE_INVITE_NOT_FOR_YOU' };
        if (tg) {
          if (i1.toUid && i1.toUid !== uid) return { err: 'TREE_INVITE_TAKEN' };
          if (i1.toPhone && i1.toPhone !== uid) return { err: 'TREE_INVITE_NOT_FOR_YOU' };
        } else if (i1.toUid !== uid) return { err: 'TREE_INVITE_NOT_FOR_YOU' };
        const x = x1.exists ? (x1.data() || {}) : null;
        if (!x) return { retry: true };
        if (x.claimedBy === uid) return { alreadySelf: true, x };
        if (x.claimedBy) return { err: 'TREE_ALREADY_CLAIMED' };
        if (x.isPlaceholder === true) return { err: 'TREE_PLACEHOLDER_INVITE' };
        if (x.isDeceased === true) return { err: 'TREE_NODE_DECEASED' };
        const l = x.claimLock || null;
        let takeover = null;
        if (l && l.inviteId && l.inviteId !== invRef.id) {
          if (l.started === true || (msOf(l.until) || 0) > now) return { err: 'TREE_CLAIM_IN_PROGRESS' };
          takeover = l.inviteId;
        }
        const s = s2.exists ? (s2.data() || {}) : null;
        if (!core.treeSelfNodeIsMine(s, uid)) return { err: 'TREE_SELF_FOREIGN' };
        const myComp = compOf(uid, u1.exists ? u1.data() : null);
        if (x.componentId === myComp) return { err: 'TREE_ALREADY_IN_FAMILY' };
        if (x.componentId !== cX || myComp !== cB) return { retry: true };
        // Эскирган таклиф (§22а-3): таклиф қилувчи ҳозир ҳам шу тугун оиласида бўлсин (улаш бекор қилинган / оиладан чиққан).
        if (i1.fromUid && compOf(String(i1.fromUid), f1.exists ? f1.data() : null) !== x.componentId) {
          t.set(invRef, { status: 'cancelled', cancelledReason: 'stale', cancelledAt: ts() }, { merge: true });
          return { err: 'TREE_INVITE_NOT_FOUND' };
        }
        if (takeover) {
          t.set(db.collection('tree_link_invites').doc(takeover), { status: 'pending', claim: FV.delete() }, { merge: true });
        }
        t.set(tp(xId), { claimLock: { inviteId: invRef.id, uid, until: TS.fromMillis(now + TREE_CLAIM_LOCK_MS), started: false } },
          { merge: true });
        t.set(invRef, {
          status: 'claiming', toUid: uid, claimStartedAt: ts(),
          claim: { ...draft, step: CLAIM_STEP.RESTAMP, startedAt: TS.fromMillis(now), moved: [], users: [], hist: [], histLocked: [],
            refs: [], personalRefs: [], redirects: [] },
        }, { merge: true });
        return { ok: true };
      });
      if (t1.retry) continue;
      if (t1.alreadySelf) {
        await invRef.set({ status: 'accepted', respondedAt: ts(), mergedInto: xId, toUid: uid }, { merge: true });
        return { status: 'accepted', componentId: t1.x.componentId, personId: xId, conflicts: [], inviteId: invRef.id,
          fromUid: inv.fromUid || '', alreadySelf: true };
      }
      if (t1.err) {
        const extra = t1.err === 'TREE_ALREADY_IN_FAMILY' ? { selfId: me.selfId, nodeId: xId } : {};
        if (t1.err === 'TREE_SELF_FOREIGN') {
          console.warn(JSON.stringify({ module: 'tree', action, result: 'refused', errorCode: 'TREE_SELF_FOREIGN',
            user: uid.slice(-4), nodeId: treeLogId(me.selfId) }));
          throw new functions.https.HttpsError('failed-precondition', 'tugun sizniki emas', { code: 'TREE_SELF_FOREIGN' });
        }
        throw treeError(t1.err, extra, { action, uid, nodeId: xId });
      }
      plan = (((await invRef.get()).data() || {}).claim) || null;
    }
    if (!plan) throw treeError('TREE_STALE', {}, { action, uid, nodeId: invRef.id });

    // Давом (resume): қулф ҳали ўзимники бўлсин (T2'гача).
    if (resumed && plan.step < CLAIM_STEP.SELF) await touchLock(invRef, plan, { started: plan.step >= CLAIM_STEP.RESTAMP && plan.absorbed !== plan.target });
    if (plan.step <= CLAIM_STEP.RESTAMP) {
      await restampStep(invRef, plan);
      plan.step = CLAIM_STEP.REFS;
      await invRef.set({ claim: { step: CLAIM_STEP.REFS } }, { merge: true });
    }
    if (plan.step <= CLAIM_STEP.REFS) {
      await refsStep(invRef, plan);
      plan.step = CLAIM_STEP.T2;
      await invRef.set({ claim: { step: CLAIM_STEP.T2 } }, { merge: true });
    }
    let conflicts = plan.conflicts || [];
    if (plan.step <= CLAIM_STEP.T2) {
      conflicts = await t2Step(invRef, plan);
      plan.step = CLAIM_STEP.SELF;
    }
    if (plan.step <= CLAIM_STEP.SELF) {
      await moveRelativeDoc(uid, plan.victimId, plan.survivorId);
      // Бонус қадами (§10.4) — фақат «Ҳа, бу менман»да; миграцияда БЕРИЛМАЙДИ (FamilyLinks'да аввал берилган).
      await invRef.set({ status: 'accepted', respondedAt: ts(), mergedInto: plan.survivorId, claim: { step: CLAIM_STEP.DONE },
        bonus: bonus ? { state: 'pending' } : { state: 'skipped', code: 'MIGRATION' } }, { merge: true });
    }
    // Шу тугундан бошқа `pending` таклифлар энди керак эмас (T2'дан кейин сўров).
    const others = await db.collection('tree_link_invites').where('fromNodeId', '==', plan.survivorId)
      .where('status', '==', 'pending').limit(50).get();
    if (!others.empty) {
      const b = db.batch();
      for (const d of others.docs) if (d.id !== invRef.id) b.set(d.ref, { status: 'cancelled', cancelledReason: 'claimed', cancelledAt: ts() }, { merge: true });
      await b.commit();
    }
    // Профил → X (исм, сурат, жинс, сана) ва иккала нусха (I4); «Мен» ёзуви тугундагидек.
    const us = await usersRef(uid).get();
    try {
      await core.syncSelfRelativePerson(uid, plan.survivorId, us.data() || {}, plan.target);
    } finally {
      await core.syncPersonalCopies(plan.survivorId, { actorUid: uid });
    }
    log({ action, result: 'accepted', user: uid.slice(-4), nodeId: treeLogId(plan.survivorId), inviteId: invRef.id,
      absorbed: plan.nAbsorbed || 0, resumed, conflicts: conflicts.length, duration: Date.now() - started });
    const inv = (await invRef.get()).data() || {};
    return { status: 'accepted', componentId: plan.target, personId: plan.survivorId, conflicts, inviteId: invRef.id,
      fromUid: inv.fromUid || '', resumed };
  }

  /// Қулфни янгилаш (давом ва қайта белгилаш бошланиши): ўзимники бўлмаса — TREE_CLAIM_IN_PROGRESS.
  async function touchLock(invRef, plan, { started = false } = {}) {
    await db.runTransaction(async (t) => {
      const xs = await t.get(tp(plan.survivorId));
      const x = xs.exists ? (xs.data() || {}) : null;
      const l = x && x.claimLock;
      if (!x || !l || l.inviteId !== invRef.id) {
        if (x && x.claimedBy === plan.uid) return; // T2 аввал ўтган
        throw treeError('TREE_CLAIM_IN_PROGRESS', {}, { action: 'claim.lock', uid: plan.uid, nodeId: plan.survivorId });
      }
      t.set(tp(plan.survivorId), { claimLock: { ...l, until: TS.fromMillis(Date.now() + TREE_CLAIM_LOCK_MS),
        started: l.started === true || started } }, { merge: true });
    });
  }

  /// 2-қадам: `absorbed → target` (тугунлар, users, тарих) бўлаклаб; ҳар бўлак id'лари таклифга (Undo учун) шу batch'да.
  async function restampStep(invRef, plan) {
    if (plan.absorbed === plan.target) return;
    await touchLock(invRef, plan, { started: true });
    const loop = async (q, each, field) => {
      for (;;) {
        const s = await q.limit(TREE_RESTAMP_CHUNK).get();
        if (s.empty) return;
        const b = db.batch();
        const extra = { locked: [] };
        for (const d of s.docs) each(b, d, extra);
        const claim = { [field]: FV.arrayUnion(...s.docs.map((d) => d.id)) };
        if (extra.locked.length) claim.histLocked = FV.arrayUnion(...extra.locked);
        b.set(invRef, { claim }, { merge: true });
        await b.commit();
      }
    };
    await loop(db.collection('tree_persons').where('componentId', '==', plan.absorbed),
      (b, d) => b.set(d.ref, { componentId: plan.target, updatedAt: ts() }, { merge: true }), 'moved');
    await loop(db.collection('users').where('treeComponentId', '==', plan.absorbed),
      (b, d) => b.set(d.ref, { treeComponentId: plan.target }, { merge: true }), 'users');
    await loop(db.collection('tree_history').where('componentId', '==', plan.absorbed), (b, d, extra) => {
      const h = d.data() || {};
      const patch = { componentId: plan.target };
      if (TREE_COMPONENT_BOUND_TYPES.includes(h.type) && h.undoable !== false && !h.undone) {
        patch.undoable = false;
        extra.locked.push(d.id);
      }
      b.set(d.ref, patch, { merge: true });
    }, 'hist');
    // Ютилган компонент кеш нусхаси (§4.3): meta + snap/* ўчади.
    const meta = db.collection('tree_components').doc(plan.absorbed);
    const parts = await meta.collection('snap').get();
    const b = db.batch();
    for (const d of parts.docs) b.delete(d.ref);
    b.delete(meta);
    await b.commit();
  }

  /// 3-қадам: S → X ҳаволалари (тугунлар: 5 тенглик сўрови + S.pastMarriages шериклари; шахсий рўйхатлар — cB аъзолари;
  /// redirect'лар). Ҳар ўзгариш таклифга ёзилади (Undo). Қайта юриш — ўзгариш йўқ.
  async function refsStep(invRef, plan) {
    const S = plan.victimId;
    const X = plan.survivorId;
    const col = db.collection('tree_persons');
    const qs = await Promise.all([
      ...TREE_LINK_FIELDS.map((f) => col.where(f, '==', S).get()),
      ...ARRAY_REF_FIELDS.map((f) => col.where(f, 'array-contains', S).get()),
    ]);
    const docs = new Map();
    for (const q of qs) for (const d of q.docs) docs.set(d.id, d);
    const ss = await tp(S).get();
    const pm = ss.exists && Array.isArray((ss.data() || {}).pastMarriages) ? ss.data().pastMarriages : [];
    const partnerIds = pm.map((e) => e && e.spouseId).filter((id) => id && !docs.has(id) && id !== S);
    if (partnerIds.length) for (const d of await db.getAll(...partnerIds.map(tp))) if (d.exists) docs.set(d.id, d);
    const changes = [];
    let b = db.batch();
    let n = 0;
    for (const [id, d] of docs) {
      if (id === S) continue;
      const patch = swapRefs(d.data() || {}, id, S, X);
      const fields = Object.keys(patch);
      if (!fields.length) continue;
      b.set(d.ref, { ...patch, updatedAt: ts() }, { merge: true });
      changes.push({ id, fields });
      n += 1;
      if (n >= TREE_RESTAMP_CHUNK) {
        b.set(invRef, { claim: { refs: FV.arrayUnion(...changes.splice(0)) } }, { merge: true });
        await b.commit();
        b = db.batch();
        n = 0;
      }
    }
    if (n || changes.length) {
      if (changes.length) b.set(invRef, { claim: { refs: FV.arrayUnion(...changes) } }, { merge: true });
      await b.commit();
    }
    // Шахсий рўйхатлар (cB аъзолари; янги фойдаланувчида — 1 рўйхат).
    const personal = [];
    for (const m of plan.members || []) personal.push(...await core.rewriteRelativePersonRefs(m, S, X));
    // tree_redirects where to == S → X (занжир қисқаради).
    const rs = await db.collection('tree_redirects').where('to', '==', S).get();
    const rb = db.batch();
    for (const d of rs.docs) if (d.id !== X) rb.set(d.ref, { to: X }, { merge: true });
    const claim = {};
    if (personal.length) claim.personalRefs = FV.arrayUnion(...personal);
    if (rs.size) claim.redirects = FV.arrayUnion(...rs.docs.map((d) => d.id).filter((id) => id !== X));
    if (Object.keys(claim).length) rb.set(invRef, { claim }, { merge: true });
    await rb.commit();
  }

  /// 4-қадам (T2): X claim қилинади, S ўчади. X'нинг БЎШ боғланишлари S'дан; иккаласида ҳар хил — `conflicts` (ёзилмайди).
  async function t2Step(invRef, plan) {
    const S = plan.victimId;
    const X = plan.survivorId;
    const uid = plan.uid;
    return db.runTransaction(async (t) => {
      const [is, xs, ss, rs] = await t.getAll(invRef, tp(X), tp(S), redirRef(S));
      const inv = is.exists ? (is.data() || {}) : {};
      const c = inv.claim || {};
      if (inv.status !== 'claiming' || c.uid !== uid) throw treeError('TREE_INVITE_TAKEN', {}, { action: 'claim.t2', uid, nodeId: invRef.id });
      const x = xs.exists ? (xs.data() || {}) : null;
      if (!x || !x.claimLock || x.claimLock.inviteId !== invRef.id) {
        throw treeError('TREE_CLAIM_IN_PROGRESS', {}, { action: 'claim.t2', uid, nodeId: X });
      }
      const s = ss.exists ? (ss.data() || {}) : null;
      const clean = (v) => (v && v !== X && v !== S ? v : null);
      const patch = { claimedBy: uid, componentId: plan.target };
      const conflicts = [];
      for (const f of TREE_LINK_FIELDS) {
        const xv = clean(x[f]);
        const sv = s ? clean(s[f]) : null;
        if (!xv && sv) patch[f] = sv;
        else if (xv && sv && xv !== sv) conflicts.push({ field: f, nodeId: X, keptId: xv, otherId: sv });
        if (x[f] && !xv) patch[f] = null; // ўзига ҳавола (X ↔ S) ташланади
      }
      if (s) {
        if (!x.gender && s.gender) patch.gender = s.gender;
        if (!x.birthDate && s.birthDate) patch.birthDate = s.birthDate;
        if (!x.photoUrl && s.photoUrl) { patch.photoUrl = s.photoUrl; patch.photoPath = s.photoPath || ''; }
        if (x.birthYear == null && s.birthYear != null) patch.birthYear = s.birthYear;
        const pmOf = (n) => (Array.isArray(n.pastMarriages) ? n.pastMarriages : []).filter((e) => e && clean(e.spouseId));
        const pm = pmOf(x);
        for (const e of pmOf(s)) if (!pm.some((y) => y.spouseId === e.spouseId)) pm.push(e);
        if (pm.length !== pmOf(x).length) patch.pastMarriages = pm.slice(-10);
        for (const f of ARRAY_REF_FIELDS) {
          const a = (Array.isArray(x[f]) ? x[f] : []).filter(clean);
          const u = [...new Set([...a, ...(Array.isArray(s[f]) ? s[f] : []).filter(clean)])];
          if (u.length !== a.length) patch[f] = u.slice(-20);
        }
      }
      const xBefore = {};
      for (const k of Object.keys(patch)) xBefore[k] = x[k] === undefined ? null : x[k];
      t.set(tp(X), { ...patch, claimLock: FV.delete(), updatedAt: ts() }, { merge: true });
      if (s) t.delete(tp(S));
      if (!rs.exists) t.set(redirRef(S), { to: X, createdAt: ts() });
      else if ((rs.data() || {}).to !== X) t.set(redirRef(S), { to: X }, { merge: true });
      t.set(usersRef(uid), { treePersonId: X, treeComponentId: plan.target }, { merge: true });
      const changes = [
        { nodeId: X, field: 'claimed', before: false, after: true },
        ...(s ? [{ nodeId: S, field: 'exists', before: true, after: false }] : []),
      ];
      for (const f of TREE_LINK_FIELDS) if (f in patch) changes.push(core.historyChange(X, f, xBefore[f], patch[f]));
      const historyId = core.writeTreeHistoryV2(t, {
        type: 'claim', kind: 'claim', componentId: plan.target, actorUid: uid, actorNodeId: X, opId: '',
        summary: `«${x.fullName || ''}» ёзувини ўз ҳисобига олди`.slice(0, 300), changes, undoable: true,
        undo: { claim: { inviteId: invRef.id, xBefore, xAfter: patch, sBefore: s ? core.stripServerFields(s) : null } },
      });
      t.set(invRef, { mergedInto: X, claim: { step: CLAIM_STEP.SELF, historyId, conflicts } }, { merge: true });
      return conflicts;
    });
  }

  /// 5-қадам (ва миграция бирлаштириши): шахсий ёзув S → X — «Мен» ёзуви S → X (аввал X яратилади, кейин S ўчади — ўз туғилган куни индекси тўғри кўчади;
  /// photos ҳужжатлари нусхаланади, Storage файллари ўзгармайди). X'да caller ёзуви бор бўлса — бўш CRM майдонлари
  /// тўлдирилади. Қайта юриш: S йўқ — тайёр.
  async function moveRelativeDoc(uid, S, X) {
    if (!S || !X || S === X) return false;
    const from = relRef(uid, S);
    const to = relRef(uid, X);
    const [fs, xs] = await db.getAll(from, to);
    if (!fs.exists) return false;
    const d = fs.data() || {};
    if (!xs.exists) {
      await to.set({ ...d, updatedAt: ts() }, { merge: true });
    } else {
      const cur = xs.data() || {};
      const fill = {};
      for (const k of ['phone', 'address', 'notes', 'relationDegree', 'side']) if (!cur[k] && d[k]) fill[k] = d[k];
      if (d.isSelf === true) fill.isSelf = true;
      if (Object.keys(fill).length) await to.set({ ...fill, updatedAt: ts() }, { merge: true });
    }
    const photos = await from.collection('photos').get();
    if (!photos.empty) {
      const b = db.batch();
      for (const p of photos.docs) b.set(to.collection('photos').doc(p.id), p.data() || {}, { merge: true });
      await b.commit();
    }
    await core.deleteRelativePersonDocAdmin(uid, S);
    return true;
  }

  /// Claim Undo (§11): тугунлар/users/тарих absorbed'га, S тикланади, redirect ва ҳаволалар X → S, «Мен» ёзуви X → S,
  /// X олдинги ҳолатига (claimedBy йўқ, олдинги боғланишлар), `users/{claimer}.treePersonId = S`, таклиф `undone`.
  /// Ҳуқуқ: компонент аъзоси (undoTreeOperation текширади). Кейин X'ни бошқа одам эгаллаган ёки X'нинг claim берган
  /// боғланишлари ўзгарган бўлса — рад (TREE_CLAIMED_LOCKED / TREE_UNDO_CONFLICT). Қайтаради: { ok, inviteId, claimUid, fromUid }.
  async function undoClaim({ uid, hRef }) {
    const hs = await hRef.get();
    const h = hs.exists ? (hs.data() || {}) : null;
    const u = (h && h.undo && h.undo.claim) || null;
    if (!u || !u.inviteId) throw treeError('TREE_NODE_NOT_FOUND');
    const invRef = db.collection('tree_link_invites').doc(u.inviteId);
    const inv = (await invRef.get()).data() || {};
    const c = inv.claim || {};
    const X = c.survivorId;
    const S = c.victimId;
    const claimUid = c.uid;
    if (inv.status !== 'accepted' || !X || !S || !claimUid) throw treeError('TREE_UNDO_CONFLICT', { fields: ['status'] });
    const res = await db.runTransaction(async (t) => {
      const [h2, xs, ss] = await t.getAll(hRef, tp(X), tp(S));
      if ((h2.data() || {}).undone) return { already: true };
      const x = xs.exists ? (xs.data() || {}) : null;
      if (!x) throw treeError('TREE_UNDO_CONFLICT', { fields: ['exists'] });
      if ((x.claimedBy || '') !== claimUid) throw core.treeClaimedLockedError('undoTreeOperation', uid, X, ['claimedBy']);
      if (ss.exists) throw treeError('TREE_UNDO_CONFLICT', { fields: ['exists'] });
      const conflicts = [];
      for (const f of TREE_LINK_FIELDS) if (f in (u.xAfter || {}) && !sameVal(x[f], u.xAfter[f])) conflicts.push(f);
      if (conflicts.length) throw treeError('TREE_UNDO_CONFLICT', { fields: conflicts }, { action: 'undoTreeOperation', uid, nodeId: X });
      const restore = { componentId: c.cX || x.componentId };
      for (const [k, v] of Object.entries(u.xBefore || {})) {
        if (k === 'componentId') continue;
        restore[k] = v === null || v === undefined ? (k === 'claimedBy' ? FV.delete() : null) : v;
      }
      restore.claimedBy = FV.delete();
      t.set(tp(X), { ...restore, updatedAt: ts() }, { merge: true });
      if (u.sBefore) t.set(tp(S), { ...u.sBefore, componentId: c.cB, updatedAt: ts() });
      t.delete(redirRef(S));
      t.set(usersRef(claimUid), { treePersonId: S, treeComponentId: c.cB }, { merge: true });
      t.set(invRef, { status: 'undone', undoneAt: ts() }, { merge: true });
      t.set(hRef, { undone: true, undoneAt: ts(), undoneBy: uid }, { merge: true });
      core.writeTreeHistoryV2(t, {
        type: 'undo', kind: 'undo', componentId: h.componentId || '', actorUid: uid, opId: '',
        summary: `Қайтарилди: ${h.summary || 'claim'}`.slice(0, 300), undoable: false, undoOf: hRef.id,
        changes: [{ nodeId: X, field: 'claimed', before: true, after: false }, { nodeId: S, field: 'exists', before: false, after: true }],
      });
      return { ok: true };
    });
    if (res.already) return { ok: true, alreadyUndone: true };
    const back = async (ids, ref, field, from, to, extra = () => ({})) => {
      const want = (ids || []).filter((id) => id && id !== X && id !== S);
      for (let i = 0; i < want.length; i += TREE_RESTAMP_CHUNK) {
        const snaps = await db.getAll(...want.slice(i, i + TREE_RESTAMP_CHUNK).map(ref));
        const b = db.batch();
        let n = 0;
        for (const s of snaps) {
          if (!s.exists || (s.data() || {})[field] !== from) continue;
          b.set(s.ref, { [field]: to, ...extra(s) }, { merge: true });
          n += 1;
        }
        if (n) await b.commit();
      }
    };
    if (c.absorbed !== c.target) {
      await back(c.moved, tp, 'componentId', c.target, c.absorbed, () => ({ updatedAt: ts() }));
      await back((c.users || []).filter((id) => id !== claimUid), usersRef, 'treeComponentId', c.target, c.absorbed);
      const locked = new Set(c.histLocked || []);
      await back(c.hist, (id) => db.collection('tree_history').doc(id), 'componentId', c.target, c.absorbed,
        (s) => (locked.has(s.id) ? { undoable: (s.data() || {}).v === 2 ? true : FV.delete() } : {}));
      // Claim'дан КЕЙИН ютилган томон одамлари яратган тугунлар ҳам ўз оиласига қайтади (legacy link Undo каби, шарҳ
      // 2026-12-24); мақсад томондаги одам ҳисобига уланган тугун — қолади.
      const side = new Set([...(c.users || []), ...(c.absorbed === c.cB ? [claimUid] : [])]);
      const moved = new Set([...(c.moved || []), X, S]);
      for (const owner of side) {
        const q = await db.collection('tree_persons').where('ownerUid', '==', owner).get();
        const b = db.batch();
        let n = 0;
        for (const d of q.docs) {
          const x = d.data() || {};
          if (moved.has(d.id) || x.componentId !== c.target || (x.claimedBy && !side.has(x.claimedBy))) continue;
          b.set(d.ref, { componentId: c.absorbed, updatedAt: ts() }, { merge: true });
          n += 1;
        }
        if (n) await b.commit();
      }
    }
    // Ҳаволалар X → S (фақат ҳали X бўлса).
    const refs = c.refs || [];
    for (let i = 0; i < refs.length; i += TREE_RESTAMP_CHUNK) {
      const part = refs.slice(i, i + TREE_RESTAMP_CHUNK);
      const snaps = await db.getAll(...part.map((r) => tp(r.id)));
      const b = db.batch();
      let n = 0;
      snaps.forEach((s) => {
        if (!s.exists) return;
        const patch = swapRefs(s.data() || {}, s.id, X, S);
        if (Object.keys(patch).length) { b.set(s.ref, { ...patch, updatedAt: ts() }, { merge: true }); n += 1; }
      });
      if (n) await b.commit();
    }
    if ((c.redirects || []).length) {
      const b = db.batch();
      for (const id of c.redirects) b.set(redirRef(id), { to: S }, { merge: true });
      await b.commit();
    }
    await core.undoRelativeRefChanges(c.personalRefs || [], X, S);
    await moveRelativeDoc(claimUid, X, S);
    await core.syncPersonalCopies(X, { actorUid: uid });
    await core.syncPersonalCopies(S, { actorUid: uid });
    log({ action: 'undoClaim', result: 'ok', user: uid.slice(-4), nodeId: treeLogId(X), inviteId: invRef.id });
    return { ok: true, inviteId: invRef.id, claimUid, fromUid: inv.fromUid || '' };
  }

  /// Таклиф юборувчи рақамини тасдиқлаганми (Q7). phoneGate йўқ (тест) — текширилмайди.
  async function inviterVerified(fromUid) {
    if (!TREE_INVITER_VERIFY_REQUIRED || !phoneGate || !fromUid) return true;
    return (await phoneGate.statusFor(fromUid)).verified === true;
  }

  return {
    TREE_INVITE_LINK_TTL_DAYS, TREE_INVITER_VERIFY_REQUIRED, TREE_CLAIM_LOCK_MS, CLAIM_STEP,
    newInviteToken, inviteTokenValid, inviteDocIdForToken, resolveChain, swapRefs, claimCore, undoClaim, moveRelativeDoc, inviterVerified,
  };
}

module.exports = {
  makeTreeClaim, newInviteToken, inviteTokenValid, inviteDocIdForToken,
  TREE_INVITE_LINK_TTL_DAYS, TREE_INVITER_VERIFY_REQUIRED, TREE_CLAIM_LOCK_MS, CLAIM_STEP,
};
