/**
 * «Бош экран тепа банери» — пуллик жой (эга 2026-11-29; splash_ads.js `home_top_ticker`), Firestore Emulator.
 * Битта харид механизми (splash билан): ўз тарифи/босқичи, креатив (сарлавҳа/изоҳ/логотип/ҳавола), ҳамён, модерация,
 * рад — тўлиқ қайтариш, «Менинг рекламаларим», муддат тугаши. Splash'га таъсир йўқлиги ҳам текширилади.
 *
 *   firebase emulators:exec --only firestore --project demo-home-ticker-ads "node test/home_ticker_ads_cf.test.js"
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
require('../../functions_demand/test/helpers/emulator_hooks').installEmulatorClosedTxRetry();
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-home-ticker-ads';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index');
const admin = require('firebase-admin');
const s = require('../splash_ads');

const db = admin.firestore();
const ADMIN = '998915000001';
const ADV = '998913000001';
const ADV2 = '998913000002';
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });
const call = (name, data, who) => fns[name].run(data, typeof who === 'string' ? ctxOf(who) : (who || {}));
const T = 'home_top_ticker';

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
const today = s.dayKeyOf(NOW);
const logo = (p) => `https://firebasestorage.googleapis.com/v0/b/x.appspot.com/o/ads%2F${p}%2Flogo.png?alt=media&token=t`;
const REQ = (over = {}) => ({
  placement: T, clientRequestId: 'tick_00000001', days: 3, startDay: today, areaLevel: 'district', districts: ['gurlan'],
  creative: { title: 'Гурлан нон уйи', caption: 'Иссиқ нон ҳар куни 7:00 дан', logoUrl: logo(ADV), linkUrl: 'https://ava.uz' }, ...over,
});

async function main() {
  await clearEmulator();
  await db.doc(`users/${ADMIN}`).set({ role: 'admin' });
  await db.doc(`users/${ADV}`).set({ role: 'user', districtId: 'gurlan', appLang: 'ru', bonusBalance: 300000 });
  await db.doc(`users/${ADV2}`).set({ role: 'user', districtId: 'gurlan', bonusBalance: 100 });
  await db.doc('geo_districts/gurlan').set({ regionId: 'xorazm', active: true });
  await db.doc('geo_regions/xorazm').set({ name: 'Xorazm', active: true });

  await check('T1 соф: жой номи, креатив чегаралари (positive / negative / boundary)', async () => {
    assert.strictEqual(s.placementOf(undefined), 'splash');
    assert.strictEqual(s.placementOf(''), 'splash');
    assert.strictEqual(s.placementOf(T), T);
    assert.strictEqual(s.placementOf('home_banner'), null);
    assert.strictEqual(s.placementOf('__proto__'), null);
    const ok = s.validatePurchase(REQ(), ADV, NOW, T);
    assert.ok(ok.ok, JSON.stringify(ok.errors));
    assert.deepStrictEqual(ok.clean.creative, { title: 'Гурлан нон уйи', caption: 'Иссиқ нон ҳар куни 7:00 дан', logoUrl: logo(ADV), linkUrl: 'https://ava.uz' });
    assert.strictEqual(ok.clean.placement, T);
    assert.ok(s.validatePurchase(REQ({ creative: { title: 'x'.repeat(40) } }), ADV, NOW, T).ok, 'фақат сарлавҳа, 40 белги');
    assert.deepStrictEqual(s.validatePurchase(REQ({ creative: { title: 'x'.repeat(41) } }), ADV, NOW, T).errors, ['title']);
    assert.deepStrictEqual(s.validatePurchase(REQ({ creative: { caption: 'бор' } }), ADV, NOW, T).errors, ['title']);
    assert.ok(s.validatePurchase(REQ({ creative: { title: 'A', caption: 'c'.repeat(80) } }), ADV, NOW, T).ok);
    assert.deepStrictEqual(s.validatePurchase(REQ({ creative: { title: 'A', caption: 'c'.repeat(81) } }), ADV, NOW, T).errors, ['caption']);
    assert.deepStrictEqual(s.validatePurchase(REQ({ creative: { title: 'A', logoUrl: logo(ADV2) } }), ADV, NOW, T).errors, ['logoUrl']);
    assert.deepStrictEqual(s.validatePurchase(REQ({ creative: { title: 'A', linkUrl: 'http://x.uz' } }), ADV, NOW, T).errors, ['linkUrl']);
    assert.deepStrictEqual(s.validatePurchase(REQ(), ADV, NOW, 'nope').errors, ['placement']);
    // splash креатив қоидаси ўзгармаган (сарлавҳа йўқ — splash'да «content»).
    assert.deepStrictEqual(s.validatePurchase(REQ({ placement: undefined, creative: {} }), ADV, NOW).errors, ['content']);
  });

  await check('T2 тариф/босқич ЖОЙ бўйича алоҳида: splash тарифи тепа банерни очмайди; версия, аудит', async () => {
    await call('adminSplashAdPublishTariff', { perDay: { district: 90000, region: 200000, republic: 500000 } }, ADMIN);
    await call('adminSplashAdSaveConfig', { config: { stage: 'public', internalPhones: [] } }, ADMIN);
    const i0 = await call('splashAdGetPurchaseInfo', { placement: T }, ADV);
    assert.deepStrictEqual([i0.placement, i0.available, i0.perDay], [T, false, null], 'тепа банер тарифи йўқ — ёпиқ');
    await expectCode(call('splashAdQuote', REQ(), ADV), 'NOT_AVAILABLE');
    await expectCode(call('splashAdGetPurchaseInfo', { placement: 'bad' }, ADV), 'INVALID_REQUEST');
    await expectCode(call('adminSplashAdPublishTariff', { placement: T, perDay: { district: 1, region: 1, republic: 1 } }, ADV), 'PERMISSION_DENIED');
    const t1 = await call('adminSplashAdPublishTariff', { placement: T, perDay: { district: 15000, region: 40000, republic: 90000 }, note: 'v1' }, ADMIN);
    assert.strictEqual(t1.version, 1);
    assert.deepStrictEqual((await get('home_ticker_ad_tariffs/v1')).perDay, { district: 15000, region: 40000, republic: 90000 });
    assert.strictEqual((await get('splash_ad_config/main')).activeTariffVersion, 1, 'splash тарифи ўзгармади');
    assert.strictEqual((await call('splashAdGetPurchaseInfo', { placement: T }, ADV)).available, false, 'босқич OFF');
    await call('adminSplashAdSaveConfig', { placement: T, config: { stage: 'public', internalPhones: [] } }, ADMIN);
    const i1 = await call('splashAdGetPurchaseInfo', { placement: T }, ADV);
    assert.deepStrictEqual([i1.available, i1.tariffVersion, i1.perDay.district], [true, 1, 15000]);
    const sp = await call('splashAdGetPurchaseInfo', {}, ADV);
    assert.deepStrictEqual([sp.placement, sp.perDay.district], ['splash', 90000], 'эски мижоз (placement йўқ) — splash');
    const st = await call('adminSplashAdGetSettings', { placement: T }, ADMIN);
    assert.deepStrictEqual([st.placement, st.tariff.version, st.tariffVersions.length, st.config.stage], [T, 1, 1, 'public']);
    assert.strictEqual((await audits('home_ticker_ad_tariff_publish')).length, 1);
    assert.strictEqual((await audits('home_ticker_ad_config')).length, 1);
  });

  let orderId;
  await check('T3 харид: сервер нархи, ҳамён, ledger (placement), placement буюртмада, идемпотент', async () => {
    const q = await call('splashAdQuote', REQ(), ADV);
    assert.deepStrictEqual([q.amount, q.pricePerDay, q.tariffVersion], [45000, 15000, 1]);
    const r = await call('splashAdPurchase', { ...REQ(), expectedAmount: 45000 }, ADV);
    orderId = r.orderId;
    assert.deepStrictEqual([r.status, r.amount, r.duplicate], ['pending', 45000, false]);
    assert.notStrictEqual(orderId, s.orderIdOf(ADV, 'tick_00000001'), 'жой ID га қўшилган');
    assert.strictEqual(await bal(ADV), 255000);
    const o = await get(`splash_ad_orders/${orderId}`);
    assert.deepStrictEqual([o.placement, o.weight, o.creative.title, o.tariffVersion], [T, 15000, 'Гурлан нон уйи', 1]);
    assert.strictEqual((await get(`users/${ADV}/wallet_ledger/splash_pay_${orderId}`)).amount, -45000);
    const again = await Promise.all([call('splashAdPurchase', REQ(), ADV), call('splashAdPurchase', REQ(), ADV)]);
    assert.ok(again.every((x) => x.orderId === orderId && x.duplicate === true));
    assert.strictEqual(await bal(ADV), 255000);
    await expectCode(call('splashAdPurchase', REQ({ clientRequestId: 'tick_poor_0001', creative: { title: 'A' } }), ADV2), 'INSUFFICIENT_BALANCE');
    assert.strictEqual(await bal(ADV2), 100);
  });

  await check('T4 тасдиқ: home_ticker_paid (splash_ads ЭМАС), логотип нусхаси, телефон йўқ, хабар, идемпотент', async () => {
    const copies = [];
    s.testOverrides.storage = {
      async copyCreative(src, id, dir) { copies.push([src, dir]); return `https://firebasestorage.googleapis.com/v0/b/x/o/${encodeURIComponent(`${dir}/${id}`)}?alt=media&token=k`; },
    };
    const r = await call('adminModerateSplashAdOrder', { orderId, decision: 'approve' }, ADMIN);
    assert.deepStrictEqual([r.status, r.duplicate], ['approved', false]);
    assert.deepStrictEqual(copies, [[logo(ADV), 'platform_images/home_ticker_ads']]);
    const ad = await get(`home_ticker_paid/${orderId}`);
    assert.deepStrictEqual([ad.visible, ad.source, ad.weight, ad.title, ad.caption, ad.linkUrl], [true, 'paid', 15000, 'Гурлан нон уйи', 'Иссиқ нон ҳар куни 7:00 дан', 'https://ava.uz']);
    assert.deepStrictEqual(ad.areaKeys, ['d:gurlan']);
    assert.ok(ad.logoUrl.includes('platform_images%2Fhome_ticker_ads%2F'));
    assert.ok(!JSON.stringify(ad).includes(ADV.slice(3)), 'оммавий ҳужжатда телефон йўқ');
    assert.strictEqual(await get(`splash_ads/${orderId}`), undefined, 'эски иловалар splash қилиб кўрсатмасин');
    assert.strictEqual((await call('adminModerateSplashAdOrder', { orderId, decision: 'approve' }, ADMIN)).duplicate, true);
    assert.strictEqual((await audits('home_ticker_ad_order_approve')).length, 1);
    const n = (await db.collection(`users/${ADV}/notifications`).get()).docs.map((d) => d.data()).find((x) => x.source === 'splash_ad_approved');
    if (n) assert.ok(/верхнем баннере/.test(n.body), `хабар тепа банер ҳақида: ${n.body}`);
  });

  await check('T5 рад: сабаб, ТЎЛИҚ қайтариш, оммавий ҳужжат йўқ, аудит', async () => {
    const r2 = await call('splashAdPurchase', REQ({ clientRequestId: 'tick_00000002', areaLevel: 'republic', days: 1, creative: { title: 'Чегирма' } }), ADV);
    const before = await bal(ADV);
    assert.strictEqual(r2.amount, 90000);
    await expectCode(call('adminModerateSplashAdOrder', { orderId: r2.orderId, decision: 'reject', reason: '' }, ADMIN), 'REASON_REQUIRED');
    await call('adminModerateSplashAdOrder', { orderId: r2.orderId, decision: 'reject', reason: 'Матн қоидага зид' }, ADMIN);
    assert.strictEqual(await bal(ADV), before + 90000);
    assert.strictEqual((await get(`splash_ad_orders/${r2.orderId}`)).refund.wallet, 90000);
    assert.strictEqual(await get(`home_ticker_paid/${r2.orderId}`), undefined);
    assert.strictEqual((await audits('home_ticker_ad_order_reject')).length, 1);
  });

  await check('T6 «Менинг рекламаларим»: жой номи, сарлавҳа/изоҳ/логотип (тепа банерда кўрсатиш статистикаси йўқ)', async () => {
    const mine = await call('splashAdListMyOrders', {}, ADV);
    assert.strictEqual(mine.orders.length, 2);
    const ok = mine.orders.find((x) => x.orderId === orderId);
    assert.deepStrictEqual([ok.placement, ok.status, ok.text, ok.caption, ok.imageUrl, ok.impressions], [T, 'approved', 'Гурлан нон уйи', 'Иссиқ нон ҳар куни 7:00 дан', logo(ADV), 0]);
  });

  await check('T7 муддат тугаши: home_ticker_paid ҳам visible=false (идемпотент)', async () => {
    const functions = require('firebase-functions');
    const api = s.attachSplashAds({}, {
      functions, db, admin, callerPhone: () => '', canonicalUid: (x) => x, requireCallerRoles: async () => ADMIN, notifyUserInApp: async () => {},
    });
    await db.doc('home_ticker_paid/old').set({ title: 'Эски', visible: true, endAt: admin.firestore.Timestamp.fromMillis(NOW - 1000) });
    const r = await api.runExpire(NOW);
    assert.ok(r.expired >= 1);
    assert.strictEqual((await get('home_ticker_paid/old')).visible, false);
    assert.strictEqual((await get(`home_ticker_paid/${orderId}`)).visible, true);
    assert.strictEqual((await api.runExpire(NOW)).expired, 0);
  });

  const passed = results.filter(Boolean).length;
  console.log(`\n${passed} passed, ${results.length - passed} failed`);
  process.exit(passed === results.length ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
