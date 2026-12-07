/**
 * AVAGram klip davomiyligi chegarasi: taom videosi — 60 s, qolganlari — umumiy (D-REST-30).
 *
 *   node functions/test/tv_clip_limits.test.js
 *
 * Sof funksiya (emulator kerak emas). Klient jufti bilan moslikni `tv_clip_duration_limit_test.dart`
 * tekshiradi.
 */
'use strict';
const assert = require('assert');
const {
  TV_CLIP_ITEM_MAX_SECONDS, ITEM_LINK_KIND, TV_CLIP_REALTY_MAX_SECONDS, REALTY_LINK_KIND, tvClipMaxSecondsFor,
} = require('../tv_clip_limits');

const DEFAULT = 600;
let failed = 0;
function check(name, fn) {
  try { fn(); console.log(`PASS - ${name}`); } catch (e) { failed += 1; console.log(`FAIL - ${name} :: ${e.message}`); }
}

check('taom videosi (restaurant_item) — 60 soniya', () => {
  assert.strictEqual(TV_CLIP_ITEM_MAX_SECONDS, 60);
  assert.strictEqual(ITEM_LINK_KIND, 'restaurant_item');
  assert.strictEqual(tvClipMaxSecondsFor({ linkKind: 'restaurant_item', linkId: 'r1', linkItemId: 'osh' }, DEFAULT), 60);
});

check('boshqa turlar va bog\'lanmagan klip — umumiy chegara (eski klip buzilmaydi)', () => {
  for (const clip of [
    { linkKind: 'restaurant', linkId: 'r1' }, // restoran videosi — qisqartirilmaydi
    { linkKind: 'ad', linkId: 'a1' },
    { linkKind: 'market_ad' },
    { linkKind: 'wholesale_product' },
    { linkKind: '' },
    {},
    { category: 'news' },
  ]) {
    assert.strictEqual(tvClipMaxSecondsFor(clip, DEFAULT), DEFAULT, JSON.stringify(clip));
  }
});

check('hujjat yo\'q (o\'qib bo\'lmadi) — umumiy chegara, xato yo\'q', () => {
  assert.strictEqual(tvClipMaxSecondsFor(null, DEFAULT), DEFAULT);
  assert.strictEqual(tvClipMaxSecondsFor(undefined, DEFAULT), DEFAULT);
});

check('umumiy chegara parametr sifatida (index.js dagi TV_CLIP_MAX_SECONDS) o\'zgarsa, taom chegarasi o\'zgarmaydi', () => {
  assert.strictEqual(tvClipMaxSecondsFor({ linkKind: 'restaurant_item' }, 1200), 60);
  assert.strictEqual(tvClipMaxSecondsFor({ linkKind: 'ad' }, 1200), 1200);
});

check('tur nomi aniq mos: katta-kichik harf yoki kengaytma 60 s bermaydi', () => {
  for (const k of ['Restaurant_Item', 'restaurant_items', 'restaurant-item', ' restaurant_item']) {
    assert.strictEqual(tvClipMaxSecondsFor({ linkKind: k }, DEFAULT), DEFAULT, k);
  }
});

check('ko\'chmas mulk e\'loni videosi (realty_listing) — 60 soniya, sotish ham ijara ham (D: ega 2026-10-19)', () => {
  assert.strictEqual(TV_CLIP_REALTY_MAX_SECONDS, 60);
  assert.strictEqual(REALTY_LINK_KIND, 'realty_listing');
  assert.strictEqual(tvClipMaxSecondsFor({ linkKind: 'realty_listing', linkId: 'L1' }, DEFAULT), 60);
  assert.strictEqual(tvClipMaxSecondsFor({ linkKind: 'realty_listing' }, 1200), 60);
});

check('ko\'chmas mulk turi nomi aniq mos: katta-kichik harf/kengaytma 60 s bermaydi; taom chegarasi o\'zgarmagan', () => {
  for (const k of ['Realty_Listing', 'realty_listings', 'realty-listing', ' realty_listing', 'realty']) {
    assert.strictEqual(tvClipMaxSecondsFor({ linkKind: k }, DEFAULT), DEFAULT, k);
  }
  assert.strictEqual(tvClipMaxSecondsFor({ linkKind: 'restaurant_item' }, DEFAULT), 60);
});
// ── Mahsulot videosi (ega 2026-12-07, B-variant) ──
const {
  TV_CLIP_PRODUCT_MAX_SECONDS, TV_CLIP_PRODUCT_TOLERANCE_MS, PRODUCT_LINK_KIND_SM,
  isProductVideoClip, productVideoSecondsOk,
} = require('../tv_clip_limits');

check('mahsulot videosi (productVideo: true) — 10 soniya, qaysi bozor bo\'lishidan qat\'i nazar', () => {
  assert.strictEqual(TV_CLIP_PRODUCT_MAX_SECONDS, 10);
  assert.strictEqual(TV_CLIP_PRODUCT_TOLERANCE_MS, 250);
  for (const clip of [
    { productVideo: true, shopItemId: 'i1' },
    { productVideo: true, linkKind: 'wholesale_product', linkId: 'w1' },
    { productVideo: true, linkKind: 'restaurant_item', linkId: 'r1', linkItemId: 'osh' },
    { productVideo: true, linkKind: 'sm_offer', linkId: 'ps_x_1' },
  ]) {
    assert.strictEqual(tvClipMaxSecondsFor(clip, DEFAULT), 10, JSON.stringify(clip));
    assert.strictEqual(isProductVideoClip(clip), true);
  }
});

check('sm_offer turi belgisiz ham 10 s (qoida baribir productVideo talab qiladi)', () => {
  assert.strictEqual(PRODUCT_LINK_KIND_SM, 'sm_offer');
  assert.strictEqual(tvClipMaxSecondsFor({ linkKind: 'sm_offer', linkId: 'ps_x_1' }, DEFAULT), 10);
});

check('eski chegaralar o\'zgarmagan: belgisiz taom 60, realty 60, e\'lon/AVAGram 600; productVideo faqat true', () => {
  assert.strictEqual(tvClipMaxSecondsFor({ linkKind: 'restaurant_item' }, DEFAULT), 60);
  assert.strictEqual(tvClipMaxSecondsFor({ linkKind: 'realty_listing' }, DEFAULT), 60);
  assert.strictEqual(tvClipMaxSecondsFor({ linkKind: 'ad' }, DEFAULT), DEFAULT);
  assert.strictEqual(tvClipMaxSecondsFor({ shopItemId: 'i1' }, DEFAULT), DEFAULT);
  assert.strictEqual(tvClipMaxSecondsFor({ linkKind: 'wholesale_product' }, DEFAULT), DEFAULT);
  for (const v of ['true', 1, 'yes', {}, null]) {
    assert.strictEqual(tvClipMaxSecondsFor({ productVideo: v, linkKind: 'ad' }, DEFAULT), DEFAULT, String(v));
  }
});

check('productVideoSecondsOk chegarasi: 10.0 ok, 10.25 ok, 10.5 rad, 0/manfiy/NaN rad', () => {
  assert.strictEqual(productVideoSecondsOk(10.0), true);
  assert.strictEqual(productVideoSecondsOk(9.96), true);
  assert.strictEqual(productVideoSecondsOk(1), true);
  assert.strictEqual(productVideoSecondsOk(10.25), true);
  assert.strictEqual(productVideoSecondsOk(10.26), false);
  assert.strictEqual(productVideoSecondsOk(10.5), false);
  assert.strictEqual(productVideoSecondsOk(60), false);
  for (const v of [0, -1, NaN, Infinity, '10', null, undefined]) {
    assert.strictEqual(productVideoSecondsOk(v), false, String(v));
  }
});

console.log(failed ? `\n${failed} ta yiqildi` : '\nhammasi o\'tdi');
process.exit(failed ? 1 : 0);
