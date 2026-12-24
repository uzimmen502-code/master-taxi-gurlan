/**
 * FamilyLinks → шажара миграцияси (S1 §12; эга 2026-12-24 «розиман», «ҳа, албатта бошла»; K12). Ядро —
 * `tree_fl_place.js` (`placeFamilyLinkInTree`, FamilyLinks respond() hook'и билан БИР ХИЛ).
 *
 * Хавфсизлик (27, 28-банд; SYSTEM GUARD 3.3): `--project` МАЖБУРИЙ; сукут — DRY RUN (ҲЕЧ НАРСА ёзилмайди: шажара ҳам
 *   яратилмайди). `--apply` production'да фақат `--confirm-production <project>` билан (C босқичи рухсати, DRY RUN
 *   ҳисоботини эга кўргандан кейин). `--count` ва DRY RUN ҳам production'ни ЎҚИЙДИ — улар учун ҳам C рухсати керак.
 *   Бонус БЕРИЛМАЙДИ (FamilyLinks'да берилган).
 *   Backup (ёзувдан ОЛДИН, NDJSON): functions/tools/backup/fl2tree_<project>_<runId>.ndjson — тегиладиган ҳужжатларнинг
 *   тўлиқ before-image'и (телефонлар бор → commit ҚИЛИНМАЙДИ; backup/ gitignore'да). Прогресс:
 *   functions/tools/backup/fl2tree_<project>.progress.json (`runId`, охирги pairKey); `--resume` — давом. Консолда
 *   телефон — фақат охирги 4 рақам.
 *
 *   node functions/tools/migrate_family_links_to_tree.js --project <id> --count
 *   node functions/tools/migrate_family_links_to_tree.js --project <id>                       # DRY RUN режа ҳисоботи
 *   node functions/tools/migrate_family_links_to_tree.js --project <id> --apply [--resume] [--limit N] [--pair <pairKey>]
 *   node functions/tools/migrate_family_links_to_tree.js --project <id> --verify [--run <runId>]
 *   node functions/tools/migrate_family_links_to_tree.js --project <id> --rollback-run <runId> [--apply]
 *   node functions/tools/migrate_family_links_to_tree.js --project <id> --restore <backup.ndjson> [--apply]
 *     (--restore — фақат --rollback-run'дан КЕЙИН: claim ҳали accepted/claiming бўлса рад этилади — before-image тўлиқ эмас)
 *   Эмулятор: FIRESTORE_EMULATOR_HOST=127.0.0.1:<p> … --project demo-xxx. Production — раҳбарнинг ADC'си
 *   (service-account файли ИШЛАТИЛМАЙДИ).
 */
'use strict';

const fs = require('fs');
const path = require('path');

const PAGE = 300;
const BACKUP_DIR = path.join(__dirname, 'backup');
const tail4 = (v) => `***${String(v || '').replace(/\D/g, '').slice(-4)}`;
const maskPair = (k) => String(k || '').split('_').map(tail4).join('_');

function parseArgs(argv) {
  const val = (flag) => {
    const i = argv.indexOf(flag);
    if (i < 0) return undefined;
    return argv[i + 1] && !argv[i + 1].startsWith('--') ? argv[i + 1] : '';
  };
  const limit = Number(val('--limit'));
  return {
    project: val('--project'), apply: argv.includes('--apply'), resume: argv.includes('--resume'), count: argv.includes('--count'),
    verify: argv.includes('--verify'), run: val('--run'), rollbackRun: val('--rollback-run'), restore: val('--restore'),
    pair: val('--pair'), confirmProduction: val('--confirm-production'),
    limit: Number.isSafeInteger(limit) && limit > 0 ? limit : null,
  };
}

/// index.js'даги `canonicalUid` / `isUserProfileReady` билан бир хил (восита index.js'ни юкламайди — ҳамма функциялар
/// рўйхатдан ўтмасин).
function canonicalUid(v) {
  const d = String(v || '').replace(/\D/g, '');
  return d.length === 9 ? `998${d}` : d;
}
function isUserProfileReady(data) {
  return !!data && String(data.name || data.fullName || '').trim().length >= 2;
}

/// Ядро боғлиқликлари (эмулятор ёки ADC).
function makeDeps(project, { admin: adminIn = null } = {}) {
  const admin = adminIn || require('firebase-admin');
  const functions = require('firebase-functions');
  if (!admin.apps.length) {
    if (process.env.FIRESTORE_EMULATOR_HOST) admin.initializeApp({ projectId: project });
    else admin.initializeApp({ projectId: project, credential: admin.credential.applicationDefault() });
  }
  const db = admin.firestore();
  const phoneGate = require('../phone_verification').makePhoneVerification({ db, admin, functions, canonicalUid });
  const core = require('../tree_core').makeTreeCore({ db, admin, functions, canonicalUid, isUserProfileReady, phoneGate });
  return { admin, db, core };
}

/// Timestamp → `{__ts: ms}` (NDJSON) ва тескариси.
function encodeValue(v) {
  if (v && typeof v === 'object' && typeof v.toMillis === 'function' && typeof v.seconds === 'number') return { __ts: v.toMillis() };
  if (Array.isArray(v)) return v.map(encodeValue);
  if (v && typeof v === 'object') return Object.fromEntries(Object.entries(v).map(([k, x]) => [k, encodeValue(x)]));
  return v;
}
function decodeValue(v, admin) {
  if (v && typeof v === 'object' && !Array.isArray(v) && Object.keys(v).length === 1 && typeof v.__ts === 'number') {
    return admin.firestore.Timestamp.fromMillis(v.__ts);
  }
  if (Array.isArray(v)) return v.map((x) => decodeValue(x, admin));
  if (v && typeof v === 'object') return Object.fromEntries(Object.entries(v).map(([k, x]) => [k, decodeValue(x, admin)]));
  return v;
}

/// `--count` (§12): фақат санаш (count()) — ёзув йўқ.
async function runCount({ db }) {
  const c = async (q) => Number(((await q.count().get()).data() || {}).count) || 0;
  return {
    treePersons: await c(db.collection('tree_persons')),
    activeFamilyLinks: await c(db.collection('family_links').where('status', '==', 'active')),
    pendingTreeInvites: await c(db.collection('tree_link_invites').where('status', '==', 'pending')),
    phoneVerifiedUsers: await c(db.collection('users').where('phoneVerified', '==', true)),
  };
}

/// Фаол жуфтлар pairKey тартибида (бўлаклаб). [after] — давом (--resume).
async function* activePairs({ db, admin }, { after = '', pair = '' } = {}) {
  if (pair) { yield pair; return; }
  let last = after;
  for (;;) {
    let q = db.collection('family_links').where('status', '==', 'active').orderBy(admin.firestore.FieldPath.documentId()).limit(PAGE);
    if (last) q = q.startAfter(last);
    const s = await q.get();
    if (s.empty) return;
    for (const d of s.docs) yield d.id;
    last = s.docs[s.docs.length - 1].id;
  }
}

/// DRY RUN ёки --apply. Қайтаради: { runId, total, byClass, byStatus, rows }.
async function runPlace(deps, args, log = () => {}) {
  const { core } = deps;
  const prefix = `fl2tree_${args.project}`;
  const progressFile = path.join(BACKUP_DIR, `${prefix}.progress.json`);
  let runId = `r${Date.now().toString(36)}`;
  let after = '';
  if (args.apply && args.resume && fs.existsSync(progressFile)) {
    const p = JSON.parse(fs.readFileSync(progressFile, 'utf8'));
    runId = p.runId || runId;
    after = p.lastPairKey || '';
  }
  let backupFile = '';
  const onBackup = args.apply ? async (rows) => {
    if (!backupFile) {
      fs.mkdirSync(BACKUP_DIR, { recursive: true });
      backupFile = path.join(BACKUP_DIR, `${prefix}_${runId}.ndjson`);
    }
    fs.appendFileSync(backupFile, rows.map((r) => JSON.stringify({ path: r.path, exists: r.exists, data: encodeValue(r.data) })).join('\n') + '\n');
  } : null;
  const out = { runId, apply: !!args.apply, total: 0, byClass: {}, byStatus: {}, rows: [] };
  for await (const pairKey of activePairs(deps, { after, pair: args.pair })) {
    if (args.limit && out.total >= args.limit) break;
    out.total += 1;
    let r;
    try {
      r = await core.placeFamilyLinkInTree(pairKey, { apply: !!args.apply, runId, onBackup });
    } catch (e) {
      r = { pairKey, status: 'error', cls: 'ERROR', code: String((e && e.details && e.details.code) || 'EXCEPTION') };
    }
    out.byClass[r.cls] = (out.byClass[r.cls] || 0) + 1;
    out.byStatus[r.status] = (out.byStatus[r.status] || 0) + 1;
    out.rows.push({ pairKey, status: r.status, cls: r.cls, code: r.code || '' });
    log({ pair: maskPair(pairKey), status: r.status, cls: r.cls, code: r.code || '' });
    if (args.apply && !args.pair) {
      fs.mkdirSync(BACKUP_DIR, { recursive: true });
      fs.writeFileSync(progressFile, JSON.stringify({ runId, lastPairKey: pairKey }));
    }
  }
  out.backupFile = backupFile;
  return out;
}

/// `--verify`: жойлаштирилган жуфтлар (ихтиёрий — фақат [run]).
async function runVerify(deps, args, log = () => {}) {
  const { db, core } = deps;
  let q = db.collection('family_links').where('treePlacement.status', '==', 'placed');
  if (args.run) q = q.where('treePlacement.runId', '==', args.run);
  const s = await q.get();
  const out = { checked: 0, bad: 0, rows: [], stuckClaims: 0 };
  // Аудит F2: осилиб қолган claim'лар (`claiming`, TREE_CLAIM_STALE_MS'дан эски) — рўйхат (janitor давом эттиради).
  const stuck = await core.stuckClaims();
  out.stuckClaims = stuck.length;
  for (const d of stuck) log({ stuckClaim: d.id.slice(0, 6), channel: (d.data() || {}).channel || '', step: ((d.data() || {}).claim || {}).step || 0 });
  for (const d of s.docs) {
    const v = await core.verifyPair(d.id);
    out.checked += 1;
    if (!v.ok) { out.bad += 1; out.rows.push(v); log({ pair: maskPair(d.id), issues: v.issues }); }
  }
  return out;
}

/// `--rollback-run <runId>`: шу юриш жойлаштирган жуфтлар (DRY — рўйхат).
async function runRollback(deps, args, log = () => {}) {
  const { db, core } = deps;
  const s = await db.collection('family_links').where('treePlacement.runId', '==', args.rollbackRun).get();
  const out = { pairs: s.size, rolledBack: 0, conflicts: 0, rows: [] };
  for (const d of s.docs) {
    // Аудит F6: узилган (`in_progress`) ва ярим бажарилган (`conflict` + historyIds) жуфтлар ҳам қайтарилади.
    const tp = (d.data() || {}).treePlacement || {};
    if (!(tp.status === 'placed' || ((tp.status === 'in_progress' || tp.status === 'conflict') && (tp.historyIds || []).length))) continue;
    const r = await core.rollbackPair(d.id, { apply: !!args.apply });
    if (r.status === 'rolled_back') out.rolledBack += 1;
    if (r.status === 'conflict') out.conflicts += 1;
    out.rows.push(r);
    log({ pair: maskPair(d.id), status: r.status, code: r.code || '' });
  }
  return out;
}

/// `--restore <file>` (охирги чора): хом before-image'лар қайта ёзилади (йўқ эди — ўчирилади). DRY — сони.
async function runRestore(deps, args, log = () => {}) {
  const { db, admin } = deps;
  const lines = fs.readFileSync(args.restore, 'utf8').split('\n').filter(Boolean).map((l) => JSON.parse(l));
  const first = new Map();
  for (const r of lines) if (!first.has(r.path)) first.set(r.path, r); // биринчи (энг эски) нусха
  // Аудит F7 (fixer 2026-12-24): before-image фақат ~10 ҳужжат (claim кўчирган бутун оила, ҳаволалар, redirect'лар,
  // «Мен» ёзуви X'да — йўқ). Claim ҳали `accepted`/`claiming` бўлса хом тиклаш ярим ҳолат беради (икки isSelf, ярим
  // кўчган оила) — РАД: аввал `--rollback-run <runId> --apply`, кейин `--restore` (фақат қолган қолдиқлар учун).
  const pairs = [...first.keys()].filter((p) => p.startsWith('family_links/')).map((p) => p.split('/')[1]);
  const snaps = pairs.length ? await db.getAll(...pairs.map((k) => db.collection('tree_link_invites').doc(`fl_${k}`))) : [];
  const blocked = snaps.filter((x) => x.exists && ['accepted', 'claiming'].includes((x.data() || {}).status)).length;
  if (blocked) {
    log({ restore: 'blocked', reason: 'CLAIM_ACTIVE_ROLLBACK_FIRST', pairs: blocked });
    return { docs: first.size, applied: 0, blocked };
  }
  if (!args.apply) return { docs: first.size, applied: 0, blocked: 0 };
  let applied = 0;
  for (const r of first.values()) {
    const ref = db.doc(r.path);
    if (r.exists) await ref.set(decodeValue(r.data, admin));
    else await ref.delete();
    applied += 1;
  }
  log({ restored: applied });
  return { docs: first.size, applied, blocked: 0 };
}

async function main() {
  const args = parseArgs(process.argv.slice(2));
  if (!args.project) throw new Error('--project majburiy');
  const emulator = !!process.env.FIRESTORE_EMULATOR_HOST;
  const writes = args.apply && (args.rollbackRun || args.restore || (!args.count && !args.verify));
  if (writes && !emulator && args.confirmProduction !== args.project) {
    throw new Error('PRODUCTION --apply: C bosqichi ruxsati va --confirm-production <project> kerak');
  }
  const deps = makeDeps(args.project);
  const log = (o) => console.log(JSON.stringify(o));
  console.log(`${args.apply ? 'APPLY' : 'DRY RUN'} — loyiha ${args.project} | ${emulator ? `emulator ${process.env.FIRESTORE_EMULATOR_HOST}` : 'PRODUCTION (Admin SDK, ADC)'}`);
  if (args.count) { log(await runCount(deps)); return; }
  if (args.verify) { const v = await runVerify(deps, args, log); log({ checked: v.checked, bad: v.bad, stuckClaims: v.stuckClaims }); return; }
  if (args.rollbackRun) { const r = await runRollback(deps, args, log); log({ ...r, rows: undefined }); return; }
  if (args.restore) { log(await runRestore(deps, args, log)); return; }
  const r = await runPlace(deps, args, log);
  log({ runId: r.runId, apply: r.apply, total: r.total, byClass: r.byClass, byStatus: r.byStatus, backupFile: r.backupFile || '' });
}

if (require.main === module) {
  main().catch((e) => {
    console.error(e);
    process.exit(1);
  });
}

module.exports = { parseArgs, makeDeps, runCount, runPlace, runVerify, runRollback, runRestore, encodeValue, decodeValue, maskPair };
