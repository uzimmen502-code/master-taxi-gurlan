/**
 * «Олиб келганда тўлаш» (эга 2026-12-08) — AVA Супермаркет / FOOD City: paymentMethod 'on_delivery'.
 * Эга 2026-12-22: усул ОЛИБ ТАШЛАНДИ — янги буюртма ON_DELIVERY_REMOVED; аввал жойланган буюртмалар ишлайверади.
 * Эски буюртма — [legacyPod] фикстураси: ҳамён буюртмаси жойланади, сўнг 12-08…12-22 кодида placeSupermarketOrder
 * ёзган шаклга келтирилади (payOnDelivery, unpaid, cashDue = маҳсулот + етказиш, ушлаб туриш 0, ҳамён ечилмаган).
 * Callable'лар ҲАҚИҚИЙ `functions/index.js`, Firestore Emulator.
 *
 *   firebase emulators:exec --only firestore --project demo-sm-on-delivery "node test/sm_on_delivery_cf.test.js"
 */
'use strict';
const TEST_IMG = 'https://firebasestorage.googleapis.com/v0/b/demo.appspot.com/o/wholesale_products%2Foffer.jpg?alt=media&token=t';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:15781';
require('../../functions_demand/test/helpers/emulator_hooks').installEmulatorClosedTxRetry();
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-sm-on-delivery';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index');
const admin = require('firebase-admin');
const TAX = require('../tools/data/supermarket_taxonomy_v1.json');
const moduleGate = require('../module_gate');
const { PARTNER_OFFER_VERSION } = require('../sm_partners');

const db = admin.firestore();
const ADMIN = '998915000001';
const BUYER = '998912000001';
const P2 = '998913000002';
const COURIER = '998914000001';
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
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
const get = async (path) => (await db.doc(path).get()).data();
const variety = (id, c) => ({ id, names: { uz_Cyrl: c, uz_Latn: c, ru: c } });
const ADDR = { districtId: 'gurlan', mahalla: 'Navoiy', street: 'Mustaqillik', house: '12', phone: '901234567', lat: 41.84, lng: 60.39 };
const order = (rid, items, extra = {}) => ({ clientRequestId: rid, items, address: ADDR, ...extra });
const REG = {
  legalStatus: 'farm', stir: '305123456', companyName: 'Олтин Шоли ф/х', ownerName: 'Алиев Вали', regionId: 'xorazm', districtId: 'gurlan',
  address: 'Навбаҳор МФЙ, 5-уй', lat: 41.84, lng: 60.39, directions: ['food'],
};
const OFFER = (groupId, price) => ({ imageUrl: TEST_IMG, smGroupId: groupId, smVariety: variety('v1', 'Нав'), stock: 50, smStatus: 'active', price });
const balance = async () => (await get(`users/${BUYER}`)).bonusBalance;
const ledgerCount = async () => (await db.collection(`users/${BUYER}/wallet_ledger`).get()).size;

async function main() {
  await clearEmulator();
  await db.doc(`users/${ADMIN}`).set({ role: 'admin', districtId: 'gurlan' });
  await db.doc(`users/${BUYER}`).set({ role: 'user', bonusBalance: 1000000, districtId: 'gurlan' });
  await db.doc(`users/${P2}`).set({ role: 'user', districtId: 'gurlan' });
  await db.doc(`users/${COURIER}`).set({ role: 'user', accountId: 'acc_c1', bonusBalance: 0 });
  await db.doc('provider_capabilities/acc_c1').set({ identity: { accountId: 'acc_c1', primaryUid: COURIER }, courier: { active: true }, status: { courier: 'approved' } });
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
  const toArrived = async (oid, fs = 'arrived') => {
    await db.doc(`orders/${oid}`).update({ status: 'in_delivery', fulfillmentStatus: fs, courierId: COURIER, deliveryRouteId: `r_${oid}` });
    await db.doc(`delivery_routes/r_${oid}`).set({ courierId: COURIER, status: 'active', orders: [oid], currentIndex: 0 });
  };
  const codeOf = async (oid) => (await call('smGetDeliveryCode', { orderId: oid }, BUYER)).code;
  const verify = (oid, deliveryCode) => call('courierVerifySmDeliveryCode', { orderId: oid, courierPhone: COURIER, deliveryCode }, COURIER);
  // on_delivery: коди алоҳида тасдиқланади (эга 2026-12-08); инлайн код юборилса ҳам — тасдиқсиз рад.
  const submit = async (oid, lines, inlineCode) => call('courierSubmitPayment', {
    orderId: oid, courierPhone: COURIER, lines, ...(inlineCode ? { deliveryCode: inlineCode } : {}),
  }, COURIER);
  // Эски (2026-12-22 гача жойланган) on_delivery буюртма — фикстура (юқоридаги изоҳ).
  const legacyPod = async (rid, items) => {
    const bal = await balance();
    const ledBefore = new Set((await db.collection(`users/${BUYER}/wallet_ledger`).get()).docs.map((d) => d.id));
    const r = await call('placeSupermarketOrder', order(rid, items), BUYER);
    const ref = db.doc(`orders/${r.orderId}`);
    const o = (await ref.get()).data();
    const cashDue = o.itemsTotal + o.deliveryFee;
    await ref.update({
      paymentMethod: 'on_delivery', payOnDelivery: true, paymentStatus: 'unpaid', balanceApplied: 0, paidAmount: 0,
      cashDue, total: cashDue, smHold: 0, weighHold: 0, paidAt: admin.firestore.FieldValue.delete(),
    });
    for (const d of (await db.collection(`users/${BUYER}/wallet_ledger`).get()).docs) if (!ledBefore.has(d.id)) await d.ref.delete();
    await db.doc(`users/${BUYER}`).update({ bonusBalance: bal });
    return { orderId: r.orderId, cashDue, itemsTotal: o.itemsTotal, deliveryFee: o.deliveryFee };
  };

  await check('D1 тўлов усули: номаълум — PAYMENT_METHOD_INVALID; сатр эмас — рад; буюртма/ечим йўқ', async () => {
    for (const [i, pm] of ['cash', 'card', 'WALLET', 1, true, ''].entries()) {
      await expectCode(call('placeSupermarketOrder', order(`req-pm-bad-${i}`, [{ productId: flo, qty: 1 }], { paymentMethod: pm }), BUYER), 'PAYMENT_METHOD_INVALID');
    }
    assert.strictEqual((await db.collection('orders').get()).size, 0);
    assert.strictEqual(await balance(), 1000000);
  });

  await check('D2 (эга 2026-12-22) янги on_delivery — ON_DELIVERY_REMOVED (failed-precondition); буюртма/ечим/stock ўзгармайди', async () => {
    const gift = { recipientPhone: '998912000099', recipientName: 'Али' };
    for (const [i, extra] of [{}, { useIncentive: true }, { gift }].entries()) {
      const p = call('placeSupermarketOrder', order(`req-pod-new-${i}`, [{ productId: pot, qty: 2 }], { paymentMethod: 'on_delivery', ...extra }), BUYER);
      await assert.rejects(p, (e) => e.code === 'failed-precondition' && e.details && e.details.code === 'ON_DELIVERY_REMOVED');
    }
    assert.strictEqual((await db.collection('orders').get()).size, 0);
    assert.deepStrictEqual([await balance(), await ledgerCount()], [1000000, 0]);
    assert.strictEqual((await get(`platform_products/${pot}`)).stock, 50);
  });

  let od1;
  await check('D2b эски on_delivery буюртма (фикстура): unpaid, cashDue = маҳсулот + етказиш, ҳамён ечилмаган; stock ечилган', async () => {
    const r = await legacyPod('req-pod-00001', [{ productId: pot, qty: 2 }, { productId: flo, qty: 1 }]);
    od1 = r.orderId;
    assert.strictEqual(r.itemsTotal, 29000);
    const o = await get(`orders/${od1}`);
    assert.deepStrictEqual([o.paymentMethod, o.payOnDelivery, o.paymentStatus, o.balanceApplied, o.paidAmount, o.cashDue, o.total, o.smHold, o.weighHold, 'paidAt' in o],
      ['on_delivery', true, 'unpaid', 0, 0, r.cashDue, r.cashDue, 0, 0, false]);
    assert.ok(Number.isInteger(o.cashDue));
    assert.deepStrictEqual([await balance(), await ledgerCount()], [1000000, 0]);
    assert.strictEqual((await get(`platform_products/${pot}`)).stock, 48);
    // Идемпотент: шу clientRequestId (эски APK қайта юборди) — ўша буюртма, рад эмас.
    const again = await call('placeSupermarketOrder', order('req-pod-00001', [{ productId: pot, qty: 2 }, { productId: flo, qty: 1 }], { paymentMethod: 'on_delivery' }), BUYER);
    assert.deepStrictEqual([again.duplicate, again.orderId], [true, od1]);
  });

  await check('D3 тортиш (кўп чиқди): cashDue ОШАДИ, ҳамён ҳаракати йўқ, аудитда cashDueBefore/After', async () => {
    const before = (await get(`orders/${od1}`)).cashDue;
    const s = await call('adminSettleSupermarketWeights', { orderId: od1, lines: [{ productId: pot, actualQty: 2.1 }] }, ADMIN);
    const o = await get(`orders/${od1}`);
    assert.ok(s.ok !== false);
    assert.deepStrictEqual([o.itemsTotal, o.cashDue, o.total, o.balanceApplied, o.paymentStatus, o.smExtraChargedTotal || 0], [30000, 30000 + o.deliveryFee, 30000 + o.deliveryFee, 0, 'unpaid', 0]);
    assert.ok(o.cashDue > before);
    assert.deepStrictEqual([await balance(), await ledgerCount()], [1000000, 0]);
    const au = (await db.collection('admin_audit').where('kind', '==', 'supermarket_weigh_settle').get()).docs.map((d) => d.data()).filter((x) => x.target === `orders/${od1}`);
    assert.deepStrictEqual([au.length, au[0].paymentMethod, au[0].cashDueBefore, au[0].cashDueAfter], [1, 'on_delivery', before, o.cashDue]);
  });

  await check('D4 тортиш (кам чиқди) — cashDue КАМАЯДИ, қайтим ҳамёнга ЙЎҚ', async () => {
    const r = await legacyPod('req-pod-00002', [{ productId: pot, qty: 2 }]);
    await call('adminSettleSupermarketWeights', { orderId: r.orderId, lines: [{ productId: pot, actualQty: 1.5 }] }, ADMIN);
    const o = await get(`orders/${r.orderId}`);
    assert.deepStrictEqual([o.itemsTotal, o.cashDue, o.balanceApplied, o.smRefundedTotal], [15000, 15000 + o.deliveryFee, 0, 0]);
    assert.ok(o.cashDue < r.cashDue);
    assert.deepStrictEqual([await balance(), await ledgerCount()], [1000000, 0]);
  });

  await check('D5a код (ихтиёрий): етиб келмасдан — ARRIVE_FIRST; нотўғри код — санайди; тўғри код ёлғиз буюртмани ЁПМАЙДИ', async () => {
    await toArrived(od1, 'courier_picked');
    await expectCode(verify(od1, await codeOf(od1)), 'ARRIVE_FIRST');
    await toArrived(od1);
    const due = (await get(`orders/${od1}`)).cashDue;
    const code = await codeOf(od1);
    await expectCode(verify(od1, String((Number(code) + 1) % 1000000).padStart(6, '0')), 'DELIVERY_CODE_INVALID');
    await expectCode(verify(od1, ''), 'DELIVERY_CODE_REQUIRED');
    assert.strictEqual((await get(`orders/${od1}/private/sm_delivery`)).fails, 1);
    const v = await verify(od1, code);
    assert.deepStrictEqual([v.ok, v.verified, v.already], [true, true, undefined]);
    const o = await get(`orders/${od1}`);
    assert.deepStrictEqual([o.status, o.fulfillmentStatus, o.paymentStatus, o.cashDue, !!o.smDeliveryCodeVerifiedAt, o.smDeliveryCodeVerifiedBy], ['in_delivery', 'arrived', 'unpaid', due, true, COURIER]);
    assert.strictEqual((await verify(od1, 'xxxxxx')).already, true, 'қайта тасдиқ — идемпотент, уриниш санамайди');
    assert.strictEqual((await get(`orders/${od1}/private/sm_delivery`)).fails, 0);
    const ev = (await db.collection(`orders/${od1}/payment_events`).get()).docs.map((d) => d.data().action);
    assert.deepStrictEqual(ev, ['sm_delivery_code_verified']);
    assert.strictEqual(await balance(), 1000000);
  });

  await check('D5 курьер: ҳамён/маҳсулот қатори — ON_DELIVERY_CASH_CARD_ONLY; кам — рад; нақд = cashDue → paid, delivered, cashDue 0; баланс ўзгармайди', async () => {
    const due = (await get(`orders/${od1}`)).cashDue;
    await expectCode(submit(od1, [{ kind: 'wallet', amount: due }]), 'ON_DELIVERY_CASH_CARD_ONLY');
    await expectCode(submit(od1, [{ kind: 'cash', amount: due - 500 }, { kind: 'wallet', amount: 500 }]), 'ON_DELIVERY_CASH_CARD_ONLY');
    await assert.rejects(submit(od1, [{ kind: 'cash', amount: due - 1000 }]), /Underpaid/);
    const r = await submit(od1, [{ kind: 'cash', amount: due - 10000 }, { kind: 'card', amount: 10000 }]);
    assert.strictEqual(r.ok, true);
    const o = await get(`orders/${od1}`);
    assert.deepStrictEqual([o.paymentStatus, o.status, o.fulfillmentStatus, o.cashDue, o.paidAmount, o.balanceApplied, o.payOnDelivery, o.deliveryCodeVerified],
      ['paid', 'delivered', 'completed', 0, due, 0, true, true]);
    const pe = (await db.collection(`orders/${od1}/payment_events`).where('action', '==', 'courier_submit_payment').get()).docs[0].data();
    assert.strictEqual(pe.payload.deliveryCodeVerified, true);
    assert.strictEqual(await balance(), 1000000);
    // Мавжуд оқим: нақд/карта — фақат маълумот ёзуви (order_payment_*, баланс ўзгармайди), ҳамён ечими/қайтими йўқ.
    const led = (await db.collection(`users/${BUYER}/wallet_ledger`).get()).docs.map((d) => d.data().type).sort();
    assert.deepStrictEqual(led, ['order_payment_card', 'order_payment_cash']);
  });

  await check('D5b кодсиз (харидор уйда йўқ): «Пулни олдим» — ёпилади, deliveryCodeVerified false; ҳамён ҳаракати йўқ', async () => {
    const r = await legacyPod('req-pod-nocode1', [{ productId: flo, qty: 1 }]);
    await toArrived(r.orderId);
    const done = await submit(r.orderId, [{ kind: 'cash', amount: r.cashDue }]);
    assert.strictEqual(done.ok, true);
    const o = await get(`orders/${r.orderId}`);
    assert.deepStrictEqual([o.paymentStatus, o.status, o.cashDue, o.deliveryCodeVerified, 'smDeliveryCodeVerifiedAt' in o], ['paid', 'delivered', 0, false, false]);
    const pe = (await db.collection(`orders/${r.orderId}/payment_events`).where('action', '==', 'courier_submit_payment').get()).docs[0].data();
    assert.strictEqual(pe.payload.deliveryCodeVerified, false);
    assert.strictEqual(await balance(), 1000000);
  });

  await check('D6 эшикда рад этди: «етказилмади» → мижоз тасдиқлайди → cancelled/delivery_failed, пул ҳаракати 0, stock қайтади', async () => {
    const r = await legacyPod('req-pod-00003', [{ productId: flo, qty: 3 }]);
    const stockAfterOrder = (await get(`platform_products/${flo}`)).stock;
    const ledBefore = await ledgerCount();
    await toArrived(r.orderId);
    const rep = await call('courierReportDeliveryFailed', { module: 'order', id: r.orderId, reason: 'customer_refused' }, COURIER);
    assert.strictEqual(rep.awaitingCustomer, true);
    const ref = db.doc(`orders/${r.orderId}`);
    const before = await ref.get();
    await call('customerConfirmHandover', { module: 'order', id: r.orderId, step: 'delivery_failed', decision: 'confirm' }, BUYER);
    await fns.onSupermarketOrderCancelStock.run({ before, after: await ref.get() }, { params: { orderId: r.orderId } });
    const o = await get(`orders/${r.orderId}`);
    assert.deepStrictEqual([o.status, o.fulfillmentStatus, o.paymentStatus, o.balanceApplied], ['cancelled', 'delivery_failed', 'unpaid', 0]);
    assert.strictEqual((await get(`wallet_idempotency/delivery_failed_order_${r.orderId}`)).result.refundAmount, 0);
    assert.strictEqual((await get(`platform_products/${flo}`)).stock, stockAfterOrder + 3);
    assert.deepStrictEqual([await balance(), await ledgerCount()], [1000000, ledBefore]);
    // Эга 2026-12-22: кейинги янги on_delivery буюртма — рад (эски буюртма ёпилиши бунга таъсир қилмайди).
    await expectCode(call('placeSupermarketOrder', order('req-pod-00004', [{ productId: flo, qty: 1 }], { paymentMethod: 'on_delivery' }), BUYER), 'ON_DELIVERY_REMOVED');
  });

  await check('D7 wallet (сукут, эски клиент) — аввалгидек: ечилди, paid, cashDue 0, paymentMethod wallet', async () => {
    const r = await call('placeSupermarketOrder', order('req-wal-00001', [{ productId: flo, qty: 1 }]), BUYER);
    const o = await get(`orders/${r.orderId}`);
    assert.deepStrictEqual([r.paymentMethod, r.paymentStatus, o.paymentMethod, o.paymentStatus, o.cashDue, o.balanceApplied, 'payOnDelivery' in o], ['wallet', 'paid', 'wallet', 'paid', 0, r.walletDebit, false]);
    assert.strictEqual(await balance(), 1000000 - r.walletDebit);
    const w2 = await call('placeSupermarketOrder', order('req-wal-00002', [{ productId: flo, qty: 1 }], { paymentMethod: 'wallet' }), BUYER);
    assert.strictEqual(w2.paymentStatus, 'paid');
    // Ҳамён буюртмаси: алоҳида тасдиқ йўқ (NOT_ON_DELIVERY_ORDER); код аввалгидек «Пулни олдим» чақирувида.
    await toArrived(r.orderId);
    await expectCode(verify(r.orderId, await codeOf(r.orderId)), 'NOT_ON_DELIVERY_ORDER');
    await expectCode(submit(r.orderId, []), 'DELIVERY_CODE_REQUIRED');
    const done = await submit(r.orderId, [], await codeOf(r.orderId));
    assert.deepStrictEqual([done.ok, done.prepaid, (await get(`orders/${r.orderId}`)).status], [true, true, 'delivered']);
    assert.strictEqual('smDeliveryCodeVerifiedAt' in (await get(`orders/${r.orderId}`)), false);
  });

  await check('T1 (эга 2026-12-22) таксономия ёзувчиси гуруҳ расмини сақлайди: imageV (қисқа) ва эски imageUrl; нотўғри imageV — рад', async () => {
    const cur = await get('taxonomy/supermarket');
    const cats = JSON.parse(JSON.stringify(cur.categories));
    cats[0].groups[0].imageV = 1766400000000;
    cats[0].groups[1].imageUrl = TEST_IMG;
    const r = await call('adminSetSupermarketTaxonomy', { taxonomy: { categories: cats }, expectedVersion: cur.version }, ADMIN);
    const after = await get('taxonomy/supermarket');
    assert.deepStrictEqual([after.version, after.categories[0].groups[0].imageV, after.categories[0].groups[1].imageUrl, Array.isArray(after.departments)],
      [r.version, 1766400000000, TEST_IMG, true]);
    cats[0].groups[0].imageV = 'x';
    await expectCode(call('adminSetSupermarketTaxonomy', { taxonomy: { categories: cats }, expectedVersion: r.version }, ADMIN), 'TAXONOMY_INVALID');
  });

  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
