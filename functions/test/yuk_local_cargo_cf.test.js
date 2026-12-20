/**
 * «Туман ичида юк» модернизацияси (эга 2026-12-20): «Юким бор» эълони (`publishYukLocalCargo`)
 * ва меҳмон рўйхати (`listYukLocalPublic`) — `functions/yuk_local.js`.
 *
 * Firestore Emulator (Admin SDK, rules'сиз), real маълумотга тегмайди:
 *   firebase emulators:exec --only firestore --project demo-yuk-cargo "node functions/test/yuk_local_cargo_cf.test.js"
 */
'use strict';
const admin = require('firebase-admin');
const {
  createYukLocal, validateCargoInput, publicDriverRow, tashkentDayKey,
} = require('../yuk_local');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-yuk-cargo';
admin.initializeApp({ projectId: process.env.GCLOUD_PROJECT });
const db = admin.firestore();
const { Timestamp } = admin.firestore;
const DAY = 24 * 60 * 60 * 1000;
const OWNER = '998901112233';
const OTHER = '998907778899';

const results = [];
function check(name, pass, detail) {
  results.push(pass);
  console.log(`${pass ? 'PASS' : 'FAIL'}  ${name}${detail ? '  — ' + detail : ''}`);
}

async function wipe(col) {
  const snap = await db.collection(col).get();
  await Promise.all(snap.docs.map((d) => d.ref.delete()));
}

const yuk = createYukLocal({ db, admin });

function input(id, over = {}, now = Date.now()) {
  return {
    listingId: id,
    cargo: '20 қоп ун',
    weightKg: 1000,
    departDate: tashkentDayKey(now),
    departTime: '15:00',
    from: { lat: 41.85, lng: 60.39, label: 'Гурлан бозори' },
    to: { label: 'Гурлан, Навоий кўчаси' },
    ownerName: 'Ali',
    districtId: 'gurlan',
    regionId: 'xorazm',
    ...over,
  };
}

function testValidation() {
  const now = Date.parse('2026-12-20T10:00:00Z');
  const ok = (over) => validateCargoInput(input('abcdefghij12', over, now), now);
  check('валидация: тўғри киритма — ok', ok({}).ok === true);
  check('чегара: жўнаш куни бугун+4 — ok; бугун+5 — йўқ',
    ok({ departDate: tashkentDayKey(now, 4) }).ok === true
    && ok({ departDate: tashkentDayKey(now, 5) }).ok === false);
  check('кеча — йўқ', ok({ departDate: tashkentDayKey(now, -1) }).field === 'departDate');
  check('чегара: оғирлик 100000 — ok; 100001, 0, 1.5 — йўқ',
    ok({ weightKg: 100000 }).ok && !ok({ weightKg: 100001 }).ok && !ok({ weightKg: 0 }).ok && !ok({ weightKg: 1.5 }).ok);
  check('юк матни бўш/1 ҳарф/121 ҳарф — йўқ',
    !ok({ cargo: '' }).ok && !ok({ cargo: 'a' }).ok && !ok({ cargo: 'x'.repeat(121) }).ok);
  check('listingId ёмон — йўқ', !ok({ listingId: 'a/b' }).ok && !ok({ listingId: 'short' }).ok);
  check('қаердан координатасиз — йўқ', ok({ from: { label: 'x' } }).field === 'from');
  check('қаерга бўш — йўқ; харита нуқтаси билан — ok',
    ok({ to: { label: '' } }).field === 'to' && ok({ to: { label: 'Бозор', lat: 41.8, lng: 60.4 } }).ok);
  check('вақт 25:00 — йўқ; бўш — ok', !ok({ departTime: '25:00' }).ok && ok({ departTime: '' }).ok);
}

async function testPublish() {
  await Promise.all(['yuk_local_cargo', 'yuk_local_owner_state'].map(wipe));
  const now = Date.now();
  const r = await yuk.publishCargo(OWNER, input('cargoA000001'), now);
  const d = (await db.doc('yuk_local_cargo/cargoA000001').get()).data() || {};
  check('яратиш: ok, телефон токендан, active, scope local, 5 сутка',
    r.ok && d.phone === `+${OWNER}` && d.ownerId === OWNER && d.status === 'active' && d.scope === 'local'
    && d.type === 'cargo' && d.unit === 'kg' && d.weight === 1000
    && Math.abs(d.expiresAt.toMillis() - (now + 5 * DAY)) < 1000, JSON.stringify(r));

  const again = await yuk.publishCargo(OWNER, input('cargoA000001', { cargo: 'бошқа' }), now);
  const n = (await db.collection('yuk_local_cargo').get()).size;
  const d2 = (await db.doc('yuk_local_cargo/cargoA000001').get()).data() || {};
  check('идемпотент: ўша ID қайта — retried, иккинчи эълон йўқ, ўзгармайди',
    again.ok && again.retried === true && n === 1 && d2.cargo === '20 қоп ун');

  const stranger = await yuk.publishCargo(OTHER, input('cargoA000001'), now);
  check('бегона ўша ID билан — NOT_OWNER', !stranger.ok && stranger.code === 'YUK_CARGO_NOT_OWNER');

  const anon = await yuk.publishCargo('', input('cargoB000001'), now);
  check('телефонсиз — UNAUTHENTICATED', !anon.ok && anon.code === 'YUK_CARGO_UNAUTHENTICATED');

  const badClient = await yuk.publishCargo(OWNER, input('cargoB000002', { weightKg: -5 }), now);
  check('клиент нотўғри оғирлик — BAD_INPUT, ёзув йўқ',
    !badClient.ok && badClient.code === 'YUK_CARGO_BAD_INPUT'
    && !(await db.doc('yuk_local_cargo/cargoB000002').get()).exists);
}

async function testLimit() {
  await Promise.all(['yuk_local_cargo', 'yuk_local_owner_state'].map(wipe));
  const now = Date.now();
  // Муддати ўтган эълон ҳисобга кирмайди.
  await db.doc('yuk_local_cargo/old0000001').set({
    ownerId: OWNER, status: 'active', expiresAt: Timestamp.fromMillis(now - DAY),
  });
  for (let i = 0; i < 9; i++) {
    const r = await yuk.publishCargo(OWNER, input(`lim${String(i).padStart(8, '0')}`), now);
    if (!r.ok) check(`чеклов: ${i + 1}-эълон ўтиши керак`, false, JSON.stringify(r));
  }
  // 10-ўрин учун иккита параллел сўров — фақат бири ўтади (22-банд).
  const [a, b] = await Promise.all([
    yuk.publishCargo(OWNER, input('race0000001'), now),
    yuk.publishCargo(OWNER, input('race0000002'), now),
  ]);
  check('параллел: 10-ўринга фақат битта ғолиб, иккинчиси YUK_ACTIVE_LIMIT',
    [a, b].filter((x) => x.ok).length === 1 && [a, b].some((x) => x.code === 'YUK_ACTIVE_LIMIT'),
    JSON.stringify([a.code || 'ok', b.code || 'ok']));
  const other = await yuk.publishCargo(OTHER, input('oth0000001'), now);
  check('бошқа эга чекловга кирмайди', other.ok === true);
}

async function testPublicList() {
  await wipe('yuk_local_drivers');
  const now = Date.now();
  const base = {
    ownerId: OWNER, ownerName: 'Ali', phone: `+${OWNER}`, plateNumber: '90A123BC', locationLabel: 'Уй манзили',
    vehicleType: 'labo', capacityKg: 800, lat: 41.851234, lng: 60.394567, workStartMinutes: 420,
    workEndMinutes: 1200, loadStatus: 'empty', acceptRadiusKm: 20,
    updatedAt: Timestamp.fromMillis(now - 1000), expiresAt: Timestamp.fromMillis(now + 10 * DAY),
  };
  await Promise.all([
    db.doc('yuk_local_drivers/d1').set({ ...base, districtId: 'gurlan' }),
    db.doc('yuk_local_drivers/d2').set({ ...base, districtId: '' }),
    db.doc('yuk_local_drivers/d3').set({ ...base, districtId: 'gurlan', isDemo: true }),
    db.doc('yuk_local_drivers/d4').set({ ...base, districtId: 'gurlan', expiresAt: Timestamp.fromMillis(now - 1) }),
    db.doc('yuk_local_drivers/d5').set({ ...base, districtId: 'urganch' }),
    db.doc('yuk_local_drivers/d6').set({ ...base, districtId: 'gurlan', lat: 0, lng: 0 }),
  ]);
  const r = await yuk.listPublic(['gurlan'], now);
  const ids = r.ok ? r.rows.map((x) => x.id).sort().join(',') : '';
  check('меҳмон: туман + ҳудудсиз; намуна/муддати ўтган/бошқа туман/GPSсиз — йўқ', ids === 'd1,d2', ids);
  const row = r.ok ? r.rows[0] : {};
  const leaked = ['phone', 'ownerId', 'ownerName', 'plateNumber', 'locationLabel'].filter((k) => k in row);
  check('меҳмон қаторида ПИИ йўқ (телефон, ownerId, исм, рақам, манзил)', leaked.length === 0, leaked.join(','));
  check('координата 3 хонагача яхлитланган', row.lat === 41.851 && row.lng === 60.395, `${row.lat},${row.lng}`);
  await db.doc('yuk_local_drivers/d7').set({ ...base, districtId: 'gurlan' });
  const cached = await yuk.listPublic(['gurlan'], now + 1000);
  check('кэш: 60 с ичида Firestore ўқилмайди (янги ёзув ҳали йўқ)', cached.cached === true && cached.rows.length === 2);
  const fresh = await yuk.listPublic(['gurlan'], now + 61 * 1000);
  check('кэш: 60 с дан кейин янгиланади', fresh.cached === false && fresh.rows.length === 3);
  const many = Array.from({ length: 31 }, (_, i) => `d${i}`);
  check('ёмон киритма: бўш / 31 туман — YUK_PUBLIC_BAD_INPUT',
    (await yuk.listPublic([], now)).code === 'YUK_PUBLIC_BAD_INPUT'
    && (await yuk.listPublic(many, now)).code === 'YUK_PUBLIC_BAD_INPUT');
  const legacyTons = publicDriverRow('x', { capacityTons: 1.5, lat: 1, lng: 1, loadStatus: 'offline' });
  check('эски capacityTons → кг; offline → empty', legacyTons.capacityKg === 1500 && legacyTons.loadStatus === 'empty');
}

async function testDailyCleanup() {
  await Promise.all(['yuk_local_cargo', 'yuk_local_drivers'].map(wipe));
  const now = Date.now();
  await db.doc('yuk_local_cargo/exp1').set({ ownerId: OWNER, status: 'active', expiresAt: Timestamp.fromMillis(now - 1000) });
  await db.doc('yuk_local_cargo/live1').set({ ownerId: OWNER, status: 'active', expiresAt: Timestamp.fromMillis(now + DAY) });
  const stats = await yuk.runDaily(now);
  const left = (await db.collection('yuk_local_cargo').get()).docs.map((d) => d.id).join(',');
  check('кунлик: муддати ўтган юк эълони ўчади, фаоли қолади', stats.cargoDeleted === 1 && left === 'live1', left);
}

(async () => {
  try {
    testValidation();
    await testPublish();
    await testLimit();
    await testPublicList();
    await testDailyCleanup();
  } catch (e) {
    check('кутилмаган хато', false, e.stack || e.message);
  }
  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
})();
