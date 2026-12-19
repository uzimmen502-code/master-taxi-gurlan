/**
 * AVAGram лентаси builder'и (1-тўлқин, эга 2026-12-14) — Firestore Emulator + СОХТА R2.
 * ҲАҚИҚИЙ `tv_feed_build.js` (`runTvFeedBuild`, `markTvFeedDirty`) ва `tv_feed.js`.
 *
 *   firebase emulators:exec --only firestore --project demo-tv-feed-build \
 *     "node test/tv_feed_build_cf.test.js"
 *
 * Текширилади: биринчи юриш — тўлиқ; ўзгаришсиз иккинчи юриш — R2'га 0 ёзув, `tv_clips` ўқилмайди;
 * клип таҳрири — фақат тегишли саҳифалар; stats дельтаси; 24 соат чегараси; 60 дақ тўлиқ қуриш;
 * R2 ёзув хатоси — мета янгиланмайди ва кейинги юриш қайта уринади; туман йўқолса — саҳифалари ўчади;
 * мета ҳужжатида калитлар (`/`, `.`) бутун қайтади.
 * Эга визиткаси (эга 2026-12-15): skip юришида профил/дўкон ўқилмайди; қайта қуришда ҳар эга профили
 * бир марта; JSON'да фақат оммавий майдонлар; профил ўзгариши тўлиқ қуришда етади; ўқиш хатосида
 * лента визиткасиз қурилади.
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-tv-feed-build';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const admin = require('firebase-admin');
if (!admin.apps.length) admin.initializeApp({projectId: process.env.GCLOUD_PROJECT});
const realDb = admin.firestore();
const build = require('../tv_feed_build');
const tvFeed = require('../tv_feed');

const H = 3600 * 1000;
const T0 = Date.UTC(2026, 11, 14, 6);
const ts = (ms) => admin.firestore.Timestamp.fromMillis(ms);

/** Сохта R2: хотирада объектлар + ҳар амал ёзилади. */
function fakeR2() {
  const store = new Map();
  const ops = {put: [], list: 0, del: [], get: []};
  let failKey = null;
  let failGetKey = null;
  return {
    store, ops,
    failOn(key) {
      failKey = key;
    },
    failGetOn(key) {
      failGetKey = key;
    },
    async putJson(key, obj) {
      if (key === failKey) throw new Error('R2 put boom');
      ops.put.push(key);
      store.set(key, JSON.parse(JSON.stringify(obj)));
    },
    // Штамп (эга 2026-12-19): R2Output.getJson каби — йўқ калит → null.
    async getJson(key) {
      ops.get.push(key);
      if (key === failGetKey) throw new Error('R2 get boom');
      return store.has(key) ? JSON.parse(JSON.stringify(store.get(key))) : null;
    },
    async listKeys(prefix) {
      ops.list++;
      return [...store.keys()].filter((k) => k.startsWith(prefix));
    },
    async deleteKeys(keys) {
      for (const k of keys) {
        ops.del.push(k);
        store.delete(k);
      }
    },
    reset() {
      ops.put.length = 0;
      ops.del.length = 0;
      ops.get.length = 0;
      ops.list = 0;
    },
  };
}

/**
 * Қайси коллекциялар сўралганини ва `getAll` қайси ҳужжатларни ўқиганини ёзиб борувчи db ўрами.
 * `failGetAll` — шу коллекция ҳужжати бор `getAll` хато беради (ўқиш хатоси сценарийси).
 */
function spyDb({failGetAll = null} = {}) {
  const calls = [];
  const gets = [];
  return {
    calls,
    gets,
    collection: (name) => {
      calls.push(name);
      return realDb.collection(name);
    },
    getAll: (...refs) => {
      gets.push(...refs.map((r) => r.path));
      if (failGetAll && refs.some((r) => r.path.startsWith(`${failGetAll}/`))) {
        return Promise.reject(new Error('getAll boom'));
      }
      return realDb.getAll(...refs);
    },
  };
}

/**
 * Ҳужжат ўқишлари ҳисоблагичи (A2-03, эга 2026-12-19) — Firestore ҳисоб қоидаси бўйича: сўров — қайтган
 * ҳужжатлар сони (бўш натижа — 1), `getAll`/`doc.get()` — ҳар ҳужжат 1 (`DocumentReference.get` ичида `getAll`).
 * SDK прототипларида — builder қайси йўл билан ўқиса ҳам саналади; фақат [run] ичида (`on`).
 */
const reads = {on: false, total: 0, byCol: new Map()};
{
  const {Firestore, Query} = require('@google-cloud/firestore');
  const add = (col, n) => {
    if (!reads.on) return;
    reads.total += n;
    reads.byCol.set(col, (reads.byCol.get(col) || 0) + n);
  };
  const qGet = Query.prototype.get;
  Query.prototype.get = async function(...a) {
    const snap = await qGet.apply(this, a);
    add(this._queryOptions.collectionId, Math.max(1, snap.size));
    return snap;
  };
  const getAll = Firestore.prototype.getAll;
  Firestore.prototype.getAll = function(...refs) {
    for (const r of refs) if (r && r.path) add(r.parent.id, 1);
    return getAll.apply(this, refs);
  };
}
const readsOf = (col) => reads.byCol.get(col) || 0;

const results = [];
const check = async (name, fn) => {
  try {
    await fn();
    results.push(true);
    console.log(`PASS - ${name}`);
  } catch (e) {
    results.push(false);
    console.log(`FAIL - ${name} :: ${e.stack || e.message}`);
  }
};

async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, {method: 'DELETE'});
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}

const clips = realDb.collection('tv_clips');
const clip = (extra) => ({
  ownerPhone: '998912000001', status: 'active', category: 'product', title: 't',
  videoUrl: 'https://v/x.mp4', processingStatus: 'ready', createdAt: ts(T0 - 100 * H), ...extra,
});
const deps = {db: realDb, admin};
const quietLog = () => {};

/**
 * Сохта Auth (эга 2026-12-15, телефонсиз v2): `getUsers([{phoneNumber}])` — [uids] картасидан; чақирувлар
 * ёзилади; `fail` — хато беради (Auth ишламаса ҳам лента қурилади, `ownerUid`сиз).
 */
const fakeAuth = {
  uids: new Map(), calls: 0, fail: false,
  async getUsers(ids) {
    this.calls++;
    if (this.fail) throw new Error('auth boom');
    return {users: ids.map(({phoneNumber}) => ({phoneNumber, uid: this.uids.get(phoneNumber.slice(1))}))
        .filter((u) => u.uid), notFound: []};
  },
};

/** Шу версия калитлари (тартибланган). */
const keysOf = (list, v) => list.filter((k) => k.startsWith(`feed/${v}/`)).sort();

/** Триггер нима қилса шуни қилади: ёзиш + белги (олдин/кейин маълумот билан). */
async function writeClip(id, patch, {del = false} = {}) {
  const ref = clips.doc(id);
  const beforeSnap = await ref.get();
  const before = beforeSnap.exists ? beforeSnap.data() : null;
  if (del) await ref.delete();
  else if (before) await ref.update(patch);
  else await ref.set(patch);
  const afterSnap = await ref.get();
  return build.markTvFeedDirty(deps, before, afterSnap.exists ? afterSnap.data() : null, id);
}

async function run(r2, nowMs, extra = {}, spyOpts = {}) {
  const db = spyDb(spyOpts);
  reads.total = 0;
  reads.byCol.clear();
  reads.on = true;
  try {
    const res = await build.runTvFeedBuild({db, admin, auth: fakeAuth, out: r2, nowMs, log: quietLog, ...extra});
    return {res, calls: db.calls, gets: db.gets, reads: reads.total, byCol: new Map(reads.byCol)};
  } finally {
    reads.on = false;
  }
}

/** `getAll` йўлларидан шу коллекцияникилари (тартибланган). */
const getsOf = (gets, col) => gets.filter((p) => p.startsWith(`${col}/`)).sort();

/** R2'даги барча клип объектлари. */
const allFeedClips = (r2) => [...r2.store.values()].flatMap((p) => p.clips);

const meta = async () => (await realDb.doc('server_config/tv_feed_meta').get()).data();

async function main() {
  await clearEmulator();
  // Икки туман: g (3 клип: эски товар, реклама, 2 соат олдин фаоллашган хизмат), k (1 клип).
  await clips.doc('g1').set(clip({districtId: 'g', category: 'product', viewCount: 5}));
  await clips.doc('g2').set(clip({districtId: 'g', category: 'ad', createdAt: ts(T0 - 50 * H)}));
  await clips.doc('g3').set(clip({districtId: 'g', category: 'service',
    createdAt: ts(T0 - 3 * H), activatedAt: ts(T0 - 2 * H)}));
  await clips.doc('k1').set(clip({districtId: 'k', category: 'news'}));
  await clips.doc('p1').set(clip({districtId: 'g', status: 'pending'})); // лентада йўқ
  await clips.doc('sm1').set(clip({districtId: 'g', linkKind: 'sm_offer', productVideo: true})); // админ рухсатисиз — йўқ
  const r2 = fakeR2();
  let lastKeys = [];

  await check('B1 birinchi yurish (meta yo‘q) — to‘liq: barcha sahifalar yoziladi, R2 bir marta ro‘yxatlanadi, meta yoziladi', async () => {
    const {res} = await run(r2, T0);
    assert.deepStrictEqual([res.result, res.reason], ['rebuilt_full', 'no_meta']);
    // 2 туман × 3 таб = 6 ҳовуз, ҳар бири 1 саҳифа — v1 ва v2 (эга 2026-12-15) = 12; R2 бир марта рўйхатланади.
    assert.deepStrictEqual([res.districts, res.pools, res.pages, res.pagesWritten, r2.ops.list], [2, 6, 12, 12, 1]);
    const m = await meta();
    assert.strictEqual(m.v, tvFeed.FEED_META_VERSION);
    // Эга 2026-12-15: белги ҳужжати йўқ эди — builder ўзи яратди (seq 0) ва метага ёзди.
    assert.ok(typeof m.marker === 'string' && m.marker.startsWith('0|'), `builder белгини яратди: ${m.marker}`);
    assert.strictEqual((await realDb.doc('server_config/tv_feed_dirty').get()).data().seq, 0);
    lastKeys = Object.keys(m.pages).sort();
    assert.deepStrictEqual(lastKeys, [...r2.store.keys()].sort(), 'meta калитлари (`/`, `.`) бутун қайтди');
    assert.ok(lastKeys.includes('feed/v1/g/news/p1.json'));
    assert.strictEqual(m.nextBoundaryMs, T0 - 2 * H + 24 * H, 'g3 хизматнинг 24 соати');
    assert.strictEqual(m.lastFullAtMs, T0);
    const news = r2.store.get('feed/v1/g/news/p1.json');
    assert.deepStrictEqual(news.clips.map((c) => c.id), ['g3']);
    // all: янги хизмат (g3) йўқ, SM видео (sm1) ва pending (p1) йўқ; createdAt бўйича.
    assert.deepStrictEqual(r2.store.get('feed/v1/g/all/p1.json').clips.map((c) => c.id), ['g2', 'g1']);
    assert.deepStrictEqual(r2.store.get('feed/v1/k/market/p1.json').clips, [], 'бўш ҳовуз — 1 бўш саҳифа (аввалгидек)');
  });

  await check('B2 builder yaratgan belgi bilan ikkinchi yurish — skip (tv_clips SO‘RALMAYDI, R2’ga 0 amal)', async () => {
    r2.reset();
    const {res, calls} = await run(r2, T0 + 5 * 60000);
    assert.deepStrictEqual([res.result, res.reason], ['skipped_unchanged', 'unchanged']);
    assert.ok(!calls.includes('tv_clips'));
    assert.deepStrictEqual([r2.ops.put.length, r2.ops.list, r2.ops.del.length], [0, 0, 0]);
  });

  await check('B3 tegishli bo‘lmagan yozuv (pending klip, faqat playbackStats) — belgi oshmaydi', async () => {
    assert.strictEqual(await writeClip('p1', {title: 'x'}), 'irrelevant');
    assert.strictEqual(await writeClip('g1', {playbackStats: {views: 9}}), 'irrelevant');
    assert.strictEqual((await realDb.doc('server_config/tv_feed_dirty').get()).data().seq, 0);
  });

  await check('B4 sarlavha tahriri → belgi; keyingi yurish faqat o‘sha klip bor sahifalarni yozadi', async () => {
    assert.strictEqual(await writeClip('g1', {title: 'yangi'}), 'marked');
    r2.reset();
    const {res} = await run(r2, T0 + 10 * 60000);
    assert.deepStrictEqual([res.result, res.reason], ['rebuilt', 'clips_changed']);
    assert.deepStrictEqual(r2.ops.put.sort(), ['feed/v1/g/all/p1.json', 'feed/v2/g/all/p1.json'], 'g1 фақат g/all да');
    assert.strictEqual(r2.store.get('feed/v1/g/all/p1.json').clips.find((c) => c.id === 'g1').title, 'yangi');
    assert.strictEqual((await meta()).lastFullAtMs, T0, 'тўлиқ қуриш вақти ўзгармайди');
  });

  await check('B5 O‘ZGARISHSIZ ikkinchi yurish — skip: R2’ga 0 yozuv/0 ro‘yxat, tv_clips SO‘RALMAYDI, ~3 read', async () => {
    r2.reset();
    const before = await meta();
    const {res, calls} = await run(r2, T0 + 15 * 60000);
    assert.deepStrictEqual([res.result, res.reason, res.pagesWritten], ['skipped_unchanged', 'unchanged', 0]);
    assert.ok(!calls.includes('tv_clips'), `tv_clips o‘qilmasin: ${calls}`);
    assert.ok(res.readsEstimate <= 3, `reads ${res.readsEstimate}`);
    assert.deepStrictEqual([r2.ops.put.length, r2.ops.list, r2.ops.del.length], [0, 0, 0]);
    assert.strictEqual((await meta()).lastBuildAtMs, before.lastBuildAtMs, 'skip — meta yozilmaydi');
  });

  await check('B6 tv_clip_stats deltasi → 60 daqiqa ichida skip, keyin stats_changed; lentadagi son jamlangan', async () => {
    await realDb.doc('tv_clip_stats/g1').set({viewCount: 3});
    const m0 = await meta();
    // Хавфсизлик тўлиқ қуриши аралашмасин — катта интервал.
    const opts = {fullEveryMs: 48 * H};
    r2.reset();
    // Эга 2026-12-14: фақат статистика — охирги қуришдан 60 дақиқа ўтмагунча қайта қурилмайди.
    const early = await run(r2, m0.lastBuildAtMs + 20 * 60000, opts);
    assert.deepStrictEqual([early.res.result, r2.ops.put.length], ['skipped_unchanged', 0]);
    r2.reset();
    const at = m0.lastBuildAtMs + tvFeed.FEED_STATS_MIN_MS;
    const {res} = await run(r2, at, opts);
    assert.deepStrictEqual([res.result, res.reason], ['rebuilt', 'stats_changed']);
    assert.deepStrictEqual(r2.ops.put.sort(), ['feed/v1/g/all/p1.json', 'feed/v2/g/all/p1.json']);
    const g1 = r2.store.get('feed/v1/g/all/p1.json').clips.find((c) => c.id === 'g1');
    assert.deepStrictEqual([g1.viewCount, g1.statsMerged], [8, true]);
    r2.reset();
    assert.strictEqual((await run(r2, at + 5 * 60000, opts)).res.result, 'skipped_unchanged');
  });

  await check('B7 24 soat chegarasi — g3 news’dan all’ga o‘tadi (hujjat o‘zgarmagan)', async () => {
    const b = T0 - 2 * H + 24 * H;
    // Хавфсизлик тўлиқ қуриши ва штамп (эга 2026-12-19) аралашмасин — катта интервал.
    const quiet = {fullEveryMs: 48 * H, stampEveryMs: 48 * H};
    r2.reset();
    const pre = await run(r2, b - 1, quiet);
    assert.strictEqual(pre.res.result, 'skipped_unchanged');
    const {res} = await run(r2, b, quiet);
    assert.deepStrictEqual([res.result, res.reason], ['rebuilt', 'time_boundary']);
    assert.deepStrictEqual(r2.store.get('feed/v1/g/news/p1.json').clips.map((c) => c.id), []);
    assert.ok(r2.store.get('feed/v1/g/all/p1.json').clips.some((c) => c.id === 'g3'));
    assert.strictEqual((await meta()).nextBoundaryMs, null);
  });

  await check('B8 kunlik to‘liq qurish (Toshkent 04:00, ega 2026-12-19): hamma sahifa qayta yoziladi (builtAtMs yangilanadi)', async () => {
    const m0 = await meta();
    r2.reset();
    // Охирги тўлиқ қуриш T0 да (12-14 11:00 Тошкент); B7 — 22 соат кейин, 12-15 04:00 дан ўтган.
    assert.ok(m0.lastFullAtMs < tvFeed.feedDailyFullBoundaryMs(m0.lastBuildAtMs));
    const now = m0.lastBuildAtMs + 1000;
    const {res} = await run(r2, now);
    assert.deepStrictEqual([res.result, res.reason, res.pagesWritten, r2.ops.list], ['rebuilt_full', 'daily_full', 12, 1]);
    assert.ok([...r2.store.values()].every((p) => p.builtAtMs === now));
    assert.strictEqual((await meta()).lastFullAtMs, now);
  });

  await check('B9 R2 yozuv xatosi — meta yangilanmaydi, keyingi yurish qayta urinadi', async () => {
    const m0 = await meta();
    await writeClip('k1', {title: 'news2'});
    r2.failOn('feed/v1/k/all/p1.json');
    r2.reset();
    const now = m0.lastFullAtMs + 60000;
    const a = await run(r2, now);
    assert.deepStrictEqual([a.res.result, a.res.putFailed], ['partial_failed', 1]);
    assert.strictEqual((await meta()).lastBuildAtMs, m0.lastBuildAtMs, 'meta тегилмади');
    r2.failOn(null);
    r2.reset();
    const b = await run(r2, now + 60000);
    assert.deepStrictEqual([b.res.result, b.res.reason], ['rebuilt', 'clips_changed']);
    assert.ok(r2.ops.put.includes('feed/v1/k/all/p1.json'));
    r2.reset();
    assert.strictEqual((await run(r2, now + 120000)).res.result, 'skipped_unchanged');
  });

  await check('B10 tuman yo‘qoldi (k1 bloklandi) — k sahifalari R2’dan o‘chadi, boshqalar tegilmaydi', async () => {
    const m0 = await meta();
    assert.strictEqual(await writeClip('k1', {status: 'blocked'}), 'marked');
    r2.reset();
    const {res} = await run(r2, m0.lastBuildAtMs + 60000);
    assert.deepStrictEqual([res.result, res.pagesRemoved, res.districts], ['rebuilt', 6, 1]);
    assert.deepStrictEqual(r2.ops.del.sort(), ['feed/v1/k/all/p1.json', 'feed/v1/k/market/p1.json', 'feed/v1/k/news/p1.json',
      'feed/v2/k/all/p1.json', 'feed/v2/k/market/p1.json', 'feed/v2/k/news/p1.json']);
    assert.strictEqual(r2.ops.put.length, 0);
    assert.ok([...r2.store.keys()].every((k) => k.startsWith('feed/v1/g/') || k.startsWith('feed/v2/g/')));
  });

  await check('B11 belgi idempotent emas, lekin zararsiz: ikki marta oshirish — bitta qayta qurish, keyin skip', async () => {
    const m0 = await meta();
    await writeClip('g2', {title: 'ad2'});
    await writeClip('g2', {title: 'ad3'});
    r2.reset();
    const a = await run(r2, m0.lastBuildAtMs + 60000);
    assert.strictEqual(a.res.reason, 'clips_changed');
    r2.reset();
    const b = await run(r2, m0.lastBuildAtMs + 120000);
    assert.strictEqual(b.res.result, 'skipped_unchanged');
    assert.strictEqual(r2.ops.put.length, 0);
  });

  // ── Эга визиткаси лентада (эга 2026-12-15) ──
  const OWNER_A = '998912000001'; // мавжуд клиплар эгаси (g1, g2, g3)
  const OWNER_B = '998901234567'; // профил исми бўш → дўкон номи; клипда 9 хонали ёзилган
  const OWNER_C = '998913000003'; // профил ҳам, дўкон ҳам йўқ
  const profiles = realDb.collection('tv_public_profiles');

  await check('B12 skip yurishi — tv_public_profiles / tv_shops O‘QILMAYDI', async () => {
    await profiles.doc(OWNER_A).set({name: 'Ali Valiyev', photoUrl: 'https://p/ali.jpg'});
    const m0 = await meta();
    r2.reset();
    const {res, calls, gets} = await run(r2, m0.lastBuildAtMs + 60000);
    assert.strictEqual(res.result, 'skipped_unchanged');
    assert.ok(!calls.includes('tv_public_profiles') && !calls.includes('tv_shops'), `calls: ${calls}`);
    assert.deepStrictEqual([getsOf(gets, 'tv_public_profiles'), getsOf(gets, 'tv_shops')], [[], []]);
    assert.ok(res.readsEstimate <= 3, `reads ${res.readsEstimate}`);
  });

  await check('B13 qayta qurish — har ega profili BIR marta (bir nechta hovuz/tuman bo‘lsa ham), do‘kon faqat ismi bo‘shlarga; JSON’da faqat ommaviy maydonlar', async () => {
    await profiles.doc(OWNER_A).set({name: 'Ali Valiyev', photoUrl: 'https://p/ali.jpg',
      followerCount: 4, totalViewCount: 10, deletedViewCount: 1});
    await profiles.doc(OWNER_B).set({name: '  ', followerCount: 2});
    await realDb.collection('tv_shops').doc(OWNER_B).set({name: ' Bek Savdo ', phone: OWNER_B,
      pickupAddress: 'x'});
    // b1 — g/all + g/market (реклама); b2 — k/all (k тумани қайтади); c1 — g/all.
    await writeClip('b1', clip({ownerPhone: '90 123 45 67', districtId: 'g', category: 'ad',
      createdAt: ts(T0 - 60 * H)}));
    await writeClip('b2', clip({ownerPhone: OWNER_B, districtId: 'k', category: 'product'}));
    assert.strictEqual(await writeClip('c1', clip({ownerPhone: OWNER_C, districtId: 'g',
      category: 'product', createdAt: ts(T0 - 70 * H)})), 'marked');
    const m0 = await meta();
    r2.reset();
    const {res, gets} = await run(r2, m0.lastBuildAtMs + 60000);
    assert.deepStrictEqual([res.result, res.reason], ['rebuilt', 'clips_changed']);
    assert.deepStrictEqual(getsOf(gets, 'tv_public_profiles'),
        [OWNER_B, OWNER_A, OWNER_C].map((id) => `tv_public_profiles/${id}`), 'ҳар эга бир марта');
    assert.deepStrictEqual(getsOf(gets, 'tv_shops'),
        [OWNER_B, OWNER_C].map((id) => `tv_shops/${id}`), 'дўкон — фақат исми бўш/профили йўқ эгалар');
    assert.deepStrictEqual([res.owners, res.ownerReads, res.ownerShopReads, res.ownerReadFailed], [3, 3, 2, 0]);

    const byId = new Map(allFeedClips(r2).map((c) => [c.id, c]));
    const pick = (c) => [c.ownerPublicName, c.ownerShopName, c.ownerPhotoUrl];
    assert.deepStrictEqual(pick(byId.get('g1')), ['Ali Valiyev', undefined, 'https://p/ali.jpg']);
    assert.deepStrictEqual(pick(byId.get('b1')), ['', 'Bek Savdo', undefined]);
    assert.deepStrictEqual(pick(byId.get('b2')), ['', 'Bek Savdo', undefined]);
    assert.deepStrictEqual(pick(byId.get('c1')), ['', '', undefined]);
    // b1 икки ҳовузда (g/all, g/market) — иккаласида ҳам бир хил визитка (профил барибир бир марта ўқилди).
    assert.deepStrictEqual(r2.store.get('feed/v1/g/market/p1.json').clips.map((c) => [c.id, c.ownerShopName]),
        [['g2', undefined], ['b1', 'Bek Savdo']]);
    assert.strictEqual(r2.store.get('feed/v1/g/all/p1.json').clips.find((c) => c.id === 'b1').ownerShopName,
        'Bek Savdo');
    const allowed = new Set([...tvFeed.FEED_FIELDS, ...tvFeed.FEED_OWNER_FIELDS, 'id', 'createdAtMs', 'activatedAtMs',
      'ownerUid']); // ownerUid — фақат v2 (эга 2026-12-15)
    for (const c of allFeedClips(r2)) {
      const extra = Object.keys(c).filter((k) => !allowed.has(k));
      assert.deepStrictEqual(extra, [], `${c.id}: рухсатсиз калит`);
    }
    const text = JSON.stringify([...r2.store.values()]);
    for (const leak of ['followerCount', 'totalViewCount', 'deletedViewCount', 'pickupAddress']) {
      assert.ok(!text.includes(leak), `лентада ${leak} бор`);
    }
  });

  await check('B14 profil o‘zgarishi (trigger yo‘q): belgi oshmaydi → skip; keyingi to‘liq qurishda yangi rasm', async () => {
    await profiles.doc(OWNER_A).update({photoUrl: 'https://p/ali2.jpg'});
    const m0 = await meta();
    r2.reset();
    const a = await run(r2, m0.lastBuildAtMs + 60000);
    assert.strictEqual(a.res.result, 'skipped_unchanged');
    assert.strictEqual(r2.store.get('feed/v1/g/all/p1.json').clips.find((c) => c.id === 'g1').ownerPhotoUrl,
        'https://p/ali.jpg', 'eski rasm — to‘liq qurishgacha (qabul qilingan eskirish)');
    r2.reset();
    // Эга 2026-12-19: навбатдаги тўлиқ қуриш — эртанги Тошкент 04:00.
    const b = await run(r2, tvFeed.feedDailyFullBoundaryMs(m0.lastFullAtMs) + 24 * H);
    assert.deepStrictEqual([b.res.result, b.res.reason], ['rebuilt_full', 'daily_full']);
    assert.strictEqual(getsOf(b.gets, 'tv_public_profiles').length, 3, 'to‘liq qurishda ham har ega bir marta');
    assert.strictEqual(r2.store.get('feed/v1/g/all/p1.json').clips.find((c) => c.id === 'g1').ownerPhotoUrl,
        'https://p/ali2.jpg');
  });

  await check('B15 profil o‘qish xatosi — lenta baribir quriladi, vizitkasiz (ilova o‘zi o‘qiydi); keyingi qayta qurishda tiklanadi', async () => {
    await writeClip('c1', {title: 'c1-2'});
    const m0 = await meta();
    r2.reset();
    const a = await run(r2, m0.lastBuildAtMs + 60000, {}, {failGetAll: 'tv_public_profiles'});
    assert.deepStrictEqual([a.res.result, a.res.ownerReadFailed, a.res.owners, a.res.putFailed],
        ['rebuilt', 3, 0, 0]);
    assert.deepStrictEqual(getsOf(a.gets, 'tv_shops'), [], 'профил ўқилмаса дўкон ҳам ўқилмайди');
    assert.ok(allFeedClips(r2).every((c) => !('ownerPublicName' in c) && !('ownerPhotoUrl' in c)));
    await writeClip('c1', {title: 'c1-3'});
    r2.reset();
    const b = await run(r2, m0.lastBuildAtMs + 120000);
    assert.deepStrictEqual([b.res.result, b.res.ownerReadFailed], ['rebuilt', 0]);
    assert.strictEqual(allFeedClips(r2).find((c) => c.id === 'g1').ownerPublicName, 'Ali Valiyev');
  });

  await check('B16 PII: profil ismi telefon raqami — lentaga YOZILMAYDI, do‘kon nomi o‘qiladi (ilova natijasi avvalgidek)', async () => {
    await profiles.doc(OWNER_A).set({name: '+998 91 200-00-01', photoUrl: 'https://p/ali2.jpg'});
    await realDb.collection('tv_shops').doc(OWNER_A).set({name: 'A Savdo'});
    await writeClip('g1', {title: 'g1-pii'});
    const m0 = await meta();
    r2.reset();
    const {res, gets} = await run(r2, m0.lastBuildAtMs + 60000);
    assert.deepStrictEqual([res.result, res.reason], ['rebuilt', 'clips_changed']);
    assert.ok(getsOf(gets, 'tv_shops').includes(`tv_shops/${OWNER_A}`), 'исм «бўш» — дўкон ўқилади');
    const g1 = allFeedClips(r2).find((c) => c.id === 'g1');
    assert.deepStrictEqual([g1.ownerPublicName, g1.ownerShopName], ['', 'A Savdo']);
    const text = JSON.stringify([...r2.store.values()].map((p) => p.clips.map((c) =>
      [c.ownerPublicName, c.ownerShopName])));
    assert.ok(!/200-00-01|912000001/.test(text), 'визитка майдонларида телефон йўқ');
  });

  // ── Телефонсиз лента v2 (эга 2026-12-15 «ҳа, қил») ──
  const fb = (p) => 'https://firebasestorage.googleapis.com/v0/b/master-taxi-gurlan.firebasestorage.app/o/' +
    `${encodeURIComponent(p)}?alt=media&token=1b2c3d4e-0000-4a4a-8b8b-123456789012`;
  const R2 = 'https://video.ava-uz.com/processed/v2aClipIdAbCdEfGhIj/mvp0ot0g';
  const ALL_OWNERS = [OWNER_A, OWNER_B, OWNER_C];
  const v2Pages = () => [...r2.store.entries()].filter(([k]) => k.startsWith('feed/v2/'));

  await check('B17 v2: har hovuz v1 VA v2; v2’da egasining raqami HECH QAYERDA yo‘q (URL ichida ham), ownerUid bor; v1 o‘zgarmagan', async () => {
    fakeAuth.uids = new Map([[OWNER_A, 'uidA000000000000000000000001'], [OWNER_B, 'uidB000000000000000000000002']]);
    fakeAuth.calls = 0;
    await profiles.doc(OWNER_A).set({name: 'Ali Valiyev', photoUrl: fb(`tv_profile/${OWNER_A}/avatar_1_ab.jpg`)});
    await writeClip('v2a', clip({ownerPhone: OWNER_A, districtId: 'g', category: 'product',
      createdAt: ts(T0 - 80 * H),
      videoUrl: fb(`tv_clips/${OWNER_A}/1734264000000_abcd1234.mp4`),
      posterUrl: fb(`tv_clips/${OWNER_A}/poster_1734264000000_abcd1234.jpg`),
      hlsUrl: `${R2}/master.m3u8`, videoVariants: {'720p': `${R2}/720p.mp4`, '360p': `${R2}/360p.mp4`}}));
    // Эски клип: HLS/вариант йўқ, хом файл телефонли — v1'да бор, v2'да ЙЎҚ (ижро манбаи йўқ).
    await writeClip('v2old', clip({ownerPhone: OWNER_B, districtId: 'g', category: 'product',
      createdAt: ts(T0 - 90 * H), videoUrl: fb(`tv_clips/${OWNER_B}/1700000000000_old.mp4`)}));
    const m0 = await meta();
    r2.reset();
    const {res} = await run(r2, m0.lastBuildAtMs + 60000);
    assert.deepStrictEqual([res.result, res.ownerUids, res.ownerUidFailed, res.v2Dropped], ['rebuilt', 2, 0, 1]);
    assert.strictEqual(fakeAuth.calls, 1, 'Auth — битта getUsers (≤100 эга)');
    const v1all = r2.store.get('feed/v1/g/all/p1.json');
    const v2all = r2.store.get('feed/v2/g/all/p1.json');
    assert.strictEqual(v2all.v, 'v2');
    const a1 = v1all.clips.find((c) => c.id === 'v2a');
    const a2 = v2all.clips.find((c) => c.id === 'v2a');
    assert.ok(a1.ownerPhone === OWNER_A && a1.videoUrl && a1.posterUrl, 'v1 — эски иловалар учун ўзгаришсиз');
    assert.ok(v1all.clips.some((c) => c.id === 'v2old') && !v2all.clips.some((c) => c.id === 'v2old'));
    assert.deepStrictEqual([a2.ownerUid, 'ownerPhone' in a2, 'videoUrl' in a2, 'posterUrl' in a2, 'ownerPhotoUrl' in a2,
      a2.hlsUrl, a2.ownerPublicName], ['uidA000000000000000000000001', false, false, false, false, `${R2}/master.m3u8`,
      'Ali Valiyev']);
    assert.ok(v2all.clips.filter((c) => c.ownerUid === undefined).every((c) => c.id === 'c1'),
      'uid топилмаган эга (C) — ownerUid йўқ');
    for (const [k, page] of v2Pages()) {
      assert.deepStrictEqual(tvFeed.feedJsonPhoneLeaks(page, ALL_OWNERS), [], `${k}: телефон бор`);
      const runs = JSON.stringify(page).match(/\d{9,}/g) || [];
      assert.ok(!runs.some((r) => ALL_OWNERS.some((p) => r.includes(p.slice(-9)))), `${k}: 9+ рақам эга рақами`);
    }
    assert.ok(tvFeed.feedJsonPhoneLeaks(v1all, ALL_OWNERS).length > 0, 'текширувчи v1 даги рақамни топади');
    const m = await meta();
    assert.ok(Object.keys(m.pages).some((k) => k.startsWith('feed/v2/')), 'метада v2 калитлари');
    assert.deepStrictEqual(keysOf(Object.keys(m.pages), 'v2').map((k) => k.replace('/v2/', '/v1/')),
        keysOf(Object.keys(m.pages), 'v1'), 'v1 ва v2 бир хил ҳовузлар/саҳифалар');
  });

  await check('B18 v2: Auth xatosi — lenta baribir yoziladi (v2 ownerUid’siz, telefonsiz), keyingi yurishda tiklanadi', async () => {
    fakeAuth.fail = true;
    await writeClip('v2a', {title: 'auth-down'});
    const m0 = await meta();
    r2.reset();
    const a = await run(r2, m0.lastBuildAtMs + 60000);
    assert.deepStrictEqual([a.res.result, a.res.putFailed, a.res.ownerUids, a.res.ownerUidFailed > 0],
        ['rebuilt', 0, 0, true]);
    const a2 = r2.store.get('feed/v2/g/all/p1.json').clips.find((c) => c.id === 'v2a');
    assert.ok(a2.title === 'auth-down' && !('ownerUid' in a2) && !('ownerPhone' in a2));
    for (const [k, page] of v2Pages()) assert.deepStrictEqual(tvFeed.feedJsonPhoneLeaks(page, ALL_OWNERS), [], k);
    fakeAuth.fail = false;
    await writeClip('v2a', {title: 'auth-up'});
    r2.reset();
    const b = await run(r2, m0.lastBuildAtMs + 120000);
    assert.strictEqual(b.res.ownerUidFailed, 0);
    assert.strictEqual(r2.store.get('feed/v2/g/all/p1.json').clips.find((c) => c.id === 'v2a').ownerUid,
        'uidA000000000000000000000001');
  });

  await check('B19 meta v1 (eski deploy) — birinchi yurish TO‘LIQ: v2 darhol yoziladi (soatlik kutmasdan)', async () => {
    const m0 = await meta();
    await realDb.doc('server_config/tv_feed_meta').set({...m0, v: 1, pages: Object.fromEntries(
        Object.entries(m0.pages).filter(([k]) => k.startsWith('feed/v1/')))});
    for (const k of [...r2.store.keys()]) if (k.startsWith('feed/v2/')) r2.store.delete(k);
    r2.reset();
    const {res} = await run(r2, m0.lastBuildAtMs + 60000);
    assert.deepStrictEqual([res.result, res.reason], ['rebuilt_full', 'no_meta']);
    assert.ok(v2Pages().length > 0 && v2Pages().length === [...r2.store.keys()].filter((k) => k.startsWith('feed/v1/')).length);
  });

  // ── A2-03 (эга 2026-12-19 «розиман тузат»): `tv_clip_stats` фақат таъсир қила оладиган юришда ўқилади ──
  const statsDocs = async () => (await realDb.collection('tv_clip_stats').get()).size;
  const activeClips = async () => (await clips.where('status', '==', 'active').get()).size;
  const noFull = {fullEveryMs: 48 * H};

  await check('B20 skip (60 daqiqa ichida, stats bor) — ROPPA-ROSA 2 read: belgi + meta; tv_clip_stats SO‘RALMAYDI', async () => {
    const m0 = await meta();
    await realDb.doc('tv_clip_stats/g1').set({viewCount: 50});
    r2.reset();
    const r = await run(r2, m0.lastBuildAtMs + 5 * 60000);
    assert.deepStrictEqual([r.res.result, r.res.reason, r.res.statsRead], ['skipped_unchanged', 'unchanged', false]);
    assert.deepStrictEqual([r.reads, r.res.readsEstimate, readsOf('server_config')], [2, 2, 2]);
    assert.deepStrictEqual([...r.byCol], [['server_config', 2]]);
    assert.ok(!r.calls.includes('tv_clip_stats') && !r.calls.includes('tv_clips'), `calls: ${r.calls}`);
    assert.deepStrictEqual([r2.ops.put.length, r2.ops.list, r2.ops.del.length], [0, 0, 0]);
  });

  await check('B21 60 daqiqa o‘tdi — stats o‘qiladi va solishtiriladi: o‘zgargan bo‘lsa stats_changed, son jamlangan', async () => {
    const m0 = await meta();
    r2.reset();
    const r = await run(r2, m0.lastBuildAtMs + tvFeed.FEED_STATS_MIN_MS, noFull);
    assert.deepStrictEqual([r.res.result, r.res.reason], ['rebuilt', 'stats_changed']);
    const [s, a] = [await statsDocs(), await activeClips()];
    assert.deepStrictEqual([r.byCol.get('tv_clip_stats'), r.byCol.get('tv_clips')], [s, a], 'stats va klip — bir martadan');
    assert.strictEqual(r.reads, r.res.readsEstimate, 'log readsEstimate = haqiqiy hisob');
    const g1 = allFeedClips(r2).find((c) => c.id === 'g1');
    assert.strictEqual(g1.viewCount, 5 + 50);
    assert.deepStrictEqual(r2.ops.put.sort(), ['feed/v1/g/all/p1.json', 'feed/v2/g/all/p1.json'], 'faqat g1 sahifalari');
  });

  await check('B22 60 daqiqa o‘tdi, stats O‘ZGARMAGAN — skip: 2 + stats read, tekshiruv vaqti yoziladi; keyingi 60 daqiqa — yana 2 read', async () => {
    const m0 = await meta();
    r2.reset();
    const t = m0.lastBuildAtMs + tvFeed.FEED_STATS_MIN_MS + 1;
    const r = await run(r2, t, noFull);
    assert.deepStrictEqual([r.res.result, r.res.statsRead], ['skipped_unchanged', true]);
    assert.deepStrictEqual([r.reads, readsOf('tv_clips')], [2 + await statsDocs(), 0]);
    assert.strictEqual(r2.ops.put.length, 0);
    const m1 = await meta();
    assert.strictEqual(m1.statsCheckedAtMs, t);
    assert.deepStrictEqual({...m1, statsCheckedAtMs: undefined, updatedAt: null}, {...m0, statsCheckedAtMs: undefined,
      updatedAt: null}, 'boshqa meta maydonlari tegilmadi');
    // Avval (A2-03 gacha) shu yerdan boshlab HAR 5 daqiqalik yurish butun stats’ni qayta o‘qirdi.
    const next = await run(r2, t + 5 * 60000, noFull);
    assert.deepStrictEqual([next.res.result, next.res.statsRead, next.reads], ['skipped_unchanged', false, 2]);
    // Tekshiruvdan keyin stats o‘zgarsa — keyingi tekshiruvda (≤ 60 daqiqa) ko‘rinadi.
    await realDb.doc('tv_clip_stats/g1').set({viewCount: 51});
    assert.strictEqual((await run(r2, t + 30 * 60000, noFull)).res.result, 'skipped_unchanged');
    const due = await run(r2, t + tvFeed.FEED_STATS_MIN_MS, noFull);
    assert.deepStrictEqual([due.res.result, due.res.reason], ['rebuilt', 'stats_changed']);
    assert.strictEqual(allFeedClips(r2).find((c) => c.id === 'g1').viewCount, 5 + 51);
    assert.ok(!('statsCheckedAtMs' in (await meta())), 'qayta qurishda maydon tushib qoladi');
  });

  await check('B23 klip O‘CHIRILDI — keyingi yurish (60 daqiqa ichida ham) uni barcha sahifa/metadan olib tashlaydi', async () => {
    const m0 = await meta();
    assert.ok(allFeedClips(r2).some((c) => c.id === 'g2'), 'oldin lentada');
    assert.strictEqual(await writeClip('g2', null, {del: true}), 'marked');
    r2.reset();
    const r = await run(r2, m0.lastBuildAtMs + 60000, noFull);
    assert.deepStrictEqual([r.res.result, r.res.reason, r.res.putFailed], ['rebuilt', 'clips_changed', 0]);
    assert.ok(!allFeedClips(r2).some((c) => c.id === 'g2'), 'R2’da g2 yo‘q');
    assert.ok(r2.ops.put.includes('feed/v1/g/market/p1.json') && r2.ops.put.includes('feed/v2/g/market/p1.json'));
    assert.strictEqual((await meta()).marker, build.markerToken(await realDb.doc('server_config/tv_feed_dirty').get()));
    r2.reset();
    assert.strictEqual((await run(r2, m0.lastBuildAtMs + 120000, noFull)).res.result, 'skipped_unchanged');
  });

  /** R2 мазмуни `builtAtMs`сиз (тўлиқ ва инкрементал натижасини солиштириш учун). */
  const contentOf = (r2x) => JSON.stringify([...r2x.store.entries()].sort(([a], [b]) => (a < b ? -1 : 1))
      .map(([k, p]) => [k, {...p, builtAtMs: 0}]));

  await check('B24 to‘liq qurish natijasi = inkremental natija (sahifa xeshlari va R2 mazmuni bir xil)', async () => {
    const m0 = await meta();
    const before = contentOf(r2);
    r2.reset();
    const r = await run(r2, m0.lastBuildAtMs + 60000, {fullEveryMs: 1});
    assert.deepStrictEqual([r.res.result, r.res.reason], ['rebuilt_full', 'safety_interval']);
    assert.strictEqual(r.res.pagesWritten, Object.keys(m0.pages).length, 'to‘liq — hammasi qayta yoziladi');
    assert.deepStrictEqual((await meta()).pages, m0.pages, 'xeshlar bir xil');
    assert.strictEqual(contentOf(r2), before, 'mazmun bir xil (builtAtMs’dan tashqari)');
  });

  await check('B25 ikki yurish BIR VAQTDA (o‘zgarishdan keyin) — ikkalasi xatosiz, natija bitta yurishnikiga teng, keyin skip', async () => {
    await writeClip('g1', {title: 'parallel'});
    const m0 = await meta();
    r2.reset();
    const now = m0.lastBuildAtMs + 60000;
    const [a, b] = await Promise.all([run(r2, now, noFull), run(r2, now, noFull)]);
    assert.deepStrictEqual([a.res.result, b.res.result, a.res.putFailed, b.res.putFailed],
        ['rebuilt', 'rebuilt', 0, 0]);
    const par = contentOf(r2);
    const parMeta = await meta();
    assert.ok(allFeedClips(r2).filter((c) => c.id === 'g1').every((c) => c.title === 'parallel'));
    // Шу маълумотдан ЯККА тўлиқ қуриш — айни натижа.
    r2.reset();
    await run(r2, now + 1, {fullEveryMs: 1});
    assert.strictEqual(contentOf(r2), par);
    assert.deepStrictEqual((await meta()).pages, parMeta.pages);
    r2.reset();
    const c = await run(r2, now + 2 * 60000, noFull);
    assert.deepStrictEqual([c.res.result, c.reads], ['skipped_unchanged', 2]);
  });

  // ── Kunlik to‘liq qurish + shtamp (ega 2026-12-19 «кўчир, бу мени талабим») ──
  const noTs = (p) => JSON.stringify(p).replace(/"builtAtMs":\d+/, '"builtAtMs":0');
  const stampBase = (m) => Number(m.lastStampAtMs) || Number(m.lastFullAtMs);

  await check('B27 shtamp (4 soat, o‘zgarish yo‘q): tv_clips/egalar O‘QILMAYDI; har sahifa 1 GET + 1 PUT; mazmun bayt-bayt bir xil, faqat builtAtMs yangi; idempotent', async () => {
    const m0 = await meta();
    const t = stampBase(m0) + tvFeed.FEED_STAMP_EVERY_MS;
    assert.ok(t < tvFeed.feedDailyFullBoundaryMs(m0.lastFullAtMs) + 24 * H, 'kunlik chegaradan oldin');
    const before = new Map([...r2.store].map(([k, p]) => [k, noTs(p)]));
    const n = Object.keys(m0.pages).length;
    r2.reset();
    const r = await run(r2, t);
    assert.deepStrictEqual([r.res.result, r.res.reason, r.res.pagesStamped, r.res.r2Gets, r.res.r2Puts],
        ['stamped', 'stamp_due', n, n, n]);
    assert.deepStrictEqual([r2.ops.get.length, r2.ops.put.length, r2.ops.list, r2.ops.del.length], [n, n, 0, 0]);
    // Охирги қуришдан 4 соат — статистика ҳам текширилди (ўзгармаган); клип/эга/дўкон ЎҚИЛМАДИ.
    assert.deepStrictEqual([readsOf('tv_clips'), readsOf('tv_public_profiles'), readsOf('tv_shops')], [0, 0, 0]);
    assert.strictEqual(r.reads, 2 + readsOf('tv_clip_stats'));
    for (const [k, p] of r2.store) {
      assert.strictEqual(p.builtAtMs, t, `${k} builtAtMs`);
      assert.strictEqual(noTs(p), before.get(k), `${k}: mazmun o‘zgardi`);
    }
    const m1 = await meta();
    assert.deepStrictEqual([m1.lastStampAtMs, m1.lastBuildAtMs, m1.lastFullAtMs, m1.statsCheckedAtMs],
        [t, m0.lastBuildAtMs, m0.lastFullAtMs, t]);
    assert.deepStrictEqual(m1.pages, m0.pages, 'xeshlar o‘zgarmadi');
    // Такрор (идемпотент): айни вақт билан яна — ҳамма саҳифа мос, мазмун айни.
    const snap1 = JSON.stringify([...r2.store]);
    const again = await build.stampFeedPages(r2, m1, t, quietLog);
    assert.deepStrictEqual([again.stamped, again.mismatched, again.getFailed, again.putFailed], [n, 0, 0, 0]);
    assert.strictEqual(JSON.stringify([...r2.store]), snap1);
    r2.reset();
    const next = await run(r2, t + 5 * 60000);
    assert.deepStrictEqual([next.res.result, next.reads, r2.ops.get.length], ['skipped_unchanged', 2, 0]);
  });

  await check('B28 shtamp: R2’da sahifa YO‘Q (yoki mazmuni meta xeshiga mos emas) — Firestore’dan majburiy qayta qurish, sahifa tiklanadi', async () => {
    const m0 = await meta();
    const t = stampBase(m0) + tvFeed.FEED_STAMP_EVERY_MS;
    const keys = Object.keys(m0.pages).sort();
    r2.store.delete(keys[0]);
    const bad = r2.store.get(keys[1]);
    r2.store.set(keys[1], {...bad, clips: []});
    r2.reset();
    const r = await run(r2, t);
    assert.deepStrictEqual([r.res.result, r.res.reason, r.res.stamped, r.res.putFailed],
        ['rebuilt', 'stamp_fallback', true, 0]);
    assert.ok(readsOf('tv_clips') > 0, 'Firestore’dan qayta qurildi');
    assert.deepStrictEqual([r2.ops.get.length, r2.ops.put.length], [keys.length, keys.length],
        'shtamp hech narsa yozmadi (avval hammasi tekshirildi), qayta qurish — hamma sahifa');
    assert.ok(r2.store.has(keys[0]) && tvFeed.feedPageHash(r2.store.get(keys[1])) === m0.pages[keys[1]]);
    assert.ok([...r2.store.values()].every((p) => p.builtAtMs === t));
    assert.strictEqual((await meta()).lastStampAtMs, t);
  });

  await check('B29 shtamp: R2 GET/PUT xatosi — stamp_partial_failed, lastStampAtMs YOZILMAYDI; keyingi tik qayta urinadi va o‘tadi', async () => {
    const m0 = await meta();
    const t = stampBase(m0) + tvFeed.FEED_STAMP_EVERY_MS;
    const keys = Object.keys(m0.pages).sort();
    r2.failGetOn(keys[0]);
    r2.failOn(keys[1]);
    r2.reset();
    const a = await run(r2, t);
    assert.deepStrictEqual([a.res.result, a.res.getFailed, a.res.putFailed], ['stamp_partial_failed', 1, 1]);
    assert.strictEqual((await meta()).lastStampAtMs, m0.lastStampAtMs);
    r2.failGetOn(null);
    r2.failOn(null);
    r2.reset();
    const b = await run(r2, t + 5 * 60000);
    assert.deepStrictEqual([b.res.result, b.res.pagesStamped], ['stamped', keys.length]);
    assert.ok([...r2.store.values()].every((p) => p.builtAtMs === t + 5 * 60000));
    assert.strictEqual((await meta()).lastStampAtMs, t + 5 * 60000);
  });

  await check('B30 26 soat (5 daqiqalik tiklar, klip va stats o‘zgarib turadi): ilovaning 6 soatlik tekshiruvi HECH QACHON eskirgan sahifa ko‘rmaydi; kuniga 1 ta to‘liq qurish — 04:00 Toshkent tikida', async () => {
    const m0 = await meta();
    const tick = 5 * 60000;
    const start = Math.ceil((m0.lastBuildAtMs + tick) / tick) * tick;
    const ids = (await clips.where('status', '==', 'active').get()).docs.map((d) => d.id).sort();
    const tally = new Map();
    let maxAge = 0;
    let fullAt = null;
    let reads24 = 0;
    const r2ops = {get: 0, put: 0, list: 0, del: 0};
    for (let k = 0; k < 26 * 12; k++) {
      const now = start + k * tick;
      if (k % 7 === 3) await writeClip(ids[k % ids.length], {title: `t${k}`}); // бир клип ўзгаради
      if (k % 12 === 5) await realDb.doc('tv_clip_stats/g1').set({viewCount: 100 + k}); // соатига кўриш
      r2.reset();
      const r = await run(r2, now);
      const key = r.res.stamped ? `${r.res.result}+stamp` : r.res.result;
      tally.set(key, (tally.get(key) || 0) + 1);
      if (r.res.result === 'rebuilt_full') fullAt = now;
      if (k < 288) {
        reads24 += r.reads;
        r2ops.get += r2.ops.get.length;
        r2ops.put += r2.ops.put.length;
        r2ops.list += r2.ops.list;
        r2ops.del += r2.ops.del.length;
      }
      // Илова кейинги тикгача (энг ёмон лаҳза) ҳар саҳифани текширади — v1 ҳам, v2 ҳам.
      for (const [pk, p] of r2.store) {
        const age = now + tick - 1 - p.builtAtMs;
        maxAge = Math.max(maxAge, age);
        assert.ok(age < tvFeed.FEED_CLIENT_MAX_AGE_MS, `${pk}: ${Math.round(age / 60000)} daqiqa eski (k=${k})`);
      }
    }
    console.log(`      26 SOAT: ${JSON.stringify(Object.fromEntries(tally))}; eng eski sahifa ${Math.round(maxAge / 60000)} daqiqa; ` +
      `24 soatda Firestore read=${reads24}, R2 ${JSON.stringify(r2ops)}`);
    assert.strictEqual(tally.get('rebuilt_full'), 1, 'kuniga bitta to‘liq qurish');
    assert.strictEqual((fullAt + tvFeed.FEED_TZ_OFFSET_MS) % (24 * H) < 5 * 60000 + 4 * H &&
      (fullAt + tvFeed.FEED_TZ_OFFSET_MS) % (24 * H) >= 4 * H, true, '04:00–04:05 Toshkent');
    assert.ok(maxAge <= tvFeed.FEED_STAMP_EVERY_MS + 2 * tick, `eng eski ${maxAge}`);
  });

  // ── O‘lchov: 313 faol klip (har biri stats bilan — eng yomon holat), 10 tuman, 31 ega ──
  await check('B26 o‘lchov 313 klip: skip = 2 read (avval 2 + 313); stats vaqti = 2 + 313; qayta qurish = 2 + 313 + 313 + 31', async () => {
    await clearEmulator();
    const N = 313;
    const OWNERS = 31;
    const owner = (i) => `998912${100000 + (i % OWNERS)}`;
    let batch = realDb.batch();
    for (let i = 0; i < N; i++) {
      batch.set(clips.doc(`m${String(i).padStart(4, '0')}`), clip({ownerPhone: owner(i), districtId: `d${i % 10}`,
        category: ['product', 'ad', 'news'][i % 3], createdAt: ts(T0 - (i + 30) * H), viewCount: i}));
      batch.set(realDb.doc(`tv_clip_stats/m${String(i).padStart(4, '0')}`), {viewCount: 1, likeCount: 0});
      if (i < OWNERS) batch.set(profiles.doc(owner(i)), {name: `Ega ${i}`});
      if ((i + 1) % 150 === 0) {
        await batch.commit();
        batch = realDb.batch();
      }
    }
    await batch.commit();
    const r2m = fakeR2();
    const full = await run(r2m, T0);
    const skip = await run(r2m, T0 + 5 * 60000);
    const due = await run(r2m, T0 + tvFeed.FEED_STATS_MIN_MS, noFull);
    await realDb.doc('tv_clip_stats/m0007').set({viewCount: 2, likeCount: 0});
    const changed = await run(r2m, T0 + tvFeed.FEED_STATS_MIN_MS + 5 * 60000, noFull); // 60 дақ ичида — skip
    const rebuild = await run(r2m, T0 + 2 * tvFeed.FEED_STATS_MIN_MS, noFull);
    console.log(`      O‘LCHOV N=${N}: full=${full.reads} skip=${skip.reads} statsDue=${due.reads} ` +
      `changedWithin60=${changed.reads} statsRebuild=${rebuild.reads} (${JSON.stringify([...rebuild.byCol])})`);
    assert.deepStrictEqual([full.res.result, skip.res.result, due.res.result, changed.res.result, rebuild.res.reason],
        ['rebuilt_full', 'skipped_unchanged', 'skipped_unchanged', 'skipped_unchanged', 'stats_changed']);
    assert.deepStrictEqual([skip.reads, due.reads, changed.reads], [2, 2 + N, 2]);
    assert.deepStrictEqual([rebuild.byCol.get('server_config'), rebuild.byCol.get('tv_clip_stats'),
      rebuild.byCol.get('tv_clips'), rebuild.byCol.get('tv_public_profiles'), rebuild.byCol.get('tv_shops') || 0],
    [2, N, N, OWNERS, 0]);
    assert.strictEqual(rebuild.reads, 2 + N + N + OWNERS);
    // Биринчи юриш: белги ҳужжати йўқ эди — builder уни яратиб қайта ўқийди (+1).
    assert.strictEqual(full.reads, 3 + N + N + OWNERS);
    const m7 = [...r2m.store.values()].flatMap((p) => p.clips).find((c) => c.id === 'm0007');
    assert.strictEqual(m7.viewCount, 7 + 2);
  });

  const failed = results.filter((r) => !r).length;
  console.log(`\n${results.length - failed}/${results.length} tv_feed_build CF checks passed.`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => {
  console.error('FATAL', e);
  process.exit(1);
});
