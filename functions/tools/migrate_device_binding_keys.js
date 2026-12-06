#!/usr/bin/env node
/**
 * Qurilma bog'lanishlari: xom hash ID → kalit (sha256) migratsiyasi (ega 2026-12-06, «розиман» b-band).
 * Reja — sof `planDeviceKeyMigration` (functions/device_binding_keys.js); bu fayl faqat o'qish/yozish.
 *
 * Nima o'zgaradi (faqat `keyVersion: 2` belgisi YO'Q eski yozuvlar):
 *   device_bindings/{xom}            → device_bindings/{kalit} (+ keyVersion 2, fingerprint sirlari h1:), eski o'chadi
 *   device_aliases/{phone}           → deviceFingerprintHash = kalit, keyVersion 2
 *   device_transfer_requests/{id}    → fromHash/toHash = kalit, toFingerprint himoyalangan, keyVersion 2
 *   device_binding_denials/{p}__{xom}→ .../{p}__{kalit}
 *   incentive_device_claims/{prog}_{xom} → .../{prog}_{kalit}
 *   pending_codes/{id}               → deviceFingerprintHash va fingerprint maydonlari o'chiriladi (yopilgan oqim)
 * `device_binding_rate` (h_<xom>, 2 soatlik oyna, faqat server) — tegilmaydi, o'zi eskiradi.
 *
 * Ishlatish (repo ildizidan; production — FAQAT ega ruxsati bilan, SYSTEM GUARD C bosqichi):
 *   node functions/tools/migrate_device_binding_keys.js --project <id>                 # DRY-RUN (standart)
 *   node functions/tools/migrate_device_binding_keys.js --project <id> --apply [--backup-dir D] [--batch 150]
 *   node functions/tools/migrate_device_binding_keys.js --project <id> --verify
 *   node functions/tools/migrate_device_binding_keys.js --project <id> --rollback <backup.json>
 *
 * Xavfsizlik:
 *  - Standart — DRY-RUN: hech narsa yozilmaydi; konsolga xom hash CHIQARILMAYDI (faqat kalit prefiksi).
 *  - `--apply` avval ZAXIRA faylini yozadi (o'zgaradigan har hujjatning to'liq asl nusxasi; standart joy —
 *    repo TASHQARISIDA: ~/ava_backups/). Zaxirada xom hash'lar bor — maxfiy: tekshiruvdan keyin o'chiring.
 *  - Har amal o'z tranzaksiyasida (jonli server bilan poyga yo'q): manba qayta o'qiladi — orada
 *    o'zgargan/ko'chgan bo'lsa tegilmaydi (skip). Progress — har `--batch` (standart 150) amalda.
 *  - Ko'chirilgan hujjatlarga `keyMigration: <runId>` belgisi; rollback faqat shu belgili hujjatlarni o'chiradi.
 *  - Oxirida tekshiruv: qayta reja → qolgan amallar soni; 0 bo'lishi kerak (ziddiyatlar alohida).
 *  - Tartib: functions deploy (yangi kod eski hujjatlarni ham taniydi) → DRY-RUN → --apply → --verify →
 *    `settings/device_security.legacyRawKeysAccepted = false` (ega). Rollback — shu bayroqni true qilib, keyin.
 */
'use strict';

const fs = require('fs');
const os = require('os');
const path = require('path');
const crypto = require('crypto');
const { planDeviceKeyMigration, protectFingerprint, KEY_VERSION } = require('../device_binding_keys');

const PAGE = 500;
const DEFAULT_BATCH = 150;
const COLS = Object.freeze({
  bindings: 'device_bindings',
  aliases: 'device_aliases',
  requests: 'device_transfer_requests',
  denials: 'device_binding_denials',
  deviceClaims: 'incentive_device_claims',
  pendingCodes: 'pending_codes',
});

// ── Zaxira uchun qiymatlarni seriyalash (Timestamp saqlanadi) ────────────
function serializeValue(v, admin) {
  if (v === null || v === undefined) return v === undefined ? null : v;
  if (admin && v instanceof admin.firestore.Timestamp) return { __ts: [v.seconds, v.nanoseconds] };
  if (Array.isArray(v)) return v.map((x) => serializeValue(x, admin));
  if (typeof v === 'object') {
    const out = {};
    for (const [k, x] of Object.entries(v)) out[k] = serializeValue(x, admin);
    return out;
  }
  return v;
}

function deserializeValue(v, admin) {
  if (v === null || v === undefined) return v;
  if (Array.isArray(v)) return v.map((x) => deserializeValue(x, admin));
  if (typeof v === 'object') {
    if (Array.isArray(v.__ts) && v.__ts.length === 2 && Object.keys(v).length === 1) {
      return new admin.firestore.Timestamp(v.__ts[0], v.__ts[1]);
    }
    const out = {};
    for (const [k, x] of Object.entries(v)) out[k] = deserializeValue(x, admin);
    return out;
  }
  return v;
}

async function readAll(db, col) {
  const out = [];
  let last = null;
  for (;;) {
    let q = db.collection(col).orderBy('__name__').limit(PAGE);
    if (last) q = q.startAfter(last);
    const snap = await q.get();
    if (snap.empty) break;
    snap.docs.forEach((d) => out.push({ id: d.id, data: d.data() || {} }));
    last = snap.docs[snap.docs.length - 1];
    if (snap.size < PAGE) break;
  }
  return out;
}

async function buildPlan(db) {
  const input = {};
  for (const [k, col] of Object.entries(COLS)) input[k] = await readAll(db, col);
  return { input, plan: planDeviceKeyMigration(input) };
}

/** Konsol uchun: xom ID chiqarilmaydi. */
function redactOp(op) {
  const p = (s) => String(s || '').replace(/[a-f0-9]{64}/g, (h) => `${h.slice(0, 8)}…`);
  return { type: op.type, from: p(op.from || op.id), to: p(op.to || '') };
}

function colOf(op) {
  return {
    binding_move: COLS.bindings, binding_patch: COLS.bindings, alias_set: COLS.aliases, request_set: COLS.requests,
    denial_move: COLS.denials, claim_move: COLS.deviceClaims, pending_code_scrub: COLS.pendingCodes,
  }[op.type];
}

/** Zaxira yozuvi: amal + asl hujjat(lar). */
function backupEntry(op, input, admin) {
  const col = colOf(op);
  const key = op.from || op.id;
  const list = input[Object.keys(COLS).find((k) => COLS[k] === col)] || [];
  const orig = list.find((x) => x.id === key);
  return { op: { type: op.type, from: op.from || null, to: op.to || null, id: op.id || null }, col, original: serializeValue(orig ? orig.data : null, admin) };
}

/**
 * Bitta amal — o'z tranzaksiyasida (jonli server shu hujjatni bir vaqtda o'zgartirishi mumkin: eski
 * hujjatni o'zi kalitga ko'chirsa yoki alias'ni yangi qurilmaga yozsa — biz TEGMAYMIZ, skip). Manba
 * tranzaksiya ichida qayta o'qiladi; ko'chirish ma'lumoti — YANGI o'qilgan holatdan.
 */
async function applyOp(db, admin, op, runId) {
  const FV = admin.firestore.FieldValue;
  const col = db.collection(colOf(op));
  return db.runTransaction(async (t) => {
    if (op.type === 'binding_move' || op.type === 'denial_move' || op.type === 'claim_move') {
      const [src, dst] = await Promise.all([t.get(col.doc(op.from)), t.get(col.doc(op.to))]);
      const d = src.exists ? (src.data() || {}) : null;
      if (!d || d.keyVersion === KEY_VERSION || dst.exists) return false;
      const data = { ...d, keyVersion: KEY_VERSION, keyMigration: runId };
      if (op.type === 'binding_move') {
        data.deviceFingerprintHash = op.to;
        if (d.fingerprint && typeof d.fingerprint === 'object') data.fingerprint = protectFingerprint(d.fingerprint);
      }
      t.set(col.doc(op.to), data);
      t.delete(col.doc(op.from));
      return true;
    }
    const s = await t.get(col.doc(op.id));
    if (!s.exists) return false;
    const d = s.data() || {};
    if (op.type === 'pending_code_scrub') {
      if (!op.fields.some((f) => d[f] != null && d[f] !== '')) return false; // allaqachon tozalangan
      const patch = { keyMigration: runId };
      op.fields.forEach((f) => { patch[f] = FV.delete(); });
      t.update(col.doc(op.id), patch);
      return true;
    }
    if (op.type === 'binding_patch') {
      if (d.keyVersion !== KEY_VERSION) return false;
      t.set(col.doc(op.id), { fingerprint: protectFingerprint(d.fingerprint), keyMigration: runId }, { merge: true });
      return true;
    }
    // alias_set / request_set: orada server yangi (v2) qiymat yozgan bo'lsa — tegilmaydi.
    if (d.keyVersion === KEY_VERSION) return false;
    t.set(col.doc(op.id), { ...op.set, keyMigration: runId }, { merge: true });
    return true;
  });
}

/** Rejani qo'llash (har amal — tranzaksiya; progress har `batchSize` amalda). `{ applied, skipped }`. */
async function applyPlan(db, admin, plan, { runId, batchSize = DEFAULT_BATCH, log = console.log } = {}) {
  let applied = 0;
  let skipped = 0;
  const ops = plan.ops;
  for (let i = 0; i < ops.length; i += 1) {
    if (await applyOp(db, admin, ops[i], runId)) applied += 1;
    else skipped += 1;
    if ((i + 1) % batchSize === 0 || i + 1 === ops.length) {
      log(`… ${i + 1}/${ops.length} (yozildi ${applied}, o'tkazildi ${skipped})`);
    }
  }
  return { applied, skipped };
}

/** Tekshiruv: qayta reja — qolgan amallar va ziddiyatlar. */
async function verify(db) {
  const { plan } = await buildPlan(db);
  return { remainingOps: plan.ops.length, conflicts: plan.conflicts.length, stats: plan.stats };
}

/** Zaxiradan qaytarish: asl hujjatlar tiklanadi, ko'chirilgan (shu runId belgili) nusxalar o'chiriladi. */
async function rollback(db, admin, backup, { batchSize = DEFAULT_BATCH, log = console.log } = {}) {
  const entries = backup.entries || [];
  let restored = 0;
  let skipped = 0;
  for (let i = 0; i < entries.length; i += batchSize) {
    const part = entries.slice(i, i + batchSize);
    const batch = db.batch();
    let n = 0;
    for (const e of part) {
      const col = db.collection(e.col);
      const original = deserializeValue(e.original, admin);
      if (!original) { skipped += 1; continue; }
      if (e.op.to) {
        const dst = await col.doc(e.op.to).get();
        if (dst.exists && (dst.data() || {}).keyMigration === backup.runId) batch.delete(col.doc(e.op.to));
        batch.set(col.doc(e.op.from), original);
      } else {
        batch.set(col.doc(e.op.id), original);
      }
      n += 1;
    }
    if (n > 0) await batch.commit();
    restored += n;
    log(`… rollback ${Math.min(i + batchSize, entries.length)}/${entries.length}`);
  }
  return { restored, skipped };
}

module.exports = {
  COLS, serializeValue, deserializeValue, readAll, buildPlan, redactOp, backupEntry, applyOp, applyPlan, verify, rollback,
};

if (require.main === module) {
  const admin = require('firebase-admin');
  const args = process.argv.slice(2);
  const arg = (name) => { const i = args.indexOf(name); return i >= 0 ? String(args[i + 1] || '') : ''; };
  const APPLY = args.includes('--apply');
  const VERIFY = args.includes('--verify');
  const ROLLBACK = arg('--rollback');
  const PROJECT = arg('--project');
  const batchSize = Math.min(200, Math.max(1, Number(arg('--batch')) || DEFAULT_BATCH));
  const backupDir = arg('--backup-dir') || path.join(os.homedir(), 'ava_backups');
  if (!PROJECT) {
    console.error('--project <id> majburiy (qaysi loyiha ekanini aniq yozing).');
    process.exit(1);
  }
  if (process.env.FIRESTORE_EMULATOR_HOST) {
    admin.initializeApp({ projectId: PROJECT });
  } else {
    const keyPath = path.join(__dirname, '..', 'service-account.json');
    if (!fs.existsSync(keyPath)) {
      console.error('service-account.json topilmadi:', keyPath);
      process.exit(1);
    }
    admin.initializeApp({ credential: admin.credential.cert(require(keyPath)), projectId: PROJECT });
  }
  const db = admin.firestore();
  (async () => {
    if (ROLLBACK) {
      const backup = JSON.parse(fs.readFileSync(ROLLBACK, 'utf8'));
      if (backup.project !== PROJECT) throw new Error(`zaxira boshqa loyihaniki: ${backup.project}`);
      const r = await rollback(db, admin, backup, { batchSize });
      console.log(`Rollback: tiklandi ${r.restored}, o'tkazildi ${r.skipped}. Endi: --verify.`);
      return;
    }
    if (VERIFY) {
      const v = await verify(db);
      console.log(JSON.stringify(v, null, 2));
      console.log(v.remainingOps === 0 ? 'OK: eski formatdagi yozuv qolmadi.' : `DIQQAT: ${v.remainingOps} ta amal qoldi.`);
      return;
    }
    const { input, plan } = await buildPlan(db);
    console.log(JSON.stringify(plan.stats, null, 2));
    if (plan.conflicts.length) {
      console.log(`Ziddiyatlar (${plan.conflicts.length}) — ko'chirilmaydi, qo'lda ko'rib chiqing:`);
      plan.conflicts.slice(0, 20).forEach((c) => console.log(' ', redactOp(c)));
    }
    console.log('Namuna:', plan.ops.slice(0, 10).map(redactOp));
    if (!APPLY) {
      console.log(`DRY-RUN: ${plan.ops.length} ta amal. Yozish uchun --apply.`);
      return;
    }
    if (!plan.ops.length) { console.log('Amal yo\'q.'); return; }
    const runId = `devkeys_${new Date().toISOString().replace(/[:.]/g, '-')}_${crypto.randomBytes(3).toString('hex')}`;
    fs.mkdirSync(backupDir, { recursive: true });
    const backupFile = path.join(backupDir, `${runId}.json`);
    const backup = { runId, project: PROJECT, createdAt: new Date().toISOString(), entries: plan.ops.map((op) => backupEntry(op, input, admin)) };
    fs.writeFileSync(backupFile, JSON.stringify(backup), { encoding: 'utf8', mode: 0o600 });
    console.log(`Zaxira: ${backupFile} (${backup.entries.length} yozuv; MAXFIY — xom hash'lar bor).`);
    const r = await applyPlan(db, admin, plan, { runId, batchSize });
    const v = await verify(db);
    console.log(`Yozildi: ${r.applied}, o'tkazildi: ${r.skipped}. Qoldi: ${v.remainingOps}, ziddiyat: ${v.conflicts}. runId: ${runId}`);
    console.log(`Rollback: --rollback "${backupFile}"`);
  })().catch((e) => { console.error(e && e.message ? e.message : e); process.exit(1); });
}
