/**
 * demand codebase — эскирган жадвал тики қоровули (эга 2026-12-06, «…даврий нагрузкадан келиб чиқиб
 * тозалашни ёқиб қўйсак»).
 *
 *   node functions_demand/test/scheduler_guard.test.js
 *
 * Emulator керак эмас: index.js юкланади, фақат `__endpoint` ва `__staleTickGuard` белгиси ўқилади, ҳеч бир
 * жадвал handler'и чақирилмайди. Қулф: ҳар demand жадвали `fn.pubsub` орқали қоровулдан ўтади (тез ≤ 15 дақ →
 * guarded, узун → guarded=false), core/scheduler_guard.js functions/scheduler_guard.js билан байтма-байт бир хил
 * (тўлиқ соф тестлар — functions/test/scheduler_guard.test.js), demand нусхасида эски тик ўтказилади,
 * янгиси ва kill-switch ўчиқ бўлса ишлайди.
 */
'use strict';
const assert = require('assert');
const fs = require('fs');
const path = require('path');

process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-demand-scheduler-guard';
process.env.FUNCTIONS_EMULATOR = 'true';

const sg = require('../core/scheduler_guard');
const fns = require('../index.js');

let passed = 0;
const queue = [];
function ok(name, fn) { queue.push([name, fn]); }

const EXPECTED_GUARDED = {
  wholesaleDeliveryFailedSweeper: 'every 1 minutes',
  presenceSweeper: 'every 2 minutes',
  expireDemandsSweeper: 'every 5 minutes',
  wholesaleCardDisputeSweeper: 'every 5 minutes',
  legChainSweeper: 'every 10 minutes',
  reopenStaleAssignments: 'every 10 minutes',
  wholesaleShipmentReconcile: 'every 10 minutes',
  wholesaleBankPaymentSweeper: 'every 15 minutes',
  wholesaleSellerDecisionSweeper: 'every 15 minutes',
};
const EXPECTED_UNGUARDED = { aggregateDemandAnalytics: '30 2 * * *', capabilitySweeper: 'every 60 minutes' };

const schedulers = Object.entries(fns)
  .filter(([, v]) => typeof v === 'function' && v.__endpoint && v.__endpoint.scheduleTrigger)
  .map(([name, v]) => ({ name, schedule: v.__endpoint.scheduleTrigger.schedule, mark: v[sg.MARK] }));

ok('index.js юкланди: 11 жадвал', () => {
  assert.strictEqual(schedulers.length, Object.keys(EXPECTED_GUARDED).length + Object.keys(EXPECTED_UNGUARDED).length);
});
ok('ҳар жадвал сатри таниш (номаълум шакл йўқ)', () => {
  assert.deepStrictEqual(schedulers.filter((x) => sg.scheduleIntervalSec(x.schedule) === null).map((x) => x.name), []);
});
ok('ҲАР demand жадвали `fn.pubsub` орқали қоровулдан ўтган, белгидаги сатр = эълон қилинган сатр', () => {
  const bad = schedulers.filter((x) => !(x.mark && x.mark.schedule === x.schedule
    && x.mark.guarded === (sg.guardedIntervalSec(x.schedule) !== null)
    && x.mark.intervalSec === sg.guardedIntervalSec(x.schedule))).map((x) => `${x.name} (${x.schedule})`);
  assert.deepStrictEqual(bad, []);
});
ok(`қўриқланган рўйхат аниқ — ${Object.keys(EXPECTED_GUARDED).length} та; узун 2 таси қўриқланмаган`, () => {
  const pick = (g) => Object.fromEntries(schedulers.filter((x) => Boolean(x.mark && x.mark.guarded) === g)
    .map((x) => [x.name, x.schedule]).sort());
  assert.deepStrictEqual(pick(true), Object.fromEntries(Object.entries(EXPECTED_GUARDED).sort()));
  assert.deepStrictEqual(pick(false), Object.fromEntries(Object.entries(EXPECTED_UNGUARDED).sort()));
});
ok('чегаралар: 1 дақ → 300 с, 2 → 360, 5 → 900, 10 → 1800, 15 → 2700', () => {
  const by = Object.fromEntries(schedulers.map((x) => [x.name, x.mark && x.mark.staleAfterSec]));
  assert.strictEqual(by.wholesaleDeliveryFailedSweeper, 300);
  assert.strictEqual(by.presenceSweeper, 360);
  assert.strictEqual(by.expireDemandsSweeper, 900);
  assert.strictEqual(by.legChainSweeper, 1800);
  assert.strictEqual(by.wholesaleBankPaymentSweeper, 2700);
});
ok('мослик: core/scheduler_guard.js = functions/scheduler_guard.js (байтма-байт)', () => {
  const read = (p) => fs.readFileSync(path.join(__dirname, p), 'utf8').replace(/\r\n/g, '\n');
  assert.ok(read('../core/scheduler_guard.js') === read('../../functions/scheduler_guard.js'), 'нусхалар фарқ қилади');
});
ok('demand нусхаси: эски тик ўтказилади, янгиси ишлайди, kill-switch ўчиқ → ишлайди', async () => {
  const T0 = Date.parse('2026-12-06T08:00:00.000Z');
  let config = null;
  let calls = 0;
  const guard = sg.createSchedulerGuard({ now: () => T0, loadConfig: async () => config, log: () => {}, fnName: () => 't' });
  const g = guard.wrap('every 1 minutes', () => { calls += 1; return 'ran'; });
  const aged = (ms) => ({ timestamp: new Date(T0 - ms).toISOString() });
  assert.strictEqual(await g(aged(16 * 3600 * 1000)), null);
  assert.strictEqual(await g(aged(300000)), 'ran');
  assert.strictEqual(await g(aged(300001)), null);
  assert.strictEqual(calls, 1);
  config = { enabled: false };
  const guardOff = sg.createSchedulerGuard({ now: () => T0, loadConfig: async () => config, log: () => {}, fnName: () => 't' });
  const g2 = guardOff.wrap('every 1 minutes', () => { calls += 1; return 'ran'; });
  assert.strictEqual(await g2(aged(16 * 3600 * 1000)), 'ran');
  assert.strictEqual(calls, 2);
});

(async () => {
  for (const [name, fn] of queue) {
    try {
      await fn();
      passed += 1;
      console.log(`  OK  ${name}`);
    } catch (e) {
      console.error(`  XATO ${name}\n       ${e.message}`);
      process.exitCode = 1;
    }
  }
  console.log(`\n${passed} test o'tdi.`);
  setTimeout(() => process.exit(process.exitCode || 0), 50);
})();
