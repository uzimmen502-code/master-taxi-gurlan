/**
 * TV клип модерацияси — эгасига хабар бериш қоидаси (СОФ мантиқ).
 *
 * Эга видеони жойлаганда (`pending`) «текширувдан кейин чиқади» дейилади.
 * Аввал фақат РАД этилганда хабар бор эди (`onTvClipRejected`); тасдиқланса
 * эга билмай қоларди ва ресторан/эълон саҳифасида видео пайдо бўлганини
 * тасодифан кўрарди.
 *
 * Хабар ФАҚАТ `pending → active` ўтишида: клип дарҳол `active` яратилса
 * (авто-тасдиқ) ёки `active` қолса — хабар йўқ. Пуллик реклама (`ad`)
 * модерациядан ўтмайди — унга ҳеч қачон.
 */
'use strict';

function tvClipBecameApproved(before, after) {
  const b = before || {};
  const a = after || {};
  if (a.category === 'ad') return false;
  return b.status === 'pending' && a.status === 'active';
}

/**
 * Тасдиқланган клипнинг МАТН/МУҚОВАСИ эга томонидан ўзгардими (аудит 2026-10-31, MEDIUM-2/5).
 *
 * `onTvClipVideoReplacedV2` даги `video_replaced` шохининг жуфти: видео ўзгармаган, лекин
 * `title`/`description`/`posterUrl` ўзгарган ва клип `active` да қолган. Фақат шу уч калит —
 * ҳисоблагичлар (`likeCount`, `viewCount`, `commentCount`, `playbackStats`), transcode
 * натижалари (`hlsUrl`, `videoVariants`, …), ижтимоий тармоқ майдонлари ва бошқалар
 * ҚАЙТА МОДЕРАЦИЯГА туширмайди. Сервернинг ўз ёзуви (`status: 'pending'`) иккинчи
 * ишга тушишда `after.status !== 'active'` бўлгани учун цикл ҳосил қилмайди.
 * Пуллик реклама (`ad`) — `publishTvAd` оқими, тегилмайди.
 */
const TV_CLIP_CONTENT_KEYS = Object.freeze(['title', 'description', 'posterUrl']);

function tvClipContentEdited(before, after) {
  const b = before || {};
  const a = after || {};
  if (a.category === 'ad') return false;
  if (b.status !== 'active' || a.status !== 'active') return false;
  if ((b.videoUrl || '') !== (a.videoUrl || '')) return false; // видео шохи ўзи ҳал қилади
  const norm = (v) => (v == null ? '' : String(v));
  return TV_CLIP_CONTENT_KEYS.some((k) => norm(b[k]) !== norm(a[k]));
}

/**
 * `onTvClipBackfillRequested` (оғир қайта кодлаш: 4 vCPU / 4 GiB, 540 с) ишга тушиши керакми
 * (эга 2026-12-06, AVA-002). Белги `backfillVariantsAt` ФАҚАТ Timestamp бўлса (serverTimestamp —
 * `tools/backfill_tv_clip_variants.js`) ва олдингисидан ФАРҚЛИ бўлса.
 * Аввалги ҳимоя `prev.isEqual(marker)` фақат Timestamp'да ишларди: сон/матн белгида триггернинг
 * ўз ёзуви (`processedVideoUrl` ўчириш), transcode ёзувлари ва ҳар кўриш ҳисоблагичи қайта кодлашни
 * чексиз такрорларди. Солиштириш миллисекунд бўйича.
 */
function tvClipBackfillRequested(before, after) {
  const marker = (after || {}).backfillVariantsAt;
  if (!marker || typeof marker.toMillis !== 'function') return false;
  const prev = (before || {}).backfillVariantsAt;
  if (prev && typeof prev.toMillis === 'function' && prev.toMillis() === marker.toMillis()) return false;
  return true;
}

/**
 * Медиа телефонсиз папкага КЎЧИРИЛДИМИ (эга 2026-12-15, `tools/migrate_tv_media_phone_free.js`): сервер АЙНИ файлни
 * `tv_clips/<телефон>/<ном>` дан `tv_clips_u/<uid>/<ном>` га нусхалаб, URL'ни алмаштирди. Бу видео/муқова АЛМАШИШИ
 * ЭМАС — `onTvClipVideoReplacedV2` қайта модерацияга туширмайди ва қайта кодламайди (акс ҳолда ҚЎЛДА режимда барча
 * фаол клиплар лентадан чиқиб, ҳар бири 4 GiB transcode'дан ўтарди).
 * Шартлар (ҳаммаси): `mediaRelocatedAt` — ЯНГИ Timestamp (фақат сервер ёзади: rules патчида `tvClipServerMediaKeys`
 * га қўшилади — эга ўзи ёзиб модерациядан қочолмайди); ўзгарган ҳар `videoUrl`/`posterUrl` — эски йўлдаги файл
 * номининг айнан ўзи бошқа илдизда (`tv_clips/` → `tv_clips_u/`, ёки орқага қайтариш — `tv_clips_u/` → `tv_clips/`);
 * `title`/`description` ўзгармаган.
 * @param {object} before
 * @param {object} after
 * @return {boolean}
 */
function tvClipMediaRelocated(before, after) {
  const {storagePathFromUrl} = require('./tv_clip_media_path');
  const b = before || {};
  const a = after || {};
  const m = a.mediaRelocatedAt;
  if (!m || typeof m.toMillis !== 'function') return false;
  const pm = b.mediaRelocatedAt;
  if (pm && typeof pm.toMillis === 'function' && pm.toMillis() === m.toMillis()) return false;
  let changed = 0;
  for (const k of ['videoUrl', 'posterUrl']) {
    const bu = String(b[k] || '');
    const au = String(a[k] || '');
    if (bu === au) continue;
    const bs = String(storagePathFromUrl(bu) || '').split('/');
    const as = String(storagePathFromUrl(au) || '').split('/');
    if (bs.length !== 3 || as.length !== 3) return false;
    const forward = bs[0] === 'tv_clips' && as[0] === 'tv_clips_u';
    const rollback = bs[0] === 'tv_clips_u' && as[0] === 'tv_clips';
    if (!(forward || rollback) || !bs[2] || bs[2] !== as[2]) return false;
    changed++;
  }
  if (changed === 0) return false;
  const norm = (v) => (v == null ? '' : String(v));
  return ['title', 'description'].every((k) => norm(b[k]) === norm(a[k]));
}

module.exports = {tvClipBecameApproved, tvClipContentEdited, tvClipBackfillRequested, tvClipMediaRelocated,
  TV_CLIP_CONTENT_KEYS};
