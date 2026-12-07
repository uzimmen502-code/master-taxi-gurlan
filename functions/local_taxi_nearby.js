/**
 * Mahalliy taksi — yo'lovchi xaritasidagi «яқин атрофдаги ҳайдовчилар» (ega qarori 2026-12-07,
 * «ёқ албатта»).
 *
 * Muammo: 2026-10-06 dan `drivers` ro'yxati qoidada faqat adminga ochiq (`firestore.rules`
 * `match /drivers` → `allow list: if isAdmin()`), chunki hujjatda telefon, ism va jonli GPS bor.
 * Klientning `DriverRepository.getAvailable()` so'rovi rad etilib, qidiruv xaritasi bo'sh qolgan.
 * Kolleksiyani klientga QAYTA OCHMAYMIZ (CLAUDE.md 40-band) — o'rniga shu callable.
 *
 * Ma'lumot manbai (CONFIRMED, repo): `drivers/{phone}` — `isOnline`, `isBusy`, `taxiType`
 * ('local' | 'alone' | 'both', lib/repositories/driver_repository.dart `getAvailable`), `lat`, `lng`,
 * `updatedAt` (haydovchi ilovasi har ~20 s yozadi: lib/services/background_gps_service.dart;
 * `cleanupStaleDrivers` 2 daqiqa yangilanmaganni offline qiladi). Hujjatda yo'nalish (heading) va
 * mashina klassi maydoni YO'Q — shuning uchun javobda ham yo'q.
 *
 * Maxfiylik:
 *   • so'rov `select()` bilan faqat 6 ta maydonni o'qiydi — telefon/ism/raqam serverga ham yuklanmaydi;
 *   • javobda haydovchi id/telefoni/ismi YO'Q: har so'rovda yangi tasodifiy marker id;
 *   • koordinata ~150 m katakka yaxlitlanadi + ±50 m tasodifiy siljish (har o'q bo'yicha ≤ 125 m xato);
 *   • ko'pi bilan 20 ta marker, radius ≤ 7 km (klient qidiruv halqasining eng kattasi);
 *   • log'da telefon/koordinata yo'q.
 *
 * Narx (37-band): haydovchilar ro'yxati instans xotirasida 10 s keshlanadi — yo'lovchilar soni
 * qancha bo'lmasin, bitta instans 10 s da ko'pi bilan bir marta «onlayn, bo'sh, mahalliy» haydovchilarni
 * o'qiydi (mavjud indeks isOnline+isBusy+taxiType). Modul darvozasi natijasi foydalanuvchi bo'yicha 60 s
 * keshlanadi. Chastota cheklovi — instans xotirasida (har foydalanuvchiga daqiqasiga RATE_LIMIT).
 */
'use strict';

const crypto = require('crypto');
const moduleGate = require('./module_gate');
const { haversineMeters, validLatLng, LOCAL_TAXI_TYPES } = require('./local_taxi');

const MODULE_ID = 'local_taxi';
// Haydovchi hujjatidagi qiymatlar: trip turlari + 'both' (driver_repository.dart `getAvailable`).
const DRIVER_TAXI_TYPES = Object.freeze([...LOCAL_TAXI_TYPES, 'both']);
const DEFAULT_RADIUS_KM = 3;
const MIN_RADIUS_KM = 0.5;
const MAX_RADIUS_KM = 7;
const MAX_MARKERS = 20;
const STALE_MS = 3 * 60 * 1000;
const GRID_M = 150;
const JITTER_M = 50;
const SCAN_CACHE_MS = 10 * 1000;
const SCAN_LIMIT = 500;
const GATE_CACHE_MS = 60 * 1000;
const RATE_LIMIT = 10;
const RATE_WINDOW_MS = 60 * 1000;
const RATE_MAP_MAX = 20000;
const POLL_AFTER_SEC = 12;
const M_PER_DEG_LAT = 111320;

/** So'rovni tekshiradi. Xato bo'lsa `{error}`; aks holda `{lat, lng, radiusKm}`. */
function parseRequest(data) {
  const d = data && typeof data === 'object' ? data : {};
  if (typeof d.lat !== 'number' || typeof d.lng !== 'number') return { error: 'POSITION_INVALID' };
  const lat = d.lat;
  const lng = d.lng;
  if (!validLatLng(lat, lng)) return { error: 'POSITION_INVALID' };
  let radiusKm = DEFAULT_RADIUS_KM;
  if (d.radiusKm != null) {
    if (typeof d.radiusKm !== 'number' || !Number.isFinite(d.radiusKm) || d.radiusKm <= 0) {
      return { error: 'RADIUS_INVALID' };
    }
    radiusKm = Math.min(MAX_RADIUS_KM, Math.max(MIN_RADIUS_KM, d.radiusKm));
  }
  return { lat, lng, radiusKm };
}

function tsMillis(v) {
  if (v && typeof v.toMillis === 'function') return v.toMillis();
  if (v instanceof Date) return v.getTime();
  return 0;
}

/** Firestore hujjati → soddalashtirilgan yozuv (faqat kerakli maydonlar). */
function driverRow(data) {
  const d = data || {};
  return {
    lat: typeof d.lat === 'number' ? d.lat : NaN,
    lng: typeof d.lng === 'number' ? d.lng : NaN,
    updatedAtMs: tsMillis(d.updatedAt),
    isOnline: d.isOnline === true,
    isBusy: d.isBusy === true,
    taxiType: String(d.taxiType || ''),
  };
}

/**
 * Sof: onlayn, bo'sh, mahalliy, yangi (≤ STALE_MS) va radius ichidagi (chegara kiradi) haydovchilar,
 * yaqinidan uzog'iga, ko'pi bilan MAX_MARKERS ta. Qaytadi: [{lat, lng, distanceM}] (ANIQ joy — faqat ichki).
 */
function selectNearby(rows, { lat, lng, radiusKm, nowMs }) {
  const radiusM = radiusKm * 1000;
  const out = [];
  for (const r of rows) {
    if (!r.isOnline || r.isBusy) continue;
    if (!DRIVER_TAXI_TYPES.includes(r.taxiType)) continue;
    if (!validLatLng(r.lat, r.lng)) continue;
    if (!(r.updatedAtMs > 0) || nowMs - r.updatedAtMs > STALE_MS) continue;
    const distanceM = haversineMeters(lat, lng, r.lat, r.lng);
    if (distanceM > radiusM) continue;
    out.push({ lat: r.lat, lng: r.lng, distanceM });
  }
  out.sort((a, b) => a.distanceM - b.distanceM);
  return out.slice(0, MAX_MARKERS);
}

/**
 * Sof: koordinatani GRID_M katakka yaxlitlaydi va ±JITTER_M tasodifiy siljitadi.
 * `rand` — [0, 1) qaytaruvchi funksiya. Har o'q bo'yicha xato ≤ GRID_M / 2 + JITTER_M.
 */
function coarsen(lat, lng, rand) {
  const cos = Math.max(0.01, Math.abs(Math.cos(lat * Math.PI / 180)));
  const mPerDegLng = M_PER_DEG_LAT * cos;
  const stepLat = GRID_M / M_PER_DEG_LAT;
  const stepLng = GRID_M / mPerDegLng;
  const snappedLat = Math.round(lat / stepLat) * stepLat;
  const snappedLng = Math.round(lng / stepLng) * stepLng;
  const jLat = ((rand() * 2) - 1) * JITTER_M / M_PER_DEG_LAT;
  const jLng = ((rand() * 2) - 1) * JITTER_M / mPerDegLng;
  const round5 = (v) => Math.round(v * 1e5) / 1e5;
  return {
    lat: round5(Math.max(-90, Math.min(90, snappedLat + jLat))),
    lng: round5(Math.max(-180, Math.min(180, snappedLng + jLng))),
  };
}

/** Sof: ichki ro'yxat → javob markerlari (shaffof bo'lmagan id + qo'pol joy). */
function buildMarkers(selected, rand, newId) {
  return selected.map((s) => ({ id: newId(), ...coarsen(s.lat, s.lng, rand) }));
}

/** Instans xotirasidagi sirpanuvchi oyna. `hit(key, nowMs)` → true (ruxsat) | false (chegaradan oshdi). */
function createRateLimiter({ limit = RATE_LIMIT, windowMs = RATE_WINDOW_MS, maxKeys = RATE_MAP_MAX } = {}) {
  const map = new Map();
  return {
    hit(key, nowMs) {
      const list = (map.get(key) || []).filter((t) => nowMs - t < windowMs);
      if (list.length >= limit) {
        map.set(key, list);
        return false;
      }
      list.push(nowMs);
      if (!map.has(key) && map.size >= maxKeys) map.clear(); // xotira chegarasi
      map.set(key, list);
      return true;
    },
    reset() { map.clear(); },
  };
}

function cryptoRand() {
  return crypto.randomBytes(6).readUIntBE(0, 6) / 0x1000000000000;
}

function attachLocalTaxiNearby(exportsObj, deps) {
  const {
    functions, db, callerPhone, canonicalUid,
    now: nowFn, rand: randFn, newId: newIdFn, gate: gateFn,
  } = deps;
  const now = nowFn || (() => Date.now());
  const rand = randFn || cryptoRand;
  const newId = newIdFn || (() => crypto.randomBytes(8).toString('hex'));
  const gate = gateFn || ((uid, activeDistrictId) =>
    moduleGate.moduleOpenFor(db, MODULE_ID, uid, { activeDistrictId }));
  const HttpsError = functions.https.HttpsError;
  const fail = (status, code, extra = {}) => new HttpsError(status, code, { code, ...extra });
  const limiter = createRateLimiter();

  let scanCache = null; // { rows, atMs, truncated }
  let scanInFlight = null;
  const gateCache = new Map(); // `${uid}|${district}` → { open, atMs }

  function log(fields) {
    console.log(JSON.stringify({ module: 'local_taxi', action: 'nearby_drivers', ...fields }));
  }

  async function scanDrivers(nowMs) {
    if (scanCache && nowMs - scanCache.atMs < SCAN_CACHE_MS) return { ...scanCache, cacheHit: true };
    if (!scanInFlight) {
      scanInFlight = (async () => {
        const snap = await db.collection('drivers')
            .where('isOnline', '==', true)
            .where('isBusy', '==', false)
            .where('taxiType', 'in', DRIVER_TAXI_TYPES)
            .select('lat', 'lng', 'updatedAt', 'isOnline', 'isBusy', 'taxiType')
            .limit(SCAN_LIMIT)
            .get();
        scanCache = {
          rows: snap.docs.map((doc) => driverRow(doc.data())),
          atMs: now(),
          truncated: snap.size >= SCAN_LIMIT,
        };
        return scanCache;
      })().finally(() => { scanInFlight = null; });
    }
    const res = await scanInFlight;
    return { ...res, cacheHit: false };
  }

  async function moduleOpen(uid, activeDistrictId, nowMs) {
    const key = `${uid}|${activeDistrictId}`;
    const hit = gateCache.get(key);
    if (hit && nowMs - hit.atMs < GATE_CACHE_MS) return hit.open;
    const r = await gate(uid, activeDistrictId);
    if (gateCache.size >= RATE_MAP_MAX) gateCache.clear();
    gateCache.set(key, { open: r.open === true, atMs: nowMs });
    return r.open === true;
  }

  /**
   * Kiruvchi: { lat, lng, radiusKm?, geoDistrictId? }.
   * Javob: { ok: true, markers: [{ id, lat, lng }], radiusKm, pollAfterSec }.
   * Xato kodlari: AUTH_REQUIRED, PHONE_TOKEN_REQUIRED, POSITION_INVALID, RADIUS_INVALID, RATE_LIMITED,
   * MODULE_CLOSED, NEARBY_FAILED.
   */
  exportsObj.getNearbyLocalTaxiDrivers = functions.https.onCall(async (data, context) => {
    const t0 = Date.now();
    if (!context || !context.auth) throw fail('unauthenticated', 'AUTH_REQUIRED');
    const uid = canonicalUid(callerPhone(context));
    if (!uid || uid.length < 12) throw fail('unauthenticated', 'PHONE_TOKEN_REQUIRED');

    const req = parseRequest(data);
    if (req.error) {
      log({ result: 'rejected', errorCode: req.error });
      throw fail('invalid-argument', req.error);
    }
    const nowMs = now();
    if (!limiter.hit(uid, nowMs)) {
      log({ result: 'rejected', errorCode: 'RATE_LIMITED' });
      throw fail('resource-exhausted', 'RATE_LIMITED');
    }
    const district = moduleGate.activeDistrictFrom(data && data.geoDistrictId);
    if (!(await moduleOpen(uid, district, nowMs))) {
      log({ result: 'rejected', errorCode: moduleGate.MODULE_CLOSED });
      throw fail('failed-precondition', moduleGate.MODULE_CLOSED);
    }

    let scan;
    try {
      scan = await scanDrivers(nowMs);
    } catch (e) {
      console.error(JSON.stringify({
        module: 'local_taxi', action: 'nearby_drivers', result: 'error', errorCode: 'NEARBY_FAILED',
        error: String((e && e.message) || e).slice(0, 200),
      }));
      throw fail('unavailable', 'NEARBY_FAILED');
    }
    const selected = selectNearby(scan.rows, { lat: req.lat, lng: req.lng, radiusKm: req.radiusKm, nowMs });
    const markers = buildMarkers(selected, rand, newId);
    log({
      result: 'ok', count: markers.length, scanned: scan.rows.length, cacheHit: scan.cacheHit,
      ...(scan.truncated ? { warning: 'DRIVER_SCAN_TRUNCATED' } : {}),
      radiusKm: req.radiusKm, durationMs: Date.now() - t0,
    });
    return { ok: true, markers, radiusKm: req.radiusKm, pollAfterSec: POLL_AFTER_SEC };
  });
}

module.exports = {
  attachLocalTaxiNearby,
  parseRequest,
  driverRow,
  selectNearby,
  coarsen,
  buildMarkers,
  createRateLimiter,
  DRIVER_TAXI_TYPES,
  DEFAULT_RADIUS_KM,
  MIN_RADIUS_KM,
  MAX_RADIUS_KM,
  MAX_MARKERS,
  STALE_MS,
  GRID_M,
  JITTER_M,
  SCAN_CACHE_MS,
  GATE_CACHE_MS,
  RATE_LIMIT,
  RATE_WINDOW_MS,
  POLL_AFTER_SEC,
};
