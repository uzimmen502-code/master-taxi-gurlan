/**
 * Маҳсулот видеоси ≤10 с (эга 2026-12-07) — соф функциялар (emulator керак эмас).
 *
 *   node test/product_video.test.js
 */
'use strict';
const assert = require('assert');
const pv = require('../product_video');

let failed = 0;
function check(name, fn) {
  try { fn(); console.log(`PASS - ${name}`); } catch (e) { failed += 1; console.log(`FAIL - ${name} :: ${e.message}`); }
}

const P = '998913000001';
const ready = (extra = {}) => ({
  ownerPhone: P, status: 'active', processingStatus: 'ready', productVideo: true, shopItemId: 'I1',
  posterUrl: 'https://cdn/p.jpg', productVideoSeconds: 10.0, ...extra,
});

check('ffmpeg Duration сатри → сония; топилмаса null', () => {
  assert.strictEqual(pv.parseFfmpegDurationSeconds('  Duration: 00:00:10.02, start: 0.000000, bitrate: 900 kb/s'), 10.02);
  assert.strictEqual(pv.parseFfmpegDurationSeconds('Duration: 00:01:02.50,'), 62.5);
  assert.strictEqual(pv.parseFfmpegDurationSeconds('Duration: N/A, bitrate: N/A'), null);
  assert.strictEqual(pv.parseFfmpegDurationSeconds(''), null);
  assert.strictEqual(pv.parseFfmpegDurationSeconds(null), null);
});

check('belgi manzili: sm_offer → platform_products, wholesale → wholesale_products, shopItemId → tv_shop_items', () => {
  assert.deepStrictEqual(pv.badgeTargetOf({ productVideo: true, linkKind: 'sm_offer', linkId: 'ps_k_1' }), { collection: 'platform_products', docId: 'ps_k_1' });
  assert.deepStrictEqual(pv.badgeTargetOf({ linkKind: 'sm_offer', linkId: 'ps_k_1' }), { collection: 'platform_products', docId: 'ps_k_1' });
  assert.deepStrictEqual(pv.badgeTargetOf({ productVideo: true, linkKind: 'wholesale_product', linkId: 'W1' }), { collection: 'wholesale_products', docId: 'W1' });
  assert.deepStrictEqual(pv.badgeTargetOf({ productVideo: true, shopItemId: 'I1' }), { collection: 'tv_shop_items', docId: 'I1' });
});

check('belgi yo\'q: mahsulot videosi emas (eski klip), taom, realty, yo\'l kengaytirish', () => {
  assert.strictEqual(pv.badgeTargetOf({ shopItemId: 'I1' }), null); // eski klip — tegilmaydi
  assert.strictEqual(pv.badgeTargetOf({ linkKind: 'wholesale_product', linkId: 'W1' }), null);
  assert.strictEqual(pv.badgeTargetOf({ productVideo: true, linkKind: 'restaurant_item', linkId: 'r', linkItemId: 'i' }), null);
  assert.strictEqual(pv.badgeTargetOf({ productVideo: true, linkKind: 'sm_offer', linkId: 'a/b' }), null);
  assert.strictEqual(pv.badgeTargetOf({ productVideo: true, linkKind: 'sm_offer', linkId: '' }), null);
  assert.strictEqual(pv.badgeTargetOf(null), null);
});

check('chegara: 10.0 s — belgi (seconds 10), 10.25 — ok, 10.5 — TOO_LONG, o\'lchanmagan — seconds 0', () => {
  assert.deepStrictEqual(pv.badgeOf('c1', ready()), { ok: true, badge: { clipId: 'c1', posterUrl: 'https://cdn/p.jpg', seconds: 10 } });
  assert.strictEqual(pv.badgeOf('c1', ready({ productVideoSeconds: 10.25 })).badge.seconds, 10);
  assert.strictEqual(pv.badgeOf('c1', ready({ productVideoSeconds: 6.6 })).badge.seconds, 7);
  assert.strictEqual(pv.badgeOf('c1', ready({ productVideoSeconds: 0.4 })).badge.seconds, 1);
  assert.deepStrictEqual(pv.badgeOf('c1', ready({ productVideoSeconds: 10.5 })), { ok: false, reason: 'TOO_LONG' });
  assert.deepStrictEqual(pv.badgeOf('c1', ready({ productVideoSeconds: 61 })), { ok: false, reason: 'TOO_LONG' });
  const r = ready();
  delete r.productVideoSeconds;
  assert.strictEqual(pv.badgeOf('c1', r).badge.seconds, 0);
});

check('holat: faol emas / tayyor emas / mahsulot videosi emas — belgi yo\'q; poster faqat https', () => {
  assert.strictEqual(pv.badgeOf('c1', ready({ status: 'pending' })).reason, 'NOT_ACTIVE');
  assert.strictEqual(pv.badgeOf('c1', ready({ status: 'blocked' })).reason, 'NOT_ACTIVE');
  assert.strictEqual(pv.badgeOf('c1', ready({ processingStatus: 'processing' })).reason, 'NOT_READY');
  assert.strictEqual(pv.badgeOf('c1', ready({ processingStatus: 'error' })).reason, 'NOT_READY');
  assert.strictEqual(pv.badgeOf('c1', ready({ productVideo: undefined })).reason, 'NOT_PRODUCT');
  assert.strictEqual(pv.badgeOf('c1', ready({ posterUrl: 'javascript:x' })).badge.posterUrl, '');
});

check('egalik: o\'z mahsuloti — ha; begona (foreign) — yo\'q; o\'chirilgan — yo\'q', () => {
  assert.strictEqual(pv.ownerAllowed('tv_shop_items', { ownerPhone: '+998913000001', status: 'active' }, null, P), true);
  assert.strictEqual(pv.ownerAllowed('tv_shop_items', { ownerPhone: '913000001' }, null, P), true);
  assert.strictEqual(pv.ownerAllowed('tv_shop_items', { ownerPhone: '998907778899' }, null, P), false);
  assert.strictEqual(pv.ownerAllowed('tv_shop_items', { ownerPhone: P, status: 'deleted' }, null, P), false);
  assert.strictEqual(pv.ownerAllowed('wholesale_products', { sellerId: P }, null, P), true);
  assert.strictEqual(pv.ownerAllowed('wholesale_products', { sellerId: '998907778899' }, null, P), false);
  const prod = { smPartnerKey: 'k1' };
  assert.strictEqual(pv.ownerAllowed('platform_products', prod, { partnerKey: 'k1', sellerId: P }, P), true);
  assert.strictEqual(pv.ownerAllowed('platform_products', prod, { partnerKey: 'k1', sellerId: '998907778899' }, P), false);
  assert.strictEqual(pv.ownerAllowed('platform_products', prod, null, P), false);
  assert.strictEqual(pv.ownerAllowed('platform_products', { smPartnerKey: 'k2' }, { partnerKey: 'k1', sellerId: P }, P), false);
  assert.strictEqual(pv.ownerAllowed('platform_products', { smPartnerKey: 'k1', smDeleted: true }, { partnerKey: 'k1', sellerId: P }, P), false);
  assert.strictEqual(pv.ownerAllowed('tv_shop_items', { ownerPhone: P }, null, null), false);
});

check('sameBadge: at maydonisiz solishtiradi', () => {
  assert.strictEqual(pv.sameBadge({ clipId: 'a', posterUrl: 'p', seconds: 10, at: 1 }, { clipId: 'a', posterUrl: 'p', seconds: 10 }), true);
  assert.strictEqual(pv.sameBadge({ clipId: 'a', posterUrl: 'p', seconds: 9 }, { clipId: 'a', posterUrl: 'p', seconds: 10 }), false);
  assert.strictEqual(pv.sameBadge(null, { clipId: 'a' }), false);
});

check('sozlama: to\'g\'ri — normal shakl; noto\'g\'ri bosqich/telefon/tuman — xato; yo\'q — off', () => {
  const v = pv.validateConfig({ stage: 'internal', internalPhones: ['+998 91 300 00 01', '913000001'], pilotDistrictIds: ['gurlan'] });
  assert.strictEqual(v.ok, true);
  assert.deepStrictEqual(v.value, { stage: 'internal', internalPhones: [P], pilotDistrictIds: ['gurlan'] });
  assert.deepStrictEqual(pv.validateConfig({ stage: 'beta' }).errors, ['stage']);
  assert.deepStrictEqual(pv.validateConfig({ stage: 'pilot', internalPhones: ['123'] }).errors, ['internalPhones']);
  assert.deepStrictEqual(pv.validateConfig({ stage: 'pilot', pilotDistrictIds: ['Gurlan Tumani'] }).errors, ['pilotDistrictIds']);
  assert.strictEqual(pv.validateConfig(null).ok, false);
  assert.strictEqual(pv.validateConfig({ stage: 'public' }).ok, true);
  assert.deepStrictEqual(pv.configOf(null), { stage: 'off', internalPhones: [], pilotDistrictIds: [] });
  assert.strictEqual(pv.configOf({ stage: 'xx' }).stage, 'off');
});

console.log(failed ? `\n${failed} ta yiqildi` : '\nhammasi o\'tdi');
process.exit(failed ? 1 : 0);
