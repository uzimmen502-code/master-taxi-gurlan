'use strict';
const fnCaps = require('./function_caps'); // maxInstances чегаралари (эга 2026-12-06)

/**
 * Туман ичида юк (`yuk_local_drivers`) — Cloud Functions қисми.
 *
 * Эълон клиентдан тўғридан-тўғри ёзилади (эски APK'лар ҳам), шунинг учун
 * бизнес қоидалари СЕРВЕРДА шу ерда мажбурий қилинади (аудит 2026-10-31,
 * эга қарорлари):
 *
 * - `onYukLocalDriverWrite` (триггер): янги эълон муддати — эганинг биринчи
 *   эълони 60 кун, кейингилари 30 кун (сервер вақтидан, клиент ёзгани
 *   устидан); `phone` = эга рақами; йўқ `districtId` → `''` (ҳудудсизлар
 *   аниқ сўров билан келади); ҳисоб `yuk_local_created_log` га (намуналарни
 *   ўчириш учун).
 * - `renewYukLocalListing` (callable): «Узайтириш» — бугундан +30 кун;
 *   муддат тугашига ≤3 кун қолганда ёки ўтгандан кейин (30 кун ичида).
 * - `yukLocalDailyMaintenance` (ҳар куни 10:00 Тошкент): муддат тугашига 3, 2,
 *   1 кун қолганда эгасига кунига бир марта пуш; муддати 30 кундан олдин
 *   ўтганларни ўчиради.
 * - Намуналар (`isDemo`): шу триггер ишга тушгандан кейин берилган 10 та
 *   ҳақиқий эълон тўпланганда барчаси автоматик ўчирилади.
 * - `refreshYukDemoPresence`: намуналар муддатини фақат керак бўлганда
 *   чўзади ва `updatedAt`ни ЁЗМАЙДИ (аввал ҳар 10 дақиқада барча тингловчиларга
 *   ўзгариш юборарди ва намуналарни рўйхат тепасига чиқарарди).
 * - `publishYukLocalCargo` (callable, 2026-12-20): «Юким бор» эълони `yuk_local_cargo` га —
 *   текширув, 10 та фаол чеклови, идемпотент `listingId`, муддат 5 сутка; кунлик job ўчиради.
 * - `listYukLocalPublic` (callable, 2026-12-20): меҳмон учун машиналар рўйхати ПИИсиз.
 *
 * Deploy бирлиги ўзгармаган — index.js require қилади.
 */
const BATCH_LIMIT = 450;
const DAY_MS = 24 * 60 * 60 * 1000;
const DEMO_TTL_MS = 180 * DAY_MS;
/** Намуна муддати шундан кам қолганда чўзилади (кунлик job). */
const DEMO_REFRESH_BEFORE_MS = 30 * DAY_MS;

// Эга қарорлари, 2026-10-31 (CLAUDE.md 46-банд — docs/yuk_local_audit_fix_2026-10-31_uz.md).
const FIRST_LISTING_TTL_MS = 60 * DAY_MS;
// Эга, 2026-10-31 (кейинроқ): кейинги эълонлар 10 → 30 кун.
const NEXT_LISTING_TTL_MS = 30 * DAY_MS;
const RENEW_TTL_MS = 30 * DAY_MS;
const RENEW_WINDOW_MS = 3 * DAY_MS;
const EXPIRED_DELETE_AFTER_MS = 30 * DAY_MS;
const REMIND_DAYS = [3, 2, 1];
const DEMO_DELETE_AFTER_REAL = 10;
// Эга, 2026-10-31: бир рақамга 10 тагача ФАОЛ эълон (муддати ўтмаган, намуна эмас).
const MAX_ACTIVE_LISTINGS = 10;

const COL = 'yuk_local_drivers';
/** Эски клиент белгиси (`everPublished`) — фақат тарихни аниқлаш учун ўқилади. */
const OWNER_META = 'yuk_local_owner_meta';
/** meta шу эълондан камида шунча олдин яратилган бўлса — эга аввал эълон берган. */
const META_SKEW_MS = 2000;
const OWNER_STATE = 'yuk_local_owner_state';
const CREATED_LOG = 'yuk_local_created_log';
const DEMO_STATE_DOC = 'config/yuk_local_demo';

// «Юким бор» (эга 2026-12-20 «Юким бор — қўш»): юк жўнатувчи эълони. Модель — шаҳарлараро
// `yuk_listings` билан бир хил майдонлар (type/from/to/cargo/weight/unit/departDate/phone/expiresAt),
// лекин АЛОҲИДА коллекция: эски APK шаҳарлараро доскаси `yuk_listings`даги ҳар бир фаол эълонни
// кўрсатади — туман юки у ерга аралашмасин (CLAUDE.md 26-банд). Яратиш — фақат сервер (callable).
const CARGO_COL = 'yuk_local_cargo';
// Шаҳарлараро юк эълони каби (илова `YukListing.ttl` = 5 сутка, `maxDepartDays` = 4).
const CARGO_TTL_MS = 5 * DAY_MS;
const CARGO_MAX_DEPART_DAYS = 4;
const CARGO_TEXT_MAX = 120;
const CARGO_NAME_MAX = 60;
const CARGO_WEIGHT_MAX_KG = 100000;
const TASHKENT_OFFSET_MS = 5 * 60 * 60 * 1000;

// Меҳмон рўйхати (эга 2026-12-20 «розиман»): рўйхатни кўради, рақам — рўйхатдан ўтгач (40-банд).
const PUBLIC_MAX_DISTRICTS = 30;
const PUBLIC_LIMIT = 200;
const PUBLIC_CACHE_MS = 60 * 1000;
const PUBLIC_CACHE_MAX_KEYS = 300;

function digits(v) {
  return String(v || '').replace(/[^\d]/g, '');
}

function canonicalId(v) {
  const d = digits(v);
  return d.length === 9 ? `998${d}` : d;
}

function ms(ts) {
  if (!ts) return 0;
  if (typeof ts.toMillis === 'function') return ts.toMillis();
  if (ts._seconds != null) return Number(ts._seconds) * 1000;
  return 0;
}

/** Муддат тугашига қолган кунлар (юқорига яхлитланган): 2.1 кун → 3. */
function daysLeft(expiresMs, nowMs) {
  return Math.ceil((expiresMs - nowMs) / DAY_MS);
}

/** Фаол эълон: намуна эмас, муддати йўқ (эски) ёки ҳали ўтмаган. */
function isActiveListing(v, nowMs) {
  if (!v || v.isDemo === true) return false;
  const e = ms(v.expiresAt);
  return !e || e > nowMs;
}

function log(fields) {
  console.log(JSON.stringify({ module: 'yuk_local', ...fields }));
}

/** Фаол юк эълони: намуна эмас, `active`, муддати ўтмаган. */
function isActiveCargo(v, nowMs) {
  if (!v || v.isDemo === true || v.status !== 'active') return false;
  return ms(v.expiresAt) > nowMs;
}

/** Тошкент вақти бўйича кун калити `YYYY-MM-DD` (+[addDays]). */
function tashkentDayKey(nowMs, addDays = 0) {
  return new Date(nowMs + TASHKENT_OFFSET_MS + addDays * DAY_MS).toISOString().slice(0, 10);
}

function cleanText(v, max) {
  const s = typeof v === 'string' ? v.replace(/\s+/g, ' ').trim() : '';
  return s.length > max ? null : s;
}

function coord(v, lo, hi) {
  return typeof v === 'number' && Number.isFinite(v) && v >= lo && v <= hi && Math.abs(v) > 0.000001 ? v : null;
}

/**
 * «Юким бор» киритмасини текшириш (клиентга ишонилмайди, 18-банд). Қайтаради:
 * `{ ok: true, value }` ёки `{ ok: false, code }`.
 */
function validateCargoInput(input, nowMs) {
  const bad = (field) => ({ ok: false, code: 'YUK_CARGO_BAD_INPUT', field });
  const d = input && typeof input === 'object' ? input : {};
  const listingId = typeof d.listingId === 'string' ? d.listingId.trim() : '';
  if (!/^[A-Za-z0-9_-]{10,40}$/.test(listingId)) return bad('listingId');
  const cargo = cleanText(d.cargo, CARGO_TEXT_MAX);
  if (!cargo || cargo.length < 2) return bad('cargo');
  const weight = Number(d.weightKg);
  if (!Number.isInteger(weight) || weight <= 0 || weight > CARGO_WEIGHT_MAX_KG) return bad('weightKg');
  const departDate = typeof d.departDate === 'string' ? d.departDate.trim() : '';
  if (!/^\d{4}-\d{2}-\d{2}$/.test(departDate)
    || departDate < tashkentDayKey(nowMs) || departDate > tashkentDayKey(nowMs, CARGO_MAX_DEPART_DAYS)) {
    return bad('departDate');
  }
  const departTime = typeof d.departTime === 'string' ? d.departTime.trim() : '';
  if (departTime && !/^([01]\d|2[0-3]):[0-5]\d$/.test(departTime)) return bad('departTime');
  const from = d.from && typeof d.from === 'object' ? d.from : {};
  const fromLat = coord(from.lat, -90, 90);
  const fromLng = coord(from.lng, -180, 180);
  const fromLabel = cleanText(from.label, CARGO_TEXT_MAX);
  if (fromLat === null || fromLng === null || fromLabel === null) return bad('from');
  const to = d.to && typeof d.to === 'object' ? d.to : {};
  const toLabel = cleanText(to.label, CARGO_TEXT_MAX);
  if (!toLabel) return bad('to');
  const hasToLat = to.lat !== undefined && to.lat !== null;
  const toLat = hasToLat ? coord(to.lat, -90, 90) : null;
  const toLng = hasToLat ? coord(to.lng, -180, 180) : null;
  if (hasToLat && (toLat === null || toLng === null)) return bad('to');
  const ownerName = cleanText(d.ownerName, CARGO_NAME_MAX);
  const districtId = cleanText(d.districtId, 64);
  const regionId = cleanText(d.regionId, 64);
  if (ownerName === null || districtId === null || regionId === null) return bad('meta');
  return {
    ok: true,
    value: {
      listingId, cargo, weight, departDate, departTime, fromLat, fromLng, fromLabel,
      toLabel, toLat, toLng, ownerName, districtId, regionId,
    },
  };
}

/** Меҳмонга бериладиган қатор: телефон/ownerId/исм/давлат рақами/манзил матни ЙЎҚ, координата ~110 м. */
function publicDriverRow(id, d) {
  const num = (v) => (typeof v === 'number' && Number.isFinite(v) ? v : 0);
  const r3 = (v) => Math.round(num(v) * 1000) / 1000;
  const capacityKg = d.capacityKg !== undefined ? num(d.capacityKg) : num(d.capacityTons) * 1000;
  return {
    id,
    vehicleType: String(d.vehicleType || ''),
    capacityKg,
    bodyLengthM: num(d.bodyLengthM),
    bodyWidthM: num(d.bodyWidthM),
    bodyHeightM: num(d.bodyHeightM),
    acceptRadiusKm: Math.round(num(d.acceptRadiusKm)),
    loadStatus: d.loadStatus === 'busy' ? 'busy' : 'empty',
    lat: r3(d.lat),
    lng: r3(d.lng),
    workStartMinutes: Number.isInteger(d.workStartMinutes) ? d.workStartMinutes : 0,
    workEndMinutes: Number.isInteger(d.workEndMinutes) ? d.workEndMinutes : 24 * 60,
    districtId: String(d.districtId || ''),
    regionId: String(d.regionId || ''),
    updatedAtMs: ms(d.updatedAt) || ms(d.createdAt),
    expiresAtMs: ms(d.expiresAt),
  };
}

function createYukLocal(deps) {
  const { db, admin } = deps;
  const { FieldValue, Timestamp } = admin.firestore;

  /**
   * Триггер танаси (тест учун алоҳида). [before]/[after] — DocumentSnapshot.
   * Ўз ёзувидан қайта ишга тушганда ҳеч нарса ёзмайди (фарқ бўлмаса).
   */
  async function onListingWrite(id, before, after) {
    if (!after || !after.exists) return { action: 'deleted' };
    const d = after.data() || {};
    if (d.isDemo === true) return { action: 'demo' };
    const created = !before || !before.exists;
    const ownerId = canonicalId(d.ownerId);
    const patch = {};

    // Эга рақами — ownerId дан (rules ҳам талаб қилади; эски ҳужжатлар учун).
    if (ownerId.length >= 9) {
      const want = `+${ownerId}`;
      if (digits(d.phone) !== ownerId) patch.phone = want;
    }
    if (typeof d.districtId !== 'string') patch.districtId = '';

    let first = null;
    if (created && ownerId.length >= 9) {
      const limit = await enforceActiveLimit(id, ownerId, d);
      if (limit) return limit;
      const ref = db.collection(COL).doc(id);
      const createdMs = after.createTime && typeof after.createTime.toMillis === 'function'
        ? after.createTime.toMillis()
        : Date.now();
      const result = await db.runTransaction(async (tx) => {
        const stateRef = db.collection(OWNER_STATE).doc(ownerId);
        const logRef = db.collection(CREATED_LOG).doc(id);
        const [state, logged, others, meta] = await Promise.all([
          tx.get(stateRef),
          tx.get(logRef),
          tx.get(db.collection(COL).where('ownerId', '==', ownerId).limit(5)),
          tx.get(db.collection(OWNER_META).doc(ownerId)),
        ]);
        if (logged.exists) {
          // Триггер қайта чақирилди (retry) — аввалги қарор.
          return { first: logged.data().first === true, retried: true };
        }
        // Сервер ҳолати бўлмаса (триггердан олдинги эгалар) — тарихдан: бошқа
        // эълони бор ёки эски `yuk_local_owner_meta` шу эълондан АВВАЛ яратилган
        // (клиент meta'ни эълондан кейин ёзади — шунинг учун updatedAt эмас,
        // ҳужжат яратилган вақт солиштирилади).
        let isFirst = !state.exists;
        if (isFirst) {
          const hasOther = others.docs.some((x) => x.id !== id);
          const metaEarlier = meta.exists && meta.createTime
            && meta.createTime.toMillis() < createdMs - META_SKEW_MS;
          if (hasOther || metaEarlier) isFirst = false;
        }
        tx.set(stateRef, {
          ownerId,
          listingsCreated: FieldValue.increment(1),
          lastCreatedAt: FieldValue.serverTimestamp(),
          ...(isFirst ? { firstListingId: id, firstListingAt: FieldValue.serverTimestamp() } : {}),
        }, { merge: true });
        tx.set(logRef, { ownerId, first: isFirst, createdAt: FieldValue.serverTimestamp() });
        return { first: isFirst, retried: false };
      });
      first = result.first;
      const baseMs = ms(d.createdAt) || Date.now();
      const want = baseMs + (first ? FIRST_LISTING_TTL_MS : NEXT_LISTING_TTL_MS);
      // Клиент ёзган муддат 1 дақиқадан кўп фарқ қилса — сервер қиймати.
      if (Math.abs(ms(d.expiresAt) - want) > 60 * 1000) {
        patch.expiresAt = Timestamp.fromMillis(want);
      }
      if (Object.keys(patch).length) await ref.update(patch);
      log({ action: 'listingCreated', listingId: id, first, retried: result.retried, patched: Object.keys(patch) });
      await maybeDeleteDemos();
      return { action: 'created', first, patch };
    }

    if (Object.keys(patch).length) {
      await db.collection(COL).doc(id).update(patch);
      log({ action: 'listingNormalized', listingId: id, patched: Object.keys(patch) });
    }
    return { action: 'updated', patch };
  }

  /**
   * 10 та фаол эълон чегараси. Эганинг фаол эълонлари яратилган вақт бўйича
   * тартибланади — шу эълон 11-ўринда ёки ундан кейин бўлса ўчирилади.
   * Тартиб детерминистик: икки эълон бир вақтда берилса ҳам иккала триггер
   * бир хил натижага келади (фақат кейингиси ўчади). Қабул қилинса — null.
   */
  async function enforceActiveLimit(id, ownerId, d, nowMs = Date.now()) {
    const snap = await db.collection(COL).where('ownerId', '==', ownerId).get();
    if (!snap.docs.some((x) => x.id === id)) {
      return { action: 'gone' }; // retry: аввал ўчирилган
    }
    const active = snap.docs
      .filter((x) => isActiveListing(x.data(), nowMs))
      .sort((a, b) => (ms(a.createTime) - ms(b.createTime)) || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0));
    const idx = active.findIndex((x) => x.id === id);
    if (idx < MAX_ACTIVE_LISTINGS) return null;
    await db.collection(COL).doc(id).delete();
    const plate = String(d.plateNumber || '').trim();
    try {
      // Ҳужжат ID'си эълонга боғлиқ — retry'да хабар такрорланмайди.
      await db.collection('notifications').doc(`yuk_local_limit_${id}`).create({
        targetPhone: ownerId,
        title: 'Эълон жойланмади',
        body: `«Туман ичида юк» эълонингиз${plate ? ` (${plate})` : ''} жойланмади: бир рақамга ${MAX_ACTIVE_LISTINGS} тагача фаол эълон рухсат этилади. Янгисини бериш учун эскисини ўчиринг ёки муддати тугашини кутинг.`,
        sent: false,
        type: 'yuk_local_limit',
        screen: 'yuk_local',
        createdAt: FieldValue.serverTimestamp(),
      });
    } catch (e) {
      if (e.code !== 6 && !/ALREADY_EXISTS/i.test(String(e.message))) throw e;
    }
    log({ action: 'listingRejected', listingId: id, result: 'rejected', errorCode: 'YUK_ACTIVE_LIMIT', activeCount: active.length });
    return { action: 'rejected_limit', code: 'YUK_ACTIVE_LIMIT', activeCount: active.length };
  }

  /** 10 та ҳақиқий эълондан кейин намуналар ўчирилади (бир марта). */
  async function maybeDeleteDemos() {
    const stateRef = db.doc(DEMO_STATE_DOC);
    const state = await stateRef.get();
    if (state.exists && state.data().deletedAt) return { skipped: 'already' };
    const agg = await db.collection(CREATED_LOG).count().get();
    const realCount = agg.data().count;
    if (realCount < DEMO_DELETE_AFTER_REAL) return { skipped: 'few', realCount };
    const demos = await db.collection(COL).where('isDemo', '==', true).get();
    let batch = db.batch();
    let n = 0;
    for (const doc of demos.docs) {
      batch.delete(doc.ref);
      n += 1;
      if (n % BATCH_LIMIT === 0) {
        await batch.commit();
        batch = db.batch();
      }
    }
    batch.set(stateRef, {
      deletedAt: FieldValue.serverTimestamp(),
      deletedCount: demos.size,
      realListingsAtDelete: realCount,
    }, { merge: true });
    await batch.commit();
    log({ action: 'demosDeleted', count: demos.size, realCount });
    return { deleted: demos.size, realCount };
  }

  /** «Узайтириш». [callerId] — токендаги телефон (digits). */
  async function renew(callerId, listingId, nowMs = Date.now()) {
    const id = String(listingId || '').trim();
    const caller = canonicalId(callerId);
    if (!id || caller.length < 9) {
      return { ok: false, code: caller.length < 9 ? 'YUK_RENEW_UNAUTHENTICATED' : 'YUK_RENEW_BAD_INPUT' };
    }
    const ref = db.collection(COL).doc(id);
    return db.runTransaction(async (tx) => {
      const snap = await tx.get(ref);
      if (!snap.exists) return { ok: false, code: 'YUK_LISTING_NOT_FOUND' };
      const d = snap.data() || {};
      if (d.isDemo === true || canonicalId(d.ownerId) !== caller) {
        return { ok: false, code: 'YUK_RENEW_NOT_OWNER' };
      }
      const exp = ms(d.expiresAt);
      if (exp && exp - nowMs > RENEW_WINDOW_MS) {
        // Аллақачон узайтирилган (қайта босилди) ёки ҳали эрта — ўзгариш йўқ.
        return { ok: false, code: 'YUK_RENEW_TOO_EARLY', expiresAtMs: exp };
      }
      // Муддати ўтганини узайтириш фаоллар сонини оширади — чегара (10).
      if (exp && exp <= nowMs) {
        const mine = await tx.get(db.collection(COL).where('ownerId', '==', canonicalId(d.ownerId)));
        const activeOthers = mine.docs.filter((x) => x.id !== id && isActiveListing(x.data(), nowMs)).length;
        if (activeOthers >= MAX_ACTIVE_LISTINGS) {
          return { ok: false, code: 'YUK_ACTIVE_LIMIT', activeCount: activeOthers };
        }
      }
      const until = nowMs + RENEW_TTL_MS;
      tx.update(ref, {
        expiresAt: Timestamp.fromMillis(until),
        expiryPushDays: FieldValue.delete(),
        renewCount: FieldValue.increment(1),
        renewedAt: FieldValue.serverTimestamp(),
      });
      return { ok: true, expiresAtMs: until };
    });
  }

  /** Кунлик: 3/2/1 кун пуш + 30 кундан олдин ўтганларни ўчириш. */
  async function runDaily(nowMs = Date.now()) {
    const stats = { reminded: 0, deleted: 0, skipped: 0 };
    const soon = await db.collection(COL)
      .where('expiresAt', '>', Timestamp.fromMillis(nowMs))
      .where('expiresAt', '<=', Timestamp.fromMillis(nowMs + RENEW_WINDOW_MS))
      .get();
    let batch = db.batch();
    let writes = 0;
    async function flush(force) {
      if (writes > 0 && (force || writes >= BATCH_LIMIT)) {
        await batch.commit();
        batch = db.batch();
        writes = 0;
      }
    }
    for (const doc of soon.docs) {
      const d = doc.data() || {};
      const owner = canonicalId(d.ownerId);
      const left = daysLeft(ms(d.expiresAt), nowMs);
      const sent = Array.isArray(d.expiryPushDays) ? d.expiryPushDays : [];
      if (d.isDemo === true || owner.length < 9 || !REMIND_DAYS.includes(left) || sent.includes(left)) {
        stats.skipped += 1;
        continue;
      }
      const plate = String(d.plateNumber || '').trim();
      batch.update(doc.ref, { expiryPushDays: FieldValue.arrayUnion(left) });
      batch.set(db.collection('notifications').doc(), {
        targetPhone: owner,
        title: 'Эълон муддати тугамоқда',
        body: `«Туман ичида юк» эълонингиз${plate ? ` (${plate})` : ''} муддати тугашига ${left} кун қолди. Узайтириш учун эълонни очинг.`,
        sent: false,
        type: 'yuk_local_expire_soon',
        screen: 'yuk_local',
        listingId: doc.id,
        daysLeft: left,
        createdAt: FieldValue.serverTimestamp(),
      });
      writes += 2;
      stats.reminded += 1;
      await flush(false);
    }
    await flush(true);

    const old = await db.collection(COL)
      .where('expiresAt', '<', Timestamp.fromMillis(nowMs - EXPIRED_DELETE_AFTER_MS))
      .get();
    for (const doc of old.docs) {
      if ((doc.data() || {}).isDemo === true) continue;
      batch.delete(doc.ref);
      writes += 1;
      stats.deleted += 1;
      await flush(false);
    }
    await flush(true);

    // «Юким бор»: муддати ўтган юк эълонлари (5 сутка) ўчирилади — эгаси ҳам кўрмайди.
    stats.cargoDeleted = 0;
    const oldCargo = await db.collection(CARGO_COL)
      .where('expiresAt', '<', Timestamp.fromMillis(nowMs))
      .get();
    for (const doc of oldCargo.docs) {
      batch.delete(doc.ref);
      writes += 1;
      stats.cargoDeleted += 1;
      await flush(false);
    }
    await flush(true);
    log({ action: 'dailyMaintenance', ...stats });
    return stats;
  }

  /**
   * «Юким бор» эълонини яратиш. [callerId] — токендаги телефон. Идемпотент: ўша
   * `listingId` қайта келса (тармоқ хатосидан кейинги қайта юбориш) — иккинчи эълон
   * йўқ, аввалгиси қайтади. 10 та фаол эълон чегараси эга ҳолати ҳужжати орқали
   * сериялаштирилади (икки параллел сўровдан фақат бири ўтади, 22-банд).
   */
  async function publishCargo(callerId, input, nowMs = Date.now()) {
    const owner = canonicalId(callerId);
    if (owner.length < 9) return { ok: false, code: 'YUK_CARGO_UNAUTHENTICATED' };
    const v = validateCargoInput(input, nowMs);
    if (!v.ok) return v;
    const c = v.value;
    const ref = db.collection(CARGO_COL).doc(c.listingId);
    const stateRef = db.collection(OWNER_STATE).doc(owner);
    return db.runTransaction(async (tx) => {
      const [snap, , mine] = await Promise.all([
        tx.get(ref),
        tx.get(stateRef),
        tx.get(db.collection(CARGO_COL).where('ownerId', '==', owner)),
      ]);
      if (snap.exists) {
        const old = snap.data() || {};
        if (canonicalId(old.ownerId) !== owner) return { ok: false, code: 'YUK_CARGO_NOT_OWNER' };
        return { ok: true, listingId: ref.id, expiresAtMs: ms(old.expiresAt), retried: true };
      }
      const active = mine.docs.filter((x) => isActiveCargo(x.data(), nowMs)).length;
      if (active >= MAX_ACTIVE_LISTINGS) {
        return { ok: false, code: 'YUK_ACTIVE_LIMIT', activeCount: active };
      }
      const expiresAtMs = nowMs + CARGO_TTL_MS;
      tx.set(ref, {
        type: 'cargo',
        scope: 'local',
        ownerId: owner,
        ownerName: c.ownerName,
        phone: `+${owner}`,
        status: 'active',
        cargo: c.cargo,
        unit: 'kg',
        weight: c.weight,
        from: c.fromLabel,
        fromLat: c.fromLat,
        fromLng: c.fromLng,
        to: c.toLabel,
        ...(c.toLat !== null ? { toLat: c.toLat, toLng: c.toLng } : {}),
        departDate: c.departDate,
        ...(c.departTime ? { departTime: c.departTime } : {}),
        districtId: c.districtId,
        regionId: c.regionId,
        createdAt: FieldValue.serverTimestamp(),
        updatedAt: FieldValue.serverTimestamp(),
        expiresAt: Timestamp.fromMillis(expiresAtMs),
      });
      tx.set(stateRef, {
        ownerId: owner,
        cargoCreated: FieldValue.increment(1),
        lastCargoAt: FieldValue.serverTimestamp(),
      }, { merge: true });
      return { ok: true, listingId: ref.id, expiresAtMs, retried: false };
    });
  }

  // Функция нусхаси ичидаги кэш: меҳмонлар бир туманни такрор очса Firestore ўқилмайди (37-банд).
  const publicCache = new Map();

  /**
   * Меҳмон рўйхати: туман(лар) эълонлари + ҳудудсизлари, намунасиз, муддати
   * ўтмаганлари, ПИИсиз ([publicDriverRow]).
   */
  async function listPublic(rawIds, nowMs = Date.now()) {
    const ids = Array.isArray(rawIds)
      ? [...new Set(rawIds.map((x) => (typeof x === 'string' ? x.trim() : '')).filter(Boolean))]
      : [];
    if (!ids.length || ids.length > PUBLIC_MAX_DISTRICTS || ids.some((x) => x.length > 64)) {
      return { ok: false, code: 'YUK_PUBLIC_BAD_INPUT' };
    }
    const key = ids.slice().sort().join('|');
    const hit = publicCache.get(key);
    if (hit && nowMs - hit.at < PUBLIC_CACHE_MS) return { ok: true, rows: hit.rows, cached: true };
    const [byIds, legacy] = await Promise.all([
      db.collection(COL).where('districtId', 'in', ids).limit(PUBLIC_LIMIT).get(),
      db.collection(COL).where('districtId', '==', '').limit(PUBLIC_LIMIT).get(),
    ]);
    const seen = new Map();
    for (const doc of [...byIds.docs, ...legacy.docs]) {
      const d = doc.data() || {};
      if (d.isDemo === true) continue;
      const exp = ms(d.expiresAt);
      if (exp && exp <= nowMs) continue;
      if (coord(d.lat, -90, 90) === null || coord(d.lng, -180, 180) === null) continue;
      seen.set(doc.id, publicDriverRow(doc.id, d));
    }
    const rows = [...seen.values()]
      .sort((a, b) => b.updatedAtMs - a.updatedAtMs)
      .slice(0, PUBLIC_LIMIT);
    publicCache.set(key, { at: nowMs, rows });
    if (publicCache.size > PUBLIC_CACHE_MAX_KEYS) publicCache.delete(publicCache.keys().next().value);
    return { ok: true, rows, cached: false };
  }

  /** Намуналар: муддати 30 кундан кам қолса чўзилади; `updatedAt` ёзилмайди. */
  async function refreshDemos(nowMs = Date.now()) {
    const snap = await db.collection(COL).where('isDemo', '==', true).get();
    let batch = db.batch();
    let writes = 0;
    for (const doc of snap.docs) {
      const d = doc.data() || {};
      const needTtl = ms(d.expiresAt) - nowMs < DEMO_REFRESH_BEFORE_MS;
      const needHours = d.workStartMinutes !== 0 || d.workEndMinutes !== 24 * 60;
      const legacy = d.online !== undefined || d.lastOnlineAt !== undefined;
      if (!needTtl && !needHours && !legacy) continue;
      batch.set(doc.ref, {
        workStartMinutes: 0,
        workEndMinutes: 24 * 60,
        ...(needTtl ? { expiresAt: Timestamp.fromMillis(nowMs + DEMO_TTL_MS) } : {}),
        online: FieldValue.delete(),
        lastOnlineAt: FieldValue.delete(),
      }, { merge: true });
      writes += 1;
      if (writes >= BATCH_LIMIT) {
        await batch.commit();
        batch = db.batch();
        writes = 0;
      }
    }
    if (writes > 0) await batch.commit();
    return { total: snap.size };
  }

  return { onListingWrite, maybeDeleteDemos, renew, runDaily, refreshDemos, publishCargo, listPublic };
}

function tokenPhone(context) {
  return context && context.auth && context.auth.token
    ? digits(context.auth.token.phone_number || '')
    : '';
}

function attachYukLocal(exportsObj, deps) {
  const { functions } = deps;
  const yuk = createYukLocal(deps);

  exportsObj.refreshYukDemoPresence = functions.runWith(fnCaps.scheduler()).pubsub
    .schedule('every 24 hours')
    .timeZone('Asia/Tashkent')
    .onRun(async () => {
      const r = await yuk.refreshDemos();
      log({ action: 'refreshYukDemoPresence', ...r });
      return null;
    });

  if (!functions.firestore || !functions.https) return;

  exportsObj.onYukLocalDriverWrite = functions.runWith(fnCaps.trigger()).firestore
    .document(`${COL}/{id}`)
    .onWrite(async (change, context) => {
      try {
        await yuk.onListingWrite(context.params.id, change.before, change.after);
      } catch (e) {
        log({ action: 'listingWrite', listingId: context.params.id, result: 'error', errorCode: 'YUK_LOCAL_TRIGGER_FAILED', message: e.message || String(e) });
        throw e; // retry ўчиқ бўлса ҳам — лог бор; транзакция idempotent.
      }
    });

  exportsObj.renewYukLocalListing = functions.https.onCall(async (data, context) => {
    const started = Date.now();
    const raw = context && context.auth && context.auth.token
      ? context.auth.token.phone_number || ''
      : '';
    if (!context || !context.auth || digits(raw).length < 9) {
      throw new functions.https.HttpsError('unauthenticated', 'Phone sign-in required',
        { code: 'YUK_RENEW_UNAUTHENTICATED' });
    }
    const listingId = String((data && data.listingId) || '');
    const r = await yuk.renew(digits(raw), listingId);
    log({ action: 'renewYukLocalListing', listingId, result: r.ok ? 'ok' : 'rejected', errorCode: r.code || '', durationMs: Date.now() - started });
    if (r.ok) return { ok: true, expiresAtMs: r.expiresAtMs };
    const status = r.code === 'YUK_LISTING_NOT_FOUND' ? 'not-found'
      : r.code === 'YUK_RENEW_NOT_OWNER' ? 'permission-denied'
        : (r.code === 'YUK_RENEW_TOO_EARLY' || r.code === 'YUK_ACTIVE_LIMIT') ? 'failed-precondition'
          : 'invalid-argument';
    throw new functions.https.HttpsError(status, r.code, { code: r.code, expiresAtMs: r.expiresAtMs || 0 });
  });

  // «Юким бор» — яратиш фақат шу ерда (rules: клиент create/update — йўқ).
  exportsObj.publishYukLocalCargo = functions.https.onCall(async (data, context) => {
    const started = Date.now();
    const caller = tokenPhone(context);
    if (!context || !context.auth || caller.length < 9) {
      throw new functions.https.HttpsError('unauthenticated', 'Phone sign-in required',
        { code: 'YUK_CARGO_UNAUTHENTICATED' });
    }
    const r = await yuk.publishCargo(caller, data);
    log({ action: 'publishYukLocalCargo', listingId: r.listingId || '', result: r.ok ? 'ok' : 'rejected', errorCode: r.code || '', field: r.field || '', retried: r.retried === true, durationMs: Date.now() - started });
    if (r.ok) return { ok: true, listingId: r.listingId, expiresAtMs: r.expiresAtMs };
    const status = r.code === 'YUK_CARGO_NOT_OWNER' ? 'permission-denied'
      : r.code === 'YUK_ACTIVE_LIMIT' ? 'failed-precondition'
        : 'invalid-argument';
    throw new functions.https.HttpsError(status, r.code, { code: r.code, field: r.field || '' });
  });

  // Меҳмон (аноним) рўйхати — телефонсиз қаторлар. Рўйхатдан ўтганлар Firestore'дан тўғри ўқийди.
  exportsObj.listYukLocalPublic = functions.https.onCall(async (data, context) => {
    const started = Date.now();
    if (!context || !context.auth) {
      throw new functions.https.HttpsError('unauthenticated', 'Sign-in required',
        { code: 'YUK_PUBLIC_UNAUTHENTICATED' });
    }
    const r = await yuk.listPublic(data && data.districtIds);
    log({ action: 'listYukLocalPublic', result: r.ok ? 'ok' : 'rejected', errorCode: r.code || '', rows: r.ok ? r.rows.length : 0, cached: r.cached === true, durationMs: Date.now() - started });
    if (!r.ok) throw new functions.https.HttpsError('invalid-argument', r.code, { code: r.code });
    return { rows: r.rows };
  });

  exportsObj.yukLocalDailyMaintenance = functions.runWith(fnCaps.scheduler()).pubsub
    .schedule('every day 10:00')
    .timeZone('Asia/Tashkent')
    .onRun(async () => {
      await yuk.runDaily();
      return null;
    });
}

module.exports = {
  attachYukLocal, createYukLocal, daysLeft, validateCargoInput, publicDriverRow, tashkentDayKey,
};
