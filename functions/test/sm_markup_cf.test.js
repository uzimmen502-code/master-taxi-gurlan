/**
 * «AVA устамаси» (эга 2026-12-07) — callable'лар ҲАҚИҚИЙ `functions/index.js`, Firestore Emulator.
 *
 *   firebase emulators:exec --only firestore --project demo-sm-markup "node test/sm_markup_cf.test.js"
 */
'use strict';
const TEST_IMG = 'https://firebasestorage.googleapis.com/v0/b/demo.appspot.com/o/wholesale_products%2Foffer.jpg?alt=media&token=t';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:15780';
require('../../functions_demand/test/helpers/emulator_hooks').installEmulatorClosedTxRetry();
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-sm-markup';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index');
const admin = require('firebase-admin');
const TAX = require('../tools/data/supermarket_taxonomy_v1.json');
const moduleGate = require('../module_gate');
const { PARTNER_OFFER_VERSION } = require('../sm_partners');

const db = admin.firestore();
const ADMIN = '998915000001';
const DISP = '998915000002';
const BUYER = '998912000001';
const P2 = '998913000002';
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });
const call = (name, data, who) => fns[name].run(data, who ? ctxOf(who) : {});

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.message}`);
  }
};
async function expectCode(promise, code) {
  await assert.rejects(promise, (e) => {
    const got = (e.details && e.details.code) || e.message;
    assert.strictEqual(got, code, `kod ${got}: ${e.message}`);
    return true;
  });
}
const denied = (p) => assert.rejects(p, (e) => e.code === 'permission-denied');
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
const get = async (path) => (await db.doc(path).get()).data();
const audits = async (kind) => (await db.collection('admin_audit').where('kind', '==', kind).get()).docs.map((d) => d.data());
const variety = (id, c) => ({ id, names: { uz_Cyrl: c, uz_Latn: c, ru: c } });
const ADDR = { districtId: 'gurlan', mahalla: 'Navoiy', street: 'Mustaqillik', house: '12', phone: '901234567', lat: 41.84, lng: 60.39 };
const order = (rid, items) => ({ clientRequestId: rid, items, address: ADDR });
const REG = {
  legalStatus: 'farm', stir: '305123456', companyName: 'Олтин Шоли ф/х', ownerName: 'Алиев Вали', regionId: 'xorazm', districtId: 'gurlan',
  address: 'Навбаҳор МФЙ, 5-уй', lat: 41.84, lng: 60.39, directions: ['food'],
};
const OFFER = (groupId, price) => ({ imageUrl: TEST_IMG, smGroupId: groupId, smVariety: variety('v1', 'Нав'), stock: 50, smStatus: 'active', price });
const catOf = (gid) => TAX.categories.find((c) => (c.groups || []).some((g) => g.id === gid)).id;

async function main() {
  await clearEmulator();
  await db.doc(`users/${ADMIN}`).set({ role: 'admin', districtId: 'gurlan' });
  await db.doc(`users/${DISP}`).set({ role: 'dispatcher', districtId: 'gurlan' });
  await db.doc(`users/${BUYER}`).set({ role: 'user', bonusBalance: 1000000, districtId: 'gurlan' });
  await db.doc(`users/${P2}`).set({ role: 'user', districtId: 'gurlan' });
  await db.doc('geo_districts/gurlan').set({ regionId: 'xorazm', nameUz: 'Гурлан тумани' });
  await db.doc('geo_regions/xorazm').set({ nameUz: 'Хоразм вилояти' });
  await db.doc('settings/app').set({ platformDeliveryFeePercent: 2, platformDeliveryFeeVersion: 3 });
  await db.doc('config/module_defaults').set({ enforce: true, modules: { supermarket: 'enabled' } });
  moduleGate.resetCache();
  await call('adminSetSupermarketTaxonomy', { taxonomy: TAX, expectedVersion: 0 }, ADMIN);
  const cats = TAX.categories.map((c) => c.id);
  await db.doc('taxonomy/supermarket').update({
    departments: [{ id: 'food', order: 1, names: { uz_Cyrl: 'Озиқ-овқат', uz_Latn: 'Oziq-ovqat', ru: 'Продукты' }, categoryIds: cats }],
  });
  await call('partnerRegisterSupermarket', { registration: REG, offerVersion: PARTNER_OFFER_VERSION, accept: true }, P2);
  await call('adminSetSupermarketPartnerAutoApprove', { enabled: true }, ADMIN);
  const a = await call('partnerUpsertSupermarketOffer', { sku: 'kart-1', offer: OFFER('potato', 10050) }, P2);
  const b = await call('partnerUpsertSupermarketOffer', { sku: 'sabzi-1', offer: OFFER('carrot', 10000) }, P2);
  const pa = a.productId;
  const pb = b.productId;
  const potatoCat = catOf('potato');

  await check('X1 устамасиз (созлама йўқ): smBuyerPrice = ҳамкор нархи; экран рўйхатида 0 %, якуний = ҳамкор нархи', async () => {
    assert.strictEqual((await get(`platform_products/${pa}`)).smBuyerPrice, 10050);
    const g = await call('adminGetSmMarkup', {}, ADMIN);
    const row = g.products.find((r) => r.productId === pa);
    assert.deepStrictEqual([g.markup.version, g.maxBps, row.partnerPrice, row.markupBps, row.markupLevel, row.finalPrice, row.stale], [0, 100000, 10050, 0, 'none', 10050, false]);
    // Ном майдонлари (эга 2026-12-07: ҳар қатор номли): ном — таклиф номи (id эмас), нав номлари ва қадоқ белгиси қайтади.
    assert.ok(row.name && row.name !== pa, 'row.name');
    assert.ok(row.varietyNames && typeof row.varietyNames === 'object' && typeof row.packLabel === 'string');
  });

  await check('X2 ҳуқуқ: харидор, ҳамкор, диспетчер — рад (get/set/recompute)', async () => {
    for (const who of [BUYER, P2, DISP]) {
      await denied(call('adminGetSmMarkup', {}, who));
      await denied(call('adminSetSmMarkup', { expectedVersion: 0, changes: [{ level: 'groups', id: 'potato', bps: 1500 }] }, who));
      await denied(call('adminRecomputeSmBuyerPrices', {}, who));
    }
    assert.strictEqual((await db.doc('settings/sm_markup').get()).exists, false);
  });

  await check('X3 текширув: номаълум гуруҳ/маҳсулот, 100 % дан ортиқ, каср, версия йўқ — рад', async () => {
    await expectCode(call('adminSetSmMarkup', { expectedVersion: 0, changes: [{ level: 'groups', id: 'nope_group', bps: 100 }] }, ADMIN), 'MARKUP_INVALID');
    await expectCode(call('adminSetSmMarkup', { expectedVersion: 0, changes: [{ level: 'products', id: 'ps_unknown_123', bps: 100 }] }, ADMIN), 'MARKUP_INVALID');
    await expectCode(call('adminSetSmMarkup', { expectedVersion: 0, changes: [{ level: 'groups', id: 'potato', bps: 100001 }] }, ADMIN), 'MARKUP_INVALID'); // > 1000 % (эга 2026-12-08)
    await expectCode(call('adminSetSmMarkup', { expectedVersion: 0, changes: [{ level: 'groups', id: 'potato', bps: 15.5 }] }, ADMIN), 'MARKUP_INVALID');
    await expectCode(call('adminSetSmMarkup', { changes: [{ level: 'groups', id: 'potato', bps: 100 }] }, ADMIN), 'EXPECTED_VERSION_INVALID');
  });

  await check('X4 гуруҳга 15 %: версия 1, таклиф smBuyerPrice 11 600 (10 050 → 11 557.5 ↑), сабзи ўзгармади; аудит 1 қатор/ўзгариш; тарих коллекцияси ЙЎҚ', async () => {
    const s = await call('adminSetSmMarkup', { expectedVersion: 0, changes: [{ level: 'groups', id: 'potato', bps: 1500 }] }, ADMIN);
    assert.deepStrictEqual([s.version, s.changed, s.recompute.updated, s.recomputeFailed], [1, 1, 1, false]);
    assert.strictEqual((await get(`platform_products/${pa}`)).smBuyerPrice, 11600);
    assert.strictEqual((await get(`platform_products/${pb}`)).smBuyerPrice, 10000);
    const au = await audits('sm_markup_set');
    assert.deepStrictEqual(au.map((x) => [x.actor, x.level, x.id, x.beforeBps, x.afterBps, x.version]), [[ADMIN, 'group', 'potato', null, 1500, 1]]);
    assert.strictEqual((await db.collection('sm_markup_history').get()).size, 0);
    assert.ok(!JSON.stringify(await get(`platform_products/${pa}`)).includes('1500'), 'таклифда устама фоизи йўқ');
  });

  await check('X5 версия қулфи + идемпотент: эски версия — CONFLICT; бир хил қайта юбориш — changed 0, версия/аудит ўзгармайди', async () => {
    await expectCode(call('adminSetSmMarkup', { expectedVersion: 0, changes: [{ level: 'groups', id: 'potato', bps: 1500 }] }, ADMIN), 'SETTINGS_VERSION_CONFLICT');
    const s = await call('adminSetSmMarkup', { expectedVersion: 1, changes: [{ level: 'groups', id: 'potato', bps: 1500 }] }, ADMIN);
    assert.deepStrictEqual([s.version, s.changed], [1, 0]);
    assert.strictEqual((await audits('sm_markup_set')).length, 1);
  });

  await check('X6 ҳамкор нархни ўзгартирса — smBuyerPrice шу транзакцияда қайта; ҳамкор callable жавобларида устама/харидор нархи ЙЎҚ', async () => {
    await call('partnerUpsertSupermarketOffer', { sku: 'kart-1', offer: OFFER('potato', 20000) }, P2);
    assert.strictEqual((await get(`platform_products/${pa}`)).smBuyerPrice, 23000);
    const list = await call('partnerListSupermarketOffers', {}, P2);
    const s = JSON.stringify(list);
    for (const bad of ['smBuyerPrice', 'markup', '23000']) assert.ok(!s.includes(bad), `partnerList: ${bad}`);
    await call('partnerUpsertSupermarketOffer', { sku: 'kart-1', offer: OFFER('potato', 10050) }, P2);
    assert.strictEqual((await get(`platform_products/${pa}`)).smBuyerPrice, 11600);
  });

  let orderId;
  let snapBefore;
  await check('X7 буюртма: сервер нархи 11 600 (клиент нархи эмас); эски кўрган нарх 10 050 — PRICE_CHANGED; ҳамкорга 10 050; нусха private/sm_markup', async () => {
    await expectCode(call('placeSupermarketOrder', order('req-mk-old001', [{ productId: pa, qty: 2, seenPrice: 10050 }]), BUYER), 'PRICE_CHANGED');
    const o = await call('placeSupermarketOrder', order('req-mk-ok0001', [{ productId: pa, qty: 2, seenPrice: 11600 }, { productId: pb, qty: 1 }]), BUYER);
    orderId = o.orderId;
    const od = await get(`orders/${orderId}`);
    const la = od.items.find((l) => l.productId === pa);
    assert.deepStrictEqual([la.price, la.total, o.itemsTotal], [11600, 23200, 23200 + 10000]);
    assert.ok(!JSON.stringify(od).includes('markup') && !JSON.stringify(od).includes('partnerPrice'), 'харидор буюртмасида устама/ҳамкор нархи йўқ');
    const pl = await get(`orders/${orderId}/private/partner_lines`);
    const pla = pl.lines.find((l) => l.productId === pa);
    assert.deepStrictEqual([pla.partnerPrice, pla.total], [10050, 20100]);
    snapBefore = await get(`orders/${orderId}/private/sm_markup`);
    assert.strictEqual(snapBefore.markupVersion, 1);
    assert.deepStrictEqual(snapBefore.lines.find((l) => l.productId === pa),
      { productId: pa, partnerPrice: 10050, markupBps: 1500, markupLevel: 'group', markupAmount: 1550, finalPrice: 11600 });
    assert.deepStrictEqual(snapBefore.lines.find((l) => l.productId === pb).markupBps, 0);
  });

  await check('X8 идемпотент: шу clientRequestId — duplicate, иккинчи буюртма/ечим йўқ', async () => {
    const bal = (await get(`users/${BUYER}`)).bonusBalance;
    const again = await call('placeSupermarketOrder', order('req-mk-ok0001', [{ productId: pa, qty: 2, seenPrice: 11600 }, { productId: pb, qty: 1 }]), BUYER);
    assert.deepStrictEqual([again.duplicate, again.orderId], [true, orderId]);
    assert.strictEqual((await get(`users/${BUYER}`)).bonusBalance, bal);
    assert.strictEqual((await db.collection('orders').get()).size, 1);
  });

  await check('X9 устама ўзгарса (маҳсулотга 5 %, категорияга 30 %) — эски буюртма нусхаси/қаторлари ЎЗГАРМАЙДИ; таклиф янгиланади', async () => {
    const s = await call('adminSetSmMarkup', { expectedVersion: 1, changes: [{ level: 'products', id: pa, bps: 500 }, { level: 'categories', id: catOf('carrot'), bps: 3000 }] }, ADMIN);
    assert.deepStrictEqual([s.version, s.changed], [2, 2]);
    assert.strictEqual((await get(`platform_products/${pa}`)).smBuyerPrice, 10600, 'маҳсулот 5 % > гуруҳ 15 %: 10 552.5 → 10 600');
    // Сабзи ва картошка бир категорияда (сабзавот): картошкага гуруҳ 15 % / маҳсулот 5 % устун, сабзига — категория 30 %.
    assert.strictEqual(catOf('carrot'), potatoCat);
    assert.strictEqual((await get(`platform_products/${pb}`)).smBuyerPrice, 13000);
    assert.deepStrictEqual(await get(`orders/${orderId}/private/sm_markup`), snapBefore);
    assert.strictEqual((await get(`orders/${orderId}`)).items.find((l) => l.productId === pa).price, 11600);
    assert.strictEqual((await audits('sm_markup_set')).length, 3);
  });

  await check('X10 қайта ҳисоблаш (барчаси): бузилган smBuyerPrice тузатилади, иккинчи марта — 0 ёзиш (идемпотент)', async () => {
    await db.doc(`platform_products/${pb}`).update({ smBuyerPrice: 1 });
    const g = await call('adminGetSmMarkup', {}, ADMIN);
    assert.strictEqual(g.products.find((r) => r.productId === pb).stale, true);
    const r1 = await call('adminRecomputeSmBuyerPrices', {}, ADMIN);
    assert.deepStrictEqual([r1.updated, r1.conflicts], [1, 0]);
    assert.strictEqual((await get(`platform_products/${pb}`)).smBuyerPrice, 13000);
    const r2 = await call('adminRecomputeSmBuyerPrices', {}, ADMIN);
    assert.strictEqual(r2.updated, 0);
  });

  await check('X11 олиб ташлаш (null): гуруҳ даражасига қайтади; ҳамма олинса — ҳамкор нархи', async () => {
    await call('adminSetSmMarkup', { expectedVersion: 2, changes: [{ level: 'products', id: pa, bps: null }] }, ADMIN);
    assert.strictEqual((await get(`platform_products/${pa}`)).smBuyerPrice, 11600);
    await call('adminSetSmMarkup', { expectedVersion: 3, changes: [{ level: 'groups', id: 'potato', bps: null }, { level: 'categories', id: catOf('carrot'), bps: null }] }, ADMIN);
    assert.deepStrictEqual([(await get(`platform_products/${pa}`)).smBuyerPrice, (await get(`platform_products/${pb}`)).smBuyerPrice], [10050, 10000]);
    const au = await audits('sm_markup_set');
    assert.strictEqual(au.length, 6);
    assert.ok(au.some((x) => x.id === pa && x.beforeBps === 500 && x.afterBps === null));
  });

  // ── Сотувчи устамаси (эга 2026-12-08): маҳсулот > сотувчи > гуруҳ > категория ──
  await check('X12 сотувчига 8 % (pct): версия 5, иккала таклиф қайта (10 050 → 10 900, 10 000 → 10 800); аудит 1 қатор + sellerUid; ҳамкор жавобида йўқ', async () => {
    const s = await call('adminSetSmMarkup', { level: 'seller', sellerUid: P2, pct: 8, expectedVersion: 4 }, ADMIN);
    assert.deepStrictEqual([s.version, s.changed, s.recompute.updated, s.recomputeFailed], [5, 1, 2, false]);
    assert.deepStrictEqual([(await get(`platform_products/${pa}`)).smBuyerPrice, (await get(`platform_products/${pb}`)).smBuyerPrice], [10900, 10800]);
    const au = (await audits('sm_markup_set')).filter((x) => x.version === 5);
    assert.deepStrictEqual(au.map((x) => [x.level, x.beforeBps, x.afterBps, x.sellerUid, x.id.length]), [['seller', null, 800, P2, 16]]);
    const s2 = JSON.stringify(await call('partnerListSupermarketOffers', {}, P2)) + JSON.stringify(await call('partnerGetSmRegistration', {}, P2));
    for (const bad of ['markup', 'smBuyerPrice', '10900', '"800"']) assert.ok(!s2.includes(bad), `partner: ${bad}`);
    // Идемпотент: бир хил қайта юбориш — changed 0, аудит қўшилмайди.
    const again = await call('adminSetSmMarkup', { level: 'seller', sellerUid: P2, pct: 8, expectedVersion: 5 }, ADMIN);
    assert.deepStrictEqual([again.version, again.changed], [5, 0]);
  });

  await check('X13 устуворлик матрицаси: гуруҳ 15 % < сотувчи 8 %; маҳсулот 3 % > сотувчи; буюртма нусхасида level seller/product', async () => {
    await call('adminSetSmMarkup', { expectedVersion: 5, changes: [{ level: 'groups', id: 'potato', bps: 1500 }, { level: 'categories', id: potatoCat, bps: 3000 }] }, ADMIN);
    assert.deepStrictEqual([(await get(`platform_products/${pa}`)).smBuyerPrice, (await get(`platform_products/${pb}`)).smBuyerPrice], [10900, 10800], 'сотувчи гуруҳ/категориядан устун');
    await call('adminSetSmMarkup', { expectedVersion: 6, changes: [{ level: 'products', id: pa, bps: 300 }] }, ADMIN);
    assert.strictEqual((await get(`platform_products/${pa}`)).smBuyerPrice, 10400, 'маҳсулот 3 %: 10 351.5 → 10 400');
    const o = await call('placeSupermarketOrder', order('req-mk-sel001', [{ productId: pa, qty: 1, seenPrice: 10400 }, { productId: pb, qty: 1, seenPrice: 10800 }]), BUYER);
    const snap = await get(`orders/${o.orderId}/private/sm_markup`);
    assert.deepStrictEqual(snap.lines.map((l) => [l.markupLevel, l.markupBps, l.partnerPrice, l.finalPrice]).sort(), [['product', 300, 10050, 10400], ['seller', 800, 10000, 10800]].sort());
    const pl = await get(`orders/${o.orderId}/private/partner_lines`);
    assert.deepStrictEqual(pl.lines.map((l) => l.partnerPrice).sort(), [10000, 10050], 'ҳамкорга ҳамкор нархи');
    // Экран қатори: sellerKey (ҳамкор калити) + markupLevel/markupBps.
    const rows = (await call('adminGetSmMarkup', {}, ADMIN)).products;
    const rb = rows.find((r) => r.productId === pb);
    assert.deepStrictEqual([rb.sellerKey, rb.markupLevel, rb.markupBps], [(await get(`platform_products/${pb}`)).smPartnerKey, 'seller', 800]);
    assert.strictEqual(rb.sellerKey.length, 16);
  });

  await check('X14 сотувчи устамасини олиб ташлаш (null) → гуруҳ/категорияга қайтади; текширув: номаълум сотувчи, нотўғри фоиз/uid — рад; ҳуқуқ', async () => {
    await expectCode(call('adminSetSmMarkup', { level: 'seller', sellerUid: '998999999999', pct: 5, expectedVersion: 7 }, ADMIN), 'PARTNER_NOT_FOUND');
    for (const bad of [{ pct: 1000.01 }, { pct: 1001 }, { pct: -1 }, { pct: '5' }, { pct: 0.001 }, {}]) {
      await expectCode(call('adminSetSmMarkup', { level: 'seller', sellerUid: P2, expectedVersion: 7, ...bad }, ADMIN), 'MARKUP_INVALID');
    }
    await expectCode(call('adminSetSmMarkup', { level: 'seller', sellerUid: 'abc', pct: 5, expectedVersion: 7 }, ADMIN), 'MARKUP_INVALID');
    await expectCode(call('adminSetSmMarkup', { level: 'seller', sellerUid: P2, pct: 5, expectedVersion: 6 }, ADMIN), 'SETTINGS_VERSION_CONFLICT');
    for (const who of [P2, DISP, BUYER]) await denied(call('adminSetSmMarkup', { level: 'seller', sellerUid: P2, pct: 50, expectedVersion: 7 }, who));
    const s = await call('adminSetSmMarkup', { level: 'seller', sellerUid: P2, pct: null, expectedVersion: 7 }, ADMIN);
    assert.deepStrictEqual([s.version, s.changed], [8, 1]);
    assert.deepStrictEqual([(await get(`platform_products/${pa}`)).smBuyerPrice, (await get(`platform_products/${pb}`)).smBuyerPrice], [10400, 13000], 'маҳсулот 3 % қолди; сабзи — категория 30 %');
    await call('adminSetSmMarkup', { level: 'seller', sellerUid: P2, pct: 12.5, expectedVersion: 8 }, ADMIN);
    // Чегара 1000 % (эга 2026-12-08): рухсат; сабзи 10 000 × 11 = 110 000.
    const big = await call('adminSetSmMarkup', { level: 'seller', sellerUid: P2, pct: 1000, expectedVersion: 9 }, ADMIN);
    assert.deepStrictEqual([big.version, (await get(`platform_products/${pb}`)).smBuyerPrice], [10, 110000]);
    await call('adminSetSmMarkup', { level: 'seller', sellerUid: P2, pct: 12.5, expectedVersion: 10 }, ADMIN);
  });

  await check('X15 «Сотувчилар»: рўйхат (телефон охирги 4, СТИР/тўлиқ телефон ЙЎҚ, сонлар, устама %), детал — тўлиқ + аудит; ҳуқуқ', async () => {
    const l = await call('adminListSmSellers', {}, ADMIN);
    assert.deepStrictEqual([l.sellers.length, l.nextCursor], [1, null]);
    const r = l.sellers[0];
    assert.deepStrictEqual([r.uid, r.name, r.legalForm, r.districtId, r.phoneLast4, r.productsCount, r.ordersCount, r.status, r.markupPct],
      [P2, 'Олтин Шоли ф/х', 'farm', 'gurlan', P2.slice(-4), 2, 2, 'active', 12.5]);
    assert.strictEqual(r.sellerKey, (await get(`platform_products/${pa}`)).smPartnerKey, 'sellerKey = маҳсулот қатори sellerKey');
    const s = JSON.stringify(l);
    assert.strictEqual(s.split(P2).length - 1, 1, 'тўлиқ телефон фақат uid сифатида');
    assert.ok(!s.includes('305123456'), 'СТИР рўйхатда йўқ');
    assert.strictEqual((await call('adminListSmSellers', { query: 'олтин' }, ADMIN)).sellers.length, 1);
    assert.strictEqual((await call('adminListSmSellers', { query: 'йўқ-ном' }, ADMIN)).sellers.length, 0);
    assert.strictEqual((await call('adminListSmSellers', { cursor: P2 }, ADMIN)).sellers.length, 0, 'курсордан кейин — бўш');
    // Ўчирилган маҳсулот сонга кирмайди.
    await db.doc(`platform_products/${pb}`).update({ smDeleted: true });
    const d = await call('adminGetSmSeller', { uid: P2 }, ADMIN);
    assert.deepStrictEqual([d.phone, d.stir, d.productsCount, d.markupPct, d.newerOfferAvailable], [P2, '305123456', 1, 12.5, false]);
    await db.doc(`platform_products/${pb}`).update({ smDeleted: false });
    assert.strictEqual((await audits('sm_seller_pii_viewed')).length, 1);
    await expectCode(call('adminGetSmSeller', { uid: '998999999999' }, ADMIN), 'PARTNER_NOT_FOUND');
    for (const who of [P2, DISP, BUYER]) {
      await denied(call('adminListSmSellers', {}, who));
      await denied(call('adminGetSmSeller', { uid: P2 }, who));
    }
  });

  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
