/**
 * AVAGram лентаси JSON'ини R2'га ёзиш — I/O қисми (1-тўлқин, эга 2026-12-14).
 *
 * Аввал бу код `index.js` → `buildTvFeedJson` ичида эди ва ҳар 5 дақиқада
 * барча фаол клипларни ўқиб, барча саҳифаларни ёзарди. Энди:
 *   1. арзон имзо: белги ҳужжати + мета (2 read); `tv_clip_stats` — фақат статистика қарорга таъсир қила
 *      оладиган юришда (охирги қуришдан 60 дақ ўтгач) ёки қайта қуришда (A2-03, эга 2026-12-19);
 *   2. ҳеч нарса ўзгармаган бўлса — чиқилади (`skipped_unchanged`, `statsRead` — статистика ўқилдими);
 *   3. қайта қурилса — фақат мазмуни (хеши) ўзгарган саҳифалар ёзилади,
 *      параллел (FEED_PUT_CONCURRENCY), йўқолган саҳифалар ўчирилади;
 *   4. тўлиқ қуриш (хавфсизлик): 1 соат + ҳар 1000 фаол клипга 120 дақиқа, кўпи билан 5 соат
 *      (`feedFullRebuildMs`); фақат статистика ўзгарса — 60 дақиқада бир (эга 2026-12-14).
 * Қарорлар СОФ функцияларда (`tv_feed.js`), бу ерда фақат ўқиш/ёзиш.
 * JSON формати ва CDN йўллари ЎЗГАРМАДИ (клиент: `tv_feed_cdn.dart`); эга 2026-12-15 —
 * клипга эга визиткаси қўшилди (қўшимча майдонлар, `v1` қолади): қайта қуришда ҳар эга
 * профили бир марта ўқилади ([readFeedOwnerCards]), skip юришида — йўқ.
 * Эга 2026-12-15 («лентада телефон бўлмасин»): ҳар ҳовуз ИККИ версияда ёзилади — `feed/v1/…` (эски
 * иловалар, ўзгаришсиз) ва телефонсиз `feed/v2/…` (`tv_feed.clipToFeedJsonV2`, эга uid'и —
 * [readFeedOwnerUids], Auth Admin, Firestore read эмас). Мета `pages`да иккала версия калитлари.
 *
 * Ҳужжатлар (`server_config` — firestore.rules'да match йўқ = клиентга ёпиқ):
 *   server_config/tv_feed_dirty — {seq, at}: клип ўзгарганда
 *       `onTvClipSocialPublish` оширади ([markTvFeedDirty]);
 *   server_config/tv_feed_meta  — {v, marker, statsSig, nextBoundaryMs,
 *       lastFullAtMs, lastBuildAtMs, lastReason, pages{калит: хеш}}:
 *       охирги муваффақиятли қуриш (фақат builder ёзади); + `statsCheckedAtMs` — статистика
 *       ўқилиб ўзгармаган skip юриши вақти (A2-03; кейинги қайта қуришда тушиб қолади).
 *
 * Тестлар: `test/tv_feed.test.js` (соф), `test/tv_feed_build_cf.test.js` (Emulator).
 */
'use strict';

const tvFeed = require('./tv_feed');
const tvClipStats = require('./tv_clip_stats');
const {mapPool} = require('./birthday_prompt');

const META_COLLECTION = 'server_config';
const META_DOC = 'tv_feed_meta';
const DIRTY_DOC = 'tv_feed_dirty';
const PROFILES_COLLECTION = 'tv_public_profiles';
const SHOPS_COLLECTION = 'tv_shops';

/**
 * @param {object} entry структурали лог.
 * @param {boolean} [isError]
 */
function defaultLog(entry, isError) {
  const line = JSON.stringify({module: 'tv_feed', ...entry});
  if (isError) console.error(line);
  else console.log(line);
}

/**
 * Белги ҳужжатидан солиштириладиган қиймат.
 * @param {object} snap DocumentSnapshot.
 * @return {string|null} `seq|atMs`; ҳужжат йўқ/бузуқ — `null`.
 */
function markerToken(snap) {
  if (!snap || !snap.exists) return null;
  const d = snap.data() || {};
  const seq = Number(d.seq);
  if (!Number.isFinite(seq)) return null;
  const at = d.at && typeof d.at.toMillis === 'function' ? d.at.toMillis() : 0;
  return `${seq}|${at}`;
}

/**
 * Клип ёзилганда (onWrite) — лентага таъсир қилса белгини оширади.
 * Best-effort: хато чақирувчини (ижтимоий жойлашни) ҳеч қачон тўхтатмайди;
 * белги ўтказиб юборилса ҳам тўлиқ қуриш (FEED_FULL_REBUILD_MS) тузатади.
 * Такрор чақирув зарарсиз: фақат битта ортиқча қайта қуриш.
 * @param {{db: object, admin: object}} deps
 * @param {object|null} before олдинги маълумот.
 * @param {object|null} after кейинги маълумот.
 * @param {string} clipId лог учун.
 * @return {Promise<string>} 'marked' | 'irrelevant' | 'error'.
 */
async function markTvFeedDirty(deps, before, after, clipId) {
  if (!tvFeed.feedClipChangeRelevant(before, after)) return 'irrelevant';
  try {
    const FV = deps.admin.firestore.FieldValue;
    await deps.db.collection(META_COLLECTION).doc(DIRTY_DOC).set({
      seq: FV.increment(1),
      at: FV.serverTimestamp(),
    }, {merge: true});
    return 'marked';
  } catch (e) {
    defaultLog({
      action: 'markTvFeedDirty', clipId: String(clipId || ''), result: 'error',
      errorCode: 'TV_FEED_MARK_FAILED', message: String((e && e.message) || e).slice(0, 200),
    }, true);
    return 'error';
  }
}

/**
 * Ҳужжатларни `getAll` билан бўлак-бўлак ўқийди ([tvFeed.FEED_OWNER_READ_CHUNK]).
 * Бўлак ўқилмаса — унинг id'лари `failed`да (визиткаси ёзилмайди, илова ўзи ўқийди).
 * @param {object} db Firestore.
 * @param {string} collection коллекция.
 * @param {string[]} ids ҳужжат id'лари (такрорсиз).
 * @param {function} log структурали лог.
 * @return {Promise<{data: Map<string, object|null>, failed: Set<string>, reads: number}>}
 */
async function getAllChunked(db, collection, ids, log) {
  const data = new Map();
  const failed = new Set();
  let reads = 0;
  for (let i = 0; i < ids.length; i += tvFeed.FEED_OWNER_READ_CHUNK) {
    const part = ids.slice(i, i + tvFeed.FEED_OWNER_READ_CHUNK);
    try {
      const snaps = await db.getAll(...part.map((id) => db.collection(collection).doc(id)));
      reads += part.length;
      for (const s of snaps) data.set(s.id, s.exists ? (s.data() || {}) : null);
    } catch (e) {
      for (const id of part) failed.add(id);
      // Эга id'си — телефон: логга ЁЗИЛМАЙДИ (фақат сон).
      log({action: 'buildTvFeedJson', result: 'error', errorCode: 'TV_FEED_OWNER_READ_FAILED',
        collection, count: part.length, message: String((e && e.message) || e).slice(0, 200)}, true);
    }
  }
  return {data, failed, reads};
}

/**
 * Эга визиткалари (эга 2026-12-15): ҳар эга профили БИР марта, исми бўшларники учун
 * дўкон ҳам. Фақат қайта қуришда чақирилади (skip юришида — йўқ).
 * @param {object} db Firestore.
 * @param {Set<string>} ownerIds эга id'лари ([tvFeed.feedOwnerIdsOf]).
 * @param {function} log структурали лог.
 * @return {Promise<{cards: Map<string, object>, profileReads: number, shopReads: number,
 *   failed: number}>}
 */
async function readFeedOwnerCards(db, ownerIds, log) {
  const cards = new Map();
  const ids = [...(ownerIds || [])];
  if (ids.length === 0) return {cards, profileReads: 0, shopReads: 0, failed: 0};
  const profiles = await getAllChunked(db, PROFILES_COLLECTION, ids, log);
  const needShop = [...profiles.data]
      .filter(([, p]) => tvFeed.feedOwnerNeedsShop(p))
      .map(([id]) => id);
  const shops = needShop.length > 0 ?
    await getAllChunked(db, SHOPS_COLLECTION, needShop, log) :
    {data: new Map(), failed: new Set(), reads: 0};
  for (const [id, p] of profiles.data) {
    // Дўкон ўқилмади — визитка тўлиқ эмас: ёзилмайди (илова аввалгидек ўзи ўқийди).
    if (shops.failed.has(id)) continue;
    cards.set(id, tvFeed.feedOwnerCard(p, shops.data.get(id)));
  }
  return {
    cards,
    profileReads: profiles.reads,
    shopReads: shops.reads,
    failed: profiles.failed.size + shops.failed.size,
  };
}

/** Firebase Auth `getUsers` бир чақирувда шунча идентификатор қабул қилади. */
const OWNER_UID_CHUNK = 100;

/**
 * Эгалар телефони → Firebase Auth uid (телефонсиз `v2` лента учун, эга 2026-12-15). Auth Admin `getUsers`
 * (100 тадан) — Firestore read эмас. Топилмаган эга (Auth ёзуви йўқ) — картада йўқ; бўлак хатоси — сони
 * `failed`да (клип uid'сиз ёзилади: илова телефонни босилганда клип ҳужжатидан олади).
 * @param {object} auth `admin.auth()` (ёки `getUsers` бор сохтаси).
 * @param {Set<string>|string[]} ownerIds каноник рақамли эга id'лари ([tvFeed.feedOwnerIdsOf]).
 * @param {function} log структурали лог.
 * @return {Promise<{uids: Map<string, string>, failed: number}>}
 */
async function readFeedOwnerUids(auth, ownerIds, log) {
  const uids = new Map();
  const ids = [...(ownerIds || [])].filter((id) => /^\d{9,15}$/.test(id));
  let failed = 0;
  for (let i = 0; i < ids.length; i += OWNER_UID_CHUNK) {
    const part = ids.slice(i, i + OWNER_UID_CHUNK);
    try {
      const res = await auth.getUsers(part.map((id) => ({phoneNumber: `+${id}`})));
      for (const u of (res && res.users) || []) {
        const id = String(u.phoneNumber || '').replace(/\D/g, '');
        if (id && u.uid) uids.set(id, String(u.uid));
      }
    } catch (e) {
      failed += part.length;
      // id'лар — телефон: логга ЁЗИЛМАЙДИ (фақат сон).
      log({action: 'buildTvFeedJson', result: 'error', errorCode: 'TV_FEED_OWNER_UID_FAILED',
        count: part.length, message: String((e && e.message) || e).slice(0, 200)}, true);
    }
  }
  return {uids, failed};
}

/**
 * Битта юриш.
 * @param {{db: object, admin: object, out: object, nowMs?: number,
 *   fullEveryMs?: number, statsMinMs?: number, log?: function, auth?: object}} deps
 *   `out` — `R2Output` (`putJson`, `listKeys`, `deleteKeys`); тестда сохтаси.
 *   `auth` — `getUsers` бор объект; берилмаса `admin.auth()` (тестда сохтаси).
 * @return {Promise<object>} натижа (лог билан бир хил майдонлар).
 */
async function runTvFeedBuild(deps) {
  const {db, admin, out} = deps;
  const log = deps.log || defaultLog;
  const started = Date.now();
  const nowMs = Number.isFinite(deps.nowMs) ? deps.nowMs : Date.now();
  const metaRef = db.collection(META_COLLECTION).doc(META_DOC);
  const dirtyRef = db.collection(META_COLLECTION).doc(DIRTY_DOC);

  // 1. Имзо. Белги клиплардан ОЛДИН ўқилади: шу ондан кейинги клип ёзуви
  //    белгини яна оширади → кейинги юриш уни албатта қайта қуради.
  const [firstDirtySnap, metaSnap] = await db.getAll(dirtyRef, metaRef);
  let dirtySnap = firstDirtySnap;
  let markerReads = 0;
  // Белги ҳужжати йўқ бўлса — builder ўзи яратади (эга 2026-12-15): клиплар кам ўзгаради, триггер уни кунлаб
  // яратмаслиги мумкин эди → ҳар юриш `no_marker` билан тўлиқ ўқирди (логда 12-14 19:13–20:38Z 18/18 юриш).
  // Клиплар ЎҚИЛИШИДАН ОЛДИН яратилади: шундан кейинги ҳар клип ёзуви уни оширади → кейинги юриш қайта қуради.
  if (!dirtySnap.exists) {
    try {
      await dirtyRef.create({seq: 0, at: admin.firestore.FieldValue.serverTimestamp()});
    } catch (e) {
      // ALREADY_EXISTS — триггер шу орада яратди (тўғри). Бошқа хато — кейинги юриш яна уринади.
      if (!(e && (e.code === 6 || e.code === 'already-exists'))) {
        log({action: 'buildTvFeedJson', result: 'error', errorCode: 'TV_FEED_MARKER_CREATE_FAILED',
          message: String((e && e.message) || e).slice(0, 200)}, true);
      }
    }
    dirtySnap = await dirtyRef.get();
    markerReads = 1;
  }
  const marker = markerToken(dirtySnap);
  const meta = metaSnap.exists ? (metaSnap.data() || {}) : null;
  const runOpts = {meta, marker, nowMs, fullEveryMs: deps.fullEveryMs, statsMinMs: deps.statsMinMs};
  const skipped = (decision, reads, statsRead) => {
    const res = {
      action: 'buildTvFeedJson', result: 'skipped_unchanged', reason: decision.reason,
      readsEstimate: reads, statsRead, pagesWritten: 0, durationMs: Date.now() - started,
    };
    log(res);
    return res;
  };
  // A2-03 (эга 2026-12-19): статистика қарорга таъсир қила олмаса ва ҳеч нарса ўзгармаган бўлса —
  // `tv_clip_stats` ЎҚИЛМАЙДИ (аввал ҳар 5 дақиқада бутун коллекция ўқиларди). Хулқ айни: 60 дақиқа ичида
  // статистика барибир эътиборсиз (`tv_feed.decideFeedRunWithoutStats`).
  const early = tvFeed.decideFeedRunWithoutStats(runOpts);
  if (early) return skipped(early, 2 + markerReads, false);

  const statsById = await tvClipStats.readTvClipStatsMap(db);
  const statsSig = tvFeed.feedStatsSignature(statsById);
  let reads = 2 + markerReads + Math.max(1, statsById.size);

  const decision = tvFeed.decideFeedRun({...runOpts, statsSig});
  if (decision.action === 'skip') {
    // Статистика ўқилди ва ўзгармаган: текширув вақти ёзилади — кейинги 60 дақиқада яна ўқилмайди
    // (`tv_feed.feedStatsDue`). Хато — зарарсиз: кейинги юриш яна ўқийди (аввалги хулқ).
    try {
      await metaRef.update({statsCheckedAtMs: nowMs});
    } catch (e) {
      log({action: 'buildTvFeedJson', result: 'error', errorCode: 'TV_FEED_STATS_CHECK_WRITE_FAILED',
        message: String((e && e.message) || e).slice(0, 200)}, true);
    }
    return skipped(decision, reads, true);
  }
  const full = decision.action === 'full';

  // 2. Клиплар (аввалгидек: фаоллари, туман бўйича, фақат лентага лойиқлари).
  const snap = await db.collection('tv_clips').where('status', '==', 'active').get();
  reads += Math.max(1, snap.size);
  const byDistrict = new Map();
  const pooled = [];
  snap.forEach((doc) => {
    const raw = doc.data() || {};
    // SM taklifi videosi — admin lentaga ruxsat bermaguncha yo'q (ega 2026-12-08, tv_feed.isFeedEligible).
    if (!tvFeed.isFeedEligible(raw)) return;
    const district = String(raw.districtId || '').trim();
    if (!district) return;
    const item = {id: doc.id, data: tvClipStats.withMergedCounts(raw, statsById.get(doc.id))};
    if (!byDistrict.has(district)) byDistrict.set(district, []);
    byDistrict.get(district).push(item);
    pooled.push(item);
  });

  // 3. Ҳовузлар: аввал клиплар танланади (саҳифага тушадиганлари), кейин уларнинг
  //    эгалари ўқилади (эга 2026-12-15), сўнг саҳифалар + хешлар (`builtAtMs` хешга кирмайди).
  const picks = [];
  for (const [districtId, items] of byDistrict) {
    for (const tab of Object.keys(tvFeed.FEED_TABS)) {
      // Эга 2026-11-19: янги (24 соат, `activatedAt`) товар/хизмат —
      // фақат `news` ҳовузида; `all`да йўқ; `market` — фақат пуллик `ad`.
      const picked = tvFeed.clipsForFeedTab(items, tab, nowMs).slice(0, tvFeed.FEED_MAX_CLIPS);
      picks.push({districtId, tab, picked});
    }
  }
  const ownerIds = tvFeed.feedOwnerIdsOf(picks.flatMap((p) => p.picked));
  const owners = await readFeedOwnerCards(db, ownerIds, log);
  reads += owners.profileReads + owners.shopReads;
  // Телефонсиз `v2` (эга 2026-12-15): эга → Auth uid (Firestore read эмас).
  const ownerUids = await readFeedOwnerUids(deps.auth || admin.auth(), ownerIds, log);

  const pages = new Map();
  const hashes = new Map();
  let pools = 0;
  let v2Dropped = 0;
  const addPages = (clips, districtId, tab, version) => {
    for (const page of tvFeed.buildFeedPages(clips, {districtId, tab, builtAtMs: nowMs, version})) {
      const key = tvFeed.feedPageKey(districtId, tab, page.page, version);
      pages.set(key, page);
      hashes.set(key, tvFeed.feedPageHash(page));
    }
  };
  for (const {districtId, tab, picked} of picks) {
    const clips = picked.map((c) => tvFeed.withFeedOwner(c, owners.cards));
    addPages(clips, districtId, tab, tvFeed.FEED_VERSION);
    const v2 = [];
    for (const c of clips) {
      const x = tvFeed.clipToFeedJsonV2(c, ownerUids.uids.get(tvFeed.feedOwnerId(c.ownerPhone)));
      if (x) v2.push(x);
      else v2Dropped++;
    }
    addPages(v2, districtId, tab, tvFeed.FEED_VERSION_V2);
    pools++;
  }

  // 4. Тўлиқ қуришда R2 префикси рўйхатланади (мета билмаган эски калитлар учун) — `feed/` бир марта,
  //    кейин фақат builder версиялари (`planFeedWrites` бошқа калитга тегмайди).
  let existingKeys = null;
  let cleanupErrors = 0;
  if (full) {
    try {
      existingKeys = await out.listKeys('feed/');
    } catch (e) {
      cleanupErrors++;
      log({action: 'buildTvFeedJson', result: 'error', errorCode: 'TV_FEED_LIST_FAILED',
        message: String((e && e.message) || e).slice(0, 200)}, true);
    }
  }
  const prevPages = meta && meta.v === tvFeed.FEED_META_VERSION ? meta.pages : null;
  const plan = tvFeed.planFeedWrites(hashes, prevPages, {force: full, existingKeys});

  // 5. Ёзиш (параллел) ва ўчириш.
  let putFailed = 0;
  await mapPool(plan.write, tvFeed.FEED_PUT_CONCURRENCY, async (key) => {
    try {
      await out.putJson(key, pages.get(key));
    } catch (e) {
      putFailed++;
      log({action: 'buildTvFeedJson', result: 'error', errorCode: 'TV_FEED_PUT_FAILED', key,
        message: String((e && e.message) || e).slice(0, 200)}, true);
    }
  });
  let removed = 0;
  if (plan.remove.length > 0) {
    try {
      await out.deleteKeys(plan.remove);
      removed = plan.remove.length;
    } catch (e) {
      // Кейинги тўлиқ қуриш (рўйхат орқали) яна уринади.
      cleanupErrors++;
      log({action: 'buildTvFeedJson', result: 'error', errorCode: 'TV_FEED_DELETE_FAILED',
        message: String((e && e.message) || e).slice(0, 200)}, true);
    }
  }

  // 6. Мета — фақат БАРЧА саҳифа ёзилганда. Акс ҳолда эски мета қолади ва
  //    кейинги юриш (имзо фарқли / тўлиқ қуриш муддати) қайта уринади.
  if (putFailed === 0) {
    const pagesObj = {};
    for (const [key, hash] of hashes) pagesObj[key] = hash;
    await metaRef.set({
      v: tvFeed.FEED_META_VERSION,
      marker,
      statsSig,
      nextBoundaryMs: tvFeed.nextFeedBoundaryMs(pooled, nowMs),
      lastFullAtMs: full ? nowMs : (Number(meta && meta.lastFullAtMs) || nowMs),
      lastBuildAtMs: nowMs,
      lastReason: decision.reason,
      // Фаол клиплар сони — тўлиқ қуриш оралиғи шунга қараб (`feedFullRebuildMs`, эга 2026-12-14).
      clips: snap.size,
      pages: pagesObj,
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    });
  }

  const res = {
    action: 'buildTvFeedJson',
    result: putFailed > 0 ? 'partial_failed' : (full ? 'rebuilt_full' : 'rebuilt'),
    reason: decision.reason,
    readsEstimate: reads,
    clips: snap.size,
    districts: byDistrict.size,
    pools,
    pages: hashes.size,
    pagesWritten: plan.write.length - putFailed,
    pagesUnchanged: plan.unchanged.length,
    pagesRemoved: removed,
    putFailed,
    cleanupErrors,
    // Эга визиткалари (эга 2026-12-15): фақат сонлар (id — телефон, логга чиқмайди).
    owners: owners.cards.size,
    ownerReads: owners.profileReads,
    ownerShopReads: owners.shopReads,
    ownerReadFailed: owners.failed,
    // Телефонсиз `v2` (эга 2026-12-15): uid топилган эгалар, Auth хатоси, манбасиз тушиб қолган клиплар.
    ownerUids: ownerUids.uids.size,
    ownerUidFailed: ownerUids.failed,
    v2Dropped,
    durationMs: Date.now() - started,
  };
  log(res, putFailed > 0);
  return res;
}

module.exports = {
  META_COLLECTION,
  META_DOC,
  DIRTY_DOC,
  markerToken,
  markTvFeedDirty,
  readFeedOwnerCards,
  readFeedOwnerUids,
  runTvFeedBuild,
};
