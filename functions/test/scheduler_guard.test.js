/**
 * Эскирган жадвал тики қоровули (эга 2026-12-06, «…даврий нагрузкадан келиб чиқиб тозалашни ёқиб қўйсак»).
 *
 *   node functions/test/scheduler_guard.test.js
 *
 * Emulator керак эмас: соф функциялар + soxta/ҳақиқий firebase-functions v1 builder; index.js дан фақат
 * `__endpoint` ва `__staleTickGuard` метамаълумоти ўқилади, ҳеч бир жадвал handler'и чақирилмайди.
 * Қулф:
 *  - жадвал сатри таҳлили (every 1/2/5/10/15 minutes, cron юлдузча/N, кунлик/соатлик → қўриқланмайди);
 *  - чегара max(3 × оралиқ, 5 дақ) — чегарада ишлайди, +1 мс ўтказилади;
 *  - kill-switch `server_config/scheduler_guard.enabled=false` → ҳеч қачон ўтказмайди; созлама фақат ОШИРАДИ;
 *  - эски тикда handler чақирилмайди, янгида чақирилади (аргумент/this/натижа ўзгаришсиз);
 *  - log спами йўқ (биринчи, ҳар 100, дақиқада, янги тикда қолдиқ);
 *  - РЕЕСТР: index.js'даги ҲАР тез жадвал экспорти қоровулдан ўтган (eski kodda yiqiladi), узунлари ўтмаган;
 *  - functions/scheduler_guard.js ↔ functions_demand/core/scheduler_guard.js байтма-байт бир хил.
 */
'use strict';
const assert = require('assert');
const fs = require('fs');
const path = require('path');

process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-scheduler-guard';
process.env.FUNCTIONS_EMULATOR = 'true';
process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';

const sg = require('../scheduler_guard');
const fnCaps = require('../function_caps');
const functions = require('firebase-functions');

let pass = 0;
let failCount = 0;
const queue = [];
function check(name, fn) { queue.push([name, fn]); }

const MIN = 60 * 1000;
const T0 = Date.parse('2026-12-06T08:00:00.000Z');
const iso = (ms) => new Date(ms).toISOString();

/** Soxta guard: соат, созлама ва log бошқарилади. */
function harness({ config = null, configError = null } = {}) {
  const h = { nowMs: T0, reads: 0, logs: [], config, configError };
  h.guard = sg.createSchedulerGuard({
    now: () => h.nowMs,
    loadConfig: async () => { h.reads += 1; if (h.configError) throw h.configError; return h.config; },
    log: (e) => h.logs.push(e),
    fnName: () => 'testFn',
  });
  h.ctxAged = (ageMs) => ({ timestamp: iso(h.nowMs - ageMs), eventId: 'e1' });
  return h;
}
/** Handler чақирувларини санайди. */
function counter(ret = 'ran') {
  const c = { calls: [], fn: null };
  c.fn = function handler(...args) { c.calls.push({ args, self: this }); return ret; };
  return c;
}

// ── 1. Жадвал сатри таҳлили ────────────────────────────────────────────────────
check('таҳлил: every 1/2/5/10/15 minutes → 60/120/300/600/900 с, ҳаммаси қўриқланади', () => {
  for (const [s, sec] of [['every 1 minutes', 60], ['every 2 minutes', 120], ['every 5 minutes', 300],
    ['every 10 minutes', 600], ['every 15 minutes', 900]]) {
    assert.strictEqual(sg.scheduleIntervalSec(s), sec, s);
    assert.strictEqual(sg.guardedIntervalSec(s), sec, s);
  }
});
check('таҳлил: cron "*/10 8-19 * * *" = 600 с, "*/15 9-20 * * *" = 900 с, "* * * * *" = 60 с — қўриқланади', () => {
  assert.strictEqual(sg.guardedIntervalSec('*/10 8-19 * * *'), 600);
  assert.strictEqual(sg.guardedIntervalSec('*/15 9-20 * * *'), 900);
  assert.strictEqual(sg.guardedIntervalSec('* * * * *'), 60);
  assert.strictEqual(sg.guardedIntervalSec('0-30/5 * * * *'), 300);
});
check('таҳлил: кунлик/соатлик/16+ дақ — оралиқ маълум, лекин ҚЎРИҚЛАНМАЙДИ', () => {
  const long = ['every 16 minutes', 'every 60 minutes', 'every 6 hours', 'every 24 hours', 'every day 10:00',
    'every day 00:20', 'every monday 03:00', '0 10 * * *', '10 * * * *', '17 * * * *', '30 2 * * *', '*/20 * * * *'];
  for (const s of long) {
    const sec = sg.scheduleIntervalSec(s);
    assert.ok(typeof sec === 'number' && sec > sg.MAX_GUARDED_INTERVAL_SEC, `${s} → ${sec}`);
    assert.strictEqual(sg.guardedIntervalSec(s), null, s);
  }
});
check('таҳлил: номаълум шакл → null (қўриқланмайди, fail-open)', () => {
  for (const s of [null, undefined, 42, '', 'whenever', 'every 0 minutes', '0,30 * * * *', '* * * *', '*/0 * * * *']) {
    assert.strictEqual(sg.scheduleIntervalSec(s), null, String(s));
    assert.strictEqual(sg.guardedIntervalSec(s), null, String(s));
  }
});

// ── 2. Чегара ──────────────────────────────────────────────────────────────────
check('чегара = max(3 × оралиқ, 5 дақ): 1→300, 2→360, 5→900, 10→1800, 15→2700 с', () => {
  assert.deepStrictEqual([60, 120, 300, 600, 900].map((i) => sg.staleAfterSec(i)), [300, 360, 900, 1800, 2700]);
  assert.deepStrictEqual(sg.DEFAULT_CONFIG, { enabled: true, intervalMultiplier: 3, minStaleSec: 300 });
  assert.ok(Object.isFrozen(sg.DEFAULT_CONFIG));
  assert.deepStrictEqual(sg.CONFIG_DOC, ['server_config', 'scheduler_guard']);
});
check('tickAgeMs: context.timestamp (RFC 3339) → ёш; йўқ/бўш/бузуқ → null', () => {
  assert.strictEqual(sg.tickAgeMs({ timestamp: iso(T0 - 1234) }, T0), 1234);
  assert.strictEqual(sg.tickAgeMs({ timestamp: '2026-12-06T07:59:59.500Z' }, T0), 500);
  for (const c of [undefined, null, {}, { timestamp: '' }, { timestamp: 'nope' }, { timestamp: 123 }, 'x']) {
    assert.strictEqual(sg.tickAgeMs(c, T0), null, JSON.stringify(c));
  }
});

async function boundary(schedule, limitMs) {
  const h = harness();
  const c = counter();
  const g = h.guard.wrap(schedule, c.fn);
  assert.strictEqual(await g(h.ctxAged(limitMs - 1)), 'ran', `${schedule}: чегарадан 1 мс янги`);
  assert.strictEqual(await g(h.ctxAged(limitMs)), 'ran', `${schedule}: роппа-роса чегарада — ишлайди`);
  assert.strictEqual(await g(h.ctxAged(limitMs + 1)), null, `${schedule}: чегарадан 1 мс эски — ўтказилади`);
  assert.strictEqual(c.calls.length, 2, schedule);
}
check('чегара бўсағаси: every 1 minutes — 300 000 мс ишлайди, 300 001 мс ўтказилади', () => boundary('every 1 minutes', 5 * MIN));
check('чегара бўсағаси: every 2 minutes — 360 000 / 360 001', () => boundary('every 2 minutes', 6 * MIN));
check('чегара бўсағаси: every 15 minutes — 2 700 000 / 2 700 001', () => boundary('every 15 minutes', 45 * MIN));
check('чегара бўсағаси: cron */10 8-19 — 1 800 000 / 1 800 001', () => boundary('*/10 8-19 * * *', 30 * MIN));

// ── 3. Handler чақирилиши ──────────────────────────────────────────────────────
check('эски тик (16 соат) → handler ЧАҚИРИЛМАЙДИ, null; янги тик → чақирилади, аргумент/this/натижа ўзгаришсиз', async () => {
  const h = harness();
  const c = counter({ ok: 1 });
  const g = h.guard.wrap('every 1 minutes', c.fn);
  assert.strictEqual(await g(h.ctxAged(16 * 60 * MIN)), null);
  assert.strictEqual(c.calls.length, 0);
  const ctx = h.ctxAged(2000);
  const self = { me: 1 };
  assert.deepStrictEqual(await g.call(self, ctx, 'extra'), { ok: 1 });
  assert.strictEqual(c.calls.length, 1);
  assert.strictEqual(c.calls[0].args[0], ctx);
  assert.strictEqual(c.calls[0].args[1], 'extra');
  assert.strictEqual(c.calls[0].self, self);
});
check('янги тик: синхрон натижа синхрон қайтади (Promise ичига ўралмайди), синхрон хато ўзгаришсиз отилади', () => {
  const h = harness();
  const g = h.guard.wrap('every 5 minutes', () => 7);
  assert.strictEqual(g(h.ctxAged(1000)), 7);
  const boom = h.guard.wrap('every 5 minutes', () => { throw new Error('BOOM'); });
  assert.throws(() => boom(h.ctxAged(1000)), /BOOM/);
});
check('timestamp йўқ (`.run({})` тестлар, эмулятор, қўлда) → ишлайди (fail-open), созлама ўқилмайди', async () => {
  const h = harness();
  const c = counter();
  const g = h.guard.wrap('every 1 minutes', c.fn);
  for (const ctx of [undefined, {}, { timestamp: 'garbage' }]) assert.strictEqual(await g(ctx), 'ran');
  assert.strictEqual(c.calls.length, 3);
  assert.strictEqual(h.reads, 0);
});
check('келажак вақти (соат фарқи) → ишлайди', async () => {
  const h = harness();
  const c = counter();
  assert.strictEqual(await h.guard.wrap('every 1 minutes', c.fn)(h.ctxAged(-5 * MIN)), 'ran');
});
check('тез бўлмаган жадвал → handler ЎЗИ қайтади (ўралмайди), 16 соатлик тик ҳам ишлайди', async () => {
  const h = harness();
  for (const s of ['every 60 minutes', '0 10 * * *', 'every day 03:10', 'every 24 hours', 'garbage']) {
    const c = counter();
    const g = h.guard.wrap(s, c.fn);
    assert.strictEqual(g, c.fn, s);
    assert.strictEqual(await g(h.ctxAged(16 * 60 * MIN)), 'ran', s);
  }
  assert.strictEqual(h.reads, 0);
});
check('handler функция бўлмаса — эълон вақтида TypeError', () => {
  assert.throws(() => sg.createSchedulerGuard().wrap('every 1 minutes', null), TypeError);
});

// ── 4. Kill-switch ва созлама ──────────────────────────────────────────────────
check('kill-switch: enabled=false → ҲЕЧ ҚАЧОН ўтказмайди (16 соатлик тик ҳам ишлайди)', async () => {
  const h = harness({ config: { enabled: false } });
  const c = counter();
  const g = h.guard.wrap('every 1 minutes', c.fn);
  for (const age of [5 * MIN + 1, 60 * MIN, 16 * 60 * MIN]) assert.strictEqual(await g(h.ctxAged(age)), 'ran');
  assert.strictEqual(c.calls.length, 3);
  assert.strictEqual(h.logs.filter((e) => e.action === 'schedulerStaleSkip').length, 0);
});
check('созлама: ҳужжат йўқ / enabled йўқ / нотўғри тур → ЁҚИҚ (фақат аниқ false ўчиради)', () => {
  for (const raw of [null, undefined, {}, { enabled: true }, { enabled: 'false' }, { enabled: 0 }, 'x']) {
    assert.strictEqual(sg.normalizeConfig(raw).enabled, true, JSON.stringify(raw));
  }
  assert.strictEqual(sg.normalizeConfig({ enabled: false }).enabled, false);
});
check('созлама чегарани фақат ОШИРАДИ: 1/0 → сукут 3/300; 10 → 10; шифт 1000 / 7 кун', () => {
  assert.deepStrictEqual({ ...sg.normalizeConfig({ intervalMultiplier: 1, minStaleSec: 0 }) },
    { enabled: true, intervalMultiplier: 3, minStaleSec: 300 });
  assert.deepStrictEqual({ ...sg.normalizeConfig({ intervalMultiplier: '10', minStaleSec: NaN }) },
    { enabled: true, intervalMultiplier: 3, minStaleSec: 300 });
  assert.deepStrictEqual({ ...sg.normalizeConfig({ intervalMultiplier: 10, minStaleSec: 900 }) },
    { enabled: true, intervalMultiplier: 10, minStaleSec: 900 });
  assert.deepStrictEqual({ ...sg.normalizeConfig({ intervalMultiplier: 1e9, minStaleSec: 1e12 }) },
    { enabled: true, intervalMultiplier: 1000, minStaleSec: 7 * 24 * 3600 });
});
check('созлама оширса — сукут бўйича эски, созлама бўйича янги тик ишлайди (every 1 min, ×10 → 600 с)', async () => {
  const h = harness({ config: { intervalMultiplier: 10 } });
  const c = counter();
  const g = h.guard.wrap('every 1 minutes', c.fn);
  assert.strictEqual(await g(h.ctxAged(9 * MIN)), 'ran');
  assert.strictEqual(await g(h.ctxAged(10 * MIN + 1)), null);
  assert.strictEqual(c.calls.length, 1);
});
check('созлама фақат эски тикда ўқилади, 60 с кэш: 900 тиклик навбат → 1 ўқиш; 60 с дан кейин қайта', async () => {
  const h = harness();
  const c = counter();
  const g = h.guard.wrap('every 1 minutes', c.fn);
  for (let i = 0; i < 50; i += 1) await g(h.ctxAged(1000)); // янги тиклар
  assert.strictEqual(h.reads, 0);
  for (let i = 0; i < 900; i += 1) await g(h.ctxAged((16 * 60 - i) * MIN));
  assert.strictEqual(h.reads, 1);
  assert.strictEqual(c.calls.length, 50);
  h.nowMs += sg.CONFIG_TTL_MS;
  await g(h.ctxAged(60 * MIN));
  assert.strictEqual(h.reads, 2);
});
check('созлама ўқиб бўлмаса → қоровул ЁҚИҚ (ўтказади) + битта WARNING (кэш даврида такрорланмайди)', async () => {
  const h = harness({ configError: new Error('UNAVAILABLE') });
  const c = counter();
  const g = h.guard.wrap('every 1 minutes', c.fn);
  assert.strictEqual(await g(h.ctxAged(60 * MIN)), null);
  assert.strictEqual(await g(h.ctxAged(59 * MIN)), null);
  assert.strictEqual(c.calls.length, 0);
  const warn = h.logs.filter((e) => e.action === 'schedulerStaleGuardConfig');
  assert.strictEqual(warn.length, 1);
  assert.strictEqual(warn[0].severity, 'WARNING');
  assert.strictEqual(warn[0].errorCode, 'SCHEDULER_GUARD_CONFIG_READ_FAILED');
});

// ── 5. Кузатув (log спами йўқ) ────────────────────────────────────────────────
check('log: 250 эски тик → 3 қатор (1, 100, 100), янги тикда қолдиқ 49; йиғинди 250; майдонлар тўлиқ', async () => {
  const h = harness();
  const c = counter();
  const g = h.guard.wrap('every 1 minutes', c.fn);
  for (let i = 0; i < 250; i += 1) await g(h.ctxAged((16 * 60 - i) * MIN));
  let skips = h.logs.filter((e) => e.action === 'schedulerStaleSkip');
  assert.deepStrictEqual(skips.map((e) => e.skipped), [1, 100, 100]);
  await g(h.ctxAged(1000)); // янги тик — қолдиқ чиқади ва иш бажарилади
  skips = h.logs.filter((e) => e.action === 'schedulerStaleSkip');
  assert.deepStrictEqual(skips.map((e) => e.skipped), [1, 100, 100, 49]);
  assert.strictEqual(skips.reduce((s, e) => s + e.skipped, 0), 250);
  assert.strictEqual(skips[3].totalSkipped, 250);
  assert.strictEqual(c.calls.length, 1);
  const first = skips[0];
  assert.strictEqual(first.fn, 'testFn');
  assert.strictEqual(first.schedule, 'every 1 minutes');
  assert.strictEqual(first.result, 'skipped');
  assert.strictEqual(first.thresholdSec, 300);
  assert.strictEqual(first.oldestAgeSec, 16 * 3600);
  assert.strictEqual(skips[1].oldestAgeSec, (16 * 60 - 1) * 60);
  assert.strictEqual(skips[1].newestAgeSec, (16 * 60 - 100) * 60);
  await g(h.ctxAged(1000));
  assert.strictEqual(h.logs.filter((e) => e.action === 'schedulerStaleSkip').length, 4, 'қолдиқ йўқ — қатор йўқ');
});
check('log: дақиқада бир марта (100 га етмаса ҳам)', async () => {
  const h = harness();
  const g = h.guard.wrap('every 2 minutes', counter().fn);
  await g(h.ctxAged(60 * MIN)); // биринчи → дарҳол
  for (let i = 0; i < 5; i += 1) await g(h.ctxAged(60 * MIN));
  assert.strictEqual(h.logs.length, 1);
  h.nowMs += sg.LOG_EVERY_MS;
  await g(h.ctxAged(60 * MIN));
  assert.deepStrictEqual(h.logs.map((e) => e.skipped), [1, 6]);
});

// ── 6. Builder: ҳақиқий firebase-functions v1 ──────────────────────────────────
check('fnCaps.schedule: ҳақиқий v1 builder — schedule/timeZone/maxInstances/timeout сақланади, белги қўйилади', () => {
  const cf = fnCaps.schedule(functions.runWith(fnCaps.scheduler({ timeoutSeconds: 300 })).pubsub, 'every 5 minutes')
    .timeZone('Asia/Tashkent').onRun(() => null);
  const e = cf.__endpoint;
  assert.strictEqual(e.scheduleTrigger.schedule, 'every 5 minutes');
  assert.strictEqual(e.scheduleTrigger.timeZone, 'Asia/Tashkent');
  assert.strictEqual(e.maxInstances, 1);
  assert.strictEqual(e.timeoutSeconds, 300);
  assert.deepStrictEqual({ ...cf[sg.MARK] }, { schedule: 'every 5 minutes', guarded: true, intervalSec: 300, staleAfterSec: 900 });
  assert.ok(!Object.keys(cf).includes(sg.MARK), 'белги enumerable эмас');
});
check('fnCaps.schedule: ҳар чақирув ЯНГИ builder — бирининг timeZone/runWith иккинчисига ўтмайди', () => {
  const a = fnCaps.schedule(functions.runWith(fnCaps.scheduler({ timeoutSeconds: 540 })).pubsub, 'every 1 minutes')
    .timeZone('Asia/Tashkent').onRun(() => null);
  const b = fnCaps.schedule(functions.runWith(fnCaps.scheduler()).pubsub, 'every 2 minutes').onRun(() => null);
  assert.strictEqual(a.__endpoint.scheduleTrigger.timeZone, 'Asia/Tashkent');
  assert.notStrictEqual(b.__endpoint.scheduleTrigger.timeZone, 'Asia/Tashkent');
  assert.strictEqual(a.__endpoint.timeoutSeconds, 540);
  assert.notStrictEqual(b.__endpoint.timeoutSeconds, 540);
  assert.strictEqual(b.__endpoint.scheduleTrigger.schedule, 'every 2 minutes');
});
check('ҳақиқий v1 cloud function: эски event → handler йўқ; янги event ва `.run({})` → handler', async () => {
  const h = harness();
  const c = counter();
  const cf = h.guard.schedule(functions.runWith(fnCaps.scheduler()).pubsub, 'every 1 minutes').onRun(c.fn);
  assert.strictEqual(await cf({}, { timestamp: iso(h.nowMs - 16 * 3600 * 1000), eventId: 'old' }), null);
  assert.strictEqual(c.calls.length, 0);
  assert.strictEqual(await cf({}, { timestamp: iso(h.nowMs - 1000), eventId: 'new' }), 'ran');
  assert.strictEqual(await cf.run({}), 'ran');
  assert.strictEqual(c.calls.length, 2);
});
check('тез бўлмаган жадвал: белги guarded=false, handler ўралмайди', () => {
  const cf = fnCaps.schedule(functions.runWith(fnCaps.scheduler()).pubsub, 'every 60 minutes').onRun(() => null);
  assert.deepStrictEqual({ ...cf[sg.MARK] }, { schedule: 'every 60 minutes', guarded: false, intervalSec: null, staleAfterSec: null });
});
check('pubsub(): .schedule қоровулдан ўтади, .topic ўзгаришсиз узатилади', () => {
  const seen = [];
  const fake = {
    topic: (t) => { seen.push(['topic', t]); return 'T'; },
    schedule: (s) => ({ timeZone() { return this; }, onRun: (fn) => { seen.push(['onRun', s]); return function cf() { return fn; }; } }),
  };
  const ps = sg.createSchedulerGuard({ loadConfig: async () => null }).pubsub(fake);
  assert.strictEqual(ps.topic('abc'), 'T');
  const cf = ps.schedule('every 10 minutes').timeZone('Asia/Tashkent').onRun(() => 1);
  assert.strictEqual(cf[sg.MARK].intervalSec, 600);
  assert.deepStrictEqual(seen, [['topic', 'abc'], ['onRun', 'every 10 minutes']]);
});

// ── 7. РЕЕСТР: index.js ───────────────────────────────────────────────────────
const EXPECTED_GUARDED = {
  autoUpdateDepartureTime: 'every 1 minutes',
  escalateDeliveryFailed: 'every 1 minutes',
  escalateRestaurantDeliveryFailed: 'every 1 minutes',
  expirePendingTrips: 'every 1 minutes',
  expireReturnedRestaurantOrders: 'every 1 minutes',
  expireUnacceptedBusinessOrders: 'every 1 minutes',
  expireUnacceptedRestaurantOrders: 'every 1 minutes',
  releaseStaleReservations: 'every 1 minutes',
  cleanupStaleDrivers: 'every 2 minutes',
  marshrutDriverAutoOffline: 'every 2 minutes',
  buildTvFeedJson: 'every 5 minutes',
  buildMarketLists: 'every 5 minutes', // w3-extras (эга 2026-12-15)
  courierCashPendingSweep: 'every 5 minutes',
  expireRestaurantBookings: 'every 5 minutes',
  restaurantCourierSharePendingSweep: 'every 5 minutes',
  smShortageExpireSweep: 'every 5 minutes',
  relayEscrowReconcile: 'every 10 minutes',
  wholesaleOrdersReconcile: 'every 10 minutes',
  birthdayPromptDaily: '*/10 8-19 * * *',
  courierPayoutReconcile: 'every 15 minutes',
  expireTvContent: 'every 15 minutes',
  productPromoExpirySweep: 'every 15 minutes',
  relayCashReconcile: 'every 15 minutes',
  smFarmerPrepWatch: 'every 15 minutes',
  smWeeklyReminder: 'every 15 minutes',
  treeClaimJanitor: 'every 15 minutes', // S1 аудит F2 — осилиб қолган claim'лар (fixer 2026-12-24)
  familyNotifySweep: 'every 15 minutes', // S5 оилавий хабарлар тарқатиш (family_messages.js, 2026-12-24)
  familyRobot: '*/15 0-11,19-21 * * *', // S5 оилавий робот (family_robot.js, 2026-12-24)
  holidayReminders: '*/15 9-20 * * *',
};

let schedulers = [];
let loadError = null;
try {
  const fns = require('../index.js');
  (function collect(obj, prefix) {
    for (const [k, v] of Object.entries(obj)) {
      const name = prefix ? `${prefix}-${k}` : k;
      if (typeof v === 'function' && v.__endpoint) {
        if (v.__endpoint.scheduleTrigger) schedulers.push({ name, schedule: v.__endpoint.scheduleTrigger.schedule, mark: v[sg.MARK] });
      } else if (v && typeof v === 'object' && !Array.isArray(v)) collect(v, name);
    }
  })(fns, '');
} catch (e) { loadError = e; schedulers = []; }

check('реестр: index.js юкланди, жадваллар топилди', () => {
  assert.strictEqual(loadError, null, loadError && loadError.stack);
  assert.ok(schedulers.length >= 50, `schedulers=${schedulers.length}`);
});
check('реестр: ҳар жадвал сатри таниш (номаълум шакл йўқ — янги шакл аввал қоровул қарори)', () => {
  assert.deepStrictEqual(schedulers.filter((x) => sg.scheduleIntervalSec(x.schedule) === null).map((x) => `${x.name}=${x.schedule}`), []);
});
check('реестр: ҲАР тез жадвал (≤ 15 дақ) қоровулдан ўтган ва белгидаги сатр = эълон қилинган сатр', () => {
  const bad = schedulers.filter((x) => sg.guardedIntervalSec(x.schedule) !== null)
    .filter((x) => !(x.mark && x.mark.guarded === true && x.mark.schedule === x.schedule
      && x.mark.intervalSec === sg.guardedIntervalSec(x.schedule)))
    .map((x) => `${x.name} (${x.schedule})`);
  assert.deepStrictEqual(bad, []);
});
check('реестр: узун жадваллар қўриқланмаган (белги йўқ ёки guarded=false)', () => {
  const bad = schedulers.filter((x) => sg.guardedIntervalSec(x.schedule) === null && x.mark && x.mark.guarded)
    .map((x) => x.name);
  assert.deepStrictEqual(bad, []);
});
check(`реестр: қўриқланган рўйхат аниқ — ${Object.keys(EXPECTED_GUARDED).length} та (ном → жадвал)`, () => {
  const got = Object.fromEntries(schedulers.filter((x) => x.mark && x.mark.guarded).map((x) => [x.name, x.schedule]).sort());
  const want = Object.fromEntries(Object.entries(EXPECTED_GUARDED).sort());
  assert.deepStrictEqual(got, want);
});

// ── 8. Иккала codebase нусхаси бир хил ────────────────────────────────────────
check('мослик: functions/scheduler_guard.js ↔ functions_demand/core/scheduler_guard.js байтма-байт', () => {
  const read = (p) => fs.readFileSync(path.join(__dirname, p), 'utf8').replace(/\r\n/g, '\n');
  assert.ok(read('../../functions_demand/core/scheduler_guard.js') === read('../scheduler_guard.js'), 'нусхалар фарқ қилади');
});

(async () => {
  for (const [name, fn] of queue) {
    try { await fn(); pass += 1; console.log(`PASS - ${name}`); } catch (e) {
      failCount += 1; console.log(`FAIL - ${name} :: ${e.message}`);
    }
  }
  console.log(`\n${pass} passed, ${failCount} failed`);
  // index.js таймерлари/уланишлари жараённи ушлаб қолмасин.
  setTimeout(() => process.exit(failCount ? 1 : 0), 50);
})();
