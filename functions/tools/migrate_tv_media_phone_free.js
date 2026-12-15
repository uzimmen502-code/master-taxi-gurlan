/**
 * AVAGram медиасини ТЕЛЕФОНСИЗ папкага кўчириш (эга 2026-12-15 «ҳа, қил»: оммавий AVAGram лентасида телефон бўлмасин).
 *
 * МУАММО: клип видеоси/постери `tv_clips/<телефон>/<файл>`, канал аватари `tv_profile/<телефон>/<файл>` да — Firebase
 * Storage download URL'ида рақам очиқ (`…/o/tv_clips%2F998…%2F…`). Телефонсиз лента (`feed/v2`) бундай URL'ни ёзмайди —
 * эски клипларда постер/аватар кўчирилгунча кўринмайди.
 * ЕЧИМ (шу восита): файл ўша bucket ичида СЕРВЕРДА нусхаланади (egress йўқ) → `tv_clips_u/<эганинг Firebase Auth uid'и>/
 * <ўша ном>` (аватар — `tv_profile_u/<uid>/`), янги download token; ҳужжат URL'и транзакцияда алмаштирилади (фақат ҳали
 * ўша эски URL бўлса — орада эга алмаштирган бўлса тегилмайди). Клипда сервер белгиси `mediaRelocatedAt` ёзилади:
 * `onTvClipVideoReplacedV2` уни кўриб қайта модерация ва қайта кодлашни ЎТКАЗИБ ЮБОРАДИ (`tvClipMediaRelocated`).
 * Маҳсулот белгилари (`video.posterUrl`: tv_shop_items / platform_products / wholesale_products) ҳам шу клип учун.
 * ЭСКИ ФАЙЛЛАР ЎЧИРИЛМАЙДИ — текширувдан кейин алоҳида қадам (эга рухсати билан).
 *
 * ТАРТИБ (ҳар бири алоҳида рухсат — SYSTEM GUARD 3.3):
 *   0. functions deploy (`tvClipMediaRelocated`, `tvClipOwnedStoragePathAsync`, v2 builder) + rules патчи
 *      (`mediaRelocatedAt` клиентга ёпиқ, uid папкалари). Акс ҳолда ҚЎЛДА режимда барча фаол клиплар қайта модерацияга
 *      тушади ва ҳар бири 4 GiB transcode'дан ўтади — шунинг учун восита триггер версиясини ТЕКШИРМАЙДИ, бу эганинг
 *      чек-листида.
 *   1. DRY RUN (сукут) → сонлар ва ҳажм.  2. `--apply --limit 5` (синов).  3. `--verify <backup>`.  4. `--apply` (ҳаммаси).
 *   5. `--verify`; лента (`feed/v2`) да постерлар чиқди.  6. (кейин, эга рухсати) эски файлларни ўчириш — ушбу воситада ЙЎҚ.
 * Rollback: `--rollback <backup> [--apply]` — ҳужжатлар эски URL'га (ўша белги билан, қайта модерациясиз); эски файллар
 *   жойида бўлгани учун дарҳол ишлайди.
 *
 * Хавфсизлик (27, 28-банд): DRY RUN — сукут; `--project` мажбурий. `--apply` / `--rollback … --apply` эмуляторсиз
 *   (FIRESTORE_EMULATOR_HOST ва FIREBASE_STORAGE_EMULATOR_HOST) фақат `--allow-production` билан (эганинг C-босқич рухсати).
 *   Backup (NDJSON, ҳар ёзувдан ОЛДИН) — `functions/tools/backup/` (gitignore; телефон бор — commit ҚИЛИНМАЙДИ).
 *   Логда телефон ЙЎҚ — фақат сонлар ва клип id.
 *
 *   node tools/migrate_tv_media_phone_free.js --project <id> [--limit N] [--only clips|profiles] [--posters-only]  # DRY RUN
 *   node tools/migrate_tv_media_phone_free.js --project <id> --apply [--limit N] [--allow-production]
 *   node tools/migrate_tv_media_phone_free.js --project <id> --verify <backup.ndjson>
 *   node tools/migrate_tv_media_phone_free.js --project <id> --rollback <backup.ndjson> [--apply] [--allow-production]
 */
'use strict';

const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const { storagePathFromUrl } = require('../tv_clip_media_path');
const { ownerFolderAliases } = require('../owned_storage_path');

const KIND = 'tv_media_phone_free';
const BACKUP_DIR = path.join(__dirname, 'backup');
const DEFAULT_BUCKET = 'master-taxi-gurlan.firebasestorage.app';
const PAGE = 200;
const UID_CHUNK = 100;
const PHONE_SEG_RE = /^\+?\d{9,15}$/;
const AUTH_UID_RE = /^[A-Za-z0-9_-]{1,128}$/;
/** Телефон папкаси → телефонсиз жуфти (storage.rules патчи ва `tv_clip_media_path.js` билан бир хил). */
const UID_ROOT_OF = Object.freeze({ tv_clips: 'tv_clips_u', tv_profile: 'tv_profile_u' });
/** Клипдаги кўчириладиган URL майдонлари. */
const CLIP_FIELDS = Object.freeze(['videoUrl', 'posterUrl']);
/** Маҳсулот видео белгиси (`product_video.js` TARGETS): коллекция → клипдаги id манбаи. */
const BADGE_TARGETS = Object.freeze([
  { col: 'tv_shop_items', idOf: (c) => c.shopItemId },
  { col: 'platform_products', idOf: (c) => (c.linkKind === 'sm_offer' ? c.linkId : '') },
  { col: 'wholesale_products', idOf: (c) => (c.linkKind === 'wholesale_product' ? c.linkId : '') },
]);

const str = (v) => (typeof v === 'string' ? v : '');
const digits = (v) => String(v == null ? '' : v).replace(/\D/g, '');
/** Каноник рақам (`index.js canonicalUid` жуфти): 9 хонали — 998 қўшилади. */
const canonical = (v) => {
  const d = digits(v);
  return d.length === 9 ? `998${d}` : d;
};

function parseArgs(argv) {
  const val = (flag) => {
    const i = argv.indexOf(flag);
    if (i < 0) return undefined;
    return argv[i + 1] && !argv[i + 1].startsWith('--') ? argv[i + 1] : '';
  };
  const limit = Number(val('--limit'));
  return {
    project: val('--project'),
    apply: argv.includes('--apply'),
    allowProduction: argv.includes('--allow-production'),
    verify: val('--verify'),
    rollback: val('--rollback'),
    only: val('--only') || 'all',
    // `--posters-only`: клипда фақат `posterUrl` (1-босқич: лента учун етарли, ~6 MB); хом видео — кейин.
    clipFields: argv.includes('--posters-only') ? ['posterUrl'] : CLIP_FIELDS,
    bucket: val('--bucket') || DEFAULT_BUCKET,
    limit: Number.isInteger(limit) && limit > 0 ? limit : Infinity,
  };
}

/** Эмулятор ёки эганинг аниқ рухсати (`--allow-production`) — ёзиш учун. */
function writeAllowed(args, env = process.env) {
  const emu = !!(env.FIRESTORE_EMULATOR_HOST && env.FIREBASE_STORAGE_EMULATOR_HOST);
  return emu || args.allowProduction === true;
}

/**
 * Телефон папкасидаги Storage файли: `{root, folder, name, path}` (root — `tv_clips` | `tv_profile`, folder — телефонга
 * ўхшаган бўлак). Бошқа ҳар қандай URL — `null` (R2, телефонсиз папка, бузуқ).
 */
function parsePhoneMedia(url) {
  const p = storagePathFromUrl(str(url));
  if (!p) return null;
  const parts = p.split('/');
  if (parts.length !== 3 || !UID_ROOT_OF[parts[0]]) return null;
  if (!PHONE_SEG_RE.test(parts[1]) || !parts[2] || parts[2] === '.' || parts[2] === '..') return null;
  return { root: parts[0], folder: parts[1], name: parts[2], path: p };
}

/** `tv_clips_u/<uid>/<ном>` (аватар — `tv_profile_u/…`). */
function targetPathOf(media, uid) {
  if (!media || !AUTH_UID_RE.test(str(uid))) return null;
  return `${UID_ROOT_OF[media.root]}/${uid}/${media.name}`;
}

function downloadUrlOf(bucket, objectPath, token) {
  return `https://firebasestorage.googleapis.com/v0/b/${bucket}/o/${encodeURIComponent(objectPath)}?alt=media&token=${token}`;
}

/**
 * Клип режаси: кўчириладиган майдонлар ёки ўтказиб юбориш сабаби. [uidOf] — каноник телефон → uid ('' — йўқ).
 * Папка бошқа одамники бўлса ҳам (масалан админ юклаган) — клип ЭГАСИНИНГ uid папкасига (сервер нусхаси).
 */
function planClip(id, data, uidOf, clipFields = CLIP_FIELDS) {
  const d = data || {};
  const fields = [];
  let foreign = 0;
  for (const field of clipFields) {
    const m = parsePhoneMedia(d[field]);
    if (!m) continue;
    if (!ownerFolderAliases(d.ownerPhone).has(m.folder)) foreign += 1;
    fields.push({ field, oldUrl: d[field], oldPath: m.path, media: m });
  }
  if (!fields.length) return { id, skip: 'nothing_to_move' };
  const uid = uidOf(canonical(d.ownerPhone));
  if (!uid) return { id, skip: 'no_auth_uid', count: fields.length };
  for (const f of fields) {
    f.newPath = targetPathOf(f.media, uid);
    delete f.media;
  }
  return { id, uid, fields, foreign };
}

/** Профил режаси (`tv_public_profiles/{телефон}.photoUrl`). */
function planProfile(id, data, uidOf) {
  const m = parsePhoneMedia((data || {}).photoUrl);
  if (!m || m.root !== 'tv_profile') return { id, skip: 'nothing_to_move' };
  const uid = uidOf(canonical(id));
  if (!uid) return { id, skip: 'no_auth_uid', count: 1 };
  return { id, uid, fields: [{ field: 'photoUrl', oldUrl: data.photoUrl, oldPath: m.path, newPath: targetPathOf(m, uid) }] };
}

/** Каноник телефонлар → Auth uid (getUsers, 100 тадан). Топилмаганлар — картада йўқ. */
async function uidsForPhones(auth, phones) {
  const out = new Map();
  const list = [...new Set([...phones].filter((p) => /^\d{9,15}$/.test(p)))];
  for (let i = 0; i < list.length; i += UID_CHUNK) {
    const part = list.slice(i, i + UID_CHUNK);
    const res = await auth.getUsers(part.map((p) => ({ phoneNumber: `+${p}` })));
    for (const u of (res && res.users) || []) {
      const id = digits(u.phoneNumber);
      if (id && AUTH_UID_RE.test(str(u.uid))) out.set(id, u.uid);
    }
  }
  return out;
}

/**
 * Файлни нусхалаш (идемпотент): янги объект бор ва md5 тенг — қайта ишлатилади; йўқ — нусха + ЯНГИ download token.
 * `ops` — {meta(path) → {exists, md5, size, contentType, cacheControl, token}, copy(src, dst), setToken(path, meta)}.
 */
async function ensureCopy(ops, oldPath, newPath) {
  const src = await ops.meta(oldPath);
  if (!src.exists) return { ok: false, reason: 'missing_object' };
  let dst = await ops.meta(newPath);
  if (dst.exists && dst.md5 !== src.md5) return { ok: false, reason: 'target_conflict' };
  if (!dst.exists) {
    await ops.copy(oldPath, newPath);
    await ops.setToken(newPath, { token: crypto.randomUUID(), contentType: src.contentType, cacheControl: src.cacheControl });
    dst = await ops.meta(newPath);
  } else if (!dst.token) {
    await ops.setToken(newPath, { token: crypto.randomUUID(), contentType: src.contentType, cacheControl: src.cacheControl });
    dst = await ops.meta(newPath);
  }
  if (!dst.exists || dst.md5 !== src.md5 || dst.size !== src.size || !dst.token) return { ok: false, reason: 'verify_failed' };
  return { ok: true, token: dst.token, size: src.size };
}

/** Ҳақиқий Storage (Admin SDK) амаллари. */
function gcsOps(bucket) {
  return {
    async meta(p) {
      const f = bucket.file(p);
      const [exists] = await f.exists();
      if (!exists) return { exists: false };
      const [m] = await f.getMetadata();
      const t = str(((m && m.metadata) || {}).firebaseStorageDownloadTokens).split(',')[0];
      return { exists: true, md5: m.md5Hash, size: Number(m.size), contentType: m.contentType, cacheControl: m.cacheControl, token: t };
    },
    async copy(from, to) {
      await bucket.file(from).copy(bucket.file(to));
    },
    async setToken(p, { token, contentType, cacheControl }) {
      await bucket.file(p).setMetadata({
        ...(contentType ? { contentType } : {}),
        ...(cacheControl ? { cacheControl } : {}),
        metadata: { firebaseStorageDownloadTokens: token },
      });
    },
  };
}

function openBackup(args, runAt) {
  fs.mkdirSync(BACKUP_DIR, { recursive: true });
  const file = path.join(BACKUP_DIR, `tv_media_phone_free_${args.project}_${runAt.toISOString().replace(/[:.]/g, '-')}.ndjson`);
  fs.writeFileSync(file, `${JSON.stringify({ kind: KIND, project: args.project, bucket: args.bucket, createdAt: runAt.toISOString() })}\n`);
  return file;
}

/** Клип ҳужжатини транзакцияда алмаштиради — фақат майдон ҲАЛИ эски URL бўлса. Қайтаради: алмашган майдонлар. */
async function swapClipUrls(db, FV, id, changes) {
  const ref = db.collection('tv_clips').doc(id);
  return db.runTransaction(async (t) => {
    const snap = await t.get(ref);
    if (!snap.exists) return [];
    const cur = snap.data() || {};
    const patch = {};
    for (const c of changes) {
      if (cur[c.field] !== c.from) continue;
      patch[c.field] = c.to;
      if (c.field === 'videoUrl' && cur.processedVideoUrl === c.from) patch.processedVideoUrl = c.to;
    }
    if (!Object.keys(patch).length) return [];
    patch.mediaRelocatedAt = FV.serverTimestamp();
    t.update(ref, patch);
    return Object.keys(patch).filter((k) => CLIP_FIELDS.includes(k));
  });
}

/** Маҳсулот белгиси `video.posterUrl` — фақат шу клипники ва ҳали эски постер бўлса. */
async function swapBadge(db, col, docId, clipId, from, to) {
  const ref = db.collection(col).doc(docId);
  return db.runTransaction(async (t) => {
    const snap = await t.get(ref);
    const v = snap.exists ? (snap.data() || {}).video : null;
    if (!v || v.clipId !== clipId || v.posterUrl !== from) return false;
    t.update(ref, { 'video.posterUrl': to });
    return true;
  });
}

async function swapProfile(db, id, from, to) {
  const ref = db.collection('tv_public_profiles').doc(id);
  return db.runTransaction(async (t) => {
    const snap = await t.get(ref);
    if (!snap.exists || (snap.data() || {}).photoUrl !== from) return false;
    t.update(ref, { photoUrl: to });
    return true;
  });
}

async function* scanPages(db, admin, col) {
  let last = null;
  for (;;) {
    let q = db.collection(col).orderBy(admin.firestore.FieldPath.documentId()).limit(PAGE);
    if (last) q = q.startAfter(last);
    const snap = await q.get();
    if (snap.size) yield snap.docs;
    if (snap.size < PAGE) break;
    last = snap.docs[snap.docs.length - 1];
  }
}

/**
 * DRY RUN ёки APPLY. deps: {db, admin, auth, ops, log}. Қайтаради: сонлар (телефонсиз).
 */
async function migrate(deps, args) {
  const { db, admin, auth, ops } = deps;
  const log = deps.log || console.log;
  const FV = admin.firestore.FieldValue;
  const runAt = new Date();
  const s = {
    mode: args.apply ? 'apply' : 'dry_run', clipsScanned: 0, clipsToMove: 0, clipsNoUid: 0, foreignFolder: 0,
    profilesScanned: 0, profilesToMove: 0, profilesNoUid: 0, objects: 0, bytes: 0, missingObjects: 0,
    copied: 0, docsUpdated: 0, docsSkippedChanged: 0, badgesUpdated: 0, failed: 0, backup: null,
  };
  if (args.apply && !writeAllowed(args)) throw new Error('--apply: emulator yo\'q — production uchun --allow-production (ega ruxsati) kerak');
  let backup = null;
  const note = (rec) => {
    if (!backup) backup = openBackup(args, runAt);
    fs.appendFileSync(backup, `${JSON.stringify(rec)}\n`);
  };
  let budget = args.limit;

  const handle = async (kind, plan, data) => {
    // Объектлар мавжудлиги ва ҳажми (DRY RUN'да ҳам — ҳажм баҳоси учун).
    const ready = [];
    for (const f of plan.fields) {
      const src = await ops.meta(f.oldPath);
      if (!src.exists) {
        s.missingObjects += 1;
        continue;
      }
      s.objects += 1;
      s.bytes += src.size || 0;
      ready.push(f);
    }
    if (!args.apply || !ready.length) return;
    const changes = [];
    for (const f of ready) {
      const r = await ensureCopy(ops, f.oldPath, f.newPath);
      if (!r.ok) {
        s.failed += 1;
        log(JSON.stringify({ tool: KIND, kind, id: kind === 'clip' ? plan.id : undefined, field: f.field, result: 'error', errorCode: r.reason }));
        continue;
      }
      s.copied += 1;
      const to = downloadUrlOf(args.bucket, f.newPath, r.token);
      // Backup — ҳужжат ёзилишидан ОЛДИН.
      note({ kind, id: plan.id, field: f.field, from: f.oldUrl, to, oldPath: f.oldPath, newPath: f.newPath });
      changes.push({ field: f.field, from: f.oldUrl, to });
    }
    if (!changes.length) return;
    if (kind === 'profile') {
      const ok = await swapProfile(db, plan.id, changes[0].from, changes[0].to);
      if (ok) s.docsUpdated += 1; else s.docsSkippedChanged += 1;
      return;
    }
    const done = await swapClipUrls(db, FV, plan.id, changes);
    if (done.length) s.docsUpdated += 1;
    if (done.length < changes.length) s.docsSkippedChanged += 1;
    const poster = changes.find((c) => c.field === 'posterUrl' && done.includes('posterUrl'));
    if (!poster) return;
    for (const tgt of BADGE_TARGETS) {
      const docId = str(tgt.idOf(data || {}));
      if (!/^[A-Za-z0-9_-]{1,128}$/.test(docId)) continue;
      if (await swapBadge(db, tgt.col, docId, plan.id, poster.from, poster.to)) {
        note({ kind: 'badge', col: tgt.col, id: docId, clipId: plan.id, field: 'video.posterUrl', from: poster.from, to: poster.to });
        s.badgesUpdated += 1;
      }
    }
  };

  if (args.only === 'all' || args.only === 'clips') {
    for await (const docs of scanPages(db, admin, 'tv_clips')) {
      if (budget <= 0) break;
      s.clipsScanned += docs.length;
      const clipFields = args.clipFields || CLIP_FIELDS;
      const needed = docs.map((d) => ({ d, phone: canonical((d.data() || {}).ownerPhone) }))
          .filter(({ d }) => clipFields.some((f) => parsePhoneMedia((d.data() || {})[f])));
      const uids = await uidsForPhones(auth, needed.map((x) => x.phone));
      for (const { d } of needed) {
        if (budget <= 0) break;
        const data = d.data() || {};
        const plan = planClip(d.id, data, (p) => uids.get(p) || '', clipFields);
        if (plan.skip === 'no_auth_uid') {
          s.clipsNoUid += 1;
          continue;
        }
        if (plan.skip) continue;
        s.clipsToMove += 1;
        s.foreignFolder += plan.foreign ? 1 : 0;
        budget -= 1;
        try {
          await handle('clip', plan, data);
        } catch (e) {
          s.failed += 1;
          log(JSON.stringify({ tool: KIND, kind: 'clip', id: d.id, result: 'error', errorCode: 'TV_MEDIA_MOVE_FAILED',
            message: String((e && e.message) || e).replace(/\d{7,}/g, (m) => `***${m.slice(-4)}`).slice(0, 200) }));
        }
      }
      log(`  tv_clips: ko'rildi=${s.clipsScanned}, ko'chiriladi=${s.clipsToMove}, uid yo'q=${s.clipsNoUid}` +
        (args.apply ? `, nusxa=${s.copied}, hujjat=${s.docsUpdated}, belgi=${s.badgesUpdated}, xato=${s.failed}` : ''));
    }
  }
  if (args.only === 'all' || args.only === 'profiles') {
    for await (const docs of scanPages(db, admin, 'tv_public_profiles')) {
      if (budget <= 0) break;
      s.profilesScanned += docs.length;
      const needed = docs.filter((d) => parsePhoneMedia((d.data() || {}).photoUrl));
      const uids = await uidsForPhones(auth, needed.map((d) => canonical(d.id)));
      for (const d of needed) {
        if (budget <= 0) break;
        const plan = planProfile(d.id, d.data() || {}, (p) => uids.get(p) || '');
        if (plan.skip === 'no_auth_uid') {
          s.profilesNoUid += 1;
          continue;
        }
        if (plan.skip) continue;
        s.profilesToMove += 1;
        budget -= 1;
        try {
          await handle('profile', plan, null);
        } catch (e) {
          s.failed += 1;
          log(JSON.stringify({ tool: KIND, kind: 'profile', result: 'error', errorCode: 'TV_MEDIA_MOVE_FAILED',
            message: String((e && e.message) || e).replace(/\d{7,}/g, (m) => `***${m.slice(-4)}`).slice(0, 200) }));
        }
      }
      log(`  tv_public_profiles: ko'rildi=${s.profilesScanned}, ko'chiriladi=${s.profilesToMove}, uid yo'q=${s.profilesNoUid}`);
    }
  }
  s.backup = backup;
  log(JSON.stringify({ tool: KIND, summary: { ...s, backup: backup ? path.basename(backup) : null } }));
  if (backup) {
    log(`Backup: ${backup}`);
    log(`TEKSHIRUV: node tools/migrate_tv_media_phone_free.js --project ${args.project} --verify "${backup}"`);
    log(`ROLLBACK:  node tools/migrate_tv_media_phone_free.js --project ${args.project} --rollback "${backup}" --apply`);
  }
  if (s.failed) process.exitCode = 1;
  return s;
}

function readBackup(file, project) {
  const lines = fs.readFileSync(path.resolve(file), 'utf8').split('\n').filter((l) => l.trim());
  const head = JSON.parse(lines[0] || '{}');
  if (head.kind !== KIND || head.project !== project) throw new Error('Backup boshqa loyiha/tur uchun');
  return { head, records: lines.slice(1).map((l) => JSON.parse(l)) };
}

/** Ҳужжат янги URL'дами, янги объект бор ва md5 эскисига тенгми. */
async function verify(deps, args) {
  const { db, ops } = deps;
  const log = deps.log || console.log;
  const { records } = readBackup(args.verify, args.project);
  const s = { records: records.length, docOk: 0, docOther: 0, objectOk: 0, objectBad: 0 };
  for (const r of records) {
    const ref = r.kind === 'badge' ? db.collection(r.col).doc(r.id)
      : db.collection(r.kind === 'profile' ? 'tv_public_profiles' : 'tv_clips').doc(r.id);
    const snap = await ref.get();
    const cur = snap.exists ? (r.kind === 'badge' ? ((snap.data() || {}).video || {}).posterUrl : (snap.data() || {})[r.field]) : undefined;
    if (cur === r.to) s.docOk += 1; else s.docOther += 1;
    if (r.kind === 'badge') continue;
    const [a, b] = [await ops.meta(r.oldPath), await ops.meta(r.newPath)];
    if (b.exists && (!a.exists || a.md5 === b.md5)) s.objectOk += 1; else s.objectBad += 1;
  }
  log(JSON.stringify({ tool: KIND, verify: s }));
  if (s.objectBad) process.exitCode = 1;
  return s;
}

/** Ҳужжатларни эски URL'га қайтаради (фақат ҳали шу восита қўйган URL бўлса). Янги объектлар қолади (зарарсиз). */
async function rollback(deps, args) {
  const { db, admin } = deps;
  const log = deps.log || console.log;
  const FV = admin.firestore.FieldValue;
  if (args.apply && !writeAllowed(args)) throw new Error('--rollback --apply: emulator yo\'q — --allow-production kerak');
  const { records } = readBackup(args.rollback, args.project);
  const s = { mode: args.apply ? 'apply' : 'dry_run', records: records.length, restored: 0, skipped: 0 };
  const byClip = new Map();
  for (const r of records) {
    if (r.kind !== 'clip') continue;
    if (!byClip.has(r.id)) byClip.set(r.id, []);
    byClip.get(r.id).push({ field: r.field, from: r.to, to: r.from });
  }
  for (const r of records) {
    if (r.kind === 'clip') continue;
    if (!args.apply) continue;
    const ok = r.kind === 'badge' ? await swapBadge(db, r.col, r.id, r.clipId, r.to, r.from) : await swapProfile(db, r.id, r.to, r.from);
    if (ok) s.restored += 1; else s.skipped += 1;
  }
  for (const [id, changes] of byClip) {
    if (!args.apply) continue;
    const done = await swapClipUrls(db, FV, id, changes);
    s.restored += done.length;
    s.skipped += changes.length - done.length;
  }
  log(JSON.stringify({ tool: KIND, rollback: s }));
  return s;
}

function initDeps(args) {
  const admin = require('firebase-admin');
  if (!admin.apps.length) {
    const emu = !!process.env.FIRESTORE_EMULATOR_HOST;
    admin.initializeApp(emu ? { projectId: args.project, storageBucket: args.bucket }
      : { projectId: args.project, storageBucket: args.bucket, credential: admin.credential.applicationDefault() });
  }
  return { admin, db: admin.firestore(), auth: admin.auth(), ops: gcsOps(admin.storage().bucket(args.bucket)) };
}

async function main(argv = process.argv.slice(2)) {
  const args = parseArgs(argv);
  if (!args.project) throw new Error('--project <id> majburiy');
  if (args.verify === '' || args.rollback === '') throw new Error('backup fayli berilmadi');
  if (!['all', 'clips', 'profiles'].includes(args.only)) throw new Error('--only clips|profiles');
  console.log(`${args.apply ? 'APPLY' : 'DRY RUN'} — loyiha ${args.project} | ${process.env.FIRESTORE_EMULATOR_HOST
    ? `emulator ${process.env.FIRESTORE_EMULATOR_HOST}` : 'PRODUCTION (Admin SDK)'}`);
  const deps = initDeps(args);
  if (args.verify) return verify(deps, args);
  if (args.rollback) return rollback(deps, args);
  return migrate(deps, args);
}

if (require.main === module) {
  main().catch((e) => {
    console.error(String(e.message || e).replace(/\d{7,}/g, (m) => `***${m.slice(-4)}`));
    process.exit(1);
  });
}

module.exports = {
  KIND, UID_ROOT_OF, parseArgs, writeAllowed, parsePhoneMedia, targetPathOf, downloadUrlOf, planClip, planProfile,
  uidsForPhones, ensureCopy, migrate, verify, rollback, main,
};
