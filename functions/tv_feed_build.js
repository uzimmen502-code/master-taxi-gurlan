/**
 * AVAGram лентаси JSON'ини R2'га ёзиш — I/O қисми (1-тўлқин, эга 2026-12-14).
 *
 * Аввал бу код `index.js` → `buildTvFeedJson` ичида эди ва ҳар 5 дақиқада
 * барча фаол клипларни ўқиб, барча саҳифаларни ёзарди. Энди:
 *   1. арзон имзо: белги ҳужжати + мета (2 read) + `tv_clip_stats` (кичик);
 *   2. ҳеч нарса ўзгармаган бўлса — чиқилади (`skipped_unchanged`);
 *   3. қайта қурилса — фақат мазмуни (хеши) ўзгарган саҳифалар ёзилади,
 *      параллел (FEED_PUT_CONCURRENCY), йўқолган саҳифалар ўчирилади;
 *   4. тўлиқ қуриш (хавфсизлик): 1 соат + ҳар 1000 фаол клипга 120 дақиқа, кўпи билан 5 соат
 *      (`feedFullRebuildMs`); фақат статистика ўзгарса — 60 дақиқада бир (эга 2026-12-14).
 * Қарорлар СОФ функцияларда (`tv_feed.js`), бу ерда фақат ўқиш/ёзиш.
 * JSON формати ва CDN йўллари ЎЗГАРМАДИ (клиент: `tv_feed_cdn.dart`).
 *
 * Ҳужжатлар (`server_config` — firestore.rules'да match йўқ = клиентга ёпиқ):
 *   server_config/tv_feed_dirty — {seq, at}: клип ўзгарганда
 *       `onTvClipSocialPublish` оширади ([markTvFeedDirty]);
 *   server_config/tv_feed_meta  — {v, marker, statsSig, nextBoundaryMs,
 *       lastFullAtMs, lastBuildAtMs, lastReason, pages{калит: хеш}}:
 *       охирги муваффақиятли қуриш (фақат builder ёзади).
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
 * Битта юриш.
 * @param {{db: object, admin: object, out: object, nowMs?: number,
 *   fullEveryMs?: number, statsMinMs?: number, log?: function}} deps
 *   `out` — `R2Output` (`putJson`, `listKeys`, `deleteKeys`); тестда сохтаси.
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
  const [dirtySnap, metaSnap] = await db.getAll(dirtyRef, metaRef);
  const marker = markerToken(dirtySnap);
  const meta = metaSnap.exists ? (metaSnap.data() || {}) : null;
  const statsById = await tvClipStats.readTvClipStatsMap(db);
  const statsSig = tvFeed.feedStatsSignature(statsById);
  let reads = 2 + Math.max(1, statsById.size);

  const decision = tvFeed.decideFeedRun({
    meta, marker, statsSig, nowMs, fullEveryMs: deps.fullEveryMs, statsMinMs: deps.statsMinMs,
  });
  if (decision.action === 'skip') {
    const res = {
      action: 'buildTvFeedJson', result: 'skipped_unchanged', reason: decision.reason,
      readsEstimate: reads, pagesWritten: 0, durationMs: Date.now() - started,
    };
    log(res);
    return res;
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

  // 3. Саҳифалар + хешлар (`builtAtMs` хешга кирмайди).
  const pages = new Map();
  const hashes = new Map();
  let pools = 0;
  for (const [districtId, items] of byDistrict) {
    for (const tab of Object.keys(tvFeed.FEED_TABS)) {
      // Эга 2026-11-19: янги (24 соат, `activatedAt`) товар/хизмат —
      // фақат `news` ҳовузида; `all`да йўқ; `market` — фақат пуллик `ad`.
      const picked = tvFeed.clipsForFeedTab(items, tab, nowMs);
      for (const page of tvFeed.buildFeedPages(picked, {districtId, tab, builtAtMs: nowMs})) {
        const key = tvFeed.feedPageKey(districtId, tab, page.page);
        pages.set(key, page);
        hashes.set(key, tvFeed.feedPageHash(page));
      }
      pools++;
    }
  }

  // 4. Тўлиқ қуришда R2 префикси рўйхатланади (мета билмаган эски калитлар учун).
  let existingKeys = null;
  let cleanupErrors = 0;
  if (full) {
    try {
      existingKeys = await out.listKeys(`feed/${tvFeed.FEED_VERSION}/`);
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
  runTvFeedBuild,
};
