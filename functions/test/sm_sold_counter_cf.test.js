/**
 * Сотув ҳисоблагичи (эга 2026-12-22, «Кўп олинган» саралаши): СМ буюртмаси «етказилди» бўлганда
 * `platform_products.smSoldMilli` += миқдор (милли), БИР МАРТА (буюртмада `smSoldCounted`), бекор — саналмайди.
 * Trigger — мавжуд `onSupermarketOrderCancelStock` (ҲАҚИҚИЙ `functions/index.js`), Firestore Emulator.
 *
 *   firebase emulators:exec --only firestore --project demo-bazaar "node functions/test/sm_sold_counter_cf.test.js"
 */
'use strict';
const TEST_IMG = 'https://firebasestorage.googleapis.com/v0/b/demo.appspot.com/o/wholesale_products%2Foffer.jpg?alt=media&token=t';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
require('../../functions_demand/test/helpers/emulator_hooks').installEmulatorClosedTxRetry();
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-bazaar';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index');
const admin = require('firebase-admin');
const TAX = require('../tools/data/supermarket_taxonomy_v1.json');
const moduleGate = require('../module_gate');
const { PARTNER_OFFER_VERSION } = require('../sm_partners');
const { smSoldCountable, smSoldDeltasOf } = require('../supermarket');
const { NOISE_FIELDS, catalogChanged } = require('../sm_catalog_version');

const db = admin.firestore();
const ADMIN = '998915000001';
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
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
const get = async (path) => (await db.doc(path).get()).data();
const variety = (id, c) => ({ id, names: { uz_Cyrl: c, uz_Latn: c, ru: c } });
const ADDR = { districtId: 'gurlan', mahalla: 'Navoiy', street: 'Mustaqillik', house: '12', phone: '901234567', lat: 41.84, lng: 60.39 };
const order = (rid, items) => ({ clientRequestId: rid, items, address: ADDR });
const REG = {
  legalStatus: 'farm', stir: '305123456', companyName: 'Олтин Шоли ф/х', ownerName: 'Алиев Вали', regionId: 'xorazm', districtId: 'gurlan',
  address: 'Навбаҳор МФЙ, 5-уй', lat: 41.84, lng: 60.39, directions: ['food'],
};
const OFFER = (groupId, price) => ({ imageUrl: TEST_IMG, smGroupId: groupId, smVariety: variety('v1', 'Нав'), stock: 50, smStatus: 'active', price });
const sold = async (pid) => (await get(`platform_products/${pid}`)).smSoldMilli;

async function main() {
  await check('S0 тоза: етказилди/бекор, миқдор (actualQty, олинган қатор), шовқин майдони', async () => {
    assert.strictEqual(smSoldCountable({ subtype: 'supermarket', status: 'delivered' }), true);
    assert.strictEqual(smSoldCountable({ subtype: 'supermarket', status: 'in_delivery', fulfillmentStatus: 'completed' }), true);
    assert.strictEqual(smSoldCountable({ subtype: 'supermarket', status: 'ready' }), false, 'етказилмаган');
    assert.strictEqual(smSoldCountable({ subtype: 'supermarket', status: 'delivered', fulfillmentStatus: 'cancelled' }), false, 'бекор');
    assert.strictEqual(smSoldCountable({ subtype: 'food', status: 'delivered' }), false, 'бошқа модул');
    assert.deepStrictEqual(smSoldDeltasOf({ items: [
      { productId: 'a', qty: 1.5 }, { productId: 'a', qty: 2, actualQty: 1.25 }, { productId: 'b', qty: 3, removed: true }, { productId: '', qty: 1 },
    ] }), { a: 2750 });
    assert.ok(NOISE_FIELDS.includes('smSoldMilli'));
    const base = { smGroupId: 'potato', price: 1 };
    assert.strictEqual(catalogChanged({ ...base, smSoldMilli: 1000 }, { ...base, smSoldMilli: 3000 }), false, 'каталог белгиси ошмайди');
  });

  await clearEmulator();
  await db.doc(`users/${ADMIN}`).set({ role: 'admin', districtId: 'gurlan' });
  await db.doc(`users/${BUYER}`).set({ role: 'user', bonusBalance: 1000000, districtId: 'gurlan' });
  await db.doc(`users/${P2}`).set({ role: 'user', districtId: 'gurlan' });
  await db.doc('geo_districts/gurlan').set({ regionId: 'xorazm', nameUz: 'Гурлан тумани' });
  await db.doc('settings/app').set({ platformDeliveryFeePercent: 2, platformDeliveryFeeVersion: 3 });
  await db.doc('config/module_defaults').set({ enforce: true, modules: { supermarket: 'enabled' } });
  moduleGate.resetCache();
  await call('adminSetSupermarketTaxonomy', { taxonomy: TAX, expectedVersion: 0 }, ADMIN);
  await db.doc('taxonomy/supermarket').update({
    departments: [{ id: 'food', order: 1, names: { uz_Cyrl: 'Озиқ-овқат', uz_Latn: 'Oziq-ovqat', ru: 'Продукты' }, categoryIds: TAX.categories.map((c) => c.id) }],
  });
  await call('partnerRegisterSupermarket', { registration: REG, offerVersion: PARTNER_OFFER_VERSION, accept: true }, P2);
  await call('adminSetSupermarketPartnerAutoApprove', { enabled: true }, ADMIN);
  const pot = (await call('partnerUpsertSupermarketOffer', { sku: 'kart-1', offer: OFFER('potato', 10000) }, P2)).productId; // тортилади
  const flo = (await call('partnerUpsertSupermarketOffer', { sku: 'un-1', offer: OFFER('flour', 9000) }, P2)).productId; // донали
  // Ҳолат ўзгариши → ҳақиқий trigger (олдинги/кейинги снапшот).
  const fire = async (oid, patch) => {
    const ref = db.doc(`orders/${oid}`);
    const before = await ref.get();
    await ref.update(patch);
    await fns.onSupermarketOrderCancelStock.run({ before, after: await ref.get() }, { params: { orderId: oid } });
  };
  const retry = async (oid) => {
    const snap = await db.doc(`orders/${oid}`).get();
    await fns.onSupermarketOrderCancelStock.run({ before: snap, after: snap }, { params: { orderId: oid } });
  };

  await check('S1 мусбат: етказилди — таклиф бўйича миқдор (тортилган — actualQty) бир марта, белги қўйилади', async () => {
    const r = await call('placeSupermarketOrder', order('req-sold-00001', [{ productId: pot, qty: 2 }, { productId: flo, qty: 3 }]), BUYER);
    assert.strictEqual(await sold(pot), undefined, 'жойланганда саналмайди');
    const o = await get(`orders/${r.orderId}`);
    const items = o.items.map((l) => (l.productId === pot ? { ...l, actualQty: 1.75 } : l));
    await fire(r.orderId, { items, status: 'ready' });
    assert.strictEqual(await sold(pot), undefined, 'тайёр — ҳали эмас');
    await fire(r.orderId, { status: 'delivered' });
    assert.deepStrictEqual([await sold(pot), await sold(flo)], [1750, 3000]);
    assert.strictEqual((await get(`orders/${r.orderId}`)).smSoldCounted, true);
  });

  await check('S2 идемпотент: retry, иккинчи ҳолат ёзуви, параллел trigger — қайта саналмайди', async () => {
    const r = await call('placeSupermarketOrder', order('req-sold-00002', [{ productId: flo, qty: 1 }]), BUYER);
    const ref = db.doc(`orders/${r.orderId}`);
    const before = await ref.get();
    await ref.update({ status: 'delivered' });
    const after = await ref.get();
    // Бир хил ҳодиса икки марта параллел (функция retry) + кейин оддий retry ва бошқа майдон ёзуви.
    await Promise.all([1, 2].map(() => fns.onSupermarketOrderCancelStock.run({ before, after }, { params: { orderId: r.orderId } })));
    await retry(r.orderId);
    await fire(r.orderId, { fulfillmentStatus: 'completed' });
    assert.strictEqual(await sold(flo), 4000, '3 + 1 — фақат бир марта');
  });

  await check('S3 манфий: бекор/рад буюртма саналмайди; бекордан кейин «delivered» ёзилса ҳам — йўқ', async () => {
    const r = await call('placeSupermarketOrder', order('req-sold-00003', [{ productId: flo, qty: 5 }]), BUYER);
    await fire(r.orderId, { status: 'cancelled' });
    await fire(r.orderId, { status: 'delivered', fulfillmentStatus: 'cancelled' });
    assert.strictEqual(await sold(flo), 4000);
    assert.notStrictEqual((await get(`orders/${r.orderId}`)).smSoldCounted, true);
  });

  await check('S4 чегара: ўчирилган таклиф — stub ҳужжат ясалмайди, қолганлари саналади', async () => {
    const r = await call('placeSupermarketOrder', order('req-sold-00004', [{ productId: pot, qty: 1 }, { productId: flo, qty: 2 }]), BUYER);
    await db.doc(`platform_products/${pot}`).delete();
    await fire(r.orderId, { status: 'delivered' });
    assert.strictEqual((await db.doc(`platform_products/${pot}`).get()).exists, false);
    assert.strictEqual(await sold(flo), 6000);
  });

  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
