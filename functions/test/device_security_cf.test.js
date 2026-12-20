/**
 * Qurilma xavfsizligi (ega 2026-11-28) — Cloud Functions, Firestore emulator + soxta Auth.
 *
 *   firebase emulators:exec --only firestore --project demo-devsec "node test/device_security_cf.test.js"
 *
 * Tekshiradi: tasdiqsiz token yo'q (autoApprove sozlamasi e'tiborsiz), Ҳа/Йўқ yo'llari, 24 s blok,
 * sessiyalar bekor, admin ko'rigi, imtiyozli raqamlar, rate limit, 24 s pul chiqimi bloki (har bir
 * chiqim funksiyasi), yopilgan endpoint'lar, audit.
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-devsec';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index');
const admin = require('firebase-admin');

const db = admin.firestore();

// ── Soxta Firebase Auth (emulator'siz) ──────────────────────────────────
const authUsers = new Map(); // e164 -> {uid, phoneNumber, customClaims}
const revoked = [];
const fakeAuth = {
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
  async revokeRefreshTokens(uid) { revoked.push(uid); },
};
// `admin.auth()` bir xil Auth nusxasini qaytaradi — metodlarni nusxaning o'zida almashtiramiz.
Object.assign(admin.auth(), fakeAuth);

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
// 2026-12-06 (ega, «розиман» b): saqlash ID'si = KALIT (sha256), xom hash saqlanmaydi; eski (xom ID'li) hujjat
// birinchi murojaatda kalitga ko'chadi. Testlar qurilmani XOM hash bilan chaqiradi, saqlanganini kalit bilan tekshiradi.
const deviceKeys = require('../device_binding_keys');
const KEY = (raw) => deviceKeys.bindingKeyOf(raw);
/** Bog'lanish hujjati: kalit ID (yangi/ko'chgan) yoki hali ko'chmagan eski xom ID. */
const binding = async (raw) => (await get(`device_bindings/${KEY(raw)}`)) || (await get(`device_bindings/${raw}`));
/** Alias qaysi qurilmani (kalit) ko'rsatadi — eski (xom) yoki yangi (kalit) ko'rinishdan. */
const aliasKey = async (phone) => {
  const a = await get(`device_aliases/${phone}`);
  if (!a) return undefined;
  return a.keyVersion === 2 ? a.deviceFingerprintHash : KEY(a.deviceFingerprintHash);
};
let ipSeq = 0;
const anon = () => ({ rawRequest: { headers: { 'x-forwarded-for': `10.0.0.${(ipSeq += 1)}` }, ip: '127.0.0.1' } });
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } }, rawRequest: { headers: {} } });
// `ssaid` = haqiqiy ANDROID_ID (APK 135+, 2026-12-03). Testlarda qurilma kimligi `androidId` bilan
// berilgan — ssaid undan hosil qilinadi (aniq berilmasa); `androidId` o'zi endi Build.ID ma'nosida.
const FP = (over = {}) => {
  const f = {
    platform: 'android', androidId: 'andr0id0001', firebaseInstallationId: 'fid_install_0001',
    hardwareId: 'SER1', model: 'SM-A515F', brand: 'samsung', device: 'a51', product: 'a51', fingerprint: 'os-1',
    ...over,
  };
  if (!('ssaid' in over)) f.ssaid = f.androidId ? `ss_${f.androidId}` : '';
  return f;
};
const check_ = (data, ctx) => fns.checkDeviceBinding.run(data, ctx || anon());
const events = async (phone) => (await db.collection('device_binding_events').where('phone', '==', phone).get())
  .docs.map((d) => d.data());
const expectCode = (httpsCode, code) => (e) => {
  assert.strictEqual(e.code, httpsCode, `${e.code} != ${httpsCode} (${e.message})`);
  if (code) assert.strictEqual((e.details || {}).code, code);
  return true;
};

/** Raqam + bog'langan qurilma + Auth foydalanuvchisi (ilgari kirgan hisob). */
async function seedBound(phone, hash, fp = FP(), role = 'user', extra = {}) {
  await db.doc(`users/${phone}`).set({ role, name: 'Test User', bonusBalance: 100000, ...extra });
  await db.doc(`device_bindings/${hash}`).set({ phone, deviceFingerprintHash: hash, fingerprint: fp });
  await db.doc(`device_aliases/${phone}`).set({ phone, deviceFingerprintHash: hash });
  authUsers.set(`+${phone}`, { uid: `uid_${phone}`, phoneNumber: `+${phone}`, customClaims: {} });
}

async function main() {
  await clearEmulator();
  await db.doc('settings/app').set({ deviceBindingAutoApprove: true }); // prod holati — e'tiborsiz bo'lishi kerak
  await db.doc('users/998900000001').set({ role: 'admin', name: 'Admin' });
  await db.doc('users/998900000002').set({ role: 'superadmin', name: 'Super' });
  await db.doc('users/998900000003').set({ role: 'finance', name: 'Fin' });
  const ADMIN = '998900000001';
  const SUPER = '998900000002';
  const FIN = '998900000003';

  // ── Tasdiqsiz token yo'q ───────────────────────────────────────────────
  await check('K1 autoApprove=true + raqam boshqa qurilmada → phone_bound_other_device, token YO\'Q, alias o\'zgarmaydi', async () => {
    const A = '998911000001';
    await seedBound(A, H('a'));
    const r = await check_({ phone: A, deviceFingerprintHash: H('b'), fingerprint: FP({ firebaseInstallationId: 'fid_attacker_99', androidId: 'x99999999' }) });
    assert.strictEqual(r.status, 'phone_bound_other_device');
    assert.strictEqual(r.customToken, undefined);
    assert.strictEqual(r.selfServeAvailable, true);
    assert.strictEqual(r.adminReviewAvailable, true);
    assert.strictEqual(await aliasKey(A), KEY(H('a')));
    assert.strictEqual(await binding(H('b')), undefined);
    const ev = await events(A);
    assert.ok(ev.some((e) => e.action === 'attempt_new_device' && e.hashPrefix === KEY(H('b')).slice(0, 12)));
    const news = await db.collection('admin_news').where('targetUserId', '==', A).get();
    assert.ok(news.docs.some((d) => d.data().source === 'device_security' && d.data().i18n.ru), 'urinish haqida xabar (3 til)');
  });

  await check('K2 autoApprove=true + qurilma boshqa raqamga bog\'langan → device_bound_other_phone, qayta bog\'lanmaydi', async () => {
    const A = '998911000002';
    const B = '998911000003';
    await seedBound(A, H('c'));
    const r = await check_({ phone: B, deviceFingerprintHash: H('c'), fingerprint: FP() });
    assert.strictEqual(r.status, 'device_bound_other_phone');
    assert.strictEqual(r.customToken, undefined);
    assert.strictEqual((await binding(H('c'))).phone, A);
  });

  await check('K3 yangi raqam + yangi qurilma → birinchi bog\'lash + token, audit first_bind', async () => {
    const N = '998911000004';
    const r = await check_({ phone: N, deviceFingerprintHash: H('d'), fingerprint: FP() });
    assert.strictEqual(r.status, 'trusted_device');
    assert.ok(r.customToken);
    assert.strictEqual(await aliasKey(N), KEY(H('d')));
    assert.ok((await events(N)).some((e) => e.action === 'first_bind' && e.method === 'fingerprint_first_bind'));
  });

  await check('K4 hisob bor (users), alias yo\'q → admin ko\'rigi kerak, token YO\'Q, bog\'lanmaydi', async () => {
    const U = '998911000005';
    await db.doc(`users/${U}`).set({ role: 'user', name: 'Old' });
    const r = await check_({ phone: U, deviceFingerprintHash: H('e'), fingerprint: FP() });
    assert.strictEqual(r.status, 'phone_bound_other_device');
    assert.strictEqual(r.reason, 'account_unbound');
    assert.strictEqual(r.selfServeAvailable, false);
    assert.strictEqual(r.adminReviewAvailable, true);
    assert.strictEqual(r.customToken, undefined);
    assert.strictEqual(await get(`device_aliases/${U}`), undefined);
  });

  await check('K4b faqat Auth foydalanuvchisi bor (users yo\'q) → ham admin ko\'rigi', async () => {
    const U = '998911000006';
    authUsers.set(`+${U}`, { uid: `uid_${U}`, phoneNumber: `+${U}`, customClaims: {} });
    const r = await check_({ phone: U, deviceFingerprintHash: H('f'), fingerprint: FP() });
    assert.strictEqual(r.reason, 'account_unbound');
    assert.strictEqual(r.customToken, undefined);
  });

  await check('K5 bir xil o\'rnatma (OS yangilanishi) → token; admin raqamida sameInstall — YO\'Q (o\'sha telefon bo\'lsa ham boshqa model yozuvi bilan)', async () => {
    const A = '998911000007';
    await seedBound(A, H('1'), FP({ firebaseInstallationId: 'fid_drift_00007', androidId: 'andr_drift_07' }));
    const r = await check_({ phone: A, deviceFingerprintHash: H('2'), fingerprint: FP({ firebaseInstallationId: 'fid_drift_00007', androidId: 'andr_drift_07', fingerprint: 'os-2' }) });
    assert.strictEqual(r.status, 'trusted_device');
    assert.ok(r.customToken);
    assert.strictEqual(await aliasKey(A), KEY(H('2')));
    assert.ok((await events(A)).some((e) => e.action === 'same_install_drift'));

    const P = '998911000008';
    // Admin raqami: sameInstall imtiyozlilarga qo'llanmaydi. 2026-11-28 dan o'sha telefon (androidId +
    // brand/model/device/product) qayta o'rnatishi admin raqamida ham avtomatik (K18) — bu yerda
    // saqlangan `product` boshqa, shuning uchun faqat sameInstall tekshiriladi.
    await seedBound(P, H('3'), FP({ firebaseInstallationId: 'fid_drift_00008', androidId: 'andr_drift_08', product: 'a51old' }), 'admin');
    const r2 = await check_({ phone: P, deviceFingerprintHash: H('4'), fingerprint: FP({ firebaseInstallationId: 'fid_drift_00008', androidId: 'andr_drift_08', fingerprint: 'os-2' }) });
    assert.strictEqual(r2.status, 'phone_bound_other_device');
    assert.strictEqual(r2.customToken, undefined);
  });

  // ── Rate limit ─────────────────────────────────────────────────────────
  await check('K6 rate limit: bir raqamga 5 urinish/soat, 6-chi DEVICE_BINDING_RATE_LIMITED (3 til); ishonchli qurilma cheklanmaydi', async () => {
    const A = '998911000009';
    await seedBound(A, H('5'));
    const hashes = ['6', '7', '8', '9', '0'].map(H);
    for (const h of hashes) {
      const r = await check_({ phone: A, deviceFingerprintHash: h, fingerprint: FP({ firebaseInstallationId: `fid_x_${h.slice(0, 6)}`, androidId: `andr_x_${h.slice(0, 6)}` }) });
      assert.strictEqual(r.status, 'phone_bound_other_device');
    }
    await assert.rejects(check_({ phone: A, deviceFingerprintHash: H('ab'), fingerprint: FP() }), (e) => {
      expectCode('resource-exhausted', 'DEVICE_BINDING_RATE_LIMITED')(e);
      assert.ok(e.details.retryAfterMs > 0);
      for (const l of ['uz_Cyrl', 'uz_Latn', 'ru']) assert.ok(e.details.messages[l]);
      return true;
    });
    const ok = await check_({ phone: A, deviceFingerprintHash: H('5'), fingerprint: FP() });
    assert.strictEqual(ok.status, 'trusted_device');
  });

  await check('K6b rate limit: bitta qurilmadan 5 xil raqam, 6-chi rad (qurilma kaliti)', async () => {
    const dev = H('cd');
    for (let i = 0; i < 5; i += 1) {
      const p = `99892200000${i}`;
      await db.doc(`users/${p}`).set({ role: 'user' });
      await check_({ phone: p, deviceFingerprintHash: dev, fingerprint: FP() });
    }
    await assert.rejects(check_({ phone: '998922000009', deviceFingerprintHash: dev, fingerprint: FP() }),
      expectCode('resource-exhausted', 'DEVICE_BINDING_RATE_LIMITED'));
  });

  // ── Peer «Бу сизми?» — Ҳа ──────────────────────────────────────────────
  const A = '998933000001';
  const OLD = H('e1');
  const NEW = H('e2');
  const OLD_FP = FP({ firebaseInstallationId: 'fid_peer_old_01', androidId: 'andr_peer_01' });
  await seedBound(A, OLD, OLD_FP);
  let reqId = '';

  await check('K7 peer: so\'rov → bog\'langan qurilma ro\'yxatida (qurilma, platforma) → Ҳа → ko\'chdi, 24 s cheklov, audit', async () => {
    const r = await fns.requestDeviceTransfer.run({ phone: A, deviceFingerprintHash: NEW, fingerprint: FP({ firebaseInstallationId: 'fid_peer_new_01', model: 'Redmi 12', brand: 'Xiaomi' }) }, anon());
    assert.strictEqual(r.status, 'pending');
    reqId = r.requestId;
    const news = await db.collection('admin_news').where('targetUserId', '==', A).where('source', '==', 'device_transfer').get();
    assert.ok(news.docs.some((d) => d.data().requestId === reqId && d.data().i18n.uz_Latn), '«Бу сизми?» xabari (3 til, requestId)');

    const list = await fns.listMyPendingDeviceTransfers.run({ deviceFingerprintHash: OLD }, ctxOf(A));
    const item = list.items.find((x) => x.requestId === reqId);
    assert.ok(item);
    assert.strictEqual(item.newDeviceLabel, 'Xiaomi Redmi 12');
    assert.strictEqual(item.platform, 'android');

    const wrong = await fns.listMyPendingDeviceTransfers.run({ deviceFingerprintHash: H('99') }, ctxOf(A));
    assert.strictEqual(wrong.items.length, 0, 'bog\'lanmagan qurilma ro\'yxatni ko\'rmaydi');
    await assert.rejects(fns.respondDeviceTransfer.run({ requestId: reqId, approve: true, deviceFingerprintHash: H('99') }, ctxOf(A)),
      expectCode('permission-denied', 'DEVICE_NOT_BOUND'));
    await assert.rejects(fns.respondDeviceTransfer.run({ requestId: reqId, approve: true, deviceFingerprintHash: OLD }, ctxOf('998933000099')),
      expectCode('permission-denied'));

    // Yangi qurilma tasdiqgacha token ololmaydi.
    await assert.rejects(fns.createPhoneSession.run({ phone: A, deviceFingerprintHash: NEW }, anon()), expectCode('failed-precondition'));

    const ok = await fns.respondDeviceTransfer.run({ requestId: reqId, approve: true, deviceFingerprintHash: OLD }, ctxOf(A));
    assert.strictEqual(ok.status, 'approved');
    assert.strictEqual(ok.limitedUntilMs, 0, 'эга 12-02: 24 с чеклов ҳамма учун бекор');
    assert.strictEqual(await aliasKey(A), KEY(NEW));
    assert.strictEqual((await binding(NEW)).verifiedMethod, 'peer_device_transfer');
    assert.strictEqual((await binding(OLD)).phone, '');
    assert.strictEqual(((await get(`users/${A}`)).security || {}).deviceTrustMode, undefined, 'эга 12-02: чеклов йўқ');
    const st = await fns.getDeviceTransferStatus.run({ phone: A, deviceFingerprintHash: NEW, requestId: reqId }, anon());
    assert.strictEqual(st.status, 'approved');
    const s = await fns.createPhoneSession.run({ phone: A, deviceFingerprintHash: NEW }, anon());
    assert.ok(s.customToken);
    const ev = await events(A);
    assert.ok(ev.some((e) => e.action === 'peer_requested'));
    assert.ok(ev.some((e) => e.action === 'peer_approved' && e.method === 'peer_device_transfer' && e.prevHashPrefix === KEY(OLD).slice(0, 12)));
  });

  await check('K7b qayta Ҳа (retry) — ikkinchi marta bog\'lamaydi (idempotent)', async () => {
    const before = (await events(A)).length;
    const again = await fns.respondDeviceTransfer.run({ requestId: reqId, approve: true, deviceFingerprintHash: NEW }, ctxOf(A));
    assert.strictEqual(again.status, 'approved');
    assert.strictEqual((await events(A)).length, before);
  });

  // ── Peer — Йўқ ─────────────────────────────────────────────────────────
  const BAD = H('e3');
  await check('K8 Йўқ → 24 s blok, sessiyalar bekor, admin xabari, audit; o\'sha qurilma kira olmaydi; bog\'langan qurilma jim qayta kiradi', async () => {
    const r = await fns.requestDeviceTransfer.run({ phone: A, deviceFingerprintHash: BAD, fingerprint: FP({ firebaseInstallationId: 'fid_bad_000001' }) }, anon());
    revoked.length = 0;
    const no = await fns.respondDeviceTransfer.run({ requestId: r.requestId, approve: false, deviceFingerprintHash: NEW }, ctxOf(A));
    assert.strictEqual(no.status, 'rejected');
    assert.strictEqual(no.sessionsRevoked, true);
    assert.ok(no.deniedUntilMs > Date.now() + 23 * 3600 * 1000);
    assert.deepStrictEqual(revoked, [`uid_${A}`]);
    assert.ok(await get(`device_binding_denials/${A}__${KEY(BAD)}`));
    const adminNews = await db.collection('admin_news').where('targetUserId', '==', ADMIN).where('source', '==', 'device_security_admin').get();
    assert.ok(adminNews.size >= 1, 'adminlarga xabar');
    assert.ok((await events(A)).some((e) => e.action === 'peer_rejected' && e.revoked === true));

    const blocked = await check_({ phone: A, deviceFingerprintHash: BAD, fingerprint: FP() });
    assert.strictEqual(blocked.status, 'blocked');
    assert.strictEqual(blocked.code, 'DEVICE_DENIED_24H');
    assert.strictEqual(blocked.customToken, undefined);
    await assert.rejects(fns.requestDeviceTransfer.run({ phone: A, deviceFingerprintHash: BAD, fingerprint: FP() }, anon()),
      expectCode('failed-precondition', 'DEVICE_DENIED_24H'));
    await assert.rejects(fns.requestDeviceAdminReview.run({ phone: A, deviceFingerprintHash: BAD, fingerprint: FP() }, anon()),
      expectCode('failed-precondition', 'DEVICE_DENIED_24H'));

    // Bog'langan qurilma (NEW) token bekor qilingach o'z bog'lanishi bilan jim qayta kiradi.
    const relogin = await check_({ phone: A, deviceFingerprintHash: NEW, fingerprint: FP() });
    assert.strictEqual(relogin.status, 'trusted_device');
    assert.ok(relogin.customToken);
  });

  await check('K9 siljigan hash\'li bog\'langan qurilma (yangi klient, fingerprint bilan) ko\'radi va javob beradi; eski klient (faqat hash) — yo\'q', async () => {
    const P = '998933000002';
    const P_OLD = H('f1');
    const P_FP = FP({ firebaseInstallationId: 'fid_p_drift_002', androidId: 'andr_p_02' });
    await seedBound(P, P_OLD, P_FP);
    const r = await fns.requestDeviceTransfer.run({ phone: P, deviceFingerprintHash: H('f2'), fingerprint: FP({ firebaseInstallationId: 'fid_p_new_0002' }) }, anon());
    const drifted = H('f3');
    const oldClient = await fns.listMyPendingDeviceTransfers.run({ deviceFingerprintHash: drifted }, ctxOf(P));
    assert.strictEqual(oldClient.items.length, 0);
    const newClient = await fns.listMyPendingDeviceTransfers.run({ deviceFingerprintHash: drifted, fingerprint: { ...P_FP, fingerprint: 'os-9' } }, ctxOf(P));
    assert.strictEqual(newClient.items.length, 1);
    const no = await fns.respondDeviceTransfer.run({ requestId: r.requestId, approve: false, deviceFingerprintHash: drifted, fingerprint: { ...P_FP, fingerprint: 'os-9' } }, ctxOf(P));
    assert.strictEqual(no.status, 'rejected');
    // alias joriy (siljigan) hash'ga tuzatildi → jim qayta kirish ishonchli
    assert.strictEqual(await aliasKey(P), KEY(drifted));
    const relogin = await check_({ phone: P, deviceFingerprintHash: drifted, fingerprint: P_FP });
    assert.strictEqual(relogin.status, 'trusted_device');
  });

  // ── Admin ko'rigi («Эски телефоним йўқ») ───────────────────────────────
  await check('K10 admin ko\'rigi: so\'rov (idempotent) → ro\'yxat (admin) → tasdiq → bog\'landi, 24 s cheklov, admin_audit', async () => {
    const U = '998944000001';
    await db.doc(`users/${U}`).set({ role: 'user', name: 'Lost Phone' });
    const dev = H('a1');
    const r = await fns.requestDeviceAdminReview.run({ phone: U, deviceFingerprintHash: dev, fingerprint: FP({ firebaseInstallationId: 'fid_rev_000001' }), note: 'telefonim o\'g\'irlandi' }, anon());
    assert.strictEqual(r.status, 'pending');
    assert.strictEqual(r.channel, 'admin_review');
    const again = await fns.requestDeviceAdminReview.run({ phone: U, deviceFingerprintHash: dev, fingerprint: FP() }, anon());
    assert.strictEqual(again.requestId, r.requestId);
    await assert.rejects(fns.adminListDeviceApprovals.run({}, ctxOf(U)), expectCode('permission-denied'));
    await assert.rejects(fns.adminListDeviceApprovals.run({}, ctxOf(FIN)), expectCode('permission-denied'));
    const list = await fns.adminListDeviceApprovals.run({}, ctxOf(ADMIN));
    const it = list.items.find((x) => x.requestId === r.requestId);
    assert.ok(it);
    assert.strictEqual(it.canDecide, true);
    assert.strictEqual(it.note, 'telefonim o\'g\'irlandi');
    assert.strictEqual(it.name, 'Lost Phone');
    const ok = await fns.adminDecideDeviceApproval.run({ requestId: r.requestId, approve: true, identityCheck: 'pasport ko\'rildi' }, ctxOf(ADMIN));
    assert.strictEqual(ok.status, 'approved');
    assert.strictEqual(await aliasKey(U), KEY(dev));
    assert.strictEqual(((await get(`users/${U}`)).security || {}).deviceTrustMode, undefined, 'эга 12-02: чеклов йўқ');
    const audit = await db.collection('admin_audit').where('requestId', '==', r.requestId).get();
    assert.strictEqual(audit.docs[0].data().kind, 'device_approval_approved');
    assert.strictEqual(audit.docs[0].data().identityCheck, 'pasport ko\'rildi');
    assert.ok((await events(U)).some((e) => e.action === 'admin_approved' && e.actor === `admin:${ADMIN}`));
    const st = await fns.getDeviceTransferStatus.run({ phone: U, deviceFingerprintHash: dev, requestId: r.requestId }, anon());
    assert.strictEqual(st.status, 'approved');
    await assert.rejects(fns.adminDecideDeviceApproval.run({ requestId: r.requestId, approve: true }, ctxOf(ADMIN)),
      expectCode('failed-precondition', 'REQUEST_NOT_PENDING'));
  });

  await check('K11 admin raqami: admin tasdiqlay olmaydi (ADMIN_TARGET_NEEDS_SUPERADMIN), superadmin — ha; eski admin tugmasi ham', async () => {
    const P = '998944000002';
    await seedBound(P, H('b1'), FP(), 'dispatcher');
    const r = await fns.requestDeviceAdminReview.run({ phone: P, deviceFingerprintHash: H('b2'), fingerprint: FP({ firebaseInstallationId: 'fid_priv_00002' }) }, anon());
    const list = await fns.adminListDeviceApprovals.run({}, ctxOf(ADMIN));
    const it = list.items.find((x) => x.requestId === r.requestId);
    assert.strictEqual(it.privileged, true);
    assert.strictEqual(it.canDecide, false);
    await assert.rejects(fns.adminDecideDeviceApproval.run({ requestId: r.requestId, approve: true }, ctxOf(ADMIN)),
      expectCode('permission-denied', 'ADMIN_TARGET_NEEDS_SUPERADMIN'));
    await assert.rejects(fns.adminManualApproveDeviceBinding.run({ phone: P, deviceFingerprintHash: H('b3') }, ctxOf(ADMIN)),
      expectCode('permission-denied', 'ADMIN_TARGET_NEEDS_SUPERADMIN'));
    const ok = await fns.adminDecideDeviceApproval.run({ requestId: r.requestId, approve: true }, ctxOf(SUPER));
    assert.strictEqual(ok.status, 'approved');
  });

  await check('K12 admin rad etadi → rejected + audit, bog\'lanmaydi', async () => {
    const U = '998944000003';
    await db.doc(`users/${U}`).set({ role: 'user' });
    const r = await fns.requestDeviceAdminReview.run({ phone: U, deviceFingerprintHash: H('c1'), fingerprint: FP() }, anon());
    const no = await fns.adminDecideDeviceApproval.run({ requestId: r.requestId, approve: false, note: 'shubhali' }, ctxOf(ADMIN));
    assert.strictEqual(no.status, 'rejected');
    assert.strictEqual(await get(`device_aliases/${U}`), undefined);
    const audit = await db.collection('admin_audit').where('requestId', '==', r.requestId).get();
    assert.strictEqual(audit.docs[0].data().kind, 'device_approval_rejected');
  });

  await check('K12b bog\'langan qurilma admin ko\'rigi so\'rovini ham ko\'radi va «Йўқ» deya oladi', async () => {
    const P = '998944000004';
    await seedBound(P, H('d1'));
    const r = await fns.requestDeviceAdminReview.run({ phone: P, deviceFingerprintHash: H('d2'), fingerprint: FP({ firebaseInstallationId: 'fid_rv_000004' }) }, anon());
    const list = await fns.listMyPendingDeviceTransfers.run({ deviceFingerprintHash: H('d1') }, ctxOf(P));
    assert.ok(list.items.some((x) => x.requestId === r.requestId && x.channel === 'admin_review'));
    const no = await fns.respondDeviceTransfer.run({ requestId: r.requestId, approve: false, deviceFingerprintHash: H('d1') }, ctxOf(P));
    assert.strictEqual(no.status, 'rejected');
    // Egasi rad etgan qurilmani admin ham tasdiqlay olmaydi (24 s), rad etish — hal qilingan.
    await assert.rejects(fns.adminDecideDeviceApproval.run({ requestId: r.requestId, approve: true }, ctxOf(ADMIN)),
      expectCode('failed-precondition', 'DEVICE_DENIED_24H'));
    await assert.rejects(fns.adminDecideDeviceApproval.run({ requestId: r.requestId, approve: false }, ctxOf(ADMIN)),
      expectCode('failed-precondition', 'REQUEST_NOT_PENDING'));
  });

  await check('K16 eski APK (tugma yo\'q): muddati o\'tgan peer so\'rovni admin raqam bo\'yicha topib tasdiqlaydi; 72 soatdan eski — yo\'q', async () => {
    const P = '998944000005';
    await seedBound(P, H('e5'));
    const r = await fns.requestDeviceTransfer.run({ phone: P, deviceFingerprintHash: H('e6'), fingerprint: FP({ firebaseInstallationId: 'fid_oldapk_0005' }) }, anon());
    await db.doc(`device_transfer_requests/${r.requestId}`).set({
      status: 'expired', expiresAt: admin.firestore.Timestamp.fromMillis(Date.now() - 1000),
    }, { merge: true });
    const pendingOnly = await fns.adminListDeviceApprovals.run({}, ctxOf(ADMIN));
    assert.ok(!pendingOnly.items.some((x) => x.requestId === r.requestId), 'umumiy navbatda peer so\'rov yo\'q');
    const found = await fns.adminListDeviceApprovals.run({ phone: P }, ctxOf(ADMIN));
    const it = found.items.find((x) => x.requestId === r.requestId);
    assert.ok(it);
    assert.strictEqual(it.channel, 'old_device_push');
    assert.strictEqual(it.decidable, true);
    const ok = await fns.adminDecideDeviceApproval.run({ requestId: r.requestId, approve: true, identityCheck: 'qo\'ng\'iroq' }, ctxOf(ADMIN));
    assert.strictEqual(ok.status, 'approved');
    const relogin = await check_({ phone: P, deviceFingerprintHash: H('e6'), fingerprint: FP() });
    assert.strictEqual(relogin.status, 'trusted_device');

    const old = await fns.requestDeviceTransfer.run({ phone: P, deviceFingerprintHash: H('e7'), fingerprint: FP({ firebaseInstallationId: 'fid_oldapk_0007' }) }, anon());
    await db.doc(`device_transfer_requests/${old.requestId}`).set({
      status: 'expired', createdAt: admin.firestore.Timestamp.fromMillis(Date.now() - 73 * 3600 * 1000),
    }, { merge: true });
    await assert.rejects(fns.adminDecideDeviceApproval.run({ requestId: old.requestId, approve: true }, ctxOf(ADMIN)),
      expectCode('failed-precondition', 'REQUEST_NOT_PENDING'));
  });

  // ── 24 s pul chiqimi bloki ─────────────────────────────────────────────
  await check('K13 cheklangan hisob: requestPayout / confirmPayout / requestWalletWithdraw / adminReviewWalletWithdraw / walletToCash — device_trust_limited', async () => {
    const L = '998955000001';
    const until = admin.firestore.Timestamp.fromMillis(Date.now() + 3600 * 1000);
    await db.doc(`users/${L}`).set({
      role: 'user', name: 'Limited User', birthDate: '1990-01-01', payoutKycVerified: true, bonusBalance: 500000,
      security: { deviceTrustMode: 'limited', deviceTrustUntil: until },
    });
    const limited = (e) => {
      assert.strictEqual(e.code, 'failed-precondition', e.message);
      assert.strictEqual(e.details.code, 'device_trust_limited');
      return true;
    };
    // requestPayout — 17-band (ega 2026-11-28) bilan manbadan olib tashlandi: export yo'q, ariza yo'li yo'q.
    assert.strictEqual(Object.prototype.hasOwnProperty.call(fns, 'requestPayout'), false);
    await db.doc('payout_requests/k13_pr').set({ userPhone: L, amount: 10000, status: 'pending' });
    await assert.rejects(fns.confirmPayout.run({ requestId: 'k13_pr' }, ctxOf(FIN)), limited);
    assert.strictEqual((await get('payout_requests/k13_pr')).status, 'pending');
    await assert.rejects(fns.requestWalletWithdraw.run({ amount: 10000, payoutCardNumber: '8600123412341234', payoutCardHolder: 'TEST' }, ctxOf(L)), limited);
    await db.doc('wallet_withdraw_requests/k13_w').set({ uid: L, amount: 10000, status: 'pending', source: 'telegram' });
    await assert.rejects(fns.adminReviewWalletWithdraw.run({ requestId: 'k13_w', accept: true }, ctxOf(SUPER)), limited);
    assert.strictEqual((await get('wallet_withdraw_requests/k13_w')).status, 'pending');
    await assert.rejects(fns.walletToCash.run({ phone: L, amount: 10000, opId: 'k13_cash_1' }, ctxOf(FIN)), limited);
    assert.strictEqual((await get(`users/${L}`)).bonusBalance, 500000, 'balans o\'zgarmadi');
  });

  await check('K13b cheklov muddati o\'tgach — walletToCash ishlaydi (regression)', async () => {
    const L = '998955000002';
    await db.doc(`users/${L}`).set({
      role: 'user', name: 'Free', bonusBalance: 50000,
      security: { deviceTrustMode: 'limited', deviceTrustUntil: admin.firestore.Timestamp.fromMillis(Date.now() - 1000) },
    });
    await db.doc(`ledger_accounts/passenger_credit:${L}`).set({ balance: 50000 }, { merge: true });
    const r = await fns.walletToCash.run({ phone: L, amount: 1000, opId: 'k13b_cash_1' }, ctxOf(FIN)).catch((e) => e);
    if (r instanceof Error) assert.notStrictEqual((r.details || {}).code, 'device_trust_limited', r.message);
  });

  // ── Yopilgan endpoint'lar, sozlama auditi ──────────────────────────────
  await check('K14 pending-code endpoint\'lari ENDPOINT_RETIRED; trigger hech narsa yozmaydi', async () => {
    for (const n of ['requestPendingCode', 'getPendingCodeStatus', 'verifyPendingCodeAndRegister']) {
      await assert.rejects(fns[n].run({ phone: '998966000001', deviceFingerprintHash: H('aa'), code: '123456' }, anon()),
        expectCode('unimplemented', 'ENDPOINT_RETIRED'));
    }
    await db.doc('pending_codes/998966000001').set({ status: 'pending' });
    const snap = await db.doc('pending_codes/998966000001').get();
    const out = await fns.autoApprovePendingCode.run(snap, { params: { phone: '998966000001' } });
    assert.strictEqual(out, null);
    const after = await get('pending_codes/998966000001');
    assert.strictEqual(after.status, 'pending');
    assert.strictEqual(after.code, undefined);
  });

  await check('K15 adminSetDeviceBindingAutoApprove — audit + serverIgnored; sozlama baribir e\'tiborsiz', async () => {
    const r = await fns.adminSetDeviceBindingAutoApprove.run({ enabled: true }, ctxOf(ADMIN));
    assert.strictEqual(r.serverIgnored, true);
    const audit = await db.collection('admin_audit').where('kind', '==', 'device_auto_approve_setting').get();
    assert.ok(audit.size >= 1);
    const X = '998977000001';
    await seedBound(X, H('7a'));
    const att = await check_({ phone: X, deviceFingerprintHash: H('7b'), fingerprint: FP({ firebaseInstallationId: 'fid_k15_000001', androidId: 'andr_k15_other' }) });
    assert.strictEqual(att.customToken, undefined);
  });

  // ── O'sha telefon, ilova qayta o'rnatilgan (ega 2026-11-28) ───────────
  const REINSTALL_BODY = 'Илова шу телефонда қайта ўрнатилди. Сиз эмасмисиз? Операторга мурожаат қилинг.';
  const reinstallNews = async (p) => (await db.collection('admin_news').where('targetUserId', '==', p).get())
    .docs.map((d) => d.data()).filter((x) => x.body === REINSTALL_BODY);

  await check('K17 qayta o\'rnatish (yangi FID, androidId+model bir xil) → token, so\'rovsiz, 24 s cheklov YO\'Q, audit + xabar; eski so\'rovlar hal qilindi; takroriy chaqiruv idempotent', async () => {
    const R = '998988000001';
    const R_OLD = H('a11');
    const R_PREV = H('a13');
    const R_NEW = H('a12');
    const R_FP = FP({ androidId: 'andr_reinst_01', firebaseInstallationId: 'fid_reinst_old_1' });
    await seedBound(R, R_OLD, R_FP);
    // Eski server davrida qolgan so'rovlar: avvalgi o'rnatma (admin ko'rigi) va joriy o'rnatma (peer).
    const rv = await fns.requestDeviceAdminReview.run({ phone: R, deviceFingerprintHash: R_PREV, fingerprint: { ...R_FP, firebaseInstallationId: 'fid_reinst_prev_1' } }, anon());
    const pr = await fns.requestDeviceTransfer.run({ phone: R, deviceFingerprintHash: R_NEW, fingerprint: { ...R_FP, firebaseInstallationId: 'fid_reinst_new_1' } }, anon());
    // Begona qurilmaning pending so'rovi — tegilmasligi kerak.
    // (to'g'ridan-to'g'ri yoziladi: requestDeviceAdminReview shu raqamning boshqa admin so'rovini bekor qiladi)
    const otherRef = db.collection('device_transfer_requests').doc('k17_stranger');
    await otherRef.set({
      phone: R, fromHash: R_OLD, toHash: H('a14'), channel: 'admin_review', status: 'pending',
      toFingerprint: FP({ androidId: 'andr_stranger_1', firebaseInstallationId: 'fid_stranger_01' }),
      createdAt: admin.firestore.Timestamp.now(),
      expiresAt: admin.firestore.Timestamp.fromMillis(Date.now() + 72 * 3600 * 1000),
    });
    const other = { requestId: otherRef.id };
    assert.strictEqual(rv.status, 'pending');
    assert.strictEqual(pr.status, 'pending');

    const r = await check_({ phone: R, deviceFingerprintHash: R_NEW, fingerprint: { ...R_FP, firebaseInstallationId: 'fid_reinst_new_1', fingerprint: 'os-2' } });
    assert.strictEqual(r.status, 'trusted_device');
    assert.strictEqual(r.sameDeviceReinstall, true);
    assert.ok(r.customToken);
    assert.strictEqual(await aliasKey(R), KEY(R_NEW));
    assert.strictEqual((await binding(R_NEW)).verifiedMethod, 'same_device_reinstall');
    assert.strictEqual((await binding(R_OLD)).phone, '');
    const u = await get(`users/${R}`);
    assert.strictEqual((u.security || {}).deviceTrustMode, undefined, '24 s pul chiqimi bloki yo\'q');
    const ev = (await events(R)).filter((e) => e.action === 'same_device_reinstall');
    assert.strictEqual(ev.length, 1);
    assert.strictEqual(ev[0].method, 'same_device_reinstall');
    assert.strictEqual(ev[0].result, 'linked');
    assert.strictEqual(ev[0].prevHashPrefix, KEY(R_OLD).slice(0, 12));
    assert.strictEqual(ev[0].note, undefined);
    const news = await reinstallNews(R);
    assert.strictEqual(news.length, 1);
    assert.strictEqual(news[0].category, 'security');
    assert.strictEqual(news[0].i18n.uz_Latn.body, 'Ilova şu telefonda qayta örnatildi. Siz emasmisiz? Operatorga murojaat qiling.');
    assert.ok(news[0].i18n.ru.body);

    const peer = await get(`device_transfer_requests/${pr.requestId}`);
    assert.strictEqual(peer.status, 'approved');
    assert.strictEqual(peer.resolution, 'same_device_reinstall');
    const prev = await get(`device_transfer_requests/${rv.requestId}`);
    assert.strictEqual(prev.status, 'cancelled');
    assert.strictEqual(prev.resolution, 'same_device_reinstall');
    assert.strictEqual((await get(`device_transfer_requests/${other.requestId}`)).status, 'pending', 'begona qurilma so\'rovi qoladi');
    const st = await fns.getDeviceTransferStatus.run({ phone: R, deviceFingerprintHash: R_NEW, requestId: pr.requestId }, anon());
    assert.strictEqual(st.status, 'approved', 'kutayotgan ekran davom etadi');
    const q = await fns.adminListDeviceApprovals.run({}, ctxOf(ADMIN));
    assert.ok(!q.items.some((x) => x.requestId === rv.requestId), 'admin navbatida eskirgan so\'rov yo\'q');
    assert.ok(q.items.some((x) => x.requestId === other.requestId));
    await assert.rejects(fns.adminDecideDeviceApproval.run({ requestId: rv.requestId, approve: true }, ctxOf(ADMIN)),
      expectCode('failed-precondition', 'REQUEST_NOT_PENDING'));

    // Takroriy chaqiruv: ishonchli qurilma yo'li — yangi audit/xabar yo'q.
    const evCount = (await events(R)).length;
    const again = await check_({ phone: R, deviceFingerprintHash: R_NEW, fingerprint: { ...R_FP, firebaseInstallationId: 'fid_reinst_new_1' } });
    assert.strictEqual(again.status, 'trusted_device');
    assert.ok(again.customToken);
    assert.strictEqual((await events(R)).length, evCount);
    assert.strictEqual((await reinstallNews(R)).length, 1);
  });

  await check('K18 admin raqami (admin/superadmin) o\'sha telefonda qayta o\'rnatildi → ham bog\'landi, admin ko\'rigisiz, cheklovsiz', async () => {
    for (const [p, role, h1, h2] of [['998988000002', 'admin', 'a21', 'a22'], ['998988000003', 'superadmin', 'a23', 'a24']]) {
      const fp = FP({ androidId: `andr_adm_${p.slice(-2)}`, firebaseInstallationId: `fid_adm_old_${p.slice(-2)}` });
      await seedBound(p, H(h1), fp, role);
      const r = await check_({ phone: p, deviceFingerprintHash: H(h2), fingerprint: { ...fp, firebaseInstallationId: `fid_adm_new_${p.slice(-2)}` } });
      assert.strictEqual(r.status, 'trusted_device', role);
      assert.ok(r.customToken, role);
      assert.strictEqual(await aliasKey(p), KEY(H(h2)));
      assert.strictEqual(((await get(`users/${p}`)).security || {}).deviceTrustMode, undefined);
      const ev = (await events(p)).find((e) => e.action === 'same_device_reinstall');
      assert.ok(ev);
      assert.strictEqual(ev.note, 'privileged_phone');
    }
  });

  await check('K19 eski oqim o\'zgarmagan: boshqa androidId / boshqa model / bo\'sh androidId / web → phone_bound_other_device, token yo\'q', async () => {
    const cases = [
      ['998988000011', FP({ androidId: 'andr_case_11' }), (f) => ({ ...f, androidId: 'andr_case_99', ssaid: 'ss_andr_case_99' })],
      ['998988000012', FP({ androidId: 'andr_case_12' }), (f) => ({ ...f, model: 'SM-A525F' })],
      ['998988000013', FP({ androidId: '' }), (f) => ({ ...f })],
      ['998988000014', { platform: 'web', androidId: '', firebaseInstallationId: 'fid_web_case_14', hardwareId: '', model: 'Mozilla/5.0', brand: 'Google Inc.', device: 'chrome', product: 'Win32', fingerprint: 'uz' }, (f) => ({ ...f })],
    ];
    let i = 0;
    for (const [p, stored, mut] of cases) {
      i += 1;
      await seedBound(p, H(`a3${i}`), stored);
      const cur = { ...mut(stored), firebaseInstallationId: `fid_case_new_${i}0000` };
      const r = await check_({ phone: p, deviceFingerprintHash: H(`a4${i}`), fingerprint: cur });
      // Brauzer (ega 2026-12-01): «tasdiq kerak» o'rniga darhol «faqat QR».
      assert.strictEqual(r.status, cur.platform === 'web' ? 'web_qr_only' : 'phone_bound_other_device', p);
      assert.strictEqual(r.customToken, undefined, p);
      assert.strictEqual(await aliasKey(p), KEY(H(`a3${i}`)), p);
      assert.ok(!(await events(p)).some((e) => e.action === 'same_device_reinstall'), p);
      assert.strictEqual((await reinstallNews(p)).length, 0, p);
    }
  });

  await check('K20 «Йўқ» bloki: shu qurilma (rad etilgan hash ham, keyingi qayta o\'rnatish ham) → blocked DEVICE_DENIED_24H', async () => {
    const D = '998988000021';
    const fp = FP({ androidId: 'andr_denied_21', firebaseInstallationId: 'fid_denied_old1' });
    await seedBound(D, H('a51'), fp);
    const req = await fns.requestDeviceTransfer.run({ phone: D, deviceFingerprintHash: H('a52'), fingerprint: { ...fp, firebaseInstallationId: 'fid_denied_new1' } }, anon());
    const no = await fns.respondDeviceTransfer.run({ requestId: req.requestId, approve: false, deviceFingerprintHash: H('a51') }, ctxOf(D));
    assert.strictEqual(no.status, 'rejected');
    const b1 = await check_({ phone: D, deviceFingerprintHash: H('a52'), fingerprint: { ...fp, firebaseInstallationId: 'fid_denied_new1' } });
    assert.strictEqual(b1.status, 'blocked');
    assert.strictEqual(b1.code, 'DEVICE_DENIED_24H');
    assert.strictEqual(b1.customToken, undefined);
    const b2 = await check_({ phone: D, deviceFingerprintHash: H('a53'), fingerprint: { ...fp, firebaseInstallationId: 'fid_denied_new2' } });
    assert.strictEqual(b2.status, 'blocked', 'qayta o\'rnatib blokni chetlab bo\'lmaydi');
    assert.strictEqual(b2.code, 'DEVICE_DENIED_24H');
    assert.strictEqual(b2.customToken, undefined);
    assert.strictEqual(await aliasKey(D), KEY(H('a51')));
    assert.strictEqual((await reinstallNews(D)).length, 0);
  });

  // ── 2026-12-03: …6333 hodisasi (OS yangilanishi Build.ID ni o'zgartirdi) + Build.ID teshigi ─────────
  await check('K21 OS yangilanishi: o\'sha o\'rnatma (FID teng), «androidId» (Build.ID) o\'zgardi → token, so\'rovsiz', async () => {
    const O = '998988000031';
    const fp = FP({ androidId: 'UP1A.231005.007', firebaseInstallationId: 'fid_osupd_000031', ssaid: '' });
    await seedBound(O, H('a61'), fp);
    const r = await check_({ phone: O, deviceFingerprintHash: H('a62'), fingerprint: { ...fp, androidId: 'AP3A.240905.015', fingerprint: 'os-2' } });
    assert.strictEqual(r.status, 'trusted_device');
    assert.ok(r.customToken);
    assert.strictEqual(await aliasKey(O), KEY(H('a62')));
    assert.strictEqual((await binding(H('a62'))).verifiedMethod, 'same_install_drift');
  });

  await check('K22 teshik yopildi: bir xil model + proshivka (Build.ID teng), boshqa FID, ssaid yo\'q (eski APK/eski binding) → tasdiq kerak, token yo\'q', async () => {
    const T = '998988000032';
    const victim = FP({ androidId: 'AP3A.240905.015', firebaseInstallationId: 'fid_victim_00032', ssaid: '' });
    await seedBound(T, H('a63'), victim);
    const r = await check_({ phone: T, deviceFingerprintHash: H('a64'), fingerprint: { ...victim, firebaseInstallationId: 'fid_attack_00032' } });
    assert.strictEqual(r.status, 'phone_bound_other_device');
    assert.strictEqual(r.customToken, undefined);
    assert.strictEqual(await aliasKey(T), KEY(H('a63')));
    // yangi APK'dagi begona telefon (o'z ssaid'i bilan) — ham o'tmaydi
    const r2 = await check_({ phone: T, deviceFingerprintHash: H('a65'), fingerprint: { ...victim, firebaseInstallationId: 'fid_attack_00033', ssaid: 'ss_attacker_phone' } });
    assert.strictEqual(r2.status, 'phone_bound_other_device');
    assert.strictEqual(r2.customToken, undefined);
  });

  await check('K23 ssaid backfill: bog\'langan qurilma yangi APK bilan kirdi → binding fingerprint\'ga ssaid bir marta yoziladi; keyin qayta o\'rnatish taniladi', async () => {
    const B = '998988000033';
    const fp = FP({ androidId: 'AP3A.240905.015', firebaseInstallationId: 'fid_backfill_033', ssaid: '' });
    await seedBound(B, H('a66'), fp);
    const r = await check_({ phone: B, deviceFingerprintHash: H('a66'), fingerprint: { ...fp, ssaid: 'ss_real_b33_0001' } });
    assert.strictEqual(r.status, 'trusted_device');
    const stored = (await binding(H('a66'))).fingerprint;
    // 2026-12-06: sirlar saqlashda himoyalangan (h1:) — xom qiymat yozilmaydi.
    assert.strictEqual(stored.ssaid, deviceKeys.protectSecret('ssaid', 'ss_real_b33_0001'));
    assert.strictEqual(stored.firebaseInstallationId, deviceKeys.protectSecret('firebaseInstallationId', 'fid_backfill_033'), 'qolgan maydonlar saqlanadi (himoyalangan)');
    // ikkinchi kirish boshqa ssaid bilan — ustiga yozilmaydi
    await check_({ phone: B, deviceFingerprintHash: H('a66'), fingerprint: { ...fp, ssaid: 'ss_other_xxxxxxx' } });
    assert.strictEqual((await binding(H('a66'))).fingerprint.ssaid, deviceKeys.protectSecret('ssaid', 'ss_real_b33_0001'));
    // qayta o'rnatish (yangi FID, yangi Build.ID) — ssaid bilan taniladi
    const re = await check_({ phone: B, deviceFingerprintHash: H('a67'), fingerprint: { ...fp, androidId: 'BP1A.250305.019', firebaseInstallationId: 'fid_backfill_new', ssaid: 'ss_real_b33_0001' } });
    assert.strictEqual(re.status, 'trusted_device');
    assert.strictEqual(re.sameDeviceReinstall, true);
  });

  // ── 2026-12-04: «Қурилма тасдиқлари» Авто/Мануал («Фақат ўша модель», …7071 ҳодисаси) ─────────────
  const LEGACY = (fid) => FP({ androidId: 'AP3A.240905.015', firebaseInstallationId: fid, ssaid: '' });
  const setMode = (mode) => db.doc('settings/device_approval').set({ mode });

  await check('K24 Мануал (ҳужжат йўқ ёки manual): шу модель, эски боғланишда ssaid йўқ, янгида бор → тасдиқ керак', async () => {
    await db.doc('settings/device_approval').delete();
    const M = '998988000041';
    await seedBound(M, H('a71'), LEGACY('fid_m41_old_0001'));
    const fp = { ...LEGACY('fid_m41_new_0001'), ssaid: 'ss_real_m41_0001' };
    const r = await check_({ phone: M, deviceFingerprintHash: H('a72'), fingerprint: fp });
    assert.strictEqual(r.status, 'phone_bound_other_device');
    assert.strictEqual(r.customToken, undefined);
    await setMode('manual');
    const r2 = await check_({ phone: M, deviceFingerprintHash: H('a72'), fingerprint: fp });
    assert.strictEqual(r2.status, 'phone_bound_other_device');
    assert.strictEqual(await aliasKey(M), KEY(H('a71')));
  });

  await check('K25 Авто: шу модель + эски боғланиш (ssaid йўқ) + янгида ssaid → token, same_model_auto, сўров ёпилади, хабар', async () => {
    await setMode('auto');
    const A = '998988000042';
    await seedBound(A, H('a73'), LEGACY('fid_a42_old_0001'));
    const fp = { ...LEGACY('fid_a42_new_0001'), ssaid: 'ss_real_a42_0001' };
    const req = await db.collection('device_transfer_requests').add({
      phone: A, toHash: H('a74'), toFingerprint: fp, status: 'pending', channel: 'admin_review',
    });
    const r = await check_({ phone: A, deviceFingerprintHash: H('a74'), fingerprint: fp });
    assert.strictEqual(r.status, 'trusted_device', JSON.stringify(r));
    assert.ok(r.customToken);
    assert.strictEqual(await aliasKey(A), KEY(H('a74')));
    const b = await binding(H('a74'));
    assert.strictEqual(b.verifiedMethod, 'same_model_auto');
    assert.strictEqual(b.fingerprint.ssaid, deviceKeys.protectSecret('ssaid', 'ss_real_a42_0001'), 'кейинги қайта ўрнатиш қатъий қоида билан (ҳимояланган)');
    assert.ok((await events(A)).some((e) => e.action === 'same_model_auto' && e.prevHashPrefix === KEY(H('a73')).slice(0, 12)));
    const rq = await get(`device_transfer_requests/${req.id}`);
    assert.strictEqual(rq.status, 'approved');
    assert.strictEqual(rq.resolution, 'same_model_auto');
    const news = await db.collection('admin_news').where('targetUserId', '==', A).get();
    assert.ok(news.docs.some((d) => d.data().source === 'device_security'), 'ҳисоб эгасига хабар');
  });

  await check('K26 Авто (эга 2026-12-15): бошқа модель / янгида ssaid йўқ / бошқа ssaid — ўзи тасдиқланади (any_device_auto); 12-20: админ рақами ҳам авто; «Йўқ» блоки — қўлда', async () => {
    await setMode('auto');
    const cases = [
      ['998988000043', LEGACY('fid_b43_old_0001'), { ...LEGACY('fid_b43_new_0001'), ssaid: 'ss_real_b43_0001', model: 'SM-A556E' }],
      ['998988000044', LEGACY('fid_b44_old_0001'), { ...LEGACY('fid_b44_new_0001') }],
      ['998988000045', { ...LEGACY('fid_b45_old_0001'), ssaid: 'ss_real_b45_0001' }, { ...LEGACY('fid_b45_new_0001'), ssaid: 'ss_other_b45_001' }],
    ];
    let i = 0;
    for (const [p, stored, cur] of cases) {
      i += 1;
      await seedBound(p, H(`b${i}1`), stored);
      const req = await db.collection('device_transfer_requests').add({
        phone: p, toHash: H(`b${i}2`), toFingerprint: cur, status: 'pending', channel: 'admin_review',
      });
      const r = await check_({ phone: p, deviceFingerprintHash: H(`b${i}2`), fingerprint: cur });
      assert.strictEqual(r.status, 'trusted_device', `${p} ${JSON.stringify(r)}`);
      assert.ok(r.customToken, p);
      assert.strictEqual(await aliasKey(p), KEY(H(`b${i}2`)), p);
      assert.strictEqual((await binding(H(`b${i}2`))).verifiedMethod, 'any_device_auto', p);
      assert.ok((await events(p)).some((e) => e.action === 'any_device_auto'), p);
      const rq = await get(`device_transfer_requests/${req.id}`);
      assert.strictEqual(rq.status, 'approved', p);
      const news = (await db.collection('admin_news').where('targetUserId', '==', p).get()).docs.map((d) => d.data());
      assert.ok(news.some((n) => n.source === 'device_security' && !/24/.test(String(n.body || ''))), `${p}: «тасдиқланди» хабари, 24 с ёпиқ йўқ`);
    }
    // Боғланиши йўқ мавжуд ҳисоб (биринчи боғлаш эмас) — авто режимда ўзи тасдиқланади.
    const U = '998988000048';
    await db.doc(`users/${U}`).set({ phone: U, createdAt: admin.firestore.FieldValue.serverTimestamp() });
    const ru = await check_({ phone: U, deviceFingerprintHash: H('b61'), fingerprint: { ...LEGACY('fid_b48_new_0001'), ssaid: 'ss_real_b48_0001' } });
    assert.strictEqual(ru.status, 'trusted_device', JSON.stringify(ru));
    assert.strictEqual((await binding(H('b61'))).verifiedMethod, 'any_device_auto');
    const P = '998988000046';
    await seedBound(P, H('b41'), LEGACY('fid_b46_old_0001'), 'admin');
    const rp = await check_({ phone: P, deviceFingerprintHash: H('b42'), fingerprint: { ...LEGACY('fid_b46_new_0001'), ssaid: 'ss_real_b46_0001' } });
    // Эга 2026-12-20 («А»): авто режимда админ рақами ҳам ўзи тасдиқланади.
    assert.strictEqual(rp.status, 'trusted_device', `админ рақами авто режимда: ${JSON.stringify(rp)}`);
    assert.ok(rp.customToken);
    assert.strictEqual((await binding(H('b42'))).verifiedMethod, 'any_device_auto');
    const D = '998988000047';
    await seedBound(D, H('b51'), LEGACY('fid_b47_old_0001'));
    await db.collection('device_binding_denials').add({
      phone: D, requestId: 'rq_b47', blockedUntil: admin.firestore.Timestamp.fromMillis(Date.now() + 3600 * 1000),
    });
    const rd = await check_({ phone: D, deviceFingerprintHash: H('b52'), fingerprint: { ...LEGACY('fid_b47_new_0001'), ssaid: 'ss_real_b47_0001' } });
    assert.strictEqual(rd.status, 'phone_bound_other_device', 'эгаси «Йўқ» деган — қўлда');
    assert.strictEqual(await aliasKey(D), KEY(H('b51')));
    await setMode('manual');
  });

  await check('K27 adminGet/SetDeviceApprovalMode: рол, нотўғри қиймат, аудит, такрорий босиш', async () => {
    await db.doc('settings/device_approval').delete();
    await assert.rejects(fns.adminGetDeviceApprovalMode.run({}, ctxOf(FIN)), (e) => e.code === 'permission-denied');
    await assert.rejects(fns.adminSetDeviceApprovalMode.run({ mode: 'auto' }, ctxOf(FIN)), (e) => e.code === 'permission-denied');
    assert.strictEqual((await fns.adminGetDeviceApprovalMode.run({}, ctxOf(ADMIN))).mode, 'manual', 'сукут');
    await assert.rejects(fns.adminSetDeviceApprovalMode.run({ mode: 'all' }, ctxOf(ADMIN)), (e) => e.code === 'invalid-argument');
    const on = await fns.adminSetDeviceApprovalMode.run({ mode: 'auto' }, ctxOf(ADMIN));
    assert.deepStrictEqual(on, { mode: 'auto', changed: true });
    assert.strictEqual((await fns.adminGetDeviceApprovalMode.run({}, ctxOf(SUPER))).mode, 'auto');
    const again = await fns.adminSetDeviceApprovalMode.run({ mode: 'auto' }, ctxOf(ADMIN));
    assert.strictEqual(again.changed, false);
    const audit = (await db.collection('admin_audit').where('kind', '==', 'device_approval_mode').get()).docs.map((d) => d.data());
    assert.strictEqual(audit.length, 1, 'ўзгармаган босиш аудитга ёзилмайди');
    assert.strictEqual(audit[0].from, 'manual');
    assert.strictEqual(audit[0].to, 'auto');
    assert.strictEqual(audit[0].actor, ADMIN, 'requireCallerRoles — канон рақам');
    await fns.adminSetDeviceApprovalMode.run({ mode: 'manual' }, ctxOf(ADMIN));
    assert.strictEqual((await get('settings/device_approval')).mode, 'manual');
  });

  await check('K28 Авто (эга 2026-12-20): қурилма олдин БОШҚА рақамга боғланган — авто ЭМАС (админ тасдиғи қолади)', async () => {
    await setMode('auto');
    const A = '998988000051';
    const B = '998988000052';
    await seedBound(A, H('c11'), LEGACY('fid_c51_dev_0001'));
    const r = await check_({ phone: B, deviceFingerprintHash: H('c11'), fingerprint: { ...LEGACY('fid_c51_dev_0001'), ssaid: 'ss_real_c51_0001' } });
    assert.notStrictEqual(r.status, 'trusted_device', JSON.stringify(r));
    assert.strictEqual(r.customToken, undefined);
    assert.strictEqual(String((await binding(H('c11'))).phone).replace(/\D/g, ''), A, 'қурилма эски рақамда қолди');
    await setMode('manual');
  });

  // ── Brauzer = faqat QR (ega 2026-12-01) ─────────────────────────────────────
  const WEB = (over = {}) => ({
    platform: 'web', model: 'Mozilla/5.0 (Windows NT 10.0) Chrome/158', device: 'chrome', product: 'Win32', ...over,
  });

  await check('W1 brauzer + YANGI raqam → web_qr_only, bog\'lanish/token yo\'q (ro\'yxatdan o\'tish yopiq)', async () => {
    const N = '998977100001';
    const r = await check_({ phone: N, deviceFingerprintHash: H('e91'), fingerprint: WEB() });
    assert.strictEqual(r.status, 'web_qr_only', JSON.stringify(r));
    assert.strictEqual(r.code, 'WEB_QR_ONLY');
    assert.ok(r.messages && r.messages.uz_Cyrl && r.messages.uz_Latn && r.messages.ru, '3 til');
    assert.strictEqual(r.customToken, undefined);
    assert.strictEqual(await binding(H('e91')), undefined);
    assert.strictEqual(await get(`device_aliases/${N}`), undefined);
  });

  await check('W2 brauzer + bog\'langan raqam → web_qr_only, telefon asosiy bo\'lib qoladi', async () => {
    const A = '998977100002';
    await seedBound(A, H('f2a'));
    const r = await check_({ phone: A, deviceFingerprintHash: H('f2b'), fingerprint: WEB() });
    assert.strictEqual(r.status, 'web_qr_only');
    assert.strictEqual(await aliasKey(A), KEY(H('f2a')));
  });

  await check('W3 telefon (android) oqimi o\'zgarmagan: bog\'langan qurilma → trusted token', async () => {
    const A = '998977100003';
    await seedBound(A, H('f3a'));
    const r = await check_({ phone: A, deviceFingerprintHash: H('f3a'), fingerprint: FP() });
    assert.notStrictEqual(r.status, 'web_qr_only');
    assert.ok(r.customToken, 'telefon token oladi');
  });

  await check('W4 brauzer «Бу сизми?» / admin ko\'rigi so\'rovi yubora olmaydi → WEB_QR_ONLY', async () => {
    const A = '998977100004';
    await seedBound(A, H('f4a'));
    await assert.rejects(fns.requestDeviceTransfer.run({ phone: A, deviceFingerprintHash: H('f4b'), fingerprint: WEB() }, anon()),
      expectCode('failed-precondition', 'WEB_QR_ONLY'));
    await assert.rejects(fns.requestDeviceAdminReview.run({ phone: A, deviceFingerprintHash: H('f4b'), fingerprint: WEB() }, anon()),
      expectCode('failed-precondition', 'WEB_QR_ONLY'));
    const reqs = await db.collection('device_transfer_requests').where('phone', '==', A).get();
    assert.strictEqual(reqs.size, 0);
  });

  await check('W5 12-01 gacha brauzer so\'rovi: «Ҳа» ham, admin tasdig\'i ham → WEB_QR_ONLY, alias o\'zgarmaydi; rad etish mumkin', async () => {
    const A = '998977100005';
    await seedBound(A, H('f5a'));
    const mk = async (channel) => (await db.collection('device_transfer_requests').add({
      phone: A, fromHash: H('f5a'), toHash: H('f5b'), toFingerprint: WEB(), platform: 'web', channel,
      status: 'pending', createdAt: admin.firestore.Timestamp.now(),
      expiresAt: admin.firestore.Timestamp.fromMillis(Date.now() + 3600000),
    })).id;
    const peer = await mk('old_device_push');
    await assert.rejects(fns.respondDeviceTransfer.run({ requestId: peer, approve: true, deviceFingerprintHash: H('f5a') }, ctxOf(A)),
      expectCode('failed-precondition', 'WEB_QR_ONLY'));
    const adm = await mk('admin_review');
    await assert.rejects(fns.adminDecideDeviceApproval.run({ requestId: adm, approve: true }, ctxOf(ADMIN)),
      expectCode('failed-precondition', 'WEB_QR_ONLY'));
    assert.strictEqual(await aliasKey(A), KEY(H('f5a')));
    assert.strictEqual(await binding(H('f5b')), undefined);
    const no = await fns.adminDecideDeviceApproval.run({ requestId: adm, approve: false }, ctxOf(ADMIN));
    assert.strictEqual(no.status, 'rejected');
  });

  await check('W6 brauzerga bog\'lanib qolgan raqam: brauzer raqam bilan token olmaydi; telefon admin ko\'rigi bilan asosiyga qaytadi', async () => {
    const A = '998977100006';
    await seedBound(A, H('f6e'), WEB());
    await db.doc(`device_bindings/${H('f6d')}`).set({ phone: '', previousPhone: A, deviceFingerprintHash: H('f6d'), fingerprint: FP() });
    const r = await check_({ phone: A, deviceFingerprintHash: H('f6e'), fingerprint: WEB() });
    assert.strictEqual(r.status, 'web_qr_only');
    assert.strictEqual(r.customToken, undefined);
    await assert.rejects(fns.createPhoneSession.run({ phone: A, deviceFingerprintHash: H('f6e') }, anon()),
      expectCode('permission-denied', 'WEB_QR_ONLY'));
    const rq = await fns.requestDeviceAdminReview.run({ phone: A, deviceFingerprintHash: H('f6d'), fingerprint: FP() }, anon());
    assert.strictEqual(rq.status, 'pending');
    const ok = await fns.adminDecideDeviceApproval.run({ requestId: rq.requestId, approve: true }, ctxOf(ADMIN));
    assert.strictEqual(ok.status, 'approved');
    assert.strictEqual(await aliasKey(A), KEY(H('f6d')));
    assert.strictEqual((await binding(H('f6d'))).phone, A);
    assert.strictEqual((await binding(H('f6e'))).phone, '', 'brauzer bog\'lanishi bo\'shatildi');
  });

  await check('W7 admin qo\'lda bog\'lash ham brauzer barmoq izli qurilmani bog\'lamaydi', async () => {
    const A = '998977100007';
    await db.doc(`users/${A}`).set({ role: 'user', name: 'W7' });
    await db.doc(`device_bindings/${H('f7e')}`).set({ phone: '', deviceFingerprintHash: H('f7e'), fingerprint: WEB() });
    await assert.rejects(
      fns.adminManualApproveDeviceBinding.run({ adminPhone: ADMIN, phone: A, deviceFingerprintHash: H('f7e') }, ctxOf(ADMIN)),
      (e) => (e.details || {}).code === 'WEB_QR_ONLY');
    assert.strictEqual(await get(`device_aliases/${A}`), undefined);
  });

  await check('W8 «асосий қилиш» (эга 12-02): ҳисобга кирган телефон, рақам браузерда → дарҳол кўчади, админ сўровлари бекор, пул чеклови йўқ', async () => {
    const A = '998977100008';
    await seedBound(A, H('f8e'), WEB());
    const old = await fns.requestDeviceAdminReview.run({ phone: A, deviceFingerprintHash: H('f8d'), fingerprint: FP() }, anon());
    assert.strictEqual(old.status, 'pending', 'сессиясиз (anon) — эски йўл');
    const r = await fns.requestDeviceAdminReview.run({ phone: A, deviceFingerprintHash: H('f8d'), fingerprint: FP(), note: 'qr_make_main' }, ctxOf(A));
    assert.strictEqual(r.status, 'already_bound');
    assert.strictEqual(r.autoBound, true);
    assert.strictEqual(await aliasKey(A), KEY(H('f8d')));
    assert.strictEqual((await binding(H('f8e'))).phone, '', 'браузер бўшатилди');
    assert.strictEqual((await get(`device_transfer_requests/${old.requestId}`)).status, 'cancelled');
    assert.strictEqual(((await get(`users/${A}`)).security || {}).deviceTrustMode, undefined, 'эга 12-02: чеклов йўқ');
    assert.ok((await events(A)).some((e) => e.action === 'make_main_auto'));
    const again = await fns.requestDeviceAdminReview.run({ phone: A, deviceFingerprintHash: H('f8d'), fingerprint: FP() }, ctxOf(A));
    assert.strictEqual(again.status, 'already_bound', 'қайта чақирув — ўзгармайди');
  });

  await check('W9 асосий қурилма бошқа ТЕЛЕФОН ёки бошқа ҳисоб сессияси → автомат эмас (сўров кутади)', async () => {
    const A = '998977100009';
    const B = '998977100010';
    await seedBound(A, H('f9a'));
    await seedBound(B, H('f9c'), WEB());
    const r = await fns.requestDeviceAdminReview.run({ phone: A, deviceFingerprintHash: H('f9b'), fingerprint: FP({ firebaseInstallationId: 'fid_w9_000001' }) }, ctxOf(A));
    assert.strictEqual(r.status, 'pending');
    assert.strictEqual(await aliasKey(A), KEY(H('f9a')));
    const x = await fns.requestDeviceAdminReview.run({ phone: B, deviceFingerprintHash: H('f9d'), fingerprint: FP({ firebaseInstallationId: 'fid_w9_000002' }) }, ctxOf(A));
    assert.strictEqual(x.status, 'pending', 'бошқа рақам сессияси автомат қила олмайди');
    assert.strictEqual(await aliasKey(B), KEY(H('f9c')));
    const C = '998977100011';
    await seedBound(C, H('f9e'));
    const n = await fns.requestDeviceAdminReview.run({ phone: C, deviceFingerprintHash: H('f9f'), fingerprint: FP({ firebaseInstallationId: 'fid_w9_000003' }), autoOnly: true }, ctxOf(C));
    assert.strictEqual(n.status, 'not_auto');
    assert.strictEqual((await db.collection('device_transfer_requests').where('phone', '==', C).get()).size, 0, 'autoOnly — сўров ёзилмайди');
  });

  const passed = results.filter(Boolean).length;
  console.log(`\n${passed}/${results.length} passed`);
  process.exit(passed === results.length ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
