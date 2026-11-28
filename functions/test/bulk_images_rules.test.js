/**
 * «Расмларни оммавий юклаш» — соф қоидалар (bulk_images_rules.js) + ҳақиқий sharp қайта кодлаш.
 *   node test/bulk_images_rules.test.js
 */
'use strict';
const assert = require('assert');
const B = require('../bulk_images_rules');
const R = require('../wholesale_import_rules');
const IMG = require('../wholesale_import_images');

const results = [];
async function check(name, fn) {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.stack || e.message}`);
  }
}

const found = (entries) => new Map(entries.map(([k, v]) => [R.normSku(k), v]));
const hit = (productId, n = 0) => ({ productId, title: productId, images: Array.from({ length: n }, (_, i) => `u${i}`) });

async function main() {
  await check('N1 nom: <SKU>.jpg → 1; _N → N; papka tashlanadi; kengaytma registrdan mustaqil', () => {
    const a = B.parseFileName('photos/sub\\A-1.JPG');
    assert.strictEqual(a.name, 'A-1.JPG');
    assert.deepStrictEqual(a.candidates, [{ sku: 'A-1', slot: 1 }]);
    const b = B.parseFileName('A-1_3.webp');
    assert.deepStrictEqual(b.candidates, [{ sku: 'A-1_3', slot: 1 }, { sku: 'A-1', slot: 3 }]);
    assert.deepStrictEqual(B.parseFileName('X_1.png').candidates[1], { sku: 'X', slot: 1 });
    assert.strictEqual(B.parseFileName('A.jpeg').ext, 'jpeg');
  });

  await check('N2 nom xatolari: tur, bo\'sh nom, uzun nom, kengaytmasiz', () => {
    assert.strictEqual(B.parseFileName('A.gif').error, 'FILE_TYPE_INVALID');
    assert.strictEqual(B.parseFileName('A').error, 'FILE_TYPE_INVALID');
    assert.strictEqual(B.parseFileName('.jpg').error, 'FILE_TYPE_INVALID');
    assert.strictEqual(B.parseFileName(' .jpg').error, 'FILE_TYPE_INVALID'); // ном trim қилинади → «.jpg»
    assert.strictEqual(B.parseFileName(`${'a'.repeat(118)}.jpg`).error, 'FILE_NAME_INVALID');
    assert.strictEqual(B.parseFileName('').error, 'FILE_NAME_INVALID');
  });

  await check('S1 staging metama\'lumoti: 0 bayt, >10 MB, rasm emas — rad; chegara 10 MB — o\'tadi', () => {
    assert.strictEqual(B.stagedFileProblem({ size: 0, contentType: 'image/jpeg' }), 'FILE_EMPTY');
    assert.strictEqual(B.stagedFileProblem({ size: 10 * 1024 * 1024 + 1, contentType: 'image/jpeg' }), 'FILE_TOO_LARGE');
    assert.strictEqual(B.stagedFileProblem({ size: 10 * 1024 * 1024, contentType: 'image/png' }), '');
    assert.strictEqual(B.stagedFileProblem({ size: 5, contentType: 'application/zip' }), 'FILE_TYPE_INVALID');
    assert.strictEqual(B.LIMITS.maxFileBytes, IMG.IMG.maxBytes);
  });

  await check('M1 moslash: registrdan mustaqil; to\'liq nom ustun; _N fallback; topilmadi / SKU shakli', () => {
    const f = found([['a-1', hit('p1', 2)], ['B_2', hit('pB2')], ['B', hit('pB')]]);
    const r1 = B.resolveRow('wholesale', B.parseFileName('A-1.jpg'), f);
    assert.deepStrictEqual([r1.productId, r1.slot, r1.errors], ['p1', 1, []]);
    const r2 = B.resolveRow('wholesale', B.parseFileName('a-1_4.jpg'), f);
    assert.deepStrictEqual([r2.productId, r2.slot], ['p1', 4]);
    const r3 = B.resolveRow('wholesale', B.parseFileName('b_2.png'), f); // «B_2» SKU ўзи бор — 1-расм
    assert.deepStrictEqual([r3.productId, r3.slot], ['pB2', 1]);
    const r4 = B.resolveRow('wholesale', B.parseFileName('ZZ_2.jpg'), f);
    assert.deepStrictEqual([r4.sku, r4.slot, r4.errors], ['ZZ', 2, ['SKU_NOT_FOUND']]);
    const r5 = B.resolveRow('sm_admin', B.parseFileName('ab.jpg'), f); // productId < 6 белги
    assert.deepStrictEqual(r5.errors, ['SKU_INVALID']);
  });

  await check('M2 o\'rin chegarasi: Ulgurji ≤7 (_8 → SLOT_INVALID), Supermarket 1 (_2 → SLOT_NOT_SUPPORTED); noaniq SKU', () => {
    const f = found([['A-1', hit('p1')], ['kart-1', { ambiguous: true }]]);
    assert.deepStrictEqual(B.resolveRow('wholesale', B.parseFileName('A-1_7.jpg'), f).errors, []);
    assert.deepStrictEqual(B.resolveRow('wholesale', B.parseFileName('A-1_8.jpg'), f).errors, ['SLOT_INVALID']);
    assert.deepStrictEqual(B.resolveRow('sm_partner', B.parseFileName('A-1_2.jpg'), f).errors, ['SLOT_NOT_SUPPORTED']);
    assert.deepStrictEqual(B.resolveRow('sm_partner', B.parseFileName('KART-1.jpg'), f).errors, ['SKU_AMBIGUOUS']);
  });

  await check('P1 reja: mavjud o\'rin — replace, yo\'q — add (bo\'shliqsiz), takror o\'rin — ikkalasi xato', () => {
    const rows = [{ slot: 5, errors: [] }, { slot: 1, errors: [] }, { slot: 3, errors: [] }, { slot: 2, errors: [] }, { slot: 2, errors: [] }];
    B.planProduct(rows, 1);
    assert.deepStrictEqual(rows.map((r) => [r.slot, r.action, r.position, r.errors]), [
      [5, 'add', 3, []], [1, 'replace', 1, []], [3, 'add', 2, []], [2, 'error', 0, ['SLOT_DUPLICATE']], [2, 'error', 0, ['SLOT_DUPLICATE']],
    ]);
  });

  await check('A1 applySlots: idempotent (yo\'l bor — unchanged), replace eski URLni qaytaradi, limitdan oshmaydi', () => {
    const pathOf = (u) => `p/${u}`;
    const r = B.applySlots(['a', 'b'], [{ slot: 1, url: 'x', path: 'p/x' }, { slot: 5, url: 'y', path: 'p/y' }], 7, pathOf);
    assert.deepStrictEqual(r.images, ['x', 'b', 'y']);
    assert.deepStrictEqual(r.replaced, ['a']);
    assert.deepStrictEqual(r.outcomes.map((o) => o.status), ['replaced', 'added']);
    const again = B.applySlots(r.images, [{ slot: 1, url: 'x2', path: 'p/x' }, { slot: 5, url: 'y2', path: 'p/y' }], 7, pathOf);
    assert.deepStrictEqual(again.images, ['x', 'b', 'y']);
    assert.deepStrictEqual(again.outcomes.map((o) => o.status), ['unchanged', 'unchanged']);
    const full = B.applySlots(['a'], [{ slot: 2, url: 'z', path: 'p/z' }], 1, pathOf);
    assert.deepStrictEqual([full.images, full.outcomes[0].codes], [['a'], ['SLOT_INVALID']]);
    const lost = B.applySlots(['a'], [{ slot: 1, url: '', path: 'p/q' }], 7, pathOf);
    assert.deepStrictEqual([lost.images, lost.outcomes[0].codes], [['a'], ['CONCURRENT_CHANGE']]);
  });

  await check('I1 partiya ID va obyekt nomi deterministik; Excel import prefiksi (<productId>_)', () => {
    assert.strictEqual(B.batchIdFor('s', 'wholesale', 'wholesale', 'req-12345678'), B.batchIdFor('s', 'wholesale', 'wholesale', 'req-12345678'));
    assert.notStrictEqual(B.batchIdFor('s', 'wholesale', 'wholesale', 'req-12345678'), B.batchIdFor('s', 'wholesale', 'china', 'req-12345678'));
    assert.ok(B.BATCH_RE.test(B.batchIdFor('a', 'sm_admin', 'supermarket', 'req-12345678')));
    const n = B.bulkObjectName('imp_x', 'abc');
    assert.ok(/^imp_x_[a-f0-9]{16}\.jpg$/.test(n), n);
    assert.strictEqual(n, B.bulkObjectName('imp_x', 'abc'));
    assert.strictEqual(B.stagingPrefix('998901112233', 'bi-abcdefgh'), 'import_staging/998901112233/bi-abcdefgh/');
  });

  await check('C1 currentImages: imageUrls ustun, eski imageUrl fallback', () => {
    assert.deepStrictEqual(B.currentImages({ imageUrls: ['a', '', 3] }), ['a']);
    assert.deepStrictEqual(B.currentImages({ imageUrl: 'z' }), ['z']);
    assert.deepStrictEqual(B.currentImages({}), []);
  });

  await check('X1 haqiqiy sharp: PNG → JPEG ≤1600 px; rasm emas → IMAGE_NOT_IMAGE', async () => {
    const sharp = require('sharp');
    const png = await sharp({ create: { width: 2400, height: 1200, channels: 4, background: { r: 255, g: 0, b: 0, alpha: 0.5 } } }).png().toBuffer();
    const jpeg = await IMG.reencodeImage(png);
    const meta = await sharp(jpeg).metadata();
    assert.deepStrictEqual([meta.format, meta.width, meta.height], ['jpeg', 1600, 800]);
    await assert.rejects(IMG.reencodeImage(Buffer.from('PK\u0003\u0004 not an image')), (e) => e.code === 'IMAGE_NOT_IMAGE');
  });

  const passed = results.filter(Boolean).length;
  console.log(`\n${passed}/${results.length} passed`);
  process.exit(passed === results.length ? 0 : 1);
}
main().catch((e) => { console.error(e); process.exit(1); });
