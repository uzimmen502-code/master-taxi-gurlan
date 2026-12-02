/**
 * «AVA Супермаркет» — гуруҳ хусусиятлари (эга 2026-12-01, 4-қадам): tools/data/supermarket_attrs_v1.json →
 * taxonomy/supermarket гуруҳлари `attrs`. Фақат рўйхатдаги гуруҳлар; бошқа ҳеч нарса ўзгармайди (йўналишлар ҳам).
 *
 * Хавфсизлик (27, 28, 41-банд): DRY RUN — сукут; `--apply` фақат `--expected-version <N>` билан (версия қулфи);
 * ёзишдан олдин нусха tools/backup/sm_apply_attrs_v<N>_<вақт>.json; тарих + audit. Rollback — seed_supermarket.js
 * `--upgrade --taxonomy-file <нусха.categories>` ёки admin «Тоифалар ва гуруҳлар» (attrs'ни олиб ташлаш).
 *
 *   node functions/tools/sm_apply_attrs.js --offline                                   # fixture устида режа
 *   node functions/tools/sm_apply_attrs.js --project <id>                              # DRY RUN
 *   node functions/tools/sm_apply_attrs.js --project <id> --expected-version 3 --apply
 */
'use strict';

const fs = require('fs');
const path = require('path');
const sm = require('../supermarket');

// `--data <файл>` (эга 2026-12-03): tools/data ичидаги бошқа файл (масалан supermarket_attrs_nonfood_v1.json); сукут — v1.
const dataArg = (() => { const i = process.argv.indexOf('--data'); return i >= 0 ? process.argv[i + 1] : null; })();
const DATA = path.join(__dirname, 'data', dataArg ? path.basename(dataArg) : 'supermarket_attrs_v1.json');
const ACTOR = 'tool:sm_apply_attrs';

/** Маълумот файлини гуруҳ → attrs[] га ёяди (set'лар options'га). */
function expandAttrs(data) {
  const out = {};
  for (const [groupId, keys] of Object.entries(data.groups || {})) {
    out[groupId] = keys.map((key) => {
      const f = data.fields[key];
      if (!f) throw new Error(`FIELD_UNKNOWN ${key} (${groupId})`);
      const a = { key, names: f.names, type: f.type };
      if (f.required === true) a.required = true;
      if (f.unit) a.unit = f.unit;
      if (f.type === 'select') {
        const set = data.sets[f.set];
        if (!set) throw new Error(`SET_UNKNOWN ${f.set}`);
        a.options = set;
      }
      return a;
    });
  }
  return out;
}

/** Соф режа: {categories} + attrs харитаси → {categories, changed[], missing[], problems[]}. */
function planAttrs(cur, attrsByGroup) {
  const categories = JSON.parse(JSON.stringify((cur && cur.categories) || []));
  const changed = [];
  const seen = new Set();
  for (const c of categories) {
    for (const g of c.groups || []) {
      const a = attrsByGroup[g.id];
      if (!a) continue;
      seen.add(g.id);
      if (sm.stableStringify(g.attrs || null) !== sm.stableStringify(a)) { g.attrs = a; changed.push(g.id); }
    }
  }
  const missing = Object.keys(attrsByGroup).filter((id) => !seen.has(id));
  const v = sm.validateSupermarketTaxonomy({ categories });
  return { categories, changed, missing, problems: v.ok ? [] : v.errors.map((e) => `TAXONOMY ${e}`) };
}

async function main() {
  const argv = process.argv.slice(2);
  const val = (f) => { const i = argv.indexOf(f); return i >= 0 ? argv[i + 1] : null; };
  const attrs = expandAttrs(JSON.parse(fs.readFileSync(DATA, 'utf8').replace(/^﻿/, '')));
  if (argv.includes('--offline')) {
    const cur = require('../test/fixtures/sm_taxonomy_prod_v2_2026-12-01.json');
    const p = planAttrs(cur, attrs);
    console.log(`changed ${p.changed.length}: ${p.changed.join(', ')}; missing: ${p.missing.join(', ') || '—'}; problems: ${p.problems.length}`);
    return;
  }
  const project = val('--project');
  if (!project) throw new Error('--project <id> kerak (yoki --offline)');
  const admin = require('firebase-admin');
  if (!admin.apps.length) {
    if (process.env.FIRESTORE_EMULATOR_HOST) admin.initializeApp({ projectId: project });
    else admin.initializeApp({ projectId: project, credential: admin.credential.applicationDefault() });
  }
  const db = admin.firestore();
  const ref = db.doc(sm.TAXONOMY_DOC.join('/'));
  const cur = (await ref.get()).data() || {};
  const p = planAttrs(cur, attrs);
  const apply = argv.includes('--apply');
  console.log(`${apply ? 'APPLY' : 'DRY RUN'} (${process.env.FIRESTORE_EMULATOR_HOST ? 'EMULATOR' : 'PRODUCTION'}) v${cur.version} -> v${(cur.version || 0) + 1}`);
  console.log(`Özgaradigan guruhlar (${p.changed.length}): ${p.changed.join(', ') || '—'}`);
  if (p.missing.length) console.log(`Taksonomiyada yo'q: ${p.missing.join(', ')}`);
  if (p.problems.length) throw new Error(`Muammolar: ${p.problems.join('; ')}`);
  if (!p.changed.length) { console.log("Özgariş yo'q."); return; }
  if (!apply) return;
  const expected = Number(val('--expected-version'));
  if (expected !== cur.version) throw new Error(`--expected-version ${cur.version} kerak`);
  const dir = path.join(__dirname, 'backup');
  fs.mkdirSync(dir, { recursive: true });
  const backup = path.join(dir, `sm_apply_attrs_v${cur.version}_${new Date().toISOString().replace(/[:.]/g, '-')}.json`);
  fs.writeFileSync(backup, JSON.stringify({ version: cur.version, categories: cur.categories }, null, 2));
  console.log(`Nusxa: ${backup}`);
  const ts = admin.firestore.FieldValue.serverTimestamp();
  await db.runTransaction(async (t) => {
    const s = await t.get(ref);
    const c = s.data() || {};
    if (c.version !== expected) throw new Error(`Versiya özgardi: v${c.version}`);
    const p2 = planAttrs(c, attrs);
    if (p2.problems.length) throw new Error(p2.problems.join('; '));
    const v = expected + 1;
    const docs = sm.buildTaxonomyVersionDocs({ categories: p2.categories, version: v, previousVersion: expected, actor: ACTOR, ts });
    t.set(ref, { ...sm.keepDepartments(c), ...docs.doc });
    t.create(db.doc(`${sm.HISTORY_COLLECTION}/${sm.HISTORY_PREFIX}${v}`), docs.history);
    t.set(db.collection('admin_audit').doc(), { ...docs.audit, reason: `attrs: ${p2.changed.join(',')}` });
  });
  console.log(`YOZILDI: v${expected + 1}`);
}

if (require.main === module) main().catch((e) => { console.error(`XATO: ${e.message}`); process.exit(1); });

module.exports = { expandAttrs, planAttrs };
