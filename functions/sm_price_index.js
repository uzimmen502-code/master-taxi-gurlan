'use strict';
/**
 * «Нарх воситалари» 1-босқич (эга 2026-12-13): кунлик «энг арзон нарх» индекси — гуруҳ × нав × вилоят × бирлик.
 *
 * Эга қарорлари (docs/proposals/2026-12-12-ava-ai-bubble-va-sm-tezlik.md, «Эга қарорлари — 2026-12-13»):
 *  - вилоятлар бўйича ЭНГ АРЗОН нарх (ўртача эмас) — CONFIRMED;
 *  - ҳар рақам ёнида таклифлар сони; кам бўлса «маълумот кам» — CONFIRMED (чегара `lowDataBelow` — PROPOSED);
 *  - гуруҳ × вилоят медианасидан 50 %дан ортиқ арзон таклиф индексга КИРМАЙДИ ва модерацияга тушади — CONFIRMED;
 *    чегара кодда эмас, созламада (`settings/sm_price_index.outlierPct`, йўқ бўлса 50) — PROPOSED.
 *
 * Манба (CONFIRMED, коддан): `platform_products`, `smGroupId > ''` (илова каталоги сўрови билан бир хил). Сотувдаги
 * таклиф — supermarket.offerSellable (active, нарх > 0, қолдиқ > 0) ва намуна эмас (`smSample`). Нарх — ХАРИДОР нархи
 * (supermarket.buyerPriceOf: smBuyerPrice → price; «AVA ҳақи билан»). Вилоят — таклифнинг `smRegionId` (харидорга фақат
 * ўз вилоятидагилари кўринади, supermarket.js OFFER_REGION_MISMATCH); вилояти йўқ таклиф индексга КИРМАЙДИ (санаб,
 * логга ёзилади — қаерга тегишлилигини тахмин қилмаймиз, 1-банд).
 *
 * Солиштириш асоси (`u`): қадоқ (unit 'pack' + packQty > 0 + packUnit kg|l|piece) — 1 packUnit нархи, иловадаги
 * `SmOffer.unitPriceOfPack` билан БИР ХИЛ формула: round_half_up(price × 1000 / packQtyMilli). Бошқалар — ўз бирлиги
 * (unit йўқ — гуруҳ бирлиги, holiday.js каби). Ўлчамсиз қадоқ ва номаълум бирлик солиштирилмайди. Ҳар хил бирлик
 * бир-бирига солиштирилмайди (кг нархи дона нархи билан аралашмайди).
 *
 * Шубҳали арзон (outlier): гуруҳ × вилоят × бирлик ичидаги БАРЧА навлар медианаси M; нарх p < M × (100 − pct) / 100
 * бўлса (айнан чегарада — шубҳали ЭМАС, «50 %дан ортиқ» талқини) — индексга кирмайди ва `sm_price_flags`'га ёзилади.
 * Бутун арифметика: p × 200 < M2 × (100 − pct), бу ерда M2 = 2 × медиана (жуфт сонда икки ўртанинг йиғиндиси).
 *
 * Ёзади (ҳар кеча; детерминистик — бир кунда қайта ишга тушса ўша натижа, 21-банд):
 *   sm_price_index/{regionId}            — вилоят: бугунги қаторлар [{g, v, u, p, n, id, p1?, p7?}]
 *                                          (v '' — гуруҳнинг барча навлари; p1 — кечаги, p7 — 7 кун олдинги энг арзон).
 *   sm_price_index/{regionId}/days/{day} — кунлик нусха [{g, v, u, p, n}] — тарих (historyDays кун сақланади).
 *   sm_price_index_groups/{groupId}      — гуруҳ: вилоятлар бўйича қаторлар [{r, v, u, p, n, id}] — «қаерда арзон» учун
 *                                          битта ўқиш.
 *   sm_price_flags/{productId}           — шубҳали арзон таклиф (фақат админ ўқийди). Таклиф ҳужжатига ТЕГИЛМАЙДИ:
 *                                          platform_products'га ёзиш каталог белгисини оширади (sm_catalog_version) ва
 *                                          барча илова каталогни қайта ўқийди; таклифни сотувдан олиш — эга қарори (UNKNOWN).
 * Rules: индекс — тизимга кирган фойдаланувчи ўқийди; flags — фақат админ; ёзиш — фақат сервер (Admin SDK).
 * Сотувчи телефони/манзили ЙЎҚ (40-банд): фақат гуруҳ, нав, нарх, сон ва таклиф id.
 */

const sm = require('./supermarket');

const MODULE = 'sm_price_index';
const PRODUCTS = 'platform_products';
const INDEX = 'sm_price_index';
const DAYS = 'days';
const GROUPS = 'sm_price_index_groups';
const FLAGS = 'sm_price_flags';
const CONFIG_DOC = Object.freeze(['settings', 'sm_price_index']);
const TAXONOMY_DOC = Object.freeze(['taxonomy', 'supermarket']);
const SCHEMA = 1;
/** Кунлик жадвал (Тошкент): 02:50 — бошқа тунги ишлар (00:10, 03:30, 04:20, 04:40) билан устма-уст тушмайди. PROPOSED. */
const SCHEDULE = '50 2 * * *';
const DAY_MS = 86400000;
/** Битта ҳужжатдаги қаторлар чегараси (1 MiB дан узоқ; каталог ≤ 2000 таклиф). Ошса — тартиб бўйича кесилади + лог. */
const MAX_ROWS = 6000;
const WRITE_CHUNK = 400;

const DEFAULTS = Object.freeze({ enabled: true, outlierPct: 50, lowDataBelow: 2, historyDays: 30 });
const PACK_UNITS = Object.freeze(['kg', 'l', 'piece']);
const ID_RE = /^[A-Za-z0-9_-]{1,64}$/;
/** Таклифдан фақат шу майдонлар ўқилади (`select`) — тармоқ ва хотира тежами. */
const PRODUCT_FIELDS = Object.freeze(['smGroupId', 'smVariety', 'price', 'smBuyerPrice', 'unit', 'packQty', 'packUnit', 'smStatus',
  'stock', 'smSample', 'smRegionId', 'smDeleted']);

const isPlainObject = (v) => v !== null && typeof v === 'object' && !Array.isArray(v);
const intIn = (v, lo, hi) => Number.isInteger(v) && v >= lo && v <= hi;

/** Созлама (соф): нотўғри/йўқ қиймат — DEFAULTS (сабаблари `problems` да, логга). */
function configOf(raw) {
  const d = isPlainObject(raw) ? raw : {};
  const problems = [];
  const pick = (key, ok) => {
    if (d[key] === undefined) return DEFAULTS[key];
    if (ok(d[key])) return d[key];
    problems.push(key);
    return DEFAULTS[key];
  };
  return {
    enabled: pick('enabled', (v) => typeof v === 'boolean'),
    outlierPct: pick('outlierPct', (v) => intIn(v, 1, 90)),
    lowDataBelow: pick('lowDataBelow', (v) => intIn(v, 1, 20)),
    historyDays: pick('historyDays', (v) => intIn(v, 8, 90)),
    problems,
  };
}

/** Тошкент санаси (YYYY-MM-DD). */
function dayKeyOf(nowMs) {
  return sm.tashkentParts(nowMs).dateKey;
}

/** YYYY-MM-DD ± n кун (календар, UTC асосида — вақт минтақасига боғлиқ эмас). */
function addDays(dayKey, n) {
  const [y, m, d] = dayKey.split('-').map(Number);
  const t = new Date(Date.UTC(y, m - 1, d) + n * DAY_MS);
  const pad = (x) => String(x).padStart(2, '0');
  return `${t.getUTCFullYear()}-${pad(t.getUTCMonth() + 1)}-${pad(t.getUTCDate())}`;
}

/** Таксономия → {groupId: unit}. */
function groupUnitsOf(taxonomy) {
  const out = {};
  const cats = taxonomy && Array.isArray(taxonomy.categories) ? taxonomy.categories : [];
  for (const c of cats) {
    for (const g of (c && Array.isArray(c.groups) ? c.groups : [])) {
      if (g && typeof g.id === 'string' && g.id) out[g.id] = typeof g.unit === 'string' ? g.unit : '';
    }
  }
  return out;
}

/**
 * Солиштириш асоси ва нархи (соф). `price` — харидор нархи (бутун). Қайтаради {u, p} ёки {skip: сабаб}.
 * Қадоқ формуласи иловадаги SmOffer.unitPriceOfPack билан бир хил (паритет — sm_price_index_pure.test.js P-вектори
 * ва test/features/supermarket/sm_price_index_test.dart).
 */
function basisOf(d, groupUnit, price) {
  const raw = typeof d.unit === 'string' ? d.unit.trim() : '';
  const unit = raw || (typeof groupUnit === 'string' ? groupUnit : '');
  if (!unit) return { skip: 'NO_UNIT' };
  if (!sm.UNITS.includes(unit)) return { skip: 'UNKNOWN_UNIT' };
  if (unit !== 'pack') return { u: unit, p: price };
  // Фақат сон (сатр/boolean эмас): сервер текшируви (supermarket.js PACK_QTY_INVALID) ва илова (`packQty is num`) билан бир хил.
  const q = sm.toMilli(d.packQty);
  const pu = typeof d.packUnit === 'string' ? d.packUnit.trim() : '';
  if (q == null || q <= 0 || !PACK_UNITS.includes(pu)) return { skip: 'PACK_WITHOUT_SIZE' };
  return { u: pu, p: Math.floor((price * 1000 + Math.floor(q / 2)) / q) };
}

/** 2 × медиана (бутун; рўйхат ўсувчи тартибда, бўш эмас). */
function medianX2(sorted) {
  const n = sorted.length;
  const mid = Math.floor(n / 2);
  return n % 2 === 1 ? 2 * sorted[mid] : sorted[mid - 1] + sorted[mid];
}

/** Шубҳали арзонми: p < M × (100 − pct)/100, яъни p × 200 < M2 × (100 − pct). Айнан чегарада — йўқ. */
function isOutlier(p, mX2, pct) {
  return p * 200 < mX2 * (100 - pct);
}

/** Таклифнинг нав id'си (бўш — навсиз). */
function varietyIdOf(d) {
  const v = d && d.smVariety;
  const id = isPlainObject(v) && typeof v.id === 'string' ? v.id.trim() : '';
  return ID_RE.test(id) ? id : '';
}

const cmpStr = (a, b) => (a < b ? -1 : a > b ? 1 : 0);
/** Энг арзон танлови: нарх, тенгда таклиф id (барқарор). */
const better = (a, b) => a.p < b.p || (a.p === b.p && a.id < b.id);

/**
 * Индексни ҳисоблаш (соф). offers — [{id, data}], groupUnits — {groupId: unit}, cfg — configOf().
 * Қайтаради: { regions: {r: rows}, groups: {g: rows}, flags: [...], stats }.
 * Region rows: {g, v, u, p, n, id} (v '' — барча навлар); group rows: {r, v, u, p, n, id}. Тартиб — детерминистик.
 */
function buildIndex({ offers, groupUnits, cfg }) {
  const stats = { offers: 0, sellable: 0, noRegion: 0, notComparable: 0, outliers: 0, rows: 0, truncated: 0 };
  /** cell `${r}\u0000${g}\u0000${u}` → [{id, v, p, price}] */
  const cells = new Map();
  for (const o of offers) {
    stats.offers += 1;
    const d = o && o.data;
    const id = o && typeof o.id === 'string' ? o.id : '';
    if (!id || !isPlainObject(d) || d.smSample === true || d.smDeleted === true || !sm.offerSellable(d)) continue;
    const price = sm.buyerPriceOf(d);
    if (!Number.isInteger(price) || price <= 0) continue;
    stats.sellable += 1;
    const r = typeof d.smRegionId === 'string' ? d.smRegionId.trim() : '';
    if (!ID_RE.test(r)) { stats.noRegion += 1; continue; }
    const g = d.smGroupId;
    if (!ID_RE.test(g)) { stats.notComparable += 1; continue; }
    const b = basisOf(d, groupUnits[g], price);
    if (b.skip) { stats.notComparable += 1; continue; }
    const key = `${r}\u0000${g}\u0000${b.u}`;
    if (!cells.has(key)) cells.set(key, []);
    cells.get(key).push({ id, v: varietyIdOf(d), p: b.p, price });
  }

  const regions = {};
  const groups = {};
  const flags = [];
  const keys = [...cells.keys()].sort(cmpStr);
  for (const key of keys) {
    const [r, g, u] = key.split('\u0000');
    const list = cells.get(key);
    const mX2 = medianX2(list.map((x) => x.p).sort((a, b) => a - b));
    const kept = [];
    for (const x of list) {
      if (isOutlier(x.p, mX2, cfg.outlierPct)) {
        stats.outliers += 1;
        flags.push({ productId: x.id, groupId: g, regionId: r, unit: u, varietyId: x.v, price: x.p, offerPrice: x.price,
          medianX2: mX2, offers: list.length, outlierPct: cfg.outlierPct });
      } else {
        kept.push(x);
      }
    }
    if (!kept.length) continue;
    // v '' — барча навлар; кейин ҳар нав алоҳида (навсиз таклиф фақат умумий қаторда).
    const byV = new Map([['', kept]]);
    for (const x of kept) {
      if (!x.v) continue;
      if (!byV.has(x.v)) byV.set(x.v, []);
      byV.get(x.v).push(x);
    }
    for (const v of [...byV.keys()].sort(cmpStr)) {
      const arr = byV.get(v);
      let best = arr[0];
      for (const x of arr) if (better(x, best)) best = x;
      (regions[r] = regions[r] || []).push({ g, v, u, p: best.p, n: arr.length, id: best.id });
      (groups[g] = groups[g] || []).push({ r, v, u, p: best.p, n: arr.length, id: best.id });
    }
  }
  const order = (a, b, first) => cmpStr(a[first], b[first]) || cmpStr(a.v, b.v) || cmpStr(a.u, b.u);
  for (const r of Object.keys(regions)) {
    regions[r].sort((a, b) => order(a, b, 'g'));
    if (regions[r].length > MAX_ROWS) { stats.truncated += regions[r].length - MAX_ROWS; regions[r] = regions[r].slice(0, MAX_ROWS); }
    stats.rows += regions[r].length;
  }
  for (const g of Object.keys(groups)) {
    groups[g].sort((a, b) => order(a, b, 'r'));
    if (groups[g].length > MAX_ROWS) groups[g] = groups[g].slice(0, MAX_ROWS);
  }
  flags.sort((a, b) => cmpStr(a.productId, b.productId));
  return { regions, groups, flags, stats };
}

/** Кечаги ва 7 кун олдинги энг арзон нархни қаторларга қўшиш (соф). prevRows/prev7Rows — кунлик нусха қаторлари. */
function withHistory(rows, prevRows, prev7Rows) {
  const mapOf = (list) => {
    const m = new Map();
    for (const x of Array.isArray(list) ? list : []) {
      if (x && typeof x.g === 'string' && typeof x.u === 'string' && Number.isInteger(x.p)) m.set(`${x.g}\u0000${x.v || ''}\u0000${x.u}`, x.p);
    }
    return m;
  };
  const p1 = mapOf(prevRows);
  const p7 = mapOf(prev7Rows);
  return rows.map((x) => {
    const k = `${x.g}\u0000${x.v}\u0000${x.u}`;
    const out = { ...x };
    if (p1.has(k)) out.p1 = p1.get(k);
    if (p7.has(k)) out.p7 = p7.get(k);
    return out;
  });
}

/** Кунлик нусха қатори (тарих учун: id ва p1/p7 йўқ). */
const dayRowOf = (x) => ({ g: x.g, v: x.v, u: x.u, p: x.p, n: x.n });

/**
 * Битта ҳисоб (жадвал ва CF тести шуни чақиради). Қайтаради статистика. Ёзишлар ≤ WRITE_CHUNK пачкаларда.
 */
async function runPriceIndex(db, admin, { nowMs = Date.now(), log = () => {} } = {}) {
  const t0 = Date.now();
  const FV = admin.firestore.FieldValue;
  const cfgSnap = await db.collection(CONFIG_DOC[0]).doc(CONFIG_DOC[1]).get();
  const cfg = configOf(cfgSnap.exists ? cfgSnap.data() : null);
  if (cfg.problems.length) log({ action: 'config', result: 'invalid_fields_defaulted', errorCode: 'SM_PRICE_INDEX_CONFIG_INVALID', fields: cfg.problems });
  const day = dayKeyOf(nowMs);
  if (!cfg.enabled) return { day, skipped: 'disabled' };

  const taxSnap = await db.collection(TAXONOMY_DOC[0]).doc(TAXONOMY_DOC[1]).get();
  const groupUnits = groupUnitsOf(taxSnap.exists ? taxSnap.data() : null);
  const prodSnap = await db.collection(PRODUCTS).where('smGroupId', '>', '').select(...PRODUCT_FIELDS).get();
  const built = buildIndex({ offers: prodSnap.docs.map((s) => ({ id: s.id, data: s.data() })), groupUnits, cfg });

  const writes = [];
  const indexCol = db.collection(INDEX);
  const yesterday = addDays(day, -1);
  const weekAgo = addDays(day, -7);
  const cutoff = addDays(day, -cfg.historyDays);

  // Вилоятлар: бугунги + аввал индексда бўлган (бугун таклифи қолмагани — бўш қатор, «маълумот йўқ»).
  const existingRegions = (await indexCol.select().get()).docs.map((s) => s.id);
  const regionIds = [...new Set([...Object.keys(built.regions), ...existingRegions])].filter((r) => ID_RE.test(r)).sort(cmpStr);
  for (const r of regionIds) {
    const ref = indexCol.doc(r);
    const [p1Snap, p7Snap] = await Promise.all([ref.collection(DAYS).doc(yesterday).get(), ref.collection(DAYS).doc(weekAgo).get()]);
    const today = built.regions[r] || [];
    const rows = withHistory(today, p1Snap.exists ? p1Snap.data().rows : [], p7Snap.exists ? p7Snap.data().rows : []);
    writes.push({ ref, data: { regionId: r, day, schema: SCHEMA, rows, lowDataBelow: cfg.lowDataBelow, computedAt: FV.serverTimestamp() } });
    writes.push({ ref: ref.collection(DAYS).doc(day), data: { regionId: r, day, schema: SCHEMA, rows: today.map(dayRowOf), computedAt: FV.serverTimestamp() } });
    const old = await ref.collection(DAYS).where('day', '<', cutoff).limit(50).get();
    for (const s of old.docs) writes.push({ ref: s.ref, del: true });
  }

  // Гуруҳлар: бугунгилари ёзилади; бугун таклифи қолмаган эски гуруҳ ҳужжати — ўчирилади (эскирган нарх кўринмасин).
  const groupCol = db.collection(GROUPS);
  for (const g of Object.keys(built.groups).sort(cmpStr)) {
    writes.push({ ref: groupCol.doc(g), data: { groupId: g, day, schema: SCHEMA, rows: built.groups[g], lowDataBelow: cfg.lowDataBelow, computedAt: FV.serverTimestamp() } });
  }
  for (const s of (await groupCol.select().get()).docs) if (!built.groups[s.id]) writes.push({ ref: s.ref, del: true });

  // Шубҳали нархлар: янгиси — status 'open'; мавжудида админ қарори (status, reviewedBy…) сақланади, фақат кузатув
  // майдонлари янгиланади. Бугун шубҳали бўлмаган очиқ белги — active: false (тарих ўчмайди, 16-банд).
  const flagCol = db.collection(FLAGS);
  const flagRefs = built.flags.map((f) => flagCol.doc(f.productId));
  const flagSnaps = flagRefs.length ? await db.getAll(...flagRefs) : [];
  built.flags.forEach((f, i) => {
    const exists = flagSnaps[i] && flagSnaps[i].exists;
    const data = { ...f, active: true, lastDay: day, updatedAt: FV.serverTimestamp() };
    if (!exists) Object.assign(data, { status: 'open', firstDay: day, createdAt: FV.serverTimestamp() });
    writes.push({ ref: flagRefs[i], data, merge: true });
  });
  const flagged = new Set(built.flags.map((f) => f.productId));
  for (const s of (await flagCol.where('active', '==', true).get()).docs) {
    if (!flagged.has(s.id)) writes.push({ ref: s.ref, data: { active: false, clearedDay: day, updatedAt: FV.serverTimestamp() }, merge: true });
  }

  for (let i = 0; i < writes.length; i += WRITE_CHUNK) {
    const batch = db.batch();
    for (const w of writes.slice(i, i + WRITE_CHUNK)) {
      if (w.del) batch.delete(w.ref);
      else if (w.merge) batch.set(w.ref, w.data, { merge: true });
      else batch.set(w.ref, w.data);
    }
    await batch.commit();
  }
  return { day, ...built.stats, regions: regionIds.length, groups: Object.keys(built.groups).length, flags: built.flags.length,
    writes: writes.length, durationMs: Date.now() - t0 };
}

function attachSmPriceIndex(exportsObj, { functions, db, admin }) {
  const fnCaps = require('./function_caps');
  const log = (fields) => console.log(JSON.stringify({ module: MODULE, ...fields }));
  exportsObj.smPriceIndexNightly = functions.runWith(fnCaps.scheduler({ timeoutSeconds: 300 }))
    .pubsub.schedule(SCHEDULE).timeZone('Asia/Tashkent')
    .onRun(async () => {
      try {
        const out = await runPriceIndex(db, admin, { log });
        log({ action: 'smPriceIndexNightly', result: out.skipped ? 'skipped' : 'ok', ...out });
      } catch (e) {
        log({ action: 'smPriceIndexNightly', result: 'error', errorCode: 'SM_PRICE_INDEX_FAILED', message: String(e && e.message || e).slice(0, 300) });
        throw e;
      }
      return null;
    });
}

module.exports = {
  MODULE, INDEX, DAYS, GROUPS, FLAGS, CONFIG_DOC, SCHEDULE, SCHEMA, DEFAULTS, MAX_ROWS,
  configOf, dayKeyOf, addDays, groupUnitsOf, basisOf, medianX2, isOutlier, varietyIdOf, buildIndex, withHistory,
  runPriceIndex, attachSmPriceIndex,
};
