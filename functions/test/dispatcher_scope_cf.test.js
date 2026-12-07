/**
 * Диспетчер доираси «A» — callable'лар (ҲАҚИҚИЙ index.js export'лари), Firestore Emulator (эга 2026-12-07).
 *
 *   firebase emulators:exec --only firestore --project demo-dispatcher-scope "node test/dispatcher_scope_cf.test.js"
 *
 * Қулфланади:
 *   O  dispatcher — буюртма ва курьер амаллари ишлайди (adminSetOrderStatus, adminSetCarpetWashStatus,
 *      adminListCourierScopeRequests)
 *   X  dispatcher — бошқа админ амаллари рад (пул, модерация, модул, такси, қурилма, суғурта, каталог, чат)
 *   L  `assertAdmin`: канон ҳужжатда `user` + эски 9 хонали ҳужжатда `admin` — рад; фақат эски ҳужжат — ишлайди
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-dispatcher-scope';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index.js');
const admin = require('firebase-admin');

const db = admin.firestore();
const ADMIN = '998904000001';
const DISP = '998904000002';
const CUSTOMER = '998904000003';
const BYPASS = '998904000004'; // канон: user, эски 9 хонали: admin
const AUDITOR = '998904000006';
const LEGACY_ONLY = '998904000005'; // фақат эски 9 хонали ҳужжат (admin)
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) { results.push(false); console.log(`FAIL - ${name} :: ${e.stack || e.message}`); }
};
async function denied(promise, label) {
  try { await promise; } catch (e) {
    if (String(e.code || '').includes('permission-denied') || /PERMISSION_DENIED|Рухсат йўқ|permission/i.test(`${e.message} ${(e.details || {}).code || ''}`)) return;
    throw new Error(`${label}: permission-denied kutilgan, keldi ${e.code} (${e.message})`);
  }
  throw new Error(`${label}: rad etilishi kerak edi`);
}
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}

async function main() {
  await clearEmulator();
  await db.doc(`users/${ADMIN}`).set({ role: 'admin' });
  await db.doc(`users/${DISP}`).set({ role: 'dispatcher' });
  await db.doc(`users/${CUSTOMER}`).set({ role: 'user', bonusBalance: 0 });
  await db.doc(`users/${BYPASS}`).set({ role: 'user' });
  await db.doc(`users/${BYPASS.slice(3)}`).set({ role: 'admin' });
  await db.doc(`users/${LEGACY_ONLY.slice(3)}`).set({ role: 'admin' });
  await db.doc('orders/o1').set({
    userPhone: CUSTOMER, type: 'bread', status: 'new', fulfillmentStatus: 'pending',
    totalPrice: 10000, balanceApplied: 0, inventoryDecrements: [],
  });
  await db.doc('carpet_wash_orders/w1').set({ customerPhone: CUSTOMER, carpetCount: 1, status: 'new', pickupCourierId: '', returnCourierId: '' });

  // ── O. Буюртма ва курьер — ҳа ─────────────────────────────────────────
  await check('O1 dispatcher: adminSetOrderStatus (new → accepted) ishlaydi', async () => {
    const r = await fns.adminSetOrderStatus.run({ orderId: 'o1', status: 'accepted' }, ctxOf(DISP));
    assert.strictEqual(r.ok, true);
    assert.strictEqual((await db.doc('orders/o1').get()).data().status, 'accepted');
  });
  await check('O2 dispatcher: adminSetCarpetWashStatus (new → accepted, narx bilan) ishlaydi', async () => {
    await fns.adminSetCarpetWashStatus.run({ orderId: 'w1', status: 'accepted', finalPrice: 30000 }, ctxOf(DISP));
    assert.strictEqual((await db.doc('carpet_wash_orders/w1').get()).data().status, 'accepted');
  });
  await check('O3 dispatcher: adminListCourierScopeRequests (kuryer so\'rovlari ro\'yxati) ishlaydi', async () => {
    const r = await fns.adminListCourierScopeRequests.run({}, ctxOf(DISP));
    assert.ok(r);
  });

  // ── X. Бошқа админ амаллари — рад ────────────────────────────────────
  await check('X1 dispatcher: pul (creditChange) — rad', async () => {
    await denied(fns.creditChange.run({ userPhone: CUSTOMER, orderTotal: 1000, cashPaid: 5000, refType: 'x', refId: 'y', module: 'bread', idempotencyKey: 'k1' }, ctxOf(DISP)), 'creditChange');
    assert.strictEqual((await db.doc(`users/${CUSTOMER}`).get()).data().bonusBalance, 0);
  });
  await check('X2 dispatcher: moderatsiya (tanishuv profili, AVTO rejim, adminSetModerationMode) — rad', async () => {
    await denied(fns.adminModerateDatingProfile.run({ userId: CUSTOMER, action: 'approve' }, ctxOf(DISP)), 'adminModerateDatingProfile');
    await denied(fns.adminSetDatingAutoApprove.run({ enabled: true }, ctxOf(DISP)), 'adminSetDatingAutoApprove');
    await denied(fns.adminSetModerationMode.run({ mode: 'dating', enabled: true }, ctxOf(DISP)), 'adminSetModerationMode');
  });
  await check('X3 dispatcher: modul sozlamasi (adminSaveModuleConfig) — rad', async () => {
    await denied(fns.adminSaveModuleConfig.run({ changes: [] }, ctxOf(DISP)), 'adminSaveModuleConfig');
  });
  await check('X4 dispatcher: support chat javobi, rag\'bat profili, qurilma avto-tasdig\'i — rad', async () => {
    await denied(fns.sendSupportChatReply.run({ chatId: CUSTOMER, text: 'Salom' }, ctxOf(DISP)), 'sendSupportChatReply');
    await denied(fns.adminResyncIncentiveProfile.run({ uid: CUSTOMER }, ctxOf(DISP)), 'adminResyncIncentiveProfile');
    await denied(fns.adminSetDeviceBindingAutoApprove.run({ enabled: true }, ctxOf(DISP)), 'adminSetDeviceBindingAutoApprove');
  });
  await check('X5 dispatcher: moy katalogi (narx) — rad', async () => {
    await denied(fns.adminUpsertOilCatalogItem.run({ item: { name: 'X', price: 1000 } }, ctxOf(DISP)), 'adminUpsertOilCatalogItem');
  });
  await check('X5b auditor: moy katalogiga yoza olmaydi (faqat ko\'radi, ega 2026-12-07) — rad', async () => {
    await db.doc(`users/${AUDITOR}`).set({ role: 'auditor' });
    await denied(fns.adminUpsertOilCatalogItem.run({ name: 'X', price: 1000 }, ctxOf(AUDITOR)), 'adminUpsertOilCatalogItem');
    await denied(fns.adminDeleteOilCatalogItem.run({ id: 'x' }, ctxOf(AUDITOR)), 'adminDeleteOilCatalogItem');
  });
  await check('X6 admin — o\'zgarmadi: adminSetDatingAutoApprove ishlaydi', async () => {
    await fns.adminSetDatingAutoApprove.run({ enabled: false }, ctxOf(ADMIN));
  });

  // ── L. Эски ҳужжат роли ───────────────────────────────────────────────
  await check('L1 kanon hujjatda user + eski 9 xonali hujjatda admin — assertAdmin rad', async () => {
    await denied(fns.adminSetDatingAutoApprove.run({ enabled: true }, ctxOf(BYPASS)), 'bypass');
    await denied(fns.adminSetOrderStatus.run({ orderId: 'o1', status: 'ready' }, ctxOf(BYPASS)), 'bypass-order');
  });
  await check('L2 faqat eski 9 xonali hujjat (kanon yo\'q) — eski rol ishlaydi (orqaga moslik)', async () => {
    await fns.adminSetDatingAutoApprove.run({ enabled: false }, ctxOf(LEGACY_ONLY));
  });

  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
