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
 *
 * 2026-12-18 (Тилла бозори аудити, 1б): ўша триггер яна
 *   - ТАҲРИРДА олиб ташланган расмларни ўчиради (`planRemovedPhotos`: аввал бор, энди ҳеч бир расм майдонида йўқ URL).
 *     Сервернинг ўз ёзувлари тегилмайди: телефонсиз папкага кўчириш (`mediaRelocatedAt` / кўчириш жуфти) ва 3 ойлик
 *     расм тозалаш (`photosPurgedAt` / `photoPurgePaths`) — бу ерда ўчирилмайди;
 *   - 320 / 1600 px рўйхатлари (`photoThumbs`, `photoZoom`) ҳам тозаланади (ўз майдони бўйича бошқа ҳужжатда текширилади);
 *   - телефонсиз папка `tv_shop_u/<uid>/<файл>` (махфийлик 2-қисм): эга uid'и СЕРВЕРДА телефондан (Auth) олинади,
 *     ҳужжатдаги `ownerUid`га ишонилмайди; аниқланмаса — файл қолади (хавфсиз томон).
 * Янги триггер `onShopItemHardDeletedPurge` (onDelete): ҳужжат БУТУНЛАЙ ўчирилса (эга/админ, `deleted` ҳолатидан
 * эмас) — ўша қоидалар билан расмлар ўчади. Иккала триггер `tv_shop_items`га ЁЗМАЙДИ — цикл йўқ.
 */
'use strict';

const { storageBucketsFor } = require('./realty_guards');
const fnCaps = require('./function_caps'); // maxInstances чегаралари (эга 2026-12-06)
const { TV_SHOP_UID_ROOT, uidOwnedStoragePath, isMediaRelocationPair } = require('./tv_clip_media_path');

const ITEMS = 'tv_shop_items';
const ADMIN_AUDIT = 'admin_audit';
const DELETED = 'deleted';
const PHOTO_FOLDER = 'tv_shop';
/** Маҳсулотда ≤ 7 расм × 3 ўлчам (Тилла бозори) + `photoUrl` + импорт рўйхати — ортиғи ўқилмайди. */
const MAX_URLS = 30;
/** Расм бошқа жойда ишлатилаяптими — шу сўровлар (ягона майдонли автоматик индекслар). */
const PHOTO_REFS = Object.freeze([
  [ITEMS, 'photoUrls', 'array-contains'],
  [ITEMS, 'photoUrl', '=='],
  ['platform_products', 'imageUrls', 'array-contains'],
  ['platform_products', 'imageUrl', '=='],
  ['wholesale_products', 'imageUrls', 'array-contains'],
]);
/** Ўлчамли рўйхатлар (Тилла бозори, 2026-12-18): 320 px ва 1600 px, `photoUrls` тартибида. */
const SIZE_FIELDS = Object.freeze(['photoThumbs', 'photoZoom']);
/** Ўлчамли расм бошқа ҳужжатда — фақат ўз майдони бўйича (бошқа жой бу файлларни олмайди). */
const SIZE_REFS = Object.freeze({
  photoThumbs: Object.freeze([[ITEMS, 'photoThumbs', 'array-contains']]),
  photoZoom: Object.freeze([[ITEMS, 'photoZoom', 'array-contains']]),
});

/** Соф: ҳужжатдаги расмлар `[{url, field}]` (field: 'main' | 'photoThumbs' | 'photoZoom'), такрорсиз, [MAX_URLS]. */
function photoEntriesOf(d) {
  const x = d || {};
  const out = [];
  const seen = new Set();
  const add = (u, field) => {
    if (typeof u === 'string' && u && !seen.has(u)) { seen.add(u); out.push({ url: u, field }); }
  };
  if (Array.isArray(x.photoUrls)) x.photoUrls.forEach((u) => add(u, 'main'));
  add(x.photoUrl, 'main');
  if (Array.isArray(x.importImages)) x.importImages.forEach((i) => add(i && i.url, 'main'));
  for (const f of SIZE_FIELDS) if (Array.isArray(x[f])) x[f].forEach((u) => add(u, f));
  return out.slice(0, MAX_URLS);
}

/** Соф: ҳужжатдаги расм URL'лари (такрорсиз, чегара [MAX_URLS]). */
function photoUrlsOf(d) {
  return photoEntriesOf(d).map((e) => e.url);
}

const millisOf = (v) => (v && typeof v.toMillis === 'function' ? v.toMillis() : null);

/**
 * Соф: таҳрирда олиб ташланган расмлар (`[{url, field}]`). Бўш рўйхат — ҳеч нарса қилинмайди:
 * ҳужжат ўчирилган/ўчирилаётган (тўлиқ тозалаш бошқа йўлда), сервер кўчириши (`mediaRelocatedAt` ўзгарди) ёки 3 ойлик
 * тозалаш ёзуви (`photosPurgedAt` ўзгарди / `photoPurgePaths` бор). Кўчириш жуфти (`tv_shop` ↔ `tv_shop_u`, ўша ном)
 * бўлган URL ҳам ташланади.
 */
function planRemovedPhotos(before, after) {
  const b = before || {};
  const a = after || {};
  if (b.status === DELETED || a.status === DELETED) return [];
  if (millisOf(a.mediaRelocatedAt) !== millisOf(b.mediaRelocatedAt)) return [];
  if (millisOf(a.photosPurgedAt) !== millisOf(b.photosPurgedAt)) return [];
  if (Array.isArray(a.photoPurgePaths) && a.photoPurgePaths.length) return [];
  const now = photoUrlsOf(a);
  const nowSet = new Set(now);
  return photoEntriesOf(b).filter((e) => !nowSet.has(e.url)
    && !now.some((u) => isMediaRelocationPair(e.url, u, PHOTO_FOLDER, TV_SHOP_UID_ROOT)));
}

/** Соф: Firebase Storage URL → `{bucket, path}` (ўз bucket'имиз, https, `..`/бўш бўлаксиз 3 бўлакли йўл) ёки null. */
function storageObjectOf(url, buckets) {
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
  if (parts.length !== 3) return null;
  if (parts.some((s) => s === '' || s === '.' || s === '..')) return null;
  return { bucket: m[1], path, parts };
}

/**
 * Соф: ўчириладиган Storage объекти ёки `null`. Шарт: `https://firebasestorage.googleapis.com/v0/b/<bucket>/o/…`,
 * bucket [buckets] ичида (рўйхат бўш — ҳеч нарса ўчирилмайди), йўл АЙНАН `tv_shop/<эга>/<файл>` (storage.rules
 * шакли), `<эга>` каноник кўринишда маҳсулот эгаси [ownerUid] га тенг; `..`/бўш бўлак — рад.
 * [folder] — илдиз папка (сукут `tv_shop`; эски Аралаш эълони расмлари учун `ads`, 2026-12-07).
 */
function ownShopPhotoObjectOf(url, ownerUid, canon, buckets, folder = PHOTO_FOLDER) {
  const o = storageObjectOf(url, buckets);
  if (!o || o.parts[0] !== folder) return null;
  if (!ownerUid || canon(o.parts[1]) !== ownerUid) return null;
  return { bucket: o.bucket, path: o.path };
}

/**
 * Соф: телефонсиз папка `tv_shop_u/<authUid>/<файл>` объекти ёки null. [authUid] — СЕРВЕР аниқлаган эга uid'и
 * (тўлиқ тенглик, `uidOwnedStoragePath`).
 */
function uidShopPhotoObjectOf(url, authUid, buckets) {
  const o = storageObjectOf(url, buckets);
  if (!o || o.parts[0] !== TV_SHOP_UID_ROOT) return null;
  const p = uidOwnedStoragePath(o.path, TV_SHOP_UID_ROOT, authUid);
  return p ? { bucket: o.bucket, path: p } : null;
}

/**
 * Эганинг ўз расмларини ўчиради (бошқа ҳужжат ишлатаётгани қолади). ctx: { db, canon, buckets, deleteObject,
 * uidForPhone? }. [ownerPhone] — ҳужжат эгаси. → { deleted, kept, skipped, failed }.
 */
async function deleteOwnPhotos(ctx, itemId, ownerPhone, entries) {
  const { db, canon, buckets, deleteObject } = ctx;
  const photos = { deleted: 0, kept: 0, skipped: 0, failed: 0 };
  const owner = canon(String(ownerPhone || ''));
  let authUid = null; // фақат `tv_shop_u/` URL бўлса аниқланади (1 марта)
  for (const { url, field } of entries) {
    let obj = ownShopPhotoObjectOf(url, owner, canon, buckets);
    const raw = obj ? null : storageObjectOf(url, buckets);
    if (raw && raw.parts[0] === TV_SHOP_UID_ROOT && typeof ctx.uidForPhone === 'function') {
      if (authUid === null) {
        try {
          authUid = String((await ctx.uidForPhone(owner)) || '');
        } catch (_) {
          authUid = '';
        }
      }
      obj = authUid ? uidShopPhotoObjectOf(url, authUid, buckets) : null;
    }
    if (!obj) { photos.skipped += 1; continue; }
    let shared;
    try {
      shared = await photoInUseElsewhere(db, url, itemId, { refs: field === 'main' ? PHOTO_REFS : SIZE_REFS[field] });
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
  return photos;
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
 * Битта маҳсулотни тозалайди. ctx: { db, admin, canon, buckets, deleteObject, actor, via, uidForPhone? }.
 * → { result: 'purged' | 'gone' | 'not_deleted' | 'photos_failed', photos: { deleted, kept, skipped, failed } }.
 */
async function purgeDeletedShopItem(ctx, itemId) {
  const { db, admin, canon, actor, via } = ctx;
  const ref = db.collection(ITEMS).doc(itemId);
  const snap = await ref.get();
  if (!snap.exists) return { result: 'gone', photos: { deleted: 0, kept: 0, skipped: 0, failed: 0 } };
  const d = snap.data() || {};
  if (d.status !== DELETED) return { result: 'not_deleted', photos: { deleted: 0, kept: 0, skipped: 0, failed: 0 } };
  const photos = await deleteOwnPhotos(ctx, itemId, d.ownerPhone, photoEntriesOf(d));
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
  // Телефонсиз папка эгаси: телефон → Auth uid (users.authUid ёзилмайди — бу ерда ён таъсир йўқ).
  const uidForPhone = deps.ownerUidSvc ? (p) => deps.ownerUidSvc.uidForPhone(p, { record: false }) : undefined;
  const ctxOf = () => ({
    db, admin, canon: canonicalUid, buckets: projectBuckets(admin),
    deleteObject: deps.deleteStorageObject || realDeleteObject(admin), uidForPhone,
  });
  const logLine = (o, isError) => (isError ? console.error : console.log)(JSON.stringify({ module: 'shop_item_purge', ...o }));

  exportsObj.onShopItemDeletedPurge = functions.runWith(fnCaps.trigger()).firestore
    .document(`${ITEMS}/{itemId}`)
    .onUpdate(async (change, context) => {
      const after = change.after.data() || {};
      const before = change.before.data() || {};
      if (after.status !== DELETED || before.status === DELETED) {
        // Таҳрирда олиб ташланган расмлар (2026-12-18). Ҳужжатга ёзилмайди — цикл йўқ; хато фақат логда.
        const removed = planRemovedPhotos(before, after);
        if (!removed.length) return null;
        const t1 = Date.now();
        const itemId = context.params.itemId;
        try {
          const photos = await deleteOwnPhotos(ctxOf(), itemId, before.ownerPhone || after.ownerPhone, removed);
          logLine({
            action: 'onShopItemRemovedPhotosPurge', itemId, result: photos.failed ? 'photos_failed' : 'ok', photos,
            ...(photos.failed ? { errorCode: 'SHOP_ITEM_PHOTO_DELETE_FAILED' } : {}), durationMs: Date.now() - t1,
          }, photos.failed > 0);
        } catch (e) {
          logLine({
            action: 'onShopItemRemovedPhotosPurge', itemId, result: 'error', errorCode: 'SHOP_ITEM_REMOVED_PHOTOS_FAILED',
            message: String((e && e.message) || e).slice(0, 200), durationMs: Date.now() - t1,
          }, true);
        }
        return null;
      }
      const t0 = Date.now();
      const itemId = context.params.itemId;
      try {
        const out = await purgeDeletedShopItem({
          ...ctxOf(), actor: 'system:onShopItemDeletedPurge', via: 'trigger',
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

  // Ҳужжат БУТУНЛАЙ ўчирилди (эга/админ; `deleted` ҳолатидаги ҳужжатни purgeDeletedShopItem ўзи ўчиради — ўтказилади).
  // Расмлар эгасиз қолмасин (аудит 1б, 2026-12-18). Ёзув йўқ — цикл йўқ; қайта етказилса `ignoreNotFound`.
  exportsObj.onShopItemHardDeletedPurge = functions.runWith(fnCaps.trigger()).firestore
    .document(`${ITEMS}/{itemId}`)
    .onDelete(async (snap, context) => {
      const d = (snap && snap.data && snap.data()) || {};
      if (d.status === DELETED) return null;
      const entries = photoEntriesOf(d);
      if (!entries.length) return null;
      const t0 = Date.now();
      const itemId = context.params.itemId;
      try {
        const photos = await deleteOwnPhotos(ctxOf(), itemId, d.ownerPhone, entries);
        logLine({
          action: 'onShopItemHardDeletedPurge', itemId, result: photos.failed ? 'photos_failed' : 'ok', photos,
          ...(photos.failed ? { errorCode: 'SHOP_ITEM_PHOTO_DELETE_FAILED' } : {}), durationMs: Date.now() - t0,
        }, photos.failed > 0);
      } catch (e) {
        logLine({
          action: 'onShopItemHardDeletedPurge', itemId, result: 'error', errorCode: 'SHOP_ITEM_HARD_DELETE_PURGE_FAILED',
          message: String((e && e.message) || e).slice(0, 200), durationMs: Date.now() - t0,
        }, true);
      }
      return null;
    });
}

module.exports = {
  attachShopItemPurge, purgeDeletedShopItem, deleteOwnPhotos, photoEntriesOf, photoUrlsOf, planRemovedPhotos,
  storageObjectOf, ownShopPhotoObjectOf, uidShopPhotoObjectOf, photoInUseElsewhere,
  realDeleteObject, projectBuckets, ITEMS, DELETED, PHOTO_REFS, SIZE_FIELDS, SIZE_REFS, MAX_URLS,
};
