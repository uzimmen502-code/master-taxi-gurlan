#!/usr/bin/env node
/**
 * ЎЧИРИЛГАН ҲИСОБЛАРНИНГ ўқитувчи шахсий маълумотини тозалаш (эга 2026-12-07: «ҳа, тозалансин»).
 *
 * Нега: ҳисоб ўчиришга `redact_tutor_profile` қадами (account_deletion_content.js, аудит S4) кейин қўшилди —
 * ундан ОЛДИН ўчирилган ҳисобларда `tutor_profiles` (исм, сурат, телефон, Telegram…), `tutor_cards`,
 * `tutor_contacts`, `tutor_stats` қолган. Бу восита АЙНАН ўша қадамни (функциянинг ўзи, нусха эмас) уларга
 * қўллайди: карта/телефон/статистика ўчади, профилдан PII олинади, бепул давр майдонлари қолади,
 * `tutor_events` га битта `account_deleted` ҳодисаси.
 *
 * Ким «ўчирилган» (ҳисоб ўчириш белгилари): `account_deletions/{uid}.status == 'DONE'` ВА `users/{uid}`
 * (12 ва 9 хонали) қобиқ ҳолатида (`deleted: true`) ёки умуман йўқ. Қайта рўйхатдан ўтиб тирилган ҳисоб
 * (`deleted` олинган) ва ўчирилгандан КЕЙИН янгиланган профил — ТЕГИЛМАЙДИ.
 *
 *   node functions/tools/backfill_tutor_pii_deleted.js                      # DRY-RUN (стандарт): сонлар + яширилган ID
 *   node functions/tools/backfill_tutor_pii_deleted.js --apply [--backup-dir <dir>]
 *   node functions/tools/backfill_tutor_pii_deleted.js --rollback <backup.json>
 *
 * --apply: аввал захира JSON (C:\Users\user\ava_backups\ — МАХФИЙ, PII бор; репо ташқарисида), кейин 50 талик
 * гуруҳларда ижро ва жараён; идемпотент (қайта юритса — режа бўш). --rollback: захирадаги ҳужжатлар фақат ҳали
 * тозаланган ҳолатда бўлса тикланади (профил `piiRedactedAt` билан, карта/контакт/статистика йўқ бўлса);
 * `tutor_events` ўзгармас — ўчирилмайди, ўрнига `account_deleted_rollback` ҳодисаси.
 * Логга телефон тўлиқ чиқмайди (охирги 4 рақам).
 */
'use strict';

const fs = require('fs');
const path = require('path');
const os = require('os');
const { createContentSteps, TUTOR_PII_FIELDS } = require('../account_deletion_content');

const TUTOR_COLS = Object.freeze(['tutor_profiles', 'tutor_cards', 'tutor_contacts', 'tutor_stats']);
const PAGE = 300;
const GROUP = 50;
const TOOL = 'tool:backfill_tutor_pii_deleted';

const maskId = (id) => {
  const s = String(id || '');
  return s.length > 4 ? `${'*'.repeat(s.length - 4)}${s.slice(-4)}` : '****';
};
const msOf = (v) => (v && typeof v.toMillis === 'function' ? v.toMillis() : 0);
const d9Of = (id) => (/^998\d{9}$/.test(id) ? id.slice(3) : '');

/** Профилни тозалаш керакми — `redact_tutor_profile` қадамидаги шарт билан бир хил. */
function profileNeedsRedaction(p) {
  const d = p || {};
  return TUTOR_PII_FIELDS.some((f) => f in d) || d.ownerState !== 'deleted' || d.listed !== false;
}

/**
 * Ҳисоб ҳолатига кўра қарор (соф): `{ eligible, reason }`.
 * [users] — `[{exists, data}]` (12 ва 9 хонали), [profile] — профил маълумоти ёки null, [completedAtMs].
 */
function decide({ users, profile, completedAtMs }) {
  if (users.some((u) => u.exists && (u.data || {}).deleted !== true)) return { eligible: false, reason: 'revived' };
  if (profile && completedAtMs && msOf(profile.updatedAt) > completedAtMs) {
    return { eligible: false, reason: 'updated_after_deletion' };
  }
  return { eligible: true, reason: 'deleted' };
}

/** Firestore қийматини JSON га (Timestamp → {__ts:[сония, нано]}), ва орқага. */
function encode(v) {
  if (v === null || v === undefined) return v;
  if (typeof v.toMillis === 'function' && 'seconds' in v && 'nanoseconds' in v) return { __ts: [v.seconds, v.nanoseconds] };
  if (Array.isArray(v)) return v.map(encode);
  if (typeof v === 'object') {
    const out = {};
    for (const [k, x] of Object.entries(v)) out[k] = encode(x);
    return out;
  }
  return v;
}
function decode(v, Timestamp) {
  if (v === null || v === undefined) return v;
  if (Array.isArray(v)) return v.map((x) => decode(x, Timestamp));
  if (typeof v === 'object') {
    if (Array.isArray(v.__ts) && Object.keys(v).length === 1) return new Timestamp(v.__ts[0], v.__ts[1]);
    const out = {};
    for (const [k, x] of Object.entries(v)) out[k] = decode(x, Timestamp);
    return out;
  }
  return v;
}

/** Режа (фақат ўқийди): ҳар ўчирилган ҳисоб учун тозаланадиган ҳужжатлар. */
async function planTutorPiiBackfill(db) {
  const out = { scannedDeletions: 0, skipped: { revived: 0, updated_after_deletion: 0 }, targets: [] };
  let last = null;
  for (;;) {
    let q = db.collection('account_deletions').where('status', '==', 'DONE').orderBy('__name__').limit(PAGE);
    if (last) q = q.startAfter(last);
    const snap = await q.get();
    if (snap.empty) break;
    for (const del of snap.docs) {
      out.scannedDeletions += 1;
      const uid = del.id;
      if (!/^998\d{9}$/.test(uid)) continue; // tutor ID доим 12 хонали (`personKeyOf`)
      const docs = await db.getAll(...TUTOR_COLS.map((c) => db.collection(c).doc(uid)));
      const [prof, ...rest] = docs;
      const needed = [];
      if (prof.exists && profileNeedsRedaction(prof.data())) needed.push('tutor_profiles');
      rest.forEach((s, i) => { if (s.exists) needed.push(TUTOR_COLS[i + 1]); });
      if (!needed.length) continue;
      const userIds = [uid, d9Of(uid)].filter(Boolean);
      const userSnaps = await db.getAll(...userIds.map((id) => db.collection('users').doc(id)));
      const r = decide({
        users: userSnaps.map((s) => ({ exists: s.exists, data: s.data() })),
        profile: prof.exists ? prof.data() : null,
        completedAtMs: msOf((del.data() || {}).completedAt),
      });
      if (!r.eligible) { out.skipped[r.reason] += 1; continue; }
      out.targets.push({ uid, docs: needed });
    }
    last = snap.docs[snap.docs.length - 1];
    if (snap.size < PAGE) break;
  }
  return out;
}

function summarize(plan) {
  const byCol = Object.fromEntries(TUTOR_COLS.map((c) => [c, 0]));
  for (const t of plan.targets) for (const c of t.docs) byCol[c] += 1;
  return { scannedDeletions: plan.scannedDeletions, accounts: plan.targets.length, byCol, skipped: plan.skipped };
}

async function applyTutorPiiBackfill(db, admin, { backupDir, log = console.log, nowMs = Date.now() } = {}) {
  const plan = await planTutorPiiBackfill(db);
  if (!plan.targets.length) return { ...summarize(plan), applied: 0, backupFile: null };
  // 1) Захира — ЁЗУВДАН ОЛДИН (ярим йўлда тўхтаса ҳам rollback бор).
  const backup = { tool: TOOL, createdAtMs: nowMs, docs: [] };
  for (const t of plan.targets) {
    const snaps = await db.getAll(...TUTOR_COLS.map((c) => db.collection(c).doc(t.uid)));
    snaps.forEach((s, i) => { if (s.exists) backup.docs.push({ col: TUTOR_COLS[i], id: t.uid, data: encode(s.data()) }); });
  }
  const dir = backupDir || path.join(os.homedir(), 'ava_backups');
  fs.mkdirSync(dir, { recursive: true });
  const backupFile = path.join(dir, `tutor_pii_backfill_${new Date(nowMs).toISOString().replace(/[:.]/g, '-')}.json`);
  fs.writeFileSync(backupFile, JSON.stringify(backup), { encoding: 'utf8', mode: 0o600 });
  // 2) Ижро — айнан ҳисоб ўчириш қадами (`redact_tutor_profile`), 50 талик гуруҳларда.
  const step = createContentSteps({ db, admin }).STEPS.find((s) => s.name === 'redact_tutor_profile');
  if (!step) throw new Error('redact_tutor_profile qadami topilmadi');
  let applied = 0;
  const totals = { profiles: 0, cards: 0, contacts: 0, stats: 0 };
  for (let i = 0; i < plan.targets.length; i += GROUP) {
    for (const t of plan.targets.slice(i, i + GROUP)) {
      const r = await step.run({ identity: { d12: t.uid } });
      for (const k of Object.keys(totals)) totals[k] += r[k] || 0;
      applied += 1;
    }
    log(`… ${Math.min(i + GROUP, plan.targets.length)}/${plan.targets.length}`);
  }
  const after = await planTutorPiiBackfill(db);
  return { ...summarize(plan), applied, totals, remaining: after.targets.length, backupFile };
}

async function rollbackTutorPiiBackfill(db, admin, backupFile, { log = console.log } = {}) {
  const backup = JSON.parse(fs.readFileSync(backupFile, 'utf8'));
  if (backup.tool !== TOOL || !Array.isArray(backup.docs)) throw new Error('bu vosita zaxirasi emas');
  const { Timestamp, FieldValue } = admin.firestore;
  let restored = 0;
  let skipped = 0;
  const touched = new Set();
  for (const b of backup.docs) {
    if (!TUTOR_COLS.includes(b.col) || !/^998\d{9}$/.test(String(b.id))) { skipped += 1; continue; }
    const ref = db.collection(b.col).doc(b.id);
    const cur = await ref.get();
    // Фақат ҳали тозаланган ҳолат тикланади — кейин янгиланган/қайта яратилган ҳужжатга тегилмайди.
    const safe = b.col === 'tutor_profiles' ? (cur.exists && !!(cur.data() || {}).piiRedactedAt) : !cur.exists;
    if (!safe) { skipped += 1; continue; }
    await ref.set(decode(b.data, Timestamp));
    restored += 1;
    touched.add(b.id);
  }
  for (const id of touched) {
    await db.collection('tutor_events').add({
      tutorId: id, type: 'account_deleted_rollback', actor: TOOL, at: FieldValue.serverTimestamp(),
    });
  }
  log(`Rollback: ${restored} hujjat tiklandi, ${skipped} o'tkazib yuborildi.`);
  return { restored, skipped, accounts: touched.size };
}

module.exports = {
  planTutorPiiBackfill, applyTutorPiiBackfill, rollbackTutorPiiBackfill, summarize,
  profileNeedsRedaction, decide, encode, decode, maskId, TUTOR_COLS,
};

if (require.main === module) {
  const admin = require('firebase-admin');
  const args = process.argv.slice(2);
  const arg = (n) => { const i = args.indexOf(n); return i >= 0 ? String(args[i + 1] || '') : ''; };
  const APPLY = args.includes('--apply');
  const ROLLBACK = arg('--rollback');
  const keyPath = path.join(__dirname, '..', 'service-account.json');
  if (!fs.existsSync(keyPath)) {
    console.error('service-account.json topilmadi:', keyPath);
    process.exit(1);
  }
  admin.initializeApp({ credential: admin.credential.cert(require(keyPath)) });
  const db = admin.firestore();
  db.settings({ preferRest: true });
  (async () => {
    if (ROLLBACK) {
      await rollbackTutorPiiBackfill(db, admin, ROLLBACK);
      return;
    }
    if (!APPLY) {
      const plan = await planTutorPiiBackfill(db);
      console.log('DRY-RUN (hech narsa yozilmadi):', JSON.stringify(summarize(plan)));
      for (const t of plan.targets) console.log(`  ${maskId(t.uid)}: ${t.docs.join(', ')}`);
      console.log('Yozish uchun --apply.');
      return;
    }
    const r = await applyTutorPiiBackfill(db, admin, { backupDir: arg('--backup-dir') || undefined });
    console.log('APPLY:', JSON.stringify({ ...r, backupFile: undefined }));
    if (r.backupFile) console.log(`Zaxira (MAXFIY, PII): ${r.backupFile}\nRollback: --rollback "${r.backupFile}"`);
  })().catch((e) => { console.error(e.message || e); process.exit(1); });
}
