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

module.exports = { tvClipOwnedStoragePath, storagePathFromUrl };
