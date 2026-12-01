/**
 * «AVA Супермаркет» — эски «Уй-рўзғор ва гигиена» (household) → 10 категория / 84 гуруҳ (эга 2026-12-01,
 * маълумот: tools/data/supermarket_household_v1.json). Таксономия + эски намуналар БИТТА транзакцияда.
 *
 * Хавфсизлик (27, 28, 41-банд):
 *   - DRY RUN — сукут (ҳеч нарса ёзмайди: фарқ ва кўчиришлар рўйхати чиқади).
 *   - `--apply` фақат `--project <id> --expected-version <N>` билан; версия қулфи (ҳужжат vN бўлмаса — тўхтайди).
 *   - Ёзишдан олдин нусха: functions/tools/backup/sm_household_restructure_<vN>_<вақт>.json (таксономия + таклифлар).
 *   - Ёзилади: taxonomy/supermarket v(N+1) (йўналишлар сақланади), taxonomy_history/supermarket_v(N+1),
 *     admin_audit (supermarket_taxonomy_set + kind sm_household_restructure), кўчирилган таклифлар
 *     (smGroupId / smCategoryId / керак бўлса smStatus hidden, smMigratedFrom).
 *   - Rollback: `--rollback <нусха.json> --expected-version <N+1> --project <id> [--apply]` — таксономия мазмуни
 *     нусхадагига қайтади (янги версия сифатида, тарих сақланади), таклиф майдонлари нусхадагига.
 *
 *   node functions/tools/sm_household_restructure.js --offline                       # тармоқсиз: файл + режа текшируви
 *   node functions/tools/sm_household_restructure.js --project <id>                  # DRY RUN (prod'дан ўқийди)
 *   node functions/tools/sm_household_restructure.js --project <id> --expected-version 2 --apply
 */
'use strict';

const fs = require('fs');
const path = require('path');
const sm = require('../supermarket');

const DEFS_FILE = path.join(__dirname, 'data', 'supermarket_household_v1.json');
const BACKUP_DIR = path.join(__dirname, 'backup');
const ACTOR = 'tool:sm_household_restructure';
const SYN_MAX = sm.LIMITS.synonyms;

const clone = (o) => JSON.parse(JSON.stringify(o));

/**
 * Соф режа. cur: {categories}; defs: маълумот файли; offers: [{id, data}] (household категорияси ва кўчадиган/ўчадиган
 * гуруҳлардаги таклифлар). → { categories, moves[], removedGroupIds[], movedGroupIds[], problems[] }.
 */
function planHouseholdRestructure(cur, defs, offers = []) {
  const problems = [];
  const oldCats = Array.isArray(cur && cur.categories) ? clone(cur.categories) : [];
  const oldGroup = new Map();
  for (const c of oldCats) for (const g of c.groups || []) oldGroup.set(g.id, { g, catId: c.id });
  const removeCats = new Set(defs.removeCategories || []);
  const removeGroups = new Set(defs.removeGroups || []);

  // 1) Янги категориялар: мавжуд id бўлса — синоним/жуфтлари сақланади (бирлаштирилади).
  const newGroupIds = new Set();
  const newCats = (defs.categories || []).map((dc) => ({
    id: dc.id,
    order: dc.order,
    icon: dc.icon,
    ...(dc.mixed === true ? { mixed: true } : {}),
    ...(dc.imageUrl ? { imageUrl: dc.imageUrl } : {}),
    names: dc.names,
    groups: dc.groups.map((dg, j) => {
      newGroupIds.add(dg.id);
      const prev = oldGroup.get(dg.id);
      const syn = [];
      for (const s of [...(dg.synonyms || []), ...((prev && prev.g.synonyms) || [])]) {
        const t = String(s || '').trim();
        if (t && t.length <= sm.LIMITS.synonym && !syn.some((x) => x.toLowerCase() === t.toLowerCase())) syn.push(t);
      }
      const g = {
        id: dg.id,
        order: j + 1,
        names: dg.names,
        unit: dg.unit,
        step: dg.step != null ? dg.step : 1,
        weighed: dg.weighed === true,
        synonyms: syn.slice(0, SYN_MAX),
      };
      if (prev && Array.isArray(prev.g.pairs) && prev.g.pairs.length) g.pairs = [...prev.g.pairs];
      const img = dg.imageUrl || (prev && prev.g.imageUrl);
      if (img) g.imageUrl = img;
      return g;
    }),
  }));

  // 2) Қолган эски категориялар: ўчириладиган категория — йўқ; кўчган/ўчган гуруҳлар — олиб ташланади.
  // Янги категория id'си аллақачон бор бўлса (такрор ишга тушириш) — у алмаштирилади, иккинчи нусха бўлмайди.
  const newCatIds = new Set(newCats.map((c) => c.id));
  const kept = oldCats
    .filter((c) => !removeCats.has(c.id) && !newCatIds.has(c.id))
    .map((c) => ({ ...c, groups: (c.groups || []).filter((g) => !newGroupIds.has(g.id) && !removeGroups.has(g.id)) }));
  for (const c of kept) if (!c.groups.length) problems.push(`CATEGORY_BECOMES_EMPTY ${c.id}`);

  const categories = [...kept, ...newCats].sort((a, b) => a.order - b.order);
  const groupCat = new Map();
  for (const c of categories) for (const g of c.groups) groupCat.set(g.id, c.id);

  // 3) Ўчган гуруҳларга жуфт ҳаволалари — олиб ташланади (валидатор етим жуфтни рад этади).
  const removedGroupIds = [...oldGroup.keys()].filter((id) => !groupCat.has(id)).sort();
  for (const c of categories) {
    for (const g of c.groups) {
      if (!Array.isArray(g.pairs)) continue;
      g.pairs = g.pairs.filter((p) => groupCat.has(p) && p !== g.id);
      if (!g.pairs.length) delete g.pairs;
    }
  }
  const movedGroupIds = [...newGroupIds].filter((id) => oldGroup.has(id) && oldGroup.get(id).catId !== groupCat.get(id)).sort();

  // 4) Таклифлар: кўрсатилган кўчириш ёки ўша гуруҳ (энди бошқа категорияда).
  const moveDefs = defs.offerMoves || {};
  const moves = [];
  for (const { id, data } of offers) {
    const d = data || {};
    const def = moveDefs[id] && typeof moveDefs[id] === 'object' ? moveDefs[id] : null;
    const group = def && def.group ? def.group : d.smGroupId;
    const cat = groupCat.get(group);
    if (!cat) { problems.push(`OFFER_ORPHAN ${id} (${d.smGroupId})`); continue; }
    // Такрор ишга туширишда аллақачон яширилгани — ўзгариш эмас (идемпотент, 21-банд).
    const hide = !!(def && def.hide) && d.smStatus !== 'hidden';
    const after = { smGroupId: group, smCategoryId: cat, ...(hide ? { smStatus: 'hidden' } : {}) };
    const before = { smGroupId: d.smGroupId ?? null, smCategoryId: d.smCategoryId ?? null, smStatus: d.smStatus ?? null };
    if (after.smGroupId === before.smGroupId && after.smCategoryId === before.smCategoryId && !after.smStatus) continue;
    moves.push({ id, before, after });
  }
  for (const id of Object.keys(moveDefs)) {
    if (id.startsWith('_')) continue;
    if (!offers.some((o) => o.id === id)) problems.push(`MOVE_TARGET_MISSING ${id}`);
  }

  const v = sm.validateSupermarketTaxonomy({ categories });
  if (!v.ok) problems.push(...v.errors.map((e) => `TAXONOMY ${e}`));
  return { categories, moves, removedGroupIds, movedGroupIds, problems };
}

/** Таъсир қиладиган таклифлар учун гуруҳ id'лари (ўчадиган категория/гуруҳлар + кўчадиган гуруҳлар). */
function affectedGroupIds(cur, defs) {
  const ids = new Set(defs.removeGroups || []);
  const removeCats = new Set(defs.removeCategories || []);
  const newIds = new Set((defs.categories || []).flatMap((c) => c.groups.map((g) => g.id)));
  for (const c of (cur && cur.categories) || []) {
    for (const g of c.groups || []) if (removeCats.has(c.id) || newIds.has(g.id)) ids.add(g.id);
  }
  return [...ids].sort();
}

function parseArgs(argv) {
  const val = (flag) => { const i = argv.indexOf(flag); return i >= 0 && argv[i + 1] && !argv[i + 1].startsWith('--') ? argv[i + 1] : null; };
  return {
    offline: argv.includes('--offline'),
    apply: argv.includes('--apply'),
    project: val('--project'),
    expectedVersion: val('--expected-version'),
    rollback: val('--rollback'),
    defsFile: val('--defs') ? path.resolve(val('--defs')) : DEFS_FILE,
  };
}

function printPlan(p) {
  console.log(`Kategoriyalar: ${p.categories.length}, guruhlar: ${p.categories.reduce((n, c) => n + c.groups.length, 0)}`);
  console.log(`Ko'çgan guruhlar (id saqlanadi): ${p.movedGroupIds.join(', ') || '—'}`);
  console.log(`Öçadigan guruhlar: ${p.removedGroupIds.join(', ') || '—'}`);
  console.log(`Takliflar özgaradi: ${p.moves.length}`);
  for (const m of p.moves) console.log(`  ${m.id}: ${m.before.smGroupId}/${m.before.smCategoryId} -> ${m.after.smGroupId}/${m.after.smCategoryId}${m.after.smStatus ? ' (yaşiriladi)' : ''}`);
  if (p.problems.length) console.log(`MUAMMOLAR:\n  ${p.problems.join('\n  ')}`);
}

async function loadOffers(db, groupIds) {
  const out = new Map();
  for (let i = 0; i < groupIds.length; i += 30) {
    const q = await db.collection('platform_products').where('smGroupId', 'in', groupIds.slice(i, i + 30)).get();
    for (const d of q.docs) out.set(d.id, { id: d.id, data: d.data() });
  }
  return [...out.values()].sort((a, b) => a.id.localeCompare(b.id));
}

async function main() {
  const args = parseArgs(process.argv.slice(2));
  const defs = JSON.parse(fs.readFileSync(args.defsFile, 'utf8').replace(/^﻿/, ''));
  if (args.offline) {
    const fx = path.join(__dirname, '..', 'test', 'fixtures', 'sm_taxonomy_prod_v2_2026-12-01.json');
    const cur = JSON.parse(fs.readFileSync(fx, 'utf8'));
    printPlan(planHouseholdRestructure(cur, defs, []));
    return;
  }
  if (!args.project) throw new Error('--project <id> kerak (yoki --offline)');
  const admin = require('firebase-admin');
  if (!admin.apps.length) {
    if (process.env.FIRESTORE_EMULATOR_HOST) admin.initializeApp({ projectId: args.project });
    else admin.initializeApp({ projectId: args.project, credential: admin.credential.applicationDefault() });
  }
  const db = admin.firestore();
  const ts = admin.firestore.FieldValue.serverTimestamp();
  const taxRef = db.doc(sm.TAXONOMY_DOC.join('/'));
  const where = process.env.FIRESTORE_EMULATOR_HOST ? 'EMULATOR' : 'PRODUCTION';

  if (args.rollback) {
    const b = JSON.parse(fs.readFileSync(path.resolve(args.rollback), 'utf8'));
    const expected = Number(args.expectedVersion);
    if (!Number.isInteger(expected)) throw new Error('--expected-version <N> kerak');
    console.log(`${args.apply ? 'ROLLBACK APPLY' : 'ROLLBACK DRY RUN'} (${where}): taksonomiya -> nusxa v${b.taxonomy.version} mazmuni, takliflar: ${b.offers.length}`);
    if (!args.apply) return;
    await db.runTransaction(async (t) => {
      const s = await t.get(taxRef);
      const cur = s.data() || {};
      if (cur.version !== expected) throw new Error(`Versiya mos emas: v${cur.version}, kutilgan v${expected}`);
      const v = expected + 1;
      const docs = sm.buildTaxonomyVersionDocs({ categories: b.taxonomy.categories, version: v, previousVersion: expected, actor: ACTOR, ts });
      t.set(taxRef, { ...sm.keepDepartments(cur), ...docs.doc });
      t.create(db.doc(`${sm.HISTORY_COLLECTION}/${sm.HISTORY_PREFIX}${v}`), docs.history);
      t.set(db.collection('admin_audit').doc(), { ...docs.audit, reason: `rollback ${path.basename(args.rollback)}` });
      for (const o of b.offers) {
        t.update(db.doc(`platform_products/${o.id}`), {
          smGroupId: o.data.smGroupId ?? null, smCategoryId: o.data.smCategoryId ?? null,
          smStatus: o.data.smStatus === undefined ? admin.firestore.FieldValue.delete() : o.data.smStatus,
          smMigratedFrom: admin.firestore.FieldValue.delete(), updatedAt: ts,
        });
      }
    });
    console.log('QAYTARILDI.');
    return;
  }

  const snap = await taxRef.get();
  if (!snap.exists) throw new Error("taxonomy/supermarket yo'q");
  const cur = snap.data() || {};
  const offers = await loadOffers(db, affectedGroupIds(cur, defs));
  const p = planHouseholdRestructure(cur, defs, offers);
  console.log(`${args.apply ? 'APPLY' : 'DRY RUN'} (${where}) — hujjat v${cur.version} -> v${(cur.version || 0) + 1}; ta'sir qilingan takliflar: ${offers.length}`);
  printPlan(p);
  if (p.problems.length) throw new Error('Muammolar bor — yozilmaydi.');
  if (!args.apply) return;
  const expected = Number(args.expectedVersion);
  if (!Number.isInteger(expected) || expected !== cur.version) throw new Error(`--expected-version ${cur.version} kerak (versiya qulfi)`);
  fs.mkdirSync(BACKUP_DIR, { recursive: true });
  const backupFile = path.join(BACKUP_DIR, `sm_household_restructure_v${cur.version}_${new Date().toISOString().replace(/[:.]/g, '-')}.json`);
  fs.writeFileSync(backupFile, JSON.stringify({ taxonomy: { version: cur.version, categories: cur.categories }, offers }, null, 2));
  console.log(`Nusxa: ${backupFile}`);

  await db.runTransaction(async (t) => {
    const s = await t.get(taxRef);
    const c = s.data() || {};
    if (c.version !== expected) throw new Error(`Versiya özgardi: v${c.version} (kutilgan v${expected}) — qayta DRY RUN`);
    const fresh = [];
    for (const o of offers) {
      const d = await t.get(db.doc(`platform_products/${o.id}`));
      fresh.push({ id: o.id, data: d.exists ? d.data() : {} });
    }
    const p2 = planHouseholdRestructure(c, defs, fresh);
    if (p2.problems.length) throw new Error(`Muammolar: ${p2.problems.join('; ')}`);
    const v = expected + 1;
    const docs = sm.buildTaxonomyVersionDocs({ categories: p2.categories, version: v, previousVersion: expected, actor: ACTOR, ts });
    t.set(taxRef, { ...sm.keepDepartments(c), ...docs.doc });
    t.create(db.doc(`${sm.HISTORY_COLLECTION}/${sm.HISTORY_PREFIX}${v}`), docs.history);
    t.set(db.collection('admin_audit').doc(), docs.audit);
    t.set(db.collection('admin_audit').doc(), {
      kind: 'sm_household_restructure', actor: ACTOR, target: `taxonomy/supermarket v${v}`, version: v,
      removedGroupIds: p2.removedGroupIds, movedGroupIds: p2.movedGroupIds, moves: p2.moves, backup: path.basename(backupFile), at: ts,
    });
    for (const m of p2.moves) {
      t.update(db.doc(`platform_products/${m.id}`), { ...m.after, smMigratedFrom: m.before, updatedAt: ts });
    }
  });
  console.log(`YOZILDI: v${expected + 1}. Rollback: --rollback "${backupFile}" --expected-version ${expected + 1}`);
}

if (require.main === module) {
  main().catch((e) => { console.error(`XATO: ${e.message}`); process.exit(1); });
}

module.exports = { planHouseholdRestructure, affectedGroupIds };
