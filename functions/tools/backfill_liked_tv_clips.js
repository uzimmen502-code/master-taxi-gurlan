/**
 * AVAGram лайк кўзгуси — МАВЖУД лайклар учун (эга 2026-12-15): `tv_clips/{clipId}/likes/{likerId}` →
 * `users/{likerId}/liked_tv_clips/{clipId}`. Янги лайкларни `onTvClipLikeWritten` триггери ёзади
 * (functions/tv_liked_mirror.js — кўзгу шакли ва тенглаштириш қоидаси ўша ерда, бу восита уни ишлатади).
 *
 * Тартиб: аввал функция deploy (триггер жонли), кейин шу восита — орада босилган лайклар ҳам қамралади.
 * Илова кўзгуни фақат `config/tv_feed.likedMirrorRead == true` бўлганда ўқийди — байроқ шу воситадан КЕЙИН ёқилади.
 *
 * Хавфсизлик (27, 28-банд): DRY RUN — сукут; `--project` МАЖБУРИЙ (сукут йўқ — prod'га адашиб ёзилмасин).
 *   - Скан: collectionGroup('likes') ҳужжат ID бўйича саҳифалаб (майдонсиз проекция); фақат `tv_clips/{id}/likes/{id}`.
 *   - `--apply`: кўзгуси ЙЎҚ лайклар учун ≤ CHUNK тали ТРАНЗАКЦИЯЛАР — манба ва кўзгу транзакция ичида қайта ўқилади
 *     (орада лайк олинган бўлса — ёзилмайди; триггер билан пойга йўқ). Мавжуд кўзгуга тегилмайди, ҳеч нарса ўчирилмайди.
 *   - Аввал backup (NDJSON, ҳар саҳифа ёзувдан ОЛДИН): `functions/tools/backup/liked_tv_clips_<project>_<ts>.ndjson`
 *     — ёзиладиган кўзгулар рўйхати (likerId = телефон → файлни commit ҚИЛМАНГ, PII).
 *   - Прогресс ҳар саҳифада; якунда текширув: ёзилганлар қайта ўқилади + `likes`/кўзгу умумий сонлари.
 *   - Идемпотент: қайта ишга туширилса — «йўқ: 0», ёзув йўқ.
 * Rollback: `--rollback <backup.ndjson> [--apply]` — фақат шу восита ёзган кўзгуларни ўчиради. Кўзгу — ҳосила маълумот
 *   (манба `likes` ўзгармайди); аввал илова байроғини ўчиринг. Триггер жонли қолса, ўчирилган кўзгу кейинги лайк
 *   ўзгаришигача тикланмайди — тиклаш учун шу воситани қайта `--apply` қилинг.
 *
 * PRUNE (тенглаштириш, эга 2026-12-15 «ҳа, қўш»): `--prune` — манба лайки ЙЎҚ кўзгуларни ўчиради (йўқолган
 *   «ўчди» воқеаси, триггердан олдинги ҳолат). Тескари йўналиш (backfill) билан бир хил хавфсизлик:
 *   - Скан: collectionGroup('liked_tv_clips') ҳужжат ID бўйича саҳифалаб; фақат `users/{id}/liked_tv_clips/{id}`.
 *   - DRY RUN — сукут (ёзув ҳам, backup ҳам йўқ). `--apply`: ҳар саҳифада аввал backup (ўчириладиган кўзгуларнинг
 *     ТЎЛИҚ маълумоти: `liked_tv_clips_prune_<project>_<ts>.ndjson`), кейин ≤ CHUNK тали ТРАНЗАКЦИЯЛАР — манба ва
 *     кўзгу қайта ўқилади, фақат «манба йўқ, кўзгу бор» бўлса ўчирилади (триггер қоидаси `planMirror` билан бир хил;
 *     орада лайк қайтса — тегилмайди). `likes` ва `tv_clip_stats`га тегилмайди.
 *   - Текширув: ўчирилганлар қайта ўқилади (йўқ бўлиши керак) + умумий сонлар. Идемпотент: қайта — «ортиқча: 0».
 *   - Rollback: `--rollback <prune-backup> [--apply]` — backup'даги кўзгулар ҳозир ЙЎҚ бўлса, асл маълумоти
 *     (clipId, createdAt) билан қайта ёзилади (мавжудига тегилмайди).
 *
 *   node functions/tools/backfill_liked_tv_clips.js --project <id>                    # DRY RUN
 *   node functions/tools/backfill_liked_tv_clips.js --project <id> --apply
 *   node functions/tools/backfill_liked_tv_clips.js --project <id> --prune            # PRUNE DRY RUN
 *   node functions/tools/backfill_liked_tv_clips.js --project <id> --prune --apply
 *   node functions/tools/backfill_liked_tv_clips.js --project <id> --rollback <f> [--apply]   # иккала тур учун
 *   Эмулятор: FIRESTORE_EMULATOR_HOST=127.0.0.1:<port> … --project demo-xxx. Production — Admin SDK (ADC) керак.
 */
'use strict';

const fs = require('fs');
const path = require('path');
const { MIRROR_COLLECTION, mirrorData, mirrorRef, likeRef, planMirror } = require('../tv_liked_mirror');

const PAGE = 300;
const CHUNK = 100; // бир транзакцияда: 100 манба + 100 кўзгу ўқиш, ≤ 100 ёзув
const BACKUP_DIR = path.join(__dirname, 'backup');
const KIND = 'liked_tv_clips_backfill';
const PRUNE_KIND = 'liked_tv_clips_prune';

const tail4 = (v) => String(v || '').replace(/\D/g, '').slice(-4);

function parseArgs(argv) {
  const val = (flag) => {
    const i = argv.indexOf(flag);
    if (i < 0) return undefined;
    return argv[i + 1] && !argv[i + 1].startsWith('--') ? argv[i + 1] : '';
  };
  return {
    apply: argv.includes('--apply'), project: val('--project'), rollback: val('--rollback'), prune: argv.includes('--prune'),
  };
}

/** `tv_clips/{clipId}/likes/{likerId}` бўлса — {clipId, likerId}, бошқа `likes` (бошқа ота) — null. */
function parseLikePath(p) {
  const s = String(p || '').split('/');
  if (s.length !== 4 || s[0] !== 'tv_clips' || s[2] !== 'likes' || !s[1] || !s[3]) return null;
  return { clipId: s[1], likerId: s[3] };
}

/** `users/{likerId}/liked_tv_clips/{clipId}` бўлса — {clipId, likerId}, бошқа ота остидаги шу номли коллекция — null. */
function parseMirrorPath(p) {
  const s = String(p || '').split('/');
  if (s.length !== 4 || s[0] !== 'users' || s[2] !== MIRROR_COLLECTION || !s[1] || !s[3]) return null;
  return { clipId: s[3], likerId: s[1] };
}

/**
 * Backup учун Firestore қийматини JSON'га: Timestamp → {__ts: [seconds, nanoseconds]}; map/массив — ичма-ич.
 * Бошқа махсус тур (GeoPoint, DocumentReference, Bytes…) — хато (ёзувдан ОЛДИН, fail-closed): кўзгуда бўлмайди.
 */
function encodeValue(v) {
  if (v === null || ['string', 'number', 'boolean'].includes(typeof v)) return v;
  if (Array.isArray(v)) return v.map(encodeValue);
  if (typeof v === 'object' && typeof v.toMillis === 'function' && Number.isFinite(v.seconds)) {
    return { __ts: [v.seconds, v.nanoseconds] };
  }
  if (typeof v === 'object' && Object.getPrototypeOf(v) === Object.prototype) {
    const out = {};
    for (const [k, x] of Object.entries(v)) out[k] = encodeValue(x);
    return out;
  }
  throw new Error(`BACKUP_UNSUPPORTED_VALUE ${Object.prototype.toString.call(v)}`);
}

/** [encodeValue] тескариси. */
function decodeValue(v, Timestamp) {
  if (v === null || typeof v !== 'object') return v;
  if (Array.isArray(v)) return v.map((x) => decodeValue(x, Timestamp));
  if (Array.isArray(v.__ts) && Object.keys(v).length === 1) return new Timestamp(v.__ts[0], v.__ts[1]);
  const out = {};
  for (const [k, x] of Object.entries(v)) out[k] = decodeValue(x, Timestamp);
  return out;
}

function initDb(project) {
  const admin = require('firebase-admin');
  if (!admin.apps.length) {
    if (process.env.FIRESTORE_EMULATOR_HOST) admin.initializeApp({ projectId: project });
    else admin.initializeApp({ projectId: project, credential: admin.credential.applicationDefault() });
  }
  return { admin, db: admin.firestore() };
}

/** collectionGroup('likes') — ҳужжат ID бўйича саҳифалар (майдонсиз: фақат йўл ва createTime). */
async function* scanLikePages(db, admin) {
  let last = null;
  for (;;) {
    let q = db.collectionGroup('likes').select().orderBy(admin.firestore.FieldPath.documentId()).limit(PAGE);
    if (last) q = q.startAfter(last);
    const snap = await q.get();
    if (snap.size) yield snap.docs;
    if (snap.size < PAGE) break;
    last = snap.docs[snap.docs.length - 1];
  }
}

/** Кўзгуси йўқ жуфтлар (транзакциясиз ўқиш — режа учун). */
async function missingMirrors(db, pairs) {
  if (!pairs.length) return [];
  const snaps = await db.getAll(...pairs.map((p) => mirrorRef(db, p.likerId, p.clipId)));
  return pairs.filter((p, i) => !snaps[i].exists);
}

/**
 * Транзакцияда: манба ва кўзгу ЖОРИЙ ҳолати — манба бор, кўзгу йўқ бўлсагина ёзилади (триггер қоидаси билан бир хил).
 * Ўчириш йўқ (backfill фақат қўшади). Қайтаради: ёзилган жуфтлар.
 */
async function mirrorChunk(db, pairs) {
  return db.runTransaction(async (t) => {
    const likes = await t.getAll(...pairs.map((p) => likeRef(db, p.clipId, p.likerId)));
    const mirrors = await t.getAll(...pairs.map((p) => mirrorRef(db, p.likerId, p.clipId)));
    const written = [];
    pairs.forEach((p, i) => {
      if (planMirror(likes[i].exists, mirrors[i].exists) !== 'set') return;
      t.set(mirrors[i].ref, mirrorData(p.clipId, likes[i]));
      written.push(p);
    });
    return written;
  });
}

/** collectionGroup('liked_tv_clips') — ҳужжат ID бўйича саҳифалар (ТЎЛИҚ маълумот: backup учун; ҳужжат кичик). */
async function* scanMirrorPages(db, admin) {
  let last = null;
  for (;;) {
    let q = db.collectionGroup(MIRROR_COLLECTION).orderBy(admin.firestore.FieldPath.documentId()).limit(PAGE);
    if (last) q = q.startAfter(last);
    const snap = await q.get();
    if (snap.size) yield snap.docs;
    if (snap.size < PAGE) break;
    last = snap.docs[snap.docs.length - 1];
  }
}

/** Манба лайки йўқ кўзгулар (транзакциясиз ўқиш — режа учун). `rows`: {clipId, likerId, data}. */
async function orphanMirrors(db, rows) {
  if (!rows.length) return [];
  const snaps = await db.getAll(...rows.map((r) => likeRef(db, r.clipId, r.likerId)));
  return rows.filter((r, i) => !snaps[i].exists);
}

/**
 * Транзакцияда: манба ва кўзгу ЖОРИЙ ҳолати — «манба йўқ, кўзгу бор» бўлсагина ўчирилади (триггер қоидаси).
 * Қайтаради: ўчирилган жуфтлар.
 */
async function pruneChunk(db, pairs) {
  return db.runTransaction(async (t) => {
    const likes = await t.getAll(...pairs.map((p) => likeRef(db, p.clipId, p.likerId)));
    const mirrors = await t.getAll(...pairs.map((p) => mirrorRef(db, p.likerId, p.clipId)));
    const deleted = [];
    pairs.forEach((p, i) => {
      if (planMirror(likes[i].exists, mirrors[i].exists) !== 'delete') return;
      t.delete(mirrors[i].ref);
      deleted.push({ clipId: p.clipId, likerId: p.likerId });
    });
    return deleted;
  });
}

async function prune(db, admin, args) {
  const runAt = new Date();
  console.log(`PRUNE ${args.apply ? 'APPLY' : 'DRY RUN'} — loyiha ${args.project} | ${process.env.FIRESTORE_EMULATOR_HOST
    ? `emulator ${process.env.FIRESTORE_EMULATOR_HOST}` : 'PRODUCTION (Admin SDK)'}`);
  const stats = { scanned: 0, mirrors: 0, otherMirrors: 0, orphans: 0, deleted: 0, skippedInTx: 0, failedChunks: 0 };
  let backupFile = null;
  const deletedAll = [];
  let page = 0;
  for await (const docs of scanMirrorPages(db, admin)) {
    page += 1;
    stats.scanned += docs.length;
    const rows = [];
    for (const d of docs) {
      const p = parseMirrorPath(d.ref.path);
      if (p) rows.push({ ...p, data: d.data() || {} }); else stats.otherMirrors += 1;
    }
    stats.mirrors += rows.length;
    const orphans = await orphanMirrors(db, rows);
    stats.orphans += orphans.length;
    if (args.apply && orphans.length) {
      // Backup — ўчиришдан ОЛДИН, тўлиқ маълумот билан (кодлаш хатоси бўлса — ҳеч нарса ўчирилмайди).
      const lines = orphans.map((r) => JSON.stringify({ clipId: r.clipId, likerId: r.likerId, data: encodeValue(r.data) }));
      if (!backupFile) {
        fs.mkdirSync(BACKUP_DIR, { recursive: true });
        backupFile = path.join(BACKUP_DIR, `liked_tv_clips_prune_${args.project}_${runAt.toISOString().replace(/[:.]/g, '-')}.ndjson`);
        fs.writeFileSync(backupFile, `${JSON.stringify({ kind: PRUNE_KIND, project: args.project, createdAt: runAt.toISOString() })}\n`);
      }
      fs.appendFileSync(backupFile, lines.join('\n') + '\n');
      for (let i = 0; i < orphans.length; i += CHUNK) {
        const part = orphans.slice(i, i + CHUNK);
        try {
          const deleted = await pruneChunk(db, part);
          stats.deleted += deleted.length;
          stats.skippedInTx += part.length - deleted.length;
          deletedAll.push(...deleted);
        } catch (e) {
          stats.failedChunks += 1;
          console.error(`  sahifa ${page}, chunk ${i / CHUNK + 1} XATO (hech narsa o'chirilmadi, qayta ishga tushiring): ${String(e.message || e).replace(/\d{7,}/g, (m) => `***${m.slice(-4)}`)}`);
        }
      }
    }
    console.log(`  sahifa ${page}: ko'rildi=${stats.scanned}, ko'zgu=${stats.mirrors}, manbasiz (ortiqcha)=${stats.orphans}` +
      (args.apply ? `, o'chirildi=${stats.deleted}, tx'da o'tkazildi=${stats.skippedInTx}` : ''));
  }
  if (stats.otherMirrors) console.log(`  boshqa '${MIRROR_COLLECTION}' (users emas) — tegilmadi: ${stats.otherMirrors}`);
  if (!args.apply) {
    console.log(`PRUNE DRY RUN — o'chiriladi=${stats.orphans} (hech narsa o'zgarmadi). O'chirish: --prune --apply`);
    return { ...stats, backup: null };
  }

  // Текширув: ўчирилганлар ҳозир йўқ + умумий сонлар (орада лайк қайтса триггер кўзгуни қайта ёзиши мумкин).
  let verified = 0;
  for (let i = 0; i < deletedAll.length; i += PAGE) {
    const part = deletedAll.slice(i, i + PAGE);
    const snaps = await db.getAll(...part.map((p) => mirrorRef(db, p.likerId, p.clipId)));
    verified += snaps.filter((s) => !s.exists).length;
  }
  const likesTotal = await countGroup(db, 'likes');
  const mirrorsTotal = await countGroup(db, MIRROR_COLLECTION);
  console.log(`Natija: o'chirildi=${stats.deleted}/${stats.orphans}, tekshiruv (yo'q)=${verified}/${stats.deleted}, ` +
    `xato chunk=${stats.failedChunks}; jami likes=${likesTotal}, ko'zgu=${mirrorsTotal}`);
  console.log(`Yakuniy tekshiruv: --prune'ni --apply'siz qayta ishga tushiring → "manbasiz (ortiqcha)=0" kutiladi.`);
  if (backupFile) {
    console.log(`Backup: ${backupFile}`);
    console.log(`ROLLBACK: node functions/tools/backfill_liked_tv_clips.js --project ${args.project} --rollback "${backupFile}" --apply`);
  }
  if (stats.failedChunks || verified !== stats.deleted) process.exitCode = 1;
  return { ...stats, verified, likesTotal, mirrorsTotal, backup: backupFile };
}

async function countGroup(db, group) {
  try {
    return (await db.collectionGroup(group).count().get()).data().count;
  } catch (e) {
    return `UNKNOWN (${e.message || e})`;
  }
}

async function backfill(db, admin, args) {
  const runAt = new Date();
  console.log(`${args.apply ? 'APPLY' : 'DRY RUN'} — loyiha ${args.project} | ${process.env.FIRESTORE_EMULATOR_HOST
    ? `emulator ${process.env.FIRESTORE_EMULATOR_HOST}` : 'PRODUCTION (Admin SDK)'}`);
  const stats = { scanned: 0, tvLikes: 0, otherLikes: 0, missing: 0, written: 0, skippedInTx: 0, failedChunks: 0 };
  let backupFile = null;
  const writtenAll = [];
  let page = 0;
  for await (const docs of scanLikePages(db, admin)) {
    page += 1;
    stats.scanned += docs.length;
    const pairs = [];
    for (const d of docs) {
      const p = parseLikePath(d.ref.path);
      if (p) pairs.push(p); else stats.otherLikes += 1;
    }
    stats.tvLikes += pairs.length;
    const missing = await missingMirrors(db, pairs);
    stats.missing += missing.length;
    if (args.apply && missing.length) {
      if (!backupFile) {
        fs.mkdirSync(BACKUP_DIR, { recursive: true });
        backupFile = path.join(BACKUP_DIR, `liked_tv_clips_${args.project}_${runAt.toISOString().replace(/[:.]/g, '-')}.ndjson`);
        fs.writeFileSync(backupFile, `${JSON.stringify({ kind: KIND, project: args.project, createdAt: runAt.toISOString() })}\n`);
      }
      // Backup — ёзувдан ОЛДИН (узилиб қолса ҳам ёзилиши мумкин бўлганларнинг ҳаммаси рўйхатда).
      fs.appendFileSync(backupFile, missing.map((p) => JSON.stringify({ clipId: p.clipId, likerId: p.likerId })).join('\n') + '\n');
      for (let i = 0; i < missing.length; i += CHUNK) {
        const part = missing.slice(i, i + CHUNK);
        try {
          const written = await mirrorChunk(db, part);
          stats.written += written.length;
          stats.skippedInTx += part.length - written.length;
          writtenAll.push(...written);
        } catch (e) {
          stats.failedChunks += 1;
          console.error(`  sahifa ${page}, chunk ${i / CHUNK + 1} XATO (hech narsa yozilmadi, qayta ishga tushiring): ${String(e.message || e).replace(/\d{7,}/g, (m) => `***${m.slice(-4)}`)}`);
        }
      }
    }
    console.log(`  sahifa ${page}: ko'rildi=${stats.scanned}, tv likes=${stats.tvLikes}, ko'zgusi yo'q=${stats.missing}` +
      (args.apply ? `, yozildi=${stats.written}, tx'da o'tkazildi=${stats.skippedInTx}` : ''));
  }
  if (stats.otherLikes) console.log(`  boshqa 'likes' (tv_clips emas) — tegilmadi: ${stats.otherLikes}`);
  if (!args.apply) {
    console.log(`DRY RUN — yoziladi=${stats.missing} (hech narsa yozilmadi). Yozish: --apply`);
    return { ...stats, backup: null };
  }

  // Текширув: ёзилганлар ҳозир ҳам бор + умумий сонлар (орада триггер/лайк ўзгариши бўлса фарқ қилиши мумкин).
  let verified = 0;
  for (let i = 0; i < writtenAll.length; i += PAGE) {
    const part = writtenAll.slice(i, i + PAGE);
    const snaps = await db.getAll(...part.map((p) => mirrorRef(db, p.likerId, p.clipId)));
    verified += snaps.filter((s) => s.exists).length;
  }
  const likesTotal = await countGroup(db, 'likes');
  const mirrorsTotal = await countGroup(db, MIRROR_COLLECTION);
  console.log(`Natija: yozildi=${stats.written}/${stats.missing}, tekshiruv=${verified}/${stats.written}, ` +
    `xato chunk=${stats.failedChunks}; jami likes=${likesTotal} (tv_clips: ${stats.tvLikes} skan paytida), ko'zgu=${mirrorsTotal}`);
  console.log(`Yakuniy tekshiruv: shu buyruqni --apply'siz qayta ishga tushiring → "ko'zgusi yo'q=0" kutiladi.`);
  if (backupFile) {
    console.log(`Backup: ${backupFile}`);
    console.log(`ROLLBACK: node functions/tools/backfill_liked_tv_clips.js --project ${args.project} --rollback "${backupFile}" --apply`);
  }
  if (stats.failedChunks || verified !== stats.written) process.exitCode = 1;
  return { ...stats, verified, likesTotal, mirrorsTotal, backup: backupFile };
}

function readBackup(file, project) {
  const lines = fs.readFileSync(path.resolve(file), 'utf8').split('\n').filter((l) => l.trim());
  const head = JSON.parse(lines[0] || '{}');
  if (![KIND, PRUNE_KIND].includes(head.kind) || head.project !== project) throw new Error('Backup boshqa loyiha/tur uchun');
  return { kind: head.kind, rows: lines.slice(1).map((l) => JSON.parse(l)).filter((p) => p && p.clipId && p.likerId) };
}

/** Backup турига қараб: backfill — шу восита ёзган кўзгулар ўчирилади; prune — ўчирилган кўзгулар тикланади. */
async function rollback(db, admin, args) {
  const backup = readBackup(args.rollback, args.project);
  return backup.kind === PRUNE_KIND ? restorePruned(db, admin, args, backup.rows) : rollbackBackfill(db, args, backup.rows);
}

/**
 * Prune rollback: backup'даги кўзгу ҳозир ЙЎҚ бўлса — асл маълумоти билан `create` (мавжудига — жумладан орада
 * триггер ёзганига — тегилмайди; `create` пойгада ҳам устидан ёзмайди). Манба `likes`га тегилмайди.
 */
async function restorePruned(db, admin, args, rows) {
  const { Timestamp } = admin.firestore;
  const missing = [];
  for (let i = 0; i < rows.length; i += PAGE) {
    const part = rows.slice(i, i + PAGE);
    const snaps = await db.getAll(...part.map((p) => mirrorRef(db, p.likerId, p.clipId)));
    part.forEach((p, j) => { if (!snaps[j].exists) missing.push(p); });
  }
  console.log(`PRUNE ROLLBACK ${args.apply ? 'APPLY' : 'DRY RUN'} — tiklanadi=${missing.length}, bor (allaqachon)=${rows.length - missing.length}`);
  if (!args.apply) return { planned: missing.length };
  let done = 0;
  let failedChunks = 0;
  for (let i = 0; i < missing.length; i += CHUNK) {
    const part = missing.slice(i, i + CHUNK);
    const batch = db.batch();
    for (const p of part) batch.create(mirrorRef(db, p.likerId, p.clipId), decodeValue(p.data || {}, Timestamp));
    try {
      await batch.commit();
      done += part.length;
    } catch (e) {
      failedChunks += 1; // бирортаси орада пайдо бўлган бўлса — бутун бўлак қайтарилади; қайта ишга туширинг
      console.error(`  chunk ${i / CHUNK + 1} XATO: ${String(e.message || e).replace(/\d{7,}/g, (m) => `***${m.slice(-4)}`)}`);
    }
    console.log(`  ${done}/${missing.length} (oxirgi: …${tail4(part[part.length - 1].likerId)})`);
  }
  if (failedChunks) process.exitCode = 1;
  return { planned: missing.length, done, failedChunks };
}

/** Фақат backup'даги (шу восита ёзган) кўзгулар ўчирилади; манба `likes`га тегилмайди. */
async function rollbackBackfill(db, args, pairs) {
  const existing = [];
  for (let i = 0; i < pairs.length; i += PAGE) {
    const part = pairs.slice(i, i + PAGE);
    const snaps = await db.getAll(...part.map((p) => mirrorRef(db, p.likerId, p.clipId)));
    part.forEach((p, j) => { if (snaps[j].exists) existing.push(p); });
  }
  console.log(`ROLLBACK ${args.apply ? 'APPLY' : 'DRY RUN'} — o'chiriladi=${existing.length}, yo'q (allaqachon)=${pairs.length - existing.length}`);
  if (!args.apply) return { planned: existing.length };
  let done = 0;
  let failedChunks = 0;
  for (let i = 0; i < existing.length; i += PAGE) {
    const batch = db.batch();
    const part = existing.slice(i, i + PAGE);
    for (const p of part) batch.delete(mirrorRef(db, p.likerId, p.clipId));
    try {
      await batch.commit();
      done += part.length;
    } catch (e) {
      failedChunks += 1;
      console.error(`  chunk ${i / PAGE + 1} XATO: ${e.message || e}`);
    }
    console.log(`  ${done}/${existing.length} (oxirgi: …${tail4(part[part.length - 1].likerId)})`);
  }
  if (failedChunks) process.exitCode = 1;
  return { planned: existing.length, done, failedChunks };
}

async function main(argv = process.argv.slice(2)) {
  const args = parseArgs(argv);
  if (!args.project) throw new Error('--project <id> majburiy');
  if (args.rollback === '') throw new Error('--rollback <backup.ndjson> fayli berilmadi');
  if (args.rollback && args.prune) throw new Error('--rollback va --prune birga emas (backup turi o\'zi aniqlanadi)');
  const { db, admin } = initDb(args.project);
  if (args.rollback) return rollback(db, admin, args);
  return args.prune ? prune(db, admin, args) : backfill(db, admin, args);
}

if (require.main === module) {
  main().catch((e) => { console.error(e.message || e); process.exit(1); });
}

module.exports = {
  parseArgs, parseLikePath, parseMirrorPath, missingMirrors, mirrorChunk, orphanMirrors, pruneChunk, encodeValue, decodeValue,
  main, PAGE, CHUNK,
};
