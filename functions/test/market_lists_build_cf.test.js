/**
 * «Бозорлар» сервер рўйхати — ҲАҚИҚИЙ `market_lists_build.js` (trigger + builder), Firestore Emulator (эга 2026-12-15 «қўш»).
 *
 *   firebase emulators:exec --only firestore --project demo-w3extras "node test/market_lists_build_cf.test.js"
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-w3extras';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const admin = require('firebase-admin');
const functions = require('firebase-functions');
const ml = require('../market_lists');
const build = require('../market_lists_build');

if (!admin.apps.length) admin.initializeApp({ projectId: process.env.GCLOUD_PROJECT });
const db = admin.firestore();
const T = admin.firestore.Timestamp;

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) { results.push(false); console.log(`FAIL - ${name} :: ${e.stack || e.message}`); }
};
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}

const local = {};
build.attachMarketLists(local, { functions, db, admin });
const logs = [];
const quiet = (e) => logs.push(e);
let clock = Date.UTC(2026, 11, 15, 6);
const run = (over = {}) => build.runMarketListsBuild({ db, admin, nowMs: clock, cap: 3, log: quiet, ...over });
const listDoc = (m) => db.collection('market_lists').doc(m).get();
/** Ҳақиқий v1 trigger (`onMarketListItemWrite`) — олдинги ва кейинги ҳолат билан. */
async function write(id, data) {
  const ref = db.collection('tv_shop_items').doc(id);
  const before = await ref.get();
  if (data === null) await ref.delete(); else await ref.set(data);
  const after = await ref.get();
  await local.onMarketListItemWrite.run({ before, after }, { params: { itemId: id } });
}
const PHONE = '998901112233';
let n = 0;
const item = (market, over = {}) => {
  n += 1;
  return {
    ownerPhone: PHONE, ownerName: 'Сотувчи Исм', description: `Тел: ${PHONE}`, title: `${market} эълон ${n}`, price: 1000 * n,
    photoUrls: [`https://img.example/${market}/${n}.jpg`], kind: 'product', market, category: 'all', districtId: 'gurlan', districtLabel: 'Гурлан',
    regionId: 'xorazm', status: 'active', createdAt: T.fromMillis(Date.UTC(2026, 11, 1) + n * 60000), viewCount: 0, ...over,
  };
};

async function main() {
  await clearEmulator();
  await db.doc('taxonomy/markets').set({ version: 1, markets: { livestock: {}, farm: {}, meat: {} } });
  // livestock — сийрак (2), farm — зич (4 > cap 3), meat — бўш; бозорсиз (Аралаш) эълон ва фаол эмас эълон.
  await db.doc('tv_shop_items/l1').set(item('livestock'));
  await db.doc('tv_shop_items/l2').set(item('livestock', { category: 'all', imported: true }));
  for (const id of ['f1', 'f2', 'f3', 'f4']) await db.doc(`tv_shop_items/${id}`).set(item('farm'));
  const aralash = item('');
  delete aralash.market;
  await db.doc('tv_shop_items/x1').set(aralash);
  await db.doc('tv_shop_items/l_pending').set(item('livestock', { status: 'pending' }));

  await check('B1 birinchi yurish (meta yo\'q) - full: siyrak to\'liq (createdAt desc), zich to\'liq emas, bo\'sh bozor ham', async () => {
    const r = await run();
    assert.deepStrictEqual([r.result, r.reason, r.markets], ['rebuilt_full', 'no_meta', ['farm', 'livestock', 'meat']]);
    const l = (await listDoc('livestock')).data();
    assert.deepStrictEqual([l.v, l.market, l.complete, l.count, l.cap, l.items.map((i) => i.id)], [1, 'livestock', true, 2, 3, ['l2', 'l1']]);
    assert.ok(l.builtAt && l.verifiedAt, 'vaqtlar');
    assert.strictEqual(l.items[0].createdAt.toMillis(), (await db.doc('tv_shop_items/l2').get()).data().createdAt.toMillis());
    const f = (await listDoc('farm')).data();
    assert.deepStrictEqual([f.complete, f.count, f.items], [false, 4, []]);
    const m = (await listDoc('meat')).data();
    assert.deepStrictEqual([m.complete, m.count, m.items], [true, 0, []]);
  });

  await check('B2 PII yo\'q: hujjatda telefon, ism, tavsif yo\'q; faqat oq ro\'yxat maydonlari', async () => {
    const l = (await listDoc('livestock')).data();
    const json = JSON.stringify(l);
    assert.ok(!json.includes(PHONE) && !json.includes('Сотувчи') && !json.includes('Тел:'), json);
    for (const it of l.items) assert.ok(Object.keys(it).every((k) => ml.LIST_ENTRY_FIELDS.includes(k)), Object.keys(it).join(','));
  });

  let t0;
  await check('B3 o\'zgarish yo\'q - skipped_unchanged (2 o\'qish), hujjatlar YOZILMAYDI', async () => {
    t0 = Object.fromEntries(await Promise.all(['livestock', 'farm', 'meat'].map(async (m) => [m, (await listDoc(m)).updateTime.toMillis()])));
    clock += 5 * 60000;
    const r = await run();
    assert.deepStrictEqual([r.result, r.readsEstimate], ['skipped_unchanged', 2]);
    for (const m of Object.keys(t0)) assert.strictEqual((await listDoc(m)).updateTime.toMillis(), t0[m], m);
  });

  await check('B4 trigger: ko\'rishlar soni - belgi YO\'Q; sarlavha - belgi; faqat o\'sha bozor qayta quriladi', async () => {
    await write('l1', { ...(await db.doc('tv_shop_items/l1').get()).data(), viewCount: 9 });
    assert.strictEqual((await db.doc('server_config/market_lists_dirty').get()).exists, false, 'belgi yozilmadi');
    await write('l1', { ...(await db.doc('tv_shop_items/l1').get()).data(), title: 'Сигир сотилади' });
    assert.strictEqual((await db.doc('server_config/market_lists_dirty').get()).data().seq.livestock, 1);
    clock += 5 * 60000;
    const r = await run();
    assert.deepStrictEqual([r.result, r.markets, r.listsWritten], ['rebuilt', ['livestock'], 1]);
    assert.strictEqual((await listDoc('livestock')).data().items.find((i) => i.id === 'l1').title, 'Сигир сотилади');
    assert.strictEqual((await listDoc('meat')).updateTime.toMillis(), t0.meat, 'boshqa bozor tegilmadi');
    assert.strictEqual((await run()).result, 'skipped_unchanged', 'keyingi yurish - jim');
  });

  await check('B5 faol emas bo\'ldi / yangi faol / bozor almashdi - ikkala bozor; zich bozor siyrakka aylansa - to\'liq', async () => {
    await write('l2', { ...(await db.doc('tv_shop_items/l2').get()).data(), status: 'expired' });
    await write('f4', { ...(await db.doc('tv_shop_items/f4').get()).data(), market: 'meat' });
    const seq = (await db.doc('server_config/market_lists_dirty').get()).data().seq;
    assert.deepStrictEqual([seq.livestock, seq.farm, seq.meat], [2, 1, 1]);
    clock += 5 * 60000;
    const r = await run();
    assert.deepStrictEqual(r.markets, ['farm', 'livestock', 'meat']);
    assert.deepStrictEqual((await listDoc('livestock')).data().items.map((i) => i.id), ['l1']);
    const f = (await listDoc('farm')).data();
    assert.deepStrictEqual([f.complete, f.count, f.items.length], [true, 3, 3]);
    assert.deepStrictEqual((await listDoc('meat')).data().items.map((i) => i.id), ['f4']);
  });

  await check('B6 30 daqiqadan keyin - faqat verifiedAt (mazmun va builtAt o\'zgarmaydi)', async () => {
    const before = (await listDoc('livestock')).data();
    clock += ml.STAMP_EVERY_MS;
    const r = await run();
    assert.deepStrictEqual([r.result, r.listsWritten, r.listsStamped], ['stamped', 0, 3]);
    const after = (await listDoc('livestock')).data();
    assert.strictEqual(after.builtAt.toMillis(), before.builtAt.toMillis());
    assert.ok(after.verifiedAt.toMillis() >= before.verifiedAt.toMillis());
    assert.deepStrictEqual(after.items.map((i) => i.id), before.items.map((i) => i.id));
  });

  await check('B7 6 soatlik full: mazmun bir xil - qayta yozilmaydi (faqat belgi); taksonomiyadan chiqqan bozor hujjati o\'chadi', async () => {
    await db.doc('taxonomy/markets').set({ version: 2, markets: { livestock: {}, farm: {} } });
    const builtBefore = (await listDoc('farm')).data().builtAt.toMillis();
    clock += ml.FULL_REBUILD_MS;
    const r = await run();
    assert.deepStrictEqual([r.result, r.reason, r.listsWritten, r.listsRemoved], ['rebuilt_full', 'safety_interval', 0, 1]);
    assert.strictEqual((await listDoc('farm')).data().builtAt.toMillis(), builtBefore);
    assert.strictEqual((await listDoc('meat')).exists, false);
    const meta = (await db.doc('server_config/market_lists_meta').get()).data();
    assert.deepStrictEqual(meta.markets, ['farm', 'livestock']);
  });

  await check('B8 o\'chirilgan e\'lon - belgi; qayta qurilganda ro\'yxatdan chiqadi', async () => {
    await write('l1', null);
    clock += 5 * 60000;
    await run();
    assert.deepStrictEqual((await listDoc('livestock')).data().items, []);
  });

  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
