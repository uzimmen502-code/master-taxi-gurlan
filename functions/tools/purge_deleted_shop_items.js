/**
 * ЎЧИРИЛГАН МАҲСУЛОТЛАР ҚОЛДИҒИНИ ТОЗАЛАШ — бир марталик восита (эга 2026-12-03: «абадий қолмасин, ўчирилсин»).
 *
 * Янги ўчирилганларини `onShopItemDeletedPurge` триггери тозалайди; бу восита триггергача (ёки расм ўчиришда хато
 * бўлиб) қолган `tv_shop_items` (`status == 'deleted'`) ҳужжатлари учун. Мантиқ — ЯГОНА манба
 * `functions/shop_item_purge.js` `purgeDeletedShopItem` (7-банд): эганинг ўз `tv_shop/{эга}/…` расмлари
 * (бошқа ҳужжат ишлатмаётганлари) Storage'дан, кейин ҳужжат транзакцияда (ҳали ҳам `deleted` бўлса) + ҳар бирига
 * `admin_audit` (`shop_item_purge`, via 'tool'). Расм ўчмаса — ҳужжат қолади, ҳисоботда кўрсатилади.
 *
 * Хавфсизлик (27, 28, 41-банд):
 *   - DRY RUN — сукут: сон + намуна ID'лар + расм саноғи; ҳеч нарса ёзилмайди.
 *   - `--backup <file>` — барча нишон ҳужжатлар JSON'и (маълумот ва расм URL'лари билан). Файл аллақачон бўлса — рад
 *     (эски заҳира устидан ёзилмайди). Ёзилгач қайта ўқиб сон текширилади. git'га ҚЎШМАНГ — телефон рақамлари бор.
 *   - `--apply` — ФАҚАТ шу ишга туширишда `--backup` ёзилган бўлса (бўлмаса — рад, exit 2). Заҳирадаги ID'лар
 *     ≤ 200 тадан бўлакларда, бўлак ичида кичик параллеллик; ҳар бўлакдан кейин прогресс; якунда текширув
 *     (қолган `deleted` сони ва заҳирадаги ҳар ID ҳолати).
 *   - `--project <id>` ШАРТ. Ишлаб чиқаришда ишга тушириш — ФАҚАТ эга қарори билан.
 *   - Қайтариш: ҳужжатни заҳирадан тиклаш мумкин (ҳолати `deleted` бўлгани учун харидорга кўринмайди); ўчирилган
 *     расм файллари қайтмайди (бу — вазифанинг мақсади).
 *
 *   node functions/tools/purge_deleted_shop_items.js --project <id>                                   # DRY RUN
 *   node functions/tools/purge_deleted_shop_items.js --project <id> --backup functions/tools/backup/purge-shop-items.json
 *   node functions/tools/purge_deleted_shop_items.js --project <id> --backup functions/tools/backup/purge-shop-items.json --apply
 */
'use strict';

const fs = require('fs');
const path = require('path');
const purge = require('../shop_item_purge');

const KIND = 'purge_deleted_shop_items';
const ACTOR = 'tool:purge_deleted_shop_items';
const CHUNK = 200;
const PARALLEL = 5;
const SAMPLE = 10;

function parseArgs(argv) {
  const get = (name) => {
    const eq = argv.find((x) => x.startsWith(`--${name}=`));
    if (eq) return eq.slice(name.length + 3);
    const i = argv.indexOf(`--${name}`);
    return i >= 0 && argv[i + 1] && !argv[i + 1].startsWith('--') ? argv[i + 1] : '';
  };
  return { project: get('project'), backup: get('backup'), apply: argv.includes('--apply') };
}

function toJson(v) {
  if (v && typeof v.toDate === 'function') return { _ts: v.toDate().toISOString() };
  if (Array.isArray(v)) return v.map(toJson);
  if (v && typeof v === 'object') return Object.fromEntries(Object.entries(v).map(([k, x]) => [k, toJson(x)]));
  return v;
}

const maskPhone = (p) => `***${String(p || '').replace(/\D/g, '').slice(-4)}`;

/** Барча `status == deleted` ҳужжатлар (ID тартибида, саҳифалаб). */
async function listDeleted(db, admin) {
  const FP = admin.firestore.FieldPath.documentId();
  const out = [];
  let last = null;
  for (;;) {
    let q = db.collection(purge.ITEMS).where('status', '==', purge.DELETED).orderBy(FP).limit(CHUNK);
    if (last) q = q.startAfter(last);
    const snap = await q.get();
    if (snap.empty) break;
    out.push(...snap.docs);
    last = snap.docs[snap.docs.length - 1];
    if (snap.size < CHUNK) break;
  }
  return out;
}

/** Кичик ҳовуз: [items] ни [n] параллел. */
async function pool(items, n, fn) {
  let i = 0;
  const workers = Array.from({ length: Math.min(n, items.length) }, async () => {
    while (i < items.length) {
      const idx = i;
      i += 1;
      await fn(items[idx], idx);
    }
  });
  await Promise.all(workers);
}

/**
 * Асосий иш (тест шуни чақиради). deps: { db, admin, canon, buckets, deleteObject, log }.
 * → { mode, total, sample, backupFile?, summary?, remainingDeleted?, notPurged? } ; рад — `{ refused: <сабаб> }`.
 */
async function run(args, deps) {
  const { db, admin, canon, buckets, deleteObject } = deps;
  const log = deps.log || ((s) => console.log(s));
  if (!args.project) return { refused: 'PROJECT_REQUIRED' };
  if (args.apply && !args.backup) return { refused: 'BACKUP_REQUIRED' };
  if (args.backup && fs.existsSync(args.backup)) return { refused: 'BACKUP_EXISTS' };

  const docs = await listDeleted(db, admin);
  let photoTotal = 0;
  let ownPhotos = 0;
  for (const d of docs) {
    const x = d.data() || {};
    const urls = purge.photoUrlsOf(x);
    photoTotal += urls.length;
    const owner = canon(String(x.ownerPhone || ''));
    ownPhotos += urls.filter((u) => purge.ownShopPhotoObjectOf(u, owner, canon, buckets)).length;
  }
  const sample = docs.slice(0, SAMPLE).map((d) => d.id);
  log(`${args.apply ? 'APPLY' : 'DRY RUN'}: project ${args.project}; status=deleted: ${docs.length}; `
    + `расм URL: ${photoTotal} (ўз папкаси: ${ownPhotos}); намуна: ${sample.join(', ') || '-'}`);
  docs.slice(0, SAMPLE).forEach((d) => {
    const x = d.data() || {};
    log(`  ${d.id} · эга ${maskPhone(x.ownerPhone)} · ${String(x.title || '').slice(0, 60)} · расм ${purge.photoUrlsOf(x).length}`);
  });

  const out = { mode: args.apply ? 'apply' : (args.backup ? 'backup' : 'dry-run'), total: docs.length, sample, photoTotal, ownPhotos };
  if (!args.backup) {
    log('DRY RUN — ҳеч нарса ёзилмади (--backup <file> — заҳира; --backup <file> --apply — тозалаш).');
    return out;
  }

  const payload = {
    kind: KIND, project: args.project, createdAt: new Date().toISOString(), count: docs.length,
    docs: docs.map((d) => ({ id: d.id, photoUrls: purge.photoUrlsOf(d.data()), data: toJson(d.data()) })),
  };
  fs.mkdirSync(path.dirname(path.resolve(args.backup)), { recursive: true });
  fs.writeFileSync(args.backup, JSON.stringify(payload, null, 1), 'utf8');
  const reread = JSON.parse(fs.readFileSync(args.backup, 'utf8'));
  if (reread.kind !== KIND || !Array.isArray(reread.docs) || reread.docs.length !== docs.length) {
    return { ...out, refused: 'BACKUP_VERIFY_FAILED' };
  }
  out.backupFile = args.backup;
  log(`заҳира: ${args.backup} (${docs.length} ҳужжат; git'га қўшманг — телефон рақамлари бор)`);
  if (!args.apply) return out;

  const ctx = { db, admin, canon, buckets, deleteObject, actor: ACTOR, via: 'tool' };
  const ids = reread.docs.map((d) => d.id);
  const summary = { purged: 0, gone: 0, not_deleted: 0, photos_failed: 0, error: 0, photosDeleted: 0, photosKept: 0 };
  const notPurged = [];
  for (let i = 0; i < ids.length; i += CHUNK) {
    const part = ids.slice(i, i + CHUNK);
    await pool(part, PARALLEL, async (id) => {
      try {
        const r = await purge.purgeDeletedShopItem(ctx, id);
        summary[r.result] = (summary[r.result] || 0) + 1;
        summary.photosDeleted += r.photos.deleted;
        summary.photosKept += r.photos.kept;
        if (r.result !== 'purged' && r.result !== 'gone') notPurged.push(`${id}:${r.result}`);
      } catch (e) {
        summary.error += 1;
        notPurged.push(`${id}:error:${String((e && e.message) || e).slice(0, 80)}`);
      }
    });
    log(`прогресс ${Math.min(i + CHUNK, ids.length)}/${ids.length} ${JSON.stringify(summary)}`);
  }
  const remaining = (await listDeleted(db, admin)).length;
  log(`ТЕКШИРУВ: ҳали status=deleted: ${remaining} (тозаланмаган: ${notPurged.length}); ${JSON.stringify(summary)}`);
  notPurged.slice(0, 50).forEach((x) => log(`  қолди ${x}`));
  return { ...out, summary, remainingDeleted: remaining, notPurged };
}

async function main() {
  const args = parseArgs(process.argv.slice(2));
  if (!args.project) {
    console.log('--project <id> шарт (DRY RUN сукут; --backup <file> — заҳира; --backup <file> --apply — тозалаш).');
    process.exit(2);
  }
  if (args.apply && !args.backup) {
    console.log('РАД: --apply фақат шу ишга туширишда --backup <file> ёзилганда.');
    process.exit(2);
  }
  const admin = require('firebase-admin');
  admin.initializeApp({ projectId: args.project });
  const db = admin.firestore();
  const canon = (v) => {
    const d = String(v == null ? '' : v).replace(/\D/g, '');
    return d.length === 9 ? `998${d}` : d;
  };
  process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || args.project;
  const res = await run(args, {
    db, admin, canon, buckets: purge.projectBuckets(admin), deleteObject: purge.realDeleteObject(admin),
  });
  if (res.refused) {
    console.log(`РАД: ${res.refused}`);
    process.exit(2);
  }
}

module.exports = { run, parseArgs, listDeleted, KIND, ACTOR, CHUNK };

if (require.main === module) {
  main().then(() => process.exit(0)).catch((e) => { console.error('FAILED:', e.message || e); process.exit(1); });
}
