/**
 * «Бош экран банери» — пуллик жой (эга 2026-11-29; splash_ads.js `home_banner`), Firestore Emulator.
 * Расм мажбурий, дўкон/бизнес ҳаволаси (publicId, эгалиги текширилади) ёки https ҳавола, ихтиёрий видео
 * (тасдиқда AVAGram'да оддий реклама клипи — банер нархига киради), кунлик тариф, ҳамён, модерация, рад — тўлиқ
 * қайтариш, видео фаоллашуви, муддат тугаши.
 *
 *   firebase emulators:exec --only firestore --project demo-home-banner-ads "node test/home_banner_ads_cf.test.js"
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
require('../../functions_demand/test/helpers/emulator_hooks').installEmulatorClosedTxRetry();
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-home-banner-ads';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index');
const admin = require('firebase-admin');
const functionsLib = require('firebase-functions');
const s = require('../splash_ads');

const db = admin.firestore();
const ADMIN = '998915000001';
const ADV = '998913000001';
const ADV2 = '998913000002';
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });
const call = (name, data, who) => fns[name].run(data, typeof who === 'string' ? ctxOf(who) : (who || {}));
const B = 'home_banner';

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) { results.push(false); console.log(`FAIL - ${name} :: ${e.stack || e.message}`); }
};
async function expectCode(promise, code) {
  await assert.rejects(promise, (e) => { assert.strictEqual((e.details && e.details.code) || e.message, code); return true; });
}
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
const get = async (p) => (await db.doc(p).get()).data();
const audits = async (kind) => (await db.collection('admin_audit').where('kind', '==', kind).get()).docs.map((d) => d.data());
const bal = async (p) => (await get(`users/${p}`)).bonusBalance;

const NOW = Date.now();
const DAY = 86400000;
const today = s.dayKeyOf(NOW);
const img = (p) => `https://firebasestorage.googleapis.com/v0/b/x.appspot.com/o/ads%2F${p}%2Fbanner.jpg?alt=media&token=t`;
const vid = (p) => `https://firebasestorage.googleapis.com/v0/b/x.appspot.com/o/tv_clips%2F${p}%2Fv.mp4?alt=media&token=t`;
const poster = (p) => `https://firebasestorage.googleapis.com/v0/b/x.appspot.com/o/tv_clips%2F${p}%2Fp.jpg?alt=media&token=t`;
const SHOP_ID = 'Abcdefgh23';
const OTHER_ID = 'Zyxwvuts98';
const REQ = (over = {}) => ({
  placement: B, clientRequestId: 'banner_0000001', days: 3, startDay: today, areaLevel: 'district', districts: ['gurlan'],
  creative: { imageUrl: img(ADV), publicId: SHOP_ID }, ...over,
});

async function main() {
  await clearEmulator();
  await db.doc(`users/${ADMIN}`).set({ role: 'admin' });
  await db.doc(`users/${ADV}`).set({ role: 'user', districtId: 'gurlan', appLang: 'uz_Cyrl', bonusBalance: 500000 });
  await db.doc(`users/${ADV2}`).set({ role: 'user', districtId: 'gurlan', bonusBalance: 100 });
  await db.doc('geo_districts/gurlan').set({ regionId: 'xorazm', active: true, name: 'Гурлан' });
  await db.doc('geo_districts/urganch').set({ regionId: 'xorazm', active: true, name: 'Урганч' });
  await db.doc('geo_regions/xorazm').set({ name: 'Xorazm', active: true });
  await db.doc(`tv_shops/${ADV}`).set({ ownerPhone: ADV, publicId: SHOP_ID, name: 'Гурлан нон' });
  await db.doc(`tv_shops/${ADV2}`).set({ ownerPhone: ADV2, publicId: OTHER_ID, name: 'Бошқа' });

  await check('H1 соф: креатив — расм мажбурий, дўкон ёки ҳавола, видео (positive / negative / boundary)', async () => {
    assert.strictEqual(s.placementOf(B), B);
    const ok = s.validatePurchase(REQ(), ADV, NOW, B);
    assert.ok(ok.ok, JSON.stringify(ok.errors));
    assert.deepStrictEqual(ok.clean.creative, { imageUrl: img(ADV), publicId: SHOP_ID, linkUrl: '', video: null });
    assert.deepStrictEqual(s.validatePurchase(REQ({ creative: { publicId: SHOP_ID } }), ADV, NOW, B).errors, ['imageUrl'], 'расм мажбурий');
    assert.deepStrictEqual(s.validatePurchase(REQ({ creative: { imageUrl: img(ADV2), publicId: SHOP_ID } }), ADV, NOW, B).errors, ['imageUrl'], 'бегона расм');
    assert.deepStrictEqual(s.validatePurchase(REQ({ creative: { imageUrl: img(ADV) } }), ADV, NOW, B).errors, ['target'], 'на дўкон, на ҳавола');
    assert.ok(s.validatePurchase(REQ({ creative: { imageUrl: img(ADV), linkUrl: 'https://ava.uz' } }), ADV, NOW, B).ok, 'ташқи ҳавола');
    assert.deepStrictEqual(s.validatePurchase(REQ({ creative: { imageUrl: img(ADV), linkUrl: 'http://ava.uz' } }), ADV, NOW, B).errors, ['linkUrl']);
    assert.deepStrictEqual(s.validatePurchase(REQ({ creative: { imageUrl: img(ADV), publicId: 'short' } }), ADV, NOW, B).errors, ['publicId']);
    // Иккаласи бўлса — дўкон устун, ҳавола сақланмайди.
    assert.strictEqual(s.validatePurchase(REQ({ creative: { imageUrl: img(ADV), publicId: SHOP_ID, linkUrl: 'https://x.uz' } }), ADV, NOW, B).clean.creative.linkUrl, '');
    const v = (video) => s.validatePurchase(REQ({ creative: { imageUrl: img(ADV), publicId: SHOP_ID, video } }), ADV, NOW, B);
    const withVideo = v({ videoUrl: vid(ADV), posterUrl: poster(ADV), title: 'Иссиқ нон', ownerName: 'Али' });
    assert.ok(withVideo.ok, JSON.stringify(withVideo.errors));
    assert.deepStrictEqual(withVideo.clean.creative.video, { videoUrl: vid(ADV), posterUrl: poster(ADV), title: 'Иссиқ нон', ownerName: 'Али', socialConsent: false }, 'розилик сукути — йўқ');
    assert.strictEqual(v({ videoUrl: vid(ADV), title: 'x', socialConsent: true }).clean.creative.video.socialConsent, true);
    assert.deepStrictEqual(v({ videoUrl: vid(ADV), title: 'x', socialConsent: 'yes' }).errors, ['video.socialConsent']);
    assert.ok(v({ videoUrl: vid(ADV), title: 't'.repeat(80) }).ok, 'сарлавҳа 80 — чегара');
    assert.deepStrictEqual(v({ videoUrl: vid(ADV), title: 't'.repeat(81) }).errors, ['video.title']);
    assert.deepStrictEqual(v({ videoUrl: vid(ADV), title: '' }).errors, ['video.title']);
    assert.deepStrictEqual(v({ videoUrl: vid(ADV2), title: 'x' }).errors, ['video.videoUrl'], 'бегона видео');
    assert.deepStrictEqual(v({ videoUrl: img(ADV), title: 'x' }).errors, ['video.videoUrl'], 'ads/ папкаси видео эмас');
    assert.deepStrictEqual(v({ videoUrl: vid(ADV), posterUrl: poster(ADV2), title: 'x' }).errors, ['video.posterUrl']);
    assert.strictEqual(v(null).clean.creative.video, null);
  });

  await check('H2 тариф/босқич ЖОЙ бўйича алоҳида; тарифсиз — ёпиқ; 0 сўмлик тариф қабул қилинмайди', async () => {
    const i0 = await call('splashAdGetPurchaseInfo', { placement: B }, ADV);
    assert.deepStrictEqual([i0.placement, i0.available], [B, false]);
    await expectCode(call('splashAdQuote', REQ(), ADV), 'NOT_AVAILABLE');
    await expectCode(call('adminSplashAdPublishTariff', { placement: B, perDay: { district: 0, region: 1, republic: 1 } }, ADMIN), 'TARIFF_INVALID');
    const t1 = await call('adminSplashAdPublishTariff', { placement: B, perDay: { district: 20000, region: 60000, republic: 150000 }, note: 'v1' }, ADMIN);
    assert.strictEqual(t1.version, 1);
    assert.deepStrictEqual((await get('home_banner_ad_tariffs/v1')).perDay, { district: 20000, region: 60000, republic: 150000 });
    assert.strictEqual((await call('splashAdGetPurchaseInfo', { placement: B }, ADV)).available, false, 'босқич OFF');
    await call('adminSplashAdSaveConfig', { placement: B, config: { stage: 'public', internalPhones: [] } }, ADMIN);
    const i1 = await call('splashAdGetPurchaseInfo', { placement: B }, ADV);
    assert.deepStrictEqual([i1.available, i1.perDay.district], [true, 20000]);
    assert.strictEqual(await get('splash_ad_config/main'), undefined, 'splash созламасига тегилмади');
    assert.strictEqual((await audits('home_banner_ad_tariff_publish')).length, 1);
  });

  let orderId;
  await check('H3 харид: бегона/номаълум дўкон рад, сервер нархи, ҳамён, идемпотент', async () => {
    await expectCode(call('splashAdQuote', REQ({ creative: { imageUrl: img(ADV), publicId: OTHER_ID } }), ADV), 'TARGET_INVALID');
    await expectCode(call('splashAdQuote', REQ({ creative: { imageUrl: img(ADV), publicId: 'Qqqqqqqq22' } }), ADV), 'TARGET_INVALID');
    await db.doc(`tv_shops/${ADV}`).update({ status: 'blocked' });
    await expectCode(call('splashAdQuote', REQ(), ADV), 'TARGET_INVALID');
    await db.doc(`tv_shops/${ADV}`).update({ status: 'active' });
    const q = await call('splashAdQuote', REQ(), ADV);
    assert.deepStrictEqual([q.amount, q.pricePerDay, q.tariffVersion], [60000, 20000, 1]);
    const r = await call('splashAdPurchase', { ...REQ(), expectedAmount: 60000 }, ADV);
    orderId = r.orderId;
    assert.deepStrictEqual([r.status, r.amount, r.duplicate], ['pending', 60000, false]);
    assert.strictEqual(await bal(ADV), 440000);
    const o = await get(`splash_ad_orders/${orderId}`);
    assert.deepStrictEqual([o.placement, o.creative.publicId, o.creative.video], [B, SHOP_ID, null]);
    const again = await call('splashAdPurchase', REQ(), ADV);
    assert.ok(again.duplicate && again.orderId === orderId);
    assert.strictEqual(await bal(ADV), 440000, 'қайта чақирув — қайта ечмайди');
    await expectCode(call('splashAdPurchase', REQ({ clientRequestId: 'banner_poor_01', creative: { imageUrl: img(ADV2), linkUrl: 'https://x.uz' } }), ADV2), 'INSUFFICIENT_BALANCE');
  });

  const copies = [];
  s.testOverrides.storage = {
    async copyCreative(src, id, dir) { copies.push([src, dir]); return `https://firebasestorage.googleapis.com/v0/b/x/o/${encodeURIComponent(`${dir}/${id}`)}?alt=media&token=k`; },
  };

  await check('H4 тасдиқ (видеосиз): home_banner_paid, расм нусхаси, publicId, телефон йўқ, клип йўқ, идемпотент', async () => {
    const r = await call('adminModerateSplashAdOrder', { orderId, decision: 'approve' }, ADMIN);
    assert.deepStrictEqual([r.status, r.duplicate], ['approved', false]);
    assert.deepStrictEqual(copies, [[img(ADV), 'platform_images/home_banner_ads']]);
    const ad = await get(`home_banner_paid/${orderId}`);
    assert.deepStrictEqual([ad.visible, ad.source, ad.weight, ad.publicId, ad.linkUrl, ad.videoClipId, ad.videoActive],
      [true, 'paid', 20000, SHOP_ID, '', '', false]);
    assert.deepStrictEqual(ad.areaKeys, ['d:gurlan']);
    assert.ok(ad.imageUrl.includes('platform_images%2Fhome_banner_ads%2F'));
    assert.ok(!JSON.stringify(ad).includes(ADV.slice(3)), 'оммавий ҳужжатда телефон йўқ');
    assert.strictEqual(await get(`tv_clips/${s.bannerClipIdOf(orderId)}`), undefined);
    assert.strictEqual(await get(`splash_ads/${orderId}`), undefined);
    assert.strictEqual((await call('adminModerateSplashAdOrder', { orderId, decision: 'approve' }, ADMIN)).duplicate, true);
    assert.strictEqual((await audits('home_banner_ad_order_approve')).length, 1);
  });

  let videoOrder;
  await check('H5 видео билан, бугун: AVAGram оддий реклама клипи (active, basic, муддат = банер, телефон кўрсатилмайди)', async () => {
    const req = REQ({
      clientRequestId: 'banner_video_01', areaLevel: 'district', districts: ['urganch', 'gurlan'], days: 5,
      creative: { imageUrl: img(ADV), linkUrl: 'https://ava.uz', video: { videoUrl: vid(ADV), posterUrl: poster(ADV), title: 'Иссиқ нон', ownerName: 'Али', socialConsent: true } },
    });
    const r = await call('splashAdPurchase', req, ADV);
    videoOrder = r.orderId;
    assert.strictEqual(r.amount, 200000, '2 туман × 20 000 × 5 кун — видео учун алоҳида пул йўқ');
    await call('adminModerateSplashAdOrder', { orderId: videoOrder, decision: 'approve' }, ADMIN);
    const ad = await get(`home_banner_paid/${videoOrder}`);
    const clipId = s.bannerClipIdOf(videoOrder);
    assert.deepStrictEqual([ad.videoClipId, ad.videoActive, ad.linkUrl, ad.publicId], [clipId, true, 'https://ava.uz', '']);
    const c = await get(`tv_clips/${clipId}`);
    assert.deepStrictEqual([c.category, c.adTier, c.status, c.adScope, c.districtId, c.districtLabel, c.regionId],
      ['ad', 'basic', 'active', 'district', 'gurlan', 'Гурлан', 'xorazm']);
    assert.deepStrictEqual([c.videoUrl, c.posterUrl, c.title, c.ownerName, c.ownerPhone, c.showPhone, c.bannerOrderId, c.adDurationDays],
      [vid(ADV), poster(ADV), 'Иссиқ нон', 'Али', ADV, false, videoOrder, 5]);
    assert.strictEqual(c.socialConsent, true, 'рекламачи розилиги клипда');
    assert.strictEqual(c.expiresAt.toMillis(), ad.endAt.toMillis(), 'клип банер билан бирга тугайди');
  });

  await check('H6 видео билан, келажакда: клип scheduled; вақти келгач active (идемпотент), олдин — йўқ', async () => {
    const start = s.dayKeyOf(NOW + 3 * DAY);
    const r = await call('splashAdPurchase', REQ({
      clientRequestId: 'banner_video_02', startDay: start, areaLevel: 'republic', days: 1,
      creative: { imageUrl: img(ADV), publicId: SHOP_ID, video: { videoUrl: vid(ADV), title: 'Янги йил' } },
    }), ADV);
    await call('adminModerateSplashAdOrder', { orderId: r.orderId, decision: 'approve' }, ADMIN);
    const clipId = s.bannerClipIdOf(r.orderId);
    let c = await get(`tv_clips/${clipId}`);
    assert.deepStrictEqual([c.status, c.adScope, c.districtId, c.regionId], ['scheduled', 'national', 'gurlan', 'xorazm']);
    assert.strictEqual(c.socialConsent, false, 'розиликсиз — ижтимоий тармоқларга чиқмайди');
    assert.strictEqual((await get(`home_banner_paid/${r.orderId}`)).videoActive, false);
    const api = s.attachSplashAds({}, {
      functions: functionsLib, db, admin, callerPhone: () => '', canonicalUid: (x) => x, requireCallerRoles: async () => ADMIN, notifyUserInApp: async () => {},
    });
    const early = await api.runActivateBannerVideos(NOW);
    assert.strictEqual((await get(`tv_clips/${clipId}`)).status, 'scheduled', 'бошланишдан олдин — йўқ');
    assert.strictEqual(early.activated, 0);
    const startMs = (await get(`home_banner_paid/${r.orderId}`)).startAt.toMillis();
    const res = await api.runActivateBannerVideos(startMs + 1000);
    assert.strictEqual(res.activated, 1);
    c = await get(`tv_clips/${clipId}`);
    assert.strictEqual(c.status, 'active');
    assert.strictEqual((await get(`home_banner_paid/${r.orderId}`)).videoActive, true);
    assert.strictEqual((await api.runActivateBannerVideos(startMs + 2000)).activated, 0, 'идемпотент');
  });

  await check('H7 рад: ТЎЛИҚ қайтариш, банер ҳам, клип ҳам йўқ', async () => {
    const r = await call('splashAdPurchase', REQ({
      clientRequestId: 'banner_reject_1', days: 1, creative: { imageUrl: img(ADV), publicId: SHOP_ID, video: { videoUrl: vid(ADV), title: 'X' } },
    }), ADV);
    const before = await bal(ADV);
    await call('adminModerateSplashAdOrder', { orderId: r.orderId, decision: 'reject', reason: 'Расм сифатсиз' }, ADMIN);
    assert.strictEqual(await bal(ADV), before + r.amount);
    assert.strictEqual(await get(`home_banner_paid/${r.orderId}`), undefined);
    assert.strictEqual(await get(`tv_clips/${s.bannerClipIdOf(r.orderId)}`), undefined);
    assert.strictEqual((await audits('home_banner_ad_order_reject')).length, 1);
  });

  await check('H8 «Менинг рекламаларим»: жой, расм, видео белгиси', async () => {
    const mine = await call('splashAdListMyOrders', {}, ADV);
    const v = mine.orders.find((x) => x.orderId === videoOrder);
    assert.deepStrictEqual([v.placement, v.status, v.imageUrl, v.text, v.hasVideo], [B, 'approved', img(ADV), 'Иссиқ нон', true]);
    const plain = mine.orders.find((x) => x.orderId === orderId);
    assert.strictEqual(plain.hasVideo, false);
  });

  await check('H9 муддат тугаши: home_banner_paid ҳам visible=false', async () => {
    const api = s.attachSplashAds({}, {
      functions: functionsLib, db, admin, callerPhone: () => '', canonicalUid: (x) => x, requireCallerRoles: async () => ADMIN, notifyUserInApp: async () => {},
    });
    await db.doc('home_banner_paid/old').set({ visible: true, endAt: admin.firestore.Timestamp.fromMillis(NOW - 1000) });
    const r = await api.runExpire(NOW);
    assert.ok(r.expired >= 1);
    assert.strictEqual((await get('home_banner_paid/old')).visible, false);
    assert.strictEqual((await get(`home_banner_paid/${orderId}`)).visible, true);
  });

  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
