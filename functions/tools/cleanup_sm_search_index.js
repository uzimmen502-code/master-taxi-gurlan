/**
 * «AVA Супермаркет» таклифларининг ЭСКИ `search_index` ёзувларини ўчириш (эга 2026-12-15 «розиман»).
 *
 * Сабаб: `onSearchIndexPlatformProductWrite` энди СМ таклифини (`platform_products`, `smGroupId` бор —
 * `sm_catalog_version.isSmDoc`) индексламайди (`functions/index.js` `dropSmOfferSearchEntry`): бош қидирув СМ
 * гуруҳларини каталогдан ўзи кўрсатади, индекс ёзуви иккинчи нусха эди (Улгуржи экранига олиб борарди, устамасиз нарх).
 * Триггер эски ёзувни шу таклиф КЕЙИНГИ марта ёзилганда ўчиради; бу скрипт қолганларини бир марта тозалайди.
 *
 * Нишон: `search_index` `type == 'platform_product'` ёзувлари, манба ҳужжати (`platform_products/{sourceId}`) СМ
 * таклифи бўлса. Оддий AVA товари ва манбаси йўқ (етим) ёзувлар — ТЕГИЛМАЙДИ.
 *
 * Хавфсизлик (27, 28-банд):
 *   - DRY RUN — сукут: рўйхат ва саноқ, ҳеч нарса ёзилмайди.
 *   - `--apply`: аввал заҳира (`tools/backup/sm_search_index_cleanup_<вақт>.json`: ҳар ёзувнинг тўлиқ маълумоти),
 *     кейин 400 тадан батч ўчириш, якунда текширув (қолган ёзувлар сони = 0 бўлиши керак).
 *   - Қайтариш: `--rollback <backup.json> --apply` — ёзувлар тикланади (`updatedAt` = сервер вақти: илова кешидаги
 *     «ўзгарганлар» сўрови уларни қайта олсин).
 *   - Лойиҳа: эмулятор (`FIRESTORE_EMULATOR_HOST`) ёки АНИҚ `--project <id>` (ADC). Сукут лойиҳа йўқ.
 *
 *   node functions/tools/cleanup_sm_search_index.js --project <id>                      # DRY RUN
 *   node functions/tools/cleanup_sm_search_index.js --project <id> --apply
 *   node functions/tools/cleanup_sm_search_index.js --project <id> --rollback functions/tools/backup/<file>.json --apply
 */
'use strict';

const fs = require('fs');
const path = require('path');
const { isSmDoc } = require('../sm_catalog_version');

const BATCH = 400;
const GET_ALL_CHUNK = 300;
const INDEX = 'search_index';
const PRODUCTS = 'platform_products';
const TYPE = 'platform_product';

/** Firestore қийматини JSON заҳирага (Timestamp → {__ts: мс}); қолгани ўзгармайди. */
function toBackup(v) {
  if (v && typeof v.toMillis === 'function') return { __ts: v.toMillis() };
  if (Array.isArray(v)) return v.map(toBackup);
  if (v && typeof v === 'object') {
    const out = {};
    for (const k of Object.keys(v)) out[k] = toBackup(v[k]);
    return out;
  }
  return v;
}

/** Заҳирадан Firestore қийматига ({__ts} → Timestamp). */
function fromBackup(v, Timestamp) {
  if (Array.isArray(v)) return v.map((x) => fromBackup(x, Timestamp));
  if (v && typeof v === 'object') {
    if (Object.keys(v).length === 1 && Number.isFinite(v.__ts)) return Timestamp.fromMillis(v.__ts);
    const out = {};
    for (const k of Object.keys(v)) out[k] = fromBackup(v[k], Timestamp);
    return out;
  }
  return v;
}

/**
 * Режа (тест ишлатади): ўчириладиган индекс ёзувлари `[{id, sourceId, data}]` (`data` — заҳира шаклида).
 * Ўқиш: индексдаги `platform_product` ёзувлари + уларнинг манбалари (getAll, 300 тадан).
 */
async function plan(db) {
  const snap = await db.collection(INDEX).where('type', '==', TYPE).get();
  const entries = snap.docs.map((d) => ({ id: d.id, sourceId: String((d.data() || {}).sourceId || ''), data: d.data() || {} }))
    .filter((e) => e.sourceId);
  const out = [];
  for (let i = 0; i < entries.length; i += GET_ALL_CHUNK) {
    const chunk = entries.slice(i, i + GET_ALL_CHUNK);
    const srcs = await db.getAll(...chunk.map((e) => db.collection(PRODUCTS).doc(e.sourceId)));
    srcs.forEach((s, k) => {
      if (s.exists && isSmDoc(s.data())) out.push({ id: chunk[k].id, sourceId: chunk[k].sourceId, data: toBackup(chunk[k].data) });
    });
  }
  return { steps: out, scanned: snap.size };
}

/** Ўчириш (фақат режадаги ёзувлар) → ўчирилганлар сони. */
async function applyPlan(db, steps) {
  let done = 0;
  for (let i = 0; i < steps.length; i += BATCH) {
    const b = db.batch();
    for (const s of steps.slice(i, i + BATCH)) b.delete(db.collection(INDEX).doc(s.id));
    await b.commit();
    done += Math.min(BATCH, steps.length - i);
  }
  return done;
}

/** Текширув: режадаги ёзувлардан нечтаси ҳали бор (apply'дан кейин 0 бўлиши керак). */
async function verify(db, steps) {
  let left = 0;
  for (let i = 0; i < steps.length; i += GET_ALL_CHUNK) {
    const snaps = await db.getAll(...steps.slice(i, i + GET_ALL_CHUNK).map((s) => db.collection(INDEX).doc(s.id)));
    left += snaps.filter((s) => s.exists).length;
  }
  return left;
}

/** Қайтариш: заҳирадаги ёзувлар тикланади (`updatedAt` — сервер вақти). → тикланганлар сони. */
async function rollback(db, admin, steps) {
  const { Timestamp, FieldValue } = admin.firestore;
  let done = 0;
  for (let i = 0; i < steps.length; i += BATCH) {
    const b = db.batch();
    for (const s of steps.slice(i, i + BATCH)) {
      b.set(db.collection(INDEX).doc(s.id), { ...fromBackup(s.data, Timestamp), updatedAt: FieldValue.serverTimestamp() });
    }
    await b.commit();
    done += Math.min(BATCH, steps.length - i);
  }
  return done;
}

async function main() {
  const argv = process.argv.slice(2);
  const pi = argv.indexOf('--project');
  const project = pi >= 0 ? argv[pi + 1] : null;
  const apply = argv.includes('--apply');
  const ri = argv.indexOf('--rollback');
  const emulator = !!process.env.FIRESTORE_EMULATOR_HOST;
  if (!project && !emulator) {
    console.log('--project <id> shart (yoki FIRESTORE_EMULATOR_HOST). DRY RUN sukut, --apply - yozish.');
    process.exit(2);
  }
  const admin = require('firebase-admin');
  if (!admin.apps.length) admin.initializeApp({ projectId: project || process.env.GCLOUD_PROJECT || 'demo-sm-search-cleanup' });
  const db = admin.firestore();
  const target = emulator ? `emulator ${process.env.FIRESTORE_EMULATOR_HOST}` : `project ${project}`;

  if (ri >= 0) {
    const steps = JSON.parse(fs.readFileSync(argv[ri + 1], 'utf8'));
    console.log(`${apply ? 'APPLY' : 'DRY RUN'} rollback (${target}): ${steps.length} ta yozuv`);
    if (apply) console.log(`tiklandi: ${await rollback(db, admin, steps)}`);
    return;
  }

  const { steps, scanned } = await plan(db);
  console.log(`${apply ? 'APPLY' : 'DRY RUN'} (${target}): ${scanned} ta platform_product yozuvi, ${steps.length} tasi SM taklifiniki`);
  steps.slice(0, 20).forEach((s) => console.log(`  ${s.id}  «${String(s.data.title || '').slice(0, 60)}»`));
  if (!apply || steps.length === 0) return;
  const dir = path.join(__dirname, 'backup');
  fs.mkdirSync(dir, { recursive: true });
  const file = path.join(dir, `sm_search_index_cleanup_${new Date().toISOString().replace(/[:.]/g, '-')}.json`);
  fs.writeFileSync(file, JSON.stringify(steps, null, 1), 'utf8');
  console.log(`zaxira: ${file}`);
  console.log(`o'chirildi: ${await applyPlan(db, steps)}`);
  const left = await verify(db, steps);
  console.log(`tekshiruv: qolgan ${left} ta (0 bo'lishi kerak)`);
  if (left !== 0) process.exitCode = 1;
}

module.exports = { plan, applyPlan, verify, rollback, toBackup, fromBackup };

if (require.main === module) {
  main().catch((e) => { console.error(e); process.exit(1); });
}
