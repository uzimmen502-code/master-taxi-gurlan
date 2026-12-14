/**
 * Ўлик FCM токенини тозалаш (эга 2026-12-14 «қўш») — Firestore Emulator.
 *   firebase emulators:exec --only firestore --project demo-fcmclean "node test/fcm_token_cleanup_cf.test.js"
 *
 * Қулфланади:
 *   H1–H10  `fcm_token_cleanup.js`: ўлик токен ўчади; янгироқ токен қолади (not_current); вақтинча хато — тегилмайди;
 *           такрорий чақирув — ёзувсиз (not_found); бир неча ҳужжат; параллел чақирув ва мижознинг янги токени
 *           билан пойга (CLAUDE.md 22-банд); sendEach responses[i] ↔ targets[i]; логда тўлиқ токен/телефон йўқ.
 *   W1–W5   ҲАҚИҚИЙ `index.js` триггерлари: notifyUserInApp (onTvClipRejected орқали), onOrderCreate (sendEach),
 *           onAdminNewsCreate тарқатмаси. FCM — stub (тармоққа чиқмайди), хатолар — firebase-admin'нинг ўз
 *           `FirebaseMessagingError` и.
 */
'use strict';
const assert = require('assert');
const path = require('path');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-fcmclean';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error(`demo-* loyiha kerak, berilgan: ${process.env.GCLOUD_PROJECT}`);

const fns = require('../index.js');
const admin = require('firebase-admin');
const { createFcmTokenCleanup } = require('../fcm_token_cleanup');
const { FirebaseMessagingError } = require(path.join(path.dirname(require.resolve('firebase-admin')), 'utils', 'error.js'));

const db = admin.firestore();
const FieldValue = admin.firestore.FieldValue;
const srv = (code) => FirebaseMessagingError.fromServerError(code, 'stub');
const DEAD = () => srv('UNREGISTERED'); // messaging/registration-token-not-registered
const tok = (s) => `${s}_${'x'.repeat(140)}_${s.slice(-3)}end`; // ҳақиқийга яқин узунлик

// FCM stub: `admin.messaging` прототипдаги getter — ўз хусусияти билан яширилади (order_news_flow_cf билан бир хил).
const sent = [];
let sendImpl = async () => 'stub-id';
let sendEachImpl = async (ms) => ({ responses: ms.map(() => ({ success: true })), successCount: ms.length, failureCount: 0 });
Object.defineProperty(admin, 'messaging', {
  configurable: true,
  value: () => ({
    send: async (m) => { sent.push(m); return sendImpl(m); },
    sendEach: async (ms) => { sent.push(...ms); return sendEachImpl(ms); },
  }),
});

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) { results.push(false); console.log(`FAIL - ${name} :: ${e.stack || e.message}`); }
};
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
async function reset() {
  await clearEmulator();
  sent.length = 0;
  sendImpl = async () => 'stub-id';
  sendEachImpl = async (ms) => ({ responses: ms.map(() => ({ success: true })), successCount: ms.length, failureCount: 0 });
}
const data = async (p) => (await db.doc(p).get()).data();
const updateTimeOf = async (p) => (await db.doc(p).get()).updateTime.toMillis();
const sink = () => { const lines = []; return { lines, logger: { log: (s) => lines.push(s), error: (s) => lines.push(s) } }; };

const U = '998901234567';
const U9 = '901234567';

async function main() {
  // ═══ Ёрдамчи (fcm_token_cleanup.js) ═══
  await reset();
  await check('H1 ўлик токен ўчади, бошқа майдонлар қолади', async () => {
    const T = tok('h1');
    await db.doc(`users/${U}`).set({ fcmToken: T, name: 'Ali', appLang: 'ru' });
    const api = createFcmTokenCleanup({ db, FieldValue, logger: sink().logger });
    assert.strictEqual(await api.afterSendError(DEAD(), { token: T, refs: [db.doc(`users/${U}`)], source: 't' }), 'removed');
    const d = await data(`users/${U}`);
    assert.ok(!('fcmToken' in d), JSON.stringify(d));
    assert.deepStrictEqual([d.name, d.appLang], ['Ali', 'ru']);
  });

  await reset();
  await check('H2 орада янгироқ токен ёзилган — not_current, янгиси ҚОЛАДИ', async () => {
    await db.doc(`users/${U}`).set({ fcmToken: tok('new') });
    const api = createFcmTokenCleanup({ db, FieldValue, logger: sink().logger });
    assert.strictEqual(await api.afterSendError(DEAD(), { token: tok('old'), refs: [db.doc(`users/${U}`)] }), 'not_current');
    assert.strictEqual((await data(`users/${U}`)).fcmToken, tok('new'));
  });

  await reset();
  await check('H3 вақтинча хато (unavailable/internal/quota/third-party-auth/invalid-argument) — токен қолади, ёзув йўқ', async () => {
    const T = tok('h3');
    await db.doc(`users/${U}`).set({ fcmToken: T });
    const t0 = await updateTimeOf(`users/${U}`);
    const api = createFcmTokenCleanup({ db, FieldValue, logger: sink().logger });
    for (const code of ['UNAVAILABLE', 'INTERNAL', 'QUOTA_EXCEEDED', 'THIRD_PARTY_AUTH_ERROR', 'INVALID_ARGUMENT', 'SENDER_ID_MISMATCH']) {
      assert.strictEqual(await api.afterSendError(srv(code), { token: T, refs: [db.doc(`users/${U}`)] }), 'skipped_transient', code);
    }
    assert.strictEqual(await api.afterSendError(new Error('fcm down'), { token: T, refs: [db.doc(`users/${U}`)] }), 'skipped_transient');
    assert.strictEqual((await data(`users/${U}`)).fcmToken, T);
    assert.strictEqual(await updateTimeOf(`users/${U}`), t0, 'hujjatga yozilmadi');
  });

  await reset();
  await check('H4 такрорий чақирув — ҳеч нарса қилмайди (not_found, ёзув йўқ); ҳужжат йўқ — яратилмайди', async () => {
    const T = tok('h4');
    await db.doc(`users/${U}`).set({ fcmToken: T, name: 'Ali' });
    const api = createFcmTokenCleanup({ db, FieldValue, logger: sink().logger });
    const ref = db.doc(`users/${U}`);
    assert.strictEqual(await api.afterSendError(DEAD(), { token: T, refs: [ref] }), 'removed');
    const t1 = await updateTimeOf(`users/${U}`);
    assert.strictEqual(await api.afterSendError(DEAD(), { token: T, refs: [ref] }), 'not_found');
    assert.strictEqual(await api.afterSendError(srv('InvalidRegistration'), { token: T, refs: [ref] }), 'not_found');
    assert.strictEqual(await updateTimeOf(`users/${U}`), t1, 'ikkinchi chaqiruv yozmadi');
    assert.strictEqual(await api.afterSendError(DEAD(), { token: T, refs: [db.doc('users/998900000000')] }), 'not_found');
    assert.strictEqual((await db.doc('users/998900000000').get()).exists, false);
  });

  await reset();
  await check('H5 бир неча ҳужжат: қиймати тенг бўлганлардан ўчади, бошқа токенли ҳужжат қолади', async () => {
    const T = tok('h5');
    await db.doc(`users/${U}`).set({ fcmToken: T });
    await db.doc(`users/${U9}`).set({ fcmToken: T });
    await db.doc(`drivers/${U}`).set({ fcmToken: tok('drv'), name: 'D' });
    const api = createFcmTokenCleanup({ db, FieldValue, logger: sink().logger });
    const r = await api.afterSendError(DEAD(), { token: T, refs: [db.doc(`users/${U}`), db.doc(`users/${U9}`), db.doc(`drivers/${U}`), db.doc(`users/${U}`)] });
    assert.strictEqual(r, 'removed');
    assert.ok(!('fcmToken' in (await data(`users/${U}`))));
    assert.ok(!('fcmToken' in (await data(`users/${U9}`))));
    assert.strictEqual((await data(`drivers/${U}`)).fcmToken, tok('drv'));
  });

  await reset();
  await check('H6 параллел 8 чақирув — фақат БИТТА removed, қолгани not_found', async () => {
    const T = tok('h6');
    await db.doc(`users/${U}`).set({ fcmToken: T });
    const api = createFcmTokenCleanup({ db, FieldValue, logger: sink().logger });
    const rs = await Promise.all(Array.from({ length: 8 }, () => api.afterSendError(DEAD(), { token: T, refs: [db.doc(`users/${U}`)] })));
    assert.strictEqual(rs.filter((x) => x === 'removed').length, 1, JSON.stringify(rs));
    assert.strictEqual(rs.filter((x) => x === 'not_found').length, 7, JSON.stringify(rs));
  });

  await reset();
  await check('H7 пойга: тозалаш ва мижознинг янги токени бир вақтда — янги токен ҲЕЧ ҚАЧОН ўчмайди (12 марта)', async () => {
    const api = createFcmTokenCleanup({ db, FieldValue, logger: sink().logger });
    const ref = db.doc(`users/${U}`);
    for (let i = 0; i < 12; i += 1) {
      const oldT = tok(`old${i}`);
      const newT = tok(`new${i}`);
      await ref.set({ fcmToken: oldT, name: 'Ali' });
      const write = ref.set({ fcmToken: newT }, { merge: true }); // FcmService._saveToken каби merge
      const [r] = await Promise.all([api.afterSendError(DEAD(), { token: oldT, refs: [ref] }), write]);
      assert.ok(['removed', 'not_current'].includes(r), r);
      assert.strictEqual((await data(`users/${U}`)).fcmToken, newT, `iter ${i}: ${r}`);
    }
  });

  await reset();
  await check('H8 sendEach: responses[i] ↔ targets[i] — фақат ўлик ва жорий токенлар ўчади, жамланма тўғри', async () => {
    const ids = ['998900000001', '998900000002', '998900000003', '998900000004', '998900000005'];
    const T = ids.map((x) => tok(x));
    for (let i = 0; i < ids.length; i += 1) await db.doc(`users/${ids[i]}`).set({ fcmToken: T[i] });
    await db.doc(`users/${ids[3]}`).set({ fcmToken: tok('rotated') }); // D: орада янгиланган
    const targets = ids.map((id, i) => ({ token: T[i], refs: [db.doc(`users/${id}`)] }));
    const resp = { responses: [
      { success: false, error: DEAD() },                       // A — ўлик
      { success: true, messageId: 'm' },                       // B — етди
      { success: false, error: srv('UNAVAILABLE') },           // C — вақтинча
      { success: false, error: DEAD() },                       // D — ўлик, лекин токен янгиланган
      { success: false, error: srv('InvalidRegistration') },   // E — invalid-registration-token
    ] };
    const { lines, logger } = sink();
    const api = createFcmTokenCleanup({ db, FieldValue, logger });
    const sum = await api.afterSendEach(resp, targets, { source: 't' });
    assert.deepStrictEqual(sum, { failed: 4, dead: 3, removed: 2, notCurrent: 1, notFound: 0, skippedTransient: 1, cleanupFailed: 0 });
    assert.ok(!('fcmToken' in (await data(`users/${ids[0]}`))));
    assert.strictEqual((await data(`users/${ids[1]}`)).fcmToken, T[1]);
    assert.strictEqual((await data(`users/${ids[2]}`)).fcmToken, T[2]);
    assert.strictEqual((await data(`users/${ids[3]}`)).fcmToken, tok('rotated'));
    assert.ok(!('fcmToken' in (await data(`users/${ids[4]}`))));
    const batch = lines.map((s) => JSON.parse(s)).find((o) => o.action === 'fcmTokenCleanupBatch');
    assert.deepStrictEqual(batch.transientCodes, { 'messaging/server-unavailable': 1 });
  });

  await reset();
  await check('H9 лог: action/result/errorCode/userIdTail(4)/tokenTail(6); тўлиқ токен ва телефон ЙЎҚ', async () => {
    const T = tok('h9');
    await db.doc(`users/${U}`).set({ fcmToken: T });
    const { lines, logger } = sink();
    const api = createFcmTokenCleanup({ db, FieldValue, logger });
    await api.afterSendError(DEAD(), { token: T, refs: [db.doc(`users/${U}`)], source: 'notifyUserInApp' });
    await api.afterSendError(DEAD(), { token: T, refs: [db.doc(`users/${U}`)], source: 'notifyUserInApp' });
    await api.afterSendError(srv('INTERNAL'), { token: T, refs: [db.doc(`users/${U}`)], source: 'notifyUserInApp' });
    const objs = lines.map((s) => JSON.parse(s));
    assert.deepStrictEqual(objs.map((o) => o.result), ['removed', 'not_found', 'skipped_transient']);
    for (const o of objs) {
      assert.strictEqual(o.action, 'fcmTokenCleanup');
      assert.strictEqual(o.userIdTail, '4567');
      assert.strictEqual(o.tokenTail, T.slice(-6));
      assert.strictEqual(o.source, 'notifyUserInApp');
    }
    assert.deepStrictEqual(objs.map((o) => o.errorCode), ['messaging/registration-token-not-registered', 'messaging/registration-token-not-registered', 'messaging/internal-error']);
    const all = lines.join('\n');
    assert.ok(!all.includes(T) && !all.includes(U), all);
  });

  // ═══ Уланиш (ҲАҚИҚИЙ index.js) ═══
  const OWNER = '998901000021';
  const changeOf = (id, before, afterSnap) => ({ before: { id, data: () => before }, after: afterSnap });
  async function rejectClip(id) {
    const before = { status: 'active', ownerPhone: OWNER, title: 'Klip', category: 'news' };
    const ref = db.collection('tv_clips').doc(id);
    await ref.set({ ...before, status: 'blocked', rejectReason: 'Sifat' });
    return fns.onTvClipRejected.run(changeOf(id, before, await ref.get()), { params: { clipId: id } });
  }
  const ownerNews = async () => (await db.collection('admin_news').where('targetUserId', '==', OWNER).get()).size;
  async function captureConsole(fn) {
    const lines = [];
    const [ol, oe] = [console.log, console.error];
    console.log = (...a) => { lines.push(a.join(' ')); };
    console.error = (...a) => { lines.push(a.join(' ')); };
    try { await fn(); } finally { console.log = ol; console.error = oe; }
    return lines;
  }

  await reset();
  await check('W1 notifyUserInApp: registration-token-not-registered → users.fcmToken ўчади, хабар лентада, функция йиқилмайди', async () => {
    const T = tok('w1');
    await db.doc(`users/${OWNER}`).set({ role: 'user', fcmToken: T, appLang: 'uz_Cyrl' });
    sendImpl = async () => { throw DEAD(); };
    const logs = await captureConsole(() => rejectClip('c1'));
    assert.strictEqual(sent.length, 1, 'push urinildi');
    assert.ok(!('fcmToken' in (await data(`users/${OWNER}`))), 'o\'lik token o\'chdi');
    assert.strictEqual((await data(`users/${OWNER}`)).appLang, 'uz_Cyrl');
    assert.strictEqual(await ownerNews(), 1);
    const line = logs.find((s) => s.includes('"fcmTokenCleanup"'));
    assert.ok(line && JSON.parse(line).result === 'removed' && JSON.parse(line).source === 'notifyUserInApp', logs.join('\n'));
    assert.ok(!logs.some((s) => s.includes(T)), 'to\'liq token logda yo\'q');
    // кейинги хабар — токен йўқ, push уринилмайди (бекорга юбориш тугади)
    sent.length = 0;
    await rejectClip('c2');
    assert.strictEqual(sent.length, 0);
    assert.strictEqual(await ownerNews(), 2);
  });

  await reset();
  await check('W2 notifyUserInApp: вақтинча хато (server-unavailable) → токен ҚОЛАДИ', async () => {
    const T = tok('w2');
    await db.doc(`users/${OWNER}`).set({ role: 'user', fcmToken: T });
    sendImpl = async () => { throw srv('UNAVAILABLE'); };
    await captureConsole(() => rejectClip('c3'));
    assert.strictEqual((await data(`users/${OWNER}`)).fcmToken, T);
  });

  await reset();
  await check('W3 notifyUserInApp: юбориш пайтида қурилма янги токен ёзди → эскиси ўлик бўлса ҳам ЯНГИСИ қолади', async () => {
    const oldT = tok('w3old');
    const newT = tok('w3new');
    await db.doc(`users/${OWNER}`).set({ role: 'user', fcmToken: oldT });
    sendImpl = async () => {
      await db.doc(`users/${OWNER}`).set({ fcmToken: newT }, { merge: true }); // onTokenRefresh
      throw DEAD();
    };
    const logs = await captureConsole(() => rejectClip('c4'));
    assert.strictEqual((await data(`users/${OWNER}`)).fcmToken, newT);
    const line = logs.find((s) => s.includes('"fcmTokenCleanup"'));
    assert.strictEqual(JSON.parse(line).result, 'not_current', line);
  });

  await reset();
  await check('W4 onOrderCreate (sendEach): ўлик жавоб ЎША индексдаги админ токенига боғланади; бошқалари қолади', async () => {
    const A1 = '998901000031'; const A2 = '998901000032'; const DP = '998901000033'; const CU = '998901000020';
    const t = { [A1]: tok('a1'), [A2]: tok('a2'), [DP]: tok('dp'), [CU]: tok('cu') };
    await db.doc(`users/${A1}`).set({ role: 'admin', fcmToken: t[A1] });
    await db.doc(`users/${A2}`).set({ role: 'superadmin', fcmToken: t[A2] });
    await db.doc(`users/${DP}`).set({ role: 'dispatcher', fcmToken: t[DP] });
    await db.doc(`users/${CU}`).set({ role: 'user', fcmToken: t[CU] });
    const verdict = { [t[A1]]: { success: false, error: DEAD() }, [t[DP]]: { success: false, error: srv('INTERNAL') } };
    sendEachImpl = async (ms) => ({ responses: ms.map((m) => verdict[m.token] || { success: true }), successCount: 0 });
    const ref = db.collection('orders').doc('o1');
    await ref.set({ userPhone: CU, type: 'bread', status: 'new', total: 12000, items: [] });
    await captureConsole(async () => fns.onOrderCreate.run(await ref.get(), { eventId: 'e-w4', params: { orderId: 'o1' } }));
    assert.ok(sent.filter((m) => m.data && m.data.type === 'new_order').length === 3, 'uchta xodimga yuborildi');
    assert.ok(!('fcmToken' in (await data(`users/${A1}`))), 'o\'lik admin tokeni o\'chdi');
    assert.strictEqual((await data(`users/${A2}`)).fcmToken, t[A2]);
    assert.strictEqual((await data(`users/${DP}`)).fcmToken, t[DP], 'vaqtincha xato — qoldi');
    assert.strictEqual((await data(`users/${CU}`)).fcmToken, t[CU]);
  });

  await reset();
  await check('W5 onAdminNewsCreate тарқатмаси (audience all): ўлик токенлар ўчади, қолганлари ва push сони тўғри', async () => {
    const ids = ['998901000041', '998901000042', '998901000043'];
    for (const id of ids) await db.doc(`users/${id}`).set({ role: 'user', fcmToken: tok(id) });
    const deadSet = new Set([tok(ids[0]), tok(ids[2])]);
    sendEachImpl = async (ms) => {
      const responses = ms.map((m) => (deadSet.has(m.token) ? { success: false, error: DEAD() } : { success: true }));
      return { responses, successCount: responses.filter((r) => r.success).length };
    };
    const ref = db.collection('admin_news').doc('b1');
    await ref.set({ title: 'Salom', body: 'Matn', category: 'info', audience: 'all', targetUserId: '', source: 'admin_compose', createdAt: new Date() });
    await captureConsole(async () => fns.onAdminNewsCreate.run(await ref.get(), { params: { newsId: 'b1' } }));
    assert.ok(!('fcmToken' in (await data(`users/${ids[0]}`))));
    assert.strictEqual((await data(`users/${ids[1]}`)).fcmToken, tok(ids[1]));
    assert.ok(!('fcmToken' in (await data(`users/${ids[2]}`))));
    assert.strictEqual((await data('admin_news/b1')).pushSentCount, 1);
  });

  const passed = results.filter(Boolean).length;
  console.log(`\n${passed} passed, ${results.length - passed} failed`);
  process.exit(passed === results.length ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
