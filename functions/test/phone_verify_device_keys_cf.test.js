/**
 * Telefon tasdig'i + qurilma kalitlari (ega 2026-12-06) — Cloud Functions, Firestore emulator + soxta Auth.
 *
 *   firebase emulators:exec --only firestore --project demo-phone-verify "node functions/test/phone_verify_device_keys_cf.test.js"
 *
 * Tekshiradi:
 *  - checkDeviceBinding: yangi yozuv KALIT ID'da (xom hash hech qayerda yo'q), FID himoyalangan, first bind
 *    `phoneVerified: false`; ESKI (xom ID'li) bog'lanish o'tish davrida taniladi, bayroq yopilsa — yo'q;
 *    sizib chiqqan saqlangan ID (kalit) bilan token OLIB BO'LMAYDI (eski kodda olinardi); himoyalangan izni
 *    nusxalash bilan «qayta o'rnatma» bo'lib o'tib bo'lmaydi; eski hujjat qayta bog'lashda kalitga ko'chadi.
 *  - adminListDeviceBindings: admin — niqoblangan (xom hash/FID yo'q), dispetcher — rad, audit.
 *  - Telegram kontakt (webhook): o'ziniki → phoneVerified; boshqaning kontakti / raqam mos emas / bog'lanmagan
 *    → rad; takror — idempotent (ikkinchi yozuv yo'q).
 *  - Darvoza: OFF — o'zgarishsiz; public — tasdiqlanmagan rad (PHONE_NOT_VERIFIED), tasdiqlangan — o'tadi
 *    (claimCarProfileBonus, requestWalletWithdraw, bot /withdraw).
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-phone-verify';
process.env.FUNCTIONS_EMULATOR = 'true';
process.env.TELEGRAM_WALLET_BOT_TOKEN = 'test-token';
process.env.TELEGRAM_WALLET_WEBHOOK_SECRET = 'S3cr3t-for-phone-verify';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');
const sent = [];
const realFetch = global.fetch;
global.fetch = async (url, opts) => {
  // Emulator REST (tozalash) — haqiqiy; Telegram API — stub (tarmoq yo'q).
  if (String(url).startsWith(`http://${process.env.FIRESTORE_EMULATOR_HOST}/`)) return realFetch(url, opts);
  sent.push({ url: String(url), body: opts && opts.body ? JSON.parse(opts.body) : null });
  return { ok: true, json: async () => ({ ok: true, result: {} }) };
};

const fns = require('../index');
const admin = require('firebase-admin');
// Kalit formulasi testda QOTIRILGAN (device_binding_keys.KEY_DOMAIN bilan bir xil): formula tasodifan o'zgarsa,
// migratsiya qilingan ma'lumot «yetim» qoladi — test buni ushlaydi. Fayl eski kodda ham yuklanadi (regressiya isboti).
const K = { bindingKeyOf: (raw) => require('crypto').createHash('sha256').update(`ava-device-binding-v2:${String(raw).toLowerCase()}`).digest('hex') };

const db = admin.firestore();

const authUsers = new Map();
Object.assign(admin.auth(), {
  async getUserByPhoneNumber(e164) {
    const u = authUsers.get(e164);
    if (!u) { const e = new Error('not found'); e.code = 'auth/user-not-found'; throw e; }
    return u;
  },
  async createUser({ phoneNumber }) {
    const u = { uid: `uid_${phoneNumber.replace(/\D/g, '')}`, phoneNumber, customClaims: {} };
    authUsers.set(phoneNumber, u);
    return u;
  },
  async setCustomUserClaims(uid, claims) {
    for (const u of authUsers.values()) if (u.uid === uid) u.customClaims = claims;
  },
  async createCustomToken(uid) { return `token_for_${uid}`; },
  async revokeRefreshTokens() {},
});

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e && e.stack ? e.stack.split('\n').slice(0, 3).join(' | ') : e}`);
  }
};
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
const get = async (p) => (await db.doc(p).get()).data();
const H = (c) => c.repeat(64).slice(0, 64);
let ipSeq = 0;
const anon = () => ({ rawRequest: { headers: { 'x-forwarded-for': `10.9.0.${(ipSeq += 1)}` }, ip: '127.0.0.1' } });
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } }, rawRequest: { headers: {} } });
const FP = (over = {}) => ({
  platform: 'android', androidId: 'TP1A.1', firebaseInstallationId: 'fid_install_0001', hardwareId: 'SER1',
  model: 'SM-A515F', brand: 'samsung', device: 'a51', product: 'a51', fingerprint: 'os-1', ssaid: 'ss_real_0001aa', ...over,
});
const check_ = (data, ctx) => fns.checkDeviceBinding.run(data, ctx || anon());
const expectCode = (httpsCode, code) => (e) => {
  assert.strictEqual(e.code, httpsCode, `${e.code} != ${httpsCode} (${e.message})`);
  if (code) assert.strictEqual((e.details || {}).code, code);
  return true;
};

/** Eski (migratsiyagacha) format: xom ID, keyVersion yo'q, xom fingerprint. */
async function seedLegacyBound(phone, raw, fp = FP(), role = 'user') {
  await db.doc(`users/${phone}`).set({ role, name: 'Test', phone, bonusBalance: 100000, birthDate: '1990-01-01' });
  await db.doc(`device_bindings/${raw}`).set({ phone, deviceFingerprintHash: raw, fingerprint: fp });
  await db.doc(`device_aliases/${phone}`).set({ phone, deviceFingerprintHash: raw });
  authUsers.set(`+${phone}`, { uid: `uid_${phone}`, phoneNumber: `+${phone}`, customClaims: {} });
}

/** Webhook'ni soxta req/res bilan chaqirish (wallet_bot_review_cf.test.js namunasi). */
async function hook(body) {
  const headers = { 'x-telegram-bot-api-secret-token': process.env.TELEGRAM_WALLET_WEBHOOK_SECRET };
  const req = { method: 'POST', query: {}, get: (h) => headers[h.toLowerCase()], body };
  const res = { code: 0, body: '', status(c) { this.code = c; return this; }, send(b) { this.body = b; return this; } };
  await fns.telegramWalletBotWebhook(req, res);
  return res;
}
const contactMsg = (fromId, contact) => ({ message: { chat: { id: fromId }, from: { id: fromId, username: `u${fromId}` }, contact } });
const lastSentText = () => (sent.length ? String((sent[sent.length - 1].body || {}).text || '') : '');

async function main() {
  await clearEmulator();
  await db.doc('users/998900000001').set({ role: 'admin', name: 'Admin' });
  await db.doc('users/998900000002').set({ role: 'superadmin', name: 'Super' });
  await db.doc('users/998900000004').set({ role: 'dispatcher', name: 'Disp' });
  const ADMIN = '998900000001';
  const DISP = '998900000004';

  // ── Kalitlar ────────────────────────────────────────────────────────────
  await check('C1 yangi raqam + yangi qurilma: bog\'lanish KALIT ID\'da, xom ID\'da hujjat yo\'q, FID himoyalangan, phoneVerified:false', async () => {
    const N = '998921000001';
    const raw = H('1');
    const key = K.bindingKeyOf(raw);
    const r = await check_({ phone: N, deviceFingerprintHash: raw, fingerprint: FP() });
    assert.strictEqual(r.status, 'trusted_device');
    assert.ok(r.customToken);
    assert.strictEqual(r.firstBind, true);
    assert.strictEqual(r.phoneVerified, false);
    assert.strictEqual(await get(`device_bindings/${raw}`), undefined, 'xom ID\'da hujjat yo\'q');
    const b = await get(`device_bindings/${key}`);
    assert.strictEqual(b.phone, N);
    assert.strictEqual(b.keyVersion, 2);
    assert.strictEqual(b.deviceFingerprintHash, key);
    assert.match(b.fingerprint.firebaseInstallationId, /^h1:/);
    assert.match(b.fingerprint.ssaid, /^h1:/);
    assert.ok(!JSON.stringify(b).includes(raw) && !JSON.stringify(b).includes('fid_install_0001'));
    const a = await get(`device_aliases/${N}`);
    assert.strictEqual(a.deviceFingerprintHash, key);
    assert.strictEqual(a.keyVersion, 2);
    // Qayta kirish — o'sha qurilma (xom hash) bilan token.
    const again = await check_({ phone: N, deviceFingerprintHash: raw, fingerprint: FP() });
    assert.strictEqual(again.status, 'trusted_device');
    assert.ok(again.customToken);
  });

  await check('C2 SIZIB CHIQQAN saqlangan ID (kalit) bilan token OLIB BO\'LMAYDI (eski kodda ID = xom hash → token berilardi)', async () => {
    const N = '998921000001';
    const leakedStoredId = (await db.collection('device_aliases').doc(N).get()).data().deviceFingerprintHash;
    const r = await check_({ phone: N, deviceFingerprintHash: leakedStoredId, fingerprint: FP({ firebaseInstallationId: 'fid_attacker_77', ssaid: 'ss_attacker_77' }) });
    assert.notStrictEqual(r.status, 'trusted_device');
    assert.strictEqual(r.customToken, undefined);
  });

  await check('C3 ESKI (xom ID\'li) bog\'lanish o\'tish davrida taniladi: token; birinchi murojaatda hujjat + alias + da\'vo KALITga ko\'chadi', async () => {
    const L = '998921000002';
    const raw = H('2');
    const key = K.bindingKeyOf(raw);
    await seedLegacyBound(L, raw);
    await db.doc(`incentive_device_claims/relative_link_${raw}`).set({ programId: 'relative_link', personKey: L });
    const r = await check_({ phone: L, deviceFingerprintHash: raw, fingerprint: FP() });
    assert.strictEqual(r.status, 'trusted_device');
    assert.ok(r.customToken);
    assert.strictEqual(await get(`device_bindings/${raw}`), undefined, 'xom ID o\'chdi');
    const b = await get(`device_bindings/${key}`);
    assert.strictEqual(b.phone, L);
    assert.strictEqual(b.keyVersion, 2);
    assert.match(b.fingerprint.firebaseInstallationId, /^h1:/);
    assert.deepStrictEqual([(await get(`device_aliases/${L}`)).deviceFingerprintHash, (await get(`device_aliases/${L}`)).keyVersion], [key, 2]);
    assert.strictEqual(await get(`incentive_device_claims/relative_link_${raw}`), undefined);
    assert.strictEqual((await get(`incentive_device_claims/relative_link_${key}`)).personKey, L);
    const s = await fns.createPhoneSession.run({ phone: L, deviceFingerprintHash: raw }, anon());
    assert.ok(s.customToken, 'createPhoneSession — kalit hujjati bilan');
  });

  await check('C4 bayroq legacyRawKeysAccepted=false — eski xom ID\'li hujjat O\'QILMAYDI (token yo\'q); true — taniladi', async () => {
    const L = '998921000012';
    const raw = H('c');
    await db.doc(`users/${L}`).set({ role: 'user', name: 'Legacy NoAlias', phone: L });
    await db.doc(`device_bindings/${raw}`).set({ phone: L, deviceFingerprintHash: raw, fingerprint: FP({ firebaseInstallationId: 'fid_c4_0000001' }) });
    authUsers.set(`+${L}`, { uid: `uid_${L}`, phoneNumber: `+${L}`, customClaims: {} });
    await db.doc('settings/device_security').set({ legacyRawKeysAccepted: false });
    try {
      const r = await check_({ phone: L, deviceFingerprintHash: raw, fingerprint: FP({ firebaseInstallationId: 'fid_c4_0000001' }) });
      assert.notStrictEqual(r.status, 'trusted_device');
      assert.strictEqual(r.customToken, undefined);
      await assert.rejects(fns.createPhoneSession.run({ phone: L, deviceFingerprintHash: raw }, anon()), expectCode('failed-precondition'));
      assert.ok(await get(`device_bindings/${raw}`), 'bayroq yopiq — eski hujjatga tegilmaydi');
    } finally {
      await db.doc('settings/device_security').delete();
    }
    const ok = await check_({ phone: L, deviceFingerprintHash: raw, fingerprint: FP({ firebaseInstallationId: 'fid_c4_0000001' }) });
    assert.strictEqual(ok.status, 'trusted_device');
  });

  await check('C5 KALITni xom hash sifatida yuborish: v2 hujjat «eski» deb qabul QILINMAYDI', async () => {
    const N = '998921000003';
    const raw = H('3');
    await check_({ phone: N, deviceFingerprintHash: raw, fingerprint: FP({ firebaseInstallationId: 'fid_c5_000001' }) });
    const key = K.bindingKeyOf(raw);
    const r = await fns.createPhoneSession.run({ phone: N, deviceFingerprintHash: key }, anon()).catch((e) => e);
    assert.ok(r instanceof Error, 'createPhoneSession kalit bilan token bermaydi');
    const c = await check_({ phone: N, deviceFingerprintHash: key, fingerprint: FP({ firebaseInstallationId: 'fid_c5_attack1', ssaid: 'ss_c5_attack1' }) });
    assert.strictEqual(c.customToken, undefined);
  });

  await check('C6 REPLAY: binding\'dagi himoyalangan izni (ssaid/FID) nusxalab yuborgan begona qurilma — reinstall/drift yo\'q', async () => {
    const N = '998921000001';
    const key = K.bindingKeyOf(H('1'));
    const stored = (await get(`device_bindings/${key}`)).fingerprint;
    const r = await check_({ phone: N, deviceFingerprintHash: H('9'), fingerprint: { ...stored } });
    assert.strictEqual(r.status, 'phone_bound_other_device');
    assert.strictEqual(r.customToken, undefined);
    assert.strictEqual((await get(`device_aliases/${N}`)).deviceFingerprintHash, key, 'alias o\'zgarmadi');
  });

  await check('C7 eski bog\'lanish + o\'sha telefon qayta o\'rnatildi (xom ssaid teng): yangi qurilma KALITda, eski xom hujjat bo\'shatiladi', async () => {
    const R = '998921000004';
    const oldRaw = H('4');
    await seedLegacyBound(R, oldRaw, FP({ firebaseInstallationId: 'fid_old_00004', ssaid: 'ss_same_phone_4' }));
    const newRaw = H('5');
    const r = await check_({ phone: R, deviceFingerprintHash: newRaw, fingerprint: FP({ firebaseInstallationId: 'fid_new_00005', ssaid: 'ss_same_phone_4' }) });
    assert.strictEqual(r.status, 'trusted_device');
    assert.strictEqual(r.sameDeviceReinstall, true);
    const nk = K.bindingKeyOf(newRaw);
    assert.strictEqual((await get(`device_bindings/${nk}`)).phone, R);
    assert.strictEqual((await get(`device_aliases/${R}`)).deviceFingerprintHash, nk);
    assert.strictEqual((await get(`device_bindings/${oldRaw}`)).phone, '', 'eski qurilma bo\'shatildi');
    assert.strictEqual(await get(`device_bindings/${newRaw}`), undefined);
  });

  await check('C8 eski hujjatli qurilma qayta BOG\'LANSA (peer «Ҳа») — hujjat kalit ID\'ga ko\'chadi, xom ID o\'chadi', async () => {
    const A = '998921000006';
    const B = '998921000007';
    const devRaw = H('6');
    await seedLegacyBound(A, devRaw);
    // Qurilma A'dan B raqamiga «Бу сизми?» orqali o'tadi: B'ning bog'langan qurilmasi tasdiqlaydi.
    const bRaw = H('7');
    await seedLegacyBound(B, bRaw, FP({ firebaseInstallationId: 'fid_b_000007', ssaid: 'ss_b_phone_77' }));
    const req = await fns.requestDeviceTransfer.run({ phone: B, deviceFingerprintHash: devRaw, fingerprint: FP() }, anon()).catch((e) => e);
    // devRaw boshqa raqamga (A) bog'langan — so'rov yaratiladi (alias B → bRaw); kalitlar bilan yozilgan.
    assert.ok(!(req instanceof Error), String(req && req.message));
    const rq = await get(`device_transfer_requests/${req.requestId}`);
    assert.strictEqual(rq.keyVersion, 2);
    assert.strictEqual(rq.toHash, K.bindingKeyOf(devRaw));
    assert.strictEqual(rq.fromHash, K.bindingKeyOf(bRaw));
    assert.match(rq.toFingerprint.firebaseInstallationId, /^h1:/);
    const resp = await fns.respondDeviceTransfer.run({ requestId: req.requestId, approve: true, deviceFingerprintHash: bRaw, fingerprint: FP({ firebaseInstallationId: 'fid_b_000007', ssaid: 'ss_b_phone_77' }) }, ctxOf(B));
    assert.strictEqual(resp.status, 'approved');
    assert.strictEqual(await get(`device_bindings/${devRaw}`), undefined, 'xom ID o\'chdi');
    const moved = await get(`device_bindings/${K.bindingKeyOf(devRaw)}`);
    assert.strictEqual(moved.phone, B);
    assert.strictEqual(moved.keyVersion, 2);
    assert.strictEqual(await get(`device_aliases/${A}`), undefined, 'A alias o\'chdi (qurilma B ga o\'tdi)');
    const tok = await check_({ phone: B, deviceFingerprintHash: devRaw, fingerprint: FP() });
    assert.strictEqual(tok.status, 'trusted_device');
  });

  // ── Admin ro'yxati ──────────────────────────────────────────────────────
  await check('C9 adminListDeviceBindings: admin — niqoblangan (xom hash/FID yo\'q), eski qatorda ref:\'\'; dispetcher — rad; audit', async () => {
    const r = await fns.adminListDeviceBindings.run({}, ctxOf(ADMIN));
    assert.ok(r.items.length >= 3);
    const dump = JSON.stringify(r);
    assert.ok(!dump.includes(H('2')) && !dump.includes('fid_install_0001') && !dump.includes('ss_real_0001aa'), 'xom qiymat yo\'q');
    const legacyRow = r.items.find((i) => i.legacy);
    assert.ok(legacyRow && legacyRow.ref === '', 'eski qator — amal yo\'q');
    const v2Row = r.items.find((i) => !i.legacy && i.phone === '998921000001');
    assert.strictEqual(v2Row.ref, K.bindingKeyOf(H('1')));
    assert.strictEqual(v2Row.keyPrefix.length, 8);
    assert.strictEqual(v2Row.platform, 'android');
    assert.ok(r.legacyCount >= 1);
    await assert.rejects(fns.adminListDeviceBindings.run({}, ctxOf(DISP)), expectCode('permission-denied'));
    const audit = await db.collection('admin_audit').where('kind', '==', 'device_bindings_list').get();
    assert.ok(audit.size >= 1);
  });

  await check('C10 admin amallari: dispetcher endi qurilma bog\'lay olmaydi; admin — ref (kalit) bilan', async () => {
    const ref = K.bindingKeyOf(H('1'));
    await assert.rejects(fns.adminUnblockDeviceBinding.run({ deviceFingerprintHash: ref }, ctxOf(DISP)), expectCode('permission-denied'));
    const ok = await fns.adminUnblockDeviceBinding.run({ deviceFingerprintHash: ref }, ctxOf(ADMIN));
    assert.strictEqual(ok.ok, true);
    await assert.rejects(fns.adminUnblockDeviceBinding.run({ deviceFingerprintHash: H('e') }, ctxOf(ADMIN)), expectCode('not-found'));
    assert.strictEqual(await get(`device_bindings/${H('e')}`), undefined, 'bo\'sh hujjat yaratilmadi');
  });

  // ── Telegram kontakt ────────────────────────────────────────────────────
  const U = '998931000001';
  const TG = 70001;
  await db.doc(`users/${U}`).set({ role: 'user', name: 'Verify Me', phone: U, bonusBalance: 50000, birthDate: '1991-02-03' });

  await check('C11 bog\'lanmagan Telegram kontakt yuborsa — rad (TELEGRAM_NOT_LINKED), belgi yo\'q', async () => {
    await hook(contactMsg(TG, { user_id: TG, phone_number: `+${U}` }));
    assert.notStrictEqual((await get(`users/${U}`)).phoneVerified, true);
    assert.ok(lastSentText().includes('Аввал'), lastSentText());
  });

  await check('C12 createTelegramLinkCode(purpose: phone_verify) → /start link_<kod> → «Рақамни юбориш» (request_contact) tugmasi', async () => {
    const c = await fns.createTelegramLinkCode.run({ purpose: 'phone_verify' }, ctxOf(U));
    assert.strictEqual(c.purpose, 'phone_verify');
    assert.strictEqual((await get(`telegram_link_codes/${c.code}`)).purpose, 'phone_verify');
    sent.length = 0;
    await hook({ message: { chat: { id: TG }, from: { id: TG, username: 'v' }, text: `/start link_${c.code}` } });
    assert.strictEqual((await get(`telegram_links/${TG}`)).uid, U);
    const kb = sent.map((s) => s.body && s.body.reply_markup).find((m) => m && m.keyboard);
    assert.ok(kb && kb.keyboard[0][0].request_contact === true, 'request_contact tugmasi');
  });

  await check('C13 BOSHQANING kontakti (contact.user_id ≠ from.id) — rad', async () => {
    await hook(contactMsg(TG, { user_id: 99999, phone_number: `+${U}` }));
    assert.notStrictEqual((await get(`users/${U}`)).phoneVerified, true);
  });

  await check('C14 o\'z kontakti, lekin raqam AVA hisobiga mos emas — rad (PHONE_MISMATCH)', async () => {
    await hook(contactMsg(TG, { user_id: TG, phone_number: '+998937777777' }));
    assert.notStrictEqual((await get(`users/${U}`)).phoneVerified, true);
    const ev = await db.collection('phone_verification_events').where('errorCode', '==', 'PHONE_MISMATCH').get();
    assert.ok(ev.size >= 1);
  });

  await check('C15 o\'z kontakti + raqam mos → phoneVerified:true (metod, raqam, vaqt); takror — idempotent (yozuv yo\'q)', async () => {
    await hook(contactMsg(TG, { user_id: TG, phone_number: `+${U}` }));
    const u = await get(`users/${U}`);
    assert.strictEqual(u.phoneVerified, true);
    assert.strictEqual(u.phoneVerifiedMethod, 'telegram_contact');
    assert.strictEqual(u.phoneVerifiedPhone, U);
    assert.ok(u.phoneVerifiedAt);
    const at1 = u.phoneVerifiedAt.toMillis();
    const evBefore = (await db.collection('phone_verification_events').where('result', '==', 'verified').get()).size;
    await hook(contactMsg(TG, { user_id: TG, phone_number: U }));
    const u2 = await get(`users/${U}`);
    assert.strictEqual(u2.phoneVerifiedAt.toMillis(), at1, 'vaqt o\'zgarmadi');
    assert.strictEqual((await db.collection('phone_verification_events').where('result', '==', 'verified').get()).size, evBefore);
    const st = await fns.getMyPhoneVerification.run({}, ctxOf(U));
    assert.strictEqual(st.verified, true);
    assert.strictEqual(st.method, 'telegram_contact');
    assert.strictEqual(st.gateActive, false);
  });

  // ── Darvoza ─────────────────────────────────────────────────────────────
  const NV = '998931000002'; // tasdiqlanmagan
  await db.doc(`users/${NV}`).set({ role: 'user', name: 'Not Verified', phone: NV, bonusBalance: 50000, birthDate: '1990-05-05',
    carModel: 'Cobalt', carColor: 'oq', carPlate: '01A001AA', carSeats: 4 });
  await db.doc(`users/${U}`).set({ carModel: 'Nexia', carColor: 'qora', carPlate: '01B002BB', carSeats: 4 }, { merge: true });
  const withdraw = (who) => fns.requestWalletWithdraw.run({ amount: 1000, payoutCardNumber: '8600123412341234', payoutCardHolder: 'TEST USER' }, ctxOf(who));
  // f0f77d49 (ega 2026-12-06): car bonus sukut bo'yicha TO'XTATILGAN (carProfileBonusEnabled === true bo'lmasa
  // CAR_BONUS_PAUSED). Bu yerda telefon darvozasi sinaladi — bonus ataylab yoqiladi (rel/1207-srv birlashtirish).
  await db.doc('settings/oil_change').set({ carProfileBonusEnabled: true }, { merge: true });

  // «AVA оилавий бонус» (эга 2026-12-24 D4): эски машина-профил бонуси ДОИМИЙ ёпиқ (CAR_PROFILE_BONUS_RETIRED) — созлама ёқса ҳам,
  // телефон дарвозасидан ОЛДИН. Дарвоза бу ерда пул ечиш орқали синалади.
  const retired = (e) => { expectCode('failed-precondition', 'CAR_BONUS_PAUSED')(e); assert.strictEqual(e.details.reason, 'CAR_BONUS_RETIRED'); return true; };
  await check('C16 darvoza OFF (hujjat yo\'q): tasdiqlanmagan foydalanuvchi — yechish arizasi avvalgidek; car bonus — RETIRED', async () => {
    await assert.rejects(fns.claimCarProfileBonus.run({}, ctxOf(NV)), retired);
    const w = await withdraw(NV);
    assert.strictEqual(w.ok, true);
    await db.collection('wallet_withdraw_requests').doc(w.requestId).delete();
  });

  await db.doc('settings/phone_verification').set({ gateStage: 'public' });
  await check('C17 darvoza PUBLIC: tasdiqlanmagan — PHONE_NOT_VERIFIED (3 til, action), qoldiqni qaytarish matni lotincha', async () => {
    await assert.rejects(fns.claimCarProfileBonus.run({}, ctxOf(NV)), retired);
    await assert.rejects(withdraw(NV), (e) => {
      expectCode('failed-precondition', 'PHONE_NOT_VERIFIED')(e);
      assert.ok(e.details.messages.uz_Cyrl && e.details.messages.uz_Latn && e.details.messages.ru);
      assert.strictEqual(e.details.action, 'telegram_phone_verify');
      assert.ok(e.message.startsWith('Qoldiqni qaytariş'), e.message);
      assert.ok(!/[\u0400-\u04FF]/.test(e.message) && !/^(Avval|Yetarli)/.test(e.message), e.message);
      return true;
    });
    const st = await fns.getMyPhoneVerification.run({}, ctxOf(NV));
    assert.deepStrictEqual([st.verified, st.gateActive], [false, true]);
  });

  await check('C18 darvoza PUBLIC: tasdiqlangan — yechish o\'tadi; car bonus — RETIRED', async () => {
    await assert.rejects(fns.claimCarProfileBonus.run({}, ctxOf(U)), retired);
    const w = await withdraw(U);
    assert.strictEqual(w.ok, true);
  });

  await check('C19 bot /withdraw: tasdiqlanmagan (darvoza PUBLIC) — ariza YO\'Q, «Рақамни юбориш» so\'raladi', async () => {
    const TG2 = 70002;
    await db.doc(`telegram_links/${TG2}`).set({ uid: NV, status: 'active' });
    const before = (await db.collection('wallet_withdraw_requests').where('uid', '==', NV).get()).size;
    sent.length = 0;
    await hook({ message: { chat: { id: TG2 }, from: { id: TG2 }, text: '/withdraw 1000' } });
    assert.strictEqual((await db.collection('wallet_withdraw_requests').where('uid', '==', NV).get()).size, before);
    assert.ok(sent.some((s) => s.body && s.body.reply_markup && s.body.reply_markup.keyboard), 'kontakt tugmasi');
  });

  await check('C20 darvoza INTERNAL: faqat testerIds\'ga qo\'llanadi', async () => {
    await db.doc('settings/phone_verification').set({ gateStage: 'internal', testerIds: ['998939999999'] });
    const w = await withdraw(NV);
    assert.strictEqual(w.ok, true, 'tester emas — darvoza qo\'llanmaydi');
    await db.collection('wallet_withdraw_requests').doc(w.requestId).delete();
  });
  await db.doc('settings/phone_verification').delete();
  await db.doc('settings/oil_change').delete();

  const failed = results.filter((r) => !r).length;
  console.log(`\n${results.length - failed}/${results.length} phone-verify/device-keys CF checks passed.`);
  if (failed) process.exitCode = 1;
}

main().then(() => process.exit(process.exitCode || 0)).catch((e) => { console.error('FATAL', e); process.exit(1); });
