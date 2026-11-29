/**
 * Kompyuterda QR orqali kirish (ega 2026-11-28) — Cloud Functions, Firestore emulator + soxta Auth.
 *
 *   firebase emulators:exec --only firestore --project demo-qrweb "node test/qr_web_login_cf.test.js"
 *
 * Tekshiradi: bosqich (OFF/internal/public), faqat bog'langan telefon tasdiqlaydi, begona telefon,
 * replay, muddat, bir vaqtda ikki tasdiq / ikki consume (bitta g'olib), noto'g'ri sir, telefon
 * bog'lanishi o'zgarmaydi, pul chiqimi bloki YO'Q, «1 raqam = 1 kompyuter» (almashtirish), heartbeat/jimlik (renew yo'q), «Чиқиш» (telefon / web o'zi), limitlar, audit.
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-qrweb';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index');
const { QR_WEB } = require('../qr_web_login');
const admin = require('firebase-admin');

const db = admin.firestore();

const authUsers = new Map();
const revoked = [];
let failTokens = false;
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
  async createCustomToken(uid) {
    if (failTokens) throw new Error('boom');
    return `token_for_${uid}`;
  },
  async revokeRefreshTokens(uid) { revoked.push(uid); },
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
const UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36';
let ipSeq = 0;
const web = (ip) => ({ rawRequest: { headers: { 'user-agent': UA, 'x-forwarded-for': ip || `10.1.0.${(ipSeq += 1) % 250}` }, ip: '127.0.0.1' } });
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } }, rawRequest: { headers: {} } });
const FP = (over = {}) => ({
  platform: 'android', androidId: 'andr0id0001', firebaseInstallationId: 'fid_install_0001',
  model: 'SM-A515F', brand: 'samsung', ...over,
});
const events = async (phone) => (await db.collection('device_binding_events').where('phone', '==', phone).get())
  .docs.map((d) => d.data());
const expectCode = (httpsCode, code) => (e) => {
  assert.strictEqual(e.code, httpsCode, `${e.code} != ${httpsCode} (${e.message})`);
  if (code) assert.strictEqual((e.details || {}).code, code, `${(e.details || {}).code} != ${code}`);
  return true;
};

async function seedBound(phone, hash, role = 'user') {
  await db.doc(`users/${phone}`).set({ role, name: 'Test', bonusBalance: 100000 });
  await db.doc(`device_bindings/${hash}`).set({ phone, deviceFingerprintHash: hash, fingerprint: FP() });
  await db.doc(`device_aliases/${phone}`).set({ phone, deviceFingerprintHash: hash });
  authUsers.set(`+${phone}`, { uid: `uid_${phone}`, phoneNumber: `+${phone}`, customClaims: {} });
  BOUND[phone] = hash;
}
const setStage = (stage, testerIds = []) => db.doc('server_config/qr_web_login').set({ stage, testerIds });
const start = (ip) => fns.qrLoginStart.run({}, web(ip));
const WEB_FP = { platform: 'web', device: 'chrome', product: 'Win32' };
// Bog'langan qurilma FP() bilan; boshqa hash — web fingerprint (aks holda «bir xil o'rnatma» deb taniladi).
const fpFor = (phone, hash) => (hash === BOUND[phone] ? FP() : WEB_FP);
const BOUND = {};
const peek = (sid, phone, hash) => fns.qrLoginPeek.run({ sid, deviceFingerprintHash: hash, fingerprint: fpFor(phone, hash) }, ctxOf(phone));
const approve = (sid, phone, hash, yes = true) => fns.qrLoginApprove.run({ sid, approve: yes, deviceFingerprintHash: hash, fingerprint: fpFor(phone, hash) }, ctxOf(phone));
const hb = (wsid, phone) => fns.qrWebSessionHeartbeat.run({ webSessionId: wsid }, ctxOf(phone));
const consume = (s, ip) => fns.qrLoginConsume.run({ sid: s.sid, secret: s.secret }, web(ip));
async function approvedSession(phone, hash) {
  const s = await start();
  await peek(s.sid, phone, hash);
  await approve(s.sid, phone, hash);
  return s;
}

async function main() {
  await clearEmulator();
  const A = '998941000001';
  const HA = H('a1');
  const B = '998941000002';
  const HB = H('b2');
  const ADM = '998941000009';
  const HADM = H('ad');
  await seedBound(A, HA);
  await seedBound(B, HB);
  await seedBound(ADM, HADM, 'admin');

  await check('Q1 bosqich hujjati yo\'q = OFF: probe enabled=false, start QR_LOGIN_DISABLED, ro\'yxat ishlaydi', async () => {
    assert.deepStrictEqual(await fns.qrLoginStart.run({ probe: true }, web()), { enabled: false, adminEnabled: false });
    await assert.rejects(start(), expectCode('failed-precondition', 'QR_LOGIN_DISABLED'));
    const l = await fns.qrWebSessionsList.run({ deviceFingerprintHash: HA }, ctxOf(A));
    assert.strictEqual(l.enabled, false);
    assert.strictEqual(l.canManage, true);
    assert.deepStrictEqual(l.items, []);
  });

  await check('Q2 internal: start → kuzatuv hujjatida faqat status/expiresAt; sessiyada sir EMAS, hash', async () => {
    await setStage('internal', [A]);
    const s = await start();
    assert.ok(/^[a-f0-9]{32}$/.test(s.sid) && /^[a-f0-9]{64}$/.test(s.secret) && /^[a-f0-9]{64}$/.test(s.watchId));
    assert.strictEqual(s.qrPayload, `AVAQR1:${s.sid}`);
    assert.ok(!s.qrPayload.includes(s.secret) && !s.qrPayload.includes(s.watchId));
    const w = await get(`qr_login_watch/${s.watchId}`);
    assert.deepStrictEqual(Object.keys(w).sort(), ['expireAt', 'expiresAt', 'status']);
    assert.ok(w.expireAt.toMillis() > w.expiresAt.toMillis(), 'TTL maydoni muddatdan keyin');
    assert.strictEqual(w.status, 'pending');
    const x = await get(`qr_login_sessions/${s.sid}`);
    assert.ok(x.secretHash && x.secretHash !== s.secret);
    assert.ok(!JSON.stringify(x).includes(s.secret));
    assert.strictEqual(x.browserLabel, 'Chrome · Windows');
    assert.ok(x.expiresAt.toMillis() - Date.now() <= 120000 && x.expiresAt.toMillis() - Date.now() > 100000);
  });

  await check('Q3 internal: tester bo\'lmagan raqam skanerlay olmaydi', async () => {
    const s = await start();
    await assert.rejects(peek(s.sid, B, HB), expectCode('failed-precondition', 'QR_LOGIN_DISABLED'));
    assert.strictEqual((await get(`qr_login_sessions/${s.sid}`)).status, 'pending');
  });

  await setStage('public');

  await check('Q4 bog\'lanmagan qurilma (masalan web sessiya) tasdiqlay olmaydi — DEVICE_NOT_BOUND', async () => {
    const s = await start();
    await assert.rejects(peek(s.sid, A, H('99')), expectCode('permission-denied', 'DEVICE_NOT_BOUND'));
    await assert.rejects(approve(s.sid, A, H('99')), expectCode('permission-denied', 'DEVICE_NOT_BOUND'));
    await assert.rejects(fns.qrLoginApprove.run({ sid: s.sid, approve: true }, ctxOf(A)), expectCode('permission-denied', 'DEVICE_NOT_BOUND'));
    await assert.rejects(fns.qrLoginPeek.run({ sid: s.sid }, {}), expectCode('unauthenticated'));
    assert.strictEqual((await get(`qr_login_sessions/${s.sid}`)).status, 'pending');
  });

  let S1;
  await check('Q5 skaner: scanned, kuzatuv scanned, brauzer ma\'lumoti, audit qr_scanned; QR matni bilan ham', async () => {
    S1 = await start();
    const p = await fns.qrLoginPeek.run({ qr: S1.qrPayload, deviceFingerprintHash: HA, fingerprint: FP() }, ctxOf(A));
    assert.strictEqual(p.status, 'scanned');
    assert.strictEqual(p.browserLabel, 'Chrome · Windows');
    assert.strictEqual(p.outflowBlockHours, undefined, 'ega 2026-11-28: QR tasdig\'ida pul bloki yo\'q');
    assert.ok(p.expiresAtMs > Date.now());
    assert.strictEqual((await get(`qr_login_watch/${S1.watchId}`)).status, 'scanned');
    assert.strictEqual((await get(`qr_login_sessions/${S1.sid}`)).scannedBy, A);
    assert.ok((await events(A)).some((e) => e.action === 'qr_scanned' && e.requestId === S1.sid));
    const again = await peek(S1.sid, A, HA); // takroriy skaner — o'sha egasi
    assert.strictEqual(again.status, 'scanned');
  });

  await check('Q6 begona telefon: skaner va tasdiq — QR_SESSION_OTHER_USER', async () => {
    await assert.rejects(peek(S1.sid, B, HB), expectCode('permission-denied', 'QR_SESSION_OTHER_USER'));
    await assert.rejects(approve(S1.sid, B, HB), expectCode('permission-denied', 'QR_SESSION_OTHER_USER'));
    assert.strictEqual((await get(`qr_login_sessions/${S1.sid}`)).status, 'scanned');
  });

  await check('Q7 tasdiqdan oldin consume — token YO\'Q', async () => {
    await assert.rejects(consume(S1), expectCode('failed-precondition', 'QR_SESSION_NOT_PENDING'));
    assert.strictEqual((await get(`qr_login_sessions/${S1.sid}`)).status, 'scanned');
  });

  await check('Q8 bir vaqtda ikki tasdiq — bitta g\'olib', async () => {
    const r = await Promise.allSettled([approve(S1.sid, A, HA), approve(S1.sid, A, HA)]);
    const ok = r.filter((x) => x.status === 'fulfilled');
    const bad = r.filter((x) => x.status === 'rejected');
    assert.strictEqual(ok.length, 1, JSON.stringify(r.map((x) => x.status)));
    assert.strictEqual(bad[0].reason.details.code, 'QR_SESSION_NOT_PENDING');
    assert.strictEqual((await get(`qr_login_sessions/${S1.sid}`)).status, 'approved');
    assert.strictEqual((await get(`qr_login_watch/${S1.watchId}`)).status, 'approved');
    assert.strictEqual((await events(A)).filter((e) => e.action === 'qr_approved' && e.requestId === S1.sid).length, 1);
  });

  await check('Q9 noto\'g\'ri sir — QR_SESSION_INVALID, audit, holat o\'zgarmaydi', async () => {
    await assert.rejects(fns.qrLoginConsume.run({ sid: S1.sid, secret: 'f'.repeat(64) }, web()),
      expectCode('permission-denied', 'QR_SESSION_INVALID'));
    await assert.rejects(fns.qrLoginConsume.run({ sid: S1.sid, secret: 'short' }, web()),
      expectCode('permission-denied', 'QR_SESSION_INVALID'));
    assert.strictEqual((await get(`qr_login_sessions/${S1.sid}`)).status, 'approved');
    const bad = await db.collection('device_binding_events').where('action', '==', 'qr_consume_bad_secret').get();
    assert.ok(bad.size >= 1);
  });

  let WS1;
  await check('Q10 consume: token, web sessiya active, telefon bog\'lanishi O\'ZGARMAYDI, pul bloki YO\'Q, xabar, audit', async () => {
    WS1 = await consume(S1);
    assert.strictEqual(WS1.customToken, `token_for_uid_${A}`);
    assert.strictEqual(WS1.phone, A);
    assert.ok(/^[a-f0-9]{32}$/.test(WS1.webSessionId));
    assert.strictEqual(WS1.renewSecret, undefined, 'jim qayta kirish siri YO\'Q (ega: har safar skaner)');
    assert.strictEqual(WS1.heartbeatIntervalMs, QR_WEB.HEARTBEAT_INTERVAL_MS);
    assert.strictEqual(WS1.idleTimeoutMs, QR_WEB.IDLE_TIMEOUT_MS);
    assert.ok(WS1.sessionExpiresAtMs <= Date.now() + QR_WEB.IDLE_TIMEOUT_MS + 1000, '30 kunlik umr yo\'q');
    const ws = await get(`qr_web_sessions/${WS1.webSessionId}`);
    assert.strictEqual(ws.status, 'active');
    assert.strictEqual(ws.phone, A);
    assert.strictEqual(ws.renewSecretHash, undefined);
    assert.strictEqual((await get(`qr_login_sessions/${S1.sid}`)).status, 'consumed');
    assert.strictEqual((await get(`qr_login_watch/${S1.watchId}`)).status, 'consumed');
    assert.strictEqual((await get(`device_aliases/${A}`)).deviceFingerprintHash, HA, 'telefon bog\'lanishi joyida');
    assert.strictEqual((await get(`device_bindings/${HA}`)).phone, A);
    const u = await get(`users/${A}`);
    assert.strictEqual((u.security || {}).deviceTrustMode, undefined, 'deviceTrustMode qo\'yilmaydi');
    assert.strictEqual(WS1.limitedUntilMs, undefined);
    assert.strictEqual(WS1.replacedSessions, 0);
    const news = await db.collection('admin_news').where('targetUserId', '==', A).where('source', '==', 'qr_web_login').get();
    assert.ok(news.size >= 1 && news.docs[0].data().i18n.ru, 'xabar 3 tilda');
    for (const l of ['uz_Cyrl', 'uz_Latn', 'ru']) {
      assert.ok(!/24/.test(news.docs[0].data().i18n[l].body), `xabarda «24 soat» yo'q (${l})`);
    }
    assert.ok((await events(A)).some((e) => e.action === 'qr_consumed' && e.requestId === WS1.webSessionId));
  });

  await check('Q10b QR kirishdan keyin requestWalletWithdraw device_trust_limited BILAN rad etilmaydi', async () => {
    await db.doc(`users/${A}`).set({ birthDate: '1990-01-01', payoutKycVerified: true }, { merge: true });
    const r = await fns.requestWalletWithdraw.run({ amount: 10000, payoutCardNumber: '8600123412341234', payoutCardHolder: 'TEST' }, ctxOf(A))
      .catch((e) => e);
    if (r instanceof Error) assert.notStrictEqual((r.details || {}).code, 'device_trust_limited', r.message);
  });

  await check('Q11 replay: ikkinchi consume — token YO\'Q (consumed)', async () => {
    await assert.rejects(consume(S1), expectCode('failed-precondition', 'QR_SESSION_NOT_PENDING'));
    const n = (await db.collection('qr_web_sessions').where('qrSessionId', '==', S1.sid).get()).size;
    assert.strictEqual(n, 1);
  });

  await check('Q11b bir vaqtda ikki consume — bitta token; chegara 7 ichida — oldingi sessiya QOLADI (ega 2026-11-29)', async () => {
    const s = await approvedSession(A, HA);
    const r = await Promise.allSettled([consume(s), consume(s)]);
    const ok = r.filter((x) => x.status === 'fulfilled');
    assert.strictEqual(ok.length, 1, JSON.stringify(r.map((x) => x.status)));
    assert.strictEqual((await db.collection('qr_web_sessions').where('qrSessionId', '==', s.sid).get()).size, 1);
    const winner = ok[0].value;
    assert.strictEqual(winner.replacedSessions, 0);
    assert.strictEqual(winner.maxSessions, 7);
    assert.strictEqual((await get(`qr_web_sessions/${WS1.webSessionId}`)).status, 'active', 'eski kompyuter yopilmaydi');
    const l = await fns.qrWebSessionsList.run({ deviceFingerprintHash: HA }, ctxOf(A));
    assert.deepStrictEqual(l.items.map((i) => i.webSessionId).sort(), [WS1.webSessionId, winner.webSessionId].sort());
    // Keyingi testlar uchun bitta faol sessiya qoldiramiz.
    await fns.qrWebSessionRevoke.run({ self: true, webSessionId: WS1.webSessionId }, ctxOf(A));
    WS1 = winner;
  });

  await check('Q12 muddat: o\'tgan QR — skaner/tasdiq rad, expired; tasdiqdan keyin oyna o\'tsa consume rad', async () => {
    const s = await start();
    await db.doc(`qr_login_sessions/${s.sid}`).set({ expiresAt: admin.firestore.Timestamp.fromMillis(Date.now() - 1) }, { merge: true });
    await assert.rejects(peek(s.sid, A, HA), expectCode('failed-precondition', 'QR_SESSION_INVALID'));
    assert.strictEqual((await get(`qr_login_sessions/${s.sid}`)).status, 'expired');
    assert.strictEqual((await get(`qr_login_watch/${s.watchId}`)).status, 'expired');
    await assert.rejects(approve(s.sid, A, HA), expectCode('failed-precondition', 'QR_SESSION_INVALID'));

    const s2 = await approvedSession(A, HA);
    const x2 = await get(`qr_login_sessions/${s2.sid}`);
    assert.ok(x2.expiresAt.toMillis() >= Date.now() + 55000, 'tasdiqdan keyin ≥60 s consume oynasi');
    await db.doc(`qr_login_sessions/${s2.sid}`).set({ expiresAt: admin.firestore.Timestamp.fromMillis(Date.now() - 1) }, { merge: true });
    await assert.rejects(consume(s2), expectCode('failed-precondition', 'QR_SESSION_NOT_PENDING'));
  });

  await check('Q13 rad etish: rejected, kuzatuv rejected, consume rad; OFF bo\'lsa ham rad etish mumkin', async () => {
    const s = await start();
    await peek(s.sid, A, HA);
    const r = await approve(s.sid, A, HA, false);
    assert.strictEqual(r.status, 'rejected');
    assert.strictEqual((await get(`qr_login_watch/${s.watchId}`)).status, 'rejected');
    await assert.rejects(consume(s), expectCode('failed-precondition', 'QR_SESSION_NOT_PENDING'));
    await assert.rejects(approve(s.sid, A, HA), expectCode('failed-precondition', 'QR_SESSION_NOT_PENDING'));
    assert.ok((await events(A)).some((e) => e.action === 'qr_rejected' && e.requestId === s.sid));
  });

  await check('Q14 heartbeat: muddat suriladi, token BERILMAYDI; begona/auth\'siz rad; renew callable yo\'q; ro\'yxat', async () => {
    assert.strictEqual(fns.qrWebSessionRenew, undefined, 'jim qayta kirish olib tashlangan');
    await db.doc(`qr_web_sessions/${WS1.webSessionId}`).set({ expiresAt: admin.firestore.Timestamp.fromMillis(Date.now() + 60000) }, { merge: true });
    const r = await hb(WS1.webSessionId, A);
    assert.strictEqual(r.ok, true);
    assert.strictEqual(r.customToken, undefined);
    assert.ok(r.expiresAtMs >= Date.now() + QR_WEB.IDLE_TIMEOUT_MS - 5000);
    assert.ok((await get(`qr_web_sessions/${WS1.webSessionId}`)).expiresAt.toMillis() >= Date.now() + QR_WEB.IDLE_TIMEOUT_MS - 5000);
    await assert.rejects(hb(WS1.webSessionId, B), expectCode('permission-denied', 'QR_WEB_SESSION_INVALID'));
    await assert.rejects(fns.qrWebSessionHeartbeat.run({ webSessionId: WS1.webSessionId }, web()), expectCode('unauthenticated'));
    await assert.rejects(hb('zz', A), expectCode('permission-denied', 'QR_WEB_SESSION_INVALID'));
    const l = await fns.qrWebSessionsList.run({ deviceFingerprintHash: HA, fingerprint: FP() }, ctxOf(A));
    assert.strictEqual(l.enabled, true);
    assert.strictEqual(l.canManage, true);
    const it = l.items.find((i) => i.webSessionId === WS1.webSessionId);
    assert.ok(it && it.browserLabel === 'Chrome · Windows');
    assert.ok(!JSON.stringify(l).includes(A) && !JSON.stringify(l).includes('ipKey'));
    const lw = await fns.qrWebSessionsList.run({}, ctxOf(A));
    assert.strictEqual(lw.canManage, false, 'web sessiya (bog\'lanmagan) boshqara olmaydi');
    const lb = await fns.qrWebSessionsList.run({ deviceFingerprintHash: HB }, ctxOf(B));
    assert.ok(!lb.items.some((i) => i.webSessionId === WS1.webSessionId), 'begona ro\'yxatida yo\'q');
  });

  await check('Q15 begona telefon boshqa birovning sessiyasidan chiqara olmaydi', async () => {
    await assert.rejects(fns.qrWebSessionRevoke.run({ webSessionId: WS1.webSessionId, deviceFingerprintHash: HB, fingerprint: FP() }, ctxOf(B)),
      expectCode('permission-denied'));
    await assert.rejects(fns.qrWebSessionRevoke.run({ webSessionId: WS1.webSessionId }, ctxOf(A)),
      expectCode('permission-denied', 'DEVICE_NOT_BOUND'));
    assert.strictEqual((await get(`qr_web_sessions/${WS1.webSessionId}`)).status, 'active');
  });

  await check('Q15b jimlik: heartbeat kelmasa (muddat o\'tgan) — expired, audit, ro\'yxatda yo\'q', async () => {
    const s = await approvedSession(B, HB);
    const w = await consume(s);
    await db.doc(`qr_web_sessions/${w.webSessionId}`).set({ expiresAt: admin.firestore.Timestamp.fromMillis(Date.now() - 1) }, { merge: true });
    const l0 = await fns.qrWebSessionsList.run({ deviceFingerprintHash: HB }, ctxOf(B));
    assert.ok(!l0.items.some((i) => i.webSessionId === w.webSessionId), 'jim sessiya ro\'yxatda ko\'rinmaydi');
    await assert.rejects(hb(w.webSessionId, B), expectCode('permission-denied', 'QR_WEB_SESSION_INVALID'));
    const x = await get(`qr_web_sessions/${w.webSessionId}`);
    assert.strictEqual(x.status, 'expired');
    assert.strictEqual(x.expiredBy, 'idle');
    assert.ok((await events(B)).some((e) => e.action === 'qr_web_expired' && e.requestId === w.webSessionId));
    await assert.rejects(hb(w.webSessionId, B), expectCode('permission-denied', 'QR_WEB_SESSION_INVALID'));
  });

  await check('Q16 telefondan «Компьютерни чиқариш»: revoked, refresh token\'lar bekor, heartbeat rad, takror — revoked 0', async () => {
    const before = revoked.length;
    const r = await fns.qrWebSessionRevoke.run({ webSessionId: WS1.webSessionId, deviceFingerprintHash: HA, fingerprint: FP() }, ctxOf(A));
    assert.strictEqual(r.revoked, 1);
    assert.strictEqual(r.reauthRequired, true);
    assert.strictEqual(revoked.length, before + 1);
    assert.strictEqual(revoked[revoked.length - 1], `uid_${A}`);
    assert.strictEqual((await get(`qr_web_sessions/${WS1.webSessionId}`)).status, 'revoked');
    await assert.rejects(hb(WS1.webSessionId, A), expectCode('permission-denied', 'QR_WEB_SESSION_INVALID'));
    const again = await fns.qrWebSessionRevoke.run({ webSessionId: WS1.webSessionId, deviceFingerprintHash: HA }, ctxOf(A));
    assert.strictEqual(again.revoked, 0);
    assert.strictEqual(revoked.length, before + 1, 'takror — token qayta bekor qilinmaydi');
    assert.ok((await events(A)).some((e) => e.action === 'qr_web_revoked' && e.requestId === WS1.webSessionId));
  });

  await check('Q17 web o\'zi chiqadi (self): faqat shu sessiya, token bekor qilinmaydi; begona/auth\'siz rad', async () => {
    const s = await approvedSession(A, HA);
    const w = await consume(s);
    const before = revoked.length;
    await assert.rejects(fns.qrWebSessionRevoke.run({ self: true, webSessionId: w.webSessionId }, ctxOf(B)),
      expectCode('permission-denied', 'QR_WEB_SESSION_INVALID'));
    await assert.rejects(fns.qrWebSessionRevoke.run({ self: true, webSessionId: w.webSessionId }, web()),
      expectCode('unauthenticated'));
    const r = await fns.qrWebSessionRevoke.run({ self: true, webSessionId: w.webSessionId }, ctxOf(A));
    assert.deepStrictEqual(r, { revoked: 1, reauthRequired: false });
    assert.strictEqual(revoked.length, before);
    assert.strictEqual((await get(`qr_web_sessions/${w.webSessionId}`)).status, 'revoked');
  });

  await check('Q18 ega 2026-11-29: bitta raqam — 7 tagacha web; 8-kirish ENG ESKISINI yopadi; parallel kirishlar ≤7; «all»', async () => {
    await db.doc(`device_binding_rate/qa_p_${A}`).delete(); // 20/soat chegarasi alohida (Q21-turi) tekshiriladi
    const act0 = await db.collection('qr_web_sessions').where('phone', '==', A).where('status', '==', 'active').get();
    assert.strictEqual(act0.size, 0);
    const ws = [];
    for (let i = 0; i < 7; i += 1) {
      const w = await consume(await approvedSession(A, HA));
      assert.strictEqual(w.replacedSessions, 0, `${i + 1}-kirish hech kimni yopmaydi`);
      ws.push(w);
    }
    let l = await fns.qrWebSessionsList.run({ deviceFingerprintHash: HA }, ctxOf(A));
    assert.strictEqual(l.items.length, 7);
    const w8 = await consume(await approvedSession(A, HA));
    assert.strictEqual(w8.replacedSessions, 1);
    const oldest = await get(`qr_web_sessions/${ws[0].webSessionId}`);
    assert.strictEqual(oldest.status, 'revoked');
    assert.strictEqual(oldest.revokedBy, 'replaced_oldest');
    assert.strictEqual(oldest.replacedBy, w8.webSessionId);
    await assert.rejects(hb(ws[0].webSessionId, A), expectCode('permission-denied', 'QR_WEB_SESSION_INVALID'));
    for (const w of ws.slice(1)) assert.strictEqual((await get(`qr_web_sessions/${w.webSessionId}`)).status, 'active');
    assert.ok((await events(A)).some((e) => e.action === 'qr_web_replaced' && e.requestId === ws[0].webSessionId));
    l = await fns.qrWebSessionsList.run({ deviceFingerprintHash: HA }, ctxOf(A));
    assert.strictEqual(l.items.length, 7);
    assert.ok(!l.items.some((i) => i.webSessionId === ws[0].webSessionId));

    await db.doc(`device_binding_rate/qa_p_${A}`).delete();
    const ss = [];
    for (let i = 0; i < 3; i += 1) ss.push(await approvedSession(A, HA));
    const r = await Promise.allSettled(ss.map((s) => consume(s)));
    assert.strictEqual(r.filter((x) => x.status === 'fulfilled').length, 3, JSON.stringify(r.map((x) => x.reason && x.reason.message)));
    const act = await db.collection('qr_web_sessions').where('phone', '==', A).where('status', '==', 'active').get();
    assert.strictEqual(act.size, 7, 'poyga yo\'q: parallel kirishlarda ham ≤7');
    assert.strictEqual(r.reduce((n, x) => n + x.value.replacedSessions, 0), 3, 'eng eski 3 tasi yopildi');
    for (const w of ws.slice(1, 4)) assert.strictEqual((await get(`qr_web_sessions/${w.webSessionId}`)).revokedBy, 'replaced_oldest');
    assert.strictEqual((await get(`qr_web_slots/${A}_user`)).active, 7);

    const all = await fns.qrWebSessionRevoke.run({ all: true, deviceFingerprintHash: HA }, ctxOf(A));
    assert.strictEqual(all.revoked, 7);
    l = await fns.qrWebSessionsList.run({ deviceFingerprintHash: HA }, ctxOf(A));
    assert.strictEqual(l.items.length, 0);
    const lb = await fns.qrWebSessionsList.run({ deviceFingerprintHash: HB }, ctxOf(B));
    assert.ok(Array.isArray(lb.items), 'boshqa raqam sessiyalariga tegilmaydi');
  });

  await check('Q18b muddati o\'tgan (jim) «active» sessiyalar chegaraga kirmaydi — consume ularni expired qiladi', async () => {
    await db.doc(`device_binding_rate/qa_p_${A}`).delete();
    const old = await consume(await approvedSession(A, HA));
    await db.doc(`qr_web_sessions/${old.webSessionId}`).set({ expiresAt: admin.firestore.Timestamp.fromMillis(Date.now() - 1) }, { merge: true });
    const w = await consume(await approvedSession(A, HA));
    assert.strictEqual(w.replacedSessions, 0);
    const x = await get(`qr_web_sessions/${old.webSessionId}`);
    assert.strictEqual(x.status, 'expired');
    assert.strictEqual(x.expiredBy, 'idle');
    await fns.qrWebSessionRevoke.run({ all: true, deviceFingerprintHash: HA }, ctxOf(A));
  });

  await check('Q19 admin raqami — xuddi shu qoidalar: bog\'lanmagan qurilma rad, bog\'langan kiradi, pul bloki yo\'q', async () => {
    const s = await start();
    await assert.rejects(peek(s.sid, ADM, HA), expectCode('permission-denied', 'DEVICE_NOT_BOUND'));
    await peek(s.sid, ADM, HADM);
    await approve(s.sid, ADM, HADM);
    const w = await consume(s);
    assert.strictEqual(w.phone, ADM);
    assert.strictEqual(((await get(`users/${ADM}`)).security || {}).deviceTrustMode, undefined);
  });

  await check('Q20 token yaratilmasa: web sessiya failed, xato QR_TOKEN_FAILED (token oqib chiqmaydi)', async () => {
    const s = await approvedSession(B, HB);
    failTokens = true;
    try {
      await assert.rejects(consume(s), expectCode('internal', 'QR_TOKEN_FAILED'));
    } finally { failTokens = false; }
    const ws = await db.collection('qr_web_sessions').where('qrSessionId', '==', s.sid).get();
    assert.strictEqual(ws.docs[0].data().status, 'failed');
    await assert.rejects(consume(s), expectCode('failed-precondition', 'QR_SESSION_NOT_PENDING'));
  });

  await check(`Q21 rate limit: bir IP'dan soatiga ${QR_WEB.RATE_START_PER_IP} ta QR, keyingisi QR_RATE_LIMITED (3 til)`, async () => {
    const ip = '10.9.9.9';
    for (let i = 0; i < QR_WEB.RATE_START_PER_IP; i += 1) await start(ip);
    await assert.rejects(start(ip), (e) => {
      expectCode('resource-exhausted', 'QR_RATE_LIMITED')(e);
      for (const l of ['uz_Cyrl', 'uz_Latn', 'ru']) assert.ok(e.details.messages[l]);
      return true;
    });
  });

  // ── Admin panel QR orqali (ega 2026-11-29, «2»-variant) ──────────────────
  const ADM2 = '998941000008';
  const HADM2 = H('a2');
  await seedBound(ADM2, HADM2, 'superadmin');
  await db.doc(`device_binding_rate/qa_p_${ADM}`).delete();
  const startAdmin = (ip) => fns.qrLoginStart.run({ target: 'admin' }, web(ip));
  const approveAdmin = (sid, phone, hash, extra = { confirmTarget: 'admin' }) => fns.qrLoginApprove.run(
    { sid, approve: true, deviceFingerprintHash: hash, fingerprint: fpFor(phone, hash), ...extra }, ctxOf(phone));
  async function approvedAdmin(phone, hash) {
    const s = await startAdmin();
    await peek(s.sid, phone, hash);
    await approveAdmin(s.sid, phone, hash);
    return s;
  }
  const adminAudit = async (phone) => (await db.collection('admin_audit').where('actor', '==', phone).get())
    .docs.map((d) => d.data()).filter((x) => x.kind === 'admin_qr_login');

  await check('A1 start target=admin: sessiyada target, javobda target; probe adminEnabled; adminEnabled=false — yopiq', async () => {
    const s = await startAdmin();
    assert.strictEqual(s.target, 'admin');
    assert.strictEqual((await get(`qr_login_sessions/${s.sid}`)).target, 'admin');
    const w = await get(`qr_login_watch/${s.watchId}`);
    assert.deepStrictEqual(Object.keys(w).sort(), ['expireAt', 'expiresAt', 'status'], 'kuzatuvda target/PII yo\'q');
    const u = await start();
    assert.strictEqual(u.target, 'user');
    assert.strictEqual((await get(`qr_login_sessions/${u.sid}`)).target, 'user');
    assert.deepStrictEqual(await fns.qrLoginStart.run({ probe: true }, web()), { enabled: true, adminEnabled: true });
    await db.doc('server_config/qr_web_login').set({ adminEnabled: false }, { merge: true });
    try {
      await assert.rejects(startAdmin(), expectCode('failed-precondition', 'QR_LOGIN_DISABLED'));
      assert.strictEqual((await start()).target, 'user', 'oddiy web QR ishlayveradi');
      assert.deepStrictEqual(await fns.qrLoginStart.run({ probe: true }, web()), { enabled: true, adminEnabled: false });
      // Kalit start'dan keyin o'chirilsa — peek ham rad.
      await db.doc('server_config/qr_web_login').set({ adminEnabled: true }, { merge: true });
      const s2 = await startAdmin();
      await db.doc('server_config/qr_web_login').set({ adminEnabled: false }, { merge: true });
      await assert.rejects(peek(s2.sid, ADM, HADM), expectCode('failed-precondition', 'QR_LOGIN_DISABLED'));
    } finally {
      await db.doc('server_config/qr_web_login').set({ adminEnabled: admin.firestore.FieldValue.delete() }, { merge: true });
    }
  });

  await check('A2 oddiy foydalanuvchi admin QR\'ni skanerlay/tasdiqlay olmaydi — QR_ADMIN_ROLE_REQUIRED (3 til), QR band qilinmaydi, audit', async () => {
    const s = await startAdmin();
    await assert.rejects(peek(s.sid, A, HA), (e) => {
      expectCode('permission-denied', 'QR_ADMIN_ROLE_REQUIRED')(e);
      for (const l of ['uz_Cyrl', 'uz_Latn', 'ru']) assert.ok(e.details.messages[l]);
      return true;
    });
    await assert.rejects(approveAdmin(s.sid, A, HA), expectCode('permission-denied', 'QR_ADMIN_ROLE_REQUIRED'));
    const x = await get(`qr_login_sessions/${s.sid}`);
    assert.strictEqual(x.status, 'pending');
    assert.strictEqual(x.scannedBy, undefined);
    assert.ok((await events(A)).some((e) => e.action === 'qr_scan_refused' && e.channel === 'qr_admin' && e.result === 'QR_ADMIN_ROLE_REQUIRED'));
    assert.ok((await events(A)).some((e) => e.action === 'qr_approve_refused' && e.channel === 'qr_admin'));
    // Admin keyin shu QR'ni bemalol ishlata oladi.
    const p = await peek(s.sid, ADM, HADM);
    assert.strictEqual(p.target, 'admin');
  });

  await check('A3 eski ilova (confirmTarget yo\'q) admin QR\'ni tasdiqlay olmaydi; rad etish mumkin; yangi ilova — approved', async () => {
    const s = await startAdmin();
    await peek(s.sid, ADM, HADM);
    await assert.rejects(approveAdmin(s.sid, ADM, HADM, {}), expectCode('failed-precondition', 'QR_ADMIN_CONFIRM_REQUIRED'));
    await assert.rejects(approveAdmin(s.sid, ADM, HADM, { confirmTarget: 'user' }), expectCode('failed-precondition', 'QR_ADMIN_CONFIRM_REQUIRED'));
    assert.strictEqual((await get(`qr_login_sessions/${s.sid}`)).status, 'scanned');
    const r = await approveAdmin(s.sid, ADM, HADM);
    assert.deepStrictEqual(r, { status: 'approved', sid: s.sid, target: 'admin' });
    const s2 = await startAdmin();
    await peek(s2.sid, ADM, HADM);
    const no = await fns.qrLoginApprove.run({ sid: s2.sid, approve: false, deviceFingerprintHash: HADM, fingerprint: FP() }, ctxOf(ADM));
    assert.strictEqual(no.status, 'rejected');
    // Oddiy (user) QR'ga confirmTarget hech narsa o'zgartirmaydi.
    const u = await start();
    await peek(u.sid, A, HA);
    assert.strictEqual((await approveAdmin(u.sid, A, HA)).target, 'user');
  });

  let AW1;
  await check('A4 consume (admin): token, target/role, web sessiya target=admin, admin_audit admin_qr_login, xabar faqat o\'ziga, kanal qr_admin', async () => {
    const s = await approvedAdmin(ADM, HADM);
    AW1 = await consume(s);
    assert.strictEqual(AW1.customToken, `token_for_uid_${ADM}`);
    assert.strictEqual(AW1.target, 'admin');
    assert.strictEqual(AW1.role, 'admin');
    assert.strictEqual(AW1.phone, ADM);
    const ws = await get(`qr_web_sessions/${AW1.webSessionId}`);
    assert.strictEqual(ws.target, 'admin');
    assert.strictEqual(ws.status, 'active');
    const au = await adminAudit(ADM);
    const mine = au.find((x) => x.webSessionId === AW1.webSessionId);
    assert.ok(mine, 'admin_audit yozuvi');
    assert.strictEqual(mine.role, 'admin');
    assert.strictEqual(mine.browserLabel, 'Chrome · Windows');
    assert.strictEqual(mine.qrSessionId, s.sid);
    assert.ok(mine.at, 'vaqt');
    assert.ok(!JSON.stringify(mine).includes('ipKey'), 'admin_audit\'da IP kaliti yo\'q');
    assert.ok((await events(ADM)).some((e) => e.action === 'qr_consumed' && e.channel === 'qr_admin' && e.requestId === AW1.webSessionId));
    assert.ok((await events(ADM)).some((e) => e.action === 'qr_approved' && e.channel === 'qr_admin' && e.note === 'role:admin'));
    const news = await db.collection('admin_news').where('targetUserId', '==', ADM).where('source', '==', 'qr_web_login').get();
    const titles = news.docs.map((d) => d.data().title);
    assert.ok(titles.some((t) => t.includes('Админ панел')), JSON.stringify(titles));
    const other = await db.collection('admin_news').where('targetUserId', '==', ADM2).get();
    assert.strictEqual(other.size, 0, 'superadmin\'larga xabar yuborilmaydi (PROPOSED)');
  });

  await check('A5 replay: ikkinchi consume — token YO\'Q', async () => {
    const s = await approvedAdmin(ADM, HADM);
    const w = await consume(s);
    await assert.rejects(consume(s), expectCode('failed-precondition', 'QR_SESSION_NOT_PENDING'));
    assert.strictEqual((await db.collection('qr_web_sessions').where('qrSessionId', '==', s.sid).get()).size, 1);
    AW1 = w;
  });

  await check('A6 ega 2026-11-29: admin — 10 tagacha, user — 7 tagacha, alohida sanaladi; 11-admin ENG ESKI admin\'ni yopadi; parallel ≤10', async () => {
    await db.doc(`device_binding_rate/qa_p_${ADM}`).delete();
    const uw = await consume(await approvedSession(ADM, HADM)); // oddiy web
    assert.strictEqual(uw.target, 'user');
    assert.strictEqual(uw.replacedSessions, 0);
    const activeOf = async (target) => (await db.collection('qr_web_sessions').where('phone', '==', ADM).where('status', '==', 'active').get())
      .docs.filter((d) => (d.data().target || 'user') === target)
      .sort((a, b) => a.data().createdAt.toMillis() - b.data().createdAt.toMillis());
    const userIds = (await activeOf('user')).map((d) => d.id);
    let admins = await activeOf('admin');
    assert.strictEqual(admins.length, 2, `A4 + A5: ${JSON.stringify((await db.collection('qr_web_sessions').where('phone', '==', ADM).get()).docs.map((d) => [d.data().target, d.data().status, d.data().revokedBy]))}`);
    const oldestAdmin = admins[0].id;
    let last;
    for (let i = admins.length; i < 10; i += 1) {
      if (i % 4 === 0) await db.doc(`device_binding_rate/qa_p_${ADM}`).delete();
      last = await consume(await approvedAdmin(ADM, HADM));
      assert.strictEqual(last.replacedSessions, 0, `${i + 1}-admin hech kimni yopmaydi`);
      assert.strictEqual(last.maxSessions, 10);
    }
    assert.strictEqual((await activeOf('admin')).length, 10);
    await db.doc(`device_binding_rate/qa_p_${ADM}`).delete();
    const a11 = await consume(await approvedAdmin(ADM, HADM));
    assert.strictEqual(a11.replacedSessions, 1);
    const old = await get(`qr_web_sessions/${oldestAdmin}`);
    assert.strictEqual(old.status, 'revoked');
    assert.strictEqual(old.revokedBy, 'replaced_oldest');
    assert.strictEqual(old.replacedBy, a11.webSessionId);
    assert.deepStrictEqual((await activeOf('user')).map((d) => d.id), userIds, 'user web sessiyalariga tegilmaydi');
    // Parallel ikki admin kirish — baribir ≤10.
    const s1 = await approvedAdmin(ADM, HADM);
    const s2 = await approvedAdmin(ADM, HADM);
    const r = await Promise.allSettled([consume(s1), consume(s2)]);
    assert.strictEqual(r.filter((x) => x.status === 'fulfilled').length, 2);
    admins = await activeOf('admin');
    assert.strictEqual(admins.length, 10, 'poyga yo\'q');
    assert.strictEqual((await get(`qr_web_slots/${ADM}_admin`)).active, 10);
    const l = await fns.qrWebSessionsList.run({ deviceFingerprintHash: HADM }, ctxOf(ADM));
    assert.strictEqual(l.items.filter((i) => i.target === 'admin').length, 10);
    assert.strictEqual(l.items.filter((i) => i.target === 'user').length, userIds.length);
    AW1 = r[1].value;
  });

  await check('A7 rol tasdiq va consume orasida olib qo\'yilsa — token YO\'Q, QR yopiladi (rol qaytsa ham), audit', async () => {
    await db.doc(`device_binding_rate/qa_p_${ADM2}`).delete();
    const s = await approvedAdmin(ADM2, HADM2);
    await db.doc(`users/${ADM2}`).set({ role: 'user' }, { merge: true });
    await assert.rejects(consume(s), expectCode('permission-denied', 'QR_ADMIN_ROLE_REQUIRED'));
    assert.strictEqual((await get(`qr_login_sessions/${s.sid}`)).status, 'expired');
    assert.strictEqual((await get(`qr_login_watch/${s.watchId}`)).status, 'expired');
    assert.strictEqual((await db.collection('qr_web_sessions').where('qrSessionId', '==', s.sid).get()).size, 0);
    assert.ok((await events(ADM2)).some((e) => e.action === 'qr_consume_refused' && e.channel === 'qr_admin'));
    await db.doc(`users/${ADM2}`).set({ role: 'superadmin' }, { merge: true });
    await assert.rejects(consume(s), expectCode('failed-precondition', 'QR_SESSION_NOT_PENDING'));
    // superadmin ham panel roli: to'liq oqim ishlaydi.
    const w = await consume(await approvedAdmin(ADM2, HADM2));
    assert.strictEqual(w.role, 'superadmin');
  });

  await check('A8 muddat: o\'tgan admin QR — skaner rad; tasdiqdan keyin oyna o\'tsa consume rad', async () => {
    const s = await startAdmin();
    await db.doc(`qr_login_sessions/${s.sid}`).set({ expiresAt: admin.firestore.Timestamp.fromMillis(Date.now() - 1) }, { merge: true });
    await assert.rejects(peek(s.sid, ADM2, HADM2), expectCode('failed-precondition', 'QR_SESSION_INVALID'));
    await assert.rejects(approveAdmin(s.sid, ADM2, HADM2), expectCode('failed-precondition', 'QR_SESSION_INVALID'));
    const s2 = await approvedAdmin(ADM2, HADM2);
    await db.doc(`qr_login_sessions/${s2.sid}`).set({ expiresAt: admin.firestore.Timestamp.fromMillis(Date.now() - 1) }, { merge: true });
    await assert.rejects(consume(s2), expectCode('failed-precondition', 'QR_SESSION_NOT_PENDING'));
  });

  await check('A9 heartbeat (admin): rol bor — uzaytiriladi; rol olinsa — revoked role_lost; adminEnabled=false — admin_disabled; user web ta\'sirlanmaydi', async () => {
    const r = await hb(AW1.webSessionId, ADM);
    assert.strictEqual(r.ok, true);
    assert.strictEqual(r.target, 'admin');
    await db.doc(`users/${ADM}`).set({ role: 'user' }, { merge: true });
    try {
      await assert.rejects(hb(AW1.webSessionId, ADM), (e) => {
        expectCode('permission-denied', 'QR_WEB_SESSION_INVALID')(e);
        assert.strictEqual(e.details.reason, 'role_lost');
        return true;
      });
      const x = await get(`qr_web_sessions/${AW1.webSessionId}`);
      assert.strictEqual(x.status, 'revoked');
      assert.strictEqual(x.revokedBy, 'role_lost');
      assert.ok((await events(ADM)).some((e) => e.action === 'qr_web_revoked' && e.result === 'role_lost'));
      const act = await db.collection('qr_web_sessions').where('phone', '==', ADM).where('status', '==', 'active').get();
      for (const d of act.docs.filter((x) => (x.data().target || 'user') === 'user')) {
        assert.strictEqual((await hb(d.id, ADM)).ok, true, 'oddiy web sessiya rolga bog\'liq emas');
      }
    } finally {
      await db.doc(`users/${ADM}`).set({ role: 'admin' }, { merge: true });
    }
    const w = await consume(await approvedAdmin(ADM2, HADM2));
    await db.doc('server_config/qr_web_login').set({ adminEnabled: false }, { merge: true });
    try {
      await assert.rejects(hb(w.webSessionId, ADM2), (e) => e.details.reason === 'admin_disabled');
      assert.strictEqual((await get(`qr_web_sessions/${w.webSessionId}`)).revokedBy, 'admin_disabled');
    } finally {
      await db.doc('server_config/qr_web_login').set({ adminEnabled: admin.firestore.FieldValue.delete() }, { merge: true });
    }
  });

  await check('A10 begona admin boshqa admin skanerlagan admin QR\'ni tasdiqlay olmaydi; web sessiya (bog\'lanmagan) tasdiqlay olmaydi', async () => {
    const s = await startAdmin();
    await peek(s.sid, ADM, HADM);
    await assert.rejects(approveAdmin(s.sid, ADM2, HADM2), expectCode('permission-denied', 'QR_SESSION_OTHER_USER'));
    await assert.rejects(approveAdmin(s.sid, ADM, H('77')), expectCode('permission-denied', 'DEVICE_NOT_BOUND'));
    assert.strictEqual((await get(`qr_login_sessions/${s.sid}`)).status, 'scanned');
  });

  await check('Q22 OFF ga qaytarilsa: heartbeat/start/consume yopiq (web chiqadi), ro\'yxat va «Чиқиш» ishlaydi (kill switch)', async () => {
    const s = await approvedSession(B, HB);
    const w = await consume(s);
    await setStage('off');
    await assert.rejects(hb(w.webSessionId, B), expectCode('failed-precondition', 'QR_LOGIN_DISABLED'));
    await assert.rejects(start(), expectCode('failed-precondition', 'QR_LOGIN_DISABLED'));
    const l = await fns.qrWebSessionsList.run({ deviceFingerprintHash: HB }, ctxOf(B));
    assert.strictEqual(l.enabled, false);
    assert.strictEqual(l.items.length, 1);
    const r = await fns.qrWebSessionRevoke.run({ webSessionId: w.webSessionId, deviceFingerprintHash: HB }, ctxOf(B));
    assert.strictEqual(r.revoked, 1);
  });

  const passed = results.filter(Boolean).length;
  console.log(`\n${passed}/${results.length} passed`);
  process.exit(passed === results.length ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
