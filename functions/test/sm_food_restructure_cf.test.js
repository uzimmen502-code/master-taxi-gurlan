/**
 * `tools/sm_food_restructure.js` (эга 2026-12-07) — Firestore Emulator ичида ҳақиқий восита (child process):
 * dry-run ҳеч нарса ёзмайди; нотўғри --expected-version — рад; apply → v10 + history + audit + departments + маҳсулотлар
 * + нусха; қайта apply — ўзгариш йўқ (идемпотент); rollback: версия қулфи, етим қўриқчиси, тўлиқ қайтариш; --keep-misfiled.
 *
 *   firebase emulators:exec --only firestore --project demo-sm-food --config <emu.json> "node test/sm_food_restructure_cf.test.js"
 */
'use strict';
const assert = require('assert');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { spawnSync } = require('child_process');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18761';
const PROJECT = 'demo-sm-food';
process.env.GCLOUD_PROJECT = PROJECT;

const admin = require('firebase-admin');
admin.initializeApp({ projectId: PROJECT });
const db = admin.firestore();
const PROD = require('./fixtures/sm_taxonomy_prod_v9_2026-12-07.json');

const TOOL = path.join(__dirname, '..', 'tools', 'sm_food_restructure.js');
const BACKUP_DIR = fs.mkdtempSync(path.join(process.env.TEMP || os.tmpdir(), 'sm_food_cf_'));
const OUT = path.join(BACKUP_DIR, 'dry.txt');

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) { results.push(false); console.log(`FAIL - ${name} :: ${e.stack || e.message}`); }
};
const run = (...args) => {
  const r = spawnSync(process.execPath, [TOOL, '--project', PROJECT, '--backup-dir', BACKUP_DIR, ...args], { encoding: 'utf8', env: process.env });
  return { code: r.status, out: `${r.stdout || ''}${r.stderr || ''}` };
};
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
const tax = async () => (await db.doc('taxonomy/supermarket').get()).data();
const prod = async (id) => (await db.doc(`platform_products/${id}`).get()).data();
const audits = async (kind) => (await db.collection('admin_audit').where('kind', '==', kind).get()).docs.map((d) => d.data());
const backups = () => fs.readdirSync(BACKUP_DIR).filter((f) => f.startsWith('sm_food_restructure_v'));

const SEED_PRODUCTS = {
  tea1: { smGroupId: 'green_tea', smCategoryId: 'oil_spices', name: 'Кўк чой', smSample: true, searchTokens: ['кўк', 'чой', 'ёғ'] },
  tea2: { smGroupId: 'black_tea', smCategoryId: 'oil_spices', name: 'Қора чой', smSample: true },
  pasta1: { smGroupId: 'pasta', smCategoryId: 'grain_flour', name: 'Спагетти', smSample: true },
  '21xt8VUf7yFrFVXOJLuB': { smGroupId: 'preserves_pickles', smCategoryId: 'oil_spices', name: 'Қуриқ қаймоқ', smSample: true },
  y5Csc75UxCAnn9zDRhAz: { smGroupId: 'chickpea', smCategoryId: 'grain_flour', name: 'горох Натурелла', smSample: true },
  oil1: { smGroupId: 'sunflower_oil', smCategoryId: 'oil_spices', name: 'Семичка мойи', smSample: true, updatedAt: 'ORIG' },
  baby1: { smGroupId: 'baby_food', smCategoryId: 'baby_care', name: 'Нутрилон', smSample: true },
  flour1: { smGroupId: 'flour', smCategoryId: 'grain_flour', name: 'Ун', smSample: true, updatedAt: 'ORIG' },
};
async function seed() {
  await clearEmulator();
  await db.doc('taxonomy/supermarket').set({
    categories: PROD.categories, version: 9, updatedAt: 'T9', updatedBy: 'tool:sm_apply_attrs', departments: PROD.departments, departmentsVersion: 2,
  });
  for (const [id, d] of Object.entries(SEED_PRODUCTS)) await db.doc(`platform_products/${id}`).set(d);
  await db.doc('holiday_baskets/b1').set({ occasionId: 'birthday', items: [{ groupId: 'cake' }, { groupId: 'beef' }] });
}

async function main() {
  let backupFile;
  await seed();

  await check('E1 DRY RUN: чиқиш 0, ҳеч нарса ёзилмайди, нусха йўқ, --out файли BOMсиз ёзилади', async () => {
    const r = run('--out', OUT);
    assert.strictEqual(r.code, 0, r.out);
    assert.ok(r.out.includes('DRY RUN — hech narsa yozilmadi'), r.out);
    assert.ok(r.out.includes('Mahsulotlar (oziq-ovqat guruhlarida) körildi: 8; etim: 0; özgaradi: 7'), r.out);
    const t = await tax();
    assert.strictEqual(t.version, 9);
    assert.strictEqual(t.categories.length, 19);
    assert.strictEqual((await db.doc('taxonomy_history/supermarket_v10').get()).exists, false);
    assert.strictEqual((await prod('tea1')).smCategoryId, 'oil_spices');
    assert.deepStrictEqual(backups(), []);
    const buf = fs.readFileSync(OUT);
    assert.ok(!(buf[0] === 0xef && buf[1] === 0xbb), 'BOM йўқ');
    assert.ok(buf.toString('utf8').includes('REFILE -> milk_powder/dairy'));
  });

  await check('E2 версия қулфи: --expected-version йўқ ёки 8 — рад, ҳеч нарса ёзилмайди', async () => {
    for (const extra of [[], ['--expected-version', '8']]) {
      const r = run('--apply', ...extra);
      assert.notStrictEqual(r.code, 0, r.out);
      assert.ok(r.out.includes('--expected-version 9 kerak'), r.out);
    }
    assert.strictEqual((await tax()).version, 9);
    assert.deepStrictEqual(backups(), []);
  });

  await check('E3 APPLY v9→v10: таксономия + departments + history + 3 audit + маҳсулотлар + нусха', async () => {
    const r = run('--apply', '--expected-version', '9');
    assert.strictEqual(r.code, 0, r.out);
    const t = await tax();
    assert.strictEqual(t.version, 10);
    assert.strictEqual(t.updatedBy, 'tool:sm_food_restructure');
    assert.strictEqual(t.categories.length, 34);
    assert.strictEqual(t.categories.reduce((n, c) => n + c.groups.length, 0), 322);
    const food = t.departments.find((d) => d.id === 'food');
    assert.strictEqual(food.categoryIds.length, 24);
    assert.strictEqual(t.categories.find((c) => c.id === 'baby_care').groups.length, 7);
    assert.strictEqual(t.departmentsVersion, 3);
    assert.strictEqual(t.departmentsUpdatedBy, 'tool:sm_food_restructure');
    const h = (await db.doc('taxonomy_history/supermarket_v10').get()).data();
    assert.strictEqual(h.previousVersion, 9);
    assert.strictEqual(h.categories.length, 34);
    assert.strictEqual((await audits('supermarket_taxonomy_set')).length, 1);
    const a = (await audits('sm_food_restructure'))[0];
    assert.strictEqual(a.movedGroups.length, 28);
    assert.strictEqual(a.addedGroupIds.length, 153);
    assert.strictEqual(t.categories.find((c) => c.id === 'eggs').groups.map((g) => g.id).join(','), 'chicken_eggs,quail_eggs,eggs_other');
    assert.strictEqual(a.productMoves.length, 7);
    assert.strictEqual((await audits('supermarket_departments_set')).length, 1);
    const tea1 = await prod('tea1');
    assert.deepStrictEqual([tea1.smGroupId, tea1.smCategoryId], ['green_tea', 'tea_coffee']);
    assert.deepStrictEqual(tea1.smMigratedFrom, { smGroupId: 'green_tea', smCategoryId: 'oil_spices', by: 'tool:sm_food_restructure', taxonomyVersion: 10 });
    assert.ok(tea1.searchTokens.includes('кофе'), 'янги категория номи токенларда');
    assert.strictEqual((await prod('tea2')).searchTokens, undefined, 'searchTokens йўқ ҳужжатга қўшилмайди');
    assert.strictEqual((await prod('pasta1')).smCategoryId, 'flour_pasta');
    const q = await prod('21xt8VUf7yFrFVXOJLuB');
    assert.deepStrictEqual([q.smGroupId, q.smCategoryId], ['milk_powder', 'dairy']);
    const g = await prod('y5Csc75UxCAnn9zDRhAz');
    assert.deepStrictEqual([g.smGroupId, g.smCategoryId], ['dried_peas', 'legumes']);
    assert.strictEqual((await prod('oil1')).updatedAt, 'ORIG');
    assert.strictEqual((await prod('flour1')).smCategoryId, 'flour_pasta');
    assert.deepStrictEqual([(await prod('baby1')).smGroupId, (await prod('baby1')).smCategoryId], ['baby_food', 'kids_food']);
    assert.strictEqual(backups().length, 1);
    backupFile = path.join(BACKUP_DIR, backups()[0]);
    const b = JSON.parse(fs.readFileSync(backupFile, 'utf8'));
    assert.strictEqual(b.taxonomy.version, 9);
    assert.strictEqual(b.products.length, 7);
    assert.strictEqual(b.taxonomy.departmentsVersion, 2);
  });

  await check('E4 қайта ишга тушириш (v10): ÖZGARIŞ YÖQ, ёзилмайди, янги нусха йўқ', async () => {
    const r = run('--apply', '--expected-version', '10');
    assert.strictEqual(r.code, 0, r.out);
    assert.ok(r.out.includes('ÖZGARIŞ YÖQ'), r.out);
    assert.strictEqual((await tax()).version, 10);
    assert.strictEqual(backups().length, 1);
    assert.strictEqual((await audits('sm_food_restructure')).length, 1);
  });

  await check('E5 rollback версия қулфи: --expected-version 9 (жорий v10) — рад; dry-run — ёзмайди', async () => {
    const r = run('--rollback', backupFile, '--expected-version', '9', '--apply');
    assert.notStrictEqual(r.code, 0, r.out);
    assert.ok(r.out.includes('Versiya mos emas'), r.out);
    const d = run('--rollback', backupFile, '--expected-version', '10');
    assert.strictEqual(d.code, 0, d.out);
    assert.ok(d.out.includes('ROLLBACK DRY RUN — hech narsa yozilmadi'), d.out);
    assert.strictEqual((await tax()).version, 10);
  });

  await check('E6 rollback етим қўриқчиси: янги гуруҳда бегона маҳсулот бор — рад', async () => {
    await db.doc('platform_products/partner_x').set({ smGroupId: 'coffee', smCategoryId: 'tea_coffee', name: 'Кофе' });
    const r = run('--rollback', backupFile, '--expected-version', '10', '--apply');
    assert.notStrictEqual(r.code, 0, r.out);
    assert.ok(r.out.includes('ROLLBACK_WOULD_ORPHAN partner_x'), r.out);
    assert.strictEqual((await tax()).version, 10);
    await db.doc('platform_products/partner_x').delete();
  });

  await check('E7 ROLLBACK v10→v11: категориялар ва йўналишлар v9 мазмуни, маҳсулотлар қайтади, тарих + audit', async () => {
    const r = run('--rollback', backupFile, '--expected-version', '10', '--apply');
    assert.strictEqual(r.code, 0, r.out);
    const t = await tax();
    assert.strictEqual(t.version, 11);
    assert.deepStrictEqual(t.categories, PROD.categories);
    assert.deepStrictEqual(t.departments, PROD.departments);
    assert.strictEqual(t.departmentsVersion, 4);
    assert.strictEqual((await db.doc('taxonomy_history/supermarket_v11').get()).data().previousVersion, 10);
    for (const [id, d] of Object.entries(SEED_PRODUCTS)) {
      const p = await prod(id);
      assert.strictEqual(p.smGroupId, d.smGroupId, id);
      assert.strictEqual(p.smCategoryId, d.smCategoryId, id);
      assert.strictEqual(p.smMigratedFrom, undefined, id);
      assert.deepStrictEqual(p.searchTokens, d.searchTokens, id);
    }
    assert.strictEqual((await audits('sm_food_restructure_rollback')).length, 1);
    assert.strictEqual((await audits('supermarket_departments_set')).length, 2);
  });

  await check('E8 --keep-misfiled: «Қуриқ қаймоқ» preserves_pickles/canned, «горох» ўз гуруҳида (chickpea/legumes)', async () => {
    await seed();
    const r = run('--apply', '--expected-version', '9', '--keep-misfiled');
    assert.strictEqual(r.code, 0, r.out);
    const q = await prod('21xt8VUf7yFrFVXOJLuB');
    assert.deepStrictEqual([q.smGroupId, q.smCategoryId], ['preserves_pickles', 'canned']);
    const g = await prod('y5Csc75UxCAnn9zDRhAz');
    assert.deepStrictEqual([g.smGroupId, g.smCategoryId], ['chickpea', 'legumes']);
    assert.strictEqual((await tax()).version, 10);
  });

  await check('E9 таксономия ҳужжатида номаълум майдон — ёзилмайди (t.set уни ўчирарди)', async () => {
    await seed();
    await db.doc('taxonomy/supermarket').update({ someOtherField: 1 });
    const r = run('--apply', '--expected-version', '9');
    assert.notStrictEqual(r.code, 0, r.out);
    assert.ok(r.out.includes('UNKNOWN_DOC_FIELDS someOtherField'), r.out);
    assert.strictEqual((await tax()).version, 9);
  });

  fs.rmSync(BACKUP_DIR, { recursive: true, force: true });
  const pass = results.filter(Boolean).length;
  console.log(`\n${pass}/${results.length} passed`);
  process.exit(pass === results.length ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
