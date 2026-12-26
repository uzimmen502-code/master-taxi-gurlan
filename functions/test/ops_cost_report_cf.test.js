/**
 * «Харажатлар ҳисоботи» (functions/ops_cost_report.js, эга 2026-12-06) — Firestore Emulator:
 * Budget хабари идемпотентлиги (Pub/Sub messageId), эски хабар ҳолатни эзмаслиги, бузуқ хабар далили,
 * кунлик ҳисобот ёзилиши/қайта ёзилиши (UNKNOWN = null), конфиг, callable рухсати ва жавоби.
 *
 *   firebase emulators:exec --only firestore --project demo-ops-cost \
 *     "node functions/test/ops_cost_report_cf.test.js"
 */
'use strict';
const assert = require('assert');
const admin = require('firebase-admin');
const functions = require('firebase-functions');
const fs = require('fs');
const path = require('path');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-ops-cost';
admin.initializeApp({ projectId: process.env.GCLOUD_PROJECT });
const db = admin.firestore();
const R = require('../ops_cost_report');

const SUPER = '998901110001';
const ADMIN = '998901110002';
const DISPATCHER = '998901110003';
const FINANCE = '998901110004';
const USER = '998901110005';
const OWNER = '998912778777';

let nowMs = Date.parse('2026-12-06T04:00:00Z'); // 09:00 Тошкент
let monitoring = null;
// Эга push'и (эга 2026-12-25): index.js `notifyUserInApp` ўрнига ёзиб олувчи сохта — чақирувлар текширилади.
const notifyCalls = [];
let notifyFail = false;
const api = {};
R.attachOpsCostReport(api, {
  functions, db, admin,
  notifyUserInApp: async (args) => { if (notifyFail) throw new Error('FCM_DOWN'); notifyCalls.push(args); },
  callerPhone: (ctx) => String((ctx.auth && ctx.auth.token && ctx.auth.token.phone_number) || '').replace(/\D/g, ''),
  canonicalUid: (v) => { const d = String(v || '').replace(/\D/g, ''); return d.length === 9 ? `998${d}` : d; },
  nowMs: () => nowMs,
  monitoringFactory: () => monitoring,
});
const ctxOf = (phone) => ({ auth: { uid: `u_${phone}`, token: phone ? { phone_number: `+${phone}` } : {} } });
const call = (ctx, data = {}) => api.getOpsCostReport.run(data, ctx);
const codeOf = async (p) => { try { await p; return 'OK'; } catch (e) { return (e.details && e.details.code) || e.message; } };

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.message}`);
  }
};
async function wipe(col) {
  const s = await db.collection(col).get();
  await Promise.all(s.docs.map((d) => d.ref.delete()));
}
const b64 = (o) => Buffer.from(typeof o === 'string' ? o : JSON.stringify(o), 'utf8').toString('base64');
const budgetMsg = (extra = {}) => ({
  data: b64({
    budgetDisplayName: 'AVA ойлик', costAmount: 12.345, costIntervalStart: '2026-12-01T08:00:00Z',
    budgetAmount: 35, budgetAmountType: 'SPECIFIED_AMOUNT', currencyCode: 'USD', ...extra,
  }),
  attributes: { billingAccountId: '01D4EE-079462-DFD6EC', budgetId: 'budget-1', schemaVersion: '1.0' },
});
const publish = (msg, eventId, iso) => api.onBillingBudgetAlert.run(msg, { eventId, timestamp: iso });
const STATE_ID = '2026-12_budget-1';

function fakeMonitoring(values, top) {
  const byType = Object.fromEntries(R.METRICS.map((m) => [m.type, m.key]));
  const seen = [];
  return {
    seen,
    async sum(type, w) {
      seen.push(w.dateKey);
      const v = values[byType[type]];
      return v == null ? { value: null, reason: 'NO_DATA' } : (typeof v === 'string' ? { value: null, reason: v } : { value: v, reason: null });
    },
    async topFunctions() { return top; },
  };
}
const NORMAL = { firestoreReads: 90000, firestoreWrites: 300, firestoreDeletes: 4, gen1Executions: 20000, cloudRunRequests: 5, logBytes: 60000000 };

async function main() {
  await Promise.all(['users', R.COL_EVENTS, R.COL_STATE, R.COL_REPORTS, 'server_config', 'order_index', 'orders'].map(wipe));
  await Promise.all([
    db.collection('users').doc(SUPER).set({ role: 'superadmin' }),
    db.collection('users').doc(ADMIN).set({ role: 'admin' }),
    db.collection('users').doc(DISPATCHER).set({ role: 'dispatcher' }),
    db.collection('users').doc(FINANCE).set({ role: 'finance' }),
    db.collection('users').doc(USER).set({ role: 'user' }),
    db.collection('users').doc(OWNER).set({ role: 'user' }),
  ]);

  // ── Budget → Pub/Sub ──
  await check('C1 яроқли хабар: тарих + ойлик ҳолат, пул бутун цент', async () => {
    await publish(budgetMsg(), 'msg-1', '2026-12-05T10:00:00Z');
    const ev = (await db.collection(R.COL_EVENTS).doc('msg-1').get()).data();
    assert.strictEqual(ev.valid, true);
    assert.strictEqual(ev.applied, true);
    assert.strictEqual(ev.costMinor, 1235, '12.345 → 1235 (ROUND_HALF_UP)');
    const st = (await db.collection(R.COL_STATE).doc(STATE_ID).get()).data();
    assert.strictEqual(st.costMinor, 1235);
    assert.strictEqual(st.budgetMinor, 3500);
    assert.strictEqual(st.usedBp, 3528);
    assert.strictEqual(st.periodMonth, '2026-12');
    assert.strictEqual(st.lastMessageId, 'msg-1');
    assert.strictEqual(st.messagesApplied, 1);
    assert.strictEqual(st.alertThresholdBp, null);
    assert.strictEqual(st.billingAccountTail, 'D6EC');
  });
  await check('C2 шу messageId қайта келса (Pub/Sub қайта етказиш) — ҳеч нарса ёзилмайди', async () => {
    await publish(budgetMsg({ costAmount: 99 }), 'msg-1', '2026-12-05T10:00:00Z');
    const r = await R.ingestBudgetMessage({ db, admin, message: budgetMsg({ costAmount: 99 }), messageId: 'msg-1', publishTimeMs: Date.parse('2026-12-05T11:00:00Z') });
    assert.strictEqual(r.result, 'duplicate');
    assert.strictEqual((await db.collection(R.COL_EVENTS).get()).size, 1);
    const st = (await db.collection(R.COL_STATE).doc(STATE_ID).get()).data();
    assert.strictEqual(st.costMinor, 1235);
    assert.strictEqual(st.messagesApplied, 1);
  });
  await check('C3 янгироқ хабар ҳолатни янгилайди; поғона ошди', async () => {
    await publish(budgetMsg({ costAmount: 21, alertThresholdExceeded: 0.5 }), 'msg-2', '2026-12-05T16:00:00Z');
    const st = (await db.collection(R.COL_STATE).doc(STATE_ID).get()).data();
    assert.strictEqual(st.costMinor, 2100);
    assert.strictEqual(st.alertThresholdBp, 5000);
    assert.strictEqual(st.lastMessageId, 'msg-2');
    assert.strictEqual(st.messagesApplied, 2);
  });
  await check('C4 кечикиб келган эски хабар ҳолатни ЭЗМАЙДИ (тарихда applied:false)', async () => {
    const r = await R.ingestBudgetMessage({ db, admin, message: budgetMsg({ costAmount: 30 }), messageId: 'msg-old', publishTimeMs: Date.parse('2026-12-05T12:00:00Z') });
    assert.strictEqual(r.result, 'stale');
    const ev = (await db.collection(R.COL_EVENTS).doc('msg-old').get()).data();
    assert.strictEqual(ev.applied, false);
    assert.strictEqual(ev.skipReason, 'STALE');
    const st = (await db.collection(R.COL_STATE).doc(STATE_ID).get()).data();
    assert.strictEqual(st.costMinor, 2100);
    assert.strictEqual(st.lastMessageId, 'msg-2');
  });
  await check('C5 бузуқ хабар: далил тарихда (valid:false), ҳолат ўзгармайди; ID йўқ — ҳеч нарса', async () => {
    await publish({ data: b64('{oops'), attributes: {} }, 'msg-bad', '2026-12-05T17:00:00Z');
    const ev = (await db.collection(R.COL_EVENTS).doc('msg-bad').get()).data();
    assert.strictEqual(ev.valid, false);
    assert.strictEqual(ev.errorCode, 'BUDGET_DATA_NOT_JSON');
    assert.ok(typeof ev.rawDataBase64 === 'string' && ev.rawDataBase64.length > 0);
    assert.strictEqual((await db.collection(R.COL_STATE).doc(STATE_ID).get()).data().costMinor, 2100);
    const before = (await db.collection(R.COL_EVENTS).get()).size;
    const r = await R.ingestBudgetMessage({ db, admin, message: budgetMsg(), messageId: '', publishTimeMs: 1 });
    assert.strictEqual(r.errorCode, 'BUDGET_MESSAGE_ID_INVALID');
    await publish(budgetMsg(), undefined, '2026-12-05T17:00:00Z');
    assert.strictEqual((await db.collection(R.COL_EVENTS).get()).size, before);
  });

  // ── Кунлик ҳисобот ──
  await check('C6 09:00 Тошкент — «кеча» (2026-12-05) ҳисоботи ёзилади, budget ҳолати билан; «Илова пульси» — Тошкент куни чегараси бўйича', async () => {
    monitoring = fakeMonitoring(NORMAL, { items: [{ name: 'getMarketFeed', executions: 5000 }], reason: null });
    // Пульс манбалари (эга 2026-12-25): Тошкент куни 2026-12-05 = [12-04T19:00Z, 12-05T19:00Z)
    const T = (iso) => admin.firestore.Timestamp.fromMillis(Date.parse(iso));
    const b = db.batch();
    // lastActiveAt (фаоллар, кечадан бери): 1 — кеча ✓, 2 — бугун эрталаб ✓ (юқори чегарасиз), 3 — 2 кун олдин ✗, 4 — майдон йўқ ✗
    b.set(db.collection('users').doc('998900000001'), { role: 'user', createdAt: T('2026-12-04T19:00:00Z'), lastActiveAt: T('2026-12-05T10:00:00Z') }); // ✓ биринчи сония
    b.set(db.collection('users').doc('998900000002'), { role: 'user', createdAt: T('2026-12-05T18:59:59Z'), lastActiveAt: T('2026-12-05T20:00:00Z') }); // ✓ охирги сония
    b.set(db.collection('users').doc('998900000003'), { role: 'user', createdAt: T('2026-12-05T19:00:00Z'), lastActiveAt: T('2026-12-03T10:00:00Z') }); // ✗ кейинги кун
    b.set(db.collection('users').doc('998900000004'), { role: 'user', createdAt: T('2026-12-04T18:59:59Z') }); // ✗ олдинги кун
    b.set(db.collection('order_index').doc('courier_a'), { module: 'courier', createdAt: T('2026-12-05T05:00:00Z') });
    b.set(db.collection('order_index').doc('restaurant_b'), { module: 'restaurant', createdAt: T('2026-12-05T10:00:00Z') });
    b.set(db.collection('order_index').doc('old_c'), { module: 'courier', createdAt: T('2026-12-03T10:00:00Z') });
    b.set(db.collection('orders').doc('sm1'), { type: 'platform', subtype: 'supermarket', createdAt: T('2026-12-05T06:00:00Z') });
    b.set(db.collection('orders').doc('sm2'), { type: 'platform', subtype: 'supermarket', createdAt: T('2026-12-05T12:00:00Z') });
    b.set(db.collection('orders').doc('wh1'), { type: 'platform', subtype: 'wholesale', createdAt: T('2026-12-05T12:00:00Z') });
    b.set(db.collection('orders').doc('sm_old'), { type: 'platform', subtype: 'supermarket', createdAt: T('2026-12-04T12:00:00Z') });
    b.set(db.collection('orders').doc('bread1'), { type: 'bread', createdAt: T('2026-12-05T12:00:00Z') });
    await b.commit();
    await api.opsCostReportDaily.run({}, {});
    assert.deepStrictEqual([...new Set(monitoring.seen)], ['2026-12-05']);
    const rep = (await db.collection(R.COL_REPORTS).doc('2026-12-05').get()).data();
    assert.strictEqual(rep.date, '2026-12-05');
    assert.strictEqual(rep.dayBasis, 'Asia/Tashkent');
    assert.strictEqual(rep.windowStartIso, '2026-12-04T19:00:00.000Z');
    assert.strictEqual(rep.metrics.firestoreReads.value, 90000);
    assert.strictEqual(rep.metrics.firestoreReads.norm, 85850);
    assert.strictEqual(rep.metrics.firestoreReads.status, 'OK');
    assert.strictEqual(rep.overallStatus, 'OK');
    assert.strictEqual(rep.budget.status, 'OK');
    assert.strictEqual(rep.budget.items[0].costMinor, 2100);
    assert.strictEqual(rep.topFunctions.items[0].name, 'getMarketFeed');
    assert.ok(rep.generatedAt && typeof rep.generatedAt.toMillis === 'function');
    assert.strictEqual(rep.ownerActionRequired, false);
    assert.deepStrictEqual(rep.pulse, {
      newUsers: { value: 2, reason: null },
      orders: { value: 2, reason: null },
      smOrders: { value: 2, reason: null },
      activeUsers: { value: 2, reason: null },
    }, 'пульс: чегара сониялари, модуллар, subtype, кун чегараси, фаоллар кечадан бери');
    assert.strictEqual(rep.overallStatus, 'OK', 'пульс ҳолатга таъсир қилмайди');
    // Эга push'и (эга 2026-12-25): фақат эга рақамига, детерминистик admin_news ID, НЕЙТРАЛ матн, белги ҳужжатда.
    assert.strictEqual(notifyCalls.length, 1, 'эга рақамига битта push');
    const n = notifyCalls[0];
    assert.strictEqual(n.userId, OWNER);
    assert.strictEqual(n.source, R.NEWS_SOURCE);
    assert.strictEqual(n.dataType, R.NEWS_SOURCE);
    assert.strictEqual(n.screen, R.NEWS_SOURCE, 'илова push_navigation шу экранни очади');
    assert.strictEqual(n.newsDocId, R.NEWS_DOC_ID, 'детерминистик — «Хабарлар»да фақат охиргиси, коллекция ўсмайди');
    assert.ok(n.title.includes('2026-12-05'), n.title);
    assert.strictEqual(n.body, R.PUSH_TEXT.body[0], 'users.appLang йўқ → uz_Cyrl; нейтрал — ҳолат йўқ');
    assert.deepStrictEqual(n.extraNews, { reportDate: '2026-12-05' }, 'admin_news бандида ҳолат ЙЎҚ (админлар ўқийди)');
    assert.deepStrictEqual(n.extraData, { date: '2026-12-05', status: 'OK' });
    const marked = (await db.collection(R.COL_REPORTS).doc('2026-12-05').get()).data();
    assert.strictEqual(marked.notifiedAtMs, nowMs, 'push белгиси ҳисобот ҳужжатида');
  });
  await check('C6b пульс фаоллар: оралиқда ҳеч ким йўқ, лекин майдон бор → 0 (ҳақиқий); майдон ҳеч қаерда йўқ → NOT_TRACKED (0 эмас)', async () => {
    const p1 = await R.loadPulse({ db, admin, window: R.tashkentDayWindow('2027-01-01') });
    assert.deepStrictEqual(p1.activeUsers, { value: 0, reason: null });
    const FV = admin.firestore.FieldValue;
    const us = await db.collection('users').where('lastActiveAt', '>', admin.firestore.Timestamp.fromMillis(0)).get();
    assert.strictEqual(us.size, 3);
    const b = db.batch();
    us.docs.forEach((d) => b.update(d.ref, { lastActiveAt: FV.delete() }));
    await b.commit();
    const p2 = await R.loadPulse({ db, admin, window: R.tashkentDayWindow('2026-12-05') });
    assert.deepStrictEqual(p2.activeUsers, { value: null, reason: 'NOT_TRACKED' }, 'майдон йўқ — 0 эмас');
    assert.strictEqual(p2.newUsers.value, 2, 'бошқа кўрсаткичлар ўзгармайди');
  });
  await check('C7 қайта ишга тушса — ўша ҳужжат тўлиқ алмашади; маълумот йўқ → null (0 эмас)', async () => {
    monitoring = fakeMonitoring({ ...NORMAL, firestoreWrites: 4900000, logBytes: null, firestoreReads: 'PERMISSION_DENIED' }, { items: null, reason: 'PERMISSION_DENIED' });
    await api.opsCostReportDaily.run({}, {});
    assert.strictEqual((await db.collection(R.COL_REPORTS).get()).size, 1);
    const rep = (await db.collection(R.COL_REPORTS).doc('2026-12-05').get()).data();
    assert.strictEqual(rep.metrics.firestoreWrites.status, 'ANOMALY');
    assert.strictEqual(rep.metrics.logBytes.value, null);
    assert.strictEqual(rep.metrics.logBytes.status, 'UNKNOWN');
    assert.strictEqual(rep.metrics.firestoreReads.value, null);
    assert.strictEqual(rep.metrics.firestoreReads.reason, 'PERMISSION_DENIED');
    assert.deepStrictEqual(rep.topFunctions.items, [], 'эски топ рўйхати қолиб кетмади');
    assert.strictEqual(rep.monitoringStatus, 'ERROR');
    assert.deepStrictEqual(rep.anomalies, ['firestoreWrites']);
    assert.strictEqual(rep.ownerActionRequired, true);
    assert.strictEqual(notifyCalls.length, 1, 'қайта ишга тушганда иккинчи push ЙЎҚ (такрор-гард)');
    assert.strictEqual(rep.notifiedAtMs, nowMs, 'белги тўлиқ алмаштиришдан кейин қайта ёзилган — учинчи тик ҳам жим');
  });
  await check('C8 меъёр `server_config/ops_cost_report` дан; нотўғри майдон — сукут + огоҳлантириш', async () => {
    await db.collection('server_config').doc('ops_cost_report').set({ norms: { firestoreWrites: 1000000, firestoreReads: 'many' }, anomalyFactor: 10 });
    monitoring = fakeMonitoring({ ...NORMAL, firestoreWrites: 4900000 }, { items: [], reason: null });
    const rep = await R.runDailyReport({ db, admin, monitoring, dateKey: '2026-12-04' });
    assert.strictEqual(rep.metrics.firestoreWrites.norm, 1000000);
    assert.strictEqual(rep.metrics.firestoreWrites.status, 'HIGH', '4.9× < 10×');
    assert.strictEqual(rep.metrics.firestoreReads.norm, 85850);
    assert.strictEqual(rep.configSource, 'server_config');
    assert.deepStrictEqual(rep.configWarnings, ['NORM_INVALID:firestoreReads']);
    assert.strictEqual(rep.thresholds.anomalyFactor, 10);
    await db.collection('server_config').doc('ops_cost_report').delete();
  });
  await check('C8b push: аномалия — ANOMALY матни (рўйхат), тил users.appLang=ru; push хатоси ҳисоботни тўхтатмайди ва белги қўйилмайди (кейинги тик қайта юборади); тузилмаса — «тузилмади» push\'и', async () => {
    await db.collection('users').doc(OWNER).set({ role: 'user', appLang: 'ru' });
    nowMs = Date.parse('2026-12-08T04:00:00Z'); // 09:00 Тошкент → «кеча» 2026-12-07
    monitoring = fakeMonitoring({ ...NORMAL, firestoreReads: 900000, firestoreWrites: 4900000 }, { items: [], reason: null });
    await api.opsCostReportDaily.run({}, {});
    assert.strictEqual(notifyCalls.length, 2);
    const n = notifyCalls[1];
    assert.ok(n.title.includes('2026-12-07') && n.title.startsWith('📊'), n.title);
    assert.strictEqual(n.body, R.PUSH_TEXT.body[2], 'ru, нейтрал — аномалия матнда йўқ');
    assert.deepStrictEqual(n.extraNews, { reportDate: '2026-12-07' });
    assert.strictEqual(n.extraData.status, 'ANOMALY', 'ҳолат фақат FCM data (эга қурилмаси)');
    assert.ok(n.body.length <= R.PUSH_BODY_MAX);
    // push хатоси: ҳисобот ёзилади, белги йўқ → кейинги тик қайта юборади
    await db.collection(R.COL_REPORTS).doc('2026-12-07').delete();
    notifyFail = true;
    await api.opsCostReportDaily.run({}, {});
    let rep = (await db.collection(R.COL_REPORTS).doc('2026-12-07').get()).data();
    assert.strictEqual(rep.overallStatus, 'ANOMALY', 'ҳисобот барибир ёзилган');
    assert.strictEqual(rep.notifiedAtMs, undefined, 'push кетмади — белги йўқ');
    assert.strictEqual(notifyCalls.length, 2);
    notifyFail = false;
    await api.opsCostReportDaily.run({}, {});
    assert.strictEqual(notifyCalls.length, 3, 'белги йўқ эди — қайта юборилди');
    rep = (await db.collection(R.COL_REPORTS).doc('2026-12-07').get()).data();
    assert.strictEqual(rep.notifiedAtMs, nowMs);
    // ҳисобот тузилмади (Monitoring мижози йўқ) → «тузилмади» push\'и, ҳужжат ёзилмайди
    await db.collection(R.COL_REPORTS).doc('2026-12-07').delete();
    monitoring = null;
    await api.opsCostReportDaily.run({}, {});
    assert.strictEqual(notifyCalls.length, 4);
    assert.ok(notifyCalls[3].title.startsWith('⚠️') && notifyCalls[3].title.includes('2026-12-07'), notifyCalls[3].title);
    assert.strictEqual(notifyCalls[3].body, R.PUSH_TEXT.failedBody[2]);
    assert.deepStrictEqual(notifyCalls[3].extraNews, { reportDate: '2026-12-07' });
    assert.strictEqual(notifyCalls[3].extraData.status, 'FAILED');
    assert.strictEqual((await db.collection(R.COL_REPORTS).doc('2026-12-07').get()).exists, false);
    // тозалаш — кейинги текширувлар (C11: 14 кун) ўзгармасин
    await db.collection('users').doc(OWNER).set({ role: 'user' });
    nowMs = Date.parse('2026-12-06T04:00:00Z');
    monitoring = fakeMonitoring(NORMAL, { items: [], reason: null });
  });
  await check('C8c цикл йўқ (манба): index.js notifyUserInApp admin_news\'ни pushDirect:true билан ёзади, onAdminNewsCreate pushDirect\'да push\'ни ТАКРОРЛАМАЙДИ; attach deps\'да notifyUserInApp бор', () => {
    const idx = fs.readFileSync(path.join(__dirname, '..', 'index.js'), 'utf8');
    const nu = idx.indexOf('async function notifyUserInApp(');
    assert.ok(nu > 0);
    assert.ok(idx.slice(nu, nu + 2500).includes('pushDirect: true'), 'notifyUserInApp → pushDirect: true');
    assert.ok(/d\.pushDirect === true\s*\?\s*Promise\.resolve\(/.test(idx), 'onAdminNewsCreate: pushDirect → push юборилмайди');
    assert.ok(/attachOpsCostReport\(exports, \{[^}]*notifyUserInApp[^}]*\}\)/.test(idx), 'attach deps: notifyUserInApp');
  });

  // ── Callable рухсати ──
  await check('C9 рухсат: аноним/телефонсиз, user, dispatcher, finance — рад; users ҳужжати йўқ (роль йўқ) — рад; клиент юборган рақам/ролга ишонилмайди', async () => {
    assert.strictEqual(await codeOf(api.getOpsCostReport.run({}, {})), 'AUTH_REQUIRED');
    assert.strictEqual(await codeOf(call({ auth: { uid: 'anon', token: {} } })), 'PHONE_TOKEN_REQUIRED');
    assert.strictEqual(await codeOf(call(ctxOf(USER))), 'OPS_REPORT_FORBIDDEN');
    assert.strictEqual(await codeOf(call(ctxOf(DISPATCHER))), 'OPS_REPORT_FORBIDDEN');
    assert.strictEqual(await codeOf(call(ctxOf(FINANCE))), 'OPS_REPORT_FORBIDDEN');
    assert.strictEqual(await codeOf(call(ctxOf(USER), { phone: OWNER, ownerPhone: OWNER })), 'OPS_REPORT_FORBIDDEN');
    assert.strictEqual(await codeOf(call(ctxOf(USER), { role: 'admin' })), 'OPS_REPORT_FORBIDDEN', 'клиент юборган ролга ишонилмайди');
    assert.strictEqual(await codeOf(call(ctxOf('998909999999'))), 'OPS_REPORT_FORBIDDEN', 'users ҳужжати йўқ');
    try { await call(ctxOf(USER)); } catch (e) {
      assert.strictEqual(e.code, 'permission-denied');
      assert.ok(e.details.messages.uz_Cyrl && e.details.messages.uz_Latn && e.details.messages.ru, '3 тилли матн');
      assert.ok(!/stack|Error:/i.test(e.message), 'фойдаланувчига ички матн чиқмайди');
    }
  });
  await check('C10 рухсат: эга рақами (роли user ҳам, 9 хонали токен ҳам, users ҳужжати бўлмаса ҳам) — OK; admin ва superadmin роли — OK (эга 2026-12-25 «ҳа»)', async () => {
    assert.strictEqual(await codeOf(call(ctxOf(OWNER))), 'OK', 'эга рақами, роли user');
    assert.strictEqual(await codeOf(call(ctxOf('912778777'))), 'OK', 'канон 998… га келтирилади');
    await db.collection('users').doc(OWNER).delete();
    assert.strictEqual(await codeOf(call(ctxOf(OWNER))), 'OK', 'users ҳужжати бўлмаса ҳам');
    await db.collection('users').doc(OWNER).set({ role: 'user' });
    assert.strictEqual(await codeOf(call(ctxOf(ADMIN))), 'OK', 'admin роли (эга 2026-12-25 «ҳа»)');
    assert.strictEqual(await codeOf(call(ctxOf(SUPER))), 'OK', 'superadmin роли (эга 2026-12-25 «ҳа»)');
  });
  await check('C11 жавоб: охирги 14 кун (янгиси биринчи), энг янги ой budget\'и, Timestamp → сон, eskirgan белгиси', async () => {
    const batch = db.batch();
    for (let d = 1; d <= 16; d += 1) {
      const key = `2026-11-${String(d).padStart(2, '0')}`;
      batch.set(db.collection(R.COL_REPORTS).doc(key), { date: key, overallStatus: 'OK', generatedAt: admin.firestore.Timestamp.fromMillis(1000 + d) });
    }
    batch.set(db.collection(R.COL_STATE).doc('2026-11_budget-1'), {
      periodMonth: '2026-11', budgetId: 'budget-1', costMinor: 9000, budgetMinor: 3500, currencyCode: 'USD', currencyExponent: 2, lastPublishTimeMs: 5,
    });
    await batch.commit();
    const res = await call(ctxOf(OWNER));
    assert.strictEqual(res.ok, true);
    assert.strictEqual(res.canView, true);
    assert.strictEqual(res.reports.length, 14);
    assert.strictEqual(res.reports[0].date, '2026-12-05');
    assert.strictEqual(res.reports[1].date, '2026-12-04', 'C8 да ёзилган');
    assert.strictEqual(res.reports[2].date, '2026-11-16');
    assert.strictEqual(typeof res.reports[0].generatedAt, 'number');
    assert.strictEqual(res.budgetPeriodMonth, '2026-12');
    assert.strictEqual(res.budgets.length, 1);
    assert.strictEqual(res.budgets[0].costMinor, 2100);
    assert.strictEqual(res.expectedLatestDate, '2026-12-04');
    assert.strictEqual(res.reportStale, false);
    assert.doesNotThrow(() => JSON.stringify(res));
    nowMs = Date.parse('2026-12-07T06:00:00Z'); // 11:00 Тошкент, 12-06 ҳисоботи йўқ
    const later = await call(ctxOf(OWNER));
    assert.strictEqual(later.expectedLatestDate, '2026-12-06');
    assert.strictEqual(later.reportStale, true);
  });

  // ── «Робот» банди (эга 2026-12-26): меъёр — олдинги кунлар ҳисоботларидан ──
  const robotTop = (digest) => ({
    items: [{ name: 'getMyDigest', executions: digest }],
    watched: [
      { name: 'getMyDigest', executions: digest }, { name: 'robotReportUnknown', executions: 0 },
      { name: 'dailyDigestRun', executions: 1 },
    ],
    reason: null,
  });
  await check('C12 робот банди: биринчи кунлар — сон бор, меъёр йўқ (NO_NORM); 3 кундан кейин — ўртача; ўша кун ва кейинги кунлар меъёрга кирмайди', async () => {
    await wipe(R.COL_REPORTS);
    const run = async (dateKey, digest) => {
      monitoring = fakeMonitoring(NORMAL, robotTop(digest));
      return R.runDailyReport({ db, admin, monitoring, dateKey });
    };
    const d1 = await run('2026-12-10', 99);
    assert.strictEqual(d1.robot.total, 100);
    assert.strictEqual(d1.robot.status, 'UNKNOWN');
    assert.strictEqual(d1.robot.reason, 'NO_NORM');
    assert.strictEqual(d1.robot.normDays, 0);
    await run('2026-12-11', 199);
    const d3 = await run('2026-12-12', 299);
    assert.strictEqual(d3.robot.normDays, 2);
    assert.strictEqual(d3.robot.norm, null, '2 кун — ҳали меъёр йўқ');
    const d4 = await run('2026-12-13', 399);
    assert.strictEqual(d4.robot.norm, 200, '(100+200+300)/3');
    assert.strictEqual(d4.robot.normDays, 3);
    assert.strictEqual(d4.robot.total, 400);
    assert.strictEqual(d4.robot.ratioPct, 200);
    assert.strictEqual(d4.robot.status, 'OK', 'айнан 2× — OK');
    assert.strictEqual(d4.robot.shareBp, 200, '400 / 20000');
    // Шу кун қайта ҳисобланса (идемпотент): ўз ёзуви ва кейинги кун меъёрга КИРМАЙДИ.
    await run('2026-12-14', 9999);
    const again = await run('2026-12-13', 1099);
    assert.strictEqual(again.robot.norm, 200);
    assert.strictEqual(again.robot.total, 1100);
    assert.strictEqual(again.robot.status, 'ANOMALY');
    assert.strictEqual(again.overallStatus, 'OK', 'робот ҳолати умумий ҳолатга таъсир қилмайди');
    const saved = (await db.collection(R.COL_REPORTS).doc('2026-12-13').get()).data();
    assert.deepStrictEqual(saved.robot, again.robot);
  });
  await check('C13 робот банди: эски ҳисоботларда банд йўқ (160 гача ёзилган) — улар меъёрга кирмайди, ҳисобот тузилади; Monitoring хато — UNKNOWN', async () => {
    await wipe(R.COL_REPORTS);
    for (const date of ['2026-12-01', '2026-12-02', '2026-12-03', '2026-12-04']) {
      await db.collection(R.COL_REPORTS).doc(date).set({ date, overallStatus: 'OK' }); // эски шакл: `robot` йўқ
    }
    monitoring = fakeMonitoring(NORMAL, robotTop(49));
    const rep = await R.runDailyReport({ db, admin, monitoring, dateKey: '2026-12-05' });
    assert.strictEqual(rep.robot.total, 50);
    assert.strictEqual(rep.robot.normDays, 0);
    assert.strictEqual(rep.robot.reason, 'NO_NORM');
    monitoring = fakeMonitoring(NORMAL, { items: null, reason: 'PERMISSION_DENIED' });
    const denied = await R.runDailyReport({ db, admin, monitoring, dateKey: '2026-12-06' });
    assert.strictEqual(denied.robot.total, null);
    assert.strictEqual(denied.robot.status, 'UNKNOWN');
    assert.strictEqual(denied.robot.reason, 'PERMISSION_DENIED');
    assert.deepStrictEqual(await R.loadRobotHistory({ db, dateKey: '2026-12-07' }), [null, 50, null, null, null, null]);
    const broken = { collection() { throw new Error('down'); } };
    assert.deepStrictEqual(await R.loadRobotHistory({ db: broken, dateKey: '2026-12-07' }), [], 'ўқиш хатоси — ҳисобот тўхтамайди');
    // Callable жавобида банд ўзгаришсиз етиб боради (эга экрани шундан ўқийди).
    nowMs = Date.parse('2026-12-06T06:00:00Z');
    const res = await call(ctxOf(OWNER));
    assert.strictEqual(res.reports[1].date, '2026-12-05');
    assert.strictEqual(res.reports[1].robot.total, 50);
    assert.strictEqual(res.reports[2].robot, undefined, 'эски ҳисобот — банд йўқ (илова «маълумот йўқ» кўрсатади)');
  });

  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed}/${results.length} passed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
