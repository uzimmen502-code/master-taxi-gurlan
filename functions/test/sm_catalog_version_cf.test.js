/**
 * СМ каталоги «ўзгариш белгиси» (эга 2026-12-07, вариант A) — ҲАҚИҚИЙ `functions/index.js`, Firestore Emulator.
 * Ҳар ёзиш йўли (ҳақиқий callable) чақирилади, ўзгарган platform_products ҳужжатлари учун trigger қўлда ишга
 * туширилади (эмуляторда функциялар йўқ) ва settings/sm_catalog_version ошгани текширилади.
 *
 *   firebase emulators:exec --only firestore --project demo-sm-catalog-version "node test/sm_catalog_version_cf.test.js"
 */
'use strict';
const TEST_IMG = 'https://firebasestorage.googleapis.com/v0/b/demo.appspot.com/o/wholesale_products%2Foffer.jpg?alt=media&token=t';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18461';
require('../../functions_demand/test/helpers/emulator_hooks').installEmulatorClosedTxRetry();
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-sm-catalog-version';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index');
const admin = require('firebase-admin');
const functions = require('firebase-functions');
const ExcelJS = require('exceljs');
const TAX = require('../tools/data/supermarket_taxonomy_v1.json');
const moduleGate = require('../module_gate');
const { PARTNER_OFFER_VERSION } = require('../sm_partners');
const { attachSupermarket } = require('../supermarket');
const SI = require('../supermarket_import');
const V = require('../sm_catalog_version');

const db = admin.firestore();
const ADMIN = '998915000001';
const BUYER = '998912000001';
const P2 = '998913000002';
const DAY = 86400000;
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });
const call = (name, data, who) => fns[name].run(data, who ? ctxOf(who) : {});

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.stack || e.message}`);
  }
};
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
const get = async (path) => (await db.doc(path).get()).data();
const variety = (id, c) => ({ id, names: { uz_Cyrl: c, uz_Latn: c, ru: c } });
const ADDR = { districtId: 'gurlan', mahalla: 'Navoiy', street: 'Mustaqillik', house: '12', phone: '901234567', lat: 41.84, lng: 60.39 };
const OFFER = (groupId, price = 6000, x = {}) => ({ imageUrl: TEST_IMG, smGroupId: groupId, smVariety: variety('v1', 'Нав'), stock: 50, smStatus: 'active', price, ...x });
const REG = { legalStatus: 'farm', stir: '305123456', companyName: 'Олтин Шоли ф/х', ownerName: 'Алиев Вали', regionId: 'xorazm', districtId: 'gurlan', address: 'Навбаҳор МФЙ, 5-уй', lat: 41.84, lng: 60.39, directions: ['food'] };

// ── Excel импорт: маҳаллий attach (сохта Storage/расм) — supermarket_stage2_cf.test.js билан бир хил қолип ──
const files = new Map();
const fakeStore = {
  async saveFile(p, buf) { files.set(p, Buffer.from(buf)); },
  async readFile(p) { if (!files.has(p)) throw new Error('nf'); return files.get(p); },
  async saveImage(p) { files.set(p, Buffer.from('jpg')); return `https://firebasestorage.googleapis.com/v0/b/demo/o/${encodeURIComponent(p)}?alt=media&token=t`; },
  async deleteByUrl() { return true; },
};
const requireCallerRoles = async (context, roles) => {
  if (!context || !context.auth) throw new functions.https.HttpsError('unauthenticated', 'x');
  const p = String(context.auth.token.phone_number || '').replace(/\D/g, '');
  const s = await db.doc(`users/${p}`).get();
  if (!roles.includes((s.data() || {}).role)) throw new functions.https.HttpsError('permission-denied', 'x');
  return p;
};
const localSm = {};
const smApi = attachSupermarket(localSm, {
  functions, db, admin, requireCallerRoles, settlementLedger: {}, notifyUserInApp: async () => {},
  callerPhone: (c) => String(c.auth.token.phone_number || '').replace(/\D/g, ''),
  canonicalUid: (v) => { const d = String(v).replace(/\D/g, ''); return d.length === 9 ? `998${d}` : d; },
});
const imp = {};
SI.attachSupermarketImport(imp, { functions, db, admin, smApi, fileStore: fakeStore, processImage: async () => Buffer.from('jpeg') });
const icall = (name, data, who) => imp[name].run(data, ctxOf(who));
async function xlsxB64(rows) {
  const wb = new ExcelJS.Workbook();
  const ws = wb.addWorksheet('Products');
  ws.addRow(SI.COLUMNS.map(SI.headerText));
  for (const r of rows) ws.addRow(SI.COLUMNS.map((c) => (r[c.key] === undefined ? null : r[c.key])));
  return Buffer.from(await wb.xlsx.writeBuffer()).toString('base64');
}

// ── trigger'ни ҳақиқий ҳужжат суратлари билан ишга тушириш ──
const NONE = { exists: false, data: () => undefined, updateTime: undefined };
const markRef = db.doc('settings/sm_catalog_version');
const mark = async () => { const s = await markRef.get(); return s.exists ? s.data() : null; };
const version = async () => { const m = await mark(); return m ? m.version : 0; };
async function snapAll() {
  const s = await db.collection('platform_products').get();
  return new Map(s.docs.map((d) => [d.id, d]));
}
/** Ўзгарган (updateTime фарқ қилган / пайдо бўлган / йўқолган) ҳар ҳужжат учун trigger. → ишга туширилганлар сони. */
async function fireOffers(before) {
  const after = await snapAll();
  let fired = 0;
  for (const id of new Set([...before.keys(), ...after.keys()])) {
    const b = before.get(id);
    const a = after.get(id);
    if (b && a && b.updateTime.isEqual(a.updateTime)) continue;
    await fns.onSmCatalogOfferWrite.run({ before: b || NONE, after: a || NONE }, { params: { productId: id } });
    fired += 1;
  }
  return fired;
}
/** Ёзиш йўли → { out, fired, delta } (белги неча марта ошди). */
async function viaPath(fn) {
  const v0 = await version();
  const before = await snapAll();
  const out = await fn();
  const fired = await fireOffers(before);
  return { out, fired, delta: (await version()) - v0 };
}
async function viaTaxonomy(fn) {
  const ref = db.doc('taxonomy/supermarket');
  const v0 = await version();
  const b = await ref.get();
  const out = await fn();
  const a = await ref.get();
  await fns.onSmCatalogTaxonomyWrite.run({ before: b.exists ? b : NONE, after: a.exists ? a : NONE }, { params: {} });
  return { out, delta: (await version()) - v0 };
}

async function main() {
  await clearEmulator();
  await db.doc(`users/${ADMIN}`).set({ role: 'admin', districtId: 'gurlan' });
  await db.doc(`users/${BUYER}`).set({ role: 'user', bonusBalance: 1000000, districtId: 'gurlan' });
  await db.doc(`users/${P2}`).set({ role: 'user', districtId: 'gurlan' });
  await db.doc('geo_districts/gurlan').set({ regionId: 'xorazm', nameUz: 'Гурлан тумани' });
  await db.doc('geo_regions/xorazm').set({ nameUz: 'Хоразм вилояти' });
  await db.doc('settings/app').set({ platformDeliveryFeePercent: 2, platformDeliveryFeeVersion: 3 });
  await db.doc('config/module_defaults').set({ enforce: true, modules: { supermarket: 'enabled' } });
  moduleGate.resetCache();

  await check('M1 белги йўқ → биринчи ўзгариш (таксономия) ҳужжатни яратади: version = мс (қайта яратилса тўқнашмайди), updatedAt, reason', async () => {
    assert.strictEqual(await mark(), null);
    const r = await viaTaxonomy(() => call('adminSetSupermarketTaxonomy', { taxonomy: TAX, expectedVersion: 0 }, ADMIN));
    const m = await mark();
    assert.ok(Number.isSafeInteger(m.version) && m.version > 1.6e12, `version ${m.version}`);
    assert.ok(m.updatedAt && typeof m.updatedAt.toMillis === 'function');
    assert.strictEqual(m.reason, 'taxonomy');
    assert.ok(r.delta > 0);
    // Йўналишлар (sm_partners_cf.test.js каби — тўғридан-тўғри): ҳам таксономия ёзуви.
    const cats = TAX.categories.map((c) => c.id);
    const r2 = await viaTaxonomy(() => db.doc('taxonomy/supermarket').update({
      departments: [{ id: 'food', order: 1, names: { uz_Cyrl: 'Озиқ-овқат', uz_Latn: 'Oziq-ovqat', ru: 'Продукты' }, categoryIds: cats }],
    }));
    assert.strictEqual(r2.delta, 1, 'таксономия ўзгарди — +1');
  });

  let pidA;
  let ordA;
  await check('W1 админ таклифи яратилди → +1; W2 нарх → +1; W3 фақат қолдиқ → +0 (эга 2026-12-07); W4 яширилди → +1', async () => {
    const c = await viaPath(() => call('adminUpsertSupermarketOffer', { productId: 'sm_potato_1', offer: OFFER('potato', 5000) }, ADMIN));
    pidA = 'sm_potato_1';
    assert.deepStrictEqual([c.fired >= 1, c.delta], [true, 1], 'яратиш');
    assert.strictEqual((await mark()).reason, 'offer');
    const p = await viaPath(() => call('adminUpsertSupermarketOffer', { productId: pidA, offer: OFFER('potato', 5200) }, ADMIN));
    assert.strictEqual(p.delta, 1, 'нарх');
    const s = await viaPath(() => call('adminUpsertSupermarketOffer', { productId: pidA, offer: OFFER('potato', 5200, { stock: 40 }) }, ADMIN));
    assert.strictEqual(s.delta, 0, 'фақат қолдиқ — ошмайди');
    const h = await viaPath(() => call('adminUpsertSupermarketOffer', { productId: pidA, offer: OFFER('potato', 5200, { stock: 40, smStatus: 'hidden' }) }, ADMIN));
    assert.strictEqual(h.delta, 1, 'ҳолат/кўриниш');
    await call('adminUpsertSupermarketOffer', { productId: pidA, offer: OFFER('potato', 5200, { stock: 40 }) }, ADMIN);
  });

  await check('W5 манфий: буюртма (placeSupermarketOrder) қолдиқни камайтирди, ҳолат ўзгармади → +0 (эга 2026-12-07)', async () => {
    const st0 = (await get(`platform_products/${pidA}`)).stock;
    const r = await viaPath(() => call('placeSupermarketOrder', { clientRequestId: 'req-smver-000001', items: [{ productId: pidA, qty: 2 }], address: ADDR }, BUYER));
    assert.ok((await get(`platform_products/${pidA}`)).stock < st0, 'қолдиқ камайди');
    assert.strictEqual((await get(`platform_products/${pidA}`)).smStatus, 'active');
    assert.deepStrictEqual([r.fired, r.delta], [1, 0]);
    ordA = r.out.orderId;
  });

  await check('W6 чегара: етишмовчилик (adminReportSupermarketShortage) → қолдиқ 0 + smStatus out_of_stock (мавжудлик) → +1', async () => {
    const r = await viaPath(() => call('adminReportSupermarketShortage', { orderId: ordA, productId: pidA, availableQty: 1 }, ADMIN));
    const d = await get(`platform_products/${pidA}`);
    assert.deepStrictEqual([d.stock, d.smStatus], [0, 'out_of_stock']);
    assert.deepStrictEqual([r.fired, r.delta], [1, 1]);
  });

  await check('S1 мавжудлик: out_of_stock → active (қолдиқ қайтди) → +1; кейин фақат қолдиқ (10 → 9, smStockBase) → +0', async () => {
    const ref = db.doc(`platform_products/${pidA}`);
    const up = await viaPath(() => ref.update({ stock: 10, smStatus: 'active', smAutoOutOfStock: false }));
    assert.strictEqual(up.delta, 1, 'тугади → сотувда');
    const only = await viaPath(() => ref.update({ stock: 9, smStockBase: 9 }));
    assert.deepStrictEqual([only.fired, only.delta], [1, 0], 'фақат қолдиқ');
    const down = await viaPath(() => ref.update({ stock: 0, smStatus: 'out_of_stock', smAutoOutOfStock: true }));
    assert.strictEqual(down.delta, 1, 'чегара: 0 — ҳолат ўзгарди');
  });

  await check('N1 манфий: «келганда хабар беринг» (фақат smWaitCount) — белги ОШМАЙДИ (trigger ҳатто белгини ўқимайди)', async () => {
    const r = await viaPath(() => call('smWaitlistSubscribe', { productId: pidA }, BUYER));
    assert.strictEqual((await get(`platform_products/${pidA}`)).smWaitCount, 1);
    assert.deepStrictEqual([r.fired, r.delta], [1, 0]);
  });

  await check('N2 манфий: ярим тун soldToday тозалаш / фақат updatedAt; супермаркетга алоқасиз platform_products — ОШМАЙДИ', async () => {
    const r = await viaPath(async () => {
      await db.doc(`platform_products/${pidA}`).update({ soldToday: 0, updatedAt: admin.firestore.FieldValue.serverTimestamp() });
      await db.doc('platform_products/bread_1').set({ name: 'Нон', price: 3000, soldToday: 4 });
      await db.doc('platform_products/bread_1').update({ price: 3500 });
    });
    assert.deepStrictEqual([r.fired, r.delta], [2, 0]);
  });

  let pidP;
  await check('W7 ҳамкор таклифи (модерация кутади) → +1; W8 модерация «тасдиқ» → +1; W9 махсус таклиф муддати (untilMs) → +1', async () => {
    await call('partnerRegisterSupermarket', { registration: REG, offerVersion: PARTNER_OFFER_VERSION, accept: true }, P2);
    const c = await viaPath(() => call('partnerUpsertSupermarketOffer', { sku: 'piyoz-1', offer: OFFER('onion', 4000) }, P2));
    pidP = c.out.productId;
    assert.strictEqual((await get(`platform_products/${pidP}`)).smModeration, 'pending');
    assert.strictEqual(c.delta, 1, 'ҳамкор яратди (яширин бўлса ҳам — ҳужжат каталог сўровида)');
    const m = await viaPath(() => call('adminModerateSupermarketOffer', { productId: pidP, decision: 'approve' }, ADMIN));
    assert.strictEqual((await get(`platform_products/${pidP}`)).smStatus, 'active');
    assert.strictEqual(m.delta, 1, 'модерация');
    const s = await viaPath(() => call('adminSetSmSpecialOffer', { productId: pidP, untilMs: Date.now() + DAY }, ADMIN));
    assert.ok((await get(`platform_products/${pidP}`)).smSpecial.untilMs > Date.now());
    assert.strictEqual(s.delta, 1, 'махсус таклиф');
  });

  await check('W10 «Намуна» белгиси (adminSetSupermarketSample) → +1; W11 ҳамкор тўхтатилди (таклифлари яширилди) → +1', async () => {
    const s = await viaPath(() => call('adminSetSupermarketSample', { productIds: [pidA], sample: true }, ADMIN));
    assert.strictEqual(s.delta, 1);
    const p = await viaPath(() => call('adminSetSmPartnerStatus', { partnerId: P2, status: 'suspended', reason: 'Текширув' }, ADMIN));
    assert.strictEqual((await get(`platform_products/${pidP}`)).smStatus, 'hidden');
    assert.strictEqual(p.delta, 1);
    await call('adminSetSmPartnerStatus', { partnerId: P2, status: 'active' }, ADMIN);
  });

  await check('W12 ҳамкор таклифини ўчирди (smDeleted) → +1', async () => {
    const r = await viaPath(() => call('partnerDeleteSupermarketOffer', { sku: 'piyoz-1' }, P2));
    assert.strictEqual((await get(`platform_products/${pidP}`)).smDeleted, true);
    assert.deepStrictEqual([r.fired, r.delta], [1, 1]);
  });

  await check('W13 Excel импорт тасдиғи (3 қатор, 3 ҳужжат) → бирлаштирилган: белги АНИҚ +1, қолган trigger\'лар ўтказади', async () => {
    const IMG = 'https://cdn.example.com/x.jpg';
    const rows = [
      { sku: 'imp_potato_1', groupId: 'potato', price: 5000, stock: 100, imageUrl: IMG },
      { sku: 'imp_onion_1', groupId: 'onion', price: 4000, stock: 50, imageUrl: IMG },
      { sku: 'imp_carrot_1', groupId: 'carrot', price: 3000, stock: 30, imageUrl: IMG },
    ];
    const p = await icall('adminSupermarketImportPreview', { fileName: 'a.xlsx', fileBase64: await xlsxB64(rows), clientRequestId: 'imp-smver-0001' }, ADMIN);
    assert.strictEqual(p.counts.ready, 3);
    const r = await viaPath(() => icall('adminSupermarketImportConfirm', { batchId: p.batchId }, ADMIN));
    assert.strictEqual(r.out.counts.created, 3);
    assert.deepStrictEqual([r.fired, r.delta], [3, 1]);
  });

  await check('W14 ҳужжат бутунлай ўчирилди (масалан, ҳисоб ўчириш) → +1 (ўчиришда «ўтказиш» йўқ)', async () => {
    const r = await viaPath(() => db.doc('platform_products/imp_carrot_1').delete());
    assert.deepStrictEqual([r.fired, r.delta], [1, 1]);
  });

  await check('D1 идемпотент: бир воқеа икки марта келса (retry) — иккинчиси ўтказилади (+0)', async () => {
    const ref = db.doc('platform_products/imp_onion_1');
    const b = await ref.get();
    await ref.update({ price: 4100 });
    const a = await ref.get();
    const v0 = await version();
    await fns.onSmCatalogOfferWrite.run({ before: b, after: a }, { params: { productId: 'imp_onion_1' } });
    await fns.onSmCatalogOfferWrite.run({ before: b, after: a }, { params: { productId: 'imp_onion_1' } });
    assert.strictEqual((await version()) - v0, 1);
  });

  await check('C1 бир вақтда 5 trigger (битта буюртмадаги 5 қатор) — фақат битта ёзади (+1)', async () => {
    const before = await snapAll();
    const batch = db.batch();
    for (const id of ['imp_onion_1', 'imp_potato_1', pidA]) batch.update(db.doc(`platform_products/${id}`), { price: admin.firestore.FieldValue.increment(1) });
    await batch.commit();
    const after = await snapAll();
    const v0 = await version();
    const ids = ['imp_onion_1', 'imp_potato_1', pidA, 'imp_onion_1', 'imp_potato_1'];
    await Promise.all(ids.map((id) => fns.onSmCatalogOfferWrite.run({ before: before.get(id), after: after.get(id) }, { params: { productId: id } })));
    assert.strictEqual((await version()) - v0, 1);
  });

  await check('R1 тезлик чегараси: оширишдан кейин < 2 с да янги ўзгариш — trigger кутади, кейин оширади (+1, белгига ≤ 1 ёзиш / 2 с)', async () => {
    const ref = db.doc('platform_products/imp_potato_1');
    const b1 = await ref.get();
    await ref.update({ price: 5100 });
    const a1 = await ref.get();
    await fns.onSmCatalogOfferWrite.run({ before: b1, after: a1 }, { params: { productId: 'imp_potato_1' } });
    const m1 = await mark();
    await ref.update({ price: 5200 });
    const a2 = await ref.get();
    const t0 = Date.now();
    await fns.onSmCatalogOfferWrite.run({ before: a1, after: a2 }, { params: { productId: 'imp_potato_1' } });
    const m2 = await mark();
    assert.strictEqual(m2.version - m1.version, 1, 'кейинги ўзгариш ҳам белгиланди (йўқолмади)');
    const gap = m2.updatedAt.toMillis() - m1.updatedAt.toMillis();
    assert.ok(gap >= V.MIN_GAP_MS - 50, `оширишлар оралиғи ${gap} мс`);
    assert.ok(Date.now() - t0 < V.MIN_GAP_MS + 1500, 'кутиш ≤ ~2 с');
  });

  await check('L1 цикл йўқ: trigger platform_products / taxonomy ҳужжатларига ёзмайди (updateTime ўзгармайди)', async () => {
    const before = await snapAll();
    const tx0 = (await db.doc('taxonomy/supermarket').get()).updateTime;
    const ref = db.doc('platform_products/imp_onion_1');
    const b = await ref.get();
    await ref.update({ price: 4300 });
    const a = await ref.get();
    await fns.onSmCatalogOfferWrite.run({ before: b, after: a }, { params: { productId: 'imp_onion_1' } });
    const after = await snapAll();
    for (const [id, s] of after) {
      if (id === 'imp_onion_1') { assert.ok(s.updateTime.isEqual(a.updateTime)); continue; }
      assert.ok(before.get(id).updateTime.isEqual(s.updateTime), id);
    }
    assert.ok((await db.doc('taxonomy/supermarket').get()).updateTime.isEqual(tx0));
  });

  const ok = results.filter(Boolean).length;
  console.log(`\n${ok} passed, ${results.length - ok} failed`);
  process.exit(ok === results.length ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
