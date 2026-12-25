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
 * Бекор қилиш (аудит 2, fix2 2026-12-24): T2 ҳеч қачон ўта олмаса (X ўчган/бирлаштирилган, бошқа ҳисобга уланган,
 * вафот этган, «Мен» ўзгарган, X қулфи йўқолган) — `abortClaim`: 2-3 қадамлар қайтади, ижаралар/қулф бўшайди, таклиф
 * `cancelled` (`claim_aborted`) ёки `pending`, иккала оила тарихида `claim_abort`. Тирик `claimLock`ли тугунни ўчириш,
 * бирлаштириш, вафот белгилаш ва ижарадаги оилада Undo/бирлаштириш — TREE_CLAIM_IN_PROGRESS (index.js, tree_core,
 * tree_family, tree_fl_place); триггер (эски илова рўйхатдан ўчирди) рад эта олмайди — тугун ўчмайди, эгалик олинади.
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
/// Бошланган (`started`) claim шунча вақт `claiming`да турса — осилиб қолган ҳисобланади: `treeClaimJanitor` (index.js,
/// ҳар 15 дақиқа) уни claim эгаси номидан давом эттиради, `--verify` рўйхатлайди (аудит F2, fixer 2026-12-24). Бошланган
/// claim'ни бошқа claim ЭГАЛЛАМАЙДИ (ярим кўчган оила устидан янги кўчиш бошланмасин) — фақат давом эттирилади.
const TREE_CLAIM_STALE_MS = 30 * 60 * 1000;
/// Janitor бир тикда давом эттирадиган осилган claim'лар (ўтиш одатда сониялар — бир вақтда кўп бўлмайди).
const TREE_CLAIM_JANITOR_LIMIT = 20;
/// R1 (REVIEW 2026-12-25): janitor битта осилган claim'ни кўпи билан шунча марта давом эттиради. Эга 2026-12-25 «ҳа,
/// 3 та уриниш ва хабарни қўш» (аввал 8 эди): 15 дақиқалик тик, claim [TREE_CLAIM_STALE_MS]дан кейин олинади — тугма
/// босилгандан тахминан 1–1¼ соат ичида ҳал бўлади. Ҳар уриниш `claim.resumeAttempts` ни транзакцияда +1 қилади
/// (йўқ = 0; тик қайта юрса ёки икки тик устма-уст тушса ҳам ортиқча уриниш йўқ). Чегарада — [abortClaim] (`reopen`:
/// оилалар қайтади, таклиф `pending`/`queued`) ва даъвогарга БИТТА хабар: «Ҳа, бу менман»ни қайта босинг
/// ([takeGaveUpNotice]; матн — index.js `TREE_LINK_NOTICE.claim_gave_up`). T2 ўтган бўлса (бекор қилиб бўлмайди) —
/// `claim.gaveUp` белгиси, janitor уни бошқа давом эттирмайди, хабар ЙЎҚ (лог TREE_CLAIM_GAVE_UP — қўлда кўриш).
const CLAIM_RESUME_ATTEMPTS_MAX = 3;
/// Аудит 2 (fix2 2026-12-24): `claiming` таклифлар doc id тартибида саҳифалаб ўқилади (аввал биринчи 20 таси тартибсиз —
/// 20 та янги claim эскисини абадий яширарди). Тикда кўпи билан SIZE × PAGES ҳужжат (одатда 0-1).
const TREE_CLAIM_JANITOR_PAGE_SIZE = 50;
const TREE_CLAIM_JANITOR_MAX_PAGES = 10;
/// Аудит 2 (fix2, A2-3): `accepted`дан кейин йиқилган бонус қадами (`bonus.state == 'pending'`) — janitor шунча вақт
/// ўтгач қайта юритади (жонли callable билан пойга бўлмасин). treeBonusStep идемпотент (грант t.create, link транзакцияда).
const TREE_BONUS_SWEEP_AGE_MS = 5 * 60 * 1000;
/// T2 шу кодлардан бири билан рад этса — claim тугай оладими, текширилади ([claimBroken]); тугай олмаса — бекор ([abortClaim]).
const TREE_CLAIM_ABORT_CHECK = Object.freeze(['TREE_CLAIM_IN_PROGRESS', 'TREE_CLAIM_SELF_CHANGED', 'TREE_ALREADY_CLAIMED',
  'TREE_NODE_DECEASED', 'TREE_PLACEHOLDER_INVITE']);
/// Қайта белгилаш бўлаги (Firestore batch ≤ 500 ёзув; + таклиф ҳужжати).
const TREE_RESTAMP_CHUNK = 400;
/// Ёзув тўсиғи ([claimFence]): таклиф орада янгиланган бўлса (ва claim ҳали тирик) — тўплам шунча марта қайта юборилади.
const TREE_CLAIM_FENCE_RETRIES = 5;
/// Шахсий рўйхатлардаги S ҳаволалари (collectionGroup тенглик сўрови) — битта сўровда кўпи билан (аудит F3).
const TREE_PERSONAL_REF_LIMIT = 2000;
/// Ютилган компонентдаги шу турдаги тарих ёзувлари компонентга боғлиқ — қайта белгилангач `undoable:false` (§10.3-3).
const TREE_COMPONENT_BOUND_TYPES = Object.freeze(['link', 'merge', 'claim', 'delete', 'migrate']);
const CLAIM_STEP = Object.freeze({ T1: 1, RESTAMP: 2, REFS: 3, T2: 4, SELF: 5, DONE: 6 });
const TOKEN_RE = /^[A-Za-z0-9_-]{32}$/;
const ARRAY_REF_FIELDS = Object.freeze(['olderThanIds', 'youngerThanIds']);
/// Claim Undo'да тикланадиган X майдонлари (аудит F5): syncSelf профилдан ёзадиганлар + исм қисмлари.
const TREE_IDENTITY_FIELDS = Object.freeze(['fullName', 'firstName', 'lastName', 'patronymic', 'photoUrl', 'photoPath', 'gender',
  'birthDate', 'birthYear']);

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
  const Filter = admin.firestore.Filter;
  const ts = () => FV.serverTimestamp();
  const tp = (id) => db.collection('tree_persons').doc(id);
  const relRef = (u, id) => db.collection('relatives').doc(u).collection('people').doc(id);
  const usersRef = (id) => db.collection('users').doc(id);
  const redirRef = (id) => db.collection('tree_redirects').doc(id);
  const { treeError, treeLogId, sameVal, TREE_LINK_FIELDS } = core;
  const log = (o) => console.log(JSON.stringify({ module: 'tree', ...o }));
  const msOf = (v) => (v && typeof v.toMillis === 'function' ? v.toMillis() : null);
  const compOf = (uid, u) => String((u && u.treeComponentId) || core.treeComponentIdFor(uid));
  /// Компонент ижараси (аудит F1, fixer 2026-12-24): `tree_claim_leases/{componentId}` `{inviteId, uid, until, started}` —
  /// фақат сервер (rules ёпиқ). Claim T1'да ИККАЛА компонентни (X оиласи ва чақирувчи оиласи) олади, T2 бўшатади: бир
  /// вақтда бир компонентни фақат битта claim кўчиради (бир одам икки ҳаволани очса ёки икки claimer бир оилани икки
  /// томонга кўчирса оила бўлинмасин). Бошланган (`started`) ижара муддати ўтса ҳам банд — фақат шу claim давом этади.
  const leaseRef = (cid) => db.collection('tree_claim_leases').doc(cid);
  /// Шахсий ёзув кўчишининг тўлиқ олдинги нусхаси (телефон/изоҳ бор — тарихга ёзилмайди, §40): фақат сервер (rules ёпиқ).
  const privRef = (key) => db.collection('tree_undo_private').doc(key);
  function leaseBusy(snap, inviteId, now) {
    const l = snap && snap.exists ? (snap.data() || {}) : null;
    return !!l && !!l.inviteId && l.inviteId !== inviteId && (l.started === true || (msOf(l.until) || 0) > now);
  }
  const leaseIds = (plan) => [...new Set([plan.cX, plan.cB].filter(Boolean))];
  /// Компонент ҳозир бирор claim кўчиришида (ижара бошланган ёки муддати ўтмаган) — бирлаштириш/Undo рад этади (аудит 2).
  async function claimLeaseBusy(cid, now = Date.now()) {
    if (!cid) return false;
    return leaseBusy(await leaseRef(cid).get(), '', now);
  }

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
    let me = null;
    let plan = null;
    let planSnap = null;
    let resumed = false;
    let wasReset = false;
    let channel = '';
    for (let attempt = 0; attempt < 3 && !plan; attempt += 1) {
      // Ҳар уринишда ЖОРИЙ «Мен» ва оила (орада бошқа claim уни кўчирган бўлиши мумкин — эскирган режа тузилмасин).
      me = await core.ensureTreeForUid(uid);
      const is = await invRef.get();
      if (!is.exists) throw treeError('TREE_INVITE_NOT_FOUND', {}, { action, uid, nodeId: invRef.id });
      const inv = is.data() || {};
      channel = String(inv.channel || '');
      const c = inv.claim || null;
      if (c && c.uid === uid && (inv.status === 'claiming' || inv.status === 'accepted')) {
        if (inv.status === 'accepted' || c.step >= CLAIM_STEP.DONE) {
          return { status: 'accepted', componentId: c.target, personId: inv.mergedInto || c.survivorId, conflicts: c.conflicts || [],
            inviteId: invRef.id, fromUid: inv.fromUid || '', replay: true };
        }
        // Бекор қилиш бошланган (аудит 2) — охирига етказилади, claim давом этмайди.
        if (c.aborting) {
          await abortClaim(invRef, c, { code: String(c.aborting), reopen: c.abortReopen === true }, action);
          throw treeError(String(c.aborting), {}, { action, uid, nodeId: c.survivorId || invRef.id });
        }
        // Бошланмаган claim (T1 ўтган, кўчиш бошланмаган) давомида оилалар ўзгарган бўлса — режа эскирган: таклиф
        // бошланғич ҳолатига қайтади ва режа қайта тузилади (аудит F1; бошланган claim'да компонентлар ижарада — ўзгармайди).
        // Аудит 2: «бошланди» X қулфидан ВА ижаралардан (X ўчиб кетган бўлса ҳам бошланган claim бошланмаган деб
        // ҳисобланмасин — ярим кўчган оила ва `started` ижаралар ташлаб кетилмасин; у [abortClaim] орқали қайтади).
        if (c.step <= CLAIM_STEP.RESTAMP) {
          const [xs0, us0, ...ls0] = await db.getAll(tp(String(c.survivorId || '-')), usersRef(uid), ...leaseIds(c).map(leaseRef));
          const l0 = xs0.exists ? ((xs0.data() || {}).claimLock || null) : null;
          const begun = (!!l0 && l0.inviteId === invRef.id && l0.started === true)
            || ls0.some((l) => l.exists && (l.data() || {}).inviteId === invRef.id && (l.data() || {}).started === true);
          if (!begun && (compOf(uid, us0.exists ? us0.data() : null) !== c.cB
            || String(((xs0.exists ? xs0.data() : null) || {}).componentId || '') !== c.cX)) {
            await invRef.set({ status: channel === 'familylinks' ? 'queued' : 'pending', claim: FV.delete() }, { merge: true });
            wasReset = true;
            continue;
          }
        }
        plan = { ...c, startedAtMs: msOf(c.startedAt) || 0 };
        planSnap = is;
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
      // Аудит 2 (A2-5): эскирган режа шу чақирувда ташланди — янги T1'дан олдин таклиф юборувчи тасдиғи (Q7) қайта
      // (respondTreeLinkInvite давомда — «ўз claim'и» — уни текширмайди). FamilyLinks жуфтлиги (миграция) — эскидек.
      if (wasReset && channel !== 'familylinks' && !(await inviterVerified(String(inv.fromUid || '')))) {
        throw treeError('TREE_INVITER_NOT_VERIFIED', {}, { action, uid, nodeId: invRef.id });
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
      // Аудит F3: cB аъзолари рўйхати (≤ 2000 users ўқиш) ЙЎҚ — шахсий ҳаволалар refs қадамида collectionGroup сўрови билан.
      const draft = { uid, survivorId: xId, victimId: me.selfId, cX, cB, absorbed, target, members: [], nAbsorbed: Math.min(nX, nB) };
      const t1 = await db.runTransaction(async (t) => {
        const [s1, x1, s2, u1, f1, lX, lB] = await t.getAll(invRef, tp(xId), tp(me.selfId), usersRef(uid),
          usersRef(String(inv.fromUid || '-')), leaseRef(cX), leaseRef(cB));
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
        // Аудит F1: иккала компонент ҳозир бошқа claim кўчиришида бўлмасин (бир одамнинг икки таклифи ҳам шу ерда тўхтайди).
        if (leaseBusy(lX, invRef.id, now) || leaseBusy(lB, invRef.id, now)) return { err: 'TREE_CLAIM_IN_PROGRESS' };
        const s = s2.exists ? (s2.data() || {}) : null;
        if (!core.treeSelfNodeIsMine(s, uid)) return { err: 'TREE_SELF_FOREIGN' };
        const myComp = compOf(uid, u1.exists ? u1.data() : null);
        if (x.componentId === myComp) return { err: 'TREE_ALREADY_IN_FAMILY' };
        if (x.componentId !== cX || myComp !== cB) return { retry: true };
        if (String((u1.exists ? u1.data() : {}).treePersonId || me.selfId) !== me.selfId) return { retry: true };
        // Эскирган таклиф (§22а-3): таклиф қилувчи ҳозир ҳам шу тугун оиласида бўлсин (улаш бекор қилинган / оиладан чиққан).
        if (i1.fromUid && compOf(String(i1.fromUid), f1.exists ? f1.data() : null) !== x.componentId) {
          t.set(invRef, { status: 'cancelled', cancelledReason: 'stale', cancelledAt: ts() }, { merge: true });
          return { err: 'TREE_INVITE_NOT_FOUND' };
        }
        if (takeover) {
          t.set(db.collection('tree_link_invites').doc(takeover), { status: 'pending', claim: FV.delete() }, { merge: true });
        }
        const until = TS.fromMillis(now + TREE_CLAIM_LOCK_MS);
        t.set(tp(xId), { claimLock: { inviteId: invRef.id, uid, until, started: false } }, { merge: true });
        for (const cid of [cX, cB]) t.set(leaseRef(cid), { inviteId: invRef.id, uid, until, started: false, updatedAt: ts() });
        t.set(invRef, {
          status: 'claiming', toUid: uid, claimStartedAt: ts(),
          claim: { ...draft, step: CLAIM_STEP.RESTAMP, startedAt: TS.fromMillis(now), moved: [], users: [], hist: [], histLocked: [],
            refs: [], personalRefs: [], redirects: [] },
        }, { merge: true });
        return { ok: true, startedAtMs: now };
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
      // T1 ёзган claim'нинг ўзи (қайта ўқилмайди).
      plan = { ...draft, step: CLAIM_STEP.RESTAMP, moved: [], users: [], hist: [], histLocked: [], refs: [], personalRefs: [],
        redirects: [], t1At: Date.now(), startedAtMs: t1.startedAtMs };
    }
    if (!plan) throw treeError('TREE_STALE', {}, { action, uid, nodeId: invRef.id });
    // FamilyLinks жуфтлиги (миграция / hook) — бонус ҲЕЧ ҚАЧОН (ensureMyTree ёки janitor давом эттирса ҳам; аудит F6).
    const giveBonus = bonus && channel !== 'familylinks';
    // Ёзув тўсиғи (эга 2026-12-25): T1…T2 орасидаги ҳар ёзув фақат ШУ claim ҳали тирик бўлса ўтади — `claiming`, шу
    // одамники, шу уриниш (`startedAt`) ва бекор қилиш бошланмаган. Акс ҳолда ижрочи тўхтайди ([claimFence]).
    const fence = claimFence(invRef, plan, (inv) => {
      const c = inv.claim || {};
      return inv.status === 'claiming' && c.uid === uid && !c.aborting && (msOf(c.startedAt) || 0) === (plan.startedAtMs || 0);
    }, planSnap);

    let conflicts = plan.conflicts || [];
    try {
      // Давом (resume): қулф ҳали ўзимники бўлсин (T2'гача).
      if (resumed && plan.step < CLAIM_STEP.SELF) await touchLock(invRef, plan, { started: plan.step >= CLAIM_STEP.RESTAMP && plan.absorbed !== plan.target });
      if (plan.step <= CLAIM_STEP.RESTAMP) {
        await restampStep(invRef, plan, fence);
        plan.step = CLAIM_STEP.REFS;
        await fence.step(CLAIM_STEP.REFS);
      }
      if (plan.step <= CLAIM_STEP.REFS) {
        await refsStep(invRef, plan, fence);
        plan.step = CLAIM_STEP.T2;
        await fence.step(CLAIM_STEP.T2);
      }
      if (plan.step <= CLAIM_STEP.T2) {
        const r2 = await t2Step(invRef, plan);
        conflicts = r2.conflicts;
        plan.historyId = r2.historyId;
        plan.step = CLAIM_STEP.SELF;
      }
    } catch (e) {
      // Аудит 2 (A2-1): T2 (ёки давомдаги қулф текшируви) рад этди — claim умуман тугай оладими? X ўчган/бирлаштирилган,
      // бошқа ҳисобга уланган, вафот этган, «Мен» ўзгарган бўлса — ҲЕЧ ҚАЧОН: ўша claim бекор қилинади (оилалар
      // қайтади, ижара/қулф бўшайди), фойдаланувчига ўша сабаб коди. Акс ҳолда (вақтинча банд) — хато эскидек.
      const code = (e && e.details && e.details.code) || '';
      if (TREE_CLAIM_ABORT_CHECK.includes(code)) {
        const why = await claimBroken(invRef, plan);
        if (why && await abortClaim(invRef, plan, why, action)) {
          throw treeError(why.code, {}, { action, uid, nodeId: plan.survivorId });
        }
      }
      throw e;
    }
    if (plan.step <= CLAIM_STEP.SELF) {
      // «Мен» ёзуви S → X; X'да аввал ёзув бўлган бўлса — Undo учун тўлиқ нусха фақат серверда (аудит F8).
      const mv = await moveRelativeDoc(uid, plan.victimId, plan.survivorId, { undoKey: plan.historyId || '' });
      // Бонус қадами (§10.4) — фақат «Ҳа, бу менман»да; миграцияда БЕРИЛМАЙДИ (FamilyLinks'да аввал берилган).
      await invRef.set({ status: 'accepted', respondedAt: ts(), mergedInto: plan.survivorId,
        claim: { step: CLAIM_STEP.DONE, ...(mv ? { selfMove: mv } : {}) },
        bonus: giveBonus ? { state: 'pending' } : { state: 'skipped', code: 'MIGRATION' } }, { merge: true });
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

  /// Ёзув тўсиғи (эга 2026-12-25 «шу версияда қил» — пойга: олдинга юриш ↔ бекор қилиш ↔ бекор қилиш).
  /// Symptom: одам «Ҳа, бу менман»ни қайта босган пайтда janitor claim'ни бекор қилса, олдинга юраётган ижрочи бекордан
  /// КЕЙИН ҳам ёзарди (тугун/ҳавола мақсад оилада қолар, ижара қайта пайдо бўлар, очиқ таклифда ортиқча `claim` қолар
  /// эди); икки бекор қилувчидан ютқазгани эса шу орада бошланган ЯНГИ claim'ни «қайтариб» оилани бўлиб юборарди.
  /// Root cause: T1…T2 орасидаги ва қайтариш ёзувлари таклиф ҳолатини текширмасдан (кўр-кўрона batch) юбориларди.
  /// Fix: ҳар ёзув тўплами таклиф ҳужжатини ҳам ШУ batch'да `lastUpdateTime` шарти билан янгилайди. Таклифга бошқа ҳар
  /// қандай ёзув (`claim.aborting` белгиси, якуний транзакция, бошқа ижрочининг бўлаги) уни янгилайди → эскирган шартли
  /// batch БУТУНЛАЙ рад этилади (Firestore FAILED_PRECONDITION; ярим ёзув йўқ). Рад этилса таклиф қайта ўқилади: [live]
  /// ҳали рост — тўплам қайта қурилиб юборилади (бошқа ижрочи шу йўналишда юрган, ёзувлар идемпотент; кўпи билан
  /// [TREE_CLAIM_FENCE_RETRIES] марта); акс ҳолда ижрочи ТЎХТАЙДИ (TREE_CLAIM_IN_PROGRESS + `fenceStop`), ҳеч нарса ёзмайди.
  /// `claim.step` фақат олдинга сурилади (шарт ўтса — таклиф ҳолати аниқ маълум). [known] — ижрочи ҳозиргина ўқиган
  /// таклиф сурати ([live] бўлса ишлатилади; акс ҳолда биринчи ёзувдан олдин 1 ўқиш).
  function claimFence(invRef, who, live, known = null) {
    const fresh = !!(known && known.exists && live(known.data() || {}));
    let at = fresh ? known.updateTime : null;
    let step = fresh ? Number(((known.data() || {}).claim || {}).step) || 0 : 0;
    const stop = () => Object.assign(
      treeError('TREE_CLAIM_IN_PROGRESS', {}, { action: 'claim.fence', uid: who.uid, nodeId: who.survivorId }), { fenceStop: true });
    async function refresh() {
      const s = await invRef.get();
      const inv = s.exists ? (s.data() || {}) : null;
      if (!inv || !live(inv)) throw stop();
      at = s.updateTime;
      step = Number((inv.claim || {}).step) || 0;
    }
    /// [build](batch, { step }) ёзувларни batch'га қўяди ва таклиф патчини қайтаради (`update` учун нуқтали йўллар; `{}` —
    /// фақат тўсиқ); `null` — ёзиладиган нарса йўқ. Қайта чақирилиши мумкин — соф бўлсин. Қайтаради: ёзилдими.
    async function commit(build) {
      for (let i = 0; ; i += 1) {
        if (!at) await refresh();
        const b = db.batch();
        const patch = build(b, { step });
        if (patch == null) return false;
        b.update(invRef, { ...patch, 'claim.fenceAt': ts() }, { lastUpdateTime: at });
        try {
          const res = await b.commit();
          at = res[res.length - 1].writeTime;
          if (patch['claim.step'] != null) step = Number(patch['claim.step']);
          return true;
        } catch (e) {
          if (!e || e.code !== 9) throw e; // 9 = FAILED_PRECONDITION: таклиф орада янгиланган
          if (i >= TREE_CLAIM_FENCE_RETRIES) throw stop();
          at = null;
        }
      }
    }
    return {
      commit,
      /// Қадамни фақат олдинга суради (бошқа ижрочи олдинроқ бўлса — ёзилмайди).
      step: (n) => commit((b, k) => (k.step >= n ? null : { 'claim.step': n })),
    };
  }
  /// Ижрочи режаси ([plan].startedAtMs) таклифдаги claim'нинг бошқа УРИНИШига тегишлими (бекор қилиниб қайта бошланган).
  /// Режада вақт йўқ (эски чақирув) — текширилмайди.
  function staleRun(plan, claim) {
    return !!(plan && plan.startedAtMs) && (msOf((claim || {}).startedAt) || 0) !== plan.startedAtMs;
  }
  /// Тўсиқсиз ёзув (claim Undo — таклиф `accepted`, пойга йўқ): [claimFence].commit билан бир хил шакл.
  async function plainCommit(build) {
    const b = db.batch();
    if (build(b, { step: 0 }) == null) return false;
    await b.commit();
    return true;
  }

  /// Қулфни янгилаш (давом ва қайта белгилаш бошланиши): ўзимники бўлмаса — TREE_CLAIM_IN_PROGRESS.
  /// Компонент ижаралари ҳам (аудит F1): бошқа claim'ники банд бўлса — TREE_CLAIM_IN_PROGRESS; йўқ бўлса — олинади.
  async function touchLock(invRef, plan, { started = false } = {}) {
    const cids = leaseIds(plan);
    await db.runTransaction(async (t) => {
      const [is, xs, ...ls] = await t.getAll(invRef, tp(plan.survivorId), ...cids.map(leaseRef));
      // Аудит 2: бекор қилиш бошланган claim давом этмайди (параллел ижрочи ҳам кўчиришни қайта бошламасин).
      const lc = (is.exists ? (is.data() || {}) : {}).claim || {};
      if (lc.aborting || staleRun(plan, lc)) {
        throw treeError('TREE_CLAIM_IN_PROGRESS', {}, { action: 'claim.lock', uid: plan.uid, nodeId: plan.survivorId });
      }
      const x = xs.exists ? (xs.data() || {}) : null;
      const l = x && x.claimLock;
      if (!x || !l || l.inviteId !== invRef.id) {
        if (x && x.claimedBy === plan.uid) return; // T2 аввал ўтган
        throw treeError('TREE_CLAIM_IN_PROGRESS', {}, { action: 'claim.lock', uid: plan.uid, nodeId: plan.survivorId });
      }
      const now = Date.now();
      if (ls.some((s) => leaseBusy(s, invRef.id, now))) {
        throw treeError('TREE_CLAIM_IN_PROGRESS', {}, { action: 'claim.lease', uid: plan.uid, nodeId: plan.survivorId });
      }
      const until = TS.fromMillis(now + TREE_CLAIM_LOCK_MS);
      const begun = l.started === true || started;
      t.set(tp(plan.survivorId), { claimLock: { ...l, until, started: begun } }, { merge: true });
      cids.forEach((cid, i) => {
        const cur = ls[i].exists ? (ls[i].data() || {}) : {};
        t.set(leaseRef(cid), { inviteId: invRef.id, uid: plan.uid, until, started: begun || cur.started === true, updatedAt: ts() });
      });
    });
  }

  /// 2-қадам: `absorbed → target` (тугунлар, users, тарих) бўлаклаб; ҳар бўлак id'лари таклифга (Undo учун) шу batch'да.
  async function restampStep(invRef, plan, fence) {
    if (plan.absorbed === plan.target) return;
    if (plan.t1At && Date.now() - plan.t1At < TREE_CLAIM_LOCK_MS / 2) {
      // Шу чақирувда T1 ҳозиргина ёзган қулф ва ижаралар (муддати TREE_CLAIM_LOCK_MS) — ҳали шуники: «бошланди» белгиси
      // тўлиқ текширувсиз (ўқиш бюджети, R4; тўсиқ учун таклиф 1 марта ўқилади). Муддатнинг ярми ўтган бўлса — touchLock.
      const until = TS.fromMillis(Date.now() + TREE_CLAIM_LOCK_MS);
      await fence.commit((b) => {
        // `update` (set эмас): X орада ўчган бўлса — фақат қулфли «арвоҳ» ҳужжат яратилмасин (batch йиқилади).
        b.update(tp(plan.survivorId), { claimLock: { inviteId: invRef.id, uid: plan.uid, until, started: true } });
        for (const cid of leaseIds(plan)) b.set(leaseRef(cid), { inviteId: invRef.id, uid: plan.uid, until, started: true, updatedAt: ts() });
        return {};
      });
    } else {
      await touchLock(invRef, plan, { started: true });
    }
    // Ҳар бўлак: кўчириш ВА унинг қайди (`claim.<field>`, Undo/бекор учун) БИР batch'да, тўсиқ остида.
    const loop = async (q, each, field) => {
      for (;;) {
        const s = await q.limit(TREE_RESTAMP_CHUNK).get();
        if (s.empty) return;
        await fence.commit((b) => {
          const extra = { locked: [] };
          for (const d of s.docs) each(b, d, extra);
          const patch = { [`claim.${field}`]: FV.arrayUnion(...s.docs.map((d) => d.id)) };
          if (extra.locked.length) patch['claim.histLocked'] = FV.arrayUnion(...extra.locked);
          return patch;
        });
      }
    };
    // Аудит F2: аввал users (одатда 1 бўлак), кейин тугунлар. Узилса аъзолар мақсад оилани кўради (ярим кўчган эски
    // оилани эмас), ва ensureMyTree/syncSelf аъзонинг «Мен» тугунини ЭСКИ компонентга қайтариб ёзмайди
    // (users.treeComponentId — syncSelf'нинг манбаи; тугунлардан кейин кўчирилса, оралиқда шундай бўларди).
    await loop(db.collection('users').where('treeComponentId', '==', plan.absorbed),
      (b, d) => b.set(d.ref, { treeComponentId: plan.target }, { merge: true }), 'users');
    await loop(db.collection('tree_persons').where('componentId', '==', plan.absorbed),
      (b, d) => b.set(d.ref, { componentId: plan.target, updatedAt: ts() }, { merge: true }), 'moved');
    await loop(db.collection('tree_history').where('componentId', '==', plan.absorbed), (b, d, extra) => {
      const h = d.data() || {};
      const patch = { componentId: plan.target };
      if (TREE_COMPONENT_BOUND_TYPES.includes(h.type) && h.undoable !== false && !h.undone) {
        patch.undoable = false;
        extra.locked.push(d.id);
      }
      b.set(d.ref, patch, { merge: true });
    }, 'hist');
    // Ютилган компонент кеш нусхаси (§4.3): meta + snap/* ўчади (кеш — қайта қурилади; тўсиқсиз).
    const meta = db.collection('tree_components').doc(plan.absorbed);
    const parts = await meta.collection('snap').get();
    const b = db.batch();
    for (const d of parts.docs) b.delete(d.ref);
    b.delete(meta);
    await b.commit();
  }

  /// S → X шахсий рўйхатларда (collectionGroup; ≤ [TREE_PERSONAL_REF_LIMIT] ҳар майдон). Қайтаради: [{ ownerUid, personId, fields }].
  async function rewritePersonalRefs(S, X, cid, fence) {
    // Битта OR сўрови (ҳар майдонга collectionGroup single-field индекси — firestore.indexes.json fieldOverrides).
    const q = await db.collectionGroup('people')
      .where(Filter.or(...TREE_LINK_FIELDS.map((f) => Filter.where(f, '==', S))))
      .limit(TREE_PERSONAL_REF_LIMIT).get();
    if (q.size >= TREE_PERSONAL_REF_LIMIT) {
      console.warn(JSON.stringify({ module: 'tree', action: 'claim.refs', result: 'truncated', errorCode: 'TREE_PERSONAL_REFS_LIMIT',
        nodeId: treeLogId(S) }));
    }
    const byPath = new Map();
    for (const d of q.docs) {
      const owner = d.ref.parent.parent;
      if (!owner || !owner.parent || owner.parent.id !== 'relatives') continue;
      const v = d.data() || {};
      const fields = TREE_LINK_FIELDS.filter((f) => v[f] === S);
      if (fields.length) byPath.set(d.ref.path, { ref: d.ref, ownerUid: owner.id, personId: d.id, fields });
    }
    if (!byPath.size) return [];
    const owners = [...new Set([...byPath.values()].map((e) => e.ownerUid))];
    const us = await db.getAll(...owners.map(usersRef));
    const inFamily = new Set(us.filter((u) => compOf(u.id, u.exists ? u.data() : null) === cid).map((u) => u.id));
    const todo = [...byPath.values()].filter((e) => inFamily.has(e.ownerUid));
    const changes = [];
    for (let i = 0; i < todo.length; i += TREE_RESTAMP_CHUNK) {
      const part = todo.slice(i, i + TREE_RESTAMP_CHUNK);
      const rec = part.map((e) => ({ ownerUid: e.ownerUid, personId: e.personId, fields: e.fields }));
      // Ёзув ВА унинг қайди (`claim.personalRefs`) БИР batch'да (аввал қайд охирида алоҳида ёзиларди — орада узилса ёки
      // бекор қилинса шахсий ҳаволалар қайтмай қоларди).
      await fence.commit((b) => {
        for (const e of part) {
          const upd = { updatedAt: ts() };
          for (const f of e.fields) upd[f] = X;
          b.set(e.ref, upd, { merge: true });
        }
        return { 'claim.personalRefs': FV.arrayUnion(...rec) };
      });
      changes.push(...rec);
    }
    return changes;
  }

  /// 3-қадам: S → X ҳаволалари (тугунлар: 5 тенглик сўрови + S.pastMarriages шериклари; шахсий рўйхатлар — cB аъзолари;
  /// redirect'лар). Ҳар ўзгариш таклифга ёзилади (Undo). Қайта юриш — ўзгариш йўқ.
  async function refsStep(invRef, plan, fence) {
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
    const edits = [];
    for (const [id, d] of docs) {
      if (id === S) continue;
      const patch = swapRefs(d.data() || {}, id, S, X);
      const fields = Object.keys(patch);
      if (fields.length) edits.push({ ref: d.ref, patch, change: { id, fields } });
    }
    // Ҳар бўлак: ҳаволалар ВА қайди (`claim.refs`) БИР batch'да, тўсиқ остида.
    for (let i = 0; i < edits.length; i += TREE_RESTAMP_CHUNK) {
      const part = edits.slice(i, i + TREE_RESTAMP_CHUNK);
      await fence.commit((b) => {
        for (const e of part) b.set(e.ref, { ...e.patch, updatedAt: ts() }, { merge: true });
        return { 'claim.refs': FV.arrayUnion(...part.map((e) => e.change)) };
      });
    }
    // Шахсий рўйхатлар (аудит F3): ҳар аъзонинг БУТУН рўйхати ўқилмайди — фақат S'га ишора қилувчи ёзувлар (3 та
    // collectionGroup тенглик сўрови; `people.fatherId/motherId/spouseId` COLLECTION_GROUP индекси — rules branch).
    // Фақат эгаси ҳозир шу (мақсад) оилада бўлган ёзувлар ўзгаради (бегона оила шахсий ёзувига ёзилмайди — S0).
    await rewritePersonalRefs(S, X, plan.target, fence);
    // tree_redirects where to == S → X (занжир қисқаради).
    const rs = await db.collection('tree_redirects').where('to', '==', S).get();
    const ids = rs.docs.map((d) => d.id).filter((id) => id !== X);
    if (ids.length) {
      await fence.commit((b) => {
        for (const id of ids) b.set(redirRef(id), { to: X }, { merge: true });
        return { 'claim.redirects': FV.arrayUnion(...ids) };
      });
    }
  }

  /// 4-қадам (T2): X claim қилинади, S ўчади. X'нинг БЎШ боғланишлари S'дан; иккаласида ҳар хил — `conflicts` (ёзилмайди).
  /// Аудит (fixer 2026-12-24): F1 — чақирувчининг «Мен»и ҳали S ва S мавжуд (акс ҳолда бошқа claim уни олган —
  /// TREE_CLAIM_SELF_CHANGED, ҳеч нарса ёзилмайди); ижаралар шу ерда бўшатилади. F4 — S'нинг ўз оиласидан ташқарига ишора
  /// қилувчи боғланишлари (масалан, `spouseId` = таклиф қилувчи) X'га ЎТМАЙДИ. F5 — X'нинг исм/сурат/жинс/санаси ва
  /// таклиф қилувчи CRM нусхасининг шу майдонлари syncSelf'дан ОЛДИН Undo учун сақланади. Бонус муносабати X'нинг T2'дан
  /// олдинги боғланишларидан ҳисобланади (`claim.xLinksBefore`). Қайтаради: { conflicts, historyId }.
  async function t2Step(invRef, plan) {
    const S = plan.victimId;
    const X = plan.survivorId;
    const uid = plan.uid;
    const cids = leaseIds(plan);
    return db.runTransaction(async (t) => {
      const [is, xs, ss, rs, us] = await t.getAll(invRef, tp(X), tp(S), redirRef(S), usersRef(uid));
      const inv = is.exists ? (is.data() || {}) : {};
      const c = inv.claim || {};
      if (inv.status !== 'claiming' || c.uid !== uid) throw treeError('TREE_INVITE_TAKEN', {}, { action: 'claim.t2', uid, nodeId: invRef.id });
      const x = xs.exists ? (xs.data() || {}) : null;
      if (!x || !x.claimLock || x.claimLock.inviteId !== invRef.id || c.aborting || staleRun(plan, c)) {
        throw treeError('TREE_CLAIM_IN_PROGRESS', {}, { action: 'claim.t2', uid, nodeId: X });
      }
      // Аудит 2 (A2-2, A2-6): claim ойнасида X бошқа ҳисобга уланган (эски йўл / пойга), номаълум ёки вафот этган деб
      // белгиланган бўлса — иккинчи claim ЁЗИЛМАЙДИ (T1 текширувлари шу ерда қайта).
      if (x.claimedBy && x.claimedBy !== uid) throw treeError('TREE_ALREADY_CLAIMED', {}, { action: 'claim.t2', uid, nodeId: X });
      if (x.isPlaceholder === true) throw treeError('TREE_PLACEHOLDER_INVITE', {}, { action: 'claim.t2', uid, nodeId: X });
      if (x.isDeceased === true) throw treeError('TREE_NODE_DECEASED', {}, { action: 'claim.t2', uid, nodeId: X });
      const u = us.exists ? (us.data() || {}) : {};
      if (!ss.exists || String(u.treePersonId || '') !== S) {
        throw treeError('TREE_CLAIM_SELF_CHANGED', {}, { action: 'claim.t2', uid, nodeId: S });
      }
      const s = ss.data() || {};
      const clean = (v) => (v && v !== X && v !== S ? v : null);
      // F4: S'нинг ишоралари фақат ўз (cB) оиласидаги тугунларга бўлса олинади. cB ютилган бўлса — `moved` ичида;
      // cB мақсад бўлса — мақсадда ва `moved`да эмас (X оиласидан келганлар эмас).
      const moved = new Set(c.moved || []);
      const cand = [...new Set([...TREE_LINK_FIELDS.map((f) => clean(s[f])),
        ...(Array.isArray(s.pastMarriages) ? s.pastMarriages : []).map((e) => e && clean(e.spouseId))].filter(Boolean))].slice(0, 13);
      const candSnaps = cand.length ? await t.getAll(...cand.map(tp)) : [];
      const ownSide = new Set(candSnaps.filter((d) => d.exists && (d.data() || {}).componentId === plan.target
        && (plan.absorbed === plan.cB ? moved.has(d.id) : !moved.has(d.id))).map((d) => d.id));
      const foreign = cand.filter((id) => !ownSide.has(id));
      const sv0 = (v) => { const y = clean(v); return y && ownSide.has(y) ? y : null; };
      const ownerCopyRef = x.ownerUid ? relRef(String(x.ownerUid), X) : null;
      const oc = ownerCopyRef ? await t.get(ownerCopyRef) : null;
      const patch = { claimedBy: uid, componentId: plan.target };
      const conflicts = [];
      for (const f of TREE_LINK_FIELDS) {
        const xv = clean(x[f]);
        const sv = sv0(s[f]);
        if (!xv && sv) patch[f] = sv;
        else if (xv && sv && xv !== sv) conflicts.push({ field: f, nodeId: X, keptId: xv, otherId: sv });
        if (x[f] && !xv) patch[f] = null; // ўзига ҳавола (X ↔ S) ташланади
      }
      if (!x.gender && s.gender) patch.gender = s.gender;
      if (!x.birthDate && s.birthDate) patch.birthDate = s.birthDate;
      if (!x.photoUrl && s.photoUrl) { patch.photoUrl = s.photoUrl; patch.photoPath = s.photoPath || ''; }
      if (x.birthYear == null && s.birthYear != null) patch.birthYear = s.birthYear;
      const pmOf = (n, ok) => (Array.isArray(n.pastMarriages) ? n.pastMarriages : []).filter((e) => e && ok(e.spouseId));
      const pm = pmOf(x, clean);
      for (const e of pmOf(s, sv0)) if (!pm.some((y) => y.spouseId === e.spouseId)) pm.push(e);
      if (pm.length !== pmOf(x, clean).length) patch.pastMarriages = pm.slice(-10);
      for (const f of ARRAY_REF_FIELDS) {
        const a = (Array.isArray(x[f]) ? x[f] : []).filter(clean);
        const uu = [...new Set([...a, ...(Array.isArray(s[f]) ? s[f] : []).filter(clean)])];
        if (uu.length !== a.length) patch[f] = uu.slice(-20);
      }
      const xBefore = {};
      for (const k of Object.keys(patch)) xBefore[k] = x[k] === undefined ? null : x[k];
      const nul = (v) => (v === undefined ? null : v);
      const xIdentity = {};
      for (const k of TREE_IDENTITY_FIELDS) xIdentity[k] = nul(x[k]);
      const ownerCopy = oc && oc.exists ? { uid: String(x.ownerUid), data: Object.fromEntries(TREE_IDENTITY_FIELDS
        .filter((k) => k !== 'birthYear').map((k) => [k, nul((oc.data() || {})[k])])) } : null;
      const xLinksBefore = { fatherId: nul(x.fatherId), motherId: nul(x.motherId), spouseId: nul(x.spouseId),
        pastMarriages: Array.isArray(x.pastMarriages) ? x.pastMarriages : [] };
      t.set(tp(X), { ...patch, claimLock: FV.delete(), updatedAt: ts() }, { merge: true });
      t.delete(tp(S));
      if (!rs.exists) t.set(redirRef(S), { to: X, createdAt: ts() });
      else if ((rs.data() || {}).to !== X) t.set(redirRef(S), { to: X }, { merge: true });
      t.set(usersRef(uid), { treePersonId: X, treeComponentId: plan.target }, { merge: true });
      // Ижаралар restamp'да `started` бўлган (cX ≠ cB — қайта белгилаш ҳар доим бор): бошқа claim уларни ололмайди —
      // ўқишсиз ўчирилади.
      for (const cid of cids) t.delete(leaseRef(cid));
      const changes = [
        { nodeId: X, field: 'claimed', before: false, after: true },
        { nodeId: S, field: 'exists', before: true, after: false },
      ];
      for (const f of TREE_LINK_FIELDS) if (f in patch) changes.push(core.historyChange(X, f, xBefore[f], patch[f]));
      const historyId = core.writeTreeHistoryV2(t, {
        type: 'claim', kind: 'claim', componentId: plan.target, actorUid: uid, actorNodeId: X, opId: '',
        summary: `«${x.fullName || ''}» ёзувини ўз ҳисобига олди`.slice(0, 300), changes, undoable: true,
        undo: { claim: { inviteId: invRef.id, xBefore, xAfter: patch, sBefore: core.stripServerFields(s), xIdentity, ownerCopy } },
      });
      t.set(invRef, { mergedInto: X, claim: { step: CLAIM_STEP.SELF, historyId, conflicts, xLinksBefore } }, { merge: true });
      if (foreign.length) {
        log({ action: 'claim.t2', result: 'foreign_links_skipped', errorCode: 'TREE_CLAIM_FOREIGN_LINK', user: uid.slice(-4),
          nodeId: treeLogId(S), n: foreign.length });
      }
      return { conflicts, historyId };
    });
  }

  /// 5-қадам (ва миграция бирлаштириши): шахсий ёзув S → X — «Мен» ёзуви S → X (аввал X яратилади, кейин S ўчади — ўз туғилган куни индекси тўғри кўчади;
  /// photos ҳужжатлари нусхаланади, Storage файллари ўзгармайди). X'да caller ёзуви бор бўлса — бўш CRM майдонлари
  /// тўлдирилади. Қайта юриш: S йўқ — тайёр (false).
  /// Аудит F8 (fixer 2026-12-24): қайтаради `{uid, from, to, created, filled, photoIds}` — Undo ([undoRelativeMove]) X'да
  /// АВВАЛДАН бор ёзувни кўчирмайди/ўчирмайди: фақат тўлдирилган майдонлар олинади, S ёзуви тўлиқ нусхадан тикланади.
  /// Тўлиқ нусха (телефон/манзил/изоҳ бор) тарихга ЭМАС — фақат сервер `tree_undo_private/{undoKey}`га ([undoKey] бўлса).
  async function moveRelativeDoc(uid, S, X, { undoKey = '' } = {}) {
    if (!S || !X || S === X) return false;
    const from = relRef(uid, S);
    const to = relRef(uid, X);
    const [fs, xs] = await db.getAll(from, to);
    if (!fs.exists) return false;
    const d = fs.data() || {};
    const filled = [];
    if (!xs.exists) {
      await to.set({ ...d, updatedAt: ts() }, { merge: true });
    } else {
      const cur = xs.data() || {};
      const fill = {};
      for (const k of ['phone', 'address', 'notes', 'relationDegree', 'side']) if (!cur[k] && d[k]) fill[k] = d[k];
      if (d.isSelf === true && cur.isSelf !== true) fill.isSelf = true;
      filled.push(...Object.keys(fill));
      if (filled.length) await to.set({ ...fill, updatedAt: ts() }, { merge: true });
    }
    const photos = await from.collection('photos').get();
    if (!photos.empty) {
      const b = db.batch();
      for (const p of photos.docs) b.set(to.collection('photos').doc(p.id), p.data() || {}, { merge: true });
      await b.commit();
    }
    const info = { uid, from: S, to: X, created: !xs.exists, filled, photoIds: photos.docs.map((p) => p.id).slice(0, 400) };
    if (xs.exists && undoKey) {
      await privRef(undoKey).set({ moves: FV.arrayUnion({ uid, from: S, to: X, data: core.stripServerFields(d) }), createdAt: ts() },
        { merge: true });
    }
    await core.deleteRelativePersonDocAdmin(uid, S);
    return info;
  }

  /// [moveRelativeDoc] Undo'си (аудит F8). `created !== false` (ёзув кўчирилган эди ёки эски ёзув) — тескари кўчиш (эскидек).
  /// Акс ҳолда X'даги аввалдан бор ёзув жойида қолади: тўлдирилган майдонлар (ҳали ўша қиймат бўлса) олинади, кўчирилган
  /// photos қайтади, S ёзуви `tree_undo_private/{undoKey}`даги нусхадан тикланади (нусха йўқ — X ёзувидан тўлдирилганлар).
  async function undoRelativeMove(m, { undoKey = '' } = {}) {
    if (!m || !m.uid || !m.from || !m.to || m.from === m.to) return false;
    if (m.created !== false) return moveRelativeDoc(m.uid, m.to, m.from);
    const from = relRef(m.uid, m.from);
    const to = relRef(m.uid, m.to);
    const [fs, xs, ps] = await db.getAll(from, to, privRef(undoKey || '-'));
    const saved = ((ps.exists ? (ps.data() || {}).moves : null) || [])
      .find((e) => e && e.uid === m.uid && e.from === m.from && e.to === m.to) || null;
    const cur = xs.exists ? (xs.data() || {}) : {};
    const filledVals = {};
    for (const k of m.filled || []) if (k in cur) filledVals[k] = cur[k];
    if (!fs.exists) await from.set({ ...(saved ? saved.data : {}), ...(saved ? {} : filledVals), updatedAt: ts() });
    if (xs.exists && (m.filled || []).length) {
      const rm = {};
      for (const k of m.filled) if (!saved || sameVal(cur[k], (saved.data || {})[k])) rm[k] = FV.delete();
      if (Object.keys(rm).length) await to.set({ ...rm, updatedAt: ts() }, { merge: true });
    }
    const ids = m.photoIds || [];
    for (let i = 0; i < ids.length; i += TREE_RESTAMP_CHUNK) {
      const part = ids.slice(i, i + TREE_RESTAMP_CHUNK);
      const snaps = await db.getAll(...part.map((id) => to.collection('photos').doc(id)));
      const b = db.batch();
      for (const p of snaps) {
        if (!p.exists) continue;
        b.set(from.collection('photos').doc(p.id), p.data() || {}, { merge: true });
        b.delete(p.ref);
      }
      await b.commit();
    }
    return true;
  }

  /// Қайта белгилашни қайтариш (claim Undo ва бекор қилиш — аудит 2): `claim.moved/users/hist` (ҳали мақсадда бўлса)
  /// ютилган компонентга, қулфланган тарих `undoable` тикланади; claim'дан КЕЙИН ютилган томон одамлари яратган тугунлар
  /// ҳам (legacy link Undo каби, шарҳ 2026-12-24); мақсад томондаги одам ҳисобига уланган тугун — қолади. Идемпотент.
  async function rollbackRestamp(c, { skipNodes = [], skipUsers = [], fence = null } = {}) {
    if (!c || !c.absorbed || c.absorbed === c.target) return;
    // [fence] — бекор қилишда (эга 2026-12-25): ҳар ёзув бекор қилиш ҳали ШУ claim'да давом этаётган бўлсагина ўтади;
    // claim Undo (`accepted`) — тўсиқсиз.
    const commit = fence ? fence.commit : plainCommit;
    const skip = new Set(skipNodes.filter(Boolean));
    const back = async (ids, ref, field, from, to, extra = () => ({})) => {
      const want = (ids || []).filter((id) => id && !skip.has(id));
      for (let i = 0; i < want.length; i += TREE_RESTAMP_CHUNK) {
        const snaps = await db.getAll(...want.slice(i, i + TREE_RESTAMP_CHUNK).map(ref));
        const todo = snaps.filter((s) => s.exists && (s.data() || {})[field] === from);
        if (!todo.length) continue;
        await commit((b) => {
          for (const s of todo) b.set(s.ref, { [field]: to, ...extra(s) }, { merge: true });
          return {};
        });
      }
    };
    await back(c.moved, tp, 'componentId', c.target, c.absorbed, () => ({ updatedAt: ts() }));
    await back((c.users || []).filter((id) => !skipUsers.includes(id)), usersRef, 'treeComponentId', c.target, c.absorbed);
    const locked = new Set(c.histLocked || []);
    await back(c.hist, (id) => db.collection('tree_history').doc(id), 'componentId', c.target, c.absorbed,
      (s) => (locked.has(s.id) ? { undoable: (s.data() || {}).v === 2 ? true : FV.delete() } : {}));
    const side = new Set([...(c.users || []), ...(c.absorbed === c.cB && c.uid ? [c.uid] : [])]);
    const moved = new Set([...(c.moved || []), c.survivorId, c.victimId]);
    for (const owner of side) {
      const q = await db.collection('tree_persons').where('ownerUid', '==', owner).get();
      const todo = q.docs.filter((d) => {
        const x = d.data() || {};
        return !(moved.has(d.id) || x.componentId !== c.target || (x.claimedBy && !side.has(x.claimedBy)));
      });
      for (let i = 0; i < todo.length; i += TREE_RESTAMP_CHUNK) {
        const part = todo.slice(i, i + TREE_RESTAMP_CHUNK);
        await commit((b) => {
          for (const d of part) b.set(d.ref, { componentId: c.absorbed, updatedAt: ts() }, { merge: true });
          return {};
        });
      }
    }
  }

  /// refs қадамини қайтариш: тугунлардаги X → [S] (фақат ҳали X бўлса), redirect'лар → [S], шахсий рўйхатлар X → [S].
  async function rollbackRefs(c, X, S, { fence = null } = {}) {
    const commit = fence ? fence.commit : plainCommit;
    const refs = c.refs || [];
    for (let i = 0; i < refs.length; i += TREE_RESTAMP_CHUNK) {
      const part = refs.slice(i, i + TREE_RESTAMP_CHUNK);
      const snaps = await db.getAll(...part.map((r) => tp(r.id)));
      const todo = [];
      snaps.forEach((s) => {
        if (!s.exists) return;
        const patch = swapRefs(s.data() || {}, s.id, X, S);
        if (Object.keys(patch).length) todo.push({ ref: s.ref, patch });
      });
      if (!todo.length) continue;
      await commit((b) => {
        for (const e of todo) b.set(e.ref, { ...e.patch, updatedAt: ts() }, { merge: true });
        return {};
      });
    }
    const reds = (c.redirects || []).filter((id) => id !== S);
    if (reds.length) {
      await commit((b) => {
        for (const id of reds) b.set(redirRef(id), { to: S }, { merge: true });
        return {};
      });
    }
    // Шахсий рўйхатлар. Undo — аввалгидек (tree_core). Бекор қилишда — тўсиқ остида ва ФАҚАТ ҳали X'га ишора қилаётган
    // майдонлар (ёзув ўчган ёки эгаси орада ўзгартирган бўлса тегилмайди): ютқазган бекор қилувчи янги claim ёзганини бузмайди.
    if (!fence) {
      await core.undoRelativeRefChanges(c.personalRefs || [], X, S);
      return;
    }
    const prs = (c.personalRefs || []).filter((r) => r && r.ownerUid && r.personId && Array.isArray(r.fields) && r.fields.length);
    for (let i = 0; i < prs.length; i += TREE_RESTAMP_CHUNK) {
      const part = prs.slice(i, i + TREE_RESTAMP_CHUNK);
      const snaps = await db.getAll(...part.map((r) => db.collection('relatives').doc(r.ownerUid).collection('people').doc(r.personId)));
      const todo = [];
      snaps.forEach((sn, j) => {
        if (!sn.exists) return;
        const v = sn.data() || {};
        const fields = part[j].fields.filter((f) => TREE_LINK_FIELDS.includes(f) && v[f] === X);
        if (fields.length) todo.push({ ref: sn.ref, fields });
      });
      if (!todo.length) continue;
      await commit((b) => {
        for (const e of todo) {
          const upd = { updatedAt: ts() };
          for (const f of e.fields) upd[f] = S;
          b.set(e.ref, upd, { merge: true });
        }
        return {};
      });
    }
  }

  /// Бошланган claim умуман тугай оладими (аудит 2, A2-1)? `null` — ҳа (ёки claim энди бошқа ҳолатда: T2 ўтган, бошқа
  /// ижрочи якунлаган); акс ҳолда `{code, reopen}`: X йўқ / бошқа ҳисобга уланган / номаълум / вафот этган — таклиф
  /// бекор (`reopen:false`); «Мен» (S) ўзгарган ёки X қулфи бу claim'ники эмас — таклиф бошланғич ҳолатига (`reopen:true`).
  async function claimBroken(invRef, plan) {
    const [is, xs, ss, us] = await db.getAll(invRef, tp(plan.survivorId), tp(plan.victimId), usersRef(plan.uid));
    const inv = is.exists ? (is.data() || {}) : {};
    const c = inv.claim || {};
    if (inv.status !== 'claiming' || c.uid !== plan.uid || Number(c.step) >= CLAIM_STEP.SELF) return null;
    if (c.aborting) return { code: String(c.aborting), reopen: c.abortReopen === true };
    const x = xs.exists ? (xs.data() || {}) : null;
    if (!x) return { code: 'TREE_NODE_NOT_FOUND', reopen: false };
    if (x.claimedBy && x.claimedBy !== plan.uid) return { code: 'TREE_ALREADY_CLAIMED', reopen: false };
    if (x.isPlaceholder === true) return { code: 'TREE_PLACEHOLDER_INVITE', reopen: false };
    if (x.isDeceased === true) return { code: 'TREE_NODE_DECEASED', reopen: false };
    const u = us.exists ? (us.data() || {}) : {};
    if (!ss.exists || String(u.treePersonId || '') !== plan.victimId) return { code: 'TREE_CLAIM_SELF_CHANGED', reopen: true };
    if (!x.claimLock || x.claimLock.inviteId !== invRef.id) return { code: 'TREE_CLAIM_IN_PROGRESS', reopen: true };
    return null;
  }

  /// Тугай олмайдиган claim'ни бекор қилиш (аудит 2, A2-1): (1) транзакцияда `claim.aborting` белгиси (claim ҳали
  /// шуники ва T2 ўтмаган бўлса; ҳолат `claiming` қолади — узилса давом эттирилади), (2) қайта белгилаш ва ҳаволалар
  /// қайтади (S ўрнига redirect занжири охири), (3) транзакцияда ижаралар (шу claim'ники) ва X қулфи бўшайди, таклиф —
  /// `reopen` бўлса `pending`/`queued` (claim ўчади), акс ҳолда `cancelled` (`cancelledReason:'claim_aborted'`); иккала
  /// оила тарихига `type:'claim_abort'` (`undoable:false`). Идемпотент. Қайтаради: true — бекор қилинди (ёки аввал).
  async function abortClaim(invRef, plan, why, action = 'claim.abort') {
    const marked = await db.runTransaction(async (t) => {
      const is = await t.get(invRef);
      const inv = is.exists ? (is.data() || {}) : {};
      const c = inv.claim || {};
      if (inv.status !== 'claiming' || c.uid !== plan.uid || Number(c.step) >= CLAIM_STEP.SELF) return false;
      if (!c.aborting) t.set(invRef, { claim: { aborting: why.code, abortReopen: why.reopen === true } }, { merge: true });
      return true;
    });
    if (!marked) return false;
    const s0 = await invRef.get();
    const inv0 = s0.data() || {};
    const c = inv0.claim || {};
    const X = String(c.survivorId || plan.survivorId || '');
    const S = String(c.victimId || plan.victimId || '');
    const sTo = S ? await resolveChain(S) : S;
    // Ёзув тўсиғи (эга 2026-12-25): қайтариш ёзувлари фақат бекор қилиш ҳали ШУ claim'да давом этаётган бўлса ўтади.
    // Бошқа ижрочи бекорни тугатган (ва, эҳтимол, янги claim бошланган) бўлса — бу ижрочи тўхтайди: янги claim'ни
    // «қайтариб» юбормайди.
    const fence = claimFence(invRef, { uid: plan.uid, survivorId: X }, (inv) => {
      const cc = inv.claim || {};
      return inv.status === 'claiming' && cc.uid === plan.uid && !!cc.aborting && (msOf(cc.startedAt) || 0) === (msOf(c.startedAt) || 0);
    }, s0);
    try {
      await rollbackRestamp(c, { fence });
      if (X && sTo) await rollbackRefs(c, X, sTo, { fence });
    } catch (e) {
      if (!(e && e.fenceStop)) throw e;
      console.warn(JSON.stringify({ module: 'tree', action, result: 'claim_abort_yielded', errorCode: why.code,
        user: String(plan.uid || '').slice(-4), nodeId: treeLogId(X), inviteId: invRef.id }));
      return true;
    }
    const cids = leaseIds(c);
    const step = Number(c.step) || 0;
    const done = await db.runTransaction(async (t) => {
      const [is, xs, ...ls] = await t.getAll(invRef, tp(X || '-'), ...cids.map(leaseRef));
      const inv = is.exists ? (is.data() || {}) : {};
      const cc = inv.claim || {};
      // Фақат ШУ уриниш (`startedAt`): кечиккан бекор қилувчи бошқа (янги) уринишнинг бекорини ёпиб қўймасин.
      if (inv.status !== 'claiming' || cc.uid !== plan.uid || !cc.aborting || (msOf(cc.startedAt) || 0) !== (msOf(c.startedAt) || 0)) return false;
      ls.forEach((l, i) => { if (l.exists && (l.data() || {}).inviteId === invRef.id) t.delete(leaseRef(cids[i])); });
      const x = xs.exists ? (xs.data() || {}) : null;
      if (x && x.claimLock && x.claimLock.inviteId === invRef.id) t.update(tp(X), { claimLock: FV.delete() });
      const claimAbort = { code: String(cc.aborting), step, at: ts() };
      if (cc.abortReopen === true) {
        t.set(invRef, { status: inv.channel === 'familylinks' ? 'queued' : 'pending', claim: FV.delete(), claimAbort }, { merge: true });
      } else {
        t.set(invRef, { status: 'cancelled', cancelledReason: 'claim_aborted', cancelledAt: ts(), claimAbort }, { merge: true });
      }
      const name = String(inv.nodeName || (x && x.fullName) || '');
      for (const cid of [...new Set([cc.cX, cc.cB].filter(Boolean))]) {
        core.writeTreeHistoryV2(t, {
          type: 'claim_abort', kind: 'claim_abort', componentId: cid, actorUid: plan.uid, actorNodeId: '', opId: '',
          summary: `«${name}» ёзувини ҳисобга улаш тўхтатилди`.slice(0, 300), changes: [], undoable: false,
          data: { inviteId: invRef.id, code: String(cc.aborting), step, reopened: cc.abortReopen === true },
        });
      }
      return true;
    });
    console.warn(JSON.stringify({ module: 'tree', action, result: done ? 'claim_aborted' : 'claim_abort_skipped', errorCode: why.code,
      user: String(plan.uid || '').slice(-4), nodeId: treeLogId(X), inviteId: invRef.id, step, reopened: why.reopen === true }));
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
      // Аудит F5: syncSelf профилдан ёзган исм/сурат/жинс/сана — claim'дан олдинги қийматлар (йўқ эди — олинади).
      const blank = (k) => (k === 'birthDate' || k === 'birthYear' ? null : FV.delete());
      for (const [k, v] of Object.entries(u.xIdentity || {})) restore[k] = v === null || v === undefined ? blank(k) : v;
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
    // X ва S транзакцияда тикланди; claimer users ҳужжати ҳам (T2 ёзган).
    await rollbackRestamp(c, { skipNodes: [X, S], skipUsers: [claimUid] });
    await rollbackRefs(c, X, S);
    await undoRelativeMove(c.selfMove || { uid: claimUid, from: S, to: X }, { undoKey: hRef.id });
    // Аудит F5: таклиф қилувчининг CRM нусхаси (исм, исм қисмлари, сурат, жинс, сана) — claim'дан олдинги ҳолати; кейин
    // syncPersonalCopies тугун билан фарқ топмайди (тугун ҳам тикланган).
    const oc = u.ownerCopy;
    if (oc && oc.uid && oc.data) {
      const ref = relRef(oc.uid, X);
      if ((await ref.get()).exists) {
        const patch = {};
        for (const [k, v] of Object.entries(oc.data)) patch[k] = v === null || v === undefined ? (k === 'birthDate' ? null : FV.delete()) : v;
        await ref.set({ ...patch, updatedAt: ts() }, { merge: true });
      }
    }
    await core.syncPersonalCopies(X, { actorUid: uid });
    await core.syncPersonalCopies(S, { actorUid: uid });
    log({ action: 'undoClaim', result: 'ok', user: uid.slice(-4), nodeId: treeLogId(X), inviteId: invRef.id });
    return { ok: true, inviteId: invRef.id, claimUid, fromUid: inv.fromUid || '' };
  }

  /// Осилиб қолган claim'лар (аудит F2): `claiming` ҳолатда [TREE_CLAIM_STALE_MS]дан узоқ (`claimStartedAt`). Фақат ўқиш
  /// (`--verify` рўйхати ва janitor). `status == 'claiming'` — бир майдонли сўров (композит индекс керак эмас).
  /// Аудит 2: doc id тартибида саҳифалаб (`status ==` + `orderBy(__name__)` — single-field индекс етарли, композит керак
  /// эмас); [limit] тагача мос ҳужжат йиғилгунча ёки [TREE_CLAIM_JANITOR_MAX_PAGES] саҳифа.
  async function pagedInvites(base, keep, { limit, label }) {
    const out = [];
    let last = null;
    let pages = 0;
    for (; pages < TREE_CLAIM_JANITOR_MAX_PAGES && out.length < limit; pages += 1) {
      let q = base.orderBy(admin.firestore.FieldPath.documentId()).limit(TREE_CLAIM_JANITOR_PAGE_SIZE);
      if (last) q = q.startAfter(last);
      const s = await q.get();
      for (const d of s.docs) if (out.length < limit && keep(d.data() || {})) out.push(d);
      if (s.size < TREE_CLAIM_JANITOR_PAGE_SIZE) { last = null; break; }
      last = s.docs[s.docs.length - 1];
    }
    if (last && pages >= TREE_CLAIM_JANITOR_MAX_PAGES) {
      console.warn(JSON.stringify({ module: 'tree', action: label, result: 'truncated', errorCode: 'TREE_JANITOR_PAGE_LIMIT', n: out.length }));
    }
    return out;
  }
  async function stuckClaims({ now = Date.now(), limit = TREE_CLAIM_JANITOR_LIMIT } = {}) {
    return pagedInvites(db.collection('tree_link_invites').where('status', '==', 'claiming'), (v) => {
      const at = msOf(v.claimStartedAt) || msOf((v.claim || {}).startedAt) || 0;
      return !!(v.claim && v.claim.uid) && v.claim.gaveUp !== true && at > 0 && now - at > TREE_CLAIM_STALE_MS;
    }, { limit, label: 'treeClaimJanitor' });
  }

  /// Аудит 2 (A2-3): `accepted`, бонус қадами ҳали `pending` ва [TREE_BONUS_SWEEP_AGE_MS]дан эски (`respondedAt`) —
  /// janitor treeBonusStep'ни қайта юритади. Икки тенглик сўрови (индекс бирлашуви — композит керак эмас).
  async function pendingBonuses({ now = Date.now(), limit = TREE_CLAIM_JANITOR_LIMIT } = {}) {
    return pagedInvites(db.collection('tree_link_invites').where('status', '==', 'accepted').where('bonus.state', '==', 'pending'),
      (v) => { const at = msOf(v.respondedAt) || 0; return at > 0 && now - at > TREE_BONUS_SWEEP_AGE_MS; },
      { limit, label: 'treeClaimJanitor.bonus' });
  }

  /// Janitor (аудит F2): осилиб қолган claim'ни ЭГАСИ номидан давом эттиради (қадамлар идемпотент; бошланган ижара/қулф
  /// шу claim'ники — бошқа claim эгалламайди). Қайтаради: [{ inviteId, channel, status?, errorCode?, pairKey? }].
  async function resumeStaleClaims({ now = Date.now(), limit = TREE_CLAIM_JANITOR_LIMIT } = {}) {
    const out = [];
    for (const d of await stuckClaims({ now, limit })) {
      const v = d.data() || {};
      const row = { inviteId: d.id, channel: String(v.channel || ''), pairKey: String(v.familyLinkPairKey || '') };
      const uid = String(v.claim.uid);
      // R1: уриниш санағи — транзакцияда (claim ҳали шуники ва `claiming` бўлса).
      const attempts = await db.runTransaction(async (t) => {
        const s = await t.get(d.ref);
        const x = s.exists ? (s.data() || {}) : {};
        const c = x.claim || {};
        if (x.status !== 'claiming' || String(c.uid || '') !== uid || c.gaveUp === true) return null;
        const n = (Number(c.resumeAttempts) || 0) + 1;
        t.set(d.ref, { claim: { resumeAttempts: n } }, { merge: true });
        return n;
      });
      if (attempts == null) continue;
      if (attempts <= CLAIM_RESUME_ATTEMPTS_MAX) {
        try {
          const r = await claimCore({ uid, invRef: d.ref, allowStatuses: [], action: 'treeClaimJanitor',
            bonus: v.channel !== 'familylinks' });
          row.status = r.status;
          row.fromUid = r.fromUid || '';
          row.claimUid = uid;
        } catch (e) {
          row.errorCode = (e && e.details && e.details.code) || 'TREE_CLAIM_RESUME_FAILED';
        }
      }
      if (!row.status && attempts >= CLAIM_RESUME_ATTEMPTS_MAX) {
        const g = await giveUpClaim(d.ref, uid, attempts);
        row.gaveUp = g.result;
        // Хабар ўрни шу юритишга тегди — чақирувчи (index.js treeClaimJanitor) даъвогарга юборади.
        if (g.notify) row.notifyUid = uid;
      }
      log({ action: 'treeClaimJanitor', result: row.status || 'error', errorCode: row.errorCode, inviteId: d.id,
        user: String(v.claim.uid).slice(-4) });
      out.push(row);
    }
    return out;
  }

  /// R1: чегарага етган claim — бекор (reopen). T2 ўтган бўлса (abortClaim рад этади) — `claim.gaveUp`, janitor олмайди.
  /// Бекор қилиш йиқилса — кейинги тикда қайта (abortClaim идемпотент). Логда телефон йўқ.
  /// Қайтаради: { result, notify } — `notify:true` фақат «қайта босинг» хабари ўрни ШУ чақирувга текканда.
  async function giveUpClaim(invRef, uid, attempts) {
    const why = { code: 'TREE_CLAIM_GAVE_UP', reopen: true };
    let result = 'aborted';
    let notify = false;
    try {
      const c = ((await invRef.get()).data() || {}).claim || {};
      // claim бошқа юритишда бекор бўлган (ёки бошқа одамники) — бу ерда бекор қилинмайди; хабар ўрни текширилади.
      if (String(c.uid || '') !== uid) result = 'skipped';
      else if (!(await abortClaim(invRef, { ...c, uid }, why, 'treeClaimJanitor.giveUp'))) {
        // Белги ФАҚАТ ҳали `claiming` ва T2 ўтган claim'га (транзакцияда): орада claim тугаган ёки қайта очилган бўлса
        // кўр-кўрона ёзув очиқ/қабул қилинган таклифда ортиқча `claim.gaveUp` қолдирарди (кейинги claim'ни janitor
        // умуман олмай қўярди).
        const flagged = await db.runTransaction(async (t) => {
          const s = await t.get(invRef);
          const x = s.exists ? (s.data() || {}) : {};
          const cc = x.claim || {};
          if (x.status !== 'claiming' || String(cc.uid || '') !== uid || Number(cc.step) < CLAIM_STEP.SELF) return false;
          t.set(invRef, { claim: { gaveUp: true, gaveUpAt: ts() } }, { merge: true });
          return true;
        });
        result = flagged ? 'stuck_after_t2' : 'skipped';
      }
      if (result !== 'stuck_after_t2') notify = await takeGaveUpNotice(invRef);
    } catch (e) {
      result = 'abort_failed';
    }
    if (result !== 'skipped' || notify) {
      console.warn(JSON.stringify({ module: 'tree', action: 'treeClaimJanitor', result: `gave_up_${result}`, errorCode: 'TREE_CLAIM_GAVE_UP',
        inviteId: invRef.id, attempts, notify }));
    }
    return { result, notify };
  }

  /// «Қайта босинг» хабари ўрни — ҳар бекор қилиш ҲОДИСАСИГА БИТТА (эга 2026-12-25 «ҳа, 3 та уриниш ва хабарни қўш»).
  /// Шу ҳодиса (`claimAbort.at`) учун хабар ҳали олинмаган бўлса — транзакцияда `claimAbort.noticeAt` қўйилади ва true:
  /// хабарни ФАҚАТ шу чақирувчи юборади (тик икки марта/устма-уст юрса ҳам битта; юборишдан олдин узилса — хабар
  /// йўқолади, ТАКРОРЛАНМАЙДИ). Шартлар: таклиф қайта очиқ (`pending`, claim йўқ) ва сабаб TREE_CLAIM_GAVE_UP. `queued`
  /// (familylinks — автоматик улаш, одам ҳеч нарса босмаган) ва бошқа сабабли бекорлар — хабарсиз. Таклиф кейин яна
  /// чегарага етса — `claimAbort.at` янгиланади (эски `noticeAt`дан кейин), янги хабар. +1 транзакция фақат чегарада.
  async function takeGaveUpNotice(invRef) {
    return db.runTransaction(async (t) => {
      const s = await t.get(invRef);
      const x = s.exists ? (s.data() || {}) : {};
      const a = x.claimAbort || {};
      if (x.status !== 'pending' || x.claim || a.code !== 'TREE_CLAIM_GAVE_UP') return false;
      if (a.noticeAt && msOf(a.noticeAt) >= msOf(a.at)) return false;
      t.set(invRef, { claimAbort: { noticeAt: ts() } }, { merge: true });
      return true;
    });
  }

  /// Таклиф юборувчи рақамини тасдиқлаганми (Q7). phoneGate йўқ (тест) — текширилмайди.
  async function inviterVerified(fromUid) {
    if (!TREE_INVITER_VERIFY_REQUIRED || !phoneGate || !fromUid) return true;
    return (await phoneGate.statusFor(fromUid)).verified === true;
  }

  return {
    TREE_INVITE_LINK_TTL_DAYS, TREE_INVITER_VERIFY_REQUIRED, TREE_CLAIM_LOCK_MS, CLAIM_STEP,
    newInviteToken, inviteTokenValid, inviteDocIdForToken, resolveChain, swapRefs, claimCore, undoClaim, moveRelativeDoc, inviterVerified,
    undoRelativeMove, resumeStaleClaims, stuckClaims, TREE_CLAIM_STALE_MS, CLAIM_RESUME_ATTEMPTS_MAX, takeGaveUpNotice,
    // Аудит 2 (fix2 2026-12-24): бекор қилиш, ижара текшируви, бонус қайта юритиш.
    claimLeaseBusy, claimBroken, abortClaim, pendingBonuses, TREE_BONUS_SWEEP_AGE_MS,
  };
}

module.exports = {
  makeTreeClaim, newInviteToken, inviteTokenValid, inviteDocIdForToken,
  TREE_INVITE_LINK_TTL_DAYS, TREE_INVITER_VERIFY_REQUIRED, TREE_CLAIM_LOCK_MS, TREE_CLAIM_STALE_MS, CLAIM_STEP,
  TREE_BONUS_SWEEP_AGE_MS, CLAIM_RESUME_ATTEMPTS_MAX,
};
