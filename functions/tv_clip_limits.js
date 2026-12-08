/**
 * AVAGram klip davomiyligi chegaralari (server tomoni).
 *
 * Umumiy chegara `TV_CLIP_MAX_SECONDS = 600` (functions/index.js — o'lchovdan chiqqan raqam,
 * 2-avlodda butun zanjir byudjetning ~5 %i). TAOM videosi (`linkKind: 'restaurant_item'`,
 * D-REST-30) uchun — QISQAROQ: 60 soniya (ega qarori, 2026-10-19). Klient jufti:
 * `tvClipItemMaxUploadSeconds` (lib/features/tv_market/models/tv_clip.dart) — ikkalasi mos
 * turishi shart, buni `tv_clip_duration_limit_test.dart` tekshiradi.
 *
 * KO'CHMAS MULK e'lonining videosi (`linkKind: 'realty_listing'`, ega qarori 2026-10-19:
 * «сотиш / ижарада … максимум 60 секундлик видео») ham 60 soniya. Klient jufti:
 * `tvClipRealtyMaxUploadSeconds` (shu fayl, shu test).
 *
 * Nima uchun serverda ham: klient `maxDuration` va mahalliy kesishni FAQAT isrofni oldini olish
 * uchun qiladi (galereyadan uzun video kelishi mumkin) — haqiqiy chegara transcode'da
 * (`-t`), klientga ishonilmaydi (18-qoida). Chegara klipning o'z `linkKind`idan olinadi.
 */
'use strict';

/** Taom videosi uchun eng uzun davomiylik, soniya. */
const TV_CLIP_ITEM_MAX_SECONDS = 60;

/** Taom videosiga bog'langan klip turi (firestore.rules `tvClipRestaurantLinkOk`). */
const ITEM_LINK_KIND = 'restaurant_item';

/** Ko'chmas mulk e'loni videosi uchun eng uzun davomiylik, soniya (sotish ham, ijara ham). */
const TV_CLIP_REALTY_MAX_SECONDS = 60;

/** Ko'chmas mulk e'loniga bog'langan klip turi (firestore.rules `tvClipRealtyLinkOk`). */
const REALTY_LINK_KIND = 'realty_listing';

/**
 * MAHSULOT VIDEOSI (ega qarori 2026-12-07, B-variant: «маҳсулот расмини жойлаштирадиган барча
 * бозорларда» ixtiyoriy qisqa video): mahsulot shaklidan YANGI qo'shilgan klip — 10 soniya.
 * Belgi — klipning o'zida `productVideo: true` (faqat YARATISHDA, firestore.rules o'zgartirishni
 * taqiqlaydi) yoki Supermarket hamkor taklifi turi `sm_offer`. Eski kliplar, AVAGram postlari,
 * taom (60 s, belgisiz), ko'chmas mulk (60 s) va e'lon/xizmat (600 s) chegaralari O'ZGARMAYDI.
 * Klient jufti: `tvClipProductMaxUploadSeconds` / `tvClipProductToleranceMs`
 * (lib/features/tv_market/models/tv_clip.dart) — moslikni klient testi tekshiradi.
 */
const TV_CLIP_PRODUCT_MAX_SECONDS = 10;

/**
 * O'lchangan davomiylikdagi ruxsat etilgan ortiqcha (ms): konteyner/AAC to'ldirishi va kadr
 * yaxlitlashi uchun (ffmpeg `-t 10` natijasi 10.02 s bo'lishi mumkin). 10.0 — ok, 10.25 — ok,
 * 10.5 — rad.
 */
const TV_CLIP_PRODUCT_TOLERANCE_MS = 250;

/** Supermarket hamkor taklifiga bog'langan klip turi (firestore.rules `tvClipSmOfferLinkOk`). */
const PRODUCT_LINK_KIND_SM = 'sm_offer';

/** Klip mahsulot videosimi (10 s chegara): `productVideo === true` yoki `sm_offer` turi. */
function isProductVideoClip(clip) {
  if (!clip) return false;
  return clip.productVideo === true || clip.linkKind === PRODUCT_LINK_KIND_SM;
}

/**
 * Mahsulot videosi davomiyligi (soniya, o'lchangan) chegaradami: 0 < s ≤ 10 + tolerans.
 * Noma'lum/son emas — false (chaqiruvchi «noma'lum»ni alohida hal qiladi).
 */
function productVideoSecondsOk(seconds) {
  if (typeof seconds !== 'number' || !Number.isFinite(seconds) || seconds <= 0) return false;
  return Math.round(seconds * 1000) <= TV_CLIP_PRODUCT_MAX_SECONDS * 1000 + TV_CLIP_PRODUCT_TOLERANCE_MS;
}

/**
 * Klip uchun transcode chegarasi (soniya): mahsulot videosi — 10, taom va ko'chmas mulk
 * videosi — 60, qolganlari — [defaultSeconds]. [clip] — `tv_clips` hujjati (yo'q/bo'sh bo'lsa
 * umumiy chegara: eski klip buzilmaydi).
 */
function tvClipMaxSecondsFor(clip, defaultSeconds) {
  if (isProductVideoClip(clip)) return TV_CLIP_PRODUCT_MAX_SECONDS;
  const kind = clip ? clip.linkKind : undefined;
  if (kind === ITEM_LINK_KIND) return TV_CLIP_ITEM_MAX_SECONDS;
  if (kind === REALTY_LINK_KIND) return TV_CLIP_REALTY_MAX_SECONDS;
  return defaultSeconds;
}

/**
 * AVAGram lentasiga ruxsat (ega 2026-12-08): SM hamkor taklifi videosi Supermarketda darhol ko'rinadi, lekin AVAGram
 * lentasiga (va AVA ijtimoiy sahifalariga) FAQAT admin `feedApproval: 'approved'` qilgach chiqadi. Maydon yo'q — kutilmoqda.
 * `feedApproval` — faqat server (firestore.rules: klient yoza olmaydi). Boshqa kliplar — o'zgarmaydi (false).
 */
const FEED_APPROVALS = Object.freeze(['pending', 'approved', 'rejected']);
function feedHeld(clip) {
  return !!clip && clip.linkKind === PRODUCT_LINK_KIND_SM && clip.feedApproval !== 'approved';
}
/** Klipning lenta holati (SM taklifi uchun): 'pending' | 'approved' | 'rejected'; boshqalar — null. */
function feedApprovalOf(clip) {
  if (!clip || clip.linkKind !== PRODUCT_LINK_KIND_SM) return null;
  return FEED_APPROVALS.includes(clip.feedApproval) ? clip.feedApproval : 'pending';
}

module.exports = {
  TV_CLIP_ITEM_MAX_SECONDS, ITEM_LINK_KIND,
  TV_CLIP_REALTY_MAX_SECONDS, REALTY_LINK_KIND,
  TV_CLIP_PRODUCT_MAX_SECONDS, TV_CLIP_PRODUCT_TOLERANCE_MS, PRODUCT_LINK_KIND_SM,
  FEED_APPROVALS, feedHeld, feedApprovalOf,
  isProductVideoClip, productVideoSecondsOk,
  tvClipMaxSecondsFor,
};
