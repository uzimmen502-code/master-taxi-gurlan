/**
 * `districtStaticMapsDaily` ижрочиси — ҲАҚИҚИЙ index.js + Firestore Emulator, Storage ва Google Static Maps
 * сохта (эга 2026-12-06).
 *
 *   firebase emulators:exec --only firestore --project demo-dsm-cf "node test/district_static_maps_cf.test.js"
 *
 * Текширилади: босқич OFF (сукут) → ҳеч нарса; туман бўйича ҳужжат/объект; қайта ишга тушиш — Static Maps
 * сўровисиз (ўзгармаган); ўзгарган туман — фақат ўзи, ҳавола (токен) ўзгармайди; битта туман хатоси
 * қолганини тўхтатмайди; бўшаган туман тозаланади; калит йўқ — тўхтайди; туман чегараси.
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-dsm-cf';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index');
const admin = require('firebase-admin');
const M = require('../district_static_maps');

const db = admin.firestore();
const NOW = Date.UTC(2026, 11, 6, 0, 0, 0);
const DAY = 86400000;
const T = (ms) => admin.firestore.Timestamp.fromMillis(ms);

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) { results.push(false); console.log(`FAIL - ${name} :: ${e.stack || e.message}`); }
};
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
const get = async (p) => (await db.doc(p).get()).data();

function harness({ failFor = new Set(), keyMissing = false, maxDistricts } = {}) {
  const fetched = [];
  const saved = [];
  const deleted = [];
  const logs = [];
  let tokenN = 0;
  const runner = M.createRunner({
    db,
    admin,
    now: () => NOW,
    log: (o) => logs.push(o),
    newToken: () => `tok-${String(++tokenN).padStart(8, '0')}`,
    ...(maxDistricts ? { maxDistricts } : {}),
    fileStore: {
      bucketName: () => 'demo-bucket',
      savePng: async (path, buf, token) => { saved.push({ path, bytes: buf.length, token }); },
      deletePath: async (path) => { deleted.push(path); },
    },
    fetchStaticMap: async (query) => {
      fetched.push(query);
      if (keyMissing) throw new M.MapsError('MAPS_KEY_MISSING');
      for (const d of failFor) if (query.includes(d)) throw new M.MapsError('MAPS_HTTP_500');
      return Buffer.from([0x89, 0x50, 0x4e, 0x47]);
    },
  });
  return { runner, fetched, saved, deleted, logs };
}

const listing = (o) => ({
  status: 'active', tier: 'plain', tierUntil: null, areaLat: 41.84, areaLng: 60.39,
  expiresAt: T(NOW + 30 * DAY), createdAt: T(NOW - DAY), title: 'x', ownerKey: 'k', ...o,
});

async function main() {
  await clearEmulator();

  await check('E0 index.js: districtStaticMapsDaily — ўз созламаси, minInstances йўқ', async () => {
    const ep = fns.districtStaticMapsDaily.__endpoint;
    assert.strictEqual(ep.scheduleTrigger.schedule, '0 5 * * *');
    assert.strictEqual(ep.scheduleTrigger.timeZone, 'Asia/Tashkent');
    assert.strictEqual(ep.timeoutSeconds, 540);
    assert.strictEqual(ep.availableMemoryMb, 256);
    assert.strictEqual(JSON.parse(JSON.stringify(ep)).minInstances, null);
    assert.deepStrictEqual(ep.secretEnvironmentVariables, [{ key: 'MAPS_STATIC_KEY' }]);
    assert.ok(fns.evStaticMap, 'evStaticMap ўчирилмаган');
  });

  // Маълумот: гурлан — 3 жонли (1 СРОЧНО амалда, 1 РЕКЛАМА муддати ўтган), урганч — 1;
  // ташланадиганлар: тумансиз (эски), pending, муддати ўтган, яроқсиз туман ID, Ўзбекистондан ташқари.
  await db.doc('realty_listings/g1').set(listing({ districtId: 'gurlan', tier: 'urgent', tierUntil: T(NOW + DAY), areaLat: 41.85 }));
  await db.doc('realty_listings/g2').set(listing({ districtId: 'gurlan', tier: 'promo', tierUntil: T(NOW - DAY), areaLat: 41.86 }));
  await db.doc('realty_listings/g3').set(listing({ districtId: 'gurlan', areaLat: 41.87 }));
  await db.doc('realty_listings/u1').set(listing({ districtId: 'urganch', areaLat: 41.55, areaLng: 60.63 }));
  await db.doc('realty_listings/x1').set(listing({ districtId: '' }));
  await db.doc('realty_listings/x2').set(listing({ districtId: 'gurlan', status: 'pending' }));
  await db.doc('realty_listings/x3').set(listing({ districtId: 'gurlan', expiresAt: T(NOW - 1) }));
  await db.doc('realty_listings/x4').set(listing({ districtId: 'a/b' }));
  await db.doc('realty_listings/x5').set(listing({ districtId: 'gurlan', areaLat: 51.5, areaLng: -0.12 }));

  await check('E1 босқич ҳужжати йўқ — OFF: Static Maps сўрови ҳам, ёзув ҳам йўқ', async () => {
    const h = harness();
    const out = await h.runner.run();
    assert.strictEqual(out.disabled, true);
    assert.strictEqual(h.fetched.length, 0);
    assert.strictEqual((await db.collection(M.COLLECTION).get()).size, 0);
    assert.deepStrictEqual(h.logs, [{ action: 'district_maps_run', result: 'disabled' }]);
  });

  await check('E2 нотўғри қиймат (`realty: "yes"`, `ev: true`) — OFF', async () => {
    await db.doc('server_config/district_static_maps').set({ kinds: { realty: 'yes', ev: true } });
    const h = harness();
    assert.strictEqual((await h.runner.run()).disabled, true);
    assert.strictEqual(h.fetched.length, 0);
  });

  let first;
  await check('E3 ёқилган: туман бўйича битта расм + ҳужжат; ташланадиганлар ҳисобга олинмайди', async () => {
    await db.doc('server_config/district_static_maps').set({ kinds: { realty: true } });
    const h = harness();
    const out = await h.runner.run();
    assert.strictEqual(h.fetched.length, 2);
    assert.deepStrictEqual(h.saved.map((s) => s.path).sort(),
      ['district_static_maps/realty/gurlan.png', 'district_static_maps/realty/urganch.png']);
    const g = await get('district_static_maps/realty_gurlan');
    assert.strictEqual(g.kind, 'realty');
    assert.strictEqual(g.districtId, 'gurlan');
    assert.strictEqual(g.itemCount, 3);
    assert.strictEqual(g.markerCount, 3);
    assert.strictEqual(g.version, M.DSM_VERSION);
    assert.strictEqual(g.day, '2026-12-06');
    assert.strictEqual(g.storagePath, 'district_static_maps/realty/gurlan.png');
    assert.match(g.imageUrl, /^https:\/\/firebasestorage\.googleapis\.com\/v0\/b\/demo-bucket\/o\/district_static_maps%2Frealty%2Fgurlan\.png\?alt=media&token=tok-\d{8}$/);
    assert.ok(g.updatedAt && g.updatedAt.toMillis);
    // СРОЧНО (амалда) — қизил гуруҳ; муддати ўтган РЕКЛАМА — мандарин эмас, яшил.
    const gq = h.fetched.find((q) => q.includes('41.85'));
    assert.ok(gq.includes(encodeURIComponent('color:0xB3261E|41.85,60.39')), gq);
    assert.ok(!gq.includes('0xF28C28'), gq);
    assert.ok(gq.includes(encodeURIComponent('color:0x3FAE5A|41.86,60.39|41.87,60.39')), gq);
    assert.ok(!gq.includes('center='), gq);
    // Битта нуқтали туман — марказ + зум.
    const uq = h.fetched.find((q) => q.includes('60.63'));
    assert.ok(uq.includes('center=41.55,60.63') && uq.includes('zoom=13'), uq);
    const u = await get('district_static_maps/realty_urganch');
    assert.strictEqual(u.itemCount, 1);
    const sum = out.kinds[0];
    assert.strictEqual(sum.result, 'ok');
    assert.strictEqual(sum.written, 2);
    // pending — сўровнинг ўзида (`status == active`) тушиб қолади; notLive = фақат муддати ўтган.
    assert.strictEqual(sum.scanned, 8);
    assert.deepStrictEqual(sum.skipped, { notLive: 1, noDistrict: 2, badPoint: 1 });
    // Логда калит ва Google URL йўқ.
    assert.ok(!JSON.stringify(h.logs).includes('maps.googleapis.com'));
    first = { g, u };
  });

  await check('E4 қайта ишга тушиш (ўша кун, ўзгармаган) — Static Maps сўрови ЙЎҚ, ҳужжат ўзгармайди', async () => {
    const h = harness();
    const out = await h.runner.run();
    assert.strictEqual(h.fetched.length, 0);
    assert.strictEqual(h.saved.length, 0);
    assert.strictEqual(out.kinds[0].unchanged, 2);
    const g = await get('district_static_maps/realty_gurlan');
    assert.strictEqual(g.updatedAt.toMillis(), first.g.updatedAt.toMillis());
  });

  await check('E5 урганчда янги эълон — фақат урганч қайта; ҳавола (токен) ўзгармайди, signature ўзгаради', async () => {
    await db.doc('realty_listings/u2').set(listing({ districtId: 'urganch', areaLat: 41.56, areaLng: 60.64 }));
    const h = harness();
    await h.runner.run();
    assert.strictEqual(h.fetched.length, 1);
    assert.ok(h.fetched[0].includes('60.64'));
    const u = await get('district_static_maps/realty_urganch');
    assert.strictEqual(u.imageUrl, first.u.imageUrl);
    assert.strictEqual(h.saved[0].token, M.tokenFromUrl(first.u.imageUrl));
    assert.notStrictEqual(u.signature, first.u.signature);
    assert.strictEqual(u.itemCount, 2);
  });

  await check('E6 битта туман хатоси қолганини тўхтатмайди; хато тумандаги эски ҳужжат сақланади', async () => {
    await db.doc('realty_listings/g4').set(listing({ districtId: 'gurlan', areaLat: 41.88 }));
    await db.doc('realty_listings/u3').set(listing({ districtId: 'urganch', areaLat: 41.57, areaLng: 60.65 }));
    const before = await get('district_static_maps/realty_gurlan');
    const h = harness({ failFor: new Set(['41.88']) });
    const out = await h.runner.run();
    assert.strictEqual(h.fetched.length, 2);
    assert.strictEqual(out.kinds[0].error, 1);
    assert.strictEqual(out.kinds[0].written, 1);
    assert.strictEqual(out.kinds[0].result, 'partial');
    assert.strictEqual((await get('district_static_maps/realty_urganch')).itemCount, 3);
    const g = await get('district_static_maps/realty_gurlan');
    assert.strictEqual(g.signature, before.signature);
    assert.strictEqual(g.itemCount, 3);
    const err = h.logs.find((l) => l.result === 'error');
    assert.strictEqual(err.errorCode, 'MAPS_HTTP_500');
    assert.strictEqual(err.districtId, 'gurlan');
  });

  await check('E7 калит йўқ — биринчи хатода тўхтайди, тозалаш ҳам йўқ', async () => {
    await db.doc('realty_listings/u1').update({ status: 'blocked' });
    await db.doc('realty_listings/u2').update({ status: 'blocked' });
    await db.doc('realty_listings/u3').update({ status: 'blocked' });
    const h = harness({ keyMissing: true });
    const out = await h.runner.run();
    assert.strictEqual(h.fetched.length, 1); // гурлан (қайта керак) — биринчи ва охирги уриниш
    assert.strictEqual(h.deleted.length, 0);
    assert.strictEqual(out.kinds[0].cleared, 0);
    assert.strictEqual((await get('district_static_maps/realty_urganch')).itemCount, 3);
  });

  await check('E8 бўшаган туман тозаланади: imageUrl бўш, саноқ 0, объект ўчирилади', async () => {
    const h = harness();
    const out = await h.runner.run();
    assert.deepStrictEqual(h.deleted, ['district_static_maps/realty/urganch.png']);
    const u = await get('district_static_maps/realty_urganch');
    assert.strictEqual(u.imageUrl, '');
    assert.strictEqual(u.itemCount, 0);
    assert.strictEqual(u.markerCount, 0);
    assert.strictEqual(out.kinds[0].cleared, 1);
    assert.strictEqual((await get('district_static_maps/realty_gurlan')).itemCount, 4);
    // Яна ишга тушса — қайта тозаланмайди (идемпотент).
    const h2 = harness();
    await h2.runner.run();
    assert.strictEqual(h2.deleted.length, 0);
    assert.strictEqual(h2.fetched.length, 0);
  });

  await check('E9 туман чегараси: maxDistricts 1 — фақат энг кўп эълонли туман', async () => {
    await db.doc('realty_listings/k1').set(listing({ districtId: 'xiva', areaLat: 41.38, areaLng: 60.36 }));
    await db.doc('realty_listings/g5').set(listing({ districtId: 'gurlan', areaLat: 41.89 }));
    const h = harness({ maxDistricts: 1 });
    const out = await h.runner.run();
    assert.strictEqual(h.fetched.length, 1);
    assert.ok(h.fetched[0].includes('41.89'));
    assert.strictEqual(out.kinds[0].cappedOut, 1);
    assert.strictEqual((await db.doc('district_static_maps/realty_xiva').get()).exists, false);
  });

  const passed = results.filter(Boolean).length;
  console.log(`\n${passed}/${results.length} passed`);
  process.exit(passed === results.length ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
