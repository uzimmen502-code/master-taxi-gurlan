/**
 * «Бозорлар» сервер рўйхати — соф қарорлар (`market_lists.js`; эга 2026-12-15 «қўш»).
 *   node functions/test/market_lists_pure.test.js
 */
'use strict';
const assert = require('assert');
const ml = require('../market_lists');

const results = [];
const check = (name, fn) => {
  try { fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) { results.push(false); console.log(`FAIL - ${name} :: ${e.stack || e.message}`); }
};

const PHONE = '998901234567';
const item = (over = {}) => ({
  ownerPhone: PHONE, ownerName: 'Алишер Валиев', description: `Телефон ${PHONE}, келишамиз`, title: 'Сигир, 3 ёш',
  price: 12000000, priceUnit: 'negotiable', photoUrls: ['', 'https://cdn.example/a.jpg', 'https://cdn.example/b.jpg'],
  photoUrl: 'https://cdn.example/old.jpg', kind: 'product', market: 'livestock', category: 'all', attrs: { breed: 'Голштин', age_months: 36 },
  imported: false, districtId: 'gurlan', districtLabel: 'Гурлан', regionId: 'xorazm', createdAt: { _seconds: 100, _nanoseconds: 0 },
  status: 'active', clipIds: ['c1'], video: { clipId: 'c1', posterUrl: 'https://cdn.example/p.jpg', seconds: 10 },
  promo: { kind: 'discount', percent: 10, basePrice: 13000000, until: { _seconds: 999 } }, promoState: { status: 'active', note: 'x' },
  firstActiveAt: { _seconds: 100 }, stockLeft: 2, viewCount: 5, searchTokens: ['сигир'], businessId: 'b1', expiresAt: { _seconds: 5 },
  ...over,
});

check('E1 yozuv: faqat oq ro\'yxat maydonlari; telefon/ism/tavsif/biznes YO\'Q; muqova - birinchi bo\'sh bo\'lmagan rasm', () => {
  const e = ml.itemToListEntry('i1', item());
  assert.ok(Object.keys(e).every((k) => ml.LIST_ENTRY_FIELDS.includes(k)), Object.keys(e).join(','));
  for (const k of ['ownerPhone', 'ownerName', 'description', 'businessId', 'searchTokens', 'viewCount', 'promoState', 'expiresAt', 'status', 'photoUrls']) {
    assert.strictEqual(e[k], undefined, k);
  }
  const json = JSON.stringify(e);
  assert.ok(!json.includes(PHONE) && !json.includes('Алишер') && !json.includes('келишамиз'), json);
  assert.deepStrictEqual([e.id, e.photoUrl, e.title, e.price, e.priceUnit, e.market, e.category, e.imported, e.districtId, e.regionId],
    ['i1', 'https://cdn.example/a.jpg', 'Сигир, 3 ёш', 12000000, 'negotiable', 'livestock', 'all', false, 'gurlan', 'xorazm']);
  assert.deepStrictEqual(e.video, { clipId: 'c1', posterUrl: 'https://cdn.example/p.jpg', seconds: 10 });
  assert.deepStrictEqual(e.promo, { kind: 'discount', percent: 10, basePrice: 13000000, until: { _seconds: 999 } });
});

check('E2 yozuv: kasr narx -> 0 (ilova int kutadi); muqova yo\'q - maydon yo\'q; xom filtr qiymatlari o\'zgarmaydi', () => {
  const e = ml.itemToListEntry('i2', item({ price: 1.5, photoUrls: [], photoUrl: '', category: ' beef', imported: undefined }));
  assert.deepStrictEqual([e.price, e.photoUrl, e.category, 'imported' in e], [0, undefined, ' beef', false]);
});

check('T1 marketsTouched: faqat ko\'rishlar/tokenlar/moderatsiya - YO\'Q; sarlavha/narx/rasm - HA', () => {
  const a = item();
  assert.deepStrictEqual(ml.marketsTouched(a, { ...a, viewCount: 6, searchTokens: ['x'], promoState: {}, expiresAt: { _seconds: 9 }, ownerName: 'Б' }), []);
  assert.deepStrictEqual(ml.marketsTouched(a, { ...a, title: 'Сигир' }), ['livestock']);
  assert.deepStrictEqual(ml.marketsTouched(a, { ...a, price: 11000000 }), ['livestock']);
  assert.deepStrictEqual(ml.marketsTouched(a, { ...a, photoUrls: ['https://cdn.example/z.jpg'] }), ['livestock']);
});

check('T2 marketsTouched: kirdi/chiqdi/bozor almashdi/o\'chdi; bozorsiz va noto\'g\'ri id - yo\'q', () => {
  const a = item();
  assert.deepStrictEqual(ml.marketsTouched(null, a), ['livestock']);
  assert.deepStrictEqual(ml.marketsTouched({ ...a, status: 'pending' }, a), ['livestock']);
  assert.deepStrictEqual(ml.marketsTouched(a, { ...a, status: 'expired' }), ['livestock']);
  assert.deepStrictEqual(ml.marketsTouched(a, null), ['livestock']);
  assert.deepStrictEqual(ml.marketsTouched(a, { ...a, market: 'farm' }), ['farm', 'livestock']);
  assert.deepStrictEqual(ml.marketsTouched({ ...a, status: 'pending' }, { ...a, status: 'rejected' }), []);
  assert.deepStrictEqual(ml.marketsTouched({ ...a, market: '' }, { ...a, market: '', title: 'x' }), []);
  assert.deepStrictEqual(ml.marketsTouched(null, { ...a, market: 'Bad.Id' }), []);
});

check('D1 buildListDoc: chegara - count == cap to\'liq; cap+1 - to\'liq emas, items bo\'sh', () => {
  const e = [{ id: 'a' }, { id: 'b' }];
  assert.deepStrictEqual(ml.buildListDoc('farm', e, 2, 2), { v: 1, market: 'farm', complete: true, cap: 2, count: 2, items: e });
  assert.deepStrictEqual(ml.buildListDoc('farm', [], 3, 2), { v: 1, market: 'farm', complete: false, cap: 2, count: 3, items: [] });
  assert.strictEqual(ml.buildListDoc('farm', [{ id: 'a' }, { id: 'b' }, { id: 'c' }], 2, 2).complete, false, 'poyga: hujjatlar cap dan ko\'p');
  assert.strictEqual(ml.listDocHash(ml.buildListDoc('farm', e, 2, 2)), ml.listDocHash(ml.buildListDoc('farm', [{ id: 'a' }, { id: 'b' }], 2, 2)));
  assert.notStrictEqual(ml.listDocHash(ml.buildListDoc('farm', e, 2, 2)), ml.listDocHash(ml.buildListDoc('farm', [{ id: 'b' }, { id: 'a' }], 2, 2)));
});

check('R1 decide: meta yo\'q / eski versiya / 6 soat - full', () => {
  assert.deepStrictEqual(ml.decideMarketListsRun({ meta: null, seqs: {}, nowMs: 1 }), { action: 'full', reason: 'no_meta' });
  assert.strictEqual(ml.decideMarketListsRun({ meta: { v: 0 }, seqs: {}, nowMs: 1 }).action, 'full');
  const meta = { v: 1, lastFullAtMs: 0, lastStampAtMs: 0, seqs: {}, markets: ['farm'] };
  assert.deepStrictEqual(ml.decideMarketListsRun({ meta, seqs: {}, nowMs: ml.FULL_REBUILD_MS }), { action: 'full', reason: 'safety_interval' });
  assert.strictEqual(ml.decideMarketListsRun({ meta, seqs: {}, nowMs: -5 }).action, 'full', 'soat orqaga - xavfsiz tomon');
});

check('R2 decide: o\'zgargan MA\'LUM bozorlar - rebuild; stamp vaqti; o\'zgarish yo\'q - skip', () => {
  const now = 10 * 60 * 1000;
  const meta = { v: 1, lastFullAtMs: 0, lastStampAtMs: now - 60 * 1000, seqs: { farm: 3, meat: 1 }, markets: ['farm', 'meat', 'auto'] };
  assert.deepStrictEqual(ml.decideMarketListsRun({ meta, seqs: { farm: 3, meat: 1 }, nowMs: now }), { action: 'skip', reason: 'unchanged' });
  assert.deepStrictEqual(ml.decideMarketListsRun({ meta, seqs: { farm: 4, meat: 1, auto: 1, bogus: 7 }, nowMs: now }),
    { action: 'rebuild', reason: 'items_changed', markets: ['auto', 'farm'], stamp: false });
  const due = { ...meta, lastStampAtMs: now - ml.STAMP_EVERY_MS };
  assert.deepStrictEqual(ml.decideMarketListsRun({ meta: due, seqs: { farm: 3, meat: 1 }, nowMs: now }), { action: 'stamp', reason: 'stamp_due' });
  assert.strictEqual(ml.decideMarketListsRun({ meta: due, seqs: { farm: 9 }, nowMs: now }).stamp, true);
});

check('R3 seqsOf: noto\'g\'ri kalit/qiymat tashlanadi; mijoz eskirish chegarasi stamp dan katta', () => {
  assert.deepStrictEqual(ml.seqsOf({ seq: { farm: 2, 'a.b': 1, meat: 'x', auto: '3' } }), { farm: 2, auto: 3 });
  assert.deepStrictEqual(ml.seqsOf(null), {});
  assert.ok(ml.CLIENT_MAX_AGE_MS >= 3 * ml.STAMP_EVERY_MS, 'mijoz 3 ta belgi o\'tkazib yuborilgunicha ishonadi');
});

const failed = results.filter((x) => !x).length;
console.log(`\n${results.length - failed} passed, ${failed} failed`);
process.exit(failed ? 1 : 0);
