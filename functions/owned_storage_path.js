'use strict';

/**
 * Клиент юборган Storage йўли — ФАҚАТ эгасининг ўз папкасидан (`<root>/<эга телефони>/<файл>`).
 *
 * Хавфсизлик (аудит 2026-12-07, S1/S7): танишув фотолари (`dating_profiles.photos[].path`) ва қариндош
 * албоми (`relatives/{uid}/people/{id}/photos.storagePath`) йўлини клиент ёзади. Сервер профил/қариндошни
 * ўчирганда шу йўлдаги файлни Admin SDK билан ЎЧИРАРДИ — бегона йўл (масалан бошқа фойдаланувчининг
 * `dating/<бегона>/…` ёки исталган `tv_clips/…` файли) ёзилса, ўша файл ўчиб кетарди. Энди эганинг
 * папкасидан ташқаридаги йўл — `null` (тегилмайди).
 *
 * Эгалик storage.rules билан бир хил: папка = токендаги телефон (998 + 9 рақам), унинг эски 9 рақамли
 * шакли (`ads/` қоидасидаги алиас) ёки `+` билан ёзилгани (эски клип папкалари). Охирги 9 рақам бўйича
 * «юмшоқ» солиштириш АТАЙЛАБ йўқ — бошқа давлат рақамининг охирги 9 рақами ўзбек рақамига тенг бўлиши
 * мумкин (+7 990 123 45 67 ва +998 90 123 45 67). `tv_clip_media_path.js` ҳам шу ёрдамчини ишлатади.
 */
function ownerFolderAliases(ownerId) {
  const raw = String(ownerId == null ? '' : ownerId).trim();
  const out = new Set();
  if (!raw) return out;
  out.add(raw);
  const d = raw.replace(/\D/g, '');
  if (!d) return out;
  // Бир хил рақамнинг ёзилиш шакллари: фақат рақам, `+` билан (эски клип папкалари), ўзбек 9 ↔ 12.
  const forms = [d];
  if (d.length === 12 && d.startsWith('998')) forms.push(d.slice(3));
  else if (d.length === 9) forms.push(`998${d}`);
  for (const f of forms) {
    out.add(f);
    if (f.length !== 9) out.add(`+${f}`);
  }
  return out;
}

/**
 * [path] `<root>/<эга>/<файл>` шаклидами ва `<эга>` [ownerId] нинг ўзими. Ҳа — йўлнинг ўзи, йўқ — `null`.
 * Ички папка, бўш/`.`/`..` бўлак, бошқа илдиз — рад.
 */
function ownedStoragePath(path, root, ownerId) {
  const p = String(path == null ? '' : path).trim();
  if (!p || !root) return null;
  const parts = p.split('/');
  if (parts.length !== 3 || parts[0] !== root) return null;
  if (parts.some((s) => s === '' || s === '.' || s === '..')) return null;
  return ownerFolderAliases(ownerId).has(parts[1]) ? p : null;
}

module.exports = { ownedStoragePath, ownerFolderAliases };
