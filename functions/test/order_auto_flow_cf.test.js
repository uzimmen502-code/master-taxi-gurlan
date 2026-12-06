/**
 * AVA-003 (аудит 2026-12-06, эга «тузат»): буюртма авто-қабул / авто-тайёр ЭСКИ snapshot'дан ёзмасин.
 * HAQIQIY `functions/index.js` триггерлари `.run()` орқали, Firestore Emulator; FCM — stub.
 *
 *   firebase emulators:exec --only firestore --project demo-order-auto \
 *     "node functions/test/order_auto_flow_cf.test.js"
 *
 * Аввал: `onOrderCreate` create snapshot'идаги `status == 'new'` га қараб `accepted` ёзарди, `onOrderUpdate`
 * эса `change.after` даги `accepted` га қараб `ready` ёзарди — жорий ҳолат қайта ўқилмасди. Мижоз триггердан
 * олдин бекор қилса (ёки триггер қайта етказилса) бекор қилинган буюртма `accepted` → `ready` бўлиб, курьерга
 * чиқиб кетарди. Энди ўтиш транзакцияда: ЖОРИЙ ҳолат ҳали кутилган манба бўлсагина ёзилади.
 *
 * Qulflanadi:
 *   A1 auto-accept: buyurtma trigger'dan oldin bekor qilindi → `cancelled` qoladi (+ structured skip log)
 *   A2 auto-accept: trigger qayta yetkazildi, buyurtma allaqachon `ready` → `ready` qoladi (eski kod `accepted`ga qaytarardi)
 *   A3 auto-accept: hali `new` → `accepted` (fulfillmentStatus confirmed, confirmedAt)
 *   A4 manual rejim / restoran buyurtmasi → o'zgarmaydi (avvalgidek)
 *   B1 auto-ready: `accepted` hodisasidan keyin bekor qilindi → `cancelled` qoladi
 *   B2 auto-ready: hali `accepted` → `ready`; mijozga «qabul qilindi» push'i yo'q (avvalgidek)
 *   B3 auto-ready: trigger qayta yetkazildi → qayta yozuv yo'q (updateTime o'zgarmaydi)
 *   B4 manual ready rejimi → `accepted` qoladi, mijozga «qabul qilindi» push'i (avvalgidek)
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-order-auto';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) {
  throw new Error(`demo-* loyiha kerak, berilgan: ${process.env.GCLOUD_PROJECT}`);
}

const fns = require('../index.js');
const admin = require('firebase-admin');
const db = admin.firestore();

const sent = [];
Object.defineProperty(admin, 'messaging', {
  configurable: true,
  value: () => ({
    send: async (m) => { sent.push(m); return 'stub-id'; },
    sendEach: async (ms) => { sent.push(...ms); return { successCount: ms.length }; },
  }),
});

const CUSTOMER = '998901000040';
const TOKEN = 'tok_customer_auto_1234567890';
const pushesTo = (token) => sent.filter((m) => m.token === token);

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.message}`);
  }
};
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${
    process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
async function reset(appSettings) {
  await clearEmulator();
  sent.length = 0;
  await db.collection('users').doc(CUSTOMER).set({ role: 'user', fcmToken: TOKEN });
  if (appSettings) await db.doc('settings/app').set(appSettings);
}

/** console.log'даги JSON қаторларини ушлайди (structured log текшируви учун). */
async function captureLogs(fn) {
  const lines = [];
  const orig = console.log;
  console.log = (...a) => { lines.push(a.map(String).join(' ')); };
  try { await fn(); } finally { console.log = orig; }
  return lines.map((l) => { try { return JSON.parse(l); } catch (_) { return null; } }).filter(Boolean);
}

const base = { userPhone: CUSTOMER, type: 'bread', status: 'new', total: 12000, items: [] };
const orderRef = (id) => db.collection('orders').doc(id);
const orderData = async (id) => (await orderRef(id).get()).data();
const createRun = (snap) => fns.onOrderCreate.run(snap, { eventId: `create-${snap.id}`, params: { orderId: snap.id } });
const changeOf = (id, before, afterSnap) => ({ before: { id, data: () => before }, after: afterSnap });
const updateRun = (id, before, afterSnap, eventId) =>
  fns.onOrderUpdate.run(changeOf(id, before, afterSnap), { eventId, params: { orderId: id } });

async function main() {
  // ── A1 ────────────────────────────────────────────────────────────────
  await reset({ orderAcceptMode: 'auto' });
  await check('A1 auto-accept: trigger\'dan oldin bekor qilingan buyurtma `cancelled` qoladi + skip log', async () => {
    await orderRef('a1').set(base);
    const createSnap = await orderRef('a1').get();
    // Мижоз триггер ишламасдан бекор қилди (customerCancelOrder ёзадиган майдонлар).
    await orderRef('a1').update({ status: 'cancelled', fulfillmentStatus: 'cancelled', cancelledBy: CUSTOMER });
    const logs = await captureLogs(() => createRun(createSnap));
    const od = await orderData('a1');
    assert.strictEqual(od.status, 'cancelled', `status: ${od.status}`);
    assert.strictEqual(od.fulfillmentStatus, 'cancelled', `fulfillmentStatus: ${od.fulfillmentStatus}`);
    assert.strictEqual(od.confirmedAt, undefined, 'confirmedAt yozilmasligi kerak');
    const skip = logs.find((l) => l.action === 'orderAutoAccept' && l.result === 'skipped');
    assert.ok(skip, `skip log yo'q: ${JSON.stringify(logs)}`);
    assert.strictEqual(skip.orderId, 'a1');
    assert.strictEqual(skip.reason, 'ORDER_STATUS_CHANGED');
    assert.strictEqual(skip.current, 'cancelled');
  });

  // ── A2 ────────────────────────────────────────────────────────────────
  await reset({ orderAcceptMode: 'auto', orderReadyMode: 'auto' });
  await check('A2 auto-accept: qayta yetkazilgan trigger `ready` buyurtmani `accepted`ga qaytarmaydi', async () => {
    await orderRef('a2').set(base);
    const createSnap = await orderRef('a2').get();
    await createRun(createSnap);
    assert.strictEqual((await orderData('a2')).status, 'accepted');
    await updateRun('a2', base, await orderRef('a2').get(), 'evt-a2');
    assert.strictEqual((await orderData('a2')).status, 'ready');
    await createRun(createSnap); // қайта етказиш (бир хил create snapshot)
    const od = await orderData('a2');
    assert.strictEqual(od.status, 'ready', `qayta yetkazishdan keyin: ${od.status}`);
  });

  // ── A3 ────────────────────────────────────────────────────────────────
  await reset({ orderAcceptMode: 'auto' });
  await check('A3 auto-accept: hali `new` → `accepted` (confirmed, confirmedAt)', async () => {
    await orderRef('a3').set(base);
    await createRun(await orderRef('a3').get());
    const od = await orderData('a3');
    assert.strictEqual(od.status, 'accepted');
    assert.strictEqual(od.fulfillmentStatus, 'confirmed');
    assert.ok(od.confirmedAt, 'confirmedAt');
    assert.ok(od.statusUpdatedAt, 'statusUpdatedAt');
  });

  // ── A4 ────────────────────────────────────────────────────────────────
  await reset(null);
  await check('A4 manual rejim (sozlama yo\'q / manual) va restoran buyurtmasi — `new` qoladi', async () => {
    await orderRef('a4').set(base);
    await createRun(await orderRef('a4').get());
    assert.strictEqual((await orderData('a4')).status, 'new', 'sozlama yo\'q');
    await db.doc('settings/app').set({ orderAcceptMode: 'manual' });
    await orderRef('a4m').set(base);
    await createRun(await orderRef('a4m').get());
    assert.strictEqual((await orderData('a4m')).status, 'new', 'manual');
    await db.doc('settings/app').set({ orderAcceptMode: 'auto' });
    await orderRef('a4r').set({ ...base, type: 'restaurant' });
    await createRun(await orderRef('a4r').get());
    assert.strictEqual((await orderData('a4r')).status, 'new', 'restoran');
  });

  // ── B1 ────────────────────────────────────────────────────────────────
  await reset({ orderReadyMode: 'auto' });
  await check('B1 auto-ready: `accepted` hodisasidan keyin bekor qilingan buyurtma `cancelled` qoladi', async () => {
    const before = { ...base, status: 'new' };
    await orderRef('b1').set({ ...base, status: 'accepted' });
    const afterSnap = await orderRef('b1').get();
    await orderRef('b1').update({ status: 'cancelled', fulfillmentStatus: 'cancelled', cancelledBy: CUSTOMER });
    const logs = await captureLogs(() => updateRun('b1', before, afterSnap, 'evt-b1'));
    const od = await orderData('b1');
    assert.strictEqual(od.status, 'cancelled', `status: ${od.status}`);
    assert.strictEqual(od.fulfillmentStatus, 'cancelled', `fulfillmentStatus: ${od.fulfillmentStatus}`);
    const skip = logs.find((l) => l.action === 'orderAutoReady' && l.result === 'skipped');
    assert.ok(skip, `skip log yo'q: ${JSON.stringify(logs)}`);
    assert.strictEqual(skip.orderId, 'b1');
    assert.strictEqual(skip.reason, 'ORDER_STATUS_CHANGED');
    assert.strictEqual(pushesTo(TOKEN).length, 0, 'eskirgan «qabul qilindi» push yo\'q');
  });

  // ── B2 / B3 ───────────────────────────────────────────────────────────
  await reset({ orderReadyMode: 'auto' });
  await check('B2 auto-ready: hali `accepted` → `ready`; mijozga «qabul qilindi» push yo\'q', async () => {
    await orderRef('b2').set({ ...base, status: 'accepted' });
    await updateRun('b2', { ...base, status: 'new' }, await orderRef('b2').get(), 'evt-b2');
    const od = await orderData('b2');
    assert.strictEqual(od.status, 'ready');
    assert.strictEqual(od.fulfillmentStatus, 'confirmed');
    assert.strictEqual(pushesTo(TOKEN).length, 0);
  });
  await check('B3 auto-ready: qayta yetkazilgan trigger qayta yozmaydi (updateTime o\'zgarmaydi)', async () => {
    const before = { ...base, status: 'new' };
    const acceptedSnap = { id: 'b2', ref: orderRef('b2'), data: () => ({ ...base, status: 'accepted' }) };
    const t0 = (await orderRef('b2').get()).updateTime;
    await updateRun('b2', before, acceptedSnap, 'evt-b2');
    const after = await orderRef('b2').get();
    assert.strictEqual(after.data().status, 'ready');
    assert.ok(after.updateTime.isEqual(t0), 'hujjat qayta yozildi');
  });

  // ── B4 ────────────────────────────────────────────────────────────────
  await reset({ orderReadyMode: 'manual' });
  await check('B4 manual ready — `accepted` qoladi, mijozga «qabul qilindi» push (avvalgidek)', async () => {
    await orderRef('b4').set({ ...base, status: 'accepted' });
    await updateRun('b4', { ...base, status: 'new' }, await orderRef('b4').get(), 'evt-b4');
    assert.strictEqual((await orderData('b4')).status, 'accepted');
    const p = pushesTo(TOKEN);
    assert.strictEqual(p.length, 1, `push: ${p.length}`);
    assert.strictEqual(p[0].data.status, 'accepted');
  });

  const failed = results.filter((r) => !r).length;
  console.log(`\n${results.length - failed}/${results.length} passed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
