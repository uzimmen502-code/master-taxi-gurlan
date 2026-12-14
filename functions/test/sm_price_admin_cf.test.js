/**
 * «Нарх назорати» (эга 2026-12-14) — sm_price_admin.js callable'лари, ҲАҚИҚИЙ `functions/index.js`, Firestore Emulator.
 * Рўйхат (open / reviewed / closed, сонлар, pct, таклиф маълумоти, ПИИ йўқ), қарор «Нарх тўғри» / «Таклифни яшириш»
 * (модерацияга қайтиш, ҳамкорга бир марта хабар, admin_audit, идемпотент), тунги иш билан ўзаро таъсир, модерация
 * тасдиғи ушловни ўчиради, индекс созламалари (қатъий текширув, таксономия гуруҳлари, аудит, noop).
 *
 *   firebase emulators:exec --only firestore --project demo-sm-price-admin --config ..\firebase.tests.json "node test/sm_price_admin_cf.test.js"
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
require('../../functions_demand/test/helpers/emulator_hooks').installEmulatorClosedTxRetry();
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-sm-price-admin';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index');
const admin = require('firebase-admin');
const X = require('../sm_price_index');
const A = require('../sm_price_admin');

const db = admin.firestore();
const ADMIN = '998915000001';
const USER = '998912000009';
const SELLER = '998901110001'; // ҳамкор (private/partner.sellerId) — жавобда кўринмаслиги керак
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });
const call = (name, data, who) => fns[name].run(data, who ? ctxOf(who) : {});

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.stack || e.message}`);
  }
};
async function expectCode(promise, code) {
  let caught;
  await assert.rejects(promise, (e) => {
    const got = (e.details && e.details.code) || e.message;
    assert.strictEqual(got, code, `kod ${got}: ${e.message}`);
    caught = e;
    return true;
  });
  return caught;
}
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
const get = async (path) => {
  const s = await db.doc(path).get();
  return s.exists ? s.data() : null;
};
const audits = async (kind) => (await db.collection('admin_audit').where('kind', '==', kind).get()).docs.map((d) => d.data());
const holdNews = async () => (await db.collection('admin_news').where('source', '==', 'sm_price_hold').get()).docs.map((d) => d.data());

const TODAY = X.dayKeyOf(Date.now());
const TAX = { categories: [{ id: 'food', groups: [{ id: 'rice', unit: 'kg' }, { id: 'egg', unit: 'piece' }] }] };
const OFFER = (id, x) => ({ smGroupId: 'rice', smStatus: 'active', smPartnerStatus: 'active', smModeration: 'approved', price: 16000, stock: 50,
  smRegionId: 'xorazm', unit: 'kg', name: `Гуруч ${id}`, smPartnerKey: `k_${id}`, smSampleRetireDone: true, ...x });

async function seed() {
  await clearEmulator();
  await db.doc(`users/${ADMIN}`).set({ role: 'admin' });
  await db.doc(`users/${USER}`).set({ role: 'user' });
  await db.doc(`users/${SELLER}`).set({ role: 'user', appLang: 'ru', phone: SELLER });
  await db.doc('taxonomy/supermarket').set(TAX);
  const put = (id, x) => db.doc(`platform_products/${id}`).set(OFFER(id, x));
  await Promise.all([
    put('ps_aaa1', { price: 16000 }),
    put('ps_bbb1', { price: 16500 }),
    put('ps_ccc1', { price: 17000 }),
    put('ps_ddd1', { price: 18000 }),
    // Ҳамкорнинг хато нархи (хўжалик номи — smSeller.farmName; ПИИ майдонлари рўйхатга чиқмаслиги керак).
    put('ps_typo', { price: 1600, name: 'Гуруч лазер', smSeller: { type: 'farmer', farmName: 'Ota xo‘jaligi', districtId: 'gurlan', regionId: 'xorazm' } }),
  ]);
  // Калитсиз (админ/эски) таклиф — ҳамкор эмас.
  const adOffer = OFFER('ad_typo', { price: 3000 });
  delete adOffer.smPartnerKey;
  await db.doc('platform_products/ad_typo').set(adOffer);
  await db.doc('platform_products/ps_typo/private/partner').set({ partnerKey: 'k_ps_typo', sellerId: SELLER, companyName: 'Ota', createdAt: admin.firestore.Timestamp.now() });
  // Ёпилган белгилар: 5 кун олдин (кўринади) ва 40 кун олдин (30 кундан эски — кўринмайди).
  const reviewedAt = admin.firestore.Timestamp.fromMillis(Date.parse('2026-12-01T10:00:00Z'));
  await db.doc('sm_price_flags/old_flag1').set({ productId: 'old_flag1', groupId: 'rice', regionId: 'xorazm', unit: 'kg', varietyId: '', price: 2000,
    offerPrice: 2000, medianX2: 32000, offers: 4, sellers: 4, basis: 'group', outlierPct: 50, active: false, status: 'ok', reviewedBy: ADMIN, reviewedAt,
    firstDay: X.addDays(TODAY, -9), episodeDay: X.addDays(TODAY, -9), lastDay: X.addDays(TODAY, -6), clearedDay: X.addDays(TODAY, -5), clearReason: 'normal',
    history: [{ day: X.addDays(TODAY, -9), event: 'flagged', price: 2000 }, { day: X.addDays(TODAY, -7), event: 'price_changed', price: 2000, prevStatus: 'ok', prevBy: ADMIN, prevAt: reviewedAt }] });
  await db.doc('sm_price_flags/old_flag2').set({ productId: 'old_flag2', groupId: 'rice', active: false, status: 'open', clearedDay: X.addDays(TODAY, -40), clearReason: 'gone' });
  // Белгилар — ҳақиқий тунги иш билан (бугунги кун).
  await X.runPriceIndex(db, admin, { nowMs: Date.now() });
}

async function main() {
  await seed();

  await check('A1 оддий фойдаланувчи ва кирмаган — рад (4 callable)', async () => {
    for (const name of ['adminListSmPriceFlags', 'adminReviewSmPriceFlag', 'adminGetSmPriceIndexSettings', 'adminSetSmPriceIndexSettings']) {
      await expectCode(call(name, { productId: 'ps_typo', decision: 'ok', settings: { outlierPct: 40 } }, USER), 'PERMISSION_DENIED');
      await expectCode(call(name, {}, null), 'UNAUTHENTICATED');
    }
    assert.strictEqual((await get('sm_price_flags/ps_typo')).status, 'open');
    assert.strictEqual(await get('settings/sm_price_index'), null);
  });

  await check('A2 open рўйхат: сонлар, тартиб (pct камаювчи), pct бутун, таклиф маълумоти, ПИИ йўқ; limit', async () => {
    const r = await call('adminListSmPriceFlags', { view: 'open' }, ADMIN);
    assert.strictEqual(r.ok, true);
    assert.strictEqual(r.view, 'open');
    assert.deepStrictEqual(r.counts, { open: 2, reviewed: 0, closed: 1 });
    assert.deepStrictEqual(r.flags.map((f) => [f.productId, f.pct]), [['ps_typo', 90], ['ad_typo', 81]]);
    const f = r.flags[0];
    // Медиана — сотувчи энг арзонлари [1600, 3000, 16000, 16500, 17000, 18000] → 2× = 16000 + 16500 = 32500.
    assert.deepStrictEqual({ ...f, history: undefined }, {
      productId: 'ps_typo', groupId: 'rice', varietyId: '', regionId: 'xorazm', unit: 'kg', price: 1600, offerPrice: 1600, medianX2: 32500, pct: 90,
      basis: 'group', sellers: 6, offers: 6, outlierPct: 50, status: 'open', active: true, firstDay: TODAY, episodeDay: TODAY, lastDay: TODAY,
      clearedDay: null, clearReason: null, reviewedBy: null, reviewedAtMs: null, history: undefined,
      name: 'Гуруч лазер', partnerOffer: true, sellerName: 'Ota xo‘jaligi', offerStatus: 'active', moderation: 'approved', priceHold: false, productExists: true,
    });
    assert.deepStrictEqual(f.history, [{ day: TODAY, event: 'flagged', price: 1600 }]);
    assert.deepStrictEqual([r.flags[1].partnerOffer, r.flags[1].sellerName, r.flags[1].name], [false, '', 'Гуруч ad_typo']);
    const json = JSON.stringify(r);
    assert.ok(!json.includes(SELLER) && !/sellerId|phone|districtId|companyName/.test(json), 'ПИИ йўқ');
    // Сукут — open; limit сонларга таъсир қилмайди.
    const one = await call('adminListSmPriceFlags', { limit: 1 }, ADMIN);
    assert.deepStrictEqual([one.view, one.flags.map((x) => x.productId), one.counts.open], ['open', ['ps_typo'], 2]);
  });

  await check('A3 рўйхат кириши нотўғри — INVALID_REQUEST (view, limit 0/101/сатр/каср)', async () => {
    let e = await expectCode(call('adminListSmPriceFlags', { view: 'all' }, ADMIN), 'INVALID_REQUEST');
    assert.strictEqual(e.details.field, 'view');
    for (const limit of [0, 101, '10', 2.5]) {
      e = await expectCode(call('adminListSmPriceFlags', { view: 'open', limit }, ADMIN), 'INVALID_REQUEST');
      assert.strictEqual(e.details.field, 'limit');
    }
  });

  await check('A4 closed: охирги 30 кун (40 кунлиги йўқ), clearedDay/clearReason, reviewedAtMs ва тарихдаги Timestamp → ms', async () => {
    const r = await call('adminListSmPriceFlags', { view: 'closed' }, ADMIN);
    assert.deepStrictEqual(r.flags.map((f) => f.productId), ['old_flag1']);
    const f = r.flags[0];
    const ms = Date.parse('2026-12-01T10:00:00Z');
    assert.deepStrictEqual([f.active, f.clearedDay, f.clearReason, f.status, f.reviewedBy, f.reviewedAtMs, f.pct], [false, X.addDays(TODAY, -5), 'normal', 'ok', ADMIN, ms, 87]);
    assert.strictEqual(f.history[1].prevAt, ms);
    assert.deepStrictEqual([f.productExists, f.name, f.partnerOffer], [false, '', false]);
  });

  await check('A5 «Нарх тўғри»: status ok, reviewedBy/At, тарих «reviewed», admin_audit; такрор — changed:false (аудит/тарих қайта ёзилмайди)', async () => {
    const r = await call('adminReviewSmPriceFlag', { productId: 'ad_typo', decision: 'ok' }, ADMIN);
    assert.deepStrictEqual(r, { ok: true, changed: true, status: 'ok', notified: false });
    const f = await get('sm_price_flags/ad_typo');
    assert.deepStrictEqual([f.status, f.reviewedBy, f.active], ['ok', ADMIN, true]);
    assert.ok(f.reviewedAt && typeof f.reviewedAt.toMillis === 'function');
    assert.deepStrictEqual(f.history.slice(-1), [{ day: TODAY, event: 'reviewed', decision: 'ok', by: ADMIN, price: 3000 }]);
    let au = await audits('sm_price_flag_review');
    assert.strictEqual(au.length, 1);
    assert.deepStrictEqual({ ...au[0], at: undefined }, { kind: 'sm_price_flag_review', actor: ADMIN, target: 'sm_price_flags/ad_typo', decision: 'ok', prevStatus: 'open', at: undefined });
    const again = await call('adminReviewSmPriceFlag', { productId: 'ad_typo', decision: 'ok' }, ADMIN);
    assert.deepStrictEqual(again, { ok: true, changed: false, status: 'ok', notified: false });
    au = await audits('sm_price_flag_review');
    assert.strictEqual(au.length, 1);
    assert.strictEqual((await get('sm_price_flags/ad_typo')).history.length, 2);
    // Таклифга тегилмайди.
    assert.deepStrictEqual([(await get('platform_products/ad_typo')).smStatus, (await get('platform_products/ad_typo')).smPriceHold], ['active', undefined]);
    const list = await call('adminListSmPriceFlags', { view: 'reviewed' }, ADMIN);
    assert.deepStrictEqual(list.counts, { open: 1, reviewed: 1, closed: 1 });
    assert.deepStrictEqual(list.flags.map((x) => [x.productId, x.status, x.reviewedBy]), [['ad_typo', 'ok', ADMIN]]);
  });

  await check('A6 ҳамкор эмас таклифни яшириш — NOT_PARTNER_OFFER (ҳеч нарса ўзгармайди)', async () => {
    const e = await expectCode(call('adminReviewSmPriceFlag', { productId: 'ad_typo', decision: 'hide' }, ADMIN), 'NOT_PARTNER_OFFER');
    assert.strictEqual(e.code, 'failed-precondition');
    assert.strictEqual((await get('sm_price_flags/ad_typo')).status, 'ok');
    assert.strictEqual((await get('platform_products/ad_typo')).smStatus, 'active');
  });

  await check('A7 «Таклифни яшириш»: таклиф pending/hidden/smPriceHold, белги hidden, аудит, ҳамкорга БИР хабар (ru); такрор — noop, хабар йўқ', async () => {
    const r = await call('adminReviewSmPriceFlag', { productId: 'ps_typo', decision: 'hide' }, ADMIN);
    assert.deepStrictEqual(r, { ok: true, changed: true, status: 'hidden', notified: true });
    const p = await get('platform_products/ps_typo');
    assert.deepStrictEqual([p.smModeration, p.smStatus, p.smPriceHold, p.smModeratedBy, p.smPartnerStatus, p.price], ['pending', 'hidden', true, ADMIN, 'active', 1600]);
    assert.ok(p.smPriceHoldAt && p.smModeratedAt && p.updatedAt);
    const f = await get('sm_price_flags/ps_typo');
    assert.deepStrictEqual([f.status, f.reviewedBy, f.active], ['hidden', ADMIN, true]);
    assert.deepStrictEqual(f.history.slice(-1), [{ day: TODAY, event: 'reviewed', decision: 'hide', by: ADMIN, price: 1600 }]);
    const au = (await audits('sm_price_flag_review')).filter((x) => x.decision === 'hide');
    assert.deepStrictEqual(au.map((x) => [x.target, x.actor, x.prevStatus]), [['sm_price_flags/ps_typo', ADMIN, 'open']]);
    let news = await holdNews();
    assert.strictEqual(news.length, 1);
    assert.strictEqual(news[0].targetUserId, SELLER);
    assert.strictEqual(news[0].title, A.HOLD_TEXT.ru.title);
    assert.strictEqual(news[0].body, A.HOLD_TEXT.ru.body.replace('{name}', 'Гуруч лазер'));
    assert.strictEqual(news[0].category, 'order');
    const again = await call('adminReviewSmPriceFlag', { productId: 'ps_typo', decision: 'hide' }, ADMIN);
    assert.deepStrictEqual(again, { ok: true, changed: false, status: 'hidden', notified: false });
    news = await holdNews();
    assert.strictEqual(news.length, 1);
    assert.strictEqual((await audits('sm_price_flag_review')).filter((x) => x.decision === 'hide').length, 1);
    // Рўйхатда — ушлов кўринади.
    const list = await call('adminListSmPriceFlags', { view: 'reviewed' }, ADMIN);
    const row = list.flags.find((x) => x.productId === 'ps_typo');
    assert.deepStrictEqual([row.status, row.priceHold, row.moderation, row.offerStatus], ['hidden', true, 'pending', 'hidden']);
  });

  await check('A8 ёпилган/йўқ белги — FLAG_NOT_ACTIVE; нотўғри productId/decision — INVALID_REQUEST', async () => {
    for (const decision of ['ok', 'hide']) {
      const e = await expectCode(call('adminReviewSmPriceFlag', { productId: 'old_flag1', decision }, ADMIN), 'FLAG_NOT_ACTIVE');
      assert.strictEqual(e.code, 'failed-precondition');
    }
    await expectCode(call('adminReviewSmPriceFlag', { productId: 'ps_aaa1', decision: 'ok' }, ADMIN), 'FLAG_NOT_ACTIVE');
    assert.strictEqual((await get('sm_price_flags/old_flag1')).status, 'ok');
    let e = await expectCode(call('adminReviewSmPriceFlag', { productId: 'ab', decision: 'ok' }, ADMIN), 'INVALID_REQUEST');
    assert.strictEqual(e.details.field, 'productId');
    e = await expectCode(call('adminReviewSmPriceFlag', { productId: 'ps_typo', decision: 'approve' }, ADMIN), 'INVALID_REQUEST');
    assert.strictEqual(e.details.field, 'decision');
  });

  await check('A9 тунги иш «яшириш»дан кейин: таклиф сотувда эмас → баҳоланмайди, белги active + hidden қолади; «ok» қарори сақланади', async () => {
    const out = await X.runPriceIndex(db, admin, { nowMs: Date.now() + 1000 });
    assert.strictEqual(out.cleared, 0);
    const f = await get('sm_price_flags/ps_typo');
    assert.deepStrictEqual([f.active, f.status, f.reviewedBy, f.history.length], [true, 'hidden', ADMIN, 2]);
    const g = await get('sm_price_flags/ad_typo');
    assert.deepStrictEqual([g.active, g.status], [true, 'ok']);
    const row = (await get('sm_price_index/xorazm')).rows.find((x) => x.g === 'rice' && x.v === '');
    assert.deepStrictEqual([row.p, row.id], [16000, 'ps_aaa1']);
  });

  await check('A10 модерация тасдиғи ушловни ўчиради (smPriceHold/At йўқ, сотувда); қайта яшириш — янги қарор ва иккинчи хабар', async () => {
    const r = await call('adminModerateSupermarketOffer', { productId: 'ps_typo', decision: 'approve' }, ADMIN);
    assert.deepStrictEqual([r.moderation, r.smStatus], ['approved', 'active']);
    let p = await get('platform_products/ps_typo');
    assert.deepStrictEqual([p.smPriceHold, p.smPriceHoldAt, p.smModeration, p.smStatus], [undefined, undefined, 'approved', 'active']);
    const again = await call('adminReviewSmPriceFlag', { productId: 'ps_typo', decision: 'hide' }, ADMIN);
    assert.deepStrictEqual(again, { ok: true, changed: true, status: 'hidden', notified: true });
    assert.strictEqual((await holdNews()).length, 2);
    // Рад этиш ҳам ушловни ўчиради.
    await call('adminModerateSupermarketOffer', { productId: 'ps_typo', decision: 'reject', reason: 'Нарх хато' }, ADMIN);
    p = await get('platform_products/ps_typo');
    assert.deepStrictEqual([p.smPriceHold, p.smPriceHoldAt, p.smModeration, p.smStatus], [undefined, undefined, 'rejected', 'hidden']);
  });

  await check('A11 созлама: ҳужжат йўқ — сукут, problems бўш, present:false', async () => {
    const r = await call('adminGetSmPriceIndexSettings', {}, ADMIN);
    assert.deepStrictEqual(r, {
      ok: true, settings: { enabled: true, outlierPct: 50, lowDataBelow: 2, historyDays: 30, minSellers: 2, varietyMinOffers: 3, excludeGroupIds: [] },
      problems: [], defaults: { enabled: true, outlierPct: 50, lowDataBelow: 2, historyDays: 30, minSellers: 2, varietyMinOffers: 3, excludeGroupIds: [] }, present: false,
    });
  });

  await check('A12 созлама: тўғри қисмий ўзгариш — merge, такрорсиз/тартибли гуруҳлар, updatedBy, аудит (фақат ўзгарган калитлар)', async () => {
    const r = await call('adminSetSmPriceIndexSettings', { settings: { outlierPct: 40, excludeGroupIds: ['rice', 'egg', 'rice'] } }, ADMIN);
    assert.deepStrictEqual(r, { ok: true, changed: true, settings: { enabled: true, outlierPct: 40, lowDataBelow: 2, historyDays: 30, minSellers: 2, varietyMinOffers: 3, excludeGroupIds: ['egg', 'rice'] } });
    const d = await get('settings/sm_price_index');
    assert.deepStrictEqual([d.outlierPct, d.excludeGroupIds, d.updatedBy], [40, ['egg', 'rice'], ADMIN]);
    assert.ok(d.updatedAt);
    const au = await audits('sm_price_index_settings');
    assert.strictEqual(au.length, 1);
    assert.deepStrictEqual({ ...au[0], at: undefined }, { kind: 'sm_price_index_settings', actor: ADMIN, target: 'settings/sm_price_index',
      before: { excludeGroupIds: null, outlierPct: null }, after: { excludeGroupIds: ['egg', 'rice'], outlierPct: 40 }, at: undefined });
    // Иккинчи ўзгариш — фақат ўзгарган калит аудитда; бошқалари сақланади.
    const r2 = await call('adminSetSmPriceIndexSettings', { settings: { outlierPct: 40, minSellers: 3 } }, ADMIN);
    assert.deepStrictEqual([r2.changed, r2.settings.minSellers, r2.settings.outlierPct, r2.settings.excludeGroupIds], [true, 3, 40, ['egg', 'rice']]);
    const au2 = await audits('sm_price_index_settings');
    assert.strictEqual(au2.length, 2);
    assert.ok(au2.some((x) => JSON.stringify(x.before) === '{"minSellers":null}' && JSON.stringify(x.after) === '{"minSellers":3}'));
    const g = await call('adminGetSmPriceIndexSettings', {}, ADMIN);
    assert.deepStrictEqual([g.present, g.settings.outlierPct, g.settings.minSellers, g.settings.excludeGroupIds, g.problems], [true, 40, 3, ['egg', 'rice'], []]);
  });

  await check('A13 созлама: нотўғри қиймат — INVALID_SETTINGS {field}; номаълум гуруҳ — {field, unknown}; ҳужжат ўзгармайди', async () => {
    const before = await get('settings/sm_price_index');
    const bad = [
      [{ outlierPct: 0 }, 'outlierPct'], [{ outlierPct: 91 }, 'outlierPct'], [{ outlierPct: 50.5 }, 'outlierPct'], [{ enabled: 'yes' }, 'enabled'],
      [{ lowDataBelow: 21 }, 'lowDataBelow'], [{ historyDays: 7 }, 'historyDays'], [{ minSellers: 1 }, 'minSellers'], [{ varietyMinOffers: 51 }, 'varietyMinOffers'],
      [{ outlierPct: null }, 'outlierPct'], [{ foo: 1 }, 'foo'], [{}, 'settings'], ['x', 'settings'], [{ excludeGroupIds: 'rice' }, 'excludeGroupIds'],
      [{ excludeGroupIds: ['bad id'] }, 'excludeGroupIds'], [{ excludeGroupIds: ['__x__'] }, 'excludeGroupIds'],
      [{ outlierPct: 45, enabled: 1 }, 'enabled'],
    ];
    for (const [settings, field] of bad) {
      const e = await expectCode(call('adminSetSmPriceIndexSettings', { settings }, ADMIN), 'INVALID_SETTINGS');
      assert.strictEqual(e.code, 'invalid-argument');
      assert.strictEqual(e.details.field, field, JSON.stringify(settings));
    }
    const e = await expectCode(call('adminSetSmPriceIndexSettings', { settings: { excludeGroupIds: ['rice', 'nogroup', 'zzz'] } }, ADMIN), 'INVALID_SETTINGS');
    assert.deepStrictEqual([e.details.field, e.details.unknown], ['excludeGroupIds', ['nogroup', 'zzz']]);
    const after = await get('settings/sm_price_index');
    assert.deepStrictEqual(after, before);
    assert.strictEqual((await audits('sm_price_index_settings')).length, 2);
  });

  await check('A14 созлама: бир хил қиймат (тартиби бошқа гуруҳлар ҳам) — changed:false, аудит йўқ; бўш рўйхат — таксономия шарт эмас', async () => {
    const r = await call('adminSetSmPriceIndexSettings', { settings: { outlierPct: 40, excludeGroupIds: ['rice', 'egg'] } }, ADMIN);
    assert.deepStrictEqual([r.changed, r.settings.outlierPct, r.settings.excludeGroupIds], [false, 40, ['egg', 'rice']]);
    assert.strictEqual((await audits('sm_price_index_settings')).length, 2);
    const clr = await call('adminSetSmPriceIndexSettings', { settings: { excludeGroupIds: [] } }, ADMIN);
    assert.deepStrictEqual([clr.changed, clr.settings.excludeGroupIds], [true, []]);
    assert.deepStrictEqual((await get('settings/sm_price_index')).excludeGroupIds, []);
  });

  await check('A15 созлама: сақланган бузуқ қиймат — get problems да кўрсатади (сукут билан), set уни тузатади', async () => {
    await db.doc('settings/sm_price_index').update({ historyDays: 'thirty' });
    const g = await call('adminGetSmPriceIndexSettings', {}, ADMIN);
    assert.deepStrictEqual([g.settings.historyDays, g.problems], [30, ['historyDays']]);
    const r = await call('adminSetSmPriceIndexSettings', { settings: { historyDays: 30 } }, ADMIN);
    assert.strictEqual(r.changed, true);
    assert.deepStrictEqual((await call('adminGetSmPriceIndexSettings', {}, ADMIN)).problems, []);
  });

  await check('A16 index.js экспорти: 4 callable (maxInstances йўқ — function_caps қоидаси)', async () => {
    for (const name of ['adminListSmPriceFlags', 'adminReviewSmPriceFlag', 'adminGetSmPriceIndexSettings', 'adminSetSmPriceIndexSettings']) {
      const ep = fns[name].__endpoint;
      assert.ok(ep && ep.callableTrigger, name);
      assert.ok(ep.maxInstances == null || typeof ep.maxInstances !== 'number', name);
    }
  });

  const ok = results.filter(Boolean).length;
  console.log(`\n${ok} passed, ${results.length - ok} failed`);
  process.exit(ok === results.length ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
