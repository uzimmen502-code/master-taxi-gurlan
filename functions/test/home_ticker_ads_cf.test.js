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
/** Алоҳида уланган API (вақт/хабар алмаштирилган) — callable'ни бевосита чақириш. */
const api_call = (api, name, data, ctx) => api.__exports[name].run(data, ctx);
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
const img = (p) => `https://firebasestorage.googleapis.com/v0/b/x.appspot.com/o/ads%2F${p}%2Fbanner.jpg?alt=media&token=t`;
/** Эга 2026-11-30: тепа банер ҳам расмли (бош экран банери креативи). */
const IMGC = { imageUrl: img(ADV), linkUrl: 'https://ava.uz' };
const REQ = (over = {}) => ({
  placement: T, clientRequestId: 'tick_00000001', days: 3, startDay: today, areaLevel: 'district', districts: ['gurlan'],
  creative: IMGC, ...over,
});

async function main() {
  await clearEmulator();
  await db.doc(`users/${ADMIN}`).set({ role: 'admin' });
  await db.doc(`users/${ADV}`).set({ role: 'user', districtId: 'gurlan', appLang: 'ru', bonusBalance: 300000 });
  await db.doc(`users/${ADV2}`).set({ role: 'user', districtId: 'gurlan', bonusBalance: 100 });
  await db.doc('geo_districts/gurlan').set({ regionId: 'xorazm', active: true });
  // Оғирлик учун қамров (эга 2026-11-29): вилоятда 4 туман, бошқа вилоятда 1 → республика 5.
  for (const id of ['urganch', 'xiva', 'xonqa']) await db.doc(`geo_districts/${id}`).set({ regionId: 'xorazm', active: true });
  await db.doc('geo_districts/nukus').set({ regionId: 'qq', active: true });
  await db.doc('geo_regions/xorazm').set({ name: 'Xorazm', active: true });

  await check('T1 соф: жой номи; тепа банер креативи — расм мажбурий, дўкон ёки ҳавола, ихтиёрий видео (эга 2026-11-30)', async () => {
    assert.strictEqual(s.placementOf(undefined), 'splash');
    assert.strictEqual(s.placementOf(''), 'splash');
    assert.strictEqual(s.placementOf(T), T);
    assert.strictEqual(s.placementOf('home_banner_x'), null);
    assert.strictEqual(s.placementOf('__proto__'), null);
    const ok = s.validatePurchase(REQ(), ADV, NOW, T);
    assert.ok(ok.ok, JSON.stringify(ok.errors));
    assert.deepStrictEqual(ok.clean.creative, { imageUrl: img(ADV), publicId: '', linkUrl: 'https://ava.uz', video: null });
    assert.strictEqual(ok.clean.placement, T);
    assert.deepStrictEqual(s.validatePurchase(REQ({ creative: { linkUrl: 'https://ava.uz' } }), ADV, NOW, T).errors, ['imageUrl'], 'расм мажбурий');
    assert.deepStrictEqual(s.validatePurchase(REQ({ creative: { imageUrl: img(ADV2), linkUrl: 'https://ava.uz' } }), ADV, NOW, T).errors, ['imageUrl'], 'бегона расм');
    assert.deepStrictEqual(s.validatePurchase(REQ({ creative: { imageUrl: img(ADV) } }), ADV, NOW, T).errors, ['target']);
    assert.deepStrictEqual(s.validatePurchase(REQ({ creative: { imageUrl: img(ADV), linkUrl: 'http://x.uz' } }), ADV, NOW, T).errors, ['linkUrl']);
    // Эски сарлавҳали креатив энди қабул қилинмайди (расм йўқ).
    assert.deepStrictEqual(s.validatePurchase(REQ({ creative: { logoUrl: logo(ADV), linkUrl: 'https://ava.uz', title: 'Нон' } }), ADV, NOW, T).errors, ['imageUrl']);
    assert.deepStrictEqual(s.validatePurchase(REQ(), ADV, NOW, 'nope').errors, ['placement']);
    // splash креатив қоидаси ўзгармаган.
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
    assert.deepStrictEqual([o.placement, o.weight, o.creative.imageUrl, o.tariffVersion], [T, 15000, img(ADV), 1]);
    assert.strictEqual((await get(`users/${ADV}/wallet_ledger/splash_pay_${orderId}`)).amount, -45000);
    const again = await Promise.all([call('splashAdPurchase', REQ(), ADV), call('splashAdPurchase', REQ(), ADV)]);
    assert.ok(again.every((x) => x.orderId === orderId && x.duplicate === true));
    assert.strictEqual(await bal(ADV), 255000);
    await expectCode(call('splashAdPurchase', REQ({ clientRequestId: 'tick_poor_0001', creative: { imageUrl: img(ADV2), linkUrl: 'https://ava.uz' } }), ADV2), 'INSUFFICIENT_BALANCE');
    assert.strictEqual(await bal(ADV2), 100);
  });

  await check('T4 тасдиқ: home_ticker_paid (splash_ads ЭМАС), логотип нусхаси, телефон йўқ, хабар, идемпотент', async () => {
    const copies = [];
    s.testOverrides.storage = {
      async copyCreative(src, id, dir) { copies.push([src, dir]); return `https://firebasestorage.googleapis.com/v0/b/x/o/${encodeURIComponent(`${dir}/${id}`)}?alt=media&token=k`; },
    };
    const r = await call('adminModerateSplashAdOrder', { orderId, decision: 'approve' }, ADMIN);
    assert.deepStrictEqual([r.status, r.duplicate], ['approved', false]);
    assert.deepStrictEqual(copies, [[img(ADV), 'platform_images/home_ticker_ads']]);
    const ad = await get(`home_ticker_paid/${orderId}`);
    assert.deepStrictEqual([ad.visible, ad.source, ad.weight, ad.publicId, ad.linkUrl, ad.videoClipId, ad.videoActive], [true, 'paid', 15000, '', 'https://ava.uz', '', false]);
    assert.deepStrictEqual(ad.areaKeys, ['d:gurlan']);
    assert.ok(ad.imageUrl.includes('platform_images%2Fhome_ticker_ads%2F'));
    assert.strictEqual(ad.title, undefined, 'эски иловалар (сарлавҳа кутади) бу ҳужжатни кўрсатмайди');
    assert.ok(!JSON.stringify(ad).includes(ADV.slice(3)), 'оммавий ҳужжатда телефон йўқ');
    assert.strictEqual(await get(`splash_ads/${orderId}`), undefined, 'эски иловалар splash қилиб кўрсатмасин');
    assert.strictEqual((await call('adminModerateSplashAdOrder', { orderId, decision: 'approve' }, ADMIN)).duplicate, true);
    assert.strictEqual((await audits('home_ticker_ad_order_approve')).length, 1);
    const n = (await db.collection(`users/${ADV}/notifications`).get()).docs.map((d) => d.data()).find((x) => x.source === 'splash_ad_approved');
    if (n) assert.ok(/верхнем баннере/.test(n.body), `хабар тепа банер ҳақида: ${n.body}`);
  });

  await check('T5 рад: сабаб, ТЎЛИҚ қайтариш, оммавий ҳужжат йўқ, аудит', async () => {
    const r2 = await call('splashAdPurchase', REQ({ clientRequestId: 'tick_00000002', areaLevel: 'republic', days: 1, creative: IMGC }), ADV);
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
    assert.deepStrictEqual([ok.placement, ok.status, ok.imageUrl, ok.hasVideo, ok.impressions], [T, 'approved', img(ADV), false, 0]);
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

  // ══ Эга 2026-11-29 тузатишлари ══
  const functionsLib = require('firebase-functions');
  const apiAt = (nowMs, extra = {}) => { const ex = {}; const r = s.attachSplashAds(ex, {
    functions: functionsLib, db, admin, callerPhone: (c) => String(c.auth.token.phone_number || '').replace('+', ''), canonicalUid: (x) => x,
    requireCallerRoles: async () => ADMIN,
    notifyUserInApp: async () => {}, nowMs: () => nowMs, ...extra,
  }); r.__exports = ex; return r; };

  await check('T8 оғирлик = бир туманга тушадиган кунлик тўлов (positive / negative / boundary) + буюртмада', async () => {
    assert.strictEqual(s.weightPerDistrict(15000, 1), 15000);
    assert.strictEqual(s.weightPerDistrict(150000, 10), 15000, '10 туман — ҳар туманда бир туман улуши');
    assert.strictEqual(s.weightPerDistrict(40000, 4), 10000);
    assert.strictEqual(s.weightPerDistrict(90000, 7), 12857, 'бутун сон (round)');
    assert.strictEqual(s.weightPerDistrict(1, 206), 1, 'камида 1');
    assert.strictEqual(s.weightPerDistrict(5000, 0), 5000, 'нотўғри қамров — 1');
    assert.strictEqual(s.weightPerDistrict(5000, 2.5), 5000);
    const reg = await call('splashAdPurchase', REQ({ clientRequestId: 'tick_reg_0001', areaLevel: 'region', regionId: 'xorazm', days: 1, creative: IMGC }), ADV);
    const ro = await get(`splash_ad_orders/${reg.orderId}`);
    assert.deepStrictEqual([ro.pricePerDay, ro.weightUnits, ro.weight], [40000, 4, 10000], 'вилоят 40 000 / 4 туман');
    const rep = await call('splashAdPurchase', REQ({ clientRequestId: 'tick_rep_0001', areaLevel: 'republic', days: 1, creative: IMGC }), ADV);
    const po = await get(`splash_ad_orders/${rep.orderId}`);
    assert.deepStrictEqual([po.pricePerDay, po.weightUnits, po.weight], [90000, 5, 18000], 'республика 90 000 / 5 туман');
    const two = await call('splashAdPurchase', REQ({ clientRequestId: 'tick_two_0001', districts: ['gurlan', 'xiva'], days: 1, creative: IMGC }), ADV);
    const to = await get(`splash_ad_orders/${two.orderId}`);
    assert.deepStrictEqual([to.pricePerDay, to.weightUnits, to.weight], [30000, 2, 15000], '2 туман = ҳар туманда 1 туман улуши');
  });

  await check('T9 модераторларга хабар: ҳар янги буюртмада админга иловада (телефонсиз), такрорий чақирувда йўқ', async () => {
    const sent = [];
    const list = async () => sent.filter((x) => x.source === 'splash_ad_moderation');
    const before = 0;
    const tg = [];
    const api = apiAt(Date.now(), { notifyUserInApp: async (n) => { sent.push(n); }, sendAdminTelegram: async (t) => { tg.push(t); } });
    const ctx = ctxOf(ADV);
    const a = await api_call(api, 'splashAdPurchase', REQ({ clientRequestId: 'tick_mod_0001', days: 1, creative: IMGC }), ctx);
    const after = await list();
    assert.strictEqual(after.length, before + 1, 'битта админ — битта хабар');
    assert.strictEqual(after[0].userId, ADMIN);
    const n = after.find((x) => x.extraData && x.extraData.orderId === a.orderId);
    assert.ok(n && /Тепа банер/.test(n.title), JSON.stringify(n));
    assert.ok(!JSON.stringify(n).includes(ADV.slice(3)), 'хабарда рекламачи телефони йўқ');
    assert.strictEqual(tg.length, 1);
    assert.ok(tg[0].includes(a.orderId) && !tg[0].includes(ADV.slice(3)));
    await api_call(api, 'splashAdPurchase', REQ({ clientRequestId: 'tick_mod_0001', days: 1, creative: IMGC }), ctx);
    assert.strictEqual((await list()).length, before + 1, 'такрор — хабар йўқ');
    assert.strictEqual(tg.length, 1);
  });

  await check('T10 давр ТАСДИҚ вақтидан: кеч тасдиқ — тўлиқ муддат; эрта тасдиқ — танланган кундан; 24 с дан кейин — ORDER_EXPIRED', async () => {
    s.testOverrides.storage = { async copyCreative(src, id, dir) { return `https://firebasestorage.googleapis.com/v0/b/x/o/${encodeURIComponent(`${dir}/${id}`)}?alt=media&token=k`; } };
    const DAY = 86400000;
    // (а) бугун танланган, тасдиқ 10 соатдан кейин → бошланиш = тасдиқ вақти, тугаш = +3 кун.
    const late = await call('splashAdPurchase', REQ({ clientRequestId: 'tick_late_001', days: 3, creative: IMGC }), ADV);
    const approveAt = s.dayStartMs(today) + 10 * 3600000 + 777;
    const api = apiAt(approveAt);
    await api_call(api, 'adminModerateSplashAdOrder', { orderId: late.orderId, decision: 'approve' }, ctxOf(ADMIN));
    const lo = await get(`splash_ad_orders/${late.orderId}`);
    const lp = await get(`home_ticker_paid/${late.orderId}`);
    assert.deepStrictEqual([lo.startAt.toMillis(), lo.endAt.toMillis()], [approveAt, approveAt + 3 * DAY]);
    assert.deepStrictEqual([lp.startAt.toMillis(), lp.endAt.toMillis()], [approveAt, approveAt + 3 * DAY]);
    assert.strictEqual(lo.requestedStartAt.toMillis(), s.dayStartMs(today), 'танланган сана сақланади');
    // (б) эртага танланган, бугун тасдиқ → эртанги 00:00 дан 1 кун.
    const tomorrow = s.dayKeyOf(s.dayStartMs(today) + DAY + 3600000);
    const early = await call('splashAdPurchase', REQ({ clientRequestId: 'tick_early_01', days: 1, startDay: tomorrow, creative: IMGC }), ADV);
    await api_call(api, 'adminModerateSplashAdOrder', { orderId: early.orderId, decision: 'approve' }, ctxOf(ADMIN));
    const eo = await get(`splash_ad_orders/${early.orderId}`);
    assert.deepStrictEqual([eo.startAt.toMillis(), eo.endAt.toMillis()], [s.dayStartMs(tomorrow), s.dayStartMs(tomorrow) + DAY]);
    // (в) танланган бошланиш + 24 с ўтган — тасдиқлаб бўлмайди.
    const stale = await call('splashAdPurchase', REQ({ clientRequestId: 'tick_stale_01', days: 1, creative: IMGC }), ADV);
    await expectCode(api_call(apiAt(s.dayStartMs(today) + s.APPROVAL_GRACE_MS), 'adminModerateSplashAdOrder', { orderId: stale.orderId, decision: 'approve' }, ctxOf(ADMIN)), 'ORDER_EXPIRED');
    await expectCode(api_call(apiAt(s.dayStartMs(today) + s.APPROVAL_GRACE_MS - 1), 'adminModerateSplashAdOrder', { orderId: stale.orderId, decision: 'approve' }, ctxOf(ADMIN)).then(() => { throw new Error('approved_ok'); }), 'approved_ok');
    assert.strictEqual(s.tashkentDateTime(Date.UTC(2026, 10, 29, 5, 30)), '2026-11-29 10:30');
  });

  await check('T11 муддатида кўрилмаган буюртма — автоматик рад, ТЎЛИҚ қайтариш (ledger), хабар, идемпотент; бошқалар тегилмайди', async () => {
    const DAY = 86400000;
    await db.doc(`users/${ADV}`).update({ bonusBalance: 500000 }); // тест: аввалги харидлар баланс ечди
    const mk = async (crid) => (await call('splashAdPurchase', REQ({ clientRequestId: crid, days: 1, creative: IMGC }), ADV)).orderId;
    const oldId = await mk('tick_auto_old1');
    const freshId = await mk('tick_auto_new1');
    // eski: tanlangan boshlanish 2 kun oldin (emulyatorda sana o'zgartiriladi — test uchun).
    await db.doc(`splash_ad_orders/${oldId}`).update({ startAt: admin.firestore.Timestamp.fromMillis(NOW - 2 * DAY) });
    const before = await bal(ADV);
    const amount = (await get(`splash_ad_orders/${oldId}`)).amount;
    const notes = [];
    const api = apiAt(NOW, { notifyUserInApp: async (n) => { notes.push(n); } });
    const [r1, r2] = await Promise.all([api.runAutoReject(NOW), api.runAutoReject(NOW)]);
    assert.strictEqual(r1.rejected + r2.rejected, 1, 'параллел ишга тушса ҳам бир марта');
    const o = await get(`splash_ad_orders/${oldId}`);
    assert.deepStrictEqual([o.status, o.autoRejected, o.refund.wallet, o.decidedBy], ['rejected', true, amount, 'system']);
    assert.strictEqual(await bal(ADV), before + amount);
    assert.strictEqual((await get(`users/${ADV}/wallet_ledger/splash_refund_${oldId}`)).amount, amount);
    assert.strictEqual((await get(`splash_ad_orders/${freshId}`)).status, 'pending', '24 соат ичидагиси тегилмайди');
    const n = notes.find((x) => x.extraData && x.extraData.orderId === oldId);
    assert.ok(n && /вовремя|возвращены/.test(n.body), `хабар (ru): ${n && n.body}`);
    assert.strictEqual((await audits('home_ticker_ad_order_auto_reject')).length, 1);
    assert.strictEqual((await api.runAutoReject(NOW)).rejected, 0, 'қайта — ҳеч нарса');
    assert.strictEqual(await bal(ADV), before + amount, 'икки марта қайтарилмади');
  });

  await check('T12 тугатиш иши: visible=true фильтри + саҳифалаш (300+ эски ёпиқ ҳужжат янгиларини тўсмайди)', async () => {
    const TSx = admin.firestore.Timestamp;
    for (let i = 0; i < 320; i += 160) {
      const b = db.batch();
      for (let j = i; j < i + 160; j++) b.set(db.doc(`home_ticker_paid/closed_${j}`), { title: 'x', visible: false, endAt: TSx.fromMillis(NOW - 10 * 86400000 + j) });
      await b.commit();
    }
    const b2 = db.batch();
    for (let j = 0; j < 305; j++) b2.set(db.doc(`home_ticker_paid/stale_${j}`), { title: 'y', visible: true, endAt: TSx.fromMillis(NOW - 1000 - j) });
    await b2.commit();
    const r = await apiAt(NOW).runExpire(NOW);
    assert.ok(r.expired >= 305, JSON.stringify(r));
    assert.ok(r.pages >= 2, 'саҳифаланди');
    const left = await db.collection('home_ticker_paid').where('visible', '==', true).where('endAt', '<', TSx.fromMillis(NOW)).get();
    assert.strictEqual(left.size, 0);
  });

  await check('T13 тепа банер видеоси (эга 2026-11-30): AVAGram клипи, келажакда — scheduled, вақти келгач active', async () => {
    await db.doc(`users/${ADV}`).update({ bonusBalance: 500000 });
    const vid = `https://firebasestorage.googleapis.com/v0/b/x.appspot.com/o/tv_clips%2F${ADV}%2Fv.mp4?alt=media&token=t`;
    const start = s.dayKeyOf(NOW + 2 * 86400000);
    const r = await call('splashAdPurchase', REQ({ clientRequestId: 'tick_video_001', days: 1, startDay: start,
      creative: { imageUrl: img(ADV), linkUrl: 'https://ava.uz', video: { videoUrl: vid, title: 'Нон' } } }), ADV);
    s.testOverrides.storage = { async copyCreative(src, id, dir) { return `https://firebasestorage.googleapis.com/v0/b/x/o/${encodeURIComponent(`${dir}/${id}`)}?alt=media&token=k`; } };
    await call('adminModerateSplashAdOrder', { orderId: r.orderId, decision: 'approve' }, ADMIN);
    const ad = await get(`home_ticker_paid/${r.orderId}`);
    const clipId = s.bannerClipIdOf(r.orderId);
    assert.deepStrictEqual([ad.videoClipId, ad.videoActive], [clipId, false]);
    assert.strictEqual((await get(`tv_clips/${clipId}`)).status, 'scheduled');
    const res = await apiAt(ad.startAt.toMillis() + 1000).runActivateBannerVideos(ad.startAt.toMillis() + 1000);
    assert.ok(res.activated >= 1);
    assert.strictEqual((await get(`tv_clips/${clipId}`)).status, 'active');
    assert.strictEqual((await get(`home_ticker_paid/${r.orderId}`)).videoActive, true);
  });
  const passed = results.filter(Boolean).length;
  console.log(`\n${passed} passed, ${results.length - passed} failed`);
  process.exit(passed === results.length ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
