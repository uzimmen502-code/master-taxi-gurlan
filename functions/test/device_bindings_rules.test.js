/**
 * `device_bindings`, `device_aliases`, `device_bindings_legacy` va `users.phoneVerified*` Firestore rules.
 *
 * Tarix: avval `device_bindings` — `read: if true` (557 hujjat hammaga ochiq), keyin `get: if true` +
 * `list: if isAdmin()`. Audit 2026-12-06: ID = XOM qurilma hash'i = «egalik isboti» — ro'yxatni ko'ra oladigan
 * har bir xodim (dispatcher ham) checkDeviceBinding orqali istalgan raqamga (superadmin ham) token olardi.
 *
 * Ega 2026-12-06 («розиман» a/b):
 *   - `device_bindings`: hujjat ID = sha256 kalit (xom hash saqlanmaydi); `list` — HECH KIMGA (admin ro'yxati
 *     `adminListDeviceBindings` callable orqali, niqoblangan); `get` — faqat kirgan EGASIGA (boglanishdagi raqam =
 *     token raqami). «get auth'dan oldin kerak» degan taxmin tekshirildi — noto'g'ri: `isDeviceBound()` hech qachon
 *     chaqirilmagan (git tarixi), yagona o'qish — profilda raqam almashtirish (kirilgan holat).
 *   - `device_aliases`: klient umuman o'qimaydi (avval admin o'qirdi).
 *   - `users.phoneVerified*` (Telegram «контакт улашиш» tasdig'i) — faqat server; egasi ham, admin ham yozolmaydi.
 *   - `device_bindings_legacy`, `device_transfer_requests` admin o'qishi — o'zgarmagan (admin paneli nishoni).
 *
 * Ishlatish: repo ildizidan (port > 15000):
 *   firebase emulators:exec --only firestore --project demo-rules-test "node functions/test/device_bindings_rules.test.js"
 *   Qurilgan (izohsiz) qoidalar bilan: $env:RULES_FILE='build/firestore_rules/firestore.rules'
 */
'use strict';
const path = require('path');
const fs = require('fs');
const {
  initializeTestEnvironment,
  assertSucceeds,
  assertFails,
} = require('@firebase/rules-unit-testing');

const RULES_PATH = process.env.RULES_FILE || path.join(__dirname, '..', '..', 'firestore.rules');
const EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8080';
const [HOST, PORT] = EMULATOR_HOST.split(':');

const ADMIN_PHONE = '998901112233';
const DISPATCHER = '998901112244';
const STRANGER = '998904445566';
const OWNER = '998905556677';
const KEY = 'a3f1c9e2b7d04856a3f1c9e2b7d04856a3f1c9e2b7d04856a3f1c9e2b7d04856';
const LEGACY_ID = 'legacy_doc_1';

async function main() {
  const testEnv = await initializeTestEnvironment({
    projectId: 'rules-test-device-bindings',
    firestore: {
      rules: fs.readFileSync(RULES_PATH, 'utf8'),
      host: HOST,
      port: Number(PORT),
    },
  });

  const results = [];
  function record(name, pass, detail) {
    results.push({name, pass, detail});
    console.log(`${pass ? 'PASS' : 'FAIL'} - ${name}${detail ? ' :: ' + detail : ''}`);
  }

  async function check(name, fn) {
    try {
      await fn();
      record(name, true);
    } catch (e) {
      record(name, false, e.message);
    }
  }

  await testEnv.clearFirestore();
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await db.collection('users').doc(ADMIN_PHONE).set({role: 'admin'});
    await db.collection('users').doc(DISPATCHER).set({role: 'dispatcher'});
    await db.collection('users').doc(OWNER).set({role: 'user', phone: OWNER, name: 'Owner'});
    await db.collection('device_bindings').doc(KEY).set({
      phone: OWNER, keyVersion: 2, deviceFingerprintHash: KEY, updatedAt: new Date(),
    });
    await db.collection('device_aliases').doc(OWNER).set({phone: OWNER, deviceFingerprintHash: KEY, keyVersion: 2});
    await db.collection('device_bindings_legacy').doc(LEGACY_ID).set({
      phone: OWNER, updatedAt: new Date(),
    });
    await db.collection('device_transfer_requests').doc('r1').set({
      phone: OWNER, channel: 'admin_review', status: 'pending', toHash: KEY, keyVersion: 2,
    });
  });

  function ctxFor(phone) {
    return testEnv.authenticatedContext(`uid_${phone}`, {
      phone_number: '+' + phone,
    });
  }

  const unauth = testEnv.unauthenticatedContext().firestore();
  const stranger = ctxFor(STRANGER).firestore();
  const ownerDb = ctxFor(OWNER).firestore();
  const adminDb = ctxFor(ADMIN_PHONE).firestore();
  const dispDb = ctxFor(DISPATCHER).firestore();

  const bindings = (db) => db.collection('device_bindings');
  const aliases = (db) => db.collection('device_aliases');
  const legacy = (db) => db.collection('device_bindings_legacy');
  const users = (db) => db.collection('users');

  // ── device_bindings: get — faqat egasi ───────────────────────────────
  await check(
      'autentifikatsiyasiz bitta hujjatni ham o\'qiy OLMAYDI (kalitni bilsa ham)',
      () => assertFails(bindings(unauth).doc(KEY).get()));

  await check(
      'begona (kirgan) foydalanuvchi boshqaning bog\'lanishini o\'qiy olmaydi',
      () => assertFails(bindings(stranger).doc(KEY).get()));

  await check(
      'egasi (token raqami = bog\'lanish raqami) o\'z hujjatini o\'qiydi (profil: raqam almashtirish)',
      () => assertSucceeds(bindings(ownerDb).doc(KEY).get()));

  await check(
      'mavjud bo\'lmagan ID — egasi ham o\'qiy olmaydi (resource null)',
      () => assertFails(bindings(ownerDb).doc('f'.repeat(64)).get()));

  // ── device_bindings: list — hech kimga ───────────────────────────────
  await check(
      'autentifikatsiyasiz RO\'YXATNI ola olmaydi',
      () => assertFails(bindings(unauth).limit(100).get()));

  await check(
      'begona foydalanuvchi ro\'yxatni ola olmaydi',
      () => assertFails(bindings(stranger).limit(100).get()));

  await check(
      'ADMIN ham ro\'yxatni ola OLMAYDI (adminListDeviceBindings callable orqali)',
      () => assertFails(bindings(adminDb).limit(100).get()));

  await check(
      'DISPATCHER ro\'yxatni ola olmaydi',
      () => assertFails(bindings(dispDb).limit(100).get()));

  await check(
      'egasi ham o\'z telefoni bo\'yicha ro\'yxat ola olmaydi',
      () => assertFails(bindings(ownerDb).where('phone', '==', OWNER).get()));

  // ── Yozish hamon butunlay yopiq ─────────────────────────────────────
  await check(
      'autentifikatsiyasiz bog\'lanish yarata olmaydi',
      () => assertFails(bindings(unauth).doc('new_hash').set({phone: '998900000000'})));

  await check(
      'egasi ham o\'z bog\'lanishini o\'zgartira olmaydi (faqat CF)',
      () => assertFails(bindings(ownerDb).doc(KEY).update({phone: '998900000000'})));

  await check(
      'admin ham bog\'lanishni o\'zgartira olmaydi (faqat CF)',
      () => assertFails(bindings(adminDb).doc(KEY).update({phone: '998900000000'})));

  await check(
      'admin ham o\'chira olmaydi',
      () => assertFails(bindings(adminDb).doc(KEY).delete()));

  // ── device_aliases — klient umuman o'qimaydi ─────────────────────────
  await check(
      'alias: admin o\'qiy OLMAYDI (avval o\'qirdi — raqam → qurilma hash)',
      () => assertFails(aliases(adminDb).doc(OWNER).get()));

  await check(
      'alias: dispatcher o\'qiy olmaydi',
      () => assertFails(aliases(dispDb).doc(OWNER).get()));

  await check(
      'alias: egasi ham o\'qiy olmaydi',
      () => assertFails(aliases(ownerDb).doc(OWNER).get()));

  await check(
      'alias: admin ro\'yxat ola olmaydi',
      () => assertFails(aliases(adminDb).limit(10).get()));

  // ── legacy — o'zgarmagan ─────────────────────────────────────────────
  await check(
      'legacy: autentifikatsiyasiz bitta hujjatni o\'qiy olmaydi',
      () => assertFails(legacy(unauth).doc(LEGACY_ID).get()));

  await check(
      'legacy: begona foydalanuvchi o\'qiy olmaydi',
      () => assertFails(legacy(stranger).doc(LEGACY_ID).get()));

  await check(
      'legacy: admin o\'qiydi',
      () => assertSucceeds(legacy(adminDb).doc(LEGACY_ID).get()));

  await check(
      'legacy: yozish yopiq',
      () => assertFails(legacy(adminDb).doc(LEGACY_ID).update({phone: 'x'})));

  // ── device_transfer_requests — admin nishoni (o'zgarmagan) ───────────
  await check(
      'transfer so\'rovlari: admin o\'qiydi («Қурилма тасдиқлари» nishoni); hash\'lar endi kalit',
      () => assertSucceeds(testEnv.authenticatedContext(`uid_${ADMIN_PHONE}`, {phone_number: '+' + ADMIN_PHONE})
          .firestore().collection('device_transfer_requests').doc('r1').get()));

  // ── users.phoneVerified* — faqat server ──────────────────────────────
  await check(
      'egasi o\'ziga phoneVerified: true yoza OLMAYDI',
      () => assertFails(users(ownerDb).doc(OWNER).update({phoneVerified: true, phoneVerifiedPhone: OWNER})));

  await check(
      'egasi phoneVerifiedAt / phoneVerifiedMethod ni ham yoza olmaydi',
      () => assertFails(users(ownerDb).doc(OWNER).update({phoneVerifiedMethod: 'telegram_contact'})));

  await check(
      'admin ham phoneVerified ni yoza olmaydi',
      () => assertFails(users(adminDb).doc(OWNER).update({phoneVerified: true})));

  await check(
      'yangi hisob phoneVerified bilan YARATILMAYDI',
      () => assertFails(users(stranger).doc(STRANGER).set({phone: STRANGER, phoneVerified: true})));

  await check(
      'regressiya: egasi oddiy profil maydonini (name) yangilay oladi',
      () => assertSucceeds(users(ownerDb).doc(OWNER).update({name: 'Owner 2'})));

  await testEnv.cleanup();

  const failed = results.filter((r) => !r.pass);
  console.log(`\n${results.length - failed.length}/${results.length} device_bindings rules checks passed.`);
  if (failed.length) {
    console.log('FAILED:', failed.map((f) => f.name).join(', '));
    process.exitCode = 1;
  }
}

main().catch((e) => {
  console.error('FATAL', e);
  process.exitCode = 1;
});
