/**
 * Онлайн дўкон қидируви — МАВЖУД ҳужжатларни индексга тушириш (2026-10-25, 4-босқич; `functions/shop_search_index.js`).
 *
 * Мантиқ ТРИГГЕРДА (бир манба): скрипт ҳужжатга фақат шундай ёзув қиладики, deploy қилинган триггер уни индекслайди:
 *   • `tv_shops`, `businesses` — `searchIndexedAt` (бир майдон; бошқа майдонга тегилмайди).
 *
 * `tv_shop_items` — ТЕГИЛМАЙДИ (AVA-004, аудит 2026-12-06, эга «тузат»). Аввал скрипт маҳсулотга `searchTokens`ни
 *   `shop_search_index.shopItemTokens` (индекс қоидаси) билан ёзарди. Бу майдоннинг ягона эгаси —
 *   onShopItemSearchTokens (`market_search_tokens`: префиксли бозор токенлари; 90bd0605 дан кейин индекс триггери
 *   ҳам унга ёзмайди). Бегона қоида билан ёзув ҳар маҳсулотда эга триггерини уйғотиб қайта ёздирарди (камида 2×
 *   ёзув, орада мижоз бозор қидируви бузилади), dry-run эса ҳар доим ҳамма маҳсулотни «фарқли» кўрсатарди; эски
 *   индекс триггери live бўлса — 11-16..12-05 даги чексиз айланишни қайта ёқарди.
 *   Маҳсулот `searchTokens` тўлдириш — фақат `tools/backfill_search_tokens.js` (эга триггери билан БИР ХИЛ функция,
 *   фақат йўқ/фарқли ҳужжатлар). Унинг ҳар ёзуви onSearchIndexShopItemWrite'ни уйғотади — маҳсулот индекси шу йўл
 *   билан янгиланади (индекс триггери маҳсулот ҳужжатига ёзмайди).
 *   Эски заҳирадаги `tv_shop_items` қадамлари `--rollback`да ҳам ўтказиб юборилади (саноғи чиқади).
 *
 * Хавфсизлик (27, 28-банд):
 *   - DRY RUN — стандарт: ҳужжатлар рўйхати ва нима ёзилиши, ҳеч нарса ёзилмайди.
 *   - `--apply`: ёзишдан ОЛДИН заҳира (`tools/backup/shop_search_backfill_<vaqt>.json`: ҳар ҳужжатнинг аввалги
 *     `searchIndexedAt` қиймати), 400 тадан батч, якунда саноқ.
 *   - Қайтариш: `--rollback <backup.json> --apply` — аввалги қийматлар тикланади (йўқ бўлгани ўчирилади); индекс
 *     ёзувлари триггер орқали шунга мос янгиланади.
 *
 *   node functions/tools/backfill_shop_search_index.js            # dry run
 *   node functions/tools/backfill_shop_search_index.js --apply
 *   node functions/tools/backfill_shop_search_index.js --only businesses           # фақат бизнес объектлари (dry run)
 *   node functions/tools/backfill_shop_search_index.js --rollback functions/tools/backup/<file>.json --apply
 */
'use strict';

const fs = require('fs');
const path = require('path');

const BATCH = 400;

/** Скрипт ёзадиган тўпламлар. `tv_shop_items` — йўқ (юқоридаги AVA-004 изоҳи). */
const COLS = Object.freeze(['tv_shops', 'businesses']);
const ITEMS_TOOL_HINT = "tv_shop_items.searchTokens: node functions/tools/backfill_search_tokens.js --project <id> --collection tv_shop_items";

/**
 * Режа (тест ишлатади): қайси ҳужжатга нима ёзилади. [only] — фақат шу тўпламлар (масалан S6 2026-11-03:
 * `--only businesses` — бизнес объектлари индекси янги тур матни билан қайта ёзилади, бошқасига тегилмайди).
 * `COLS`дан ташқари тўплам (жумладан `tv_shop_items`) ўқилмайди ҳам, режага ҳам кирмайди.
 */
async function plan(db, { only = COLS } = {}) {
  const out = [];
  for (const col of COLS.filter((c) => only.includes(c))) {
    const snap = await db.collection(col).get();
    snap.docs.forEach((d) => {
      const x = d.data() || {};
      out.push({ col, id: d.id, field: 'searchIndexedAt', before: x.searchIndexedAt === undefined ? null : x.searchIndexedAt, value: '__server_time__' });
    });
  }
  return out;
}

async function applyPlan(db, admin, steps) {
  const { FieldValue } = admin.firestore;
  // Қўлда тузилган режа ҳам `COLS`дан ташқарига ёзмасин (бирорта ҳам ёзув юборилмайди).
  const foreign = steps.find((s) => !COLS.includes(s.col));
  if (foreign) throw new Error(`${foreign.col} bu vosita yozmaydi. ${ITEMS_TOOL_HINT}`);
  let written = 0;
  for (let i = 0; i < steps.length; i += BATCH) {
    const batch = db.batch();
    steps.slice(i, i + BATCH).forEach((s) => {
      const v = s.value === '__server_time__' ? FieldValue.serverTimestamp() : s.value;
      batch.update(db.collection(s.col).doc(s.id), { [s.field]: v });
    });
    await batch.commit();
    written += Math.min(BATCH, steps.length - i);
  }
  return written;
}

/**
 * Қайтариш режаси: фақат `COLS` қадамлари. Эски заҳирадаги `tv_shop_items` (`searchTokens`) қадамлари ташланади —
 * бу майдон эга триггерники, уни «аввалги қиймат»га қайтариш бегона ёзув бўларди.
 * @returns {{steps: object[], skipped: number}}
 */
function rollbackPlan(steps) {
  const kept = steps.filter((s) => COLS.includes(s.col));
  return { steps: kept, skipped: steps.length - kept.length };
}

async function rollback(db, admin, allSteps) {
  const { FieldValue } = admin.firestore;
  const { steps } = rollbackPlan(allSteps);
  let written = 0;
  for (let i = 0; i < steps.length; i += BATCH) {
    const batch = db.batch();
    steps.slice(i, i + BATCH).forEach((s) => {
      batch.update(db.collection(s.col).doc(s.id), { [s.field]: s.before === null ? FieldValue.delete() : s.before });
    });
    await batch.commit();
    written += Math.min(BATCH, steps.length - i);
  }
  return written;
}

async function main() {
  const admin = require('firebase-admin');
  if (!admin.apps.length) {
    if (process.env.FIRESTORE_EMULATOR_HOST) {
      admin.initializeApp({ projectId: process.env.GCLOUD_PROJECT || 'demo-backfill' });
    } else {
      admin.initializeApp({ credential: admin.credential.cert(require(path.join(__dirname, '..', 'service-account.json'))) });
    }
  }
  const db = admin.firestore();
  const apply = process.argv.includes('--apply');
  const rbIdx = process.argv.indexOf('--rollback');
  if (rbIdx > 0) {
    const steps = JSON.parse(fs.readFileSync(process.argv[rbIdx + 1], 'utf8'));
    const rb = rollbackPlan(steps);
    console.log(`${apply ? 'APPLY' : 'DRY RUN'} rollback: ${rb.steps.length} ta hujjat`
      + (rb.skipped ? ` (tv_shop_items: ${rb.skipped} ta o'tkazib yuborildi - searchTokens egasi trigger)` : ''));
    if (apply) console.log(`tiklandi: ${await rollback(db, admin, steps)}`);
    return;
  }
  const onlyIdx = process.argv.indexOf('--only');
  const onlyRaw = onlyIdx > 0 ? String(process.argv[onlyIdx + 1] || '').split(',') : [];
  if (onlyRaw.includes('tv_shop_items')) throw new Error(`--only tv_shop_items endi yo'q. ${ITEMS_TOOL_HINT}`);
  const only = onlyIdx > 0 ? onlyRaw.filter((c) => COLS.includes(c)) : COLS;
  if (!only.length) throw new Error(`--only: ${COLS.join('|')} (vergul bilan)`);
  const steps = await plan(db, { only });
  const by = steps.reduce((m, s) => ({ ...m, [s.col]: (m[s.col] || 0) + 1 }), {});
  console.log(`${apply ? 'APPLY' : 'DRY RUN'} backfill: ${steps.length} ta hujjat ${JSON.stringify(by)}`);
  steps.slice(0, 20).forEach((s) => console.log(`  ${s.col}/${s.id.replace(/\d{5}(\d{4})/, '*****$1')} ${s.field}`));
  if (!apply || steps.length === 0) return;
  const dir = path.join(__dirname, 'backup');
  fs.mkdirSync(dir, { recursive: true });
  const file = path.join(dir, `shop_search_backfill_${new Date().toISOString().replace(/[:.]/g, '-')}.json`);
  fs.writeFileSync(file, JSON.stringify(steps, null, 1), 'utf8');
  console.log(`zaxira: ${file}`);
  console.log(`yozildi: ${await applyPlan(db, admin, steps)}`);
}

module.exports = { plan, applyPlan, rollback, rollbackPlan, COLS };

if (require.main === module) {
  main().catch((e) => { console.error(e); process.exit(1); });
}
