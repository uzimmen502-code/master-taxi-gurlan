/**
 * «Менинг бизнесим» каталоги — Excel импорти (businessCatalogImport*) ва расмларни оммавий юклаш (businessBulkImages*),
 * эга 2026-11-29. Firestore — ҳақиқий эмулятор; Storage ва расм қувури — сохта (DI).
 *
 *   firebase emulators:exec --only firestore --project demo-biz-catalog-import "node test/business_catalog_import_cf.test.js"
 *
 *   P1  соф: қатор текшируви, SKU дубликати, ID детерминистик, contentChanged
 *   C1  шаблон: фақат эга; бегона/блокланган объект — рад
 *   C2  preview: ёзишсиз, хатолар қаторда; такрор preview — ўша натижа (квота иккинчи марта санамайди)
 *   C3  confirm: tv_shop_items (businessId, pending, rules шакли), онлайн дўкон ҳужжати; такрор — ўша натижа
 *   C4  қайта юклаш: ўзгармаган — unchanged; ўзгарган — updated (ҳолат ёзилмайди), бегона партия — рад
 *   B1  расмлар (business scope): SKU файл номи → photoUrls/photoUrl; бегона объект — рад
 */
'use strict';
const assert = require('assert');
const ExcelJS = require('exceljs');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-biz-catalog-import';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

require('../index'); // admin.initializeApp
const admin = require('firebase-admin');
const functions = require('firebase-functions');
const C = require('../business_catalog_import');
const { attachBulkImages } = require('../bulk_images');

const db = admin.firestore();
const OWNER = '998915000001';
const OTHER = '998915000002';
const BUCKET = 'demo-bucket';

const objects = new Map();
let gen = 1;
const url = (p) => `https://firebasestorage.googleapis.com/v0/b/${BUCKET}/o/${encodeURIComponent(p)}?alt=media&token=t${gen}`;
const fakeStore = {
  bucketName: () => BUCKET,
  async saveFile(p, buf) { objects.set(p, { buf, contentType: 'x', generation: gen++ }); },
  async readFile(p) { return objects.get(p).buf; },
  async saveImage(p, buf) { objects.set(p, { buf, contentType: 'image/jpeg', generation: gen++ }); return url(p); },
  async deleteByUrl() { return true; },
  async listStaged(prefix, max) {
    return [...objects.entries()].filter(([p]) => p.startsWith(prefix)).slice(0, max)
      .map(([path, o]) => ({ path, size: o.buf.length, contentType: o.contentType, generation: String(o.generation) }));
  },
  async readStaged(p) { return objects.get(p).buf; },
  async deletePrefix(prefix) { for (const p of [...objects.keys()]) if (p.startsWith(prefix)) objects.delete(p); },
  async listOlderThan() { return []; },
  async deletePath() {},
};
const callerPhone = (c) => String((c && c.auth && c.auth.token && c.auth.token.phone_number) || '').replace(/\D/g, '');
const canonicalUid = (v) => { const d = String(v || '').replace(/\D/g, ''); return d.length === 9 ? `998${d}` : d; };
const local = {};
C.attachBusinessCatalogImport(local, {
  functions, db, admin, callerPhone, canonicalUid, fileStore: fakeStore, processImage: async (src) => Buffer.from(`jpeg:${src}`),
});
attachBulkImages(local, { functions, db, admin, callerPhone, canonicalUid, smApi: {}, fileStore: fakeStore, reencode: async (b) => b });

const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });
const call = (name, data, who) => local[name].run(data, ctxOf(who));
const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.stack || e.message}`);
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
async function seed() {
  await clearEmulator();
  objects.clear();
  await db.doc('businesses/fab1').set({ ownerId: OWNER, name: 'Нон заводи', category: 'manufacturing', status: 'active', districtId: 'gurlan' });
  await db.doc('businesses/fab_block').set({ ownerId: OWNER, name: 'Блок', category: 'manufacturing', status: 'blocked' });
  await db.doc('businesses/other1').set({ ownerId: OTHER, name: 'Бегона', category: 'manufacturing', status: 'active' });
}
async function xlsx(rows) {
  const wb = new ExcelJS.Workbook();
  const ws = wb.addWorksheet('Products');
  ws.addRow(C.COLUMNS.map(C.headerText));
  for (const r of rows) ws.addRow(C.COLUMNS.map((c) => (r[c.key] === undefined ? null : r[c.key])));
  return (await wb.xlsx.writeBuffer()).toString('base64');
}
const item = async (id) => { const s = await db.doc(`tv_shop_items/${id}`).get(); return s.exists ? s.data() : null; };

async function main() {
  await check('P1 sof: qator tekshiruvi, dublikat, ID, contentChanged', async () => {
    const ok = C.validateRow({ sku: 'A-1', title: 'Нон', price: 5000, priceUnit: 'piece', kind: 'product' });
    assert.deepStrictEqual(ok.errors, []);
    assert.strictEqual(ok.fields.priceUnit, 'piece');
    const bad = C.validateRow({ sku: '', title: 'x', price: '1.5', priceUnit: 'litr', kind: 'tovar', image_1: 'ftp://a' });
    for (const c of ['SKU_REQUIRED', 'TITLE_INVALID', 'PRICE_NOT_INT', 'PRICE_UNIT_INVALID', 'KIND_INVALID', 'IMAGE_URL_INVALID']) {
      assert.ok(bad.errors.includes(c), c);
    }
    assert.ok(C.validateRow({ sku: 'a', title: 'Нон', price: -1 }).errors.includes('PRICE_INVALID'));
    assert.ok(C.validateRow({ sku: 'a', title: 'Нон', price: 1000000000 }).errors.includes('PRICE_INVALID'));
    assert.deepStrictEqual(C.validateRow({ sku: 'a', title: 'Нн', price: 0 }).errors, []); // chegaralar
    assert.strictEqual(C.businessItemIdFor(OWNER, 'fab1', ' a-1 '), C.businessItemIdFor(OWNER, 'fab1', 'A-1'));
    assert.notStrictEqual(C.businessItemIdFor(OWNER, 'fab1', 'A-1'), C.businessItemIdFor(OWNER, 'fab2', 'A-1'));
    const f = { title: 'Нон', price: 5, priceUnit: '', kind: 'product', description: '' };
    assert.strictEqual(C.contentChanged({ ...f }, f, []), false);
    assert.strictEqual(C.contentChanged({ ...f }, f, ['https://x/a.jpg']), true);
    assert.strictEqual(C.contentChanged({ ...f, importImages: [{ src: 's', url: 'u' }] }, f, ['s']), false);
    assert.strictEqual(C.contentChanged({ ...f, price: 6 }, f, []), true);
  });

  await seed();
  await check('C1 shablon: faqat ega; begona/bloklangan obyekt — rad', async () => {
    const t = await call('businessCatalogImportTemplate', { businessId: 'fab1' }, OWNER);
    assert.ok(t.base64.length > 1000);
    await expectCode(call('businessCatalogImportTemplate', { businessId: 'other1' }, OWNER), 'BUSINESS_NOT_FOUND');
    await expectCode(call('businessCatalogImportTemplate', { businessId: 'fab_block' }, OWNER), 'BUSINESS_BLOCKED');
    await expectCode(call('businessCatalogImportTemplate', { businessId: '../x' }, OWNER), 'BUSINESS_NOT_FOUND');
  });

  await seed();
  let batchId = '';
  const rows = [
    { sku: '#NAMUNA', title: 'Намуна', price: 1 },
    { sku: 'NON-1', title: 'Тандир нон', price: 5000, priceUnit: 'piece', image_1: 'https://cdn.example.com/non.jpg' },
    { sku: 'NON-2', title: 'Патир', price: 8000, description: 'Ширин' },
    { sku: 'non-2', title: 'Дубл', price: 1 },
    { sku: 'BAD', title: 'x', price: 'abc' },
  ];
  await check('C2 preview: yozishsiz; xatolar qatorda; takror preview — o\'sha natija', async () => {
    const b64 = await xlsx(rows);
    const p = await call('businessCatalogImportPreview', { businessId: 'fab1', fileName: 'a.xlsx', fileBase64: b64, clientRequestId: 'req-00000001' }, OWNER);
    batchId = p.batchId;
    assert.strictEqual(p.counts.total, 4); // namuna tushmaydi
    assert.strictEqual(p.counts.create, 1);
    assert.strictEqual(p.counts.errors, 3); // NON-2 + non-2 dublikat, BAD
    assert.strictEqual((await db.collection('tv_shop_items').get()).size, 0);
    const again = await call('businessCatalogImportPreview', { businessId: 'fab1', fileName: 'a.xlsx', fileBase64: b64, clientRequestId: 'req-00000001' }, OWNER);
    assert.strictEqual(again.duplicate, true);
    assert.strictEqual((await db.doc(`business_catalog_import_quota/${OWNER}`).get()).data().count, 1);
    await expectCode(call('businessCatalogImportPreview', { businessId: 'fab1', fileName: 'a.xlsx', fileBase64: b64, clientRequestId: 'x' }, OWNER), 'REQUEST_ID_INVALID');
  });

  await check('C3 confirm: tv_shop_items (businessId, pending, rules shakli) + online do\'kon; takror — o\'sha natija', async () => {
    const r = await call('businessCatalogImportConfirm', { businessId: 'fab1', batchId }, OWNER);
    assert.strictEqual(r.status, 'done');
    assert.strictEqual(r.counts.created, 1);
    const it = await item(C.businessItemIdFor(OWNER, 'fab1', 'NON-1'));
    assert.strictEqual(it.businessId, 'fab1');
    assert.strictEqual(it.ownerPhone, OWNER);
    assert.strictEqual(it.status, 'pending');
    assert.strictEqual(it.price, 5000);
    assert.strictEqual(it.priceUnit, 'piece');
    assert.strictEqual(it.kind, 'product');
    assert.strictEqual(it.photoUrls.length, 1);
    assert.strictEqual(it.photoUrl, it.photoUrls[0]);
    assert.ok(it.photoUrl.includes(encodeURIComponent(`tv_shop/${OWNER}/`)));
    assert.deepStrictEqual(it.clipIds, []);
    assert.strictEqual(it.viewCount, 0);
    assert.strictEqual(it.sku, 'NON-1');
    assert.strictEqual((await db.doc(`tv_shops/${OWNER}`).get()).data().name, 'Нон заводи');
    const again = await call('businessCatalogImportConfirm', { businessId: 'fab1', batchId }, OWNER);
    assert.strictEqual(again.duplicate, true);
    assert.strictEqual((await db.collection('tv_shop_items').get()).size, 1);
    await expectCode(call('businessCatalogImportConfirm', { businessId: 'other1', batchId }, OTHER), 'BATCH_NOT_FOUND');
  });

  await check('C4 qayta yuklash: o\'zgarmagan — unchanged; o\'zgargan — updated (holat yozilmaydi)', async () => {
    const id = C.businessItemIdFor(OWNER, 'fab1', 'NON-1');
    await db.doc(`tv_shop_items/${id}`).update({ status: 'active' }); // admin tasdiqladi
    const b64 = await xlsx([
      { sku: 'NON-1', title: 'Тандир нон', price: 5000, priceUnit: 'piece', image_1: 'https://cdn.example.com/non.jpg' },
      { sku: 'NON-3', title: 'Сомса', price: 4000, kind: 'product' },
    ]);
    const p = await call('businessCatalogImportPreview', { businessId: 'fab1', fileName: 'b.xlsx', fileBase64: b64, clientRequestId: 'req-00000002' }, OWNER);
    assert.strictEqual(p.counts.unchanged, 1);
    assert.strictEqual(p.counts.create, 1);
    await call('businessCatalogImportConfirm', { businessId: 'fab1', batchId: p.batchId }, OWNER);
    const b64b = await xlsx([{ sku: 'NON-1', title: 'Тандир нон', price: 6000, image_1: 'https://cdn.example.com/non.jpg' }]);
    const p2 = await call('businessCatalogImportPreview', { businessId: 'fab1', fileName: 'c.xlsx', fileBase64: b64b, clientRequestId: 'req-00000003' }, OWNER);
    assert.strictEqual(p2.counts.update, 1);
    const r2 = await call('businessCatalogImportConfirm', { businessId: 'fab1', batchId: p2.batchId }, OWNER);
    assert.strictEqual(r2.counts.updated, 1);
    const it = await item(id);
    assert.strictEqual(it.price, 6000);
    assert.strictEqual(it.priceUnit, undefined); // fayldagi bo'sh birlik — o'chirildi
    assert.strictEqual(it.status, 'active'); // holatni trigger o'zgartiradi, import emas
  });

  await check('B1 rasmlar (business): SKU fayl nomi → photoUrls; begona obyekt — rad', async () => {
    const rid = 'bulk-0000001';
    objects.set(`import_staging/${OWNER}/${rid}/NON-3.jpg`, { buf: Buffer.from('img3'), contentType: 'image/jpeg', generation: gen++ });
    objects.set(`import_staging/${OWNER}/${rid}/NON-3_2.png`, { buf: Buffer.from('img3b'), contentType: 'image/png', generation: gen++ });
    objects.set(`import_staging/${OWNER}/${rid}/YOQ-9.jpg`, { buf: Buffer.from('img9'), contentType: 'image/jpeg', generation: gen++ });
    const p = await call('businessBulkImagesPreview', { businessId: 'fab1', clientRequestId: rid }, OWNER);
    assert.strictEqual(p.counts.total, 3);
    assert.ok(p.rows.some((x) => x.file === 'YOQ-9.jpg' && x.errors.length > 0));
    await expectCode(call('businessBulkImagesConfirm', { businessId: 'other1', batchId: p.batchId }, OWNER), 'BUSINESS_NOT_FOUND');
    const r = await call('businessBulkImagesConfirm', { businessId: 'fab1', batchId: p.batchId }, OWNER);
    assert.strictEqual(r.status, 'done');
    const it = await item(C.businessItemIdFor(OWNER, 'fab1', 'NON-3'));
    assert.strictEqual(it.photoUrls.length, 2);
    assert.strictEqual(it.photoUrl, it.photoUrls[0]);
    assert.ok(it.photoUrls.every((u) => u.includes(encodeURIComponent(`tv_shop/${OWNER}/`))));
    await expectCode(call('businessBulkImagesPreview', { businessId: 'other1', clientRequestId: 'bulk-0000002' }, OWNER), 'BUSINESS_NOT_FOUND');
  });

  const passed = results.filter(Boolean).length;
  console.log(`\n${passed}/${results.length} passed`);
  process.exit(passed === results.length ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
