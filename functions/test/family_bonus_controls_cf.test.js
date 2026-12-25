/**
 * «AVA оилавий бонус» — админ бошқаруви (эга 2026-12-25): ҲАҚИҚИЙ index.js экспортлари `.run()` орқали, Firestore + Auth
 * Emulator устида.
 *
 *   firebase emulators:exec --only firestore,auth --project demo-bonus-controls --config <scratch>/firebase.json
 *     "node <abs>/functions/test/family_bonus_controls_cf.test.js"
 *
 * Қулф:
 *   A*  конфиг: ёш фарқи (relative.ageGap) ва car.onePerPerson — сақлаш, тарих, аудит, эски бандли, эски ҳужжат
 *   G*  ёш фарқи грант йўлида: талабдан кам → иккаласига йўқ + AGE_GAP_REJECTED белгиси; чегара (фарқ = талаб) → берилади;
 *       талаб кейин оширилса берилган грант қайта баҳоланмайди
 *   F*  «шубҳали» белгилар (ФАҚАТ маълумот — грантни тўхтатмайди/ўзгартирмайди) ва ҳисобот `flags` (саҳифалаш)
 *   T*  ҳисобот: энг кўп олганлар (top 50), кунлик ўсиш (30 Тошкент куни)
 *   R*  вилоят бюджети: оилавий бонус гранти вилоят ҳужжатини оширади (`_none` ҳам); автоматик тўхтатиш ЙЎҚ
 *   C*  машина: car.onePerPerson ёқиқ (M1) / ўчиқ / қайта ёқилганда
 *   S*  сарфни тўхтатиш: роллар, сабаб, аудит, тарих; тўхтаганда оилавий грант буюртмага қўлланмайди (SM, AVA дўкони,
 *       олдиндан ҳисоб = ечилган); қайтариш ишлайди; «тўхтатилган кунлар қайтарилсин» (амалдаги муддат, sweep, давом)
 *   N*  оила тармоғи чегаралари: adminGetFamilyNetworkSettings + мавжуд adminSetFamilyNetworkSettings (бошқа майдонлар сақланади)
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:19600';
process.env.FIREBASE_AUTH_EMULATOR_HOST = process.env.FIREBASE_AUTH_EMULATOR_HOST || '127.0.0.1:19603';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-bonus-controls';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const crypto = require('crypto');
const fns = require('../index.js');
const admin = require('firebase-admin');
const functions = require('firebase-functions');
const fb = require('../family_bonus');
const inc = require('../incentives');
const h = require('../holiday');
const pv = require('../phone_verification');
const TAX2 = require('../tools/data/supermarket_taxonomy_v2.json');
const SETTINGS = require('../tools/data/supermarket_settings_v1.json');

const db = admin.firestore();
const TS = admin.firestore.Timestamp;
const FV = admin.firestore.FieldValue;
const DAY = 86400000;
const HOUR = 3600000;
const FAM = fb.CONFIG_ID;
const results = [];
let logs = [];
const check = async (name, fn) => {
  if (process.env.BC_ONLY && !new RegExp(process.env.BC_ONLY).test(name)) return; // бўлим бўйича ишга тушириш (масалан BC_ONLY=^S)
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e && e.stack ? e.stack.split('\n').slice(0, 5).join(' | ') : e}`);
    if (process.env.FB_DEBUG) console.log(logs.slice(-12).join('\n'));
  }
};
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
  return err;
}
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });
const call = (name, data, p) => run(() => fns[name].run(data, ctxOf(p)));
const get = async (p) => { const s = await db.doc(p).get(); return s.exists ? s.data() : undefined; };
const fp = (p) => crypto.createHash('sha256').update(`dev_${p}`).digest('hex');
const VERIFIED = (p) => ({ phoneVerified: true, phoneVerifiedPhone: p, phoneVerifiedMethod: 'telegram_contact' });
function birthYearsAgo(years, dayShift = 0) {
  const d = new Date(Date.now() + 5 * 3600000);
  const t = new Date(Date.UTC(d.getUTCFullYear() - years, d.getUTCMonth(), d.getUTCDate() + dayShift));
  return t.toISOString().slice(0, 10);
}
const SA = '998917000001'; // superadmin
const AD = '998917000002'; // admin
const DP = '998917000003'; // dispatcher
const UU = '998917000004'; // оддий фойдаланувчи
const SINCE = Date.now() - DAY;
const cfgOf = (mut) => {
  const c = fb.defaultConfig(Date.now());
  c.stage = 'public';
  c.registration.registeredSinceMs = SINCE;
  if (mut) mut(c);
  return c;
};
const cfgPath = `incentive_programs/${FAM}`;
async function setConfig(cfg, reason = 'тест созламаси') {
  const cur = (await get(cfgPath)) || {};
  return call('adminSetFamilyBonusConfig', { config: cfg, reason, baseVersion: cur.version || 0 }, SA);
}
const cfgWriteMs = async () => (await db.doc(cfgPath).get()).updateTime.toMillis();
async function profileWrite(id, patch) {
  const ref = db.doc(`users/${id}`);
  const before = await ref.get();
  await ref.set(patch, { merge: true });
  const after = await ref.get();
  await run(() => fns.onUserProfileReady.run({ before, after }, { params: { uid: id } }));
}
/** Янги фойдаланувчи: auth (рўйхат вақти — ҳозир), қурилма, профил → триггер (рўйхат бонуси шартлари ўтса берилади). */
async function newUser(p, fields = {}, { device = p } = {}) {
  await admin.auth().createUser({ uid: `uid_${p}`, phoneNumber: `+${p}` });
  await db.doc(`device_aliases/${p}`).set({ phone: p, deviceFingerprintHash: fp(device) });
  await profileWrite(p, { role: 'user', name: `User ${p.slice(-2)}`, gender: 'female', districtId: 'gurlan', bonusBalance: 0,
    ...VERIFIED(p), birthDate: birthYearsAgo(30), ...fields });
}
/** Триггерсиз фойдаланувчи (рўйхат бонусисиз): тасдиқланган, қурилмаси бор. */
async function plainUser(p, fields = {}) {
  await db.doc(`users/${p}`).set({ role: 'user', name: `Plain ${p.slice(-2)}`, districtId: 'gurlan', ...VERIFIED(p), birthDate: birthYearsAgo(30), ...fields });
  await db.doc(`device_aliases/${p}`).set({ phone: p, deviceFingerprintHash: fp(p) });
}
async function baseSeed() {
  await clearAll();
  logs = [];
  await db.doc(`users/${SA}`).set({ role: 'superadmin', name: 'Bosh admin' });
  await db.doc(`users/${AD}`).set({ role: 'admin', name: 'Admin' });
  await db.doc(`users/${DP}`).set({ role: 'dispatcher', name: 'Dispetcher' });
  await db.doc(`users/${UU}`).set({ role: 'user', name: 'Oddiy' });
}
const pairOf = (a, b) => [a, b].sort().join('_');
// Ички API (грант функциялари) — ҳақиқий db устида; соат бошқарилади (FRESH_PAIR чегараси, Тошкент куни алмашиши).
let clock = null;
const api = fb.attachFamilyBonus({}, {
  functions, db, admin, requireCallerRole: async () => { throw new Error('n/a'); }, notifyUserInApp: async () => {},
  isPhoneVerified: pv.isPhoneVerified, nowMs: () => (clock == null ? Date.now() : clock),
});
const relPair = (a, relA, b, relB) => run(() => api.grantRelativePair({ sides: [{ key: a, rel: relA }, { key: b, rel: relB }], pairKey: pairOf(a, b) }));
const relGrant = (k, a, b) => get(`incentive_grants/relative_link_${k}_${pairOf(a, b)}`);
const flagOf = (id) => get(`${fb.FLAGS}/${id}`);
const famGrantsOf = async (uid) => (await db.collection('incentive_grants').where('uid', '==', uid).get()).docs
  .filter((d) => d.data().programId === FAM).map((d) => ({ id: d.id, ...d.data() }));
const today = () => h.dateKeyOf(Date.now());
const report = (data, p = AD) => call('adminGetFamilyBonusReport', data, p);

async function main() {
  // ══════════ A: конфиг ══════════
  await check('A1 сукут: ageGap 15/30, onePerPerson true, сарф тўхтамаган; superadmin ўзгартиради → версия, changedKeys, аудит before/after', async () => {
    await baseSeed();
    await setConfig(cfgOf());
    const g = await call('adminGetFamilyBonusConfig', {}, AD);
    assert.deepStrictEqual([g.config.relative.ageGap, g.config.car.onePerPerson, g.defaults.relative.ageGap, g.defaults.car.onePerPerson],
      [{ parentYears: 15, grandparentYears: 30 }, true, { parentYears: 15, grandparentYears: 30 }, true]);
    assert.deepStrictEqual([g.spendPaused, g.spendPausedAtMs, g.spendPauses], [false, null, []]);
    const r = await setConfig(cfgOf((c) => { c.relative.ageGap = { parentYears: 18, grandparentYears: 40 }; c.car.onePerPerson = false; }), 'ёш фарқи 18/40');
    assert.deepStrictEqual([r.changed, r.version], [true, 2]);
    const v2 = await get(`incentive_program_versions/${FAM}_v2`);
    assert.deepStrictEqual([v2.kind, v2.changedKeys, v2.config.relative.ageGap, v2.config.car.onePerPerson, v2.reason, v2.spendPaused],
      ['config', ['car.onePerPerson', 'relative.ageGap.grandparentYears', 'relative.ageGap.parentYears'], { parentYears: 18, grandparentYears: 40 }, false, 'ёш фарқи 18/40', false]);
    const au = (await db.collection('admin_audit').where('kind', '==', 'family_bonus_config').get()).docs.map((d) => d.data()).find((x) => x.version === 2);
    assert.deepStrictEqual([au.before.relative.ageGap, au.after.relative.ageGap, au.before.car.onePerPerson, au.after.car.onePerPerson, au.actor],
      [{ parentYears: 15, grandparentYears: 30 }, { parentYears: 18, grandparentYears: 40 }, true, false, SA]);
    const d = await get(cfgPath);
    assert.deepStrictEqual([d.relative.ageGap, d.car.onePerPerson], [{ parentYears: 18, grandparentYears: 40 }, false]);
  });
  await check('A2 эски админ бандли (ageGap/onePerPerson юбормайди): жорий қиймат қолади — ўзгаришсиз → changed:false; бошқа майдон ўзгарса — фақат ўша', async () => {
    const old = cfgOf((c) => { delete c.relative.ageGap; delete c.car.onePerPerson; });
    assert.deepStrictEqual((await setConfig(old, 'эски бандли')).changed, false);
    const old2 = cfgOf((c) => { delete c.relative.ageGap; delete c.car.onePerPerson; c.relative.restAmount = 6000; });
    const r = await setConfig(old2, 'кейингилар 6000');
    assert.deepStrictEqual([r.changed, r.version, (await get(`incentive_program_versions/${FAM}_v3`)).changedKeys], [true, 3, ['relative.restAmount']]);
    const d = await get(cfgPath);
    assert.deepStrictEqual([d.relative.ageGap, d.car.onePerPerson, d.relative.restAmount], [{ parentYears: 18, grandparentYears: 40 }, false, 6000]);
  });
  await check('A3 текширув ва роллар: 0 / 101 / 15.5 / bool эмас → аниқ код (3 тилда); admin, dispatcher, оддий — рад', async () => {
    const bad = (mut) => fns.adminSetFamilyBonusConfig.run({ config: cfgOf(mut), reason: 'xxx' }, ctxOf(SA));
    await expectCode(bad((c) => { c.relative.ageGap = { parentYears: 0, grandparentYears: 30 }; }), 'VALIDATION_relative.ageGap.parentYears');
    await expectCode(bad((c) => { c.relative.ageGap = { parentYears: 15, grandparentYears: 101 }; }), 'VALIDATION_relative.ageGap.grandparentYears');
    const e = await expectCode(bad((c) => { c.relative.ageGap = { parentYears: 15.5, grandparentYears: 30 }; }), 'VALIDATION_relative.ageGap.parentYears');
    assert.ok(e.details.messages.uz_Cyrl && e.details.messages.uz_Latn && e.details.messages.ru);
    await expectCode(bad((c) => { c.relative.ageGap = [15, 30]; }), 'VALIDATION_relative.ageGap');
    await expectCode(bad((c) => { c.car.onePerPerson = 'yes'; }), 'VALIDATION_car.onePerPerson');
    for (const p of [AD, DP, UU]) await expectCode(fns.adminSetFamilyBonusConfig.run({ config: cfgOf(), reason: 'xxx' }, ctxOf(p)), 'PERMISSION_DENIED');
    assert.strictEqual((await get(cfgPath)).version, 3, 'рад этилган уринишлар ҳеч нарса ёзмади');
  });
  await check('A4 эски ҳужжат/версия (янги майдонлар йўқ): ўқишда сукут 15/30 ва true; тарих рўйхати ишлайди', async () => {
    await db.doc(cfgPath).update({ 'relative.ageGap': FV.delete(), 'car.onePerPerson': FV.delete() });
    await db.doc(`incentive_program_versions/${FAM}_v1`).update({ 'config.relative.ageGap': FV.delete(), 'config.car.onePerPerson': FV.delete(), spendPaused: FV.delete() });
    const g = await call('adminGetFamilyBonusConfig', {}, SA);
    assert.deepStrictEqual([g.config.relative.ageGap, g.config.car.onePerPerson, g.spendPaused, g.spendPauses], [{ parentYears: 15, grandparentYears: 30 }, true, false, []]);
    const l = await call('adminListFamilyBonusVersions', {}, AD);
    assert.deepStrictEqual(l.versions.map((v) => [v.version, v.kind, v.spendPaused]), [[3, 'config', false], [2, 'config', false], [1, 'config', false]]);
  });

  // ══════════ G: ёш фарқи грант йўлида ══════════
  const CH = '998917500001'; const FA = '998917500002'; const GC = '998917500003'; const GP = '998917500004';
  await check('G1 ота-фарзанд фарқи 16 йил, талаб 17 → ИККАЛАСИГА йўқ (AGE_GAP_IMPLAUSIBLE) + AGE_GAP_REJECTED белгиси (такрор — count 2, грант йўқ)', async () => {
    await baseSeed();
    await setConfig(cfgOf((c) => { c.relative.ageGap = { parentYears: 17, grandparentYears: 32 }; }));
    await plainUser(CH, { birthDate: birthYearsAgo(30) });
    await plainUser(FA, { birthDate: birthYearsAgo(46) });
    const r = await relPair(CH, 'father', FA, 'son');
    assert.deepStrictEqual([r.results[CH], r.results[FA], r.pairCode], ['skip', 'skip', 'AGE_GAP_IMPLAUSIBLE']);
    assert.deepStrictEqual([await relGrant(CH, CH, FA), await relGrant(FA, CH, FA)], [undefined, undefined]);
    const f = await flagOf(`gap_${pairOf(CH, FA)}`);
    assert.deepStrictEqual([f.signal, f.personKey, f.otherKey, f.pairKey, f.bonusKind, f.count, f.detail], ['AGE_GAP_REJECTED', CH, FA, pairOf(CH, FA), 'relative', 1,
      { relation: 'father', gapYears: 16, needYears: 17 }]);
    await relPair(CH, 'father', FA, 'son');
    const f2 = await flagOf(`gap_${pairOf(CH, FA)}`);
    assert.deepStrictEqual([f2.count, f2.firstAtMs, f2.lastAtMs >= f.lastAtMs], [2, f.firstAtMs, true]);
    assert.strictEqual((await get(`users/${CH}`)).incentiveBalance, undefined);
  });
  await check('G2 бобо-невара: фарқ 31, талаб 32 → йўқ; талаб 31 (чегара) → иккаласига берилади', async () => {
    await plainUser(GC, { birthDate: birthYearsAgo(27) });
    await plainUser(GP, { birthDate: birthYearsAgo(58) });
    assert.strictEqual((await relPair(GC, 'grandfather', GP, 'grandson')).pairCode, 'AGE_GAP_IMPLAUSIBLE');
    assert.strictEqual((await flagOf(`gap_${pairOf(GC, GP)}`)).detail.needYears, 32);
    await setConfig(cfgOf((c) => { c.relative.ageGap = { parentYears: 17, grandparentYears: 31 }; }), 'бобо 31');
    const r = await relPair(GC, 'grandfather', GP, 'grandson');
    assert.deepStrictEqual([r.results[GC], r.results[GP]], ['granted', 'granted']);
  });
  await check('G3 талаб 16 га туширилди (фарқ = талаб, чегара) → берилади; кейин 20 га оширилди → БЕРИЛГАН грант ўзгармайди (қайта баҳоланмайди)', async () => {
    await setConfig(cfgOf((c) => { c.relative.ageGap = { parentYears: 16, grandparentYears: 31 }; }), 'ота-она 16');
    const r = await relPair(CH, 'father', FA, 'son');
    assert.deepStrictEqual([r.results[CH], r.results[FA], r.codes], ['granted', 'granted', {}]);
    const before = await relGrant(CH, CH, FA);
    assert.deepStrictEqual([before.amount, before.status, before.bonusKind], [10000, 'active', 'relative']);
    await setConfig(cfgOf((c) => { c.relative.ageGap = { parentYears: 20, grandparentYears: 45 }; }), 'ота-она 20');
    const again = await relPair(CH, 'father', FA, 'son'); // қайта баҳолаш: янги талабдан ўтмайди — лекин берилгани қолади
    assert.deepStrictEqual([again.results[CH], again.results[FA], again.pairCode], ['skip', 'skip', 'AGE_GAP_IMPLAUSIBLE']);
    const after = await relGrant(CH, CH, FA);
    assert.deepStrictEqual([after.amount, after.remaining, after.status, after.expiresAt.toMillis()], [10000, 10000, 'active', before.expiresAt.toMillis()]);
    assert.strictEqual((await get(`users/${CH}`)).incentiveBalance, 10000);
    assert.strictEqual((await flagOf(`gap_${pairOf(CH, FA)}`)).count, 2, 'бонус олган жуфтлик учун белги қайта ёзилмайди');
    assert.strictEqual((await db.collection('incentive_ledger').where('grantId', '==', `relative_link_${CH}_${pairOf(CH, FA)}`).get()).size, 1);
  });

  // ══════════ F: «шубҳали» белгилар ══════════
  const D1 = '998917510001'; const D2 = '998917510002';
  const N1 = '998917510011'; const N2 = '998917510012'; const OLD = '998917510013';
  const X = '998917510020'; const BR = [1, 2, 3, 4, 5, 6, 7].map((i) => `99891751003${i}`);
  await check('F1 DEVICE_SHARED: бир қурилмада иккинчи шахс — бонус йўқ (мавжуд қоида) + белги (ким банд қилгани); биринчи шахс гранти тегилмайди', async () => {
    await baseSeed();
    await setConfig(cfgOf());
    await newUser(D1);
    await newUser(D2, {}, { device: D1 });
    assert.deepStrictEqual([(await get(`incentive_grants/ava_reg_${D1}`)).amount, await get(`incentive_grants/ava_reg_${D2}`)], [50000, undefined]);
    const f = await flagOf(`dev_registration_${D2}`);
    assert.deepStrictEqual([f.signal, f.personKey, f.otherKey, f.bonusKind, f.count], ['DEVICE_SHARED', D2, D1, 'registration', 1]);
    const out = await run(() => api.grantRegistration(D2));
    assert.deepStrictEqual(out, { result: 'skip', code: 'DEVICE_TAKEN' }, 'ички маълумот (бошқа шахс рақами) қайтмайди');
    assert.strictEqual((await flagOf(`dev_registration_${D2}`)).count, 2);
    assert.ok(!logs.some((l) => l.includes('"action":"flag"') && (l.includes(D1) || l.includes(D2))), 'логда тўлиқ телефон йўқ');
    assert.strictEqual((await get(`incentive_grants/ava_reg_${D1}`)).status, 'active');
  });
  await check('F2 FRESH_PAIR: иккала ҳисоб ҳам 24 соат ичида рўйхатдан ўтган жуфтлик — бонус БЕРИЛАДИ + белги; бир томони эски — белги йўқ', async () => {
    await newUser(N1, { gender: 'male' });
    await newUser(N2, { gender: 'male' });
    const r = await relPair(N1, 'brother', N2, 'brother');
    assert.deepStrictEqual([r.results[N1], r.results[N2]], ['granted', 'granted']);
    const f = await flagOf(`fresh_${pairOf(N1, N2)}`);
    assert.deepStrictEqual([f.signal, f.pairKey, f.bonusKind, f.count, f.detail.windowHours, f.detail.hoursSinceRegistration], ['FRESH_PAIR', pairOf(N1, N2), 'relative', 1, 24, [0, 0]]);
    assert.strictEqual((await get(`users/${N1}`)).incentiveBalance, 60000, 'белги грантга таъсир қилмайди');
    await plainUser(OLD, { gender: 'male' }); // рўйхат бонуси олмаган (эски ҳисоб) — registeredAtMs йўқ
    const r2 = await relPair(N1, 'brother', OLD, 'brother');
    assert.deepStrictEqual([r2.results[N1], r2.results[OLD]], ['granted', 'granted']);
    assert.strictEqual(await flagOf(`fresh_${pairOf(N1, OLD)}`), undefined);
  });
  await check('F3 FRESH_PAIR чегараси: рўйхатдан айнан 24 соат ўтган → белги; 24 соат + 1 мс → белги йўқ', async () => {
    const [a, b, c, d] = ['998917510041', '998917510042', '998917510043', '998917510044'];
    for (const p of [a, b, c, d]) await plainUser(p, { gender: 'male' });
    clock = Date.now();
    const reg = (p, ms) => db.doc(`incentive_profiles/${p}`).set({ uid: p, familyBonus: { registeredAtMs: ms } }, { merge: true });
    await reg(a, clock - 24 * HOUR); await reg(b, clock - HOUR);
    await reg(c, clock - 24 * HOUR - 1); await reg(d, clock - HOUR);
    assert.strictEqual((await relPair(a, 'brother', b, 'brother')).results[a], 'granted');
    assert.strictEqual((await relPair(c, 'brother', d, 'brother')).results[c], 'granted');
    clock = null;
    assert.deepStrictEqual([(await flagOf(`fresh_${pairOf(a, b)}`)).detail.hoursSinceRegistration, await flagOf(`fresh_${pairOf(c, d)}`)], [[24, 1], undefined]);
  });
  await check('F4 RELATIVE_BURST: бир кунда 4 та — белги йўқ; 5-чиси — белги (бонус барибир берилади); 6-чиси — count 2; ака-укаларда белги йўқ; бошқа кун — янги санақ', async () => {
    await plainUser(X, { gender: 'male' });
    for (const b of BR) await plainUser(b, { gender: 'male' });
    const day = inc.tashkentDayKey(Date.now());
    for (let i = 0; i < 4; i++) assert.strictEqual((await relPair(X, 'brother', BR[i], 'brother')).results[X], 'granted');
    assert.strictEqual(await flagOf(`burst_${X}_${day}`), undefined);
    const r5 = await relPair(X, 'brother', BR[4], 'brother');
    assert.deepStrictEqual([r5.results[X], (await relGrant(X, X, BR[4])).amount], ['granted', 10000]);
    const f = await flagOf(`burst_${X}_${day}`);
    assert.deepStrictEqual([f.signal, f.personKey, f.count, f.detail], ['RELATIVE_BURST', X, 1, { day, dayCount: 5, threshold: 5 }]);
    const r6 = await relPair(X, 'brother', BR[5], 'brother');
    assert.deepStrictEqual([r6.results[X], (await relGrant(X, X, BR[5])).amount], ['granted', 5000]);
    const f6 = await flagOf(`burst_${X}_${day}`);
    assert.deepStrictEqual([f6.count, f6.detail.dayCount], [2, 6]);
    assert.strictEqual(await flagOf(`burst_${BR[0]}_${day}`), undefined);
    const st = await get(`family_link_state/${X}`);
    assert.deepStrictEqual([st.relBonusCount, st.relBonusDay, st.relBonusDayCount], [6, day, 6]);
    clock = Date.now() - DAY; // бошқа Тошкент куни
    const yday = inc.tashkentDayKey(clock);
    assert.strictEqual((await relPair(X, 'brother', BR[6], 'brother')).results[X], 'granted');
    clock = null;
    const st2 = await get(`family_link_state/${X}`);
    assert.deepStrictEqual([st2.relBonusCount, st2.relBonusDay, st2.relBonusDayCount, await flagOf(`burst_${X}_${yday}`)], [7, yday, 1, undefined]);
  });
  const PL1 = '998917510051'; const PL2 = '998917510052';
  await check('F5 PLATE_CONTESTED: банд рақамни бошқа одам киритди — даъво биринчида қолади + белги', async () => {
    await newUser(PL1);
    await newUser(PL2);
    await profileWrite(PL1, { carPlate: '50 A 111 AA' });
    await profileWrite(PL2, { carPlate: '50A111AA' });
    assert.deepStrictEqual([(await get('car_bonus_plates/50A111AA')).personKey, (await get('car_bonus_plates/50A111AA')).status], [PL1, 'claimed']);
    const f = await flagOf(`plate_50A111AA_${PL2}`);
    assert.deepStrictEqual([f.signal, f.personKey, f.otherKey, f.plateKey, f.bonusKind, f.count], ['PLATE_CONTESTED', PL2, PL1, '50A111AA', 'car', 1]);
  });
  await check('F6 ҳисобот flags: янгиси биринчи, сигнал бўйича сузгич, саҳифалаш (limit+cursor) такрорсиз ва тўлиқ; нотўғри кириш — код; dispatcher/оддий — рад', async () => {
    const all = await report({ part: 'flags' });
    const total = (await db.collection(fb.FLAGS).get()).size;
    assert.deepStrictEqual([all.ok, all.part, all.flags.length, all.nextCursor, all.signals], [true, 'flags', total, null, fb.FLAG_SIGNALS]);
    assert.strictEqual(total, 5); // DEVICE_SHARED, FRESH_PAIR × 2, RELATIVE_BURST, PLATE_CONTESTED
    assert.deepStrictEqual(all.flags.map((f) => f.lastAtMs), [...all.flags.map((f) => f.lastAtMs)].sort((a, b) => b - a));
    const row = all.flags.find((f) => f.id === `plate_50A111AA_${PL2}`);
    assert.deepStrictEqual([row.signal, row.phone, row.otherPhone, row.plateKey, row.bonusKind, row.count, typeof row.firstAtMs, row.detail],
      ['PLATE_CONTESTED', PL2, PL1, '50A111AA', 'car', 1, 'number', {}]);
    const fresh = await report({ part: 'flags', signal: 'FRESH_PAIR' });
    assert.deepStrictEqual([fresh.flags.length, [...new Set(fresh.flags.map((f) => f.signal))]], [2, ['FRESH_PAIR']]);
    const seen = [];
    let cursor = null; let pages = 0;
    do {
      const pg = await report({ part: 'flags', limit: 2, ...(cursor ? { cursor } : {}) });
      assert.ok(pg.flags.length <= 2);
      seen.push(...pg.flags.map((f) => f.id));
      cursor = pg.nextCursor; pages += 1;
    } while (cursor && pages < 20);
    assert.deepStrictEqual([seen.length, new Set(seen).size, seen], [total, total, all.flags.map((f) => f.id)]);
    for (const bad of [0, 101, 2.5, '5']) await expectCode(fns.adminGetFamilyBonusReport.run({ part: 'flags', limit: bad }, ctxOf(AD)), 'VALIDATION_limit');
    assert.strictEqual((await report({ part: 'flags', limit: 100 })).flags.length, total, 'чегара: 100 ✔');
    assert.strictEqual((await report({ part: 'flags', limit: 1 })).flags.length, 1, 'чегара: 1 ✔');
    for (const bad of [{ atMs: 'x', id: 'a' }, { atMs: 1 }, { atMs: 1, id: 'a/b' }, 'c']) {
      await expectCode(fns.adminGetFamilyBonusReport.run({ part: 'flags', cursor: bad }, ctxOf(AD)), 'VALIDATION_cursor');
    }
    await expectCode(fns.adminGetFamilyBonusReport.run({ part: 'flags', signal: 'NOPE' }, ctxOf(AD)), 'VALIDATION_signal');
    for (const bad of [undefined, 'all', 5]) await expectCode(fns.adminGetFamilyBonusReport.run({ part: bad }, ctxOf(AD)), 'VALIDATION_part');
    for (const part of fb.REPORT_PARTS) {
      for (const p of [DP, UU]) await expectCode(fns.adminGetFamilyBonusReport.run({ part, phone: X }, ctxOf(p)), 'PERMISSION_DENIED');
    }
    assert.strictEqual((await report({ part: 'flags' }, SA)).flags.length, total, 'superadmin ҳам ўқийди');
  });

  // ══════════ T: рўйхат ва ҳисоботлар ══════════
  await check('T1 энг кўп олганлар: ҳар кишига берилган жами (тур бўйича сумма+сон) грантлар билан мос; камайиш тартибида; 50 тадан ошмайди', async () => {
    const grants = (await db.collection('incentive_grants').where('programId', '==', FAM).get()).docs.map((d) => d.data());
    const exp = {};
    for (const g of grants) {
      const e = (exp[g.personKey] = exp[g.personKey] || { grantedAmount: 0, grantedCount: 0, registration: { grantedAmount: 0, grantedCount: 0 },
        relative: { grantedAmount: 0, grantedCount: 0 }, car: { grantedAmount: 0, grantedCount: 0 } });
      e.grantedAmount += g.amount; e.grantedCount += 1; e[g.bonusKind].grantedAmount += g.amount; e[g.bonusKind].grantedCount += 1;
    }
    const top = (await report({ part: 'top' })).top;
    assert.strictEqual(top.length, Object.keys(exp).length);
    for (const r of top) {
      const { phone, lastGrantAtMs, ...sums } = r;
      assert.deepStrictEqual(sums, exp[phone], phone);
      assert.ok(Number.isSafeInteger(lastGrantAtMs));
    }
    assert.deepStrictEqual(top.map((r) => r.grantedAmount), [...top.map((r) => r.grantedAmount)].sort((a, b) => b - a));
    assert.deepStrictEqual([top[0].phone, top[0].grantedAmount, top[0].relative.grantedCount], [N1, 70000, 2]); // 50 000 + 10 000 + 10 000
    assert.deepStrictEqual([top.find((r) => r.phone === X).grantedAmount, top.find((r) => r.phone === X).relative.grantedCount], [60000, 7]); // 5 × 10 000 + 2 × 5 000
    // 60 та қўшимча профил → рўйхат 50 та (энг катталари)
    const w = db.batch();
    for (let i = 1; i <= 60; i++) w.set(db.doc(`incentive_profiles/9989199${String(i).padStart(5, '0')}`), { familyBonus: { grantedAmount: 1000000 + i, grantedCount: 1 } });
    w.set(db.doc('incentive_profiles/998919900999'), { gender: 'male', birthDate: '1990-01-01' }); // оилавий бонуссиз профил — рўйхатга кирмайди
    await w.commit();
    const top2 = (await report({ part: 'top' }, SA)).top;
    assert.deepStrictEqual([top2.length, top2[0].grantedAmount, top2[49].grantedAmount, top2.some((r) => r.phone === '998919900999')], [50, 1000060, 1000011, false]);
  });
  await check('T2 кунлик ўсиш: 30 Тошкент куни (янгиси биринчи, бўш кунлар нол); бугун + кеча = жами; тур бўйича жами ҳисоблагич билан мос', async () => {
    const days = (await report({ part: 'daily' })).days;
    const keys = Array.from({ length: 30 }, (_, i) => inc.tashkentDayKey(Date.now() - i * DAY));
    assert.deepStrictEqual(days.map((d) => d.day), keys);
    const c = (await call('adminGetFamilyBonusConfig', {}, SA)).counters;
    const sum = (f) => days.reduce((s, d) => s + f(d), 0);
    assert.deepStrictEqual([sum((d) => d.grantedAmount), sum((d) => d.grantedCount), sum((d) => d.registration.grantedAmount), sum((d) => d.relative.grantedAmount),
      sum((d) => d.relative.grantedCount), sum((d) => d.car.grantedAmount)],
    [c.grantedAmount, c.grantedCount, c.registration.grantedAmount, c.relative.grantedAmount, c.relative.grantedCount, c.car.grantedAmount]);
    assert.deepStrictEqual([days[1].grantedAmount, days[1].grantedCount, days[1].relative.grantedCount], [15000, 2, 2], 'кечаги кунга ёзилган жуфтлик (X 5 000 + 7-ука 10 000)');
    assert.strictEqual(days[0].grantedAmount, c.grantedAmount - 15000);
    assert.deepStrictEqual(days.slice(2).map((d) => d.grantedAmount + d.spentAmount + d.refundedAmount + d.expiredAmount), Array(28).fill(0));
  });

  // ══════════ R: вилоят бюджети ══════════
  const R1 = '998917520001'; const R2 = '998917520002'; const R3 = '998917520003';
  await check('R1 оилавий бонус гранти (рўйхат, қариндош, машина) фойдаланувчи вилояти ҳужжатини оширади; вилоятсиз — `_none`', async () => {
    await baseSeed();
    await setConfig(cfgOf());
    await db.doc('oil_change_services/ava_gurlan').set({ name: 'AVA Сервис', isAvaCenter: true, districtId: 'gurlan' });
    await newUser(R1, { regionId: 'xorazm', gender: 'male' });
    await newUser(R2, { gender: 'male' }); // вилояти йўқ
    assert.deepStrictEqual([await get('incentive_region_budgets/xorazm'), await get('incentive_region_budgets/_none')].map((d) => [d.granted, d.grantedCount]),
      [[50000, 1], [50000, 1]]);
    await relPair(R1, 'brother', R2, 'brother');
    assert.deepStrictEqual([(await get('incentive_region_budgets/xorazm')).granted, (await get('incentive_region_budgets/_none')).granted], [60000, 60000]);
    await profileWrite(R1, { carPlate: '60 A 606 AA' });
    const r = await call('insuranceSubmitServiceReport', { centerId: 'ava_gurlan', date: today(), plates: ['60A606AA'] }, SA);
    assert.strictEqual(r.results[0].carBonus, 'granted');
    assert.deepStrictEqual([(await get('incentive_region_budgets/xorazm')).granted, (await get('incentive_region_budgets/xorazm')).grantedCount], [80000, 3]);
    const g = await call('adminGetRegionBudgets', {}, AD);
    const by = Object.fromEntries(g.regions.map((x) => [x.regionKey, [x.granted, x.grantedCount]]));
    assert.deepStrictEqual([by.xorazm, by._none], [[80000, 3], [60000, 2]]);
  });
  await check('R2 автоматик тўхтатиш ЙЎҚ (D6): вилоят чегараси берилганга тенг бўлса ҳам кейинги оилавий бонус берилади (фақат саналади)', async () => {
    await call('adminSetRegionBudget', { regionKey: 'xorazm', budget: 80000, reason: 'чегара = берилган' }, SA);
    await newUser(R3, { regionId: 'xorazm' });
    assert.strictEqual((await get(`incentive_grants/ava_reg_${R3}`)).amount, 50000);
    const d = await get('incentive_region_budgets/xorazm');
    assert.deepStrictEqual([d.budget, d.granted, d.grantedCount], [80000, 130000, 4]);
  });

  // ══════════ C: машина — car.onePerPerson ══════════
  const CA = '998917530001'; const CB = '998917530002';
  const svc = (plates) => call('insuranceSubmitServiceReport', { centerId: 'ava_gurlan', date: today(), plates }, SA);
  const carGrants = async (p) => (await famGrantsOf(p)).filter((g) => g.bonusKind === 'car').map((g) => g.id).sort();
  await check('C1 ёқиқ (сукут, M1): машина бонусини олган одам иккинчи рақамга даъво қила олмайди', async () => {
    await baseSeed();
    await setConfig(cfgOf());
    await db.doc('oil_change_services/ava_gurlan').set({ name: 'AVA Сервис', isAvaCenter: true, districtId: 'gurlan' });
    await newUser(CA); await newUser(CB);
    await profileWrite(CA, { carPlate: '70 A 001 AA' });
    assert.strictEqual((await svc(['70A001AA'])).results[0].carBonus, 'granted');
    await profileWrite(CA, { carPlate: '70 A 009 AA' });
    assert.strictEqual(await get('car_bonus_plates/70A009AA'), undefined);
    assert.ok(logs.some((l) => l.includes('ALREADY_HAD_CAR_BONUS')));
    assert.deepStrictEqual(await carGrants(CA), [`ava_car_${CA}`]);
  });
  await check('C2 ЎЧИҚ: фақат «бир машинага битта» — шу одам иккинчи машинаси учун ҳам олади (грант ava_car_<рақам>_<шахс>); шу машина иккинчи марта — йўқ; бошқа одам шу рақамни ололмайди', async () => {
    await setConfig(cfgOf((c) => { c.car.onePerPerson = false; }), 'бир кишига бир нечта');
    await profileWrite(CA, { carPlate: '70 A 002 AA' });
    assert.deepStrictEqual([(await get('car_bonus_plates/70A002AA')).personKey, (await get('car_bonus_plates/70A002AA')).status], [CA, 'claimed']);
    const r = await svc(['70A002AA']);
    assert.strictEqual(r.results[0].carBonus, 'granted');
    const g = await get(`incentive_grants/ava_car_70A002AA_${CA}`);
    assert.deepStrictEqual([g.uid, g.amount, g.bonusKind, g.plateKey, g.buckets, g.status], [CA, 20000, 'car', '70A002AA', { 'battery+oil+tire': 20000 }, 'active']);
    assert.deepStrictEqual(await carGrants(CA), [`ava_car_70A002AA_${CA}`, `ava_car_${CA}`].sort());
    assert.strictEqual((await get(`users/${CA}`)).incentiveBalance, 50000 + 20000 + 20000);
    assert.strictEqual((await svc(['70A002AA'])).results[0].carBonus, 'duplicate', 'бир машинага битта');
    assert.strictEqual((await db.collection('incentive_ledger').where('grantId', '==', `ava_car_70A002AA_${CA}`).get()).size, 1);
    await profileWrite(CB, { carPlate: '70A002AA' });
    assert.strictEqual((await get('car_bonus_plates/70A002AA')).personKey, CA, 'фаоллашган рақам бошқага ўтмайди');
    assert.deepStrictEqual(await carGrants(CB), []);
    const p = await get(`incentive_profiles/${CA}`);
    assert.deepStrictEqual([p.familyBonus.car, p.familyBonus.grantedAmount], [{ grantedAmount: 40000, grantedCount: 2 }, 90000]);
  });
  await check('C3 ЎЧИҚ: «эски даъво бўшайди» қоидаси сақланади (бир вақтда битта ФАОЛЛАШМАГАН рақам); параллел икки ҳисобот → битта грант', async () => {
    await profileWrite(CA, { carPlate: '70 A 003 AA' });
    await profileWrite(CA, { carPlate: '70 A 004 AA' });
    assert.deepStrictEqual([(await get('car_bonus_plates/70A003AA')).status, (await get('car_bonus_plates/70A004AA')).status, (await get('car_bonus_plates/70A002AA')).status],
      ['released', 'claimed', 'activated']);
    await run(() => Promise.all([1, 2].map(() => fns.insuranceSubmitServiceReport.run({ centerId: 'ava_gurlan', date: today(), plates: ['70A004AA'] }, ctxOf(SA)))));
    assert.strictEqual((await db.collection('incentive_ledger').where('grantId', '==', `ava_car_70A004AA_${CA}`).get()).size, 1);
    assert.strictEqual((await carGrants(CA)).length, 3);
    // биринчи марта олаётган одам (CB) — ўчиқ режимда ҳам грант id ava_car_<шахс>
    await profileWrite(CB, { carPlate: '70 B 100 BB' });
    assert.strictEqual((await svc(['70B100BB'])).results[0].carBonus, 'granted');
    assert.deepStrictEqual(await carGrants(CB), [`ava_car_${CB}`]);
  });
  await check('C4 қайта ЁҚИЛДИ: ўчиқ даврда олган одам «олган» ҳисобланади — янги даъво йўқ, кутиб турган даъвоси ҳам фаоллашмайди; берилган грантлар ўзгармайди; админ бекор қила олади', async () => {
    await profileWrite(CA, { carPlate: '70 A 005 AA' }); // ўчиқ пайтда даъво (фаоллашмаган)
    assert.strictEqual((await get('car_bonus_plates/70A005AA')).status, 'claimed');
    await setConfig(cfgOf(), 'яна бир кишига битта');
    const r = await svc(['70A005AA']);
    assert.strictEqual(r.results[0].carBonus, 'not_eligible');
    await profileWrite(CA, { carPlate: '70 A 006 AA' });
    assert.strictEqual(await get('car_bonus_plates/70A006AA'), undefined);
    const ids = await carGrants(CA);
    assert.strictEqual(ids.length, 3);
    for (const id of ids) assert.deepStrictEqual([(await get(`incentive_grants/${id}`)).status, (await get(`incentive_grants/${id}`)).remaining], ['active', 20000]);
    const rv = await call('adminRevokeIncentiveGrant', { grantId: `ava_car_70A002AA_${CA}`, reason: 'тест бекор' }, SA);
    assert.strictEqual(rv.ok, true);
    assert.strictEqual((await get(`incentive_grants/ava_car_70A002AA_${CA}`)).status, 'revoked');
  });

  // ══════════ S: сарфни тўхтатиш ва «тўхтатилган кунлар қайтарилсин» ══════════
  const SU = '998917540001'; const SP = '998917540002'; const NEWU = '998917540003';
  const seedGrant = async (id, uid, { amount, buckets, programId = FAM, bonusKind, expiresInMs = 90 * DAY, createdAgoMs = 0, pct = 100 }) => {
    await db.doc(`incentive_grants/${id}`).set({ uid, personKey: uid, programId, programKey: programId, ...(bonusKind ? { bonusKind } : {}), amount, remaining: amount, buckets,
      maxOrderSharePct: pct, status: 'active', expiresAt: TS.fromMillis(Date.now() + expiresInMs), createdAt: TS.fromMillis(Date.now() - createdAgoMs) });
    await db.doc(`users/${uid}`).set({ incentiveBalance: FV.increment(amount) }, { merge: true });
  };
  const ADDR = { districtId: 'gurlan', mahalla: 'Navoiy', street: 'Mustaqillik', house: '12', phone: '901234567' };
  let rq = 0;
  const placeSm = (items, extra = {}) => call('placeSupermarketOrder', { clientRequestId: `ord-${String(++rq).padStart(8, '0')}`, items, address: ADDR,
    slotId: 'morning', deliveryDate: h.addDays(today(), 1), ...extra }, SU);
  const cancelSm = async (orderId) => {
    const ref = db.doc(`orders/${orderId}`);
    const before = await ref.get();
    await ref.update({ status: 'cancelled' });
    const after = await ref.get();
    await run(() => fns.onSupermarketOrderCancelStock.run({ before, after }, { params: { orderId } }));
    return before;
  };
  const invariant = async (uid) => {
    const act = (await db.collection('incentive_grants').where('uid', '==', uid).where('status', '==', 'active').get()).docs;
    assert.strictEqual((await get(`users/${uid}`)).incentiveBalance, act.reduce((s, d) => s + d.data().remaining, 0), 'баланс = фаол грантлар қолдиғи');
  };
  const pause = (paused, reason = 'текшириш', p = SA, extra = {}) => call('adminSetFamilyBonusSpendPaused', { paused, reason, ...extra }, p);
  const BEEF_SODA = [{ productId: 'beef_lean_1', qty: 1 }, { productId: 'soda_cola_1', qty: 3 }]; // 80 000 + 36 000 = 116 000
  let orderBefore;
  await check('S0 тайёрлаш: тўхташсиз буюртма оилавий грантларни ишлатади (116 000 → 50% = 58 000)', async () => {
    await baseSeed();
    await setConfig(cfgOf());
    await db.doc(`users/${SU}`).set({ role: 'user', name: 'Ali', bonusBalance: 5000000, districtId: 'gurlan', appLang: 'uz_Latn' });
    await db.doc('settings/app').set({ platformDeliveryFeePercent: 11, platformDeliveryFeeVersion: 2 });
    await call('adminSetSupermarketTaxonomy', { taxonomy: TAX2, expectedVersion: 0 }, SA);
    await call('adminSetSupermarketSettings', { settings: { ...SETTINGS, testerIds: [SU] }, expectedVersion: 0 }, SA);
    const v = (id) => ({ id, names: { uz_Cyrl: 'Нав', uz_Latn: 'Nav', ru: 'Сорт' } });
    const up = (productId, offer) => call('adminUpsertSupermarketOffer', { productId, offer }, SA);
    await up('beef_lean_1', { imageUrl: 'https://img.test/o.jpg', smGroupId: 'beef', smVariety: v('lean'), stock: 500, smStatus: 'active', price: 80000 });
    await up('soda_cola_1', { imageUrl: 'https://img.test/o.jpg', smGroupId: 'soda', smVariety: v('cola'), stock: 1000, smStatus: 'active', price: 12000 });
    await seedGrant(`ava_reg_${SU}`, SU, { amount: 50000, buckets: { supermarket: 50000 }, bonusKind: 'registration', expiresInMs: 80 * DAY });
    await seedGrant(`relative_link_${SU}_pp`, SU, { amount: 10000, buckets: { supermarket: 10000 }, bonusKind: 'relative', expiresInMs: 85 * DAY });
    await db.doc('incentive_programs/relative_link').set({ kind: 'relative_link', key: 'relative_link', stage: 'public', counters: { spentAmount: 0 } });
    await seedGrant(`relative_link_${SU}_old`, SU, { amount: 30000, buckets: { supermarket: 30000 }, programId: 'relative_link', expiresInMs: 90 * DAY });
    const r = await placeSm(BEEF_SODA, { useIncentive: true });
    orderBefore = r.orderId;
    assert.strictEqual(r.incentiveApplied, 58000);
    const o = await get(`orders/${orderBefore}`);
    assert.deepStrictEqual(o.incentiveGrants.map((x) => [x.grantId, x.amount]), [[`ava_reg_${SU}`, 50000], [`relative_link_${SU}_pp`, 8000]]);
    await invariant(SU);
  });
  await check('S1 роллар ва кириш: фақат superadmin (admin/dispatcher/оддий — рад); сабаб мажбурий; paused — bool; конфиг йўқ — CONFIG_NOT_FOUND; baseVersion зиддияти', async () => {
    for (const p of [AD, DP, UU]) await expectCode(fns.adminSetFamilyBonusSpendPaused.run({ paused: true, reason: 'сабаб бор' }, ctxOf(p)), 'PERMISSION_DENIED');
    await expectCode(fns.adminSetFamilyBonusSpendPaused.run({ paused: true }, ctxOf(SA)), 'VALIDATION_reason');
    await expectCode(fns.adminSetFamilyBonusSpendPaused.run({ paused: true, reason: 'аб' }, ctxOf(SA)), 'VALIDATION_reason');
    await expectCode(fns.adminSetFamilyBonusSpendPaused.run({ paused: true, reason: 'x'.repeat(301) }, ctxOf(SA)), 'VALIDATION_reason');
    const e = await expectCode(fns.adminSetFamilyBonusSpendPaused.run({ paused: 'true', reason: 'сабаб бор' }, ctxOf(SA)), 'VALIDATION_paused');
    assert.ok(e.details.messages.ru);
    await expectCode(fns.adminSetFamilyBonusSpendPaused.run({ paused: true, reason: 'сабаб бор', baseVersion: 99 }, ctxOf(SA)), 'CONFIG_VERSION_CONFLICT');
    const d = await get(cfgPath);
    assert.deepStrictEqual([d.spendPaused, d.version], [undefined, 1], 'рад этилганлар ёзмади');
    assert.strictEqual((await db.collection('admin_audit').where('kind', '==', 'family_bonus_spend_pause').get()).size, 0);
  });
  let pausedAt;
  await check('S2 тўхтатиш: version+1, тарих (kind spend_pause, сабаб), admin_audit before/after; икки марта — ўзгаришсиз; янги бонус БЕРИШ тўхтамайди', async () => {
    const r = await pause(true, 'шубҳали сарфлар текширилмоқда', SA, { baseVersion: 1 });
    assert.deepStrictEqual([r.ok, r.changed, r.version], [true, true, 2]);
    const d = await get(cfgPath);
    pausedAt = d.spendPausedAtMs;
    assert.ok(d.spendPaused === true && Math.abs(pausedAt - Date.now()) < 60000);
    assert.deepStrictEqual([d.grantsPaused, d.stage, d.spendPauses], [false, 'public', undefined], 'бериш тўхтамаган; оралиқ ҳали ёпилмаган');
    const v2 = await get(`incentive_program_versions/${FAM}_v2`);
    assert.deepStrictEqual([v2.kind, v2.spendPaused, v2.grantsPaused, v2.reason, v2.changedKeys, v2.actor, v2.config.stage],
      ['spend_pause', true, false, 'шубҳали сарфлар текширилмоқда', ['spendPaused'], SA, 'public']);
    const au = (await db.collection('admin_audit').where('kind', '==', 'family_bonus_spend_pause').get()).docs.map((x) => x.data());
    assert.deepStrictEqual([au.length, au[0].before, au[0].after, au[0].actor, au[0].reason, au[0].version, au[0].action],
      [1, { spendPaused: false }, { spendPaused: true }, SA, 'шубҳали сарфлар текширилмоқда', 2, 'familyBonusSpendPause']);
    const again = await pause(true, 'яна босилди');
    assert.deepStrictEqual([again.changed, again.version], [false, 2]);
    assert.deepStrictEqual([(await get(cfgPath)).spendPausedAtMs, (await db.collection('admin_audit').where('kind', '==', 'family_bonus_spend_pause').get()).size], [pausedAt, 1]);
    const g = await call('adminGetFamilyBonusConfig', {}, AD);
    assert.deepStrictEqual([g.spendPaused, g.spendPausedAtMs, g.spendPauses, g.grantsPaused, g.version], [true, pausedAt, [], false, 2]);
    const l = await call('adminListFamilyBonusVersions', {}, AD);
    assert.deepStrictEqual(l.versions.map((x) => [x.version, x.kind, x.spendPaused, x.grantsPaused]), [[2, 'spend_pause', true, false], [1, 'config', false, false]]);
    await newUser(NEWU);
    assert.strictEqual((await get(`incentive_grants/ava_reg_${NEWU}`)).amount, 50000, 'сарф тўхтаганда ҳам янги бонус берилади');
  });
  await check('S3 тўхтаганда: оилавий грантлар (рўйхат, қариндош) буюртмага ҚЎЛЛАНМАЙДИ, эски дастур гранти ишлайди; буюртма ўтади (қолгани ўз пулидан); конфиг ёзилмайди', async () => {
    await seedGrant(`ava_reg2_${SU}`, SU, { amount: 20000, buckets: { supermarket: 20000 }, bonusKind: 'registration', expiresInMs: 70 * DAY });
    const before = await famGrantsOf(SU);
    const w0 = await cfgWriteMs();
    const bal0 = (await get(`users/${SU}`)).bonusBalance;
    // Тўлов экрани (эга 2026-12-25 «тўлов экранини тузат»): тўхтаганда экран ҳам фақат қўлланадиган суммани кўрсатади.
    assert.strictEqual((await call('previewSupermarketIncentive', { goodsTotal: 116000 }, SU)).incentiveTotal, 30000, 'олдиндан ҳисоб = ечиладиган');
    const r = await placeSm(BEEF_SODA, { useIncentive: true });
    assert.strictEqual(r.incentiveApplied, 30000, 'фақат эски relative_link гранти');
    assert.strictEqual(r.walletDebit, r.grossTotal - 30000);
    const o = await get(`orders/${r.orderId}`);
    assert.deepStrictEqual(o.incentiveGrants.map((x) => [x.programId, x.amount]), [['relative_link', 30000]]);
    assert.strictEqual((await get(`users/${SU}`)).bonusBalance, bal0 - r.walletDebit);
    assert.deepStrictEqual((await famGrantsOf(SU)).map((g) => [g.id, g.remaining, g.status]).sort(), before.map((g) => [g.id, g.remaining, g.status]).sort(), 'оилавий грантлар тегилмади');
    assert.strictEqual((await call('previewSupermarketIncentive', { goodsTotal: 24000 }, SU)).incentiveTotal, 0, 'тўхтаганда оилавий грант — экранда ҳам 0');
    const r2 = await placeSm([{ productId: 'soda_cola_1', qty: 2 }], { useIncentive: true });
    assert.deepStrictEqual([r2.ok, r2.incentiveApplied, r2.grossTotal], [true, undefined, undefined], 'бонуссиз — тўлиқ ўз пулидан, буюртма ўтди');
    assert.strictEqual((await get(`orders/${r2.orderId}`)).incentiveGrants, undefined);
    assert.strictEqual((await get(`users/${SU}`)).bonusBalance, bal0 - r.walletDebit - r2.walletDebit);
    assert.strictEqual(await cfgWriteMs(), w0, 'буюртма конфиг ҳужжатини ёзмайди (hotspot эмас)');
    await invariant(SU);
  });
  await check('S4 тўхтаганда AVA дўкони: олдиндан ҳисоб = ечилган сумма; машина (оилавий) гранти кирмайди, эски машина гранти ишлайди', async () => {
    await db.doc(`users/${SP}`).set({ role: 'user', phone: SP, bonusBalance: 0, districtId: 'gurlan' });
    const now = TS.now();
    await db.doc('platform_products/tire1').set({ name: 'Shina', price: 100000, unit: 'dona', active: true, createdAt: now, incentiveCategory: 'tire' });
    await db.doc('platform_products/oil1').set({ name: 'Moy', price: 50000, unit: 'dona', active: true, createdAt: now, incentiveCategory: 'oil' });
    await db.doc('incentive_programs/car').set({ key: 'car', stage: 'public', counters: { spentAmount: 0 } });
    await seedGrant(`ava_car_${SP}`, SP, { amount: 20000, buckets: { 'battery+oil+tire': 20000 }, bonusKind: 'car' });
    await seedGrant(`car_${SP}`, SP, { amount: 40000, buckets: { tire: 20000, oil: 20000 }, programId: 'car' });
    const items = [{ productId: 'tire1', qty: 1 }, { productId: 'oil1', qty: 1 }];
    const pv1 = await call('previewIncentiveForOrder', { items, pricingVersion: 2 }, SP);
    assert.deepStrictEqual([pv1.incentiveTotal, pv1.perGrant.map((x) => x.programId)], [40000, ['car']]);
    const r = await call('placeOrderPostPaid', { userPhone: SP, idempotencyKey: 'bc-order-0001', orderBase: { type: 'platform', userName: 'T', address: 'G', phone: SP,
      pricingVersion: 2, items, useIncentive: true } }, SP);
    assert.deepStrictEqual([r.incentiveApplied, r.total], [pv1.incentiveTotal, 150000 + 16500 - 40000], 'кўрсатилган = ечилган (етказиш 11% — тўлиқ)');
    assert.deepStrictEqual([(await get(`incentive_grants/ava_car_${SP}`)).remaining, (await get(`incentive_grants/car_${SP}`)).remaining], [20000, 0]);
    await invariant(SP);
  });
  await check('S5 тўхтаганда бекор қилиш: олдин ишлатилган оилавий бонус ҚАЙТАДИ (2× — бир марта); конфиг ёзилмайди', async () => {
    const w0 = await cfgWriteMs();
    const beforeSnap = await cancelSm(orderBefore);
    assert.deepStrictEqual([(await get(`incentive_grants/ava_reg_${SU}`)).remaining, (await get(`incentive_grants/ava_reg_${SU}`)).status,
      (await get(`incentive_grants/relative_link_${SU}_pp`)).remaining], [50000, 'active', 10000]);
    assert.strictEqual((await get(`incentive_ledger/refund_${orderBefore}_ava_reg_${SU}`)).type, 'refund');
    await db.doc(`orders/${orderBefore}`).update({ smStockRestored: false });
    const after2 = await db.doc(`orders/${orderBefore}`).get();
    await run(() => fns.onSupermarketOrderCancelStock.run({ before: beforeSnap, after: after2 }, { params: { orderId: orderBefore } }));
    assert.deepStrictEqual([(await get(`incentive_grants/ava_reg_${SU}`)).remaining, (await get(`incentive_grants/relative_link_${SU}_pp`)).remaining], [50000, 10000]);
    assert.strictEqual(await cfgWriteMs(), w0);
    await invariant(SU);
  });
  const EXP_FROZEN = `ava_reg_${SU}`; const EXP_BEFORE = `ava_rega_${SU}`; const EXP_OLD = `relative_link_${SU}_exp`;
  let baseExp;
  await check('S6 тўхтаб турганда оилавий грант КУЙМАЙДИ: sweep муддатни суради (expiresAtBase — асл), 2× идемпотент; тўхташдан ОЛДИН ўтган ва эски дастур гранти — куяди', async () => {
    // тўхташ 2 соат олдин бошланган деб оламиз (соатни сурмасдан): грант 1 соат олдин «ўтган» — тўхташ ичида
    await db.doc(cfgPath).update({ spendPausedAtMs: Date.now() - 2 * HOUR });
    pausedAt = (await get(cfgPath)).spendPausedAtMs;
    baseExp = Date.now() - HOUR;
    await db.doc(`incentive_grants/${EXP_FROZEN}`).update({ expiresAt: TS.fromMillis(baseExp), createdAt: TS.fromMillis(baseExp - 365 * DAY) });
    await seedGrant(EXP_BEFORE, SU, { amount: 7000, buckets: { supermarket: 7000 }, bonusKind: 'relative', expiresInMs: -3 * HOUR, createdAgoMs: 365 * DAY });
    await seedGrant(EXP_OLD, SU, { amount: 9000, buckets: { supermarket: 9000 }, programId: 'relative_link', expiresInMs: -HOUR, createdAgoMs: 365 * DAY });
    const mine = await call('getMyIncentiveExpiry', {}, SU);
    const row = mine.grants.find((g) => g.grantId === EXP_FROZEN);
    assert.ok(row.frozen === true && row.expiresAtMs > Date.now(), 'фойдаланувчига: куймайди');
    assert.ok(!mine.grants.some((g) => g.grantId === EXP_OLD), 'фақат оилавий бонус грантлари');
    const w0 = await cfgWriteMs();
    await run(() => fns.incentiveExpirySweep.run({}, {}));
    const g = await get(`incentive_grants/${EXP_FROZEN}`);
    assert.deepStrictEqual([g.status, g.remaining, g.expiresAtBase.toMillis(), g.expiresAt.toMillis()], ['active', 50000, baseExp, baseExp + DAY], '2 соат → 1 кунга сурилди');
    assert.deepStrictEqual([(await get(`incentive_grants/${EXP_BEFORE}`)).status, (await get(`incentive_grants/${EXP_OLD}`)).status], ['expired', 'expired']);
    await run(() => fns.incentiveExpirySweep.run({}, {}));
    const g2 = await get(`incentive_grants/${EXP_FROZEN}`);
    assert.deepStrictEqual([g2.status, g2.expiresAtBase.toMillis(), g2.expiresAt.toMillis()], ['active', baseExp, baseExp + DAY]);
    assert.strictEqual(await get(`incentive_ledger/expire_${EXP_FROZEN}`), undefined);
    assert.strictEqual(await cfgWriteMs(), w0, 'sweep конфигни ёзмайди');
    await invariant(SU);
    const ex = await report({ part: 'expiry', phone: SU });
    const er = ex.grants.find((x) => x.grantId === EXP_FROZEN);
    assert.deepStrictEqual([ex.spendPaused, er.status, er.frozen, er.baseExpiresAtMs, er.extraDays, er.bonusKind], [true, 'active', true, baseExp, 1, 'registration']);
    assert.deepStrictEqual([ex.grants.find((x) => x.grantId === EXP_BEFORE).status, ex.grants.find((x) => x.grantId === EXP_BEFORE).frozen, ex.grants.some((x) => x.grantId === EXP_OLD)],
      ['expired', false, false]);
  });
  await check('S7 конфиг таҳрири тўхташ ҳолатини сақлайди (сарф тўхтаганча қолади, тарихда spendPaused:true)', async () => {
    const r = await setConfig(cfgOf((c) => { c.relative.restAmount = 6000; }), 'кейингилар 6000');
    assert.deepStrictEqual([r.changed, r.version], [true, 3]);
    const d = await get(cfgPath);
    assert.deepStrictEqual([d.spendPaused, d.spendPausedAtMs, d.relative.restAmount], [true, pausedAt, 6000]);
    assert.deepStrictEqual([(await get(`incentive_program_versions/${FAM}_v3`)).spendPaused, (await get(`incentive_program_versions/${FAM}_v3`)).kind], [true, 'config']);
  });
  await check('S8 давом эттириш: оралиқ ёзилади (қачондан–қачонгача), version+1, аудит; икки марта — ўзгаришсиз (оралиқ битта); параллел 3× — бир марта', async () => {
    await expectCode(fns.adminSetFamilyBonusSpendPaused.run({ paused: false, reason: 'давом' }, ctxOf(AD)), 'PERMISSION_DENIED');
    const rs = await run(() => Promise.all([1, 2, 3].map(() => fns.adminSetFamilyBonusSpendPaused.run({ paused: false, reason: 'текширув тугади' }, ctxOf(SA)))));
    assert.deepStrictEqual(rs.map((x) => x.changed).sort(), [false, false, true]);
    const d = await get(cfgPath);
    assert.deepStrictEqual([d.spendPaused, d.spendPausedAtMs, d.version, d.spendPauses.length, d.spendPauses[0].startMs], [false, null, 4, 1, pausedAt]);
    assert.ok(Math.abs(d.spendPauses[0].endMs - Date.now()) < 60000);
    const v4 = await get(`incentive_program_versions/${FAM}_v4`);
    assert.deepStrictEqual([v4.kind, v4.spendPaused, v4.interval, v4.pausedMs, v4.reason], ['spend_pause', false, d.spendPauses[0], d.spendPauses[0].endMs - pausedAt, 'текширув тугади']);
    const au = (await db.collection('admin_audit').where('kind', '==', 'family_bonus_spend_pause').get()).docs.map((x) => x.data()).find((x) => x.version === 4);
    assert.deepStrictEqual([au.before, au.after, au.interval, au.reason], [{ spendPaused: true }, { spendPaused: false }, d.spendPauses[0], 'текширув тугади']);
    assert.deepStrictEqual([(await pause(false, 'яна давом')).changed, (await get(cfgPath)).spendPauses.length], [false, 1]);
    const g = await call('adminGetFamilyBonusConfig', {}, AD);
    assert.deepStrictEqual([g.spendPaused, g.spendPausedAtMs, g.spendPauses], [false, null, d.spendPauses]);
    const l = await call('adminListFamilyBonusVersions', {}, AD);
    assert.deepStrictEqual(l.versions.map((x) => [x.version, x.kind, x.spendPaused]), [[4, 'spend_pause', false], [3, 'config', true], [2, 'spend_pause', true], [1, 'config', false]]);
  });
  await check('S9 давомдан кейин: тўхташда «ўтган» грант ЯРОҚЛИ (+1 кун) ва буюртмада ишлатилади; sweep куйдирмайди; фойдаланувчи/админ амалдаги муддатни кўради', async () => {
    const mine = await call('getMyIncentiveExpiry', {}, SU);
    const row = mine.grants.find((g) => g.grantId === EXP_FROZEN);
    assert.deepStrictEqual([row.frozen, row.expiresAtMs], [false, baseExp + DAY]);
    const ex = await report({ part: 'expiry', phone: SU.slice(3) }, SA); // 9 хонали рақам ҳам
    const er = ex.grants.find((x) => x.grantId === EXP_FROZEN);
    assert.deepStrictEqual([ex.ok, ex.part, ex.spendPaused, er.expiresAtMs, er.baseExpiresAtMs, er.extraDays, er.frozen], [true, 'expiry', false, baseExp + DAY, baseExp, 1, false]);
    await expectCode(fns.adminGetFamilyBonusReport.run({ part: 'expiry', phone: '12' }, ctxOf(AD)), 'VALIDATION_phone');
    await run(() => fns.incentiveExpirySweep.run({}, {}));
    assert.strictEqual((await get(`incentive_grants/${EXP_FROZEN}`)).status, 'active');
    assert.strictEqual((await call('previewSupermarketIncentive', { goodsTotal: 116000 }, SU)).incentiveTotal, 58000, 'давом этгач экран ҳам тўлиқ суммани кўрсатади');
    const r = await placeSm(BEEF_SODA, { useIncentive: true });
    assert.strictEqual(r.incentiveApplied, 58000, 'оилавий грантлар яна ишлайди');
    const o = await get(`orders/${r.orderId}`);
    assert.ok(o.incentiveGrants.every((x) => x.programId === FAM) && o.incentiveGrants.some((x) => x.grantId === EXP_FROZEN));
    // сақланган муддати ўтган (материаллашмаган) грант: амалдаги муддат билан қайтариш ҳам ишлайди
    await db.doc(`incentive_grants/${EXP_FROZEN}`).update({ expiresAt: TS.fromMillis(baseExp), expiresAtBase: FV.delete() });
    await cancelSm(r.orderId);
    assert.strictEqual((await get(`incentive_ledger/refund_${r.orderId}_${EXP_FROZEN}`)).type, 'refund');
    await invariant(SU);
    assert.ok(!(await call('getMyIncentiveExpiry', {}, UU)).grants.length);
    await assert.rejects(run(() => fns.getMyIncentiveExpiry.run({}, {})), /Authentication required/);
  });
  await check('S10 ЭГА МИСОЛИ (ҳужжатлар билан): 31 кунлик тўхташ → муддат +31 кун; тўхташ ўртасида берилган грант — фақат кейинги қисми; эски дастур — ўзгармайди; муддатдан кейинги тўхташ — куяди', async () => {
    const OW = '998917540010';
    await db.doc(`users/${OW}`).set({ role: 'user', name: 'Owner example' });
    const t0 = Date.now();
    await db.doc(cfgPath).update({ spendPauses: [{ startMs: t0 - 200 * DAY, endMs: t0 - 169 * DAY }] });
    await seedGrant(`ava_reg_${OW}`, OW, { amount: 50000, buckets: { supermarket: 50000 }, bonusKind: 'registration', createdAgoMs: 300 * DAY, expiresInMs: 65 * DAY });
    await seedGrant(`relative_link_${OW}_mid`, OW, { amount: 10000, buckets: { supermarket: 10000 }, bonusKind: 'relative', createdAgoMs: 180 * DAY, expiresInMs: 185 * DAY });
    await seedGrant(`relative_link_${OW}_after`, OW, { amount: 10000, buckets: { supermarket: 10000 }, bonusKind: 'relative', createdAgoMs: 100 * DAY, expiresInMs: 265 * DAY });
    await seedGrant(`women_100k_${OW}`, OW, { amount: 100000, buckets: { any: 100000 }, programId: 'women_100k', createdAgoMs: 300 * DAY, expiresInMs: 65 * DAY });
    await seedGrant(`ava_car_${OW}`, OW, { amount: 20000, buckets: { 'battery+oil+tire': 20000 }, bonusKind: 'car', createdAgoMs: 600 * DAY, expiresInMs: -235 * DAY });
    const ex = await report({ part: 'expiry', phone: OW });
    const by = Object.fromEntries(ex.grants.map((g) => [g.grantId, g]));
    const stored = async (id) => (await get(`incentive_grants/${id}`)).expiresAt.toMillis();
    assert.deepStrictEqual([by[`ava_reg_${OW}`].extraDays, by[`ava_reg_${OW}`].expiresAtMs - (await stored(`ava_reg_${OW}`))], [31, 31 * DAY]);
    assert.deepStrictEqual([by[`relative_link_${OW}_mid`].extraDays, by[`relative_link_${OW}_after`].extraDays], [11, 0]);
    assert.strictEqual(by[`women_100k_${OW}`], undefined);
    const mine = await call('getMyIncentiveExpiry', {}, OW);
    assert.deepStrictEqual(mine.grants.map((g) => g.grantId).sort(), [`ava_car_${OW}`, `ava_reg_${OW}`, `relative_link_${OW}_after`, `relative_link_${OW}_mid`].sort());
    assert.strictEqual(mine.grants.find((g) => g.grantId === `ava_reg_${OW}`).expiresAtMs, by[`ava_reg_${OW}`].expiresAtMs);
    // машина гранти 235 кун олдин ўтган; тўхташ ундан КЕЙИН (200 кун олдин) бошланган → ҳеч нарса, sweep куйдиради
    assert.deepStrictEqual([by[`ava_car_${OW}`].extraDays, by[`ava_car_${OW}`].frozen], [0, false]);
    await run(() => fns.incentiveExpirySweep.run({}, {}));
    assert.deepStrictEqual([(await get(`incentive_grants/ava_car_${OW}`)).status, (await get(`incentive_grants/ava_reg_${OW}`)).status], ['expired', 'active']);
    assert.strictEqual((await get(`incentive_grants/ava_reg_${OW}`)).expiresAtBase, undefined, 'муддати ўтмаган грант ёзилмайди (оммавий янгилаш йўқ)');
    await invariant(OW);
  });
  await check('S11 параллел: тўхтатиш 3× — бир марта; тўхтатиш + буюртма бир вақтда — баланс бузилмайди (ё бонус билан, ё бонуссиз)', async () => {
    const v0 = (await get(cfgPath)).version;
    const [p1, p2, p3, ord] = await run(() => Promise.all([
      ...[1, 2, 3].map(() => fns.adminSetFamilyBonusSpendPaused.run({ paused: true, reason: 'параллел тўхтатиш' }, ctxOf(SA))),
      fns.placeSupermarketOrder.run({ clientRequestId: `ord-${String(++rq).padStart(8, '0')}`, items: [{ productId: 'soda_cola_1', qty: 2 }], address: ADDR,
        slotId: 'morning', deliveryDate: h.addDays(today(), 1), useIncentive: true }, ctxOf(SU)),
    ]));
    assert.deepStrictEqual([p1, p2, p3].map((x) => x.changed).sort(), [false, false, true]);
    assert.strictEqual((await get(cfgPath)).version, v0 + 1);
    assert.ok([undefined, 12000].includes(ord.incentiveApplied), `incentiveApplied=${ord.incentiveApplied}`);
    await invariant(SU);
    const r = await placeSm([{ productId: 'soda_cola_1', qty: 2 }], { useIncentive: true });
    assert.strictEqual(r.incentiveApplied, undefined, 'тўхтагандан кейинги буюртма — бонуссиз');
    await pause(false, 'параллел синов тугади');
    assert.strictEqual((await get(cfgPath)).spendPauses.length, 2);
  });
  await check('S12 кунлик ҳисобот: бугунги сарф ва қайтариш кўринади; ҳисобот конфигни ёзмайди', async () => {
    const w0 = await cfgWriteMs();
    const d0 = (await report({ part: 'daily' })).days[0];
    assert.ok(d0.spentAmount >= 58000 && d0.refundedAmount >= 58000, JSON.stringify(d0));
    assert.ok(d0.expiredAmount >= 7000, JSON.stringify(d0));
    assert.strictEqual(await cfgWriteMs(), w0);
  });
  await check('S13 оралиқлар чегараси 200: тўлганда энг яқин икки қўшни оралиқ бирлашади (рўйхат 200 дан ошмайди), error-лог; эски оралиқлар сақланади', async () => {
    const t0 = Date.now() - 5000 * DAY;
    // 200 та оралиқ: ҳар бири 1 кун, орасида 9 кун; фақат 100-чи ва 101-чи орасида 1 соат (энг яқин жуфт)
    const list = [];
    let at = t0;
    for (let i = 0; i < 200; i++) { list.push({ startMs: at, endMs: at + DAY }); at += DAY + (i === 99 ? HOUR : 9 * DAY); }
    await db.doc(cfgPath).update({ spendPauses: list, spendPaused: true, spendPausedAtMs: Date.now() - HOUR });
    logs = [];
    const r = await pause(false, 'чегара синови');
    assert.strictEqual(r.changed, true);
    const got = (await get(cfgPath)).spendPauses;
    assert.strictEqual(got.length, 200);
    assert.deepStrictEqual(got[99], { startMs: list[99].startMs, endMs: list[100].endMs }, 'энг яқин жуфт бирлашди');
    assert.deepStrictEqual([got[0], got[98], got[100]], [list[0], list[98], list[101]]);
    assert.ok(Math.abs(got[199].endMs - Date.now()) < 60000, 'янги оралиқ рўйхат охирида');
    assert.ok(logs.some((l) => l.includes('FAMILY_BONUS_SPEND_PAUSE_INTERVALS_MERGED')));
    assert.strictEqual((await call('adminGetFamilyBonusConfig', {}, AD)).spendPauses.length, 200);
  });
  await check('S14 давом эттиришда бошланиш вақти йўқ (қўлда бузилган ҳужжат): оралиқ ёзилмайди, сарф очилади (хато бермайди)', async () => {
    await db.doc(cfgPath).update({ spendPaused: true, spendPausedAtMs: FV.delete() });
    const n0 = (await get(cfgPath)).spendPauses.length;
    const r = await pause(false, 'бошланиши номаълум');
    const d = await get(cfgPath);
    assert.deepStrictEqual([r.changed, d.spendPaused, d.spendPausedAtMs, d.spendPauses.length], [true, false, null, n0]);
  });

  // ══════════ N: оила тармоғи чегаралари ══════════
  const FN = 'settings/family_network';
  await check('N1 ўқиш: ҳужжат йўқ → exists:false, version 0, сукут 300/50/50, чегаралар; admin+superadmin ўқийди; dispatcher/оддий/аноним — рад; ёзув йўқ', async () => {
    await baseSeed();
    const g = await call('adminGetFamilyNetworkSettings', {}, AD);
    assert.deepStrictEqual([g.ok, g.exists, g.version, g.settings.limits, g.defaults, g.bounds, g.updatedAtMs, g.updatedBy],
      [true, false, 0, { photosPerMessage: 300, photosPerPerson: 50, messagesPerDayMax: 50 }, { limits: { photosPerMessage: 300, photosPerPerson: 50, messagesPerDayMax: 50 } },
        { photosPerMessage: [1, 2000], photosPerPerson: [1, 2000], messagesPerDayMax: [1, 1000] }, null, '']);
    assert.strictEqual('version' in g.settings, false);
    assert.deepStrictEqual(g.settings.stages, { messages: 'off', albums: 'off', robotBirthdays: 'off', robotCeremonies: 'off' });
    assert.strictEqual((await call('adminGetFamilyNetworkSettings', {}, SA)).ok, true);
    for (const p of [DP, UU]) await expectCode(fns.adminGetFamilyNetworkSettings.run({}, ctxOf(p)), 'FAMILY_PERMISSION_DENIED');
    await expectCode(fns.adminGetFamilyNetworkSettings.run({}, {}), 'FAMILY_UNAUTHENTICATED');
    assert.strictEqual(await get(FN), undefined, 'ўқиш ҳужжат яратмайди');
  });
  await check('N2 фақат чегара ўзгаради — қолган ҲАММА майдон айнан сақланади; version+1, аудит (сабаб); эски версия → FAMILY_VERSION_CONFLICT; чегарадан ташқари → FAMILY_SETTINGS_INVALID', async () => {
    const full = {
      stages: { messages: 'public', albums: 'pilot', robotBirthdays: 'internal', robotCeremonies: 'off' }, internalPhones: ['998901112233'], pilotDistrictIds: ['gurlan'],
      limits: { photosPerMessage: 250, photosPerPerson: 40 }, // messagesPerDayMax йўқ — эски ҳужжат
      levelOffsets: { 1: [7, 1, 0], 2: [3, 0], 3: [1, 0], 4: [0] }, level4Push: true, ceremonyOffsets: [5, 1, 0], pushHour: 8, summaryMinuteOfDay: 1200,
      closeMaxLevel: 3, replaceHolidayBirthdayPush: false,
    };
    await call('adminSetFamilyNetworkSettings', { settings: full, expectedVersion: 0, reason: 'бошланғич' }, SA);
    const g = await call('adminGetFamilyNetworkSettings', {}, AD);
    assert.deepStrictEqual([g.exists, g.version, g.settings.limits, g.updatedBy, typeof g.updatedAtMs], [true, 1, { photosPerMessage: 250, photosPerPerson: 40, messagesPerDayMax: 50 }, `***${SA.slice(-4)}`, 'number']);
    const next = { ...g.settings, limits: { ...g.settings.limits, messagesPerDayMax: 80 } };
    const r = await call('adminSetFamilyNetworkSettings', { settings: next, expectedVersion: g.version, reason: 'кунига 80 та' }, AD);
    assert.deepStrictEqual([r.ok, r.changed, r.version], [true, true, 2]);
    const d = await get(FN);
    const { limits, version, updatedAt, updatedBy, ...rest } = d; // eslint-disable-line no-unused-vars
    const { limits: _l, ...fullRest } = full; // eslint-disable-line no-unused-vars
    assert.deepStrictEqual(rest, fullRest, 'бошқа майдонлар айнан сақланди');
    assert.deepStrictEqual([limits, version, updatedBy], [{ photosPerMessage: 250, photosPerPerson: 40, messagesPerDayMax: 80 }, 2, AD]);
    const au = (await db.collection('admin_audit').where('kind', '==', 'family_network_settings').get()).docs.map((x) => x.data()).find((x) => x.target.endsWith('v2'));
    assert.deepStrictEqual([au.before.limits.messagesPerDayMax, au.after.limits.messagesPerDayMax, au.reason, au.actor], [50, 80, 'кунига 80 та', AD]);
    const e = await expectCode(fns.adminSetFamilyNetworkSettings.run({ settings: next, expectedVersion: 1, reason: 'эски бандли' }, ctxOf(AD)), 'FAMILY_VERSION_CONFLICT');
    assert.strictEqual(e.details.version, 2);
    for (const bad of [0, 1001, 12.5]) {
      await expectCode(fns.adminSetFamilyNetworkSettings.run({ settings: { ...next, limits: { ...next.limits, messagesPerDayMax: bad } }, expectedVersion: 2, reason: 'x' }, ctxOf(AD)),
        'FAMILY_SETTINGS_INVALID');
    }
    for (const ok of [1, 1000]) {
      const cur = await call('adminGetFamilyNetworkSettings', {}, AD);
      const rr = await call('adminSetFamilyNetworkSettings', { settings: { ...cur.settings, limits: { ...cur.settings.limits, messagesPerDayMax: ok } }, expectedVersion: cur.version, reason: `чегара ${ok}` }, AD);
      assert.strictEqual(rr.changed, true);
    }
    assert.deepStrictEqual([(await get(FN)).limits.messagesPerDayMax, (await get(FN)).version], [1000, 4]);
    const same = await call('adminGetFamilyNetworkSettings', {}, AD);
    assert.strictEqual((await call('adminSetFamilyNetworkSettings', { settings: same.settings, expectedVersion: same.version, reason: 'ўзгаришсиз' }, AD)).changed, false);
    for (const p of [DP, UU]) await expectCode(fns.adminSetFamilyNetworkSettings.run({ settings: same.settings, expectedVersion: 4, reason: 'рад' }, ctxOf(p)), 'FAMILY_PERMISSION_DENIED');
  });

  const ok = results.filter(Boolean).length;
  console.log(`\n${ok}/${results.length} passed`);
  process.exit(ok === results.length ? 0 : 1);
}
main().catch((e) => { console.error(e); process.exit(1); });
