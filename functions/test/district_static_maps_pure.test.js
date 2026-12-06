/**
 * `district_static_maps.js` — соф ёрдамчилар, функция созламаси, Static Maps мижози (эга 2026-12-06).
 *
 *   node test/district_static_maps_pure.test.js
 *
 * Эмулятор керак эмас.
 */
'use strict';
const assert = require('assert');
const fs = require('fs');
const path = require('path');

process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-dsm-pure';

const M = require('../district_static_maps');
const { MAX_STATIC_MAP_MARKERS } = require('../ev_static_map');

let passed = 0;
const pending = [];
function ok(name, fn) {
  pending.push((async () => {
    try {
      await fn();
      passed++;
      console.log(`PASS - ${name}`);
    } catch (e) {
      console.log(`FAIL - ${name} :: ${e.stack || e.message}`);
      process.exitCode = 1;
    }
  })());
}

const NOW = Date.UTC(2026, 11, 6, 0, 0, 0); // 05:00 Тошкент
const DAY = 86400000;
const ts = (ms) => ({ toMillis: () => ms });
const listing = (id, o = {}) => ({
  id,
  data: {
    status: 'active', districtId: 'gurlan', areaLat: 41.8456789, areaLng: 60.3912345,
    tier: 'plain', tierUntil: null, expiresAt: ts(NOW + 30 * DAY), createdAt: ts(NOW - DAY), ...o,
  },
});

// ─── toMillis / displayTier / pointOf / live ───
ok('toMillis: Timestamp, Date, ms, ISO; яроқсиз → null', () => {
  assert.strictEqual(M.toMillis(ts(5)), 5);
  assert.strictEqual(M.toMillis(new Date(7)), 7);
  assert.strictEqual(M.toMillis(9), 9);
  assert.strictEqual(M.toMillis('2026-12-06T00:00:00Z'), NOW);
  assert.strictEqual(M.toMillis(null), null);
  assert.strictEqual(M.toMillis('xx'), null);
  assert.strictEqual(M.toMillis(NaN), null);
});

ok('realtyDisplayTier: пуллик муддати келажакда — ўзи; ўтган/айни ҳозир/йўқ — plain', () => {
  assert.strictEqual(M.realtyDisplayTier({ tier: 'urgent', tierUntil: ts(NOW + 1) }, NOW), 'urgent');
  assert.strictEqual(M.realtyDisplayTier({ tier: 'promo', tierUntil: ts(NOW + DAY) }, NOW), 'promo');
  assert.strictEqual(M.realtyDisplayTier({ tier: 'urgent', tierUntil: ts(NOW) }, NOW), 'plain'); // чегара
  assert.strictEqual(M.realtyDisplayTier({ tier: 'urgent', tierUntil: ts(NOW - 1) }, NOW), 'plain');
  assert.strictEqual(M.realtyDisplayTier({ tier: 'promo' }, NOW), 'plain');
  assert.strictEqual(M.realtyDisplayTier({ tier: 'plain', tierUntil: ts(NOW + DAY) }, NOW), 'plain');
  assert.strictEqual(M.realtyDisplayTier({ tier: 'vip', tierUntil: ts(NOW + DAY) }, NOW), 'plain');
});

ok('pointOf: 4 касргача; Ўзбекистон чегараси (ички) — қабул, ташқари/NaN — null', () => {
  assert.deepStrictEqual(M.pointOf(41.8456789, 60.3912345), { lat: 41.8457, lng: 60.3912 });
  assert.deepStrictEqual(M.pointOf(37.0, 55.0), { lat: 37, lng: 55 });
  assert.strictEqual(M.pointOf(36.9999, 60), null);
  assert.strictEqual(M.pointOf(51.5, -0.12), null); // Лондон — чегарага ҚИСИЛМАЙДИ, ташланади
  assert.strictEqual(M.pointOf('x', 60), null);
  assert.strictEqual(M.pointOf(undefined, undefined), null);
});

ok('isRealtyLive: active + муддат келажакда/йўқ; pending/blocked/ўтган/айни ҳозир — йўқ', () => {
  assert.ok(M.isRealtyLive({ status: 'active' }, NOW));
  assert.ok(M.isRealtyLive({ status: 'active', expiresAt: ts(NOW + 1) }, NOW));
  assert.ok(!M.isRealtyLive({ status: 'active', expiresAt: ts(NOW) }, NOW));
  assert.ok(!M.isRealtyLive({ status: 'pending' }, NOW));
  assert.ok(!M.isRealtyLive({ status: 'blocked' }, NOW));
  assert.ok(!M.isRealtyLive(null, NOW));
});

// ─── Туман бўйича гуруҳлаш ───
ok('groupRealtyByDistrict: туман бўйича; тумансиз/яроқсиз ID/нуқта/фаол эмас — ташланади', () => {
  const { groups, skipped } = M.groupRealtyByDistrict([
    listing('a'),
    listing('b', { districtId: ' gurlan ' }),
    listing('c', { districtId: 'urganch' }),
    listing('d', { districtId: '' }),
    listing('e', { districtId: 'bad/id' }),
    listing('f', { districtId: undefined }),
    listing('g', { areaLat: 99 }),
    listing('h', { status: 'pending' }),
    listing('i', { expiresAt: ts(NOW - 1) }),
  ], NOW);
  assert.deepStrictEqual([...groups.keys()].sort(), ['gurlan', 'urganch']);
  assert.deepStrictEqual(groups.get('gurlan').map((x) => x.id), ['a', 'b']);
  assert.deepStrictEqual(skipped, { notLive: 2, noDistrict: 3, badPoint: 1 });
  assert.deepStrictEqual(groups.get('urganch')[0], { id: 'c', lat: 41.8457, lng: 60.3912, tier: 'plain', createdAtMs: NOW - DAY });
});

ok('selectMarkers: аввал urgent → promo → plain, кейин энг янги; чегара 60 (61 → 60, 60 → 60)', () => {
  const items = [
    { id: 'p1', tier: 'plain', createdAtMs: 10 },
    { id: 'u1', tier: 'urgent', createdAtMs: 1 },
    { id: 'p2', tier: 'plain', createdAtMs: 20 },
    { id: 'm1', tier: 'promo', createdAtMs: 5 },
  ];
  assert.deepStrictEqual(M.selectMarkers(items).map((x) => x.id), ['u1', 'm1', 'p2', 'p1']);
  assert.deepStrictEqual(M.selectMarkers(items, 2).map((x) => x.id), ['u1', 'm1']);
  const many = (n) => Array.from({ length: n }, (_, i) => ({ id: `x${String(i).padStart(3, '0')}`, tier: 'plain', createdAtMs: 0 }));
  assert.strictEqual(M.selectMarkers(many(61)).length, MAX_STATIC_MAP_MARKERS);
  assert.strictEqual(M.selectMarkers(many(60)).length, 60);
  assert.strictEqual(MAX_STATIC_MAP_MARKERS, 60);
  // Детерминистик: кириш тартиби натижага таъсир қилмайди.
  assert.deepStrictEqual(M.selectMarkers([...items].reverse()).map((x) => x.id), ['u1', 'm1', 'p2', 'p1']);
});

ok('realtyMarkerGroups: plain → promo → urgent тартиби, тўғри ранг, бўш гуруҳ йўқ', () => {
  const g = M.realtyMarkerGroups([
    { lat: 41.9, lng: 60.4, tier: 'urgent' },
    { lat: 41.8, lng: 60.3, tier: 'plain' },
    { lat: 41.7, lng: 60.2, tier: 'plain' },
  ]);
  assert.deepStrictEqual(g, [
    { color: '0x3FAE5A', points: ['41.7,60.2', '41.8,60.3'] },
    { color: '0xB3261E', points: ['41.9,60.4'] },
  ]);
});

// ─── Static Maps query ───
ok('buildDistrictMapQuery: 2+ нуқта — center/zoom ЙЎҚ (Google ўзи); калит йўқ; ўлчам/scale', () => {
  const q = M.buildDistrictMapQuery([{ color: '0x3FAE5A', points: ['41.7,60.2', '41.8,60.3'] }]);
  assert.ok(q.startsWith('size=400x140&scale=2&maptype=roadmap&markers='), q);
  assert.ok(!q.includes('center='), q);
  assert.ok(!q.includes('zoom='), q);
  assert.ok(!q.includes('key='), q);
  assert.ok(q.includes(encodeURIComponent('size:small|color:0x3FAE5A|41.7,60.2|41.8,60.3')), q);
});

ok('buildDistrictMapQuery: битта нуқта — шу марказ + зум 13', () => {
  const q = M.buildDistrictMapQuery([{ color: '0xF28C28', points: ['41.7,60.2'] }]);
  assert.ok(q.includes('center=41.7,60.2'), q);
  assert.ok(q.includes(`zoom=${M.SINGLE_MARKER_ZOOM}`), q);
  assert.strictEqual(M.SINGLE_MARKER_ZOOM, 13);
});

ok('buildDistrictMapQuery: 60 пин, 3 гуруҳ — URL 16384 чегарасидан анча кичик', () => {
  const pts = (n) => Array.from({ length: n }, () => '41.8457,60.3912');
  const q = M.buildDistrictMapQuery([
    { color: '0x3FAE5A', points: pts(20) }, { color: '0xF28C28', points: pts(20) }, { color: '0xB3261E', points: pts(20) },
  ]);
  assert.ok(q.length < 4000, `uzunlik ${q.length}`);
  assert.strictEqual((q.match(/markers=/g) || []).length, 3);
});

// ─── signature / йўл / токен ───
ok('signatureOf: барқарор; query ёки тур ўзгарса — ўзгаради', () => {
  const a = M.signatureOf('realty', 'q1');
  assert.strictEqual(a, M.signatureOf('realty', 'q1'));
  assert.match(a, /^[0-9a-f]{32}$/);
  assert.notStrictEqual(a, M.signatureOf('realty', 'q2'));
  assert.notStrictEqual(a, M.signatureOf('ev', 'q1'));
});

ok('storagePathFor / docIdFor — детерминистик (қайта ишга тушиш ўша объект/ҳужжат устидан ёзади)', () => {
  assert.strictEqual(M.storagePathFor('realty', 'gurlan'), 'district_static_maps/realty/gurlan.png');
  assert.strictEqual(M.docIdFor('realty', 'gurlan'), 'realty_gurlan');
  assert.strictEqual(M.COLLECTION, 'district_static_maps');
  assert.deepStrictEqual([...M.CONFIG_DOC], ['server_config', 'district_static_maps']);
});

ok('tokenFromUrl: мавжуд ҳаволадан токен; йўқ/бузуқ — бўш', () => {
  const u = 'https://firebasestorage.googleapis.com/v0/b/b/o/district_static_maps%2Frealty%2Fgurlan.png?alt=media&token=1b2c3d4e-aaaa-bbbb-cccc-1234567890ab';
  assert.strictEqual(M.tokenFromUrl(u), '1b2c3d4e-aaaa-bbbb-cccc-1234567890ab');
  assert.strictEqual(M.tokenFromUrl(''), '');
  assert.strictEqual(M.tokenFromUrl('https://x/y?alt=media'), '');
  assert.strictEqual(M.tokenFromUrl('https://x/y?token=a"b'), '');
});

// ─── Режа ───
function groupsOf(spec) {
  const docs = [];
  for (const [d, n] of Object.entries(spec)) {
    for (let i = 0; i < n; i++) docs.push(listing(`${d}_${i}`, { districtId: d, areaLat: 41 + i / 1000 }));
  }
  return M.groupRealtyByDistrict(docs, NOW).groups;
}

ok('planDistricts: кўп эълонли туман аввал; чегара (maxDistricts) — чегарадан ортиғи cappedOut', () => {
  const g = groupsOf({ a: 1, b: 3, c: 2 });
  const p = M.planDistricts('realty', g, new Map());
  assert.deepStrictEqual(p.tasks.map((t) => [t.districtId, t.itemCount, t.skip]), [['b', 3, false], ['c', 2, false], ['a', 1, false]]);
  const capped = M.planDistricts('realty', g, new Map(), { maxDistricts: 2 });
  assert.deepStrictEqual(capped.tasks.map((t) => t.districtId), ['b', 'c']);
  assert.strictEqual(capped.cappedOut, 1);
  assert.strictEqual(M.planDistricts('realty', g, new Map(), { maxDistricts: 3 }).cappedOut, 0);
  assert.strictEqual(M.MAX_DISTRICTS_PER_RUN, 250);
});

ok('planDistricts: signature + расм + версия бир хил — skip; бирортаси фарқли — қайта', () => {
  const g = groupsOf({ a: 2 });
  const first = M.planDistricts('realty', g, new Map()).tasks[0];
  const prev = { signature: first.signature, imageUrl: 'https://x?alt=media&token=abcdefgh', version: M.DSM_VERSION, itemCount: 2 };
  assert.strictEqual(M.planDistricts('realty', g, new Map([['a', prev]])).tasks[0].skip, true);
  assert.strictEqual(M.planDistricts('realty', g, new Map([['a', { ...prev, imageUrl: '' }]])).tasks[0].skip, false);
  assert.strictEqual(M.planDistricts('realty', g, new Map([['a', { ...prev, version: 0 }]])).tasks[0].skip, false);
  assert.strictEqual(M.planDistricts('realty', g, new Map([['a', { ...prev, signature: 'x' }]])).tasks[0].skip, false);
  // Идемпотент: бир хил кириш — бир хил режа.
  assert.deepStrictEqual(M.planDistricts('realty', g, new Map()), M.planDistricts('realty', g, new Map()));
});

ok('planDistricts: йўқолган туман — clears (фақат расми/саноғи бўлса); скан қисман бўлса — clears йўқ', () => {
  const g = groupsOf({ a: 1 });
  const existing = new Map([
    ['gone', { itemCount: 3, imageUrl: 'u' }],
    ['already_empty', { itemCount: 0, imageUrl: '' }],
  ]);
  assert.deepStrictEqual(M.planDistricts('realty', g, existing).clears.map((c) => c.districtId), ['gone']);
  assert.deepStrictEqual(M.planDistricts('realty', g, existing, { truncated: true }).clears, []);
});

ok('enabledKinds: йўқ/нотўғри қиймат — OFF (fail closed); фақат realty true', () => {
  assert.deepStrictEqual(M.enabledKinds(null), []);
  assert.deepStrictEqual(M.enabledKinds({}), []);
  assert.deepStrictEqual(M.enabledKinds({ kinds: { realty: 'yes' } }), []);
  assert.deepStrictEqual(M.enabledKinds({ kinds: { ev: true } }), []); // EV — UNKNOWN, қўшилмаган
  assert.deepStrictEqual(M.enabledKinds({ kinds: { realty: true } }), ['realty']);
  assert.deepStrictEqual([...M.KINDS], ['realty']);
});

// ─── Паритет: ранглар Flutter билан бир хил ───
ok('паритет: REALTY_TIER_COLORS = RealtyTabs.colorFor (lib/features/realty/realty_tabs.dart)', () => {
  const src = fs.readFileSync(path.join(__dirname, '..', '..', 'lib', 'features', 'realty', 'realty_tabs.dart'), 'utf8');
  for (const [tier, hex] of Object.entries(M.REALTY_TIER_COLORS)) {
    const re = new RegExp(`case RealtyTier\\.${tier}:\\s*return const Color\\(0xFF([0-9A-Fa-f]{6})\\)`);
    const m = re.exec(src);
    assert.ok(m, `${tier} realty_tabs.dart да топилмади`);
    assert.strictEqual(`0x${m[1].toUpperCase()}`, hex, tier);
  }
});

// ─── Функция созламаси: ўз builder'и, minInstances йўқ ───
ok('attach: 05:00 Asia/Tashkent, 540 с, 256 MB, MAPS_STATIC_KEY, minInstances ЙЎҚ (мерос ҳам йўқ)', () => {
  const functions = require('firebase-functions');
  // Аввал бошқа функция minInstances билан эълон қилинган бўлсин — мерос ўтмаслиги керак.
  functions.runWith({ minInstances: 1, timeoutSeconds: 30 }).https.onCall(() => null);
  const ex = {};
  M.attachDistrictStaticMaps(ex, { functions, db: {}, admin: {}, axios: {} });
  const ep = ex.districtStaticMapsDaily.__endpoint;
  assert.strictEqual(ep.platform, 'gcfv1');
  assert.strictEqual(ep.scheduleTrigger.schedule, '0 5 * * *');
  assert.strictEqual(ep.scheduleTrigger.timeZone, 'Asia/Tashkent');
  assert.strictEqual(ep.timeoutSeconds, 540);
  assert.strictEqual(ep.availableMemoryMb, 256);
  // `ResetValue` (deploy'да сукут = 0) ёки null — иккови ҳам JSON'да null; 1 бўлса мерос ўтган бўларди.
  assert.strictEqual(JSON.parse(JSON.stringify(ep)).minInstances, null, `minInstances ${JSON.stringify(ep.minInstances)}`);
  assert.strictEqual(ep.minInstances && ep.minInstances.constructor && ep.minInstances.constructor.name, 'ResetValue');
  assert.deepStrictEqual(ep.secretEnvironmentVariables, [{ key: 'MAPS_STATIC_KEY' }]);
  assert.ok(!ep.region, 'region — repo конвенцияси (gen1 сукут us-central1, evStaticMap каби)');
});

// ─── Static Maps мижози ───
function fakeAxios(resp, seen) {
  return { get: async (url, opts) => { seen.push({ url, opts }); if (resp instanceof Error) throw resp; return resp; } };
}

ok('realFetchStaticMap: 200 image/png → Buffer; калит фақат сўровда', async () => {
  const seen = [];
  const f = M.realFetchStaticMap(fakeAxios({ status: 200, headers: { 'content-type': 'image/png' }, data: Buffer.from([1, 2, 3]) }, seen), () => 'K123');
  const buf = await f('size=400x140');
  assert.deepStrictEqual([...buf], [1, 2, 3]);
  assert.strictEqual(seen[0].url, 'https://maps.googleapis.com/maps/api/staticmap?size=400x140&key=K123');
  assert.strictEqual(seen[0].opts.responseType, 'arraybuffer');
});

ok('realFetchStaticMap: хатолар диагностик кодда, калит/URL хабарда йўқ', async () => {
  const codeOf = async (resp, key = 'K123') => {
    try { await M.realFetchStaticMap(fakeAxios(resp, []), () => key)('q'); return 'none'; } catch (e) {
      assert.ok(!String(e.message).includes('K123'));
      return e.code;
    }
  };
  assert.strictEqual(await codeOf({ status: 403, headers: {}, data: Buffer.from('denied') }), 'MAPS_HTTP_403');
  assert.strictEqual(await codeOf({ status: 200, headers: { 'content-type': 'text/html' }, data: Buffer.from('x') }), 'MAPS_NOT_IMAGE');
  assert.strictEqual(await codeOf({ status: 200, headers: { 'content-type': 'image/png' }, data: Buffer.alloc(0) }), 'MAPS_EMPTY');
  assert.strictEqual(await codeOf(new Error('ECONNRESET K123')), 'MAPS_NETWORK');
  assert.strictEqual(await codeOf({ status: 200 }, ''), 'MAPS_KEY_MISSING');
});

Promise.all(pending).then(() => {
  console.log(`\n${passed}/${pending.length} passed`);
  if (passed !== pending.length) process.exitCode = 1;
});
