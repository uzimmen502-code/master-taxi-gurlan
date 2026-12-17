'use strict';

/**
 * AVA LOGISTICS (RELAY) — API (hujjat §7.8; D-3…D-10).
 *
 *   quoteLogisticsOrder      narx (pulsiz), faol tarif bo'yicha
 *   createLogisticsOrder     ORDER + SHIPMENT'lar + sirlar + marshrut v1 + LEG(draft)
 *   acceptLeg                ijrochi LEG'ni oladi — birinchi qabul g'olib
 *   scanHandover             custody: oldi (QR/kod), ATOMAR (7.4)
 *   confirmDelivery          oxirgi LEG → qabul qiluvchi (yetkazish kodi)
 *   cancelLogisticsOrder     custody boshlanmagan bo'lsa — bekor (+ refund_pending)
 *   getShipmentSecrets       QR payload / kodlar (faqat egasi va joriy custodian)
 *   releaseLogisticsLeg      курьер «Қайта топшираман» (посилкани олмагунча, жазосиз; 2026-12-17)
 *   getShipmentTracking      кузатув занжири: ҳар LEG ҳолати, курьер исми/машина/рақам (телефонсиз)
 *   getParcelCourierPhone    «Қўнғироқ»: жўнатувчи/қабул қилувчига фаол LEG курьери телефони
 *   admin*                   tarif qoralamasi/faol qilish, marshrutni qayta rejalash
 *   onShipmentFunded         (trigger) eskrou tushdi → LEG-1 ochiladi
 *
 * ── CHEGARALAR ─────────────────────────────────────────────────────────
 * PUL bu codebase'da YO'Q. To'lov holatlarini (`paymentStatus`) bu yer
 * yozadi, ledger yozuvlarini `functions/relay_escrow.js` (default
 * codebase — ledger o'sha yerda, taksi billing namunasi). Ikkisi
 * Firestore hujjati orqali bog'lanadi.
 *
 * LEG — MAVJUD `demands` hujjati: `demand_matches`, `expireDemandsSweeper`,
 * `reopenStaleAssignments`, push siyosati o'zgarishsiz ishlaydi. Taklif
 * (`submitOffer`) LEG uchun ishlatilmaydi — narx tarifdan (D-8).
 */

const crypto = require('crypto');
const { callerIdFrom, toCanonicalId, candidateIdsFor } = require('../core/ids');
const { resolveFlags, getModuleConfig, clearCache: clearConfigCache } = require('../core/config');
const sm = require('../core/state_machine');
const tariffCore = require('../core/tariff');
const L = require('../core/logistics');
const relaySplit = require('../core/relay_split');
const { getAdapter } = require('../core/registry');
const { runMatching, hardFilterReason, attachStats } = require('../matching/orchestrator');
const capabilitiesSource = require('../sources/capabilities');
const { SERVICES_BY_LEG_KIND } = require('../sources/logistics_candidates');
const caps = require('../core/capabilities');
const geoHash = require('../geo/geo_hash');
const { assertAnalyticsAdmin, assertStrictAdmin } = require('../analytics/access');
const moduleGate = require('../core/module_gate');
const parcelNotify = require('../notify/parcel_notify');

const DEMANDS = 'demands';
const MATCHES = 'demand_matches';
const IDEMPOTENCY = 'demand_idempotency';
const TARIFF_AUDIT = 'logistics_audit';
const MAX_PARCELS = 5;

/**
 * Konfig HUDUDSIZ: `module_config/logistics_all`. Logistika hududlararo
 * (Xorazm → Toshkent), bitta kill switch yetadi. (Eslatma: `moduleRegionKey`
 * avval `_`li hudud ID'sini rad etardi; 2026-10-20 dan `__` bilan qabul qiladi,
 * lekin logistika baribir hududsiz qoladi.)
 */
const CONFIG_REGION = 'all';

/** Hudud/tuman ID — `geo_regions`/`geo_districts` kalit shakli (`toshkent_shahri`). */
const GEO_ID_RE = /^[a-z0-9][a-z0-9_-]{0,63}$/;

function fail(code, message, reason, extra) {
  const e = new Error(message);
  e.code = code;
  e.httpErrorCode = code;
  e.details = { reason: reason || code, ...(extra || {}) };
  return e;
}

const isInt = (n) => typeof n === 'number' && Number.isInteger(n);
const isPosInt = (n) => isInt(n) && n > 0;

function finiteOrNull(v) {
  if (v === null || v === undefined || v === '') return null;
  const n = Number(v);
  return Number.isFinite(n) ? n : null;
}

// ═══════════════════════════════════════════════════════════════════════
// VALIDATSIYA
// ═══════════════════════════════════════════════════════════════════════

/**
 * Nuqta: hudud ID'lari KLIENTDAN keladi (bu yerda u xavfsizlik emas,
 * NARX ma'lumoti) va SERVER ularni `geo_regions`/`geo_districts` bo'yicha
 * tekshiradi (repodagi `functions/index.js:7463` qoidasi bilan bir xil).
 */
async function validatePoint(db, raw, name) {
  const p = raw && typeof raw === 'object' ? raw : {};
  const regionId = String(p.regionId || '').trim();
  const districtId = String(p.districtId || '').trim();
  if (!regionId || !GEO_ID_RE.test(regionId)) {
    throw fail('invalid-argument', `${name}: viloyat tanlanmagan`, 'point_region_required');
  }
  if (districtId && !GEO_ID_RE.test(districtId)) {
    throw fail('invalid-argument', `${name}: tuman noto'g'ri`, 'point_district_invalid');
  }
  const r = await db.collection('geo_regions').doc(regionId).get();
  if (!r.exists) throw fail('invalid-argument', `${name}: noma'lum viloyat`, 'geo_region_unknown');
  if (districtId) {
    const d = await db.collection('geo_districts').doc(districtId).get();
    if (!d.exists || String((d.data() || {}).regionId || '') !== regionId) {
      throw fail('invalid-argument', `${name}: tuman viloyatga mos emas`, 'geo_district_unknown');
    }
  }
  const lat = finiteOrNull(p.lat);
  const lng = finiteOrNull(p.lng);
  if ((lat === null) !== (lng === null)) throw fail('invalid-argument', `${name}: lat/lng juft`, 'point_coords');
  if (lat !== null && (lat < -90 || lat > 90 || lng < -180 || lng > 180)) {
    throw fail('invalid-argument', `${name}: koordinata chegaradan tashqarida`, 'point_coords');
  }
  return {
    regionId,
    districtId,
    lat,
    lng,
    geohash: lat !== null ? geoHash.encode(lat, lng, 7) : '',
    addressText: String(p.addressText || '').slice(0, 300),
  };
}

/**
 * E'lon qilingan qiymat (declaredValue) MAJBURIY (ega qarori 2026-10-16, D1):
 * posilka yo'qolsa mijozga aynan shu summa (G) qaytariladi — qiymatsiz
 * jo'natma qabul qilinmaydi. Yo'q / null / 0 / manfiy -> `declared_value_required`;
 * butun son bo'lmasa -> avvalgidek `parcel_invalid`. Haq hisobi (declaredValueFee)
 * va tarif chegarasi (`over_declared_value`) `core/tariff.js`da O'ZGARMAGAN.
 * Yangi qoida FAQAT shu yerda (quote ham, create ham shu validatsiyadan o'tadi);
 * `quoteParcel` toza hisob funksiyasi bo'lib qoladi (paritet fixturasi 0 ni ishlatadi).
 */
function validateParcel(raw, i, opts = {}) {
  const p = raw && typeof raw === 'object' ? raw : {};
  const out = {
    actualWeightG: p.actualWeightG,
    lengthCm: p.lengthCm,
    widthCm: p.widthCm,
    heightCm: p.heightCm,
    declaredValue: p.declaredValue,
    description: String(p.description || '').slice(0, 200),
    fragile: p.fragile === true,
  };
  // `dimsOptional` — FAQAT ichki yordamchi (`createShipmentInternal`, Ulgurji buyurtmasi;
  // Ulgurji lineage'dan ko'chirildi 2026-11-14): ko'p donali qadoqning umumiy o'lchami
  // noma'lum (`tariff.quoteParcel` izohi). Uchala o'lcham yo'q — null; qisman berilsa
  // odatdagidek tekshiriladi. Klient callable'lari bu bayroqsiz — o'lcham MAJBURIY.
  const noDims = opts.dimsOptional === true
    && [out.lengthCm, out.widthCm, out.heightCm].every((x) => x === undefined || x === null);
  if (noDims) {
    out.lengthCm = null;
    out.widthCm = null;
    out.heightCm = null;
  }
  for (const k of noDims ? ['actualWeightG'] : ['actualWeightG', 'lengthCm', 'widthCm', 'heightCm']) {
    if (!isPosInt(out[k])) throw fail('invalid-argument', `parcels[${i}].${k} musbat butun son bo'lishi kerak`, 'parcel_invalid');
  }
  if (out.declaredValue === undefined || out.declaredValue === null || out.declaredValue === '') {
    throw fail('invalid-argument', `parcels[${i}].declaredValue majburiy (posilka qiymati, so'm)`, 'declared_value_required');
  }
  if (!isInt(out.declaredValue)) {
    throw fail('invalid-argument', `parcels[${i}].declaredValue butun so'm`, 'parcel_invalid');
  }
  if (out.declaredValue <= 0) {
    throw fail('invalid-argument', `parcels[${i}].declaredValue musbat bo'lishi kerak`, 'declared_value_required');
  }
  return out;
}

function validateParcels(raw) {
  if (!Array.isArray(raw) || raw.length < 1 || raw.length > MAX_PARCELS) {
    throw fail('invalid-argument', `parcels 1..${MAX_PARCELS}`, 'parcels_count');
  }
  // Lambda ATAYLAB: `map` uchinchi argument (massiv) beradi — u `opts` bo'lib qolmasin.
  return raw.map((p, i) => validateParcel(p, i));
}

function validateRecipient(raw) {
  const r = raw && typeof raw === 'object' ? raw : {};
  const name = String(r.name || '').trim().slice(0, 80);
  const phone = toCanonicalId(r.phone || '');
  if (name.length < 2) throw fail('invalid-argument', 'Qabul qiluvchi ismi', 'recipient_name');
  if (!phone) throw fail('invalid-argument', 'Qabul qiluvchi telefoni', 'recipient_phone');
  return { name, phone };
}

// ═══════════════════════════════════════════════════════════════════════
// QABUL QILUVCHI MANZILI — XARITADAGI NUQTA (ega 2026-11-29)
// ═══════════════════════════════════════════════════════════════════════
//
// «Почта/Посилка жўнатиш» formasida jo'natuvchi qabul qiluvchining joyini
// xaritada belgilaydi (IXTIYORIY: eski APK yubormaydi, manzil matni bor).
// Saqlash joyi — SHIPMENT'ning YOPIQ qatlami `shipments/{id}/private/recipient_location`
// (qoida: `private/*` klientga yopiq; ORDER'da emas, `destination`da emas —
// `destination` LEG hujjatlari va zanjirdagi BARCHA kuryerlar o'qiydigan
// shipment hujjatiga ko'chadi, 40-band). Ochiq hujjatda faqat PII'siz belgi
// `recipientLocationMeta { set, source, updatedAt }`.
// Kim ko'radi: jo'natuvchi, bog'langan qabul qiluvchi (`recipientId`), admin
// (`getRecipientLocation`) va OXIRGI LEG kuryeri — posilkani olgach (2-pog'ona,
// qabul qiluvchi telefoni bilan bir vaqtda: `contactUnlocked.dropoffLat/Lng`).
// NARXGA TA'SIR QILMAYDI: zona faqat matritsadan (viloyat/tuman), koordinata
// tarif hisobiga kirmaydi (10, 18-band).

/** O'zbekiston chegarasi (taxminiy to'rtburchak, kenglik/uzunlik). */
const UZ_BBOX = Object.freeze({ minLat: 37.1, maxLat: 45.6, minLng: 55.9, maxLng: 73.2 });
const RECIPIENT_LOCATION_DOC = 'recipient_location';
/** Jo'natuvchi (olish) nuqtasi — xuddi shunday yopiq qatlamda (ega 2026-11-29). */
const SENDER_LOCATION_DOC = 'sender_location';
/**
 * Bog'langan qabul qiluvchi (ega 2026-11-29: «рўйхатдан ўтса — кузатиши мумкин»):
 * `shipments/{id}/private/recipient_link { recipientId (kanon telefon), via, linkedAt }`.
 * `via: 'order'` — buyurtma paytida `users/{telefon}` bor edi; `'lazy'` — keyin ro'yxatdan
 * o'tib «Менга келаётган посилкалар»ni ochganda. Ulgurji/qaytish jo'natmasining eski
 * `shipment.recipientId` maydoni ham tan olinadi (o'zgartirilmaydi).
 */
const RECIPIENT_LINK_DOC = 'recipient_link';
const RECIPIENT_LOCATION_HISTORY_MAX = 10;
const RECIPIENT_LOCATION_SOURCE = 'map_pin';
/** 6 xona ≈ 0,1 m — ortiqcha aniqlik saqlanmaydi. */
const round6 = (x) => Math.round(x * 1e6) / 1e6;

/**
 * Klient nuqtasi → toza qiymat yoki `null` (berilmagan). Faqat SON qabul qilinadi.
 * Xato sabablari: `recipient_location_invalid` (shakl/diapazon),
 * `recipient_location_outside` (O'zbekistondan tashqari).
 */
/**
 * Umumiy xarita nuqtasi tekshiruvi (qabul qiluvchi VA jo'natuvchi nuqtasi uchun BITTA
 * manba): `null` | `{ pin }` | `{ err: 'invalid' | 'outside' }`. Sabab kodlari
 * chaqiruvchida LITERAL (paritet testi `fail(..., '<reason>')` ni manbadan o'qiydi).
 */
function checkMapPin(raw) {
  if (raw === undefined || raw === null) return null;
  if (typeof raw !== 'object' || Array.isArray(raw)) return { err: 'invalid' };
  const { lat, lng } = raw;
  if (typeof lat !== 'number' || typeof lng !== 'number' || !Number.isFinite(lat) || !Number.isFinite(lng)
    || lat < -90 || lat > 90 || lng < -180 || lng > 180) {
    return { err: 'invalid' };
  }
  if (lat < UZ_BBOX.minLat || lat > UZ_BBOX.maxLat || lng < UZ_BBOX.minLng || lng > UZ_BBOX.maxLng) {
    return { err: 'outside' };
  }
  const acc = raw.accuracy;
  const accuracyM = typeof acc === 'number' && Number.isFinite(acc) && acc >= 0 && acc <= 100000
    ? Math.round(acc) : null;
  const rlat = round6(lat);
  const rlng = round6(lng);
  return { pin: { lat: rlat, lng: rlng, geohash: geoHash.encode(rlat, rlng, 9), accuracyM } };
}

function validateRecipientLocation(raw) {
  const r = checkMapPin(raw);
  if (!r) return null;
  if (r.err === 'invalid') throw fail('invalid-argument', 'Qabul qiluvchi nuqtasi noto\'g\'ri', 'recipient_location_invalid');
  if (r.err === 'outside') throw fail('invalid-argument', 'Nuqta O\'zbekiston hududida emas', 'recipient_location_outside');
  return r.pin;
}

/** Jo'natuvchi (olish) nuqtasi — ega 2026-11-29: ixtiyoriy, xuddi shu qoidalar. */
function validateSenderLocation(raw) {
  const r = checkMapPin(raw);
  if (!r) return null;
  if (r.err === 'invalid') throw fail('invalid-argument', 'Jo\'natuvchi nuqtasi noto\'g\'ri', 'sender_location_invalid');
  if (r.err === 'outside') throw fail('invalid-argument', 'Nuqta O\'zbekiston hududida emas', 'sender_location_outside');
  return r.pin;
}

/** Yopiq qatlamdagi nuqta hujjatidan `{lat,lng}` yoki `null`. */
function pinOf(snap) {
  const d = snap && snap.exists ? (snap.data() || {}) : null;
  return d && typeof d.lat === 'number' && typeof d.lng === 'number' ? { lat: d.lat, lng: d.lng } : null;
}

/**
 * Kuryerga OLDINDAN marshrut (ega 2026-11-29: «тизим курьерга олдиндан жўнатма қаердан ва
 * қаергача эканлигини кўрсатиб турсин»). Hech bir nuqta bo'lmasa — `null` (kalit yozilmaydi,
 * shakl o'zgarmaydi). Telefonlar bu yerda YO'Q — ular avvalgi pog'ona jadvalida.
 */
function routePreviewOf(senderPin, recipientPin) {
  if (!senderPin && !recipientPin) return null;
  return { from: senderPin || null, to: recipientPin || null, source: RECIPIENT_LOCATION_SOURCE };
}

/** Yopiq hujjat (birinchi yozuv). */
function recipientLocationDoc(loc, { setBy, role, now }) {
  return {
    lat: loc.lat,
    lng: loc.lng,
    geohash: loc.geohash,
    accuracyM: loc.accuracyM,
    source: RECIPIENT_LOCATION_SOURCE,
    setBy,
    setByRole: role,
    setAt: now,
    revision: 1,
    history: [],
    updatedAt: now,
  };
}

function recipientLinkDoc(recipientId, via, now) {
  return { recipientId, via, linkedAt: now };
}

function recipientLocationMeta(set, now) {
  return { set, source: RECIPIENT_LOCATION_SOURCE, updatedAt: now };
}

async function requireActiveTariff(db) {
  const t = await tariffCore.getActiveTariff(db);
  if (!t) throw fail('failed-precondition', 'Jo\'natma xizmati hali ishga tushmagan', 'tariff_not_active');
  return t;
}

function assertModuleEnabled(flags) {
  if (!flags.enabled) {
    throw fail('unavailable', flags.killReason
      ? 'Xizmat vaqtincha to\'xtatilgan'
      : 'Jo\'natma xizmati sizning hududingizda hali ishga tushmagan', 'module_disabled');
  }
}

async function requireEnabled(db, callerId) {
  const flags = await resolveFlags(db, L.MODULE, CONFIG_REGION);
  assertModuleEnabled(flags);
  // INTERNAL bosqich (42-band): sinov ro'yxatida bo'lmagan — xizmat «hali
  // ishga tushmagan». Mavjudligini boshqacha oshkor qilmaymiz.
  if (!L.isStageAllowed(flags.config, callerId)) {
    throw fail('unavailable', 'Jo\'natma xizmati hali ishga tushmagan', 'module_internal_only');
  }
  return flags;
}

/**
 * «OCHIQ HUDUD» (ega 2026-12-17, CONFIRMED): hamma posilka jo'nata oladi, lekin FAQAT ochiq hududlar orasida —
 * jo'natish VA qabul tumani IKKALASIDA ham «Ҳудудлар ва хизматлар»dagi `logistics` moduli `enabled`
 * (`config/module_defaults` ⊕ `geo_district_modules/{districtId}`; ilova plitkasi bilan bir xil hisob —
 * `core/module_gate.js` `moduleOpenInDistricts`). `coming_soon` / `soon` / `hidden` — yopiq.
 * FAIL-CLOSED: tuman bo'sh/noma'lum, konfig yo'q yoki o'qilmadi → rad (53-band).
 * Klientga MAVJUD `zone_not_found` sababi (APK 148 matni bor: «Бу йўналишга ҳали етказиб бермаймиз»);
 * aniq diagnostika — `details.code` (`LOGISTICS_REGION_CLOSED`) + `side`, logda `cause` (25-band).
 * Ulgurji ichki jo'natmasi (`quoteParcelForPoints` / `createShipmentInternal`) bu yerdan O'TMAYDI — chaqiruvchi
 * modul o'z darvozasini tekshiradi (o'zgarmadi). To'lov (eskrou) — `functions/relay_escrow.js` `fund()`, AYNI qoida.
 */
const REGION_CLOSED = 'LOGISTICS_REGION_CLOSED';

async function requireOpenRegions(db, origin, destination, action) {
  const gate = await moduleGate.moduleOpenInDistricts(db, L.MODULE, [origin.districtId, destination.districtId]);
  if (gate.open) return;
  const [o, d] = gate.results;
  let side = 'destination';
  if (!o.open) side = d.open ? 'origin' : 'both';
  // Log: telefon YO'Q (24-band) — faqat tuman ID'lari va holat.
  console.warn(JSON.stringify({
    action, result: 'denied', errorCode: REGION_CLOSED, side, cause: (o.open ? d : o).reason,
    originDistrictId: o.districtId, originStatus: o.status,
    destinationDistrictId: d.districtId, destinationStatus: d.status,
  }));
  throw fail('failed-precondition', 'Bu yo\'nalishga hali yetkazib bermaymiz', 'zone_not_found', { code: REGION_CLOSED, side });
}

// ═══════════════════════════════════════════════════════════════════════
// NARX
// ═══════════════════════════════════════════════════════════════════════

async function quoteOrderInternal(db, data, callerId, action = 'quoteLogisticsOrder') {
  const origin = await validatePoint(db, data.origin, 'origin');
  const destination = await validatePoint(db, data.destination, 'destination');
  await requireEnabled(db, callerId);
  await requireOpenRegions(db, origin, destination, action);
  const t = await requireActiveTariff(db);
  const parcels = validateParcels(data.parcels);
  const quotes = parcels.map((p) => tariffCore.quoteParcel(t, p, origin, destination));
  const total = quotes.reduce((s, q) => s + q.customerPrice, 0);
  return { tariff: t, origin, destination, parcels, quotes, total };
}

/**
 * BITTA posilka narxi — boshqa modul (Ulgurji buyurtmasi) uchun relay tarifining
 * O'ZI (tarif hisobi nusxalanmaydi, CLAUDE.md 7). Ulgurji lineage'dan AYNAN
 * ko'chirildi (2026-11-14; shartnoma: `{ tariff, origin, destination, quote }`).
 * Logistika DARVOZASI bu yerda YO'Q: chaqiruvchi modul o'z darvozasini tekshiradi.
 */
async function quoteParcelForPoints(db, originRaw, destinationRaw, parcel, opts = {}) {
  const origin = await validatePoint(db, originRaw, 'origin');
  const destination = await validatePoint(db, destinationRaw, 'destination');
  const t = await requireActiveTariff(db);
  const quote = tariffCore.quoteParcel(t, parcel, origin, destination, opts);
  return { tariff: t, origin, destination, quote };
}

function makeQuoteLogisticsOrder(deps) {
  const { db } = deps;
  return async function quoteLogisticsOrder(data, context) {
    const callerId = callerIdFrom(context);
    if (!callerId) throw fail('unauthenticated', 'Telefon bilan kirish talab qilinadi');
    const q = await quoteOrderInternal(db, data || {}, callerId);
    return {
      tariffVersion: q.tariff.version,
      currency: 'UZS',
      parcels: q.quotes.map((s) => ({
        zone: s.zone,
        chargeableWeightG: s.chargeableWeightG,
        volumetricWeightG: s.volumetricWeightG,
        basePrice: s.basePrice,
        declaredValueFee: s.declaredValueFee,
        customerPrice: s.customerPrice,
      })),
      total: q.total,
    };
  };
}

/**
 * Ilova kirish nuqtasi uchun: shu foydalanuvchiga «Jo'natma» ochiqmi.
 * `module_defaults` «soon» bo'lsa ham sinovchi kira olishi uchun (42-band).
 * Ro'yxatning o'zi QAYTARILMAYDI (40-band: boshqalarning telefoni).
 */
function makeGetLogisticsAccess(deps) {
  const { db } = deps;
  return async function getLogisticsAccess(data, context) {
    const callerId = callerIdFrom(context);
    if (!callerId) throw fail('unauthenticated', 'Telefon bilan kirish talab qilinadi');
    const flags = await resolveFlags(db, L.MODULE, CONFIG_REGION);
    const stage = L.stageOf(flags.config);
    return { allowed: flags.enabled && L.isStageAllowed(flags.config, callerId), stage };
  };
}

// ═══════════════════════════════════════════════════════════════════════
// LEG hujjati — MAVJUD `demand` shakli (create_demand.js bilan bir xil kalitlar)
// ═══════════════════════════════════════════════════════════════════════

function pointLabel(p) {
  return p.districtId || p.regionId || '';
}

function buildLegDemand({
  ownerId, order, shipment, shipmentId, leg, legIndex, legCount, legIds, adapter, now, ttlMinutes, chainMode,
}) {
  const kinds = L.handoverKindsFor(legIndex, legCount);
  const parcel = shipment.parcel;
  const snap = shipment.priceSnapshot;
  return {
    schemaVersion: 1,
    ownerId,
    module: L.MODULE,
    mode: adapter.mode,
    categoryId: null,
    categoryGroup: null,
    status: sm.STATUS.DRAFT,
    matching: { state: sm.MATCHING_STATE.PENDING, matchedBucket: '0', wave: 0 },
    source: 'module',
    input: { type: 'form' },
    title: `Jo'natma ${shipment.trackingNumber}: ${pointLabel(leg.from)} → ${pointLabel(leg.to)}`,
    description: parcel.description || '',
    location: leg.from,
    destination: leg.to,
    timeWindow: { neededBy: null, expiresAt: new Date(now.getTime() + ttlMinutes * 60000) },
    budget: null,
    quantity: null,
    wholesale: false,
    media: { images: [] },
    contact: null,
    attributes: {
      shipmentId,
      orderId: order.id,
      trackingNumber: shipment.trackingNumber,
      legIndex,
      legCount,
      legKind: leg.kind,
      dependsOnLegId: legIndex > 0 ? legIds[legIndex - 1] : null,
      nextLegId: legIndex < legCount - 1 ? legIds[legIndex + 1] : null,
      handoverFromKind: kinds.fromKind,
      handoverToKind: kinds.toKind,
      /** Ijrochi haqi — ICHKI qatlam, ijrochiga ko'rinadi, mijozga emas (14). */
      payout: leg.payout,
      parcel: {
        chargeableWeightG: snap.chargeableWeightG,
        actualWeightG: snap.actualWeightG,
        lengthCm: snap.lengthCm,
        widthCm: snap.widthCm,
        heightCm: snap.heightCm,
        fragile: parcel.fragile === true,
      },
      // Faqat `assemble_all` (2026-11-07): `sequential` LEG hujjati shakli O'ZGARMAGAN.
      ...(chainMode ? { chainMode } : {}),
      // Ulgurji buyurtmasi jo'natmasi (Ulgurji lineage bilan AYNI kalit): oddiy jo'natmada YO'Q.
      ...(shipment.wholesaleOrderId ? { wholesaleOrderId: shipment.wholesaleOrderId } : {}),
      // NAQD (S5, 2026-11-14): kuryer OLISHDAN OLDIN biladi — oxirgi LEG kuryeri xaridordan
      // `cashToCollect` so'm naqd oladi (to'liq yetkazish haqi; oldingi LEG ulushlari va AVA
      // ulushi keyin uning hamyonidan yechiladi). Boshqa LEG'larda 0 (naqd ularga tegmaydi).
      // Eskrou jo'natmada kalitlar YO'Q (shakl o'zgarmagan).
      ...(L.isCashShipment(shipment) ? {
        deliveryPaymentMethod: L.DELIVERY_PAYMENT_METHOD.CASH,
        cashToCollect: legIndex === legCount - 1 ? shipment.deliveryPayment.amount : 0,
      } : {}),
    },
    payerSide: 'sender',
    termsAcceptedAt: order.termsAcceptedAt || null,
    assignment: { providerId: null, offerId: null, acceptedAt: null },
    tariffVersion: snap.tariffVersion,
    payment: L.isCashShipment(shipment)
      ? { kind: 'cash', legPayout: leg.payout, currency: 'UZS' }
      : { kind: 'escrow', legPayout: leg.payout, currency: 'UZS' },
    createdAt: now,
    updatedAt: now,
  };
}

/** Marshrut rejasi + LEG hujjatlari (D-9, D-10). `from`/`to` tayyor nuqtalar. */
function buildRoute({ tariff, shipment, points, version }) {
  const count = points.length;
  const kinds = tariffCore.legKindsFor(count);
  const split = tariffCore.splitInternal(tariff, shipment.priceSnapshot.customerPrice, kinds);
  const legs = points.map((seg, i) => ({
    index: i,
    kind: kinds[i],
    from: seg.from,
    to: seg.to,
    payout: split.legPayouts[i].amount,
  }));
  return { version, legs, split };
}

/**
 * `assemble_all` (ega qarori 2026-11-07): marshrut transfer nuqtalari bo'yicha
 * avtomatik bo'linadi (`core/relay_split.js`). Oraliq markaz tumani `geo_*`da
 * yo'q / viloyatga mos emas bo'lsa — xuddi markaz yo'qdek bitta to'g'ridan-to'g'ri
 * LEG (mavjud xatti-harakat) va `TRANSFER_POINT_MISSING` log (24-band, PII'siz).
 */
async function planChainSegments(db, origin, destination, config, logCtx) {
  const tp = ((config || {}).logistics || {}).transferPoints || {};
  const plan = relaySplit.planRelayPoints(origin, destination, tp);
  const direct = [{ from: origin, to: destination }];
  const warn = (extra) => console.warn(JSON.stringify({
    action: 'createLogisticsOrder.split', result: 'fallback_direct',
    errorCode: relaySplit.ERROR_TRANSFER_POINT_MISSING, ...(logCtx || {}), ...extra,
  }));
  if (plan.fallback) {
    warn({ missingRegionIds: plan.fallback.missingRegionIds });
    return direct;
  }
  for (const p of plan.points.slice(1, -1)) {
    try {
      await validatePoint(db, p, 'transferPoint');
    } catch (e) {
      warn({ regionId: p.regionId, districtId: p.districtId, why: (e.details || {}).reason || e.message });
      return direct;
    }
  }
  return plan.segments;
}

/**
 * Admin per-jo'natma payout (2026-11-07): `[{legIndex, amount}]`, butun so'm,
 * har LEG AYNAN bir marta, yig'indi = `providerPool` (platforma ulushi o'zgarmaydi).
 * Noto'g'ri bo'lsa — `invalid-argument` (`payout_override_invalid`).
 */
function applyPayoutOverrides(route, raw) {
  if (raw === undefined || raw === null) return null;
  const n = route.legs.length;
  if (!Array.isArray(raw) || raw.length !== n) {
    throw fail('invalid-argument', `payoutOverrides: har LEG uchun bittadan (${n} ta)`, 'payout_override_invalid');
  }
  const amounts = new Array(n).fill(null);
  for (const o of raw) {
    const idx = (o || {}).legIndex;
    const amount = (o || {}).amount;
    if (!isInt(idx) || idx < 0 || idx >= n || amounts[idx] !== null) {
      throw fail('invalid-argument', 'payoutOverrides: legIndex noto\'g\'ri yoki takror', 'payout_override_invalid');
    }
    if (!isPosInt(amount) || !Number.isSafeInteger(amount)) {
      throw fail('invalid-argument', 'payoutOverrides: summa musbat butun so\'m', 'payout_override_invalid');
    }
    amounts[idx] = amount;
  }
  const sum = amounts.reduce((s, a) => s + a, 0);
  if (sum !== route.split.providerPool) {
    throw fail('invalid-argument', `payoutOverrides yig'indisi ${route.split.providerPool} bo'lishi kerak`,
      'payout_override_sum', { expected: route.split.providerPool, got: sum });
  }
  const before = route.legs.map((l) => l.payout);
  route.legs.forEach((l, i) => { l.payout = amounts[i]; });
  route.split.legPayouts = route.split.legPayouts.map((p, i) => ({ ...p, amount: amounts[i] }));
  return { before, after: amounts };
}

// ═══════════════════════════════════════════════════════════════════════
// BUYURTMA YARATISH
// ═══════════════════════════════════════════════════════════════════════

/** Kunlik tracking hisoblagichi — tranzaksiya, N ta raqam bir yo'la. */
async function reserveTrackingSeq(db, now, count) {
  const key = L.trackingDayKey(now);
  const ref = db.collection(L.COUNTERS).doc(key);
  return db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    const cur = snap.exists ? Number((snap.data() || {}).seq) || 0 : 0;
    tx.set(ref, { seq: cur + count, updatedAt: now }, { merge: true });
    return cur + 1;
  });
}

/**
 * BITTA SHIPMENT yozuvlari — `createLogisticsOrder` va `createShipmentInternal` uchun
 * YAGONA manba (CLAUDE.md 4/7; Ulgurji lineage'dagi `addShipmentWrites` zanjir bilan
 * birlashtirildi 2026-11-14): shipment + private/secrets + private/internal (ichki
 * ulush, 14-band) + route_plans v1 + LEG(draft)lar + LEG stats.
 *   - `segments` — `[{from,to}]` (zanjir: `planChainSegments`; aks holda bitta);
 *   - `chainMode` — faqat `assemble_all` da `shipment.chain` va LEG `chainMode`;
 *   - `shipmentExtra` — faqat berilganda (oddiy jo'natma shakli o'zgarmaydi — paritet).
 * `write` — batch (set). Qaytaradi `{ shipmentId, legIds, split }`.
 */
function addShipmentWrites(write, {
  db, now, order, ownerId, tariff, origin, destination, recipientName, parcel, priceSnapshot,
  trackingNumber, adapter, ttl, segments, chainMode, shipmentExtra, recipientLocation, senderLocation,
  recipientLinkId,
}) {
  const points = Array.isArray(segments) && segments.length ? segments : [{ from: origin, to: destination }];
  const shipmentRef = db.collection(L.SHIPMENTS).doc();
  const legRefs = points.map(() => db.collection(DEMANDS).doc());
  const legIds = legRefs.map((r) => r.id);
  const qrSecret = L.newQrSecret();
  const assemble = chainMode === L.CHAIN_MODE.ASSEMBLE_ALL;
  const shipment = {
    orderId: order.id,
    ownerId,
    trackingNumber,
    status: L.SHIPMENT_STATUS.AWAITING_PAYMENT,
    paymentStatus: L.PAYMENT_STATUS.PENDING,
    origin,
    destination,
    recipientName,
    parcel,
    /** D-8: narx muhrlangan — tarif keyin o'zgarsa bu o'zgarmaydi. */
    priceSnapshot,
    currentCustodian: { kind: L.CUSTODIAN_KIND.SENDER, id: ownerId, since: now },
    currentLegId: null,
    routePlanVersion: 1,
    legIds,
    legCount: legIds.length,
    assignedProviderIds: [],
    custodyCount: 0,
    createdAt: now,
    updatedAt: now,
    ...(shipmentExtra || {}),
    // Faqat nuqta berilganda (shakl o'zgarmaydi — paritet); koordinata EMAS, PII'siz belgi.
    ...(recipientLocation ? { recipientLocationMeta: recipientLocationMeta(true, now) } : {}),
    ...(senderLocation ? { senderLocationMeta: recipientLocationMeta(true, now) } : {}),
  };
  if (assemble) {
    shipment.chain = {
      mode: chainMode,
      state: L.CHAIN_STATE.ASSEMBLING,
      deadlineAt: null,
      lockedAt: null,
      claimed: 0,
      legCount: legIds.length,
      selfTransferLegIds: [],
    };
  }
  // Payout'lar — MAVJUD splitInternal (LEG turi bo'yicha, admin tarifi).
  const route = buildRoute({
    tariff, shipment, version: 1, points,
  });
  if (L.isCashShipment(shipment)) {
    // Yig'uvchi = OXIRGI LEG (uning payout'i naqdda qoladi — `functions/relay_cash.js`).
    shipment.deliveryPayment = {
      ...shipment.deliveryPayment,
      collectorLegId: legIds[legIds.length - 1],
      collectorLegPayout: route.legs[route.legs.length - 1].payout,
    };
  }

  write.set(shipmentRef, shipment);
  write.set(shipmentRef.collection('private').doc('secrets'), { qrSecret, createdAt: now });
  if (recipientLocation) {
    write.set(shipmentRef.collection('private').doc(RECIPIENT_LOCATION_DOC),
      recipientLocationDoc(recipientLocation, { setBy: ownerId, role: 'sender', now }));
  }
  if (senderLocation) {
    write.set(shipmentRef.collection('private').doc(SENDER_LOCATION_DOC),
      recipientLocationDoc(senderLocation, { setBy: ownerId, role: 'sender', now }));
  }
  if (recipientLinkId) {
    // Bog'langan qabul qiluvchi — YOPIQ qatlamda (shipment hujjatida EMAS: uni tayinlangan
    // kuryerlar o'qiydi, telefon 2-pog'onadan oldin ochilib qolardi — 40-band).
    write.set(shipmentRef.collection('private').doc(RECIPIENT_LINK_DOC), recipientLinkDoc(recipientLinkId, 'order', now));
  }
  // ICHKI qatlam — mijoz o'qimaydi (qoida: private/* yopiq).
  write.set(shipmentRef.collection('private').doc('internal'), {
    platformShare: route.split.platformShare,
    providerPool: route.split.providerPool,
    legPayouts: route.split.legPayouts,
    tariffVersion: tariff.version,
    updatedAt: now,
  });
  write.set(db.collection(L.ROUTE_PLANS).doc(shipmentRef.id), {
    shipmentId: shipmentRef.id, currentVersion: 1, updatedAt: now,
  });
  write.set(db.collection(L.ROUTE_PLANS).doc(shipmentRef.id).collection('versions').doc('1'), {
    version: 1,
    legs: route.legs.map((l, k) => ({ ...l, legId: legIds[k] })),
    reason: 'initial',
    createdBy: 'system',
    createdAt: now,
    supersededAt: null,
  });
  for (let k = 0; k < route.legs.length; k += 1) {
    write.set(legRefs[k], buildLegDemand({
      ownerId, order, shipment, shipmentId: shipmentRef.id, leg: route.legs[k],
      legIndex: k, legCount: route.legs.length, legIds, adapter, now, ttlMinutes: ttl,
      chainMode: assemble ? chainMode : undefined,
    }));
    write.set(legRefs[k].collection('private').doc('stats'), {
      matchedCount: 0, candidateCount: 0, rejectedCount: 0, updatedAt: now,
    });
  }
  return { shipmentId: shipmentRef.id, legIds, split: route.split };
}

function makeCreateLogisticsOrder(deps) {
  const { db, now: nowFn } = deps;

  return async function createLogisticsOrder(data, context) {
    const now = nowFn ? nowFn() : new Date();
    const ownerId = callerIdFrom(context);
    if (!ownerId) throw fail('unauthenticated', 'Telefon bilan kirish talab qilinadi');
    const input = data || {};

    const clientRequestId = String(input.clientRequestId || '');
    if (!/^[A-Za-z0-9_-]{8,64}$/.test(clientRequestId)) {
      throw fail('invalid-argument', 'clientRequestId', 'client_request_id');
    }
    const idemRef = db.collection(IDEMPOTENCY).doc(`${ownerId}_${clientRequestId}`);
    const idem = await idemRef.get();
    if (idem.exists) {
      const d = idem.data() || {};
      return { orderId: d.orderId, shipmentIds: d.shipmentIds || [], duplicate: true };
    }

    const q = await quoteOrderInternal(db, input, ownerId, 'createLogisticsOrder');
    const recipient = validateRecipient(input.recipient);
    // Ixtiyoriy xarita nuqtasi — FAQAT shipment'ning yopiq qatlamiga (ORDER'ga emas).
    const recipientLocation = validateRecipientLocation((input.recipient || {}).location);
    // Jo'natuvchi (olish) nuqtasi — ORIGIN'ga EMAS (u LEG hujjatlariga ko'chadi), yopiq qatlamga.
    const senderLocation = validateSenderLocation(input.senderLocation);
    // Qabul qiluvchi AVA'da ro'yxatdan o'tganmi (ega 2026-11-29) — server tekshiradi, klientga ishonilmaydi.
    const recipientUserId = await registeredUserIdOf(db, recipient.phone, ownerId);
    const adapter = getAdapter(L.MODULE);
    if (!adapter) throw fail('unimplemented', 'logistics adapteri ulanmagan');
    const config = await getModuleConfig(db, L.MODULE, CONFIG_REGION);
    const ttl = Number((config.logistics || {}).legTtlMinutes) || 3 * 24 * 60;
    const termsAcceptedAt = input.termsAcceptedAt ? new Date(String(input.termsAcceptedAt)) : null;
    // Zanjir rejimi buyurtma paytida MUHRLANADI (jo'natma `chain.mode`): konfig
    // keyin o'zgarsa ham eski jo'natma o'z rejimida yakunlanadi.
    const chainMode = L.chainModeOf(config);
    const assemble = chainMode === L.CHAIN_MODE.ASSEMBLE_ALL;
    const segments = assemble
      ? await planChainSegments(db, q.origin, q.destination, config, { requestId: clientRequestId })
      : [{ from: q.origin, to: q.destination }];

    const seqStart = await reserveTrackingSeq(db, now, q.parcels.length);

    const orderRef = db.collection(L.ORDERS).doc();
    const batch = db.batch();
    const shipmentIds = [];
    const trackingNumbers = [];
    const order = {
      id: orderRef.id,
      ownerId,
      termsAcceptedAt: termsAcceptedAt && !Number.isNaN(termsAcceptedAt.getTime()) ? termsAcceptedAt : null,
    };

    for (let i = 0; i < q.parcels.length; i += 1) {
      const trackingNumber = L.formatTrackingNumber(now, seqStart + i);
      const w = addShipmentWrites(batch, {
        db,
        now,
        order,
        ownerId,
        tariff: q.tariff,
        origin: q.origin,
        destination: q.destination,
        recipientName: recipient.name,
        parcel: q.parcels[i],
        priceSnapshot: { ...q.quotes[i], calculatedAt: now },
        trackingNumber,
        adapter,
        ttl,
        segments,
        chainMode: assemble ? chainMode : null,
        recipientLocation,
        senderLocation,
        // Bog'lash: faqat ro'yxatdan o'tgan qabul qiluvchi — yopiq `private/recipient_link`.
        recipientLinkId: recipientUserId,
      });
      shipmentIds.push(w.shipmentId);
      trackingNumbers.push(trackingNumber);
    }

    batch.set(orderRef, {
      ownerId,
      status: L.deriveOrderStatus(shipmentIds.map(() => L.SHIPMENT_STATUS.AWAITING_PAYMENT)),
      shipmentIds,
      trackingNumbers,
      origin: q.origin,
      destination: q.destination,
      /** Qabul qiluvchi telefoni FAQAT shu yerda (egasi o'qiydi) — 40-band. */
      recipient,
      note: String(input.note || '').slice(0, 500),
      customerPriceTotal: q.total,
      currency: 'UZS',
      tariffVersion: q.tariff.version,
      consolidation: { count: shipmentIds.length, discountApplied: false, tariffVersion: q.tariff.version },
      termsAcceptedAt: order.termsAcceptedAt,
      createdAt: now,
      updatedAt: now,
    });
    // Idempotentlik hujjati AYNI atomik yozuvda va `create()` bilan (audit L5):
    // yuqoridagi `get` tekshiruvi tranzaksiyasiz — ikki parallel chaqiruv ikkalasi
    // ham «yo'q» deb ko'rib ikkita ORDER yaratardi. `create()` hujjat bor bo'lsa
    // butun batch'ni rad etadi (ALREADY_EXISTS) → hech narsa yozilmaydi,
    // g'olibning natijasi qaytariladi. (Yutqazgan chaqiruv tracking raqamini
    // band qilgan bo'lishi mumkin — raqamda tirqish, ORDER yo'q.)
    batch.create(idemRef, {
      ownerId, kind: 'logistics_order', orderId: orderRef.id, shipmentIds, createdAt: now,
    });
    try {
      await batch.commit();
    } catch (e) {
      if (e && (e.code === 6 || e.code === 'already-exists')) {
        const won = await idemRef.get();
        if (won.exists) {
          const d = won.data() || {};
          return { orderId: d.orderId, shipmentIds: d.shipmentIds || [], duplicate: true };
        }
      }
      throw e;
    }

    // Jo'natuvchiga AVA eslatmasi (ega 2026-11-29) — buyurtma yozilgandan KEYIN, xatosi
    // buyurtmani buzmaydi; ID deterministik (21-band: qayta urinishda takror yo'q).
    try {
      await writeSenderTrackingHint(db, orderRef.id, ownerId, trackingNumbers[0] || '', now);
    } catch (e) {
      console.error(JSON.stringify({
        action: 'createLogisticsOrder.notify', result: 'error', errorCode: 'SENDER_HINT_FAILED', orderId: orderRef.id, message: e.message,
      }));
    }

    return {
      orderId: orderRef.id,
      shipmentIds,
      trackingNumbers,
      // `recipientRegistered` ATAYLAB qaytarilmaydi (telefon egasi AVA'dami — oshkor qilinmaydi).
      total: q.total,
      currency: 'UZS',
      paymentStatus: L.PAYMENT_STATUS.PENDING,
      duplicate: false,
    };
  };
}

// ═══════════════════════════════════════════════════════════════════════
// ICHKI YARATISH — boshqa modul (Ulgurji buyurtmasi) uchun (S7, 2026-11-14)
// ═══════════════════════════════════════════════════════════════════════

/**
 * Callable EMAS (server triggeri chaqiradi). Ulgurji lineage'dagi shartnoma AYNAN
 * saqlangan (`api/wholesale_orders.js` `shipmentInputFromOrder` → shu kirish;
 * natija `{ orderId, shipmentId, trackingNumber, duplicate }` + qo'shimcha kalitlar).
 * `createLogisticsOrder` bilan BITTA yozuv manbasi (`addShipmentWrites`) va BITTA
 * zanjir rejalashtirish (`chainModeOf` + `planChainSegments`, ega «улаш керак бўлса ула»,
 * 2026-11-13): `module_config/logistics_all.logistics.chainMode == 'assemble_all'` bo'lsa
 * marshrut transfer nuqtalari bo'yicha LEG'larga bo'linadi; `sequential` — bugungidek
 * bitta to'g'ridan-to'g'ri LEG. Farqlari:
 *   - narx QAYTA HISOBLANMAYDI: chaqiruvchi muhrlagan `priceSnapshot` (D-8, 9-band);
 *     ichki ulush — o'sha muhrlangan `tariffVersion` hujjatidan (yo'q → `tariff_version_missing`);
 *   - logistika jo'natuvchi darvozasi (`requireEnabled`) YO'Q (chaqiruvchi modul o'zi
 *     tekshirgan); LEG ochilishi/matching/push `module_config/logistics_all` ga bo'ysunadi;
 *   - o'lchamsiz posilka mumkin (`dimsOptional`);
 *   - `recipientId` (yetkazish kodi — `getShipmentSecrets` sotuvchiga BERMAYDI), `source`, `extra`;
 *   - `deliveryPaymentMethod` (S5): `'escrow'` (standart, bugungidek) | `'cash'` — haq
 *     eskrouga tushmaydi, jo'natma `openCashShipment` bilan ochiladi, oxirgi LEG kuryeri
 *     `priceSnapshot.customerPrice` ni naqd oladi (`shipment.deliveryPayment`).
 * Idempotent: `demand_idempotency/{idempotencyKey}` AYNI batch'da `create()`.
 */
async function createShipmentInternal(deps, input) {
  const { db, now: nowFn } = deps;
  const now = nowFn ? nowFn() : new Date();
  const p = input || {};
  const key = String(p.idempotencyKey || '');
  if (!/^[A-Za-z0-9_-]{8,200}$/.test(key)) throw fail('invalid-argument', 'idempotencyKey', 'idempotency_key');
  const idemRef = db.collection(IDEMPOTENCY).doc(key);
  const dup = (d) => ({
    orderId: d.orderId,
    shipmentId: (d.shipmentIds || [])[0] || null,
    trackingNumber: (d.trackingNumbers || [])[0] || null,
    legCount: Number(d.legCount) || 1,
    chainMode: d.chainMode || L.CHAIN_MODE.SEQUENTIAL,
    deliveryPaymentMethod: d.deliveryPaymentMethod || L.DELIVERY_PAYMENT_METHOD.ESCROW,
    duplicate: true,
  });
  const idem = await idemRef.get();
  if (idem.exists) return dup(idem.data() || {});

  const ownerId = toCanonicalId(p.ownerId || '');
  if (!ownerId) throw fail('invalid-argument', 'Jo\'natuvchi', 'owner_required');
  const recipientId = toCanonicalId(p.recipientId || '');
  if (!recipientId) throw fail('invalid-argument', 'Qabul qiluvchi', 'recipient_required');
  if (recipientId === ownerId) throw fail('invalid-argument', 'Jo\'natuvchi = qabul qiluvchi', 'recipient_is_owner');
  const recipient = { name: String((p.recipient || {}).name || '').trim().slice(0, 80), phone: recipientId };
  const source = String(p.source || '');
  if (!/^[a-z_]{2,32}$/.test(source)) throw fail('invalid-argument', 'source', 'source_required');
  const method = p.deliveryPaymentMethod === undefined || p.deliveryPaymentMethod === null
    ? L.DELIVERY_PAYMENT_METHOD.ESCROW : String(p.deliveryPaymentMethod);
  if (!Object.values(L.DELIVERY_PAYMENT_METHOD).includes(method)) {
    throw fail('invalid-argument', 'deliveryPaymentMethod', 'delivery_payment_method');
  }
  const origin = p.origin;
  const destination = p.destination;
  if (!origin || !GEO_ID_RE.test(String(origin.regionId || ''))
    || !destination || !GEO_ID_RE.test(String(destination.regionId || ''))) {
    throw fail('failed-precondition', 'Manzil yo\'q', 'points_missing');
  }
  const parcel = validateParcel(p.parcel, 0, { dimsOptional: true });
  const snap = p.priceSnapshot && typeof p.priceSnapshot === 'object' ? p.priceSnapshot : {};
  if (!isPosInt(snap.customerPrice) || !isPosInt(snap.tariffVersion)) {
    throw fail('failed-precondition', 'Muhrlangan narx yo\'q', 'price_snapshot_invalid');
  }
  // Muhr posilkaga mos (vazn/qiymat) — boshqa posilkaning narxi bilan jo'natma ochilmasin.
  if (snap.actualWeightG !== parcel.actualWeightG || (snap.declaredValue || 0) !== parcel.declaredValue) {
    throw fail('failed-precondition', 'Muhrlangan narx posilkaga mos emas', 'price_snapshot_mismatch');
  }
  const tSnap = await db.collection(tariffCore.COLLECTION).doc(tariffCore.versionDocId(snap.tariffVersion)).get();
  if (!tSnap.exists) throw fail('failed-precondition', 'Muhrlangan tarif versiyasi topilmadi', 'tariff_version_missing');
  const tariff = tSnap.data() || {};
  if (Number(tariff.version) !== snap.tariffVersion) {
    throw fail('failed-precondition', 'Tarif versiyasi mos emas', 'tariff_version_mismatch');
  }
  const adapter = getAdapter(L.MODULE);
  if (!adapter) throw fail('unimplemented', 'logistics adapteri ulanmagan');
  const config = await getModuleConfig(db, L.MODULE, CONFIG_REGION);
  const ttl = Number((config.logistics || {}).legTtlMinutes) || 3 * 24 * 60;
  const extra = p.extra && typeof p.extra === 'object' ? p.extra : {};
  const pricedAt = p.pricedAt || now;
  // Zanjir — `createLogisticsOrder` bilan AYNI qoida va AYNI funksiya (rejim muhrlanadi).
  const chainMode = L.chainModeOf(config);
  const assemble = chainMode === L.CHAIN_MODE.ASSEMBLE_ALL;
  const segments = assemble
    ? await planChainSegments(db, origin, destination, config, { requestId: key, source })
    : [{ from: origin, to: destination }];

  const shipmentExtra = { recipientId, source, ...extra };
  if (method === L.DELIVERY_PAYMENT_METHOD.CASH) {
    shipmentExtra.deliveryPayment = {
      method,
      amount: snap.customerPrice,
      currency: 'UZS',
      status: L.CASH_STATUS.PENDING,
      collectedBy: null,
      collectedAt: null,
      // collectorLegId / collectorLegPayout — addShipmentWrites (marshrutdan keyin).
    };
  }

  const seqStart = await reserveTrackingSeq(db, now, 1);
  const trackingNumber = L.formatTrackingNumber(now, seqStart);
  const orderRef = db.collection(L.ORDERS).doc();
  const order = { id: orderRef.id, ownerId, termsAcceptedAt: null };
  const batch = db.batch();
  const w = addShipmentWrites(batch, {
    db,
    now,
    order,
    ownerId,
    tariff,
    origin,
    destination,
    recipientName: recipient.name,
    parcel,
    priceSnapshot: { ...snap, calculatedAt: pricedAt },
    trackingNumber,
    adapter,
    ttl,
    segments,
    chainMode: assemble ? chainMode : null,
    shipmentExtra,
  });
  batch.set(orderRef, {
    ownerId,
    status: L.deriveOrderStatus([L.SHIPMENT_STATUS.AWAITING_PAYMENT]),
    shipmentIds: [w.shipmentId],
    trackingNumbers: [trackingNumber],
    origin,
    destination,
    /** Qabul qiluvchi telefoni FAQAT shu yerda (egasi o'qiydi) — 40-band. */
    recipient,
    recipientId,
    source,
    ...extra,
    note: '',
    customerPriceTotal: snap.customerPrice,
    currency: 'UZS',
    tariffVersion: snap.tariffVersion,
    consolidation: { count: 1, discountApplied: false, tariffVersion: snap.tariffVersion },
    termsAcceptedAt: null,
    createdAt: now,
    updatedAt: now,
  });
  batch.create(idemRef, {
    ownerId,
    kind: 'internal_shipment',
    source,
    orderId: orderRef.id,
    shipmentIds: [w.shipmentId],
    trackingNumbers: [trackingNumber],
    legCount: w.legIds.length,
    chainMode,
    deliveryPaymentMethod: method,
    createdAt: now,
  });
  try {
    await batch.commit();
  } catch (e) {
    if (e && (e.code === 6 || e.code === 'already-exists')) {
      const won = await idemRef.get();
      if (won.exists) return dup(won.data() || {});
    }
    throw e;
  }
  console.log(JSON.stringify({
    action: 'createShipmentInternal', result: 'ok', source, orderId: orderRef.id, shipmentId: w.shipmentId,
    legCount: w.legIds.length, chainMode, deliveryPaymentMethod: method,
  }));
  return {
    orderId: orderRef.id,
    shipmentId: w.shipmentId,
    trackingNumber,
    legCount: w.legIds.length,
    chainMode,
    deliveryPaymentMethod: method,
    duplicate: false,
  };
}

/**
 * Jo'natmani pul harakatisiz bekor qilish — chaqiruvchining TRANZAKSIYASIDA (Ulgurji
 * lineage shartnomasi AYNAN: bu funksiya faqat O'QIYDI, qaytargan `commit(now, by)` YOZADI;
 * bekor qilib bo'lmasa / yo'q → null). Qamrov:
 *   - `awaiting_payment` + `pending` (eskrou ham, naqd ham — hali ochilmagan);
 *   - NAQD, ochilgan (`ready` + `cash_on_delivery`) va custody BOSHLANMAGAN (`custodyCount` 0) —
 *     pul yo'q, kuryerlar (zanjirda) LEG'ni olgan bo'lishi mumkin: LEG'lar bekor.
 * Zanjir jo'natmasida `chain.state = cancelled`. Match'lar (ijrochi inbox'i) tranzaksiyadan
 * keyin `closeShipmentMatches` bilan yopiladi (chaqiruvchi ixtiyoriy chaqiradi; yopilmasa
 * ham LEG `cancelled` — olib bo'lmaydi).
 */
async function prepareCancelUnpaidShipmentInTx(tx, db, shipmentId) {
  if (!shipmentId) return null;
  const shipRef = db.collection(L.SHIPMENTS).doc(String(shipmentId));
  const s = await tx.get(shipRef);
  if (!s.exists) return null;
  const ship = s.data() || {};
  const unpaid = ship.status === L.SHIPMENT_STATUS.AWAITING_PAYMENT && ship.paymentStatus === L.PAYMENT_STATUS.PENDING;
  const cashOpen = L.isCashShipment(ship) && ship.status === L.SHIPMENT_STATUS.READY
    && ship.paymentStatus === L.PAYMENT_STATUS.CASH_ON_DELIVERY && (Number(ship.custodyCount) || 0) === 0;
  if (!unpaid && !cashOpen) return null;
  const legSnaps = await Promise.all((ship.legIds || []).map((id) => tx.get(db.collection(DEMANDS).doc(id))));
  return (now, by) => {
    const patch = {
      status: L.assertShipmentTransition(ship.status, L.SHIPMENT_STATUS.CANCELLED, 'cancelUnpaidShipment'),
      cancelledAt: now, cancelledBy: by, updatedAt: now,
    };
    if (L.isAssembleAll(ship)) patch['chain.state'] = L.CHAIN_STATE.CANCELLED;
    tx.update(shipRef, patch);
    for (const ls of legSnaps) {
      if (ls.exists && sm.canTransition((ls.data() || {}).status, sm.STATUS.CANCELLED)) {
        tx.update(ls.ref, { status: sm.STATUS.CANCELLED, cancelledBy: by, cancelledAt: now, updatedAt: now });
      }
    }
    if (ship.orderId) {
      tx.update(db.collection(L.ORDERS).doc(String(ship.orderId)), { status: 'cancelled', cancelledAt: now, updatedAt: now });
    }
  };
}

/** Bekor qilingan jo'natma LEG'larining match'lari (inbox) — tranzaksiyadan keyin, idempotent. */
async function closeShipmentMatches(db, shipmentId, now) {
  const s = await db.collection(L.SHIPMENTS).doc(String(shipmentId || '')).get();
  if (!s.exists) return { skipped: 'missing' };
  const legIds = (s.data() || {}).legIds || [];
  for (const legId of legIds) await closeOtherMatches(db, legId, null, 'cancelled', now);
  return { closed: legIds.length };
}

/**
 * NAQD jo'natmani ochish (S5): `awaiting_payment/pending` → `ready/cash_on_delivery`
 * (TRANZAKSIYADA, eskrou `fund()` ning naqd analogi — pul yozuvi YO'Q), so'ng LEG'lar
 * `onShipmentFunded` bilan AYNI yo'l bilan ochiladi (zanjir: hammasi + 48 soat muddat;
 * aks holda LEG-1). Trigger ham shu o'zgarishni ko'radi — ikkalasi idempotent.
 * Chaqiruvchi: Ulgurji tomoni, eskrou buyurtmada SHIP_FUND qiladigan paytda.
 */
async function openCashShipment(deps, shipmentId) {
  const { db, now: nowFn } = deps;
  const now = nowFn ? nowFn() : new Date();
  const ref = db.collection(L.SHIPMENTS).doc(String(shipmentId || ''));
  const r = await db.runTransaction(async (tx) => {
    const s = await tx.get(ref);
    if (!s.exists) throw fail('not-found', 'Jo\'natma topilmadi', 'shipment_missing');
    const ship = s.data() || {};
    if (!L.isCashShipment(ship)) throw fail('failed-precondition', 'Naqd jo\'natma emas', 'not_cash_shipment');
    if (ship.paymentStatus === L.PAYMENT_STATUS.CASH_ON_DELIVERY) return { already: true, before: ship, after: ship };
    if (ship.status !== L.SHIPMENT_STATUS.AWAITING_PAYMENT || ship.paymentStatus !== L.PAYMENT_STATUS.PENDING) {
      throw fail('failed-precondition', 'Jo\'natmani ochib bo\'lmaydi', 'not_payable', { status: ship.status });
    }
    const patch = {
      status: L.assertShipmentTransition(ship.status, L.SHIPMENT_STATUS.READY, 'openCashShipment'),
      paymentStatus: L.assertPaymentTransition(ship.paymentStatus, L.PAYMENT_STATUS.CASH_ON_DELIVERY, 'openCashShipment'),
      fundedAt: now,
      'deliveryPayment.openedAt': now,
      updatedAt: now,
    };
    tx.update(ref, patch);
    return {
      already: false,
      before: ship,
      after: {
        ...ship, status: patch.status, paymentStatus: patch.paymentStatus, fundedAt: now,
      },
    };
  });
  const act = await makeOnShipmentFunded(deps)(r.already ? {} : r.before, r.after, ref.id);
  console.log(JSON.stringify({ action: 'openCashShipment', result: r.already ? 'already' : 'ok', shipmentId: ref.id }));
  return { opened: !r.already, shipmentId: ref.id, activation: act };
}

// ═══════════════════════════════════════════════════════════════════════
// LEG OCHISH (zanjir, 6.1) + MATCHING
// ═══════════════════════════════════════════════════════════════════════

/**
 * `draft` → `active` + matching + push. Modul o'chiq bo'lsa LEG draft'da
 * qoladi (`skipped: 'disabled'`) — keyin admin/qayta urinish ochadi.
 *
 * `opts.allowExpired` — admin qayta ochishi (`adminReactivateLeg`):
 * `expired` → `active` (state machine ruxsat beradi), muddat qaytadan.
 * `opts.resetMatches` — g'olib ochuvchi eski match'larni o'chiradi (pastda).
 *
 * Holat o'tishi TRANZAKSIYADA (2026-10-10, emulatorda isbotlangan): avval
 * LEG tranzaksiyasiz o'qilib, keyin yozilardi —
 *   - to'lov triggeri ↔ qayta rejalash: bekor qilingan eski LEG qayta ochilardi;
 *   - trigger takrori: kuryer olgan (`accepted`) LEG `active`ga qaytardi,
 *     matching uning match'ini `new` qilardi;
 *   - ikki admin qayta ochishi: ikkinchisi birinchining yangi match'larini o'chirardi.
 * Endi faqat BITTA chaqiruv ochadi; joriy marshrutda yo'q LEG ochilmaydi.
 */
async function activateLeg(deps, legId, opts = {}) {
  const { db, now: nowFn } = deps;
  const now = nowFn ? nowFn() : new Date();
  const ref = db.collection(DEMANDS).doc(legId);
  const snap = await ref.get();
  if (!snap.exists) return { skipped: 'missing' };
  const pre = snap.data() || {};
  if (pre.module !== L.MODULE) return { skipped: 'not_logistics' };
  const allowed = opts.allowExpired ? [sm.STATUS.DRAFT, sm.STATUS.EXPIRED] : [sm.STATUS.DRAFT];
  if (!allowed.includes(pre.status)) return { skipped: `status_${pre.status}` };

  const flags = await resolveFlags(db, L.MODULE, CONFIG_REGION);
  if (!flags.enabled) return { skipped: 'disabled' };
  const config = flags.config;
  const ttl = Number((config.logistics || {}).legTtlMinutes) || 3 * 24 * 60;

  const shipmentId = String((pre.attributes || {}).shipmentId || '');
  const shipRef = shipmentId ? db.collection(L.SHIPMENTS).doc(shipmentId) : null;
  const claim = await db.runTransaction(async (tx) => {
    const [legSnap, shipSnap] = await Promise.all([tx.get(ref), shipRef ? tx.get(shipRef) : null]);
    if (!legSnap.exists) return { skipped: 'missing' };
    const d = legSnap.data() || {};
    // Boshqa chaqiruv allaqachon ochdi / kuryer oldi / bekor qilindi.
    if (!allowed.includes(d.status)) return { skipped: `status_${d.status}` };
    const shipData = shipSnap && shipSnap.exists ? (shipSnap.data() || {}) : null;
    const legIds = shipData ? shipData.legIds : null;
    if (Array.isArray(legIds) && !legIds.includes(legId)) return { skipped: 'superseded' };

    // `assemble_all` (2026-11-07): yig'ish paytida LEG muddati = zanjir muddati
    // (alohida LEG o'z TTL'i bilan erta yopilib, zanjirni «teshik» qilmasin).
    // Zanjir yig'ilmayotgan bo'lsa (expired/cancelled) — LEG ochilmaydi.
    let expiresAt = new Date(now.getTime() + ttl * 60000);
    if (shipData && L.isAssembleAll(shipData)) {
      const chain = shipData.chain || {};
      if (chain.state === L.CHAIN_STATE.ASSEMBLING) {
        if (!chain.deadlineAt) return { skipped: 'chain_not_funded' };
        expiresAt = new Date(sm.toMillis(chain.deadlineAt));
      } else if (chain.state !== L.CHAIN_STATE.LOCKED) {
        return { skipped: `chain_${chain.state}` };
      }
    }

    sm.assertTransition(d.status, sm.STATUS.ACTIVE, 'activateLeg');
    const patch = {
      status: sm.STATUS.ACTIVE,
      'timeWindow.expiresAt': expiresAt,
      activatedAt: now,
      updatedAt: now,
    };
    if (d.status === sm.STATUS.EXPIRED) {
      patch.reopenedAt = now;
      patch.reopenReason = opts.reason || 'admin_reactivate';
      patch.reopenCount = Number(d.reopenCount || 0) + 1;
      patch.expiredAt = null;
    }
    tx.update(ref, patch);
    return { d };
  });
  if (claim.skipped) return claim;
  const d = claim.d;

  if (opts.resetMatches) await deleteStaleMatches(db, legId);

  const matchResult = await matchAndNotifyLeg(deps, legId, { ...d, status: sm.STATUS.ACTIVE }, flags, now);
  return { activated: true, matchedBucket: matchResult ? matchResult.matchedBucket : '0' };
}

/**
 * `active` LEG uchun matching + push (activateLeg'dan ajratildi, 2026-11-07:
 * zanjir LEG'i bo'shatilganda / admin qayta ochganda QAYTA matching — xuddi
 * shu yo'l). `demand_matches` qayta yoziladi (`new`); push `demand_push_log`
 * bo'yicha takrorlanmaydi (avval push olgan ijrochiga ikkinchi push yo'q).
 */
async function matchAndNotifyLeg(deps, legId, d, flags, now) {
  const { db, keywordIndex, notify } = deps;
  const ref = db.collection(DEMANDS).doc(legId);
  const config = flags.config;
  const demand = { id: legId, ...d, status: sm.STATUS.ACTIVE };
  const adapter = getAdapter(L.MODULE);
  let matchResult = null;
  if (flags.matchingEnabled && adapter) {
    try {
      matchResult = await runMatching({
        db, demand, config, adapter, sources: adapter.sources, keywordIndex,
      });
      await ref.update({
        'matching.state': matchResult.state,
        'matching.matchedBucket': matchResult.matchedBucket,
        updatedAt: now,
      });
    } catch (e) {
      console.error(`LEG matching xatosi (${legId}): ${e.stack || e.message}`);
      await ref.update({ 'matching.state': sm.MATCHING_STATE.FAILED });
    }
  }
  if (notify && matchResult && matchResult.matchedCount > 0) {
    try {
      await notify(db, demand, matchResult, { flags, config });
    } catch (e) {
      console.error(`LEG push xatosi (${legId}): ${e.message}`);
    }
  }
  return matchResult;
}

/**
 * Zanjir LEG'ini QAYTA matching (ijrochi yig'ish paytida bo'shatdi —
 * `cancelAssignment` → `onReopened`; yoki admin qulfdan keyin qayta ochdi).
 * Faqat `active` LEG; modul o'chiq bo'lsa — hech narsa (LEG `active`da qoladi,
 * zanjir sweeper'i muddatda yopadi).
 */
async function rematchLeg(deps, legId) {
  const { db, now: nowFn } = deps;
  const now = nowFn ? nowFn() : new Date();
  const snap = await db.collection(DEMANDS).doc(legId).get();
  if (!snap.exists) return { skipped: 'missing' };
  const d = snap.data() || {};
  if (d.module !== L.MODULE) return { skipped: 'not_logistics' };
  if (d.status !== sm.STATUS.ACTIVE) return { skipped: `status_${d.status}` };
  const flags = await resolveFlags(db, L.MODULE, CONFIG_REGION);
  if (!flags.enabled) return { skipped: 'disabled' };
  const r = await matchAndNotifyLeg(deps, legId, d, flags, now);
  return { rematched: true, matchedBucket: r ? r.matchedBucket : '0' };
}

/** `cancelAssignment` → `onReopened` (index.js): faqat `assemble_all` LEG'i qayta matching. */
function makeOnLegReopened(deps) {
  return async function onLegReopened({ demandId, demand }) {
    const a = (demand || {}).attributes || {};
    if ((demand || {}).module !== L.MODULE || a.chainMode !== L.CHAIN_MODE.ASSEMBLE_ALL) {
      return { skipped: 'not_chain_leg' };
    }
    const r = await rematchLeg(deps, demandId);
    console.log(JSON.stringify({
      action: 'onLegReopened', legId: demandId, shipmentId: a.shipmentId || null, result: r,
    }));
    return r;
  };
}

/**
 * Qayta ochilgan LEG'ning eski match'lari (`expired`) — matching qaytadan
 * yozadi; eski yozuv qolsa ijrochi inbox'ida «yopiq» bo'lib ko'rinmay qolardi.
 * LEG allaqachon `active`: oraliqda kimdir olsa, uning match'i o'zgargan —
 * `lastUpdateTime` sharti uni O'CHIRMAYDI (xato yutiladi, yozuv qoladi).
 */
async function deleteStaleMatches(db, legId) {
  const old = await db.collection(MATCHES).where('demandId', '==', legId).get();
  for (const m of old.docs) {
    try {
      await (m.updateTime ? m.ref.delete({ lastUpdateTime: m.updateTime }) : m.ref.delete());
    } catch (e) {
      console.warn(`eski match o'chirilmadi (${m.id}): ${e.message}`);
    }
  }
}

/** Trigger: shipments/{id} `paymentStatus` → escrow_funded bo'lganda LEG-1. */
function makeOnShipmentFunded(deps) {
  const { db, now: nowFn } = deps;
  return async function onShipmentFunded(before, after, shipmentId) {
    const was = (before || {}).paymentStatus;
    const is = (after || {}).paymentStatus;
    // Eskrou tushdi YOKI naqd jo'natma ochildi (S5) — ikkalasida ham LEG'lar ochiladi.
    if (!L.isCustodyFunded(after) || was === is) return { skipped: 'no_change' };
    const legIds = Array.isArray(after.legIds) ? after.legIds : [];
    if (!legIds.length) return { skipped: 'no_legs' };
    // Bog'langan qabul qiluvchiga «Сизга посилка келмоқда» (ega 2026-11-29) — to'langach
    // (posilka haqiqatan yo'lga chiqadi). Ulgurji jo'natmasi — o'z xabarlari bor, tegilmaydi.
    if (!isWholesaleRecord(after)) {
      try {
        const link = await db.collection(L.SHIPMENTS).doc(shipmentId).collection('private').doc(RECIPIENT_LINK_DOC).get();
        const recipientId = link.exists ? toCanonicalId((link.data() || {}).recipientId || '') : '';
        if (recipientId) {
          await writeRecipientIncomingNews(db, {
            orderId: after.orderId, shipmentId, recipientId, ownerId: after.ownerId,
            trackingNumber: after.trackingNumber || '', now: nowFn ? nowFn() : new Date(),
          });
        }
      } catch (e) {
        console.error(JSON.stringify({
          action: 'onShipmentFunded.notify', result: 'error', errorCode: 'RECIPIENT_NEWS_FAILED', shipmentId, message: e.message,
        }));
      }
    }
    if (L.isAssembleAll(after)) return activateChain(deps, shipmentId);
    const r = await activateLeg(deps, legIds[0]);
    console.log(`onShipmentFunded ${shipmentId}: ${JSON.stringify(r)}`);
    return r;
  };
}

/**
 * `assemble_all` (ega qarori 2026-11-07): to'lov tushdi → yig'ish muddati
 * (`chain.deadlineAt = fundedAt + chainAssemblyHours`, soat to'lov paytidan —
 * pul to'langan) BIR MARTA tranzaksiyada yoziladi (trigger takrori muddatni
 * cho'zmaydi), so'ng BARCHA draft LEG mavjud `activateLeg` bilan ochiladi
 * (matching + har LEG mos ijrochilariga push). `activateLeg` idempotent.
 */
async function activateChain(deps, shipmentId) {
  const { db, now: nowFn } = deps;
  const now = nowFn ? nowFn() : new Date();
  const config = await getModuleConfig(db, L.MODULE, CONFIG_REGION);
  const hours = L.chainAssemblyHoursOf(config);
  const shipRef = db.collection(L.SHIPMENTS).doc(shipmentId);
  const st = await db.runTransaction(async (tx) => {
    const snap = await tx.get(shipRef);
    if (!snap.exists) return { skipped: 'missing' };
    const ship = snap.data() || {};
    const chain = ship.chain || {};
    if (!L.isCustodyFunded(ship)) return { skipped: `payment_${ship.paymentStatus}` };
    if (chain.state !== L.CHAIN_STATE.ASSEMBLING) return { skipped: `chain_${chain.state}` };
    const legIds = Array.isArray(ship.legIds) ? ship.legIds : [];
    if (chain.deadlineAt) return { legIds, deadlineAt: chain.deadlineAt, already: true };
    const deadlineAt = L.chainDeadlineFrom(ship.fundedAt || now, hours);
    tx.update(shipRef, { 'chain.deadlineAt': deadlineAt, updatedAt: now });
    return { legIds, deadlineAt, already: false };
  });
  if (st.skipped) {
    console.log(JSON.stringify({ action: 'onShipmentFunded.chain', shipmentId, result: 'skipped', reason: st.skipped }));
    return st;
  }
  const results = [];
  for (const legId of st.legIds) {
    try {
      results.push(await activateLeg(deps, legId));
    } catch (e) {
      // Bitta LEG yiqilsa qolganlari ochilaveradi; draft qolgani legChainSweeper ochadi.
      results.push({ error: true });
      console.error(JSON.stringify({
        action: 'onShipmentFunded.chain', result: 'error', errorCode: 'LEG_ACTIVATE_FAILED',
        shipmentId, legId, message: e.message,
      }));
    }
  }
  const activated = results.filter((r) => r && r.activated).length;
  console.log(JSON.stringify({
    action: 'onShipmentFunded.chain', shipmentId, result: 'ok', legCount: st.legIds.length, activated,
    deadlineAlreadySet: st.already,
  }));
  return { chain: true, activated, legCount: st.legIds.length, results };
}

/**
 * SWEEPER: zanjir qotib qolmasin (audit L3c). LEG ochilishi uch joyda
 * «bir martalik» edi va xatosi faqat logga tushardi:
 *   - eskrou triggeri (`onShipmentFunded`) -> LEG-1;
 *   - `scanHandover` -> keyingi LEG;
 *   - `adminPlanShipmentRoute` -> yangi LEG-1.
 * Biri yiqilsa LEG `draft`da qoladi, kuryerga ko'rinmaydi, pul eskrouda.
 *
 * Bu sweeper TO'LANGAN (`escrow_funded`) jo'natmalarning ochilishi KERAK
 * bo'lgan BITTA LEG'ini tekshiradi va `draft` bo'lsa mavjud `activateLeg`ni
 * chaqiradi (u tranzaksion va idempotent: boshqa chaqiruv ochgan / bekor
 * qilingan / joriy marshrutda yo'q LEG'ni `skipped` qiladi):
 *   - `ready` jo'natma (hali olinmagan) -> LEG-1 (`legIds[0]`);
 *   - `in_transit` jo'natma -> `currentLegId`dan keyingi LEG (faqat
 *     `openNextLegOn: 'in_progress'` bo'lganda — scanHandover bilan bir xil).
 * Jo'natma uchun faqat 1 ta LEG hujjati o'qiladi (N+1 emas).
 *
 * Chegara: holat bo'yicha tenglik filtri + hujjat ID tartibi (yangi indeks
 * kerak emas), sahifa `batchSize`, bir aylanishda eng ko'pi `maxPages` sahifa.
 * Soni chegaradan oshsa `truncated: true` logga tushadi (jim yo'qolmaydi).
 * Yo'lda/tayyor jo'natmalar yetkazilgach shu holatlardan chiqadi.
 */
function makeLegChainSweeper(deps) {
  const { db, batchSize = 100, maxPages = 10 } = deps;

  return async function legChainSweeper() {
    const startedAt = Date.now();
    // Zanjir muddati (assemble_all) — modul o'chiq bo'lsa HAM: bu pulni
    // qaytarish (refund) yo'li, kill switch uni to'xtatmasin.
    const expiry = await sweepExpiredChains(deps);
    const flags = await resolveFlags(db, L.MODULE, CONFIG_REGION);
    if (!flags.enabled) {
      console.log(JSON.stringify({ action: 'legChainSweeper', result: 'skipped', reason: 'disabled', chainExpired: expiry.expired }));
      return { scanned: 0, opened: 0, failed: 0, truncated: false, skipped: 'disabled', chainExpired: expiry.expired };
    }
    const openNext = (((flags.config || {}).logistics || {}).openNextLegOn || 'in_progress') === 'in_progress';
    const out = { scanned: 0, opened: 0, failed: 0, truncated: false, chainExpired: expiry.expired };

    const openDraft = async (shipmentId, legId, idx) => {
      try {
        const ls = await db.collection(DEMANDS).doc(legId).get();
        if (!ls.exists || (ls.data() || {}).status !== sm.STATUS.DRAFT) return;
        const r = await activateLeg(deps, legId);
        if (r && r.activated) out.opened += 1;
        console.log(JSON.stringify({
          action: 'legChainSweeper.activate', shipmentId, legId, legIndex: idx, result: r,
        }));
      } catch (e) {
        out.failed += 1;
        console.error(JSON.stringify({
          action: 'legChainSweeper.activate', result: 'error', errorCode: 'LEG_ACTIVATE_FAILED',
          shipmentId, legId, message: e.message,
        }));
      }
    };

    const handle = async (shipmentId, ship, status) => {
      if (!L.isCustodyFunded(ship)) return;
      const legIds = Array.isArray(ship.legIds) ? ship.legIds : [];
      if (L.isAssembleAll(ship)) {
        // Yig'ish paytida BARCHA draft LEG ochilishi kerak (trigger yiqilgan bo'lsa).
        // Muddat yozilmagan bo'lsa — avval activateChain (u muddatni yozadi va ochadi).
        const chain = ship.chain || {};
        if (chain.state !== L.CHAIN_STATE.ASSEMBLING) return;
        if (!chain.deadlineAt) {
          try { await activateChain(deps, shipmentId); } catch (e) {
            out.failed += 1;
            console.error(JSON.stringify({
              action: 'legChainSweeper.chain', result: 'error', errorCode: 'CHAIN_ACTIVATE_FAILED', shipmentId, message: e.message,
            }));
          }
          return;
        }
        for (let i = 0; i < legIds.length; i += 1) await openDraft(shipmentId, legIds[i], i);
        return;
      }
      let idx = 0;
      if (status === L.SHIPMENT_STATUS.IN_TRANSIT) {
        const cur = legIds.indexOf(ship.currentLegId);
        if (cur < 0 || !openNext) return;
        idx = cur + 1;
      }
      if (idx >= legIds.length) return;
      await openDraft(shipmentId, legIds[idx], idx);
    };

    for (const status of [L.SHIPMENT_STATUS.READY, L.SHIPMENT_STATUS.IN_TRANSIT]) {
      let last = null;
      for (let page = 0; page < maxPages; page += 1) {
        let q = db.collection(L.SHIPMENTS).where('status', '==', status).orderBy('__name__').limit(batchSize);
        if (last) q = q.startAfter(last);
        const snap = await q.get();
        for (const sd of snap.docs) {
          out.scanned += 1;
          await handle(sd.id, sd.data() || {}, status);
        }
        if (snap.size < batchSize) break;
        last = snap.docs[snap.docs.length - 1];
        if (page === maxPages - 1) out.truncated = true;
      }
    }
    console.log(JSON.stringify({ action: 'legChainSweeper', result: 'ok', ...out, durationMs: Date.now() - startedAt }));
    return out;
  };
}

// ═══════════════════════════════════════════════════════════════════════
// ZANJIR MUDDATI (assemble_all, ega qarori 2026-11-07)
// ═══════════════════════════════════════════════════════════════════════

/**
 * Ilova ichidagi xabar matni — PROPOSED (ega tahrirlaydi), 3 tilda
 * (uz_Cyrl + uz_Latn + ru). `title`/`body` — mavjud `admin_news` o'quvchisi
 * uchun (Lotin, `capabilities.js` TAXI_DUE_NEWS bilan bir xil naqsh), `i18n` — qo'shimcha.
 */
const CHAIN_EXPIRED_NEWS = {
  sender: {
    uz_Latn: { title: 'Jönatma bekor qilindi', body: 'Belgilangan muddatda barça kuryerlar topilmadi. Tölov hamyoningizga qaytariladi.' },
    uz_Cyrl: { title: 'Жўнатма бекор қилинди', body: 'Белгиланган муддатда барча курьерлар топилмади. Тўлов ҳамёнингизга қайтарилади.' },
    ru: { title: 'Отправка отменена', body: 'За отведённое время не удалось найти всех курьеров. Оплата будет возвращена на ваш кошелёк.' },
  },
  courier: {
    uz_Latn: { title: 'Jönatma bekor qilindi', body: 'Marşrutning hamma qismiga kuryer topilmadi — siz olgan qism ham bekor böldi.' },
    uz_Cyrl: { title: 'Жўнатма бекор қилинди', body: 'Маршрутнинг ҳамма қисмига курьер топилмади — сиз олган қисм ҳам бекор бўлди.' },
    ru: { title: 'Отправка отменена', body: 'Не удалось найти курьеров на все участки маршрута — ваш участок тоже отменён.' },
  },
};

/**
 * Muddati o'tgan yig'ilayotgan zanjirlar. So'rov: `chain.state == assembling`
 * VA `chain.deadlineAt <= now` — kompozit indeks (`relay_chain_indexes.json`).
 * Chegara: `batchSize`; har jo'natma alohida tranzaksiyada qayta tekshiriladi.
 */
async function sweepExpiredChains(deps) {
  const { db, now: nowFn, batchSize = 100 } = deps;
  const now = nowFn ? nowFn() : new Date();
  const out = { expired: 0, failed: 0 };
  let snap;
  try {
    snap = await db.collection(L.SHIPMENTS)
      .where('chain.state', '==', L.CHAIN_STATE.ASSEMBLING)
      .where('chain.deadlineAt', '<=', now)
      .limit(batchSize)
      .get();
  } catch (e) {
    console.error(JSON.stringify({ action: 'legChainSweeper.chainExpiry', result: 'error', errorCode: 'CHAIN_EXPIRY_QUERY_FAILED', message: e.message }));
    out.failed += 1;
    return out;
  }
  for (const d of snap.docs) {
    try {
      const r = await expireChain(deps, d.id, now);
      if (r && r.expired) out.expired += 1;
    } catch (e) {
      out.failed += 1;
      console.error(JSON.stringify({
        action: 'legChainSweeper.chainExpiry', result: 'error', errorCode: 'CHAIN_EXPIRE_FAILED', shipmentId: d.id, message: e.message,
      }));
    }
  }
  return out;
}

/**
 * Bitta zanjir: TRANZAKSIYADA qayta tekshiriladi (shu orada oxirgi LEG olinib
 * qulflangan / egasi bekor qilgan bo'lsa — tegilmaydi). Yozuv:
 *   - SHIPMENT `ready → cancelled` (`cancelledBy: 'assembly_expired'`),
 *     `chain.state = expired`, eskrou → `refund_pending` (mavjud refund yo'li:
 *     `functions/relay_escrow.js`, kalit `relayRefund:{id}` — idempotent);
 *   - barcha LEG → `cancelled`; `logistics_audit` (16-band).
 * Tranzaksiyadan KEYIN: match'lar yopiladi, ORDER holati, ilova ichidagi xabar
 * (jo'natuvchi + LEG olgan kuryerlar; hujjat ID deterministik — takror yo'q).
 */
async function expireChain(deps, shipmentId, now) {
  const { db } = deps;
  const shipRef = db.collection(L.SHIPMENTS).doc(shipmentId);
  const out = await db.runTransaction(async (tx) => {
    const snap = await tx.get(shipRef);
    if (!snap.exists) return { skipped: 'missing' };
    const ship = snap.data() || {};
    const chain = ship.chain || {};
    if (!L.isAssembleAll(ship) || chain.state !== L.CHAIN_STATE.ASSEMBLING) return { skipped: `chain_${chain.state}` };
    if (!chain.deadlineAt || sm.toMillis(chain.deadlineAt) > now.getTime()) return { skipped: 'not_due' };
    if ((Number(ship.custodyCount) || 0) > 0 || !L.canTransitionShipment(ship.status, L.SHIPMENT_STATUS.CANCELLED)) {
      // Yig'ilmagan zanjirda custody bo'lishi mumkin emas (pickup qulfni talab qiladi).
      return { skipped: 'not_cancellable', status: ship.status };
    }
    const legIds = Array.isArray(ship.legIds) ? ship.legIds : [];
    const legSnaps = await Promise.all(legIds.map((id) => tx.get(db.collection(DEMANDS).doc(id))));

    const patch = {
      status: L.assertShipmentTransition(ship.status, L.SHIPMENT_STATUS.CANCELLED, 'chainExpired'),
      cancelledAt: now,
      cancelledBy: 'assembly_expired',
      'chain.state': L.CHAIN_STATE.EXPIRED,
      'chain.expiredAt': now,
      updatedAt: now,
    };
    // Ulgurji (S7, 2026-11-14): yetkazish haqini XARIDOR to'lagan — jo'natuvchi (sotuvchi)
    // hamyoniga REFUND YO'Q. Eskrou: `wholesale_refund_pending` (hech bir mavjud trigger
    // tegmaydi; Ulgurji tomoni pulni `escrow:wholesale:{order}`ga qaytaradi). Naqd: pul yo'q.
    const wholesale = isWholesaleRecord(ship);
    let refund = false;
    let refundTarget = null;
    if (ship.paymentStatus === L.PAYMENT_STATUS.ESCROW_FUNDED) {
      const to = wholesale ? L.PAYMENT_STATUS.WHOLESALE_REFUND_PENDING : L.PAYMENT_STATUS.REFUND_PENDING;
      patch.paymentStatus = L.assertPaymentTransition(ship.paymentStatus, to, 'chainExpired');
      refund = !wholesale;
      refundTarget = wholesale ? 'wholesale' : 'sender_wallet';
    }
    tx.update(shipRef, patch);
    const couriers = [];
    for (const s of legSnaps) {
      if (!s.exists) continue;
      const l = s.data() || {};
      const p = (l.assignment || {}).providerId;
      if (p && l.status === sm.STATUS.ACCEPTED && !couriers.includes(p)) couriers.push(p);
      if (sm.canTransition(l.status, sm.STATUS.CANCELLED)) {
        tx.update(s.ref, { status: sm.STATUS.CANCELLED, cancelledBy: 'assembly_expired', cancelledAt: now, updatedAt: now });
      }
    }
    // O'ZGARMAS hodisa (16-band) — Ulgurji tomoni shu yoki jo'natmaning `chain.state`
    // o'zgarishiga tayanadi. Qo'shimcha kalitlar faqat Ulgurji/naqd jo'natmada.
    tx.set(db.collection(TARIFF_AUDIT).doc(`chain_expired_${shipmentId}`), {
      kind: 'chain_expired', shipmentId, orderId: ship.orderId || null, legCount: legIds.length,
      claimed: Number(chain.claimed) || 0, refundPending: refund, by: 'system', at: now,
      ...(wholesale ? {
        source: ship.source || null,
        wholesaleOrderId: ship.wholesaleOrderId || null,
        refundTarget,
        paymentStatusAfter: patch.paymentStatus || ship.paymentStatus || null,
        deliveryPaymentMethod: L.isCashShipment(ship) ? L.DELIVERY_PAYMENT_METHOD.CASH : L.DELIVERY_PAYMENT_METHOD.ESCROW,
      } : {}),
    });
    return {
      expired: true, legIds, couriers, ownerId: ship.ownerId, orderId: ship.orderId || null,
      trackingNumber: ship.trackingNumber || '', refund, claimed: Number(chain.claimed) || 0,
      wholesale, wholesaleOrderId: ship.wholesaleOrderId || null, refundTarget,
    };
  });
  if (!out.expired) return out;

  try {
    for (const legId of out.legIds) await closeOtherMatches(db, legId, null, 'cancelled', now);
    await recomputeOrderStatus(db, out.orderId, now);
  } catch (e) {
    console.error(JSON.stringify({
      action: 'chainExpired.after', result: 'error', errorCode: 'CHAIN_EXPIRE_POST_STEPS_FAILED', shipmentId, message: e.message,
    }));
  }
  try {
    // Ulgurji: jo'natuvchi (sotuvchi) to'lamagan — «to'lov hamyoningizga qaytariladi» matni
    // NOTO'G'RI bo'lardi. Sotuvchi/xaridorga xabarni Ulgurji tomoni yuboradi (o'z matni bilan).
    if (!out.wholesale) await writeChainNews(db, shipmentId, out.ownerId, 'sender', out.trackingNumber, now);
    for (const p of out.couriers) await writeChainNews(db, shipmentId, p, 'courier', out.trackingNumber, now);
  } catch (e) {
    console.error(JSON.stringify({
      action: 'chainExpired.notify', result: 'error', errorCode: 'CHAIN_EXPIRE_NOTIFY_FAILED', shipmentId, message: e.message,
    }));
  }
  console.log(JSON.stringify({
    action: 'chainExpired', result: 'ok', shipmentId, orderId: out.orderId, legCount: out.legIds.length,
    claimed: out.claimed, couriers: out.couriers.length, refundPending: out.refund,
    ...(out.wholesale ? { wholesaleOrderId: out.wholesaleOrderId, refundTarget: out.refundTarget } : {}),
  }));
  return out;
}

/** `admin_news` (mavjud shaxsiy inbox) — ID deterministik (21-band: takror xabar yo'q). */
async function writeChainNews(db, shipmentId, userId, role, trackingNumber, now) {
  const uid = toCanonicalId(userId || '');
  if (!uid) return;
  const t = CHAIN_EXPIRED_NEWS[role];
  const suffix = trackingNumber ? ` (${trackingNumber})` : '';
  await db.collection('admin_news').doc(`chainExpired_${shipmentId}_${uid}`).set({
    title: t.uz_Latn.title + suffix,
    body: t.uz_Latn.body,
    i18n: {
      uz_Latn: { title: t.uz_Latn.title + suffix, body: t.uz_Latn.body },
      uz_Cyrl: { title: t.uz_Cyrl.title + suffix, body: t.uz_Cyrl.body },
      ru: { title: t.ru.title + suffix, body: t.ru.body },
    },
    category: 'warning',
    audience: 'user',
    targetUserId: uid,
    source: 'logistics',
    dataType: 'logistics_chain_expired',
    shipmentId,
    priority: 6,
    createdAt: now,
  });
}
// ═══════════════════════════════════════════════════════════════════════
// QABUL QILUVCHINI BOG'LASH VA ESLATMALAR (ega 2026-11-29)
// ═══════════════════════════════════════════════════════════════════════
//
// «Агар қабул қилувчи рўйхатдан ўтса, курьернинг ҳаракатини кузатиши мумкин.
// Бу ҳақда жўнатувчига АВАдан хабар-эслатма борсин».
//   - Bog'lash: buyurtma paytida `users/{telefon}` bor bo'lsa → `shipment.recipientId`;
//     keyin ro'yxatdan o'tsa — `listIncomingParcels` birinchi ochilganda (lazy).
//   - Eslatma: `admin_news` (mavjud shaxsiy inbox), 3 til, ID deterministik.

const PARCEL_NEWS = {
  // BITTA neytral matn (ro'yxatdan o'tgan/o'tmaganiga qarab FARQLANMAYDI): aks holda istalgan
  // telefon AVA foydalanuvchisimi — buyurtma ochib bilib olish mumkin bo'lardi (40-band, PII).
  senderHint: {
    uz_Cyrl: { title: 'Қабул қилувчи курьерни кузатиши мумкин', body: 'Қабул қилувчи AVA\'да рўйхатдан ўтган бўлса, посилка ва курьер ҳаракатини AVA иловасида кузатиши мумкин. Ҳали рўйхатдан ўтмаган бўлса — унга AVA иловасини юборинг.' },
    uz_Latn: { title: 'Qabul qiluvçi kuryerni kuzatişi mumkin', body: 'Qabul qiluvçi AVA\'da röyxatdan ötgan bölsa, posilka va kuryer harakatini AVA ilovasida kuzatişi mumkin. Hali röyxatdan ötmagan bölsa — unga AVA ilovasini yuboring.' },
    ru: { title: 'Получатель может следить за курьером', body: 'Если получатель зарегистрирован в AVA, он может следить за посылкой и движением курьера в приложении AVA. Если ещё нет — отправьте ему приложение AVA.' },
  },
  recipientIncoming: {
    // Yo'l — ilovadagi haqiqiy nomlar: bosh ekran «Жўнатма» (`parcel`) → «Менга келаётган посилкалар».
    uz_Cyrl: { title: 'Сизга посилка келмоқда', from: (n) => `${n} сизга посилка жўнатди.`, anon: 'Сизга посилка жўнатилди.', tail: ' Ҳолатини ва курьерни AVA → «Жўнатма» → «Менга келаётган посилкалар» бўлимида кузатинг.' },
    uz_Latn: { title: 'Sizga posilka kelmoqda', from: (n) => `${n} sizga posilka jönatdi.`, anon: 'Sizga posilka jönatildi.', tail: ' Holatini va kuryerni AVA → «Jönatma» → «Menga kelayotgan posilkalar» bölimida kuzating.' },
    ru: { title: 'Вам едет посылка', from: (n) => `${n} отправил(а) вам посылку.`, anon: 'Вам отправили посылку.', tail: ' Следите за статусом и курьером: AVA → «Посылка» → «Входящие посылки».' },
  },
};

/** Telefon egasi AVA foydalanuvchisimi → kanon ID; jo'natuvchining o'zi yoki yo'q bo'lsa `null`. */
async function registeredUserIdOf(db, phone, ownerId) {
  const canon = toCanonicalId(phone || '');
  if (!canon || canon === ownerId) return null;
  for (const id of candidateIdsFor(canon)) {
    const s = await db.collection('users').doc(id).get();
    if (s.exists) return canon;
  }
  return null;
}

/** Ism — `users` (repo naqshi `name || fullName || displayName`); yo'q bo'lsa bo'sh (o'ylab topilmaydi). */
async function userDisplayNameOf(db, userId) {
  for (const id of candidateIdsFor(toCanonicalId(userId || ''))) {
    const s = await db.collection('users').doc(id).get();
    if (s.exists) {
      const u = s.data() || {};
      return String(u.name || u.fullName || u.displayName || '').trim().slice(0, 80);
    }
  }
  return '';
}

/** Bitta mavjud hujjat bo'lsa yozilmaydi (trigger/qayta urinish takrori — 21-band). */
async function setNewsOnce(ref, doc) {
  if ((await ref.get()).exists) return false;
  await ref.set(doc);
  return true;
}

async function writeSenderTrackingHint(db, orderId, ownerId, trackingNumber, now) {
  const t = PARCEL_NEWS.senderHint;
  const suffix = trackingNumber ? ` (${trackingNumber})` : '';
  await setNewsOnce(db.collection('admin_news').doc(`parcelTrackHint_${orderId}`), {
    title: t.uz_Latn.title + suffix,
    body: t.uz_Latn.body,
    i18n: {
      uz_Latn: { title: t.uz_Latn.title + suffix, body: t.uz_Latn.body },
      uz_Cyrl: { title: t.uz_Cyrl.title + suffix, body: t.uz_Cyrl.body },
      ru: { title: t.ru.title + suffix, body: t.ru.body },
    },
    category: 'info',
    audience: 'user',
    targetUserId: ownerId,
    source: 'logistics',
    dataType: 'logistics_recipient_tracking_hint',
    orderId,
    priority: 4,
    createdAt: now,
  });
}

/** Qabul qiluvchiga: «Сизга посилка келмоқда» — buyurtma bo'yicha BIR MARTA (ko'p posilka — bitta xabar). */
async function writeRecipientIncomingNews(db, { orderId, shipmentId, recipientId, ownerId, trackingNumber, now }) {
  const uid = toCanonicalId(recipientId || '');
  if (!uid) return;
  const senderName = await userDisplayNameOf(db, ownerId);
  const t = PARCEL_NEWS.recipientIncoming;
  const suffix = trackingNumber ? ` (${trackingNumber})` : '';
  const body = (lang) => (senderName ? t[lang].from(senderName) : t[lang].anon) + t[lang].tail;
  await setNewsOnce(db.collection('admin_news').doc(`parcelIncoming_${orderId || shipmentId}_${uid}`), {
    title: t.uz_Latn.title + suffix,
    body: body('uz_Latn'),
    i18n: {
      uz_Latn: { title: t.uz_Latn.title + suffix, body: body('uz_Latn') },
      uz_Cyrl: { title: t.uz_Cyrl.title + suffix, body: body('uz_Cyrl') },
      ru: { title: t.ru.title + suffix, body: body('ru') },
    },
    category: 'info',
    audience: 'user',
    targetUserId: uid,
    source: 'logistics',
    dataType: 'logistics_parcel_incoming',
    shipmentId,
    priority: 5,
    createdAt: now,
  });
}

/**
 * Посилка қадами хабари (эга 2026-12-17): жўнатувчи + боғланган қабул қилувчи, 3 тил, курьер
 * исми/машинаси/рақами, телефонсиз (`notify/parcel_notify.js`). «Best effort»: асосий амал
 * (транзакция) аллақачон бажарилган — хато фақат логга тушади, чақирувни йиқитмайди.
 * Улгуржи жўнатмаси ҲАМ (сотувчи = жўнатувчи, харидор = `shipment.recipientId`): нақд жўнатмалар
 * фақат Улгуржида, эга «нақдда ҳам» деди; `wholesale_events` курьер қадамларини хабар қилмайди
 * (такрор йўқ). Қайтиш жўнатмасида эгаси = қабул қилувчи — битта хабар (`notifyParcelStep` такрорсиз).
 * Қабул қилувчи AVA'да йўқ (боғланмаган) — фақат жўнатувчи; ҳеч нарса бузилмайди.
 * Идемпотент: `idKey` детерминистик, ҳужжат `create()` — қайта чақириш хавфсиз.
 */
async function notifyParcelStepSafe(deps, {
  event, shipmentId, legId, legIndex, legCount, courierId, idKey,
}) {
  const { db, now: nowFn } = deps;
  const startedAt = Date.now();
  try {
    const shipRef = db.collection(L.SHIPMENTS).doc(String(shipmentId || ''));
    const s = await shipRef.get();
    if (!s.exists) return { skipped: 'shipment_missing' };
    const ship = s.data() || {};
    const recipientId = await linkedRecipientIdOf(shipRef, ship);
    const r = await parcelNotify.notifyParcelStep(db, {
      event,
      idKey,
      shipmentId: shipRef.id,
      ownerId: ship.ownerId,
      recipientId,
      courierId,
      trackingNumber: ship.trackingNumber || '',
      legIndex,
      legCount,
      now: nowFn ? nowFn() : new Date(),
    });
    console.log(JSON.stringify({
      action: 'parcelStepNotify', event, shipmentId: shipRef.id, legId: legId || null, result: 'ok',
      sent: r.sent, duplicate: r.duplicate, targets: r.targets, duration: Date.now() - startedAt,
    }));
    return r;
  } catch (e) {
    console.error(JSON.stringify({
      action: 'parcelStepNotify', event, shipmentId: shipmentId || null, legId: legId || null, result: 'error',
      errorCode: 'PARCEL_STEP_NOTIFY_FAILED', message: String((e && e.message) || e).slice(0, 200),
    }));
    return { error: true };
  }
}

// ═══════════════════════════════════════════════════════════════════════
// ORDER holati (derived) — har o'zgarishdan keyin
// ═══════════════════════════════════════════════════════════════════════

async function recomputeOrderStatus(db, orderId, now) {
  if (!orderId) return null;
  const snap = await db.collection(L.SHIPMENTS).where('orderId', '==', orderId).get();
  const statuses = snap.docs.map((d) => (d.data() || {}).status);
  const status = L.deriveOrderStatus(statuses);
  const ref = db.collection(L.ORDERS).doc(orderId);
  const cur = await ref.get();
  if (!cur.exists) return status;
  if ((cur.data() || {}).status !== status) await ref.update({ status, updatedAt: now });
  return status;
}

// ═══════════════════════════════════════════════════════════════════════
// IJROCHI: LEG'ni OLISH (birinchi qabul g'olib)
// ═══════════════════════════════════════════════════════════════════════

/**
 * Ijrochi hali ham shu LEG'ni olishga haqlimi (audit L6). Match hujjati
 * matching paytidagi holat: undan keyin capability bekor qilinishi, qarz
 * bloki, trust/moderator bloki yoki sinov ro'yxatidan chiqarish mumkin.
 * Qoidalar QAYTA YOZILMAYDI — matcher bilan bir xil hardFilterReason
 * (trust, blok, qarz, adapter.isEligible: hudud + INTERNAL bosqich).
 *
 * Ijrochi ma'lumoti tranzaksiyadan OLDIN yuklanadi (users -> accountId ->
 * capability + provider_stats); LEG o'zi tranzaksiya ichida o'qiladi.
 */
async function loadAcceptCandidates(db, providerId) {
  const doc = await capabilitiesSource.fetchForProvider(db, providerId);
  const out = [];
  if (!doc) return out;
  const services = new Set();
  for (const list of Object.values(SERVICES_BY_LEG_KIND)) for (const s of list) services.add(s);
  for (const service of services) {
    if (!caps.isEligible(doc, service)) continue;
    const svc = doc[service] || {};
    // Manba qoidasi bilan bir xil: kuryer faqat posilka oladiganlar.
    if (service === 'courier' && svc.acceptsParcels !== true) continue;
    out.push({
      providerId,
      accountId: doc.id,
      source: 'capabilities',
      viaService: service,
      regionIds: svc.regionIds || [],
      districtIds: svc.districtIds || [],
      acceptsParcels: svc.acceptsParcels === true,
      capabilityStatus: caps.statusOf(doc, service),
      // Kuryer toifasi (2026-10-31): adapter LEG toifasini shu ikkisidan tekshiradi (matcher bilan bir xil).
      raw: svc,
      courierScopeReview: service === 'courier' ? ((doc.review || {}).courierScopes || {}) : null,
    });
  }
  await attachStats(db, out);
  return out;
}

function assertStillEligible(legId, leg, candidates, config) {
  const adapter = getAdapter(L.MODULE);
  if (!adapter) throw fail('unimplemented', 'logistics adapteri ulanmagan');
  const kind = ((leg.attributes || {}).legKind) || 'direct';
  const services = SERVICES_BY_LEG_KIND[kind] || SERVICES_BY_LEG_KIND.direct;
  const demand = { id: legId, ...leg };
  let why = 'capability_not_eligible';
  for (const c of candidates) {
    if (!services.includes(c.viaService)) continue;
    const r = hardFilterReason(demand, c, config, adapter);
    if (!r) return;
    why = r;
  }
  // Foydalanuvchi matni match yo'qligi bilan bir xil (sababni oshkor qilmaymiz).
  // `not_matched` — mavjud kod (ilova matni bor, parity fixture'da); sabab `why`da (ichki).
  throw fail('permission-denied', 'Bu jo\'natma sizga mos emas', 'not_matched', { why });
}

// ─── ZANJIR (assemble_all, ega qarori 2026-11-07) ──────────────────────

/** LEG zanjirda «olingan» hisoblanadimi (ijrochisi bor, bekor/muddati o'tmagan). */
function isClaimedLeg(d) {
  return !!d && !!(d.assignment || {}).providerId
    && [sm.STATUS.ACCEPTED, sm.STATUS.IN_PROGRESS, sm.STATUS.COMPLETED].includes(d.status);
}
const providerOf = (d) => (isClaimedLeg(d) ? (d.assignment || {}).providerId : null);

/**
 * `shipments.chain.selfTransferLegIds` (klient shartnomasi, 2026-11-07): oldingi
 * LEG ham AYNAN shu kuryerniki bo'lgan LEG ID'lari — klient «o'zimga topshirish»
 * tugmasini shu bilan ko'rsatadi. Telefon YO'Q (40-band): `legAssignments`
 * zanjir jo'natmasida yozilmaydi. `legs` — [{id, d}] marshrut tartibida.
 */
function selfTransferLegIdsOf(legs) {
  const out = [];
  for (let i = 1; i < legs.length; i += 1) {
    const p = providerOf(legs[i].d);
    if (p && p === providerOf(legs[i - 1].d)) out.push(legs[i].id);
  }
  return out;
}

/**
 * Yig'ish holatida olish mumkinmi. Qulfdan keyin faqat admin qayta ochgan
 * (`chainReopenedAt`) LEG olinadi (`adminReopenChainLeg`).
 */
function assertChainAcceptable(ship, leg, now) {
  const chain = ship.chain || {};
  const deadlinePassed = chain.deadlineAt && sm.toMillis(chain.deadlineAt) <= now.getTime();
  if (chain.state === L.CHAIN_STATE.EXPIRED
    || (chain.state === L.CHAIN_STATE.ASSEMBLING && deadlinePassed)) {
    throw fail('failed-precondition', 'Jo\'natma muddati tugadi', L.CHAIN_ERROR.EXPIRED);
  }
  if (chain.state === L.CHAIN_STATE.LOCKED) {
    if (!leg.chainReopenedAt) throw fail('failed-precondition', 'Bu jo\'natma uchun kuryerlar to\'liq', L.CHAIN_ERROR.LOCKED);
    return;
  }
  if (chain.state !== L.CHAIN_STATE.ASSEMBLING || !chain.deadlineAt) {
    throw fail('failed-precondition', 'Jo\'natma hali to\'lanmagan yoki yopilgan', 'shipment_not_ready');
  }
}

/**
 * Zanjir to'liq tayinlanganda kontaktlar (1-pog'ona). Har LEG uchun:
 *   olish telefoni (`ownerPhone`, mavjud kalit) — LEG-1: jo'natuvchi;
 *   keyingilari: OLDINGI LEG ijrochisi (jo'natuvchi telefoni LEG-2+ ga HECH QACHON);
 *   `nextProviderPhone` — keyingi LEG ijrochisi (oxirgisida yo'q).
 * Posilkani allaqachon olgan (`in_progress`) LEG'ning 2-pog'ona kontakti
 * buzilmaydi — faqat `nextProviderPhone` yangilanadi; `completed` tegilmaydi.
 * `extraFor` — shu tranzaksiyada boshqa maydonlar ham yoziladigan match (bitta yozuv).
 */
function chainContactWrites(tx, db, legs, extraFor, pins) {
  // Marshrut oldindan (ega 2026-11-29): zanjir qulflanganda HAR LEG kuryeriga ikkala nuqta.
  const route = (pins || {}).route || null;
  const senderPin = (pins || {}).senderPin || null;
  for (let i = 0; i < legs.length; i += 1) {
    const x = legs[i];
    const p = providerOf(x.d);
    if (!p) continue;
    const prevP = i > 0 ? providerOf(legs[i - 1].d) : null;
    const nextP = i < legs.length - 1 ? providerOf(legs[i + 1].d) : null;
    const ref = db.collection(MATCHES).doc(`${x.id}_${p}`);
    const extra = (extraFor && extraFor.legId === x.id) ? extraFor.fields : {};
    if (x.d.status === sm.STATUS.ACCEPTED) {
      const a = x.d.attributes || {};
      const loc = x.d.location || {};
      const pickup = i === 0 ? x.d.ownerId : (prevP && prevP !== x.d.ownerId ? prevP : null);
      tx.set(ref, {
        ...extra,
        contactUnlocked: {
          stage: 1,
          ownerPhone: pickup,
          pickupAddress: loc.addressText || '',
          pickupLat: i === 0 && senderPin ? senderPin.lat : (loc.lat == null ? null : loc.lat),
          pickupLng: i === 0 && senderPin ? senderPin.lng : (loc.lng == null ? null : loc.lng),
          handoverFromKind: a.handoverFromKind || null,
          nextProviderPhone: nextP || null,
          ...(route ? { route } : {}),
        },
      }, { merge: true });
    } else if (x.d.status === sm.STATUS.IN_PROGRESS) {
      tx.set(ref, {
        ...extra, contactUnlocked: { nextProviderPhone: nextP || null, ...(route ? { route } : {}) },
      }, { merge: true });
    }
  }
}

/**
 * acceptLeg'ning zanjir shoxi — AYNI tranzaksiyada (chaqiruvchi LEG va
 * jo'natmani o'qib bo'lgan): avval QOLGAN LEG'lar o'qiladi, keyin yoziladi.
 * Jo'natma hujjatini HAR olish yozadi (`chain.claimed`) — ikki parallel
 * «oxirgi» olishdan biri qayta uriniladi va boshqasini ko'radi: qulfni
 * AYNAN BITTA chaqiruv qo'yadi. `claimed` hisoblagich emas, LEG'lardan
 * qayta hisoblanadi (qayta urinishda ham, drift'da ham to'g'ri).
 * Qulfgacha kontakt YO'Q (`contactUnlocked: null`).
 */
async function acceptChainLegInTx(tx, {
  db, now, leg, legId, legRef, matchRef, ship, shipmentRef, providerId, route, senderPin,
}) {
  const legIds = Array.isArray(ship.legIds) ? ship.legIds : [legId];
  const otherIds = legIds.filter((id) => id !== legId);
  const otherSnaps = await Promise.all(otherIds.map((id) => tx.get(db.collection(DEMANDS).doc(id))));
  // ── o'qishlar tugadi ──
  const byId = new Map();
  otherSnaps.forEach((s, i) => byId.set(otherIds[i], s.exists ? (s.data() || {}) : null));
  byId.set(legId, { ...leg, status: sm.STATUS.ACCEPTED, assignment: { providerId, offerId: null, acceptedAt: now } });
  const legs = legIds.map((id) => ({ id, d: byId.get(id) }));
  const claimed = legs.filter((x) => isClaimedLeg(x.d)).length;
  const full = claimed === legIds.length;
  const chain = ship.chain || {};
  const lockedNow = full && chain.state === L.CHAIN_STATE.ASSEMBLING;
  const state = lockedNow ? L.CHAIN_STATE.LOCKED : chain.state;

  tx.update(legRef, {
    status: sm.STATUS.ACCEPTED,
    assignment: { providerId, offerId: null, acceptedAt: now },
    updatedAt: now,
  });
  const matchFields = { status: 'accepted', acceptedAt: now };
  if (full) {
    chainContactWrites(tx, db, legs, { legId, fields: matchFields }, { route, senderPin });
  } else {
    tx.set(matchRef, { ...matchFields, contactUnlocked: null }, { merge: true });
  }
  const assigned = Array.isArray(ship.assignedProviderIds) ? ship.assignedProviderIds : [];
  const shipPatch = {
    assignedProviderIds: assigned.includes(providerId) ? assigned : [...assigned, providerId],
    'chain.claimed': claimed,
    'chain.selfTransferLegIds': selfTransferLegIdsOf(legs),
    updatedAt: now,
  };
  if (lockedNow) {
    shipPatch['chain.state'] = L.CHAIN_STATE.LOCKED;
    shipPatch['chain.lockedAt'] = now;
  }
  tx.update(shipmentRef, shipPatch);
  return {
    shipmentId: shipmentRef.id,
    legIndex: Number((leg.attributes || {}).legIndex) || 0,
    legCount: legIds.length,
    // Хабар калити учун: ҳар қайта очилиш (`reopenCount`) — янги бириктириш (21-банд).
    reopenCount: Number(leg.reopenCount || 0),
    prevLegId: null,
    ship,
    lockedNow,
    chain: { state, claimed, legCount: legIds.length },
  };
}

function makeAcceptLeg(deps) {
  const { db, now: nowFn } = deps;

  return async function acceptLeg(data, context) {
    const now = nowFn ? nowFn() : new Date();
    const providerId = callerIdFrom(context);
    if (!providerId) throw fail('unauthenticated', 'Telefon bilan kirish talab qilinadi');
    const legId = String((data || {}).legId || '');
    if (!legId) throw fail('invalid-argument', 'legId majburiy');

    // Match tuzilgandan keyin holat o'zgargan bo'lishi mumkin (audit L6): kill
    // switch, INTERNAL bosqich, capability va qarz bloki shu yerda QAYTA
    // tekshiriladi (matcher bilan bir xil qoidalar). Ma'lumot tranzaksiyadan
    // oldin yuklanadi, tekshiruv — LEG/match o'qilgach (match yo'q ijrochiga
    // modul holati oshkor qilinmaydi: avvalgidek `not_matched`).
    const flags = await resolveFlags(db, L.MODULE, CONFIG_REGION);
    const acceptCandidates = await loadAcceptCandidates(db, providerId);

    const legRef = db.collection(DEMANDS).doc(legId);
    const matchRef = db.collection(MATCHES).doc(`${legId}_${providerId}`);

    const out = await db.runTransaction(async (tx) => {
      const [legSnap, matchSnap] = await Promise.all([tx.get(legRef), tx.get(matchRef)]);
      if (!legSnap.exists) throw fail('not-found', 'LEG topilmadi');
      const leg = legSnap.data() || {};
      if (leg.module !== L.MODULE) throw fail('failed-precondition', 'Bu jo\'natma emas', 'not_logistics');
      // Mos emas → mavjudligini ham oshkor qilmaymiz (offers.js bilan bir xil).
      if (!matchSnap.exists) throw fail('permission-denied', 'Bu jo\'natma sizga mos emas', 'not_matched');
      if (leg.ownerId === providerId) throw fail('permission-denied', 'O\'z jo\'natmangizni olib bo\'lmaydi', 'self');
      // Birinchi g'olib: ikkinchi chaqiruv shu yerda to'xtaydi.
      sm.assertTransition(leg.status, sm.STATUS.ACCEPTED, 'acceptLeg');
      const a = leg.attributes || {};
      if (sm.isPastExpiry((leg.timeWindow || {}).expiresAt, now)) {
        // Zanjir LEG'i muddati = zanjir muddati (activateLeg) → klientga zanjir kodi.
        if (a.chainMode === L.CHAIN_MODE.ASSEMBLE_ALL && !leg.chainReopenedAt) {
          throw fail('failed-precondition', 'Jo\'natma muddati tugadi', L.CHAIN_ERROR.EXPIRED);
        }
        throw fail('failed-precondition', 'LEG muddati tugagan', 'expired');
      }
      assertModuleEnabled(flags);
      assertStillEligible(legId, leg, acceptCandidates, flags.config);

      const shipmentRef = db.collection(L.SHIPMENTS).doc(String(a.shipmentId || ''));
      const shipSnap = await tx.get(shipmentRef);
      if (!shipSnap.exists) throw fail('failed-precondition', 'Jo\'natma topilmadi', 'shipment_missing');
      const ship = shipSnap.data() || {};
      const chainMode = L.isAssembleAll(ship);
      if (chainMode) assertChainAcceptable(ship, leg, now);
      if (![L.SHIPMENT_STATUS.READY, L.SHIPMENT_STATUS.IN_TRANSIT].includes(ship.status)) {
        throw fail('failed-precondition', 'Jo\'natma hali to\'lanmagan yoki yopilgan', 'shipment_not_ready');
      }
      // Faqat JORIY marshrut rejasining LEG'i (eski reja LEG'i qandaydir yo'l
      // bilan `active` qolsa ham — eski payout bilan «etim» ish olinmasin).
      if (Array.isArray(ship.legIds) && !ship.legIds.includes(legId)) {
        throw fail('failed-precondition', 'Bu LEG joriy marshrutda yo\'q (qayta rejalangan)', 'leg_superseded', { legId });
      }
      // Marshrut oldindan (ega 2026-11-29): jo'natuvchi va qabul qiluvchi xarita nuqtalari
      // (yopiq qatlam) — faqat meta bo'lsa va shu LEG kuryeri oluvchilar ro'yxatida bo'lsa
      // o'qiladi ([routeAudienceLegIds]; eski/nuqtasiz jo'natmada qo'shimcha o'qish yo'q).
      const pinsWanted = routeAudienceLegIds(ship).includes(legId);
      const [senderPinSnap, recipientPinSnap] = await Promise.all([
        pinsWanted && ship.senderLocationMeta && ship.senderLocationMeta.set
          ? tx.get(shipmentRef.collection('private').doc(SENDER_LOCATION_DOC)) : Promise.resolve(null),
        pinsWanted && ship.recipientLocationMeta && ship.recipientLocationMeta.set
          ? tx.get(shipmentRef.collection('private').doc(RECIPIENT_LOCATION_DOC)) : Promise.resolve(null),
      ]);
      const senderPin = pinOf(senderPinSnap);
      const route = routePreviewOf(senderPin, pinOf(recipientPinSnap));
      if (chainMode) {
        return acceptChainLegInTx(tx, {
          db, now, leg, legId, legRef, matchRef, ship, shipmentRef, providerId, route, senderPin,
        });
      }

      // Olish nuqtasi kontakti (Т-9, 1-pog'ona): LEG-1 — jo'natuvchi;
      // keyingilari — OLDINGI LEG ijrochisi. 2026-11-07 tuzatish: avval
      // `currentCustodian.id` edi — oldingi LEG hali olinmagan bo'lsa u
      // JO'NATUVCHI va uning telefoni LEG-2+ ijrochisiga ochilardi (40-band).
      const idx = Number(a.legIndex) || 0;
      const prevAssignee = a.dependsOnLegId ? ((ship.legAssignments || {})[a.dependsOnLegId] || null) : null;
      const pickupPhone = idx === 0 ? leg.ownerId : (prevAssignee && prevAssignee !== leg.ownerId ? prevAssignee : null);
      const loc = leg.location || {};
      // Keyingi LEG avvalroq olingan bo'lsa (bu LEG bekor qilinib, qayta
      // olinmoqda) — topshirish nuqtasi kontakti shu yerda ochiladi; aks holda
      // keyingi ijrochi acceptLeg'da ochadi (pastda, tranzaksiyadan tashqari).
      const nextProvider = a.nextLegId ? (ship.legAssignments || {})[a.nextLegId] || null : null;

      tx.update(legRef, {
        status: sm.STATUS.ACCEPTED,
        assignment: { providerId, offerId: null, acceptedAt: now },
        updatedAt: now,
      });
      tx.set(matchRef, {
        status: 'accepted',
        acceptedAt: now,
        contactUnlocked: {
          stage: 1,
          ownerPhone: pickupPhone,
          pickupAddress: loc.addressText || '',
          // LEG-1 olish nuqtasi = jo'natuvchi xaritada qo'ygan nuqta (bo'lsa).
          pickupLat: idx === 0 && senderPin ? senderPin.lat : (loc.lat == null ? null : loc.lat),
          pickupLng: idx === 0 && senderPin ? senderPin.lng : (loc.lng == null ? null : loc.lng),
          handoverFromKind: a.handoverFromKind || null,
          ...(nextProvider ? { nextProviderPhone: nextProvider } : {}),
          ...(route ? { route } : {}),
        },
      }, { merge: true });
      const assigned = Array.isArray(ship.assignedProviderIds) ? ship.assignedProviderIds : [];
      tx.update(shipmentRef, {
        assignedProviderIds: assigned.includes(providerId) ? assigned : [...assigned, providerId],
        [`legAssignments.${legId}`]: providerId,
        updatedAt: now,
      });
      return {
        shipmentId: shipmentRef.id, legIndex: idx, prevLegId: a.dependsOnLegId || null, ship,
        nextLegId: a.nextLegId || null, nextProvider,
        legCount: Array.isArray(ship.legIds) && ship.legIds.length ? ship.legIds.length : (Number(a.legCount) || 1),
        reopenCount: Number(leg.reopenCount || 0),
      };
    });

    // Tranzaksiyadan TASHQARIDA: qolgan match'lar «olindi»; oldingi
    // ijrochiga keyingi ijrochi telefoni ochiladi (topshirish nuqtasi uchun).
    await closeOtherMatches(db, legId, providerId, 'taken', now);
    // Жўнатувчи ва қабул қилувчига «Курьер бириктирилди» (эга 2026-12-17) — ҳар бириктириш бир марта:
    // калит `reopenCount` бўйича (LEG қайта очилиб, бошқа курьер олса — янги хабар). Контакт
    // ёзувларидан КЕЙИН чақирилади (хабар «best effort», контакт — иш учун шарт).
    const notifyAssigned = () => notifyParcelStepSafe(deps, {
      event: 'assigned',
      shipmentId: out.shipmentId,
      legId,
      legIndex: out.legIndex,
      legCount: out.legCount,
      courierId: providerId,
      idKey: `${out.shipmentId}_${legId}_assigned_r${out.reopenCount}`,
    });
    if (out.chain) {
      // Zanjir: kontaktlar faqat qulflanganda, AYNI tranzaksiyada yozildi.
      console.log(JSON.stringify({
        action: 'acceptLeg.chain', result: 'ok', shipmentId: out.shipmentId, legId, legIndex: out.legIndex,
        claimed: out.chain.claimed, legCount: out.chain.legCount, state: out.chain.state, lockedNow: out.lockedNow,
      }));
      await notifyAssigned();
      return { ok: true, legId, shipmentId: out.shipmentId, chain: out.chain };
    }
    if (out.prevLegId) {
      const prevProvider = (out.ship.legAssignments || {})[out.prevLegId];
      if (prevProvider) {
        await db.collection(MATCHES).doc(`${out.prevLegId}_${prevProvider}`).set({
          contactUnlocked: { nextProviderPhone: providerId },
        }, { merge: true });
      }
    }
    // Keyingi LEG avval olingan bo'lsa — uning olish telefoni endi shu ijrochi
    // (2026-11-07: avval u yerda jo'natuvchi telefoni turishi mumkin edi).
    if (out.nextLegId && out.nextProvider) {
      await db.collection(MATCHES).doc(`${out.nextLegId}_${out.nextProvider}`).set({
        contactUnlocked: { ownerPhone: providerId },
      }, { merge: true });
    }
    await notifyAssigned();
    return { ok: true, legId, shipmentId: out.shipmentId };
  };
}

/**
 * LEG ijrochisi bekor qilganda (`cancelAssignment`) jo'natmadagi izlarni
 * AYNI tranzaksiyada tozalaydi. Ikki bosqich, chunki haqiqiy SDK yozuvdan
 * keyingi o'qishni rad etadi: bu funksiya faqat O'QIYDI, qaytargan
 * `commit(now)` esa YOZADI — chaqiruvchi uni o'z yozuvlari bilan chaqiradi.
 *
 * Tozalanadi (2026-10-10, emulatorda isbotlangan bo'shliqlar):
 *   - `legAssignments[legId]` — eskisi qolsa, keyingi LEG olinganda uning
 *     ijrochisi telefoni BEKOR QILGANning match'iga yozilardi;
 *   - `assignedProviderIds`dan ijrochi — boshqa LEG'i qolmagan bo'lsa
 *     (qoida shu ro'yxat bo'yicha jo'natmani o'qishga ruxsat beradi);
 *   - oldingi LEG ijrochisi match'idagi `nextProviderPhone` — bekor
 *     qilganning telefoni u yerda ochiq qolmasin.
 * Logistika bo'lmasa / eski hujjat (shipmentId yo'q) / jo'natma yo'q → no-op.
 */
async function prepareLegCancelInTx(tx, db, leg, legId, providerId) {
  const a = (leg && leg.attributes) || {};
  if (!leg || leg.module !== L.MODULE || !a.shipmentId) return () => {};
  const shipmentRef = db.collection(L.SHIPMENTS).doc(String(a.shipmentId));
  const shipSnap = await tx.get(shipmentRef);
  if (!shipSnap.exists) return () => {};
  const ship = shipSnap.data() || {};
  if (L.isAssembleAll(ship)) return prepareChainLegCancelInTx(tx, db, ship, shipmentRef, legId, providerId);

  const legAssignments = { ...(ship.legAssignments || {}) };
  if (legAssignments[legId] === providerId) delete legAssignments[legId];
  const assigned = Array.isArray(ship.assignedProviderIds) ? ship.assignedProviderIds : [];
  const stillHolds = Object.values(legAssignments).includes(providerId);

  const prevLegId = a.dependsOnLegId ? String(a.dependsOnLegId) : null;
  const prevProvider = prevLegId ? legAssignments[prevLegId] : null;
  let prevMatchRef = null;
  if (prevProvider) {
    const ref = db.collection(MATCHES).doc(`${prevLegId}_${prevProvider}`);
    const snap = await tx.get(ref);
    const c = snap.exists ? (snap.data() || {}).contactUnlocked : null;
    if (c && c.nextProviderPhone === providerId) prevMatchRef = ref;
  }

  return (now) => {
    tx.update(shipmentRef, {
      legAssignments,
      assignedProviderIds: stillHolds ? assigned : assigned.filter((p) => p !== providerId),
      updatedAt: now,
    });
    if (prevMatchRef) tx.update(prevMatchRef, { 'contactUnlocked.nextProviderPhone': null });
  };
}

/**
 * Zanjir (assemble_all, 2026-11-07): ijrochi LEG'ni FAQAT yig'ish paytida
 * bo'shata oladi; qulfdan keyin — `CHAIN_LOCKED` (zanjir ishonchi: boshqa
 * kuryerlar shu tarkibga tayanib yo'lga chiqadi; tushib qolish — admin
 * `adminReopenChainLeg`). Yig'ishda kontakt ochilmagan, shuning uchun
 * tozalanadigan telefon yo'q; `chain.claimed` LEG'lardan qayta hisoblanadi.
 */
async function prepareChainLegCancelInTx(tx, db, ship, shipmentRef, legId, providerId) {
  const chain = ship.chain || {};
  if (chain.state === L.CHAIN_STATE.LOCKED) {
    throw fail('failed-precondition',
      'Kuryerlar to\'liq yig\'ilgan — endi voz kechib bo\'lmaydi. Admin bilan bog\'laning.', L.CHAIN_ERROR.LOCKED);
  }
  if (chain.state !== L.CHAIN_STATE.ASSEMBLING) {
    throw fail('failed-precondition', 'Jo\'natma yopilgan', `chain_${chain.state}`);
  }
  const legIds = Array.isArray(ship.legIds) ? ship.legIds : [];
  const otherIds = legIds.filter((id) => id !== legId);
  const snaps = await Promise.all(otherIds.map((id) => tx.get(db.collection(DEMANDS).doc(id))));
  const others = snaps.map((s) => (s.exists ? (s.data() || {}) : null));
  const claimed = others.filter(isClaimedLeg).length;
  const stillHolds = others.some((d) => providerOf(d) === providerId);
  const assigned = Array.isArray(ship.assignedProviderIds) ? ship.assignedProviderIds : [];
  const byId = new Map(otherIds.map((id, i) => [id, others[i]]));
  const ordered = legIds.map((id) => ({ id, d: id === legId ? null : byId.get(id) }));
  return (now) => {
    tx.update(shipmentRef, {
      assignedProviderIds: stillHolds ? assigned : assigned.filter((p) => p !== providerId),
      'chain.claimed': claimed,
      'chain.selfTransferLegIds': selfTransferLegIdsOf(ordered),
      updatedAt: now,
    });
  };
}

async function closeOtherMatches(db, legId, winnerId, status, now) {
  const snap = await db.collection(MATCHES).where('demandId', '==', legId).get();
  if (snap.empty) return 0;
  const batch = db.batch();
  let n = 0;
  for (const d of snap.docs) {
    if ((d.data() || {}).providerId === winnerId) continue;
    batch.set(d.ref, { status, closedAt: now, contactUnlocked: null }, { merge: true });
    n += 1;
  }
  if (n) await batch.commit();
  return n;
}

// ═══════════════════════════════════════════════════════════════════════
// CUSTODY: OLISH (7.4) — bitta callable, bitta tranzaksiya
// ═══════════════════════════════════════════════════════════════════════

/**
 * Ilovaning O'Z Storage bucket'lari (audit S5/L13). Manba tartibi:
 *   1) `deps.storageBucket` (qo'lda berilgan; string yoki massiv);
 *   2) `FIREBASE_CONFIG.storageBucket` — Functions runtime o'zi qo'yadi;
 *   3) `GCLOUD_PROJECT` -> Firebase standart nomlari (`<loyiha>.firebasestorage.app`,
 *      `<loyiha>.appspot.com`) — XULOSA (INFERRED), repo'da bucket nomi faqat
 *      `lib/firebase_options.dart`da;
 *   4) hech biri yo'q -> [] : bucket PIN QILINMAYDI (faqat host + `logistics/{id}/`).
 */
function storageBucketsFor(deps) {
  const d = (deps || {}).storageBucket;
  if (d) return (Array.isArray(d) ? d : [d]).map(String).filter(Boolean);
  try {
    const cfg = JSON.parse(process.env.FIREBASE_CONFIG || '{}');
    if (cfg && cfg.storageBucket) return [String(cfg.storageBucket)];
  } catch (_) { /* FIREBASE_CONFIG yaroqsiz — keyingi manba */ }
  const p = process.env.GCLOUD_PROJECT;
  if (p) return [`${p}.firebasestorage.app`, `${p}.appspot.com`];
  return [];
}

/**
 * Dalil rasmlari: faqat chaqiruvchining O'Z yuklagan fayli
 * (`logistics/{callerId}/...`). Bo'sh qatorlar avvalgidek tushiriladi; boshqa
 * har qanday URL (begona host, boshqa foydalanuvchi yo'li) — aniq rad.
 */
function normalizeProofPhotos(raw, callerId, buckets) {
  const out = [];
  for (const u of (Array.isArray(raw) ? raw : []).slice(0, 4)) {
    const s = String(u || '').trim();
    if (!s) continue;
    if (s.length > 500 || !L.isOwnProofPhotoUrl(s, callerId, buckets)) {
      throw fail('invalid-argument', 'Rasm manzili noto\'g\'ri', 'photo_url_invalid');
    }
    out.push(s);
  }
  return out;
}

// ─── Kod urinishlari cheklovi (audit S4/L7, 2026-10-16) ────────────────
// 6 xonali kod HMAC'dan, jo'natma uchun doimiy; ijrochi uni 10^6 ta urinib
// topishi mumkin edi. Har (jo'natma, LEG, chaqiruvchi, tur) uchun xato
// urinishlar `shipments/{id}/private/codeAttempts_*` hujjatida SANALADI
// (`private/{docId}` qoidasi: klient o'qimaydi ham, yozmaydi ham). Hisob
// kod tekshiruvi bilan BIR tranzaksiyada: ikki parallel xato taxmin ham
// sanaladi. Xato urinishdan keyin chaqiruv tranzaksiyadan SO'NG xato
// tashlaydi (aks holda tranzaksiya yozuvni bekor qilardi).

function codeLockedError(retryAfterSec) {
  return fail('resource-exhausted',
    'Juda ko\'p noto\'g\'ri urinish bo\'ldi. Biroz kutib, qayta urinib ko\'ring.',
    'CODE_ATTEMPTS_LOCKED', { retryAfterSec });
}

function codeAttemptsRef(shipmentRef, kind, legId, callerId) {
  return shipmentRef.collection('private').doc(`codeAttempts_${kind}_${legId}_${callerId}`);
}

/**
 * Tranzaksiya ICHIDA, o'qishlardan keyin. `verify()` — kod to'g'rimi.
 * Qaytaradi: `null` (to'g'ri — davom eting; hisoblagich o'chirildi) yoki
 * `{ blocked: 'locked'|'bad', retryAfterSec }`.
 */
function applyCodeAttempt(tx, ref, snap, now, limits, verify, meta) {
  const att = snap && snap.exists ? (snap.data() || {}) : null;
  const leftMs = L.codeLockRemainingMs(att, now);
  if (leftMs > 0) return { blocked: 'locked', retryAfterSec: Math.ceil(leftMs / 1000) };
  if (verify()) {
    if (att) tx.delete(ref);
    return null;
  }
  const next = L.registerFailedCodeAttempt(att, now, limits);
  tx.set(ref, { ...meta, ...next, updatedAt: now });
  if (next.lockedUntil) return { blocked: 'locked', retryAfterSec: Math.ceil(limits.lockMs / 1000) };
  return { blocked: 'bad' };
}

/** Qulf bo'lsa — qulf xatosi (+ log); aks holda chaqiruvchi o'zi «noto'g'ri kod» tashlaydi. */
function throwIfCodeLocked(blocked, log) {
  if (blocked.blocked !== 'locked') return;
  console.error(JSON.stringify({ result: 'denied', errorCode: 'CODE_ATTEMPTS_LOCKED', ...log }));
  throw codeLockedError(blocked.retryAfterSec);
}

/**
 * `selfTransfer` (zanjir, 2026-11-07): ketma-ket LEG'larni BITTA kuryer olgan
 * bo'lsa posilka uning qo'lidan chiqmaydi — kod/QR va rasm talab qilinmaydi
 * (berilgan rasm baribir tekshiriladi). Haqiqatan o'zi-o'ziga topshirishmi —
 * tranzaksiyada tekshiriladi (`self_transfer_invalid`).
 */
function validateProofInput(data, config, photoCtx) {
  const d = data || {};
  const selfTransfer = d.selfTransfer === true;
  const code = d.code == null ? '' : String(d.code).trim();
  const qrPayload = d.qrPayload == null ? '' : String(d.qrPayload).trim();
  if (!selfTransfer && !code && !qrPayload) throw fail('invalid-argument', 'Kod yoki QR kerak', 'proof_required');
  const photos = normalizeProofPhotos(d.photoUrls, (photoCtx || {}).callerId, (photoCtx || {}).buckets);
  const requirePhoto = ((config || {}).logistics || {}).requireHandoverPhoto !== false;
  if (!selfTransfer && requirePhoto && photos.length === 0) throw fail('invalid-argument', 'Rasm majburiy', 'photo_required');
  const loc = d.location && typeof d.location === 'object' ? d.location : null;
  const location = loc && finiteOrNull(loc.lat) !== null && finiteOrNull(loc.lng) !== null
    ? { lat: Number(loc.lat), lng: Number(loc.lng), accuracy: finiteOrNull(loc.accuracy) }
    : null;
  return {
    code, qrPayload, photos, location, selfTransfer,
    conditionFlags: L.normalizeConditionFlags(d.conditionFlags),
    clientRequestId: String(d.clientRequestId || '').slice(0, 64),
  };
}

function makeScanHandover(deps) {
  const { db, now: nowFn } = deps;

  return async function scanHandover(data, context) {
    const now = nowFn ? nowFn() : new Date();
    const providerId = callerIdFrom(context);
    if (!providerId) throw fail('unauthenticated', 'Telefon bilan kirish talab qilinadi');
    const legId = String((data || {}).legId || '');
    if (!legId) throw fail('invalid-argument', 'legId majburiy');

    const legRef = db.collection(DEMANDS).doc(legId);
    const pre = await legRef.get();
    if (!pre.exists) throw fail('not-found', 'LEG topilmadi');
    const preLeg = pre.data() || {};
    const config = await getModuleConfig(db, L.MODULE, CONFIG_REGION);
    const proof = validateProofInput(data, config, { callerId: providerId, buckets: storageBucketsFor(deps) });

    const a = preLeg.attributes || {};
    const shipmentId = String(a.shipmentId || '');
    const shipmentRef = db.collection(L.SHIPMENTS).doc(shipmentId);
    const secretsRef = shipmentRef.collection('private').doc('secrets');
    const orderRef = db.collection(L.ORDERS).doc(String(a.orderId || ''));
    const prevLegId = a.dependsOnLegId ? String(a.dependsOnLegId) : null;
    const prevLegRef = prevLegId ? db.collection(DEMANDS).doc(prevLegId) : null;
    const eventId = L.custodyIdempotencyKey(shipmentId, legId, 'pickup');
    const eventRef = db.collection(L.CUSTODY).doc(eventId);
    const idx = Number(a.legIndex) || 0;
    const count = Number(a.legCount) || 1;
    const attemptsRef = codeAttemptsRef(shipmentRef, 'handover', legId, providerId);

    const result = await db.runTransaction(async (tx) => {
      const reads = [tx.get(legRef), tx.get(shipmentRef), tx.get(secretsRef), tx.get(eventRef), tx.get(orderRef), tx.get(attemptsRef)];
      if (prevLegRef) reads.push(tx.get(prevLegRef));
      // Oxirgi LEG: qabul qiluvchi xarita nuqtasi (yopiq qatlam) — 2-pog'ona kontaktga.
      // AYNI tranzaksiyada o'qiladi: `setRecipientLocation` bilan poyga bo'lmaydi.
      const locPromise = idx === count - 1
        ? tx.get(shipmentRef.collection('private').doc(RECIPIENT_LOCATION_DOC)) : Promise.resolve(null);
      const [[legSnap, shipSnap, secSnap, evSnap, orderSnap, attSnap, prevSnap], locSnap] = await Promise.all([
        Promise.all(reads), locPromise,
      ]);

      if (evSnap.exists) {
        return { idempotent: true, event: evSnap.data() };
      }
      if (!legSnap.exists || !shipSnap.exists || !secSnap.exists) {
        throw fail('failed-precondition', 'Jo\'natma ma\'lumoti to\'liq emas', 'shipment_missing');
      }
      const leg = legSnap.data() || {};
      const ship = shipSnap.data() || {};
      const qrSecret = (secSnap.data() || {}).qrSecret;
      if ((leg.assignment || {}).providerId !== providerId) {
        throw fail('permission-denied', 'Bu LEG sizga tayinlanmagan', 'not_assigned');
      }
      if (leg.status !== sm.STATUS.ACCEPTED) {
        throw fail('failed-precondition', 'LEG olish holatida emas', 'leg_not_accepted', { status: leg.status });
      }
      if (![L.SHIPMENT_STATUS.READY, L.SHIPMENT_STATUS.IN_TRANSIT].includes(ship.status)) {
        throw fail('failed-precondition', 'Jo\'natma holati olishga mos emas', 'shipment_not_ready', { status: ship.status });
      }
      if (!L.isCustodyFunded(ship)) {
        // D-TAXI-13 analogi: to'lovsiz custody yo'q (naqd jo'natma — `cash_on_delivery` ochilgan bo'lsa).
        throw fail('failed-precondition', 'To\'lov tasdiqlanmagan', 'not_funded');
      }
      // Zanjir (2026-11-07): butun zanjir yig'ilmaguncha posilka olinmaydi.
      const chainMode = L.isAssembleAll(ship);
      if (chainMode && (ship.chain || {}).state !== L.CHAIN_STATE.LOCKED) {
        throw fail('failed-precondition', 'Hamma kuryerlar hali topilmadi — posilkani olishni kuting', L.CHAIN_ERROR.NOT_LOCKED);
      }
      // O'zi-o'ziga topshirish: faqat zanjirda, LEG-2+, oldingi LEG ham shu
      // kuryerniki va posilka hozir uning qo'lida (kod/rasmsiz — dalil hodisada).
      const prevAssignee = prevSnap && prevSnap.exists ? ((prevSnap.data() || {}).assignment || {}).providerId : null;
      if (proof.selfTransfer) {
        const curC = ship.currentCustodian || {};
        if (!chainMode || idx === 0 || prevAssignee !== providerId
          || curC.kind !== L.CUSTODIAN_KIND.PROVIDER || curC.id !== providerId) {
          throw fail('failed-precondition', 'Bu topshirishni kodsiz tasdiqlab bo\'lmaydi', 'self_transfer_invalid');
        }
      } else {
        const blocked = applyCodeAttempt(
          tx, attemptsRef, attSnap, now, L.codeAttemptLimits(config),
          () => L.verifyHandoverProof(shipmentId, qrSecret, { code: proof.code, qrPayload: proof.qrPayload }),
          { kind: 'handover', shipmentId, legId, callerId: providerId },
        );
        if (blocked) return { blocked };
      }

      // Kimdan olinadi — JORIY custodian (D-7: faqat jismoniy qabulda o'zgaradi).
      const cur = ship.currentCustodian || {};
      let prevLeg = null;
      if (idx > 0) {
        if (!prevSnap || !prevSnap.exists) throw fail('failed-precondition', 'Oldingi LEG yo\'q', 'prev_leg_missing');
        prevLeg = prevSnap.data() || {};
        if (prevLeg.status !== sm.STATUS.IN_PROGRESS) {
          throw fail('failed-precondition', 'Oldingi ijrochi posilkani hali olmagan', 'prev_leg_not_in_progress');
        }
        if (cur.kind !== L.CUSTODIAN_KIND.PROVIDER || cur.id !== (prevLeg.assignment || {}).providerId) {
          throw fail('failed-precondition', 'Custody zanjiri mos emas', 'custody_mismatch');
        }
      } else if (cur.kind !== L.CUSTODIAN_KIND.SENDER) {
        throw fail('failed-precondition', 'Posilka jo\'natuvchida emas', 'custody_mismatch');
      }

      const event = {
        shipmentId,
        legId,
        orderId: a.orderId || null,
        /** Qoida `get()`siz tekshirsin — egasi o'z tarixini o'qiydi. */
        ownerId: ship.ownerId,
        trackingNumber: a.trackingNumber || ship.trackingNumber || '',
        kind: 'pickup',
        from: { kind: cur.kind, id: cur.id },
        to: { kind: L.CUSTODIAN_KIND.PROVIDER, id: providerId },
        legIndex: idx,
        legCount: count,
        timestamp: now,
        location: proof.location,
        proof: {
          qrVerified: !proof.selfTransfer && !!proof.qrPayload,
          codeVerified: !proof.selfTransfer && !proof.qrPayload && !!proof.code,
          photoUrls: proof.photos,
          conditionFlags: proof.conditionFlags,
          ...(proof.selfTransfer ? { selfTransfer: true } : {}),
        },
        createdBy: providerId,
        idempotencyKey: eventId,
        // PUL uchun (default codebase o'qiydi): oldingi LEG tugadi → EARNED.
        completesLegId: prevLegId,
        completedLegProviderId: prevLeg ? (prevLeg.assignment || {}).providerId : null,
        completedLegPayout: prevLeg ? Number((prevLeg.attributes || {}).payout) || 0 : null,
        deliversShipment: false,
      };
      tx.set(eventRef, event);

      const shipPatch = {
        currentCustodian: { kind: L.CUSTODIAN_KIND.PROVIDER, id: providerId, since: now },
        currentLegId: legId,
        custodyCount: (Number(ship.custodyCount) || 0) + 1,
        lastCustodyEventId: eventId,
        updatedAt: now,
      };
      if (ship.status === L.SHIPMENT_STATUS.READY) {
        shipPatch.status = L.assertShipmentTransition(ship.status, L.SHIPMENT_STATUS.IN_TRANSIT, 'pickup');
        shipPatch.inTransitAt = now;
      }
      tx.update(shipmentRef, shipPatch);

      // Olgan ijrochi: accepted → in_progress; 2-pog'ona kontakt (topshirish).
      sm.assertTransition(leg.status, sm.STATUS.IN_PROGRESS, 'scanHandover');
      tx.update(legRef, { status: sm.STATUS.IN_PROGRESS, pickedUpAt: now, updatedAt: now });
      const dest = leg.destination || {};
      const isLast = idx === count - 1;
      const order = orderSnap.exists ? (orderSnap.data() || {}) : {};
      // Xarita nuqtasi bor bo'lsa — u ustun (manzil matni/tuman markazidan aniqroq).
      const pin = isLast && locSnap && locSnap.exists ? (locSnap.data() || {}) : null;
      const hasPin = !!pin && typeof pin.lat === 'number' && typeof pin.lng === 'number';
      tx.set(db.collection(MATCHES).doc(`${legId}_${providerId}`), {
        status: 'in_progress',
        contactUnlocked: {
          stage: 2,
          recipientPhone: isLast ? ((order.recipient || {}).phone || null) : null,
          recipientName: isLast ? ((order.recipient || {}).name || '') : '',
          dropoffAddress: dest.addressText || '',
          dropoffLat: hasPin ? pin.lat : (dest.lat == null ? null : dest.lat),
          dropoffLng: hasPin ? pin.lng : (dest.lng == null ? null : dest.lng),
          // Faqat nuqta bo'lsa (shakl o'zgarmaydi — paritet fixturasi).
          ...(hasPin ? { dropoffSource: RECIPIENT_LOCATION_SOURCE } : {}),
          handoverToKind: a.handoverToKind || null,
          deliveryCodeRequired: isLast,
        },
      }, { merge: true });

      // Oldingi ijrochi: in_progress → completed (topshirdi).
      if (prevLegRef && prevLeg) {
        sm.assertTransition(prevLeg.status, sm.STATUS.COMPLETED, 'scanHandover(prev)');
        tx.update(prevLegRef, { status: sm.STATUS.COMPLETED, completedAt: now, handedOverAt: now, updatedAt: now });
        const prevProvider = (prevLeg.assignment || {}).providerId;
        if (prevProvider) {
          // Topshirgan ijrochida PII qolmasin (audit L10): kontakt shu tranzaksiyada yopiladi.
          tx.set(db.collection(MATCHES).doc(`${prevLegId}_${prevProvider}`), {
            status: 'completed', closedAt: now, contactUnlocked: null,
          }, { merge: true });
        }
      }

      return {
        idempotent: false, event, nextLegId: a.nextLegId || null, orderId: a.orderId || null, chainMode,
      };
    });

    if (result.blocked) {
      throwIfCodeLocked(result.blocked, { action: 'scanHandover', shipmentId, legId });
      throw fail('permission-denied', 'Kod noto\'g\'ri', 'bad_proof');
    }

    // Zanjir (6.1): posilka yo'lda — keyingi LEG ochiladi.
    // `assemble_all` LEG'i: barcha LEG to'lovda ochilgan va qulfda tayinlangan —
    // ketma-ket ochish YO'Q.
    const isChainLeg = a.chainMode === L.CHAIN_MODE.ASSEMBLE_ALL;
    const openOn = ((config.logistics || {}).openNextLegOn) || 'in_progress';
    const openNextLeg = async (nextLegId) => {
      if (!nextLegId || openOn !== 'in_progress' || isChainLeg) return;
      try { await activateLeg(deps, nextLegId); } catch (e) {
        console.error(JSON.stringify({
          action: 'scanHandover.openNextLeg', result: 'error', errorCode: 'NEXT_LEG_OPEN_FAILED',
          shipmentId, legId, nextLegId, message: e.message,
        }));
      }
    };
    // Жўнатувчи ва қабул қилувчига (эга 2026-12-17): LEG-1 — «Курьер посилкани олди»; LEG-2+ —
    // «Посилка кейинги курьерга топширилди». Калит = custody `eventId` (ҳодиса бир марта).
    // Ўша курьер кейинги бўлакни ҳам олган (`selfTransfer` ёки код билан ўзидан-ўзига) — курьер
    // алмашмади, хабар йўқ.
    const notifyStep = (ev) => {
      if (!ev || ((ev.proof || {}).selfTransfer === true)) return null;
      const from = ev.from || {};
      if (from.kind === L.CUSTODIAN_KIND.PROVIDER && from.id === ((ev.to || {}).id)) return null;
      return notifyParcelStepSafe(deps, {
        event: (Number(ev.legIndex) || 0) > 0 ? 'handed_over' : 'picked_up',
        shipmentId,
        legId,
        legIndex: Number(ev.legIndex) || 0,
        legCount: Number(ev.legCount) || 1,
        courierId: providerId,
        idKey: eventId,
      });
    };
    if (result.idempotent) {
      // Takroriy chaqiruv (audit L3a): birinchi chaqiruvda keyingi LEG ochilmay
      // qolgan bo'lishi mumkin (xato faqat logga tushadi) — shu yerda QAYTA
      // uriniladi. `activateLeg` tranzaksion va idempotent: LEG allaqachon
      // ochilgan bo'lsa `skipped` qaytaradi. Faqat hodisani yozgan ijrochi uchun.
      // Хабар ҳам шу ерда қайта уринилади (биринчиси йиқилган бўлса) — `create()` такрорни йўқ қилади.
      if (((result.event || {}).createdBy) === providerId) {
        await openNextLeg(a.nextLegId || null);
        await notifyStep(result.event);
      }
      return { ok: true, idempotent: true, eventId, legStatus: 'in_progress' };
    }
    await openNextLeg(result.nextLegId);
    await recomputeOrderStatus(db, result.orderId, now);
    await notifyStep(result.event);
    return { ok: true, idempotent: false, eventId, legStatus: 'in_progress', shipmentId };
  };
}

// ═══════════════════════════════════════════════════════════════════════
// CUSTODY: YETKAZISH (oxirgi LEG → qabul qiluvchi)
// ═══════════════════════════════════════════════════════════════════════

function makeConfirmDelivery(deps) {
  const { db, now: nowFn } = deps;

  return async function confirmDelivery(data, context) {
    const now = nowFn ? nowFn() : new Date();
    const providerId = callerIdFrom(context);
    if (!providerId) throw fail('unauthenticated', 'Telefon bilan kirish talab qilinadi');
    const legId = String((data || {}).legId || '');
    const deliveryCode = String((data || {}).deliveryCode || '').trim();
    if (!legId) throw fail('invalid-argument', 'legId majburiy');
    if (!/^\d{6}$/.test(deliveryCode)) throw fail('invalid-argument', 'Yetkazish kodi 6 xonali', 'delivery_code_format');

    const legRef = db.collection(DEMANDS).doc(legId);
    const pre = await legRef.get();
    if (!pre.exists) throw fail('not-found', 'LEG topilmadi');
    const preLeg = pre.data() || {};
    const config = await getModuleConfig(db, L.MODULE, CONFIG_REGION);
    const photos = normalizeProofPhotos((data || {}).photoUrls, providerId, storageBucketsFor(deps));
    if (((config.logistics || {}).requireHandoverPhoto !== false) && photos.length === 0) {
      throw fail('invalid-argument', 'Rasm majburiy', 'photo_required');
    }
    const loc = (data || {}).location || null;
    const location = loc && finiteOrNull(loc.lat) !== null && finiteOrNull(loc.lng) !== null
      ? { lat: Number(loc.lat), lng: Number(loc.lng), accuracy: finiteOrNull(loc.accuracy) }
      : null;

    const a = preLeg.attributes || {};
    const shipmentId = String(a.shipmentId || '');
    const shipmentRef = db.collection(L.SHIPMENTS).doc(shipmentId);
    const secretsRef = shipmentRef.collection('private').doc('secrets');
    const eventId = L.custodyIdempotencyKey(shipmentId, legId, 'delivery');
    const eventRef = db.collection(L.CUSTODY).doc(eventId);
    const idx = Number(a.legIndex) || 0;
    const count = Number(a.legCount) || 1;
    const attemptsRef = codeAttemptsRef(shipmentRef, 'delivery', legId, providerId);

    const result = await db.runTransaction(async (tx) => {
      const [legSnap, shipSnap, secSnap, evSnap, attSnap] = await Promise.all([
        tx.get(legRef), tx.get(shipmentRef), tx.get(secretsRef), tx.get(eventRef), tx.get(attemptsRef),
      ]);
      if (evSnap.exists) return { idempotent: true, event: evSnap.data() || {} };
      if (!legSnap.exists || !shipSnap.exists || !secSnap.exists) {
        throw fail('failed-precondition', 'Jo\'natma ma\'lumoti to\'liq emas', 'shipment_missing');
      }
      const leg = legSnap.data() || {};
      const ship = shipSnap.data() || {};
      if ((leg.assignment || {}).providerId !== providerId) {
        throw fail('permission-denied', 'Bu LEG sizga tayinlanmagan', 'not_assigned');
      }
      if (idx !== count - 1) throw fail('failed-precondition', 'Bu oxirgi LEG emas', 'not_last_leg');
      if (leg.status !== sm.STATUS.IN_PROGRESS) {
        throw fail('failed-precondition', 'Posilka hali olinmagan', 'leg_not_in_progress', { status: leg.status });
      }
      const cur = ship.currentCustodian || {};
      if (cur.kind !== L.CUSTODIAN_KIND.PROVIDER || cur.id !== providerId) {
        throw fail('failed-precondition', 'Custody zanjiri mos emas', 'custody_mismatch');
      }
      // NAQD (S5): kuryer xaridordan haqni olganini ANIQ tasdiqlaydi (summa serverdan,
      // klientdan EMAS — 18-band). Tasdiqsiz yetkazish yopilmaydi (kod sarflanmaydi).
      const cash = L.isCashShipment(ship);
      const dp = ship.deliveryPayment || {};
      if (cash) {
        if (dp.status !== L.CASH_STATUS.PENDING) {
          throw fail('failed-precondition', 'Naqd to\'lov holati mos emas', 'cash_state_invalid', { status: dp.status || null });
        }
        if (dp.collectorLegId && dp.collectorLegId !== legId) {
          throw fail('failed-precondition', 'Naqd haqni faqat oxirgi kuryer oladi', 'cash_collector_mismatch');
        }
        if ((data || {}).cashCollected !== true) {
          throw fail('failed-precondition', 'Xaridordan yetkazish haqini olganingizni tasdiqlang', 'cash_confirmation_required', {
            cashToCollect: Number(dp.amount) || 0,
          });
        }
      }
      const blocked = applyCodeAttempt(
        tx, attemptsRef, attSnap, now, L.codeAttemptLimits(config),
        () => L.verifyDeliveryCode(shipmentId, (secSnap.data() || {}).qrSecret, deliveryCode),
        { kind: 'delivery', shipmentId, legId, callerId: providerId },
      );
      if (blocked) return { blocked };

      const event = {
        shipmentId,
        legId,
        orderId: a.orderId || null,
        ownerId: ship.ownerId,
        trackingNumber: a.trackingNumber || ship.trackingNumber || '',
        kind: 'delivery',
        from: { kind: L.CUSTODIAN_KIND.PROVIDER, id: providerId },
        to: { kind: L.CUSTODIAN_KIND.RECIPIENT, id: null },
        legIndex: idx,
        legCount: count,
        timestamp: now,
        location,
        proof: { qrVerified: false, codeVerified: true, photoUrls: photos, conditionFlags: ['intact'] },
        createdBy: providerId,
        idempotencyKey: eventId,
        completesLegId: legId,
        completedLegProviderId: providerId,
        // NAQD: yig'uvchining o'z LEG haqi naqdda QOLADI — EARNED (va hamyonga to'lov)
        // yozilmasin: `relay_escrow.postEarned` 0 summani `no_payout` deb o'tkazadi.
        // Oldingi LEG'lar EARNED'i (pickup hodisalari) o'zgarmagan; ular va AVA ulushi
        // yig'uvchi hamyonidan — `functions/relay_cash.js` (`relayCashSettle:{shipmentId}`).
        completedLegPayout: cash ? 0 : (Number(a.payout) || 0),
        deliversShipment: true,
        ...(cash ? {
          cashCollected: {
            amount: Number(dp.amount) || 0,
            collectorId: providerId,
            collectorLegPayout: Number(a.payout) || 0,
          },
        } : {}),
      };
      tx.set(eventRef, event);
      const shipPatch = {
        status: L.assertShipmentTransition(ship.status, L.SHIPMENT_STATUS.DELIVERED, 'confirmDelivery'),
        currentCustodian: { kind: L.CUSTODIAN_KIND.RECIPIENT, id: null, since: now },
        deliveredAt: now,
        custodyCount: (Number(ship.custodyCount) || 0) + 1,
        lastCustodyEventId: eventId,
        updatedAt: now,
      };
      if (cash) {
        shipPatch['deliveryPayment.status'] = L.CASH_STATUS.COLLECTED;
        shipPatch['deliveryPayment.collectedBy'] = providerId;
        shipPatch['deliveryPayment.collectedAt'] = now;
        shipPatch['deliveryPayment.collectorLegId'] = legId;
        shipPatch['deliveryPayment.collectorLegPayout'] = Number(a.payout) || 0;
        shipPatch['deliveryPayment.custodyEventId'] = eventId;
      }
      tx.update(shipmentRef, shipPatch);
      sm.assertTransition(leg.status, sm.STATUS.COMPLETED, 'confirmDelivery');
      tx.update(legRef, { status: sm.STATUS.COMPLETED, completedAt: now, updatedAt: now });
      // Yetkazilgach qabul qiluvchi ismi/telefoni/manzili ijrochida qolmasin (audit L10).
      tx.set(db.collection(MATCHES).doc(`${legId}_${providerId}`), {
        status: 'completed', closedAt: now, contactUnlocked: null,
      }, { merge: true });
      return { idempotent: false, orderId: a.orderId || null, cash: cash ? Number(dp.amount) || 0 : null };
    });

    if (result.blocked) {
      throwIfCodeLocked(result.blocked, { action: 'confirmDelivery', shipmentId, legId });
      throw fail('permission-denied', 'Yetkazish kodi noto\'g\'ri', 'bad_delivery_code');
    }
    if (!result.idempotent) await recomputeOrderStatus(db, result.orderId, now);
    if (result.cash !== null && result.cash !== undefined) {
      console.log(JSON.stringify({
        action: 'confirmDelivery.cash', result: 'collected', shipmentId, legId, amount: result.cash,
      }));
    }
    // «Посилка етказилди» — жўнатувчига ВА қабул қилувчига (эга 2026-12-17), НАҚД жўнатмада ҳам.
    // Калит = custody `eventId`. Такрорий чақирув — фақат ҳодисани ёзган курьер учун қайта уринилади.
    if (!result.idempotent || ((result.event || {}).createdBy) === providerId) {
      await notifyParcelStepSafe(deps, {
        event: 'delivered', shipmentId, legId, legIndex: idx, legCount: count, courierId: providerId, idKey: eventId,
      });
    }
    return {
      ok: true,
      idempotent: result.idempotent,
      eventId,
      shipmentStatus: L.SHIPMENT_STATUS.DELIVERED,
      ...(result.cash !== null && result.cash !== undefined ? { cashCollected: result.cash } : {}),
    };
  };
}

// ═══════════════════════════════════════════════════════════════════════
// NAQD — XARIDOR RAD ETDI (S5, ega CONFIRMED 2026-11-14)
// ═══════════════════════════════════════════════════════════════════════
//
// Ega qarori: xaridor eshik oldida tovarni rad etsa ham kuryer haqini XARIDOR to'laydi —
// chiqish yetkazish haqi VA qaytish (tovarni sotuvchiga qaytarish) haqi, naqd, oxirgi
// kuryerga. Summa SERVERDA hisoblanadi va kuryerga ko'rsatiladi. Oldingi LEG ulushlari va
// AVA ulushi — oddiy naqd yetkazishdagidek kuryer hamyonidan (`functions/relay_cash.js`).
// Xaridor to'lamasa — xaridor qarzi + oldingi kuryerlarga AVA qoplaydi (relay_cash).
// Rad etish OQIMI (so'rov/xaridor tasdig'i/holat) — Ulgurji tomonida (`wholesale_failed.js`);
// bu yerda faqat summa va o'zgarmas pul qaydi.

/** Qaytish posilkasi — `wholesale_return.returnParcelFromOrder` bilan AYNI qiymatlar (jo'natma muhridan). */
function returnQuoteParcelOf(ship) {
  const p = ship.parcel || {};
  const hasDims = isPosInt(p.lengthCm) && isPosInt(p.widthCm) && isPosInt(p.heightCm);
  return {
    actualWeightG: p.actualWeightG,
    ...(hasDims ? { lengthCm: p.lengthCm, widthCm: p.widthCm, heightCm: p.heightCm } : {}),
    declaredValue: p.declaredValue,
  };
}

/**
 * Rad etilganda kuryer xaridordan oladigan summa: `{ deliveryFee, returnFee, total,
 * returnTariffVersion, currency }`. `deliveryFee` = muhrlangan chiqish narxi (qayta
 * hisoblanmaydi); `returnFee` = qaytish yo'nalishi (manzil → jo'natuvchi), HOZIRGI faol
 * tarif — Ulgurji qaytish jo'natmasi (`wholesale_return.createReturnShipment`) bilan AYNI hisob.
 */
async function quoteCashRefusalDue(deps, shipmentId) {
  const { db } = deps;
  const s = await db.collection(L.SHIPMENTS).doc(String(shipmentId || '')).get();
  if (!s.exists) throw fail('not-found', 'Jo\'natma topilmadi', 'shipment_missing');
  const ship = s.data() || {};
  if (!L.isCashShipment(ship)) throw fail('failed-precondition', 'Naqd jo\'natma emas', 'not_cash_shipment');
  const deliveryFee = Number((ship.deliveryPayment || {}).amount);
  if (!isPosInt(deliveryFee)) throw fail('failed-precondition', 'Naqd summa yo\'q', 'cash_amount_invalid');
  const rq = await quoteParcelForPoints(db, ship.destination, ship.origin, returnQuoteParcelOf(ship), { dimsOptional: true });
  const returnFee = rq.quote.customerPrice;
  if (!isPosInt(returnFee) || !isPosInt(rq.quote.tariffVersion)) {
    throw fail('failed-precondition', 'Qaytish narxi hisoblanmadi', 'return_price_invalid');
  }
  const total = deliveryFee + returnFee;
  if (!Number.isSafeInteger(total)) throw fail('failed-precondition', 'Summa juda katta', 'cash_amount_invalid');
  return {
    deliveryFee, returnFee, total, returnTariffVersion: rq.quote.tariffVersion, currency: 'UZS',
  };
}

/**
 * Rad etish natijasi (naqd) — O'ZGARMAS qayd. Chaqiruvchi: Ulgurji rad oqimi (kuryer
 * `markWholesaleBuyerRefused` / yakuniy rad), u kuryer kimligini tekshirgan; bu yerda ham
 * TRANZAKSIYADA qayta tekshiriladi (19-band): oxirgi (yig'uvchi) LEG shu kuryerniki,
 * `in_progress`, posilka uning qo'lida, naqd holati `pending`.
 *   input: { shipmentId, legId, courierId, paid: boolean }
 * Yozadi: `deliveryPayment.status` = `refusal_collected` | `refusal_unpaid`,
 * `deliveryPayment.refusal` (summalar MUHRLANADI — qaytish jo'natmasi shu `returnFee` bilan
 * ochilishi kerak), `logistics_audit/cash_refusal_{shipmentId}` (`create` — bir marta).
 * Takror chaqiruv (xuddi shu `paid`) — avvalgi natija; boshqa `paid` — `cash_refusal_conflict`.
 * Jo'natma/LEG HOLATI o'zgarmaydi (chiqish LEG'ini yopish — Ulgurji `settleOutboundOnRefusal`ning
 * pulsiz qismi). Pul — `functions/relay_cash.js` (shu holat o'zgarishidan).
 */
async function recordCashRefusal(deps, input) {
  const { db, now: nowFn } = deps;
  const now = nowFn ? nowFn() : new Date();
  const p = input || {};
  const shipmentId = String(p.shipmentId || '');
  const legId = String(p.legId || '');
  const courierId = toCanonicalId(p.courierId || '');
  if (!shipmentId || !legId || !courierId) throw fail('invalid-argument', 'shipmentId/legId/courierId', 'cash_refusal_input');
  if (typeof p.paid !== 'boolean') throw fail('invalid-argument', 'paid', 'cash_refusal_input');
  const shipRef = db.collection(L.SHIPMENTS).doc(shipmentId);
  const pre = await shipRef.get();
  const preDp = pre.exists ? ((pre.data() || {}).deliveryPayment || {}) : {};
  if (preDp.refusal) {
    if (preDp.refusal.paid !== p.paid) throw fail('failed-precondition', 'Rad natijasi allaqachon boshqacha yozilgan', 'cash_refusal_conflict');
    return { recorded: false, idempotent: true, ...preDp.refusal };
  }
  const due = await quoteCashRefusalDue(deps, shipmentId);
  const legRef = db.collection(DEMANDS).doc(legId);
  const auditRef = db.collection(TARIFF_AUDIT).doc(`cash_refusal_${shipmentId}`);
  const out = await db.runTransaction(async (tx) => {
    const [s, l] = await Promise.all([tx.get(shipRef), tx.get(legRef)]);
    if (!s.exists || !l.exists) throw fail('failed-precondition', 'Jo\'natma ma\'lumoti to\'liq emas', 'shipment_missing');
    const ship = s.data() || {};
    const leg = l.data() || {};
    const dp = ship.deliveryPayment || {};
    if (!L.isCashShipment(ship)) throw fail('failed-precondition', 'Naqd jo\'natma emas', 'not_cash_shipment');
    if (dp.refusal) {
      if (dp.refusal.paid !== p.paid) throw fail('failed-precondition', 'Rad natijasi allaqachon boshqacha yozilgan', 'cash_refusal_conflict');
      return { idempotent: true, refusal: dp.refusal };
    }
    if (dp.status !== L.CASH_STATUS.PENDING) {
      throw fail('failed-precondition', 'Naqd to\'lov holati mos emas', 'cash_state_invalid', { status: dp.status || null });
    }
    if (dp.amount !== due.deliveryFee) throw fail('failed-precondition', 'Naqd summa o\'zgargan', 'cash_amount_invalid');
    const a = leg.attributes || {};
    if (a.shipmentId !== shipmentId || (dp.collectorLegId && dp.collectorLegId !== legId)) {
      throw fail('failed-precondition', 'Naqd haqni faqat oxirgi kuryer oladi', 'cash_collector_mismatch');
    }
    if ((leg.assignment || {}).providerId !== courierId) throw fail('permission-denied', 'Bu LEG sizga tayinlanmagan', 'not_assigned');
    if (leg.status !== sm.STATUS.IN_PROGRESS) {
      throw fail('failed-precondition', 'Posilka hali olinmagan', 'leg_not_in_progress', { status: leg.status });
    }
    const cur = ship.currentCustodian || {};
    if (ship.status !== L.SHIPMENT_STATUS.IN_TRANSIT || cur.kind !== L.CUSTODIAN_KIND.PROVIDER || cur.id !== courierId) {
      throw fail('failed-precondition', 'Custody zanjiri mos emas', 'custody_mismatch');
    }
    const refusal = {
      paid: p.paid,
      deliveryFee: due.deliveryFee,
      returnFee: due.returnFee,
      total: due.total,
      returnTariffVersion: due.returnTariffVersion,
      currency: 'UZS',
      collectorId: courierId,
      legId,
      collectorLegPayout: Number(a.payout) || 0,
      at: now,
    };
    tx.create(auditRef, {
      kind: 'cash_refusal', shipmentId, legId, orderId: ship.orderId || null,
      wholesaleOrderId: ship.wholesaleOrderId || null, source: ship.source || null,
      ...refusal, by: courierId,
    });
    tx.update(shipRef, {
      'deliveryPayment.status': p.paid ? L.CASH_STATUS.REFUSAL_COLLECTED : L.CASH_STATUS.REFUSAL_UNPAID,
      'deliveryPayment.refusal': refusal,
      'deliveryPayment.collectorLegId': legId,
      'deliveryPayment.collectorLegPayout': Number(a.payout) || 0,
      ...(p.paid ? { 'deliveryPayment.collectedBy': courierId, 'deliveryPayment.collectedAt': now } : {}),
      updatedAt: now,
    });
    return { idempotent: false, refusal };
  });
  console.log(JSON.stringify({
    action: 'recordCashRefusal', result: out.idempotent ? 'idempotent' : 'ok', shipmentId, legId,
    paid: p.paid, deliveryFee: out.refusal.deliveryFee, returnFee: out.refusal.returnFee,
  }));
  return { recorded: !out.idempotent, idempotent: out.idempotent, ...out.refusal };
}

// ═══════════════════════════════════════════════════════════════════════
// BEKOR QILISH (custody boshlanmagan bo'lsa)
// ═══════════════════════════════════════════════════════════════════════

/** Ulgurji buyurtmasi ORDER/jo'natmasi (`source` 'wholesale…' yoki `wholesaleOrderId`). */
function isWholesaleRecord(d) {
  const x = d || {};
  return !!x.wholesaleOrderId || (typeof x.source === 'string' && x.source.startsWith('wholesale'));
}

function makeCancelLogisticsOrder(deps) {
  const { db, now: nowFn } = deps;

  return async function cancelLogisticsOrder(data, context) {
    const now = nowFn ? nowFn() : new Date();
    const ownerId = callerIdFrom(context);
    if (!ownerId) throw fail('unauthenticated', 'Telefon bilan kirish talab qilinadi');
    const orderId = String((data || {}).orderId || '');
    if (!orderId) throw fail('invalid-argument', 'orderId majburiy');

    const orderRef = db.collection(L.ORDERS).doc(orderId);

    // O'qish + tekshiruv + yozuv BITTA tranzaksiyada (audit L1, 2026-10-16).
    // Avval jo'natmalar tranzaksiyasiz o'qilib, keyin batch yozilardi:
    //   - oradagi eskrou tushishi: jo'natma `cancelled` + `escrow_funded`
    //     qolardi (refund_pending yozilmasdi — pul qaytmasdi);
    //   - oradagi `scanHandover`: yo'lga chiqqan (`in_transit`) jo'natma
    //     bekor qilinardi (custody boshlangan, ijrochi qo'lida).
    // Endi `scanHandover`/eskrou bilan to'qnashsa commit qayta uriniladi va
    // holat/`paymentStatus`/`custodyCount` yangidan tekshiriladi.
    const out = await db.runTransaction(async (tx) => {
      const orderSnap = await tx.get(orderRef);
      if (!orderSnap.exists) throw fail('not-found', 'Buyurtma topilmadi');
      const order = orderSnap.data() || {};
      if (order.ownerId !== ownerId) throw fail('permission-denied', 'Bu buyurtma sizniki emas');
      // Ulgurji buyurtmasi jo'natmasi: egasi = sotuvchi, u bekor QILA OLMAYDI (ega,
      // 2026-10-31: sotuvchi buyurtmaga aralashmaydi). Bekor — xaridor/admin, Ulgurji
      // buyurtmasining o'z oqimi orqali. Belgi ORDER'da ham, jo'natmada ham tekshiriladi.
      // (Jonli kod feat/ulg-relay-guards dan — relay zanjiri bilan 2026-11-07 birlashtirildi.)
      if (isWholesaleRecord(order)) {
        throw fail('permission-denied', 'Bu jo\'natmani bekor qilib bo\'lmaydi', 'wholesale_managed');
      }

      const shipSnap = await tx.get(db.collection(L.SHIPMENTS).where('orderId', '==', orderId));
      const ships = shipSnap.docs.map((d) => ({ ref: d.ref, id: d.id, data: d.data() || {} }));
      if (ships.some((s) => isWholesaleRecord(s.data))) {
        throw fail('permission-denied', 'Bu jo\'natmani bekor qilib bo\'lmaydi', 'wholesale_managed');
      }
      for (const s of ships) {
        if (s.data.status === L.SHIPMENT_STATUS.CANCELLED) continue;
        // Custody boshlangan bo'lsa (status ham, `custodyCount` ham) — bekor yo'q.
        if (!L.isShipmentCancellable(s.data.status) || (Number(s.data.custodyCount) || 0) > 0) {
          throw fail('failed-precondition', 'Posilka allaqachon yo\'lda — bekor qilib bo\'lmaydi', 'in_transit', { shipmentId: s.id });
        }
      }

      const legIdsAll = [];
      for (const s of ships) {
        if (s.data.status === L.SHIPMENT_STATUS.CANCELLED) continue;
        for (const legId of (s.data.legIds || [])) legIdsAll.push(legId);
      }
      const legSnaps = await Promise.all(legIdsAll.map((id) => tx.get(db.collection(DEMANDS).doc(id))));

      // Barcha o'qishlar tugadi — endi faqat yozuv.
      let refundPending = 0;
      for (const s of ships) {
        if (s.data.status === L.SHIPMENT_STATUS.CANCELLED) continue;
        const patch = {
          status: L.assertShipmentTransition(s.data.status, L.SHIPMENT_STATUS.CANCELLED, 'cancelLogisticsOrder'),
          cancelledAt: now,
          cancelledBy: 'owner',
          updatedAt: now,
        };
        if (L.isAssembleAll(s.data)) patch['chain.state'] = L.CHAIN_STATE.CANCELLED;
        // Eskrou tushgan bo'lsa — refund (pulni default codebase qaytaradi).
        if (s.data.paymentStatus === L.PAYMENT_STATUS.ESCROW_FUNDED) {
          patch.paymentStatus = L.assertPaymentTransition(s.data.paymentStatus, L.PAYMENT_STATUS.REFUND_PENDING, 'cancel');
          refundPending += 1;
        }
        tx.update(s.ref, patch);
      }
      for (const snap of legSnaps) {
        if (!snap.exists) continue;
        const st = (snap.data() || {}).status;
        if (sm.canTransition(st, sm.STATUS.CANCELLED)) {
          tx.update(snap.ref, { status: sm.STATUS.CANCELLED, cancelledBy: 'owner', cancelledAt: now, updatedAt: now });
        }
      }
      tx.update(orderRef, { status: 'cancelled', cancelledAt: now, updatedAt: now });
      return { cancelled: ships.length, refundPending, legIdsAll };
    });

    for (const legId of out.legIdsAll) await closeOtherMatches(db, legId, null, 'cancelled', now);
    return { ok: true, cancelled: out.cancelled, refundPending: out.refundPending };
  };
}

// ═══════════════════════════════════════════════════════════════════════
// SIRLAR — QR payload va kodlar
// ═══════════════════════════════════════════════════════════════════════

function makeGetShipmentSecrets(deps) {
  const { db } = deps;

  return async function getShipmentSecrets(data, context) {
    const callerId = callerIdFrom(context);
    if (!callerId) throw fail('unauthenticated', 'Telefon bilan kirish talab qilinadi');
    const shipmentId = String((data || {}).shipmentId || '');
    if (!shipmentId) throw fail('invalid-argument', 'shipmentId majburiy');

    const shipRef = db.collection(L.SHIPMENTS).doc(shipmentId);
    const [shipSnap, secSnap] = await Promise.all([shipRef.get(), shipRef.collection('private').doc('secrets').get()]);
    if (!shipSnap.exists || !secSnap.exists) throw fail('not-found', 'Jo\'natma topilmadi');
    const ship = shipSnap.data() || {};
    const qrSecret = (secSnap.data() || {}).qrSecret;
    const isOwner = ship.ownerId === callerId;
    const cur = ship.currentCustodian || {};
    const isCustodian = cur.kind === L.CUSTODIAN_KIND.PROVIDER && cur.id === callerId;
    if (!isOwner && !isCustodian) throw fail('permission-denied', 'Ruxsat yo\'q');
    if ([L.SHIPMENT_STATUS.DELIVERED, L.SHIPMENT_STATUS.CLOSED, L.SHIPMENT_STATUS.CANCELLED].includes(ship.status)) {
      throw fail('failed-precondition', 'Jo\'natma yakunlangan', 'shipment_closed');
    }

    const out = {
      shipmentId,
      trackingNumber: ship.trackingNumber,
      qrPayload: L.qrPayloadFor(shipmentId, qrSecret),
      handoverCode: L.handoverCodeFor(shipmentId, qrSecret),
    };
    // Yetkazish kodi — FAQAT egasiga (u qabul qiluvchiga yetkazadi).
    // Ulgurji jo'natmasida egasi (sotuvchi) kodni OLMAYDI — pul shu kod bilan yechiladi;
    // xaridor kodni `getWholesaleDeliveryCode` dan oladi. Istisno: egasi = qabul qiluvchi
    // (`recipientId`, masalan qaytish jo'natmasi) — o'zi qabul qiladi.
    const ownerGetsCode = isOwner && (!isWholesaleRecord(ship)
      || (typeof ship.recipientId === 'string' && ship.recipientId !== '' && ship.recipientId === callerId));
    if (ownerGetsCode) out.deliveryCode = L.deliveryCodeFor(shipmentId, qrSecret);
    return out;
  };
}

// ═══════════════════════════════════════════════════════════════════════
// QABUL QILUVCHI XARITA NUQTASI — o'qish / o'zgartirish (ega 2026-11-29)
// ═══════════════════════════════════════════════════════════════════════

/** Yakunlangan / muzlatilgan jo'natmada nuqta o'zgarmaydi. */
const RECIPIENT_LOCATION_FINAL_STATUSES = new Set([
  L.SHIPMENT_STATUS.DELIVERED, L.SHIPMENT_STATUS.CLOSED, L.SHIPMENT_STATUS.CANCELLED,
  L.SHIPMENT_STATUS.DISPUTED, L.SHIPMENT_STATUS.LOST,
]);

function lastLegIdOf(ship) {
  const ids = Array.isArray(ship.legIds) ? ship.legIds : [];
  return ids.length ? String(ids[ids.length - 1]) : null;
}

/** Jo'natuvchi yoki bog'langan qabul qiluvchi (`recipientId`, masalan Ulgurji xaridori). */
function recipientLocationRoleOf(ship, callerId) {
  if (ship.ownerId === callerId) return 'sender';
  if (typeof ship.recipientId === 'string' && ship.recipientId !== '' && ship.recipientId === callerId) return 'recipient';
  return null;
}

/** Yuqoridagi + yopiq `private/recipient_link` (oddiy posilka qabul qiluvchisi, ega 2026-11-29). */
async function recipientRoleOf(shipRef, ship, callerId) {
  const r = recipientLocationRoleOf(ship, callerId);
  if (r) return r;
  const id = await linkedRecipientIdOf(shipRef, ship);
  return id && id === callerId ? 'recipient' : null;
}

/**
 * Боғланган қабул қилувчи (канон телефон) ёки `''` — ЯГОНА манба (`recipientRoleOf`, посилка қадами
 * хабарлари): `shipment.recipientId` (Улгуржи/қайтиш) бўлса — шу, акс ҳолда ёпиқ `private/recipient_link`.
 * Қабул қилувчи AVA'да рўйхатдан ўтмаган (боғланмаган) — `''`.
 */
async function linkedRecipientIdOf(shipRef, ship) {
  if (typeof ship.recipientId === 'string' && ship.recipientId !== '') return toCanonicalId(ship.recipientId);
  const link = await shipRef.collection('private').doc(RECIPIENT_LINK_DOC).get();
  return link.exists ? toCanonicalId((link.data() || {}).recipientId || '') : '';
}

function toIsoOrNull(v) {
  if (!v) return null;
  const d = typeof v.toDate === 'function' ? v.toDate() : (v instanceof Date ? v : new Date(v));
  return Number.isNaN(d.getTime()) ? null : d.toISOString();
}

/**
 * `getRecipientLocation({ shipmentId })` → `{ set:false }` | `{ set:true, lat, lng, source, accuracyM, updatedAt }`.
 * Ruxsat (40-band, «kerakli tomonlar»): jo'natuvchi; bog'langan qabul qiluvchi;
 * OXIRGI LEG ijrochisi — faqat posilkani olgach (LEG `in_progress`, telefon bilan bir xil
 * pog'ona); admin (admin/superadmin; dispatcher EMAS — ega 2026-12-07). Boshqalar — `permission-denied`.
 */
function makeGetRecipientLocation(deps) {
  const { db } = deps;

  return async function getRecipientLocation(data, context) {
    const callerId = callerIdFrom(context);
    if (!callerId) throw fail('unauthenticated', 'Telefon bilan kirish talab qilinadi');
    const shipmentId = String((data || {}).shipmentId || '');
    if (!shipmentId) throw fail('invalid-argument', 'shipmentId majburiy');
    const shipRef = db.collection(L.SHIPMENTS).doc(shipmentId);
    const [shipSnap, locSnap] = await Promise.all([
      shipRef.get(), shipRef.collection('private').doc(RECIPIENT_LOCATION_DOC).get(),
    ]);
    if (!shipSnap.exists) throw fail('not-found', 'Jo\'natma topilmadi');
    const ship = shipSnap.data() || {};

    let role = await recipientRoleOf(shipRef, ship, callerId);
    if (!role) {
      const lastLegId = lastLegIdOf(ship);
      if (lastLegId) {
        const legSnap = await db.collection(DEMANDS).doc(lastLegId).get();
        const leg = legSnap.exists ? (legSnap.data() || {}) : {};
        if ((leg.assignment || {}).providerId === callerId && leg.status === sm.STATUS.IN_PROGRESS) role = 'last_leg';
      }
    }
    if (!role) {
      try {
        await assertAnalyticsAdmin(db, context);
        role = 'admin';
      } catch (_) {
        throw fail('permission-denied', 'Ruxsat yo\'q');
      }
    }
    const loc = locSnap.exists ? (locSnap.data() || {}) : null;
    console.log(JSON.stringify({
      action: 'getRecipientLocation', result: 'ok', shipmentId, role, set: !!(loc && typeof loc.lat === 'number'),
    }));
    if (!loc || typeof loc.lat !== 'number' || typeof loc.lng !== 'number') return { set: false };
    return {
      set: true,
      lat: loc.lat,
      lng: loc.lng,
      source: loc.source || RECIPIENT_LOCATION_SOURCE,
      accuracyM: loc.accuracyM == null ? null : loc.accuracyM,
      updatedAt: toIsoOrNull(loc.updatedAt),
    };
  };
}

/**
 * `setRecipientLocation({ orderId | shipmentId, location | null })` — belgilash,
 * o'zgartirish yoki (`location: null`) o'chirish. Ruxsat: FAQAT jo'natuvchi (ega 2026-11-29:
 * «почта жўнатувчининг ўзи қўяди»; bog'langan qabul qiluvchi faqat o'qiydi). OXIRGI LEG posilkani olgandan keyin / yakunlangan jo'natmada —
 * `recipient_location_locked` (kuryer allaqachon yo'lda, nuqta 2-pog'onada berilgan).
 * `orderId` — buyurtmaning BARCHA jo'natmalari bitta tranzaksiyada (bittasi qulf — hech biri).
 * Idempotent: o'sha nuqta qayta yuborilsa — yozuvsiz `unchanged`.
 * Tarix: oldingi qiymat `history`da (≤ 10), `revision` oshadi (16-band).
 */
function makeSetRecipientLocation(deps) {
  const { db, now: nowFn } = deps;

  return async function setRecipientLocation(data, context) {
    const now = nowFn ? nowFn() : new Date();
    const callerId = callerIdFrom(context);
    if (!callerId) throw fail('unauthenticated', 'Telefon bilan kirish talab qilinadi');
    const input = data || {};
    if (!Object.prototype.hasOwnProperty.call(input, 'location')) {
      throw fail('invalid-argument', 'location majburiy (o\'chirish uchun null)', 'recipient_location_invalid');
    }
    const loc = validateRecipientLocation(input.location);
    const orderId = String(input.orderId || '');
    const oneShipmentId = String(input.shipmentId || '');
    if (!orderId && !oneShipmentId) throw fail('invalid-argument', 'orderId yoki shipmentId majburiy');

    let shipmentIds;
    if (orderId) {
      const orderSnap = await db.collection(L.ORDERS).doc(orderId).get();
      if (!orderSnap.exists) throw fail('not-found', 'Buyurtma topilmadi');
      const order = orderSnap.data() || {};
      // Buyurtma — faqat jo'natuvchiniki (qabul qiluvchi `shipmentId` bilan ishlaydi).
      if (order.ownerId !== callerId) throw fail('permission-denied', 'Ruxsat yo\'q');
      shipmentIds = (Array.isArray(order.shipmentIds) ? order.shipmentIds : []).map(String).filter(Boolean);
      if (!shipmentIds.length) throw fail('failed-precondition', 'Buyurtmada jo\'natma yo\'q', 'shipment_missing');
    } else {
      shipmentIds = [oneShipmentId];
    }

    const out = await db.runTransaction(async (tx) => {
      const shipRefs = shipmentIds.map((id) => db.collection(L.SHIPMENTS).doc(id));
      const locRefs = shipRefs.map((r) => r.collection('private').doc(RECIPIENT_LOCATION_DOC));
      const shipSnaps = await Promise.all(shipRefs.map((r) => tx.get(r)));
      const ships = shipSnaps.map((s) => {
        if (!s.exists) throw fail('not-found', 'Jo\'natma topilmadi');
        return s.data() || {};
      });
      // Ega 2026-11-29: «почта жўнатувчининг ўзи қўяди» — nuqtani FAQAT jo'natuvchi qo'yadi/o'zgartiradi
      // (bog'langan qabul qiluvchi o'qiydi, lekin o'zgartirmaydi).
      const roles = ships.map((s) => (s.ownerId === callerId ? 'sender' : null));
      if (roles.some((r) => !r)) throw fail('permission-denied', 'Ruxsat yo\'q');
      const lastLegRefs = ships.map((s) => {
        const id = lastLegIdOf(s);
        return id ? db.collection(DEMANDS).doc(id) : null;
      });
      const [legSnaps, locSnaps] = await Promise.all([
        Promise.all(lastLegRefs.map((r) => (r ? tx.get(r) : Promise.resolve(null)))),
        Promise.all(locRefs.map((r) => tx.get(r))),
      ]);
      // ── o'qishlar tugadi ──
      for (let i = 0; i < ships.length; i += 1) {
        const legStatus = legSnaps[i] && legSnaps[i].exists ? (legSnaps[i].data() || {}).status : null;
        if (RECIPIENT_LOCATION_FINAL_STATUSES.has(ships[i].status)
          || legStatus === sm.STATUS.IN_PROGRESS || legStatus === sm.STATUS.COMPLETED) {
          throw fail('failed-precondition', 'Posilka yetkazishga olingan — nuqtani o\'zgartirib bo\'lmaydi',
            'recipient_location_locked', { shipmentId: shipmentIds[i] });
        }
      }
      let changed = 0;
      for (let i = 0; i < ships.length; i += 1) {
        const cur = locSnaps[i].exists ? (locSnaps[i].data() || {}) : null;
        const curSet = !!cur && typeof cur.lat === 'number' && typeof cur.lng === 'number';
        if (!loc && !curSet) continue;
        if (loc && curSet && cur.lat === loc.lat && cur.lng === loc.lng) continue;
        const prev = curSet ? [{
          lat: cur.lat, lng: cur.lng, setBy: cur.setBy || null, setByRole: cur.setByRole || null,
          updatedAt: cur.updatedAt || null,
        }] : [];
        const history = [...prev, ...(cur && Array.isArray(cur.history) ? cur.history : [])]
          .slice(0, RECIPIENT_LOCATION_HISTORY_MAX);
        const revision = (cur && Number(cur.revision)) ? Number(cur.revision) + 1 : 1;
        tx.set(locRefs[i], {
          lat: loc ? loc.lat : null,
          lng: loc ? loc.lng : null,
          geohash: loc ? loc.geohash : null,
          accuracyM: loc ? loc.accuracyM : null,
          source: RECIPIENT_LOCATION_SOURCE,
          setBy: callerId,
          setByRole: roles[i],
          setAt: cur && cur.setAt ? cur.setAt : now,
          revision,
          history,
          updatedAt: now,
          ...(loc ? {} : { clearedAt: now }),
        });
        tx.update(shipRefs[i], { recipientLocationMeta: recipientLocationMeta(!!loc, now), updatedAt: now });
        changed += 1;
      }
      return { changed, roles };
    });

    // 24-band: PII'siz (koordinata log'ga CHIQMAYDI).
    console.log(JSON.stringify({
      action: 'setRecipientLocation', result: out.changed ? 'ok' : 'unchanged', orderId: orderId || null,
      shipmentIds, userId: callerId, role: out.roles[0], cleared: !loc, changed: out.changed,
    }));
    // Kuryerlarga oldindan ko'rsatilgan marshrut (`contactUnlocked.route`) yangilanadi —
    // eskirgan nuqta qolmasin. Best-effort: xato o'zgarishni bekor qilmaydi (log).
    if (out.changed) {
      for (const sid of shipmentIds) {
        try { await refreshRouteInMatches(db, sid); } catch (e) {
          console.error(JSON.stringify({
            action: 'setRecipientLocation.route', result: 'error', errorCode: 'ROUTE_REFRESH_FAILED', shipmentId: sid, message: e.message,
          }));
        }
      }
    }
    return { ok: true, set: !!loc, changed: out.changed, unchanged: out.changed === 0 };
  };
}

/**
 * Oldindan marshrut kimga (ega 2026-11-29 «тизим курьерга олдиндан жўнатма қаердан ва
 * қаергача эканлигини кўрсатиб турсин»): zanjir (`assemble_all`) — qulfda HAR bo'lak
 * kuryeriga (ular butun zanjirni olgan); ketma-ket rejim — FAQAT LEG-1 (olish) kuryeriga.
 * Oraliq LEG kuryeri jo'natuvchi/qabul qiluvchi uyining aniq nuqtasini olmaydi (40-band).
 */
function routeAudienceLegIds(ship) {
  const legIds = (Array.isArray(ship.legIds) ? ship.legIds : []).map(String);
  if (!legIds.length) return [];
  return L.isAssembleAll(ship) ? legIds : [legIds[0]];
}

/**
 * Kuryerlar match'idagi oldindan marshrutni (`contactUnlocked.route`) joriy nuqtalardan
 * qayta yozadi: faqat [routeAudienceLegIds] va kontakt ochilgan (`contactUnlocked` bor)
 * match'larda. Idempotent (o'sha qiymat qayta yoziladi).
 */
async function refreshRouteInMatches(db, shipmentId) {
  const shipRef = db.collection(L.SHIPMENTS).doc(shipmentId);
  const [shipSnap, sSnap, rSnap] = await Promise.all([
    shipRef.get(),
    shipRef.collection('private').doc(SENDER_LOCATION_DOC).get(),
    shipRef.collection('private').doc(RECIPIENT_LOCATION_DOC).get(),
  ]);
  if (!shipSnap.exists) return 0;
  const ship = shipSnap.data() || {};
  const route = routePreviewOf(pinOf(sSnap), pinOf(rSnap));
  let n = 0;
  for (const legId of routeAudienceLegIds(ship)) {
    // Tranzaksiyada: o'qish va yozish orasida topshirish/yetkazish kontaktni yopsa
    // (`contactUnlocked: null`), marshrut qayta paydo bo'lmasin (40-band).
    const wrote = await db.runTransaction(async (tx) => {
      const legSnap = await tx.get(db.collection(DEMANDS).doc(legId));
      const leg = legSnap.exists ? (legSnap.data() || {}) : {};
      const pid = ((leg.assignment || {}).providerId) || null;
      // Faqat posilka hali yetkazilmagan bo'lak (tugagan match'da kontakt allaqachon yopiq).
      if (!pid || ![sm.STATUS.ACCEPTED, sm.STATUS.IN_PROGRESS].includes(leg.status)) return false;
      const mRef = db.collection(MATCHES).doc(`${legId}_${pid}`);
      const m = await tx.get(mRef);
      if (!m.exists || !(m.data() || {}).contactUnlocked) return false;
      tx.update(mRef, { 'contactUnlocked.route': route });
      return true;
    });
    if (wrote) n += 1;
  }
  return n;
}

/**
 * `getShipmentPins({ shipmentId })` → `{ sender: {lat,lng}|null, recipient: {lat,lng}|null }`.
 * Jo'natuvchi va admin — ikkalasi (ega 2026-11-29: admin ikkalasini ko'radi); bog'langan qabul
 * qiluvchi — faqat qabul qiluvchi nuqtasi (jo'natuvchi joyi — uning PII'si). Kuryer nuqtalarni
 * o'z match'idagi `contactUnlocked.route` dan oladi (bu callable orqali emas).
 */
function makeGetShipmentPins(deps) {
  const { db } = deps;
  return async function getShipmentPins(data, context) {
    const callerId = callerIdFrom(context);
    if (!callerId) throw fail('unauthenticated', 'Telefon bilan kirish talab qilinadi');
    const shipmentId = String((data || {}).shipmentId || '');
    if (!shipmentId) throw fail('invalid-argument', 'shipmentId majburiy');
    const shipRef = db.collection(L.SHIPMENTS).doc(shipmentId);
    const shipSnap = await shipRef.get();
    if (!shipSnap.exists) throw fail('not-found', 'Jo\'natma topilmadi');
    const ship = shipSnap.data() || {};
    let role = await recipientRoleOf(shipRef, ship, callerId);
    if (!role) {
      try {
        await assertAnalyticsAdmin(db, context);
        role = 'admin';
      } catch (_) {
        throw fail('permission-denied', 'Ruxsat yo\'q');
      }
    }
    const [sSnap, rSnap] = await Promise.all([
      role === 'recipient' ? Promise.resolve(null) : shipRef.collection('private').doc(SENDER_LOCATION_DOC).get(),
      shipRef.collection('private').doc(RECIPIENT_LOCATION_DOC).get(),
    ]);
    console.log(JSON.stringify({ action: 'getShipmentPins', result: 'ok', shipmentId, role }));
    return { sender: pinOf(sSnap), recipient: pinOf(rSnap) };
  };
}

const INCOMING_LIMIT = 20;
/** Kuryer joyi shu muddatdan eski bo'lsa ko'rsatilmaydi (presence heartbeat). */
const COURIER_FRESH_MS = 15 * 60 * 1000;

function millisOf(v) {
  if (!v) return null;
  if (typeof v.toMillis === 'function') return v.toMillis();
  if (v instanceof Date) return v.getTime();
  const d = new Date(v);
  return Number.isNaN(d.getTime()) ? null : d.getTime();
}

/**
 * Qabul qiluvchiga ko'rinish: holat + OXIRGI LEG posilkani olgan (`in_progress`) bo'lsa kuryer
 * joyi (`provider_presence` — kuryer ilovasi heartbeat'i, ≤ 15 daqiqa yangi). Jo'natuvchidan —
 * faqat ism va viloyat/tuman; telefonlar, jo'natuvchi nuqtasi, kuryer kimligi QAYTARILMAYDI.
 */
async function incomingParcelView(db, shipmentId, ship, senderName, now) {
  let inDelivery = false;
  let courier = null;
  const lastLegId = lastLegIdOf(ship);
  if (ship.status === L.SHIPMENT_STATUS.IN_TRANSIT && lastLegId) {
    const legSnap = await db.collection(DEMANDS).doc(lastLegId).get();
    const leg = legSnap.exists ? (legSnap.data() || {}) : {};
    if (leg.status === sm.STATUS.IN_PROGRESS) {
      inDelivery = true;
      const pid = toCanonicalId(((leg.assignment || {}).providerId) || '');
      if (pid) {
        const p = await db.collection('provider_presence').doc(pid).get();
        const pd = p.exists ? (p.data() || {}) : {};
        const at = millisOf(pd.updatedAt);
        if (pd.isOnline !== false && typeof pd.lat === 'number' && typeof pd.lng === 'number'
          && at && now.getTime() - at <= COURIER_FRESH_MS) {
          courier = { lat: pd.lat, lng: pd.lng, updatedAt: new Date(at).toISOString() };
        }
      }
    }
  }
  const dest = ship.destination || {};
  const orig = ship.origin || {};
  return {
    shipmentId,
    trackingNumber: ship.trackingNumber || '',
    status: ship.status || '',
    senderName: senderName || '',
    fromRegionId: orig.regionId || '',
    fromDistrictId: orig.districtId || '',
    toRegionId: dest.regionId || '',
    toDistrictId: dest.districtId || '',
    toAddress: dest.addressText || '',
    createdAt: toIsoOrNull(ship.createdAt),
    deliveredAt: toIsoOrNull(ship.deliveredAt),
    inDelivery,
    courier,
  };
}

/**
 * Qabul qiluvchi shu jo'natmaga bog'lanadimi; kerak bo'lsa LAZY bog'laydi.
 * Haqiqat manbai — ORDER (`recipient.phone`, jo'natuvchi kiritgan, server kanonlagan).
 * Qaytaradi: `true` (ko'rsatiladi) | `false` (boshqa odamga bog'langan / ulgurji / bekor).
 */
async function ensureRecipientLink(db, shipSnap, callerId, now, counters) {
  const ship = shipSnap.data() || {};
  if (isWholesaleRecord(ship) || ship.status === L.SHIPMENT_STATUS.CANCELLED) return false;
  const linkRef = shipSnap.ref.collection('private').doc(RECIPIENT_LINK_DOC);
  const link = await linkRef.get();
  if (link.exists) return toCanonicalId((link.data() || {}).recipientId || '') === callerId;
  // Buyurtma paytida ro'yxatdan o'tmagan edi — endi kirdi: bir marta yoziladi.
  await linkRef.set(recipientLinkDoc(callerId, 'lazy', now));
  if (counters) counters.linked += 1;
  return true;
}

/**
 * `listIncomingParcels({ shipmentId? })` — menga kelayotgan posilkalar (ega 2026-11-29). Faqat o'qish.
 * Manba: `logistics_orders.recipient.phone == chaqiruvchi`, yangisi birinchi (indeks
 * `recipient.phone ASC, createdAt DESC`; indeks hali qurilmagan bo'lsa — tartibsiz so'rov,
 * serverda saralanadi). `shipmentId` berilsa — faqat shu posilka (kuzatuv ekrani yangilashi,
 * 1 ta ORDER o'qish). LAZY BOG'LASH: `private/recipient_link` yo'q bo'lsa shu yerda yoziladi.
 * Ulgurji va bekor qilingan jo'natmalar chiqarilmaydi. Hech qanday telefon QAYTARILMAYDI (40-band).
 */
function makeListIncomingParcels(deps) {
  const { db, now: nowFn } = deps;
  return async function listIncomingParcels(data, context) {
    const startedAt = Date.now();
    const now = nowFn ? nowFn() : new Date();
    const callerId = callerIdFrom(context);
    if (!callerId) throw fail('unauthenticated', 'Telefon bilan kirish talab qilinadi');
    const oneShipmentId = String((data || {}).shipmentId || '');

    let orderDocs;
    if (oneShipmentId) {
      const s = await db.collection(L.SHIPMENTS).doc(oneShipmentId).get();
      const orderId = s.exists ? String((s.data() || {}).orderId || '') : '';
      const o = orderId ? await db.collection(L.ORDERS).doc(orderId).get() : null;
      // Mavjudligini oshkor qilmaymiz: begona/yo'q — bir xil javob.
      if (!o || !o.exists || ((o.data() || {}).recipient || {}).phone !== callerId) {
        throw fail('permission-denied', 'Ruxsat yo\'q');
      }
      orderDocs = [o];
    } else {
      const base = db.collection(L.ORDERS).where('recipient.phone', '==', callerId);
      try {
        orderDocs = (await base.orderBy('createdAt', 'desc').limit(INCOMING_LIMIT).get()).docs;
      } catch (e) {
        // FAILED_PRECONDITION (9) — kompozit indeks hali yo'q: ishlashda davom etamiz.
        if (!(e && (e.code === 9 || e.code === 'failed-precondition'))) throw e;
        console.warn(JSON.stringify({ action: 'listIncomingParcels', result: 'fallback', errorCode: 'INDEX_MISSING' }));
        orderDocs = (await base.limit(INCOMING_LIMIT).get()).docs;
      }
    }

    const parcels = [];
    const counters = { linked: 0 };
    for (const od of orderDocs) {
      const o = od.data() || {};
      if (!o.ownerId || o.ownerId === callerId) continue;
      const ids = (Array.isArray(o.shipmentIds) ? o.shipmentIds : []).map(String).filter(Boolean)
        .filter((id) => !oneShipmentId || id === oneShipmentId);
      const snaps = await Promise.all(ids.map((id) => db.collection(L.SHIPMENTS).doc(id).get()));
      let senderName = null;
      for (const s of snaps) {
        if (!s.exists) continue;
        if (!(await ensureRecipientLink(db, s, callerId, now, counters))) continue;
        if (senderName === null) senderName = await userDisplayNameOf(db, o.ownerId);
        const view = await incomingParcelView(db, s.id, s.data() || {}, senderName, now);
        // Кузатув экрани (битта посилка, эга 2026-12-17): занжир тартибида ҳар LEG — ҳолат, курьер
        // исми/машина/рақам, вақтлар, «Қўнғироқ» мумкинми. Рўйхат режимида ЙЎҚ (N посилка × LEG ўқиш).
        if (oneShipmentId) view.legs = await shipmentChainView(db, s.data() || {});
        parcels.push(view);
      }
    }
    parcels.sort((a, b) => String(b.createdAt || '').localeCompare(String(a.createdAt || '')));
    console.log(JSON.stringify({
      action: 'listIncomingParcels', result: 'ok', userId: callerId, count: parcels.length,
      linked: counters.linked, single: !!oneShipmentId, duration: Date.now() - startedAt,
    }));
    return { parcels };
  };
}

// ═══════════════════════════════════════════════════════════════════════
// КУЗАТУВ ЗАНЖИРИ ВА «ҚЎНҒИРОҚ» (эга 2026-12-17, CONFIRMED)
// ═══════════════════════════════════════════════════════════════════════

/** LEG ҳолати → мижозга содда қадам (45-банд: ички state machine атамалари UI'да таржима қилинади). */
const LEG_STEP = Object.freeze({
  [sm.STATUS.DRAFT]: 'waiting',
  [sm.STATUS.ACTIVE]: 'searching',
  [sm.STATUS.EXPIRED]: 'searching',
  [sm.STATUS.ACCEPTED]: 'assigned',
  [sm.STATUS.IN_PROGRESS]: 'picked_up',
  [sm.STATUS.COMPLETED]: 'done',
  [sm.STATUS.CANCELLED]: 'cancelled',
  [sm.STATUS.DISPUTED]: 'problem',
});
/** «Қўнғироқ» фақат шу ҳолатларда: курьер бириктирилган … топширгунча/етказгунча (эга 2026-12-17). */
const CALLABLE_LEG_STATUSES = new Set([sm.STATUS.ACCEPTED, sm.STATUS.IN_PROGRESS]);

/**
 * Жўнатманинг занжири марказ тартибида — жўнатувчи ва қабул қилувчи кузатуви учун ЯГОНА манба
 * (`getShipmentTracking`, `listIncomingParcels({shipmentId})`). Ҳар LEG:
 *   `{ legId, legIndex, isLast, status, step, courier: {name, vehicleType, carModel, carColor, carPlate} | null,
 *      canCall, assignedAt, pickedUpAt, completedAt }`
 * `completedAt` — оралиқ LEG'да кейинги курьерга топширилган, охиргисида етказилган вақт (ISO).
 * ТЕЛЕФОН ЙЎҚ (40-банд): курьер ID'си ҳам қайтарилмайди, рақам фақат «Қўнғироқ» callable'и орқали.
 * Ўқиш: LEG'лар битта `getAll` + ҳар ХИЛ курьер учун `users` (1–2).
 */
async function shipmentChainView(db, ship) {
  const legIds = (Array.isArray(ship.legIds) ? ship.legIds : []).map(String).filter(Boolean);
  if (!legIds.length) return [];
  const snaps = await db.getAll(...legIds.map((id) => db.collection(DEMANDS).doc(id)));
  const legs = snaps.map((s) => (s && s.exists ? (s.data() || {}) : null));
  const couriers = new Map();
  const pidOf = (d) => (d && isClaimedLeg(d) ? toCanonicalId((d.assignment || {}).providerId || '') : '');
  for (const d of legs) {
    const pid = pidOf(d);
    if (pid && !couriers.has(pid)) couriers.set(pid, await parcelNotify.courierPublicOf(db, pid));
  }
  return legIds.map((legId, i) => {
    const d = legs[i];
    const status = d ? String(d.status || '') : 'missing';
    const pid = pidOf(d);
    return {
      legId,
      legIndex: i,
      isLast: i === legIds.length - 1,
      status,
      step: LEG_STEP[status] || 'unknown',
      courier: pid ? couriers.get(pid) : null,
      canCall: !!pid && CALLABLE_LEG_STATUSES.has(status),
      assignedAt: pid ? toIsoOrNull((d.assignment || {}).acceptedAt) : null,
      pickedUpAt: d ? toIsoOrNull(d.pickedUpAt) : null,
      completedAt: d ? toIsoOrNull(d.completedAt) : null,
    };
  });
}

/**
 * `getShipmentTracking({ shipmentId })` → `{ shipmentId, trackingNumber, status, legCount, legs: [...] }`
 * (`legs` — `shipmentChainView` шакли). Ҳеч бир мавжуд callable жўнатувчига курьер исми/машинасини
 * бермайди (жўнатувчи ҳужжатларни тўғридан-тўғри ўқийди, `users` эса бегона) — шунинг учун кичик
 * callable. Рухсат: жўнатувчи, боғланган қабул қилувчи (`recipientRoleOf`), админ; бошқалар — рад.
 */
function makeGetShipmentTracking(deps) {
  const { db } = deps;
  return async function getShipmentTracking(data, context) {
    const startedAt = Date.now();
    const callerId = callerIdFrom(context);
    if (!callerId) throw fail('unauthenticated', 'Telefon bilan kirish talab qilinadi');
    const shipmentId = String((data || {}).shipmentId || '');
    if (!shipmentId) throw fail('invalid-argument', 'shipmentId majburiy');
    const shipRef = db.collection(L.SHIPMENTS).doc(shipmentId);
    const shipSnap = await shipRef.get();
    if (!shipSnap.exists) throw fail('not-found', 'Jo\'natma topilmadi');
    const ship = shipSnap.data() || {};
    let role = await recipientRoleOf(shipRef, ship, callerId);
    if (!role) {
      try {
        await assertAnalyticsAdmin(db, context);
        role = 'admin';
      } catch (_) {
        throw fail('permission-denied', 'Ruxsat yo\'q');
      }
    }
    const legs = await shipmentChainView(db, ship);
    console.log(JSON.stringify({
      action: 'getShipmentTracking', result: 'ok', shipmentId, role, legCount: legs.length, duration: Date.now() - startedAt,
    }));
    return {
      shipmentId,
      trackingNumber: ship.trackingNumber || '',
      status: ship.status || '',
      legCount: legs.length,
      legs,
    };
  };
}

/** Тошкент куни `YYYY-MM-DD` (UTC+5) — аудит ёзувини кунига бир марта қилиш учун. */
function tashkentDayKey(now) {
  return new Date(now.getTime() + 5 * 3600 * 1000).toISOString().slice(0, 10);
}

/**
 * `getParcelCourierPhone({ shipmentId, legId })` → `{ ok, phone, legId, legIndex }` — «Қўнғироқ» тугмаси.
 *
 * Эга қарори (2026-12-17): курьер телефони жўнатувчи/қабул қилувчига ФАҚАТ шу тугма орқали, ФАҚАТ шу
 * посилка учун ва ФАҚАТ шу курьернинг LEG'и фаол бўлганда (бириктирилган … топширгунча/етказгунча).
 *   - Ким: фақат телефон билан кирган жўнатувчи (`ownerId`) ёки боғланган қабул қилувчи
 *     (`shipment.recipientId` / `private/recipient_link`). Бошқа ҳар ким (курьер, админ, бегона) —
 *     `permission-denied`; жўнатма йўқ ҳам АЙНИ жавоб (мавжудлиги ошкор қилинмайди).
 *   - LEG шу жўнатманинг жорий режасида бўлмаса — `not-found/leg_not_in_shipment`;
 *     LEG `accepted|in_progress` эмас (курьер йўқ/топширган/етказган) — `failed-precondition/courier_call_unavailable`.
 * Махфийлик 2-қисм `revealContact` намунаси: сервер текширади, лог ва аудитда тўлиқ рақам ЙЎҚ
 * (аудитда охирги 4 рақам). Кунлик 30 та умумий чегара (`contact_reveal_limits`) бу ерда ИШЛАТИЛМАЙДИ
 * (PROPOSED): рухсат посилка тарафлари билан қатъий чекланган (кўпи билан ўз посилкаларининг фаол
 * курьерлари), умумий чегара эса эълон кўрган одамга эшик олдида курьерга қўнғироқ қилишни ёпиб
 * қўйиши мумкин эди. Аудит: `logistics_audit/courier_call_{legId}_{чақирувчи хэши}_{кун}` — (чақирувчи,
 * LEG, кун) учун БИР марта; ёзиб бўлмаса рақам берилмайди (fail closed).
 */
function makeGetParcelCourierPhone(deps) {
  const { db, now: nowFn } = deps;
  return async function getParcelCourierPhone(data, context) {
    const now = nowFn ? nowFn() : new Date();
    const callerId = callerIdFrom(context);
    if (!callerId) throw fail('unauthenticated', 'Telefon bilan kirish talab qilinadi');
    const shipmentId = String((data || {}).shipmentId || '');
    const legId = String((data || {}).legId || '');
    if (!shipmentId || !legId) throw fail('invalid-argument', 'shipmentId va legId majburiy');
    const shipRef = db.collection(L.SHIPMENTS).doc(shipmentId);
    const [shipSnap, legSnap] = await Promise.all([shipRef.get(), db.collection(DEMANDS).doc(legId).get()]);
    const ship = shipSnap.exists ? (shipSnap.data() || {}) : null;
    const role = ship ? await recipientRoleOf(shipRef, ship, callerId) : null;
    if (!role) {
      console.log(JSON.stringify({ action: 'getParcelCourierPhone', result: 'denied', errorCode: 'NOT_PARCEL_PARTY', shipmentId, legId }));
      throw fail('permission-denied', 'Ruxsat yo\'q');
    }
    const leg = legSnap.exists ? (legSnap.data() || {}) : null;
    const legIds = Array.isArray(ship.legIds) ? ship.legIds.map(String) : [];
    if (!leg || !legIds.includes(legId) || String((leg.attributes || {}).shipmentId || '') !== shipmentId) {
      throw fail('not-found', 'LEG topilmadi', 'leg_not_in_shipment');
    }
    const phone = toCanonicalId((leg.assignment || {}).providerId || '');
    if (!phone || !CALLABLE_LEG_STATUSES.has(leg.status)) {
      console.log(JSON.stringify({
        action: 'getParcelCourierPhone', result: 'denied', errorCode: 'COURIER_CALL_UNAVAILABLE', shipmentId, legId, role, legStatus: leg.status,
      }));
      throw fail('failed-precondition', 'Kuryer hozir bu posilkada emas', 'courier_call_unavailable');
    }
    const legIndex = Math.max(0, legIds.indexOf(legId));
    const day = tashkentDayKey(now);
    const callerHash = crypto.createHash('sha256').update(`${callerId}|courier_call`).digest('hex').slice(0, 16);
    const auditRef = db.collection(TARIFF_AUDIT).doc(`courier_call_${legId}_${callerHash}_${day}`);
    const batch = db.batch();
    batch.create(auditRef, {
      kind: 'courier_phone_reveal', shipmentId, legId, legIndex, role,
      callerTail: `***${callerId.slice(-4)}`, courierTail: `***${phone.slice(-4)}`, day, at: now,
    });
    try {
      await batch.commit();
    } catch (e) {
      const dup = e && (e.code === 6 || e.code === 'already-exists' || /already exists|ALREADY_EXISTS/i.test(String(e.message)));
      if (!dup) throw e;
    }
    console.log(JSON.stringify({ action: 'getParcelCourierPhone', result: 'ok', shipmentId, legId, legIndex, role }));
    return { ok: true, phone, legId, legIndex };
  };
}

// ═══════════════════════════════════════════════════════════════════════
// ADMIN — tarif
// ═══════════════════════════════════════════════════════════════════════

function makeAdminUpsertLogisticsTariff(deps) {
  const { db, now: nowFn } = deps;

  return async function adminUpsertLogisticsTariff(data, context) {
    const now = nowFn ? nowFn() : new Date();
    const adminId = await assertAnalyticsAdmin(db, context);
    const t = (data || {}).tariff;
    if (!t || typeof t !== 'object') throw fail('invalid-argument', 'tariff majburiy');
    const doc = { ...t, module: tariffCore.MODULE, status: tariffCore.STATUS.DRAFT };
    const errors = tariffCore.validateTariff(doc);
    if (errors.length) throw fail('invalid-argument', errors[0], 'tariff_invalid', { errors });

    const ref = db.collection(tariffCore.COLLECTION).doc(tariffCore.versionDocId(doc.version));
    // O'qish + holat tekshiruvi + yozuv BITTA tranzaksiyada (audit L12): avval
    // `get` → `set` tranzaksiyasiz edi — oradagi `adminActivateLogisticsTariff`
    // faol tarifni `draft`ga qaytarib yuborardi (ko'rsatkich esa hamon shu
    // versiyani faol deb turardi). Endi to'qnashuvda qayta uriniladi va
    // `active`/`retired` hujjat ustiga HECH QACHON yozilmaydi (9-band).
    await db.runTransaction(async (tx) => {
      const prev = await tx.get(ref);
      if (prev.exists && (prev.data() || {}).status !== tariffCore.STATUS.DRAFT) {
        // Faol/eski versiya O'ZGARMAS (9-band): yangi versiya ochiladi.
        throw fail('failed-precondition', 'Faol yoki eski versiyani tahrirlab bo\'lmaydi — yangi versiya oching', 'tariff_immutable');
      }
      tx.set(ref, { ...doc, updatedAt: now, updatedBy: adminId, createdAt: prev.exists ? (prev.data() || {}).createdAt || now : now });
      tx.set(db.collection(TARIFF_AUDIT).doc(), { kind: 'tariff_upsert', version: doc.version, by: adminId, at: now });
    });
    return { version: doc.version, status: tariffCore.STATUS.DRAFT, activationErrors: tariffCore.validateTariff(doc, { forActivation: true }) };
  };
}

function makeAdminActivateLogisticsTariff(deps) {
  const { db, now: nowFn } = deps;

  return async function adminActivateLogisticsTariff(data, context) {
    const now = nowFn ? nowFn() : new Date();
    const adminId = await assertAnalyticsAdmin(db, context);
    const version = Number((data || {}).version);
    if (!isPosInt(version)) throw fail('invalid-argument', 'version');
    const ref = db.collection(tariffCore.COLLECTION).doc(tariffCore.versionDocId(version));
    const ptrRef = db.collection(tariffCore.COLLECTION).doc(tariffCore.POINTER_DOC_ID);

    const out = await db.runTransaction(async (tx) => {
      const [snap, ptr] = await Promise.all([tx.get(ref), tx.get(ptrRef)]);
      if (!snap.exists) throw fail('not-found', 'Tarif versiyasi topilmadi');
      const t = snap.data() || {};
      const errors = tariffCore.validateTariff({ ...t, status: tariffCore.STATUS.ACTIVE }, { forActivation: true });
      if (errors.length) throw fail('failed-precondition', errors[0], 'tariff_incomplete', { errors });
      const prevVersion = ptr.exists ? Number((ptr.data() || {}).activeVersion) || 0 : 0;
      if (prevVersion && prevVersion !== version) {
        tx.set(db.collection(tariffCore.COLLECTION).doc(tariffCore.versionDocId(prevVersion)), {
          status: tariffCore.STATUS.RETIRED, retiredAt: now, retiredBy: adminId,
        }, { merge: true });
      }
      tx.set(ref, { status: tariffCore.STATUS.ACTIVE, activatedAt: now, activatedBy: adminId }, { merge: true });
      tx.set(ptrRef, { activeVersion: version, updatedAt: now, updatedBy: adminId }, { merge: true });
      tx.set(db.collection(TARIFF_AUDIT).doc(), {
        kind: 'tariff_activate', version, previousVersion: prevVersion || null, by: adminId, at: now,
      });
      return { version, previousVersion: prevVersion || null };
    });
    tariffCore.clearCache();
    return out;
  };
}

// ═══════════════════════════════════════════════════════════════════════
// ADMIN — marshrutni qayta rejalash (D-9, D-10)
// ═══════════════════════════════════════════════════════════════════════

function makeAdminPlanShipmentRoute(deps) {
  const { db, now: nowFn } = deps;

  return async function adminPlanShipmentRoute(data, context) {
    const now = nowFn ? nowFn() : new Date();
    const adminId = await assertAnalyticsAdmin(db, context);
    const shipmentId = String((data || {}).shipmentId || '');
    const rawLegs = (data || {}).legs;
    const reason = String((data || {}).reason || '').slice(0, 300);
    if (!shipmentId) throw fail('invalid-argument', 'shipmentId majburiy');
    if (!Array.isArray(rawLegs) || rawLegs.length < 1 || rawLegs.length > 6) {
      throw fail('invalid-argument', 'legs 1..6', 'legs_count');
    }

    const shipRef = db.collection(L.SHIPMENTS).doc(shipmentId);
    const shipSnap = await shipRef.get();
    if (!shipSnap.exists) throw fail('not-found', 'Jo\'natma topilmadi');
    const ship = shipSnap.data() || {};
    if (![L.SHIPMENT_STATUS.AWAITING_PAYMENT, L.SHIPMENT_STATUS.READY].includes(ship.status)) {
      throw fail('failed-precondition', 'Marshrut faqat yo\'lga chiqmagan jo\'natmada o\'zgaradi', 'shipment_not_replannable', { status: ship.status });
    }
    // Zanjir (2026-11-07): qayta rejalash va payout o'zgartirish — FAQAT yig'ish
    // paytida (qulfdan keyin kuryerlar shu narxga rozi bo'lib yo'lga chiqqan).
    const chainMode = L.isAssembleAll(ship);
    const rawOverrides = (data || {}).payoutOverrides;
    const hasOverrides = rawOverrides !== undefined && rawOverrides !== null;
    if (chainMode && (ship.chain || {}).state !== L.CHAIN_STATE.ASSEMBLING) {
      throw fail('failed-precondition', 'Zanjir yig\'ilgan — marshrut/payout o\'zgarmaydi', L.CHAIN_ERROR.LOCKED, { state: (ship.chain || {}).state });
    }
    if (hasOverrides && !chainMode) {
      throw fail('failed-precondition', 'Payout faqat zanjir (assemble_all) jo\'natmada, yig\'ish paytida o\'zgaradi', 'payout_override_chain_only');
    }
    // Zanjir uzluksizligi: birinchi FROM = origin, oxirgi TO = destination.
    const points = [];
    for (let i = 0; i < rawLegs.length; i += 1) {
      const from = i === 0 ? ship.origin : await validatePoint(db, rawLegs[i].from, `legs[${i}].from`);
      const to = i === rawLegs.length - 1 ? ship.destination : await validatePoint(db, rawLegs[i].to, `legs[${i}].to`);
      if (i > 0) {
        const prevTo = points[i - 1].to;
        if (prevTo.regionId !== from.regionId || (prevTo.districtId || '') !== (from.districtId || '')) {
          throw fail('invalid-argument', `legs[${i}].from oldingi LEG'ning to'xtash nuqtasiga mos emas`, 'legs_discontinuous');
        }
      }
      points.push({ from, to });
    }

    const tariffRef = db.collection(tariffCore.COLLECTION).doc(tariffCore.versionDocId(ship.priceSnapshot.tariffVersion));
    const tariffSnap = await tariffRef.get();
    if (!tariffSnap.exists) throw fail('failed-precondition', 'Buyurtma tarifi topilmadi', 'tariff_missing');
    const tariff = tariffSnap.data();
    const adapter = getAdapter(L.MODULE);
    const config = await getModuleConfig(db, L.MODULE, CONFIG_REGION);
    const ttl = Number((config.logistics || {}).legTtlMinutes) || 3 * 24 * 60;

    const version = (Number(ship.routePlanVersion) || 1) + 1;
    const route = buildRoute({ tariff, shipment: ship, points, version });
    const overrides = applyPayoutOverrides(route, rawOverrides);
    const legRefs = route.legs.map(() => db.collection(DEMANDS).doc());
    const legIds = legRefs.map((r) => r.id);
    const orderSnap = await db.collection(L.ORDERS).doc(ship.orderId).get();
    const order = { id: ship.orderId, termsAcceptedAt: (orderSnap.data() || {}).termsAcceptedAt || null };

    // Tekshiruv va yozuv BITTA tranzaksiyada (2026-10-10): avval LEG'lar
    // tranzaksiyasiz o'qilib, keyin batch yozilardi — oradagi `acceptLeg`
    // qabulini rejalash jimgina o'chirib yuborardi (emulatorda isbotlangan).
    // `acceptLeg` ham LEG + jo'natmani tranzaksiyada o'qiydi → bitta g'olib.
    const { old: oldLegs, paymentStatus: paidStatus } = await db.runTransaction(async (tx) => {
      const curSnap = await tx.get(shipRef);
      const cur = curSnap.data() || {};
      if (![L.SHIPMENT_STATUS.AWAITING_PAYMENT, L.SHIPMENT_STATUS.READY].includes(cur.status)) {
        throw fail('failed-precondition', 'Marshrut faqat yo\'lga chiqmagan jo\'natmada o\'zgaradi', 'shipment_not_replannable', { status: cur.status });
      }
      if ((Number(cur.routePlanVersion) || 1) !== (Number(ship.routePlanVersion) || 1)) {
        throw fail('failed-precondition', 'Marshrut boshqa admin tomonidan o\'zgartirildi, qayta urining', 'route_changed');
      }
      if (chainMode && (cur.chain || {}).state !== L.CHAIN_STATE.ASSEMBLING) {
        throw fail('failed-precondition', 'Zanjir yig\'ilgan — marshrut/payout o\'zgarmaydi', L.CHAIN_ERROR.LOCKED, { state: (cur.chain || {}).state });
      }
      // Eski LEG'lar: accepted/in_progress bo'lsa — rad (custody boshlangan).
      const legSnaps = await Promise.all((cur.legIds || []).map((id) => tx.get(db.collection(DEMANDS).doc(id))));
      const old = [];
      for (const s of legSnaps) {
        if (!s.exists) continue;
        const st = (s.data() || {}).status;
        if ([sm.STATUS.ACCEPTED, sm.STATUS.IN_PROGRESS].includes(st)) {
          throw fail('failed-precondition', 'LEG allaqachon ijrochiga tayinlangan', 'leg_assigned', { legId: s.id });
        }
        old.push({ ref: s.ref, id: s.id, status: st });
      }

      for (const o of old) {
        if (sm.canTransition(o.status, sm.STATUS.CANCELLED)) {
          tx.update(o.ref, { status: sm.STATUS.CANCELLED, cancelledBy: 'replan', cancelledAt: now, updatedAt: now });
        }
      }
      for (let i = 0; i < route.legs.length; i += 1) {
        tx.set(legRefs[i], buildLegDemand({
          ownerId: ship.ownerId, order, shipment: ship, shipmentId, leg: route.legs[i],
          legIndex: i, legCount: route.legs.length, legIds, adapter, now, ttlMinutes: ttl,
          chainMode: chainMode ? L.CHAIN_MODE.ASSEMBLE_ALL : undefined,
        }));
        tx.set(legRefs[i].collection('private').doc('stats'), {
          matchedCount: 0, candidateCount: 0, rejectedCount: 0, updatedAt: now,
        });
      }
      const planRef = db.collection(L.ROUTE_PLANS).doc(shipmentId);
      tx.set(planRef, { shipmentId, currentVersion: version, updatedAt: now }, { merge: true });
      tx.set(planRef.collection('versions').doc(String(ship.routePlanVersion || 1)), { supersededAt: now }, { merge: true });
      tx.set(planRef.collection('versions').doc(String(version)), {
        version,
        legs: route.legs.map((l, i) => ({ ...l, legId: legIds[i] })),
        reason: reason || 'replan',
        createdBy: adminId,
        createdAt: now,
        supersededAt: null,
      });
      // `legProblem` eski marshrutning LEG'iga ishora qiladi — yangi reja
      // bilan u ma'nosiz (aks holda admin «LEG'ni qayta ochish» tugmasi eski,
      // bekor qilingan rejaning LEG'ini ochib yuborardi).
      // `assignedProviderIds` ham bo'shaydi: yuqoridagi tekshiruvdan keyin
      // hech bir LEG tayinlanmagan, ro'yxatda qolgan har kim — eski reja
      // izi, u jo'natmani o'qiy olmasin (qoida shu ro'yxatga qaraydi).
      const shipPatch = {
        routePlanVersion: version, legIds, legCount: legIds.length, legAssignments: {},
        assignedProviderIds: [], legProblem: null, updatedAt: now,
      };
      if (chainMode) {
        // Yig'ish davom etadi (muddat O'ZGARMAYDI — pul to'langan paytdan), yangi LEG'lar bo'sh.
        shipPatch['chain.claimed'] = 0;
        shipPatch['chain.legCount'] = legIds.length;
        shipPatch['chain.selfTransferLegIds'] = [];
      }
      if (L.isCashShipment(cur)) {
        // Naqd (S5): yig'uvchi — YANGI rejaning oxirgi LEG'i (uning payout'i naqdda qoladi).
        shipPatch['deliveryPayment.collectorLegId'] = legIds[legIds.length - 1];
        shipPatch['deliveryPayment.collectorLegPayout'] = route.legs[route.legs.length - 1].payout;
      }
      tx.update(shipRef, shipPatch);
      tx.set(shipRef.collection('private').doc('internal'), {
        platformShare: route.split.platformShare,
        providerPool: route.split.providerPool,
        legPayouts: route.split.legPayouts,
        ...(overrides ? { payoutOverride: { by: adminId, at: now, before: overrides.before } } : {}),
        updatedAt: now,
      }, { merge: true });
      if (overrides) {
        // 41-band: payout o'zgartirish — admin audit (kim, qachon, avval/keyin, sabab).
        tx.set(db.collection(TARIFF_AUDIT).doc(`payout_override_${shipmentId}_v${version}`), {
          kind: 'payout_override', shipmentId, routePlanVersion: version,
          providerPool: route.split.providerPool, before: overrides.before, after: overrides.after,
          by: adminId, reason, at: now,
        });
      }
      // To'lov holati AYNI tranzaksiyadan (audit L3b): tashqarida o'qilgan
      // `ship.paymentStatus` eskirishi mumkin — rejalash paytida eskrou tushsa
      // yangi LEG-1 `draft`da qolardi (trigger eski `legIds[0]`ni ochardi).
      return { old, paymentStatus: cur.paymentStatus };
    });
    for (const o of oldLegs) await closeOtherMatches(db, o.id, null, 'cancelled', now);

    // To'langan bo'lsa birinchi LEG darhol ochiladi.
    let first = null;
    if (paidStatus === L.PAYMENT_STATUS.ESCROW_FUNDED
      || (paidStatus === L.PAYMENT_STATUS.CASH_ON_DELIVERY && L.isCashShipment(ship))) {
      // Zanjir: BARCHA yangi LEG ochiladi (muddat — mavjud chain.deadlineAt).
      first = chainMode ? await activateChain(deps, shipmentId) : await activateLeg(deps, legIds[0]);
    }
    return {
      version, legIds, legCount: legIds.length, firstLeg: first,
      ...(overrides ? { payouts: overrides.after } : {}),
    };
  };
}

// ═══════════════════════════════════════════════════════════════════════
// ADMIN — muddati tugagan LEG'ni qayta ochish (zanjir qotib qolmasin)
// ═══════════════════════════════════════════════════════════════════════

/**
 * `expireDemandsSweeper` LEG'ni `expired` qilib, jo'natmaga `legProblem`
 * yozadi (jo'natma `ready`/`in_transit`da qoladi, pul eskrouda). Admin shu
 * callable bilan o'sha LEG'ni qayta ochadi: muddat qaytadan, matching +
 * push qaytadan, payout va marshrut O'ZGARMAYDI. Audit (41-band).
 */
function makeAdminReactivateLeg(deps) {
  const { db, now: nowFn } = deps;

  return async function adminReactivateLeg(data, context) {
    const now = nowFn ? nowFn() : new Date();
    const adminId = await assertAnalyticsAdmin(db, context);
    const legId = String((data || {}).legId || '');
    const reason = String((data || {}).reason || '').slice(0, 300);
    if (!legId) throw fail('invalid-argument', 'legId majburiy');

    const legRef = db.collection(DEMANDS).doc(legId);
    const legSnap = await legRef.get();
    if (!legSnap.exists) throw fail('not-found', 'LEG topilmadi');
    const leg = legSnap.data() || {};
    if (leg.module !== L.MODULE) throw fail('failed-precondition', 'Bu jo\'natma emas', 'not_logistics');
    if (leg.status !== sm.STATUS.EXPIRED) {
      throw fail('failed-precondition', 'LEG muddati tugamagan — qayta ochish shart emas', 'leg_not_expired', { status: leg.status });
    }
    const shipmentId = String((leg.attributes || {}).shipmentId || '');
    const shipRef = db.collection(L.SHIPMENTS).doc(shipmentId);
    const shipSnap = await shipRef.get();
    if (!shipSnap.exists) throw fail('failed-precondition', 'Jo\'natma topilmadi', 'shipment_missing');
    const ship = shipSnap.data() || {};
    if (![L.SHIPMENT_STATUS.READY, L.SHIPMENT_STATUS.IN_TRANSIT].includes(ship.status)) {
      throw fail('failed-precondition', 'Jo\'natma holati qayta ochishga mos emas', 'shipment_not_ready', { status: ship.status });
    }
    // Faqat JORIY marshrut rejasining LEG'i. Qayta rejalashdan keyin eski
    // `expired` LEG `cancelled`ga o'ta olmaydi (state machine) va o'sha
    // holatda qoladi — uni ochish eski payout bilan ikkinchi, «etim» LEG'ni
    // jonlantirardi (13/15-band: shipment/LEG/custody zanjiri buziladi).
    if (!Array.isArray(ship.legIds) || !ship.legIds.includes(legId)) {
      throw fail('failed-precondition', 'Bu LEG joriy marshrutda yo\'q (qayta rejalangan)', 'leg_superseded', { legId });
    }
    // Modul o'chiq bo'lsa `activateLeg` LEG'ni ochmaydi — eski match
    // yozuvlarini o'chirishdan OLDIN tekshiramiz (aks holda LEG `expired`da
    // qolib, match tarixi yo'qolardi).
    const preFlags = await resolveFlags(db, L.MODULE, CONFIG_REGION);
    if (!preFlags.enabled) {
      throw fail('failed-precondition', 'Logistika moduli o\'chiq', 'module_disabled');
    }

    // Eski match'lar FAQAT g'olib ochuvchi tomonidan o'chiriladi (activateLeg
    // ichida, holat o'tishidan keyin) — aks holda parallel ikkinchi admin
    // birinchining yangi match'larini o'chirib yuborardi.
    const res = await activateLeg(deps, legId, { allowExpired: true, reason: 'admin_reactivate', resetMatches: true });
    if (!res.activated) throw fail('failed-precondition', 'LEG qayta ochilmadi', 'leg_reactivate_failed', res);

    await shipRef.update({ legProblem: null, updatedAt: now });
    await db.collection(TARIFF_AUDIT).add({
      kind: 'leg_reactivate', legId, shipmentId, by: adminId, reason, at: now,
    });
    return { ok: true, legId, shipmentId, matchedBucket: res.matchedBucket };
  };
}

// ═══════════════════════════════════════════════════════════════════════
// ADMIN — qulflangan zanjirda kuryer tushib qoldi (assemble_all, 2026-11-07)
// ═══════════════════════════════════════════════════════════════════════

/**
 * Қулфланган занжирда (assemble_all) битта LEG'ни қайта очиш — ЯГОНА мантиқ (7-банд): админ
 * (`adminReopenChainLeg`) ва курьернинг ўзи («Қайта топшираман», `releaseLogisticsLeg`, эга 2026-12-17).
 *
 * Транзакция ИЧИДА, чақирувчи жўнатма ва LEG'ни ўқиб, ЎЗ текширувларини қилгандан кейин
 * (LEG `accepted`, занжир `locked`, жўнатма `ready|in_transit`): аввал қолган LEG'лар ЎҚИЛАДИ,
 * кейин ЁЗИЛАДИ (ҳақиқий SDK ёзувдан кейинги ўқишни рад этади). Ёзади:
 *   - LEG `accepted → active` (ижрочисиз, `chainReopenedAt`, янги муддат, `reopenCount + 1`);
 *   - жўнатма: `chain.claimed`, `selfTransferLegIds`, `assignedProviderIds` (бошқа LEG'и бўлмаса чиқади);
 *   - тушган курьер match'и ёпилади (`droppedMatchStatus`, контакт `null`); қўшни LEG курьерлари
 *     контактидан унинг телефони ўчирилади (40-банд);
 *   - аудит `logistics_audit/{auditDocId(reopenCount)}` (41-банд) — АЙНИ транзакцияда.
 * Занжир `locked`да ҚОЛАДИ (сабаби — `makeAdminReopenChainLeg` изоҳида). Қайтаради
 * `{ claimed, legIndex, reopenCount, dropped }`; қайта matching — чақирувчи транзакциядан кейин.
 */
async function reopenLockedChainLegInTx(tx, {
  db, now, ttlMinutes, ship, shipRef, leg, legRef, legId, reopenReason, droppedMatchStatus, auditDocId, auditFields,
}) {
  const legIds = Array.isArray(ship.legIds) ? ship.legIds : [];
  const dropped = (leg.assignment || {}).providerId || null;
  const idx = legIds.indexOf(legId);
  const otherIds = legIds.filter((id) => id !== legId);
  const otherSnaps = await Promise.all(otherIds.map((id) => tx.get(db.collection(DEMANDS).doc(id))));
  // ── o'qishlar tugadi ──
  const byId = new Map();
  otherSnaps.forEach((s, i) => byId.set(otherIds[i], s.exists ? (s.data() || {}) : null));
  const others = otherIds.map((id) => byId.get(id));
  const claimed = others.filter(isClaimedLeg).length;
  const stillHolds = others.some((x) => providerOf(x) === dropped);
  const prevP = idx > 0 ? providerOf(byId.get(legIds[idx - 1])) : null;
  const nextP = idx < legIds.length - 1 ? providerOf(byId.get(legIds[idx + 1])) : null;

  sm.assertTransition(leg.status, sm.STATUS.ACTIVE, reopenReason);
  const reopenCount = Number(leg.reopenCount || 0) + 1;
  tx.update(legRef, {
    status: sm.STATUS.ACTIVE,
    assignment: { providerId: null, offerId: null, acceptedAt: null },
    'matching.state': sm.MATCHING_STATE.PENDING,
    'timeWindow.expiresAt': new Date(now.getTime() + ttlMinutes * 60000),
    chainReopenedAt: now,
    reopenedAt: now,
    reopenReason,
    reopenCount,
    updatedAt: now,
  });
  const assigned = Array.isArray(ship.assignedProviderIds) ? ship.assignedProviderIds : [];
  tx.update(shipRef, {
    'chain.claimed': claimed,
    'chain.selfTransferLegIds': selfTransferLegIdsOf(legIds.map((id) => ({ id, d: id === legId ? null : byId.get(id) }))),
    assignedProviderIds: stillHolds || !dropped ? assigned : assigned.filter((p) => p !== dropped),
    updatedAt: now,
  });
  // Tushib qolgan kuryer kontaktlari yopiladi; qo'shnilarda uning telefoni qolmasin.
  if (dropped) {
    tx.set(db.collection(MATCHES).doc(`${legId}_${dropped}`), {
      status: droppedMatchStatus, closedAt: now, contactUnlocked: null,
    }, { merge: true });
  }
  if (prevP) {
    tx.set(db.collection(MATCHES).doc(`${legIds[idx - 1]}_${prevP}`), {
      contactUnlocked: { nextProviderPhone: null },
    }, { merge: true });
  }
  if (nextP) {
    tx.set(db.collection(MATCHES).doc(`${legIds[idx + 1]}_${nextP}`), {
      contactUnlocked: { ownerPhone: null },
    }, { merge: true });
  }
  tx.set(db.collection(TARIFF_AUDIT).doc(auditDocId(reopenCount)), {
    ...auditFields, legIndex: idx, droppedProviderId: dropped, at: now,
  });
  return {
    claimed, legIndex: idx, reopenCount, dropped,
  };
}

/**
 * `adminReopenChainLeg({ shipmentId, legId, reason })`.
 *
 * DIZAYN (PROPOSED, eng xavfsiz izchil variant): zanjir `locked`da QOLADI,
 * faqat shu LEG `accepted → active` (ijrochisiz, `chainReopenedAt`), qayta
 * matching + push; boshqa LEG'lar o'z kuryerlarini SAQLAYDI. `assembling`ga
 * qaytarilmaydi, chunki:
 *   - posilka yo'lda bo'lishi mumkin — yig'ish muddati o'tsa refund + bekor
 *     yo'lda turgan posilkani «egasiz» qoldirardi (state machine ham
 *     `in_transit → cancelled`ni man qiladi);
 *   - `assembling`da boshqa kuryerlar ham bo'shata olardi — zanjir yemiriladi.
 * Custody o'z-o'zidan to'xtaydi: ochiq LEG'ning ijrochisi yo'q (olish mumkin
 * emas), keyingi LEG esa oldingisi `in_progress` bo'lmaguncha olmaydi.
 * `chain.claimed` kamayadi; yangi kuryer olganda (`acceptLeg`, qulf holatida
 * faqat `chainReopenedAt` LEG) zanjir yana to'liq bo'ladi va qo'shni
 * kontaktlar yangilanadi. LEG o'z TTL'i bilan yopilsa — mavjud `legProblem`
 * + `adminReactivateLeg` yo'li.
 *
 * Faqat `accepted` LEG (posilka hali olinmagan). Idempotent: LEG allaqachon
 * qayta ochilgan bo'lsa (`active` + `chainReopenedAt`) — hech narsa yozilmaydi.
 * Audit (41-band) AYNI tranzaksiyada.
 *
 * Хабар (эга 2026-12-17, CONFIRMED): курьер олиб ташлангач жўнатувчи ва боғланган қабул қилувчига
 * `parcel_courier_changing` — «Қайта топшираман» билан айни шакл ва детерминистик калит
 * (`{shipment}_{leg}_changing_r{reopenCount}`), ҳодиса учун БИР марта.
 */
function makeAdminReopenChainLeg(deps) {
  const { db, now: nowFn } = deps;

  return async function adminReopenChainLeg(data, context) {
    const now = nowFn ? nowFn() : new Date();
    const adminId = await assertAnalyticsAdmin(db, context);
    const d = data || {};
    const shipmentId = String(d.shipmentId || '').trim();
    const legId = String(d.legId || '').trim();
    const reason = String(d.reason || '').trim().slice(0, 300);
    try {
      if (!shipmentId || !legId) throw fail('invalid-argument', 'shipmentId va legId majburiy');
      if (reason.length < 3) throw fail('invalid-argument', 'Sabab majburiy (kamida 3 belgi)', 'reason_required');
      const config = await getModuleConfig(db, L.MODULE, CONFIG_REGION);
      const ttl = Number((config.logistics || {}).legTtlMinutes) || 3 * 24 * 60;
      const shipRef = db.collection(L.SHIPMENTS).doc(shipmentId);
      const legRef = db.collection(DEMANDS).doc(legId);

      const out = await db.runTransaction(async (tx) => {
        const [shipSnap, legSnap] = await Promise.all([tx.get(shipRef), tx.get(legRef)]);
        if (!shipSnap.exists) throw fail('not-found', 'Jo\'natma topilmadi');
        if (!legSnap.exists) throw fail('not-found', 'LEG topilmadi');
        const ship = shipSnap.data() || {};
        const leg = legSnap.data() || {};
        if (!L.isAssembleAll(ship)) throw fail('failed-precondition', 'Bu zanjir (assemble_all) jo\'natma emas', 'not_chain');
        const legIds = Array.isArray(ship.legIds) ? ship.legIds : [];
        if (!legIds.includes(legId) || (leg.attributes || {}).shipmentId !== shipmentId) {
          throw fail('failed-precondition', 'Bu LEG joriy marshrutda yo\'q', 'leg_superseded', { legId });
        }
        if (leg.status === sm.STATUS.ACTIVE && leg.chainReopenedAt) {
          return {
            idempotent: true,
            claimed: Number((ship.chain || {}).claimed) || 0,
            legIndex: legIds.indexOf(legId),
            legCount: legIds.length,
            reopenCount: Number(leg.reopenCount || 0),
          };
        }
        if ((ship.chain || {}).state !== L.CHAIN_STATE.LOCKED) {
          throw fail('failed-precondition', 'Zanjir qulflanmagan — kuryer o\'zi bo\'shata oladi', L.CHAIN_ERROR.NOT_LOCKED);
        }
        if (![L.SHIPMENT_STATUS.READY, L.SHIPMENT_STATUS.IN_TRANSIT].includes(ship.status)) {
          throw fail('failed-precondition', 'Jo\'natma holati mos emas', 'shipment_not_ready', { status: ship.status });
        }
        if (leg.status !== sm.STATUS.ACCEPTED) {
          throw fail('failed-precondition', 'Faqat posilka hali olinmagan (accepted) LEG qayta ochiladi', 'leg_not_reopenable', { status: leg.status });
        }
        const r = await reopenLockedChainLegInTx(tx, {
          db,
          now,
          ttlMinutes: ttl,
          ship,
          shipRef,
          leg,
          legRef,
          legId,
          reopenReason: 'admin_chain_reopen',
          droppedMatchStatus: 'reopened_by_admin',
          auditDocId: (n) => `chain_reopen_${legId}_${n}`,
          auditFields: { kind: 'chain_leg_reopen', shipmentId, legId, by: adminId, reason },
        });
        return {
          idempotent: false, claimed: r.claimed, legIndex: r.legIndex, legCount: legIds.length, reopenCount: r.reopenCount,
        };
      });

      let rematch = null;
      if (!out.idempotent) {
        try { rematch = await rematchLeg(deps, legId); } catch (e) {
          console.error(JSON.stringify({
            action: 'adminReopenChainLeg.rematch', result: 'error', errorCode: 'LEG_REMATCH_FAILED', shipmentId, legId, message: e.message,
          }));
        }
      }
      // Эга 2026-12-17: админ бириктирилган курьерни олиб ташлади — жўнатувчи ва боғланган қабул
      // қилувчига «курьер алмашмоқда, янги курьер қидирилмоқда» (`releaseLogisticsLeg` билан АЙНИ
      // калит: `reopenCount` ҳар қайта очишда битта — админ ва курьер йўли бир ҳодисада тўқнашмайди).
      // Такрорий чақирувда ҳам чақирилади: биринчи уриниш йиқилган бўлса — энди ёзилади, бўлмаса
      // `create()` такрорни рад этади (иккинчи хабар/push йўқ).
      if (out.reopenCount > 0) {
        await notifyParcelStepSafe(deps, {
          event: 'courier_changing',
          shipmentId,
          legId,
          legIndex: out.legIndex,
          legCount: out.legCount,
          courierId: null,
          idKey: `${shipmentId}_${legId}_changing_r${out.reopenCount}`,
        });
      }
      console.log(JSON.stringify({
        action: 'adminReopenChainLeg', result: out.idempotent ? 'idempotent' : 'ok', shipmentId, legId,
        legIndex: out.legIndex, claimed: out.claimed,
      }));
      return {
        ok: true, idempotent: out.idempotent, shipmentId, legId, claimed: out.claimed,
        matchedBucket: rematch && rematch.matchedBucket ? rematch.matchedBucket : null,
      };
    } catch (e) {
      console.error(JSON.stringify({
        action: 'adminReopenChainLeg', result: 'denied', shipmentId, legId,
        errorCode: (e.details && e.details.reason) || e.code || 'UNKNOWN',
      }));
      throw e;
    }
  };
}

// ═══════════════════════════════════════════════════════════════════════
// КУРЬЕР — «Қайта топшираман» (эга 2026-12-17, CONFIRMED)
// ═══════════════════════════════════════════════════════════════════════

/**
 * `releaseLogisticsLeg({ legId })` → `{ ok, idempotent, legId, shipmentId, mode, matchedBucket }`.
 *
 * Эга қарори: LEG'ни олган, лекин посилкани ҲАЛИ ОЛМАГАН курьер уни қайтара олади — занжир
 * қулфлангандан кейин ҳам. LEG бошқа курьерларга қайта очилади (мавжуд matcher хабар беради),
 * жўнатувчи ва қабул қилувчига «курьер алмашмоқда, янги курьер қидирилмоқда». ЖАРИМА ЙЎҚ (trust
 * ҳодисаси ҳам ёзилмайди — `cancelAssignment`дан фарқи). Посилкани олгач (`in_progress`) — рад
 * (`leg_picked_up`): посилка курьер қўлида (custody).
 *
 * Йўллар (ҳаммаси БИТТА транзакцияда, ўқишлар ёзувлардан олдин):
 *   - `mode: 'chain_locked'` — қулфланган занжир: админ билан АЙНИ мантиқ (`reopenLockedChainLegInTx`);
 *   - `mode: 'reopen'` — кетма-кет LEG ёки йиғилаётган занжир: мавжуд `prepareLegCancelInTx`
 *     (`cancelAssignment` йўли) — жўнатмадаги излар ва қўшни контакт тозаланади.
 * Кейин (транзакциядан ташқарида): мавжуд `rematchLeg` (matching + push) ва хабар.
 *
 * Фақат бириктирилган курьер (бошқаси — `not_assigned`). ИДЕМПОТЕНТ: ўша курьер такрор чақирса
 * (`logistics_audit/leg_release_{legId}_{reopenCount}` ёзуви унинг номида) — `idempotent: true`,
 * иккинчи ёзув/хабар йўқ; matching аввал тугамаган бўлса (`matching.state = pending`) — қайта уринади.
 * Параллел янги курьер олиши — мавжуд `acceptLeg` транзакцияси (битта ғолиб).
 * Маркер LEG ҳужжатида ЭМАС: `demands`ни жўнатувчи ўқийди — қайтарган курьер телефони у ерда қолмасин.
 */
function makeReleaseLogisticsLeg(deps) {
  const { db, now: nowFn } = deps;

  return async function releaseLogisticsLeg(data, context) {
    const now = nowFn ? nowFn() : new Date();
    const providerId = callerIdFrom(context);
    if (!providerId) throw fail('unauthenticated', 'Telefon bilan kirish talab qilinadi');
    const legId = String((data || {}).legId || '').trim();
    if (!legId) throw fail('invalid-argument', 'legId majburiy');
    const legRef = db.collection(DEMANDS).doc(legId);
    let shipmentId = null;
    try {
      const pre = await legRef.get();
      if (!pre.exists) throw fail('not-found', 'LEG topilmadi');
      const preLeg = pre.data() || {};
      shipmentId = String((preLeg.attributes || {}).shipmentId || '') || null;
      if (preLeg.module !== L.MODULE || !shipmentId) throw fail('failed-precondition', 'Bu jo\'natma emas', 'not_logistics');
      const config = await getModuleConfig(db, L.MODULE, CONFIG_REGION);
      const ttl = Number((config.logistics || {}).legTtlMinutes) || 3 * 24 * 60;
      const shipRef = db.collection(L.SHIPMENTS).doc(shipmentId);
      const auditId = (n) => `leg_release_${legId}_${n}`;

      const out = await db.runTransaction(async (tx) => {
        const [legSnap, shipSnap] = await Promise.all([tx.get(legRef), tx.get(shipRef)]);
        if (!legSnap.exists) throw fail('not-found', 'LEG topilmadi');
        const leg = legSnap.data() || {};
        const a = leg.attributes || {};
        const legIndex = Number(a.legIndex) || 0;
        if (!shipSnap.exists) throw fail('failed-precondition', 'Jo\'natma topilmadi', 'shipment_missing');
        const ship = shipSnap.data() || {};
        const legCount = Array.isArray(ship.legIds) && ship.legIds.length ? ship.legIds.length : (Number(a.legCount) || 1);
        const reopenCountNow = Number(leg.reopenCount || 0);
        if (((leg.assignment || {}).providerId || null) !== providerId) {
          // Такрор: шу курьер аввал қайтарган ва LEG ўшандан бери қайта очилмаган.
          const mark = await tx.get(db.collection(TARIFF_AUDIT).doc(auditId(reopenCountNow)));
          if (reopenCountNow > 0 && mark.exists && (mark.data() || {}).by === providerId) {
            return {
              idempotent: true,
              mode: (mark.data() || {}).mode || null,
              reopenCount: reopenCountNow,
              legIndex,
              legCount,
              rematchPending: leg.status === sm.STATUS.ACTIVE && (leg.matching || {}).state === sm.MATCHING_STATE.PENDING,
            };
          }
          throw fail('permission-denied', 'Bu LEG sizga tayinlanmagan', 'not_assigned');
        }
        if ([sm.STATUS.IN_PROGRESS, sm.STATUS.COMPLETED, sm.STATUS.DISPUTED].includes(leg.status)) {
          throw fail('failed-precondition', 'Posilka sizda — endi qaytarib bo\'lmaydi', 'leg_picked_up', { status: leg.status });
        }
        if (leg.status !== sm.STATUS.ACCEPTED) {
          throw fail('failed-precondition', 'LEG qaytarib bo\'lmaydigan holatda', 'leg_not_releasable', { status: leg.status });
        }
        if (![L.SHIPMENT_STATUS.READY, L.SHIPMENT_STATUS.IN_TRANSIT].includes(ship.status)) {
          throw fail('failed-precondition', 'Jo\'natma holati mos emas', 'shipment_not_ready', { status: ship.status });
        }
        if (Array.isArray(ship.legIds) && !ship.legIds.includes(legId)) {
          throw fail('failed-precondition', 'Bu LEG joriy marshrutda yo\'q (qayta rejalangan)', 'leg_superseded', { legId });
        }
        const auditFields = (mode) => ({
          kind: 'leg_release', mode, shipmentId: shipRef.id, legId, by: providerId, byRole: 'courier',
        });

        if (L.isAssembleAll(ship) && (ship.chain || {}).state === L.CHAIN_STATE.LOCKED) {
          const r = await reopenLockedChainLegInTx(tx, {
            db,
            now,
            ttlMinutes: ttl,
            ship,
            shipRef,
            leg,
            legRef,
            legId,
            reopenReason: 'courier_release',
            droppedMatchStatus: 'released_by_courier',
            auditDocId: auditId,
            auditFields: auditFields('chain_locked'),
          });
          return {
            idempotent: false, mode: 'chain_locked', reopenCount: r.reopenCount, legIndex, legCount, claimed: r.claimed,
          };
        }

        // Қулфсиз: `cancelAssignment` билан АЙНИ тозалаш (жўнатмадаги излар, олдинги LEG контакти).
        const commitLegCancel = await prepareLegCancelInTx(tx, db, leg, legId, providerId);
        // ── o'qishlar tugadi ──
        sm.assertTransition(leg.status, sm.STATUS.ACTIVE, 'releaseLogisticsLeg');
        const reopenCount = reopenCountNow + 1;
        tx.update(legRef, {
          status: sm.STATUS.ACTIVE,
          assignment: { providerId: null, offerId: null, acceptedAt: null },
          'matching.state': sm.MATCHING_STATE.PENDING,
          reopenedAt: now,
          reopenReason: 'courier_release',
          reopenCount,
          updatedAt: now,
        });
        commitLegCancel(now);
        tx.set(db.collection(MATCHES).doc(`${legId}_${providerId}`), {
          status: 'released_by_courier', closedAt: now, contactUnlocked: null,
        }, { merge: true });
        tx.set(db.collection(TARIFF_AUDIT).doc(auditId(reopenCount)), {
          ...auditFields('reopen'), legIndex, droppedProviderId: providerId, at: now,
        });
        return {
          idempotent: false, mode: 'reopen', reopenCount, legIndex, legCount,
        };
      });

      // Мавжуд matcher: бошқа курьерларга қайта match + push (`demand_push_log` — такрор push йўқ).
      let rematch = null;
      if (!out.idempotent || out.rematchPending) {
        try { rematch = await rematchLeg(deps, legId); } catch (e) {
          console.error(JSON.stringify({
            action: 'releaseLogisticsLeg.rematch', result: 'error', errorCode: 'LEG_REMATCH_FAILED', shipmentId, legId, message: e.message,
          }));
        }
      }
      // «Курьер алмашмоқда, янги курьер қидирилмоқда» — жўнатувчи + қабул қилувчи (такрорда ҳам — `create()` такрорсиз).
      await notifyParcelStepSafe(deps, {
        event: 'courier_changing',
        shipmentId,
        legId,
        legIndex: out.legIndex,
        legCount: out.legCount,
        courierId: null,
        idKey: `${shipmentId}_${legId}_changing_r${out.reopenCount}`,
      });
      console.log(JSON.stringify({
        action: 'releaseLogisticsLeg', result: out.idempotent ? 'idempotent' : 'ok', shipmentId, legId,
        legIndex: out.legIndex, mode: out.mode, reopenCount: out.reopenCount,
      }));
      return {
        ok: true,
        idempotent: out.idempotent,
        legId,
        shipmentId,
        mode: out.mode,
        matchedBucket: rematch && rematch.matchedBucket ? rematch.matchedBucket : null,
      };
    } catch (e) {
      console.error(JSON.stringify({
        action: 'releaseLogisticsLeg', result: 'denied', shipmentId, legId,
        errorCode: (e.details && e.details.reason) || e.code || 'UNKNOWN',
      }));
      throw e;
    }
  };
}

// ═══════════════════════════════════════════════════════════════════════
// ADMIN — posilka YO'QOLDI (D1, ega qarori 2026-10-16)
// ═══════════════════════════════════════════════════════════════════════

/**
 * `adminMarkShipmentLost({ shipmentId, reason, note?, opId })` — faqat admin/superadmin.
 *
 * BITTA tranzaksiya (cancel -> refund_pending -> trigger naqshi bilan bir xil):
 *   - SHIPMENT `in_transit|disputed` -> `lost`, `paymentStatus`
 *     `escrow_funded|escrow_frozen` -> `loss_pending`; NAQD (S5, ega 2026-11-14): `cash_on_delivery` ->
 *     `loss_pending` faqat `deliveryPayment.status == pending` (xaridor naqd to'lamagan), aks holda
 *     `cash_already_recorded`;
 *   - yo'qolgan LEG (`currentLegId`, posilka qo'lidagi ijrochi) `in_progress` -> `disputed`
 *     (LEG state machine'dagi yagona «muammo» holati; `completed` EMAS — haq to'lanmaydi;
 *     `cancelled` EMAS — ish bekor bo'lmadi, yo'qoldi); keyingi LEG'lar `cancelled`;
 *   - `logistics_incidents/{shipmentId}` (G, kuryer, mijoz, admin, sabab) + `events/declared`
 *     + `logistics_audit` (41-band) — hammasi AYNI tranzaksiyada.
 * PUL bu yerda YO'Q: default codebase `onLogisticsShipmentUpdate` (+ reconcile) `loss_pending`
 * ni ko'rib G ni kuryer hamyonidan mijozga o'tkazadi (`functions/relay_escrow.js`).
 *
 * G = `priceSnapshot.declaredValue` (muhrlangan). Jazo = G (qo'shimcha to'lov EMAS).
 * Idempotent: incident bor bo'lsa hech narsa yozilmaydi, birinchi natija qaytadi.
 * Parallel ikki chaqiruv: tranzaksiya qayta uriniladi va ikkinchisi incident'ni ko'radi.
 */
/**
 * `db.runTransaction` + CHEKLANGAN qayta urinish FAQAT xom (HttpsError bo'lmagan) xatolarda.
 * Biznes rad (`fail(...)` = HttpsError) qayta urinilmaydi. Tranzaksiya funksiyasi idempotent
 * bo'lishi shart (holatni har urinishda qayta o'qiydi).
 */
async function runTxRetryRaw(db, fn, attempts = 3) {
  let last = null;
  for (let i = 1; i <= attempts; i += 1) {
    try {
      return await db.runTransaction(fn);
    } catch (e) {
      if (e && typeof e.code === 'string' && e.httpErrorCode) throw e; // HttpsError - biznes rad
      last = e;
      console.warn(JSON.stringify({
        action: 'runTxRetryRaw', result: 'retry', attempt: i, errorCode: 'TX_RAW_ERROR',
        message: String((e && e.message) || e).slice(0, 120),
      }));
      await new Promise((r) => setTimeout(r, 40 * i + Math.floor(Math.random() * 60)));
    }
  }
  throw last;
}

function makeAdminMarkShipmentLost(deps) {
  const { db, now: nowFn } = deps;

  async function run(data, context, adminId, now) {
    const d = data || {};
    const shipmentId = String(d.shipmentId || '').trim();
    const reason = String(d.reason || '').trim().slice(0, 300);
    const note = String(d.note || '').trim().slice(0, 1000);
    const opId = String(d.opId || '').trim();
    if (!shipmentId) throw fail('invalid-argument', 'shipmentId majburiy');
    if (reason.length < 3) throw fail('invalid-argument', 'Yo\'qolish sababi majburiy (kamida 3 belgi)', 'loss_reason_required');
    if (!/^[A-Za-z0-9_-]{6,64}$/.test(opId)) throw fail('invalid-argument', 'opId (6-64 belgi: harf, raqam, _ -)', 'loss_op_id');

    const shipRef = db.collection(L.SHIPMENTS).doc(shipmentId);
    const incRef = db.collection(L.INCIDENTS).doc(shipmentId);

    // Parallel `confirmDelivery` bilan poygada yutqazgan tomon Firestore'dan XOM xato olardi
    // ("Transaction is invalid or closed", kod 3 - Admin SDK qayta urinishda eski get'larni
    // yopilgan tranzaksiyaga o'tkazadi; courierSubmitPayment'da ham shunday topilgan).
    // Biznes rad (HttpsError) darhol; xom xatoda tranzaksiya qayta ishga tushiriladi - ikkinchi
    // urinish holatni qayta o'qib toza `shipment_not_lossable` beradi (qarang runTxRetryRaw).
    const out = await runTxRetryRaw(db, async (tx) => {
      const [shipSnap, incSnap] = await Promise.all([tx.get(shipRef), tx.get(incRef)]);
      if (!shipSnap.exists) throw fail('not-found', 'Jo\'natma topilmadi');
      const ship = shipSnap.data() || {};
      if (incSnap.exists) {
        const inc = incSnap.data() || {};
        return {
          idempotent: true, status: ship.status, paymentStatus: ship.paymentStatus,
          goodsValue: inc.goodsValue, legId: inc.legId, accountId: (inc.courier || {}).accountId,
        };
      }

      if (![L.SHIPMENT_STATUS.IN_TRANSIT, L.SHIPMENT_STATUS.DISPUTED].includes(ship.status)) {
        throw fail('failed-precondition', 'Faqat yo\'lda yoki nizoli jo\'natma yo\'qolgan deb belgilanadi', 'shipment_not_lossable', { status: ship.status });
      }
      // NAQD yetkazish haqi (ega CONFIRMED 2026-11-14): eskrou yo'q, lekin yo'qolish qoidasi AYNI — mas'ul kuryer
      // tovar qiymatini egaga to'laydi (default `relay_escrow.settleCashLoss`). Faqat xaridor hali naqd TO'LAMAGAN
      // bo'lsa (`deliveryPayment.status == pending`); to'langan/rad qayd etilgan — bu qoida emas (admin qo'lda).
      const cashLoss = ship.paymentStatus === L.PAYMENT_STATUS.CASH_ON_DELIVERY && L.isCashShipment(ship);
      if (!cashLoss && ![L.PAYMENT_STATUS.ESCROW_FUNDED, L.PAYMENT_STATUS.ESCROW_FROZEN].includes(ship.paymentStatus)) {
        throw fail('failed-precondition', 'To\'lov holati yo\'qolishga mos emas', 'payment_not_lossable', { paymentStatus: ship.paymentStatus });
      }
      if (cashLoss && (ship.deliveryPayment || {}).status !== L.CASH_STATUS.PENDING) {
        throw fail('failed-precondition', 'Naqd to\'lov allaqachon qayd etilgan — yo\'qolish qo\'lda hal qilinadi', 'cash_already_recorded', {
          cashStatus: (ship.deliveryPayment || {}).status || null,
        });
      }
      const cur = ship.currentCustodian || {};
      const courierUid = toCanonicalId(cur.id);
      if (cur.kind !== L.CUSTODIAN_KIND.PROVIDER || !courierUid) {
        throw fail('failed-precondition', 'Posilka ijrochi qo\'lida emas — yo\'qolgan deb belgilab bo\'lmaydi', 'custodian_not_provider', { kind: cur.kind || null });
      }
      const goodsValue = L.goodsValueOf(ship);
      if (!goodsValue) {
        throw fail('failed-precondition', 'Posilka qiymati yozilmagan — qo\'lda hal qilinadi', 'declared_value_missing');
      }
      const legIds = Array.isArray(ship.legIds) ? ship.legIds : [];
      const idx = legIds.indexOf(ship.currentLegId);
      if (idx < 0) throw fail('failed-precondition', 'Joriy LEG marshrutda yo\'q', 'leg_superseded', { legId: ship.currentLegId || null });
      const legId = legIds[idx];

      // Barcha o'qishlar — yozuvdan OLDIN.
      const legSnaps = await Promise.all(legIds.slice(idx).map((id) => tx.get(db.collection(DEMANDS).doc(id))));
      const userSnaps = await Promise.all(candidateIdsFor(courierUid).map((id) => tx.get(db.collection('users').doc(id))));

      const lostLeg = legSnaps[0].exists ? (legSnaps[0].data() || {}) : null;
      if (!lostLeg || lostLeg.module !== L.MODULE) throw fail('failed-precondition', 'LEG topilmadi', 'shipment_missing');
      if ((lostLeg.assignment || {}).providerId !== courierUid) {
        throw fail('failed-precondition', 'Custody zanjiri mos emas', 'custody_mismatch');
      }
      if (![sm.STATUS.IN_PROGRESS, sm.STATUS.DISPUTED].includes(lostLeg.status)) {
        throw fail('failed-precondition', 'LEG olish holatida emas', 'leg_not_in_progress', { status: lostLeg.status });
      }
      const accountId = String((userSnaps.find((s) => s.exists && (s.data() || {}).accountId) || { data: () => ({}) }).data().accountId || '');
      if (!accountId) {
        throw fail('failed-precondition', 'Kuryer hisobi (accountId) topilmadi — qarzni yozib bo\'lmaydi', 'courier_account_missing');
      }

      // ── YOZUV ──
      tx.update(shipRef, {
        status: L.assertShipmentTransition(ship.status, L.SHIPMENT_STATUS.LOST, 'adminMarkShipmentLost'),
        paymentStatus: L.assertPaymentTransition(ship.paymentStatus, L.PAYMENT_STATUS.LOSS_PENDING, 'adminMarkShipmentLost'),
        lostAt: now,
        lostLegId: legId,
        lossIncidentId: shipmentId,
        updatedAt: now,
      });
      if (lostLeg.status === sm.STATUS.IN_PROGRESS) {
        sm.assertTransition(lostLeg.status, sm.STATUS.DISPUTED, 'adminMarkShipmentLost');
        tx.update(legSnaps[0].ref, { status: sm.STATUS.DISPUTED, lostAt: now, updatedAt: now });
      }
      const laterLegIds = [];
      for (let i = 1; i < legSnaps.length; i += 1) {
        const s = legSnaps[i];
        if (!s.exists) continue;
        if (sm.canTransition((s.data() || {}).status, sm.STATUS.CANCELLED)) {
          tx.update(s.ref, { status: sm.STATUS.CANCELLED, cancelledBy: 'lost', cancelledAt: now, updatedAt: now });
          laterLegIds.push(s.id);
        }
      }
      tx.set(incRef, {
        type: 'lost',
        status: 'declared',
        shipmentId,
        orderId: ship.orderId || null,
        trackingNumber: ship.trackingNumber || '',
        legId,
        legIndex: idx,
        courier: { uid: courierUid, accountId },
        customer: { uid: ship.ownerId },
        /** G — mijozga qaytariladigan summa; yetkazish haqi QAYTARILMAYDI (ega qarori). */
        goodsValue,
        customerPrice: Number((ship.priceSnapshot || {}).customerPrice) || 0,
        tariffVersion: (ship.priceSnapshot || {}).tariffVersion || null,
        // Naqd: xaridor yetkazish haqini to'lamagan (pending) — u hech narsa to'lamaydi va olmaydi.
        ...(cashLoss ? { deliveryPaymentMethod: L.DELIVERY_PAYMENT_METHOD.CASH, buyerCashPaid: 0 } : {}),
        /** Default codebase to'ldiradi (relay_escrow.js settleLoss): hisoblangunga qadar null. */
        refundedNow: null,
        outstanding: null,
        paidTotal: 0,
        declaredBy: adminId,
        reason,
        note,
        opId,
        declaredAt: now,
        updatedAt: now,
      });
      tx.set(incRef.collection('events').doc('declared'), {
        type: 'declared', amount: goodsValue, by: adminId, reason, at: now,
      });
      tx.set(db.collection(TARIFF_AUDIT).doc(`lost_${shipmentId}`), {
        kind: 'shipment_lost', shipmentId, legId, goodsValue, by: adminId, reason, at: now,
      });
      return {
        idempotent: false, status: L.SHIPMENT_STATUS.LOST, paymentStatus: L.PAYMENT_STATUS.LOSS_PENDING,
        goodsValue, legId, accountId, orderId: ship.orderId || null, closeLegIds: [legId, ...laterLegIds],
      };
    });

    if (!out.idempotent) {
      // Tranzaksiyadan TASHQARIDA: matchlar yopiladi (kuryerda qabul qiluvchi PII qolmasin),
      // ORDER holati qayta hisoblanadi (`lost` -> `problem`). Yiqilsa ham yo'qolish yozilgan.
      try {
        for (const id of out.closeLegIds) await closeOtherMatches(db, id, null, 'cancelled', now);
        await recomputeOrderStatus(db, out.orderId, now);
      } catch (e) {
        console.error(JSON.stringify({
          action: 'adminMarkShipmentLost.after', result: 'error', errorCode: 'LOSS_POST_STEPS_FAILED',
          shipmentId, legId: out.legId, message: e.message,
        }));
      }
    }
    console.log(JSON.stringify({
      action: 'adminMarkShipmentLost', result: out.idempotent ? 'idempotent' : 'ok', shipmentId, legId: out.legId,
      accountId: out.accountId, goodsValue: out.goodsValue,
    }));
    return {
      ok: true, idempotent: out.idempotent, shipmentId, legId: out.legId, status: out.status,
      paymentStatus: out.paymentStatus, goodsValue: out.goodsValue,
    };
  }

  return async function adminMarkShipmentLost(data, context) {
    const now = nowFn ? nowFn() : new Date();
    const adminId = await assertStrictAdmin(db, context);
    try {
      return await run(data, context, adminId, now);
    } catch (e) {
      console.error(JSON.stringify({
        action: 'adminMarkShipmentLost', result: 'denied', shipmentId: String((data || {}).shipmentId || ''),
        errorCode: (e.details && e.details.reason) || e.code || 'UNKNOWN',
      }));
      throw e;
    }
  };
}

// ═══════════════════════════════════════════════════════════════════════
// ADMIN - ishga tushirish bosqichi va sinovchilar (D8, ega qarori 2026-10-16)
// ═══════════════════════════════════════════════════════════════════════

/** Sinovchilar ro'yxati chegarasi (hujjat o'lchami / suiiste'mol himoyasi, biznes qoida emas). */
const STAGE_TESTERS_MAX = 500;
/** Server konfigni shuncha soniya keshlaydi (`core/config.js`) - o'zgarish shu ichida kuchga kiradi. */
const STAGE_EFFECTIVE_WITHIN_SECONDS = 60;

function parseTesterList(raw) {
  if (raw === undefined) return undefined;
  if (!Array.isArray(raw)) throw fail('invalid-argument', 'Sinovchilar ro\'yxati massiv bo\'lishi kerak', 'tester_invalid');
  const out = [];
  for (const item of raw) {
    const s = String(item === null || item === undefined ? '' : item).trim();
    if (!s) continue;
    const id = toCanonicalId(s);
    if (!id) throw fail('invalid-argument', 'Telefon raqami noto\'g\'ri', 'tester_invalid');
    if (!out.includes(id)) out.push(id);
  }
  return out;
}

/**
 * `adminSetLogisticsStage({ stage?, addTesterIds?, removeTesterIds?, testerIds?, reason? })`
 * - `tools/set_logistics_stage.js` ning callable shakli. Faqat admin/superadmin
 * (dispatcher EMAS: bosqich butun xizmatni ochadi/yopadi). `module_config/
 * logistics_all.logistics.{stage,testerIds}` ni YANGILAYDI (boshqa kalitlar
 * tegilmaydi; hujjat yo'q bo'lsa YARATMAYDI - CLI kabi), bitta tranzaksiyada
 * `logistics_audit` (41-band). Telefonlar javobga ham, auditga ham CHIQMAYDI
 * (faqat soni, 40-band). O'zgarish yo'q -> `unchanged: true`, audit yo'q.
 * `testerIds` (to'liq almashtirish) `addTesterIds`/`removeTesterIds` bilan birga berilmaydi.
 */
function makeAdminSetLogisticsStage(deps) {
  const { db, now: nowFn } = deps;
  const ref = db.collection('module_config').doc(`${L.MODULE}_${CONFIG_REGION}`);

  return async function adminSetLogisticsStage(data, context) {
    const now = nowFn ? nowFn() : new Date();
    const adminId = await assertStrictAdmin(db, context);
    const d = data || {};
    const reason = String(d.reason || '').trim().slice(0, 300);
    try {
      let nextStageArg = null;
      if (d.stage !== undefined && d.stage !== null) {
        if (!Object.values(L.STAGE).includes(d.stage)) {
          throw fail('invalid-argument', 'Bosqich noma\'lum', 'stage_invalid', { allowed: Object.values(L.STAGE) });
        }
        nextStageArg = d.stage;
      }
      const add = parseTesterList(d.addTesterIds);
      const remove = parseTesterList(d.removeTesterIds);
      const replace = parseTesterList(d.testerIds);
      if (replace !== undefined && (add !== undefined || remove !== undefined)) {
        throw fail('invalid-argument', 'testerIds va add/remove birga berilmaydi', 'tester_args_conflict');
      }
      if (nextStageArg === null && add === undefined && remove === undefined && replace === undefined) {
        throw fail('invalid-argument', 'O\'zgartirish yo\'q', 'nothing_to_change');
      }

      const out = await db.runTransaction(async (tx) => {
        const snap = await tx.get(ref);
        if (!snap.exists) throw fail('failed-precondition', 'Logistika moduli konfigi yo\'q', 'module_config_missing');
        const cur = (snap.data() || {}).logistics || {};
        const curStage = L.stageOf({ logistics: cur });
        const curList = (Array.isArray(cur.testerIds) ? cur.testerIds : [])
          .map((t) => toCanonicalId(String(t))).filter(Boolean);
        let nextList;
        if (replace !== undefined) {
          nextList = replace;
        } else {
          nextList = curList.filter((t) => !(remove || []).includes(t));
          for (const t of (add || [])) if (!nextList.includes(t)) nextList.push(t);
        }
        if (nextList.length > STAGE_TESTERS_MAX) {
          throw fail('invalid-argument', `Sinovchilar ${STAGE_TESTERS_MAX} tadan oshmasin`, 'testers_limit');
        }
        const nextStage = nextStageArg === null ? curStage : nextStageArg;
        const added = nextList.filter((t) => !curList.includes(t)).length;
        const removed = curList.filter((t) => !nextList.includes(t)).length;
        const sameList = added === 0 && removed === 0;
        if (nextStage === curStage && sameList) {
          return { unchanged: true, stage: curStage, testerCount: curList.length, added: 0, removed: 0 };
        }
        tx.update(ref, {
          'logistics.stage': nextStage,
          'logistics.testerIds': nextList,
          updatedAt: now,
          updatedBy: adminId,
        });
        tx.set(db.collection(TARIFF_AUDIT).doc(), {
          kind: 'stage_update',
          from: { stage: curStage, testerCount: curList.length },
          to: { stage: nextStage, testerCount: nextList.length },
          added,
          removed,
          by: adminId,
          reason,
          at: now,
        });
        return { unchanged: false, stage: nextStage, testerCount: nextList.length, added, removed };
      });
      clearConfigCache();
      console.log(JSON.stringify({
        action: 'adminSetLogisticsStage', result: out.unchanged ? 'unchanged' : 'ok', stage: out.stage,
        testerCount: out.testerCount, added: out.added, removed: out.removed,
      }));
      return { ok: true, ...out, effectiveWithinSeconds: STAGE_EFFECTIVE_WITHIN_SECONDS };
    } catch (e) {
      console.error(JSON.stringify({
        action: 'adminSetLogisticsStage', result: 'denied', errorCode: (e.details && e.details.reason) || e.code || 'UNKNOWN',
      }));
      throw e;
    }
  };
}

module.exports = {
  // Ichki (Ulgurji) shartnoma — S7/S5, 2026-11-14.
  quoteParcelForPoints,
  createShipmentInternal,
  prepareCancelUnpaidShipmentInTx,
  closeShipmentMatches,
  openCashShipment,
  quoteCashRefusalDue,
  recordCashRefusal,
  addShipmentWrites,
  isWholesaleRecord,
  TARIFF_AUDIT,
  MAX_PARCELS,
  STAGE_TESTERS_MAX,
  CONFIG_REGION,
  validatePoint,
  // Ulgurji `wholesale_return.js` import qiladi (dimsOptional bilan) — eksport SHART.
  validateParcel,
  validateParcels,
  validateRecipient,
  buildLegDemand,
  buildRoute,
  activateLeg,
  activateChain,
  rematchLeg,
  applyPayoutOverrides,
  expireChain,
  sweepExpiredChains,
  makeOnLegReopened,
  makeAdminReopenChainLeg,
  makeReleaseLogisticsLeg,
  linkedRecipientIdOf,
  recomputeOrderStatus,
  makeQuoteLogisticsOrder,
  makeGetLogisticsAccess,
  makeCreateLogisticsOrder,
  makeOnShipmentFunded,
  makeLegChainSweeper,
  makeAcceptLeg,
  prepareLegCancelInTx,
  makeScanHandover,
  makeConfirmDelivery,
  makeCancelLogisticsOrder,
  makeGetShipmentSecrets,
  makeGetRecipientLocation,
  makeSetRecipientLocation,
  makeGetShipmentPins,
  makeListIncomingParcels,
  makeGetShipmentTracking,
  makeGetParcelCourierPhone,
  shipmentChainView,
  refreshRouteInMatches,
  registeredUserIdOf,
  routeAudienceLegIds,
  validateRecipientLocation,
  validateSenderLocation,
  SENDER_LOCATION_DOC,
  RECIPIENT_LINK_DOC,
  RECIPIENT_LOCATION_DOC,
  UZ_BBOX,
  makeAdminUpsertLogisticsTariff,
  makeAdminActivateLogisticsTariff,
  makeAdminPlanShipmentRoute,
  makeAdminReactivateLeg,
  makeAdminMarkShipmentLost,
  makeAdminSetLogisticsStage,
};
