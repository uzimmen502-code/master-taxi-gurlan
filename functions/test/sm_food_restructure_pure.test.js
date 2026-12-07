/**
 * «Озиқ-овқат» 9/89 → 24/243 (эга 2026-12-07, якуний рўйхат) — соф режа (prod v9 fixture устида):
 *   node test/sm_food_restructure_pure.test.js
 */
'use strict';
const assert = require('assert');
const sm = require('../supermarket');
const tool = require('../tools/sm_food_restructure');
const PROD = require('./fixtures/sm_taxonomy_prod_v9_2026-12-07.json');
const DEFS = require('../tools/data/supermarket_food_v2.json');

const { planFoodRestructure, planFoodRollback, mergeSynonyms } = tool;
const clone = (o) => JSON.parse(JSON.stringify(o));
const results = [];
const check = (name, fn) => {
  try { fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) { results.push(false); console.log(`FAIL - ${name} :: ${e.stack || e.message}`); }
};
const HOLIDAY = tool.holidaySeedGroupIds(DEFS);
const FOOD_OLD = DEFS.oldCategoryIds;
const NEW_CATS = ['greens_herbs', 'berries_melons', 'dried_nuts', 'legumes', 'flour_pasta', 'sugar_salt', 'deli_meat', 'fish_seafood', 'bakery', 'canned', 'spices_sauces', 'tea_coffee', 'frozen', 'snacks', 'kids_food'];
// Эганинг 24 категорияли рўйхати (2026-12-07) — тартиб ва uz_Cyrl номлари.
const OWNER_CATS = [
  ['vegetables', 'Сабзавотлар'], ['greens_herbs', 'Кўкатлар ва баргли сабзавотлар'], ['fruits_melons', 'Мевалар'],
  ['berries_melons', 'Резавор ва полиз маҳсулотлари'], ['dried_nuts', 'Қуруқ мевалар, ёнғоқлар ва уруғлар'], ['grain_flour', 'Гуруч, дон ва ёрмалар'],
  ['legumes', 'Дуккаклилар'], ['flour_pasta', 'Ун, макарон ва пишириқ хомашёси'], ['sugar_salt', 'Шакар, туз ва асал'], ['oil_spices', 'Ўсимлик ёғлари'],
  ['meat_fish', 'Гўшт ва субмаҳсулотлар'], ['eggs', 'Тухум'], ['deli_meat', 'Колбаса ва гўшт маҳсулотлари'],
  ['fish_seafood', 'Балиқ ва денгиз маҳсулотлари'], ['dairy', 'Сут маҳсулотлари ва пишлоқ'], ['bakery', 'Нон ва нонвойхона маҳсулотлари'],
  ['holiday_sweets', 'Қандолат ва ширинликлар'], ['canned', 'Консерва ва тузламалар'], ['spices_sauces', 'Зираворлар, соуслар ва қўшимчалар'],
  ['tea_coffee', 'Чой, қаҳва ва какао'], ['drinks', 'Ичимликлар'], ['frozen', 'Музлатилган маҳсулотлар'],
  ['snacks', 'Газаклар ва тез тайёрланадиган маҳсулотлар'], ['kids_food', 'Болалар озиқ-овқати'],
];
// Эга рўйхатидан қўшилган гуруҳлар (дубликатсиз) → категория.
const OWNER_ADDED = {
  red_radish: 'vegetables', cauliflower_broccoli: 'vegetables', dill: 'greens_herbs', coriander: 'greens_herbs', parsley: 'greens_herbs', basil: 'greens_herbs',
  mint: 'greens_herbs', spinach: 'greens_herbs', arugula: 'greens_herbs', celery: 'greens_herbs', mango: 'fruits_melons', pineapple: 'fruits_melons',
  avocado: 'fruits_melons', raspberry: 'berries_melons', blackcurrant: 'berries_melons', dried_figs: 'dried_nuts', hazelnuts: 'dried_nuts', cashews: 'dried_nuts',
  sesame: 'dried_nuts', other_flour: 'flour_pasta', powdered_sugar: 'sugar_salt', corn_oil: 'oil_spices', offal: 'meat_fish', chicken_offal: 'meat_fish',
  qazi: 'deli_meat', fish_fillet: 'fish_seafood', bagels: 'bakery', gingerbread: 'holiday_sweets', pastries: 'holiday_sweets', canned_mushrooms: 'canned',
  canned_salads: 'canned', turmeric: 'spices_sauces', cinnamon: 'spices_sauces', bay_leaf: 'spices_sauces', mustard: 'spices_sauces', soy_sauce: 'spices_sauces',
  salad_dressings: 'spices_sauces', frozen_fruits: 'frozen', cutlets_nuggets: 'frozen', frozen_fries: 'frozen', salted_nuts: 'snacks',
  baby_porridge: 'kids_food', baby_puree: 'kids_food', baby_cookies: 'kids_food', baby_juice: 'kids_food',
};
// Эганинг якуний рўйхати (2026-12-07): ҳар категория охирида «Бошқалар» = <categoryId>_other;
// unit/step/weighed — категориядаги энг кўп учрайдигани (тенг бўлса — piece/1/false); эга 2026-12-07 тасдиқлади.
const OTHER_NAMES = { uz_Cyrl: 'Бошқалар', uz_Latn: 'Boşqalar', ru: 'Другое' };
const OTHER_UNIT = {
  vegetables: ['kg', 0.5, true], greens_herbs: ['bunch', 1, false], fruits_melons: ['kg', 0.5, true], berries_melons: ['pack', 1, false],
  dried_nuts: ['kg', 0.25, true], grain_flour: ['kg', 0.5, false], legumes: ['kg', 0.5, false], flour_pasta: ['pack', 1, false],
  sugar_salt: ['piece', 1, false], oil_spices: ['piece', 1, false], meat_fish: ['kg', 0.5, true], eggs: ['pack', 1, false],
  deli_meat: ['kg', 0.25, true], fish_seafood: ['kg', 0.5, true], dairy: ['piece', 1, false], bakery: ['piece', 1, false],
  holiday_sweets: ['piece', 1, false], canned: ['piece', 1, false], spices_sauces: ['piece', 1, false], tea_coffee: ['pack', 1, false],
  drinks: ['piece', 1, false], frozen: ['pack', 1, false], snacks: ['piece', 1, false], kids_food: ['piece', 1, false],
};
const isOther = (g) => /_other$/.test(g.id);

// prod 2026-12-07 (read-only): озиқ-овқатдаги 44 намуна — [id, group, category, name]
const P = [
  ['0ZOyr4hJbV2mJXuKTcDb', 'flour', 'grain_flour'], ['1RwCTG1jRxHsKRSzhIlu', 'flour', 'grain_flour'], ['rDZg3466Fc8dnTxurTNU', 'flour', 'grain_flour'],
  ['5aR8PRwjJed8XdUOJbAA', 'pasta', 'grain_flour'], ['J0Gnh7dm9kMIfCKta8ka', 'pasta', 'grain_flour'], ['jLvWXZd03IZsNS9oVRV7', 'pasta', 'grain_flour'],
  ['yr4kN0TCgtBJeZt8DIub', 'pasta', 'grain_flour'], ['6Cu2SSakjyrKGDGXCSg5', 'pearl_barley', 'grain_flour'], ['OqTR3VGESmqQJxOS8KEA', 'funchoza', 'grain_flour'],
  ['y5Csc75UxCAnn9zDRhAz', 'chickpea', 'grain_flour', 'горох Натурелла'],
  ['0zdvrZ65xhfUXUNnqyQK', 'black_tea', 'oil_spices'], ['BIqwG5E4QhPkn1OjHzOW', 'black_tea', 'oil_spices'], ['cYG272tBUTU5JbArfO6A', 'black_tea', 'oil_spices'],
  ['lDhCitgNm2xiDGdtAArx', 'black_tea', 'oil_spices'], ['uvgSgDa9t7Alzeg4g12b', 'black_tea', 'oil_spices'], ['x3kZcbZPMHBzEytpNKAx', 'black_tea', 'oil_spices'],
  ['xAhxIHrSloyjzTRznkUQ', 'black_tea', 'oil_spices'],
  ['Aaa0tNIkXGZQGNBZlAHU', 'green_tea', 'oil_spices'], ['J3XwiYeWdNu6XQBnteev', 'green_tea', 'oil_spices'], ['NWW5X0qgmKBdZzvN67DW', 'green_tea', 'oil_spices'],
  ['RU88d9COnaTdOg0LghDO', 'green_tea', 'oil_spices'], ['RVIqUV25sBek4VJghy9w', 'green_tea', 'oil_spices'], ['W4D0ABWxz4AMLd3DRV3Z', 'green_tea', 'oil_spices'],
  ['WcEQtd9MFsYZUsECIEv1', 'green_tea', 'oil_spices'], ['ef84OJopYhZ0BN4lyaeO', 'green_tea', 'oil_spices'], ['hVk7vsk29KtGy20Qy2ur', 'green_tea', 'oil_spices'],
  ['7XAs55YfEjC53ywHMftu', 'cottonseed_oil', 'oil_spices'], ['VNrzESb6p9ebN18CvIzW', 'cottonseed_oil', 'oil_spices'], ['VcwmWmIc1yJ9uhjINGzt', 'cottonseed_oil', 'oil_spices'],
  ['jn5Iy2mNVH0MiYrdfG4O', 'cottonseed_oil', 'oil_spices'], ['kL3GkpFSNuxz0xyt0LUS', 'cottonseed_oil', 'oil_spices'],
  ['COD5CqyX7xFDuGvkP7p8', 'sunflower_oil', 'oil_spices'], ['FSwfGoOMgyzpj7K1g4Rm', 'sunflower_oil', 'oil_spices'], ['MNDvSZZ5W5hQOfi5bmb5', 'sunflower_oil', 'oil_spices'],
  ['QNMQPNNz4BE5iVfkswxc', 'sunflower_oil', 'oil_spices'], ['YeyWfWK8V2n0xSyyn6KA', 'sunflower_oil', 'oil_spices'], ['cu60GaPVTZ8Hdm4GfcVF', 'sunflower_oil', 'oil_spices'],
  ['ds4CSLdCtY2lpcYCMTlP', 'sunflower_oil', 'oil_spices'], ['ooPEh44MhUyRvlkKriou', 'sunflower_oil', 'oil_spices'], ['xFQ55sFkZE6M3wldoMia', 'sunflower_oil', 'oil_spices'],
  ['21xt8VUf7yFrFVXOJLuB', 'preserves_pickles', 'oil_spices', 'Қуриқ қаймоқ'], ['AbkGbJYkRTaUo07kfSs3', 'preserves_pickles', 'oil_spices'],
  ['vI0SPw5qTyq8QWhFmpTz', 'preserves_pickles', 'oil_spices'], ['XXjZqv4haFVzaUjzKHhK', 'baking_soda', 'oil_spices'],
];
const products = (extra = {}) => P.map(([id, g, c, name]) => ({ id, data: { smGroupId: g, smCategoryId: c, smSample: true, name: name || `${g} намуна`, ...extra } }));
const opts = (o = {}) => ({ products: products(), holidayGroupIds: HOLIDAY, ...o });
const groupsOf = (cats) => cats.flatMap((c) => c.groups);
const findG = (cats, id) => groupsOf(cats).find((g) => g.id === id);
const catOf = (cats, id) => cats.find((c) => c.groups.some((g) => g.id === id)).id;

check('F1 маълумот файли: 24 категория (эга тартиби ва номлари), 90 мавжуд + 153 янги (24 «Бошқалар»), 3 тил, янги лотин, бирлик/қадам, синоним чегаралари', () => {
  assert.deepStrictEqual(DEFS.categories.map((c) => [c.id, c.names.uz_Cyrl]), OWNER_CATS);
  const all = DEFS.categories.flatMap((c) => c.groups);
  assert.strictEqual(all.length, 243);
  assert.strictEqual(all.filter((g) => g.new === true).length, 153);
  assert.strictEqual(all.filter(isOther).length, 24);
  assert.strictEqual(all.filter((g) => g.new !== true).length, 90);
  assert.deepStrictEqual(all.filter((g) => g.new !== true).map((g) => g.id).sort(), [...DEFS.expectedExistingGroupIds].sort());
  assert.strictEqual(new Set(all.map((g) => g.id)).size, 243);
  for (const [id, cat] of Object.entries(OWNER_ADDED)) {
    const c = DEFS.categories.find((x) => x.groups.some((g) => g.id === id));
    assert.ok(c && c.id === cat, `${id} -> ${cat}`);
    assert.strictEqual(c.groups.find((g) => g.id === id).new, true, id);
  }
  assert.strictEqual(Object.keys(OWNER_ADDED).length, 45);
  const latn = [];
  for (const c of DEFS.categories) {
    for (const l of sm.LANGS) assert.ok(c.names[l] && c.names[l].length <= sm.LIMITS.name, `${c.id}.${l}`);
    latn.push(c.names.uz_Latn);
    if (NEW_CATS.includes(c.id)) assert.ok(/^[a-z0-9_]{1,40}$/.test(c.icon), `${c.id} icon`);
    assert.ok(c.groups.length >= 2, `${c.id} бўш эмас`);
  }
  for (const g of all.filter((x) => x.new)) {
    for (const l of sm.LANGS) assert.ok(g.names[l] && g.names[l].trim() && g.names[l].length <= sm.LIMITS.name, `${g.id}.${l}`);
    latn.push(g.names.uz_Latn);
    assert.ok(sm.UNITS.includes(g.unit), `${g.id} unit`);
    // «Бошқалар» — синонимсиз (қидирувда бошқа гуруҳларнинг сўзларини «ютиб» олмасин).
    if (isOther(g)) assert.deepStrictEqual(g.synonyms, [], `${g.id} synonyms`);
    else assert.ok(g.synonyms.length >= 2 && g.synonyms.length <= sm.LIMITS.synonyms, `${g.id} synonyms ${g.synonyms.length}`);
    for (const s of g.synonyms) assert.ok(s.length <= sm.LIMITS.synonym, `${g.id} synonym ${s}`);
    const req = (g.attrs || []).filter((a) => String(a).endsWith('*'));
    assert.ok(req.length <= 1, `${g.id}: мажбурий attr ≤ 1`);
  }
  for (const g of all.filter((x) => !x.new && x.names)) latn.push(g.names.uz_Latn);
  assert.ok(!/o'|g'|sh|ch/i.test(JSON.stringify(latn)), 'uz_Latn номлар янги алифбода (ö ğ ş ç)');
  assert.strictEqual(Object.keys(DEFS.expectedMoves).length, 28);
});

check('F2 prod v9 устида режа: муаммо 0, 34 кат / 322 гуруҳ, озиқ-овқат 24/243, текширувдан ўтади, ҳажм < 180 KB', () => {
  const p = planFoodRestructure(PROD, DEFS, opts());
  assert.deepStrictEqual(p.problems, []);
  assert.strictEqual(p.stats.categoriesAfter, 34);
  assert.strictEqual(p.stats.groupsAfter, 322);
  assert.strictEqual(p.stats.foodCategoriesAfter, 24);
  assert.strictEqual(p.stats.foodGroupsAfter, 243);
  assert.ok(sm.validateSupermarketTaxonomy({ categories: p.categories }).ok);
  assert.ok(p.bytesAfter < sm.LIMITS.maxBytes && p.bytesAfter < 180 * 1024, `${p.bytesAfter}`);
  assert.deepStrictEqual(p.addedCategoryIds, NEW_CATS);
  assert.strictEqual(p.addedGroupIds.length, 153);
  assert.strictEqual(p.unchangedGroupIds.length, 62);
  assert.deepStrictEqual(p.warnings, []);
});

check('F3 89/89 эски озиқ-овқат id + baby_food ва бутун таксономиядаги 169 id сақланади; бошқа категориялар АЙНАН ўша (baby_care — baby_foodсиз)', () => {
  const p = planFoodRestructure(PROD, DEFS, opts());
  const ids = new Set(groupsOf(p.categories).map((g) => g.id));
  for (const id of DEFS.expectedExistingGroupIds) assert.ok(ids.has(id), id);
  for (const g of groupsOf(PROD.categories)) assert.ok(ids.has(g.id), g.id);
  for (const c of PROD.categories.filter((x) => !FOOD_OLD.includes(x.id))) {
    const want = c.id === 'baby_care' ? { ...c, groups: c.groups.filter((g) => g.id !== 'baby_food') } : c;
    assert.deepStrictEqual(p.categories.find((x) => x.id === c.id), want, c.id);
  }
  for (const id of FOOD_OLD) {
    const was = PROD.categories.find((c) => c.id === id);
    const now = p.categories.find((c) => c.id === id);
    assert.strictEqual(now.icon, was.icon, `${id} icon`);
    assert.strictEqual(now.imageUrl, was.imageUrl, `${id} imageUrl`);
  }
});

check('F4 28 гуруҳ кўчади (id ўша); мавжуд гуруҳларда attrs/pairs/varieties/unit/step/расм ўзгармайди', () => {
  const p = planFoodRestructure(PROD, DEFS, opts());
  const moved = Object.fromEntries(p.movedGroups.map((m) => [m.id, [m.from, m.to]]));
  assert.deepStrictEqual(moved, DEFS.expectedMoves);
  for (const g of groupsOf(PROD.categories)) {
    const n = findG(p.categories, g.id);
    for (const k of ['attrs', 'pairs', 'varieties', 'unit', 'step', 'weighed', 'imageUrl']) assert.deepStrictEqual(n[k], g[k], `${g.id}.${k}`);
  }
  // Эганинг тўлиқ номи (95 белги) сервер чегарасидан (LIMITS.name = 60) узун — қисқа шакл (эга 2026-12-07 тасдиқлади, «а»).
  assert.deepStrictEqual(findG(p.categories, 'preserves_pickles').names, {
    uz_Cyrl: 'Тузланган помидор, бодринг, аччиқ қалампир ва маринадлар', uz_Latn: 'Tuzlangan pomidor, bodring, aççiq qalampir va marinadlar', ru: 'Солёные помидоры, огурцы, острый перец и маринады',
  });
  assert.ok('Тузланган помидор ва бодринг, тузланган ва консерваланган аччиқ қалампир ҳамда бошқа маринадлар'.length > sm.LIMITS.name);
  assert.deepStrictEqual(findG(p.categories, 'rice').varieties, findG(PROD.categories, 'rice').varieties);
  assert.strictEqual(catOf(p.categories, 'rice'), 'grain_flour');
  assert.strictEqual(catOf(p.categories, 'chicken'), 'meat_fish');
  assert.strictEqual(catOf(p.categories, 'chicken_eggs'), 'eggs');
});

check('F20 якуний рўйхат: ҳар 24 категория охирида «Бошқалар» (<id>_other, 3 тил, синонимсиз, attrs йўқ, бирлик — категориядаги энг кўпи); «Тухум» = 2 + «Бошқалар»; парранда meat_fish да', () => {
  const p = planFoodRestructure(PROD, DEFS, opts());
  const food = p.categories.filter((c) => OWNER_CATS.some((x) => x[0] === c.id));
  assert.strictEqual(food.length, 24);
  for (const c of food) {
    const last = c.groups[c.groups.length - 1];
    assert.strictEqual(last.id, `${c.id}_other`, c.id);
    assert.deepStrictEqual(last.names, OTHER_NAMES, c.id);
    assert.deepStrictEqual([last.unit, last.step, last.weighed], OTHER_UNIT[c.id], c.id);
    assert.deepStrictEqual(last.synonyms, [], c.id);
    assert.ok(!('attrs' in last), c.id);
    assert.strictEqual(c.groups.filter(isOther).length, 1, c.id);
  }
  const eggs = p.categories.find((c) => c.id === 'eggs');
  assert.deepStrictEqual(eggs.names, { uz_Cyrl: 'Тухум', uz_Latn: 'Tuxum', ru: 'Яйца' });
  assert.ok(!p.renamedCategories.some((r) => r.id === 'eggs'), 'eggs номи prod билан бир хил');
  assert.deepStrictEqual(eggs.groups.map((g) => g.id), ['chicken_eggs', 'quail_eggs', 'eggs_other']);
  const meat = p.categories.find((c) => c.id === 'meat_fish');
  assert.deepStrictEqual(meat.groups.map((g) => g.id), ['beef', 'mutton', 'horse_meat', 'mince', 'liver', 'offal', 'animal_fat', 'chicken', 'chicken_offal', 'turkey', 'other_poultry', 'meat_fish_other']);
  assert.ok(!p.movedGroups.some((m) => m.id === 'chicken'), 'chicken жойида қолади');
  const counts = Object.fromEntries(food.map((c) => [c.id, c.groups.length]));
  assert.deepStrictEqual(counts, {
    vegetables: 20, greens_herbs: 12, fruits_melons: 21, berries_melons: 7, dried_nuts: 16, grain_flour: 11, legumes: 6, flour_pasta: 10,
    sugar_salt: 7, oil_spices: 6, meat_fish: 12, eggs: 3, deli_meat: 5, fish_seafood: 6, dairy: 16, bakery: 7, holiday_sweets: 13, canned: 10,
    spices_sauces: 18, tea_coffee: 7, drinks: 10, frozen: 8, snacks: 6, kids_food: 6,
  });
});

check('F5 йўналиш: food = 24 категория (эга тартибида), бошқа йўналишлар ўзгармайди (hygiene_kids да baby_care қолади)', () => {
  const p = planFoodRestructure(PROD, DEFS, opts());
  assert.strictEqual(p.departmentsChanged, true);
  const food = p.departments.find((d) => d.id === 'food');
  assert.deepStrictEqual(food.categoryIds, OWNER_CATS.map((x) => x[0]));
  assert.strictEqual(food.imageUrl, PROD.departments.find((d) => d.id === 'food').imageUrl);
  for (const d of PROD.departments.filter((x) => x.id !== 'food')) assert.deepStrictEqual(p.departments.find((x) => x.id === d.id), d);
  assert.ok(p.departments.find((d) => d.id === 'hygiene_kids').categoryIds.includes('baby_care'));
  assert.ok(sm.validateSupermarketDepartments(p.departments, p.categories).ok);
});

check('F6 маҳсулотлар (сукут — қайта жойлаш): 27 намуна smCategoryId + «горох» → dried_peas/legumes; «Қуриқ қаймоқ» → milk_powder/dairy', () => {
  const p = planFoodRestructure(PROD, DEFS, opts());
  assert.strictEqual(p.orphanCount, 0);
  assert.strictEqual(p.productMoves.length, 29);
  const m = Object.fromEntries(p.productMoves.map((x) => [x.id, x]));
  assert.deepStrictEqual(m['21xt8VUf7yFrFVXOJLuB'].after, { smGroupId: 'milk_powder', smCategoryId: 'dairy' });
  assert.deepStrictEqual(m.y5Csc75UxCAnn9zDRhAz.after, { smGroupId: 'dried_peas', smCategoryId: 'legumes' });
  assert.strictEqual(p.productMoves.filter((x) => x.refiled).length, 2);
  const byCat = {};
  for (const x of p.productMoves.filter((y) => !y.refiled)) byCat[x.after.smCategoryId] = (byCat[x.after.smCategoryId] || 0) + 1;
  assert.deepStrictEqual(byCat, { tea_coffee: 16, flour_pasta: 9, canned: 2 });
  for (const id of ['6Cu2SSakjyrKGDGXCSg5', '7XAs55YfEjC53ywHMftu', 'COD5CqyX7xFDuGvkP7p8']) assert.ok(!m[id], `${id} ўзгармайди`);
  assert.deepStrictEqual(p.misfiled.map((x) => x.action.split(' ')[0]), ['REFILE', 'REFILE']);
});

check('F7 --keep-misfiled: 29 та ўзгариш, қайта жойлаш 0 («Қуриқ қаймоқ» preserves_pickles/canned, горох chickpea/legumes)', () => {
  const p = planFoodRestructure(PROD, DEFS, opts({ refileMisfiled: false }));
  assert.deepStrictEqual(p.problems, []);
  assert.strictEqual(p.productMoves.length, 29);
  assert.strictEqual(p.productMoves.filter((x) => x.refiled).length, 0);
  const q = p.productMoves.find((x) => x.id === '21xt8VUf7yFrFVXOJLuB');
  assert.deepStrictEqual(q.after, { smGroupId: 'preserves_pickles', smCategoryId: 'canned' });
  assert.deepStrictEqual(p.productMoves.find((x) => x.id === 'y5Csc75UxCAnn9zDRhAz').after, { smGroupId: 'chickpea', smCategoryId: 'legumes' });
  assert.ok(p.misfiled.every((x) => x.action.startsWith('KEPT')));
});

check('F18 baby_food: id билан kids_food га (attrs ўша), baby_care 7 гуруҳ ва mixed қолади; foreignMovesсиз — GROUP_ID_COLLISION', () => {
  const p = planFoodRestructure(PROD, DEFS, opts());
  assert.strictEqual(catOf(p.categories, 'baby_food'), 'kids_food');
  assert.deepStrictEqual(findG(p.categories, 'baby_food').attrs, findG(PROD.categories, 'baby_food').attrs);
  const bc = p.categories.find((c) => c.id === 'baby_care');
  assert.strictEqual(bc.groups.length, 7);
  assert.strictEqual(bc.mixed, true);
  const noForeign = { ...DEFS };
  delete noForeign.foreignMoves;
  assert.ok(planFoodRestructure(PROD, noForeign, opts()).problems.includes('GROUP_ID_COLLISION baby_food (baby_care)'));
});

check('F19 дубликат йўқ: ҳар гуруҳ битта категорияда, бир хил ном (uz_Cyrl/ru) иккита гуруҳда йўқ («Бошқалар» — фақат категория ичида битта)', () => {
  const p = planFoodRestructure(PROD, DEFS, opts());
  const seen = new Map();
  for (const g of groupsOf(p.categories).filter((x) => !isOther(x))) {
    for (const l of ['uz_Cyrl', 'ru']) {
      const k = `${l}:${g.names[l].toLowerCase()}`;
      assert.ok(!seen.has(k), `${g.id} = ${seen.get(k)} (${k})`);
      seen.set(k, g.id);
    }
  }
});

check('F8 searchTokens (бор бўлса) янги гуруҳ/категория номи билан қайта ҳисобланади; йўқ бўлса — қўшилмайди', () => {
  const p = planFoodRestructure(PROD, DEFS, opts({ products: [{ id: 'a', data: { smGroupId: 'green_tea', smCategoryId: 'oil_spices', name: 'Кўк чой', searchTokens: ['old'] } }, { id: 'b', data: { smGroupId: 'pasta', smCategoryId: 'grain_flour', name: 'X' } }] }));
  const a = p.productMoves.find((x) => x.id === 'a');
  assert.deepStrictEqual(a.before.searchTokens, ['old']);
  const cat = p.categories.find((c) => c.id === 'tea_coffee');
  assert.deepStrictEqual(a.after.searchTokens, sm.offerSearchTokens({ name: 'Кўк чой', group: findG(p.categories, 'green_tea'), category: cat }));
  assert.ok(!('searchTokens' in p.productMoves.find((x) => x.id === 'b').after));
});

check('F9 синонимлар: «мой» барча ёғ гуруҳларида; «горох» chickpea дан dried_peas га; «қуриқ қаймоқ» milk_powder да', () => {
  const p = planFoodRestructure(PROD, DEFS, opts());
  for (const g of p.categories.find((c) => c.id === 'oil_spices').groups.filter((x) => !isOther(x))) assert.ok(g.synonyms.includes('мой'), g.id);
  assert.ok(!findG(p.categories, 'chickpea').synonyms.includes('горох'));
  assert.ok(findG(p.categories, 'dried_peas').synonyms.includes('горох'));
  assert.ok(!findG(p.categories, 'preserves_pickles').synonyms.some((s) => /қуриқ|quriq|қуритилган/i.test(s)));
  assert.ok(findG(p.categories, 'milk_powder').synonyms.includes('қуриқ қаймоқ'));
  for (const g of groupsOf(p.categories)) assert.ok(g.synonyms.length <= sm.LIMITS.synonyms, g.id);
});

check('F10 attrs: янги гуруҳларда мажбурий ≤ 1; horse_meat/turkey — beef/chicken шаблони, ҳаммаси ихтиёрий; ATTR_REQUIRED фақат ўша калит', () => {
  const p = planFoodRestructure(PROD, DEFS, opts());
  for (const id of p.addedGroupIds) assert.ok((findG(p.categories, id).attrs || []).filter((a) => a.required).length <= 1, id);
  const horse = findG(p.categories, 'horse_meat');
  assert.deepStrictEqual(horse.attrs.map((a) => a.key), findG(PROD.categories, 'beef').attrs.map((a) => a.key));
  assert.ok(horse.attrs.every((a) => a.required === undefined));
  assert.ok(findG(p.categories, 'turkey').attrs.every((a) => a.required === undefined));
  const coffee = findG(p.categories, 'coffee');
  assert.deepStrictEqual(sm.checkOfferAttrs(coffee.attrs, {}).errors, ['ATTR_REQUIRED brand']);
  assert.ok(sm.checkOfferAttrs(coffee.attrs, { brand: 'Jacobs' }).ok);
  assert.ok(sm.checkOfferAttrs(findG(p.categories, 'lentils').attrs, {}).ok, 'attrs йўқ гуруҳ');
});

check('F11 инвариантлар: ҳафталик сават 11, байрам seed 30 id, holiday_sweets, rice (grain_flour) — ҳаммаси бор', () => {
  const p = planFoodRestructure(PROD, DEFS, opts({ farmerGroupIds: ['rice'], basketGroupIds: ['cake', 'beef'] }));
  assert.deepStrictEqual(p.problems, []);
  assert.strictEqual(HOLIDAY.length, 30);
  assert.ok(p.invariants.some((s) => s.startsWith('WEEKLY_TEMPLATE: 11')));
  assert.ok(p.invariants.some((s) => s.startsWith('HOLIDAY_SEED: 30')));
  assert.ok(p.invariants.some((s) => s.startsWith('HOLIDAY_BASKETS_LIVE: 2')));
  assert.strictEqual(catOf(p.categories, 'honey'), 'sugar_salt');
});

check('F12 манфий: ортиқча жонли гуруҳ, етим маҳсулот, байрам/деҳқон гуруҳи, йўналиш йўқ/иккинчи йўналишда — муаммо', () => {
  const extra = clone(PROD);
  extra.categories.find((c) => c.id === 'oil_spices').groups.push({ id: 'ghee', order: 999, names: { uz_Cyrl: 'Гҳи', uz_Latn: 'Ghi', ru: 'Гхи' }, unit: 'piece', step: 1, weighed: false, synonyms: [] });
  assert.ok(planFoodRestructure(extra, DEFS, opts()).problems.some((x) => x.startsWith('GROUP_NOT_IN_DEFS ghee')));
  const orphan = planFoodRestructure(PROD, DEFS, opts({ products: [{ id: 'z', data: { smGroupId: 'nope', smCategoryId: 'oil_spices' } }] }));
  assert.ok(orphan.problems.includes('PRODUCT_ORPHAN z (nope)'));
  assert.ok(planFoodRestructure(PROD, DEFS, opts({ holidayGroupIds: ['xyz_missing'] })).problems.some((x) => x.startsWith('HOLIDAY_SEED_GROUP_MISSING')));
  assert.ok(planFoodRestructure(PROD, DEFS, opts({ farmerGroupIds: ['pasta'] })).problems.includes('FARMER_GROUP_MOVED pasta'));
  const noDep = clone(PROD); noDep.departments = noDep.departments.filter((d) => d.id !== 'food');
  assert.ok(planFoodRestructure(noDep, DEFS, opts()).problems.includes('DEPARTMENT_MISSING food'));
  const dup = clone(PROD); dup.departments.find((d) => d.id === 'perfume').categoryIds = ['tea_coffee'];
  // tea_coffee ҳали жонлида йўқ → perfume'да бўлиши мумкин эмас; аммо такрор ишга тушиш ҳолатини текшириш учун:
  const dupP = planFoodRestructure({ ...dup, categories: planFoodRestructure(PROD, DEFS, opts()).categories }, DEFS, opts());
  assert.ok(dupP.problems.some((x) => x.includes('CATEGORY_IN_TWO_DEPARTMENTS')), dupP.problems.join(';'));
  const coll = clone(PROD); coll.categories.find((c) => c.id === 'cookware').groups[0].id = 'coffee';
  assert.ok(planFoodRestructure(coll, DEFS, opts()).problems.some((x) => x.startsWith('GROUP_ID_COLLISION coffee')));
});

check('F13 комиссия: категория ставкаси бор бўлса кўчган гуруҳ ставкаси ўзгаради → RATE_CHANGE (рухсат билан — ўтади); номаълум калит — рад', () => {
  const rates = { defaultBps: 500, departments: { food: 400 }, categories: { oil_spices: 300 }, groups: { black_tea: 200 }, partners: {} };
  const p = planFoodRestructure(PROD, DEFS, opts({ rates }));
  const ch = p.rateChanges.map((x) => x.id).sort();
  // oil_spices'дан кўчганлар (black_tea — ўз ставкаси бор, ўзгармайди) + baby_food (йўналиш hygiene_kids → food: 500 → 400)
  assert.deepStrictEqual(ch, ['baby_food', 'baking_soda', 'butter', 'cumin', 'green_tea', 'honey', 'jam', 'black_pepper', 'preserves_pickles', 'salt', 'sugar', 'tomato_paste'].sort());
  assert.ok(p.problems.some((x) => x.startsWith('RATE_CHANGE')));
  assert.deepStrictEqual(planFoodRestructure(PROD, DEFS, opts({ rates, allowRateChange: true })).problems, []);
  const same = planFoodRestructure(PROD, DEFS, opts({ rates: { defaultBps: 500, departments: { food: 400 }, categories: {}, groups: { black_tea: 200 }, partners: {} } }));
  assert.deepStrictEqual(same.rateChanges.map((x) => x.id), ['baby_food'], 'фақат йўналиш алмашган гуруҳ');
  const flat = planFoodRestructure(PROD, DEFS, opts({ rates: { defaultBps: 500, departments: {}, categories: {}, groups: { black_tea: 200 }, partners: {} } }));
  assert.deepStrictEqual(flat.rateChanges, []);
  const bad = planFoodRestructure(PROD, DEFS, opts({ rates: { defaultBps: null, departments: {}, categories: { gone_cat: 100 }, groups: {}, partners: {} } }));
  assert.ok(bad.problems.includes('RATE_KEY_UNKNOWN categories.gone_cat'));
});

check('F14 идемпотент: v10 натижаси устида қайта режа — ўзгариш йўқ, кўчиш 0, маҳсулот 0', () => {
  const p = planFoodRestructure(PROD, DEFS, opts());
  const after = new Map(p.productMoves.map((m) => [m.id, m.after]));
  const prods = products().map((x) => ({ id: x.id, data: { ...x.data, ...(after.get(x.id) || {}) } }));
  const v10 = { ...PROD, version: 10, categories: p.categories, departments: p.departments };
  const p2 = planFoodRestructure(v10, DEFS, { ...opts(), products: prods });
  assert.deepStrictEqual(p2.problems, []);
  assert.strictEqual(p2.changed, false);
  assert.strictEqual(p2.movedGroups.length, 0);
  assert.strictEqual(p2.productMoves.length, 0);
  assert.strictEqual(p2.departmentsChanged, false);
  assert.deepStrictEqual(p2.categories, p.categories);
  assert.ok(p2.misfiled.every((x) => x.action === 'ALREADY_REFILED'));
});

check('F15 чегара: ҳажм > 200 KB — TAXONOMY_TOO_LARGE; > 180 KB — огоҳлантириш', () => {
  const huge = clone(DEFS);
  for (const c of huge.categories) for (const g of c.groups.filter((x) => x.new)) g.synonyms = Array.from({ length: 20 }, (_, k) => `${'ж'.repeat(36)}${k}`.slice(0, 40));
  const ph = planFoodRestructure(PROD, huge, opts());
  assert.ok(ph.bytesAfter > sm.LIMITS.maxBytes, `${ph.bytesAfter}`);
  assert.ok(ph.problems.some((x) => x.startsWith('TAXONOMY_TOO_LARGE')));
  const mid = clone(DEFS);
  let n = 0;
  for (const c of mid.categories) for (const g of c.groups.filter((x) => x.new)) { if (n++ < 35) g.synonyms = Array.from({ length: 20 }, (_, k) => `${'ж'.repeat(30)}${k}`); }
  const pm = planFoodRestructure(PROD, mid, opts());
  assert.ok(pm.bytesAfter > 180 * 1024 && pm.bytesAfter <= sm.LIMITS.maxBytes, `${pm.bytesAfter}`);
  assert.deepStrictEqual(pm.problems, []);
  assert.ok(pm.warnings.some((x) => x.startsWith('SIZE_HEADROOM_LOW')));
});

check('F16 rollback режаси: восита ёзган ҳолатдагилар қайтади, кейин ўзгарганлари тегилмайди, янги гуруҳдаги бегона маҳсулот — тўхтайди', () => {
  const p = planFoodRestructure(PROD, DEFS, opts());
  const backup = { kind: tool.KIND, taxonomy: { version: 9, categories: PROD.categories, departments: PROD.departments }, products: p.productMoves };
  const v10 = { version: 10, categories: p.categories, departments: p.departments };
  const cur = p.productMoves.map((m) => ({ id: m.id, data: { ...m.after } }));
  assert.strictEqual(cur[0].data.smGroupId, 'black_tea');
  cur[0].data.smGroupId = 'green_tea'; // apply'дан кейин админ ўзгартирган — тегилмайди
  const r = planFoodRollback(v10, backup, cur, cur.filter((x) => ['milk_powder', 'dried_peas'].includes(x.data.smGroupId)));
  assert.deepStrictEqual(r.problems, []);
  assert.strictEqual(r.restores.length, 28);
  assert.strictEqual(r.skipped.length, 1);
  assert.strictEqual(r.departmentsChanged, true);
  assert.deepStrictEqual(r.categories, PROD.categories);
  const r2 = planFoodRollback(v10, backup, cur, [{ id: 'partner_x', data: { smGroupId: 'coffee' } }]);
  assert.ok(r2.problems.some((x) => x.startsWith('ROLLBACK_WOULD_ORPHAN partner_x')));
  assert.ok(planFoodRollback(v10, { kind: 'other' }, [], []).problems.includes('BACKUP_INVALID'));
});

check('F17 mergeSynonyms: ҳарф катталиги фарқсиз олиб ташлаш, такрорсиз, ≤20, ≤40 белги', () => {
  assert.deepStrictEqual(mergeSynonyms(['Горох', 'нут', 'нут'], ['мой', 'МОЙ'], ['горох']), ['нут', 'мой']);
  assert.strictEqual(mergeSynonyms(Array.from({ length: 30 }, (_, i) => `s${i}`)).length, 20);
  assert.deepStrictEqual(mergeSynonyms(['x'.repeat(41), ' a ']), ['a']);
});

const pass = results.filter(Boolean).length;
console.log(`\n${pass}/${results.length} passed`);
if (pass !== results.length) process.exit(1);
