'use strict';

/**
 * Супермаркет каталоги «ўзгариш белгиси» (эга 2026-12-07, вариант A «маъқул»).
 *
 * Муаммо: илова СМ каталогини (taxonomy/supermarket + platform_products smGroupId > '', ≤ 2000 ҳужжат) 10 дақиқада бир
 * марта тўлиқ қайта ўқирди (SmCatalogCache.freshFor) — нарх эскириши ва ўқишлар сони ўртасида муроса.
 * Ечим: каталогга таъсир қиладиган ҲАР ёзувдан кейин сервер БИТТА кичик ҳужжатни ошириб қўяди:
 *   settings/sm_catalog_version = { version: int, updatedAt: serverTimestamp, reason: 'offer' | 'taxonomy' }
 * Илова СМ очилганда ва қайта кўринганда фақат шу ҳужжатни ўқийди (1 ўқиш): version кешдагиси билан бир хил —
 * қайта юкламайди; фарқ қилса — каталогни қайта ўқийди; ҳужжат йўқ/ўқилмаса — эски вақт қоидаси (10 дақ).
 *
 * Нега TRIGGER (ҳар ёзиш йўлига қўлда эмас): platform_products'га ёзадиган йўллар 15+ (ҳамкор/админ upsert ва
 * ўчириш, Excel импорт, модерация, намуна, ҳамкорни тўхтатиш, буюртмада қолдиқ, бекорда қолдиқ қайтиши, етишмовчилик,
 * расмлар, акция/чегирма, ҳисоб ўчириш, tools/*, админ панелидан sortOrder). Битта trigger ҳаммасини (келажакдагиларни
 * ҳам) ушлайди ва supermarket.js'га тегмайди (параллел сессиялар).
 *
 * Тўғрилик (бирлаштириш хавфсиз бўлиши шарти): илова АВВАЛ белгини, КЕЙИН каталогни ўқийди. Ўзгариш C (commit вақти
 * T_c) учун trigger белги T_c дан КЕЙИН оширилганини кўрса (updatedAt > T_c) — ўтказиб юборади: белгини шу оширишдан
 * олдин ўқиган илова эски рақамни сақлаган (кейин фарқни кўради), кейин ўқигани эса C ни ўз ичига олган каталогни
 * ўқийди. Акс ҳолда — оширади. Пачка ёзувлар (импорт 500 қатор = битта commit) → 1 ошириш.
 *
 * Тезлик чегараси (битта ҳужжатга барқарор ~1 ёзиш/с): охирги оширишдан MIN_GAP_MS ўтмаган бўлса — trigger кутиб
 * (≤ MIN_GAP_MS), кейин қайта текширади (бошқаси аллақачон оширган бўлса — ўтказади). Транзакция: бир вақтдаги
 * trigger'лардан фақат биттаси ёзади. Шунда белгига ёзиш ≤ 1 / MIN_GAP_MS, буюртмалар оқими қанча бўлмасин.
 *
 * Шовқин майдонлари (каталогда кўринмайди, тез-тез ўзгаради) — белги ошмайди: soldToday (ярим тун тозалаш),
 * smWaitCount / smLowStockAlerted (қолдиқ хабарлари), акция ҳисоби (priceTracked, priceSince, priceHistory, promoState,
 * firstActiveAt, stockLeft), updatedAt (ёлғиз ўзи). Бошқа ҳар қандай майдон — ошади (номаълум майдон = ўзгарди, хавфсиз томон).
 *
 * Цикл йўқ: trigger фақат settings/sm_catalog_version'га ёзади; унга trigger йўқ, platform_products/taxonomy'га ёзмайди.
 * Rules: ўқиш — тизимга кирган фойдаланувчи; ёзиш — фақат сервер (Admin SDK).
 */

const MARK_DOC = Object.freeze(['settings', 'sm_catalog_version']);
const PRODUCTS = 'platform_products';
const TAXONOMY_DOC = Object.freeze(['taxonomy', 'supermarket']);
const MODULE = 'sm_catalog_version';

const NOISE_FIELDS = Object.freeze([
  'soldToday',
  'smWaitCount',
  'smLowStockAlerted',
  'priceTracked',
  'priceSince',
  'priceHistory',
  'promoState',
  'firstActiveAt',
  'stockLeft',
  'updatedAt',
  // Эга 2026-12-07 (тасдиқ): фақат қолдиқ миқдори ўзгарса — белги ОШМАЙДИ (ҳар буюртма бутун каталогни қайта
  // ўқитмасин). `stock` — иловадаги қолдиқ (SmOffer.stockMilli), `smStockBase` — ҳамкор қолдиғи базаси (илова
  // ўқимайди). Мавжудлик ўзгариши (smStatus active ↔ out_of_stock, smAutoOutOfStock) — шовқин ЭМАС, оширади.
  // Нарх/қолдиқ расмийлаштиришдан олдин қайта ўқилади ва сервер буюртмада текширади — пулга таъсир йўқ.
  'stock',
  'smStockBase',
  // Эга 2026-12-22 («Кўп олинган» саралаши): сотув ҳисоблагичи (supermarket.js countSmSold) — ҳар етказилган буюртмада
  // ошади; белги ОШМАЙДИ (бутун каталог қайта ўқилмасин), илова кейинги табиий янгиланишда кўради.
  'smSoldMilli',
]);
const NOISE = new Set(NOISE_FIELDS);

/** Охирги оширишдан шу вақт ичида — кутилади (белгига ёзиш ≤ 1 / 2 с). */
const MIN_GAP_MS = 2000;
/** Кутишлар сони чегараси — кейин барибир оширилади (абадий кутиш йўқ). */
const MAX_WAITS = 5;

/** Илова сўрови `smGroupId > ''` билан бир хил: бўш бўлмаган сатр. */
function isSmDoc(d) {
  return !!d && typeof d.smGroupId === 'string' && d.smGroupId.length > 0;
}

/** Firestore қийматлари учун чуқур тенглик (Timestamp/GeoPoint/DocumentReference — `isEqual`). */
function sameValue(a, b) {
  if (a === b) return true;
  if (a === null || b === null || a === undefined || b === undefined) return false;
  if (typeof a !== 'object' || typeof b !== 'object') return Number.isNaN(a) && Number.isNaN(b);
  if (typeof a.isEqual === 'function' && typeof b.isEqual === 'function') {
    try { return a.isEqual(b); } catch (_) { return false; }
  }
  if (Array.isArray(a) || Array.isArray(b)) {
    if (!Array.isArray(a) || !Array.isArray(b) || a.length !== b.length) return false;
    for (let i = 0; i < a.length; i++) if (!sameValue(a[i], b[i])) return false;
    return true;
  }
  if (Buffer.isBuffer(a) || Buffer.isBuffer(b)) return Buffer.isBuffer(a) && Buffer.isBuffer(b) && a.equals(b);
  const ka = Object.keys(a);
  const kb = Object.keys(b);
  if (ka.length !== kb.length) return false;
  for (const k of ka) {
    if (!Object.prototype.hasOwnProperty.call(b, k) || !sameValue(a[k], b[k])) return false;
  }
  return true;
}

/**
 * Каталог (илова кўрадиган) ўзгардими. `before`/`after` — ҳужжат маълумоти ёки null (йўқ).
 * Каталогга кирди/чиқди (яратиш, ўчириш, smGroupId қўйилди/олинди) — ҳа; иккаласи ҳам каталогдан ташқарида — йўқ;
 * акс ҳолда шовқин бўлмаган бирор майдон фарқ қилса — ҳа.
 */
function catalogChanged(before, after) {
  const b = isSmDoc(before) ? before : null;
  const a = isSmDoc(after) ? after : null;
  if (!b && !a) return false;
  if (!b || !a) return true;
  const keys = new Set([...Object.keys(b), ...Object.keys(a)]);
  for (const k of keys) {
    if (NOISE.has(k)) continue;
    if (!sameValue(b[k], a[k])) return true;
  }
  return false;
}

function millisOf(v) {
  if (v && typeof v.toMillis === 'function') return v.toMillis();
  return null;
}

/**
 * Соф қарор. `mark` — {version, updatedAtMs} ёки null; `changeMs` — ўзгариш commit вақти (мс, пастга яхлитланган) ёки
 * null (номаълум, масалан ўчириш — ўтказиб юборилмайди).
 *  - skip: белги ўзгаришдан КЕЙИН оширилган (updatedAtMs ≥ changeMs + 1 → updatedAt > T_c, яхлитлашдан қатъи назар);
 *  - wait: охирги оширишдан minGapMs ўтмаган → waitMs кутиб, қайта;
 *  - bump: ошириш.
 */
function planBump(mark, changeMs, nowMs, minGapMs) {
  const at = mark && Number.isFinite(mark.updatedAtMs) ? mark.updatedAtMs : null;
  if (at != null && Number.isFinite(changeMs) && at >= changeMs + 1) return { action: 'skip' };
  if (at != null && minGapMs > 0) {
    const since = nowMs - at;
    if (since < minGapMs) {
      const waitMs = Math.min(minGapMs, Math.max(50, minGapMs - since));
      return { action: 'wait', waitMs };
    }
  }
  return { action: 'bump' };
}

const defaultSleep = (ms) => new Promise((r) => setTimeout(r, ms));

/**
 * Белгини ошириш (керак бўлса). Қайтаради: 'bump' | 'skip'. Хато — ташланади (чақирувчи логга ёзади).
 * Ҳужжат йўқ бўлса version = ҳозирги мс (қайта яратилганда эски рақам билан тўқнашмасин), кейин increment(1).
 */
async function bumpCatalogVersion(db, admin, { changeMs = null, reason = 'offer', nowFn = Date.now, sleep = defaultSleep, minGapMs = MIN_GAP_MS } = {}) {
  const FV = admin.firestore.FieldValue;
  const ref = db.collection(MARK_DOC[0]).doc(MARK_DOC[1]);
  for (let i = 0; ; i++) {
    const gap = i >= MAX_WAITS ? 0 : minGapMs;
    const plan = await db.runTransaction(async (t) => {
      const s = await t.get(ref);
      const d = s.exists ? (s.data() || {}) : null;
      const view = d ? { version: d.version, updatedAtMs: millisOf(d.updatedAt) } : null;
      const p = planBump(view, changeMs, nowFn(), gap);
      if (p.action === 'bump') {
        const hasVersion = d && Number.isSafeInteger(d.version);
        t.set(ref, {
          version: hasVersion ? FV.increment(1) : nowFn(),
          updatedAt: FV.serverTimestamp(),
          reason: String(reason).slice(0, 20),
        }, { merge: true });
      }
      return p;
    });
    if (plan.action !== 'wait') return plan.action;
    await sleep(plan.waitMs);
  }
}

/** Gen1 trigger воқеасидан ўзгариш вақти: яратиш/янгилашда — ҳужжат commit вақти; ўчиришда — null (ўтказилмайди). */
function changeMillisOf(change) {
  const after = change && change.after;
  if (after && after.exists && after.updateTime) return millisOf(after.updateTime);
  return null;
}

function attachSmCatalogVersion(exportsObj, { functions, db, admin }) {
  const fnCaps = require('./function_caps');
  const log = (fields) => console.log(JSON.stringify({ module: MODULE, ...fields }));

  async function run(change, reason, extra) {
    const t0 = Date.now();
    try {
      const result = await bumpCatalogVersion(db, admin, { changeMs: changeMillisOf(change), reason });
      log({ action: 'smCatalogVersionBump', result, reason, ...extra, duration: Date.now() - t0 });
      return result;
    } catch (e) {
      log({ action: 'smCatalogVersionBump', result: 'error', reason, ...extra, errorCode: 'SM_CATALOG_VERSION_BUMP_FAILED', duration: Date.now() - t0 });
      return 'error';
    }
  }

  exportsObj.onSmCatalogOfferWrite = functions.runWith(fnCaps.trigger()).firestore
    .document(`${PRODUCTS}/{productId}`)
    .onWrite(async (change, context) => {
      const before = change.before && change.before.exists ? change.before.data() : null;
      const after = change.after && change.after.exists ? change.after.data() : null;
      if (!catalogChanged(before, after)) return null;
      await run(change, 'offer', { productId: context.params.productId });
      return null;
    });

  exportsObj.onSmCatalogTaxonomyWrite = functions.runWith(fnCaps.trigger()).firestore
    .document(`${TAXONOMY_DOC[0]}/${TAXONOMY_DOC[1]}`)
    .onWrite(async (change) => {
      const before = change.before && change.before.exists ? change.before.data() : null;
      const after = change.after && change.after.exists ? change.after.data() : null;
      if (before && after && sameValue(before, after)) return null;
      await run(change, 'taxonomy', {});
      return null;
    });
}

module.exports = {
  MARK_DOC,
  NOISE_FIELDS,
  MIN_GAP_MS,
  MAX_WAITS,
  isSmDoc,
  sameValue,
  catalogChanged,
  planBump,
  bumpCatalogVersion,
  changeMillisOf,
  attachSmCatalogVersion,
};
