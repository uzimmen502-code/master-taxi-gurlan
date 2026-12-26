/**
 * AVA оилавий тармоғи — янги шажара callable'лари (S1 §7-9, §13; эга 2026-12-24 «розиман», «ҳа, албатта бошла»).
 *
 * `attachTreeFamily(exports, deps)`:
 *   getFamilyView        — ego нигоҳидан бутун компонент (қариндошлик кодлари — tree_kinship.js; клиент 3 тилда кўрсатади),
 *                          кеш нусха + fingerprint (§7; tree_core.loadComponentView).
 *   addTreeRelative      — бир экранда қўшиш: 9 чип + «Бошқалар» (бошқа anchor), placeholder, existingNodeId боғлаш (§8).
 *   updateTreePerson     — қисман таҳрир (S0 қулфи, TREE_STALE, жинс/ота-она роли) (§9.1).
 *   setTreeMarriage      — ажрашиш / маълумот хатоси / никоҳ (§9.2).
 *   setTreePersonDeceased — вафот (исталган аъзо, K6), туғилган кун эслатмалари тўхтайди (§9.3).
 *   getTreeInvite        — «Ҳа, бу менман» preview (фақат биринчи исмлар, §10.2, Q1).
 *   treeInvitePage       — `/i/<token>` Telegram ҳавола саҳифаси (onRequest; Play referrer `ava_inv=`, `private, no-store`).
 * Ҳамма янги амаллар: битта транзакция, `tree_ops/{uid}_{opId}` (бир opId — бир натижа), тарих v2 + Undo v2 (§11,
 * tree_core.undoV2), кейин шахсий нусхалар (I4). Сервер фақат КОД қайтаради (3 тилда хато матни — tree_core.treeError).
 * Телефон, `claimedBy`, `ownerUid` жавобда ЙЎҚ (§40) — `claimed: bool`. Телефон тугунга ёзилмайди — фақат қўшувчининг
 * шахсий ёзувида. Тугун (`tree_persons`), кеш (`tree_components`), `tree_ops` — фақат сервер ёзади (rules ёпиқ).
 *
 * Боғлиқликлар (index.js беради): functions, db, admin, treeCore (tree_core.makeTreeCore), datingCallerUid, canonicalUid,
 * notifyUserInApp, fnCaps, publicBase / playUrl / apkUrl (AVA_PUBLIC_BASE, AVA_PLAY_URL, AVA_APP_DOWNLOAD_PAGE).
 */
'use strict';

const kinship = require('./tree_kinship');

function attachTreeFamily(exportsObj, deps) {
  const { functions, db, admin, treeCore, datingCallerUid, canonicalUid, notifyUserInApp } = deps;
  const log = (o) => console.log(JSON.stringify({ module: 'tree', ...o }));

  /// Тугуннинг кўриниш майдонлари (§7 Row): исм, сурат, жинс, саналар, вафот, placeholder (§22б — `hidden`), ҳисоб бор-йўқлиги.
  function displayOf(n) {
    const o = {
      name: n.name || '',
      photoUrl: n.photoUrl || '',
      gender: n.gender || '',
      isDeceased: n.deceased === true,
      isPlaceholder: n.placeholder === true,
      claimed: !!n.claimedBy,
      updatedAtMs: n.updatedAtMs || 0,
    };
    if (n.birthMs != null) o.birthMs = n.birthMs;
    if (n.birthYear != null) o.birthYear = n.birthYear;
    if (n.deathMs != null) o.deathMs = n.deathMs;
    if (n.deathYear != null) o.deathYear = n.deathYear;
    // «Маълумот бўлмаса яширилсин» (эга 2026-12-24, §22б): номаълум ота/она тузилма учун сақланади, одам сифатида кўрсатилмайди.
    if (n.placeholder === true) o.hidden = true;
    return o;
  }

  /// Қатор боғланишлари (S2 «Ота-онаси» бўлими, чип яшириш; эга 2026-12-24 Add v2 макети «ҳа»): фақат тугун id'лари
  /// (uid/телефон ЭМАС — §40). `fatherId`/`motherId` — placeholder ҳам (қатори `hidden`), `spouseId` — ҳозирги жуфт,
  /// `pairIds` — ҳамма жуфтлар (ажрашган/бева ҳам; genRow билан бир хил). Ҳаммаси кеш нусхадан — қўшимча ўқиш йўқ.
  function linksOf(G, id, ids) {
    const n = G.nodes.get(id);
    const o = {};
    if (n.f && ids.has(n.f)) o.fatherId = n.f;
    if (n.m && ids.has(n.m)) o.motherId = n.m;
    const cur = G.current.get(id);
    if (cur && ids.has(cur)) o.spouseId = cur;
    const pairIds = (G.spouses.get(id) || []).map((sp) => sp.id).filter((x) => ids.has(x));
    if (pairIds.length) o.pairIds = pairIds;
    return o;
  }

  function viewRow(r, n, egoId, links) {
    const row = { id: r.id, code: r.code, side: r.side, group: r.group, degree: r.degree };
    if (r.alt) row.alt = r.alt;
    if (r.half) row.half = r.half;
    if (r.order) row.order = r.order;
    if (r.pairId) row.pairId = r.pairId;
    if (r.alsoMother) row.alsoMother = true;
    return { ...row, ...links, ...displayOf(n), isSelf: r.id === egoId };
  }

  function genRow(g, n) {
    return { id: g.id, gen: g.gen, parentIds: g.parentIds, pairIds: g.pairIds, isDescendant: g.isDescendant, ...displayOf(n) };
  }

  /**
   * Оила кўриниши (§7): `{knownFp?, generationsRootId?}` → `{ok, fp, componentId, selfId, notModified?, stale?, rows,
   * generations?, selfMissing?}`. Ўзгармаган компонент ва `knownFp` мос — `notModified` (4 ўқиш). Клиент жавобни fp билан
   * сақлайди (пайванд 13: совуқ очилиш/офлайн — бўш экран йўқ). Шажараси йўқ фойдаланувчига — ensureTreeForUid.
   */
  exportsObj.getFamilyView = functions.runWith({ memory: '256MB', timeoutSeconds: 60 }).https.onCall(async (data, context) => {
    const started = Date.now();
    const uid = datingCallerUid(context);
    const d = data || {};
    const knownFp = typeof d.knownFp === 'string' ? d.knownFp.slice(0, 64) : '';
    const genRoot = typeof d.generationsRootId === 'string' ? d.generationsRootId.trim().slice(0, 128) : '';
    const us = await db.collection('users').doc(uid).get();
    const u = us.exists ? (us.data() || {}) : {};
    let cid = String(u.treeComponentId || '');
    let selfId = String(u.treePersonId || '');
    if (!cid || !selfId) {
      const e = await treeCore.ensureTreeForUid(uid);
      cid = e.componentId;
      selfId = e.selfId;
    }
    const v = await treeCore.loadComponentView(cid, { selfId, knownFp, genRoot });
    const base = { ok: true, fp: v.fp, componentId: cid, selfId };
    if (v.notModified) {
      log({ action: 'getFamilyView', result: 'ok', mode: v.mode, user: uid.slice(-4), nodes: v.nodeCount, duration: Date.now() - started });
      return v.stale ? { ...base, notModified: true, stale: true } : { ...base, notModified: true };
    }
    const G = kinship.buildGraph(v.nodes, null);
    const ego = kinship.resolveId(G, selfId);
    const kin = [...kinship.kinshipFrom(G, selfId).values()];
    const ids = new Set(kin.map((r) => r.id));
    const rows = kin.map((r) => viewRow(r, G.nodes.get(r.id), ego, linksOf(G, r.id, ids)));
    const out = { ...base, rows };
    if (!ego) out.selfMissing = true;
    if (v.stale) out.stale = true;
    if (genRoot) out.generations = kinship.generationsFrom(G, genRoot).map((g) => genRow(g, G.nodes.get(g.id)));
    log({
      action: 'getFamilyView', result: 'ok', mode: v.mode, user: uid.slice(-4), nodes: rows.length, saved: v.saved,
      selfMissing: !ego, stats: G.stats, duration: Date.now() - started,
    });
    return out;
  });

  // ══════════════ S1 §8, §9 (эга 2026-12-24 «розиман», «ҳа, албатта бошла»): қўшиш, таҳрир, никоҳ, вафот ══════════════

  const FV = admin.firestore.FieldValue;
  const TS = admin.firestore.Timestamp;
  const tp = (id) => db.collection('tree_persons').doc(id);
  const relRef = (u, id) => db.collection('relatives').doc(u).collection('people').doc(id);
  const opRef = (uid, opId) => db.collection('tree_ops').doc(`${uid}_${opId}`);
  const { treeError, sameVal, TREE_LINK_FIELDS, TREE_CLAIMED_LOCKED_FIELDS } = treeCore;

  /// Чиплар (§8, K4). «Бошқалар» = бошқа `anchorId` + шу чиплардан бири.
  const CHIPS = Object.freeze({
    father: { kind: 'parent', slot: 'fatherId', g: 'male', label: 'Ота' },
    mother: { kind: 'parent', slot: 'motherId', g: 'female', label: 'Она' },
    elder_brother: { kind: 'sibling', g: 'male', older: true, label: 'Ака' },
    younger_brother: { kind: 'sibling', g: 'male', older: false, label: 'Ука' },
    elder_sister: { kind: 'sibling', g: 'female', older: true, label: 'Опа' },
    younger_sister: { kind: 'sibling', g: 'female', older: false, label: 'Сингил' },
    son: { kind: 'child', g: 'male', label: 'Ўғил' },
    daughter: { kind: 'child', g: 'female', label: 'Қиз' },
    spouse: { kind: 'spouse', g: '', label: 'Турмуш ўртоғи' },
  });
  /// Owner-dependent (Q4, §20.1; эга жавоби 12-24 «ҳа» — CONFIRMED): фарзанд қўшилганда иккинчи ота-она СЕРВЕРДА
  /// тахмин қилинмайди (сукут — клиентда: ҳозирги турмуш ўртоғи); «ота»/«она» + `marryOtherParent` — эр-хотин.
  const TREE_SERVER_GUESSES_OTHER_PARENT = false;
  /// §4.1 `pastMarriages` ≤ 10 (эски ёзувлар ташланади).
  const PAST_MARRIAGES_MAX = 10;
  const AGE_FACTS_MAX = 20;
  const NAME_MIN = 2;
  const NAME_MAX = 100;

  const isPh = (n) => !!n && n.isPlaceholder === true;
  const opposite = (g) => (g === 'male' ? 'female' : g === 'female' ? 'male' : '');
  const thisYear = () => new Date().getUTCFullYear();

  function badRequest(field) {
    return treeError('TREE_INVALID_REQUEST', { field });
  }
  function readOpId(d) {
    const s = typeof d.opId === 'string' ? d.opId.trim() : '';
    if (!/^[A-Za-z0-9_.:-]{4,128}$/.test(s)) throw badRequest('opId');
    return s;
  }
  function readId(v, field) {
    if (v === undefined || v === null || v === '') return '';
    const s = String(v).trim();
    if (!/^[A-Za-z0-9_-]{1,128}$/.test(s)) throw badRequest(field);
    return s;
  }
  function readYear(v, field) {
    if (v === undefined) return undefined;
    if (v === null || v === '') return null;
    const n = Number(v);
    if (!Number.isInteger(n) || n < 1800 || n > thisYear()) throw badRequest(field);
    return n;
  }
  function readDateMs(v, field) {
    if (v === undefined) return undefined;
    if (v === null || v === '') return null;
    const n = Number(v);
    if (!Number.isFinite(n) || n < Date.UTC(1800, 0, 1) || n > Date.now() + 2 * 86400000) throw badRequest(field);
    return TS.fromMillis(Math.round(n));
  }
  function readName(v) {
    if (v === undefined || v === null) return undefined;
    const s = String(v).replace(/\s+/g, ' ').trim();
    if (s.length < NAME_MIN || s.length > NAME_MAX) throw treeError('TREE_NAME_REQUIRED');
    return s;
  }
  function readGender(v) {
    if (v === undefined) return undefined;
    const s = String(v || '');
    if (!['', 'male', 'female'].includes(s)) throw badRequest('gender');
    return s;
  }

  /// Чақирувчининг оиласи: `users.treeComponentId` + «Мен» (шажараси йўқ — ensureTreeForUid). `name` — push матни учун.
  async function callerOf(uid) {
    const us = await db.collection('users').doc(uid).get();
    const u = us.exists ? (us.data() || {}) : {};
    let cid = String(u.treeComponentId || '');
    let selfId = String(u.treePersonId || '');
    if (!cid || !selfId) {
      const e = await treeCore.ensureTreeForUid(uid);
      cid = e.componentId;
      selfId = e.selfId;
    }
    const first = String(u.name || u.fullName || u.displayName || '').trim().split(/\s+/)[0] || '';
    return { uid, cid, selfId, firstName: first };
  }

  /// Транзакция ичидаги иш майдони: тугунлар бир марта ўқилади, ўзгаришлар хотирада йиғилади (ўқишлар ёзишлардан олдин),
  /// охирида [commit] ёзади ва тарих v2 учун `changes` + `undo` юкини қуради.
  function makeWs(t, ctx) {
    const nodes = new Map(); // id → { cur, patch, mode }
    const personal = []; // { uid, id, data }
    const redirects = [];
    async function load(id) {
      if (!id) return null;
      if (!nodes.has(id)) {
        const s = await t.get(tp(id));
        nodes.set(id, { cur: s.exists ? (s.data() || {}) : null, patch: {}, mode: s.exists ? 'update' : 'missing' });
      }
      return get(id);
    }
    async function loadMany(ids) {
      const want = [...new Set(ids.filter((x) => x && !nodes.has(x)))];
      if (want.length) {
        const snaps = await t.getAll(...want.map(tp));
        snaps.forEach((s, i) => nodes.set(want[i], {
          cur: s.exists ? (s.data() || {}) : null, patch: {}, mode: s.exists ? 'update' : 'missing',
        }));
      }
    }
    function get(id) {
      const e = nodes.get(id);
      if (!e || e.mode === 'missing' || e.mode === 'delete') return null;
      return { id, ...(e.cur || {}), ...e.patch };
    }
    function set(id, k, v) {
      const e = nodes.get(id);
      if (!e || !e.cur && e.mode !== 'create') throw new Error(`ws.set: ${id}`);
      if (e.mode === 'create') { e.cur[k] = v; return; }
      if (sameVal(e.cur[k], v) && !(k in e.patch)) return;
      e.patch[k] = v;
    }
    function create(data) {
      const id = db.collection('tree_persons').doc().id;
      nodes.set(id, { cur: { ...data }, patch: {}, mode: 'create' });
      return id;
    }
    function remove(id) {
      const e = nodes.get(id);
      if (e) e.mode = 'delete';
    }
    function newPerson(gender, req) {
      const d = {
        fullName: req.fullName || '', photoUrl: '', photoPath: '', gender: gender || '', birthDate: req.birthDate || null,
        fatherId: null, motherId: null, spouseId: null, ownerUid: ctx.uid, componentId: ctx.cid, createdBy: ctx.uid,
      };
      if (!req.fullName) d.isPlaceholder = false; // I6: исмсиз (фақат телефон) — placeholder эмас
      for (const k of ['birthYear', 'deathDate', 'deathYear']) if (req[k] != null) d[k] = req[k];
      if (req.isDeceased === true) d.isDeceased = true;
      return create(d);
    }
    function newPlaceholder(gender) {
      return create({
        fullName: '', photoUrl: '', photoPath: '', gender, birthDate: null, fatherId: null, motherId: null, spouseId: null,
        isPlaceholder: true, componentId: ctx.cid, createdBy: ctx.uid,
      });
    }
    function changedIds() {
      return [...nodes.entries()].filter(([, e]) => e.mode === 'create' || e.mode === 'delete'
        || (e.mode === 'update' && Object.keys(e.patch).some((k) => !sameVal(e.cur[k], e.patch[k])))).map(([id]) => id);
    }
    /// Ёзиш + тарих юки. Қайтаради: { changes, undo, created:[], updated:[], deleted:[] }.
    function commit() {
      const ts = () => FV.serverTimestamp();
      const changes = [];
      const undo = { nodes: [], personal: [], redirects: [] };
      const out = { created: [], updated: [], deleted: [] };
      for (const [id, e] of nodes) {
        if (e.mode === 'create') {
          t.set(tp(id), { ...e.cur, createdAt: ts(), updatedAt: ts() });
          changes.push({ nodeId: id, field: 'exists', before: false, after: true });
          for (const [k, v] of Object.entries(e.cur)) {
            if (['ownerUid', 'componentId', 'createdBy'].includes(k) || sameVal(v, null)) continue;
            changes.push(treeCore.historyChange(id, k, null, v, true));
          }
          undo.nodes.push({ id, mode: 'create', after: { ...e.cur } });
          out.created.push(id);
        } else if (e.mode === 'delete') {
          // Аудит 2 (fix2 2026-12-24): «Ҳа, бу менман» claim'идаги тугун (тирик қулф) ўчирилмайди (claim T2'си ўтмасди).
          if (treeCore.treeClaimLockLive(e.cur)) {
            throw treeError('TREE_CLAIM_IN_PROGRESS', {}, { action: 'tree.op', uid: ctx.uid, nodeId: id });
          }
          t.delete(tp(id));
          changes.push({ nodeId: id, field: 'exists', before: true, after: false });
          undo.nodes.push({ id, mode: 'delete', before: treeCore.stripServerFields(e.cur) });
          out.deleted.push(id);
        } else if (e.mode === 'update') {
          const patch = {};
          for (const [k, v] of Object.entries(e.patch)) if (!sameVal(e.cur[k], v)) patch[k] = v;
          if (!Object.keys(patch).length) continue;
          t.set(tp(id), { ...patch, updatedAt: ts() }, { merge: true });
          const before = {};
          for (const k of Object.keys(patch)) {
            before[k] = e.cur[k] === undefined ? null : e.cur[k];
            changes.push(treeCore.historyChange(id, k, e.cur[k], patch[k]));
          }
          undo.nodes.push({ id, mode: 'update', before, after: { ...patch } });
          out.updated.push(id);
        }
      }
      for (const p of personal) {
        t.set(relRef(p.uid, p.id), { ...p.data, createdAt: ts(), updatedAt: ts() });
        undo.personal.push({ uid: p.uid, id: p.id, mode: 'create', after: { phone: p.data.phone || '', notes: '', address: '',
          relationDegree: p.data.relationDegree || '', side: p.data.side || '' } });
        changes.push({ nodeId: p.id, field: 'personal', before: false, after: true });
      }
      for (const r of redirects) {
        t.set(db.collection('tree_redirects').doc(r.id), { to: r.to, createdAt: ts() });
        undo.redirects.push(r);
      }
      return { changes, undo, ...out };
    }
    return { nodes, personal, redirects, load, loadMany, get, set, create, remove, newPerson, newPlaceholder, changedIds, commit };
  }

  /// Тугун оилада (компонентда) — акс ҳолда TREE_NOT_MEMBER; йўқ — TREE_NODE_NOT_FOUND.
  async function member(ws, ctx, id, action) {
    const n = id ? await ws.load(id) : null;
    if (!n) throw treeError('TREE_NODE_NOT_FOUND', {}, { action, uid: ctx.uid, nodeId: id });
    if (n.componentId !== ctx.cid) throw treeError('TREE_NOT_MEMBER', {}, { action, uid: ctx.uid, nodeId: id });
    return n;
  }
  /// Боғланган id: тугун бор бўлса — id, осилган (тугун йўқ) — бўш.
  async function linked(ws, id) {
    return id ? ws.load(id) : null;
  }

  function addPast(ws, n, spouseId, status, endDate) {
    const list = (Array.isArray(n.pastMarriages) ? n.pastMarriages : []).filter((e) => e && e.spouseId);
    list.push({ spouseId, status, endDate: endDate || null });
    ws.set(n.id, 'pastMarriages', list.slice(-PAST_MARRIAGES_MAX));
  }
  function addAgeFact(ws, n, field, otherId) {
    const list = Array.isArray(n[field]) ? n[field].filter(Boolean) : [];
    if (list.includes(otherId)) return;
    ws.set(n.id, field, [...list, otherId].slice(-AGE_FACTS_MAX));
  }

  /// Placeholder'ни ҳақиқий одамга бирлаштириш (§8 «existingNodeId» / ака-ука): ҳамма фарзандлари [target]га, турмуш
  /// ўртоғи (бўш бўлса) [target]га, placeholder ўчирилади + `tree_redirects/{ph}` → [target].
  async function mergePlaceholder(ws, t, ph, target) {
    for (const f of ['fatherId', 'motherId']) {
      const q = await t.get(db.collection('tree_persons').where(f, '==', ph.id).limit(400));
      await ws.loadMany(q.docs.map((d) => d.id));
      for (const d of q.docs) {
        const c = ws.get(d.id);
        if (c && c[f] === ph.id) ws.set(d.id, f, target.id);
      }
    }
    for (const id of [...ws.nodes.keys()]) {
      const c = ws.get(id);
      if (!c) continue;
      for (const f of ['fatherId', 'motherId']) if (c[f] === ph.id) ws.set(id, f, target.id);
    }
    if (ph.spouseId) {
      const s = await ws.load(ph.spouseId);
      if (s && s.spouseId === ph.id) {
        const tg = ws.get(target.id);
        if (!tg.spouseId) {
          ws.set(s.id, 'spouseId', target.id);
          ws.set(target.id, 'spouseId', s.id);
        } else ws.set(s.id, 'spouseId', null);
      }
    }
    ws.remove(ph.id);
    ws.redirects.push({ id: ph.id, to: target.id });
  }

  /// Ҳозирги никоҳни ёпиш (турмуш ўртоғи чипи): марҳум — `widowed` (иккала томонда, санаси — вафот санаси), тирик —
  /// фақат `endPrevious:'divorced'` билан `divorced`, акс ҳолда TREE_SPOUSE_EXISTS.
  async function endCurrentMarriage(ws, n, endPrevious, keepId = '') {
    const cur = await linked(ws, n.spouseId);
    if (!cur || cur.id === keepId) return;
    let status;
    let endDate = null;
    if (cur.isDeceased === true) {
      status = 'widowed';
      endDate = cur.deathDate || null;
    } else if (endPrevious === 'divorced') {
      status = 'divorced';
    } else {
      throw treeError('TREE_SPOUSE_EXISTS', { existingId: cur.id });
    }
    addPast(ws, ws.get(n.id), cur.id, status, endDate);
    addPast(ws, cur, n.id, status, endDate);
    ws.set(n.id, 'spouseId', null);
    if (cur.spouseId === n.id) ws.set(cur.id, 'spouseId', null);
  }

  /// [anc] [desc]нинг аждодими (кеш нусхадан — §8 «кеш нусхадан ancestor текшируви»).
  function ancestorCheck(parents, anc, desc) {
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
  async function parentsMap(cid, selfId) {
    const v = await treeCore.loadComponentView(cid, { selfId });
    const m = new Map();
    for (const r of v.nodes || []) m.set(r.i, [r.f, r.m].filter(Boolean));
    return m;
  }

  /// Шахсий ёзув (чақирувчиники) — янги одам ёки тўлдирилган placeholder учун (тугундан нусха + CRM).
  function personalFor(ws, ctx, id, { phone = '', relationDegree = '' } = {}) {
    const n = ws.get(id);
    const data = {
      fullName: n.fullName || '', firstName: '', lastName: '', patronymic: '', gender: n.gender || '',
      photoUrl: n.photoUrl || '', photoPath: n.photoPath || '', phone, address: '', relationDegree, side: '', notes: '',
      birthDate: n.birthDate || null, fatherId: null, motherId: null, spouseId: null,
    };
    for (const k of treeCore.TREE_SERVER_COPY_FIELDS) if (n[k] != null) data[k] = n[k];
    ws.personal.push({ uid: ctx.uid, id, data });
  }
  /// Шахсий ёзувдаги боғланишлар — commit олдидан тугуннинг якуний қийматидан.
  function finalizePersonal(ws) {
    for (const p of ws.personal) {
      const n = ws.get(p.id);
      if (!n) continue;
      for (const k of TREE_LINK_FIELDS) p.data[k] = n[k] || null;
    }
  }

  function summaryOf(kind, name, label) {
    const who = name ? `«${name}»` : 'Исмсиз одам';
    switch (kind) {
      case 'add_relative': return `${who} қўшилди${label ? ` (${label.toLowerCase()})` : ''}`;
      case 'set_relation': return `${who} боғланди${label ? ` (${label.toLowerCase()})` : ''}`;
      case 'edit': return `${who} таҳрирланди`;
      case 'mark_deceased': return `${who} вафот этган деб белгиланди`;
      case 'unmark_deceased': return `${who} тирик деб белгиланди`;
      case 'marriage_divorce': return `${who} — ажрашиш белгиланди`;
      case 'marriage_remove': return `${who} — никоҳ ёзуви олиб ташланди`;
      case 'marriage_marry': return `${who} — никоҳ белгиланди`;
      default: return who;
    }
  }

  /// Ҳамма янги амаллар учун умумий қобиқ: транзакция (tree_ops — бир opId бир марта), commit, тарих v2, кейин шахсий
  /// нусхалар (I4). [plan](ws, t) → { result, kind, type?, nodeId, summary, relation?, legacy? } ёки null (ўзгариш йўқ).
  async function runOp(ctx, opId, action, plan) {
    let post = null;
    const out = await db.runTransaction(async (t) => {
      const os = await t.get(opRef(ctx.uid, opId));
      if (os.exists) return { replay: true, ...((os.data() || {}).result || {}) };
      const ws = makeWs(t, ctx);
      const p = await plan(ws, t);
      if (!p || !ws.changedIds().length && !ws.personal.length) return { ok: true, nodeId: p ? p.nodeId : '', noop: true, ...((p && p.result) || {}) };
      finalizePersonal(ws);
      const c = ws.commit();
      // `type` қоидаси (§11): фақат битта янги тугун (+ ёзувчининг шахсий ёзуви) — `create` (S0 Undo мос); битта тугун
      // таҳрири — `edit` + legacy data; қолганлари — янги турлар (S0'да «қайтариб бўлмайди»).
      let type = p.type || 'add';
      let data = {};
      if (!p.type && c.created.length === 1 && !c.updated.length && !c.deleted.length && !ws.redirects.length) {
        type = 'create';
        data = { nodeId: c.created[0], ownerUid: ctx.uid };
      }
      if (p.legacy) data = p.legacy(c);
      const historyId = treeCore.writeTreeHistoryV2(t, {
        type, kind: p.kind, componentId: ctx.cid, actorUid: ctx.uid, actorNodeId: ctx.selfId, opId, summary: p.summary,
        relation: p.relation || null, changes: c.changes, undo: c.undo, data,
      });
      const touchedIds = [...c.created, ...c.updated];
      const result = { ok: true, nodeId: p.nodeId, touchedIds, historyId, ...(p.result || {}) };
      if (p.placeholders) result.placeholderIds = c.created.filter((id) => p.placeholders.has(id));
      t.create(opRef(ctx.uid, opId), { kind: p.kind, result, historyId, createdAt: FV.serverTimestamp() });
      post = { synced: c.updated, cleared: p.cleared || [] };
      return result;
    });
    if (post) {
      for (const id of post.synced) await treeCore.syncPersonalCopies(id, { actorUid: ctx.uid, cleared: post.cleared });
    }
    return out;
  }

  /**
   * Қариндош қўшиш (§8): `{opId, relation, anchorId?, fullName?, phone?, gender?, birthDateMs?, birthYear?, isDeceased?,
   * deathDateMs?, deathYear?, existingNodeId?, otherParentId?, endPrevious?:'divorced', marryOtherParent?}` →
   * `{ok, nodeId, touchedIds, placeholderIds, historyId, onAva?, inviteSuggested?, marriedOtherParent?}`.
   * Ҳамма ёзиш битта транзакцияда; бир opId — бир натижа; таклиф АВТОМАТИК юборилмайди (§20.2-л).
   */
  exportsObj.addTreeRelative = functions.runWith({ memory: '256MB', timeoutSeconds: 60 }).https.onCall(async (data, context) => {
    const started = Date.now();
    const uid = datingCallerUid(context);
    const d = data || {};
    const opId = readOpId(d);
    const chip = Object.prototype.hasOwnProperty.call(CHIPS, d.relation) ? CHIPS[d.relation] : null;
    if (!chip) throw badRequest('relation');
    const existingIn = readId(d.existingNodeId, 'existingNodeId');
    const req = {
      fullName: existingIn ? undefined : readName(d.fullName === '' ? undefined : d.fullName),
      gender: readGender(d.gender),
      birthDate: readDateMs(d.birthDateMs, 'birthDateMs'),
      birthYear: readYear(d.birthYear, 'birthYear'),
      isDeceased: d.isDeceased === true,
      deathDate: readDateMs(d.deathDateMs, 'deathDateMs'),
      deathYear: readYear(d.deathYear, 'deathYear'),
    };
    if (!req.isDeceased) { req.deathDate = undefined; req.deathYear = undefined; }
    const endPrevious = d.endPrevious === 'divorced' ? 'divorced' : '';
    const ctx = await callerOf(uid);
    // Телефон (§8): каноник ≥ 12 рақам; шажарадаги одамники — TREE_ALREADY_IN_TREE; AVA'да бор — onAva. Тугунга ЁЗИЛМАЙДИ.
    let phone = '';
    let onAva;
    if (!existingIn && d.phone != null && String(d.phone).trim()) {
      const p = canonicalUid(String(d.phone));
      if (p && p.length >= 12) {
        phone = p;
        const refs = [db.collection('users').doc(p), db.collection('users').doc(p.slice(3))];
        const snaps = await db.getAll(...refs);
        onAva = snaps.some((s) => s.exists);
        for (const s of snaps) {
          const u = s.exists ? (s.data() || {}) : null;
          if (u && u.treeComponentId && u.treeComponentId === ctx.cid) {
            throw treeError('TREE_ALREADY_IN_TREE', { nodeId: String(u.treePersonId || '') });
          }
        }
      }
    }
    if (!existingIn && !req.fullName && !phone) throw treeError('TREE_NAME_REQUIRED');
    const [anchorId, existingId, otherParentId] = await treeCore.resolveTreeRedirects([
      readId(d.anchorId, 'anchorId') || ctx.selfId, existingIn, readId(d.otherParentId, 'otherParentId')]);
    const parents = existingId && chip.kind !== 'spouse' ? await parentsMap(ctx.cid, ctx.selfId) : null;
    const res = await runOp(ctx, opId, 'addTreeRelative', async (ws, t) => {
      const A = await member(ws, ctx, anchorId, 'addTreeRelative');
      const E = existingId ? await member(ws, ctx, existingId, 'addTreeRelative') : null;
      if (E && E.id === A.id) throw treeError('TREE_CYCLE');
      const placeholders = new Set();
      const ph = (g) => { const id = ws.newPlaceholder(g); placeholders.add(id); return id; };
      const genderFits = (n, g) => !g || !n.gender || n.gender === g;
      const setGenderIfEmpty = (n, g) => {
        if (g && !n.gender && !treeCore.treeClaimedByOther(n, uid)) ws.set(n.id, 'gender', g);
      };
      let nodeId = '';
      let kind = E ? 'set_relation' : 'add_relative';
      const extra = {};
      const fill = (n) => {
        // Placeholder тўлдирилади (id ўзгармайди — шу ота-онали ҳамма ака-укаларга етади; I5).
        if (req.fullName) ws.set(n.id, 'fullName', req.fullName);
        ws.set(n.id, 'isPlaceholder', false);
        if (!n.ownerUid) ws.set(n.id, 'ownerUid', uid);
        for (const k of ['birthDate', 'birthYear', 'deathDate', 'deathYear']) if (req[k] != null) ws.set(n.id, k, req[k]);
        if (req.isDeceased) ws.set(n.id, 'isDeceased', true);
        setGenderIfEmpty(ws.get(n.id), req.gender || chip.g);
        return n.id;
      };
      if (chip.kind === 'parent') {
        const cur = await linked(ws, A[chip.slot]);
        if (E) {
          if (!genderFits(E, chip.g)) throw treeError('TREE_GENDER_ROLE_CONFLICT');
          if (ancestorCheck(parents, A.id, E.id)) throw treeError('TREE_CYCLE');
          if (cur && cur.id !== E.id && !isPh(cur)) throw treeError('TREE_RELATION_TAKEN', { existingId: cur.id });
          if (cur && isPh(cur)) await mergePlaceholder(ws, t, cur, E);
          else if (!cur) ws.set(A.id, chip.slot, E.id);
          setGenderIfEmpty(E, chip.g);
          nodeId = E.id;
        } else {
          if (cur && !isPh(cur)) throw treeError('TREE_RELATION_TAKEN', { existingId: cur.id });
          if (cur) {
            nodeId = fill(cur);
            personalFor(ws, ctx, nodeId, { phone: phone ? `+${phone}` : '', relationDegree: A.id === ctx.selfId ? chip.label : '' });
          } else {
            nodeId = ws.newPerson(req.gender || chip.g, req);
            ws.set(A.id, chip.slot, nodeId);
          }
          if (d.marryOtherParent === true) {
            const other = await linked(ws, A[chip.slot === 'fatherId' ? 'motherId' : 'fatherId']);
            const P = ws.get(nodeId);
            if (other && !isPh(other) && !other.spouseId && !P.spouseId) {
              ws.set(other.id, 'spouseId', nodeId);
              ws.set(nodeId, 'spouseId', other.id);
              extra.marriedOtherParent = true;
            }
          }
        }
      } else if (chip.kind === 'sibling') {
        const ageField = chip.older ? 'olderThanIds' : 'youngerThanIds';
        if (E) {
          if (!genderFits(E, chip.g)) throw treeError('TREE_GENDER_ROLE_CONFLICT');
          if (ancestorCheck(parents, A.id, E.id) || ancestorCheck(parents, E.id, A.id)) throw treeError('TREE_CYCLE');
          for (const [slot, g] of [['fatherId', 'male'], ['motherId', 'female']]) {
            const a = await linked(ws, ws.get(A.id)[slot]);
            const e = await linked(ws, ws.get(E.id)[slot]);
            if (a && e && a.id !== e.id) {
              if (isPh(e)) await mergePlaceholder(ws, t, e, a);
              else if (isPh(a)) await mergePlaceholder(ws, t, a, e);
              else throw treeError('TREE_SIBLING_PARENTS_CONFLICT');
            } else if (a && !e) ws.set(E.id, slot, a.id);
            else if (e && !a) ws.set(A.id, slot, e.id);
            else if (!a && !e) {
              const p = ph(g);
              ws.set(A.id, slot, p);
              ws.set(E.id, slot, p);
            }
          }
          addAgeFact(ws, ws.get(E.id), ageField, A.id);
          setGenderIfEmpty(ws.get(E.id), chip.g);
          nodeId = E.id;
        } else {
          nodeId = ws.newPerson(req.gender || chip.g, req);
          for (const [slot, g] of [['fatherId', 'male'], ['motherId', 'female']]) {
            const a = await linked(ws, A[slot]);
            const pid = a ? a.id : ph(g);
            if (!a) ws.set(A.id, slot, pid);
            ws.set(nodeId, slot, pid);
          }
          ws.set(nodeId, ageField, [A.id]);
        }
      } else if (chip.kind === 'child') {
        const slot = A.gender === 'male' ? 'fatherId' : A.gender === 'female' ? 'motherId' : '';
        if (!slot) throw treeError('TREE_ANCHOR_GENDER_REQUIRED', { nodeId: A.id });
        const otherSlot = slot === 'fatherId' ? 'motherId' : 'fatherId';
        const O = otherParentId ? await member(ws, ctx, otherParentId, 'addTreeRelative') : null;
        if (O) {
          if (O.id === A.id || !genderFits(O, opposite(A.gender))) throw treeError('TREE_GENDER_ROLE_CONFLICT');
          setGenderIfEmpty(O, opposite(A.gender));
        }
        const link = async (childId, s, parent) => {
          const cur = await linked(ws, ws.get(childId)[s]);
          if (cur && cur.id === parent.id) return;
          if (cur && !isPh(cur)) throw treeError('TREE_RELATION_TAKEN', { existingId: cur.id });
          if (cur) await mergePlaceholder(ws, t, cur, parent);
          else ws.set(childId, s, parent.id);
        };
        if (E) {
          if (!genderFits(E, chip.g)) throw treeError('TREE_GENDER_ROLE_CONFLICT');
          if (ancestorCheck(parents, E.id, A.id) || (O && (O.id === E.id || ancestorCheck(parents, E.id, O.id)))) {
            throw treeError('TREE_CYCLE');
          }
          await link(E.id, slot, A);
          if (O) await link(E.id, otherSlot, O);
          setGenderIfEmpty(E, chip.g);
          nodeId = E.id;
        } else {
          nodeId = ws.newPerson(req.gender || chip.g, req);
          ws.set(nodeId, slot, A.id);
          if (O) ws.set(nodeId, otherSlot, O.id);
          else if (TREE_SERVER_GUESSES_OTHER_PARENT) {
            const sp = await linked(ws, A.spouseId);
            if (sp && !isPh(sp)) ws.set(nodeId, otherSlot, sp.id);
          }
        }
      } else {
        // Турмуш ўртоғи: жинс — `gender` параметри, бўлмаса anchor'га тескари.
        if (E) {
          if (A.spouseId === E.id && E.spouseId === A.id) return { nodeId: E.id, kind, result: extra };
          if (A.spouseId !== E.id) await endCurrentMarriage(ws, ws.get(A.id), endPrevious, E.id);
          if (E.spouseId !== A.id) await endCurrentMarriage(ws, ws.get(E.id), '', A.id);
          ws.set(A.id, 'spouseId', E.id);
          ws.set(E.id, 'spouseId', A.id);
          nodeId = E.id;
        } else {
          await endCurrentMarriage(ws, A, endPrevious);
          nodeId = ws.newPerson(req.gender !== undefined && req.gender !== '' ? req.gender : opposite(A.gender), req);
          ws.set(A.id, 'spouseId', nodeId);
          ws.set(nodeId, 'spouseId', A.id);
        }
      }
      const P = ws.get(nodeId);
      const created = ws.nodes.get(nodeId) && ws.nodes.get(nodeId).mode === 'create';
      if (created) {
        personalFor(ws, ctx, nodeId, {
          phone: phone ? `+${phone}` : '',
          relationDegree: A.id === ctx.selfId ? (chip.kind === 'spouse' ? ({ male: 'Эр', female: 'Хотин' }[P.gender] || chip.label) : chip.label) : '',
        });
      }
      if (phone) Object.assign(extra, { onAva: onAva === true, inviteSuggested: true });
      if (E && chip.kind === 'spouse') kind = 'set_relation';
      return {
        nodeId, kind, type: E ? 'relation' : undefined, placeholders, result: extra,
        relation: { anchorId: A.id, code: d.relation },
        summary: summaryOf(kind, P ? P.fullName : '', chip.label),
      };
    });
    if (res.placeholderIds === undefined) res.placeholderIds = [];
    console.log(JSON.stringify({
      module: 'tree', action: 'addTreeRelative', result: res.replay ? 'replay' : res.noop ? 'noop' : 'ok', user: uid.slice(-4),
      nodeId: treeCore.treeLogId(res.nodeId), opId, relation: d.relation, touched: (res.touchedIds || []).length,
      placeholders: (res.placeholderIds || []).length, duration: Date.now() - started,
    }));
    delete res.replay;
    return res;
  });

  /// Тугуннинг кимнингдир отаси/онаси экани (жинс ўзгариши учун; 2 сўров `limit 1`).
  async function parentRoles(t, id) {
    const [f, m] = await Promise.all([
      t.get(db.collection('tree_persons').where('fatherId', '==', id).limit(1)),
      t.get(db.collection('tree_persons').where('motherId', '==', id).limit(1)),
    ]);
    return { father: !f.empty, mother: !m.empty };
  }

  /**
   * Қисман таҳрир (§9.1): `{opId, nodeId, fullName?, firstName?, lastName?, patronymic?, gender?, birthDateMs?, birthYear?,
   * photoUrl?, photoPath?, expectedUpdatedAtMs?}` — фақат берилган майдонлар (saveTreeNode ҳамма майдонни талаб қилади).
   * S0 қулфи (TREE_CLAIMED_LOCKED), TREE_STALE, TREE_GENDER_ROLE_CONFLICT; исм ёзилса — placeholder эмас (I5, эгаси —
   * чақирувчи, шахсий ёзуви яратилади). Тарих `type:'edit'` + legacy data (S0 Undo мос). → `{ok, nodeId, changed, historyId?}`.
   */
  exportsObj.updateTreePerson = functions.runWith({ memory: '256MB', timeoutSeconds: 60 }).https.onCall(async (data, context) => {
    const started = Date.now();
    const uid = datingCallerUid(context);
    const d = data || {};
    const opId = readOpId(d);
    const nodeIdIn = readId(d.nodeId, 'nodeId');
    if (!nodeIdIn) throw badRequest('nodeId');
    const want = {};
    if (d.fullName !== undefined && d.fullName !== null) want.fullName = readName(d.fullName);
    for (const k of ['firstName', 'lastName', 'patronymic']) {
      if (d[k] !== undefined) want[k] = String(d[k] || '').replace(/\s+/g, ' ').trim().slice(0, NAME_MAX);
    }
    if (d.gender !== undefined) want.gender = readGender(d.gender);
    if (d.birthDateMs !== undefined) want.birthDate = readDateMs(d.birthDateMs, 'birthDateMs');
    if (d.birthYear !== undefined) want.birthYear = readYear(d.birthYear, 'birthYear');
    if (d.photoUrl !== undefined) want.photoUrl = String(d.photoUrl || '').slice(0, 2000);
    if (d.photoPath !== undefined) want.photoPath = String(d.photoPath || '').slice(0, 500);
    const expected = d.expectedUpdatedAtMs != null ? Number(d.expectedUpdatedAtMs) : null;
    const ctx = await callerOf(uid);
    const [nodeId] = await treeCore.resolveTreeRedirects([nodeIdIn]);
    let changed = [];
    const res = await runOp(ctx, opId, 'updateTreePerson', async (ws, t) => {
      const n = await member(ws, ctx, nodeId, 'updateTreePerson');
      if (expected != null && Number.isFinite(expected)) {
        const cur = n.updatedAt && typeof n.updatedAt.toMillis === 'function' ? n.updatedAt.toMillis() : 0;
        if (cur !== expected) throw treeError('TREE_STALE', {}, { action: 'updateTreePerson', uid, nodeId });
      }
      const diff = [];
      for (const [k, v] of Object.entries(want)) {
        if (k === 'fullName' ? treeCore.treeNameKey(v) === treeCore.treeNameKey(n.fullName)
          : k === 'birthDate' ? treeCore.treeDateSame(v, n.birthDate) : sameVal(v, n[k])) continue;
        diff.push(k);
      }
      if (!diff.length) return { nodeId, kind: 'edit', result: { changed: [] } };
      if (treeCore.treeClaimedByOther(n, uid)) {
        const locked = diff.filter((k) => TREE_CLAIMED_LOCKED_FIELDS.includes(k));
        if (locked.length) throw treeCore.treeClaimedLockedError('updateTreePerson', uid, nodeId, locked);
      }
      if (diff.includes('gender')) {
        const roles = await parentRoles(t, nodeId);
        if ((roles.father && want.gender !== 'male') || (roles.mother && want.gender !== 'female')) {
          throw treeError('TREE_GENDER_ROLE_CONFLICT', {}, { action: 'updateTreePerson', uid, nodeId });
        }
      }
      for (const k of diff) ws.set(nodeId, k, want[k]);
      let createdPersonal = false;
      if (diff.includes('fullName') && want.fullName) {
        if (isPh(n)) ws.set(nodeId, 'isPlaceholder', false);
        if (!n.ownerUid) {
          ws.set(nodeId, 'ownerUid', uid);
          personalFor(ws, ctx, nodeId);
          createdPersonal = true;
        }
      }
      changed = diff;
      const name = ws.get(nodeId).fullName;
      return {
        nodeId, kind: 'edit', type: 'edit', result: { changed: diff }, summary: summaryOf('edit', name),
        cleared: diff.filter((k) => sameVal(want[k], null)),
        legacy: () => {
          const before = {};
          for (const k of diff) before[k] = n[k] === undefined ? null : n[k];
          return { nodeId, ownerUid: createdPersonal ? null : (n.ownerUid || null), before, lockedChanged: [] };
        },
      };
    });
    console.log(JSON.stringify({
      module: 'tree', action: 'updateTreePerson', result: res.noop ? 'noop' : 'ok', user: uid.slice(-4),
      nodeId: treeCore.treeLogId(nodeId), opId, fields: res.changed || changed, duration: Date.now() - started,
    }));
    delete res.replay;
    return res;
  });

  /**
   * Никоҳ (§9.2): `{opId, aId, bId, action:'divorce'|'remove'|'marry', dateMs?}` — компонент аъзоси (тенг ҳуқуқ, §20.2-д).
   * divorce: бир-бирини кўрсатган spouseId'лар тозаланади, иккаласига `pastMarriages{divorced, endDate}`; болалар ва
   * компонент ўзгармайди (K3, K13). remove (маълумот хатоси): кўрсаткичлар ва жуфтнинг pastMarriages ёзувлари олинади.
   * marry = «турмуш ўртоғи» чипи `existingNodeId` билан (марҳум/собиқ — ёпилади). Никоҳсиз ажрашиш — TREE_STALE.
   */
  exportsObj.setTreeMarriage = functions.runWith({ memory: '256MB', timeoutSeconds: 60 }).https.onCall(async (data, context) => {
    const started = Date.now();
    const uid = datingCallerUid(context);
    const d = data || {};
    const opId = readOpId(d);
    const action = ['divorce', 'remove', 'marry'].includes(d.action) ? d.action : '';
    if (!action) throw badRequest('action');
    const aIn = readId(d.aId, 'aId');
    const bIn = readId(d.bId, 'bId');
    if (!aIn || !bIn || aIn === bIn) throw badRequest('bId');
    const endDate = readDateMs(d.dateMs, 'dateMs') || null;
    const ctx = await callerOf(uid);
    const [aId, bId] = await treeCore.resolveTreeRedirects([aIn, bIn]);
    const kind = `marriage_${action}`;
    const res = await runOp(ctx, opId, 'setTreeMarriage', async (ws) => {
      const A = await member(ws, ctx, aId, 'setTreeMarriage');
      const B = await member(ws, ctx, bId, 'setTreeMarriage');
      if (action === 'divorce') {
        if (A.spouseId !== B.id && B.spouseId !== A.id) throw treeError('TREE_STALE', {}, { action: 'setTreeMarriage', uid, nodeId: aId });
        addPast(ws, A, B.id, 'divorced', endDate);
        addPast(ws, B, A.id, 'divorced', endDate);
        if (A.spouseId === B.id) ws.set(A.id, 'spouseId', null);
        if (B.spouseId === A.id) ws.set(B.id, 'spouseId', null);
      } else if (action === 'remove') {
        let touched = false;
        for (const [x, y] of [[A, B], [B, A]]) {
          if (x.spouseId === y.id) { ws.set(x.id, 'spouseId', null); touched = true; }
          const pm = Array.isArray(x.pastMarriages) ? x.pastMarriages : [];
          const keep = pm.filter((e) => !e || e.spouseId !== y.id);
          if (keep.length !== pm.length) { ws.set(x.id, 'pastMarriages', keep); touched = true; }
        }
        if (!touched) throw treeError('TREE_STALE', {}, { action: 'setTreeMarriage', uid, nodeId: aId });
      } else {
        if (A.spouseId === B.id && B.spouseId === A.id) return { nodeId: B.id, kind, result: {} };
        if (A.spouseId !== B.id) await endCurrentMarriage(ws, A, '', B.id);
        if (B.spouseId !== A.id) await endCurrentMarriage(ws, ws.get(B.id), '', A.id);
        ws.set(A.id, 'spouseId', B.id);
        ws.set(B.id, 'spouseId', A.id);
      }
      return {
        nodeId: B.id, kind, type: 'marriage', result: {}, relation: { anchorId: A.id, code: 'spouse' },
        summary: summaryOf(kind, `${A.fullName || ''} — ${B.fullName || ''}`.trim()),
      };
    });
    console.log(JSON.stringify({
      module: 'tree', action: 'setTreeMarriage', result: res.noop ? 'noop' : 'ok', user: uid.slice(-4), op: action, opId,
      nodeId: treeCore.treeLogId(aId), duration: Date.now() - started,
    }));
    delete res.replay;
    return res;
  });

  /// Аккаунт эгасига хабар (§9.3, §20.2-в — сукут: ҳа): «Сизни шажарада вафот этган деб белгилашди» (3 тил, appLang бўйича).
  /// Owner-dependent: `TREE_NOTIFY_DECEASED_OWNER` (PROPOSED сукут true).
  const TREE_NOTIFY_DECEASED_OWNER = true;
  const DECEASED_NOTICE = Object.freeze({
    uz_Cyrl: { title: 'Оила шажараси', body: (n) => `${n || 'Қариндошингиз'} сизни оила шажарасида вафот этган деб белгилади. Агар бу хато бўлса, шажарада «Тирик» деб белгиланг.` },
    uz_Latn: { title: 'Oila şajarasi', body: (n) => `${n || 'Qarindoşingiz'} sizni oila şajarasida vafot etgan deb belgiladi. Agar bu xato bölsa, şajarada «Tirik» deb belgilang.` },
    ru: { title: 'Семейное древо', body: (n) => `${n || 'Ваш родственник'} отметил(а) вас в семейном древе как умершего. Если это ошибка, отметьте в древе «Жив».` },
  });

  /**
   * Вафот (§9.3, K6): `{opId, nodeId, isDeceased, deathDateMs?, deathYear?}` — компонентдаги исталган одам, аккаунти бор
   * тугунга ҳам, ўзига ҳам. Битта транзакция: тугун майдонлари, шу тугундан `pending` таклифлар → `cancelled`, тарих
   * `type:'edit'` (+ legacy data). Кейин шахсий нусхалар (эгаси + claimer «Мен») → туғилган кун индекслари (holiday.js)
   * ўчади/тикланади. Ҳеч нарса ўчирилмайди; бекор — `isDeceased:false` ёки Undo. Исм/сана қулфи қолади (§20.2-в).
   */
  exportsObj.setTreePersonDeceased = functions.runWith({ memory: '256MB', timeoutSeconds: 60 }).https.onCall(async (data, context) => {
    const started = Date.now();
    const uid = datingCallerUid(context);
    const d = data || {};
    const opId = readOpId(d);
    const nodeIdIn = readId(d.nodeId, 'nodeId');
    if (!nodeIdIn || typeof d.isDeceased !== 'boolean') throw badRequest(nodeIdIn ? 'isDeceased' : 'nodeId');
    const dead = d.isDeceased;
    const deathDate = dead ? (readDateMs(d.deathDateMs, 'deathDateMs') ?? undefined) : null;
    const deathYear = dead ? (readYear(d.deathYear, 'deathYear') ?? undefined) : null;
    const ctx = await callerOf(uid);
    const [nodeId] = await treeCore.resolveTreeRedirects([nodeIdIn]);
    let notify = null;
    const res = await runOp(ctx, opId, 'setTreePersonDeceased', async (ws, t) => {
      const n = await member(ws, ctx, nodeId, 'setTreePersonDeceased');
      // Аудит 2 (A2-6): claim'даги тугунни вафот этган деб белгилаб бўлмайди (claim тугагач; T2 ҳам вафотни қайта текширади).
      if (dead && n.isDeceased !== true && treeCore.treeClaimLockLive(n)) {
        throw treeError('TREE_CLAIM_IN_PROGRESS', {}, { action: 'setTreePersonDeceased', uid, nodeId });
      }
      const pending = dead
        ? await t.get(db.collection('tree_link_invites').where('fromNodeId', '==', nodeId).where('status', '==', 'pending').limit(50))
        : null;
      ws.set(nodeId, 'isDeceased', dead);
      if (deathDate !== undefined) ws.set(nodeId, 'deathDate', deathDate);
      if (deathYear !== undefined) ws.set(nodeId, 'deathYear', deathYear);
      if (!ws.changedIds().length) return { nodeId, kind: dead ? 'mark_deceased' : 'unmark_deceased', result: { cancelledInvites: 0 } };
      let cancelled = 0;
      for (const inv of (pending ? pending.docs : [])) {
        t.set(inv.ref, { status: 'cancelled', cancelledReason: 'deceased', cancelledAt: FV.serverTimestamp() }, { merge: true });
        cancelled += 1;
      }
      if (dead && n.isDeceased !== true && n.claimedBy && n.claimedBy !== uid && TREE_NOTIFY_DECEASED_OWNER) notify = n.claimedBy;
      const kind = dead ? 'mark_deceased' : 'unmark_deceased';
      return {
        nodeId, kind, type: 'edit', result: { cancelledInvites: cancelled }, summary: summaryOf(kind, n.fullName),
        cleared: dead ? [] : ['deathDate', 'deathYear'],
        legacy: () => {
          const before = {};
          for (const k of ['isDeceased', 'deathDate', 'deathYear']) if (k in ws.nodes.get(nodeId).patch) before[k] = n[k] === undefined ? null : n[k];
          return { nodeId, ownerUid: n.ownerUid || null, before, lockedChanged: [] };
        },
      };
    });
    if (notify) {
      try {
        const us = await db.collection('users').doc(notify).get();
        const lang = String(((us.exists ? us.data() : null) || {}).appLang || 'uz_Cyrl');
        const m = DECEASED_NOTICE[lang] || DECEASED_NOTICE.uz_Cyrl;
        await notifyUserInApp({
          userId: notify, title: m.title, body: m.body(ctx.firstName), category: 'info', source: 'tree_deceased_marked',
          dataType: 'tree_deceased_marked', screen: 'relatives', tab: 'tree', extraData: { nodeId },
        });
      } catch (e) {
        console.warn(JSON.stringify({ module: 'tree', action: 'setTreePersonDeceased.notify', result: 'error', errorCode: 'TREE_NOTIFY_FAILED' }));
      }
    }
    console.log(JSON.stringify({
      module: 'tree', action: 'setTreePersonDeceased', result: res.noop ? 'noop' : 'ok', user: uid.slice(-4), opId,
      nodeId: treeCore.treeLogId(nodeId), isDeceased: dead, cancelled: res.cancelledInvites || 0, duration: Date.now() - started,
    }));
    delete res.replay;
    if (res.noop) { delete res.noop; delete res.historyId; }
    return res;
  });

  // ══════════════ S1 §10.2 (эга 2026-12-24 «розиман», «ҳа, албатта бошла»): таклиф preview ва ҳавола саҳифаси ══════════════

  /// Таклиф ҳужжати: `{token}` (Telegram ҳаволаси — эгаси ҳар ким, токен ўзи калит) ёки `{inviteId}` (фақат `fromUid`/`toUid`).
  async function inviteFor(uid, d) {
    const token = typeof d.token === 'string' ? d.token.trim() : '';
    if (token) {
      if (!treeCore.inviteTokenValid(token)) return null;
      const s = await db.collection('tree_link_invites').doc(treeCore.inviteDocIdForToken(token)).get();
      return s.exists ? s : null;
    }
    const id = typeof d.inviteId === 'string' ? d.inviteId.trim() : '';
    if (!/^[A-Za-z0-9_-]{1,128}$/.test(id)) return null;
    const s = await db.collection('tree_link_invites').doc(id).get();
    if (!s.exists) return null;
    const x = s.data() || {};
    return x.fromUid === uid || x.toUid === uid ? s : null;
  }
  const expired = (x) => x.status === 'pending' && x.expiresAt && typeof x.expiresAt.toMillis === 'function'
    && x.expiresAt.toMillis() < Date.now();
  const firstOf = (s) => String(s || '').trim().split(/\s+/)[0] || '';

  /**
   * «Ҳа, бу менман» экрани учун preview (§10.2, Q1): `{token}|{inviteId}` → `{ok, inviteId, status, inviterFirstName,
   * nodeFirstName, relationCode, expiresAtMs, channel, boundToOtherPhone, alreadyInFamily}`. Фақат биринчи исмлар —
   * телефон, сана, сурат ЙЎҚ. Бегона `inviteId` ва йўқ токен — бир хил `TREE_INVITE_NOT_FOUND` (борлиги билинмасин).
   */
  /**
   * «Хабар ёзиш» (S2, эга 2026-12-24): `{nodeId}` → `{ok, chatId, created}` — мавжуд «Буюртма ёзиш» чат тизими
   * (`deal_chats`, source `family`; хабар — sendDealMessage, ўқилди — markDealChatRead, рўйхат — «Хабарлар»).
   * Шарт: чақирувчи ва тугун БИР оила компонентида, тугун AVA'га уланган (claimedBy), тирик, placeholder эмас, ўзи эмас.
   * Жавобда рақам ЙЎҚ (§40); чат ҳужжатида аъзолар рақами бор — бошқа AVA чатлари билан бир хил (members, rules —
   * фақат аъзолар ўқийди), экранда кўрсатилмайди. ID симметрик: `fm-{кичик рақам}_{катта рақам}` (икки томондан битта чат).
   * 3–4 ўқиш (users, redirect, тугун, чат).
   */
  exportsObj.openFamilyChat = functions.runWith({ memory: '256MB', timeoutSeconds: 30 }).https.onCall(async (data, context) => {
    const started = Date.now();
    const uid = datingCallerUid(context);
    const d = data || {};
    const nodeIn = readId(d.nodeId, 'nodeId');
    if (!nodeIn) throw badRequest('nodeId');
    const ctx = await callerOf(uid);
    const [nodeId] = await treeCore.resolveTreeRedirects([nodeIn]);
    const snap = await tp(nodeId).get();
    if (!snap.exists) throw treeError('TREE_NODE_NOT_FOUND', {}, { action: 'openFamilyChat', uid, nodeId });
    const n = snap.data() || {};
    if (String(n.componentId || '') !== ctx.cid) throw treeError('TREE_NOT_MEMBER', {}, { action: 'openFamilyChat', uid, nodeId });
    const other = n.claimedBy ? canonicalUid(String(n.claimedBy)) : '';
    if (!other || other === uid || nodeId === ctx.selfId || n.isDeceased === true || n.isPlaceholder === true) {
      throw treeError('TREE_CHAT_UNAVAILABLE', {}, { action: 'openFamilyChat', uid, nodeId });
    }
    const [lo, hi] = uid < other ? [uid, other] : [other, uid];
    const chatRef = db.collection('deal_chats').doc(`fm-${lo}_${hi}`);
    const first = (v) => String(v || '').trim().split(/\s+/)[0].slice(0, 60);
    const created = await db.runTransaction(async (t) => {
      const c = await t.get(chatRef);
      if (c.exists) return false;
      t.create(chatRef, {
        members: [uid, other],
        buyerId: uid,
        sellerId: other,
        productId: '',
        source: 'family',
        market: 'family',
        productTitle: '',
        productPhoto: '',
        names: { [uid]: ctx.firstName || '', [other]: first(n.fullName) },
        nodeIds: { [uid]: ctx.selfId, [other]: nodeId },
        lastMessage: '',
        lastFrom: '',
        unread: { [uid]: 0, [other]: 0 },
        createdAt: FV.serverTimestamp(),
        updatedAt: FV.serverTimestamp(),
      });
      return true;
    });
    log({ action: 'openFamilyChat', result: created ? 'created' : 'existing', user: uid.slice(-4), duration: Date.now() - started });
    return { ok: true, chatId: chatRef.id, created };
  });

  exportsObj.getTreeInvite = functions.https.onCall(async (data, context) => {
    const uid = datingCallerUid(context);
    const s = await inviteFor(uid, data || {});
    if (!s) throw treeError('TREE_INVITE_NOT_FOUND', {}, { action: 'getTreeInvite', uid });
    const x = s.data() || {};
    const xId = await treeCore.resolveChain(String(x.fromNodeId || ''));
    const [ns, us] = await db.getAll(tp(xId || '-'), db.collection('users').doc(uid));
    const myComp = String(((us.exists ? us.data() : null) || {}).treeComponentId || treeCore.treeComponentIdFor(uid));
    const n = ns.exists ? (ns.data() || {}) : null;
    const out = {
      ok: true,
      inviteId: s.id,
      status: expired(x) ? 'expired' : String(x.status || ''),
      inviterFirstName: x.fromFirstName || firstOf(x.fromName),
      nodeFirstName: x.nodeFirstName || firstOf(x.nodeName),
      relationCode: String(x.relationCode || ''),
      channel: x.channel === 'telegram' ? 'telegram' : 'ava',
      boundToOtherPhone: !!(x.toPhone && x.toPhone !== uid),
      alreadyInFamily: !!n && n.componentId === myComp,
    };
    if (x.expiresAt && typeof x.expiresAt.toMillis === 'function') out.expiresAtMs = x.expiresAt.toMillis();
    log({ action: 'getTreeInvite', result: 'ok', user: uid.slice(-4), inviteId: s.id, status: out.status });
    return out;
  });

  /**
   * `/i/<token>` (hosting rewrite — илова hosting релизида, §10.2) — сервер HTML: OG preview (фақат таклиф қилувчининг
   * биринчи исми), Play тугмаси `referrer=ava_inv=<token>` (Install Referrer — илова ўзи очади), захира APK ҳаволаси.
   * Йўқ/муддати ўтган/ишлатилган токен — умумий саҳифа + оддий Play ҳаволаси. `Cache-Control: private, no-store`
   * (токен — бир марталик калит, CDN кешида қолмасин). 1 ўқиш.
   */
  exportsObj.treeInvitePage = functions
    .runWith(deps.fnCaps.http({ memory: '256MB', timeoutSeconds: 30 }))
    .https.onRequest(async (req, res) => {
      const started = Date.now();
      const lang = /^\s*ru\b/i.test(String((req.get && req.get('accept-language')) || '')) ? 'ru' : 'uz';
      const token = String(req.path || '').replace(/^\/+|\/+$/g, '').split('/').filter(Boolean).pop() || '';
      res.set('Cache-Control', 'private, no-store');
      res.set('X-Robots-Tag', 'noindex');
      let inviter = '';
      let ok = false;
      try {
        if (treeCore.inviteTokenValid(token)) {
          const s = await db.collection('tree_link_invites').doc(treeCore.inviteDocIdForToken(token)).get();
          const x = s.exists ? (s.data() || {}) : null;
          ok = !!x && x.channel === 'telegram' && x.status === 'pending' && !expired(x);
          if (ok) inviter = x.fromFirstName || firstOf(x.fromName);
        }
      } catch (e) {
        console.error(JSON.stringify({ module: 'tree', action: 'treeInvitePage', result: 'error', errorCode: 'TREE_INVITE_PAGE_FAILED' }));
        ok = false;
      }
      res.status(200).send(buildTreeInvitePageHtml({
        ok, inviterFirstName: inviter, lang,
        appUrl: ok ? playUrlWithInvite(deps.playUrl, token) : String(deps.playUrl || ''),
        altUrl: String(deps.apkUrl || ''), pageUrl: ok ? `${deps.publicBase || ''}/i/${token}` : String(deps.publicBase || ''),
      }));
      log({ action: 'treeInvitePage', result: ok ? 'ok' : 'not_found', durationMs: Date.now() - started });
    });
}

/// Play URL + Install Referrer `ava_inv=<token>` (shop_links.js `playUrlWithReferrer` намунаси). Токен нотўғри — оддий URL.
function playUrlWithInvite(playUrl, token) {
  if (!/^[A-Za-z0-9_-]{32}$/.test(String(token || ''))) return String(playUrl == null ? '' : playUrl).trim();
  return playUrlWithReferrer(playUrl, `ava_inv=${token}`);
}
/// Play URL + Install Referrer (умумий; referrer қиймати URL-кодланади). Бўш URL ёки бўш referrer — оддий URL.
function playUrlWithReferrer(playUrl, referrer) {
  const base = String(playUrl == null ? '' : playUrl).trim();
  const ref = String(referrer == null ? '' : referrer);
  if (!base || !ref) return base;
  return `${base}${base.includes('?') ? '&' : '?'}referrer=${encodeURIComponent(ref)}`;
}

const INVITE_PAGE_TEXTS = Object.freeze({
  uz: {
    title: (n) => (n ? `${n} сизни AVA оила шажарасига таклиф қилмоқда` : 'AVA оила шажараси'),
    body: 'AVA иловасини ўрнатинг, рақамингизни тасдиқланг ва «Ҳа, бу менман» тугмасини босинг — оилангиз шажарасида ўз ўрнингизни оласиз.',
    gone: 'Бу таклиф ҳаволаси энди ишламайди. Қариндошингиздан янгисини сўранг ёки AVA иловасини ўрнатинг.',
    open: 'AVA иловасини очиш', apk: 'Тўғридан-тўғри юклаб олиш (APK)',
  },
  ru: {
    title: (n) => (n ? `${n} приглашает вас в семейное древо AVA` : 'Семейное древо AVA'),
    body: 'Установите приложение AVA, подтвердите номер и нажмите «Да, это я» — вы займёте своё место в семейном древе.',
    gone: 'Эта ссылка-приглашение больше не действует. Попросите у родственника новую или установите приложение AVA.',
    open: 'Открыть приложение AVA', apk: 'Скачать напрямую (APK)',
  },
});
const escHtml = (s) => String(s == null ? '' : s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

/// Ҳавола саҳифаси (соф — тест учун): фақат биринчи исм; телефон/сана/сурат ЙЎҚ.
function buildTreeInvitePageHtml({ ok, inviterFirstName = '', lang = 'uz', appUrl = '', altUrl = '', pageUrl = '' }) {
  const t = INVITE_PAGE_TEXTS[lang] || INVITE_PAGE_TEXTS.uz;
  const name = ok ? String(inviterFirstName || '').slice(0, 40) : '';
  return buildLandingPageHtml({ lang, title: t.title(name), body: ok ? t.body : t.gone, openLabel: t.open, apkLabel: t.apk, appUrl, altUrl, pageUrl });
}

/// Ҳавола саҳифаси қобиғи (соф; умумий — шажара таклифи ва «таклиф бонуси» /r/<code>): OG preview + Play тугмаси + захира APK.
function buildLandingPageHtml({ lang = 'uz', title: rawTitle = '', body: rawBody = '', openLabel = '', apkLabel = '', appUrl = '', altUrl = '', pageUrl = '' }) {
  const title = escHtml(rawTitle);
  const body = escHtml(rawBody);
  return `<!DOCTYPE html><html lang="${lang === 'ru' ? 'ru' : 'uz'}"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1"><meta name="robots" content="noindex">
<title>${title}</title>
<meta property="og:title" content="${title}"><meta property="og:description" content="${body}">
<meta property="og:type" content="website">${pageUrl ? `<meta property="og:url" content="${escHtml(pageUrl)}">` : ''}
<style>body{font-family:system-ui,-apple-system,Segoe UI,Roboto,sans-serif;margin:0;padding:32px 20px;background:#fff7e6;color:#222;text-align:center}
.card{max-width:420px;margin:0 auto;background:#fff;border-radius:16px;padding:28px 20px;box-shadow:0 2px 12px rgba(0,0,0,.08)}
h1{font-size:20px;line-height:1.35;margin:0 0 12px}p{font-size:15px;line-height:1.5;margin:0 0 20px;color:#444}
a.btn{display:block;background:#FFA500;color:#fff;text-decoration:none;font-weight:600;padding:14px;border-radius:12px;margin-bottom:12px}
a.alt{color:#777;font-size:13px}</style></head><body><div class="card"><h1>${title}</h1><p>${body}</p>
${appUrl ? `<a class="btn" href="${escHtml(appUrl)}">${escHtml(openLabel)}</a>` : ''}${altUrl ? `<a class="alt" href="${escHtml(altUrl)}">${escHtml(apkLabel)}</a>` : ''}
</div></body></html>`;
}

module.exports = { attachTreeFamily, buildTreeInvitePageHtml, playUrlWithInvite, playUrlWithReferrer, buildLandingPageHtml, INVITE_PAGE_TEXTS };
