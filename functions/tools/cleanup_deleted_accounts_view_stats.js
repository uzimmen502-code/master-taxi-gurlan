#!/usr/bin/env node
/**
 * ЎЧИРИЛГАН ҲИСОБЛАРДАН ҚОЛГАН КЎРИШЛАР СТАТИСТИКАСИНИ ТОЗАЛАШ — бир марталик восита (эга 2026-12-18, C режасига).
 *
 * Нега: ҳисоб ўчиришга `delete_view_stats` қадами (account_deletion_content.js, b8e3755c) кейин қўшилди — ундан
 * ОЛДИН ўчирилган ҳисобларда `shop_stats/{ownerPhone}_{yyyymmdd}` (кунлик, майдон `ownerPhone`, shop_stats.js) ва
 * `shop_stats_total/{ownerPhone}` (daily_digest.js) қолган. Рақам бошқага берилса, янги эга эски сонларни кўрмасин.
 *
 * Ким «ўчирилган» — ҳисоб ўчириш оқимининг ЎЗ белгилари (tools/backfill_tutor_pii_deleted.js `decide` — шу ердан
 * чақирилади, нусха эмас): `account_deletions/{uid12}.status == 'DONE'` ВА `users/{uid12}`, `users/{uid9}` қобиқ
 * (`deleted: true`) ёки умуман йўқ. Қайта рўйхатдан ўтиб тирилган ҳисоб (`deleted` олинган) — ТЕГИЛМАЙДИ (санаб
 * кўрсатилади). Эга рақами — `account_deletions` ҳужжат ID си (12 хонали); қобиқдан кейин эски `users.phone`
 * сақланмайди — бундай эски рақамдаги статистика бу воситага кўринмайди (UNKNOWN, ҳисоботда).
 * Ўчириш мезони `delete_view_stats` билан бир хил: кунлик — `ownerPhone == uid12` (ҳамма кунлар), жами — ID = uid12;
 * тартиб ҳам бир хил: аввал кунлик, КЕЙИН жами (`accumulateViewTotals` жамини фақат манба кунлик ҳужжат бор бўлса ёзади).
 *
 * Режимлар (27, 28-банд):
 *   - `--project` берилмаса — ЭМУЛЯТОР (`FIRESTORE_EMULATOR_HOST`, йўқ бўлса 127.0.0.1:18080; лойиҳа demo-…).
 *   - `--project master-taxi-gurlan` — production (Admin SDK, ADC). Бошқа лойиҳа номи — рад.
 *   - `--dry-run` (СУКУТ): фақат ўқийди, фақат СОНЛАР чиқади (телефон йўқ).
 *   - `--apply`: аввал backup (NDJSON, ўчириладиган ҳужжатларнинг ТЎЛИҚ маълумоти — ёзувдан ОЛДИН, бутунлай):
 *     `functions/tools/backup/view_stats_cleanup_<project>_<ts>.ndjson` (ID ларда телефон → PII, commit ҚИЛМАНГ);
 *     кейин ≤ 400 тали batch'лар (фақат backup'даги ҳужжатлар), ҳар batch'да жараён; якунда текширув (ўчирилганлар
 *     қайта ўқилади + режа қайта тузилади → қолган = 0). Идемпотент: қайта юритилса режа бўш, backup ёзилмайди.
 *   - `--rollback <file> [--apply]`: backup'даги ҳужжатлар ҳозир ЙЎҚ бўлса асл маълумоти билан `create` (мавжудига
 *     тегилмайди). Сукут — DRY RUN.
 *
 *   node functions/tools/cleanup_deleted_accounts_view_stats.js                                   # эмулятор, DRY RUN
 *   node functions/tools/cleanup_deleted_accounts_view_stats.js --project master-taxi-gurlan      # prod, DRY RUN
 *   node functions/tools/cleanup_deleted_accounts_view_stats.js --project master-taxi-gurlan --apply
 *   node functions/tools/cleanup_deleted_accounts_view_stats.js --project master-taxi-gurlan --rollback <f> [--apply]
 * Production'да `--apply` ни ФАҚАТ эга C босқичида юритади.
 */
'use strict';

const fs = require('fs');
const path = require('path');
const { decide } = require('./backfill_tutor_pii_deleted');
const { encodeValue, decodeValue } = require('./backfill_liked_tv_clips');

const DAILY = 'shop_stats';
const TOTALS = 'shop_stats_total';
const DELETIONS = 'account_deletions';
const PAGE = 300; // account_deletions ва getAll саҳифаси
const BATCH = 400; // бир batch'да ≤ 400 ўчириш/тиклаш (`delete_view_stats` PAGE билан бир хил)
const PROD_PROJECT = 'master-taxi-gurlan';
const EMULATOR_PROJECT = 'demo-view-stats-cleanup';
const EMULATOR_DEFAULT_HOST = '127.0.0.1:18080'; // firebase.json emulators.firestore.port
const BACKUP_DIR = path.join(__dirname, 'backup');
const KIND = 'deleted_accounts_view_stats_cleanup';
const UID_RE = /^998\d{9}$/;

const d9Of = (id) => (UID_RE.test(id) ? id.slice(3) : '');
/** Хато матнида телефон чиқмасин: 7+ рақамли кетма-кетлик тўлиқ яширилади. */
const scrub = (e) => String((e && e.message) || e).replace(/\d{7,}/g, '***');

function parseArgs(argv) {
  const val = (flag) => {
    const i = argv.indexOf(flag);
    if (i < 0) return undefined;
    return argv[i + 1] && !argv[i + 1].startsWith('--') ? argv[i + 1] : '';
  };
  return {
    apply: argv.includes('--apply'), dryRun: argv.includes('--dry-run'),
    project: val('--project'), rollback: val('--rollback'),
  };
}

/**
 * Қаерга уланади (соф): `{ project, emulatorHost, production }`.
 * `--project` йўқ → эмулятор (demo-…); `master-taxi-gurlan` → production (эмулятор ўзгарувчиси бўлмаса); бошқа — рад.
 */
function resolveTarget(args, env = {}) {
  if (args.apply && args.dryRun) throw new Error('--apply va --dry-run birga emas');
  if (args.project === '') throw new Error('--project qiymati berilmadi');
  if (args.rollback === '') throw new Error('--rollback <backup.ndjson> fayli berilmadi');
  const project = args.project || EMULATOR_PROJECT;
  const demo = /^demo-[a-z0-9-]+$/.test(project);
  if (project !== PROD_PROJECT && !demo) throw new Error(`loyiha faqat ${PROD_PROJECT} yoki demo-* bo'lishi mumkin`);
  const emulatorHost = env.FIRESTORE_EMULATOR_HOST || (demo ? EMULATOR_DEFAULT_HOST : '');
  return { project, emulatorHost, production: !emulatorHost };
}

function initDb(target) {
  if (target.emulatorHost) process.env.FIRESTORE_EMULATOR_HOST = target.emulatorHost;
  const admin = require('firebase-admin');
  if (!admin.apps.length) {
    if (target.emulatorHost) admin.initializeApp({ projectId: target.project });
    else admin.initializeApp({ projectId: target.project, credential: admin.credential.applicationDefault() });
  }
  return { admin, db: admin.firestore() };
}

/** Эганинг кунлик ҳужжат ID лари (`ownerPhone == uid`, майдонсиз, ID бўйича саҳифалаб). */
async function dailyIdsOf(db, uid) {
  const ids = [];
  let last = null;
  for (;;) {
    let q = db.collection(DAILY).where('ownerPhone', '==', uid).select().orderBy('__name__').limit(BATCH);
    if (last) q = q.startAfter(last);
    const snap = await q.get();
    snap.docs.forEach((d) => ids.push(d.id));
    if (snap.size < BATCH) break;
    last = snap.docs[snap.docs.length - 1];
  }
  return ids;
}

/** Режа (фақат ўқийди): ҳар ўчирилган (тирилмаган) ҳисобнинг кунлик ID лари ва жами бор-йўқлиги. */
async function planViewStatsCleanup(db) {
  const out = { scannedDeletions: 0, skipped: { revived: 0, invalidId: 0 }, targets: [] };
  let last = null;
  for (;;) {
    let q = db.collection(DELETIONS).where('status', '==', 'DONE').select().orderBy('__name__').limit(PAGE);
    if (last) q = q.startAfter(last);
    const snap = await q.get();
    for (const del of snap.docs) {
      out.scannedDeletions += 1;
      const uid = del.id;
      if (!UID_RE.test(uid)) { out.skipped.invalidId += 1; continue; }
      const daily = await dailyIdsOf(db, uid);
      const total = (await db.collection(TOTALS).doc(uid).get()).exists;
      if (!daily.length && !total) continue;
      const userSnaps = await db.getAll(...[uid, d9Of(uid)].map((id) => db.collection('users').doc(id)));
      const r = decide({ users: userSnaps.map((s) => ({ exists: s.exists, data: s.data() })), profile: null, completedAtMs: 0 });
      if (!r.eligible) { out.skipped[r.reason] = (out.skipped[r.reason] || 0) + 1; continue; }
      out.targets.push({ uid, daily, total });
    }
    if (snap.size < PAGE) break;
    last = snap.docs[snap.docs.length - 1];
  }
  return out;
}

/** Фақат сонлар (телефон йўқ). */
function summarize(plan) {
  return {
    scannedDeletions: plan.scannedDeletions,
    accounts: plan.targets.length,
    daily: plan.targets.reduce((s, t) => s + t.daily.length, 0),
    totals: plan.targets.filter((t) => t.total).length,
    skipped: { ...plan.skipped },
  };
}

/**
 * Ижро: режа → backup (бутунлай, ёзувдан ОЛДИН) → backup'даги ҳужжатларни ўчириш (аввал кунлик, кейин жами,
 * ≤ BATCH) → текширув. Batch хатоси — тўхтайди (қайта юритиш хавфсиз: идемпотент).
 */
async function applyViewStatsCleanup(db, { project, backupDir = BACKUP_DIR, log = console.log, nowMs = Date.now() } = {}) {
  if (!project) throw new Error('project kerak (backup nomi va rollback tekshiruvi uchun)');
  const plan = await planViewStatsCleanup(db);
  const sum = summarize(plan);
  if (!plan.targets.length) {
    return { ...sum, deleted: { daily: 0, totals: 0 }, verifiedGone: 0, remaining: { daily: 0, totals: 0 }, backupFile: null };
  }
  const refs = [];
  for (const t of plan.targets) for (const id of t.daily) refs.push(db.collection(DAILY).doc(id));
  for (const t of plan.targets) if (t.total) refs.push(db.collection(TOTALS).doc(t.uid));

  // 1) Backup — ТЎЛИҚ маълумот, бутунлай ёзилгандан кейингина ўчириш бошланади (кодлаш хатоси → ҳеч нарса ўчмайди).
  const createdAt = new Date(nowMs).toISOString();
  const rows = [];
  for (let i = 0; i < refs.length; i += PAGE) {
    const snaps = await db.getAll(...refs.slice(i, i + PAGE));
    for (const s of snaps) {
      if (s.exists) rows.push({ col: s.ref.parent.id, id: s.id, data: encodeValue(s.data() || {}) });
    }
  }
  fs.mkdirSync(backupDir, { recursive: true });
  const backupFile = path.join(backupDir, `view_stats_cleanup_${project}_${createdAt.replace(/[:.]/g, '-')}.ndjson`);
  const lines = [JSON.stringify({ kind: KIND, project, createdAt }), ...rows.map((r) => JSON.stringify(r))];
  fs.writeFileSync(backupFile, `${lines.join('\n')}\n`, { encoding: 'utf8', mode: 0o600 });
  log(`  backup yozildi: ${rows.length} hujjat`);

  // 2) Ўчириш — фақат backup'даги ҳужжатлар; тартиб: кунлик, кейин жами.
  const toDelete = rows.map((r) => db.collection(r.col).doc(r.id));
  const deleted = { daily: 0, totals: 0 };
  for (let i = 0; i < toDelete.length; i += BATCH) {
    const part = toDelete.slice(i, i + BATCH);
    const b = db.batch();
    part.forEach((ref) => b.delete(ref));
    try {
      await b.commit();
    } catch (e) {
      log(`  batch ${i / BATCH + 1} XATO (bu batch o'chmadi; qayta ishga tushiring — idempotent): ${scrub(e)}`);
      throw new Error('VIEW_STATS_CLEANUP_BATCH_FAILED');
    }
    part.forEach((ref) => { if (ref.parent.id === DAILY) deleted.daily += 1; else deleted.totals += 1; });
    log(`  … o'chirildi ${i + part.length}/${toDelete.length} (kunlik=${deleted.daily}, jami=${deleted.totals})`);
  }

  // 3) Текширув: ўчирилганлар ҳозир йўқ + режа қайта тузилади (қолган = 0 кутилади).
  let verifiedGone = 0;
  for (let i = 0; i < toDelete.length; i += PAGE) {
    const snaps = await db.getAll(...toDelete.slice(i, i + PAGE));
    verifiedGone += snaps.filter((s) => !s.exists).length;
  }
  const after = summarize(await planViewStatsCleanup(db));
  return {
    ...sum, deleted, verifiedGone, remaining: { daily: after.daily, totals: after.totals }, backupFile,
  };
}

function readBackup(file, project) {
  const lines = fs.readFileSync(path.resolve(file), 'utf8').split('\n').filter((l) => l.trim());
  const head = JSON.parse(lines[0] || '{}');
  if (head.kind !== KIND || head.project !== project) throw new Error('Backup boshqa loyiha/vosita uchun');
  return lines.slice(1).map((l) => JSON.parse(l))
    .filter((r) => r && [DAILY, TOTALS].includes(r.col) && typeof r.id === 'string' && r.id && r.data);
}

/** Rollback: backup'даги ҳужжат ҳозир ЙЎҚ бўлса — асл маълумоти билан `create`; мавжудига тегилмайди. */
async function rollbackViewStatsCleanup(db, admin, { file, project, apply = false, log = console.log }) {
  const rows = readBackup(file, project);
  const missing = [];
  for (let i = 0; i < rows.length; i += PAGE) {
    const part = rows.slice(i, i + PAGE);
    const snaps = await db.getAll(...part.map((r) => db.collection(r.col).doc(r.id)));
    part.forEach((r, j) => { if (!snaps[j].exists) missing.push(r); });
  }
  log(`ROLLBACK ${apply ? 'APPLY' : 'DRY RUN'} — tiklanadi=${missing.length}, bor (tegilmaydi)=${rows.length - missing.length}`);
  if (!apply) return { planned: missing.length, existing: rows.length - missing.length, restored: 0 };
  const { Timestamp } = admin.firestore;
  let restored = 0;
  for (let i = 0; i < missing.length; i += BATCH) {
    const part = missing.slice(i, i + BATCH);
    const b = db.batch();
    part.forEach((r) => b.create(db.collection(r.col).doc(r.id), decodeValue(r.data, Timestamp)));
    try {
      await b.commit();
    } catch (e) {
      log(`  batch ${i / BATCH + 1} XATO (orada hujjat paydo bo'lgan bo'lishi mumkin; qayta ishga tushiring): ${scrub(e)}`);
      throw new Error('VIEW_STATS_ROLLBACK_BATCH_FAILED');
    }
    restored += part.length;
    log(`  … tiklandi ${restored}/${missing.length}`);
  }
  return { planned: missing.length, existing: rows.length - missing.length, restored };
}

async function main(argv = process.argv.slice(2), { env = process.env, log = console.log, backupDir = BACKUP_DIR } = {}) {
  const args = parseArgs(argv);
  const target = resolveTarget(args, env);
  const where = target.production ? 'PRODUCTION (Admin SDK, ADC)' : `emulator ${target.emulatorHost}`;
  const { db, admin } = initDb(target);
  if (args.rollback) {
    log(`loyiha ${target.project} | ${where}`);
    return rollbackViewStatsCleanup(db, admin, { file: args.rollback, project: target.project, apply: args.apply, log });
  }
  log(`${args.apply ? 'APPLY' : 'DRY RUN'} — loyiha ${target.project} | ${where}`);
  if (!args.apply) {
    const s = summarize(await planViewStatsCleanup(db));
    log(`DRY RUN (hech narsa o'zgarmadi): ${JSON.stringify(s)}`);
    log(`O'chiriladi: kunlik=${s.daily}, jami=${s.totals} (${s.accounts} hisob). Yozish: --apply`);
    return s;
  }
  const r = await applyViewStatsCleanup(db, { project: target.project, log, backupDir });
  log(`APPLY: ${JSON.stringify({ ...r, backupFile: undefined })}`);
  const want = r.deleted.daily + r.deleted.totals;
  log(`Tekshiruv: o'chgani tasdiqlandi ${r.verifiedGone}/${want}; qolgan kunlik=${r.remaining.daily}, jami=${r.remaining.totals}`);
  if (r.backupFile) {
    log(`Backup (MAXFIY — ID'larda telefon, commit QILMANG): ${r.backupFile}`);
    log(`ROLLBACK: node functions/tools/cleanup_deleted_accounts_view_stats.js --project ${target.project} --rollback "${r.backupFile}" --apply`);
  }
  if (r.verifiedGone !== want || r.remaining.daily || r.remaining.totals) process.exitCode = 1;
  return r;
}

if (require.main === module) {
  main().catch((e) => { console.error(scrub(e)); process.exit(1); });
}

module.exports = {
  parseArgs, resolveTarget, planViewStatsCleanup, summarize, applyViewStatsCleanup, rollbackViewStatsCleanup, main,
  DAILY, TOTALS, BATCH, KIND, PROD_PROJECT, EMULATOR_PROJECT,
};
