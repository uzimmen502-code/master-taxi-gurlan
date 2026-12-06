/**
 * demand codebase — maxInstances чегаралари (эга 2026-12-06, «таклифингга розиман»).
 *
 *   node functions_demand/test/function_caps.test.js
 *
 * Emulator керак эмас: index.js юкланади, фақат `__endpoint` метамаълумоти ўқилади.
 * Қулф: ҳамма demand функцияси `fn` орқали тури бўйича чегара олади (жадвал 1, trigger 5, callable 50),
 * minInstances ҳеч қайсисида йўқ, 540 с фақат жадвал тозаловчилари ва аниқ ёзилганларда (f4b92f1f мерос
 * регрессияси), SCHEDULER/TRIGGER қийматлари functions/function_caps.js билан бир хил (иккита нусха — мослик).
 */
'use strict';
const assert = require('assert');

process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-demand-caps';
process.env.FUNCTIONS_EMULATOR = 'true';

const { MAX_INSTANCES: CAP } = require('../core/function_caps');
const fns = require('../index.js');

let passed = 0;
function ok(name, fn) {
  try {
    fn();
    passed += 1;
    console.log(`  OK  ${name}`);
  } catch (e) {
    console.error(`  XATO ${name}\n       ${e.message}`);
    process.exitCode = 1;
  }
}

const num = (v) => (typeof v === 'number' ? v : null);
const endpoints = Object.entries(fns).filter(([, v]) => typeof v === 'function' && v.__endpoint)
  .map(([name, v]) => ({ name, e: v.__endpoint }));
const kindOf = (e) => (e.scheduleTrigger ? 'scheduler' : e.eventTrigger ? 'trigger' : e.callableTrigger ? 'callable' : 'unknown');
const capOf = { scheduler: CAP.SCHEDULER, trigger: CAP.TRIGGER, callable: CAP.CALLABLE };
const by = {};
for (const x of endpoints) (by[kindOf(x.e)] = by[kindOf(x.e)] || []).push(x);
console.log('endpoints:', endpoints.length, Object.fromEntries(Object.entries(by).map(([k, v]) => [k, v.length])));

ok('index.js юкланди: жадвал, trigger ва callable бор; номаълум тур йўқ', () => {
  assert.ok(endpoints.length > 50, `endpoints=${endpoints.length}`);
  for (const k of ['scheduler', 'trigger', 'callable']) assert.ok((by[k] || []).length > 0, `${k} йўқ`);
  assert.deepStrictEqual((by.unknown || []).map((x) => x.name), []);
});

for (const kind of ['scheduler', 'trigger', 'callable']) {
  ok(`${kind}: ҳаммасида 1 ≤ maxInstances ≤ ${capOf[kind]}`, () => {
    const bad = (by[kind] || []).filter((x) => {
      const m = num(x.e.maxInstances);
      return m === null || m < 1 || m > capOf[kind];
    }).map((x) => `${x.name}=${num(x.e.maxInstances)}`);
    assert.deepStrictEqual(bad, []);
  });
}

ok('minInstances ҳеч бир demand функциясида йўқ', () => {
  assert.deepStrictEqual(endpoints.filter((x) => (num(x.e.minInstances) || 0) > 0).map((x) => x.name), []);
});

ok('540 с мерос ўтмаган: фақат жадваллар + adminMigrateTaxiDrivers + runDemandAnalytics', () => {
  const long = endpoints.filter((x) => num(x.e.timeoutSeconds) === 540 && kindOf(x.e) !== 'scheduler')
    .map((x) => x.name).sort();
  assert.deepStrictEqual(long, ['adminMigrateTaxiDrivers', 'runDemandAnalytics']);
});

ok('region europe-west1 сақланди (ҳамма функция)', () => {
  const bad = endpoints.filter((x) => JSON.stringify(x.e.region) !== JSON.stringify(['europe-west1'])).map((x) => x.name);
  assert.deepStrictEqual(bad, []);
});

ok('мослик: SCHEDULER/TRIGGER = functions/function_caps.js', () => {
  // eslint-disable-next-line global-require
  const main = require('../../functions/function_caps').MAX_INSTANCES;
  assert.strictEqual(CAP.SCHEDULER, main.SCHEDULER);
  assert.strictEqual(CAP.TRIGGER, main.TRIGGER);
  assert.ok(Object.isFrozen(CAP));
});

console.log(`\n${passed} test o'tdi.`);
setTimeout(() => process.exit(process.exitCode || 0), 50);
