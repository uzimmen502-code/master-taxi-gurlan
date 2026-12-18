/**
 * «AVA AI — Ақлли нарх қидируви», 1-босқич (эга 2026-11-17, CONFIRMED).
 *
 * НИМА: фойдаланувчи ёзган матн бўйича AVA бозорларидаги таклифлар рўйхати — ҳар бирида маҳсулот нархи +
 *   харидор жойигача етказиш нархи = жами; ЖАМИ бўйича тартибланади.
 * МАНБАЛАР (фақат AVA, ташқи платформа ЙЎҚ):
 *   - `tv_shop_items` — бозор эълонлари ва Аралаш ўз дўкони маҳсулотлари («чакана»);
 *   - `wholesale_products` — Улгуржи (Хитой `market == 'china'` КИРМАЙДИ; «улгуржи», MOQ/қадоқ маълумоти билан).
 * ҚИДИРУВ: мавжуд сервер `searchTokens` (tv_shop_items — `market_search_tokens.js`; wholesale — илова ёзган
 *   `AdSearchText.buildTokens`). Сўров сўзлари АЙНАН ўша нормализация (`market_search_tokens.words/toLatin/
 *   toCyrillic`) билан, `array-contains-any`. Қатъий мослаштириш йўқ — бир нечта мос таклиф. LLM ЙЎҚ (1-босқич:
 *   оддий токен қидируви); нарх/етказиш ҳисоби — фақат шу детерминистик код.
 * ЕТКАЗИШ (нарх ўйлаб топилмайди — тариф йўқ/тўлиқ эмас бўлса `delivery.fee = null` + `reason`):
 *   - ШУ ТУМАН (чакана ҳам, улгуржи ҳам — эга 2026-11-17, CONFIRMED): бизнес буюртмаларининг МАВЖУД маҳаллий тарифи (`settings/restaurant_delivery`,
 *     `restaurant_delivery_tariff.js` соф функциялари — quoteBusinessOrder билан БИТТА манба). Масофа — тўғри чизиқ ×
 *     тарифдаги `roadFactor` (quoteBusinessOrder'нинг маршрутсиз «estimate» йўли; ҳар таклиф учун Directions API
 *     чақирилмайди — нарх 37). Вазнга боғлиқ эмас.
 *   - БОШҚА ТУМАН/ВИЛОЯТ (чакана ва улгуржи): AVA Logistics зона тарифи — ФАОЛ версия (`module_tariffs/logistics`
 *     кўрсаткичи → `logistics_v{N}`, status active; админ «AVA Logistics → Тариф» да фаоллаштирган). Ҳисоб —
 *     `logistics_tariff.js` (= functions_demand/core/tariff.js нусхаси, паритет тести) `quoteParcel`, Улгуржи
 *     буюртмасидаги каби `dimsOptional` + `declaredValue = товар суммаси`.
 *     ФАРҚ (эгага маълум қилинди): ҳақиқий Улгуржи буюртмаси (`quoteWholesaleOrder`, ЎЗГАРТИРИЛМАДИ) шу туманда ҳам
 *     зона тарифини олади — қидирувдаги маҳаллий нарх буюртмадагидан фарқ қилиши мумкин.
 *   - Вазн: маҳсулотда `unitWeightG` (tv_shop_items — ихтиёрий «тахминий вазн», Улгуржида — мавжуд майдон) бўлса аниқ
 *     поғона; бўлмаса энг кичик поғона (1 г) → «≈ X сўмдан» (`fromPrice: true`).
 *   - Якуний нарх ҲАР ДОИМ буюртма пайтида серверда (мавжуд буюртма занжирлари ўзгармайди).
 * РЕКЛАМА: `boostUntil` тартибга ТАЪСИР ҚИЛМАЙДИ — фақат `sponsored: true` белгиси (PROPOSED).
 * ЖАМИ: чакана — 1 бирлик; улгуржи — минимал буюртма (MOQ) миқдори (CONFIRMED, эга 2026-11-17).
 *
 * AVA СУПЕРМАРКЕТ (эга 2026-12-18 «супермаркетни ҳам қўш») — учинчи манба `platform_products`, ФАҚАТ сўралса
 *   (`includeSupermarket: true` — янги илова; эски APK 148 SM таклифини чакана экранида очарди, AI `price.compare`'да
 *   ўз SM йўли бор — иккаласига ҳам жавоб ўзгармайди, 26-банд). Қоидалар — Супермаркетнинг ЎЗ функциялари (7-банд):
 *   - дарвоза: supermarket.supermarketGate (модул 'supermarket', оддий харидор); `settings/app` етказиш % йўқ → манба ёпиқ;
 *   - сотувда: sm_price_index.orderableOffer (намуна/ўчирилган эмас, offerSellable, қолдиқ ≥ энг кам миқдор) +
 *     farmerClosedFor (деҳқон режими ҳамма учун очиқ бўлмаса шартномали таклиф йўқ; шартнома ЖОНЛИ ўқилади);
 *   - вилоят: placeSupermarketOrder OFFER_REGION_MISMATCH (sm_offers.regionAllows), харидор хизмат вилояти —
 *     geo_districts (сервер) + settings/sm_service_regions (sm_partners.serviceRegionOf); шартномали деҳқон қатори —
 *     хўжалик вилояти харидорникига тенг (REGION_NOT_SERVED);
 *   - нарх: supermarket.buyerPriceOf (AVA устамаси билан, SM карточкаси кўрсатгани); миқдор — энг кам буюртма
 *     (sm_price_index.minOrderMilliOf); товар суммаси ва етказиш ҳақи — supermarket.priceSupermarketOrder (буюртма
 *     функциясининг ўзи, битта қатор): ҳақ = товар × platformDeliveryFeePercent (деҳқон қатори — feeBps). Ҳақ товар
 *     суммасининг фоизи — битта маҳсулот учун аниқ ҳисобланади (саватда фақат яхлитлаш фарқи); тортиладиган товар —
 *     `weighed: true` (тахминий). Бирлик нархи — sm_price_index.basisOf (иловадаги SmOffer.unitPriceOfPack формуласи).
 *   - махфийлик (оферта 10-банди): ҳамкор исми/телефони/манзили ЙЎҚ — `sellerName: ''`, `ownerPhone: null`.
 */
'use strict';

const crypto = require('crypto');
const searchText = require('./market_search_tokens');
const localTariff = require('./restaurant_delivery_tariff');
const zoneTariff = require('./logistics_tariff');
const platformPricing = require('./platform_pricing');
const { isLargeDeliveryLine } = require('./business_orders');
const sm = require('./supermarket');
const smIndex = require('./sm_price_index');
const smPartners = require('./sm_partners');
const farmerDirect = require('./sm_farmer_direct');
const { feeConfigFromApp } = require('./platform_delivery_fee');
// ava_ai/domain/sm_offers.js бу модулни (parseQuery) талаб қилади — айланма require бўлмаслиги учун кеч юкланади.
let smOffersMod = null;
const smOffers = () => smOffersMod || (smOffersMod = require('./ava_ai/domain/sm_offers'));

const RETAIL = 'retail';
const WHOLESALE = 'wholesale';
const SUPERMARKET = 'supermarket';
const SRC_RETAIL = 'tv_shop_items';
const SRC_WHOLESALE = 'wholesale_products';
const SRC_SUPERMARKET = 'platform_products';
const MARKET_CHINA = 'china';
/** SM манбаи ҳолати (жавобдаги `supermarketStatus`). */
const SM_STATUS = Object.freeze({
  NOT_REQUESTED: 'not_requested',
  OK: 'ok',
  MODULE_CLOSED: 'module_closed',
  TARIFF_NOT_CONFIGURED: 'tariff_not_configured',
});
/** Ҳужжат id сифатида ишлатиладиган сотувчи id (sm_farmer_contracts/{sellerId}). */
const DOC_ID_RE = /^[A-Za-z0-9_-]{1,128}$/;
/** Тортиш ушлаб туриши қидирувда ҳисобланмайди (у вақтинча ушлаш, нарх эмас). */
const NO_HOLD = Object.freeze({ bps: 0, rounding: sm.HOLD_ROUNDING });

const MAX_QUERY_CHARS = 100;
const MAX_QUERY_WORDS = 4;
/** Firestore `array-contains-any` чегараси 30. */
const MAX_QUERY_TOKENS = 30;
const FETCH_LIMIT_DEFAULT = 60;
const FETCH_LIMIT_MAX = 100;
const RESULT_LIMIT_DEFAULT = 30;
const MAX_UNIT_WEIGHT_G = 10000000; // firestore.rules wholesale/tv_shop_items unitWeightG чегараси билан бир хил
const MAX_PRICE = 999999999;
const GEO_ID_RE = /^[A-Za-z0-9_-]{1,64}$/;
const PHONE_RE = /^998\d{9}$/;
/** Нарх кўрсатилмайдиган бирликлар: келишилади. */
const NON_PRICED_UNITS = Object.freeze(['negotiable']);
const FROM_UNITS = Object.freeze(['from']);

const REASONS = Object.freeze({
  TARIFF_NOT_ACTIVE: 'tariff_not_active',
  LOCAL_TARIFF_MISSING: 'local_tariff_missing',
  ZONE_NOT_FOUND: 'zone_not_found',
  BUYER_LOCATION_MISSING: 'buyer_location_missing',
  SELLER_LOCATION_MISSING: 'seller_location_missing',
  DELIVERY_TOO_FAR: 'delivery_too_far',
  DELIVERY_QUOTE_REQUIRED: 'delivery_quote_required',
  TARIFF_ERROR: 'tariff_error',
});

const isInt = (n) => typeof n === 'number' && Number.isInteger(n);
const isPosInt = (n) => isInt(n) && n > 0;
const str = (v, max = 200) => (typeof v === 'string' ? v.trim().slice(0, max) : '');

function validLatLng(lat, lng) {
  return typeof lat === 'number' && typeof lng === 'number' && Number.isFinite(lat) && Number.isFinite(lng)
    && Math.abs(lat) <= 90 && Math.abs(lng) <= 180 && !(lat === 0 && lng === 0);
}

function msOf(v) {
  if (!v) return 0;
  if (typeof v.toMillis === 'function') return v.toMillis();
  if (v instanceof Date) return v.getTime();
  const n = Number(v);
  return Number.isFinite(n) ? n : 0;
}

// ─────────────────────────────────────────────────────────────────────────
// СЎРОВ
// ─────────────────────────────────────────────────────────────────────────

/**
 * Матн → сўзлар (≤4) ва `array-contains-any` токенлари (асл + лотин + кирилл, ≤30).
 * Нормализация — `market_search_tokens.js` (= илова `AdSearchText`).
 * @returns {{words: string[][], tokens: string[]}} words[i] — i-сўзнинг вариантлари
 */
function parseQuery(text) {
  const raw = String(text == null ? '' : text).slice(0, MAX_QUERY_CHARS);
  const seen = new Set();
  const words = [];
  for (const w of searchText.words(raw)) {
    if (seen.has(w)) continue;
    seen.add(w);
    const variants = [...new Set([w, searchText.toLatin(w), searchText.toCyrillic(w)]
      .filter((v) => v.length >= 2))];
    words.push(variants);
    if (words.length >= MAX_QUERY_WORDS) break;
  }
  const tokens = [];
  for (const vs of words) for (const v of vs) if (!tokens.includes(v) && tokens.length < MAX_QUERY_TOKENS) tokens.push(v);
  return { words, tokens };
}

/** Ҳужжат сўзга мос: токенлардан бири вариант ёки сарлавҳада қисм сифатида бор. */
function wordMatches(variants, docTokens, titleLower) {
  for (const v of variants) {
    if (docTokens.has(v)) return true;
    if (titleLower && titleLower.includes(v)) return true;
  }
  return false;
}

/** Нечта сўз мос келди (0..words.length). */
function matchCount(words, doc) {
  const tokens = new Set(Array.isArray(doc.searchTokens) ? doc.searchTokens.map(String) : []);
  const title = searchText.foldMarks(doc.title || '');
  let n = 0;
  for (const vs of words) if (wordMatches(vs, tokens, title)) n += 1;
  return n;
}

// ─────────────────────────────────────────────────────────────────────────
// ТАКЛИФЛАР (соф)
// ─────────────────────────────────────────────────────────────────────────

function validWeight(v) {
  return isPosInt(v) && v <= MAX_UNIT_WEIGHT_G ? v : null;
}

/**
 * Чакана таклиф (`tv_shop_items`). Нархсиз/хизмат/келишилади/нофаол → null.
 * Фақат ҳақиқий бутун нарх (18-қоида — ҳужжатни эгаси ёзади).
 */
function retailOfferFrom(id, d, nowMs) {
  if (!d || typeof d !== 'object') return null;
  // Тилла бозори (эга 2026-12-18): сават/тўлов ЙЎҚ, эълон фақат ўз бозорида (D3/D12) — нарх қидирувига кирмайди.
  if (d.market === 'gold') return null;
  const hasMarket = typeof d.market === 'string' && d.market !== '';
  const status = hasMarket ? String(d.status == null ? '' : d.status) : String(d.status || 'active');
  if (status !== 'active') return null;
  if (d.blockedByParent === true) return null;
  if (String(d.kind || 'product') !== 'product') return null;
  const priceUnit = typeof d.priceUnit === 'string' ? d.priceUnit : '';
  if (NON_PRICED_UNITS.includes(priceUnit)) return null;
  const price = d.price;
  if (!isPosInt(price) || price > MAX_PRICE) return null;
  const exp = msOf(d.expiresAt);
  if (exp && exp <= nowMs) return null;
  const photos = Array.isArray(d.photoUrls) ? d.photoUrls.filter((u) => typeof u === 'string') : [];
  return {
    id,
    source: SRC_RETAIL,
    kind: RETAIL,
    title: str(d.title, 120),
    photoUrl: str(d.photoUrl, 500) || photos[0] || '',
    sellerName: str(d.ownerName, 80),
    ownerPhone: str(d.ownerPhone, 20),
    businessId: str(d.businessId, 128),
    market: hasMarket ? d.market : '',
    category: typeof d.category === 'string' ? d.category : '',
    districtId: str(d.districtId, 64),
    regionId: str(d.regionId, 64),
    price,
    priceUnit,
    priceFrom: FROM_UNITS.includes(priceUnit),
    qty: 1,
    goodsTotal: price,
    unitWeightG: validWeight(d.unitWeightG),
    dims: null,
    listedAt: msOf(d.createdAt) || null,
    sponsored: msOf(d.boostUntil) > nowMs,
  };
}

/** Қадоқлар (ёки қадоқсиз маҳсулот) ичидан энг арзон минимал буюртма. */
function cheapestWholesaleOption(d) {
  const opts = [];
  const productMoq = isPosInt(d.minOrderQty) ? d.minOrderQty : 1;
  const packs = Array.isArray(d.packs) ? d.packs.filter((p) => p && typeof p === 'object') : [];
  const sources = packs.length
    ? packs.map((p) => ({ label: str(p.label, 40), tiers: p.priceTiers, w: p.unitWeightG, dims: p.unitDims, moqField: isPosInt(p.minOrderQty) ? p.minOrderQty : 1 }))
    : [{ label: '', tiers: d.priceTiers, w: d.unitWeightG, dims: d.unitDims, moqField: productMoq }];
  for (const s of sources) {
    const tiers = platformPricing.cleanTiers(s.tiers);
    if (!tiers.length) continue;
    const moq = Math.max(s.moqField, tiers[0].minQty);
    let unitPrice = tiers[0].price;
    for (const t of tiers) { if (moq >= t.minQty) unitPrice = t.price; else break; }
    const goodsTotal = unitPrice * moq;
    if (!Number.isSafeInteger(goodsTotal)) continue;
    opts.push({ label: s.label, unitPrice, moq, goodsTotal, unitWeightG: validWeight(s.w), dims: validDims(s.dims) });
  }
  opts.sort((a, b) => a.goodsTotal - b.goodsTotal || a.unitPrice - b.unitPrice);
  return { best: opts[0] || null, packsCount: packs.length };
}

function validDims(raw) {
  if (!raw || typeof raw !== 'object') return null;
  const d = { l: raw.l, w: raw.w, h: raw.h };
  return [d.l, d.w, d.h].every((x) => isInt(x) && x >= 1 && x <= 1000) ? d : null;
}

/** Улгуржи таклиф (`wholesale_products`, Хитойсиз). */
function wholesaleOfferFrom(id, d) {
  if (!d || typeof d !== 'object') return null;
  if (String(d.status || '') !== 'active') return null;
  if (String(d.market || '') === MARKET_CHINA) return null;
  const { best, packsCount } = cheapestWholesaleOption(d);
  if (!best || best.unitPrice > MAX_PRICE) return null;
  const images = Array.isArray(d.imageUrls) ? d.imageUrls.filter((u) => typeof u === 'string') : [];
  return {
    id,
    source: SRC_WHOLESALE,
    kind: WHOLESALE,
    title: str(d.title, 120),
    photoUrl: images[0] || '',
    sellerName: str(d.sellerCompanyName, 80),
    ownerPhone: str(d.sellerId, 20),
    businessId: '',
    market: '',
    category: '',
    districtId: str(d.districtId, 64),
    regionId: '',
    price: best.unitPrice,
    priceUnit: '',
    unit: str(d.unit, 20) || 'дона',
    priceFrom: false,
    qty: best.moq,
    moq: best.moq,
    packLabel: best.label,
    packsCount,
    goodsTotal: best.goodsTotal,
    unitWeightG: best.unitWeightG,
    dims: best.moq === 1 ? best.dims : null,
    listedAt: msOf(d.publishedAt) || msOf(d.createdAt) || null,
    sponsored: false,
  };
}

/**
 * SM таклифи деҳқон шартлари билан сотиладими (placeSupermarketOrder: planFarmerOrder + кучдаги шартнома).
 * ctx.contracted — шартномаси бугун кучдаги ҳамкор калитлари.
 */
function smFarmerLine(id, d, ctx) {
  return farmerDirect.planFarmerOrder([{ productId: id }], { [id]: d }, ctx.farmer || null, ctx.contracted || new Set()).farmer;
}

/**
 * Супермаркет таклифи (`platform_products`) — ОДДИЙ харидор ҲОЗИР буюртма қила оладигани, акс ҳолда null.
 * ctx: { feeConfig (settings/app), farmer (farmerSettingsOf | null), contracted: Set<partnerKey>, farmRegions:
 *   Map<partnerKey, хизмат вилояти>, buyerRegionId (хизмат вилояти), groupUnits: {groupId: unit} }.
 * Қоидалар буюртма йўлиники (файл бошидаги изоҳ); товар суммаси ва ҳақ — priceSupermarketOrder.
 */
function supermarketOfferFrom(id, d, ctx) {
  if (!id || !ctx || !ctx.feeConfig || !smIndex.orderableOffer(d)) return null;
  const price = sm.buyerPriceOf(d);
  if (!isPosInt(price) || price > MAX_PRICE) return null;
  if (!smOffers().regionAllows(d, ctx.buyerRegionId || '')) return null;
  if (smIndex.farmerClosedFor(d, ctx.farmer || null, ctx.contracted || new Set())) return null;
  const farmerLine = smFarmerLine(id, d, ctx);
  if (farmerLine) {
    // Вилоят ичида етказиш — AVA курьери: хўжалик хизмат вилояти харидорникига тенг (буюртмада REGION_NOT_SERVED).
    const farm = ctx.farmRegions instanceof Map ? ctx.farmRegions.get(d.smPartnerKey) : '';
    if (!ctx.buyerRegionId || farm !== ctx.buyerRegionId) return null;
  }
  const qMilli = smIndex.minOrderMilliOf(d);
  const priced = sm.priceSupermarketOrder({
    items: [{ productId: id, qMilli }],
    products: { [id]: { ...d, price } },
    feeBp: farmerLine ? { bp: ctx.feeConfig.bps, farmerBp: ctx.farmer.feeBps } : ctx.feeConfig.bps,
    hold: NO_HOLD,
    farmerIds: farmerLine ? new Set([id]) : new Set(),
  });
  if (!priced.ok || !Number.isSafeInteger(priced.goods) || !Number.isSafeInteger(priced.fee)) return null;
  // Бирлик: таклифники, йўқ бўлса гуруҳники (basisOf / илова SmOffer каби); номаълум — буюртма қатори бирлиги.
  const own = (o, k) => (o && Object.prototype.hasOwnProperty.call(o, k) && typeof o[k] === 'string' ? o[k] : '');
  const groupUnit = own(ctx.groupUnits, d.smGroupId);
  const basis = smIndex.basisOf(d, groupUnit, price);
  const baseUnit = (typeof d.unit === 'string' ? d.unit.trim() : '') || groupUnit;
  const unit = sm.UNITS.includes(baseUnit) ? baseUnit : priced.lines[0].smUnit;
  const images = Array.isArray(d.imageUrls) ? d.imageUrls.filter((u) => typeof u === 'string' && u) : [];
  return {
    id,
    source: SRC_SUPERMARKET,
    kind: SUPERMARKET,
    title: str(d.name, 120),
    photoUrl: images[0] || str(d.imageUrl, 500),
    // Махфийлик (оферта 10-банди): харидор SM карточкасида ҳамкор исми/телефони кўрсатилмайди.
    sellerName: '',
    ownerPhone: null,
    businessId: '',
    market: '',
    category: '',
    districtId: '',
    regionId: str(d.smRegionId, 64),
    smGroupId: str(d.smGroupId, 64),
    price,
    priceUnit: '',
    unit,
    priceFrom: false,
    qty: qMilli / 1000,
    qtyMilli: qMilli,
    packLabel: str(d.packLabel, 40),
    goodsTotal: priced.goods,
    unitPrice: basis.skip ? null : { unit: basis.u, price: basis.p },
    weighed: d.weighed === true,
    unitWeightG: null,
    dims: null,
    listedAt: msOf(d.createdAt) || null,
    sponsored: false,
    delivery: {
      method: SUPERMARKET, fee: priced.fee, fromPrice: false, reason: null, tariffVersion: ctx.feeConfig.version || null,
    },
  };
}

// ─────────────────────────────────────────────────────────────────────────
// ЕТКАЗИШ (соф)
// ─────────────────────────────────────────────────────────────────────────

/**
 * Маҳаллий (шу туман) — бизнес буюртмаси тарифи, маршрутсиз баҳолаш.
 * @returns {{fee:number|null, reason:string|null, method:'local', tariffVersion:number|null, distanceMeters?:number}}
 */
function localDelivery({ tariffDoc, from, to, now }) {
  const base = { method: 'local', fromPrice: false, tariffVersion: null };
  if (!from || !validLatLng(from.lat, from.lng)) return { ...base, fee: null, reason: REASONS.SELLER_LOCATION_MISSING };
  if (!to || !validLatLng(to.lat, to.lng)) return { ...base, fee: null, reason: REASONS.BUYER_LOCATION_MISSING };
  const prices = localTariff.resolveDeliveryPrices(tariffDoc, localTariff.resolveRegionKey(from.lat, from.lng));
  if (!prices) return { ...base, fee: null, reason: REASONS.LOCAL_TARIFF_MISSING };
  const straight = localTariff.haversineMeters(from.lat, from.lng, to.lat, to.lng);
  const distanceMeters = Math.round((straight * prices.roadFactorPermille) / 1000);
  if (distanceMeters > prices.maxKm * 1000) {
    return { ...base, fee: null, reason: REASONS.DELIVERY_TOO_FAR, tariffVersion: prices.version };
  }
  const night = localTariff.isNightAt(now, prices.nightStartH, prices.nightEndH);
  const r = localTariff.computeDeliveryFee({ distanceMeters, prices, night });
  return { ...base, fee: r.fee, reason: null, tariffVersion: prices.version, distanceMeters };
}

/**
 * Зона тарифи (фаол версия). Вазн йўқ → энг кичик поғона, `fromPrice: true`.
 * @returns {{fee:number|null, reason:string|null, method:'zone', fromPrice:boolean, tariffVersion:number|null}}
 */
function zoneDelivery({ tariff, origin, dest, offer }) {
  const base = { method: 'zone', fromPrice: false, tariffVersion: tariff ? tariff.version || null : null };
  if (!tariff) return { ...base, fee: null, reason: REASONS.TARIFF_NOT_ACTIVE };
  if (!origin || !origin.regionId) return { ...base, fee: null, reason: REASONS.SELLER_LOCATION_MISSING };
  if (!dest || !dest.regionId) return { ...base, fee: null, reason: REASONS.BUYER_LOCATION_MISSING };
  const known = isPosInt(offer.unitWeightG) && Number.isSafeInteger(offer.unitWeightG * offer.qty);
  const parcel = {
    actualWeightG: known ? offer.unitWeightG * offer.qty : 1,
    ...(known && offer.dims ? { lengthCm: offer.dims.l, widthCm: offer.dims.w, heightCm: offer.dims.h } : {}),
    declaredValue: offer.goodsTotal,
  };
  try {
    const q = zoneTariff.quoteParcel(tariff, parcel,
      { regionId: origin.regionId, districtId: origin.districtId || '' },
      { regionId: dest.regionId, districtId: dest.districtId || '' },
      { dimsOptional: true });
    return { ...base, fee: q.customerPrice, reason: null, fromPrice: !known, tariffVersion: q.tariffVersion };
  } catch (e) {
    const reason = (e && e.details && e.details.reason) || REASONS.TARIFF_ERROR;
    return { ...base, fee: null, reason };
  }
}

/**
 * Таклифга етказиш усулини танлаш (эга 2026-11-17):
 *   шу туман → маҳаллий, бошқа туман/вилоят → зона (чакана ва улгуржи бир хил); катта маиший техника → нарх сўрови.
 */
function deliveryFor({ offer, seller, buyer, tariffDoc, tariff, now }) {
  if (offer.kind === RETAIL && isLargeDeliveryLine({ market: offer.market, category: offer.category })) {
    return { method: null, fee: null, fromPrice: false, tariffVersion: null, reason: REASONS.DELIVERY_QUOTE_REQUIRED };
  }
  const sellerDistrict = (seller && seller.districtId) || '';
  if (!sellerDistrict && !(seller && seller.regionId)) {
    return { method: null, fee: null, fromPrice: false, tariffVersion: null, reason: REASONS.SELLER_LOCATION_MISSING };
  }
  if (sellerDistrict && sellerDistrict === buyer.districtId) {
    return localDelivery({ tariffDoc, from: seller, to: buyer, now });
  }
  return zoneDelivery({ tariff, origin: seller, dest: buyer, offer });
}

/**
 * Тартиб: етказиш нархи бор (жами) — жами бўйича ўсиш; кейин етказиш нархи йўқлар — товар суммаси бўйича.
 * Тенгликда: тўлиқ мос (кўпроқ сўз) олдин, кейин янгироқ. Реклама (`sponsored`) ИШТИРОК ЭТМАЙДИ.
 */
function rankOffers(offers) {
  return offers.slice().sort((a, b) => {
    const ah = a.total != null; const bh = b.total != null;
    if (ah !== bh) return ah ? -1 : 1;
    const av = ah ? a.total : a.goodsTotal; const bv = bh ? b.total : b.goodsTotal;
    if (av !== bv) return av - bv;
    if ((b.matched || 0) !== (a.matched || 0)) return (b.matched || 0) - (a.matched || 0);
    return (b.listedAt || 0) - (a.listedAt || 0);
  });
}

/** Мижозга қайтариладиган шакл (ички майдонлар/координаталар йўқ; ZONE номи кўрсатилмайди — 45). */
function publicOffer(o) {
  const out = {
    id: o.id,
    source: o.source,
    kind: o.kind,
    title: o.title,
    photoUrl: o.photoUrl,
    sellerName: o.sellerName,
    ownerPhone: o.ownerPhone,
    businessId: o.businessId || null,
    sellerDistrictId: o.sellerDistrictId || o.districtId || null,
    sellerRegionId: o.sellerRegionId || o.regionId || null,
    price: o.price,
    priceUnit: o.priceUnit || '',
    priceFrom: !!o.priceFrom,
    unit: o.unit || null,
    qty: o.qty,
    moq: o.moq || null,
    packLabel: o.packLabel || null,
    packsCount: o.packsCount || 0,
    goodsTotal: o.goodsTotal,
    delivery: {
      fee: o.delivery.fee,
      method: o.delivery.method,
      fromPrice: !!o.delivery.fromPrice,
      estimate: true,
      reason: o.delivery.reason,
      tariffVersion: o.delivery.tariffVersion,
    },
    total: o.total,
    totalFrom: o.total != null && (!!o.delivery.fromPrice || !!o.priceFrom),
    listedAt: o.listedAt,
    sponsored: !!o.sponsored,
    matchedAll: !!o.matchedAll,
  };
  // Супермаркет майдонлари (эга 2026-12-18) — ФАҚАТ SM таклифида: чакана/улгуржи шакли ўзгармайди (ava_ai_tools тести).
  if (o.kind === SUPERMARKET) {
    Object.assign(out, { smGroupId: o.smGroupId || null, qtyMilli: o.qtyMilli || null, unitPrice: o.unitPrice || null, weighed: !!o.weighed });
  }
  return out;
}

// ─────────────────────────────────────────────────────────────────────────
// FIRESTORE
// ─────────────────────────────────────────────────────────────────────────

function createPriceSearch({ db, now = () => new Date() }) {
  async function getAllMap(refs) {
    if (!refs.length) return new Map();
    const snaps = await db.getAll(...refs);
    return new Map(snaps.map((s) => [s.ref.path, s.exists ? (s.data() || {}) : null]));
  }

  /** Туман → вилоят (`geo_districts/{id}.regionId`) — сервер манбаси, клиент вилояти ишлатилмайди. */
  async function regionsFor(districtIds) {
    const ids = [...new Set(districtIds.filter((x) => x && GEO_ID_RE.test(x)))];
    const m = await getAllMap(ids.map((id) => db.collection('geo_districts').doc(id)));
    const out = new Map();
    for (const id of ids) {
      const d = m.get(`geo_districts/${id}`);
      if (d && typeof d.regionId === 'string' && d.regionId) out.set(id, d.regionId);
    }
    return out;
  }

  async function fetchCandidates(tokens, limit) {
    const [retailSnap, wsSnap] = await Promise.all([
      db.collection(SRC_RETAIL)
        .where('status', '==', 'active')
        .where('searchTokens', 'array-contains-any', tokens)
        .orderBy('createdAt', 'desc')
        .limit(limit)
        .get(),
      // Индекс керак эмас (тенглик + array-contains-any, тартибсиз — бир майдонли индекслар бирлашади).
      db.collection(SRC_WHOLESALE)
        .where('status', '==', 'active')
        .where('searchTokens', 'array-contains-any', tokens)
        .limit(limit)
        .get(),
    ]);
    return { retail: retailSnap.docs, wholesale: wsSnap.docs };
  }

  /**
   * SM манбаи контексти: дарвоза (оддий харидор), етказиш %, хизмат вилояти, деҳқон созламаси. 3 ўқиш + дарвоза
   * (module_gate кэши 60 с: module_defaults, geo_district_modules; uid бўлса users ҳужжати).
   */
  async function supermarketContext({ uid, buyer, nowMs }) {
    const [gate, appSnap, srSnap, farmerSnap] = await Promise.all([
      sm.supermarketGate(db, { uid: uid || '', districtId: buyer.districtId, requireDistrict: true, nowMs, role: 'user' }),
      db.collection('settings').doc('app').get(),
      db.collection(smPartners.SERVICE_REGIONS_DOC[0]).doc(smPartners.SERVICE_REGIONS_DOC[1]).get(),
      db.collection(farmerDirect.SETTINGS_DOC[0]).doc(farmerDirect.SETTINGS_DOC[1]).get(),
    ]);
    const feeConfig = feeConfigFromApp(appSnap.exists ? appSnap.data() : {});
    const serviceRegions = smPartners.serviceRegionsOf(srSnap.exists ? srSnap.data() : null);
    let status = SM_STATUS.OK;
    if (!gate.allowed) status = SM_STATUS.MODULE_CLOSED;
    else if (!feeConfig) status = SM_STATUS.TARIFF_NOT_CONFIGURED;
    return {
      status,
      feeConfig,
      serviceRegions,
      farmer: farmerDirect.farmerSettingsOf(farmerSnap.exists ? farmerSnap.data() : null),
      buyerRegionId: smPartners.serviceRegionOf(buyer.districtId, buyer.regionId, serviceRegions),
      todayKey: sm.tashkentParts(nowMs).dateKey,
    };
  }

  /** SM номзодлари: `smStatus == active` + searchTokens (индекс: smStatus ASC, searchTokens CONTAINS). */
  async function fetchSupermarket(tokens, limit) {
    const snap = await db.collection(SRC_SUPERMARKET)
      .where('smStatus', '==', 'active')
      .where('searchTokens', 'array-contains-any', tokens)
      .limit(limit)
      .get();
    return snap.docs;
  }

  /**
   * Деҳқон гуруҳидаги ҳамкор таклифлари учун шартнома ЖОНЛИ (буюртма йўли каби): {id}/private/partner → sellerId →
   * sm_farmer_contracts/{sellerId}. Фақат шундай номзодлар ўқилади (≤ fetchLimit + турли сотувчилар).
   * → { contracted: Set<partnerKey>, farmRegions: Map<partnerKey, хизмат вилояти>, reads }
   */
  async function farmerContracts(rows, smCtx) {
    const contracted = new Set();
    const farmRegions = new Map();
    const fs = smCtx.farmer;
    const cands = fs ? rows.filter((r) => typeof r.d.smPartnerKey === 'string' && r.d.smPartnerKey
      && farmerDirect.isFarmerGroup(fs, r.d.smGroupId)) : [];
    if (!cands.length) return { contracted, farmRegions, reads: 0 };
    const pm = await getAllMap(cands.map((r) => r.ref.collection('private').doc('partner')));
    const sellerOf = new Map();
    for (const r of cands) {
      const x = pm.get(`${r.ref.path}/private/partner`);
      if (x && x.partnerKey === r.d.smPartnerKey && typeof x.sellerId === 'string' && DOC_ID_RE.test(x.sellerId)) {
        sellerOf.set(r.d.smPartnerKey, x.sellerId);
      }
    }
    const sellers = [...new Set(sellerOf.values())];
    const cm = await getAllMap(sellers.map((id) => db.collection(farmerDirect.CONTRACTS).doc(id)));
    for (const [key, sellerId] of sellerOf) {
      const c = cm.get(`${farmerDirect.CONTRACTS}/${sellerId}`);
      if (!farmerDirect.contractActive(c, smCtx.todayKey)) continue;
      contracted.add(key);
      const pk = (c && c.pickup) || {};
      farmRegions.set(key, smPartners.serviceRegionOf(String(pk.districtId || ''), String(pk.regionId || ''), smCtx.serviceRegions));
    }
    return { contracted, farmRegions, reads: cands.length + sellers.length };
  }

  /**
   * SM таклифлари (соф supermarketOfferFrom). Арзон фильтрлардан кейингина деҳқон шартномаси ва (бирлиги йўқ
   * таклиф бўлса) таксономия ўқилади. → { offers, reads }
   */
  async function supermarketOffers(docs, smCtx, words) {
    const rows = [];
    for (const s of docs) {
      const d = s.data() || {};
      // Арзон фильтр (ўқишсиз): сотувда, нарх, вилоят. Деҳқон шартлари пастда — шартнома ўқилгач.
      if (!smIndex.orderableOffer(d) || !isPosInt(sm.buyerPriceOf(d)) || !smOffers().regionAllows(d, smCtx.buyerRegionId)) continue;
      rows.push({ id: s.id, ref: s.ref, d });
    }
    const fc = await farmerContracts(rows, smCtx);
    let reads = fc.reads;
    let groupUnits = {};
    if (rows.some((r) => !(typeof r.d.unit === 'string' && r.d.unit.trim()))) {
      const tax = await db.collection(sm.TAXONOMY_DOC[0]).doc(sm.TAXONOMY_DOC[1]).get();
      groupUnits = smIndex.groupUnitsOf(tax.exists ? tax.data() : null);
      reads += 1;
    }
    const ctx = {
      feeConfig: smCtx.feeConfig, buyerRegionId: smCtx.buyerRegionId, farmer: smCtx.farmer, contracted: fc.contracted, farmRegions: fc.farmRegions, groupUnits,
    };
    const offers = [];
    for (const r of rows) {
      const o = supermarketOfferFrom(r.id, r.d, ctx);
      // Мослик: сақланган searchTokens (offerSearchTokens — ном, нав, гуруҳ + синоним, бўлим) + таклиф номи.
      if (o) offers.push({ ...o, matched: matchCount(words, { searchTokens: r.d.searchTokens, title: r.d.name }) });
    }
    return { offers, reads };
  }

  /** Сотувчи жойи: объект / ўз дўкони (аниқ private → тахминий area → эски pickup) / улгуржи сотувчи. */
  async function sellerPoints(offers) {
    const refs = [];
    const want = (ref) => { if (!refs.some((r) => r.path === ref.path)) refs.push(ref); };
    for (const o of offers) {
      if (o.kind === WHOLESALE) {
        if (PHONE_RE.test(o.ownerPhone)) want(db.collection('wholesale_sellers').doc(o.ownerPhone));
      } else if (o.businessId) {
        want(db.collection('businesses').doc(o.businessId));
      } else if (PHONE_RE.test(o.ownerPhone)) {
        const shop = db.collection('tv_shops').doc(o.ownerPhone);
        want(shop);
        want(shop.collection('private').doc('pickup'));
      }
    }
    const m = await getAllMap(refs);
    const points = new Map();
    for (const o of offers) {
      let p = null;
      if (o.kind === WHOLESALE) {
        const s = m.get(`wholesale_sellers/${o.ownerPhone}`);
        if (s) p = { lat: s.lat, lng: s.lng, districtId: str(s.districtId, 64) || o.districtId, regionId: str(s.regionId, 64) };
      } else if (o.businessId) {
        const b = m.get(`businesses/${o.businessId}`);
        if (b && String(b.status || 'active') === 'active' && b.online !== true) {
          p = { lat: b.lat, lng: b.lng, districtId: str(b.districtId, 64) || o.districtId, regionId: str(b.regionId, 64) || o.regionId };
        }
      } else {
        const shop = m.get(`tv_shops/${o.ownerPhone}`) || {};
        if (String(shop.status || 'active') === 'blocked') { points.set(o, 'blocked'); continue; }
        const priv = m.get(`tv_shops/${o.ownerPhone}/private/pickup`) || {};
        let lat = null; let lng = null;
        if (validLatLng(priv.lat, priv.lng)) { lat = priv.lat; lng = priv.lng; } else if (validLatLng(shop.areaLat, shop.areaLng)) {
          lat = shop.areaLat; lng = shop.areaLng;
        } else if (validLatLng(shop.pickupLat, shop.pickupLng)) { lat = shop.pickupLat; lng = shop.pickupLng; }
        p = { lat, lng, districtId: o.districtId, regionId: o.regionId };
      }
      points.set(o, p);
    }
    // Вилоят йўқ бўлса — тумандан (сервер манбаси).
    const missing = [...points.values()].filter((p) => p && p !== 'blocked' && !p.regionId && p.districtId).map((p) => p.districtId);
    const reg = await regionsFor(missing);
    for (const p of points.values()) if (p && p !== 'blocked' && !p.regionId && p.districtId) p.regionId = reg.get(p.districtId) || '';
    return points;
  }

  /**
   * @param {{query:string, buyer:{districtId:string, lat?:number, lng?:number}, fetchLimit?:number, resultLimit?:number,
   *   includeSupermarket?:boolean, uid?:string}} p — includeSupermarket: true бўлса AVA Супермаркет ҳам (uid — модул
   *   дарвозаси учун, getSupermarketAccess каби).
   */
  async function search(p) {
    const { words, tokens } = parseQuery(p.query);
    if (!words.length) {
      const e = new Error('query_too_short'); e.code = 'invalid-argument'; e.reason = 'query_too_short'; throw e;
    }
    const nowDate = now();
    const nowMs = nowDate.getTime();
    const buyerDistrict = str(p.buyer && p.buyer.districtId, 64);
    const reg = await regionsFor([buyerDistrict]);
    if (!reg.get(buyerDistrict)) {
      const e = new Error('location_required'); e.code = 'invalid-argument'; e.reason = 'location_required'; throw e;
    }
    const buyer = {
      districtId: buyerDistrict,
      regionId: reg.get(buyerDistrict),
      lat: validLatLng(p.buyer.lat, p.buyer.lng) ? p.buyer.lat : null,
      lng: validLatLng(p.buyer.lat, p.buyer.lng) ? p.buyer.lng : null,
    };
    const fetchLimit = Math.min(Math.max(isPosInt(p.fetchLimit) ? p.fetchLimit : FETCH_LIMIT_DEFAULT, 1), FETCH_LIMIT_MAX);
    const resultLimit = Math.min(Math.max(isPosInt(p.resultLimit) ? p.resultLimit : RESULT_LIMIT_DEFAULT, 1), FETCH_LIMIT_MAX);

    // SM: контекст (дарвоза ёпиқ / ҳақ созланмаган — сўров ҳам йўқ) чакана/улгуржи сўровлари билан параллел.
    const wantSm = p.includeSupermarket === true;
    const smPart = wantSm
      ? supermarketContext({ uid: str(p.uid, 128), buyer, nowMs }).then(async (smCtx) => (
        { smCtx, docs: smCtx.status === SM_STATUS.OK ? await fetchSupermarket(tokens, fetchLimit) : [] }))
      : Promise.resolve(null);
    const [cand, smFetched] = await Promise.all([fetchCandidates(tokens, fetchLimit), smPart]);
    let offers = [];
    for (const s of cand.retail) {
      const o = retailOfferFrom(s.id, s.data() || {}, nowMs);
      if (o) { o.matched = matchCount(words, s.data() || {}); offers.push(o); }
    }
    for (const s of cand.wholesale) {
      const o = wholesaleOfferFrom(s.id, s.data() || {});
      if (o) { o.matched = matchCount(words, s.data() || {}); offers.push(o); }
    }
    const smRes = smFetched && smFetched.docs.length
      ? await supermarketOffers(smFetched.docs, smFetched.smCtx, words)
      : { offers: [], reads: 0 };
    offers.push(...smRes.offers);
    // Ҳамма сўз мос келганлар; бўлмаса — қисман (белгиланади).
    const full = offers.filter((o) => o.matched >= words.length);
    const partial = full.length === 0 && offers.length > 0;
    offers = (partial ? offers : full).map((o) => ({ ...o, matchedAll: !partial }));

    // Улгуржида туман сотувчи ҳужжатидан аниқланади — шу туман эҳтимоли бўлса тариф ўқилади (1 ўқиш).
    const needsLocal = offers.some((o) => o.kind === WHOLESALE || (o.districtId && o.districtId === buyer.districtId));
    const [points, tariffDocSnap, tariff] = await Promise.all([
      // SM таклифининг етказиши супермаркет қоидасида ҳисобланган (сотувчи жойи керак эмас, ҳамкор манзили ўқилмайди).
      sellerPoints(offers.filter((o) => o.kind !== SUPERMARKET)),
      needsLocal ? db.collection('settings').doc('restaurant_delivery').get() : Promise.resolve(null),
      zoneTariff.getActiveTariff(db),
    ]);
    const tariffDoc = tariffDocSnap && tariffDocSnap.exists ? (tariffDocSnap.data() || {}) : {};
    const out = [];
    for (const o of offers) {
      if (o.kind === SUPERMARKET) {
        const total = o.delivery.fee != null && Number.isSafeInteger(o.goodsTotal + o.delivery.fee) ? o.goodsTotal + o.delivery.fee : null;
        out.push({ ...o, sellerDistrictId: null, sellerRegionId: o.regionId || null, total });
        continue;
      }
      const seller = points.get(o);
      if (seller === 'blocked') continue;
      const delivery = seller
        ? deliveryFor({ offer: o, seller, buyer, tariffDoc, tariff, now: nowDate })
        : { method: null, fee: null, fromPrice: false, tariffVersion: null, reason: REASONS.SELLER_LOCATION_MISSING };
      const total = delivery.fee != null && Number.isSafeInteger(o.goodsTotal + delivery.fee) ? o.goodsTotal + delivery.fee : null;
      out.push({ ...o, sellerDistrictId: seller ? seller.districtId : o.districtId, sellerRegionId: seller ? seller.regionId : o.regionId, delivery, total });
    }
    const ranked = rankOffers(out).slice(0, resultLimit).map(publicOffer);
    return {
      offers: ranked,
      partial,
      counts: {
        retailCandidates: cand.retail.length,
        wholesaleCandidates: cand.wholesale.length,
        supermarketCandidates: smFetched ? smFetched.docs.length : 0,
        supermarketReads: smRes.reads,
        returned: ranked.length,
        withDelivery: ranked.filter((x) => x.delivery.fee != null).length,
      },
      zoneTariffVersion: tariff ? tariff.version || null : null,
      zoneTariffActive: !!tariff,
      supermarketStatus: smFetched ? smFetched.smCtx.status : SM_STATUS.NOT_REQUESTED,
    };
  }

  return { search };
}

/** Структуравий log учун uid хеши (телефон log'га чиқмайди — 24, 40-қоида). */
function uidHash(uid) {
  return crypto.createHash('sha256').update(String(uid || '')).digest('hex').slice(0, 10);
}

module.exports = {
  createPriceSearch,
  parseQuery,
  matchCount,
  retailOfferFrom,
  wholesaleOfferFrom,
  supermarketOfferFrom,
  cheapestWholesaleOption,
  localDelivery,
  zoneDelivery,
  deliveryFor,
  rankOffers,
  publicOffer,
  uidHash,
  REASONS,
  RETAIL,
  WHOLESALE,
  SUPERMARKET,
  SRC_SUPERMARKET,
  SM_STATUS,
  MAX_QUERY_CHARS,
  FETCH_LIMIT_DEFAULT,
};
