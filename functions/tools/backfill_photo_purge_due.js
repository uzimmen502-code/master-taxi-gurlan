/**
 * Муддати ўтган Аралаш эълонлари — расм тозалаш муддати (`photoPurgeDueAt`) ЭСКИ ҳужжатларга (эга 2026-12-07).
 *
 * Янги муддат тугашларида муддатни сервер ўзи ёзади (planExpiry / expirePendingTrips). Бу восита — deploy'дан ОЛДИН
 * муддати тугаган эълонлар учун (қоида ва қамров: functions/expired_photo_purge.js):
 *   - ҲАММАСИГА (тугаш вақти маълум/номаълум, 90 кундан олдин тугаганлари ҳам) → ишга туширилган вақт + 90 кун
 *     (эга 2026-12-07: эски эълонлар расми дарҳол ўчмасин — backfill'дан 3 ой ўтгач).
 * Фақат: қамровда (Аралаш), ҳали муддати ўтган ҳолатда, `photoPurgeDueAt` ҳам `photosPurgedAt` ҳам ЙЎҚ ҳужжатлар.
 * Ҳеч нарса ўчирмайди — фақат муддат белгисини ёзади.
 *
 * Хавфсизлик (27, 28-банд): DRY RUN — сукут; `--project` МАЖБУРИЙ. `--apply`: аввал backup JSON
 * (`functions/tools/backup/photo_purge_due_<project>_<ts>.json`), ≤400 тали commit'лар `lastUpdateTime` шарти билан
 * (орада ўзгарган ҳужжат ёзилмайди — қайта ишга туширинг), прогресс, якунда текширув.
 * Rollback: `--rollback <backup.json> [--apply]` — фақат қиймат айнан шу восита ёзгани бўлса `photoPurgeDueAt` олинади.
 *
 *   node functions/tools/backfill_photo_purge_due.js --project <id>                 # DRY RUN
 *   node functions/tools/backfill_photo_purge_due.js --project <id> --apply
 *   node functions/tools/backfill_photo_purge_due.js --project <id> --rollback <f> [--apply]
 *   Эмулятор: FIRESTORE_EMULATOR_HOST=127.0.0.1:<port> … --project demo-xxx. Admin SDK (ADC) керак.
 */
'use strict';

const fs = require('fs');
const path = require('path');
const purge = require('../expired_photo_purge');

const PAGE = 400;
const BACKUP_DIR = path.join(__dirname, 'backup');
const KIND = 'photo_purge_due_backfill';

function parseArgs(argv) {
  const val = (flag) => {
    const i = argv.indexOf(flag);
    if (i < 0) return undefined;
    return argv[i + 1] && !argv[i + 1].startsWith('--') ? argv[i + 1] : '';
  };
  return { apply: argv.includes('--apply'), project: val('--project'), rollback: val('--rollback') };
}

/** Соф: ҳужжатга ёзиладиган муддат (мс) ёки null (тегилмайди). */
function backfillDueMs(collection, d, runMs) {
  const x = d || {};
  if (!purge.photoPurgeEligible(collection, x) || !purge.isStillExpired(collection, x)) return null;
  if (x[purge.DUE] != null || x[purge.PURGED] != null) return null;
  // Эга 2026-12-07: ҲАММАСИГА ишга тушириш + 90 кун (тугаш вақтидан қатъи назар) — эски эълонлар дарҳол ўчмайди.
  return purge.dueAtMs(runMs);
}

function initDb(project) {
  const admin = require('firebase-admin');
  if (!admin.apps.length) {
    if (process.env.FIRESTORE_EMULATOR_HOST) admin.initializeApp({ projectId: project });
    else admin.initializeApp({ projectId: project, credential: admin.credential.applicationDefault() });
  }
  return { admin, db: admin.firestore() };
}

async function* scan(db, admin, collection) {
  let last = null;
  for (;;) {
    let q = collection === 'ads'
      ? db.collection('ads').where('type', '==', 'cheap_product').where('status', '==', 'inactive')
      : db.collection('tv_shop_items').where('status', '==', 'expired');
    q = q.orderBy(admin.firestore.FieldPath.documentId()).limit(PAGE);
    if (last) q = q.startAfter(last);
    const snap = await q.get();
    for (const doc of snap.docs) yield doc;
    if (snap.size < PAGE) break;
    last = snap.docs[snap.docs.length - 1];
  }
}

async function commitInChunks(db, admin, writes, label) {
  let done = 0;
  let failedChunks = 0;
  for (let i = 0; i < writes.length; i += PAGE) {
    const chunk = writes.slice(i, i + PAGE);
    const batch = db.batch();
    for (const w of chunk) {
      const value = w.dueMs == null ? admin.firestore.FieldValue.delete() : admin.firestore.Timestamp.fromMillis(w.dueMs);
      batch.update(db.collection(w.collection).doc(w.id), { [purge.DUE]: value }, { lastUpdateTime: w.updateTime });
    }
    try {
      await batch.commit();
      done += chunk.length;
    } catch (e) {
      failedChunks += 1;
      console.error(`  ${label}: chunk ${i / PAGE + 1} XATO (hech narsa yozilmadi, qayta ishga tushiring): ${e.message || e}`);
    }
    console.log(`  ${label}: ${done}/${writes.length}`);
  }
  return { done, failedChunks };
}

async function readDue(db, collection, ids) {
  const out = [];
  for (let i = 0; i < ids.length; i += 100) {
    const snaps = await db.getAll(...ids.slice(i, i + 100).map((id) => db.collection(collection).doc(id)));
    for (const s of snaps) {
      out.push({ id: s.id, exists: s.exists, updateTime: s.exists ? s.updateTime : null,
        dueMs: s.exists ? purge.millisOf((s.data() || {})[purge.DUE]) : null });
    }
  }
  return out;
}

async function backfill(db, admin, args) {
  const runMs = Date.now();
  console.log(`${args.apply ? 'APPLY' : 'DRY RUN'} — loyiha ${args.project}; hammasiga muddat → ${new Date(purge.dueAtMs(runMs)).toISOString()}`);
  const plan = [];
  for (const collection of purge.COLLECTIONS) {
    let scanned = 0;
    let known = 0;
    let unknown = 0;
    let over90 = 0;
    for await (const doc of scan(db, admin, collection)) {
      scanned += 1;
      const d = doc.data() || {};
      const dueMs = backfillDueMs(collection, d, runMs);
      if (dueMs == null) continue;
      const exp = purge.expiryMsOf(collection, d);
      if (exp == null) unknown += 1; else known += 1;
      if (exp != null && purge.dueAtMs(exp) <= runMs) over90 += 1;
      plan.push({ collection, id: doc.id, updateTime: doc.updateTime, dueMs });
    }
    console.log(`  ${collection}: ko'rildi=${scanned}, yoziladi=${known + unknown} (tugash ma'lum=${known}, noma'lum=${unknown}; 90 kundan oldin tugagan=${over90} — ular ham faqat +90 kundan keyin)`);
  }
  if (!args.apply) { console.log(`DRY RUN — jami ${plan.length} ta. Yozish: --apply`); return { planned: plan.length }; }
  if (!plan.length) { console.log('Yoziladigan hujjat yo\'q.'); return { planned: 0, done: 0 }; }
  fs.mkdirSync(BACKUP_DIR, { recursive: true });
  const file = path.join(BACKUP_DIR, `photo_purge_due_${args.project}_${new Date(runMs).toISOString().replace(/[:.]/g, '-')}.json`);
  fs.writeFileSync(file, JSON.stringify({
    kind: KIND, project: args.project, createdAt: new Date(runMs).toISOString(),
    docs: plan.map((p) => ({ collection: p.collection, id: p.id, dueMs: p.dueMs })),
  }, null, 1));
  console.log(`Backup: ${file}`);
  const res = await commitInChunks(db, admin, plan, 'yozildi');
  let verified = 0;
  for (const collection of purge.COLLECTIONS) {
    const mine = plan.filter((p) => p.collection === collection);
    const got = await readDue(db, collection, mine.map((p) => p.id));
    verified += got.filter((g, i) => g.exists && g.dueMs === mine[i].dueMs).length;
  }
  console.log(`Natija: yozildi=${res.done}/${plan.length}, tekshiruv=${verified}, xato chunk=${res.failedChunks}`);
  console.log(`ROLLBACK: node functions/tools/backfill_photo_purge_due.js --project ${args.project} --rollback "${file}" --apply`);
  if (res.failedChunks) process.exitCode = 1;
  return { planned: plan.length, done: res.done, verified, backup: file };
}

async function rollback(db, admin, args) {
  const bk = JSON.parse(fs.readFileSync(path.resolve(args.rollback), 'utf8'));
  if (bk.kind !== KIND || bk.project !== args.project) throw new Error('Backup boshqa loyiha/tur uchun');
  const writes = [];
  for (const collection of purge.COLLECTIONS) {
    const mine = bk.docs.filter((d) => d.collection === collection);
    const got = await readDue(db, collection, mine.map((d) => d.id));
    got.forEach((g, i) => {
      if (g.exists && g.dueMs === mine[i].dueMs) writes.push({ collection, id: g.id, updateTime: g.updateTime, dueMs: null });
    });
  }
  console.log(`ROLLBACK ${args.apply ? 'APPLY' : 'DRY RUN'} — qaytariladi=${writes.length}, o'tkazildi (keyin o'zgargan/yo'q)=${bk.docs.length - writes.length}`);
  if (!args.apply) return { planned: writes.length };
  const res = await commitInChunks(db, admin, writes, 'qaytarildi');
  if (res.failedChunks) process.exitCode = 1;
  return { planned: writes.length, done: res.done };
}

async function main(argv = process.argv.slice(2)) {
  const args = parseArgs(argv);
  if (!args.project) throw new Error('--project <id> majburiy');
  if (args.rollback === '') throw new Error('--rollback <backup.json> fayli berilmadi');
  const { db, admin } = initDb(args.project);
  return args.rollback ? rollback(db, admin, args) : backfill(db, admin, args);
}

if (require.main === module) {
  main().catch((e) => { console.error(e.message || e); process.exit(1); });
}

module.exports = { parseArgs, backfillDueMs, main };
