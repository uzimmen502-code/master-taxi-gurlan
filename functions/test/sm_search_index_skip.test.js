/**
 * СМ таклифи `search_index`га тушмайди (эга 2026-12-15 «розиман») — ҲАҚИҚИЙ `functions/index.js`
 * (`onSearchIndexPlatformProductWrite`) ва `tools/cleanup_sm_search_index.js`, Firestore Emulator.
 *
 *   firebase emulators:exec --only firestore --project demo-w3extras "node test/sm_search_index_skip.test.js"
 */
'use strict';
const assert = require('assert');
const path = require('path');
const { spawnSync } = require('child_process');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-w3extras';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index');
const admin = require('firebase-admin');
const tool = require('../tools/cleanup_sm_search_index');

const db = admin.firestore();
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
const idxRef = (id) => db.collection('search_index').doc(`platform_product_${id}`);
const idx = async (id) => (await idxRef(id).get());
async function fire(id) {
  const after = await db.collection('platform_products').doc(id).get();
  await fns.onSearchIndexPlatformProductWrite.run({ params: { id }, data: { after } });
}
const PLAIN = { name: 'Гуруч Лазер', price: 18000, imageUrls: ['https://x/a.jpg'], goodsKind: 'food' };
const SM = { name: 'Гуруч Аланга 1 кг', price: 21000, smGroupId: 'rice', smStatus: 'active', imageUrls: ['https://x/b.jpg'] };
/** Эски (2026-12-15 гача) триггер ёзган шаклдаги ёзув. */
const legacyEntry = (id, title) => ({
  type: 'platform_product', moduleId: 'platform', sourceCollection: 'platform_products', sourceId: id, title,
  subtitle: 'Улгуржи бозор · AVA', imageUrl: '', iconKey: 'shop', keywords: ['ава'], searchTokens: ['гуруч'],
  priorityBoost: 0, active: true, price: 21000, updatedAt: admin.firestore.Timestamp.fromMillis(Date.UTC(2026, 11, 1)),
});

async function main() {
  await clearEmulator();

  await check('S1 oddiy AVA tovari - avvalgidek indekslanadi (shakl o\'zgarmadi)', async () => {
    await db.doc('platform_products/p_plain').set(PLAIN);
    await fire('p_plain');
    const e = (await idx('p_plain')).data();
    assert.deepStrictEqual(
      [e.type, e.moduleId, e.sourceCollection, e.sourceId, e.title, e.subtitle, e.price, e.imageUrl, e.iconKey, e.active, e.priorityBoost],
      ['platform_product', 'platform', 'platform_products', 'p_plain', 'Гуруч Лазер', 'Улгуржи бозор · AVA', 18000, 'https://x/a.jpg', 'shop', true, 0],
    );
    assert.deepStrictEqual(e.keywords, ['ава', 'ava', 'улгуржи', 'ulgurji', 'оптом', 'optom', 'дўкон', 'дукон', 'озиқ', 'oziq', 'food']);
    assert.ok(e.searchTokens.includes('гуруч'), 'tokenlar');
  });

  await check('S2 SM taklifi - search_index ga YOZILMAYDI, mahsulot hujjatiga tegilmaydi', async () => {
    await db.doc('platform_products/p_sm').set(SM);
    const t0 = (await db.doc('platform_products/p_sm').get()).updateTime;
    await fire('p_sm');
    assert.strictEqual((await idx('p_sm')).exists, false);
    assert.ok((await db.doc('platform_products/p_sm').get()).updateTime.isEqual(t0), 'mahsulot yozilmadi');
  });

  await check('S3 SM taklifining ESKI yozuvi - keyingi yozuvda trigger o\'chiradi', async () => {
    await idxRef('p_sm').set(legacyEntry('p_sm', SM.name));
    await fire('p_sm');
    assert.strictEqual((await idx('p_sm')).exists, false);
  });

  await check('S4 smGroupId olib tashlansa (SM emas) - yana oddiy tovar sifatida indekslanadi; qaytsa - o\'chadi', async () => {
    await db.doc('platform_products/p_sm').update({ smGroupId: admin.firestore.FieldValue.delete() });
    await fire('p_sm');
    assert.strictEqual((await idx('p_sm')).data().title, SM.name);
    await db.doc('platform_products/p_sm').update({ smGroupId: 'rice' });
    await fire('p_sm');
    assert.strictEqual((await idx('p_sm')).exists, false);
  });

  await check('S5 bo\'sh smGroupId ("") - SM emas (ilova so\'rovi smGroupId > \'\' bilan bir xil), indekslanadi', async () => {
    await db.doc('platform_products/p_empty').set({ ...PLAIN, name: 'Ун', smGroupId: '' });
    await fire('p_empty');
    assert.strictEqual((await idx('p_empty')).data().title, 'Ун');
  });

  await check('S6 hujjat o\'chirilsa - yozuv o\'chadi (avvalgidek)', async () => {
    await db.doc('platform_products/p_empty').delete();
    await fns.onSearchIndexPlatformProductWrite.run({ params: { id: 'p_empty' }, data: { after: { exists: false } } });
    assert.strictEqual((await idx('p_empty')).exists, false);
  });

  // ── Тозалаш скрипти ──
  await clearEmulator();
  await db.doc('platform_products/a_plain').set(PLAIN);
  await db.doc('platform_products/a_sm1').set(SM);
  await db.doc('platform_products/a_sm2').set({ ...SM, name: 'Ёғ 1 л', smGroupId: 'oil', smStatus: 'hidden' });
  await idxRef('a_plain').set(legacyEntry('a_plain', PLAIN.name));
  await idxRef('a_sm1').set(legacyEntry('a_sm1', SM.name));
  await idxRef('a_sm2').set({ ...legacyEntry('a_sm2', 'Ёғ 1 л'), active: false, geo: { districtId: 'gurlan' } });
  await idxRef('orphan').set(legacyEntry('orphan', 'Етим'));
  await db.doc('search_index/service_platform').set({ type: 'service', sourceId: 'platform', title: 'Улгуржи бозор' });
  const times = async () => {
    const snap = await db.collection('search_index').get();
    return Object.fromEntries(snap.docs.map((d) => [d.id, d.updateTime.toMillis()]));
  };

  let planned;
  await check('C1 DRY RUN (plan + CLI) - faqat SM yozuvlari rejada, HECH NARSA yozilmaydi', async () => {
    const before = await times();
    planned = await tool.plan(db);
    assert.deepStrictEqual(planned.steps.map((s) => s.id).sort(), ['platform_product_a_sm1', 'platform_product_a_sm2']);
    assert.strictEqual(planned.scanned, 4);
    const cli = spawnSync(process.execPath, [path.join(__dirname, '..', 'tools', 'cleanup_sm_search_index.js')], { env: process.env, encoding: 'utf8' });
    assert.strictEqual(cli.status, 0, cli.stderr);
    assert.ok(/DRY RUN .*4 ta platform_product yozuvi, 2 tasi SM/.test(cli.stdout), cli.stdout);
    assert.deepStrictEqual(await times(), before, 'hech bir hujjat o\'zgarmadi');
  });

  await check('C2 APPLY - faqat SM yozuvlari o\'chadi; oddiy, yetim va xizmat kartasi qoladi; tekshiruv 0', async () => {
    assert.strictEqual(await tool.applyPlan(db, planned.steps), 2);
    assert.strictEqual(await tool.verify(db, planned.steps), 0);
    const left = (await db.collection('search_index').get()).docs.map((d) => d.id).sort();
    assert.deepStrictEqual(left, ['platform_product_a_plain', 'platform_product_orphan', 'service_platform']);
    assert.strictEqual((await tool.plan(db)).steps.length, 0, 'qayta ishga tushirish - bo\'sh (idempotent)');
  });

  await check('C3 ROLLBACK - zaxiradan tiklanadi (maydonlar bir xil, updatedAt yangi)', async () => {
    const backup = JSON.parse(JSON.stringify(planned.steps)); // fayl orqali o'tgandek
    assert.strictEqual(await tool.rollback(db, admin, backup), 2);
    const e2 = (await idx('a_sm2')).data();
    assert.deepStrictEqual([e2.title, e2.active, e2.geo, e2.price, e2.sourceId], ['Ёғ 1 л', false, { districtId: 'gurlan' }, 21000, 'a_sm2']);
    assert.ok(e2.updatedAt.toMillis() > Date.UTC(2026, 11, 1), 'updatedAt - server vaqti');
    assert.strictEqual((await tool.plan(db)).steps.length, 2);
  });

  await check('C4 zaxira formati: Timestamp <-> {__ts} qaytariladi', () => {
    const T = admin.firestore.Timestamp;
    const raw = { a: T.fromMillis(5), b: [T.fromMillis(7), 'x'], c: { d: 1 } };
    const back = tool.fromBackup(JSON.parse(JSON.stringify(tool.toBackup(raw))), T);
    assert.deepStrictEqual([back.a.toMillis(), back.b[0].toMillis(), back.b[1], back.c], [5, 7, 'x', { d: 1 }]);
  });

  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
