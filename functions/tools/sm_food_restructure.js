/**
 * «AVA Супермаркет» — «Озиқ-овқат» йўналиши: 9 категория / 89 гуруҳ → 24 категория / 243 гуруҳ (эга 2026-12-07:
 * таклиф «маъқул» + эганинг 24 категорияли якуний рўйхати, ҳар категория охирида «Бошқалар» = <categoryId>_other;
 * docs/sm_food_taxonomy_v10_final_2026-12-07_uz.md; маълумот: tools/data/supermarket_food_v2.json). Мавжуд 89 гуруҳ id
 * ва 9 категория id сақланади (ҳеч нарса ўчирилмайди); 28 гуруҳ бошқа категорияга кўчади, шу жумладан baby_food
 * (baby_care → kids_food, foreignMoves).
 * Намуна «Қуриқ қаймоқ» → milk_powder, «горох» → dried_peas (эга 2026-12-07 «ҳа», 5-савол) — СУКУТ бўйича;
 * `--keep-misfiled` — уларни ўз гуруҳида қолдиради.
 *
 * Хавфсизлик (27, 28, 41-банд; sm_household_restructure.js намунаси):
 *   - DRY RUN — сукут (ҳеч нарса ёзмайди: фарқ, ҳажм, кўчишлар, таъсирланган маҳсулотлар, инвариантлар).
 *   - `--apply` фақат `--project <id> --expected-version <N>` билан; версия қулфи (ҳужжат vN бўлмаса — тўхтайди).
 *   - Ёзишдан олдин нусха: tools/backup/sm_food_restructure_v<N>_<вақт>.json (таксономия + йўналишлар + маҳсулотлар).
 *   - БИТТА транзакцияда: taxonomy/supermarket v(N+1) (+ departments.food, departmentsVersion+1),
 *     taxonomy_history/supermarket_v(N+1), admin_audit (supermarket_taxonomy_set + sm_food_restructure
 *     + supermarket_departments_set), platform_products smGroupId/smCategoryId/searchTokens (+ smMigratedFrom).
 *     Транзакция ичида режа қайта ҳисобланади; олдинги режадан фарқ қилса — тўхтайди (нусха = ёзилган нарса).
 *   - Rollback: `--rollback <нусха.json> --expected-version <N+1> --project <id> [--apply]` — таксономия ва йўналишлар
 *     нусхадагига қайтади (янги версия сифатида, тарих сақланади), маҳсулот майдонлари нусхадагига (фақат восита
 *     ёзган ҳолатда турганлари). Янги гуруҳларда бошқа маҳсулот пайдо бўлган бўлса — rollback тўхтайди (етим бўлмасин).
 *
 *   node functions/tools/sm_food_restructure.js --offline                                  # тармоқсиз: prod v9 fixture устида режа
 *   node functions/tools/sm_food_restructure.js --project <id> [--out <файл>]               # DRY RUN (prod'дан ўқийди)
 *   node functions/tools/sm_food_restructure.js --project <id> --expected-version 9 --apply
 *   node functions/tools/sm_food_restructure.js --project <id> --rollback <нусха.json> --expected-version 10 [--apply]
 */
'use strict';

const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const sm = require('../supermarket');
const smPartners = require('../sm_partners');

const DEFS_FILE = path.join(__dirname, 'data', 'supermarket_food_v2.json');
const BACKUP_DIR = path.join(__dirname, 'backup');
const FIXTURE = path.join(__dirname, '..', 'test', 'fixtures', 'sm_taxonomy_prod_v9_2026-12-07.json');
const ACTOR = 'tool:sm_food_restructure';
const KIND = 'sm_food_restructure';
const HEADROOM_BYTES = 180 * 1024; // огоҳлантириш чегараси (сервер чегараси sm.LIMITS.maxBytes = 200 KB)
const DOC_KEYS = ['categories', 'version', 'updatedAt', 'updatedBy', ...sm.DEPARTMENT_FIELDS];
const PRODUCTS = 'platform_products';
const HOLIDAY_BASKETS = 'holiday_baskets';
const FARMER_DOC = 'settings/sm_farmer_direct';

const clone = (o) => (o === undefined ? undefined : JSON.parse(JSON.stringify(o)));
const stable = (v) => {
  if (Array.isArray(v)) return `[${v.map(stable).join(',')}]`;
  if (v && typeof v === 'object') return `{${Object.keys(v).sort().map((k) => `${JSON.stringify(k)}:${stable(v[k])}`).join(',')}}`;
  return JSON.stringify(v === undefined ? null : v);
};
const bytesOf = (categories) => Buffer.byteLength(JSON.stringify({ categories }), 'utf8');
const groupIdsOf = (cats) => (cats || []).flatMap((c) => (c.groups || []).map((g) => g.id));

/** Синонимлар: олиб ташлаш (катта-кичик ҳарф фарқсиз), қўшиш, такрорсиз, чегаралар. */
function mergeSynonyms(base, add = [], remove = []) {
  const rm = new Set((remove || []).map((s) => String(s).trim().toLowerCase()));
  const out = [];
  for (const s of [...(base || []), ...(add || [])]) {
    const t = String(s == null ? '' : s).trim();
    if (!t || t.length > sm.LIMITS.synonym || rm.has(t.toLowerCase())) continue;
    if (!out.some((x) => x.toLowerCase() === t.toLowerCase())) out.push(t);
  }
  return out.slice(0, sm.LIMITS.synonyms);
}

/** Янги гуруҳ attrs: шаблон калитлари ('*' = мажбурий) ёки attrsFrom (жонли гуруҳдан нусха, attrsOptional → ҳаммаси ихтиёрий). */
function expandAttrs(dg, defs, oldGroup, problems) {
  if (dg.attrsFrom) {
    const src = oldGroup.get(dg.attrsFrom);
    if (!src || !Array.isArray(src.g.attrs) || !src.g.attrs.length) { problems.push(`ATTRS_FROM_MISSING ${dg.id} <- ${dg.attrsFrom}`); return undefined; }
    return clone(src.g.attrs).map((a) => {
      if (dg.attrsOptional === true) delete a.required;
      return a;
    });
  }
  if (!Array.isArray(dg.attrs) || !dg.attrs.length) return undefined;
  const tpl = defs.attrTemplates || {};
  const out = [];
  for (const spec of dg.attrs) {
    const required = String(spec).endsWith('*');
    const key = String(spec).replace(/\*$/, '');
    if (!tpl[key]) { problems.push(`ATTR_TEMPLATE_MISSING ${dg.id}.${key}`); continue; }
    out.push({ key, ...clone(tpl[key]), ...(required ? { required: true } : {}) });
  }
  return out;
}

/**
 * Соф режа. cur: {categories, departments?, version?}; defs: маълумот файли.
 * opts: { products: [{id, data}], rates (commissionRatesOf), farmerGroupIds|null, holidayGroupIds[], basketGroupIds[],
 *         refileMisfiled (сукут true), allowRateChange }.
 */
function planFoodRestructure(cur, defs, opts = {}) {
  const {
    products = [], rates = null, farmerGroupIds = null, holidayGroupIds = [], basketGroupIds = [],
    refileMisfiled = true, allowRateChange = false,
  } = opts;
  const problems = [];
  const warnings = [];
  const oldCats = Array.isArray(cur && cur.categories) ? clone(cur.categories) : [];
  const oldGroup = new Map();
  for (const c of oldCats) for (const g of c.groups || []) oldGroup.set(g.id, { g, catId: c.id });
  const defCats = Array.isArray(defs.categories) ? defs.categories : [];
  const defCatIds = new Set(defCats.map((c) => c.id));
  const scopeCatIds = new Set([...defCatIds, ...(defs.oldCategoryIds || [])]);
  // Бошқа йўналишдан аниқ кўрсатилган кўчиш (масалан baby_food: baby_care → kids_food), id сақланади.
  const foreign = defs.foreignMoves && typeof defs.foreignMoves === 'object' ? defs.foreignMoves : {};
  const inScope = (id, catId) => scopeCatIds.has(catId) || foreign[id] === catId;

  // 0) Маълумот файли: id'лар ягона.
  const defGroupIds = [];
  for (const c of defCats) for (const g of c.groups || []) defGroupIds.push(g.id);
  const dupG = defGroupIds.filter((id, i) => defGroupIds.indexOf(id) !== i);
  if (dupG.length) problems.push(`DEFS_GROUP_DUPLICATE ${[...new Set(dupG)].join(',')}`);
  if (defCatIds.size !== defCats.length) problems.push('DEFS_CATEGORY_DUPLICATE');
  const defGroupSet = new Set(defGroupIds);

  // 1) Йўналишдаги жонли гуруҳлар маълумот файлида бўлиши шарт (админ қўшган гуруҳ жимгина йўқолмасин).
  for (const c of oldCats) {
    if (scopeCatIds.has(c.id)) {
      for (const g of c.groups || []) if (!defGroupSet.has(g.id)) problems.push(`GROUP_NOT_IN_DEFS ${g.id} (${c.id})`);
    } else {
      for (const g of c.groups || []) if (defGroupSet.has(g.id) && foreign[g.id] !== c.id) problems.push(`GROUP_ID_COLLISION ${g.id} (${c.id})`);
    }
  }
  for (const id of defs.oldCategoryIds || []) {
    const c = oldCats.find((x) => x.id === id);
    if (c && !defCatIds.has(id) && (c.groups || []).length) problems.push(`CATEGORY_DROPPED ${id}`);
  }

  // 2) Янги озиқ-овқат категориялари.
  const renamedCategories = [];
  const renamedGroups = [];
  const synonymChanges = [];
  const foodCats = defCats.map((dc) => {
    const prevCat = oldCats.find((x) => x.id === dc.id);
    const icon = dc.icon || (prevCat && prevCat.icon);
    if (!icon) problems.push(`ICON_MISSING ${dc.id}`);
    if (prevCat && stable(prevCat.names) !== stable(dc.names)) renamedCategories.push({ id: dc.id, from: prevCat.names, to: dc.names });
    const cat = { id: dc.id, order: dc.order, icon, names: clone(dc.names) };
    if (prevCat && prevCat.mixed !== undefined) cat.mixed = prevCat.mixed;
    if (prevCat && prevCat.imageUrl) cat.imageUrl = prevCat.imageUrl;
    cat.groups = (dc.groups || []).map((dg, j) => {
      const prev = oldGroup.get(dg.id);
      let g;
      if (dg.new !== true) {
        if (!prev) { problems.push(`EXISTING_GROUP_MISSING ${dg.id}`); return { id: dg.id, order: (j + 1) * 10 }; }
        g = clone(prev.g);
        if (dg.names && stable(dg.names) !== stable(g.names)) { renamedGroups.push({ id: dg.id, from: g.names, to: dg.names }); g.names = clone(dg.names); }
        const syn = mergeSynonyms(g.synonyms, dg.synonymsAdd, dg.synonymsRemove);
        const added = syn.filter((s) => !(g.synonyms || []).includes(s));
        const removed = (g.synonyms || []).filter((s) => !syn.includes(s));
        if (added.length || removed.length) synonymChanges.push({ id: dg.id, added, removed });
        g.synonyms = syn;
      } else {
        // Янги гуруҳ (такрор ишга туширишда жонлида бор бўлса — админ қўшган жуфт/расм/нав/attrs сақланади).
        g = {
          id: dg.id, order: 0, names: clone(dg.names), unit: dg.unit, step: dg.step != null ? dg.step : 1, weighed: dg.weighed === true,
          synonyms: mergeSynonyms(dg.synonyms, prev ? prev.g.synonyms : []),
        };
        const attrs = prev && Array.isArray(prev.g.attrs) ? clone(prev.g.attrs) : expandAttrs(dg, defs, oldGroup, problems);
        if (attrs && attrs.length) g.attrs = attrs;
        if (prev && Array.isArray(prev.g.pairs) && prev.g.pairs.length) g.pairs = [...prev.g.pairs];
        if (prev && prev.g.imageUrl) g.imageUrl = prev.g.imageUrl;
        if (prev && Array.isArray(prev.g.varieties)) g.varieties = clone(prev.g.varieties);
      }
      g.order = (j + 1) * 10;
      return g;
    });
    return cat;
  });

  // 3) Бошқа йўналишлар ўзгармайди; тартиб — order бўйича (барқарор).
  const kept = oldCats.filter((c) => !scopeCatIds.has(c.id)).map((c) => {
    if (!(c.groups || []).some((g) => foreign[g.id] === c.id)) return c;
    const groups = c.groups.filter((g) => foreign[g.id] !== c.id);
    if (!groups.length) problems.push(`CATEGORY_BECOMES_EMPTY ${c.id}`);
    return { ...c, groups };
  });
  const categories = [...kept, ...foodCats].map((c, i) => ({ c, i })).sort((a, b) => (a.c.order - b.c.order) || (a.i - b.i)).map((x) => x.c);
  const groupCat = new Map();
  const groupObj = new Map();
  const catObj = new Map();
  for (const c of categories) { catObj.set(c.id, c); for (const g of c.groups) { groupCat.set(g.id, c.id); groupObj.set(g.id, g); } }

  // 4) Ҳеч бир эски гуруҳ йўқолмайди; жуфтлар ўзгармайди.
  const lost = [...oldGroup.keys()].filter((id) => !groupCat.has(id));
  if (lost.length) problems.push(`GROUP_LOST ${lost.join(',')}`);
  const missingOld = (defs.expectedExistingGroupIds || []).filter((id) => !groupCat.has(id));
  if (missingOld.length) problems.push(`OLD_ID_MISSING ${missingOld.join(',')}`);
  for (const [id, { g }] of oldGroup) {
    const now = groupObj.get(id);
    if (now && stable(g.pairs || null) !== stable(now.pairs || null)) problems.push(`PAIRS_CHANGED ${id}`);
    if (now && stable(g.attrs || null) !== stable(now.attrs || null)) problems.push(`ATTRS_CHANGED ${id}`);
    if (now && stable(g.varieties || null) !== stable(now.varieties || null)) problems.push(`VARIETIES_CHANGED ${id}`);
    if (now && (g.unit !== now.unit || g.step !== now.step || g.weighed !== now.weighed)) problems.push(`UNIT_CHANGED ${id}`);
  }

  // 5) Кўчишлар / қўшилганлар / ўзгармаганлар.
  const movedGroups = [];
  const unchangedGroupIds = [];
  for (const [id, { catId }] of oldGroup) {
    if (!inScope(id, catId) || !groupCat.has(id)) continue;
    if (groupCat.get(id) !== catId) movedGroups.push({ id, from: catId, to: groupCat.get(id) });
    else unchangedGroupIds.push(id);
  }
  const exp = defs.expectedMoves || {};
  for (const m of movedGroups) {
    const e = exp[m.id];
    if (!Array.isArray(e) || e[0] !== m.from || e[1] !== m.to) problems.push(`UNEXPECTED_MOVE ${m.id} ${m.from}->${m.to}`);
  }
  const addedGroupIds = defGroupIds.filter((id) => !oldGroup.has(id));
  const addedCategoryIds = defCats.map((c) => c.id).filter((id) => !oldCats.some((c) => c.id === id));

  // 6) Йўналиш (departments.food) — категориялар order бўйича.
  const oldDeps = Array.isArray(cur && cur.departments) ? cur.departments : [];
  const departments = clone(oldDeps);
  const foodCategoryIds = [...foodCats].sort((a, b) => a.order - b.order).map((c) => c.id);
  const dep = departments.find((d) => d.id === defs.departmentId);
  let departmentsChanged = false;
  let departmentsBefore = null;
  if (!dep) problems.push(`DEPARTMENT_MISSING ${defs.departmentId}`);
  else {
    departmentsBefore = [...(dep.categoryIds || [])];
    const outside = (dep.categoryIds || []).filter((id) => !defCatIds.has(id));
    if (outside.length) problems.push(`DEPARTMENT_HAS_OTHER_CATEGORIES ${outside.join(',')}`);
    if (stable(dep.categoryIds) !== stable(foodCategoryIds)) { dep.categoryIds = foodCategoryIds; departmentsChanged = true; }
    const dv = sm.validateSupermarketDepartments(departments, categories);
    if (!dv.ok) problems.push(...dv.errors.map((e) => `DEPARTMENTS ${e}`));
  }
  const depOf = (deps, catId) => { const d = (deps || []).find((x) => Array.isArray(x.categoryIds) && x.categoryIds.includes(catId)); return d ? d.id : null; };

  // 7) Таксономия текшируви ва ҳажм.
  const v = sm.validateSupermarketTaxonomy({ categories });
  if (!v.ok) problems.push(...v.errors.map((e) => `TAXONOMY ${e}`));
  const bytesBefore = bytesOf(oldCats);
  const bytesAfter = bytesOf(categories);
  if (bytesAfter > sm.LIMITS.maxBytes) problems.push(`TAXONOMY_TOO_LARGE ${bytesAfter}`);
  else if (bytesAfter > HEADROOM_BYTES) warnings.push(`SIZE_HEADROOM_LOW ${bytesAfter} B (> ${HEADROOM_BYTES})`);

  // 8) Инвариантлар: ҳафталик сават, байрам саватчаси, деҳқон гуруҳи.
  const inv = defs.invariants || {};
  const invariants = [];
  const needGroups = (label, ids) => {
    const miss = (ids || []).filter((id) => !groupCat.has(id));
    if (miss.length) problems.push(`${label}_GROUP_MISSING ${miss.join(',')}`);
    else invariants.push(`${label}: ${(ids || []).length} OK`);
  };
  needGroups('WEEKLY_TEMPLATE', inv.weeklyTemplateGroupIds);
  needGroups('HOLIDAY_SEED', holidayGroupIds);
  needGroups('HOLIDAY_BASKETS_LIVE', basketGroupIds);
  if (inv.holidayCategoryId) {
    if (!catObj.has(inv.holidayCategoryId)) problems.push(`HOLIDAY_CATEGORY_MISSING ${inv.holidayCategoryId}`);
    else invariants.push(`HOLIDAY_CATEGORY ${inv.holidayCategoryId}: OK`);
  }
  const farmerIds = Array.isArray(farmerGroupIds) && farmerGroupIds.length ? farmerGroupIds : (inv.farmerGroupIdsDefault || []);
  needGroups('FARMER', farmerIds);
  for (const id of farmerIds) {
    if (inv.farmerCategoryId && groupCat.has(id) && groupCat.get(id) !== inv.farmerCategoryId) problems.push(`FARMER_GROUP_MOVED ${id}`);
    const noOrder = (g) => { const x = clone(g) || {}; delete x.order; return x; };
    if (oldGroup.has(id) && groupObj.has(id) && stable(noOrder(oldGroup.get(id).g)) !== stable(noOrder(groupObj.get(id)))) problems.push(`FARMER_GROUP_CHANGED ${id}`);
  }

  // 9) Маҳсулотлар: кўчган гуруҳдагилар → янги smCategoryId; нотўғри жойлашган 2 намуна → тўғри гуруҳ (сукут).
  const mfById = new Map((defs.misfiled || []).map((m) => [m.productId, m]));
  const productMoves = [];
  const misfiled = [];
  for (const m of defs.misfiled || []) {
    if (!groupCat.has(m.toGroup)) problems.push(`MISFILED_TARGET_MISSING ${m.productId} -> ${m.toGroup}`);
    const p = products.find((x) => x.id === m.productId);
    const d = p ? p.data || {} : null;
    let action;
    if (!d) action = 'NOT_FOUND';
    else if (d.smGroupId === m.toGroup) action = 'ALREADY_REFILED';
    else if (d.smGroupId !== m.fromGroup) action = 'GROUP_CHANGED_SINCE (тегилмайди)';
    else action = refileMisfiled ? `REFILE -> ${m.toGroup}/${groupCat.get(m.toGroup)}` : 'KEPT (--keep-misfiled)';
    if (!d) warnings.push(`MISFILED_NOT_FOUND ${m.productId}`);
    else if (action.startsWith('GROUP_CHANGED')) warnings.push(`MISFILED_GROUP_CHANGED ${m.productId} (${d.smGroupId})`);
    misfiled.push({ productId: m.productId, name: d ? d.name || m.name : m.name, currentGroup: d ? d.smGroupId : null, currentCategory: d ? d.smCategoryId : null, action });
  }
  let orphanCount = 0;
  for (const { id, data } of products) {
    const d = data || {};
    if (!groupCat.has(d.smGroupId)) { orphanCount++; problems.push(`PRODUCT_ORPHAN ${id} (${d.smGroupId})`); continue; }
    const mf = mfById.get(id);
    const group = refileMisfiled && mf && d.smGroupId === mf.fromGroup && groupCat.has(mf.toGroup) ? mf.toGroup : d.smGroupId;
    const cat = groupCat.get(group);
    if (group === d.smGroupId && cat === d.smCategoryId) continue;
    const before = { smGroupId: d.smGroupId ?? null, smCategoryId: d.smCategoryId ?? null };
    const after = { smGroupId: group, smCategoryId: cat };
    if (Array.isArray(d.searchTokens)) {
      before.searchTokens = d.searchTokens;
      after.searchTokens = sm.offerSearchTokens({
        name: d.name, variety: d.smVariety, quality: d.smQuality, packLabel: d.packLabel, group: groupObj.get(group), category: catObj.get(cat),
      });
    }
    if (d.smMigratedFrom !== undefined) before.smMigratedFrom = d.smMigratedFrom;
    productMoves.push({ id, name: d.name || '', refiled: group !== d.smGroupId, before, after });
  }
  productMoves.sort((a, b) => a.id.localeCompare(b.id));

  // 10) Воситачилик ставкалари: ҳар гуруҳ учун самарали ставка (ҳамкорсиз) ўзгармаслиги керак.
  const rateChanges = [];
  const r = rates || { defaultBps: null, departments: {}, categories: {}, groups: {}, partners: {} };
  for (const lvl of ['groups', 'categories', 'departments']) {
    for (const k of Object.keys(r[lvl] || {})) {
      const known = lvl === 'groups' ? groupCat.has(k) : lvl === 'categories' ? catObj.has(k) : departments.some((d) => d.id === k);
      if (!known) problems.push(`RATE_KEY_UNKNOWN ${lvl}.${k}`);
    }
  }
  for (const [id, { catId }] of oldGroup) {
    if (!inScope(id, catId) || !groupCat.has(id)) continue;
    const a = smPartners.resolveCommission(r, { groupId: id, categoryId: catId, departmentId: depOf(oldDeps, catId) });
    const b = smPartners.resolveCommission(r, { groupId: id, categoryId: groupCat.get(id), departmentId: depOf(departments, groupCat.get(id)) });
    if (a.bps !== b.bps) rateChanges.push({ id, from: a, to: b });
  }
  if (rateChanges.length && !allowRateChange) problems.push(`RATE_CHANGE ${rateChanges.map((x) => `${x.id}:${x.from.bps}->${x.to.bps}`).join(',')} (--allow-rate-change)`);

  const requiredAttrGroups = addedGroupIds.filter((id) => (groupObj.get(id).attrs || []).some((a) => a.required === true))
    .map((id) => `${id}[${groupObj.get(id).attrs.filter((a) => a.required).map((a) => a.key).join(',')}]`);
  const changed = stable(oldCats) !== stable(categories) || departmentsChanged || productMoves.length > 0;

  return {
    categories, departments, departmentsChanged, departmentsBefore, foodCategoryIds,
    addedCategoryIds, addedGroupIds, movedGroups, unchangedGroupIds, renamedCategories, renamedGroups, synonymChanges,
    productMoves, misfiled, rateChanges, requiredAttrGroups, invariants, orphanCount,
    bytesBefore, bytesAfter, changed, problems, warnings,
    stats: {
      categoriesBefore: oldCats.length, categoriesAfter: categories.length,
      groupsBefore: oldGroup.size, groupsAfter: groupCat.size,
      foodCategoriesBefore: oldCats.filter((c) => scopeCatIds.has(c.id)).length, foodCategoriesAfter: foodCats.length,
      foodGroupsBefore: oldCats.filter((c) => scopeCatIds.has(c.id)).reduce((n, c) => n + (c.groups || []).length, 0),
      foodGroupsAfter: foodCats.reduce((n, c) => n + c.groups.length, 0),
      productsScanned: products.length,
    },
  };
}

/**
 * Соф rollback режаси. cur: жорий ҳужжат; backup: нусха; products: [{id, data}] — нусхадаги маҳсулотлар (жорий ҳолат);
 * newGroupProducts: [{id, data}] — нусхада йўқ гуруҳлардаги маҳсулотлар (жорий).
 */
function planFoodRollback(cur, backup, products = [], newGroupProducts = []) {
  const problems = [];
  const b = backup || {};
  const tax = b.taxonomy || {};
  if (b.kind !== KIND || !Array.isArray(tax.categories)) problems.push('BACKUP_INVALID');
  const categories = clone(tax.categories || []);
  const v = sm.validateSupermarketTaxonomy({ categories });
  if (!v.ok) problems.push(...v.errors.map((e) => `TAXONOMY ${e}`));
  const curDeps = Array.isArray(cur && cur.departments) ? cur.departments : [];
  const departments = Array.isArray(tax.departments) ? clone(tax.departments) : null;
  const departmentsChanged = !!departments && stable(curDeps) !== stable(departments);
  if (departments) {
    const dv = sm.validateSupermarketDepartments(departments, categories);
    if (!dv.ok) problems.push(...dv.errors.map((e) => `DEPARTMENTS ${e}`));
  }
  const byId = new Map(products.map((p) => [p.id, p.data || null]));
  const restores = [];
  const skipped = [];
  for (const m of b.products || []) {
    const d = byId.get(m.id);
    if (!d) { skipped.push({ id: m.id, reason: 'NOT_FOUND' }); continue; }
    if (d.smGroupId !== m.after.smGroupId || d.smCategoryId !== m.after.smCategoryId) { skipped.push({ id: m.id, reason: `CHANGED_SINCE ${d.smGroupId}/${d.smCategoryId}` }); continue; }
    restores.push(m);
  }
  const restoredIds = new Set(restores.map((m) => m.id));
  const backupGroups = new Set(groupIdsOf(categories));
  const orphans = newGroupProducts.filter((p) => !restoredIds.has(p.id) && !backupGroups.has((p.data || {}).smGroupId)).map((p) => `${p.id} (${p.data.smGroupId})`);
  if (orphans.length) problems.push(`ROLLBACK_WOULD_ORPHAN ${orphans.join(',')}`);
  for (const s of skipped) if (s.reason.startsWith('CHANGED_SINCE')) {
    const d = byId.get(s.id);
    if (d && !backupGroups.has(d.smGroupId)) problems.push(`ROLLBACK_WOULD_ORPHAN ${s.id} (${d.smGroupId})`);
  }
  return { categories, departments, departmentsChanged, restores, skipped, orphans, problems };
}

function parseArgs(argv) {
  const val = (flag) => { const i = argv.indexOf(flag); return i >= 0 && argv[i + 1] && !argv[i + 1].startsWith('--') ? argv[i + 1] : null; };
  return {
    offline: argv.includes('--offline'),
    apply: argv.includes('--apply'),
    project: val('--project'),
    expectedVersion: val('--expected-version'),
    rollback: val('--rollback'),
    out: val('--out'),
    backupDir: val('--backup-dir') ? path.resolve(val('--backup-dir')) : BACKUP_DIR,
    defsFile: val('--defs') ? path.resolve(val('--defs')) : DEFS_FILE,
    refileMisfiled: !argv.includes('--keep-misfiled'),
    allowRateChange: argv.includes('--allow-rate-change'),
  };
}

const nm = (n) => (n && n.uz_Cyrl) || '';

function reportPlan(p, log) {
  const s = p.stats;
  log(`Kategoriyalar: ${s.categoriesBefore} -> ${s.categoriesAfter}; guruhlar: ${s.groupsBefore} -> ${s.groupsAfter}`);
  log(`Oziq-ovqat: ${s.foodCategoriesBefore} kategoriya / ${s.foodGroupsBefore} guruh -> ${s.foodCategoriesAfter} / ${s.foodGroupsAfter}`);
  log(`Hajm: ${p.bytesBefore} B -> ${p.bytesAfter} B (${(p.bytesAfter / 1024).toFixed(1)} KB; chegara ${sm.LIMITS.maxBytes} B)`);
  log(`Yangi kategoriyalar (${p.addedCategoryIds.length}, rasm kerak): ${p.addedCategoryIds.join(', ') || '—'}`);
  log(`Nomi özgargan kategoriyalar (${p.renamedCategories.length}):`);
  for (const r of p.renamedCategories) log(`  ${r.id}: «${nm(r.from)}» -> «${nm(r.to)}»`);
  log(`Yangi guruhlar: ${p.addedGroupIds.length}`);
  for (const c of p.categories) {
    const ids = c.groups.map((g) => g.id).filter((id) => p.addedGroupIds.includes(id));
    if (ids.length) log(`  ${c.id} (+${ids.length}): ${ids.join(', ')}`);
  }
  log(`Köçgan guruhlar (id saqlanadi): ${p.movedGroups.length}`);
  for (const m of p.movedGroups) log(`  ${m.id}: ${m.from} -> ${m.to}`);
  log(`Özgarmagan (öz kategoriyasida) eski guruhlar: ${p.unchangedGroupIds.length}`);
  log(`Nomi özgargan guruhlar: ${p.renamedGroups.map((r) => `${r.id} «${nm(r.from)}» -> «${nm(r.to)}»`).join('; ') || '—'}`);
  log(`Sinonim tuzatişlari: ${p.synonymChanges.length}`);
  for (const x of p.synonymChanges) log(`  ${x.id}: +[${x.added.join(', ')}] -[${x.removed.join(', ')}]`);
  log(`Majburiy xususiyatli yangi guruhlar (${p.requiredAttrGroups.length}): ${p.requiredAttrGroups.join(', ') || '—'}`);
  log(`Yönaliş food: ${p.departmentsChanged ? `[${(p.departmentsBefore || []).join(',')}] -> [${p.foodCategoryIds.join(',')}]` : "özgarmaydi"}`);
  log(`Invariantlar: ${p.invariants.join('; ')}`);
  log(`Komissiya stavkasi özgaradigan guruhlar: ${p.rateChanges.length ? p.rateChanges.map((x) => `${x.id}:${x.from.bps}->${x.to.bps}`).join(', ') : '0'}`);
  log(`Mahsulotlar (oziq-ovqat guruhlarida) körildi: ${s.productsScanned}; etim: ${p.orphanCount}; özgaradi: ${p.productMoves.length}`);
  for (const m of p.productMoves) {
    log(`  ${m.id}: ${m.before.smGroupId}/${m.before.smCategoryId} -> ${m.after.smGroupId}/${m.after.smCategoryId}${m.refiled ? ' [QAYTA JOYLAŞ]' : ''}${m.after.searchTokens ? ' +searchTokens' : ''} «${m.name}»`);
  }
  log(`Notöğri joylaşgan namunalar (${p.misfiled.length}):`);
  for (const m of p.misfiled) log(`  ${m.productId} «${m.name}»: hozir ${m.currentGroup}/${m.currentCategory} -> ${m.action}`);
  if (p.warnings.length) log(`OGOHLANTIRIŞLAR:\n  ${p.warnings.join('\n  ')}`);
  log(p.problems.length ? `MUAMMOLAR (${p.problems.length}):\n  ${p.problems.join('\n  ')}` : 'MUAMMOLAR: 0');
}

async function loadProductsByGroups(getter, db, groupIds) {
  const out = new Map();
  for (let i = 0; i < groupIds.length; i += 30) {
    const q = await getter(db.collection(PRODUCTS).where('smGroupId', 'in', groupIds.slice(i, i + 30)));
    for (const d of q.docs) out.set(d.id, { id: d.id, data: d.data() });
  }
  return [...out.values()].sort((a, b) => a.id.localeCompare(b.id));
}

function holidaySeedGroupIds(defs) {
  const f = defs.invariants && defs.invariants.holidaySeedFile;
  if (!f) return [];
  const seed = JSON.parse(fs.readFileSync(path.join(__dirname, 'data', f), 'utf8').replace(/^﻿/, ''));
  return [...new Set((seed.baskets || []).flatMap((b) => (b.items || []).map((it) => it.groupId)).filter(Boolean))].sort();
}

async function main() {
  const args = parseArgs(process.argv.slice(2));
  const lines = [];
  const log = (s = '') => { lines.push(s); console.log(s); };
  const flush = () => { if (args.out) fs.writeFileSync(path.resolve(args.out), `${lines.join('\n')}\n`, 'utf8'); };
  const defsRaw = fs.readFileSync(args.defsFile, 'utf8').replace(/^﻿/, '');
  const defs = JSON.parse(defsRaw);
  const defsSha = crypto.createHash('sha256').update(defsRaw).digest('hex').slice(0, 16);
  const holidayIds = holidaySeedGroupIds(defs);

  if (args.offline) {
    const cur = JSON.parse(fs.readFileSync(FIXTURE, 'utf8'));
    log(`OFFLINE (fixture ${path.basename(FIXTURE)}, v${cur.version}); defs ${path.basename(args.defsFile)} sha256:${defsSha}`);
    reportPlan(planFoodRestructure(cur, defs, { holidayGroupIds: holidayIds, refileMisfiled: args.refileMisfiled, allowRateChange: args.allowRateChange }), log);
    flush();
    return;
  }
  if (!args.project) throw new Error('--project <id> kerak (yoki --offline)');
  const admin = require('firebase-admin');
  if (!admin.apps.length) {
    if (process.env.FIRESTORE_EMULATOR_HOST) admin.initializeApp({ projectId: args.project });
    else admin.initializeApp({ projectId: args.project, credential: admin.credential.applicationDefault() });
  }
  const db = admin.firestore();
  const FV = admin.firestore.FieldValue;
  const ts = FV.serverTimestamp();
  const taxRef = db.doc(sm.TAXONOMY_DOC.join('/'));
  const comRef = db.doc(smPartners.COMMISSION_DOC.join('/'));
  const farmerRef = db.doc(FARMER_DOC);
  const where = process.env.FIRESTORE_EMULATOR_HOST ? 'EMULATOR' : 'PRODUCTION';

  if (args.rollback) {
    const backupFile = path.resolve(args.rollback);
    const b = JSON.parse(fs.readFileSync(backupFile, 'utf8'));
    const expected = Number(args.expectedVersion);
    if (!Number.isInteger(expected)) throw new Error('--expected-version <N+1> kerak');
    const curSnap = await taxRef.get();
    const cur = curSnap.data() || {};
    const backupGroups = new Set(groupIdsOf(b.taxonomy && b.taxonomy.categories));
    const extraIds = groupIdsOf(cur.categories).filter((id) => !backupGroups.has(id));
    const readProducts = async (getter) => {
      const ps = [];
      for (const m of b.products || []) { const d = await getter(db.doc(`${PRODUCTS}/${m.id}`)); ps.push({ id: m.id, data: d.exists ? d.data() : null }); }
      return ps;
    };
    const rp = planFoodRollback(cur, b, await readProducts((r) => r.get()), await loadProductsByGroups((q) => q.get(), db, extraIds));
    log(`${args.apply ? 'ROLLBACK APPLY' : 'ROLLBACK DRY RUN'} (${where}) — hujjat v${cur.version} -> v${(cur.version || 0) + 1} = nusxa v${b.taxonomy && b.taxonomy.version} mazmuni (${path.basename(backupFile)})`);
    log(`Yönalişlar: ${rp.departmentsChanged ? 'nusxadagiga qaytadi' : "özgarmaydi"}; mahsulotlar qaytadi: ${rp.restores.length}; tegilmaydi: ${rp.skipped.length}`);
    for (const s of rp.skipped) log(`  SKIP ${s.id}: ${s.reason}`);
    log(rp.problems.length ? `MUAMMOLAR:\n  ${rp.problems.join('\n  ')}` : 'MUAMMOLAR: 0');
    if (cur.version !== expected) { flush(); throw new Error(`Versiya mos emas: v${cur.version}, kutilgan v${expected}`); }
    if (rp.problems.length) { flush(); throw new Error('Muammolar bor — qaytarilmaydi.'); }
    if (!args.apply) { log('ROLLBACK DRY RUN — hech narsa yozilmadi.'); flush(); return; }
    await db.runTransaction(async (t) => {
      const s = await t.get(taxRef);
      const c = s.data() || {};
      if (c.version !== expected) throw new Error(`Versiya özgardi: v${c.version} (kutilgan v${expected})`);
      const extra = groupIdsOf(c.categories).filter((id) => !backupGroups.has(id));
      const r2 = planFoodRollback(c, b, await readProducts((r) => t.get(r)), await loadProductsByGroups((q) => t.get(q), db, extra));
      if (r2.problems.length) throw new Error(`Muammolar: ${r2.problems.join('; ')}`);
      const v = expected + 1;
      const docs = sm.buildTaxonomyVersionDocs({ categories: r2.categories, version: v, previousVersion: expected, actor: ACTOR, ts });
      const depV = (Number.isInteger(c.departmentsVersion) ? c.departmentsVersion : 0) + 1;
      t.set(taxRef, {
        ...sm.keepDepartments(c), ...docs.doc,
        ...(r2.departmentsChanged ? { departments: r2.departments, departmentsVersion: depV, departmentsUpdatedAt: ts, departmentsUpdatedBy: ACTOR } : {}),
      });
      t.create(db.doc(`${sm.HISTORY_COLLECTION}/${sm.HISTORY_PREFIX}${v}`), docs.history);
      const reason = `rollback ${path.basename(backupFile)}`;
      t.set(db.collection('admin_audit').doc(), { ...docs.audit, reason });
      t.set(db.collection('admin_audit').doc(), {
        kind: `${KIND}_rollback`, actor: ACTOR, target: `taxonomy/supermarket v${v}`, version: v, backup: path.basename(backupFile),
        restoredProductIds: r2.restores.map((m) => m.id), skipped: r2.skipped, at: ts,
      });
      if (r2.departmentsChanged) {
        t.set(db.collection('admin_audit').doc(), {
          kind: 'supermarket_departments_set', actor: ACTOR, target: `taxonomy/supermarket departments v${depV}`, version: depV,
          before: c.departments || null, after: r2.departments, reason, at: ts,
        });
      }
      for (const m of r2.restores) {
        t.update(db.doc(`${PRODUCTS}/${m.id}`), {
          smGroupId: m.before.smGroupId, smCategoryId: m.before.smCategoryId,
          ...(m.after.searchTokens ? { searchTokens: m.before.searchTokens === undefined ? FV.delete() : m.before.searchTokens } : {}),
          smMigratedFrom: m.before.smMigratedFrom === undefined ? FV.delete() : m.before.smMigratedFrom,
          updatedAt: ts,
        });
      }
    });
    log(`QAYTARILDI: v${expected + 1}.`);
    flush();
    return;
  }

  const snap = await taxRef.get();
  if (!snap.exists) throw new Error("taxonomy/supermarket yo'q");
  const cur = snap.data() || {};
  const unknownKeys = Object.keys(cur).filter((k) => !DOC_KEYS.includes(k));
  const loadAll = async (getter, c) => {
    const ids = [...new Set([...groupIdsOf((c.categories || []).filter((x) => [...(defs.oldCategoryIds || []), ...defs.categories.map((d) => d.id)].includes(x.id))),
      ...defs.categories.flatMap((x) => x.groups.map((g) => g.id))])].sort();
    const [products, com, farmer] = await Promise.all([loadProductsByGroups(getter, db, ids), getter(comRef), getter(farmerRef)]);
    return {
      products,
      rates: smPartners.commissionRatesOf(com.exists ? com.data() : null),
      ratesExist: com.exists,
      farmerGroupIds: farmer.exists && Array.isArray((farmer.data() || {}).groupIds) ? farmer.data().groupIds : null,
    };
  };
  const ctx = await loadAll((r) => r.get(), cur);
  const basketsSnap = await db.collection(HOLIDAY_BASKETS).limit(500).get();
  const basketGroupIds = [...new Set(basketsSnap.docs.flatMap((d) => ((d.data() || {}).items || []).map((it) => it && it.groupId)).filter(Boolean))].sort();
  const planOpts = (c) => ({
    products: c.products, rates: c.rates, farmerGroupIds: c.farmerGroupIds, holidayGroupIds: holidayIds, basketGroupIds,
    refileMisfiled: args.refileMisfiled, allowRateChange: args.allowRateChange,
  });
  const p = planFoodRestructure(cur, defs, planOpts(ctx));
  if (unknownKeys.length) p.problems.push(`UNKNOWN_DOC_FIELDS ${unknownKeys.join(',')} (t.set ularni öçirardi)`);
  log(`${args.apply ? 'APPLY' : 'DRY RUN'} (${where}, ${args.project}) — ${new Date().toISOString()}`);
  log(`Hujjat taxonomy/supermarket v${cur.version} -> v${(cur.version || 0) + 1}; departmentsVersion ${cur.departmentsVersion ?? '—'}${p.departmentsChanged ? ` -> ${(cur.departmentsVersion || 0) + 1}` : ''}`);
  log(`Defs: ${path.relative(path.join(__dirname, '..'), args.defsFile)} sha256:${defsSha}; namunalarni qayta joylaş: ${args.refileMisfiled ? 'HA (sukut)' : "YÖQ (--keep-misfiled)"}`);
  log(`settings/sm_commission: ${ctx.ratesExist ? 'bor' : "yöq"}; settings/sm_farmer_direct.groupIds: ${ctx.farmerGroupIds ? ctx.farmerGroupIds.join(',') : "yöq (sukut: " + (defs.invariants.farmerGroupIdsDefault || []).join(',') + ')'}; holiday_baskets: ${basketsSnap.size} hujjat, ${basketGroupIds.length} guruh`);
  reportPlan(p, log);
  if (p.problems.length) { flush(); throw new Error('Muammolar bor — yozilmaydi.'); }
  if (!p.changed) { log("ÖZGARIŞ YÖQ — yozilmaydi (idempotent)."); flush(); return; }
  if (!args.apply) {
    log('DRY RUN — hech narsa yozilmadi.');
    log(`Yozish (C bosqiç, ega ruxsati bilan): node functions/tools/sm_food_restructure.js --project ${args.project} --expected-version ${cur.version} --apply`);
    flush();
    return;
  }
  const expected = Number(args.expectedVersion);
  if (!Number.isInteger(expected) || expected !== cur.version) { flush(); throw new Error(`--expected-version ${cur.version} kerak (versiya qulfi)`); }
  fs.mkdirSync(args.backupDir, { recursive: true });
  const backupFile = path.join(args.backupDir, `sm_food_restructure_v${cur.version}_${new Date().toISOString().replace(/[:.]/g, '-')}.json`);
  fs.writeFileSync(backupFile, JSON.stringify({
    kind: KIND, tool: ACTOR, project: args.project, createdAt: new Date().toISOString(), defsSha256: defsSha, refileMisfiled: args.refileMisfiled,
    taxonomy: { version: cur.version, categories: cur.categories, departments: cur.departments ?? null, departmentsVersion: cur.departmentsVersion ?? null },
    products: p.productMoves,
  }, null, 2));
  log(`Nusxa: ${backupFile}`);

  await db.runTransaction(async (t) => {
    const s = await t.get(taxRef);
    const c = s.data() || {};
    if (c.version !== expected) throw new Error(`Versiya özgardi: v${c.version} (kutilgan v${expected}) — qayta DRY RUN`);
    const extraKeys = Object.keys(c).filter((k) => !DOC_KEYS.includes(k));
    if (extraKeys.length) throw new Error(`UNKNOWN_DOC_FIELDS ${extraKeys.join(',')}`);
    const ctx2 = await loadAll((r) => t.get(r), c);
    const p2 = planFoodRestructure(c, defs, planOpts(ctx2));
    if (p2.problems.length) throw new Error(`Muammolar: ${p2.problems.join('; ')}`);
    if (stable(p2.categories) !== stable(p.categories) || stable(p2.productMoves) !== stable(p.productMoves) || stable(p2.departments) !== stable(p.departments)) {
      throw new Error("Ma'lumot DRY RUN'dan keyin özgardi — qayta DRY RUN (nusxa yozilganiga mos emas)");
    }
    const v = expected + 1;
    const depV = (Number.isInteger(c.departmentsVersion) ? c.departmentsVersion : 0) + 1;
    const docs = sm.buildTaxonomyVersionDocs({ categories: p2.categories, version: v, previousVersion: expected, actor: ACTOR, ts });
    t.set(taxRef, {
      ...sm.keepDepartments(c), ...docs.doc,
      ...(p2.departmentsChanged ? { departments: p2.departments, departmentsVersion: depV, departmentsUpdatedAt: ts, departmentsUpdatedBy: ACTOR } : {}),
    });
    t.create(db.doc(`${sm.HISTORY_COLLECTION}/${sm.HISTORY_PREFIX}${v}`), docs.history);
    t.set(db.collection('admin_audit').doc(), docs.audit);
    t.set(db.collection('admin_audit').doc(), {
      kind: KIND, actor: ACTOR, target: `taxonomy/supermarket v${v}`, version: v, defsSha256: defsSha,
      addedCategoryIds: p2.addedCategoryIds, addedGroupIds: p2.addedGroupIds, movedGroups: p2.movedGroups,
      renamedCategoryIds: p2.renamedCategories.map((r) => r.id), renamedGroupIds: p2.renamedGroups.map((r) => r.id),
      productMoves: p2.productMoves.map((m) => ({ id: m.id, before: { smGroupId: m.before.smGroupId, smCategoryId: m.before.smCategoryId }, after: { smGroupId: m.after.smGroupId, smCategoryId: m.after.smCategoryId }, refiled: m.refiled })),
      bytes: p2.bytesAfter, backup: path.basename(backupFile), at: ts,
    });
    if (p2.departmentsChanged) {
      t.set(db.collection('admin_audit').doc(), {
        kind: 'supermarket_departments_set', actor: ACTOR, target: `taxonomy/supermarket departments v${depV}`, version: depV,
        before: c.departments || null, after: p2.departments, reason: `${KIND} v${v}`, at: ts,
      });
    }
    for (const m of p2.productMoves) {
      t.update(db.doc(`${PRODUCTS}/${m.id}`), {
        smGroupId: m.after.smGroupId, smCategoryId: m.after.smCategoryId,
        ...(m.after.searchTokens ? { searchTokens: m.after.searchTokens } : {}),
        smMigratedFrom: { smGroupId: m.before.smGroupId, smCategoryId: m.before.smCategoryId, by: ACTOR, taxonomyVersion: v },
        updatedAt: ts,
      });
    }
  });
  log(`YOZILDI: v${expected + 1}. Rollback: node functions/tools/sm_food_restructure.js --project ${args.project} --rollback "${backupFile}" --expected-version ${expected + 1} --apply`);
  flush();
}

if (require.main === module) {
  main().catch((e) => { console.error(`XATO: ${e.message}`); process.exit(1); });
}

module.exports = { planFoodRestructure, planFoodRollback, mergeSynonyms, expandAttrs, holidaySeedGroupIds, KIND, ACTOR };
