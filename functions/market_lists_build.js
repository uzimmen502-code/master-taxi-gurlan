/**
 * «Бозорлар» сервер рўйхати — I/O қисми (эга 2026-12-15 «қўш»). Қарорлар СОФ: `market_lists.js`.
 *
 * Ҳужжатлар:
 *   market_lists/{market}            — {v, market, complete, cap, count, items[], builtAt, verifiedAt}; ўқиш — тизимга
 *                                      кирган фойдаланувчи (rules), ёзиш — фақат шу модул (Admin SDK);
 *   server_config/market_lists_dirty — {seq: {market: n}, at}: `onMarketListItemWrite` оширади;
 *   server_config/market_lists_meta  — {v, seqs, hashes, counts, markets, lastFullAtMs, lastStampAtMs, …}: охирги
 *                                      муваффақиятли қуриш (фақат builder). `server_config` — клиентга ёпиқ.
 *
 * Функциялар: `onMarketListItemWrite` (tv_shop_items/{itemId} onWrite — фақат белги) ва `buildMarketLists`
 * (5 дақиқада, скедулер қоровули орқали). Цикл йўқ: trigger фақат `server_config`га, builder фақат
 * `market_lists`/`market_stats`/`server_config`га ёзади — уларда trigger йўқ.
 *
 * «…сўмдан» (D14, Тилла бозори, эга 2026-12-18): `market_stats/{market}` = {v, market, count, categories: {<бўлим>:
 * {minPrice, count}}, updatedAt} — `gold_market.STATS_MARKETS` даги бозор қайта қурилганда ўша юришда ҳисобланади:
 * сийрак бозорда (≤ cap) — ўқилган рўйхатдан (қўшимча ўқиш ЙЎҚ); зич бозорда — бўлим бўйича `count()` + энг арзон
 * (price > 0) битта ҳужжат (индекс: status, market, category, price). Мазмуни ўзгармаса қайта ёзилмайди
 * (`meta.statsHashes`). Ўқиш — ҳамма (rules, P1-rules), ёзиш — фақат шу модул. Шахсий маълумот йўқ.
 *
 * Тест: `test/market_lists_build_cf.test.js` (Emulator).
 */
'use strict';

const ml = require('./market_lists');
const gold = require('./gold_market');

function defaultLog(entry, isError) {
  const line = JSON.stringify({ module: 'market_lists', ...entry });
  if (isError) console.error(line);
  else console.log(line);
}

/**
 * Эълон ёзилганда: таъсир қилса — белги. Best-effort (хато фақат логда; тўлиқ қуриш тузатади). Такрор чақирув
 * зарарсиз (битта ортиқча қайта қуриш).
 * @return {Promise<string>} 'marked' | 'irrelevant' | 'error'.
 */
async function markMarketListsDirty(deps, before, after, itemId) {
  const markets = ml.marketsTouched(before, after);
  if (!markets.length) return 'irrelevant';
  try {
    const FV = deps.admin.firestore.FieldValue;
    const seq = {};
    for (const m of markets) seq[m] = FV.increment(1);
    await deps.db.collection(ml.META_COLLECTION).doc(ml.DIRTY_DOC).set({ seq, at: FV.serverTimestamp() }, { merge: true });
    return 'marked';
  } catch (e) {
    defaultLog({
      action: 'markMarketListsDirty', itemId: String(itemId || ''), result: 'error', errorCode: 'MARKET_LIST_MARK_FAILED',
      message: String((e && e.message) || e).slice(0, 200),
    }, true);
    return 'error';
  }
}

/** `taxonomy/markets` даги бозор id'лари (тартибланган). */
async function taxonomyMarkets(db) {
  const snap = await db.collection('taxonomy').doc('markets').get();
  const markets = snap.exists && snap.data() && snap.data().markets;
  return markets && typeof markets === 'object' ? Object.keys(markets).filter((m) => ml.MARKET_ID_RE.test(m)).sort() : [];
}

/**
 * Битта бозор: аввал `count()` (1 ўқиш); [cap] дан кўп бўлса эълонлар ўқилмайди. → {doc, reads}.
 * Сўров иловадаги ҳалқа сўрови билан бир хил асос: status == active, market == m, createdAt desc
 * (индекс: market, status, createdAt desc — мавжуд).
 */
async function readMarket(db, market, cap) {
  const q = db.collection('tv_shop_items').where('market', '==', market).where('status', '==', 'active');
  const count = (await q.count().get()).data().count;
  if (count > cap) return { doc: ml.buildListDoc(market, [], count, cap), reads: 1 };
  const snap = await q.orderBy('createdAt', 'desc').limit(cap + 1).get();
  const entries = snap.docs.map((d) => ml.itemToListEntry(d.id, d.data()));
  return { doc: ml.buildListDoc(market, entries, Math.max(count, entries.length), cap), reads: 1 + Math.max(1, snap.size) };
}

/**
 * «…сўмдан» статистикаси (D14). [listDoc] — шу юришда қурилган рўйхат ҳужжати: тўлиқ бўлса — ундан (0 ўқиш);
 * бўлмаса — таксономиядаги бўлимлар бўйича сўровлар. → {doc, reads}.
 */
async function readMarketStats(db, market, listDoc) {
  if (listDoc && listDoc.complete) {
    return { doc: gold.buildStatsDoc(market, gold.computeCategoryStats(listDoc.items)), reads: 0 };
  }
  const tax = await db.collection('taxonomy').doc('markets').get();
  let reads = 1;
  const def = tax.exists && tax.data() && tax.data().markets ? tax.data().markets[market] : null;
  const cats = def && Array.isArray(def.categories) ? def.categories.map((c) => c && c.id).filter((id) => typeof id === 'string') : [];
  const categories = {};
  let count = 0;
  for (const c of cats) {
    const q = db.collection('tv_shop_items').where('status', '==', 'active').where('market', '==', market).where('category', '==', c);
    const n = (await q.count().get()).data().count;
    reads += 1;
    if (!n) continue;
    // Индекс: tv_shop_items (status, market, category, price ASC) — firestore.indexes.json (C босқичида deploy).
    const cheapest = await q.where('price', '>', 0).orderBy('price', 'asc').limit(1).get();
    reads += 1;
    const p = cheapest.empty ? 0 : (cheapest.docs[0].data() || {}).price;
    categories[c] = { minPrice: Number.isSafeInteger(p) && p > 0 ? p : 0, count: n };
    count += n;
  }
  return { doc: gold.buildStatsDoc(market, { count, categories }), reads };
}

/**
 * Битта юриш. deps: {db, admin, nowMs?, cap?, fullEveryMs?, stampEveryMs?, log?}.
 * @return {Promise<object>} натижа (лог билан бир хил).
 */
async function runMarketListsBuild(deps) {
  const { db, admin } = deps;
  const log = deps.log || defaultLog;
  const started = Date.now();
  const nowMs = Number.isFinite(deps.nowMs) ? deps.nowMs : Date.now();
  const cap = deps.cap || ml.LIST_CAP;
  const FV = admin.firestore.FieldValue;
  const metaRef = db.collection(ml.META_COLLECTION).doc(ml.META_DOC);
  const dirtyRef = db.collection(ml.META_COLLECTION).doc(ml.DIRTY_DOC);
  const listRef = (m) => db.collection(ml.LIST_COLLECTION).doc(m);

  // 1. Белги эълонлардан ОЛДИН ўқилади: орадаги ёзув белгини яна оширади → кейинги юриш қайта қуради.
  const [dirtySnap, metaSnap] = await db.getAll(dirtyRef, metaRef);
  const seqs = ml.seqsOf(dirtySnap.exists ? dirtySnap.data() : null);
  const meta = metaSnap.exists ? (metaSnap.data() || {}) : null;
  let reads = 2;
  const decision = ml.decideMarketListsRun({ meta, seqs, nowMs, fullEveryMs: deps.fullEveryMs, stampEveryMs: deps.stampEveryMs });
  if (decision.action === 'skip') {
    const res = { action: 'buildMarketLists', result: 'skipped_unchanged', reason: decision.reason, readsEstimate: reads, durationMs: Date.now() - started };
    log(res);
    return res;
  }
  const full = decision.action === 'full';
  const fresh = meta && meta.v === ml.META_VERSION ? meta : {};
  const prevHashes = fresh.hashes && typeof fresh.hashes === 'object' ? fresh.hashes : {};
  const prevSeqs = fresh.seqs && typeof fresh.seqs === 'object' ? fresh.seqs : {};
  let markets = Array.isArray(fresh.markets) ? fresh.markets.slice() : [];
  const removed = [];
  if (full) {
    const tax = await taxonomyMarkets(db);
    reads += 1;
    for (const m of markets) if (!tax.includes(m)) removed.push(m);
    markets = tax;
  }
  const rebuild = full ? markets : (decision.markets || []);
  const stampOthers = full || decision.action === 'stamp' || decision.stamp === true;

  const hashes = {};
  const counts = { ...(fresh.counts || {}) };
  const nextSeqs = { ...prevSeqs };
  const prevStatsHashes = fresh.statsHashes && typeof fresh.statsHashes === 'object' ? fresh.statsHashes : {};
  const statsHashes = {};
  const statsRef = (m) => db.collection(gold.STATS_COLLECTION).doc(m);
  let written = 0;
  let stamped = 0;
  let failed = 0;
  let statsWritten = 0;
  let statsFailed = 0;
  for (const m of rebuild) {
    let listDoc = null;
    try {
      const r = await readMarket(db, m, cap);
      reads += r.reads;
      listDoc = r.doc;
      const hash = ml.listDocHash(r.doc);
      if (hash !== prevHashes[m]) {
        await listRef(m).set({ ...r.doc, builtAt: FV.serverTimestamp(), verifiedAt: FV.serverTimestamp() });
        written++;
      } else {
        await listRef(m).set({ verifiedAt: FV.serverTimestamp() }, { merge: true });
        stamped++;
      }
      hashes[m] = hash;
      counts[m] = r.doc.count;
      if (seqs[m] !== undefined) nextSeqs[m] = seqs[m];
    } catch (e) {
      failed++;
      if (prevHashes[m]) hashes[m] = prevHashes[m];
      log({ action: 'buildMarketLists', market: m, result: 'error', errorCode: 'MARKET_LIST_BUILD_FAILED', message: String((e && e.message) || e).slice(0, 200) }, true);
    }
    if (!gold.STATS_MARKETS.includes(m)) continue;
    if (!listDoc) { if (prevStatsHashes[m]) statsHashes[m] = prevStatsHashes[m]; continue; }
    // «…сўмдан» (D14). Хатоси рўйхат қуришни «муваффақиятсиз» қилмайди (акс ҳолда ҳар 5 дақиқада тўлиқ қайта қуриш).
    try {
      const s = await readMarketStats(db, m, listDoc);
      reads += s.reads;
      const sh = ml.listDocHash(s.doc);
      if (sh !== prevStatsHashes[m]) {
        await statsRef(m).set({ ...s.doc, updatedAt: FV.serverTimestamp() });
        statsWritten++;
      }
      statsHashes[m] = sh;
    } catch (e) {
      statsFailed++;
      if (prevStatsHashes[m]) statsHashes[m] = prevStatsHashes[m];
      log({ action: 'buildMarketLists', market: m, result: 'error', errorCode: 'MARKET_STATS_BUILD_FAILED', message: String((e && e.message) || e).slice(0, 200) }, true);
    }
  }
  for (const m of markets) if (!rebuild.includes(m) && prevStatsHashes[m]) statsHashes[m] = prevStatsHashes[m];
  // Қайта қурилмаган маълум бозорлар: хеш сақланади; вақти келган бўлса — фақат `verifiedAt`.
  for (const m of markets) {
    if (rebuild.includes(m) || !prevHashes[m]) continue;
    hashes[m] = prevHashes[m];
    if (stampOthers) {
      try {
        await listRef(m).set({ verifiedAt: FV.serverTimestamp() }, { merge: true });
        stamped++;
      } catch (e) {
        failed++;
        log({ action: 'buildMarketLists', market: m, result: 'error', errorCode: 'MARKET_LIST_STAMP_FAILED', message: String((e && e.message) || e).slice(0, 200) }, true);
      }
    }
  }
  // Таксономиядан чиққан бозор — ҳужжати ўчирилади (илова уни очмайди).
  for (const m of removed) {
    try {
      await listRef(m).delete();
      if (gold.STATS_MARKETS.includes(m)) await statsRef(m).delete();
      delete statsHashes[m];
      delete counts[m];
      delete nextSeqs[m];
    } catch (e) {
      failed++;
      log({ action: 'buildMarketLists', market: m, result: 'error', errorCode: 'MARKET_LIST_DELETE_FAILED', message: String((e && e.message) || e).slice(0, 200) }, true);
    }
  }
  // Белгидаги номаълум бозорлар (таксономияда йўқ) — қайд этилади, қайта-қайта «ўзгарган» бўлмасин.
  for (const [m, s] of Object.entries(seqs)) if (!markets.includes(m)) nextSeqs[m] = s;

  await metaRef.set({
    v: ml.META_VERSION,
    seqs: nextSeqs,
    hashes,
    statsHashes,
    counts,
    markets,
    lastFullAtMs: full && failed === 0 ? nowMs : (Number(fresh.lastFullAtMs) || (full ? 0 : nowMs)),
    lastStampAtMs: stampOthers && failed === 0 ? nowMs : (Number(fresh.lastStampAtMs) || 0),
    lastBuildAtMs: nowMs,
    lastReason: decision.reason,
    updatedAt: FV.serverTimestamp(),
  });

  const res = {
    action: 'buildMarketLists',
    result: failed > 0 ? 'partial_failed' : (full ? 'rebuilt_full' : (rebuild.length ? 'rebuilt' : 'stamped')),
    reason: decision.reason,
    markets: rebuild,
    listsWritten: written,
    listsStamped: stamped,
    listsRemoved: removed.length,
    statsWritten,
    statsFailed,
    failed,
    readsEstimate: reads,
    durationMs: Date.now() - started,
  };
  log(res, failed > 0);
  return res;
}

/** index.js: `require('./market_lists_build').attachMarketLists(exports, { functions, db, admin })`. */
function attachMarketLists(exportsObj, { functions, db, admin }) {
  const fnCaps = require('./function_caps');
  exportsObj.onMarketListItemWrite = functions.runWith(fnCaps.trigger()).firestore
    .document('tv_shop_items/{itemId}')
    .onWrite(async (change, context) => {
      const before = change.before && change.before.exists ? (change.before.data() || {}) : null;
      const after = change.after && change.after.exists ? (change.after.data() || {}) : null;
      await markMarketListsDirty({ db, admin }, before, after, context.params.itemId);
      return null;
    });
  exportsObj.buildMarketLists = fnCaps.schedule(functions
    .runWith(fnCaps.scheduler({ timeoutSeconds: 120, memory: '256MB' }))
    .pubsub, 'every 5 minutes')
    .onRun(async () => {
      await runMarketListsBuild({ db, admin });
      return null;
    });
}

module.exports = { markMarketListsDirty, runMarketListsBuild, readMarket, readMarketStats, taxonomyMarkets, attachMarketLists };
