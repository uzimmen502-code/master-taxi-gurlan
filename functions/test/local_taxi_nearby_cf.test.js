/**
 * Mahalliy taksi — `getNearbyLocalTaxiDrivers` (yo'lovchi xaritasidagi yaqin haydovchilar, ega 2026-12-07).
 * Sof funksiyalar + Firestore Emulator (Admin SDK) ustida callable `.run(data, context)`.
 *
 *   firebase emulators:exec --only firestore --project demo-local-taxi-nearby \
 *     "node functions/test/local_taxi_nearby_cf.test.js"
 *
 * P — sof qoidalar (kirish tekshiruvi, filtr, radius chegarasi, cheklov, siljish chegarasi, rate limit).
 * C — callable: auth, xato kodlari, PII yo'qligi, kesh, rate limit, modul darvozasi, index.js ulanishi.
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-local-taxi-nearby';
process.env.FUNCTIONS_EMULATOR = 'true';

const fns = require('../index.js');
const admin = require('firebase-admin');
const functions = require('firebase-functions');
const db = admin.firestore();
const nb = require('../local_taxi_nearby');
const moduleGate = require('../module_gate');
const { haversineMeters } = require('../local_taxi');

const PASSENGER = '998901110001';
const OTHER = '998901110002';
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });
const callerPhone = (c) => String((c && c.auth && c.auth.token && c.auth.token.phone_number) || '').replace(/\D/g, '');
const canonicalUid = (v) => { const d = String(v || '').replace(/\D/g, ''); return d.length === 9 ? `998${d}` : d; };

// Gurlan markazi atrofi.
const LAT = 41.8442;
const LNG = 60.3925;
const NOW = Date.UTC(2026, 11, 7, 9, 0, 0);
const M_LAT = 1 / 111320; // 1 m kenglikda
const mLng = (lat) => 1 / (111320 * Math.cos(lat * Math.PI / 180));
/** Markazdan shimolga `m` metr. */
const north = (m) => LAT + m * M_LAT;
/** Markazdan sharqqa `m` metr. */
const east = (m) => LNG + m * mLng(LAT);
const MAX_AXIS_ERR_M = nb.GRID_M / 2 + nb.JITTER_M + 2; // +2 m: 5 xonali yaxlitlash

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e && e.stack ? e.stack.split('\n').slice(0, 3).join(' | ') : e}`);
  }
};
async function expectCode(promise, code, status) {
  try {
    await promise;
  } catch (e) {
    assert.strictEqual(e.message, code, `kod: ${e.message}`);
    if (status) assert.strictEqual(e.code, status, `status: ${e.code}`);
    assert.ok(!/at |Error:/.test(JSON.stringify(e.details || {})), 'details da stack yo\'q');
    return;
  }
  throw new Error(`${code} kutilgan edi, muvaffaqiyat qaytdi`);
}
async function wipe(col) {
  const s = await db.collection(col).get();
  await Promise.all(s.docs.map((d) => d.ref.delete()));
}

/** Haydovchi hujjati (PII maydonlari bilan — javobga tushmasligi tekshiriladi). */
function driverDoc(extra = {}) {
  return {
    name: 'Alisher Karimov', phone: '998907771122', plate: '90A123BC', car: 'Cobalt',
    fcmToken: 'tok_secret_123', isOnline: true, isBusy: false, taxiType: 'local',
    lat: north(300), lng: LNG, updatedAt: admin.firestore.Timestamp.fromMillis(NOW - 20 * 1000),
    ...extra,
  };
}

/** Yangi (keshi bo'sh) callable nusxasi — soat va tasodif boshqariladi. */
function fresh({ clock, gate } = {}) {
  const exp = {};
  let n = 0;
  nb.attachLocalTaxiNearby(exp, {
    functions, db, callerPhone, canonicalUid,
    now: () => clock.t,
    newId: () => `rid_${++n}_${Math.random().toString(36).slice(2, 8)}`,
    ...(gate === undefined ? { gate: async () => ({ open: true }) } : (gate ? { gate } : {})),
  });
  return (data, who = PASSENGER) => exp.getNearbyLocalTaxiDrivers.run(data, who ? ctxOf(who) : {});
}

function pureTests() {
  return [
    ['P1 parseRequest: to\'g\'ri → radius 3; noto\'g\'ri koordinata → POSITION_INVALID', () => {
      assert.deepStrictEqual(nb.parseRequest({ lat: LAT, lng: LNG }), { lat: LAT, lng: LNG, radiusKm: 3 });
      for (const bad of [null, {}, { lat: LAT }, { lat: '41.8', lng: '60.3' }, { lat: 91, lng: 0.5 },
        { lat: -90.0001, lng: 1 }, { lat: 41, lng: 180.5 }, { lat: 41, lng: -181 }, { lat: NaN, lng: 1 },
        { lat: Infinity, lng: 1 }, { lat: 0, lng: 0 }]) {
        assert.strictEqual(nb.parseRequest(bad).error, 'POSITION_INVALID', JSON.stringify(bad));
      }
      // Chegaralar kiradi.
      assert.ok(!nb.parseRequest({ lat: 90, lng: 180 }).error);
      assert.ok(!nb.parseRequest({ lat: -90, lng: -180 }).error);
    }],
    ['P2 parseRequest radius: 0/manfiy/matn/NaN → RADIUS_INVALID; 100 → 7; 0.1 → 0.5; 7 → 7', () => {
      for (const r of [0, -1, '3', NaN, Infinity]) {
        assert.strictEqual(nb.parseRequest({ lat: LAT, lng: LNG, radiusKm: r }).error, 'RADIUS_INVALID', String(r));
      }
      assert.strictEqual(nb.parseRequest({ lat: LAT, lng: LNG, radiusKm: 100 }).radiusKm, nb.MAX_RADIUS_KM);
      assert.strictEqual(nb.parseRequest({ lat: LAT, lng: LNG, radiusKm: 0.1 }).radiusKm, nb.MIN_RADIUS_KM);
      assert.strictEqual(nb.parseRequest({ lat: LAT, lng: LNG, radiusKm: 7 }).radiusKm, 7);
      assert.strictEqual(nb.parseRequest({ lat: LAT, lng: LNG, radiusKm: 5 }).radiusKm, 5);
    }],
    ['P3 selectNearby: offlayn/band/boshqa tur/koordinatasiz/eskirgan/updatedAt yo\'q chiqariladi', () => {
      const ok = { isOnline: true, isBusy: false, taxiType: 'local', lat: north(100), lng: LNG, updatedAtMs: NOW - 1000 };
      const rows = [
        ok,
        { ...ok, taxiType: 'alone' },
        { ...ok, taxiType: 'both' },
        { ...ok, isOnline: false },
        { ...ok, isBusy: true },
        { ...ok, taxiType: 'marshrut' },
        { ...ok, taxiType: 'intercity' },
        { ...ok, taxiType: '' },
        { ...ok, lat: NaN },
        { ...ok, lat: 0, lng: 0 },
        { ...ok, updatedAtMs: 0 },
        { ...ok, updatedAtMs: NOW - nb.STALE_MS - 1 },
      ];
      const sel = nb.selectNearby(rows, { lat: LAT, lng: LNG, radiusKm: 3, nowMs: NOW });
      assert.strictEqual(sel.length, 3);
      // Chegara: aynan STALE_MS — hali yangi.
      const edge = nb.selectNearby([{ ...ok, updatedAtMs: NOW - nb.STALE_MS }], { lat: LAT, lng: LNG, radiusKm: 3, nowMs: NOW });
      assert.strictEqual(edge.length, 1);
    }],
    ['P4 selectNearby radius chegarasi: aynan radius masofasi kiradi, +1 m chiqadi; yaqinidan saralanadi', () => {
      const row = (lat) => ({ isOnline: true, isBusy: false, taxiType: 'local', lat, lng: LNG, updatedAtMs: NOW });
      // haversine butun metr — radiusga tushadigan eng uzoq nuqtani topamiz.
      let inside = north(2990);
      while (haversineMeters(LAT, LNG, inside + M_LAT, LNG) <= 3000) inside += M_LAT;
      assert.ok(haversineMeters(LAT, LNG, inside, LNG) <= 3000);
      const outside = inside + 2 * M_LAT;
      assert.ok(haversineMeters(LAT, LNG, outside, LNG) > 3000);
      const sel = nb.selectNearby([row(outside), row(inside), row(north(50))], { lat: LAT, lng: LNG, radiusKm: 3, nowMs: NOW });
      assert.strictEqual(sel.length, 2);
      assert.ok(sel[0].distanceM < sel[1].distanceM, 'yaqinidan uzog\'iga');
    }],
    [`P5 selectNearby cheklov: 30 ta mos → ${nb.MAX_MARKERS} ta (eng yaqinlari)`, () => {
      const rows = Array.from({ length: 30 }, (_, i) => ({
        isOnline: true, isBusy: false, taxiType: 'local', lat: north(50 + i * 40), lng: LNG, updatedAtMs: NOW,
      }));
      const sel = nb.selectNearby(rows, { lat: LAT, lng: LNG, radiusKm: 7, nowMs: NOW });
      assert.strictEqual(sel.length, nb.MAX_MARKERS);
      assert.ok(sel[nb.MAX_MARKERS - 1].distanceM <= haversineMeters(LAT, LNG, north(50 + 19 * 40), LNG));
    }],
    [`P6 coarsen: har o'q bo'yicha xato ≤ ${MAX_AXIS_ERR_M} m (rand 0, ~1, tasodifiy); bir katak + bir xil rand → bir xil nuqta`, () => {
      let seed = 12345;
      const lcg = () => { seed = (seed * 1103515245 + 12345) % 2147483648; return seed / 2147483648; };
      const rands = [() => 0, () => 0.999999, () => 0.5, lcg];
      for (let i = 0; i < 3000; i++) {
        const lat = 37 + lcg() * 9; // O'zbekiston kengliklari
        const lng = 56 + lcg() * 17;
        const r = rands[i % rands.length];
        const c = nb.coarsen(lat, lng, r);
        const errLatM = Math.abs(c.lat - lat) * 111320;
        const errLngM = Math.abs(c.lng - lng) * 111320 * Math.cos(lat * Math.PI / 180);
        assert.ok(errLatM <= MAX_AXIS_ERR_M, `lat xato ${errLatM}`);
        assert.ok(errLngM <= MAX_AXIS_ERR_M, `lng xato ${errLngM}`);
      }
      // Bir katak ichidagi ikki xil aniq joy — bir xil natija (aniq joy tiklanmaydi).
      const step = nb.GRID_M / 111320;
      const base = Math.round(LAT / step) * step;
      const a = nb.coarsen(base + step * 0.1, LNG, () => 0.5);
      const b = nb.coarsen(base - step * 0.1, LNG, () => 0.5);
      assert.strictEqual(a.lat, b.lat);
      // Siljish haqiqatan ishlaydi.
      assert.notStrictEqual(nb.coarsen(LAT, LNG, () => 0).lat, nb.coarsen(LAT, LNG, () => 0.999).lat);
    }],
    ['P7 buildMarkers: faqat {id, lat, lng}', () => {
      const m = nb.buildMarkers([{ lat: LAT, lng: LNG, distanceM: 5 }], () => 0.3, () => 'x1');
      assert.deepStrictEqual(Object.keys(m[0]).sort(), ['id', 'lat', 'lng']);
      assert.strictEqual(m[0].id, 'x1');
    }],
    [`P8 rate limiter: ${nb.RATE_LIMIT} ta o'tadi, keyingisi rad; boshqa kalit alohida; oyna o'tgach yana`, () => {
      const rl = nb.createRateLimiter();
      for (let i = 0; i < nb.RATE_LIMIT; i++) assert.strictEqual(rl.hit('a', NOW + i), true);
      assert.strictEqual(rl.hit('a', NOW + 100), false);
      assert.strictEqual(rl.hit('b', NOW + 100), true);
      assert.strictEqual(rl.hit('a', NOW + nb.RATE_WINDOW_MS), true, 'birinchi urinish oynadan chiqdi');
    }],
  ];
}

async function main() {
  for (const [name, fn] of pureTests()) await check(name, fn);

  await Promise.all(['drivers', 'users', 'config'].map(wipe));
  moduleGate.resetCache();

  await check('C1 kirmagan → AUTH_REQUIRED; telefonsiz token → PHONE_TOKEN_REQUIRED', async () => {
    const call = fresh({ clock: { t: NOW } });
    await expectCode(call({ lat: LAT, lng: LNG }, null), 'AUTH_REQUIRED', 'unauthenticated');
    const exp = {};
    nb.attachLocalTaxiNearby(exp, { functions, db, callerPhone, canonicalUid, gate: async () => ({ open: true }) });
    await expectCode(exp.getNearbyLocalTaxiDrivers.run({ lat: LAT, lng: LNG }, { auth: { uid: 'x', token: {} } }),
        'PHONE_TOKEN_REQUIRED', 'unauthenticated');
  });

  await check('C2 noto\'g\'ri koordinata/radius → invalid-argument (POSITION_INVALID / RADIUS_INVALID)', async () => {
    const call = fresh({ clock: { t: NOW } });
    await expectCode(call({ lat: 95, lng: LNG }), 'POSITION_INVALID', 'invalid-argument');
    await expectCode(call({ lat: 'abc', lng: LNG }), 'POSITION_INVALID', 'invalid-argument');
    await expectCode(call({ lat: LAT, lng: LNG, radiusKm: -2 }), 'RADIUS_INVALID', 'invalid-argument');
  });

  // Ma'lumot: 4 ta mos + 6 ta mos emas.
  const seed = {
    ok_local: driverDoc(),
    ok_alone: driverDoc({ taxiType: 'alone', lat: north(-800), lng: east(400) }),
    ok_both: driverDoc({ taxiType: 'both', lat: north(1500), lng: east(-900) }),
    ok_edge: driverDoc({ lat: north(2950) }),
    busy: driverDoc({ isBusy: true }),
    offline: driverDoc({ isOnline: false }),
    marshrut: driverDoc({ taxiType: 'marshrut' }),
    stale: driverDoc({ updatedAt: admin.firestore.Timestamp.fromMillis(NOW - 5 * 60 * 1000) }),
    far: driverDoc({ lat: north(10000) }),
    nogps: driverDoc({ lat: null, lng: null }),
  };
  const PII = ['Alisher', 'Karimov', '998907771122', '90A123BC', 'Cobalt', 'tok_secret', ...Object.keys(seed)];
  await Promise.all(Object.entries(seed).map(([id, d]) => db.collection('drivers').doc(id).set(d)));

  await check('C3 faqat onlayn+bo\'sh+mahalliy+yangi+radius ichidagi 4 ta; javobda PII/haydovchi id yo\'q; joy ≤125 m', async () => {
    const call = fresh({ clock: { t: NOW } });
    const res = await call({ lat: LAT, lng: LNG });
    assert.strictEqual(res.ok, true);
    assert.strictEqual(res.radiusKm, 3);
    assert.strictEqual(res.pollAfterSec, nb.POLL_AFTER_SEC);
    assert.deepStrictEqual(Object.keys(res).sort(), ['markers', 'ok', 'pollAfterSec', 'radiusKm']);
    assert.strictEqual(res.markers.length, 4, JSON.stringify(res.markers));
    const json = JSON.stringify(res);
    for (const s of PII) assert.ok(!json.includes(s), `javobda «${s}» bor`);
    const real = ['ok_local', 'ok_alone', 'ok_both', 'ok_edge'].map((k) => seed[k]);
    for (const m of res.markers) {
      assert.deepStrictEqual(Object.keys(m).sort(), ['id', 'lat', 'lng']);
      const near = real.some((r) => Math.abs(m.lat - r.lat) * 111320 <= MAX_AXIS_ERR_M
          && Math.abs(m.lng - r.lng) / mLng(r.lat) <= MAX_AXIS_ERR_M);
      assert.ok(near, `marker haqiqiy haydovchidan uzoq: ${JSON.stringify(m)}`);
    }
    assert.strictEqual(new Set(res.markers.map((m) => m.id)).size, 4, 'id takrorlanmaydi');
  });

  await check('C4 radius 7 km dan katta so\'ralsa 7 ga qisqaradi (10 km dagi haydovchi baribir yo\'q); radius 1 → faqat yaqini', async () => {
    const call = fresh({ clock: { t: NOW } });
    const big = await call({ lat: LAT, lng: LNG, radiusKm: 50 });
    assert.strictEqual(big.radiusKm, 7);
    assert.strictEqual(big.markers.length, 4);
    const small = await call({ lat: LAT, lng: LNG, radiusKm: 1 });
    assert.strictEqual(small.markers.length, 2, 'ok_local 300 m + ok_alone ~894 m');
  });

  await check('C5 id har so\'rovda yangi (haydovchini so\'rovlar orasida kuzatib bo\'lmaydi)', async () => {
    const call = fresh({ clock: { t: NOW } });
    const a = await call({ lat: LAT, lng: LNG });
    const b = await call({ lat: LAT, lng: LNG });
    const ids = new Set(a.markers.map((m) => m.id));
    assert.ok(b.markers.every((m) => !ids.has(m.id)));
  });

  await check(`C6 kesh: ${nb.SCAN_CACHE_MS / 1000} s ichida yangi haydovchi ko'rinmaydi, keyin ko'rinadi`, async () => {
    const clock = { t: NOW };
    const call = fresh({ clock });
    assert.strictEqual((await call({ lat: LAT, lng: LNG })).markers.length, 4);
    await db.collection('drivers').doc('late').set(driverDoc({ lat: north(600) }));
    clock.t = NOW + nb.SCAN_CACHE_MS - 1;
    assert.strictEqual((await call({ lat: LAT, lng: LNG })).markers.length, 4, 'kesh');
    clock.t = NOW + nb.SCAN_CACHE_MS + 1;
    assert.strictEqual((await call({ lat: LAT, lng: LNG })).markers.length, 5, 'kesh yangilandi');
    await db.collection('drivers').doc('late').delete();
  });

  await check(`C7 cheklov: 30 ta yaqin haydovchi → ${nb.MAX_MARKERS} ta marker`, async () => {
    const batch = db.batch();
    for (let i = 0; i < 30; i++) batch.set(db.collection('drivers').doc(`many_${i}`), driverDoc({ lat: north(100 + i * 20) }));
    await batch.commit();
    const call = fresh({ clock: { t: NOW } });
    assert.strictEqual((await call({ lat: LAT, lng: LNG })).markers.length, nb.MAX_MARKERS);
    const del = db.batch();
    for (let i = 0; i < 30; i++) del.delete(db.collection('drivers').doc(`many_${i}`));
    await del.commit();
  });

  await check(`C8 rate limit: ${nb.RATE_LIMIT} ta o'tadi, ${nb.RATE_LIMIT + 1}-chi RATE_LIMITED; boshqa yo'lovchi o'tadi; daqiqadan keyin yana`, async () => {
    const clock = { t: NOW };
    const call = fresh({ clock });
    for (let i = 0; i < nb.RATE_LIMIT; i++) await call({ lat: LAT, lng: LNG });
    await expectCode(call({ lat: LAT, lng: LNG }), 'RATE_LIMITED', 'resource-exhausted');
    assert.strictEqual((await call({ lat: LAT, lng: LNG }, OTHER)).ok, true);
    clock.t = NOW + nb.RATE_WINDOW_MS;
    assert.strictEqual((await call({ lat: LAT, lng: LNG })).ok, true);
  });

  await check('C9 modul darvozasi (haqiqiy module_gate): local_taxi yopiq tumanda MODULE_CLOSED, ochiq tumanda ok', async () => {
    await db.collection('config').doc('module_defaults').set({ enforce: true, modules: { local_taxi: 'hidden' } });
    await db.collection('geo_district_modules').doc('gurlan').set({ manualModules: ['local_taxi'], modules: { local_taxi: 'enabled' } });
    await db.collection('users').doc(PASSENGER).set({ districtId: 'xiva' });
    await db.collection('users').doc(OTHER).set({ districtId: 'gurlan' });
    moduleGate.resetCache();
    const call = fresh({ clock: { t: NOW }, gate: null });
    await expectCode(call({ lat: LAT, lng: LNG }), 'MODULE_CLOSED', 'failed-precondition');
    assert.strictEqual((await call({ lat: LAT, lng: LNG }, OTHER)).ok, true);
    // Faol (tepada tanlangan) tuman = gurlan → ochiq.
    assert.strictEqual((await call({ lat: LAT, lng: LNG, geoDistrictId: 'gurlan' })).ok, true);
    await Promise.all(['config', 'geo_district_modules', 'users'].map(wipe));
    moduleGate.resetCache();
  });

  await check('C10 index.js ulangan: export bor, kirmagan → AUTH_REQUIRED, haqiqiy soat bilan yangi haydovchi ko\'rinadi', async () => {
    assert.strictEqual(typeof fns.getNearbyLocalTaxiDrivers, 'function');
    await expectCode(fns.getNearbyLocalTaxiDrivers.run({ lat: LAT, lng: LNG }, {}), 'AUTH_REQUIRED');
    await wipe('drivers');
    await db.collection('drivers').doc('live1').set(driverDoc({ updatedAt: admin.firestore.Timestamp.now() }));
    const res = await fns.getNearbyLocalTaxiDrivers.run({ lat: LAT, lng: LNG }, ctxOf(PASSENGER));
    assert.strictEqual(res.ok, true);
    assert.strictEqual(res.markers.length, 1);
  });

  const passed = results.filter(Boolean).length;
  console.log(`\n${passed}/${results.length} passed`);
  process.exit(passed === results.length ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
