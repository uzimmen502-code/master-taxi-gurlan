/**
 * ДЎКОН / БОЗОР МАҲСУЛОТИ — ЎЧИРИЛГАНИНИ ТОЗАЛАШ (эга 2026-12-03: «абадий қолмасин, ўчирилсин»).
 *
 * Эга маҳсулотни ўчирганда илова `tv_shop_items/{id}.status = 'deleted'` ёзади (юмшоқ; rules эгага ҳолатдан фақат
 * шу ўтишни беради, ўчирилган тикланмайди). Шу модул:
 *   1) маҳсулот расмларини Storage'дан ўчиради — ФАҚАТ ўз bucket'имиз ва ЭГАНИНГ ЎЗ папкаси `tv_shop/{эга}/{файл}`
 *      (илова `TvStorageService.uploadShopPhoto`, сервер `business_catalog_import`/`bulk_images` шу ерга ёзади).
 *      Бошқа ҳужжат ҳали ишлатаётган расм ЎЧИРИЛМАЙДИ: бошқа (ўчирилмаган) маҳсулот `photoUrls`/`photoUrl`,
 *      Супермаркет таклифи `platform_products.imageUrls`/`imageUrl` («ҳамкорлик таклифи» шакли маҳсулот расми
 *      URL'ини олади), Улгуржи `wholesale_products.imageUrls`. Текширувда хато — расм қолади (хавфсиз томон);
 *   2) ҳужжатни ТРАНЗАКЦИЯДА ўчиради — ҳали ҳам `deleted` бўлса (орада импорт ўша ID билан қайта яратган бўлса —
 *      тегилмайди) + `admin_audit` (`shop_item_purge`: эга, ном, нарх, расм саноғи — расм URL'сиз; 41-банд).
 * Расм ўчиришда хато бўлса ҳужжат ҚОЛАДИ (`deleted`): акс ҳолда расм етим бўлиб, уни топиб бўлмас эди. Қайта
 * уриниш — `tools/purge_deleted_shop_items.js` (шу функциянинг ўзи).
 *
 * Тарих учун tombstone ШАРТ ЭМАС (текширилди 2026-12-03): ҳужжатни ID бўйича «жонли» ўқийдиган тарих оқими йўқ —
 * буюртма (`business_orders` — сатрда ном/нарх нусхаси), deal чат (`deal_chats` — фақат очишда текширади, нусха
 * чатда), ❤ танланганлар (нусха + «Мавжуд эмас»), AVAGram клипи «Дўкон» тугмаси ва қидирув (йўқ бўлса — хабар).
 *
 * Триггер `onShopItemDeletedPurge` (tv_shop_items onUpdate): фақат ҳолат ҲОЗИР `deleted`га ўтганда (аввал ҳам
 * `deleted` бўлса — ишланган ёки қолдиқ, қолдиқни восита тозалайди). Идемпотент: қайта етказилса ҳужжат йўқ
 * ('gone'), расм ўчириш `ignoreNotFound`.
 */
'use strict';

const { storageBucketsFor } = require('./realty_guards');
const fnCaps = require('./function_caps'); // maxInstances чегаралари (эга 2026-12-06)

const ITEMS = 'tv_shop_items';
const ADMIN_AUDIT = 'admin_audit';
const DELETED = 'deleted';
const PHOTO_FOLDER = 'tv_shop';
/** Маҳсулотда ≤ 7 расм (rules) + `photoUrl` + импорт рўйхати — ортиғи ўқилмайди. */
const MAX_URLS = 20;
/** Расм бошқа жойда ишлатилаяптими — шу сўровлар (ягона майдонли автоматик индекслар). */
const PHOTO_REFS = Object.freeze([
  [ITEMS, 'photoUrls', 'array-contains'],
  [ITEMS, 'photoUrl', '=='],
  ['platform_products', 'imageUrls', 'array-contains'],
  ['platform_products', 'imageUrl', '=='],
  ['wholesale_products', 'imageUrls', 'array-contains'],
]);

/** Соф: ҳужжатдаги расм URL'лари (такрорсиз, чегара [MAX_URLS]). */
function photoUrlsOf(d) {
  const x = d || {};
  const out = [];
  const add = (u) => {
    if (typeof u === 'string' && u && !out.includes(u)) out.push(u);
  };
  if (Array.isArray(x.photoUrls)) x.photoUrls.forEach(add);
  add(x.photoUrl);
  if (Array.isArray(x.importImages)) x.importImages.forEach((i) => add(i && i.url));
  return out.slice(0, MAX_URLS);
}

/**
 * Соф: ўчириладиган Storage объекти ёки `null`. Шарт: `https://firebasestorage.googleapis.com/v0/b/<bucket>/o/…`,
 * bucket [buckets] ичида (рўйхат бўш — ҳеч нарса ўчирилмайди), йўл АЙНАН `tv_shop/<эга>/<файл>` (storage.rules
 * шакли), `<эга>` каноник кўринишда маҳсулот эгаси [ownerUid] га тенг; `..`/бўш бўлак — рад.
 * [folder] — илдиз папка (сукут `tv_shop`; эски Аралаш эълони расмлари учун `ads`, 2026-12-07).
 */
function ownShopPhotoObjectOf(url, ownerUid, canon, buckets, folder = PHOTO_FOLDER) {
  let u;
  try {
    u = new URL(String(url));
  } catch (_) {
    return null;
  }
  if (u.protocol !== 'https:' || u.hostname !== 'firebasestorage.googleapis.com') return null;
  const m = /^\/v0\/b\/([^/]+)\/o\/(.+)$/.exec(u.pathname);
  if (!m || !Array.isArray(buckets) || !buckets.includes(m[1])) return null;
  let path;
  try {
    path = decodeURIComponent(m[2]);
  } catch (_) {
    return null;
  }
  const parts = path.split('/');
  if (parts.length !== 3 || parts[0] !== folder) return null;
  if (parts.some((s) => s === '' || s === '.' || s === '..')) return null;
  if (!ownerUid || canon(parts[1]) !== ownerUid) return null;
  return { bucket: m[1], path };
}

/**
 * Расм бошқа ҳужжатда ҳали ишлатилаяптими (шу ҳужжат ва бошқа ЎЧИРИЛГАН маҳсулотлар ҳисобланмайди).
 * `opts` (2026-12-07, муддати ўтган Аралаш расмлари — expired_photo_purge.js): ўз коллекцияси (`selfCollection`)
 * ва сўровлар рўйхати (`refs`) — сукут бўйича аввалгидек (tv_shop_items, PHOTO_REFS).
 */
async function photoInUseElsewhere(db, url, selfId, { selfCollection = ITEMS, refs = PHOTO_REFS } = {}) {
  for (const [col, field, op] of refs) {
    const snap = await db.collection(col).where(field, op, url).limit(10).get();
    const used = snap.docs.some((d) => !((col === selfCollection && d.id === selfId)
      || (col === ITEMS && (d.data() || {}).status === DELETED)));
    if (used) return true;
  }
  return false;
}

/** Storage'нинг ҳақиқий ўчириши (тестда `deleteObject` алмаштирилади). */
function realDeleteObject(admin) {
  return (o) => admin.storage().bucket(o.bucket).file(o.path).delete({ ignoreNotFound: true });
}

/** Лойиҳа bucket'лари (realty билан бир хил манба). */
function projectBuckets(admin) {
  let configured = '';
  try { configured = (admin.app().options || {}).storageBucket || ''; } catch (_) { /* созлама йўқ */ }
  return storageBucketsFor(process.env.GCLOUD_PROJECT || process.env.GCP_PROJECT || '', configured);
}

/**
 * Битта маҳсулотни тозалайди. ctx: { db, admin, canon, buckets, deleteObject, actor, via }.
 * → { result: 'purged' | 'gone' | 'not_deleted' | 'photos_failed', photos: { deleted, kept, skipped, failed } }.
 */
async function purgeDeletedShopItem(ctx, itemId) {
  const { db, admin, canon, buckets, deleteObject, actor, via } = ctx;
  const photos = { deleted: 0, kept: 0, skipped: 0, failed: 0 };
  const ref = db.collection(ITEMS).doc(itemId);
  const snap = await ref.get();
  if (!snap.exists) return { result: 'gone', photos };
  const d = snap.data() || {};
  if (d.status !== DELETED) return { result: 'not_deleted', photos };
  const owner = canon(String(d.ownerPhone || ''));
  for (const url of photoUrlsOf(d)) {
    const obj = ownShopPhotoObjectOf(url, owner, canon, buckets);
    if (!obj) { photos.skipped += 1; continue; }
    let shared;
    try {
      shared = await photoInUseElsewhere(db, url, itemId);
    } catch (_) {
      shared = true; // текшира олмадик — ўчирмаймиз
    }
    if (shared) { photos.kept += 1; continue; }
    try {
      await deleteObject(obj);
      photos.deleted += 1;
    } catch (_) {
      photos.failed += 1;
    }
  }
  if (photos.failed) return { result: 'photos_failed', photos };
  const FV = admin.firestore.FieldValue;
  const result = await db.runTransaction(async (t) => {
    const s = await t.get(ref);
    if (!s.exists) return 'gone';
    const cur = s.data() || {};
    if (cur.status !== DELETED) return 'not_deleted';
    t.delete(ref);
    t.set(db.collection(ADMIN_AUDIT).doc(), {
      kind: 'shop_item_purge', actor, via, target: `${ITEMS}/${itemId}`,
      ownerPhone: canon(String(cur.ownerPhone || '')),
      title: String(cur.title || '').slice(0, 120),
      price: Number.isSafeInteger(cur.price) ? cur.price : null,
      businessId: typeof cur.businessId === 'string' && cur.businessId ? cur.businessId : null,
      photos, at: FV.serverTimestamp(),
    });
    return 'purged';
  });
  return { result, photos };
}

function attachShopItemPurge(exportsObj, deps) {
  const { functions, db, admin, canonicalUid } = deps;
  exportsObj.onShopItemDeletedPurge = functions.runWith(fnCaps.trigger()).firestore
    .document(`${ITEMS}/{itemId}`)
    .onUpdate(async (change, context) => {
      const after = change.after.data() || {};
      const before = change.before.data() || {};
      if (after.status !== DELETED || before.status === DELETED) return null;
      const t0 = Date.now();
      const itemId = context.params.itemId;
      try {
        const out = await purgeDeletedShopItem({
          db, admin, canon: canonicalUid, buckets: projectBuckets(admin),
          deleteObject: deps.deleteStorageObject || realDeleteObject(admin),
          actor: 'system:onShopItemDeletedPurge', via: 'trigger',
        }, itemId);
        console.log(JSON.stringify({
          module: 'shop_item_purge', action: 'onShopItemDeletedPurge', itemId, result: out.result,
          ...(out.result === 'photos_failed' ? { errorCode: 'SHOP_ITEM_PHOTO_DELETE_FAILED' } : {}),
          photos: out.photos, durationMs: Date.now() - t0,
        }));
      } catch (e) {
        console.error(JSON.stringify({
          module: 'shop_item_purge', action: 'onShopItemDeletedPurge', itemId, result: 'error',
          errorCode: 'SHOP_ITEM_PURGE_FAILED', message: String((e && e.message) || e).slice(0, 200), durationMs: Date.now() - t0,
        }));
      }
      return null;
    });
}

module.exports = {
  attachShopItemPurge, purgeDeletedShopItem, photoUrlsOf, ownShopPhotoObjectOf, photoInUseElsewhere,
  realDeleteObject, projectBuckets, ITEMS, DELETED, PHOTO_REFS,
};
