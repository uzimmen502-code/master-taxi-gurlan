'use strict';
/**
 * AVA оилавий тармоғи — қариндошлик ядроси (S1 §5). СОФ модуль: I/O йўқ, вақт ва тасодифга боғлиқ эмас, натижа
 * детерминистик (тенгликда id алифбоси). Кириш — бир компонентнинг `tree_persons` тугунлари (кеш ихчам қатори §4.3
 * ёки тўлиқ ҳужжат) ва redirect харитаси; чиқиш — фақат КОДЛАР (клиент 3 тилда кўрсатади). Жадвал —
 * tree_kinship_codes.json (codesV): код → томон, гуруҳ, даража; эга қарорига боғлиқ жойлашувлар (Q2, Q3, §20.2-а/е)
 * — шу жадвал маълумоти ва `options` байроқлари (код ўзгармасдан тузатилади, codesV +1).
 *
 * API (spec §5): buildGraph(nodes, redirectMap, {table}?) · kinshipFrom(G, egoId) → Map<id, Row> ·
 * generationsFrom(G, rootId) · recipientsByDirection(G, egoId, sides, {groups?, rows?}) ·
 * birthdayAudience(G, personId, maxDegree) · exSpouseSideIds(G, egoId) (S5) · directRelation(small, fromId, toId, redirectMap?) · compareAge(G, a, b) ·
 * ENGINE_V. Ёрдамчи: resolveId, validateTable.
 *
 * Row = {id, code, side, group, degree, alt?, half?, order?, pairId?, alsoMother?}. Исм, сурат, вафот каби кўриниш
 * майдонларини getFamilyView тугундан қўшади (§7); телефон ва claimedBy қаторда ЙЎҚ (§40).
 * G.stats — фақат сонлар (лог учун, PII йўқ): nodes, invalid, duplicates, superseded, droppedRefs, selfRefs,
 * spouseOneSided (§5.1 `TREE_SPOUSE_ONE_SIDED`).
 *
 * Spec сўзма-сўз айтмаган талқинлар (PROPOSED — олтин векторларда қулфланган, ҳисоботда рўйхат):
 *  - LCA: аждоддан пастга root томондан келинган бола орқали тушилмайди (ота ўзи «амаки» бўлиб чиқмасин); турли
 *    бола орқали ажралган ҳар йўл — алоҳида номзод (икки йўлли аждод, амакивачча-никоҳ → alt).
 *  - S·B'да ego'нинг ўз авлодлари (умумий фарзандлар чизиғи), B·S'да ego'нинг аждодлари номзод эмас.
 *  - pairId'ли ҲАММА кодлар шерик томони ва гуруҳида (§5.6 умумий қоида; relative_spouse ҳам).
 *  - (1, b≥4) blood_relative — «Яқин оила»/жиянлар (closeGroup); жинси номаълум, ёши маълум ака-ука — sibling + order.
 *  - Келин/куёв, янга/почча — R жинсидан (номаълум бўлса турмуш ўртоғиникидан); ўгай ота/она — R жинси, охири слот.
 *  - Сана — энг яқин UTC ярим тунига яхлитланган кун (Тошкент, UTC ва қурилма минтақаси ярим туни — бир кун).
 */
const DEFAULT_TABLE = require('./tree_kinship_codes.json');

/** Ядро мантиғи версияси — натижа ўзгарса +1 (getFamilyView fingerprint'и, §7). */
const ENGINE_V = 1;
const MAX_UP = 6; // §5.1 юқорига a ≤ 6
const MAX_DOWN = 6; // §5.1 пастга b ≤ 6
const AGE_CLOSURE_MAX = 30; // §5.5 транзитив ёпиш тўплами ≤ 30 (катта тўпламда фақат тўғридан-тўғри фактлар)
const ALT_MAX = 2; // §5.4 row.alt ≤ 2
const REDIRECT_HOPS_MAX = 16;
const GENERATIONS_DEPTH_MAX = 64;
const LIST_READ_MAX = 50; // pm/o/y ўқишда юқори чегара (ёзишда §4.1: ≤ 10 / ≤ 20)
const DAY_MS = 86400000;
const YEAR_MIN = 1800;
const YEAR_MAX = 2200;
const LINE_F = 1;
const LINE_M = 2;
const SIDES = Object.freeze(['close', 'father', 'mother', 'spouse', 'other']);
const SIDE_RANK = Object.freeze({ close: 0, father: 1, mother: 2, spouse: 3, other: 4 });
const OPTION_KEYS = Object.freeze(['bloodFirst', 'lateSpouseKinStays', 'exSpouseKinAsSpouseSide', 'inferGenderFromParentRole']);
const SPOUSE_KIND_RANK = Object.freeze({ current: 0, widowed: 1, divorced: 2 });
const EMPTY = Object.freeze([]);
const GRAPH = Symbol('treeKinshipGraph');

/** Ядро чиқара оладиган ҲАММА кодлар — жадвалда бўлиши шарт (validateTable). */
const ENGINE_CODES = Object.freeze([
  'self', 'father', 'mother', 'parent', 'stepfather', 'stepmother',
  'husband', 'wife', 'spouse', 'ex_husband', 'ex_wife', 'ex_spouse',
  'son', 'daughter', 'child', 'stepson', 'stepdaughter', 'stepchild',
  'elder_brother', 'younger_brother', 'brother', 'elder_sister', 'younger_sister', 'sister', 'sibling',
  'grandson', 'granddaughter', 'grandchild', 'great_grandchild', 'great_great_grandchild', 'descendant',
  'nephew', 'niece', 'sibling_child', 'grand_nephew',
  'daughter_in_law', 'son_in_law', 'child_spouse', 'brother_wife', 'younger_brother_wife', 'sister_husband', 'sibling_spouse',
  'grandchild_spouse', 'nephew_spouse',
  'grandfather', 'grandmother', 'grandparent', 'great_grandfather', 'great_grandmother', 'great_grandparent', 'ancestor',
  'grandparent_spouse', 'paternal_uncle', 'paternal_aunt', 'maternal_uncle', 'maternal_aunt', 'parent_sibling',
  'parent_sibling_spouse', 'paternal_uncle_child', 'paternal_aunt_child', 'maternal_uncle_child', 'maternal_aunt_child',
  'parent_sibling_child', 'cousin_spouse', 'grandparent_sibling', 'blood_relative', 'relative_spouse',
  'father_in_law', 'mother_in_law', 'parent_in_law', 'spouse_elder_brother', 'spouse_younger_brother', 'spouse_brother',
  'spouse_elder_sister', 'spouse_younger_sister', 'spouse_sister', 'spouse_sibling', 'spouse_sibling_spouse',
  'spouse_sibling_child', 'spouse_grandparent', 'spouse_relative', 'co_parent_in_law', 'relative', 'unlinked',
]);
/** Қон кодлари — жадвалда side 'line' (биринчи қадам чизиғи) бўлиши мумкин бўлганлар. */
const BLOOD_CODES = new Set([
  'father', 'mother', 'parent', 'grandfather', 'grandmother', 'grandparent', 'great_grandfather', 'great_grandmother',
  'great_grandparent', 'ancestor', 'son', 'daughter', 'child', 'grandson', 'granddaughter', 'grandchild', 'great_grandchild',
  'great_great_grandchild', 'descendant', 'elder_brother', 'younger_brother', 'brother', 'elder_sister', 'younger_sister',
  'sister', 'sibling', 'nephew', 'niece', 'sibling_child', 'grand_nephew', 'paternal_uncle', 'paternal_aunt', 'maternal_uncle',
  'maternal_aunt', 'parent_sibling', 'paternal_uncle_child', 'paternal_aunt_child', 'maternal_uncle_child', 'maternal_aunt_child',
  'parent_sibling_child', 'grandparent_sibling', 'blood_relative',
]);
/** pairId'ли кодлар (§6): шерик — ego'нинг қон-қариндоши (ёки турмуш ўртоғининг ака-укаси); side 'partner' бўлиши мумкин. */
const PAIR_CODES = new Set(['grandparent_spouse', 'parent_sibling_spouse', 'cousin_spouse', 'relative_spouse', 'spouse_sibling_spouse']);

// ---------------------------------------------------------------------------------------------------------------
// Жадвал
// ---------------------------------------------------------------------------------------------------------------

/** Жадвал тузилмаси: {ok, errors[]} (хато кодлари — майдон йўли). */
function validateTable(t) {
  const errors = [];
  if (!t || typeof t !== 'object') return { ok: false, errors: ['table'] };
  if (!Number.isInteger(t.codesV) || t.codesV < 1) errors.push('codesV');
  if (!Array.isArray(t.sides) || t.sides.join(',') !== SIDES.join(',')) errors.push('sides');
  const groups = t.groups && typeof t.groups === 'object' ? t.groups : {};
  for (const s of SIDES) {
    if (!Array.isArray(groups[s]) || !groups[s].length || groups[s].some((g) => typeof g !== 'string' || !g)) errors.push(`groups.${s}`);
  }
  const inGroups = (side, g) => Array.isArray(groups[side]) && groups[side].includes(g);
  const opts = t.options && typeof t.options === 'object' ? t.options : null;
  if (!opts) errors.push('options');
  else {
    for (const k of Object.keys(opts)) if (!OPTION_KEYS.includes(k)) errors.push(`options.${k}`);
    for (const k of OPTION_KEYS) if (typeof opts[k] !== 'boolean') errors.push(`options.${k}`);
  }
  const codes = t.codes && typeof t.codes === 'object' ? t.codes : {};
  for (const [code, c] of Object.entries(codes)) {
    if (!c || typeof c !== 'object') { errors.push(`codes.${code}`); continue; }
    if (![0, 1, 2, 3, 4].includes(c.degree)) errors.push(`codes.${code}.degree`);
    if (c.side === 'partner') {
      if (!PAIR_CODES.has(code) || c.group !== 'partner') errors.push(`codes.${code}.side`);
    } else if (c.side === 'line') {
      if (!BLOOD_CODES.has(code)) errors.push(`codes.${code}.side`);
      if (!inGroups('father', c.group) || !inGroups('mother', c.group)) errors.push(`codes.${code}.group`);
    } else if (SIDE_RANK[c.side] !== undefined) {
      if (!inGroups(c.side, c.group)) errors.push(`codes.${code}.group`);
    } else errors.push(`codes.${code}.side`);
    if (c.closeGroup !== undefined && (c.side !== 'line' || !inGroups('close', c.closeGroup))) errors.push(`codes.${code}.closeGroup`);
  }
  for (const code of ENGINE_CODES) if (!codes[code]) errors.push(`codes.${code}.missing`);
  const self = codes.self;
  if (self && (self.side !== 'close' || self.group !== 'self' || self.degree !== 0)) errors.push('codes.self');
  return { ok: errors.length === 0, errors };
}

const VALIDATED = new WeakSet();
function tableOf(opts) {
  const t = (opts && opts.table) || DEFAULT_TABLE;
  if (!VALIDATED.has(t)) {
    const v = validateTable(t);
    if (!v.ok) throw new Error(`TREE_KINSHIP_TABLE_INVALID: ${v.errors.slice(0, 5).join(', ')}`);
    VALIDATED.add(t);
  }
  return t;
}

// ---------------------------------------------------------------------------------------------------------------
// Нормаллаштириш (ихчам қатор §4.3 ёки тўлиқ tree_persons ҳужжати)
// ---------------------------------------------------------------------------------------------------------------

const cmpStr = (a, b) => (a < b ? -1 : a > b ? 1 : 0);
const idOf = (v) => (typeof v === 'string' && v.trim() ? v.trim() : null);
const textOf = (v) => (typeof v === 'string' ? v.trim() : '');
const flagOf = (v) => v === true || v === 1;
const genderOfRaw = (v) => (v === 'male' || v === 'female' ? v : '');

/** Сана → мс: сон, 'YYYY-MM-DD' (UTC ярим туни — parseBirthDateValue каби), Timestamp (toMillis / _seconds), Date. */
function msOf(v) {
  if (v == null || v === '') return null;
  if (typeof v === 'number') return Number.isFinite(v) ? v : null;
  if (typeof v === 'string') {
    const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(v.trim());
    if (!m) return null;
    const ms = Date.UTC(+m[1], +m[2] - 1, +m[3]);
    const d = new Date(ms);
    return d.getUTCFullYear() === +m[1] && d.getUTCMonth() === +m[2] - 1 && d.getUTCDate() === +m[3] ? ms : null;
  }
  if (typeof v === 'object') {
    if (typeof v.toMillis === 'function') { const ms = v.toMillis(); return Number.isFinite(ms) ? ms : null; }
    const sec = typeof v._seconds === 'number' ? v._seconds : (typeof v.seconds === 'number' ? v.seconds : null);
    if (sec != null) return sec * 1000 + Math.floor((v._nanoseconds || v.nanoseconds || 0) / 1e6);
    if (v instanceof Date) { const ms = v.getTime(); return Number.isFinite(ms) ? ms : null; }
  }
  return null;
}

/**
 * Кун калити — энг яқин UTC ярим тунигача яхлитланган кун рақами: Тошкент ярим туни (сервер), UTC ярим туни
 * (`parseBirthDateValue`) ва эски илова ёзган қурилма минтақаси ярим туни (UTC−11…UTC+12) — бир кун (index.js
 * `treeClaimedLockChanges` ҳам < 1 кун фарқни ўзгариш демайди).
 */
const dayKeyOf = (ms) => (ms == null ? null : Math.round(ms / DAY_MS));
const yearOfDayKey = (k) => new Date(k * DAY_MS).getUTCFullYear();
function yearOf(v) {
  const n = typeof v === 'number' ? v : (typeof v === 'string' && /^\d{4}$/.test(v.trim()) ? Number(v) : NaN);
  return Number.isInteger(n) && n >= YEAR_MIN && n <= YEAR_MAX ? n : null;
}
function idListOf(v) {
  if (!Array.isArray(v)) return [];
  const out = [];
  for (const x of v.slice(0, LIST_READ_MAX)) { const id = idOf(x); if (id) out.push(id); }
  return out;
}
function pastMarriagesOf(v) {
  if (!Array.isArray(v)) return [];
  const out = [];
  for (const e of v.slice(0, LIST_READ_MAX)) {
    let id; let status; let end;
    if (Array.isArray(e)) [id, status, end] = e;
    else if (e && typeof e === 'object') { id = e.spouseId; status = e.status; end = e.endDate !== undefined ? e.endDate : e.endMs; }
    else continue;
    id = idOf(id);
    if (!id || (status !== 'divorced' && status !== 'widowed')) continue;
    out.push({ id, status, endMs: msOf(end) });
  }
  return out;
}

function normalizeNode(raw) {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return null;
  const compact = raw.i !== undefined;
  const id = idOf(compact ? raw.i : raw.id);
  if (!id) return null;
  const pick = (c, full) => (compact ? raw[c] : raw[full]);
  const birthMs = msOf(pick('b', 'birthDate'));
  return {
    id,
    name: textOf(pick('n', 'fullName')),
    gender: genderOfRaw(pick('g', 'gender')),
    birthMs,
    birthDay: dayKeyOf(birthMs),
    birthYear: yearOf(pick('by', 'birthYear')),
    f: idOf(pick('f', 'fatherId')),
    m: idOf(pick('m', 'motherId')),
    s: idOf(pick('s', 'spouseId')),
    pm: pastMarriagesOf(pick('pm', 'pastMarriages')),
    older: idListOf(pick('o', 'olderThanIds')),
    younger: idListOf(pick('y', 'youngerThanIds')),
    deceased: flagOf(pick('d', 'isDeceased')),
    deathMs: msOf(pick('dm', 'deathDate')),
    deathYear: yearOf(pick('dy', 'deathYear')),
    placeholder: flagOf(pick('p', 'isPlaceholder')),
    claimedBy: textOf(pick('c', 'claimedBy')),
    photoUrl: textOf(pick('ph', 'photoUrl')),
    updatedAtMs: msOf(pick('u', 'updatedAt')),
  };
}

function mapOf(v) {
  if (v instanceof Map) return v;
  const out = new Map();
  if (v && typeof v === 'object') for (const [k, x] of Object.entries(v)) { const a = idOf(k); const b = idOf(x); if (a && b) out.set(a, b); }
  return out;
}

/** Redirect занжири (≤ 16 қадам); цикл — асл id (узилган занжир). */
function chainEnd(rmap, id) {
  if (!id) return id;
  let cur = id;
  const seen = new Set([id]);
  for (let i = 0; i < REDIRECT_HOPS_MAX; i++) {
    const nx = idOf(rmap.get(cur));
    if (!nx || nx === cur) return cur;
    if (seen.has(nx)) return id;
    seen.add(nx);
    cur = nx;
  }
  return cur;
}

function iterableOf(v) {
  if (Array.isArray(v)) return v;
  if (v instanceof Map) return [...v.values()];
  return v && typeof v !== 'string' && typeof v[Symbol.iterator] === 'function' ? [...v] : [];
}

// ---------------------------------------------------------------------------------------------------------------
// Граф (§5.1)
// ---------------------------------------------------------------------------------------------------------------

/**
 * Граф: id'лар redirect орқали бир марта ҳал қилинади, топилмаган ва ўзига ишора — ташланади (stats). Турмуш жуфти
 * ҲОЗИРГИ: икки томонлама, ёки бир томонлама ва иккинчи томон бўш (эски иловалар) — бир кишида битта (I2; аввал
 * икки томонламалар, кейин id тартибида); иккинчи томон бошқани кўрсатса — эътиборсиз (spouseOneSided). Тугаган
 * никоҳлар — иккала томон `pm` бирлашмаси; бир жуфтда ҳозирги кўрсаткич устун; ҳолат зид бўлса — шериклардан бири
 * вафот этган бўлса widowed, акс ҳолда divorced (иккала томондан бир хил).
 */
function buildGraph(nodes, redirectMap, opts) {
  const table = tableOf(opts);
  const stats = { nodes: 0, invalid: 0, duplicates: 0, superseded: 0, droppedRefs: 0, selfRefs: 0, spouseOneSided: 0 };
  const raw = new Map();
  for (const r of iterableOf(nodes)) {
    const n = normalizeNode(r);
    if (!n) { stats.invalid += 1; continue; }
    const prev = raw.get(n.id);
    if (prev) {
      stats.duplicates += 1;
      // Бир id икки марта — кириш тартибига боғлиқ бўлмаслиги учун янгиси (updatedAt), тенг бўлса JSON катта.
      const pu = prev.updatedAtMs || 0;
      const nu = n.updatedAtMs || 0;
      if (nu > pu || (nu === pu && JSON.stringify(n) > JSON.stringify(prev))) raw.set(n.id, n);
      continue;
    }
    raw.set(n.id, n);
  }
  const rmap = mapOf(redirectMap);
  const live = new Map();
  for (const id of [...raw.keys()].sort(cmpStr)) {
    const fin = chainEnd(rmap, id);
    if (fin !== id && raw.has(fin)) { stats.superseded += 1; continue; } // бирлаштирилган, эскирган нусха
    live.set(id, raw.get(id));
  }
  const resolve = (id) => {
    if (!id) return null;
    const fin = chainEnd(rmap, id);
    if (live.has(fin)) return fin;
    return live.has(id) ? id : null;
  };

  const out = new Map();
  for (const [id, n] of live) {
    const ref = (v) => {
      if (!v) return null;
      const r = resolve(v);
      if (!r) { stats.droppedRefs += 1; return null; }
      if (r === id) { stats.selfRefs += 1; return null; }
      return r;
    };
    const refList = (list) => [...new Set(list.map(ref).filter(Boolean))].sort(cmpStr);
    const pmById = new Map();
    for (const e of n.pm) {
      const pid = ref(e.id);
      if (!pid) continue;
      const cur = pmById.get(pid);
      if (!cur) pmById.set(pid, { id: pid, status: e.status, endMs: e.endMs });
      else if (cur.status !== e.status) cur.status = 'mixed';
    }
    out.set(id, {
      ...n,
      f: ref(n.f),
      m: ref(n.m),
      s: ref(n.s),
      pm: [...pmById.values()].sort((a, b) => cmpStr(a.id, b.id)),
      older: refList(n.older),
      younger: refList(n.younger),
      eg: n.gender,
    });
  }
  stats.nodes = out.size;

  // Болалар индекси (id тартибида — out тартибли қурилган).
  const children = new Map();
  const pushChild = (p, c) => { let l = children.get(p); if (!l) children.set(p, l = []); l.push(c); };
  for (const [id, n] of out) {
    if (n.f) pushChild(n.f, id);
    if (n.m && n.m !== n.f) pushChild(n.m, id);
  }

  // Самарали жинс: жинс майдони; PROPOSED байроқ ёқилса — бўш бўлганда фақат ота (ёки фақат она) слотидан.
  if (table.options.inferGenderFromParentRole) {
    const asF = new Set();
    const asM = new Set();
    for (const n of out.values()) { if (n.f) asF.add(n.f); if (n.m) asM.add(n.m); }
    for (const [id, n] of out) {
      if (n.eg) continue;
      if (asF.has(id) && !asM.has(id)) n.eg = 'male';
      else if (asM.has(id) && !asF.has(id)) n.eg = 'female';
    }
  }

  // Ҳозирги жуфтлар.
  const current = new Map();
  const ids = [...out.keys()];
  for (const id of ids) {
    const n = out.get(id);
    if (n.s && out.get(n.s).s === id && !current.has(id) && !current.has(n.s)) { current.set(id, n.s); current.set(n.s, id); }
  }
  for (const id of ids) {
    const n = out.get(id);
    if (!n.s || current.get(id) === n.s) continue;
    const q = out.get(n.s);
    if (!q.s && !current.has(id) && !current.has(n.s)) { current.set(id, n.s); current.set(n.s, id); } else stats.spouseOneSided += 1;
  }
  // Тугаган никоҳлар (иккала томон бирлашмаси).
  const ended = new Map();
  for (const [id, n] of out) {
    for (const e of n.pm) {
      const [a, b] = id < e.id ? [id, e.id] : [e.id, id];
      const key = `${a}\u0000${b}`;
      let rec = ended.get(key);
      if (!rec) ended.set(key, rec = { a, b, st: new Set() });
      rec.st.add(e.status);
    }
  }
  const spouses = new Map();
  const pushSp = (x, y, kind) => { let l = spouses.get(x); if (!l) spouses.set(x, l = []); l.push({ id: y, kind }); };
  for (const [x, y] of current) pushSp(x, y, 'current');
  for (const rec of ended.values()) {
    if (current.get(rec.a) === rec.b) continue; // ҳозирги кўрсаткич тугаган ёзувдан устун
    let kind = rec.st.size === 1 ? [...rec.st][0] : 'mixed';
    if (kind === 'mixed') kind = out.get(rec.a).deceased || out.get(rec.b).deceased ? 'widowed' : 'divorced';
    pushSp(rec.a, rec.b, kind);
    pushSp(rec.b, rec.a, kind);
  }
  for (const l of spouses.values()) l.sort((p, q) => SPOUSE_KIND_RANK[p.kind] - SPOUSE_KIND_RANK[q.kind] || cmpStr(p.id, q.id));

  return {
    [GRAPH]: true,
    engineV: ENGINE_V,
    codesV: table.codesV,
    table,
    nodes: out,
    children,
    spouses,
    current,
    stats,
    resolve,
  };
}

function assertGraph(G) {
  if (!G || G[GRAPH] !== true) throw new Error('TREE_KINSHIP_GRAPH_REQUIRED');
}

/** id → граф ичидаги жорий id (redirect занжири); йўқ бўлса null. */
function resolveId(G, id) {
  assertGraph(G);
  return G.resolve(idOf(id));
}

const childrenOf = (G, id) => G.children.get(id) || EMPTY;
const spousesOf = (G, id) => G.spouses.get(id) || EMPTY;
const genderOf = (G, id) => (id && G.nodes.has(id) ? G.nodes.get(id).eg : '');
const gcode = (g, male, female, neutral) => (g === 'male' ? male : g === 'female' ? female : neutral);
const ageYearOf = (n) => (n.birthDay != null ? yearOfDayKey(n.birthDay) : n.birthYear);

/**
 * Қариндошлик учун турмуш ўртоқлари (S·B, B·S, S·B·S, қуда): ҳозирги (тирик ёки марҳум) ва бевалик никоҳлари;
 * ажрашганлар — фақат Q3 байроғи (exSpouseKinAsSpouseSide) ёқилса. §20.2-е байроғи ўчирилса: тирик қолган шерик
 * қайта никоҳланган бевалик никоҳи ҳисобга олинмайди (иккала йўналишда бир хил — даража симметрияси сақланади).
 */
function kinSpouseIds(G, x) {
  const opt = G.table.options;
  const out = [];
  for (const sp of spousesOf(G, x)) {
    if (sp.kind === 'divorced') { if (opt.exSpouseKinAsSpouseSide) out.push(sp.id); continue; }
    if (sp.kind === 'widowed' && !opt.lateSpouseKinStays) {
      const xd = G.nodes.get(x).deceased;
      const yd = G.nodes.get(sp.id).deceased;
      const survivor = xd && !yd ? sp.id : (!xd && yd ? x : null);
      const c = survivor ? G.current.get(survivor) : null;
      if (c && !G.nodes.get(c).deceased) continue;
    }
    out.push(sp.id);
  }
  return out;
}

// ---------------------------------------------------------------------------------------------------------------
// Ёш (§5.5)
// ---------------------------------------------------------------------------------------------------------------

/**
 * Ака-ука тўплами учун ёш таққослаш: (1) иккаласида тўлиқ сана — кун аниқлигида (тенг — эгизак: 'same');
 * (2) акс ҳолда факт графи — olderThanIds/youngerThanIds + иккаласида ҳар хил йил, транзитив ёпиш (тўплам ≤ 30),
 * иккала йўналиш чиқса — зиддият (null); (3) маълумот йўқ — null. Саналар фактлардан устун: тўлиқ санали жуфтда
 * факт ва йил қирралари олинмайди.
 */
function ageContext(G, ids) {
  const list = [...new Set(ids)].filter((id) => id && G.nodes.has(id)).sort(cmpStr);
  const n = list.length;
  const idx = new Map(list.map((id, i) => [id, i]));
  const info = list.map((id) => { const x = G.nodes.get(id); return { day: x.birthDay, year: ageYearOf(x) }; });
  const older = Array.from({ length: n }, () => new Uint8Array(n));
  const full = (i, j) => info[i].day != null && info[j].day != null;
  for (let i = 0; i < n; i++) {
    for (let j = i + 1; j < n; j++) {
      if (full(i, j)) {
        if (info[i].day < info[j].day) older[i][j] = 1; else if (info[i].day > info[j].day) older[j][i] = 1;
      } else if (info[i].year != null && info[j].year != null && info[i].year !== info[j].year) {
        if (info[i].year < info[j].year) older[i][j] = 1; else older[j][i] = 1;
      }
    }
  }
  for (let i = 0; i < n; i++) {
    const x = G.nodes.get(list[i]);
    for (const o of x.older) { const j = idx.get(o); if (j !== undefined && j !== i && !full(i, j)) older[i][j] = 1; }
    for (const y of x.younger) { const j = idx.get(y); if (j !== undefined && j !== i && !full(i, j)) older[j][i] = 1; }
  }
  if (n <= AGE_CLOSURE_MAX) {
    for (let k = 0; k < n; k++) {
      for (let i = 0; i < n; i++) {
        if (!older[i][k]) continue;
        const ri = older[i];
        const rk = older[k];
        for (let j = 0; j < n; j++) if (rk[j]) ri[j] = 1;
      }
    }
  }
  return {
    /** a b'дан: 'older' | 'younger' | 'same' | null. */
    cmp(a, b) {
      const i = idx.get(a);
      const j = idx.get(b);
      if (i === undefined || j === undefined) return null;
      if (i === j) return 'same';
      if (full(i, j)) return info[i].day < info[j].day ? 'older' : info[i].day > info[j].day ? 'younger' : 'same';
      const ab = older[i][j];
      const ba = older[j][i];
      if (ab && !ba) return 'older';
      if (ba && !ab) return 'younger';
      return null;
    },
  };
}

function siblingsOf(G, x) {
  const n = G.nodes.get(x);
  if (!n) return [];
  const out = new Set();
  for (const p of [n.f, n.m]) if (p) for (const c of childrenOf(G, p)) if (c !== x) out.add(c);
  return [...out];
}

/** Ёш таққослаш: a b'дан катта — 'older', кичик — 'younger', бир кун — 'same', номаълум/зид — null. */
function compareAge(G, a, b) {
  assertGraph(G);
  const A = resolveId(G, a);
  const B = resolveId(G, b);
  if (!A || !B) return null;
  if (A === B) return 'same';
  return ageContext(G, [A, B, ...siblingsOf(G, A), ...siblingsOf(G, B)]).cmp(A, B);
}

const orderOf = (age, t, ref) => { const c = age.cmp(t, ref); return c === 'older' ? 'elder' : c === 'younger' ? 'younger' : null; };

/** Ярим ака-ука (§5.1): умумий ота (ёки она), иккаласида иккинчи ота-она маълум (placeholder эмас) ва ҳар хил. */
function halfOf(G, x, y) {
  const a = G.nodes.get(x);
  const b = G.nodes.get(y);
  const known = (id) => !!id && !G.nodes.get(id).placeholder;
  const shareF = !!a.f && a.f === b.f;
  const shareM = !!a.m && a.m === b.m;
  if (shareF && !shareM && known(a.m) && known(b.m)) return 'paternal';
  if (shareM && !shareF && known(a.f) && known(b.f)) return 'maternal';
  return null;
}

// ---------------------------------------------------------------------------------------------------------------
// Қон-қариндошлик (§5.2)
// ---------------------------------------------------------------------------------------------------------------

/**
 * Аждодлардан пастга: ҳар бола v1 учун алоҳида BFS (b ≤ 6). LCA қоидаси учун биринчи қадам (v1) сақланади —
 * аждодга root томондан келинган бола (c1) орқали пастга тушилмайди (акс ҳолда отанинг ўзи «амаки» бўлиб чиқарди).
 */
function downFrom(G, A) {
  const out = [];
  for (const v1 of childrenOf(G, A)) {
    const reach = new Map([[v1, 1]]);
    let level = [v1];
    for (let b = 2; b <= MAX_DOWN && level.length; b++) {
      const next = [];
      for (const id of level) {
        for (const c of childrenOf(G, id)) if (c !== A && !reach.has(c)) { reach.set(c, b); next.push(c); }
      }
      level = next;
    }
    out.push([v1, reach]);
  }
  return out;
}

function bloodCode(G, T, c, order) {
  const g = genderOf(G, T);
  const { a, b } = c;
  if (b === 0) {
    if (a === 1) return gcode(g, 'father', 'mother', 'parent');
    if (a === 2) return gcode(g, 'grandfather', 'grandmother', 'grandparent');
    if (a === 3) return gcode(g, 'great_grandfather', 'great_grandmother', 'great_grandparent');
    return 'ancestor';
  }
  if (a === 0) {
    if (b === 1) return gcode(g, 'son', 'daughter', 'child');
    if (b === 2) return gcode(g, 'grandson', 'granddaughter', 'grandchild');
    if (b === 3) return 'great_grandchild';
    if (b === 4) return 'great_great_grandchild';
    return 'descendant';
  }
  if (a === 1) {
    if (b === 1) return gcode(g, order === 'elder' ? 'elder_brother' : order === 'younger' ? 'younger_brother' : 'brother',
      order === 'elder' ? 'elder_sister' : order === 'younger' ? 'younger_sister' : 'sister', 'sibling');
    if (b === 2) return gcode(g, 'nephew', 'niece', 'sibling_child');
    if (b === 3) return 'grand_nephew';
    return 'blood_relative';
  }
  if (a === 2) {
    const pat = c.line !== LINE_M;
    if (b === 1) return gcode(g, pat ? 'paternal_uncle' : 'maternal_uncle', pat ? 'paternal_aunt' : 'maternal_aunt', 'parent_sibling');
    if (b === 2) {
      return gcode(genderOf(G, c.via), pat ? 'paternal_uncle_child' : 'maternal_uncle_child',
        pat ? 'paternal_aunt_child' : 'maternal_aunt_child', 'parent_sibling_child');
    }
    return 'blood_relative';
  }
  if (a === 3 && b === 1) return 'grandparent_sibling';
  return 'blood_relative';
}

const lineRank = (line) => (line === LINE_M ? 1 : 0);
/** Қон номзодлари тартиби (§5.2): энг кичик (a+b, a), тенг бўлса F < M; кейин код ва via (детерминизм). */
function cmpBlood(x, y) {
  return (x.a + x.b) - (y.a + y.b) || x.a - y.a || lineRank(x.line) - lineRank(y.line) ||
    cmpStr(x.code, y.code) || cmpStr(x.via || '', y.via || '');
}

/**
 * root'дан қон-қариндошлар: юқорига даражалар бўйича (a ≤ 6) ҳар аждодга келишлар {a, чизиқ маскаси, c1}, кейин
 * ҳар аждоддан (ва root'дан, a=0) пастга. Натижа: kin — T → кодланган номзодлар (cmpBlood тартибида),
 * ancestors — аждодлар тўплами, desc — авлодлар (a=0 номзоди борлар), age — ака-ука тўплами ёш контексти.
 */
function bloodKin(G, root) {
  const arrivals = new Map();
  let level = new Map([[root, 0]]);
  for (let a = 1; a <= MAX_UP && level.size; a++) {
    const next = new Map();
    for (const [id, mask] of level) {
      const n = G.nodes.get(id);
      const ups = [];
      if (n.f) ups.push([n.f, a === 1 ? LINE_F : mask]);
      if (n.m) ups.push([n.m, a === 1 ? LINE_M : mask]);
      for (const [p, mk] of ups) {
        if (p === root) continue; // цикл: root ўзининг аждоди эмас
        let arr = arrivals.get(p);
        if (!arr) arrivals.set(p, arr = new Map());
        const key = `${a}|${id}`;
        const prev = arr.get(key);
        if (prev) prev.mask |= mk; else arr.set(key, { a, mask: mk, c1: id });
        next.set(p, (next.get(p) || 0) | mk);
      }
    }
    level = next;
  }

  const raw = new Map();
  const add = (T, c) => { if (T === root) return; let l = raw.get(T); if (!l) raw.set(T, l = []); l.push(c); };
  const linesOf = (mask) => [LINE_F, LINE_M].filter((l) => mask & l);
  for (const [A, arr] of arrivals) {
    for (const ar of arr.values()) for (const line of linesOf(ar.mask)) add(A, { a: ar.a, b: 0, line, via: null });
  }
  for (const [v1, reach] of downFrom(G, root)) for (const [T, b] of reach) add(T, { a: 0, b, line: 0, via: v1 });
  for (const [A, arr] of arrivals) {
    const downs = downFrom(G, A);
    for (const ar of arr.values()) {
      const lines = linesOf(ar.mask);
      for (const [v1, reach] of downs) {
        if (v1 === ar.c1) continue; // LCA: йўллар A'да ажралиши шарт
        for (const [T, b] of reach) for (const line of lines) add(T, { a: ar.a, b, line, via: b <= 2 ? v1 : null });
      }
    }
  }

  const sibSet = [root];
  for (const [T, list] of raw) if (list.some((c) => c.a === 1 && c.b === 1)) sibSet.push(T);
  const age = ageContext(G, sibSet);
  const kin = new Map();
  const desc = new Set();
  for (const [T, list] of raw) {
    const order = list.some((c) => c.a === 1 && c.b === 1) ? orderOf(age, T, root) : null;
    const seen = new Set();
    const coded = [];
    for (const c of list) {
      const key = `${c.a}|${c.b}|${c.line}|${c.b === 2 && c.a === 2 ? c.via : ''}`;
      if (seen.has(key)) continue;
      seen.add(key);
      coded.push({ ...c, code: bloodCode(G, T, c, c.a === 1 && c.b === 1 ? order : null), order: c.a === 1 && c.b === 1 ? order : null });
      if (c.a === 0) desc.add(T);
    }
    coded.sort(cmpBlood);
    kin.set(T, coded);
  }
  return { kin, ancestors: new Set(arrivals.keys()), desc, age, root };
}

// ---------------------------------------------------------------------------------------------------------------
// Қариндошлик (§5.3–5.6)
// ---------------------------------------------------------------------------------------------------------------

/** Қон номзоди томони: жадвалда 'line' бўлса — a ≤ 1 close, акс ҳолда биринчи қадам чизиғи (§5.6). */
function bloodSide(table, code, c) {
  const side = table.codes[code].side;
  if (side !== 'line') return side;
  if (c.a <= 1) return 'close';
  return c.line === LINE_M ? 'mother' : 'father';
}
function groupOf(table, code, side) {
  const def = table.codes[code];
  if (def.side === 'line' && side === 'close' && def.closeGroup) return def.closeGroup;
  return def.group;
}
/** Номзодлар тартиби (§5.4): даража, томон (close<father<mother<spouse<other), йўл узунлиги, код. */
function cmpCand(x, y) {
  return x.degree - y.degree || SIDE_RANK[x.side] - SIDE_RANK[y.side] || x.pathLen - y.pathLen || cmpStr(x.code, y.code) ||
    cmpStr(x.pairId || '', y.pairId || '');
}

/** S·B коди: турмуш ўртоғи SP'нинг қон-қариндоши T (энг яхши номзоди c). */
function spouseBloodCode(G, T, c, spk, SP) {
  const g = genderOf(G, T);
  const { a, b } = c;
  if (a === 1 && b === 0) return gcode(g, 'father_in_law', 'mother_in_law', 'parent_in_law');
  if (a === 1 && b === 1) {
    const o = orderOf(spk.age, T, SP);
    return gcode(g, o === 'elder' ? 'spouse_elder_brother' : o === 'younger' ? 'spouse_younger_brother' : 'spouse_brother',
      o === 'elder' ? 'spouse_elder_sister' : o === 'younger' ? 'spouse_younger_sister' : 'spouse_sister', 'spouse_sibling');
  }
  if (a === 1 && b === 2) return 'spouse_sibling_child';
  if (a === 0 && b === 1) return gcode(g, 'stepson', 'stepdaughter', 'stepchild');
  if (a === 2 && b === 0) return 'spouse_grandparent';
  return 'spouse_relative';
}

/**
 * B·S коди: ego'нинг қон-қариндоши R (энг яхши номзоди rc) нинг турмуш ўртоғи T. Келин/куёв, янга/почча — R
 * жинсидан (brother_wife = аканинг/уканинг хотини), R жинси номаълум бўлса T жинсидан, иккаласи ҳам — нейтрал.
 * Ака-уканинг хотини R'нинг ego'га нисбатан ёшидан (эга 2026-12-24 «Келинни ҳам қўш»): R ego'дан кичик (rc.order
 * 'younger') — younger_brother_wife («Келин»); катта ёки ёши номаълум — brother_wife («Янга», эски код ўзгармайди).
 */
function bloodSpouseCode(G, ego, R, T, rc) {
  const gR = genderOf(G, R);
  const gT = genderOf(G, T);
  const inLaw = (wifeCode, husbandCode, neutral) => {
    if (gR === 'male') return wifeCode;
    if (gR === 'female') return husbandCode;
    if (gT === 'female') return wifeCode;
    if (gT === 'male') return husbandCode;
    return neutral;
  };
  const { a, b } = rc;
  if (a === 0 && b === 1) return inLaw('daughter_in_law', 'son_in_law', 'child_spouse');
  if (a === 0 && b === 2) return 'grandchild_spouse';
  if (a === 1 && b === 1) return inLaw(rc.order === 'younger' ? 'younger_brother_wife' : 'brother_wife', 'sister_husband', 'sibling_spouse');
  if (a === 1 && b === 2) return 'nephew_spouse';
  if (a === 1 && b === 0) {
    // Ўгай ота/она (ego'нинг бошқа ота-онаси — аждод — олдинроқ ўтказиб юборилган). Нейтрал код йўқ: охирги чора — слот.
    return inLaw('stepmother', 'stepfather', null) || (G.nodes.get(ego).f === R ? 'stepmother' : 'stepfather');
  }
  if (a === 2 && b === 1) return 'parent_sibling_spouse';
  if (a === 2 && b === 2) return 'cousin_spouse';
  if (a === 2 && b === 0) return 'grandparent_spouse';
  return 'relative_spouse';
}

function reachableFrom(G, start) {
  const seen = new Set([start]);
  const queue = [start];
  const visit = (x) => { if (x && !seen.has(x)) { seen.add(x); queue.push(x); } };
  for (let i = 0; i < queue.length; i++) {
    const id = queue[i];
    const n = G.nodes.get(id);
    visit(n.f);
    visit(n.m);
    for (const c of childrenOf(G, id)) visit(c);
    for (const sp of spousesOf(G, id)) visit(sp.id);
  }
  return seen;
}

function ageSortKey(G, id) {
  const n = G.nodes.get(id);
  const y = ageYearOf(n);
  return [y == null ? Infinity : y, n.birthDay == null ? Infinity : n.birthDay];
}
function sortRows(G, rows) {
  const table = G.table;
  const rank = (r) => [SIDE_RANK[r.side], table.groups[r.side].indexOf(r.group)];
  const keyed = [...rows.values()].map((r) => ({ r, k: rank(r), a: ageSortKey(G, r.id) }));
  keyed.sort((x, y) => x.k[0] - y.k[0] || x.k[1] - y.k[1] || x.a[0] - y.a[0] || x.a[1] - y.a[1] || cmpStr(x.r.id, y.r.id));
  return new Map(keyed.map(({ r }) => [r.id, r]));
}
const plainRow = (table, id, code) => ({ id, code, side: table.codes[code].side, group: table.codes[code].group, degree: table.codes[code].degree });

/**
 * ego нигоҳидан компонентнинг ҲАР аъзоси бир марта (§5.4): қон номзоди бўлса — асосий у (bloodFirst; байроқ ўчирилса
 * — энг кичиги), йўқ бўлса — никоҳ номзодларидан энг кичиги; degree — ҳамма номзодлар орасида энг кичик; alt — бошқа
 * кодлар (≤ 2). Номзоди йўқлар: қирралар орқали етса relative, етмаса unlinked. ego топилмаса — ҳамма unlinked.
 */
function kinshipFrom(G, egoId) {
  assertGraph(G);
  const table = G.table;
  const opt = table.options;
  const ego = resolveId(G, egoId);
  const rows = new Map();
  if (!ego) {
    for (const id of G.nodes.keys()) rows.set(id, plainRow(table, id, 'unlinked'));
    return sortRows(G, rows);
  }
  const deg = (code) => table.codes[code].degree;
  const blood = bloodKin(G, ego);
  const marr = new Map();
  const pushM = (T, c) => { if (T === ego) return; let l = marr.get(T); if (!l) marr.set(T, l = []); l.push(c); };
  const bloodBestSide = (R) => { const c = blood.kin.get(R)[0]; return bloodSide(table, c.code, c); };
  /** pairId'ли код номзоди: жадвалда side 'partner' — шерикнинг (ҳозирча тахминий) томони, акс ҳолда жадвалдагиси. */
  const pairCand = (kind, code, partner, partnerSide, pathLen) => ({
    kind, code, degree: deg(code), side: table.codes[code].side === 'partner' ? partnerSide : table.codes[code].side, pathLen, pairId: partner,
  });

  // S: ego'нинг турмуш ўртоқлари — ҳозирги/марҳум (1), собиқ (4, Q3).
  for (const sp of spousesOf(G, ego)) {
    const g = genderOf(G, sp.id);
    const code = sp.kind === 'divorced' ? gcode(g, 'ex_husband', 'ex_wife', 'ex_spouse') : gcode(g, 'husband', 'wife', 'spouse');
    pushM(sp.id, { kind: 'S', code, degree: deg(code), side: table.codes[code].side, pathLen: 1 });
  }

  const egoSpouses = kinSpouseIds(G, ego);
  const spKin = new Map(egoSpouses.map((SP) => [SP, bloodKin(G, SP)]));
  // S·B: турмуш ўртоғи SP'нинг қон-қариндошлари (умумий фарзандлар чизиғи — қон номзоди бор, ўтказилади).
  for (const SP of egoSpouses) {
    const spk = spKin.get(SP);
    for (const [T, list] of spk.kin) {
      if (T === ego || T === SP) continue;
      const c = list[0];
      if (c.a === 0 && blood.desc.has(T)) continue;
      const code = spouseBloodCode(G, T, c, spk, SP);
      const cand = { kind: 'SB', code, degree: deg(code), side: table.codes[code].side, pathLen: 1 + c.a + c.b };
      if (c.a === 1 && c.b === 1) {
        const half = halfOf(G, SP, T);
        const order = orderOf(spk.age, T, SP);
        if (half) cand.half = half;
        if (order) cand.order = order;
      }
      pushM(T, cand);
    }
  }
  // B·S: ego қон-қариндоши R'нинг турмуш ўртоғи (ego аждодлари — ўз қон номзоди бор, ўтказилади).
  for (const [R, list] of blood.kin) {
    const rc = list[0];
    for (const T of kinSpouseIds(G, R)) {
      if (T === ego || blood.ancestors.has(T)) continue;
      const code = bloodSpouseCode(G, ego, R, T, rc);
      const pathLen = rc.a + rc.b + 1;
      pushM(T, PAIR_CODES.has(code) ? pairCand('BS', code, R, bloodBestSide(R), pathLen)
        : { kind: 'BS', code, degree: deg(code), side: table.codes[code].side, pathLen });
    }
  }
  // S·B·S: SP'нинг ака-ука/опа-сингилининг турмуш ўртоғи — бажа/овсин.
  for (const SP of egoSpouses) {
    for (const [Z, list] of spKin.get(SP).kin) {
      if (Z === ego || !(list[0].a === 1 && list[0].b === 1)) continue;
      for (const T of kinSpouseIds(G, Z)) {
        if (T === ego || T === SP) continue;
        pushM(T, pairCand('SBS', 'spouse_sibling_spouse', Z, 'spouse', 4));
      }
    }
  }
  // Қуда: ego фарзанди C'нинг турмуш ўртоғи CS'нинг ота-онаси.
  for (const [C, list] of blood.kin) {
    if (!(list[0].a === 0 && list[0].b === 1)) continue;
    for (const CS of kinSpouseIds(G, C)) {
      const n = G.nodes.get(CS);
      for (const P of [n.f, n.m]) {
        if (!P || P === ego) continue;
        pushM(P, { kind: 'KUDA', code: 'co_parent_in_law', degree: deg('co_parent_in_law'), side: table.codes.co_parent_in_law.side, pathLen: 3 });
      }
    }
  }

  let reach = null;
  for (const id of G.nodes.keys()) {
    if (id === ego) { rows.set(id, { id, code: 'self', side: 'close', group: 'self', degree: 0 }); continue; }
    const bl = blood.kin.get(id) || EMPTY;
    const ml = marr.get(id) || EMPTY;
    if (!bl.length && !ml.length) {
      if (!reach) reach = reachableFrom(G, ego);
      rows.set(id, plainRow(table, id, reach.has(id) ? 'relative' : 'unlinked'));
      continue;
    }
    const bc = bl.map((c) => ({ kind: 'blood', code: c.code, degree: deg(c.code), side: bloodSide(table, c.code, c), pathLen: c.a + c.b, src: c }));
    const all = bc.concat(ml);
    const primary = opt.bloodFirst && bc.length ? bc[0] : all.slice().sort(cmpCand)[0];
    const row = { id, code: primary.code, side: primary.side, group: groupOf(table, primary.code, primary.side), degree: Math.min(...all.map((c) => c.degree)) };
    const bestByCode = new Map();
    for (const c of all) {
      if (c.code === primary.code) continue;
      const cur = bestByCode.get(c.code);
      if (!cur || cmpCand(c, cur) < 0) bestByCode.set(c.code, c);
    }
    const alt = [...bestByCode.values()].sort(cmpCand).slice(0, ALT_MAX).map((c) => c.code);
    if (alt.length) row.alt = alt;
    if (primary.kind === 'blood') {
      const s = primary.src;
      if (s.a === 1 && s.b === 1) {
        const half = halfOf(G, ego, id);
        if (half) row.half = half;
        if (s.order) row.order = s.order;
      }
      // Иккала чизиқ (§5.6): энг яхши (a+b, a) даражасида ота ВА она орқали номзод бор (фақат жадвал 'father' қилган
      // она чизиғи — alsoMother эмас).
      const tied = bc.filter((c) => c.src.a + c.src.b === s.a + s.b && c.src.a === s.a);
      if (row.side === 'father' && tied.some((c) => c.src.line === LINE_F) && tied.some((c) => c.src.line === LINE_M)) row.alsoMother = true;
    } else {
      if (primary.half) row.half = primary.half;
      if (primary.order) row.order = primary.order;
      if (primary.pairId) row.pairId = primary.pairId;
    }
    rows.set(id, row);
  }

  // pairId қатори (жадвалда side 'partner') шеригининг томони ва гуруҳида (§5.6); занжир бўлса — шерик аввал.
  const done = new Set();
  const follows = (row) => !!row.pairId && table.codes[row.code].side === 'partner';
  const settle = (row, path) => {
    if (!follows(row) || done.has(row.id)) return;
    const p = rows.get(row.pairId);
    if (p && follows(p) && !path.has(p.id)) { path.add(row.id); settle(p, path); }
    if (p && (!follows(p) || done.has(p.id))) {
      row.side = p.side;
      row.group = p.group;
      if (p.alsoMother) row.alsoMother = true; else delete row.alsoMother;
    } else {
      row.side = 'other';
      row.group = 'other';
      delete row.alsoMother;
    }
    done.add(row.id);
  };
  for (const row of rows.values()) settle(row, new Set());
  return sortRows(G, rows);
}

// ---------------------------------------------------------------------------------------------------------------
// Авлодлар (§5.7)
// ---------------------------------------------------------------------------------------------------------------

/**
 * Танланган аждоддан авлодлар: root gen 0, пастга ҳар қадам +1; ҳар авлоднинг ҳозирги/марҳум/собиқ турмуш
 * ўртоқлари (pairIds) ва фарзандининг иккинчи ота-онаси (никоҳ ёзилмаган бўлса ҳам — «фарзандлар ота-она жуфти
 * остида», PROPOSED) жуфти авлодида isDescendant:false; вафот этганлар ва placeholder'лар қолади; тартиб: gen → ёш
 * → id. Авлод рақами ФАҚАТ шу жавобда (K2).
 */
function generationsFrom(G, rootId) {
  assertGraph(G);
  const root = resolveId(G, rootId);
  if (!root) return [];
  const gen = new Map([[root, 0]]);
  const desc = new Set([root]);
  let level = [root];
  for (let g = 1; level.length && g <= GENERATIONS_DEPTH_MAX; g++) {
    const next = [];
    for (const id of level) for (const c of childrenOf(G, id)) if (!gen.has(c)) { gen.set(c, g); desc.add(c); next.push(c); }
    level = next.sort(cmpStr);
  }
  const descOrdered = [...desc].sort((x, y) => gen.get(x) - gen.get(y) || cmpStr(x, y));
  for (const id of descOrdered) for (const sp of spousesOf(G, id)) if (!gen.has(sp.id)) gen.set(sp.id, gen.get(id));
  for (const id of descOrdered) {
    if (id === root) continue;
    const n = G.nodes.get(id);
    for (const p of [n.f, n.m]) if (p && !gen.has(p)) gen.set(p, gen.get(id) - 1);
  }
  const rows = [...gen.keys()].map((id) => {
    const n = G.nodes.get(id);
    const parentIds = [...new Set([n.f, n.m].filter((p) => p && gen.has(p)))];
    const pairIds = spousesOf(G, id).map((sp) => sp.id).filter((x) => gen.has(x));
    return { id, gen: gen.get(id), parentIds, pairIds, isDescendant: desc.has(id) };
  });
  const keys = new Map(rows.map((r) => [r.id, ageSortKey(G, r.id)]));
  rows.sort((x, y) => x.gen - y.gen || keys.get(x.id)[0] - keys.get(y.id)[0] || keys.get(x.id)[1] - keys.get(y.id)[1] || cmpStr(x.id, y.id));
  return rows;
}

// ---------------------------------------------------------------------------------------------------------------
// Кейинги босқич ёрдамчилари (§5.8)
// ---------------------------------------------------------------------------------------------------------------

const cmpRecipient = (x, y) => x.degree - y.degree || SIDE_RANK[x.side] - SIDE_RANK[y.side] || cmpStr(x.nodeId, y.nodeId);

/**
 * Йўналиш бўйича хабар олувчилар (K9): side ∈ sides (alsoMother қатор «Она томон»га ҳам), ихтиёрий groups; тирик,
 * placeholder эмас, аккаунтли, ego ва ego'нинг аккаунти эмас; claimedBy бўйича такрорсиз (энг кичик даража).
 * Натижа фақат серверда (uid = claimedBy) — клиентга қайтарилмайди.
 */
function recipientsByDirection(G, egoId, sides, opts) {
  assertGraph(G);
  const ego = resolveId(G, egoId);
  if (!ego || !Array.isArray(sides) || !sides.length) return [];
  const o = opts || {};
  const rows = o.rows instanceof Map ? o.rows : kinshipFrom(G, ego);
  const want = new Set(sides);
  const groups = Array.isArray(o.groups) ? new Set(o.groups) : null;
  const egoUid = G.nodes.get(ego).claimedBy;
  const best = new Map();
  for (const r of rows.values()) {
    if (r.id === ego) continue;
    if (!want.has(r.side) && !(r.alsoMother && want.has('mother'))) continue;
    if (groups && !groups.has(r.group)) continue;
    const n = G.nodes.get(r.id);
    if (!n || n.deceased || n.placeholder || !n.claimedBy || n.claimedBy === egoUid) continue;
    const rec = { uid: n.claimedBy, nodeId: r.id, code: r.code, side: r.side, group: r.group, degree: r.degree };
    const cur = best.get(rec.uid);
    if (!cur || cmpRecipient(rec, cur) < 0) best.set(rec.uid, rec);
  }
  return [...best.values()].sort(cmpRecipient);
}

/**
 * personId туғилган кунини кимлар эслайди: даража ≤ maxDegree, аккаунтли тириклар, такрорсиз (даражалар
 * симметрик — §6). Вафот этган ёки placeholder одамнинг туғилган куни — ҳеч кимга.
 */
function birthdayAudience(G, personId, maxDegree) {
  assertGraph(G);
  if (!Number.isInteger(maxDegree) || maxDegree < 1) return [];
  const p = resolveId(G, personId);
  if (!p) return [];
  const pn = G.nodes.get(p);
  if (pn.deceased || pn.placeholder) return [];
  const cmp = (x, y) => x.degree - y.degree || cmpStr(x.nodeId, y.nodeId);
  const best = new Map();
  for (const r of kinshipFrom(G, p).values()) {
    if (r.id === p || r.degree > maxDegree) continue;
    const n = G.nodes.get(r.id);
    if (n.deceased || n.placeholder || !n.claimedBy || n.claimedBy === pn.claimedBy) continue;
    const rec = { uid: n.claimedBy, nodeId: r.id, degree: r.degree, code: r.code };
    const cur = best.get(rec.uid);
    if (!cur || cmp(rec, cur) < 0) best.set(rec.uid, rec);
  }
  return [...best.values()].sort(cmp);
}

/**
 * Бонус учун тўғридан-тўғри муносабат (§5.8, §10.4): фақат I ва X тугунлари бўйича, X — I'нинг кими: X=I.f → father;
 * X=I.m → mother; I ∈ {X.f, X.m} → son/daughter (X жинси); ҳозирги турмуш → spouse; умумий ота ёки умумий она →
 * brother/sister (X жинси; ярим ака-ука ҳам); жинс номаълум ёки бошқа → null. Жинс — фақат сақланган майдон
 * (пулга оид — тахмин йўқ). small: тугунлар рўйхати (боғланиш id'лари redirect'дан ҳал қилинган ёки redirectMap
 * берилган; рўйхатда йўқ ота-она id'си ҳам солиштирилади) ёки buildGraph натижаси.
 */
/**
 * Собиқ турмуш ўртоғи томони (S5 §6, C17; эга 2026-12-24 §17а-3 «розиман»): ego'нинг ажрашган шериклари, уларнинг
 * қон-қариндошлари ва ҳозирги шериклари — ego'нинг ўз қон-қариндоши (масалан умумий фарзанд) ёки ҳозирги/марҳум турмуш
 * ўртоғи томони бўлмаса. Оилавий хабар «Кимларга?» сукутда буларни чиқаради (муаллиф қўлда қўша олади). → Set<id>.
 * `exSpouseKinAsSpouseSide` байроғига боғлиқ ЭМАС (эга қарори ёзилган қоида).
 */
function exSpouseSideIds(G, egoId) {
  assertGraph(G);
  const out = new Set();
  const ego = resolveId(G, egoId);
  if (!ego) return out;
  const exes = spousesOf(G, ego).filter((sp) => sp.kind === 'divorced').map((sp) => sp.id);
  if (!exes.length) return out;
  const keep = new Set([ego, ...bloodKin(G, ego).kin.keys()]);
  for (const SP of kinSpouseIds(G, ego)) {
    if (exes.includes(SP)) continue;
    keep.add(SP);
    for (const id of bloodKin(G, SP).kin.keys()) keep.add(id);
  }
  for (const X of exes) {
    const add = (id) => { if (id && !keep.has(id)) out.add(id); };
    add(X);
    for (const id of bloodKin(G, X).kin.keys()) add(id);
    for (const sp of spousesOf(G, X)) add(sp.id);
  }
  return out;
}

function directRelation(small, fromId, toId, redirectMap) {
  const r = resolvePair(small, fromId, toId, redirectMap);
  return r ? directOf(r) : null;
}

/** directRelation/bonusRelation учун умумий ечим: { nodes, I, X, isPair } ёки null. */
function resolvePair(small, fromId, toId, redirectMap) {
  let nodes;
  let isPair;
  let I;
  let X;
  if (small && small[GRAPH] === true) {
    nodes = small.nodes;
    I = small.resolve(idOf(fromId));
    X = small.resolve(idOf(toId));
    isPair = (a, b) => small.current.get(a.id) === b.id;
  } else {
    const rmap = mapOf(redirectMap);
    const fin = (id) => (id ? chainEnd(rmap, id) : null);
    const raws = new Map();
    for (const r of iterableOf(small)) {
      const n = normalizeNode(r);
      if (n && !raws.has(n.id)) raws.set(n.id, n);
    }
    // Тугун id'си ўзгармайди (эскирган нусха бўлса ҳам — кириш тартибига боғлиқ эмас); ишора: занжир охири, у йўқ
    // бўлса — асл id (рўйхатда йўқ ота-она id'си ҳам солиштирилади).
    const look = (id) => { const f = fin(id); return raws.has(f) ? f : (raws.has(id) ? id : f); };
    nodes = new Map();
    for (const [id, n] of raws) {
      const ref = (v) => { const r = v ? look(v) : null; return r && r !== id ? r : null; };
      nodes.set(id, { ...n, f: ref(n.f), m: ref(n.m), s: ref(n.s) });
    }
    I = idOf(fromId) ? look(idOf(fromId)) : null;
    X = idOf(toId) ? look(idOf(toId)) : null;
    isPair = (a, b) => (a.s === b.id && (!b.s || b.s === a.id)) || (b.s === a.id && (!a.s || a.s === b.id));
  }
  if (!I || !X || I === X) return null;
  if (!nodes.get(I) || !nodes.get(X)) return null;
  return { nodes, I, X, isPair };
}

function directOf({ nodes, I, X, isPair }) {
  const i = nodes.get(I);
  const x = nodes.get(X);
  if (i.f === X) return 'father';
  if (i.m === X) return 'mother';
  if (x.f === I || x.m === I) return gcode(x.gender, 'son', 'daughter', null);
  if (isPair(i, x)) return 'spouse';
  if ((i.f && i.f === x.f) || (i.m && i.m === x.m)) return gcode(x.gender, 'brother', 'sister', null);
  return null;
}

/**
 * «AVA оилавий бонус» муносабати (эга 2026-12-24 D2: бобо, буви, набира қўшилади): аввал [directRelation]; бўлмаса —
 * X = I ота-онасининг отаси/онаси → grandfather/grandmother; I = X ота-онасининг отаси/онаси → grandson/granddaughter
 * (X жинси бўйича; номаълум — null, пулга оид — тахмин йўқ). [small]да I.f, I.m, X.f, X.m тугунлари бўлиши керак.
 */
function bonusRelation(small, fromId, toId, redirectMap) {
  const r = resolvePair(small, fromId, toId, redirectMap);
  if (!r) return null;
  const d = directOf(r);
  if (d) return d;
  const { nodes, I, X } = r;
  const i = nodes.get(I);
  const x = nodes.get(X);
  const grandOf = (n) => [n.f, n.m].filter(Boolean).map((id) => nodes.get(id)).filter(Boolean).flatMap((p) => [p.f, p.m]).filter(Boolean);
  if (grandOf(i).includes(X)) return gcode(x.gender, 'grandfather', 'grandmother', null);
  if (grandOf(x).includes(I)) return gcode(x.gender, 'grandson', 'granddaughter', null);
  return null;
}

module.exports = {
  ENGINE_V,
  MAX_UP,
  MAX_DOWN,
  AGE_CLOSURE_MAX,
  ALT_MAX,
  ENGINE_CODES,
  validateTable,
  buildGraph,
  resolveId,
  kinshipFrom,
  generationsFrom,
  recipientsByDirection,
  birthdayAudience,
  exSpouseSideIds,
  directRelation,
  bonusRelation,
  compareAge,
};
