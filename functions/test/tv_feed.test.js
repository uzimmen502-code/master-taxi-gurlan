/**
 * Lenta JSON builderining SOF qismi — `functions/tv_feed.js`.
 * Firestore ham, R2 ham kerak emas.
 *
 * Ishlatish (functions/ ichidan):
 *   npm run test:tv-feed
 */
'use strict';
const {
  FEED_PAGE_SIZE,
  FEED_MAX_CLIPS,
  FEED_TABS,
  feedPoolPrefix,
  feedPageKey,
  clipToFeedJson,
  FEED_FIELDS,
  FEED_OWNER_FIELDS,
  feedOwnerId,
  feedOwnerNeedsShop,
  feedOwnerCard,
  feedOwnerIdsOf,
  withFeedOwner,
  clipMatchesTab,
  isFeedPlayable,
  isFeedEligible,
  buildFeedPages,
  clipsForFeedTab,
  FEED_DAILY_FULL_HOUR,
  FEED_TZ_OFFSET_MS,
  FEED_CLIENT_MAX_AGE_MS,
  FEED_STAMP_EVERY_MS,
  FEED_STATS_MIN_MS,
  feedDailyFullBoundaryMs,
  feedFullDue,
  feedStampDue,
  FEED_META_VERSION,
  feedClipChangeRelevant,
  feedStatsSignature,
  feedPageHash,
  nextFeedBoundaryMs,
  decideFeedRun,
  feedStatsDue,
  decideFeedRunWithoutStats,
  planFeedWrites,
} = require('../tv_feed');

const results = [];
function check(name, pass) {
  results.push({name, pass});
  console.log(`${pass ? '  ok  ' : ' FAIL '} ${name}`);
}

function testKeys() {
  check('prefiks shakli',
      feedPoolPrefix('gurlan', 'all') === 'feed/v1/gurlan/all');
  check('sahifa kaliti',
      feedPageKey('gurlan', 'news', 3) === 'feed/v1/gurlan/news/p3.json');
  check('versiya yo‘lda bor',
      feedPageKey('x', 'all', 1).startsWith('feed/v1/'));
}

function testTabs() {
  const clip = (c) => ({category: c});
  check('all tabi hamma kategoriyani oladi',
      clipMatchesTab(clip('product'), FEED_TABS.all) &&
      clipMatchesTab(clip('news'), FEED_TABS.all) &&
      clipMatchesTab(clip('ad'), FEED_TABS.all));
  check('news tabi faqat news',
      clipMatchesTab(clip('news'), FEED_TABS.news) &&
      !clipMatchesTab(clip('product'), FEED_TABS.news));
  check('market tabi faqat ad (ega 2026-11-19: pullik reklama)',
      !clipMatchesTab(clip('product'), FEED_TABS.market) &&
      !clipMatchesTab(clip('service'), FEED_TABS.market) &&
      clipMatchesTab(clip('ad'), FEED_TABS.market) &&
      !clipMatchesTab(clip('news'), FEED_TABS.market));
  check('kategoriyasiz klip market tabiga tushmaydi',
      !clipMatchesTab({}, FEED_TABS.market));
}

function testPlayable() {
  check('error — lentaga chiqmaydi',
      !isFeedPlayable({processingStatus: 'error'}));
  check('ready — chiqadi', isFeedPlayable({processingStatus: 'ready'}));
  check('processing — chiqadi (muqova ko‘rinadi)',
      isFeedPlayable({processingStatus: 'processing'}));
  check('maydon yo‘q (eski klip) — chiqadi', isFeedPlayable({}));
  // Ega 2026-12-08: SM taklifi videosi lentaga faqat admin ruxsati bilan.
  const sm = (extra) => ({processingStatus: 'ready', linkKind: 'sm_offer', productVideo: true, ...extra});
  check('SM video feedApproval yo‘q — lentada yo‘q', !isFeedEligible(sm({})));
  check('SM video pending/rejected — lentada yo‘q',
      !isFeedEligible(sm({feedApproval: 'pending'})) && !isFeedEligible(sm({feedApproval: 'rejected'})));
  check('SM video approved — lentada', isFeedEligible(sm({feedApproval: 'approved'})));
  check('SM video approved, lekin error — yo‘q', !isFeedEligible(sm({feedApproval: 'approved', processingStatus: 'error'})));
  check('boshqa kliplar (oddiy, do‘kon mahsulot videosi) — o‘zgarmadi',
      isFeedEligible({processingStatus: 'ready'}) && isFeedEligible({productVideo: true, shopItemId: 'I1'}) &&
      isFeedEligible({linkKind: 'restaurant', feedApproval: 'rejected'}));
}

function testLean() {
  const ts = {toMillis: () => 1700000000000};
  const full = {
    videoUrl: 'v', hlsUrl: 'h', posterUrl: 'p', title: 't',
    category: 'product', ownerPhone: '998', viewCount: 5,
    createdAt: ts,
    // Lentaga KERAK EMAS:
    playbackStats: {views: 999}, socialPost: {status: 'posted'},
    processedVideoUrl: 'x', variantRun: 'r1', backfillVariantsAt: ts,
  };
  const lean = clipToFeedJson('abc', full);
  check('id qo‘shiladi', lean.id === 'abc');
  check('kerakli maydonlar bor',
      lean.videoUrl === 'v' && lean.title === 't' && lean.viewCount === 5);
  check('createdAt -> createdAtMs', lean.createdAtMs === 1700000000000);
  check('ortiqcha maydonlar TASHLANADI',
      lean.playbackStats === undefined &&
      lean.socialPost === undefined &&
      lean.processedVideoUrl === undefined &&
      lean.variantRun === undefined);
  check('null/undefined maydon yozilmaydi',
      clipToFeedJson('x', {title: null, videoUrl: undefined}).title ===
          undefined);
  check('Date ham qabul qilinadi',
      clipToFeedJson('x', {createdAt: new Date(5)}).createdAtMs === 5);
  // K1 (ega 2026-12-07): sonlar tv_clip_stats bilan jamlangan — belgi lentaga chiqadi.
  const {withMergedCounts} = require('../tv_clip_stats');
  const merged = clipToFeedJson('m', withMergedCounts(
      {title: 't', viewCount: 5, likeCount: 2, commentCount: 1, playbackStats: {views: 1}},
      {viewCount: 3, likeCount: -1, commentCount: 2, playbackStats: {views: 9}}));
  check('K1: jamlangan sonlar + statsMerged lentada',
      merged.viewCount === 8 && merged.likeCount === 1 && merged.commentCount === 3 &&
      merged.statsMerged === true && merged.playbackStats === undefined);
  check('K1: stats yo\'q bo\'lsa ham statsMerged (sonlar o\'zgarmaydi)',
      clipToFeedJson('n', withMergedCounts({viewCount: 4}, undefined)).viewCount === 4 &&
      clipToFeedJson('n', withMergedCounts({viewCount: 4}, undefined)).statsMerged === true);
  check('K1: oddiy (jamlanmagan) klipda statsMerged YO\'Q',
      clipToFeedJson('o', {viewCount: 4}).statsMerged === undefined);
}

function testPages() {
  const clips = Array.from({length: 45}, (_, i) => ({id: `c${i}`}));
  const pages = buildFeedPages(clips, {
    districtId: 'gurlan', tab: 'all', builtAtMs: 1,
  });
  check('45 klip -> 3 sahifa', pages.length === 3);
  check('sahifa hajmi', pages[0].clips.length === FEED_PAGE_SIZE &&
      pages[1].clips.length === FEED_PAGE_SIZE &&
      pages[2].clips.length === 5);
  check('har sahifada pages/total bor',
      pages.every((p) => p.pages === 3 && p.total === 45));
  check('tartib saqlanadi',
      pages[0].clips[0].id === 'c0' && pages[2].clips[4].id === 'c44');
  check('meta sahifada bor',
      pages[0].districtId === 'gurlan' && pages[0].tab === 'all' &&
      pages[0].builtAtMs === 1 && pages[0].v === 'v1');

  const one = buildFeedPages([{id: 'a'}], {districtId: 'd', tab: 'all',
    builtAtMs: 1});
  check('1 klip -> 1 sahifa', one.length === 1 && one[0].pages === 1);

  const none = buildFeedPages([], {districtId: 'd', tab: 'all', builtAtMs: 1});
  check('0 klip -> 1 bo‘sh sahifa (klient 404 olmasin)',
      none.length === 1 && none[0].clips.length === 0 && none[0].total === 0);

  const many = buildFeedPages(
      Array.from({length: FEED_MAX_CLIPS + 50}, (_, i) => ({id: `c${i}`})),
      {districtId: 'd', tab: 'all', builtAtMs: 1});
  const count = many.reduce((s, p) => s + p.clips.length, 0);
  check(`${FEED_MAX_CLIPS} tadan oshmaydi`, count === FEED_MAX_CLIPS);
}

// Эга қарори 2026-11-19: янги товар/хизмат 24 соат фақат «Кун янгиликлари»
// ҳовузида; AVAGram (all) ҳовузида йўқ; market — фақат пуллик реклама.
function testNewsWindowPools() {
  const H = 3600 * 1000;
  const now = 1800000000000;
  const ts = (ms) => ({toMillis: () => ms});
  check('activatedAt -> activatedAtMs (CDN клиенти ҳам ҳисоблайди)',
      clipToFeedJson('a', {activatedAt: ts(7)}).activatedAtMs === 7);
  check('activatedAt yo‘q — activatedAtMs yozilmaydi',
      clipToFeedJson('a', {createdAt: ts(7)}).activatedAtMs === undefined);
  const items = [
    {id: 'fresh', data: {category: 'product', status: 'active',
      createdAt: ts(now - 3 * H), activatedAt: ts(now - 2 * H)}},
    {id: 'old', data: {category: 'service', status: 'active',
      createdAt: ts(now - 50 * H), activatedAt: ts(now - 49 * H)}},
    {id: 'legacy', data: {category: 'product', status: 'active',
      createdAt: ts(now - H)}},
    {id: 'news', data: {category: 'news', status: 'active',
      createdAt: ts(now - 5 * H), activatedAt: ts(now - H)}},
    {id: 'ad', data: {category: 'ad', status: 'active',
      createdAt: ts(now - 4 * H), activatedAt: ts(now - 4 * H)}},
  ];
  const ids = (tab) => clipsForFeedTab(items, tab, now).map((c) => c.id);
  check('all: янги товарсиз, createdAt бўйича',
      JSON.stringify(ids('all')) === '["legacy","ad","news","old"]');
  check('news: янгилик + янги товар, чиққан вақт бўйича',
      JSON.stringify(ids('news')) === '["news","fresh"]');
  check('market: фақат пуллик реклама (эга 2026-11-19)',
      JSON.stringify(ids('market')) === '["ad"]');
}

// ── 1-тўлқин (эга 2026-12-14): ўзгариш имзоси, саҳифа хеши, вақт чегараси ──
// Timestamp ўрнига ўхшаш объект (Firestore Timestamp ҳам `_seconds/_nanoseconds`
// сифатида сериализация бўлади; `toMillis` — tv_news_window учун).
function fakeTs(ms) {
  return {_seconds: Math.floor(ms / 1000), _nanoseconds: (ms % 1000) * 1e6,
    toMillis: () => ms};
}

function testPageHash() {
  const page = (clips, builtAtMs) => buildFeedPages(clips,
      {districtId: 'g', tab: 'all', builtAtMs})[0];
  const c = [{id: 'a', title: 't', videoVariants: {h720: 'x', h360: 'y'}}];
  check('hash: builtAtMs hisobga olinmaydi',
      feedPageHash(page(c, 1)) === feedPageHash(page(c, 999)));
  check('hash: map kalit tartibi ahamiyatsiz',
      feedPageHash(page(c, 1)) === feedPageHash(page(
          [{id: 'a', title: 't', videoVariants: {h360: 'y', h720: 'x'}}], 1)));
  check('hash: sarlavha o‘zgarsa — boshqa',
      feedPageHash(page(c, 1)) !== feedPageHash(page(
          [{...c[0], title: 't2'}], 1)));
  check('hash: ko‘rish soni o‘zgarsa — boshqa',
      feedPageHash(page([{id: 'a', viewCount: 1}], 1)) !==
      feedPageHash(page([{id: 'a', viewCount: 2}], 1)));
  check('hash: tartib o‘zgarsa — boshqa',
      feedPageHash(page([{id: 'a'}, {id: 'b'}], 1)) !==
      feedPageHash(page([{id: 'b'}, {id: 'a'}], 1)));
}

function testStatsSignature() {
  const m = (entries) => new Map(entries);
  const a = feedStatsSignature(m([['x', {viewCount: 1}], ['y', {likeCount: -1}]]));
  check('stats imzo: tartibga bog‘liq emas',
      a === feedStatsSignature(m([['y', {likeCount: -1}], ['x', {viewCount: 1}]])));
  check('stats imzo: son o‘zgarsa — boshqa',
      a !== feedStatsSignature(m([['x', {viewCount: 2}], ['y', {likeCount: -1}]])));
  check('stats imzo: yangi hujjat — boshqa',
      a !== feedStatsSignature(m([['x', {viewCount: 1}], ['y', {likeCount: -1}],
        ['z', {}]])));
  check('stats imzo: bo‘sh / null bir xil',
      feedStatsSignature(new Map()) === feedStatsSignature(null));
}

function testChangeRelevant() {
  const base = {status: 'active', title: 't', createdAt: fakeTs(5),
    playbackStats: {views: 1}, socialPost: {status: 'running'}};
  check('relevant: ikkalasi ham faol emas — yo‘q',
      !feedClipChangeRelevant({status: 'pending', title: 'a'},
          {status: 'pending', title: 'b'}) &&
      !feedClipChangeRelevant(null, {status: 'pending'}) &&
      !feedClipChangeRelevant({status: 'blocked'}, null));
  check('relevant: faol yaratildi / o‘chirildi / chiqdi / kirdi — ha',
      feedClipChangeRelevant(null, base) &&
      feedClipChangeRelevant(base, null) &&
      feedClipChangeRelevant(base, {...base, status: 'pending'}) &&
      feedClipChangeRelevant({...base, status: 'pending'}, base));
  check('relevant: faqat playbackStats/socialPost — yo‘q',
      !feedClipChangeRelevant(base, {...base, playbackStats: {views: 2}}) &&
      !feedClipChangeRelevant(base, {...base, socialPost: {status: 'posted'},
        socialPostedAt: fakeTs(9)}));
  check('relevant: sarlavha / viewCount / hlsUrl / feedApproval — ha',
      feedClipChangeRelevant(base, {...base, title: 'u'}) &&
      feedClipChangeRelevant(base, {...base, viewCount: 3}) &&
      feedClipChangeRelevant(base, {...base, hlsUrl: 'h'}) &&
      feedClipChangeRelevant(base, {...base, feedApproval: 'approved'}));
  check('relevant: noma’lum yangi maydon — ha (xavfsiz tomon)',
      feedClipChangeRelevant(base, {...base, someNewField: 1}));
  check('relevant: teng Timestamp (boshqa obyekt) — yo‘q',
      !feedClipChangeRelevant(base, {...base, createdAt: fakeTs(5)}));
  check('relevant: Timestamp qiymati o‘zgardi (activatedAt) — ha',
      feedClipChangeRelevant({...base, activatedAt: fakeTs(5)},
          {...base, activatedAt: fakeTs(6)}));
}

function testBoundary() {
  const H = 3600 * 1000;
  const now = 1800000000000;
  const it = (id, data) => ({id, data: {status: 'active', ...data}});
  const items = [
    it('p', {category: 'product', activatedAt: fakeTs(now - 2 * H)}),
    it('s', {category: 'service', activatedAt: fakeTs(now - 20 * H)}),
    it('old', {category: 'product', activatedAt: fakeTs(now - 30 * H)}),
    it('news', {category: 'news', activatedAt: fakeTs(now - H)}),
    it('ad', {category: 'ad', activatedAt: fakeTs(now - H)}),
    it('legacy', {category: 'product'}),
  ];
  check('chegara: eng yaqin yangi tovar/xizmat 24 soati (s: +4 soat)',
      nextFeedBoundaryMs(items, now) === now - 20 * H + 24 * H);
  check('chegara: yangi tovar yo‘q — null',
      nextFeedBoundaryMs(items.slice(2), now) === null &&
      nextFeedBoundaryMs([], now) === null);
  // Чегарада клип ҳақиқатан табини алмаштиради (ҳовуз ўзгаради).
  const b = nextFeedBoundaryMs(items, now);
  const inNews = (t) => clipsForFeedTab([items[1]], 'news', t).length === 1;
  check('chegara: 1 ms oldin news’da, chegarada — endi yo‘q',
      inNews(b - 1) && !inNews(b));
}

function testDecide() {
  const now = 1800000000000;
  const meta = {v: FEED_META_VERSION, marker: '3|100', statsSig: 'S',
    lastFullAtMs: now - 1000, nextBoundaryMs: now + 5000};
  const d = (o) => decideFeedRun({meta, marker: '3|100', statsSig: 'S',
    nowMs: now, ...o});
  check('qaror: meta yo‘q — full', d({meta: null}).action === 'full');
  check('qaror: eski versiya — full',
      d({meta: {...meta, v: 0}}).action === 'full');
  check('qaror: hech narsa o‘zgarmagan — skip',
      d({}).action === 'skip' && d({}).reason === 'unchanged');
  check('qaror: belgi o‘zgardi — rebuild (clips_changed)',
      d({marker: '4|200'}).reason === 'clips_changed');
  check('qaror: belgi hujjati yo‘q — rebuild (ishonmaymiz)',
      d({marker: null}).action === 'rebuild' &&
      d({marker: null}).reason === 'no_marker');
  check('qaror: stats o‘zgardi — rebuild',
      d({statsSig: 'T'}).reason === 'stats_changed');
  check('qaror: vaqt chegarasi — 1 ms oldin skip, chegarada rebuild',
      d({nowMs: now + 4999}).action === 'skip' &&
      d({nowMs: now + 5000}).reason === 'time_boundary');
  // Ega 2026-12-19: to‘liq qurish kuniga bir marta, Toshkent 04:00 (now = 13:00 Toshkent).
  const b0 = feedDailyFullBoundaryMs(now);
  check('qaror: oxirgi to‘liq qurish bugungi 04:00 dan 1 ms oldin — full (daily_full); 04:00 da — full emas',
      d({meta: {...meta, lastFullAtMs: b0 - 1}}).reason === 'daily_full' &&
      d({meta: {...meta, lastFullAtMs: b0}}).action !== 'full');
  check('qaror: 20 soat oldingi to‘liq qurish, lekin 04:00 dan keyin — full EMAS (eski 1 soat qoidasi yo‘q)',
      d({meta: {...meta, lastFullAtMs: b0 + 1, lastStampAtMs: now - 1000}, nowMs: b0 + 20 * 3600e3}).action !==
      'full');
  check('qaror: lastFullAtMs kelajakda (buzuq) — full',
      d({meta: {...meta, lastFullAtMs: now + 60000}}).action === 'full');
  check('qaror: fullEveryMs (faqat test) — yosh bo‘yicha safety_interval',
      d({meta: {...meta, lastFullAtMs: now - 5000}, fullEveryMs: 5000}).reason === 'safety_interval' &&
      d({meta: {...meta, lastFullAtMs: now - 4999}, fullEveryMs: 5000}).action !== 'full');

  // Ega 2026-12-14: faqat statistika — 60 daqiqada bir.
  const H = 60 * 60 * 1000;
  const sm = {...meta, lastBuildAtMs: now - 1000};
  check('qaror: stats o‘zgardi, oxirgi qurishdan 1 s — skip (60 daqiqa kutiladi)',
      d({meta: sm, statsSig: 'T'}).action === 'skip');
  check('qaror: stats o‘zgardi, 60 daqiqa o‘tdi — rebuild; 1 ms kam — skip',
      d({meta: {...sm, lastBuildAtMs: now - FEED_STATS_MIN_MS}, statsSig: 'T'}).reason === 'stats_changed' &&
      d({meta: {...sm, lastBuildAtMs: now - FEED_STATS_MIN_MS + 1}, statsSig: 'T'}).action === 'skip');
  check('qaror: stats kutilayotganda klip o‘zgardi — darhol rebuild (clips_changed)',
      d({meta: sm, statsSig: 'T', marker: '4|200'}).reason === 'clips_changed');
  check('qaror: stats kutilayotganda vaqt chegarasi — rebuild (time_boundary)',
      d({meta: sm, statsSig: 'T', nowMs: now + 5000}).reason === 'time_boundary');

  // Ega 2026-12-19: kunlik chegara — Toshkent 04:00 = 23:00 UTC (oldingi kun).
  const utc = (s) => Date.parse(s);
  check('kunlik chegara: 04:00 Toshkent = 23:00Z; 03:59 da — kechagi, 04:00 da — bugungi',
      FEED_DAILY_FULL_HOUR === 4 && FEED_TZ_OFFSET_MS === 5 * H &&
      feedDailyFullBoundaryMs(utc('2026-12-19T23:00:00Z')) === utc('2026-12-19T23:00:00Z') &&
      feedDailyFullBoundaryMs(utc('2026-12-19T22:59:59Z')) === utc('2026-12-18T23:00:00Z') &&
      feedDailyFullBoundaryMs(utc('2026-12-20T18:59:00Z')) === utc('2026-12-19T23:00:00Z'));
  check('feedFullDue: kecha 23:30 Toshkent qurilgan, bugun 03:59 — yo‘q; 04:00 — ha',
      !feedFullDue({lastFullAtMs: utc('2026-12-19T18:30:00Z')}, utc('2026-12-19T22:59:00Z')).due &&
      feedFullDue({lastFullAtMs: utc('2026-12-19T18:30:00Z')}, utc('2026-12-19T23:00:00Z')).due);
  // 3 kun, 5 daqiqalik tiklar: kuniga ROPPA-ROSA bitta to‘liq qurish, har biri 04:00–04:05 Toshkent oralig‘ida.
  let lf = utc('2026-12-19T07:00:00Z');
  const fulls = [];
  const simEnd = lf + 3 * 24 * H;
  for (let t = lf + 5 * 60e3; t < simEnd; t += 5 * 60e3) {
    if (feedFullDue({lastFullAtMs: lf}, t).due) {
      fulls.push(t);
      lf = t;
    }
  }
  check(`kunlik: 3 kunda ${fulls.length} ta to‘liq qurish, hammasi 04:00 Toshkent tikida`,
      fulls.length === 3 && fulls.every((t) => ((t + FEED_TZ_OFFSET_MS) % (24 * H)) === 4 * H));

  // Shtamp (ega 2026-12-19): har ≤ 5 soatda builtAtMs yangilanadi; ilova 6 soatdan eskisini tashlaydi.
  check('shtamp: oraliq ≤ 5 soat va ilova 6 soatidan kichik (2 soat zaxira)',
      FEED_STAMP_EVERY_MS <= 5 * H && FEED_CLIENT_MAX_AGE_MS === 6 * H &&
      FEED_CLIENT_MAX_AGE_MS - FEED_STAMP_EVERY_MS >= 2 * H);
  check('feedStampDue: lastStampAtMs dan 4 soat — ha; 1 ms kam — yo‘q; yo‘q bo‘lsa lastFullAtMs; buzuq — ha',
      feedStampDue({lastStampAtMs: now - FEED_STAMP_EVERY_MS}, now) &&
      !feedStampDue({lastStampAtMs: now - FEED_STAMP_EVERY_MS + 1}, now) &&
      feedStampDue({lastFullAtMs: now - FEED_STAMP_EVERY_MS}, now) &&
      !feedStampDue({lastFullAtMs: now - H}, now) && feedStampDue({lastStampAtMs: now + H}, now) &&
      feedStampDue({}, now));
  const st = {...meta, lastStampAtMs: now - FEED_STAMP_EVERY_MS};
  check('qaror: o‘zgarish yo‘q + shtamp vaqti — stamp/stamp_due',
      d({meta: st}).action === 'stamp' && d({meta: st}).reason === 'stamp_due');
  check('qaror: klip o‘zgardi + shtamp vaqti — rebuild, stamp: true (alohida shtamp kerak emas); vaqti emas — false',
      d({meta: st, marker: '4|200'}).reason === 'clips_changed' && d({meta: st, marker: '4|200'}).stamp === true &&
      d({marker: '4|200'}).stamp === false);
}

// A2-03 (ega 2026-12-19): statistika faqat qarorga ta’sir qila oladigan yurishda o‘qiladi.
function testDecideWithoutStats() {
  const now = 1800000000000;
  const M = 60000;
  const meta = {v: FEED_META_VERSION, marker: '3|100', statsSig: 'S',
    lastFullAtMs: now - 10 * M, lastBuildAtMs: now - 10 * M, nextBoundaryMs: now + 5000};
  const w = (o) => decideFeedRunWithoutStats({meta, marker: '3|100', nowMs: now, ...o});

  check('stats-siz: o‘zgarishsiz, 60 daqiqa ichida — skip, stats O‘QILMAYDI',
      w({}) !== null && w({}).action === 'skip' && w({}).reason === 'unchanged');
  check('stats-siz: meta yo‘q / eski versiya — null (to‘liq qurish, stats kerak)',
      w({meta: null}) === null && w({meta: {...meta, v: 0}}) === null);
  check('stats-siz: belgi o‘zgardi / belgi yo‘q — null (qayta qurish, sonlar uchun stats kerak)',
      w({marker: '4|200'}) === null && w({marker: null}) === null);
  check('stats-siz: vaqt chegarasi — null; 1 ms oldin — skip',
      w({nowMs: now + 5000}) === null && w({nowMs: now + 4999}).action === 'skip');
  check('stats-siz: chegara — oxirgi qurishdan roppa-rosa 60 daqiqa: null (stats solishtiriladi); 1 ms kam: skip',
      w({meta: {...meta, lastBuildAtMs: now - FEED_STATS_MIN_MS}}) === null &&
      w({meta: {...meta, lastBuildAtMs: now - FEED_STATS_MIN_MS + 1}}).action === 'skip');
  check('stats-siz: lastBuildAtMs yo‘q / kelajakda (buzuq) — null (xavfsiz tomon)',
      w({meta: {...meta, lastBuildAtMs: undefined}}) === null &&
      w({meta: {...meta, lastBuildAtMs: now + M}}) === null);
  check('stats-siz: kunlik to‘liq qurish vaqti — null (to‘liq qurish)',
      w({meta: {...meta, lastFullAtMs: feedDailyFullBoundaryMs(now) - 1}}) === null);
  check('stats-siz: shtamp vaqti (o‘zgarish yo‘q) — stamp, stats O‘QILMAYDI',
      w({meta: {...meta, lastStampAtMs: now - FEED_STAMP_EVERY_MS}}).action === 'stamp');
  check('feedStatsDue: 60 daqiqa / 1 ms kam / statsMinMs berilsa',
      feedStatsDue(meta, meta.lastBuildAtMs + FEED_STATS_MIN_MS) &&
      !feedStatsDue(meta, meta.lastBuildAtMs + FEED_STATS_MIN_MS - 1) &&
      feedStatsDue(meta, meta.lastBuildAtMs + 5 * M, 5 * M) && !feedStatsDue(meta, meta.lastBuildAtMs, 5 * M));
  // statsCheckedAtMs: o‘qildi, o‘zgarmadi → keyingi 60 daqiqada qayta o‘qilmaydi; qurilishdan 60 daqiqa o‘tmagan
  // bo‘lsa — baribir kutiladi (ega qoidasi: oxirgi qurishdan 60 daqiqa).
  const old = {...meta, lastBuildAtMs: now - 3 * 60 * M};
  check('feedStatsDue: tekshiruvdan 5 daqiqa — yo‘q; 60 daqiqa — ha; 1 ms kam — yo‘q',
      !feedStatsDue({...old, statsCheckedAtMs: now - 5 * M}, now) &&
      feedStatsDue({...old, statsCheckedAtMs: now - FEED_STATS_MIN_MS}, now) &&
      !feedStatsDue({...old, statsCheckedAtMs: now - FEED_STATS_MIN_MS + 1}, now));
  check('feedStatsDue: tekshiruv vaqti yo‘q/buzuq (kelajakda, matn) — ha (xavfsiz tomon)',
      feedStatsDue({...old, statsCheckedAtMs: null}, now) && feedStatsDue({...old, statsCheckedAtMs: now + M}, now) &&
      feedStatsDue({...old, statsCheckedAtMs: 'x'}, now));
  check('feedStatsDue: yangi qurish (10 daqiqa) + eski tekshiruv — yo‘q (qurishdan 60 daqiqa kutiladi)',
      !feedStatsDue({...meta, statsCheckedAtMs: now - 5 * 60 * M}, now));
  check('qaror: stats o‘zgardi, lekin 5 daqiqa oldin tekshirilgan — skip; tekshiruvdan 60 daqiqa — stats_changed',
      decideFeedRun({meta: {...old, statsCheckedAtMs: now - 5 * M, lastFullAtMs: now - M}, marker: '3|100',
        statsSig: 'T', nowMs: now}).action === 'skip' &&
      decideFeedRun({meta: {...old, statsCheckedAtMs: now - FEED_STATS_MIN_MS, lastFullAtMs: now - M},
        marker: '3|100', statsSig: 'T', nowMs: now}).reason === 'stats_changed');

  // Ekvivalentlik: stats-siz qaror chiqsa — u HAR QANDAY haqiqiy imzo bilan chiqadigan qarorga teng
  // (xulq o‘zgarmadi); chiqmasa — stats o‘qiladi va qaror avvalgidek decideFeedRun’dan.
  let cases = 0;
  let bad = 0;
  let early = 0;
  for (const v of [FEED_META_VERSION, 0]) {
    for (const lastBuild of [undefined, now - 1, now - 30 * M, now - FEED_STATS_MIN_MS + 1, now - FEED_STATS_MIN_MS,
      now - 3 * 60 * M, now + M]) {
      for (const lastFull of [now - M, feedDailyFullBoundaryMs(now) - 1, now + M]) {
        for (const nb of [null, now - 1, now + 1]) {
          for (const marker of ['3|100', '4|200', null]) {
            for (const statsMinMs of [undefined, 5 * M]) {
              for (const checked of [undefined, now - 2 * M, now - FEED_STATS_MIN_MS, now + M]) {
                for (const lastStamp of [undefined, now - FEED_STAMP_EVERY_MS]) {
                  const m = {...meta, v, lastBuildAtMs: lastBuild, lastFullAtMs: lastFull, nextBoundaryMs: nb,
                    statsCheckedAtMs: checked, lastStampAtMs: lastStamp};
                  const pre = decideFeedRunWithoutStats({meta: m, marker, nowMs: now, statsMinMs});
                  for (const statsSig of ['S', 'T']) {
                    cases++;
                    const real = decideFeedRun({meta: m, marker, statsSig, nowMs: now, statsMinMs});
                    if (pre && (pre.action !== real.action || pre.reason !== real.reason)) bad++;
                  }
                  if (pre) early++;
                }
              }
            }
          }
        }
      }
    }
  }
  check(`stats-siz qaror = haqiqiy qaror (${cases} holat, ${early} tasida stats o‘qilmaydi, farq ${bad})`,
      bad === 0 && early > 0);
}

function testPlan() {
  const next = new Map([['feed/v1/g/all/p1.json', 'h1'],
    ['feed/v1/g/all/p2.json', 'h2']]);
  const prev = {'feed/v1/g/all/p1.json': 'h1', 'feed/v1/g/all/p2.json': 'old',
    'feed/v1/g/all/p3.json': 'h3', 'feed/v1/x/news/p1.json': 'hx'};
  const p = planFeedWrites(next, prev);
  check('reja: o‘zgarmagan yozilmaydi, o‘zgargan yoziladi',
      JSON.stringify(p.write) === '["feed/v1/g/all/p2.json"]' &&
      JSON.stringify(p.unchanged) === '["feed/v1/g/all/p1.json"]');
  check('reja: hovuz qisqardi / tuman yo‘qoldi — o‘chiriladi',
      JSON.stringify(p.remove.sort()) ===
      '["feed/v1/g/all/p3.json","feed/v1/x/news/p1.json"]');
  const f = planFeedWrites(next, prev, {force: true,
    existingKeys: ['feed/v1/g/all/p1.json', 'feed/v1/z/all/p1.json',
      'feed/v1/x/news/p1.json', 'other/a.json']});
  check('reja: force — hammasi yoziladi; R2 ro‘yxatidagi eskisi ham o‘chadi; boshqa prefiks tegilmaydi',
      f.write.length === 2 && f.unchanged.length === 0 &&
      JSON.stringify(f.remove.sort()) === '["feed/v1/g/all/p3.json",' +
        '"feed/v1/x/news/p1.json","feed/v1/z/all/p1.json"]');
  check('reja: bo‘sh qurish — hech narsa o‘chmaydi',
      planFeedWrites(new Map(), prev, {existingKeys: ['feed/v1/g/all/p1.json']})
          .remove.length === 0);
  check('reja: meta yo‘q — hammasi yoziladi',
      planFeedWrites(next, null).write.length === 2);
}

// ── Эга визиткаси лентада (эга 2026-12-15) ──
function testOwnerCard() {
  check('ega id: 9 xonali — 998 qo‘shiladi, format tozalanadi, bo‘sh — ""',
      feedOwnerId('90 123-45-67') === '998901234567' &&
      feedOwnerId('+998 (90) 123-45-67') === '998901234567' &&
      feedOwnerId('998901234567') === '998901234567' &&
      feedOwnerId('') === '' && feedOwnerId(undefined) === '');

  const profile = {
    name: '  Алишер Каримов ', photoUrl: ' https://p/a.jpg ',
    // Лентага ЧИҚМАСЛИГИ керак бўлган профил майдонлари:
    followerCount: 7, totalViewCount: 99, deletedViewCount: 3, updatedAt: {toMillis: () => 1},
    phone: '998901234567', email: 'a@b.c', address: 'x', lat: 1, lng: 2,
  };
  const card = feedOwnerCard(profile, {name: 'Do‘kon'});
  check('vizitka: ism + rasm (chetdagi bo‘shliqsiz), do‘kon o‘qilmaydi',
      JSON.stringify(card) === JSON.stringify({ownerPublicName: 'Алишер Каримов',
        ownerPhotoUrl: 'https://p/a.jpg'}) && !feedOwnerNeedsShop(profile));
  check('vizitka: faqat FEED_OWNER_FIELDS — boshqa profil maydonlari (telefon, obunachi…) YO‘Q',
      Object.keys(card).every((k) => FEED_OWNER_FIELDS.includes(k)) &&
      !JSON.stringify(card).includes('998901234567') && !JSON.stringify(card).includes('a@b.c'));
  check('vizitka: ism bo‘sh — do‘kon nomi (ownerShopName), rasm yo‘q — kalit yo‘q',
      feedOwnerNeedsShop({name: '  '}) &&
      JSON.stringify(feedOwnerCard({name: '  '}, {name: ' Мир Савдо ', phone: '1'})) ===
        JSON.stringify({ownerPublicName: '', ownerShopName: 'Мир Савдо'}));
  check('vizitka: profil yo‘q, do‘kon yo‘q — ikkalasi ham "" (ilova o‘qimaydi, bo‘sh ko‘rsatadi)',
      feedOwnerNeedsShop(null) &&
      JSON.stringify(feedOwnerCard(null, null)) ===
        JSON.stringify({ownerPublicName: '', ownerShopName: ''}));
  check('vizitka: ism bo‘sh emas (ilova uni rad etsa ham) — do‘kon kaliti YO‘Q (ilova o‘zi o‘qiydi)',
      !feedOwnerNeedsShop({name: '@nick'}) &&
      !('ownerShopName' in feedOwnerCard({name: '@nick'}, {name: 'X'})));
  check('PII: telefonga o‘xshagan profil/do‘kon ismi lentaga YOZILMAYDI ("" — ilova ham rad etardi), do‘kon o‘qiladi',
      feedOwnerNeedsShop({name: '+998 (90) 123-45-67'}) &&
      JSON.stringify(feedOwnerCard({name: '+998 (90) 123-45-67', photoUrl: 'https://p/x.jpg'},
          {name: '90 555 44 33'})) ===
        JSON.stringify({ownerPublicName: '', ownerShopName: '', ownerPhotoUrl: 'https://p/x.jpg'}) &&
      JSON.stringify(feedOwnerCard({name: ''}, {name: '998901234567'})) ===
        JSON.stringify({ownerPublicName: '', ownerShopName: ''}));
  check('PII chegarasi: 6 raqam yoki harf aralash ism — o‘zgarmaydi',
      feedOwnerCard({name: '123456'}).ownerPublicName === '123456' &&
      feedOwnerCard({name: 'Ali 1234567'}).ownerPublicName === 'Ali 1234567' &&
      !feedOwnerNeedsShop({name: 'Ali 1234567'}));
  check('vizitka: satr bo‘lmagan qiymat — ""',
      JSON.stringify(feedOwnerCard({name: 5, photoUrl: {a: 1}}, {name: null})) ===
        JSON.stringify({ownerPublicName: '', ownerShopName: ''}));

  const clips = [{id: 'a', ownerPhone: '901234567'}, {id: 'b', ownerPhone: '+998901234567'},
    {id: 'c', ownerPhone: '998911111111'}, {id: 'd'}, null];
  check('egalar: har biri bir marta, bo‘sh egasiz klip tashlanadi',
      JSON.stringify([...feedOwnerIdsOf(clips)]) === '["998901234567","998911111111"]');

  const cards = new Map([['998901234567', card]]);
  const base = clipToFeedJson('a', {title: 't', ownerPhone: '901234567', ownerName: 'Ali'});
  const withOwner = withFeedOwner(base, cards);
  check('withFeedOwner: vizitka qo‘shiladi, ownerName (klipdagi) o‘zgarmaydi, asl obyekt tegilmaydi',
      withOwner.ownerPublicName === 'Алишер Каримов' && withOwner.ownerPhotoUrl === 'https://p/a.jpg' &&
      withOwner.ownerName === 'Ali' && base.ownerPublicName === undefined);
  const noCard = withFeedOwner(clipToFeedJson('c', {ownerPhone: '998911111111'}), cards);
  check('withFeedOwner: vizitka yo‘q (o‘qilmagan) — kalit YO‘Q, ilova o‘zi o‘qiydi',
      !('ownerPublicName' in noCard) && !('ownerPhotoUrl' in noCard));

  // Клип ҳужжатига ёзилган «визитка» майдонлари лентага КЕЛМАЙДИ — фақат профилдан.
  const forged = clipToFeedJson('f', {title: 't', ownerPublicName: 'Soxta',
    ownerShopName: 'Soxta', ownerPhotoUrl: 'https://evil/x.jpg'});
  check('klip hujjatidagi soxta ownerPublicName/ownerShopName/ownerPhotoUrl lentaga chiqmaydi',
      FEED_OWNER_FIELDS.every((k) => !(k in forged)) &&
      FEED_OWNER_FIELDS.every((k) => !FEED_FIELDS.includes(k)));

  // PII: лента объектидаги калитлар — фақат рухсат этилганлари.
  const allowed = new Set([...FEED_FIELDS, ...FEED_OWNER_FIELDS, 'id', 'createdAtMs', 'activatedAtMs']);
  const fullDoc = {...profile, ownerPhone: '998901234567', ownerName: 'Ali', title: 't',
    createdAt: {toMillis: () => 5}, description: 'd', searchTokens: ['a'], socialPost: {}, mfy: 'm'};
  const json = withFeedOwner(clipToFeedJson('z', fullDoc), new Map([['998901234567', card]]));
  check('PII: lenta obyektida faqat ruxsat etilgan kalitlar; phone/email/address/lat/lng/mfy YO‘Q',
      Object.keys(json).every((k) => allowed.has(k)) &&
      ['phone', 'phoneNumber', 'email', 'address', 'lat', 'lng', 'mfy', 'followerCount',
        'totalViewCount'].every((k) => !(k in json)));
  // Мавжуд ҳолат (ўзгартирилмади, ҳисоботда): `ownerPhone` FEED_FIELDS'да аввалдан бор.
  check('mavjud holat: ownerPhone FEED_FIELDS’da avvaldan bor (o‘zgartirilmadi)',
      FEED_FIELDS.includes('ownerPhone'));

  // Бир марталик: визитка қўшилгач саҳифа хеши ўзгаради → деплойдан кейинги биринчи қайта қуришда
  // барча саҳифалар бир марта қайта ёзилади.
  const pg = (c) => buildFeedPages([c], {districtId: 'g', tab: 'all', builtAtMs: 1})[0];
  check('hash: vizitka qo‘shilsa / rasm o‘zgarsa — boshqa (sahifa qayta yoziladi)',
      feedPageHash(pg(base)) !== feedPageHash(pg(withOwner)) &&
      feedPageHash(pg(withOwner)) !== feedPageHash(pg({...withOwner, ownerPhotoUrl: 'https://p/b.jpg'})));
}

// ── Телефонсиз лента v2 (эга 2026-12-15 «ҳа, қил») ──
const tvFeedV2 = require('../tv_feed');

function testV2() {
  const {FEED_VERSION_V2, FEED_VERSIONS, isPhonePathMediaUrl, textHasOwnerPhone, feedJsonPhoneLeaks,
    clipToFeedJsonV2} = tvFeedV2;
  const P = '998901234567';
  const fb = (path) => 'https://firebasestorage.googleapis.com/v0/b/master-taxi-gurlan.firebasestorage.app/o/' +
    `${encodeURIComponent(path)}?alt=media&token=1b2c3d4e-0000-4a4a-8b8b-123456789012`;
  const R2 = 'https://video.ava-uz.com/processed/uJYPVekCB0eiEaE1D2pl/mvp0ot0g';
  const doc = {
    ownerPhone: P, ownerName: 'Ali', title: 'Olma', price: 5000, category: 'product', status: 'active',
    processingStatus: 'ready', districtId: 'gurlan', districtLabel: 'Гурлан', showPhone: true,
    videoUrl: fb(`tv_clips/${P}/1734264000000_abcd1234.mp4`),
    posterUrl: fb(`tv_clips/${P}/poster_1734264000000_abcd1234.jpg`),
    hlsUrl: `${R2}/master.m3u8`,
    videoVariants: {'720p': `${R2}/720p.mp4`, '360p': `${R2}/360p.mp4`, 'share': `${R2}/share.mp4`},
    createdAt: {toMillis: () => 1734264000000},
  };
  const card = {ownerPublicName: 'Ali Valiyev', ownerPhotoUrl: fb(`tv_profile/${P}/avatar_1_ab.jpg`)};
  const v1 = withFeedOwner(clipToFeedJson('c1', doc), new Map([[P, card]]));

  check('v2: versiya kaliti — feed/v2/…; builder ikkala versiyani yozadi',
      FEED_VERSION_V2 === 'v2' && JSON.stringify(FEED_VERSIONS) === '["v1","v2"]' &&
      feedPageKey('gurlan', 'all', 2, 'v2') === 'feed/v2/gurlan/all/p2.json' &&
      feedPageKey('gurlan', 'all', 2) === 'feed/v1/gurlan/all/p2.json');
  check('telefon yo‘li: tv_clips/<12 raqam>, +998…, 9 raqam — ha; R2/processed, vaqt-belgili fayl nomi — yo‘q',
      isPhonePathMediaUrl(fb(`tv_clips/${P}/x.mp4`)) && isPhonePathMediaUrl(fb('tv_clips/+998901234567/x.jpg')) &&
      isPhonePathMediaUrl(fb('tv_profile/901234567/a.jpg')) && !isPhonePathMediaUrl(`${R2}/master.m3u8`) &&
      !isPhonePathMediaUrl(fb('tv_clips_u/AbCdEf0123456789XyZaBcDeFgH1/1734264000000_ab.mp4')) &&
      isPhonePathMediaUrl('%E0%A4%A'));
  check('egasining raqami matnda: URL-kodlangan yo‘lda ham topiladi; boshqa raqam/qisqa raqam — yo‘q',
      textHasOwnerPhone(fb(`tv_clips/${P}/x.mp4`), P) && textHasOwnerPhone('x998901234567y', '901234567') &&
      !textHasOwnerPhone('998911111111', P) && !textHasOwnerPhone('90 123 45 67', P) &&
      !textHasOwnerPhone('anything', ''));

  const v2 = clipToFeedJsonV2(v1, 'AbCdEf0123456789XyZaBcDeFgH1');
  check('v2 klip: ownerPhone YO‘Q, ownerUid bor; xom videoUrl (HLS bor) va telefonli poster/rasm YO‘Q',
      v2 && !('ownerPhone' in v2) && v2.ownerUid === 'AbCdEf0123456789XyZaBcDeFgH1' &&
      !('videoUrl' in v2) && !('posterUrl' in v2) && !('ownerPhotoUrl' in v2) &&
      v2.hlsUrl === `${R2}/master.m3u8` && Object.keys(v2.videoVariants).length === 3);
  check('v2 klip: qolgan maydonlar v1 bilan bir xil (title, narx, vizitka ismi, showPhone, createdAtMs)',
      ['title', 'price', 'category', 'districtId', 'districtLabel', 'showPhone', 'createdAtMs', 'ownerName',
        'ownerPublicName', 'id'].every((k) => JSON.stringify(v2[k]) === JSON.stringify(v1[k])));
  check('v2 klip: asl v1 obyekt o‘zgarmaydi (v1 eski ilovalar uchun avvalgidek)',
      v1.ownerPhone === P && typeof v1.videoUrl === 'string' && typeof v1.posterUrl === 'string');

  // Бутун саҳифа JSON'ида эга рақами ҲЕЧ ҚАЕРДА йўқ (URL'лар ичида ҳам) — 9+ рақамли кетма-кетликлар.
  const page = buildFeedPages([v2], {districtId: 'gurlan', tab: 'all', builtAtMs: 1734264000000, version: 'v2'})[0];
  const text = JSON.stringify(page);
  check('v2 sahifa: v="v2"; butun JSON’da egasining raqami YO‘Q (9+ raqamli ketma-ketliklar, URL ichida ham)',
      page.v === 'v2' && feedJsonPhoneLeaks(page, [P]).length === 0 &&
      !(text.match(/\d{9,}/g) || []).some((run) => run.includes('901234567')));
  check('tekshiruvchi ishlaydi: v1 sahifada raqam topiladi (ownerPhone, videoUrl, posterUrl, ownerPhotoUrl)',
      JSON.stringify(feedJsonPhoneLeaks(v1, [P]).sort()) ===
        JSON.stringify(['ownerPhone', 'ownerPhotoUrl', 'posterUrl', 'videoUrl']));

  // Телефонсиз йўлга юкланган (янги) ёки кўчирилган медиа — сақланади.
  const moved = withFeedOwner(clipToFeedJson('c2', {...doc,
    posterUrl: fb('tv_clips_u/AbCdEf0123456789XyZaBcDeFgH1/poster_1734264000000_abcd1234.jpg')}),
  new Map([[P, {ownerPublicName: 'Ali', ownerPhotoUrl: fb('tv_profile_u/AbCdEf0123456789XyZaBcDeFgH1/a.jpg')}]]));
  const v2m = clipToFeedJsonV2(moved, 'AbCdEf0123456789XyZaBcDeFgH1');
  check('kochirilgan poster/rasm (uid papka) v2’da QOLADI',
      v2m.posterUrl === moved.posterUrl && v2m.ownerPhotoUrl === moved.ownerPhotoUrl &&
      feedJsonPhoneLeaks(v2m, [P]).length === 0);

  // HLS/вариантсиз эски клип: хом файл телефонли — v2'га тушмайди; телефонсиз хом файл — қолади.
  const old = clipToFeedJson('c3', {...doc, hlsUrl: undefined, videoVariants: undefined});
  check('manbasiz TAYYOR klip (faqat telefonli xom fayl) — v2’ga tushmaydi (null)',
      clipToFeedJsonV2(old, 'u1') === null);
  check('processing klip (variant hali yo‘q) — v2’da qoladi, xom telefonli URL’siz',
      (() => {
        const x = clipToFeedJsonV2(clipToFeedJson('c4', {...doc, hlsUrl: undefined, videoVariants: undefined,
          processingStatus: 'processing'}), 'u1');
        return x && !('videoUrl' in x) && x.processingStatus === 'processing';
      })());
  check('HLS’siz, telefonsiz xom fayl — videoUrl saqlanadi (ijro manbai)',
      clipToFeedJsonV2(clipToFeedJson('c5', {...doc, hlsUrl: undefined, videoVariants: undefined,
        videoUrl: fb('tv_clips_u/u1/1_ab.mp4')}), 'u1').videoUrl === fb('tv_clips_u/u1/1_ab.mp4'));

  check('ownerName telefon (eski kliplar) — v2’da YO‘Q; vizitka ismida raqam — ""',
      (() => {
        const x = clipToFeedJsonV2({...v1, ownerName: '+998 90 123 45 67', ownerPublicName: 'Ali 998901234567'}, '');
        return x && !('ownerName' in x) && x.ownerPublicName === '' && !('ownerUid' in x);
      })());
  check('ownerUid: telefonga o‘xshagan yoki noto‘g‘ri belgili qiymat yozilmaydi',
      !('ownerUid' in clipToFeedJsonV2(v1, P)) && !('ownerUid' in clipToFeedJsonV2(v1, 'a/b')) &&
      !('ownerUid' in clipToFeedJsonV2(v1, 'x998901234567')));
  check('variant ichida telefonli URL bo‘lsa — faqat o‘sha variant tushadi',
      (() => {
        const x = clipToFeedJsonV2({...v1, videoVariants: {...v1.videoVariants, '480p': fb(`tv_clips/${P}/480.mp4`)}}, 'u');
        return x && !('480p' in x.videoVariants) && '720p' in x.videoVariants;
      })());
  const prev = {'feed/v1/g/all/p1.json': 'a', 'feed/v2/g/all/p1.json': 'b', 'feed/v2/old/all/p1.json': 'c'};
  const plan = planFeedWrites(new Map([['feed/v1/g/all/p1.json', 'a'], ['feed/v2/g/all/p1.json', 'b2']]), prev,
      {existingKeys: ['feed/v3/x.json', 'other/feed/v2/y.json']});
  check('planFeedWrites: v2 kalitlari ham yoziladi/o‘chiriladi; builder versiyasidan tashqari kalitlarga tegilmaydi',
      JSON.stringify(plan.write) === '["feed/v2/g/all/p1.json"]' &&
      JSON.stringify(plan.remove) === '["feed/v2/old/all/p1.json"]');
}

function main() {
  testKeys();
  testTabs();
  testPlayable();
  testLean();
  testPages();
  testNewsWindowPools();
  testPageHash();
  testStatsSignature();
  testChangeRelevant();
  testBoundary();
  testDecide();
  testDecideWithoutStats();
  testPlan();
  testOwnerCard();
  testV2();
  const failed = results.filter((r) => !r.pass);
  console.log(`\n${results.length - failed.length}/${results.length} passed`);
  process.exit(failed.length ? 1 : 0);
}

main();
