/**
 * «Харажатлар ҳисоботи» (functions/ops_cost_report.js, эга 2026-12-06) — тоза функциялар:
 * пул (минор бирлик), Budget хабари парсери, Тошкент куни ойнаси, меъёр/аномалия, UNKNOWN,
 * Monitoring жавоби ва мижози (сохта HTTP), функция созламалари (minInstances йўқ).
 *
 *   node functions/test/ops_cost_report_pure.test.js
 */
'use strict';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-ops-cost';
const assert = require('assert');
const functions = require('firebase-functions');
const R = require('../ops_cost_report');

const results = [];
async function check(name, fn) {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.message}`);
  }
}
const b64 = (o) => Buffer.from(typeof o === 'string' ? o : JSON.stringify(o), 'utf8').toString('base64');
// Расмий ҳужжатдаги намуна (docs.cloud.google.com/billing/docs/how-to/budgets-programmatic-notifications).
const DOC_SAMPLE = {
  budgetDisplayName: 'My Personal Budget',
  costAmount: 140.321,
  costIntervalStart: '2021-02-01T08:00:00Z',
  budgetAmount: 152.557,
  budgetAmountType: 'SPECIFIED_AMOUNT',
  alertThresholdExceeded: 0.9,
  currencyCode: 'USD',
};
const DOC_ATTRS = { billingAccountId: '01D4EE-079462-DFD6EC', budgetId: 'de72f49d-779b-4945-a127-4d6ce8def0bb', schemaVersion: '1.0' };
const BASELINE = { firestoreReads: 85850, firestoreWrites: 270, firestoreDeletes: 4, gen1Executions: 18389, cloudRunRequests: 5, logBytes: 70000000 };

async function main() {
  await check('P1 пул: ўнли ёзувдан ROUND_HALF_UP, иккилик ×100 хатоси йўқ', () => {
    assert.strictEqual(140.325 * 100 < 14032.5, true, 'шарт: float кўпайтма хато беради');
    assert.strictEqual(R.toMinorUnits(140.325, 'USD'), 14033);
    assert.strictEqual(R.toMinorUnits(140.321, 'USD'), 14032);
    assert.strictEqual(R.toMinorUnits(152.557, 'USD'), 15256);
    assert.strictEqual(R.toMinorUnits(0.005, 'USD'), 1);
    assert.strictEqual(R.toMinorUnits(0.004, 'USD'), 0);
    assert.strictEqual(R.toMinorUnits(100, 'USD'), 10000);
    assert.strictEqual(R.toMinorUnits(1e-7, 'USD'), 0);
    assert.strictEqual(R.toMinorUnits(-1.005, 'USD'), -101, 'нолдан узоққа');
    assert.strictEqual(R.toMinorUnits(140.5, 'JPY'), 141, 'JPY — 0 рақам');
    assert.strictEqual(R.toMinorUnits(1.0005, 'KWD'), 1001, 'KWD — 3 рақам');
    assert.strictEqual(R.toMinorUnits(Number.NaN, 'USD'), null);
    assert.strictEqual(R.toMinorUnits(1e13, 'USD'), null);
    assert.strictEqual(R.toMinorUnits('140.32', 'USD'), null);
    assert.strictEqual(R.decimalToScaledInt(0.9, 4), 9000);
    assert.strictEqual(R.decimalToScaledInt(1, 4), 10000);
  });

  await check('P2 Budget хабари — расмий намуна тўғри ўқилади', () => {
    const r = R.parseBudgetMessage({ data: b64(DOC_SAMPLE), attributes: DOC_ATTRS });
    assert.strictEqual(r.ok, true, r.errorCode);
    const v = r.value;
    assert.strictEqual(v.costMinor, 14032);
    assert.strictEqual(v.budgetMinor, 15256);
    assert.strictEqual(v.currencyCode, 'USD');
    assert.strictEqual(v.currencyExponent, 2);
    assert.strictEqual(v.alertThresholdBp, 9000);
    assert.strictEqual(v.forecastThresholdBp, null, 'калит йўқ = поғона ошмаган');
    assert.strictEqual(v.periodMonth, '2021-02');
    assert.strictEqual(v.budgetId, 'de72f49d-779b-4945-a127-4d6ce8def0bb');
    assert.strictEqual(v.budgetDisplayName, 'My Personal Budget');
    assert.strictEqual(v.budgetAmountType, 'SPECIFIED_AMOUNT');
    assert.strictEqual(v.billingAccountTail, 'D6EC', 'тўлиқ ҳисоб рақами сақланмайди');
    assert.strictEqual(v.schemaVersion, '1.0');
    for (const k of Object.keys(v)) {
      if (typeof v[k] === 'number') assert.ok(Number.isInteger(v[k]), `${k} бутун сон бўлсин (float пул йўқ)`);
    }
    assert.strictEqual(R.stateDocId(v), '2021-02_de72f49d-779b-4945-a127-4d6ce8def0bb');
    // Объект кўринишида ҳам (decoded) ва Тошкент минтақасидаги ой боши (UTC'да олдинги кун 19:00).
    const t = R.parseBudgetMessage({ data: { ...DOC_SAMPLE, costIntervalStart: '2026-11-30T19:00:00Z', forecastThresholdExceeded: 1.2 } });
    assert.strictEqual(t.ok, true);
    assert.strictEqual(t.value.periodMonth, '2026-12');
    assert.strictEqual(t.value.forecastThresholdBp, 12000);
    assert.strictEqual(t.value.budgetId, 'unknown');
  });

  await check('P3 бузуқ хабар — аниқ хато коди, ҳеч нарса тахмин қилинмайди', () => {
    const code = (data, attributes) => R.parseBudgetMessage({ data, attributes }).errorCode;
    assert.strictEqual(code('###not-base64-json###'), 'BUDGET_DATA_NOT_JSON');
    assert.strictEqual(code(b64('not json')), 'BUDGET_DATA_NOT_JSON');
    assert.strictEqual(code(b64([1, 2])), 'BUDGET_DATA_NOT_OBJECT');
    assert.strictEqual(code(null), 'BUDGET_DATA_NOT_OBJECT');
    assert.strictEqual(code(b64({ ...DOC_SAMPLE, currencyCode: undefined })), 'BUDGET_CURRENCY_INVALID');
    assert.strictEqual(code(b64({ ...DOC_SAMPLE, costAmount: '140.32' })), 'BUDGET_COST_INVALID');
    assert.strictEqual(code(b64({ ...DOC_SAMPLE, budgetAmount: -5 })), 'BUDGET_AMOUNT_INVALID');
    assert.strictEqual(code(b64({ ...DOC_SAMPLE, budgetAmount: undefined })), 'BUDGET_AMOUNT_INVALID');
    assert.strictEqual(code(b64({ ...DOC_SAMPLE, costIntervalStart: 'yesterday' })), 'BUDGET_INTERVAL_INVALID');
    assert.strictEqual(code(b64({ ...DOC_SAMPLE, alertThresholdExceeded: '0.9' })), 'BUDGET_THRESHOLD_INVALID');
    assert.strictEqual(code(b64({ ...DOC_SAMPLE, forecastThresholdExceeded: -1 })), 'BUDGET_THRESHOLD_INVALID');
    // Кредит туфайли манфий сумма — рад этилмайди, манфий цент.
    const neg = R.parseBudgetMessage({ data: b64({ ...DOC_SAMPLE, costAmount: -0.5 }) });
    assert.strictEqual(neg.ok, true);
    assert.strictEqual(neg.value.costMinor, -50);
  });

  await check('P4 кун = Тошкент календар куни; «кеча» 09:00 да', () => {
    const w = R.tashkentDayWindow('2026-12-05');
    assert.strictEqual(w.startIso, '2026-12-04T19:00:00.000Z');
    assert.strictEqual(w.endIso, '2026-12-05T19:00:00.000Z');
    assert.strictEqual(w.endMs - w.startMs, 86400000);
    assert.strictEqual(R.tashkentDayWindow('2026-02-30'), null);
    assert.strictEqual(R.tashkentDayWindow('05.12.2026'), null);
    assert.strictEqual(R.yesterdayKey(Date.parse('2026-12-06T04:00:00Z')), '2026-12-05', '09:00 Тошкент');
    assert.strictEqual(R.yesterdayKey(Date.parse('2026-12-05T19:30:00Z')), '2026-12-05', '00:30 6-декабрь Тошкент');
    assert.strictEqual(R.expectedLatestDate(Date.parse('2026-12-06T04:00:00Z')), '2026-12-04', '09:00 — ҳали эрта');
    assert.strictEqual(R.expectedLatestDate(Date.parse('2026-12-06T05:00:00Z')), '2026-12-05', '10:00');
  });

  await check('P5 конфиг: ҳужжат йўқ = раҳбар ўлчови (2026-11-19..27); нотўғри майдон → сукут + огоҳлантириш', () => {
    const d = R.resolveConfig(null);
    assert.deepStrictEqual(d.norms, BASELINE);
    assert.strictEqual(d.source, 'defaults');
    assert.strictEqual(d.anomalyFactor, 5);
    assert.strictEqual(d.highFactor, 2);
    assert.strictEqual(d.budgetHighBp, 7500);
    assert.strictEqual(d.budgetAnomalyBp, 10000);
    assert.deepStrictEqual(d.warnings, []);
    const c = R.resolveConfig({ norms: { firestoreReads: 100000, firestoreWrites: -1, logBytes: 1.5 }, anomalyFactor: 'x', highFactor: 8, topFunctionsLimit: 5 });
    assert.strictEqual(c.source, 'server_config');
    assert.strictEqual(c.norms.firestoreReads, 100000);
    assert.strictEqual(c.norms.firestoreWrites, 270);
    assert.strictEqual(c.norms.logBytes, 70000000);
    assert.strictEqual(c.anomalyFactor, 5);
    assert.strictEqual(c.highFactor, 5, 'high > anomaly → anomaly га тенглаштирилади');
    assert.strictEqual(c.topFunctionsLimit, 5);
    assert.deepStrictEqual(c.warnings.sort(), ['FIELD_INVALID:anomalyFactor', 'HIGH_ABOVE_ANOMALY', 'NORM_INVALID:firestoreWrites', 'NORM_INVALID:logBytes'].sort());
  });

  await check('P6 меъёр билан солиштириш: OK / HIGH / ANOMALY; йўқ → UNKNOWN (0 ЭМАС)', () => {
    const cfg = R.resolveConfig(null);
    assert.deepStrictEqual(R.evaluateMetric({ value: 270 }, 270, cfg), { value: 270, norm: 270, ratioPct: 100, status: 'OK', reason: null });
    assert.strictEqual(R.evaluateMetric({ value: 540 }, 270, cfg).status, 'OK', 'роппа-роса 2× — ҳали OK');
    assert.strictEqual(R.evaluateMetric({ value: 541 }, 270, cfg).status, 'HIGH');
    assert.strictEqual(R.evaluateMetric({ value: 1350 }, 270, cfg).status, 'HIGH', 'роппа-роса 5× — ҳали HIGH');
    assert.strictEqual(R.evaluateMetric({ value: 1352 }, 270, cfg).status, 'ANOMALY');
    assert.strictEqual(R.evaluateMetric({ value: 0 }, 270, cfg).status, 'OK', 'API қайтарган ҳақиқий 0');
    const u = R.evaluateMetric({ value: null, reason: 'PERMISSION_DENIED' }, 270, cfg);
    assert.deepStrictEqual(u, { value: null, norm: 270, ratioPct: null, status: 'UNKNOWN', reason: 'PERMISSION_DENIED' });
    assert.strictEqual(R.evaluateMetric(undefined, 270, cfg).reason, 'NO_DATA');
    assert.strictEqual(R.evaluateMetric({ value: 5 }, 0, cfg).reason, 'NO_NORM');
    assert.strictEqual(R.evaluateMetric({ value: 1.5 }, 270, cfg).status, 'UNKNOWN', 'бутун бўлмаган қиймат қабул қилинмайди');
  });

  const W = R.tashkentDayWindow('2026-12-05');
  const okSamples = () => Object.fromEntries(Object.entries(BASELINE).map(([k, v]) => [k, { value: v, reason: null }]));
  const budgetState = (extra = {}) => ({
    periodMonth: '2026-12', budgetId: 'b1', budgetDisplayName: 'AVA', currencyCode: 'USD', currencyExponent: 2,
    costMinor: 900, budgetMinor: 3500, forecastThresholdBp: null, alertThresholdBp: null, lastPublishTimeMs: 1, ...extra,
  });

  await check('P7 кунлик ҳисобот: нормал кун — OK, раҳбар аралашуви керак эмас', () => {
    const rep = R.buildDailyReport({
      window: W, samples: okSamples(), top: { items: [{ name: 'f1', executions: 900 }] },
      budgetStates: [budgetState()], config: R.resolveConfig(null), generatedAtMs: 123,
    });
    assert.strictEqual(rep.date, '2026-12-05');
    assert.strictEqual(rep.dayBasis, 'Asia/Tashkent');
    assert.strictEqual(rep.windowStartIso, '2026-12-04T19:00:00.000Z');
    assert.strictEqual(rep.overallStatus, 'OK');
    assert.strictEqual(rep.monitoringStatus, 'OK');
    assert.strictEqual(rep.ownerActionRequired, false);
    assert.deepStrictEqual(rep.anomalies, []);
    assert.strictEqual(rep.budget.status, 'OK');
    assert.strictEqual(rep.budget.items[0].usedBp, 2571);
    assert.strictEqual(rep.topFunctions.items.length, 1);
    assert.ok(rep.notCovered.includes('backup') && rep.notCovered.includes('yesterdayCost'));
  });

  await check('P8 цикл куни (12-01..05 даражаси) — аномалиялар белгиланади', () => {
    const s = okSamples();
    s.firestoreReads.value = 1320000;
    s.firestoreWrites.value = 4900000;
    s.gen1Executions.value = 10200000;
    s.cloudRunRequests.value = 2450000;
    s.logBytes.value = 13400000000;
    const rep = R.buildDailyReport({ window: W, samples: s, top: { items: [] }, budgetStates: [budgetState()], config: R.resolveConfig(null) });
    assert.deepStrictEqual(rep.anomalies, ['firestoreReads', 'firestoreWrites', 'gen1Executions', 'cloudRunRequests', 'logBytes']);
    assert.strictEqual(rep.metrics.firestoreDeletes.status, 'OK');
    assert.strictEqual(rep.overallStatus, 'ANOMALY');
    assert.strictEqual(rep.ownerActionRequired, true);
  });

  await check('P9 маълумот йўқ / API хато → UNKNOWN, қиймат null; budget йўқ → UNKNOWN + раҳбар', () => {
    const s = okSamples();
    s.firestoreReads = { value: null, reason: 'PERMISSION_DENIED' };
    delete s.logBytes;
    const rep = R.buildDailyReport({ window: W, samples: s, top: { items: null, reason: 'PERMISSION_DENIED' }, budgetStates: [], config: R.resolveConfig(null) });
    assert.strictEqual(rep.metrics.firestoreReads.value, null);
    assert.strictEqual(rep.metrics.firestoreReads.status, 'UNKNOWN');
    assert.strictEqual(rep.metrics.logBytes.value, null);
    assert.strictEqual(rep.metrics.logBytes.reason, 'NO_DATA');
    assert.strictEqual(rep.topFunctions.status, 'UNKNOWN');
    assert.deepStrictEqual(rep.topFunctions.items, []);
    assert.strictEqual(rep.monitoringStatus, 'ERROR');
    assert.strictEqual(rep.budget.status, 'UNKNOWN');
    assert.strictEqual(rep.budget.reason, 'NO_BUDGET_DATA');
    assert.strictEqual(rep.overallStatus, 'UNKNOWN');
    assert.strictEqual(rep.ownerActionRequired, true);
    for (const k of R.METRIC_KEYS) assert.notStrictEqual(rep.metrics[k].value, 0, `${k}: UNKNOWN 0 бўлиб қолмасин`);
  });

  await check('P10 бюджет поғоналари: 75 % HIGH, 100 % ANOMALY, прогноз ≥100 % HIGH, бошқа ой ҳисобланмайди', () => {
    const cfg = R.resolveConfig(null);
    const st = (cost, extra) => R.evaluateBudgets([budgetState({ costMinor: cost, budgetMinor: 10000, ...extra })], '2026-12', cfg);
    assert.strictEqual(st(7499).status, 'OK');
    assert.strictEqual(st(7500).status, 'HIGH');
    assert.strictEqual(st(10000).status, 'ANOMALY');
    assert.strictEqual(st(100, { forecastThresholdBp: 10000 }).status, 'HIGH');
    assert.strictEqual(st(100, { budgetMinor: 0 }).status, 'UNKNOWN');
    assert.strictEqual(R.evaluateBudgets([budgetState({ periodMonth: '2026-11' })], '2026-12', cfg).status, 'UNKNOWN');
  });

  await check('P11 Monitoring жавоби: ойнадаги нуқталар йиғиндиси; топ-функциялар тартиби', () => {
    const pt = (end, v) => ({ interval: { startTime: '', endTime: end }, value: { int64Value: String(v) } });
    const series = [{ points: [pt(W.endIso, 100), pt(W.startIso, 999)] }, { points: [pt(W.endIso, 23)] }];
    assert.strictEqual(R.sumPoints(series, W.startMs, W.endMs), 123, 'бошланишда тугаган нуқта (олдинги кун) киритилмайди');
    assert.strictEqual(R.sumPoints([], W.startMs, W.endMs), null);
    assert.strictEqual(R.sumPoints([{ points: [{ interval: { endTime: W.endIso }, value: { doubleValue: 2.6 } }] }], W.startMs, W.endMs), 3);
    const fn = (name, v) => ({ resource: { labels: { function_name: name } }, points: [pt(W.endIso, v)] });
    const top = R.topFunctionsFrom([fn('a', 5), fn('b', 50), fn('c', 50), fn('', 9), fn('a', 1)], W.startMs, W.endMs, 2);
    assert.deepStrictEqual(top, [{ name: 'b', executions: 50 }, { name: 'c', executions: 50 }]);
  });

  await check('P12 Monitoring мижози: параметрлар, токен, саҳифалаш, 403 → PERMISSION_DENIED (0 эмас)', async () => {
    const calls = [];
    const page = (body) => ({ data: body });
    const pt = (v) => ({ interval: { endTime: W.endIso }, value: { int64Value: String(v) } });
    let tokenCalls = 0;
    const client = R.createMonitoringClient({
      projectId: 'demo-proj',
      getAccessToken: async () => { tokenCalls += 1; return 'TEST_TOKEN'; },
      httpGet: async (url, cfg) => {
        calls.push({ url, cfg });
        if (cfg.params.filter.includes('read_count')) {
          return cfg.params.pageToken ? page({ timeSeries: [{ points: [pt(5)] }] }) : page({ timeSeries: [{ points: [pt(10)] }], nextPageToken: 'p2' });
        }
        if (cfg.params.filter.includes('write_count')) return page({});
        if (cfg.params.filter.includes('delete_count')) { const e = new Error('x'); e.response = { status: 403 }; throw e; }
        if (cfg.params.filter.includes('request_count')) { const e = new Error('t'); e.code = 'ECONNABORTED'; throw e; }
        return page({ timeSeries: [{ resource: { labels: { function_name: 'loopFn' } }, points: [pt(7)] }] });
      },
    });
    assert.deepStrictEqual(await client.sum('firestore.googleapis.com/document/read_count', W), { value: 15, reason: null });
    assert.deepStrictEqual(await client.sum('firestore.googleapis.com/document/write_count', W), { value: null, reason: 'NO_DATA' });
    const denied = await client.sum('firestore.googleapis.com/document/delete_count', W);
    assert.strictEqual(denied.value, null);
    assert.strictEqual(denied.reason, 'PERMISSION_DENIED');
    assert.strictEqual((await client.sum('run.googleapis.com/request_count', W)).reason, 'TIMEOUT');
    assert.deepStrictEqual(await client.topFunctions(W, 10), {
      items: [{ name: 'loopFn', executions: 7 }],
      // «Робот» банди (эга 2026-12-26): ўша жавобдан — қатори йўқ функция 0 чақирув; қўшимча сўров йўқ.
      watched: R.ROBOT_FUNCTIONS.map((name) => ({ name, executions: 0 })),
      reason: null,
    });
    assert.strictEqual(calls.filter((c) => c.cfg.params['aggregation.groupByFields']).length, 1, 'функциялар бўйича сўров — битта');
    const c0 = calls[0];
    assert.strictEqual(c0.url, 'https://monitoring.googleapis.com/v3/projects/demo-proj/timeSeries');
    assert.strictEqual(c0.cfg.headers.Authorization, 'Bearer TEST_TOKEN');
    assert.strictEqual(c0.cfg.params.filter, 'metric.type = "firestore.googleapis.com/document/read_count"');
    assert.strictEqual(c0.cfg.params['interval.startTime'], '2026-12-04T19:00:00.000Z');
    assert.strictEqual(c0.cfg.params['interval.endTime'], '2026-12-05T19:00:00.000Z');
    assert.strictEqual(c0.cfg.params['aggregation.alignmentPeriod'], '86400s');
    assert.strictEqual(c0.cfg.params['aggregation.perSeriesAligner'], 'ALIGN_SUM');
    assert.strictEqual(c0.cfg.params['aggregation.crossSeriesReducer'], 'REDUCE_SUM');
    assert.ok(c0.cfg.timeout > 0);
    assert.strictEqual(calls[1].cfg.params.pageToken, 'p2');
    assert.strictEqual(calls[calls.length - 1].cfg.params['aggregation.groupByFields'], 'resource.label.function_name');
    assert.strictEqual(tokenCalls, 1, 'токен бир марта олинади');

    const noAuth = R.createMonitoringClient({ projectId: 'p', getAccessToken: async () => { throw new Error('no adc'); }, httpGet: async () => page({}) });
    assert.deepStrictEqual(await noAuth.sum('x', W), { value: null, reason: 'AUTH_ERROR', httpStatus: null });
    const noProject = R.createMonitoringClient({ projectId: '', getAccessToken: async () => 't', httpGet: async () => page({}) });
    assert.deepStrictEqual(await noProject.sum('x', W), { value: null, reason: 'PROJECT_UNKNOWN' });
    assert.deepStrictEqual(await noProject.topFunctions(W, 10), { items: null, reason: 'PROJECT_UNKNOWN' });
  });

  await check('P13 функциялар: ҳар бири ўз builder\'и, minInstances йўқ, timeout/memory аниқ, 09:00 Asia/Tashkent', () => {
    const api = {};
    R.attachOpsCostReport(api, {
      functions, db: {}, admin: { app: () => ({ options: {} }), firestore: { FieldValue: {} } },
      callerPhone: () => '', canonicalUid: (v) => v,
    });
    assert.deepStrictEqual(Object.keys(api).sort(), ['getOpsCostReport', 'onBillingBudgetAlert', 'opsCostReportDaily']);
    const e = (n) => api[n].__endpoint;
    // firebase-functions 4.x: берилмаган minInstances = `ResetValue` (deploy'да сукут 0 га қайтарилади).
    const isReset = (v) => v == null || v === 0 || (typeof v === 'object' && v.constructor && v.constructor.name === 'ResetValue');
    for (const n of Object.keys(api)) {
      assert.ok(isReset(e(n).minInstances), `${n}: minInstances йўқ`);
      assert.strictEqual(e(n).availableMemoryMb, 256, `${n}: memory`);
      assert.ok(e(n).region == null, `${n}: регион — репо одати (сукут us-central1)`);
    }
    assert.strictEqual(e('onBillingBudgetAlert').timeoutSeconds, 60);
    assert.strictEqual(e('opsCostReportDaily').timeoutSeconds, 120);
    assert.strictEqual(e('getOpsCostReport').timeoutSeconds, 30, 'бошқа функция timeout\'и юқмаган');
    assert.strictEqual(e('onBillingBudgetAlert').eventTrigger.eventType, 'google.pubsub.topic.publish');
    assert.ok(e('onBillingBudgetAlert').eventTrigger.eventFilters.resource.endsWith('/topics/billing-budget-alerts'));
    assert.strictEqual(e('onBillingBudgetAlert').eventTrigger.retry, false, 'retry йўқ — цикл хавфи йўқ');
    assert.strictEqual(e('opsCostReportDaily').scheduleTrigger.schedule, '0 9 * * *');
    assert.strictEqual(e('opsCostReportDaily').scheduleTrigger.timeZone, 'Asia/Tashkent');
    assert.ok(e('getOpsCostReport').callableTrigger);
  });

  await check('P14 Timestamp → millis; 3 тилли хато матни', () => {
    const ts = { toMillis: () => 42 };
    assert.deepStrictEqual(R.toPlain({ a: ts, b: [ts, { c: ts }], d: 'x', e: null }), { a: 42, b: [42, { c: 42 }], d: 'x', e: null });
    const m = R.messagesOf('FORBIDDEN');
    assert.ok(m.uz_Cyrl && m.uz_Latn && m.ru);
    assert.deepStrictEqual(R.OPS_REPORT_OWNER_PHONES, ['998912778777']);
  });

  await check('P15 push матни: уч тил, НЕЙТРАЛ body (ҳолат/кўрсаткич йўқ — эга 2026-12-25), сана сарлавҳада, status фақат қайтарилади, body ≤ 120, номаълум тил → uz_Cyrl; «тузилмади» матни', () => {
    const m = (st) => ({ status: st });
    const okMetrics = Object.fromEntries(R.METRIC_KEYS.map((k) => [k, m('OK')]));
    const rep = { date: '2026-12-05', overallStatus: 'OK', metrics: okMetrics, budget: m('OK') };
    const LI = { uz_Cyrl: 0, uz_Latn: 1, ru: 2 };
    for (const lang of Object.keys(LI)) {
      const t = R.reportPushText(rep, lang);
      assert.ok(t.title.includes('2026-12-05'), lang);
      assert.strictEqual(t.body, R.PUSH_TEXT.body[LI[lang]], lang);
      assert.strictEqual(t.status, 'OK');
      assert.ok(t.body.length <= R.PUSH_BODY_MAX);
    }
    assert.strictEqual(R.reportPushText(rep, 'xx').body, R.PUSH_TEXT.body[0], 'номаълум тил → uz_Cyrl');
    const bad = { ...rep, overallStatus: 'ANOMALY', metrics: { ...okMetrics, firestoreWrites: m('ANOMALY') } };
    const a = R.reportPushText(bad, 'uz_Cyrl');
    assert.strictEqual(a.status, 'ANOMALY', 'status FCM data учун қайтарилади');
    assert.strictEqual(a.body, R.PUSH_TEXT.body[0], 'аномалияда ҳам матн нейтрал');
    assert.ok(!/аномалия|anomaliya|Firestore/i.test(a.title + a.body), 'ҳолат/кўрсаткич матнда йўқ');
    assert.strictEqual(R.reportPushText(null, 'ru').status, 'UNKNOWN', 'бузуқ ҳисобот — ташланмайди');
    assert.strictEqual(R.reportPushText({ overallStatus: 'WEIRD' }, 'ru').status, 'UNKNOWN');
    const f = R.reportFailedPushText('2026-12-05', 'ru');
    assert.ok(f.title.includes('2026-12-05') && f.title.startsWith('⚠️'));
    assert.strictEqual(f.status, 'FAILED');
    assert.strictEqual(f.body, R.PUSH_TEXT.failedBody[2]);
    assert.strictEqual(R.NEWS_DOC_ID, 'ops_cost_report_daily');
    assert.strictEqual(R.NEWS_SOURCE, 'ops_cost_report');
  });
  await check('P16 «Илова пульси» (эга 2026-12-25): normalizePulse — йўқ/бузуқ → null + NO_DATA (0 эмас), 0 — ҳақиқий сон; buildDailyReport pulse\'ни ўз ичига олади, ҳолатга таъсир қилмайди', () => {
    assert.deepStrictEqual(R.PULSE_KEYS, ['newUsers', 'orders', 'smOrders', 'activeUsers']);
    assert.deepStrictEqual(R.normalizePulse(null), {
      newUsers: { value: null, reason: 'NO_DATA' }, orders: { value: null, reason: 'NO_DATA' },
      smOrders: { value: null, reason: 'NO_DATA' }, activeUsers: { value: null, reason: 'NO_DATA' },
    });
    const p = R.normalizePulse({ newUsers: { value: 3 }, orders: { value: 0 }, smOrders: { value: null, reason: 'QUERY_FAILED' }, activeUsers: { value: 'x' }, junk: 1 });
    assert.deepStrictEqual(p, {
      newUsers: { value: 3, reason: null }, orders: { value: 0, reason: null },
      smOrders: { value: null, reason: 'QUERY_FAILED' }, activeUsers: { value: null, reason: 'NO_DATA' },
    });
    const win = R.tashkentDayWindow('2026-12-05');
    const cfg = R.resolveConfig(null);
    const rep = R.buildDailyReport({ window: win, samples: {}, top: null, budgetStates: [], config: cfg, generatedAtMs: 1, pulse: { newUsers: { value: 7 } } });
    assert.strictEqual(rep.pulse.newUsers.value, 7);
    assert.strictEqual(rep.pulse.orders.reason, 'NO_DATA');
    const noPulse = R.buildDailyReport({ window: win, samples: {}, top: null, budgetStates: [], config: cfg, generatedAtMs: 1 });
    assert.deepStrictEqual(noPulse.pulse, R.normalizePulse(null), 'pulse берилмаса — ҳамма UNKNOWN');
    assert.strictEqual(noPulse.overallStatus, rep.overallStatus, 'пульс ҳолатни ўзгартирмайди');
    assert.strictEqual(R.SM_ORDER_TYPE, 'platform');
    assert.strictEqual(R.SM_ORDER_SUBTYPE, 'supermarket');
  });

  // ── «Робот» банди (эга 2026-12-26) ──
  const cfgR = R.resolveConfig(null);
  const topR = (digest, unknown = 0, run = 1) => ({
    items: [],
    watched: [
      { name: 'getMyDigest', executions: digest }, { name: 'robotReportUnknown', executions: unknown },
      { name: 'dailyDigestRun', executions: run },
    ],
    reason: null,
  });

  await check('R1 робот функциялари номи — кодда МАВЖУД экспортлар (ном ўзгарса банд жимгина 0 бўлиб қолмасин)', () => {
    const fs = require('fs');
    const path = require('path');
    const src = ['daily_digest.js', 'robot_words.js']
      .map((f) => fs.readFileSync(path.join(__dirname, '..', f), 'utf8')).join('\n');
    assert.deepStrictEqual([...R.ROBOT_FUNCTIONS], ['getMyDigest', 'robotReportUnknown', 'dailyDigestRun']);
    for (const name of R.ROBOT_FUNCTIONS) assert.ok(src.includes(`exportsObj.${name} = `), `экспорт йўқ: ${name}`);
  });

  await check('R2 Monitoring жавобидан ажратиш: берилган номлар, шу тартибда; қатори йўқ — 0; ойнадан ташқари нуқта — ҳисобга кирмайди', () => {
    const pt = (v, iso = W.endIso) => ({ interval: { endTime: iso }, value: { int64Value: String(v) } });
    const fn = (name, ...points) => ({ resource: { labels: { function_name: name } }, points });
    const series = [
      fn('getMyDigest', pt(40), pt(2)), fn('other', pt(900)), fn('getMyDigest', pt(8)),
      fn('robotReportUnknown', pt(5, '2026-12-07T00:00:00.000Z')),
    ];
    assert.deepStrictEqual(R.watchedFunctionsFrom(series, W.startMs, W.endMs, R.ROBOT_FUNCTIONS), [
      { name: 'getMyDigest', executions: 50 }, { name: 'robotReportUnknown', executions: 0 }, { name: 'dailyDigestRun', executions: 0 },
    ]);
    assert.deepStrictEqual(R.watchedFunctionsFrom(series, W.startMs, W.endMs, null), []);
    assert.deepStrictEqual(R.topFunctionsFrom(series, W.startMs, W.endMs, 1), [{ name: 'other', executions: 900 }], 'топ рўйхат ўзгармаган');
  });

  await check('R3 меъёр: олдинги кунлар ўртачаси; 3 кундан кам — йўқ (чегара 2 / 3); фақат охирги 7 кун; яроқсиз қиймат ташланади', () => {
    assert.deepStrictEqual(R.robotBaseline([100, 200]), { norm: null, days: 2 });
    assert.deepStrictEqual(R.robotBaseline([100, 200, 300]), { norm: 200, days: 3 });
    assert.deepStrictEqual(R.robotBaseline([100, null, 'x', -5, 1.5, 200, 301]), { norm: 200, days: 3 }, '601/3 → 200 (яхлит)');
    assert.deepStrictEqual(R.robotBaseline([10, 10, 10, 10, 10, 10, 10, 9000]), { norm: 10, days: 7 }, '8-кун кирмайди');
    assert.deepStrictEqual(R.robotBaseline(null), { norm: null, days: 0 });
    assert.strictEqual(R.ROBOT_BASELINE_DAYS, 7);
    assert.strictEqual(R.ROBOT_BASELINE_MIN_DAYS, 3);
  });

  await check('R4 ҳолат: меъёрдан ≤2× — OK (чегара), >2× — HIGH, >5× — ANOMALY; улуш ва бир фойдаланувчига — бутун сон', () => {
    const hist = [100, 100, 100];
    const ev = (digest, extra = {}) => R.evaluateRobot({ top: topR(digest, 0, 0), history: hist, gen1Executions: 20000, activeUsers: 40, config: cfgR, ...extra });
    const ok = ev(200);
    assert.deepStrictEqual(ok, {
      status: 'OK', reason: null, total: 200, norm: 100, normDays: 3, ratioPct: 200, shareBp: 100, perActiveUserX100: 500,
      items: [{ name: 'getMyDigest', executions: 200 }, { name: 'robotReportUnknown', executions: 0 }, { name: 'dailyDigestRun', executions: 0 }],
    });
    assert.strictEqual(ev(201).status, 'HIGH');
    assert.strictEqual(ev(500).status, 'HIGH', 'айнан 5× — ҳали HIGH');
    assert.strictEqual(ev(501).status, 'ANOMALY');
    assert.strictEqual(R.evaluateRobot({ top: topR(90, 7, 1), history: hist, gen1Executions: 20000, activeUsers: 40, config: cfgR }).total, 98, 'жами — уч функция йиғиндиси');
    assert.strictEqual(ev(200, { gen1Executions: null }).shareBp, null, 'жами чақирув номаълум → улуш йўқ (0 эмас)');
    assert.strictEqual(ev(200, { gen1Executions: 0 }).shareBp, null);
    assert.strictEqual(ev(200, { activeUsers: null }).perActiveUserX100, null);
    assert.strictEqual(ev(200, { activeUsers: 0 }).perActiveUserX100, null, '0 фаол — бўлиш йўқ');
    assert.strictEqual(ev(1, { activeUsers: 3 }).perActiveUserX100, 33);
  });

  await check('R5 маълумот йўқ: меъёр йўқ → сон бор, ҳолат UNKNOWN/NO_NORM; Monitoring хато → сон ҳам null (0 ЭМАС)', () => {
    const noNorm = R.evaluateRobot({ top: topR(120), history: [50], gen1Executions: 1000, activeUsers: 10, config: cfgR });
    assert.strictEqual(noNorm.total, 121);
    assert.strictEqual(noNorm.status, 'UNKNOWN');
    assert.strictEqual(noNorm.reason, 'NO_NORM');
    assert.strictEqual(noNorm.norm, null);
    assert.strictEqual(noNorm.normDays, 1);
    assert.strictEqual(noNorm.ratioPct, null);
    const zeroNorm = R.evaluateRobot({ top: topR(5, 0, 0), history: [0, 0, 0], gen1Executions: 1000, activeUsers: 10, config: cfgR });
    assert.strictEqual(zeroNorm.status, 'UNKNOWN');
    assert.strictEqual(zeroNorm.reason, 'NO_NORM', 'ўртача 0 — нисбат ҳисобланмайди');
    for (const top of [{ items: null, reason: 'PERMISSION_DENIED' }, { items: [], reason: null }, null]) {
      const r = R.evaluateRobot({ top, history: [100, 100, 100], gen1Executions: 1000, activeUsers: 10, config: cfgR });
      assert.strictEqual(r.total, null);
      assert.strictEqual(r.status, 'UNKNOWN');
      assert.strictEqual(r.reason, (top && top.reason) || 'NO_DATA');
      assert.deepStrictEqual(r.items, []);
      assert.strictEqual(r.norm, 100, 'меъёр барибир кўрсатилади');
    }
    const junk = R.evaluateRobot({ top: { watched: [{ name: 'getMyDigest', executions: 7 }, { name: '', executions: 3 }, { name: 'x', executions: -1 }, null] }, history: [], config: cfgR });
    assert.deepStrictEqual(junk.items, [{ name: 'getMyDigest', executions: 7 }]);
    assert.strictEqual(junk.total, 7);
  });

  await check('R6 ҳисоботда: банд бор; фаол фойдаланувчи — пульсдан, жами — gen1Executions дан; робот аномалияси умумий ҳолатни ЎЗГАРТИРМАЙДИ', () => {
    const samples = Object.fromEntries(Object.entries(BASELINE).map(([k, v]) => [k, { value: v, reason: null }]));
    const base = {
      window: W, samples, budgetStates: [{ periodMonth: '2026-12', budgetId: 'b1', currencyCode: 'USD', currencyExponent: 2, costMinor: 900, budgetMinor: 3500, lastPublishTimeMs: 1 }],
      config: cfgR, generatedAtMs: 1, pulse: { activeUsers: { value: 50 } },
    };
    const calm = R.buildDailyReport({ ...base, top: topR(99), robotHistory: [100, 100, 100, null] });
    assert.strictEqual(calm.robot.total, 100);
    assert.strictEqual(calm.robot.status, 'OK');
    assert.strictEqual(calm.robot.perActiveUserX100, 200);
    assert.strictEqual(calm.robot.shareBp, Math.round((100 * 10000) / BASELINE.gen1Executions));
    const loud = R.buildDailyReport({ ...base, top: topR(5000), robotHistory: [100, 100, 100] });
    assert.strictEqual(loud.robot.status, 'ANOMALY');
    assert.strictEqual(loud.overallStatus, calm.overallStatus);
    assert.strictEqual(loud.overallStatus, 'OK');
    assert.deepStrictEqual(loud.anomalies, []);
    assert.strictEqual(loud.ownerActionRequired, false);
    const old = R.buildDailyReport({ ...base, top: { items: [{ name: 'f', executions: 1 }] } });
    assert.strictEqual(old.robot.status, 'UNKNOWN', 'эски шаклдаги Monitoring жавоби (watched йўқ) — UNKNOWN');
    assert.strictEqual(old.robot.total, null);
    assert.strictEqual(old.monitoringStatus, 'OK');
  });

  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed}/${results.length} passed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
