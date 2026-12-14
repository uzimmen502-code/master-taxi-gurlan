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
 * таклиф — ОДДИЙ харидор ҳозир буюртма қила оладигани (текширув 2026-12-14, 7-банд — буюртма йўли билан бир хил):
 * supermarket.offerSellable (active, нарх > 0) + қолдиқ ≥ энг кичик рухсат этилган миқдор (қадам — stepMilliOf; ҳамкор
 * таклифида smMinQty — farmerDirect.minQtyProblem), намуна эмас (`smSample`), ва шартномали деҳқон таклифи деҳқон
 * режими ҳамма учун очиқ бўлмаса (stage ≠ public) — КИРМАЙДИ (сервер FARMER_DIRECT_CLOSED; шартнома жонли ўқилади —
 * sm_farmer_contracts → contractActive, буюртма йўли каби, таклифдаги smSeller нусхаси эмас).
 * Нарх — ХАРИДОР нархи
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
 * Белгиси очиқ (`active`) таклиф ячейкасида белгисиз таклиф бўлса — жорий медианага солиштирилади. Якка ёки фақат
 * белгилилар бўлса жорий медиана ўзи (солиштириш йўқ, server-index-1) — ҳар бири белги қўйилган кечадаги медианага
 * (белги ҳужжатидаги medianX2, шу ячейка: вилоят, гуруҳ, бирлик тенг бўлса) солиштирилади. Бирортаси чегарадан ичида
 * бўлса (нарх тузатилган, SRV-HELD-1) — жорий медианага ишонса бўлади: бутун ячейка одатдагидек жорий медиана билан
 * баҳоланади (SRV-HELD-2: бир қоида — шу кун қайта ишласа ёки эртасига нарх ўзгармаса натижа бир хил). Бирортаси ҳам
 * бўлмаса ёки асоси бошқа ячейка — индексга кирмайди, белги очиқ қолади. Белги ёпилади: баҳоланиб нормал чиқса
 * (`clearReason: 'normal'`) ёки таклиф ўчирилса (`'gone'`); сотувдан вақтинча чиқса — йўқ.
 *
 * Ҳисоб қоидаси калити (`rule` = INDEX_RULES:outlierPct) кунлик нусхага ёзилади; p1/p7 фақат шу калит тенг кундан
 * олинади — созлама ёки код қоидаси ўзгарса, нарх ўзгармасдан сохта «арзонлашди» чиқмайди (9-банд ўхшаши).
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
const farmerDirect = require('./sm_farmer_direct');

const MODULE = 'sm_price_index';
const PRODUCTS = 'platform_products';
const INDEX = 'sm_price_index';
const DAYS = 'days';
const GROUPS = 'sm_price_index_groups';
const FLAGS = 'sm_price_flags';
const CONFIG_DOC = Object.freeze(['settings', 'sm_price_index']);
const TAXONOMY_DOC = Object.freeze(['taxonomy', 'supermarket']);
const SCHEMA = 1;
/**
 * Индексга кириш қоидалари версияси: қайси таклиф киришини ўзгартирадиган ҳар код ўзгаришида ОШИРИЛАДИ (тарих
 * солиштирмаси шу билан — ruleKeyOf). 1 — дастлабки (2026-12-13); 2 — буюртма қилиб бўладиган қолдиқ, деҳқон
 * режими, очиқ белгили таклиф (текширув 2026-12-14); 3 — ёлғиз белгили таклиф белги кечасидаги медианага, деҳқон
 * шартномаси жонли (иккинчи текширув 2026-12-14); 4 — белгилилар ячейкаси: бири ўз асосига кўра нормал бўлса бутун
 * ячейка жорий медиана билан (кўзғалмас нуқта, SRV-HELD-2; учинчи текширув 2026-12-14).
 */
const INDEX_RULES = 4;
/** Илова каталоги сўрови чегараси (supermarket_repository.dart `limit(2000)`): ошса илова баъзи гуруҳларни кўрмайди — лог. */
const APP_CATALOG_LIMIT = 2000;
/** Кунлик жадвал (Тошкент): 02:50 — бошқа тунги ишлар (00:10, 03:30, 04:20, 04:40) билан устма-уст тушмайди. PROPOSED. */
const SCHEDULE = '50 2 * * *';
const DAY_MS = 86400000;
/** Битта ҳужжатдаги қаторлар чегараси (1 MiB дан узоқ; каталог ≤ 2000 таклиф). Ошса — тартиб бўйича кесилади + лог. */
const MAX_ROWS = 6000;
const WRITE_CHUNK = 400;

const DEFAULTS = Object.freeze({ enabled: true, outlierPct: 50, lowDataBelow: 2, historyDays: 30 });
const PACK_UNITS = Object.freeze(['kg', 'l', 'piece']);
const ID_RE = /^[A-Za-z0-9_-]{1,64}$/;
/** Ҳужжат id сифатида ишлатиладиган вилоят/гуруҳ id: ID_RE ва Firestore заҳираси эмас (`__…__` — ёзишда хато). */
const docIdOk = (s) => typeof s === 'string' && ID_RE.test(s) && !/^__.*__$/.test(s);
/**
 * Таклифдан фақат шу майдонлар ўқилади (`select`) — тармоқ ва хотира тежами. Ҳисоб ўқийдиган ҳар майдон шу ерда бўлиши
 * ШАРТ (йўқ бўлса production'да undefined — қоида жимгина бузилади): соф тест PF1 ўқилган майдонларни ёзиб солиштиради.
 */
const PRODUCT_FIELDS = Object.freeze(['smGroupId', 'smVariety', 'price', 'smBuyerPrice', 'unit', 'packQty', 'packUnit', 'smStatus',
  'stock', 'smSample', 'smRegionId', 'smDeleted', 'qtyStep', 'smMinQty', 'smPartnerKey']);

const isPlainObject = (v) => v !== null && typeof v === 'object' && !Array.isArray(v);
const intIn = (v, lo, hi) => Number.isInteger(v) && v >= lo && v <= hi;
/** Фақат ўз майдони (прототип калити — 'constructor' ва ҳ.к. — эмас). */
const own = (o, k) => (o != null && Object.prototype.hasOwnProperty.call(o, k) ? o[k] : undefined);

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

/**
 * Энг кичик рухсат этилган буюртма миқдори (мили) — буюртма йўли билан БИР ХИЛ: қадам (supermarket.stepMilliOf, айнан
 * priceSupermarketOrder ифодаси) ва ҳамкор таклифида smMinQty (supermarket.js MIN_QTY — farmerDirect.minQtyProblem фақат
 * smPartnerKey бор таклифда); миқдор қадамга каррали бўлиши шарт. Илова кўзгуси — SmOffer.minOrderMilli.
 */
function minOrderMilliOf(d) {
  const step = sm.stepMilliOf(d);
  const m = d && d.smPartnerKey ? sm.toMilli(d.smMinQty) : null;
  return m != null && m > step ? Math.ceil(m / step) * step : step;
}

/**
 * Оддий харидор ҲОЗИР буюртма қила оладими (миқдор/қолдиқ томондан): сотувда (offerSellable) ВА қолдиқ ≥ энг кичик
 * миқдор. Аввал фақат stock > 0 эди — 0.5 кг қолдиқли (қадам 1 кг) таклиф индексда «энг арзон» бўлиб, буюртмада
 * OUT_OF_STOCK / QTY_STEP_INVALID (текширув 2026-12-14). Илова SmOffer.available (stock ≥ step) билан ҳам мос.
 */
function orderableNow(d) {
  if (!sm.offerSellable(d)) return false;
  const stock = sm.toMilli(Number(d.stock));
  return stock != null && stock >= minOrderMilliOf(d);
}

/**
 * Шартномали деҳқон таклифи ОДДИЙ харидорга ёпиқми — буюртма йўли кўзгуси (supermarket.js placeSupermarketOrder:
 * farmerDirect.planFarmerOrder → sm_farmer_contracts/{sellerId} contractActive → farmerDirectOpen): ҳамкор таклифи
 * (smPartnerKey), деҳқон гуруҳида, сотувчисининг шартномаси БУГУН кучда (`contracted` — partnerKey'лар, жонли
 * шартномалардан) ва режим ҳамма учун очиқ эмас (stage off — ҳеч кимга, internal — фақат админ/тестер; бу индекс эса
 * ҳаммага). Таклифдаги smSeller нусхаси ИШЛАТИЛМАЙДИ: у ёзилган пайтда ҳисобланади — signedAt келажакда бўлса
 * contract:false бўлиб қолади, сервер эса шу кундан рад этади (SRV-FARMER-1). Созлама йўқ/бузуқ (`fs` null) — деҳқон
 * режими йўқ: сервер бундай таклифни оддий деб сотади.
 */
function farmerClosedFor(d, fs, contracted) {
  if (!fs || fs.stage === 'public' || !contracted) return false;
  return !!d.smPartnerKey && farmerDirect.isFarmerGroup(fs, d.smGroupId) && contracted.has(d.smPartnerKey);
}

/**
 * Белгили таклиф ўз асосига кўра нормалми (SRV-HELD-1): асос (белги ҳужжатидаги medianX2 — белги қўйилган кечадаги
 * медиана) ШУ ячейкадан бўлса (вилоят, гуруҳ, бирлик тенг; таклиф кўчирилган бўлса — эски ячейка медианаси асос эмас) ва
 * нарх жорий outlierPct бўйича шубҳали бўлмаса. Асос йўқ ёки бузуқ — `false` (аввалги қарор, белги очиқ).
 */
function heldRefOk(ref, r, g, u, p, pct) {
  return !!ref && ref.r === r && ref.g === g && ref.u === u && !isOutlier(p, ref.mX2, pct);
}

/** Тарих солиштирмаси калити: қоидалар версияси + outlierPct (бошқа қоида билан ҳисобланган кун билан солиштирилмайди). */
const ruleKeyOf = (cfg) => `${INDEX_RULES}:${cfg.outlierPct}`;

const cmpStr = (a, b) => (a < b ? -1 : a > b ? 1 : 0);
/** Энг арзон танлови: нарх, тенгда таклиф id (барқарор). */
const better = (a, b) => a.p < b.p || (a.p === b.p && a.id < b.id);

/**
 * Индексни ҳисоблаш (соф). offers — [{id, data}], groupUnits — {groupId: unit}, cfg — configOf(), held — белгиси очиқ
 * таклиф id'лари (Set), heldRefs — уларнинг белги кечасидаги асоси (Map id → {r, g, u, mX2}; йўқ — ушланади), farmer —
 * farmerDirect.farmerSettingsOf() ёки null, contracted — шартномаси бугун кучдаги ҳамкор калитлари (Set).
 * Қайтаради: { regions: {r: rows}, groups: {g: rows}, flags: [...], judged: Set, stats } (regions/groups — прототипсиз
 * объект: id 'constructor' бўлса ҳам хавфсиз). judged — бугун медиана билан баҳоланган таклифлар (белги ёпиш учун).
 * Region rows: {g, v, u, p, n, id} (v '' — барча навлар); group rows: {r, v, u, p, n, id}. Тартиб — детерминистик.
 */
function buildIndex({ offers, groupUnits, cfg, held = new Set(), heldRefs = new Map(), farmer = null, contracted = new Set() }) {
  const stats = { offers: 0, sellable: 0, noRegion: 0, notComparable: 0, outliers: 0, held: 0, farmerClosed: 0, rows: 0, truncated: 0 };
  /** cell `${r}\u0000${g}\u0000${u}` → [{id, v, p, price}] */
  const cells = new Map();
  for (const o of offers) {
    stats.offers += 1;
    const d = o && o.data;
    const id = o && typeof o.id === 'string' ? o.id : '';
    if (!id || !isPlainObject(d) || d.smSample === true || d.smDeleted === true || !orderableNow(d)) continue;
    const price = sm.buyerPriceOf(d);
    if (!Number.isInteger(price) || price <= 0) continue;
    if (farmerClosedFor(d, farmer, contracted)) { stats.farmerClosed += 1; continue; }
    stats.sellable += 1;
    const r = typeof d.smRegionId === 'string' ? d.smRegionId.trim() : '';
    if (!docIdOk(r)) { stats.noRegion += 1; continue; }
    const g = d.smGroupId;
    if (!docIdOk(g)) { stats.notComparable += 1; continue; }
    const b = basisOf(d, own(groupUnits, g), price);
    if (b.skip) { stats.notComparable += 1; continue; }
    const key = `${r}\u0000${g}\u0000${b.u}`;
    if (!cells.has(key)) cells.set(key, []);
    cells.get(key).push({ id, v: varietyIdOf(d), p: b.p, price });
  }

  const regions = Object.create(null);
  const groups = Object.create(null);
  const flags = [];
  const judged = new Set();
  const keys = [...cells.keys()].sort(cmpStr);
  for (const key of keys) {
    const [r, g, u] = key.split('\u0000');
    const list = cells.get(key);
    const kept = [];
    // Жорий медиана ишончли — ячейкада белгисиз таклиф бор, ёки белгили таклифлардан бири белги қўйилган кечадаги
    // медианага нисбатан нормал (нархи тузатилган, SRV-HELD-1): БУТУН ячейка жорий медиана билан баҳоланади. Фақат
    // белгилилар ва бирортаси ҳам ўз асосига кўра нормал эмас — ҳеч ким баҳоланмайди (якка хато нарх ўз медианаси
    // билан «нормал» чиқмасин, server-index-1). Битта қоида — кўзғалмас нуқта (SRV-HELD-2; 21-банд): баҳоланган
    // ячейкада медианадан арзон бўлмаган таклиф доим бор (у нормал, белгиси ёпилади), демак кейинги ишда ҳам ячейка
    // ишончли ва ўша рўйхат ўша медиана билан баҳоланади — шу кун қайта ишласа ёки эртасига нарх ўзгармаса, натижа бир хил.
    if (list.some((x) => !held.has(x.id) || heldRefOk(heldRefs.get(x.id), r, g, u, x.p, cfg.outlierPct))) {
      for (const x of list) judged.add(x.id);
      const mX2 = medianX2(list.map((x) => x.p).sort((a, b) => a - b));
      for (const x of list) {
        if (isOutlier(x.p, mX2, cfg.outlierPct)) {
          stats.outliers += 1;
          flags.push({ productId: x.id, groupId: g, regionId: r, unit: u, varietyId: x.v, price: x.p, offerPrice: x.price,
            medianX2: mX2, offers: list.length, outlierPct: cfg.outlierPct });
        } else {
          kept.push(x);
        }
      }
    } else {
      stats.held += list.length;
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
  return { regions, groups, flags, judged, stats };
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
 * Битта ҳисоб (жадвал ва CF тести шуни чақиради). Қайтаради статистика. Ёзишлар ≤ WRITE_CHUNK пачкаларда: аввал
 * белгилар бўлими (ёпиш ва қайта ёзиш) алоҳида пачкада, кейин индекс (вилоят, кунлик нусха, гуруҳ).
 */
async function runPriceIndex(db, admin, { nowMs = Date.now(), log = () => {} } = {}) {
  const t0 = Date.now();
  const FV = admin.firestore.FieldValue;
  const cfgSnap = await db.collection(CONFIG_DOC[0]).doc(CONFIG_DOC[1]).get();
  const cfg = configOf(cfgSnap.exists ? cfgSnap.data() : null);
  if (cfg.problems.length) log({ action: 'config', result: 'invalid_fields_defaulted', errorCode: 'SM_PRICE_INDEX_CONFIG_INVALID', fields: cfg.problems });
  const day = dayKeyOf(nowMs);
  if (!cfg.enabled) return { day, skipped: 'disabled' };
  const rule = ruleKeyOf(cfg);

  const flagCol = db.collection(FLAGS);
  const [taxSnap, farmerSnap, activeFlags] = await Promise.all([
    db.collection(TAXONOMY_DOC[0]).doc(TAXONOMY_DOC[1]).get(),
    db.collection(farmerDirect.SETTINGS_DOC[0]).doc(farmerDirect.SETTINGS_DOC[1]).get(),
    flagCol.where('active', '==', true).get(),
  ]);
  const groupUnits = groupUnitsOf(taxSnap.exists ? taxSnap.data() : null);
  const farmer = farmerDirect.farmerSettingsOf(farmerSnap.exists ? farmerSnap.data() : null);
  const held = new Set(activeFlags.docs.map((s) => s.id));
  // Белги кечасидаги асос (ёлғиз қолган белгили таклиф учун, SRV-HELD-1): бузуқ/эски ҳужжат — асоссиз (ушланади).
  const heldRefs = new Map();
  for (const s of activeFlags.docs) {
    const [r, g, u, mX2] = ['regionId', 'groupId', 'unit', 'medianX2'].map((k) => s.get(k));
    if (typeof r === 'string' && typeof g === 'string' && typeof u === 'string' && Number.isInteger(mX2) && mX2 > 0) {
      heldRefs.set(s.id, { r, g, u, mX2 });
    }
  }
  // Кучдаги деҳқон шартномалари — фақат режим ҳамма учун очиқ бўлмаса керак. Буюртма йўли каби жонли (SRV-FARMER-1):
  // ҳужжат id — сотувчи id, калит — supermarket.partnerKeyOf (ҳамкор таклифидаги smPartnerKey). Фақат муддат майдонлари
  // ўқилади (деҳқон ПИИ'си эмас, 40-банд).
  const contracted = new Set();
  if (farmer && farmer.stage !== 'public') {
    const cSnap = await db.collection(farmerDirect.CONTRACTS).select('status', 'signedAt', 'validUntil').get();
    for (const s of cSnap.docs) if (farmerDirect.contractActive(s.data(), day)) contracted.add(sm.partnerKeyOf(s.id));
  }
  const prodSnap = await db.collection(PRODUCTS).where('smGroupId', '>', '').select(...PRODUCT_FIELDS).get();
  // Илова каталоги битта сўров, limit(2000): ошса илова баъзи гуруҳ таклифларини юкламайди, индекс эса уларни кўрсатади
  // (contract-parity-4) — олдиндан кўриниши учун огоҳлантириш.
  if (prodSnap.size > APP_CATALOG_LIMIT) {
    log({ action: 'catalog', result: 'over_app_limit', errorCode: 'SM_PRICE_INDEX_CATALOG_OVER_APP_LIMIT', docs: prodSnap.size, limit: APP_CATALOG_LIMIT });
  }
  const built = buildIndex({ offers: prodSnap.docs.map((s) => ({ id: s.id, data: s.data() })), groupUnits, cfg, held, heldRefs, farmer, contracted });

  const writes = [];
  const indexCol = db.collection(INDEX);
  const yesterday = addDays(day, -1);
  const weekAgo = addDays(day, -7);
  const cutoff = addDays(day, -cfg.historyDays);

  // Вилоятлар: бугунги + аввал индексда бўлган (бугун таклифи қолмагани — бўш қатор, «маълумот йўқ»).
  const existingRegions = (await indexCol.select().get()).docs.map((s) => s.id);
  const regionIds = [...new Set([...Object.keys(built.regions), ...existingRegions])].filter(docIdOk).sort(cmpStr);
  for (const r of regionIds) {
    const ref = indexCol.doc(r);
    const [p1Snap, p7Snap] = await Promise.all([ref.collection(DAYS).doc(yesterday).get(), ref.collection(DAYS).doc(weekAgo).get()]);
    const today = built.regions[r] || [];
    // Тарих фақат шу қоида билан ҳисобланган кундан (калит йўқ/бошқа — солиштирилмайди, p1/p7 йўқ).
    const hist = (snap) => (snap.exists && snap.get('rule') === rule ? snap.get('rows') : []);
    const rows = withHistory(today, hist(p1Snap), hist(p7Snap));
    writes.push({ ref, data: { regionId: r, day, schema: SCHEMA, rule, rows, lowDataBelow: cfg.lowDataBelow, computedAt: FV.serverTimestamp() } });
    writes.push({ ref: ref.collection(DAYS).doc(day), data: { regionId: r, day, schema: SCHEMA, rule, rows: today.map(dayRowOf), computedAt: FV.serverTimestamp() } });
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
  // майдонлари янгиланади. Ёпилган белги қайта шубҳали бўлса — янги давр (episodeDay; аввалги даврнинг clearedDay/
  // clearReason'и ўчади — бу ҳужжат жорий ҳолат, тарих эмас; нарх ўзгаришлари тарихи — admin_audit; firstDay — биринчи
  // марта). Очиқ белги ёпилади фақат: бугун баҳоланиб нормал чиқса ('normal') ёки таклиф ўчирилган бўлса ('gone');
  // баҳоланмаган (ушланган, вақтинча сотувда эмас) — очиқ қолади. Ҳужжат ўчирилмайди.
  // Ёпишлар қайта ёзишлардан ОЛДИН навбатда (SRV-HELD-3): иш пачкалар орасида узилса (вақт тугаши, тармоқ; жадвал қайта
  // уринмайди) кейинги иш шу натижага келади. Баҳоланган ячейкада нормал таклиф доим бор (энг қиммати шубҳали бўлмайди):
  // унинг белгиси ёпилгач, у ячейкани ишончли қилади, ячейка эса жорий медиана билан худди шундай баҳоланади. Аксинча
  // тартибда янги асос ёзилиб, ёпишлар қолиб кетса, белгилилар ячейкаси абадий ушланарди.
  // Белгилар бўлими алоҳида пачкада (SRV-HELD-4): ≤ WRITE_CHUNK бўлса белги ҳолати бир пачкада, атомар ўзгаради —
  // «янги белги + эски асос» аралаш ҳолати қолмайди. Ундан кўп бўлса (жуда кўп шубҳали нарх) — огоҳлантириш: атомарлик
  // йўқ, фақат ёпишлар олдинлиги. Белгилар индексдан ОЛДИН сақланади (SRV-HELD-5): шу иш сақлаган индекс/кунлик
  // нусха ҳужжатлари шу ишнинг сақланган белги қарорларига таянади. Иш белгилардан кейин узилса — белгилар бугунги
  // (шу кун қайта ишласа ўша натижа, SRV-HELD-2), индекснинг сақланмаган қисми аввалги ҳолатда; бугун кунлик нусхаси
  // ёзилмаган вилоятда эртасига p1 йўқ — «арзонлашди» белгиси чиқмайди. Аксинча тартибда белгилар узилса, кунлик нусха
  // сақланиб, белгиланиши керак бўлган хато нарх белгисиз қоларди — эртасига сохта «▼» ва модерацияда белги йўқ.
  // Чегара (R7-SRV-1, очиқ, паст): шу куни аввалроқ иш бўлган бўлса, унинг кунлик нусхаси (ўша иш қарорлари билан)
  // қолади; кейинги иш белгилардан кейин узилиб, орада нархлар ўзгарган бўлса, эртанги p1 эскирган бўлиши мумкин.
  // Шундай узилишдан кейин (лог SM_PRICE_INDEX_FAILED) иш шу куннинг ўзида яна тўлиқ ишга туширилсин.
  const flagStart = writes.length;
  const flagged = new Set(built.flags.map((f) => f.productId));
  const present = new Set(prodSnap.docs.filter((s) => s.get('smDeleted') !== true).map((s) => s.id));
  let cleared = 0;
  for (const s of activeFlags.docs) {
    if (flagged.has(s.id)) continue;
    const reason = built.judged.has(s.id) ? 'normal' : (present.has(s.id) ? null : 'gone');
    if (!reason) continue;
    cleared += 1;
    writes.push({ ref: s.ref, data: { active: false, clearedDay: day, clearReason: reason, updatedAt: FV.serverTimestamp() }, merge: true });
  }
  const flagRefs = built.flags.map((f) => flagCol.doc(f.productId));
  const flagSnaps = flagRefs.length ? await db.getAll(...flagRefs) : [];
  built.flags.forEach((f, i) => {
    const snap = flagSnaps[i];
    const data = { ...f, active: true, lastDay: day, updatedAt: FV.serverTimestamp() };
    if (!snap || !snap.exists) Object.assign(data, { status: 'open', firstDay: day, episodeDay: day, createdAt: FV.serverTimestamp() });
    else if (snap.get('active') !== true) Object.assign(data, { episodeDay: day, clearedDay: FV.delete(), clearReason: FV.delete() });
    writes.push({ ref: flagRefs[i], data, merge: true });
  });

  const flagWrites = writes.length - flagStart;
  if (flagWrites > WRITE_CHUNK) {
    log({ action: 'flags', result: 'over_one_batch', errorCode: 'SM_PRICE_INDEX_FLAGS_OVER_BATCH', writes: flagWrites, limit: WRITE_CHUNK });
  }
  for (const [from, to] of [[flagStart, writes.length], [0, flagStart]]) {
    for (let i = from; i < to; i += WRITE_CHUNK) {
      const batch = db.batch();
      for (const w of writes.slice(i, Math.min(i + WRITE_CHUNK, to))) {
        if (w.del) batch.delete(w.ref);
        else if (w.merge) batch.set(w.ref, w.data, { merge: true });
        else batch.set(w.ref, w.data);
      }
      await batch.commit();
    }
  }
  return { day, rule, catalogDocs: prodSnap.size, ...built.stats, regions: regionIds.length, groups: Object.keys(built.groups).length,
    flags: built.flags.length, cleared, writes: writes.length, durationMs: Date.now() - t0 };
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
  MODULE, INDEX, DAYS, GROUPS, FLAGS, CONFIG_DOC, SCHEDULE, SCHEMA, DEFAULTS, MAX_ROWS, INDEX_RULES, APP_CATALOG_LIMIT, PRODUCT_FIELDS,
  configOf, dayKeyOf, addDays, groupUnitsOf, basisOf, medianX2, isOutlier, varietyIdOf, minOrderMilliOf, orderableNow, farmerClosedFor,
  ruleKeyOf, buildIndex, withHistory, runPriceIndex, attachSmPriceIndex,
};
