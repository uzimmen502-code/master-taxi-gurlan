'use strict';

/**
 * Туман бўйича ЖОНСИЗ харита расмлари (эга 2026-12-06):
 * «Сервер ҳар туман учун кунига бир марта харита расмини тайёрлайди (мавжуд «AVA Static Maps»
 * калити билан), бош экран кешланган расмни кўрсатади».
 *
 * Нега: бош экран расми ҳозир `evStaticMap` орқали ҲАР фойдаланувчи (ва ҳар GPS ўзгариши) учун
 * алоҳида Google Static Maps сўрови — умумий кеш йўқ (cloudfunctions.net CDN эмас). Бу ерда туман
 * учун БИТТА расм кунига кўпи билан бир марта (ўзгармаган бўлса — умуман сўровсиз) тайёрланади.
 *
 * Тузилиш:
 *   - Расм: Storage `district_static_maps/{kind}/{districtId}.png` (детерминистик — қайта ишга тушиш
 *     ўша объект устидан ёзади). Ўқиш — фақат кирган фойдаланувчи (storage.rules) ёки ҳужжатдаги
 *     токенли ҳавола орқали (ҳужжатнинг ўзи ҳам фақат кирганларга, firestore.rules).
 *   - Метаданот: `district_static_maps/{kind}_{districtId}` — imageUrl, itemCount, markerCount,
 *     signature, version, day, updatedAt. Ёзиш ФАҚАТ шу функция (Admin SDK).
 *   - Босқич (42-банд): `server_config/district_static_maps` `{ kinds: { realty: true } }` —
 *     ҳужжат/қиймат йўқ = OFF (бирорта Static Maps сўрови кетмайди). `server_config` rules'да
 *     match йўқ — клиентга ёпиқ (customer_confirm.js нақши).
 *
 * Турлар:
 *   - `realty` — `realty_listings` (status == 'active', муддати ўтмаган), туман = `districtId`
 *     (сервер `propertyGeoStamp` `geo_districts` бўйича текшириб ёзади). Нуқта — ОЧИҚ ҳужжатдаги
 *     силкитилган `areaLat/areaLng` (аниқ координата ишлатилмайди). Пин ранги — кўринадиган даража
 *     (`displayTier`: пуллик муддати ўтган бўлса ОДДИЙ), лента/харита билан бир хил.
 *   - `ev` — ҚЎШИЛМАДИ: `ev_charging_stations` да туман майдони йўқ ва репода нуқта→туман ишончли
 *     механизми йўқ (UNKNOWN; ҳисоботда вариантлар). Туман тахмин қилинмайди (1-банд).
 *
 * Чегаралар: туман сони [MAX_DISTRICTS_PER_RUN], параллел [CONCURRENCY], ўқиладиган эълон
 * [MAX_SCAN_DOCS], вақт [RUN_BUDGET_MS]. Битта туман хатоси қолганини тўхтатмайди. Логда калит ва
 * тўлиқ Google URL йўқ.
 *
 * Static Maps (расмий ҳужжат, 2026-12-06 да ўқилди, саҳифада сана кўрсатилмаган:
 * developers.google.com/maps/documentation/maps-static/start): маркер берилса `center`/`zoom`
 * шарт эмас — «If supplying two or more elements, the Maps Static API will determine a proper
 * center and zoom level». Битта маркерда зум аниқ эмас — шунинг учун битта нуқтада марказ + зум
 * берилади. URL чегараси 16384 белги.
 */

const crypto = require('crypto');
const fnCaps = require('./function_caps'); // maxInstances чегаралари (эга 2026-12-06)
const { UZ_BOUNDS, MAX_STATIC_MAP_MARKERS } = require('./ev_static_map');
const { downloadUrl, pool } = require('./wholesale_import');
const { tashkentDay } = require('./realty_alerts');

const COLLECTION = 'district_static_maps';
const CONFIG_DOC = Object.freeze(['server_config', 'district_static_maps']);
const STORAGE_PREFIX = 'district_static_maps';
/** Ҳужжат шакли / расм услуби версияси — услуб ўзгарса ошир (signature ҳам ўзгаради). */
const DSM_VERSION = 1;
const SCHEDULE = '0 5 * * *';
const TIME_ZONE = 'Asia/Tashkent';
/** Бош экран тасмаси 140 dp баланд — аввалги `evStaticMap` сўрови билан бир хил ўлчам. */
const IMAGE = Object.freeze({ width: 400, height: 140, scale: 2 });
const SINGLE_MARKER_ZOOM = 13;
const MAX_DISTRICTS_PER_RUN = 250;
const CONCURRENCY = 4;
const SCAN_PAGE = 500;
const MAX_SCAN_DOCS = 20000;
/** 540 с timeout ичида захира — янги туман шундан кейин бошланмайди. */
const RUN_BUDGET_MS = 480 * 1000;
const MAX_IMAGE_BYTES = 2 * 1024 * 1024;
const MAPS_TIMEOUT_MS = 15000;
/**
 * Ҳавола (токен) ўзгармайди, мазмун кунига бир марта ўзгариши мумкин — шунинг учун қисқа кеш;
 * илова `signature` ни кеш калитига қўшади (янги расм дарҳол олинади).
 */
const CACHE_CONTROL = 'public, max-age=3600';
const DISTRICT_ID_RE = /^[A-Za-z0-9_-]{1,64}$/;
const MAPS_URL = 'https://maps.googleapis.com/maps/api/staticmap?';

/**
 * Даража ранглари — `lib/features/realty/realty_tabs.dart` `RealtyTabs.colorFor` билан АЙНАН бир хил
 * (паритет тести: test/district_static_maps_pure.test.js).
 */
const REALTY_TIER_COLORS = Object.freeze({ plain: '0x3FAE5A', promo: '0xF28C28', urgent: '0xB3261E' });
/** Чизиш тартиби: юқори даража охирида — бошқа пинлар устида кўринади. */
const REALTY_DRAW_ORDER = Object.freeze(['plain', 'promo', 'urgent']);
const REALTY_RANK = Object.freeze({ urgent: 0, promo: 1, plain: 2 });

/** Ҳозир қўллаб-қувватланадиган турлар (EV — UNKNOWN, юқорига қаранг). */
const KINDS = Object.freeze(['realty']);

// ─── Соф ёрдамчилар ─────────────────────────────────────────────────────────

/** Timestamp | Date | ms | ISO → ms ёки null. */
function toMillis(v) {
  if (v === null || v === undefined) return null;
  if (typeof v === 'number') return Number.isFinite(v) ? v : null;
  if (v instanceof Date) return Number.isFinite(v.getTime()) ? v.getTime() : null;
  if (typeof v.toMillis === 'function') return v.toMillis();
  if (typeof v === 'string' && v) {
    const t = Date.parse(v);
    return Number.isFinite(t) ? t : null;
  }
  return null;
}

/** Харидорга кўринадиган даража (`RealtyListing.displayTier` билан бир хил қоида). */
function realtyDisplayTier(d, nowMs) {
  const tier = String((d && d.tier) || 'plain');
  if (tier !== 'promo' && tier !== 'urgent') return 'plain';
  const until = toMillis(d.tierUntil);
  return until !== null && until > nowMs ? tier : 'plain';
}

/** Ўзбекистон чегарасидаги нуқта (4 касргача) ёки null. Чегарадан ташқариси ТАШЛАНАДИ. */
function pointOf(lat, lng) {
  const a = Number(lat);
  const b = Number(lng);
  if (!Number.isFinite(a) || !Number.isFinite(b)) return null;
  if (a < UZ_BOUNDS.latMin || a > UZ_BOUNDS.latMax) return null;
  if (b < UZ_BOUNDS.lngMin || b > UZ_BOUNDS.lngMax) return null;
  return { lat: Number(a.toFixed(4)), lng: Number(b.toFixed(4)) };
}

function validDistrictId(id) {
  return typeof id === 'string' && DISTRICT_ID_RE.test(id);
}

/** Фаол ва муддати ўтмаган (клиент `_live` / `isExpired` билан бир хил). */
function isRealtyLive(d, nowMs) {
  if (!d || d.status !== 'active') return false;
  const exp = toMillis(d.expiresAt);
  return exp === null || exp > nowMs;
}

/**
 * `realty_listings` ҳужжатлари → туман бўйича нуқталар.
 * [docs] — `{ id, data }`. Туман ID'си йўқ/яроқсиз, нуқтаси яроқсиз ёки фаол бўлмаган ёзув ташланади.
 */
function groupRealtyByDistrict(docs, nowMs) {
  const groups = new Map();
  const skipped = { notLive: 0, noDistrict: 0, badPoint: 0 };
  for (const { id, data } of docs) {
    if (!isRealtyLive(data, nowMs)) { skipped.notLive++; continue; }
    const districtId = typeof data.districtId === 'string' ? data.districtId.trim() : '';
    if (!validDistrictId(districtId)) { skipped.noDistrict++; continue; }
    const p = pointOf(data.areaLat, data.areaLng);
    if (!p) { skipped.badPoint++; continue; }
    if (!groups.has(districtId)) groups.set(districtId, []);
    groups.get(districtId).push({
      id: String(id),
      lat: p.lat,
      lng: p.lng,
      tier: realtyDisplayTier(data, nowMs),
      createdAtMs: toMillis(data.createdAt) || 0,
    });
  }
  return { groups, skipped };
}

/**
 * Чегарада пин танлаш: аввал юқори даража, кейин энг янги; тенг бўлса ID (детерминистик —
 * бир хил маълумот → бир хил расм → бир хил signature).
 */
function selectMarkers(items, cap = MAX_STATIC_MAP_MARKERS) {
  return [...items]
    .sort((a, b) => (REALTY_RANK[a.tier] - REALTY_RANK[b.tier])
      || (b.createdAtMs - a.createdAtMs)
      || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0))
    .slice(0, cap);
}

/** Пин гуруҳлари (ранг бўйича), ичида нуқталар тартибланган. Бўш гуруҳ йўқ. */
function realtyMarkerGroups(selected) {
  const out = [];
  for (const tier of REALTY_DRAW_ORDER) {
    const points = selected
      .filter((m) => m.tier === tier)
      .map((m) => `${m.lat},${m.lng}`)
      .sort();
    if (points.length) out.push({ color: REALTY_TIER_COLORS[tier], points });
  }
  return out;
}

/**
 * Google Static Maps query (КАЛИТСИЗ — уни чақирувчи қўшади). 2+ нуқта — марказ/зум Google'нинг
 * ўзи танлайди; 1 нуқта — шу нуқта + [SINGLE_MARKER_ZOOM].
 */
function buildDistrictMapQuery(groups, image = IMAGE) {
  const all = groups.reduce((n, g) => n + g.points.length, 0);
  const params = [`size=${image.width}x${image.height}`, `scale=${image.scale}`, 'maptype=roadmap'];
  if (all === 1) {
    params.push(`center=${groups.find((g) => g.points.length).points[0]}`, `zoom=${SINGLE_MARKER_ZOOM}`);
  }
  for (const g of groups) {
    params.push('markers=' + encodeURIComponent(`size:small|color:${g.color}|${g.points.join('|')}`));
  }
  return params.join('&');
}

/** Расм мазмуни изи: query + тур + версия. Ўзгармаса — Static Maps сўрови юборилмайди. */
function signatureOf(kind, query) {
  return crypto.createHash('sha256').update(`${DSM_VERSION}|${kind}|${query}`).digest('hex').slice(0, 32);
}

function storagePathFor(kind, districtId) {
  return `${STORAGE_PREFIX}/${kind}/${districtId}.png`;
}

function docIdFor(kind, districtId) {
  return `${kind}_${districtId}`;
}

/** Мавжуд ҳаволадаги `token=` (ҳавола ўзгармасин — устидан ёзишда шу токен қайта қўйилади). */
function tokenFromUrl(url) {
  const m = /[?&]token=([A-Za-z0-9-]{8,64})(?:&|$)/.exec(String(url || ''));
  return m ? m[1] : '';
}

/**
 * Иш режаси: ҳар туман учун вазифа (кўп эълонли туман аввал), чегара [maxDistricts];
 * signature ўзгармаган ва расм бор — `skip`. [clears] — илгари расми бўлган, ҳозир бўш
 * туманлар (фақат сканер тўлиқ бўлса — қисман ўқишда «бўш» деб хулоса қилинмайди).
 */
function planDistricts(kind, groups, existing, { truncated = false, maxDistricts = MAX_DISTRICTS_PER_RUN } = {}) {
  const ordered = [...groups.entries()]
    .sort((a, b) => (b[1].length - a[1].length) || (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : 0));
  const tasks = [];
  for (const [districtId, items] of ordered.slice(0, maxDistricts)) {
    const selected = selectMarkers(items);
    const markerGroups = realtyMarkerGroups(selected);
    const query = buildDistrictMapQuery(markerGroups);
    const signature = signatureOf(kind, query);
    const prev = existing.get(districtId) || null;
    tasks.push({
      kind,
      districtId,
      itemCount: items.length,
      markerCount: selected.length,
      query,
      signature,
      prev,
      skip: !!(prev && prev.signature === signature && prev.imageUrl && prev.version === DSM_VERSION),
    });
  }
  const clears = [];
  if (!truncated) {
    for (const [districtId, prev] of existing.entries()) {
      if (groups.has(districtId)) continue;
      if ((prev.itemCount || 0) > 0 || prev.imageUrl) clears.push({ kind, districtId, prev });
    }
    clears.sort((a, b) => (a.districtId < b.districtId ? -1 : 1));
  }
  return { tasks, clears, cappedOut: Math.max(0, ordered.length - maxDistricts) };
}

/** `server_config/district_static_maps` → ёқилган турлар. Нотўғри/йўқ қиймат → OFF (fail closed). */
function enabledKinds(cfg) {
  const kinds = cfg && typeof cfg.kinds === 'object' && cfg.kinds ? cfg.kinds : {};
  return KINDS.filter((k) => kinds[k] === true);
}

// ─── Ташқи хизматлар (тестда алмаштирилади) ─────────────────────────────────

class MapsError extends Error {
  constructor(code) {
    super(code);
    this.code = code;
  }
}

/** Google Static Maps → PNG Buffer. URL ва калит логга чиқмайди. */
function realFetchStaticMap(axios, getKey) {
  return async (query) => {
    const key = getKey();
    if (!key) throw new MapsError('MAPS_KEY_MISSING');
    let resp;
    try {
      resp = await axios.get(`${MAPS_URL}${query}&key=${key}`, {
        responseType: 'arraybuffer',
        timeout: MAPS_TIMEOUT_MS,
        maxContentLength: MAX_IMAGE_BYTES,
        validateStatus: () => true,
      });
    } catch (e) {
      throw new MapsError('MAPS_NETWORK');
    }
    if (resp.status !== 200) throw new MapsError(`MAPS_HTTP_${resp.status}`);
    const type = String((resp.headers || {})['content-type'] || '');
    if (!type.startsWith('image/')) throw new MapsError('MAPS_NOT_IMAGE');
    const buf = Buffer.from(resp.data || '');
    if (!buf.length) throw new MapsError('MAPS_EMPTY');
    if (buf.length > MAX_IMAGE_BYTES) throw new MapsError('MAPS_TOO_LARGE');
    return buf;
  };
}

/** Ҳақиқий Storage (стандарт bucket — wholesale_import / splash_ads билан бир хил). */
function realFileStore(admin) {
  const bucket = () => admin.storage().bucket();
  return {
    bucketName: () => bucket().name,
    async savePng(path, buf, token) {
      await bucket().file(path).save(buf, {
        resumable: false,
        contentType: 'image/png',
        metadata: { cacheControl: CACHE_CONTROL, metadata: { firebaseStorageDownloadTokens: token } },
      });
    },
    async deletePath(path) {
      await bucket().file(path).delete({ ignoreNotFound: true });
    },
  };
}

// ─── Ижрочи ─────────────────────────────────────────────────────────────────

/**
 * Бир марталик ишга тушиш. Барча ташқи боғлиқликлар инъекция қилинади (тест эмулятор + сохта
 * Storage/Static Maps билан ишлатади).
 */
function createRunner({ db, admin, fileStore, fetchStaticMap, now = () => Date.now(), log = defaultLog,
  newToken = () => crypto.randomUUID(), maxDistricts = MAX_DISTRICTS_PER_RUN, budgetMs = RUN_BUDGET_MS }) {
  const FieldValue = admin.firestore.FieldValue;
  const FieldPath = admin.firestore.FieldPath;

  async function scanRealty(nowMs) {
    const docs = [];
    let last = null;
    let truncated = false;
    for (;;) {
      let q = db.collection('realty_listings')
        .where('status', '==', 'active')
        .orderBy(FieldPath.documentId())
        .select('status', 'districtId', 'areaLat', 'areaLng', 'tier', 'tierUntil', 'expiresAt', 'createdAt')
        .limit(SCAN_PAGE);
      if (last) q = q.startAfter(last);
      const snap = await q.get();
      for (const d of snap.docs) docs.push({ id: d.id, data: d.data() || {} });
      if (snap.size < SCAN_PAGE) break;
      last = snap.docs[snap.docs.length - 1];
      if (docs.length >= MAX_SCAN_DOCS) { truncated = true; break; }
    }
    return { ...groupRealtyByDistrict(docs, nowMs), scanned: docs.length, truncated };
  }

  async function loadExisting(kind) {
    const snap = await db.collection(COLLECTION).where('kind', '==', kind).get();
    const out = new Map();
    for (const d of snap.docs) {
      const data = d.data() || {};
      if (validDistrictId(data.districtId) && d.id === docIdFor(kind, data.districtId)) out.set(data.districtId, data);
    }
    return out;
  }

  async function processTask(task, day) {
    const started = now();
    if (task.skip) return { result: 'unchanged' };
    const path = storagePathFor(task.kind, task.districtId);
    try {
      const buf = await fetchStaticMap(task.query);
      const token = tokenFromUrl(task.prev && task.prev.imageUrl) || newToken();
      await fileStore.savePng(path, buf, token);
      const imageUrl = downloadUrl(fileStore.bucketName(), path, token);
      await db.collection(COLLECTION).doc(docIdFor(task.kind, task.districtId)).set({
        kind: task.kind,
        districtId: task.districtId,
        imageUrl,
        storagePath: path,
        itemCount: task.itemCount,
        markerCount: task.markerCount,
        signature: task.signature,
        width: IMAGE.width,
        height: IMAGE.height,
        scale: IMAGE.scale,
        version: DSM_VERSION,
        day,
        updatedAt: FieldValue.serverTimestamp(),
      });
      log({ action: 'district_map', kind: task.kind, districtId: task.districtId, result: 'written',
        markerCount: task.markerCount, bytes: buf.length, durationMs: now() - started });
      return { result: 'written' };
    } catch (e) {
      const errorCode = (e && e.code && String(e.code).startsWith('MAPS_')) ? e.code : 'DISTRICT_MAP_FAILED';
      log({ action: 'district_map', kind: task.kind, districtId: task.districtId, result: 'error', errorCode,
        msg: errorCode === 'DISTRICT_MAP_FAILED' ? String((e && e.message) || e).slice(0, 200) : undefined,
        durationMs: now() - started });
      return { result: 'error', errorCode };
    }
  }

  async function clearDistrict(c, day) {
    try {
      await fileStore.deletePath(storagePathFor(c.kind, c.districtId));
      await db.collection(COLLECTION).doc(docIdFor(c.kind, c.districtId)).set({
        kind: c.kind,
        districtId: c.districtId,
        imageUrl: '',
        storagePath: '',
        itemCount: 0,
        markerCount: 0,
        signature: '',
        width: IMAGE.width,
        height: IMAGE.height,
        scale: IMAGE.scale,
        version: DSM_VERSION,
        day,
        updatedAt: FieldValue.serverTimestamp(),
      });
      return 'cleared';
    } catch (e) {
      log({ action: 'district_map_clear', kind: c.kind, districtId: c.districtId, result: 'error',
        errorCode: 'DISTRICT_MAP_CLEAR_FAILED', msg: String((e && e.message) || e).slice(0, 200) });
      return 'error';
    }
  }

  async function runKind(kind, startedAt) {
    const nowMs = now();
    const day = tashkentDay(nowMs);
    const { groups, skipped, scanned, truncated } = await scanRealty(nowMs);
    const existing = await loadExisting(kind);
    const { tasks, clears, cappedOut } = planDistricts(kind, groups, existing, { truncated, maxDistricts });
    const counts = { written: 0, unchanged: 0, error: 0, notStarted: 0, cleared: 0, clearErrors: 0 };
    let keyMissing = false;
    await pool(tasks, CONCURRENCY, async (task) => {
      if (keyMissing || now() - startedAt > budgetMs) { counts.notStarted++; return; }
      const r = await processTask(task, day);
      counts[r.result]++;
      if (r.errorCode === 'MAPS_KEY_MISSING') keyMissing = true;
    });
    if (!keyMissing) {
      for (const c of clears) {
        if (now() - startedAt > budgetMs) break;
        const r = await clearDistrict(c, day);
        if (r === 'cleared') counts.cleared++; else counts.clearErrors++;
      }
    }
    const summary = { action: 'district_maps_run', kind, result: counts.error || counts.clearErrors ? 'partial' : 'ok',
      scanned, truncated, districts: groups.size, cappedOut, skipped, ...counts, durationMs: now() - startedAt };
    log(summary);
    return summary;
  }

  async function run() {
    const startedAt = now();
    const cfgSnap = await db.collection(CONFIG_DOC[0]).doc(CONFIG_DOC[1]).get();
    const kinds = enabledKinds(cfgSnap.exists ? cfgSnap.data() : null);
    if (!kinds.length) {
      log({ action: 'district_maps_run', result: 'disabled' });
      return { disabled: true, kinds: [] };
    }
    const out = { disabled: false, kinds: [] };
    for (const kind of kinds) {
      try {
        out.kinds.push(await runKind(kind, startedAt));
      } catch (e) {
        log({ action: 'district_maps_run', kind, result: 'error', errorCode: 'DISTRICT_MAPS_RUN_FAILED',
          msg: String((e && e.message) || e).slice(0, 200), durationMs: now() - startedAt });
        out.kinds.push({ kind, result: 'error' });
      }
    }
    return out;
  }

  return { run, scanRealty, loadExisting };
}

function defaultLog(o) {
  console.log(JSON.stringify({ module: 'district_static_maps', ...o }));
}

/**
 * index.js: `attachDistrictStaticMaps(exports, { functions, db, admin, axios })`.
 * Ўз builder'и: `functions.runWith(...)` ҳар чақирувда ЯНГИ FunctionBuilder (firebase-functions v1);
 * minInstances ЙЎҚ — умумий builder мероси бўлмасин (4e17bb06, f4b92f1f сабоқлари).
 */
function attachDistrictStaticMaps(exportsObj, { functions, db, admin, axios }) {
  exportsObj.districtStaticMapsDaily = functions
    .runWith(fnCaps.scheduler({ timeoutSeconds: 540, memory: '256MB', secrets: ['MAPS_STATIC_KEY'] }))
    .pubsub.schedule(SCHEDULE)
    .timeZone(TIME_ZONE)
    .onRun(() => createRunner({
      db,
      admin,
      fileStore: realFileStore(admin),
      fetchStaticMap: realFetchStaticMap(axios, () => process.env.MAPS_STATIC_KEY),
    }).run().then(() => null));
}

module.exports = {
  attachDistrictStaticMaps,
  createRunner,
  realFetchStaticMap,
  // Тест учун соф функциялар ва доимийлар.
  toMillis,
  realtyDisplayTier,
  pointOf,
  validDistrictId,
  isRealtyLive,
  groupRealtyByDistrict,
  selectMarkers,
  realtyMarkerGroups,
  buildDistrictMapQuery,
  signatureOf,
  storagePathFor,
  docIdFor,
  tokenFromUrl,
  planDistricts,
  enabledKinds,
  MapsError,
  COLLECTION,
  CONFIG_DOC,
  STORAGE_PREFIX,
  DSM_VERSION,
  SCHEDULE,
  TIME_ZONE,
  IMAGE,
  SINGLE_MARKER_ZOOM,
  MAX_DISTRICTS_PER_RUN,
  CONCURRENCY,
  MAX_SCAN_DOCS,
  CACHE_CONTROL,
  REALTY_TIER_COLORS,
  KINDS,
};
