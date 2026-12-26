/**
 * Telefon tasdig'i + qurilma kalitlari (ega 2026-12-06) — SOF testlar (emulator kerak emas).
 *
 *   node functions/test/phone_verify_device_keys_pure.test.js
 *
 * Qamrov: sha256 kalit, saqlangan havola (eski/yangi), fingerprint sirlarini himoyalash va qayta yuborish
 * (replay) hujumi, sameInstall/sameDeviceReinstall himoyalangan iz bilan, migratsiya rejasi (idempotent),
 * Telegram kontakt tekshiruvi, darvoza bosqichlari, App Check holati.
 */
'use strict';
const assert = require('assert');
const crypto = require('crypto');
const K = require('../device_binding_keys');
const ds = require('../device_security');
const pv = require('../phone_verification');
const cfg = require('../device_security_config');

const results = [];
const check = (name, fn) => {
  try { fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e && e.stack ? e.stack.split('\n').slice(0, 3).join(' | ') : e}`);
  }
};
const H = (c) => c.repeat(64).slice(0, 64);
const FP = (over = {}) => ({
  platform: 'android', androidId: 'TP1A.220624', firebaseInstallationId: 'fid_install_0001', hardwareId: 'SER1',
  model: 'SM-A515F', brand: 'samsung', device: 'a51', product: 'a51', fingerprint: 'os-1', ssaid: 'ss_abcdef0123', ...over,
});

// ── Kalit ────────────────────────────────────────────────────────────────
check('P1 bindingKeyOf: deterministik, 64 hex, xom hash\'dan farqli, domen ajratilgan', () => {
  const raw = H('a');
  const k = K.bindingKeyOf(raw);
  assert.match(k, /^[a-f0-9]{64}$/);
  assert.notStrictEqual(k, raw);
  assert.strictEqual(K.bindingKeyOf(raw.toUpperCase()), k, 'katta harf — bir xil');
  assert.notStrictEqual(k, crypto.createHash('sha256').update(raw).digest('hex'), 'domen prefiksi bor');
  assert.throws(() => K.bindingKeyOf('xyz'), /INVALID_RAW_HASH/);
  // Formula QOTIRILGAN: o'zgarsa migratsiya qilingan hujjatlar «yetim» qoladi (klient/server/migratsiya bir xil).
  assert.strictEqual(k, crypto.createHash('sha256').update(`ava-device-binding-v2:${raw}`).digest('hex'));
});

check('P2 refFromStored: v2 — qiymat kalit; eski — kalitga keltiriladi, docId xom (bayroq yopiq — kalit)', () => {
  const raw = H('b');
  const key = K.bindingKeyOf(raw);
  assert.deepStrictEqual(K.refFromStored(key, 2), { key, docId: key, legacy: false });
  assert.deepStrictEqual(K.refFromStored(raw, undefined), { key, docId: raw, legacy: true });
  assert.deepStrictEqual(K.refFromStored(raw, undefined, { legacyAccepted: false }), { key, docId: key, legacy: true });
  assert.strictEqual(K.refFromStored('not-a-hash', 2), null);
  assert.strictEqual(K.isV2Doc({ keyVersion: 2 }), true);
  assert.strictEqual(K.isV2Doc({}), false);
});

// ── Fingerprint sirlari ──────────────────────────────────────────────────
check('P3 protectFingerprint: FID/ssaid/hardwareId h1: ko\'rinishida, qolgani o\'zgarmaydi, idempotent', () => {
  const p = K.protectFingerprint(FP());
  assert.match(p.firebaseInstallationId, /^h1:[a-f0-9]{64}$/);
  assert.match(p.ssaid, /^h1:[a-f0-9]{64}$/);
  assert.match(p.hardwareId, /^h1:[a-f0-9]{64}$/);
  assert.strictEqual(p.model, 'SM-A515F');
  assert.strictEqual(p.platform, 'android');
  assert.deepStrictEqual(K.protectFingerprint(p), p, 'ikkinchi marta — o\'zgarmaydi');
  assert.strictEqual(K.fingerprintNeedsProtection(FP()), true);
  assert.strictEqual(K.fingerprintNeedsProtection(p), false);
  assert.ok(!JSON.stringify(p).includes('fid_install_0001'), 'xom FID saqlanmaydi');
});

check('P4 secretMatches: himoyalangan saqlangan ↔ xom klient — mos; eski xom saqlangan — mos; ssaid katta/kichik harf', () => {
  const stored = K.protectSecret('firebaseInstallationId', 'fid_install_0001');
  assert.strictEqual(K.secretMatches('firebaseInstallationId', stored, 'fid_install_0001'), true);
  assert.strictEqual(K.secretMatches('firebaseInstallationId', 'fid_install_0001', 'fid_install_0001'), true);
  assert.strictEqual(K.secretMatches('firebaseInstallationId', stored, 'fid_other'), false);
  assert.strictEqual(K.secretMatches('ssaid', K.protectSecret('ssaid', 'ABCDEF0123'), 'abcdef0123'), true);
  assert.strictEqual(K.secretMatches('ssaid', '', 'x'), false);
});

check('P5 REPLAY: saqlangan h1: qiymatni klient sifatida yuborish — MOS EMAS', () => {
  const stored = K.protectSecret('ssaid', 'ss_abcdef0123');
  assert.strictEqual(K.secretMatches('ssaid', stored, stored), false);
});

check('P6 sameInstall/sameDeviceReinstall: himoyalangan saqlangan iz + xom klient izi — avvalgidek ishlaydi', () => {
  const storedP = K.protectFingerprint(FP());
  assert.strictEqual(ds.sameInstall(storedP, FP({ fingerprint: 'os-2' })), true, 'OS yangilanishi — o\'sha o\'rnatma');
  assert.strictEqual(ds.sameInstall(storedP, FP({ firebaseInstallationId: 'fid_other_0002' })), false);
  assert.strictEqual(ds.sameDeviceReinstall(storedP, FP({ firebaseInstallationId: 'fid_new_0009' })), true, 'qayta o\'rnatma');
  assert.strictEqual(ds.sameDeviceReinstall(storedP, FP({ ssaid: 'ss_other_99999' })), false);
  // Eski (xom) saqlangan iz ham ishlaydi (orqaga moslik).
  assert.strictEqual(ds.sameDeviceReinstall(FP(), FP({ firebaseInstallationId: 'fid_new_0009' })), true);
});

check('P7 REPLAY: binding hujjatidagi himoyalangan izni nusxalab yuborgan begona — reinstall/sameInstall O\'TMAYDI', () => {
  const storedP = K.protectFingerprint(FP());
  const attacker = { ...storedP, firebaseInstallationId: storedP.firebaseInstallationId };
  assert.strictEqual(ds.sameDeviceReinstall(storedP, attacker), false);
  assert.strictEqual(ds.sameInstall(storedP, attacker), false);
});

// ── Migratsiya rejasi ────────────────────────────────────────────────────
check('P8 planDeviceKeyMigration: eski binding/alias/so\'rov/blok/da\'vo/pending — to\'g\'ri amallar; v2 tegilmaydi', () => {
  const raw = H('c');
  const key = K.bindingKeyOf(raw);
  const v2Key = K.bindingKeyOf(H('d'));
  const plan = K.planDeviceKeyMigration({
    bindings: [
      { id: raw, data: { phone: '998900000001', deviceFingerprintHash: raw, fingerprint: FP() } },
      { id: v2Key, data: { phone: '998900000002', keyVersion: 2, fingerprint: K.protectFingerprint(FP()) } },
      { id: 'legacy_non_hash', data: { phone: 'x' } },
    ],
    aliases: [
      { id: '998900000001', data: { deviceFingerprintHash: raw } },
      { id: '998900000002', data: { deviceFingerprintHash: v2Key, keyVersion: 2 } },
    ],
    requests: [{ id: 'r1', data: { fromHash: raw, toHash: H('e'), toFingerprint: FP() } }],
    denials: [{ id: `998900000001__${raw}`, data: { phone: '998900000001' } }],
    deviceClaims: [{ id: `relative_link_${raw}`, data: { personKey: '998900000001' } }],
    pendingCodes: [{ id: '998900000001', data: { deviceFingerprintHash: raw, fingerprint: FP(), status: 'pending' } }],
  });
  const types = plan.ops.map((o) => o.type).sort();
  assert.deepStrictEqual(types, ['alias_set', 'binding_move', 'claim_move', 'denial_move', 'pending_code_scrub', 'request_set']);
  const mv = plan.ops.find((o) => o.type === 'binding_move');
  assert.strictEqual(mv.to, key);
  assert.strictEqual(mv.data.keyVersion, 2);
  assert.strictEqual(mv.data.deviceFingerprintHash, key);
  assert.ok(!JSON.stringify(mv.data).includes(raw), 'ko\'chgan hujjatda xom hash yo\'q');
  assert.ok(!JSON.stringify(mv.data).includes('fid_install_0001'), 'xom FID yo\'q');
  const rq = plan.ops.find((o) => o.type === 'request_set');
  assert.strictEqual(rq.set.fromHash, key);
  assert.strictEqual(rq.set.toHash, K.bindingKeyOf(H('e')));
  assert.strictEqual(plan.ops.find((o) => o.type === 'denial_move').to, `998900000001__${key}`);
  assert.strictEqual(plan.ops.find((o) => o.type === 'claim_move').to, `relative_link_${key}`);
  assert.deepStrictEqual(plan.ops.find((o) => o.type === 'pending_code_scrub').fields, ['deviceFingerprintHash', 'fingerprint']);
  assert.strictEqual(plan.stats.bindingsSkippedNonHash, 1);
});

check('P9 reja: nishon band — ziddiyat (ko\'chirilmaydi); qo\'llangandan keyin qayta reja — 0 amal (idempotent)', () => {
  const raw = H('f');
  const key = K.bindingKeyOf(raw);
  const conflict = K.planDeviceKeyMigration({
    bindings: [{ id: raw, data: { phone: '1' } }, { id: key, data: { phone: '1', keyVersion: 2 } }],
  });
  assert.strictEqual(conflict.ops.length, 0);
  assert.strictEqual(conflict.conflicts[0].type, 'binding_target_exists');
  const first = K.planDeviceKeyMigration({ bindings: [{ id: raw, data: { phone: '1', fingerprint: FP() } }], aliases: [{ id: '1', data: { deviceFingerprintHash: raw } }] });
  // Qo'llash simulyatsiyasi.
  const after = {
    bindings: first.ops.filter((o) => o.type === 'binding_move').map((o) => ({ id: o.to, data: o.data })),
    aliases: first.ops.filter((o) => o.type === 'alias_set').map((o) => ({ id: o.id, data: o.set })),
  };
  assert.strictEqual(K.planDeviceKeyMigration(after).ops.length, 0);
});

// ── Telegram kontakt ─────────────────────────────────────────────────────
const U = '998901234567';
check('P10 kontakt: o\'ziniki + raqam bog\'langan hisobga teng → ok (+/bo\'shliq formatlari)', () => {
  const r = pv.evaluateTelegramContact({ contact: { user_id: 555, phone_number: '+998 90 123 45 67' }, fromId: 555, linkedUid: U });
  assert.deepStrictEqual(r, { ok: true, uid: U, phone: U });
  assert.strictEqual(pv.evaluateTelegramContact({ contact: { user_id: '555', phone_number: '998901234567' }, fromId: '555', linkedUid: U }).ok, true);
});

check('P11 kontakt: BOSHQANING kontakti (user_id ≠ from.id) yoki user_id yo\'q → CONTACT_NOT_OWN', () => {
  assert.strictEqual(pv.evaluateTelegramContact({ contact: { user_id: 777, phone_number: U }, fromId: 555, linkedUid: U }).code, 'CONTACT_NOT_OWN');
  assert.strictEqual(pv.evaluateTelegramContact({ contact: { phone_number: U }, fromId: 555, linkedUid: U }).code, 'CONTACT_NOT_OWN');
});

check('P12 kontakt: raqam mos emas → PHONE_MISMATCH; bog\'lanmagan Telegram → TELEGRAM_NOT_LINKED; kontakt yo\'q → CONTACT_MISSING', () => {
  assert.strictEqual(pv.evaluateTelegramContact({ contact: { user_id: 5, phone_number: '998907654321' }, fromId: 5, linkedUid: U }).code, 'PHONE_MISMATCH');
  assert.strictEqual(pv.evaluateTelegramContact({ contact: { user_id: 5, phone_number: U }, fromId: 5, linkedUid: '' }).code, 'TELEGRAM_NOT_LINKED');
  assert.strictEqual(pv.evaluateTelegramContact({ contact: null, fromId: 5, linkedUid: U }).code, 'CONTACT_MISSING');
});

// ── Darvoza ──────────────────────────────────────────────────────────────
check('P13 darvoza: hujjat yo\'q/buzuq → off; internal → testerIds; pilot → +pilotIds; public → hamma', () => {
  assert.strictEqual(pv.normalizeGateConfig(null).stage, 'off');
  assert.strictEqual(pv.normalizeGateConfig({ gateStage: 'BOGUS' }).stage, 'off');
  assert.strictEqual(pv.gateApplies(pv.normalizeGateConfig(null), U), false);
  const internal = pv.normalizeGateConfig({ gateStage: 'INTERNAL', testerIds: ['+998 90 123 45 67'] });
  assert.strictEqual(pv.gateApplies(internal, U), true);
  assert.strictEqual(pv.gateApplies(internal, '998900000000'), false);
  const pilot = pv.normalizeGateConfig({ gateStage: 'pilot', pilotIds: ['998900000000'] });
  assert.strictEqual(pv.gateApplies(pilot, '998900000000'), true);
  assert.strictEqual(pv.gateApplies(pilot, U), false);
  assert.strictEqual(pv.gateApplies(pv.normalizeGateConfig({ gateStage: 'public' }), U), true);
});

check('P14 isPhoneVerified: belgi + tasdiqlangan raqam = hisob raqami; raqam o\'zgargan → tasdiqlanmagan', () => {
  assert.strictEqual(pv.isPhoneVerified({ phoneVerified: true, phoneVerifiedPhone: U }, U), true);
  assert.strictEqual(pv.isPhoneVerified({ phoneVerified: true, phoneVerifiedPhone: U }, '998900000000'), false);
  assert.strictEqual(pv.isPhoneVerified({ phoneVerified: true }, U), false);
  assert.strictEqual(pv.isPhoneVerified({}, U), false);
});

check('P15 xabarlar 3 tilda; qoldiqni qaytarish varianti lotincha (kirillsiz, «Avval»/«Yetarli» emas)', () => {
  for (const v of ['default', 'withdraw']) {
    const m = pv.messagesFor(v);
    assert.ok(m.uz_Cyrl && m.uz_Latn && m.ru);
  }
  const wdLatn = pv.messagesFor('withdraw').uz_Latn;
  assert.ok(wdLatn.startsWith('Qoldiqni qaytariş'), wdLatn);
  assert.ok(!/[\u0400-\u04FF]/.test(wdLatn) && !/^(Avval|Yetarli)/.test(wdLatn), wdLatn);
  const fakeFunctions = { https: { HttpsError: class extends Error { constructor(c, m, d) { super(m); this.code = c; this.details = d; } } } };
  const e = pv.notVerifiedError(fakeFunctions, 'withdraw');
  assert.strictEqual(e.code, 'failed-precondition');
  assert.strictEqual(e.details.code, 'PHONE_NOT_VERIFIED');
  assert.strictEqual(e.details.action, 'telegram_phone_verify');
});

// ── App Check ────────────────────────────────────────────────────────────
check('P16 App Check: standart monitor + eski kalitlar qabul; holat valid/invalid/missing; enforce faqat valid', () => {
  assert.deepStrictEqual(cfg.normalizeDeviceSecurityConfig(null), { legacyRawKeysAccepted: true, appCheckMode: 'monitor' });
  assert.deepStrictEqual(cfg.normalizeDeviceSecurityConfig({ legacyRawKeysAccepted: false, appCheckMode: 'ENFORCE' }),
    { legacyRawKeysAccepted: false, appCheckMode: 'enforce' });
  assert.strictEqual(cfg.appCheckStatusOf({ app: { appId: 'x' } }), 'valid');
  assert.strictEqual(cfg.appCheckStatusOf({ rawRequest: { headers: { 'x-firebase-appcheck': 'bad' } } }), 'invalid');
  assert.strictEqual(cfg.appCheckStatusOf({ rawRequest: { header: () => '' } }), 'missing');
  assert.strictEqual(cfg.appCheckAllows('monitor', 'missing'), true);
  assert.strictEqual(cfg.appCheckAllows('enforce', 'invalid'), false);
  assert.strictEqual(cfg.appCheckAllows('enforce', 'valid'), true);
});

const failed = results.filter((r) => !r).length;
console.log(`\n${results.length - failed}/${results.length} phone-verify/device-keys pure checks passed.`);
if (failed) process.exitCode = 1;
