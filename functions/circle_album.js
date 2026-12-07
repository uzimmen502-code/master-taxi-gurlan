/**
 * ДАВРА ФОТОАЛБОМИ — юкловчи ЎЗ суратини ўчириши (эга 2026-12-07: даврадан чиққан ҳам «ўчира олсин»;
 * ҳисоб ўчирилганда ўз албом суратлари ўчади — `account_deletion_content.js` `delete_circle_album_photos`).
 *
 * Ёзувлар: `circles/{circleId}/album/{photoId}` = { uploaderId, url, storagePath, caption, createdAt } (илова
 * `circles_repository.dart addPhoto`; rules: яратиш — аъзо, `uploaderId == ўзи`). Файл: `circles/{circleId}/album/{файл}`
 * (`circle_album_storage.dart`). storage.rules ўчиришни фақат АЪЗО/админга беради — даврадан чиққан фойдаланувчи
 * Firestore ёзувини ўчира олади, лекин файлни эмас (файл етим қоларди). Шунинг учун ўз суратини ўчириш СЕРВЕРДА:
 * эгалик Firestore ёзувидан (`uploaderId`) текширилади — эски юклашларда Storage метамаълумоти йўқ, ёзув эса доим бор.
 * Storage ва Firestore қоидалари ЎЗГАРМАЙДИ (бошқа ҳеч кимга янги ҳуқуқ очилмайди).
 *
 * Хавфсизлик (S1/S7 услуби, owned_storage_path.js):
 *  - йўл ФАҚАТ ўша давра албоми: `circles/<шу circleId>/album/<файл>` (бошқа давра/папка, `..` — тегилмайди);
 *  - `storagePath`/`url` ни клиент ёзади — бошқа аъзонинг файлига ишора қилувчи ёзув бўлиши мумкин. Шу давра
 *    албомидаги БОШҚА ёзув ўша йўл/URL'ни ишлатса — файл ЎЧИРИЛМАЙДИ (фақат ўз ёзуви ўчади);
 *  - файл ёзувдан ОЛДИН ўчирилади (ёзув ўчиб файл қолса, уни кейин топиб бўлмайди); файл ўчмаса — ёзув қолади.
 *
 * Callable'лар (давра аъзолиги ТАЛАБ ҚИЛИНМАЙДИ, фақат телефон токени):
 *  - `listMyCircleAlbumPhotos` — ўз суратларим барча давраларда (чиққанларида ҳам), энг кўпи [LIST_LIMIT];
 *  - `deleteMyCircleAlbumPhoto({ circleId, photoId })` — идемпотент (йўқ бўлса `alreadyDeleted`).
 * Индекс: `album.uploaderId` COLLECTION_GROUP (firestore.indexes.json fieldOverrides).
 */
'use strict';

const { storagePathFromUrl } = require('./tv_clip_media_path');

const ALBUM = 'album';
const LIST_LIMIT = 100;
const ID_RE = /^[A-Za-z0-9_-]{1,128}$/;

/** Соф: ҳужжат йўли `circles/{circleId}/album/{photoId}` бўлса — { circleId, photoId }, акс ҳолда null. */
function circleAlbumLocation(ref) {
  const parts = String((ref && ref.path) || '').split('/');
  if (parts.length !== 4 || parts[0] !== 'circles' || parts[2] !== ALBUM) return null;
  return { circleId: parts[1], photoId: parts[3] };
}

/** Соф: ёзувдаги Storage йўли — ФАҚАТ `circles/<circleId>/album/<файл>` шаклида (aks holda null). */
function circleAlbumStoragePath(circleId, photo) {
  const p = photo || {};
  const raw = String(p.storagePath || '').trim() || storagePathFromUrl(String(p.url || '')) || '';
  const parts = raw.split('/');
  if (parts.length !== 4 || parts[0] !== 'circles' || parts[1] !== String(circleId) || parts[2] !== ALBUM) return null;
  if (parts.some((s) => s === '' || s === '.' || s === '..')) return null;
  return raw;
}

/** Телефоннинг ID шакллари (12 / 9 рақам) — `uploaderId` солиштириш учун. */
function uploaderForms(uid) {
  const d = String(uid || '').replace(/\D/g, '');
  if (d.length === 12 && d.startsWith('998')) return [d, d.slice(3)];
  if (d.length === 9) return [`998${d}`, d];
  return d ? [d] : [];
}

/** Шу давра албомидаги БОШҚА ёзув шу файлни (йўл ёки URL) ишлатадими. Текширувда хато — «ишлатади» (хавфсиз). */
async function albumFileSharedElsewhere(db, circleId, photoId, path, url) {
  try {
    const col = db.collection('circles').doc(circleId).collection(ALBUM);
    const checks = [col.where('storagePath', '==', path).limit(5).get()];
    if (url) checks.push(col.where('url', '==', url).limit(5).get());
    const snaps = await Promise.all(checks);
    return snaps.some((s) => s.docs.some((d) => d.id !== photoId));
  } catch (_) {
    return true;
  }
}

/**
 * Битта ўз ёзувини ўчиради (эгалик чақирувчида текширилган). ctx: { db, deleteObject(path) }.
 * → { file: 'deleted' | 'kept_shared' | 'none' }. `deleteObject` хато ташласа — ёзув ЎЧМАЙДИ (қайта уриниш мумкин).
 */
async function deleteOwnAlbumPhoto(ctx, ref, data, circleId) {
  const { db, deleteObject } = ctx;
  const path = circleAlbumStoragePath(circleId, data);
  let file = 'none';
  if (path) {
    if (await albumFileSharedElsewhere(db, circleId, ref.id, path, String((data || {}).url || ''))) {
      file = 'kept_shared';
    } else {
      await deleteObject(path);
      file = 'deleted';
    }
  }
  await ref.delete();
  return { file };
}

function attachCircleAlbum(exportsObj, deps) {
  const { functions, db, admin, callerPhone, canonicalUid } = deps;
  const HttpsError = functions.https.HttpsError;
  const log = (f) => console.log(JSON.stringify({ module: 'circle_album', ...f }));
  const realDelete = (p) => admin.storage().bucket().file(p).delete({ ignoreNotFound: true });
  const deleteObject = deps.deleteStorageObject || realDelete;

  function requireUid(context) {
    if (!context || !context.auth) throw new HttpsError('unauthenticated', 'AUTH_REQUIRED', { code: 'AUTH_REQUIRED' });
    const uid = canonicalUid(callerPhone(context));
    if (!uid || uid.length < 12) throw new HttpsError('unauthenticated', 'PHONE_REQUIRED', { code: 'PHONE_REQUIRED' });
    return uid;
  }
  const ms = (v) => (v && typeof v.toMillis === 'function' ? v.toMillis() : null);

  exportsObj.listMyCircleAlbumPhotos = functions.https.onCall(async (data, context) => {
    const t0 = Date.now();
    const uid = requireUid(context);
    const snap = await db.collectionGroup(ALBUM).where('uploaderId', 'in', uploaderForms(uid))
      .limit(LIST_LIMIT + 1).get();
    const rows = [];
    for (const d of snap.docs.slice(0, LIST_LIMIT)) {
      const loc = circleAlbumLocation(d.ref);
      if (!loc) continue;
      const x = d.data() || {};
      rows.push({
        circleId: loc.circleId, photoId: loc.photoId, url: String(x.url || ''), caption: String(x.caption || ''),
        createdAtMs: ms(x.createdAt),
      });
    }
    // Давра номи ва аъзолик (чиққанми) — фақат ноёб давралар учун (≤ LIST_LIMIT ўқиш).
    const circles = {};
    for (const id of [...new Set(rows.map((r) => r.circleId))]) {
      const [c, m] = await Promise.all([
        db.collection('circles').doc(id).get(),
        db.collection('circles').doc(id).collection('members').doc(uid).get(),
      ]);
      circles[id] = { title: c.exists ? String((c.data() || {}).title || '') : '', member: m.exists };
    }
    const items = rows.map((r) => ({ ...r, circleTitle: circles[r.circleId].title, member: circles[r.circleId].member }))
      .sort((a, b) => (b.createdAtMs || 0) - (a.createdAtMs || 0));
    log({ action: 'listMyCircleAlbumPhotos', userId: uid.slice(-4), result: 'ok', count: items.length, durationMs: Date.now() - t0 });
    return { ok: true, items, truncated: snap.size > LIST_LIMIT };
  });

  exportsObj.deleteMyCircleAlbumPhoto = functions.https.onCall(async (data, context) => {
    const t0 = Date.now();
    const uid = requireUid(context);
    const circleId = String((data && data.circleId) || '');
    const photoId = String((data && data.photoId) || '');
    if (!ID_RE.test(circleId) || !ID_RE.test(photoId)) {
      throw new HttpsError('invalid-argument', 'INVALID_ID', { code: 'INVALID_ID' });
    }
    const ref = db.collection('circles').doc(circleId).collection(ALBUM).doc(photoId);
    const snap = await ref.get();
    if (!snap.exists) {
      log({ action: 'deleteMyCircleAlbumPhoto', userId: uid.slice(-4), circleId, photoId, result: 'already_deleted' });
      return { ok: true, alreadyDeleted: true };
    }
    const x = snap.data() || {};
    if (!uploaderForms(uid).includes(String(x.uploaderId || ''))) {
      log({ action: 'deleteMyCircleAlbumPhoto', userId: uid.slice(-4), circleId, photoId, result: 'refused', errorCode: 'NOT_YOUR_PHOTO' });
      throw new HttpsError('permission-denied', 'NOT_YOUR_PHOTO', { code: 'NOT_YOUR_PHOTO' });
    }
    try {
      const r = await deleteOwnAlbumPhoto({ db, deleteObject }, ref, x, circleId);
      log({ action: 'deleteMyCircleAlbumPhoto', userId: uid.slice(-4), circleId, photoId, result: 'ok', file: r.file, durationMs: Date.now() - t0 });
      return { ok: true, file: r.file };
    } catch (e) {
      log({ action: 'deleteMyCircleAlbumPhoto', userId: uid.slice(-4), circleId, photoId, result: 'error', errorCode: 'CIRCLE_PHOTO_DELETE_FAILED', message: String((e && e.message) || e).slice(0, 200) });
      throw new HttpsError('internal', 'CIRCLE_PHOTO_DELETE_FAILED', { code: 'CIRCLE_PHOTO_DELETE_FAILED' });
    }
  });
}

module.exports = {
  attachCircleAlbum, circleAlbumLocation, circleAlbumStoragePath, uploaderForms, albumFileSharedElsewhere,
  deleteOwnAlbumPhoto, LIST_LIMIT,
};
