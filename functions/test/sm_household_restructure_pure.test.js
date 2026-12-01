/**
 * Эски «Уй-рўзғор ва гигиена» → 10 категория / 84 гуруҳ (эга 2026-12-01) — соф режа:
 *   node test/sm_household_restructure_pure.test.js
 */
'use strict';
const assert = require('assert');
const sm = require('../supermarket');
const { planHouseholdRestructure, affectedGroupIds } = require('../tools/sm_household_restructure');
const PROD = require('./fixtures/sm_taxonomy_prod_v2_2026-12-01.json');
const DEFS = require('../tools/data/supermarket_household_v1.json');

const results = [];
const check = (name, fn) => {
  try { fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) { results.push(false); console.log(`FAIL - ${name} :: ${e.message}`); }
};
const offer = (id, smGroupId, smCategoryId = 'household', extra = {}) => ({ id, data: { smGroupId, smCategoryId, smSample: true, ...extra } });
const PROD_OFFERS = [
  offer('1Q66QvFx1U4TAvIrmP9Q', 'laundry'), offer('55v7KilRuDMECmJT9KIq', 'laundry'), offer('SHK6j0g93weqhyMlJS7i', 'laundry'),
  offer('QKipWbReIhU6k41WEgLC', 'laundry'), offer('maG03sPry22FaUKQ7r3a', 'laundry'),
  offer('97mbmz9UPsWs81yFuoGU', 'toilet_paper'), offer('EQPmyU30X4Ws1MsnYK0m', 'toilet_paper'), offer('OhvFEQLnufd8M28jzAAS', 'toilet_paper'),
  offer('uUFvZi8QOci1uJkudEVZ', 'toilet_paper'), offer('vMIZupo58kkr1PphZkDt', 'toilet_paper'),
  offer('NYvMoQsnI7kLK7n9HBE3', 'soap'), offer('e49VhjmfUj0SVk4WpyuX', 'dish_wash'),
  offer('B1cbjZOnfittPY7UB07N', 'small_household'), offer('bfF7EYZgfBQEdbC0y5BZ', 'small_household'), offer('U7hCYU5jMZ5hVWIlWn3L', 'small_household'),
];

check('R1 маълумот файли: 10 категория, 84 гуруҳ (эга рўйхати), ҳаммаси mixed, 3 тил', () => {
  const counts = DEFS.categories.map((c) => c.groups.length);
  assert.deepStrictEqual(counts, [12, 8, 7, 8, 8, 10, 8, 9, 6, 8]);
  assert.strictEqual(counts.reduce((a, b) => a + b, 0), 84);
  for (const c of DEFS.categories) {
    assert.strictEqual(c.mixed, true, c.id);
    for (const g of c.groups) for (const l of sm.LANGS) assert.ok(g.names[l] && g.names[l].trim(), `${g.id}.${l}`);
  }
  // Янги лотин алифбоси: o' g' sh ch ишлатилмайди.
  const latn = JSON.stringify(DEFS.categories.map((c) => [c.names.uz_Latn, ...c.groups.map((g) => g.names.uz_Latn)]));
  assert.ok(!/o'|g'|sh|ch/i.test(latn), 'uz_Latn янги алифбода');
});

check('R2 prod v2 устида режа: 19 категория / 173 гуруҳ, текширувдан ўтади, household йўқ, id ягона', () => {
  const p = planHouseholdRestructure(PROD, DEFS, PROD_OFFERS);
  assert.deepStrictEqual(p.problems, []);
  assert.strictEqual(p.categories.length, 19);
  assert.strictEqual(p.categories.reduce((n, c) => n + c.groups.length, 0), 173);
  assert.ok(!p.categories.some((c) => c.id === 'household'));
  assert.ok(sm.validateSupermarketTaxonomy({ categories: p.categories }).ok);
  assert.deepStrictEqual(p.removedGroupIds, ['cleaner', 'small_household']);
  assert.ok(p.movedGroupIds.includes('disposable_tableware') && p.movedGroupIds.includes('laundry'));
});

check('R3 «Бир марталик идишлар» фақат битта жойда (Қоғоз ва бир марталик); байрам категориясида йўқ; жуфтлар бутун', () => {
  const p = planHouseholdRestructure(PROD, DEFS, PROD_OFFERS);
  const where = p.categories.filter((c) => c.groups.some((g) => g.id === 'disposable_tableware')).map((c) => c.id);
  assert.deepStrictEqual(where, ['paper_disposable']);
  const ids = new Set(p.categories.flatMap((c) => c.groups.map((g) => g.id)));
  for (const c of p.categories) for (const g of c.groups) for (const x of g.pairs || []) assert.ok(ids.has(x), `${g.id} -> ${x}`);
});

check('R4 намуналар: 15 та кўчади (гели/совун/қопқоқ/қўлқоп), «Гугурт» — қўлқоплар гуруҳига; гуруҳи сақланганлари — фақат категория', () => {
  const p = planHouseholdRestructure(PROD, DEFS, PROD_OFFERS);
  assert.strictEqual(p.moves.length, 15);
  const m = Object.fromEntries(p.moves.map((x) => [x.id, x.after]));
  assert.deepStrictEqual(m['1Q66QvFx1U4TAvIrmP9Q'], { smGroupId: 'laundry_gel', smCategoryId: 'laundry_care' });
  assert.deepStrictEqual(m.QKipWbReIhU6k41WEgLC, { smGroupId: 'laundry', smCategoryId: 'laundry_care' });
  assert.deepStrictEqual(m.NYvMoQsnI7kLK7n9HBE3, { smGroupId: 'laundry_soap', smCategoryId: 'laundry_care' });
  assert.deepStrictEqual(m['97mbmz9UPsWs81yFuoGU'], { smGroupId: 'toilet_paper', smCategoryId: 'paper_disposable' });
  assert.deepStrictEqual(m.B1cbjZOnfittPY7UB07N, { smGroupId: 'food_storage', smCategoryId: 'kitchen_tools' });
  assert.deepStrictEqual(m.U7hCYU5jMZ5hVWIlWn3L, { smGroupId: 'household_gloves', smCategoryId: 'household_goods' }, 'эга: яширилмайди');
});

check('R5 етим таклиф (ўчадиган гуруҳда, кўчириш йўқ) — режа рад этади; кўчириш мақсади йўқ — муаммо', () => {
  const p = planHouseholdRestructure(PROD, DEFS, [...PROD_OFFERS, offer('zz_new_1', 'cleaner')]);
  assert.ok(p.problems.includes('OFFER_ORPHAN zz_new_1 (cleaner)'));
  const p2 = planHouseholdRestructure(PROD, DEFS, PROD_OFFERS.slice(1));
  assert.ok(p2.problems.includes('MOVE_TARGET_MISSING 1Q66QvFx1U4TAvIrmP9Q'));
});

check('R6 такрор ишга тушириш: янги таксономия устида — ўзгариш йўқ (таклифлар кўчмайди)', () => {
  const p = planHouseholdRestructure(PROD, DEFS, PROD_OFFERS);
  const moved = PROD_OFFERS.map((o) => {
    const m = p.moves.find((x) => x.id === o.id);
    return { id: o.id, data: { ...o.data, ...(m ? m.after : {}) } };
  });
  const again = planHouseholdRestructure({ categories: p.categories }, { ...DEFS, removeCategories: [], removeGroups: [] }, moved);
  assert.deepStrictEqual(again.problems, []);
  assert.strictEqual(again.moves.length, 0);
  assert.strictEqual(sm.stableStringify(again.categories), sm.stableStringify(p.categories), 'таксономия ҳам ўзгармайди');
  assert.strictEqual(sm.stableStringify(again.categories.map((c) => c.id)), sm.stableStringify(p.categories.map((c) => c.id)));
});

check('R7 affectedGroupIds: household гуруҳлари + кўчадиган (disposable_tableware) + ўчадиганлар', () => {
  const ids = affectedGroupIds(PROD, DEFS);
  for (const id of ['soap', 'laundry', 'small_household', 'cleaner', 'disposable_tableware']) assert.ok(ids.includes(id), id);
  assert.ok(!ids.includes('cake'));
});

check('R8 валидатор: mixed — фақат boolean', () => {
  const p = planHouseholdRestructure(PROD, DEFS, PROD_OFFERS);
  const bad = JSON.parse(JSON.stringify(p.categories));
  bad[bad.length - 1].mixed = 'yes';
  const v = sm.validateSupermarketTaxonomy({ categories: bad });
  assert.ok(v.errors.some((e) => e.startsWith('MIXED_INVALID')), JSON.stringify(v.errors));
});

const passed = results.filter(Boolean).length;
console.log(`\n${passed}/${results.length} passed`);
process.exit(passed === results.length ? 0 : 1);
