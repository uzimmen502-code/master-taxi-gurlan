/**
 * «Расмларни оммавий юклаш» — callable'лар (Preview/Confirm × 3 scope + cleanup), Firestore Emulator.
 * Storage ва sharp — сохта (fileStore/reencode DI), Firestore — ҳақиқий эмулятор; супермаркет роллари —
 * ҳақиқий `attachSupermarket` (requireAdmin/requirePartner).
 *
 *   firebase emulators:exec --only firestore --project demo-bulk-images "node test/bulk_images_cf.test.js"
 */
'use strict';
const assert = require('assert');
const crypto = require('crypto');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-bulk-images';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index');
const admin = require('firebase-admin');
const functions = require('firebase-functions');
const R = require('../wholesale_import_rules');
const B = require('../bulk_images_rules');
const sm = require('../supermarket');
const { attachSupermarket } = require('../supermarket');
const { attachBulkImages } = require('../bulk_images');

const db = admin.firestore();
const BUCKET = 'demo-bucket';
const SELLER = '998901120001';
const SELLER2 = '998901120002';
const PENDING = '998901120003';
const ADMIN = '998901120009';
const USER = '998901120010';
const P1 = '998901120021'; // ҳамкор = тасдиқланган Улгуржи сотувчиси
const P2 = '998901120022';

// ── Сохта Storage ──
const objects = new Map(); // path → { buf, contentType, generation, timeCreated }
const deletedPaths = [];
let gen = 1;
let clock = Date.UTC(2026, 10, 29, 6, 0);
const url = (p, token = 't') => `https://firebasestorage.googleapis.com/v0/b/${BUCKET}/o/${encodeURIComponent(p)}?alt=media&token=${token}`;
const fakeStore = {
  bucketName: () => BUCKET,
  async listStaged(prefix, max) {
    return [...objects.entries()].filter(([p]) => p.startsWith(prefix)).slice(0, max)
      .map(([path, o]) => ({ path, size: o.buf.length, contentType: o.contentType, generation: String(o.generation) }));
  },
  async readStaged(p, generation) {
    const o = objects.get(p);
    if (!o || (generation && String(o.generation) !== String(generation))) { const e = new Error('nf'); e.code = 404; throw e; }
    return o.buf;
  },
  async saveImage(p, buf) { objects.set(p, { buf, contentType: 'image/jpeg', generation: gen++, timeCreated: clock }); return url(p, `tok${gen}`); },
  async deleteByUrl(u, prefix) {
    const p = decodeURIComponent(u.split('/o/')[1].split('?')[0]);
    if (p.startsWith(prefix)) { objects.delete(p); deletedPaths.push(p); }
  },
  async deletePrefix(prefix) { for (const p of [...objects.keys()]) if (p.startsWith(prefix)) objects.delete(p); },
  async listOlderThan(prefix, cutoff, max) {
    return [...objects.entries()].filter(([p, o]) => p.startsWith(prefix) && o.timeCreated < cutoff).slice(0, max).map(([p]) => p);
  },
  async deletePath(p) { objects.delete(p); },
};
const stage = (phone, rid, name, content = name, contentType = 'image/jpeg') => {
  objects.set(`import_staging/${phone}/${rid}/${name}`, { buf: Buffer.from(String(content)), contentType, generation: gen++, timeCreated: clock });
};
let reencodeCalls = 0;
const reencode = async (buf) => {
  reencodeCalls += 1;
  if (buf.toString().startsWith('BAD')) { const e = new Error('x'); e.code = 'IMAGE_NOT_IMAGE'; throw e; }
  return Buffer.from(`jpeg:${buf.toString()}`);
};

// ── Ҳақиқий роллар (supermarket.js) ──
const callerPhone = (c) => String((c && c.auth && c.auth.token && c.auth.token.phone_number) || '').replace(/\D/g, '');
const canonicalUid = (v) => { const d = String(v || '').replace(/\D/g, ''); return d.length === 9 ? `998${d}` : d; };
async function requireCallerRoles(context, roles, msg) {
  if (!context || !context.auth) throw new functions.https.HttpsError('unauthenticated', 'Authentication required');
  const uid = canonicalUid(callerPhone(context));
  const role = ((await db.collection('users').doc(uid).get()).data() || {}).role || 'user';
  if (!roles.includes(role)) throw new functions.https.HttpsError('permission-denied', msg || 'Insufficient role');
  return uid;
}
const smApi = attachSupermarket({}, { functions, db, admin, callerPhone, canonicalUid, requireCallerRoles, settlementLedger: {}, notifyUserInApp: async () => {} });
const local = {};
const api = attachBulkImages(local, { functions, db, admin, callerPhone, canonicalUid, smApi, fileStore: fakeStore, reencode, now: () => clock });

const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });
const call = (name, data, who) => local[name].run(data, who ? ctxOf(who) : {});
let reqN = 0;
const rid = () => `bi-${String(++reqN).padStart(8, '0')}`;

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
const wsId = (sku, seller = SELLER, market = 'wholesale') => R.productIdFor(seller, market, sku);
const get = async (path) => { const s = await db.doc(path).get(); return s.exists ? s.data() : null; };
const objPath = (prefix, pid, content) => `${prefix}${B.bulkObjectName(pid, crypto.createHash('sha256').update(Buffer.from(content)).digest('hex'))}`;

async function main() {
  await clearEmulator();
  await db.collection('wholesale_sellers').doc(SELLER).set({ approvalStatus: 'approved', districtId: 'gurlan', companyName: 'S1' });
  await db.collection('wholesale_sellers').doc(SELLER2).set({ approvalStatus: 'approved', districtId: 'gurlan', companyName: 'S2' });
  await db.collection('wholesale_sellers').doc(PENDING).set({ approvalStatus: 'pending', districtId: 'gurlan' });
  await db.collection('wholesale_sellers').doc(P1).set({ approvalStatus: 'approved', districtId: 'gurlan', companyName: 'P1' });
  await db.collection('wholesale_sellers').doc(P2).set({ approvalStatus: 'approved', districtId: 'gurlan', companyName: 'P2' });
  // Эга 2026-12-03: супермаркетда сотиш ҳуқуқи — «AVA ҳамкори» (sm_partners).
  const { seedSmPartner } = require('./helpers/sm_partner_seed');
  await seedSmPartner(db, P1, { companyName: 'P1', districtId: 'gurlan' });
  await seedSmPartner(db, P2, { companyName: 'P2', districtId: 'gurlan' });
  await db.collection('users').doc(ADMIN).set({ role: 'admin' });
  await db.collection('users').doc(USER).set({ role: 'user' });
  const oldA = url(`wholesale_products/${SELLER}/${wsId('A-1')}_old1.jpg`);
  const oldA2 = url('wholesale_products/x/manual.jpg'); // қўлда юкланган (бошқа префикс) — ўчирилмайди
  await db.collection('wholesale_products').doc(wsId('A-1')).set({ sellerId: SELLER, market: 'wholesale', sku: 'A-1', title: 'Un', status: 'active', imageUrls: [oldA, oldA2] });
  await db.collection('wholesale_products').doc(wsId('B-2')).set({ sellerId: SELLER, market: 'wholesale', sku: 'B-2', title: 'Shakar', status: 'inactive', imageUrls: [url('x/b.jpg')] });
  await db.collection('wholesale_products').doc(wsId('C-3', SELLER, 'china')).set({ sellerId: SELLER, market: 'china', sku: 'C-3', title: 'Choy', status: 'active', imageUrls: [url('x/c.jpg')] });
  await db.collection('wholesale_products').doc(wsId('Z-9', SELLER2)).set({ sellerId: SELLER2, market: 'wholesale', sku: 'Z-9', title: 'Z', status: 'active', imageUrls: [url('x/z.jpg')] });
  const P1KEY = sm.partnerKeyOf(P1);
  const P2KEY = sm.partnerKeyOf(P2);
  await db.collection('platform_products').doc('beef_lean_1').set({ smGroupId: 'beef', name: 'Mol go\'shti', imageUrl: url('platform_products/sm/beef_lean_1_old.jpg'), imageUrls: [url('platform_products/sm/beef_lean_1_old.jpg')], smModeration: null });
  await db.collection('platform_products').doc('old_platform_1').set({ name: 'Eski', imageUrl: '' }); // smGroupId йўқ
  await db.collection('platform_products').doc(`ps_${P1KEY}_Kart-1`).set({ smGroupId: 'potato', name: 'Kartoshka', smPartnerKey: P1KEY, smModeration: 'approved', smStatus: 'active' });
  await db.collection('platform_products').doc(`ps_${P2KEY}_kart-2`).set({ smGroupId: 'potato', name: 'K2', smPartnerKey: P2KEY, smModeration: 'approved' });
  await db.collection('platform_products').doc(`ps_${P1KEY}_sample1`).set({ smGroupId: 'potato', name: 'S', smPartnerKey: P1KEY, smSample: true });

  await check('E0 index.js yangi callable\'larni eksport qiladi', () => {
    for (const n of ['wholesaleBulkImagesPreview', 'wholesaleBulkImagesConfirm', 'adminSupermarketBulkImagesPreview',
      'adminSupermarketBulkImagesConfirm', 'partnerSupermarketBulkImagesPreview', 'partnerSupermarketBulkImagesConfirm', 'cleanupImportStaging']) {
      assert.ok(fns[n], n);
    }
  });

  await check('A1 auth: loginsiz, tasdiqlanmagan sotuvchi, oddiy user admin scope\'da, sotuvchi emas hamkor scope\'da — rad', async () => {
    await expectCode(call('wholesaleBulkImagesPreview', { clientRequestId: rid() }, null), 'UNAUTHENTICATED');
    await expectCode(call('wholesaleBulkImagesPreview', { clientRequestId: rid() }, PENDING), 'SELLER_NOT_APPROVED');
    await expectCode(call('adminSupermarketBulkImagesPreview', { clientRequestId: rid() }, USER), 'PERMISSION_DENIED');
    await expectCode(call('partnerSupermarketBulkImagesPreview', { clientRequestId: rid() }, USER), 'PARTNER_NOT_APPROVED');
    await expectCode(call('wholesaleBulkImagesPreview', { market: 'mars', clientRequestId: rid() }, SELLER), 'MARKET_INVALID');
    await expectCode(call('wholesaleBulkImagesPreview', { clientRequestId: 'x' }, SELLER), 'REQUEST_ID_INVALID');
    await expectCode(call('wholesaleBulkImagesPreview', { clientRequestId: rid() }, SELLER), 'NO_FILES');
  });

  let batchId;
  let req;
  await check('P1 Ulgurji preview: moslash (registr), replace/add, topilmadi, boshqa sotuvchi SKU, xato tur/hajm, takror — kvota oshmaydi, hech narsa yozilmaydi', async () => {
    req = rid();
    stage(SELLER, req, 'a-1.jpg', 'A1main');
    stage(SELLER, req, 'A-1_2.png', 'A1second', 'image/png');
    stage(SELLER, req, 'A-1_5.webp', 'A1fifth', 'image/webp');
    stage(SELLER, req, 'B-2.jpg', 'B2');
    stage(SELLER, req, 'Z-9.jpg', 'Z9'); // SELLER2 ники
    stage(SELLER, req, 'NOPE_3.jpg', 'n');
    stage(SELLER, req, 'notes.jpg', 'x', 'application/pdf');
    stage(SELLER, req, 'A-1_9.jpg', 'A9');
    stage(SELLER, req, 'C-3.jpg', 'C3'); // Хитой товари — Улгуржи партиясида топилмайди
    stage(SELLER, req, 'BAD-IMG.jpg', 'BAD'); // маҳсулот йўқ
    const r = await call('wholesaleBulkImagesPreview', { market: 'wholesale', clientRequestId: req }, SELLER);
    batchId = r.batchId;
    const by = Object.fromEntries(r.rows.map((x) => [x.file, [x.action, x.position, x.errors.join(',')]]));
    assert.deepStrictEqual(by, {
      'a-1.jpg': ['replace', 1, ''],
      'A-1_2.png': ['replace', 2, ''],
      'A-1_5.webp': ['add', 3, ''],
      'B-2.jpg': ['replace', 1, ''],
      'Z-9.jpg': ['error', 0, 'SKU_NOT_FOUND'],
      'NOPE_3.jpg': ['error', 0, 'SKU_NOT_FOUND'],
      'notes.jpg': ['error', 0, 'FILE_TYPE_INVALID'],
      'A-1_9.jpg': ['error', 0, 'SLOT_INVALID'],
      'C-3.jpg': ['error', 0, 'SKU_NOT_FOUND'],
      'BAD-IMG.jpg': ['error', 0, 'SKU_NOT_FOUND'],
    });
    assert.deepStrictEqual(r.counts, { total: 10, ready: 4, errors: 6, replace: 3, add: 1, products: 2 });
    assert.strictEqual(r.quota.used, 1);
    assert.strictEqual((await get(`wholesale_products/${wsId('A-1')}`)).imageUrls[0], oldA);
    const again = await call('wholesaleBulkImagesPreview', { market: 'wholesale', clientRequestId: req }, SELLER);
    assert.deepStrictEqual([again.duplicate, again.batchId], [true, batchId]);
    assert.strictEqual((await get(`bulk_image_quota/wholesale_${SELLER}`)).count, 1);
  });

  await check('C1 confirm: boshqa sotuvchi tasdiqlay olmaydi; yoziladi (pending / inactive qoladi), eski server rasmi o\'chadi, qo\'lda yuklangani qoladi; audit; staging tozalanadi', async () => {
    await expectCode(call('wholesaleBulkImagesConfirm', { batchId }, SELLER2), 'BATCH_NOT_FOUND');
    await expectCode(call('adminSupermarketBulkImagesConfirm', { batchId }, ADMIN), 'BATCH_NOT_FOUND'); // бошқа scope
    const r = await call('wholesaleBulkImagesConfirm', { batchId }, SELLER);
    assert.strictEqual(r.status, 'done');
    assert.deepStrictEqual(r.counts, { total: 10, replaced: 3, added: 1, unchanged: 0, error: 6, pending: 0 });
    const pfx = `wholesale_products/${SELLER}/`;
    const a = await get(`wholesale_products/${wsId('A-1')}`);
    assert.deepStrictEqual(a.imageUrls.map((u) => decodeURIComponent(u.split('/o/')[1].split('?')[0])), [
      objPath(pfx, wsId('A-1'), 'A1main'), objPath(pfx, wsId('A-1'), 'A1second'), objPath(pfx, wsId('A-1'), 'A1fifth'),
    ]);
    assert.deepStrictEqual([a.status, a.imagesBatchId], ['pending', batchId]);
    assert.strictEqual((await get(`wholesale_products/${wsId('B-2')}`)).status, 'inactive');
    assert.deepStrictEqual(deletedPaths, [`wholesale_products/${SELLER}/${wsId('A-1')}_old1.jpg`]); // manual.jpg тегилмади
    assert.strictEqual(String(objects.get(objPath(pfx, wsId('A-1'), 'A1main')).buf), 'jpeg:A1main');
    assert.ok((await get(`admin_audit/bulk_images_${batchId}`)).counts);
    assert.strictEqual([...objects.keys()].filter((p) => p.startsWith(`import_staging/${SELLER}/${req}/`)).length, 0);
    assert.strictEqual((await get(`wholesale_products/${wsId('Z-9', SELLER2)}`)).imageUrls.length, 1); // бегона товар тегилмади
  });

  await check('C2 idempotent: takroriy confirm — saqlangan natija, qayta ishlov yo\'q; bir xil rasm yangi partiyada — unchanged', async () => {
    const calls = reencodeCalls;
    const r = await call('wholesaleBulkImagesConfirm', { batchId }, SELLER);
    assert.deepStrictEqual([r.duplicate, r.status, reencodeCalls], [true, 'done', calls]);
    const req2 = rid();
    stage(SELLER, req2, 'A-1.jpg', 'A1main');
    const p = await call('wholesaleBulkImagesPreview', { market: 'wholesale', clientRequestId: req2 }, SELLER);
    const c = await call('wholesaleBulkImagesConfirm', { batchId: p.batchId }, SELLER);
    assert.deepStrictEqual([c.counts.unchanged, c.counts.replaced, reencodeCalls], [1, 0, calls]);
    assert.strictEqual((await get(`wholesale_products/${wsId('A-1')}`)).imageUrls.length, 3);
  });

  await check('C3 resumable: muddat tugasa partial → davom etish qolganini yozadi; ijara band bo\'lsa BATCH_BUSY', async () => {
    const req3 = rid();
    stage(SELLER, req3, 'B-2_2.jpg', 'B2two');
    const p = await call('wholesaleBulkImagesPreview', { market: 'wholesale', clientRequestId: req3 }, SELLER);
    await db.collection('bulk_image_imports').doc(p.batchId).update({ status: 'processing', leaseUntilMs: clock + 60000 });
    await expectCode(call('wholesaleBulkImagesConfirm', { batchId: p.batchId }, SELLER), 'BATCH_BUSY');
    await db.collection('bulk_image_imports').doc(p.batchId).update({ status: 'partial', leaseUntilMs: 0, rowStatus: {} });
    const c = await call('wholesaleBulkImagesConfirm', { batchId: p.batchId }, SELLER);
    assert.deepStrictEqual([c.status, c.counts.added], ['done', 1]);
    assert.strictEqual((await get(`wholesale_products/${wsId('B-2')}`)).imageUrls.length, 2);
  });

  await check('C4 fayl preview\'dan keyin almashtirildi → FILE_CHANGED; rasm emas → IMAGE_NOT_IMAGE (mahsulot o\'zgarmaydi)', async () => {
    const req4 = rid();
    stage(SELLER, req4, 'B-2_3.jpg', 'B2three');
    stage(SELLER, req4, 'A-1_4.jpg', 'BADBYTES');
    const p = await call('wholesaleBulkImagesPreview', { market: 'wholesale', clientRequestId: req4 }, SELLER);
    stage(SELLER, req4, 'B-2_3.jpg', 'swapped'); // янги generation
    const c = await call('wholesaleBulkImagesConfirm', { batchId: p.batchId }, SELLER);
    const by = Object.fromEntries(c.rows.map((x) => [x.file, x.errors.join(',')]));
    assert.deepStrictEqual(by, { 'A-1_4.jpg': 'IMAGE_NOT_IMAGE', 'B-2_3.jpg': 'FILE_CHANGED' });
    assert.strictEqual((await get(`wholesale_products/${wsId('A-1')}`)).imageUrls.length, 3);
  });

  await check('C5 muddati o\'tgan partiya (24 soat) — BATCH_EXPIRED; Xitoy bozori alohida (market)', async () => {
    const req5 = rid();
    stage(SELLER, req5, 'c-3.jpg', 'C3');
    const p = await call('wholesaleBulkImagesPreview', { market: 'china', clientRequestId: req5 }, SELLER);
    assert.deepStrictEqual(p.rows.map((x) => [x.action, x.errors.length]), [['replace', 0]]);
    clock += B.LIMITS.batchTtlMs + 1000;
    await expectCode(call('wholesaleBulkImagesConfirm', { batchId: p.batchId }, SELLER), 'BATCH_EXPIRED');
  });

  await check('Q1 kunlik kvota: 10 ta preview, 11-chisi DAILY_LIMIT (Toshkent kuni)', async () => {
    clock = Date.UTC(2026, 11, 2, 6, 0);
    for (let k = 0; k < 10; k += 1) {
      const rq = rid();
      stage(SELLER, rq, 'A-1.jpg', `q${k}`);
      await call('wholesaleBulkImagesPreview', { market: 'wholesale', clientRequestId: rq }, SELLER);
    }
    const rq = rid();
    stage(SELLER, rq, 'A-1.jpg', 'q11');
    await expectCode(call('wholesaleBulkImagesPreview', { market: 'wholesale', clientRequestId: rq }, SELLER), 'DAILY_LIMIT');
  });

  await check('L1 500 dan ko\'p fayl — TOO_MANY_FILES (kvota sanalmaydi)', async () => {
    clock = Date.UTC(2026, 11, 3, 6, 0);
    const rq = rid();
    for (let k = 0; k <= B.LIMITS.maxFilesPerBatch; k += 1) stage(SELLER2, rq, `F${k}.jpg`, `f${k}`);
    await expectCode(call('wholesaleBulkImagesPreview', { market: 'wholesale', clientRequestId: rq }, SELLER2), 'TOO_MANY_FILES');
    assert.strictEqual(await get(`bulk_image_quota/wholesale_${SELLER2}`), null);
  });

  await check('S1 admin supermarket: barcha SM takliflari (hamkornikini ham), 1 rasm; _2 → SLOT_NOT_SUPPORTED; SM bo\'lmagan hujjat — topilmadi; imageUrl+imageUrls', async () => {
    const rq = rid();
    stage(ADMIN, rq, 'BEEF_LEAN_1.jpg', 'beefnew'); // регистр фарқи — рўйхат орқали топилади
    stage(ADMIN, rq, 'beef_lean_1_2.jpg', 'beef2');
    stage(ADMIN, rq, 'old_platform_1.jpg', 'old');
    stage(ADMIN, rq, `ps_${P1KEY}_Kart-1.png`, 'k1admin', 'image/png');
    const p = await call('adminSupermarketBulkImagesPreview', { clientRequestId: rq }, ADMIN);
    const by = Object.fromEntries(p.rows.map((x) => [x.file, [x.action, x.errors.join(',')]]));
    assert.deepStrictEqual(by, {
      'BEEF_LEAN_1.jpg': ['replace', ''],
      'beef_lean_1_2.jpg': ['error', 'SLOT_NOT_SUPPORTED'],
      'old_platform_1.jpg': ['error', 'SKU_NOT_FOUND'],
      [`ps_${P1KEY}_Kart-1.png`]: ['add', ''],
    });
    const c = await call('adminSupermarketBulkImagesConfirm', { batchId: p.batchId }, ADMIN);
    assert.deepStrictEqual([c.counts.replaced, c.counts.added, c.counts.error], [1, 1, 2]);
    const beef = await get('platform_products/beef_lean_1');
    assert.strictEqual(beef.imageUrl, beef.imageUrls[0]);
    assert.ok(decodeURIComponent(beef.imageUrl).includes(objPath('platform_products/sm/', 'beef_lean_1', 'beefnew')));
    assert.ok(deletedPaths.includes('platform_products/sm/beef_lean_1_old.jpg'));
    assert.strictEqual((await get(`platform_products/ps_${P1KEY}_Kart-1`)).smModeration, 'approved'); // модерация ўзгармайди
    assert.strictEqual((await get(`admin_audit/bulk_images_${p.batchId}`)).actor, ADMIN);
  });

  await check('S2 hamkor: faqat O\'Z takliflari (SKU qisqa, registrdan mustaqil); boshqa hamkorniki, namuna — topilmadi', async () => {
    const rq = rid();
    stage(P1, rq, 'KART-1.jpg', 'k1p');
    stage(P1, rq, 'kart-2.jpg', 'k2p'); // P2 ники
    stage(P1, rq, 'sample1.jpg', 's');
    const p = await call('partnerSupermarketBulkImagesPreview', { clientRequestId: rq }, P1);
    const by = Object.fromEntries(p.rows.map((x) => [x.file, x.errors.join(',') || x.action]));
    assert.deepStrictEqual(by, { 'KART-1.jpg': 'replace', 'kart-2.jpg': 'SKU_NOT_FOUND', 'sample1.jpg': 'SKU_NOT_FOUND' });
    await expectCode(call('partnerSupermarketBulkImagesConfirm', { batchId: p.batchId }, P2), 'BATCH_NOT_FOUND');
    const c = await call('partnerSupermarketBulkImagesConfirm', { batchId: p.batchId }, P1);
    assert.strictEqual(c.counts.replaced, 1);
    assert.strictEqual((await get(`platform_products/ps_${P2KEY}_kart-2`)).imageUrl, undefined);
    // staging бошқа телефон папкасида бўлса кўринмайди: P2 P1 нинг сўров ID'си билан preview — NO_FILES
    const rq2 = rid();
    stage(P1, rq2, 'KART-1.jpg', 'x');
    await expectCode(call('partnerSupermarketBulkImagesPreview', { clientRequestId: rq2 }, P2), 'NO_FILES');
  });

  await check('G1 cleanupImportStaging: 48 soatdan eski staging o\'chadi, yangisi qoladi, mahsulot rasmlari tegilmaydi', async () => {
    const before = [...objects.keys()].filter((p) => !p.startsWith('import_staging/')).length;
    stage(USER, 'bi-oldoldold', 'x.jpg', 'old');
    clock += B.LIMITS.stagingTtlMs + 1;
    stage(USER, 'bi-newnewnew', 'y.jpg', 'new');
    const r = await api.cleanupStaging();
    assert.ok(r.deleted >= 1);
    assert.ok(!objects.has('import_staging/' + USER + '/bi-oldoldold/x.jpg'));
    assert.ok(objects.has('import_staging/' + USER + '/bi-newnewnew/y.jpg'));
    assert.strictEqual([...objects.keys()].filter((p) => !p.startsWith('import_staging/')).length, before);
  });

  const passed = results.filter(Boolean).length;
  console.log(`\n${passed}/${results.length} passed`);
  process.exit(passed === results.length ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
