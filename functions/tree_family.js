/**
 * AVA оилавий тармоғи — янги шажара callable'лари (S1 §7-9, §13; эга 2026-12-24 «розиман», «ҳа, албатта бошла»).
 *
 * `attachTreeFamily(exports, deps)`:
 *   getFamilyView — ego нигоҳидан бутун компонент (қариндошлик кодлари — tree_kinship.js; клиент 3 тилда кўрсатади),
 *                   кеш нусха + fingerprint (§7; tree_core.loadComponentView).
 * Сервер фақат КОД қайтаради. Телефон, `claimedBy`, `ownerUid` жавобда ЙЎҚ (§40) — `claimed: bool`.
 * Тугун (`tree_persons`) ва кеш (`tree_components`) — фақат сервер ёзади (rules ёпиқ).
 *
 * Боғлиқликлар (index.js беради): functions, db, treeCore (tree_core.makeTreeCore), datingCallerUid.
 */
'use strict';

const kinship = require('./tree_kinship');

function attachTreeFamily(exportsObj, deps) {
  const { functions, db, treeCore, datingCallerUid } = deps;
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

  function viewRow(r, n, egoId) {
    const row = { id: r.id, code: r.code, side: r.side, group: r.group, degree: r.degree };
    if (r.alt) row.alt = r.alt;
    if (r.half) row.half = r.half;
    if (r.order) row.order = r.order;
    if (r.pairId) row.pairId = r.pairId;
    if (r.alsoMother) row.alsoMother = true;
    return { ...row, ...displayOf(n), isSelf: r.id === egoId };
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
    const rows = [...kinship.kinshipFrom(G, selfId).values()].map((r) => viewRow(r, G.nodes.get(r.id), ego));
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
}

module.exports = { attachTreeFamily };
