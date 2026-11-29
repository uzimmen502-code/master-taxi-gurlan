/**
 * «AVA бонус» (эга 2026-11-30) — соф функциялар: вилоят бюджети, бир нечта туркумли бакет, машина бонуси туркумлари.
 *   node functions/test/ava_bonus_pure.test.js
 */
'use strict';
const assert = require('assert');
const inc = require('../incentives');
const ins = require('../car_insurance');

const results = [];
const check = (name, fn) => {
  try { fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) { results.push(false); console.log(`FAIL - ${name} :: ${e.stack || e.message}`); }
};
const NOW = Date.UTC(2026, 10, 30);
const grant = (id, buckets, extra = {}) => ({ id, programId: 'p', remaining: 100000, buckets, maxOrderSharePct: 100, expiresAtMs: NOW + 1e9, ...extra });

check('B1 вилоят калити: regionId бўлмаса — _none; бюджет сукути 200 млрд; чегара ичида/устида', () => {
  assert.strictEqual(inc.regionKeyOf({ regionId: 'xorazm' }), 'xorazm');
  assert.strictEqual(inc.regionKeyOf({}), '_none');
  assert.strictEqual(inc.regionKeyOf({ regionId: 'X Y' }), '_none');
  assert.strictEqual(inc.DEFAULT_REGION_BUDGET, 200000000000);
  assert.deepStrictEqual(inc.regionBudgetOf(null), { budget: 200000000000, granted: 0 });
  const st = inc.regionBudgetOf({ budget: 10000, granted: 5000 });
  assert.strictEqual(inc.regionAllows(st, 5000), true, 'чегарага тенг — мумкин');
  assert.strictEqual(inc.regionAllows(st, 5001), false);
});

check('B2 бакет калити: саралланган, такрорсиз, 2..10 туркум; comboBucketOf', () => {
  assert.strictEqual(inc.comboBucketOf(['tire', 'oil', 'battery', 'supermarket', 'oil']), 'battery+oil+supermarket+tire');
  assert.strictEqual(inc.comboBucketOf([]), 'any');
  assert.strictEqual(inc.comboBucketOf(['tire']), 'tire');
  assert.strictEqual(inc.isComboBucket('battery+oil+supermarket+tire'), true);
  assert.strictEqual(inc.isComboBucket('tire+oil'), false, 'сараланмаган');
  assert.strictEqual(inc.isComboBucket('oil+oil'), false);
  assert.strictEqual(inc.isComboBucket('oil'), false);
});

check('B3 бир нечта туркумли бакет: фақат ўз туркумларини қоплайди (супермаркет ва шина — ҳа, бошқа маҳсулот — йўқ)', () => {
  const g = grant('g1', { 'battery+oil+supermarket+tire': 100000 });
  const p1 = inc.computeIncentivePlan([g], [{ category: 'supermarket', total: 30000 }, { category: 'tire', total: 50000 }, { category: 'general', total: 40000 }], NOW);
  assert.strictEqual(p1.total, 80000);
  assert.deepStrictEqual(p1.perGrant[0].byBucket, { 'battery+oil+supermarket+tire': 80000 });
  const p2 = inc.computeIncentivePlan([g], [{ category: 'insurance', total: 50000 }], NOW);
  assert.strictEqual(p2.total, 0, 'суғурта — бу туркумлар ичида эмас');
  // Улуш чегараси (50 %) — ўз туркумлари суммасидан.
  const p3 = inc.computeIncentivePlan([grant('g2', { 'oil+supermarket': 100000 }, { maxOrderSharePct: 50 })],
    [{ category: 'supermarket', total: 60000 }, { category: 'general', total: 100000 }], NOW);
  assert.strictEqual(p3.total, 30000);
});

check('B4 эски бакетлар ўзгармади: any — ҳаммаси, битта туркум — фақат ўзи', () => {
  assert.strictEqual(inc.computeIncentivePlan([grant('a', { any: 100000 })], [{ category: 'general', total: 10000 }, { category: 'tire', total: 5000 }], NOW).total, 15000);
  assert.strictEqual(inc.computeIncentivePlan([grant('s', { supermarket: 100000 })], [{ category: 'general', total: 10000 }, { category: 'supermarket', total: 5000 }], NOW).total, 5000);
});

check('B5 рағбат дастури валидацияси бирикма бакетни қабул қилади; машина кампанияси bonusCategories', () => {
  const base = { key: 'car_x', title: { uz_Cyrl: 'a', uz_Latn: 'a', ru: 'a' }, stage: 'off', amount: 100000, maxOrderSharePct: 50,
    validityDays: 365, budgetTotal: 100000000000, audience: { gender: 'any', newUsersSince: NOW } };
  const v = inc.validateProgram({ ...base, buckets: [{ category: 'battery+oil+supermarket+tire', amount: 100000 }] });
  assert.strictEqual(v.buckets[0].category, 'battery+oil+supermarket+tire');
  assert.throws(() => inc.validateProgram({ ...base, buckets: [{ category: 'tire+oil', amount: 100000 }] }));
  const camp = (extra) => ins.validateCampaign(2026, { stage: 'off', internalPhones: [], pilotDistrictIds: [], bonusEnabled: true, bonusAmount: 100000,
    bonusValidityDays: 365, bonusMaxOrderSharePct: 50, bonusBudgetTotal: 100000000000, oilEnabled: true,
    oilSteps: [{ count: 1, pct: 25 }, { count: 2, pct: 50 }, { count: 3, pct: 75 }, { count: 4, pct: 100 }], ...extra });
  const ok = camp({ bonusCategories: ['tire', 'oil', 'battery', 'supermarket'] });
  assert.strictEqual(ok.ok, true, JSON.stringify(ok.errors));
  assert.deepStrictEqual(ok.value.bonusCategories, ['battery', 'oil', 'supermarket', 'tire']);
  assert.deepStrictEqual(ok.value.oilSteps.map((s) => s.pct), [25, 50, 75, 100]);
  assert.strictEqual(camp({ bonusCategories: ['Tire!'] }).ok, false);
  assert.deepStrictEqual(camp({}).value.bonusCategories, [], 'эски кампания — any');
});

const passed = results.filter(Boolean).length;
console.log(`\n${passed}/${results.length} passed`);
process.exit(passed === results.length ? 0 : 1);
