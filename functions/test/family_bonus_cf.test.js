/**
 * «AVA оилавий бонус» — ҲАҚИҚИЙ index.js экспортлари `.run()` орқали, Firestore + Auth Emulator (эга 2026-12-24 D1–D7,
 * SPEC §14а).
 *
 *   firebase emulators:exec --only firestore,auth --project demo-family-bonus --config <scratch>/firebase.json
 *     "node <abs>/functions/test/family_bonus_cf.test.js"
 *
 * Қулф:
 *   A1–A3  админ: superadmin ўзгартиради (version, ўзгармас нусха, аудит before/after), admin фақат кўради (canEdit:false),
 *          оддий фойдаланувчи — рад; ўзгаришсиз → changed:false; baseVersion зиддияти; текширув коди; тўхтатиш; тарих
 *   R1–R9  рўйхат бонуси: янги+тасдиқ+17 ✔ (configVersion), тасдиқсиз → тасдиқ ўтишида ✔, women_100k олган ✘, эски ҳисоб ✘,
 *          16 ёш 364 кун ✘ / 58 ✔ / 59 ✘, бир қурилмада 2-шахс ✘, триггер 2× ва параллел → 1 грант, цикл йўқ,
 *          тўхтатиш → йўқ (ёқилгач ортга берилмайди)
 *   C1–C4  машина: рақам даъвоси (оилада биринчи), ҳисобот → 20 000 battery+oil+tire, иккинчи ҳисобот/оила аъзоси → йўқ,
 *          эски суғурта бонусли рақам ✘, даъвосиз ✘, claimCarProfileBonus ёпиқ
 *   S1–S6  сарф: SM — 2 грант × 100% → буюртма бўйича 50%, етказиш ҳақи эмас, энг кам буюртма, бекор → қайтади, муддати
 *          ўтган → куяди; AVA дўкони — машина + эски грант → 50%; preview ҳам шу қоида; конфиг off → эскидек
 *   D1     ҳисоб ўчирилганда фаол грантлар куяди (2× → 1 ledger)
 *   W1     ўтиш воситаси tools/switch_family_bonus_2026_12.js: dry-run, on → rollback → on (H1: ички синов қадами йўқ)
 *   H1     ёқилганда ҳамма учун (рўйхат/туман чекловисиз)
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:19570';
process.env.FIREBASE_AUTH_EMULATOR_HOST = process.env.FIREBASE_AUTH_EMULATOR_HOST || '127.0.0.1:19573';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-family-bonus';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const crypto = require('crypto');
const fns = require('../index.js');
const admin = require('firebase-admin');
const fb = require('../family_bonus');
const h = require('../holiday');
const TAX2 = require('../tools/data/supermarket_taxonomy_v2.json');
const SETTINGS = require('../tools/data/supermarket_settings_v1.json');

const db = admin.firestore();
const TS = admin.firestore.Timestamp;
const DAY = 86400000;
const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e && e.stack ? e.stack.split('\n').slice(0, 5).join(' | ') : e}`);
    if (process.env.FB_DEBUG) console.log(logs.slice(-12).join('\n'));
  }
};
let logs = [];
async function run(fn) {
  const orig = { log: console.log, warn: console.warn, error: console.error };
  const grab = (...a) => { logs.push(a.map((x) => (typeof x === 'string' ? x : JSON.stringify(x))).join(' ')); };
  console.log = grab; console.warn = grab; console.error = grab;
  try { return await fn(); } finally { Object.assign(console, orig); }
}
async function clearAll() {
  const base = `http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`;
  const r1 = await fetch(base, { method: 'DELETE' });
  if (!r1.ok) throw new Error(`emulator clear: HTTP ${r1.status}`);
  const r2 = await fetch(`http://${process.env.FIREBASE_AUTH_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/accounts`, { method: 'DELETE' });
  if (!r2.ok) throw new Error(`auth clear: HTTP ${r2.status}`);
}
async function expectCode(promise, code) {
  let err = null;
  try { await run(() => promise); } catch (e) { err = e; }
  assert.ok(err, `${code} kutilgan edi`);
  assert.strictEqual((err.details && err.details.code) || err.message, code);
}
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });
const call = (name, data, p) => run(() => fns[name].run(data, ctxOf(p)));
const get = async (p) => { const s = await db.doc(p).get(); return s.exists ? s.data() : undefined; };
const fp = (p) => crypto.createHash('sha256').update(`dev_${p}`).digest('hex');
const VERIFIED = (p) => ({ phoneVerified: true, phoneVerifiedPhone: p, phoneVerifiedMethod: 'telegram_contact' });
/** Тошкент бугунидан [years] йил олдинги сана (+[dayShift] кун). */
function birthYearsAgo(years, dayShift = 0) {
  const d = new Date(Date.now() + 5 * 3600000);
  const t = new Date(Date.UTC(d.getUTCFullYear() - years, d.getUTCMonth(), d.getUTCDate() + dayShift));
  return t.toISOString().slice(0, 10);
}
const SA = '998917000001'; // superadmin
const AD = '998917000002'; // admin
const SINCE = Date.now() - DAY;
const cfgOf = (over = {}) => {
  const c = fb.defaultConfig(Date.now());
  c.stage = 'public';
  c.registration.registeredSinceMs = SINCE;
  return { ...c, ...over };
};
async function setConfig(cfg, reason = 'тест созламаси') {
  const cur = (await get(`incentive_programs/${fb.CONFIG_ID}`)) || {};
  return call('adminSetFamilyBonusConfig', { config: cfg, reason, baseVersion: cur.version || 0 }, SA);
}
/** M2: конфиг ҳужжати охирги ёзилган вақти (грант/сарф уни ЁЗМАСЛИГИ керак — hotspot). */
const cfgWriteMs = async () => (await db.doc(`incentive_programs/${fb.CONFIG_ID}`).get()).updateTime.toMillis();
const adminCounters = async () => (await call('adminGetFamilyBonusConfig', {}, SA)).counters;
async function profileWrite(id, patch) {
  const ref = db.doc(`users/${id}`);
  const before = await ref.get();
  await ref.set(patch, { merge: true });
  const after = await ref.get();
  await run(() => fns.onUserProfileReady.run({ before, after }, { params: { uid: id } }));
}
/** Янги фойдаланувчи: auth (рўйхат вақти — ҳозир), қурилма, профил (name) → триггер. */
async function newUser(p, fields = {}, { device = p } = {}) {
  await admin.auth().createUser({ uid: `uid_${p}`, phoneNumber: `+${p}` });
  await db.doc(`device_aliases/${p}`).set({ phone: p, deviceFingerprintHash: fp(device) });
  await profileWrite(p, { role: 'user', name: `User ${p.slice(-2)}`, gender: 'female', districtId: 'gurlan', bonusBalance: 0, ...fields });
}
async function baseSeed() {
  await clearAll();
  logs = [];
  await db.doc(`users/${SA}`).set({ role: 'superadmin', name: 'Bosh admin' });
  await db.doc(`users/${AD}`).set({ role: 'admin', name: 'Admin' });
}

async function main() {
  // ══════════ Админ ══════════
  await check('A1 таҳрир фақат superadmin; admin кўради (canEdit:false); оддий — рад', async () => {
    await baseSeed();
    await db.doc('users/998917000099').set({ role: 'user', name: 'U' });
    await expectCode(fns.adminSetFamilyBonusConfig.run({ config: cfgOf(), reason: 'xxx' }, ctxOf(AD)), 'PERMISSION_DENIED');
    await expectCode(fns.adminSetFamilyBonusPaused.run({ paused: true, reason: 'xxx' }, ctxOf(AD)), 'PERMISSION_DENIED');
    await expectCode(fns.adminGetFamilyBonusConfig.run({}, ctxOf('998917000099')), 'PERMISSION_DENIED');
    const g0 = await call('adminGetFamilyBonusConfig', {}, AD);
    assert.deepStrictEqual([g0.exists, g0.canEdit, g0.version, g0.config.relative.restAmount], [false, false, 0, 5000]);
    assert.strictEqual((await call('adminGetFamilyBonusConfig', {}, SA)).canEdit, true);
  });
  await check('A2 superadmin: version 1, ўзгармас нусха, аудит before/after; ўзгаришсиз → changed:false; baseVersion зиддияти; текширув', async () => {
    const r = await setConfig(cfgOf(), 'ишга тушириш');
    assert.deepStrictEqual([r.changed, r.version], [true, 1]);
    const v1 = await get(`incentive_program_versions/${fb.CONFIG_ID}_v1`);
    assert.deepStrictEqual([v1.version, v1.kind, v1.config.relative.tiers, v1.reason], [1, 'config', [{ count: 5, amount: 10000 }], 'ишга тушириш']);
    const au = (await db.collection('admin_audit').where('kind', '==', 'family_bonus_config').get()).docs.map((d) => d.data());
    assert.deepStrictEqual([au.length, au[0].before, au[0].after.registration.amount, au[0].actor], [1, null, 50000, SA]);
    assert.strictEqual((await setConfig(cfgOf(), 'такрор')).changed, false);
    await expectCode(fns.adminSetFamilyBonusConfig.run({ config: cfgOf(), reason: 'xxx', baseVersion: 0 }, ctxOf(SA)), 'CONFIG_VERSION_CONFLICT');
    const bad = cfgOf(); bad.car.amount = 20000.5;
    await expectCode(fns.adminSetFamilyBonusConfig.run({ config: bad, reason: 'xxx' }, ctxOf(SA)), 'VALIDATION_car.amount');
    await expectCode(fns.adminSetFamilyBonusConfig.run({ config: cfgOf(), reason: 'x' }, ctxOf(SA)), 'VALIDATION_reason');
    const c2 = cfgOf(); c2.relative.restAmount = 6000;
    const r2 = await setConfig(c2, 'кейингилар 6000');
    assert.deepStrictEqual([r2.version, (await get(`incentive_program_versions/${fb.CONFIG_ID}_v2`)).changedKeys], [2, ['relative.restAmount']]);
    const cfgDoc = await get(`incentive_programs/${fb.CONFIG_ID}`);
    assert.deepStrictEqual([cfgDoc.kind, cfgDoc.version, cfgDoc.relative.restAmount, typeof cfgDoc.registration.registeredSince.toMillis], [fb.CONFIG_ID, 2, 6000, 'function']);
  });
  await check('A3 тўхтатиш/ёқиш: version+1, kind pause, аудит; тарих — янгиси биринчи', async () => {
    const r = await call('adminSetFamilyBonusPaused', { paused: true, reason: 'бюджет кўриб чиқилмоқда', baseVersion: 2 }, SA);
    assert.deepStrictEqual([r.changed, r.version], [true, 3]);
    assert.strictEqual((await call('adminSetFamilyBonusPaused', { paused: true, reason: 'яна' }, SA)).changed, false);
    const g = await call('adminGetFamilyBonusConfig', {}, AD);
    assert.deepStrictEqual([g.grantsPaused, g.version], [true, 3]);
    const l = await call('adminListFamilyBonusVersions', {}, AD);
    assert.deepStrictEqual(l.versions.map((v) => [v.version, v.kind]), [[3, 'pause'], [2, 'config'], [1, 'config']]);
    assert.ok(l.versions[0].by.startsWith('***'));
    await call('adminSetFamilyBonusPaused', { paused: false, reason: 'давом' }, SA);
  });

  // ══════════ Рўйхат бонуси ══════════
  const RA = '998917100001';
  await check('R1 янги + тасдиқ + 17 ёш (бугун) → 50 000, configVersion, ledger, counters, хабар', async () => {
    await baseSeed();
    await setConfig(cfgOf());
    const w0 = await cfgWriteMs();
    await newUser(RA, { ...VERIFIED(RA), birthDate: birthYearsAgo(17) });
    const g = await get(`incentive_grants/ava_reg_${RA}`);
    assert.deepStrictEqual([g.amount, g.remaining, g.bonusKind, g.programId, g.configVersion, g.buckets, g.status], [50000, 50000, 'registration', fb.CONFIG_ID, 1, { supermarket: 50000 }, 'active']);
    assert.ok(Math.abs(g.expiresAt.toMillis() - (Date.now() + 365 * DAY)) < 60000);
    assert.strictEqual((await get(`users/${RA}`)).incentiveBalance, 50000);
    assert.ok(await get(`incentive_ledger/grant_ava_reg_${RA}`));
    const c = await adminCounters();
    assert.deepStrictEqual([c.grantedAmount, c.registration.grantedAmount, c.registration.grantedCount], [50000, 50000, 1]);
    assert.strictEqual(await cfgWriteMs(), w0, 'M2: грант конфиг ҳужжатини ёзмайди (counter shard)');
    assert.ok((await db.collection('incentive_program_counters').where('programId', '==', fb.CONFIG_ID).get()).size >= 1);
  });
  await check('R2 триггер такрор (incentiveBalance ёзуви) ва параллел — 1 грант, цикл йўқ', async () => {
    logs = [];
    await profileWrite(RA, { incentiveBalance: 50000, lastSeen: Date.now() });
    assert.ok(!logs.some((l) => l.includes('grantRegistration')), 'ўтиш йўқ — грант чақирилмади');
    const RB = '998917100002';
    await admin.auth().createUser({ uid: `uid_${RB}`, phoneNumber: `+${RB}` });
    await db.doc(`device_aliases/${RB}`).set({ phone: RB, deviceFingerprintHash: fp(RB) });
    const ref = db.doc(`users/${RB}`);
    const before = await ref.get();
    await ref.set({ role: 'user', name: 'Par', ...VERIFIED(RB), birthDate: birthYearsAgo(30) });
    const after = await ref.get();
    await run(() => Promise.all([1, 2, 3].map(() => fns.onUserProfileReady.run({ before, after }, { params: { uid: RB } }))));
    assert.strictEqual((await db.collection('incentive_ledger').where('grantId', '==', `ava_reg_${RB}`).get()).size, 1);
    assert.strictEqual((await get(`users/${RB}`)).incentiveBalance, 50000);
  });
  await check('R3 тасдиқсиз → йўқ; Telegram тасдиғи ўтишида → 50 000', async () => {
    const RC = '998917100003';
    await newUser(RC, { birthDate: birthYearsAgo(25) });
    assert.strictEqual(await get(`incentive_grants/ava_reg_${RC}`), undefined);
    await profileWrite(RC, VERIFIED(RC));
    assert.strictEqual((await get(`incentive_grants/ava_reg_${RC}`)).amount, 50000);
  });
  await check('R4 women_100k олган → йўқ (умрда бир марта); эски ҳисоб (registeredSince кейин) → йўқ', async () => {
    const RD = '998917100004';
    await db.doc(`incentive_grants/women_100k_${RD}`).set({ uid: RD, programId: 'women_100k', amount: 100000, status: 'active' });
    await newUser(RD, { ...VERIFIED(RD), birthDate: birthYearsAgo(30) });
    assert.strictEqual(await get(`incentive_grants/ava_reg_${RD}`), undefined);
    assert.ok(logs.some((l) => l.includes('ALREADY_HAD_WELCOME')));
    const c = cfgOf(); c.registration.registeredSinceMs = Date.now() + 3600000;
    await setConfig(c, 'кейинги кундан');
    const RE = '998917100005';
    await newUser(RE, { ...VERIFIED(RE), birthDate: birthYearsAgo(30) });
    assert.strictEqual(await get(`incentive_grants/ava_reg_${RE}`), undefined);
    assert.ok(logs.some((l) => l.includes('NOT_NEW_USER')));
    await setConfig(cfgOf(), 'қайтариш');
  });
  await check('R5 ёш: 16 ёш 364 кун ✘ (17 га тўлса ҳам — Q4), 58 ✔, 59 (туғилган куни) ✘, сана йўқ ✘', async () => {
    const [Y16, Y58, Y59, YN] = ['998917100006', '998917100007', '998917100008', '998917100009'];
    await newUser(Y16, { ...VERIFIED(Y16), birthDate: birthYearsAgo(17, 1) });
    await newUser(Y58, { ...VERIFIED(Y58), birthDate: birthYearsAgo(59, 1) });
    await newUser(Y59, { ...VERIFIED(Y59), birthDate: birthYearsAgo(59) });
    await newUser(YN, { ...VERIFIED(YN) });
    assert.deepStrictEqual(await Promise.all([Y16, Y58, Y59, YN].map(async (p) => !!(await get(`incentive_grants/ava_reg_${p}`)))), [false, true, false, false]);
    await profileWrite(Y16, { birthDate: birthYearsAgo(18) }); // муҳрланган сана ўзгармайди
    assert.strictEqual(await get(`incentive_grants/ava_reg_${Y16}`), undefined);
    await profileWrite(YN, { birthDate: birthYearsAgo(40) }); // сана пайдо бўлди — ўтиш
    assert.strictEqual((await get(`incentive_grants/ava_reg_${YN}`)).amount, 50000);
  });
  await check('R6 бир қурилмада иккинчи шахс → DEVICE_TAKEN', async () => {
    const RF = '998917100010';
    await newUser(RF, { ...VERIFIED(RF), birthDate: birthYearsAgo(30) }, { device: RA });
    assert.strictEqual(await get(`incentive_grants/ava_reg_${RF}`), undefined);
    assert.ok(logs.some((l) => l.includes('DEVICE_TAKEN')));
  });
  await check('R7 тўхтатиш → GRANTS_PAUSED; ёқилгач ортга берилмайди (Q13)', async () => {
    await call('adminSetFamilyBonusPaused', { paused: true, reason: 'тўхтатиш' }, SA);
    const RG = '998917100011';
    await newUser(RG, { ...VERIFIED(RG), birthDate: birthYearsAgo(30) });
    assert.strictEqual(await get(`incentive_grants/ava_reg_${RG}`), undefined);
    await call('adminSetFamilyBonusPaused', { paused: false, reason: 'ёқиш' }, SA);
    await profileWrite(RG, { lastSeen: 1 });
    assert.strictEqual(await get(`incentive_grants/ava_reg_${RG}`), undefined);
  });
  await check('R8 конфиг off → рўйхат бонуси йўқ (PROGRAM_OFF)', async () => {
    await setConfig(cfgOf({ stage: 'off' }), 'ўчириш');
    const RH = '998917100012';
    await newUser(RH, { ...VERIFIED(RH), birthDate: birthYearsAgo(30) });
    assert.strictEqual(await get(`incentive_grants/ava_reg_${RH}`), undefined);
    await setConfig(cfgOf(), 'ёқиш');
  });

  // ══════════ Машина ══════════
  const CA = '998917200001'; const CB = '998917200002';
  await check('R9 M2/M9 рўйхат гранти хатоси (транзакция йиқилди) → retry ҳужжати; janitor қайта уринади → 50 000, битта', async () => {
    await baseSeed();
    await setConfig(cfgOf());
    const P = '998917100009';
    await db.doc(`incentive_ledger/grant_ava_reg_${P}`).set({ blocker: true });
    await newUser(P, { ...VERIFIED(P), birthDate: birthYearsAgo(30) });
    assert.strictEqual(await get(`incentive_grants/ava_reg_${P}`), undefined);
    const rd = await get(`family_bonus_retries/reg_${P}`);
    assert.deepStrictEqual([rd && rd.kind, rd && rd.state, rd && rd.attempts], ['registration', 'pending', 0]);
    await db.doc(`incentive_ledger/grant_ava_reg_${P}`).delete();
    await db.doc(`family_bonus_retries/reg_${P}`).update({ nextAtMs: 0 });
    await run(() => fns.treeClaimJanitor.run({}));
    assert.strictEqual((await get(`incentive_grants/ava_reg_${P}`)).amount, 50000);
    assert.strictEqual(await get(`family_bonus_retries/reg_${P}`), undefined);
    await run(() => fns.treeClaimJanitor.run({}));
    assert.strictEqual((await get(`users/${P}`)).incentiveBalance, 50000);
  });
  await check('C1 рақам даъвоси оилада биринчига; ҳисобот → 20 000 (battery+oil+tire), хабар; иккинчи ҳисобот → duplicate', async () => {
    await baseSeed();
    await setConfig(cfgOf());
    await db.doc('oil_change_services/ava_gurlan').set({ name: 'AVA Сервис', isAvaCenter: true, districtId: 'gurlan' });
    await newUser(CA, { ...VERIFIED(CA), birthDate: birthYearsAgo(40) });
    await newUser(CB, { ...VERIFIED(CB), birthDate: birthYearsAgo(38) });
    await profileWrite(CA, { carPlate: '90 a 123 bc' });
    const w0 = await cfgWriteMs();
    await profileWrite(CB, { carPlate: '90A123BC' });
    const cl = await get('car_bonus_plates/90A123BC');
    assert.deepStrictEqual([cl.personKey, cl.status], [CA, 'claimed']);
    assert.strictEqual(await get(`incentive_grants/ava_car_${CA}`), undefined, 'пул ҳали йўқ');
    const today = h.dateKeyOf(Date.now());
    const r = await call('insuranceSubmitServiceReport', { centerId: 'ava_gurlan', date: today, plates: ['90 A 123 BC'] }, SA);
    assert.strictEqual(r.results[0].carBonus, 'granted');
    const g = await get(`incentive_grants/ava_car_${CA}`); // M1: бир кишига умрда битта (грант id — шахс)
    assert.deepStrictEqual([g.uid, g.amount, g.buckets, g.bonusKind, g.configVersion, g.plateKey], [CA, 20000, { 'battery+oil+tire': 20000 }, 'car', 1, '90A123BC']);
    assert.strictEqual((await get('car_bonus_plates/90A123BC')).status, 'activated');
    assert.strictEqual((await get(`users/${CB}`)).incentiveBalance, 50000, 'оила аъзосига машина бонуси йўқ');
    const r2 = await call('insuranceSubmitServiceReport', { centerId: 'ava_gurlan', date: today, plates: ['90A123BC'] }, SA);
    assert.strictEqual(r2.results[0].carBonus, 'duplicate');
    assert.strictEqual((await db.collection('incentive_ledger').where('grantId', '==', `ava_car_${CA}`).get()).size, 1);
    const c = await adminCounters();
    assert.deepStrictEqual([c.car.claimedCount, c.car.grantedAmount, c.car.grantedCount], [1, 20000, 1]);
    assert.strictEqual(await cfgWriteMs(), w0, 'M2: даъво/грант конфигни ёзмайди');
  });
  await check('C2 даъвосиз рақам → no_claim; эски суғурта бонусли рақам → not_eligible', async () => {
    const today = h.dateKeyOf(Date.now());
    await profileWrite(CB, { carPlate: '01 B 777 CC' });
    await db.doc('insurance_enrollments/2026_01B777CC').set({ plateKey: '01B777CC', option: 'bonus', status: 'active', uid: CB });
    const r = await call('insuranceSubmitServiceReport', { centerId: 'ava_gurlan', date: today, plates: ['95X000XX', '01B777CC'] }, SA);
    assert.deepStrictEqual(r.results.map((x) => x.carBonus), ['no_claim', 'not_eligible']);
  });
  await check('C3 параллел икки ҳисобот → битта грант', async () => {
    await profileWrite(CB, { carPlate: '30 Z 555 ZZ' });
    const today = h.dateKeyOf(Date.now());
    await run(() => Promise.all([1, 2].map(() => fns.insuranceSubmitServiceReport.run({ centerId: 'ava_gurlan', date: today, plates: ['30Z555ZZ'] }, ctxOf(SA)))));
    assert.strictEqual((await db.collection('incentive_ledger').where('grantId', '==', `ava_car_${CB}`).get()).size, 1);
  });
  // M1 (эга 2026-12-25): бир кишига умрда БИТТА машина бонуси; фақат AVA сервис ходими ҳисоботида рақам тасдиқланганда.
  await check('C5 M1 машина бонусини олган одам бошқа рақам киритса — даъво йўқ (ALREADY_HAD_CAR_BONUS), рақам бошқага бўш; ҳисоботда — no_claim', async () => {
    await profileWrite(CA, { carPlate: '40 C 444 CC' });
    assert.strictEqual(await get('car_bonus_plates/40C444CC'), undefined);
    assert.ok(logs.some((l) => l.includes('ALREADY_HAD_CAR_BONUS')));
    const today = h.dateKeyOf(Date.now());
    const r = await call('insuranceSubmitServiceReport', { centerId: 'ava_gurlan', date: today, plates: ['40C444CC'] }, SA);
    assert.strictEqual(r.results[0].carBonus, 'no_claim');
    assert.strictEqual((await db.collection('incentive_grants').where('uid', '==', CA).where('bonusKind', '==', 'car').get()).size, 1);
    const CD = '998917200004';
    await newUser(CD, { ...VERIFIED(CD), birthDate: birthYearsAgo(33) });
    await profileWrite(CD, { carPlate: '40C444CC' });
    assert.strictEqual((await get('car_bonus_plates/40C444CC')).personKey, CD);
  });
  await check('C6 M1 рақам алмаштирилса олдинги (фаоллашмаган) даъво бўшайди — бошқа одам олади; иккаласи ҳам биттадан', async () => {
    const CE = '998917200005'; const CF = '998917200006';
    await newUser(CE, { ...VERIFIED(CE), birthDate: birthYearsAgo(30) });
    await newUser(CF, { ...VERIFIED(CF), birthDate: birthYearsAgo(31) });
    await profileWrite(CE, { carPlate: '10 K 101 KA' });
    await profileWrite(CE, { carPlate: '10 K 202 KA' });
    assert.deepStrictEqual([(await get('car_bonus_plates/10K101KA')).status, (await get('car_bonus_plates/10K202KA')).personKey],
      ['released', CE]);
    await profileWrite(CF, { carPlate: '10K101KA' });
    assert.deepStrictEqual([(await get('car_bonus_plates/10K101KA')).personKey, (await get('car_bonus_plates/10K101KA')).status], [CF, 'claimed']);
    const today = h.dateKeyOf(Date.now());
    const r = await call('insuranceSubmitServiceReport', { centerId: 'ava_gurlan', date: today, plates: ['10K101KA', '10K202KA'] }, SA);
    assert.deepStrictEqual(r.results.map((x) => x.carBonus), ['granted', 'granted']);
    assert.deepStrictEqual([(await get(`incentive_grants/ava_car_${CF}`)).plateKey, (await get(`incentive_grants/ava_car_${CE}`)).plateKey],
      ['10K101KA', '10K202KA']);
  });
  await check('C7 M1/L13 ҳисоб ўчганда фаоллашмаган даъво бўшайди (releaseCarPlateClaimsForPerson), фаоллашгани тегилмайди; 2× идемпотент', async () => {
    const CG = '998917200007';
    await newUser(CG, { ...VERIFIED(CG), birthDate: birthYearsAgo(30) });
    await profileWrite(CG, { carPlate: '77 G 777 GG' });
    const a = await fb.releaseCarPlateClaimsForPerson(db, admin, CG);
    const b = await fb.releaseCarPlateClaimsForPerson(db, admin, CG);
    assert.deepStrictEqual([a, b], [1, 0]);
    assert.strictEqual((await get('car_bonus_plates/77G777GG')).status, 'released');
    assert.strictEqual(await fb.releaseCarPlateClaimsForPerson(db, admin, CA), 0);
    assert.strictEqual((await get('car_bonus_plates/90A123BC')).status, 'activated');
  });
  await check('C4 claimCarProfileBonus — доимий ёпиқ (эски илова коди CAR_BONUS_PAUSED), созлама ёқса ҳам', async () => {
    await db.doc('settings/oil_change').set({ carProfileBonusEnabled: true });
    await expectCode(fns.claimCarProfileBonus.run({}, ctxOf(CA)), 'CAR_BONUS_PAUSED');
  });

  // ══════════ Сарф ══════════
  const SU = '998917300001';
  const seedGrant = async (id, uid, { amount, buckets, pct = 100, programId = fb.CONFIG_ID, expiresInDays = 90 }) => {
    await db.doc(`incentive_grants/${id}`).set({ uid, programId, programKey: programId, amount, remaining: amount, buckets,
      maxOrderSharePct: pct, status: 'active', expiresAt: TS.fromMillis(Date.now() + expiresInDays * DAY), createdAt: TS.now() });
    await db.doc(`users/${uid}`).set({ incentiveBalance: admin.firestore.FieldValue.increment(amount) }, { merge: true });
  };
  const ADDR = { districtId: 'gurlan', mahalla: 'Navoiy', street: 'Mustaqillik', house: '12', phone: '901234567' };
  let rq = 0;
  const placeSm = (items, extra = {}) => call('placeSupermarketOrder', { clientRequestId: `ord-${String(++rq).padStart(8, '0')}`, items, address: ADDR,
    slotId: 'morning', deliveryDate: h.addDays(h.dateKeyOf(Date.now()), 1), ...extra }, SU);
  // Тўлов экрани олдиндан ҳисоби (эга 2026-12-25 «тўлов экранини тузат»): буюртмадаги билан БИР йўл, ёзув йўқ.
  const previewSm = (goodsTotal, p = SU) => call('previewSupermarketIncentive', { goodsTotal }, p);
  let smOrder;
  await check('S1 SM: 2 грант × 100% → буюртма бўйича 50% (floor), етказиш ҳақи қопланмайди', async () => {
    await baseSeed();
    await setConfig(cfgOf());
    await db.doc(`users/${SU}`).set({ role: 'user', name: 'Ali', bonusBalance: 1000000, districtId: 'gurlan', appLang: 'uz_Latn' });
    await db.doc('settings/app').set({ platformDeliveryFeePercent: 11, platformDeliveryFeeVersion: 2 });
    await call('adminSetSupermarketTaxonomy', { taxonomy: TAX2, expectedVersion: 0 }, SA);
    await call('adminSetSupermarketSettings', { settings: { ...SETTINGS, testerIds: [SU] }, expectedVersion: 0 }, SA);
    const v = (id) => ({ id, names: { uz_Cyrl: 'Нав', uz_Latn: 'Nav', ru: 'Сорт' } });
    const up = (productId, offer) => call('adminUpsertSupermarketOffer', { productId, offer }, SA);
    await up('beef_lean_1', { imageUrl: 'https://img.test/o.jpg', smGroupId: 'beef', smVariety: v('lean'), stock: 50, smStatus: 'active', price: 80000 });
    await up('soda_cola_1', { imageUrl: 'https://img.test/o.jpg', smGroupId: 'soda', smVariety: v('cola'), stock: 100, smStatus: 'active', price: 12000 });
    await seedGrant(`ava_reg_${SU}`, SU, { amount: 50000, buckets: { supermarket: 50000 } });
    await db.doc('incentive_programs/relative_link').set({ kind: 'relative_link', key: 'relative_link', stage: 'public', counters: { spentAmount: 0 } });
    await seedGrant(`relative_link_${SU}_x`, SU, { amount: 50000, buckets: { supermarket: 50000 }, programId: 'relative_link' });
    const w0 = await cfgWriteMs();
    // Тўлов экрани кўрсатадиган сумма = буюртмада ечиладиган сумма (аввал экран min(бонус, товар) = 100 000 кўрсатарди).
    const pv = await previewSm(116000);
    assert.deepStrictEqual(pv, { ok: true, incentiveTotal: 58000 });
    assert.strictEqual((await get(`users/${SU}`)).incentiveBalance, 100000, 'олдиндан ҳисоб ҳеч нарса ечмайди');
    const r = await placeSm([{ productId: 'beef_lean_1', qty: 1 }, { productId: 'soda_cola_1', qty: 3 }], { useIncentive: true });
    assert.strictEqual(r.incentiveApplied, pv.incentiveTotal, 'кўрсатилган = ечилган');
    smOrder = r.orderId;
    // товар 116 000 → 50% = 58 000 (аввал: 2 грант × 100% → 100 000); етказиш ва тортиш ушлаб туриши — ҳамёндан
    assert.strictEqual(r.incentiveApplied, 58000);
    assert.strictEqual(r.walletDebit, r.grossTotal - 58000);
    const o = await get(`orders/${r.orderId}`);
    assert.strictEqual(o.incentiveGrants.reduce((s, x) => s + x.amount, 0), 58000);
    assert.strictEqual((await get(`users/${SU}`)).incentiveBalance, 42000);
    const fam = o.incentiveGrants.filter((x) => x.programId === fb.CONFIG_ID).reduce((s2, x) => s2 + x.amount, 0);
    assert.strictEqual((await adminCounters()).spentAmount, fam, 'M2: сарф shard ҳужжатларида');
    assert.strictEqual(await cfgWriteMs(), w0, 'M2: буюртма конфигни ёзмайди');
  });
  await check('S2 бекор → грантлар қайтади; иккинчи марта — қўшилмайди; муддати ўтган грант — куяди (refund_forfeit)', async () => {
    const o = await get(`orders/${smOrder}`);
    const expiredGrant = o.incentiveGrants[o.incentiveGrants.length - 1].grantId;
    await db.doc(`incentive_grants/${expiredGrant}`).update({ expiresAt: TS.fromMillis(Date.now() - 1000) });
    const ref = db.doc(`orders/${smOrder}`);
    const before = await ref.get();
    const w0 = await cfgWriteMs();
    await ref.update({ status: 'cancelled' });
    const after = await ref.get();
    await run(() => fns.onSupermarketOrderCancelStock.run({ before, after }, { params: { orderId: smOrder } }));
    const lost = o.incentiveGrants.find((x) => x.grantId === expiredGrant).amount;
    assert.strictEqual((await get(`users/${SU}`)).incentiveBalance, 42000 + (58000 - lost));
    assert.strictEqual((await get(`incentive_ledger/refund_${smOrder}_${expiredGrant}`)).type, 'refund_forfeit');
    await ref.update({ smStockRestored: false });
    const after2 = await ref.get();
    await run(() => fns.onSupermarketOrderCancelStock.run({ before, after: after2 }, { params: { orderId: smOrder } }));
    assert.strictEqual((await get(`users/${SU}`)).incentiveBalance, 42000 + (58000 - lost));
    assert.strictEqual(await cfgWriteMs(), w0, 'M2: бекор конфигни ёзмайди');
    const c = await adminCounters();
    const famLost = o.incentiveGrants.filter((x) => x.programId === fb.CONFIG_ID && x.grantId === expiredGrant).reduce((s2, x) => s2 + x.amount, 0);
    assert.deepStrictEqual([c.spentAmount, c.expiredAmount], [famLost, famLost]);
  });
  await check('S3 энг кам буюртма (конфигдан, сарф пайтида — Q6): товар < min → оилавий грант ишлатилмайди, эскиси ишлайди', async () => {
    const c = cfgOf(); c.spend.minOrderAmount = 500000;
    await setConfig(c, 'энг кам 500 000');
    await db.doc(`incentive_grants/relative_link_${SU}_x`).update({ status: 'spent', remaining: 0 });
    assert.strictEqual((await previewSm(24000)).incentiveTotal, 0, 'энг кам буюртмадан паст — экран ҳам 0 кўрсатади');
    const r = await placeSm([{ productId: 'soda_cola_1', qty: 2 }], { useIncentive: true });
    assert.strictEqual(r.incentiveApplied, undefined);
    await setConfig(cfgOf(), 'энг кам 0');
    assert.strictEqual((await previewSm(24000)).incentiveTotal, 12000);
    const r2 = await placeSm([{ productId: 'soda_cola_1', qty: 2 }], { useIncentive: true });
    assert.strictEqual(r2.incentiveApplied, 12000); // 24 000 × 50%
  });
  await check('S4 конфиг off → эскидек (ҳар грант ўз улуши)', async () => {
    await setConfig(cfgOf({ stage: 'off' }), 'ўчириш');
    assert.strictEqual((await previewSm(12000)).incentiveTotal, 12000, 'дастур ўчиқ — экран ҳам эски қоида билан');
    const r = await placeSm([{ productId: 'soda_cola_1', qty: 1 }], { useIncentive: true });
    assert.strictEqual(r.incentiveApplied, 12000); // грант maxOrderSharePct 100
    await setConfig(cfgOf(), 'ёқиш');
  });
  await check('S4b тўлов экрани олдиндан ҳисоби: нотўғри кириш рад; ҳисоб/бонус йўқ — 0; эски 9 хонали ҳисоб ҳужжати — грантлари топилади', async () => {
    for (const bad of [undefined, null, -1, 1.5, '116000', NaN, Number.MAX_SAFE_INTEGER + 1]) {
      await expectCode(fns.previewSupermarketIncentive.run({ goodsTotal: bad }, ctxOf(SU)), 'INVALID_REQUEST');
    }
    await expectCode(fns.previewSupermarketIncentive.run(null, ctxOf(SU)), 'INVALID_REQUEST');
    await expectCode(fns.previewSupermarketIncentive.run({ goodsTotal: 1000 }, {}), 'UNAUTHENTICATED');
    assert.deepStrictEqual(await previewSm(0), { ok: true, incentiveTotal: 0 });
    assert.deepStrictEqual(await previewSm(50000, '998917399001'), { ok: true, incentiveTotal: 0 }, 'ҳисоб ҳужжати йўқ');
    await db.doc('users/998917399002').set({ role: 'user', districtId: 'gurlan' });
    assert.deepStrictEqual(await previewSm(50000, '998917399002'), { ok: true, incentiveTotal: 0 }, 'бонуси йўқ');
    // Эски 9 хонали ҳужжат: грант `uid` — ҳужжат id'си (буюртма ҳам шу ҳужжат бўйича ўқийди).
    await db.doc('users/917399003').set({ role: 'user', districtId: 'gurlan' });
    await seedGrant('ava_reg_917399003', '917399003', { amount: 50000, buckets: { supermarket: 50000 } });
    assert.deepStrictEqual(await previewSm(60000, '998917399003'), { ok: true, incentiveTotal: 30000 }, '60 000 × 50%');
    // Бошқа туркумли грант (супермаркет учун эмас) ҳисобга кирмайди — буюртмадагидек.
    await db.doc('users/998917399004').set({ role: 'user', districtId: 'gurlan' });
    await seedGrant('car_998917399004', '998917399004', { amount: 20000, buckets: { fuel: 20000 } });
    assert.deepStrictEqual(await previewSm(60000, '998917399004'), { ok: true, incentiveTotal: 0 }, 'супермаркет туркуми йўқ');
  });
  await check('S5 AVA дўкони: машина гранти + эски грант (100%) → буюртма бўйича 50%; етказиш тўлиқ; preview — шу сумма', async () => {
    const P = '998917300002';
    await db.doc(`users/${P}`).set({ role: 'user', phone: P, bonusBalance: 0, districtId: 'gurlan' });
    await db.doc('settings/app').set({ platformDeliveryFeePercent: 10 });
    const now = TS.now();
    await db.doc('platform_products/tire1').set({ name: 'Shina', price: 100000, unit: 'dona', active: true, createdAt: now, incentiveCategory: 'tire' });
    await db.doc('platform_products/oil1').set({ name: 'Moy', price: 50000, unit: 'dona', active: true, createdAt: now, incentiveCategory: 'oil' });
    await db.doc('incentive_programs/car').set({ key: 'car', stage: 'public', counters: { spentAmount: 0 } });
    await seedGrant('ava_car_90A999AA', P, { amount: 20000, buckets: { 'battery+oil+tire': 20000 } });
    await seedGrant(`car_${P}`, P, { amount: 200000, buckets: { tire: 100000, oil: 100000 }, programId: 'car' });
    const items = [{ productId: 'tire1', qty: 1 }, { productId: 'oil1', qty: 1 }];
    const pv = await call('previewIncentiveForOrder', { items, pricingVersion: 2 }, P);
    assert.strictEqual(pv.incentiveTotal, 75000);
    const r = await call('placeOrderPostPaid', { userPhone: P, idempotencyKey: 'fb-order-0001', orderBase: { type: 'platform', userName: 'T', address: 'G', phone: P,
      pricingVersion: 2, items, useIncentive: true } }, P);
    // товар 150 000 → 50% = 75 000; етказиш 15 000 — тўлиқ
    assert.deepStrictEqual([r.incentiveApplied, r.total], [75000, 150000 + 15000 - 75000]);
  });
  await check('S6 муддати ўтган фаол грант — incentiveExpirySweep куйдиради', async () => {
    await seedGrant(`ava_reg_${'998917300003'}`, '998917300003', { amount: 50000, buckets: { supermarket: 50000 }, expiresInDays: -1 });
    await run(() => fns.incentiveExpirySweep.run({}, {}));
    const g = await get('incentive_grants/ava_reg_998917300003');
    assert.deepStrictEqual([g.status, g.remaining], ['expired', 0]);
    assert.strictEqual((await get('users/998917300003')).incentiveBalance, 0);
  });

  // ══════════ Ҳисоб ўчирилганда ══════════
  await check('D1 ҳисоб ўчса фаол грантлар куяди; 2× → 1 ledger, баланс 0, counters.forfeitedAmount', async () => {
    const X = '998917400001';
    await db.doc(`users/${X}`).set({ role: 'user', name: 'X' });
    await seedGrant(`ava_reg_${X}`, X, { amount: 50000, buckets: { supermarket: 50000 } });
    await seedGrant(`relative_link_${X}_y`, X, { amount: 10000, buckets: { supermarket: 10000 } });
    const f0 = (await adminCounters()).forfeitedAmount;
    const w0 = await cfgWriteMs();
    const a = await fb.forfeitActiveIncentiveGrants(db, admin, [X, X.slice(3)], 'del_1');
    const b = await fb.forfeitActiveIncentiveGrants(db, admin, [X, X.slice(3)], 'del_1');
    assert.deepStrictEqual([a.grants, a.amount, b.grants, b.amount], [2, 60000, 0, 0]);
    assert.strictEqual((await get(`users/${X}`)).incentiveBalance, 0);
    assert.strictEqual((await get(`incentive_grants/ava_reg_${X}`)).status, 'forfeited');
    assert.strictEqual((await db.collection('incentive_ledger').where('uid', '==', X).where('type', '==', 'forfeit_account').get()).size, 2);
    assert.strictEqual((await adminCounters()).forfeitedAmount, f0 + 60000);
    assert.strictEqual(await cfgWriteMs(), w0, 'M2: куйиш конфигни ёзмайди');
  });

  // ══════════ Ўтиш воситаси (C) ══════════
  await check('W1 switch_family_bonus_2026_12 (H1 эга 2026-12-25): dry-run ёзмайди; ички синов қадами ЙЎҚ — on (конфиг public + women off + суғурта бонуси off, БИТТА транзакция) → rollback → on қайта', async () => {
    const { runSwitch } = require('../tools/switch_family_bonus_2026_12');
    await baseSeed();
    await db.doc('incentive_programs/women_100k').set({ key: 'women_100k', stage: 'public', amount: 100000 });
    await db.doc('insurance_campaigns/2026').set({ stage: 'public', bonusEnabled: true, bonusAmount: 100000, oilEnabled: true, version: 3 });
    const A = { actor: 'tool:test', year: '2026' };
    await assert.rejects(runSwitch(db, admin, { ...A, step: 'internal', owner: SA }), /STEP/);
    await assert.rejects(runSwitch(db, admin, { ...A, step: 'public' }), /STEP/);
    await assert.rejects(runSwitch(db, admin, { actor: 'tool:test', step: 'on' }), /--year/);
    const d = await runSwitch(db, admin, { ...A, step: 'on' });
    assert.deepStrictEqual([d.applied, d.plan.map((x) => x.path)], [false,
      [`incentive_programs/${fb.CONFIG_ID}`, 'incentive_programs/women_100k', 'insurance_campaigns/2026']]);
    assert.deepStrictEqual([await get(`incentive_programs/${fb.CONFIG_ID}`), (await get('incentive_programs/women_100k')).stage], [undefined, 'public'], 'dry-run');
    await runSwitch(db, admin, { ...A, step: 'on', apply: true });
    let c = await get(`incentive_programs/${fb.CONFIG_ID}`);
    const camp = await get('insurance_campaigns/2026');
    assert.deepStrictEqual([c.stage, c.version, c.registration.amount, 'internalPhones' in c, (await get('incentive_programs/women_100k')).stage,
      camp.bonusEnabled, camp.oilEnabled, camp.version], ['public', 1, 50000, false, 'off', false, true, 4]);
    assert.strictEqual((await get(`incentive_program_versions/${fb.CONFIG_ID}_v1`)).config.stage, 'public');
    await assert.rejects(runSwitch(db, admin, { ...A, step: 'on', apply: true }), /аллақачон ёқилган/);
    await runSwitch(db, admin, { ...A, step: 'rollback', apply: true });
    c = await get(`incentive_programs/${fb.CONFIG_ID}`);
    assert.deepStrictEqual([c.stage, c.version, (await get('incentive_programs/women_100k')).stage, (await get('insurance_campaigns/2026')).bonusEnabled],
      ['off', 2, 'public', true]);
    await runSwitch(db, admin, { ...A, step: 'on', apply: true });
    c = await get(`incentive_programs/${fb.CONFIG_ID}`);
    assert.deepStrictEqual([c.stage, c.version, (await get('incentive_programs/women_100k')).stage], ['public', 3, 'off']);
    assert.strictEqual((await db.collection('admin_audit').where('kind', '==', 'family_bonus_switch').get()).size, 3);
  });
  await check('H1 ёқилган кундан ҲАММА (рўйхатда йўқ, бошқа туман) рўйхат бонусини олади; admin конфигида internalPhones — рад', async () => {
    await baseSeed();
    const { runSwitch } = require('../tools/switch_family_bonus_2026_12');
    await runSwitch(db, admin, { actor: 'tool:test', year: '2026', step: 'on', apply: true, nowMs: SINCE });
    const P = '998917000301';
    await newUser(P, { birthDate: birthYearsAgo(30), districtId: 'xiva_tumani', ...VERIFIED(P) });
    const g = await get(`incentive_grants/${fb.REG_PREFIX}_${P}`);
    assert.ok(g, 'рўйхат гранти бўлиши керак');
    assert.strictEqual(g.amount, 50000);
    const bad = { ...cfgOf(), internalPhones: [SA] };
    await expectCode(fns.adminSetFamilyBonusConfig.run({ config: bad, reason: 'xxx' }, ctxOf(SA)), 'VALIDATION_internalPhones');
  });

  const ok = results.filter(Boolean).length;
  console.log(`\n${ok}/${results.length} passed`);
  process.exit(ok === results.length ? 0 : 1);
}
main().catch((e) => { console.error(e); process.exit(1); });
