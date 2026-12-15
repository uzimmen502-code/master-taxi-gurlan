'use strict';

const { ownedStoragePath } = require('./owned_storage_path');

/**
 * Клип файлининг Storage йўли — ФАҚАТ шу клип эгасининг папкасидан (`tv_clips/<эга телефони>/<файл>`).
 *
 * Хавфсизлик (аудит 2026-10-31, HIGH-1): `videoUrl`/`posterUrl` ни эга ўзи ёзади, rules уларни
 * текширмайди. Аввал сервер URL'дан ҳар қандай йўлни олиб, клип ўчирилганда ўша файлни Admin SDK
 * билан ЎЧИРАРДИ ва transcode'да манба қилиб оларди — бошқа фойдаланувчининг файлини ўчириш ёки
 * ёпиқ файлни очиқ вариантга чиқариш мумкин эди. Энди эганинг папкасидан ташқаридаги йўл — `null`.
 *
 * Клиент йўли: `tv_storage_service.dart` → `tv_clips/{ownerPhone}/{name}`; эски клиплар 9 рақамли
 * телефон ёки `+` билан ёзилган папкада ҳам бўлиши мумкин — алиаслар `owned_storage_path.js` да.
 * 2026-12-07 (аудит): аввалги «охирги 9 рақам тенг» солиштируви олиб ташланди — бошқа давлат рақами
 * (+7 990 123 45 67) ўзбек рақами (+998 90 123 45 67) папкасини «ўзиники» деб ўтарди.
 */
function storagePathFromUrl(url) {
  const match = /\/o\/([^?]+)/.exec(url || '');
  if (!match) return null;
  try {
    return decodeURIComponent(match[1]);
  } catch (_) {
    return null;
  }
}

function tvClipOwnedStoragePath(url, ownerPhone) {
  return ownedStoragePath(storagePathFromUrl(url), 'tv_clips', ownerPhone);
}

// ─────────────────────────────────────────────────────────────────────
// ТЕЛЕФОНСИЗ ЮКЛАШ ПАПКАЛАРИ (эга 2026-12-15 «ҳа, қил»: оммавий лентада телефон бўлмасин).
// `tv_clips/<телефон>/…` URL'и рақамни ошкор қилади. Янги илова (`settings/app.tvMediaUidPaths` ёқилгач) ва
// кўчириш (`tools/migrate_tv_media_phone_free.js`) файлни `tv_clips_u/<эганинг Firebase Auth uid'и>/<файл>`га
// қўяди (аватар — `tv_profile_u/<uid>/`). Эгалик ўша ҳимоя билан: папка = эга телефонига тегишли Auth uid
// (сервер Auth'дан олади, клиент ёзганига ишонмайди). storage.rules / firestore.rules жуфти — rules патчида.
// ─────────────────────────────────────────────────────────────────────

const TV_CLIP_UID_ROOT = 'tv_clips_u';
const TV_PROFILE_UID_ROOT = 'tv_profile_u';
/**
 * Дўкон маҳсулоти расмлари (`tv_shop/<телефон>/…` жуфти, махфийлик 2-қисм S1, эга 2026-12-15): ҳозирча фақат кўчириш
 * воситаси (Admin SDK) ёзади; илова юклаши ва storage.rules match'и — PROPOSED (S5/S6).
 */
const TV_SHOP_UID_ROOT = 'tv_shop_u';
/** Эга ўчирилганда тозаланадиган uid папкалари (`account_deletion_content.js`). */
const TV_UID_MEDIA_ROOTS = Object.freeze([TV_CLIP_UID_ROOT, TV_PROFILE_UID_ROOT, TV_SHOP_UID_ROOT]);
const AUTH_UID_RE = /^[A-Za-z0-9_-]{1,128}$/;

/**
 * Икки URL — АЙНИ файлнинг телефон папкасидан uid папкасига кўчирилишими (ёки орқага қайтариш): `<legacyRoot>/<x>/<ном>`
 * ↔ `<uidRoot>/<y>/<ном>`, ном бир хил, бўш/`..` бўлак йўқ. Сервер «кўчириш» ёзувини контент таҳриридан ажратиш учун
 * (`market_moderation.shopItemMediaRelocated`). Соф.
 */
function isMediaRelocationPair(beforeUrl, afterUrl, legacyRoot, uidRoot) {
  const bs = String(storagePathFromUrl(String(beforeUrl || '')) || '').split('/');
  const as = String(storagePathFromUrl(String(afterUrl || '')) || '').split('/');
  if (bs.length !== 3 || as.length !== 3) return false;
  if ([...bs, ...as].some((s) => s === '' || s === '.' || s === '..')) return false;
  const forward = bs[0] === legacyRoot && as[0] === uidRoot;
  const back = bs[0] === uidRoot && as[0] === legacyRoot;
  return (forward || back) && bs[2] === as[2];
}

/**
 * [path] `<root>/<uid>/<файл>` шаклидами ва `<uid>` айнан [uid]ми (алиассиз, қатъий тенглик). Ҳа — йўл, йўқ — `null`.
 */
function uidOwnedStoragePath(path, root, uid) {
  const p = String(path == null ? '' : path).trim();
  const u = String(uid == null ? '' : uid).trim();
  if (!p || !root || !AUTH_UID_RE.test(u)) return null;
  const parts = p.split('/');
  if (parts.length !== 3 || parts[0] !== root) return null;
  if (parts.some((s) => s === '' || s === '.' || s === '..')) return null;
  return parts[1] === u ? p : null;
}

/**
 * [tvClipOwnedStoragePath] + телефонсиз папка: `tv_clips_u/<uid>/<файл>` бўлса [uidForPhone] (эга телефони → Auth
 * uid; хато/йўқ — '') фақат шу ҳолда чақирилади. Бегона uid папкаси — `null` (ўчирилмайди, transcode қилинмайди).
 * @param {string} url клипдаги `videoUrl`/`posterUrl`.
 * @param {string} ownerPhone клип эгаси.
 * @param {function(string): Promise<string>} [uidForPhone]
 * @return {Promise<string|null>}
 */
async function tvClipOwnedStoragePathAsync(url, ownerPhone, uidForPhone) {
  const legacy = tvClipOwnedStoragePath(url, ownerPhone);
  if (legacy) return legacy;
  const p = storagePathFromUrl(url);
  if (!p || !p.startsWith(`${TV_CLIP_UID_ROOT}/`) || typeof uidForPhone !== 'function') return null;
  let uid = '';
  try {
    uid = String((await uidForPhone(ownerPhone)) || '');
  } catch (_) {
    uid = '';
  }
  return uidOwnedStoragePath(p, TV_CLIP_UID_ROOT, uid);
}

module.exports = {
  tvClipOwnedStoragePath, storagePathFromUrl,
  TV_CLIP_UID_ROOT, TV_PROFILE_UID_ROOT, TV_SHOP_UID_ROOT, TV_UID_MEDIA_ROOTS, uidOwnedStoragePath,
  tvClipOwnedStoragePathAsync, isMediaRelocationPair,
};
