/**
 * Тезлик (аудит 12-14; эга 2026-12-15): `insuranceGetMyState` («тузат») ва `getMyIncentiveOffers` («ок») — НАТИЖА
 * аввалгидек, ўқишлар параллел / N+1 йўқ. Firestore Emulator; ҳар ўқишга сунъий кечикиш қўшилган «асбобли» db орқали
 * бир вақтдаги ўқишлар ва ўқишлар рўйхати ўлчанади.
 *
 *   firebase emulators:exec --only firestore --project demo-w3extras "node test/w3_parallel_reads_cf.test.js"
 *
 * Эски кодга солиштириш (бир марта, қўлда): эски нусхаларни `functions/.w3_old_car_insurance.js` ва
 * `functions/.w3_old_incentives.js` қилиб қўйиб, `W3_COMPARE_OLD=1` билан ишга туширилса — иккала нусха бир хил
 * маълумотда чақирилиб, жавоблар `deepStrictEqual` билан солиштирилади (файллар бўлмаса — ўтказилади).
 */
'use strict';
const assert = require('assert');
const fs = require('fs');
const path = require('path');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-w3extras';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const admin = require('firebase-admin');
const functions = require('firebase-functions');
const moduleGate = require('../module_gate');

if (!admin.apps.length) admin.initializeApp({ projectId: process.env.GCLOUD_PROJECT });
const db = admin.firestore();
const HttpsError = functions.https.HttpsError;

const DAY = 86400000;
Object.defineProperty(admin, 'auth', {
  configurable: true,
  value: () => ({ getUser: async () => ({ metadata: { creationTime: new Date(Date.now() - DAY).toUTCString() } }) }),
});

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.stack || e.message}`);
  }
};
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

/**
 * «Асбобли» db: ҳар `get()` / `getAll()` олдидан [delayMs] кутади, бир вақтда очиқ ўқишлар энг кўпи (`max`) ва ўқилган
 * йўллар (`reads`) ёзилади. Қолган амаллар (set, update) — ҳақиқий db'га ўзгаришсиз.
 */
function instrument(real, delayMs) {
  const stats = { inflight: 0, max: 0, reads: [], getAll: 0 };
  const raw = new WeakMap();
  const track = async (label, fn) => {
    stats.inflight += 1;
    stats.max = Math.max(stats.max, stats.inflight);
    stats.reads.push(label);
    try { await sleep(delayMs); return await fn(); } finally { stats.inflight -= 1; }
  };
  const labelOf = (t) => (t && typeof t.path === 'string' ? t.path : `query:${(t && t._queryOptions && t._queryOptions.collectionId) || '?'}`);
  const wrap = (target) => {
    const p = new Proxy(target, {
      get(t, prop) {
        const v = t[prop];
        if (typeof v !== 'function') return v;
        if (prop === 'get') return (...a) => track(labelOf(t), () => v.apply(t, a));
        if (['collection', 'doc', 'where', 'orderBy', 'limit', 'select'].includes(prop)) return (...a) => wrap(v.apply(t, a));
        return v.bind(t);
      },
    });
    raw.set(p, target);
    return p;
  };
  const dbp = new Proxy(real, {
    get(t, prop) {
      if (prop === 'collection') return (...a) => wrap(t.collection(...a));
      if (prop === 'getAll') {
        return (...refs) => {
          stats.getAll += 1;
          return track(`getAll:${refs.length}`, () => t.getAll(...refs.map((r) => raw.get(r) || r)));
        };
      }
      const v = t[prop];
      return typeof v === 'function' ? v.bind(t) : v;
    },
  });
  return { db: dbp, stats };
}

const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });
const callerPhone = (c) => String(c.auth.token.phone_number || '').replace(/\D/g, '');
const canonicalUid = (v) => { const d = String(v).replace(/\D/g, ''); return d.length === 9 ? `998${d}` : d; };
const requireCallerRoles = async (c, roles) => {
  const uid = callerPhone(c);
  const role = ((await db.doc(`users/${uid}`).get()).data() || {}).role || 'user';
  if (!roles.includes(role)) throw new HttpsError('permission-denied', 'x');
  return uid;
};
const fakeNow = Date.UTC(2026, 10, 28, 6);

function attachInsurance(mod, theDb) {
  const local = {};
  mod.attachCarInsurance(local, {
    functions, db: theDb, admin, nowMs: () => fakeNow, callerPhone, canonicalUid, requireCallerRoles,
    notifyUserInApp: async () => {}, storage: { async save() { return {}; }, async remove() {}, async signedUrl() { return ''; } },
  });
  return local;
}
function attachIncentives(mod, theDb) {
  const local = {};
  mod.attachIncentives(local, { functions, db: theDb, admin, callerPhone, canonicalUid, requireCallerRoles, phoneGate: null });
  return local;
}
const oldPath = (name) => path.join(__dirname, '..', `.w3_old_${name}.js`);
const loadOld = (name) => (process.env.W3_COMPARE_OLD === '1' && fs.existsSync(oldPath(name)) ? require(oldPath(name)) : null);

const ADMIN = '998915100001';
const U = '998912100001'; // ички рўйхатда, аъзолиги бор
const OUT = '998912100009'; // рўйхатда йўқ — мавжуд эмас
const W = '998914100002'; // рағбат: битта грант олинган

async function main() {
  await clearEmulator();
  const ci = require('../car_insurance');
  const real = attachInsurance(ci, db);
  const callReal = (name, data, who) => real[name].run(data, ctxOf(who));

  await db.doc(`users/${ADMIN}`).set({ role: 'admin' });
  await db.doc(`users/${U}`).set({ role: 'user', districtId: 'gurlan', carBrand: 'Chevrolet', carModel: 'Cobalt', carColor: 'oq', carPlate: '01 A 123 BC', carSeats: 4, carYear: 2020, carInsurance: { expiresOn: '2027-01-10', policyType: 'osago', source: 'self' } });
  await db.doc(`users/${OUT}`).set({ role: 'user', districtId: 'gurlan' });
  await db.doc('geo_districts/gurlan').set({ regionId: 'xorazm' });
  await db.doc('config/module_defaults').set({ modules: {} });
  await callReal('adminInsuranceSaveConfig', { config: { stage: 'internal', internalPhones: [U], pilotDistrictIds: [], agentPhones: [], reporterPhones: [], kaskoEnabled: false, remindersEnabled: true } }, ADMIN);
  await callReal('adminInsurancePublishTariff', { rows: ci.ownerDraftRows(), note: 'v1' }, ADMIN);
  await callReal('adminInsuranceSaveCampaign', { year: 2026, campaign: { stage: 'internal', internalPhones: [U], pilotDistrictIds: [], bonusEnabled: true, bonusAmount: 100000, bonusValidityDays: 60, bonusMaxOrderSharePct: 100, bonusBudgetTotal: 150000, oilEnabled: true, oilSteps: [{ count: 1, pct: 50 }, { count: 2, pct: 100 }] } }, ADMIN);
  await db.collection('insurance_enrollments').doc(`2025_${U}`).set({ uid: U, year: 2025, option: 'oil', plate: '01A123BC', status: 'active', oilChanges: 2, oilSteps: [{ count: 1, pct: 50 }, { count: 2, pct: 100 }] });
  await db.collection('insurance_enrollments').doc(`2026_${U}`).set({ uid: U, year: 2026, option: 'oil', plate: '01A123BC', status: 'active', oilChanges: 1, oilSteps: [{ count: 1, pct: 50 }, { count: 2, pct: 100 }] });

  const plain = await callReal('insuranceGetMyState', {}, U);
  const plainOut = await callReal('insuranceGetMyState', {}, OUT);

  await check('I1 insuranceGetMyState: natija (fikstura) - mavjud, tarif, zona, kampaniya, eng yangi a\'zolik', () => {
    assert.deepStrictEqual([plain.available, plain.tariffVersion, plain.tariffSchema, plain.derivedZone, plain.options.length], [true, 1, 2, 'other', 20]);
    assert.deepStrictEqual(plain.campaign, { year: 2026, bonusEnabled: true, bonusAmount: 100000, bonusValidityDays: 60, oilEnabled: true, oilSteps: [{ count: 1, pct: 50 }, { count: 2, pct: 100 }] });
    assert.deepStrictEqual(plain.enrollment, { year: 2026, option: 'oil', plate: '01A123BC', status: 'active', oilChanges: 1, oilGoal: 2, discountPct: 50, discountUsed: false });
    assert.deepStrictEqual(plain.carInsurance, { expiresOn: '2027-01-10', policyType: 'osago', source: 'self' });
    assert.deepStrictEqual([plainOut.available, plainOut.options.length, plainOut.campaign, plainOut.enrollment], [false, 0, null, null]);
  });

  await check('I2 parallel: darvozadan keyin 4 o\'qish BIR VAQTDA; users bir marta o\'qiladi; natija bir xil', async () => {
    moduleGate.resetCache();
    const ins = instrument(db, 40);
    const fast = attachInsurance(ci, ins.db);
    const t0 = Date.now();
    const out = await fast.insuranceGetMyState.run({}, ctxOf(U));
    const ms = Date.now() - t0;
    assert.deepStrictEqual(out, plain);
    assert.ok(ins.stats.max >= 4, `bir vaqtdagi o'qishlar: ${ins.stats.max}`);
    assert.strictEqual(ins.stats.reads.filter((r) => r === `users/${U}`).length, 1, ins.stats.reads.join(', '));
    // Ketma-ket bosqichlar: (config+user), module_defaults, geo_district_modules, 4 ta parallel → 4 × 40 ms (avval 8).
    console.log(`   reads=${ins.stats.reads.length} maxParallel=${ins.stats.max} ${ms} ms (40 ms/o'qish)`);
  });

  await check('I3 darvoza yopiq / bosqich o\'tmasa - qolgan o\'qishlar YO\'Q (avvalgidek), natija bir xil', async () => {
    moduleGate.resetCache();
    const ins = instrument(db, 1);
    const out = await attachInsurance(ci, ins.db).insuranceGetMyState.run({}, ctxOf(OUT));
    assert.deepStrictEqual(out, plainOut);
    assert.ok(!ins.stats.reads.some((r) => /insurance_tariffs|insurance_campaigns|query:insurance_enrollments|geo_districts\//.test(r)), ins.stats.reads.join(', '));
    await db.doc('config/module_defaults').set({ enforce: true, modules: { car_insurance: 'hidden' } });
    moduleGate.resetCache();
    const ins2 = instrument(db, 1);
    const closed = await attachInsurance(ci, ins2.db).insuranceGetMyState.run({}, ctxOf(U));
    assert.deepStrictEqual([closed.available, closed.options.length, closed.campaign, closed.enrollment], [false, 0, null, null]);
    assert.ok(!ins2.stats.reads.some((r) => /insurance_tariffs|insurance_campaigns|query:insurance_enrollments|geo_districts\//.test(r)), ins2.stats.reads.join(', '));
    await db.doc('config/module_defaults').set({ modules: {} });
    moduleGate.resetCache();
  });

  const oldCi = loadOld('car_insurance');
  await check('I4 (ixtiyoriy) eski kod bilan solishtirish - javoblar AYNAN bir xil', async () => {
    if (!oldCi) { console.log('   (W3_COMPARE_OLD yo\'q - o\'tkazildi)'); return; }
    const old = attachInsurance(oldCi, db);
    for (const who of [U, OUT]) {
      moduleGate.resetCache();
      const a = await old.insuranceGetMyState.run({ geoDistrictId: 'gurlan' }, ctxOf(who));
      moduleGate.resetCache();
      const b = await real.insuranceGetMyState.run({ geoDistrictId: 'gurlan' }, ctxOf(who));
      assert.deepStrictEqual(b, a);
    }
  });

  // ── getMyIncentiveOffers ──
  const inc = require('../incentives');
  const realInc = attachIncentives(inc, db);
  await db.doc(`users/${W}`).set({ role: 'user', gender: 'female', birthDate: '1.1.2000', districtId: 'gurlan', bonusBalance: 0, incentiveBalance: 70000 });
  const prog = (key, stage, over = {}) => ({
    key, title: { uz_Cyrl: key, uz_Latn: key, ru: key }, stage, internalPhones: [W], pilotDistrictIds: [],
    audience: { gender: 'any', ageMin: 0, ageMax: 120, requireCar: false, newUsersSince: Date.now() - 30 * DAY },
    amount: 100000, buckets: [], maxOrderSharePct: 30, validityDays: 90, budgetTotal: 1000000, budgetDaily: 0, counters: {}, ...over,
  });
  await db.doc('incentive_programs/p_a').set(prog('a', 'public'));
  await db.doc('incentive_programs/p_b').set(prog('b', 'internal'));
  await db.doc('incentive_programs/p_c').set(prog('c', 'pilot', { audience: { gender: 'any', ageMin: 0, ageMax: 120, requireCar: true, newUsersSince: Date.now() - 30 * DAY } }));
  await db.doc('incentive_programs/p_off').set(prog('off', 'off'));
  await db.doc(`incentive_grants/p_b_${W}`).set({ uid: W, programId: 'p_b', amount: 100000, remaining: 70000, status: 'active' });

  const plainInc = await realInc.getMyIncentiveOffers.run({}, ctxOf(W));
  await check('G1 getMyIncentiveOffers: natija (fikstura) - olingan, mos, mashina kerak; off yo\'q; tartib saqlanadi', () => {
    assert.deepStrictEqual(plainInc.offers.map((o) => [o.programId, o.claimed, o.eligible, o.needsCar, o.remaining, o.status]),
      [['p_a', false, true, undefined, undefined, undefined], ['p_b', true, undefined, undefined, 70000, 'active'], ['p_c', false, false, true, undefined, undefined]]);
    assert.strictEqual(plainInc.incentiveBalance, 70000);
  });

  await check('G2 N+1 yo\'q: grantlar BITTA getAll bilan, alohida grant get() yo\'q; natija bir xil', async () => {
    const ins = instrument(db, 40);
    const t0 = Date.now();
    const out = await attachIncentives(inc, ins.db).getMyIncentiveOffers.run({}, ctxOf(W));
    const ms = Date.now() - t0;
    assert.deepStrictEqual(out, plainInc);
    assert.strictEqual(ins.stats.getAll, 1);
    assert.strictEqual(ins.stats.reads.filter((r) => r.startsWith('incentive_grants/')).length, 0, ins.stats.reads.join(', '));
    console.log(`   reads=${ins.stats.reads.join(', ')} ${ms} ms (40 ms/o'qish)`);
  });

  await check('G3 muhr yozuvi (birinchi chaqiruv) parallel - yoziladi va natija bir xil; dastur yo\'q bo\'lsa getAll chaqirilmaydi', async () => {
    const NEWU = '998914100003';
    await db.doc(`users/${NEWU}`).set({ role: 'user', gender: 'male', birthDate: '2.2.1990' });
    const ins = instrument(db, 5);
    const out = await attachIncentives(inc, ins.db).getMyIncentiveOffers.run({}, ctxOf(NEWU));
    const prof = (await db.doc(`incentive_profiles/${NEWU}`).get()).data();
    assert.deepStrictEqual([prof.uid, !!prof.createdAt], [NEWU, true]);
    assert.deepStrictEqual(out.offers.map((o) => [o.programId, o.eligible]), [['p_a', true]], 'internal/pilot ro\'yxatida yo\'q');
    for (const id of ['p_a', 'p_b', 'p_c']) await db.doc(`incentive_programs/${id}`).update({ stage: 'off' });
    const ins2 = instrument(db, 1);
    const none = await attachIncentives(inc, ins2.db).getMyIncentiveOffers.run({}, ctxOf(W));
    assert.deepStrictEqual([none.offers, ins2.stats.getAll], [[], 0]);
    for (const [id, st] of [['p_a', 'public'], ['p_b', 'internal'], ['p_c', 'pilot']]) await db.doc(`incentive_programs/${id}`).update({ stage: st });
  });

  const oldInc = loadOld('incentives');
  await check('G4 (ixtiyoriy) eski kod bilan solishtirish - javoblar AYNAN bir xil', async () => {
    if (!oldInc) { console.log('   (W3_COMPARE_OLD yo\'q - o\'tkazildi)'); return; }
    const a = await attachIncentives(oldInc, db).getMyIncentiveOffers.run({}, ctxOf(W));
    const b = await realInc.getMyIncentiveOffers.run({}, ctxOf(W));
    assert.deepStrictEqual(b, a);
  });

  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
