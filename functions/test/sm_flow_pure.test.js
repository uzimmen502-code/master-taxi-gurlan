/**
 * AVA Супермаркет — харидор оқими ва ҳамкор тузатишлари (эга 2026-12-03) соф қоидалари:
 * топшириш коди, ҳамкор тўлови ёзуви синхрони, ҳамкор ҳолати (left/deleted), ҳамкор расми фақат AVA омборидан.
 *   node test/sm_flow_pure.test.js
 */
'use strict';
const assert = require('assert');
const C = require('../sm_delivery_code');
const P = require('../sm_partners');
const S = require('../supermarket');

const results = [];
const check = (name, fn) => {
  try { fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.message}`);
  }
};
const canon = (p) => { const d = String(p || '').replace(/\D/g, ''); return d.length === 9 ? `998${d}` : d; };

check('F0 қадоқ тури (эга 2026-12-03): қоп/пачка/шиша/қути/банка; фақат қадоқ нархида', () => {
  const base = { smGroupId: 'rice', smVariety: { id: 'lazer', names: { uz_Cyrl: 'Лазер', uz_Latn: 'Lazer', ru: 'Лазер' } },
    stock: 40, smStatus: 'active', price: 95000, unit: 'pack', packQty: 5, packUnit: 'kg', qtyStep: 1 };
  assert.deepStrictEqual(S.PACK_KINDS, ['bag', 'pack', 'bottle', 'box', 'jar']);
  assert.strictEqual(S.validateOffer({ ...base, packKind: 'bag' }).ok, true);
  assert.strictEqual(S.validateOffer(base).ok, true, 'тури ихтиёрий (эски/импорт)');
  assert.strictEqual(S.validateOffer({ ...base, packKind: 'sack' }).ok, false);
  const { packQty, packUnit, ...noPack } = base;
  assert.strictEqual(S.validateOffer({ ...noPack, unit: 'kg', packKind: 'bag' }).ok, false, 'қадоқсиз тур — рад');
});

check('F1 код: 6 рақам, детерминистик, буюртма ва сирга боғлиқ', () => {
  const s = 'a'.repeat(32);
  const c = C.deliveryCodeFor('ord123456', s);
  assert.match(c, /^\d{6}$/);
  assert.strictEqual(C.deliveryCodeFor('ord123456', s), c);
  assert.notStrictEqual(C.deliveryCodeFor('ord123457', s), c, 'бошқа буюртма — бошқа код');
  assert.notStrictEqual(C.deliveryCodeFor('ord123456', 'b'.repeat(32)), c, 'бошқа сир — бошқа код');
  assert.match(C.newDeliverySecret(), /^[0-9a-f]{32}$/);
  assert.notStrictEqual(C.newDeliverySecret(), C.newDeliverySecret());
});

check('F2 кодни текшириш: тўғри / бўшлиқ-чизиқча билан / нотўғри / бўш / сирсиз', () => {
  const s = C.newDeliverySecret();
  const c = C.deliveryCodeFor('o1xxxx', s);
  assert.strictEqual(C.verifyDeliveryCode('o1xxxx', s, c), true);
  assert.strictEqual(C.verifyDeliveryCode('o1xxxx', s, `${c.slice(0, 3)} ${c.slice(3)}`), true);
  assert.strictEqual(C.verifyDeliveryCode('o1xxxx', s, `${c.slice(0, 3)}-${c.slice(3)}`), true);
  const wrong = String((Number(c) + 1) % 1000000).padStart(6, '0');
  assert.strictEqual(C.verifyDeliveryCode('o1xxxx', s, wrong), false);
  assert.strictEqual(C.verifyDeliveryCode('o1xxxx', s, ''), false);
  assert.strictEqual(C.verifyDeliveryCode('o1xxxx', s, null), false);
  assert.strictEqual(C.verifyDeliveryCode('o1xxxx', s, '12345'), false, '5 рақам');
  assert.strictEqual(C.verifyDeliveryCode('o1xxxx', '', c), false, 'сир йўқ');
});

check('F3 хато уринишлар: 5-чисида 15 дақиқа қулф; муддат ўтгач ҳисоб нолдан', () => {
  const now = 1_000_000_000_000;
  let d = {};
  for (let i = 1; i <= 4; i += 1) {
    d = C.registerFailedCodeAttempt(d, now);
    assert.strictEqual(d.fails, i);
    assert.strictEqual(d.lockedUntil, null);
  }
  d = C.registerFailedCodeAttempt(d, now);
  assert.strictEqual(d.fails, 5);
  assert.strictEqual(d.lockedUntil.getTime(), now + 15 * 60000);
  assert.strictEqual(C.codeLockRemainingMs(d, now + 60000), 14 * 60000);
  assert.strictEqual(C.codeLockRemainingMs(d, now + 15 * 60000), 0, 'чегара: айнан 15 дақиқада очилади');
  const after = C.registerFailedCodeAttempt(d, now + 16 * 60000);
  assert.strictEqual(after.fails, 1, 'қулф ўтгач — ҳисоб нолдан');
});

check('F4 кодни ким кўради: харидор, совға олувчи (9/12 хонали), бегона — йўқ', () => {
  const od = { userPhone: '998901112233', gift: { recipientPhone: '998907778899' } };
  assert.strictEqual(C.codeViewerRole(od, '998901112233', canon), 'buyer');
  assert.strictEqual(C.codeViewerRole(od, '901112233', canon), 'buyer');
  assert.strictEqual(C.codeViewerRole(od, '998907778899', canon), 'recipient');
  assert.strictEqual(C.codeViewerRole(od, '998900000000', canon), null);
  assert.strictEqual(C.codeViewerRole({ userPhone: '998901112233' }, '', canon), null);
});

check('F5 ҳамкор тўлови ёзуви: тортиш → якуний миқдор/сумма; асл qty/total сақланади', () => {
  const pl = [{ productId: 'a', partnerKey: 'k1', qty: 2, total: 20000 }, { productId: 'b', partnerKey: 'k1', qty: 1, total: 5000 }];
  const lines = [
    { productId: 'a', qty: 2, total: 20000, weighed: true, actualQty: 1.8, finalTotal: 18000 },
    { productId: 'b', qty: 1, total: 5000 },
  ];
  const r = P.syncPartnerLines(pl, lines);
  assert.deepStrictEqual(r.map((x) => [x.productId, x.qty, x.total, x.finalQty, x.finalTotal]), [['a', 2, 20000, 1.8, 18000], ['b', 1, 5000, 1, 5000]]);
});

check('F6 ҳамкор тўлови ёзуви: олинган — 0; камайтирилган — янги миқдор; алмаштирилган — substitutedBy', () => {
  const pl = [{ productId: 'a', qty: 2, total: 20000 }, { productId: 'b', qty: 3, total: 9000 }, { productId: 'c', qty: 1, total: 7000 }];
  const lines = [
    { productId: 'a', qty: 2, total: 20000, removed: { reason: 'shortage' } },
    { productId: 'b', qty: 2, total: 6000, reducedFrom: { qty: 3, total: 9000 } },
    { productId: 'x', qty: 1, total: 6500, substitutedFrom: { productId: 'c' } },
  ];
  const r = P.syncPartnerLines(pl, lines);
  assert.deepStrictEqual(r[0], { productId: 'a', qty: 2, total: 20000, finalQty: 0, finalTotal: 0, removed: true });
  assert.deepStrictEqual([r[1].finalQty, r[1].finalTotal, r[1].removed], [2, 6000, undefined]);
  assert.deepStrictEqual([r[2].finalQty, r[2].finalTotal, r[2].substitutedBy], [0, 0, 'x']);
  assert.deepStrictEqual(P.syncPartnerLines(null, lines), []);
});

check('F7 ҳамкор ҳолати: left — қайта рўйхат; deleted — none; suspended — ўзгармаган', () => {
  const acc = { offerVersion: P.PARTNER_OFFER_VERSION };
  assert.strictEqual(P.partnerAccessState({ status: 'left', acceptance: acc }), 'left');
  assert.strictEqual(P.partnerAccessState({ status: 'deleted', acceptance: acc }), 'none');
  assert.strictEqual(P.partnerAccessState({ status: 'suspended', acceptance: acc }), 'suspended');
  assert.strictEqual(P.partnerAccessState({ status: 'active', acceptance: acc }), 'active');
  assert.strictEqual(P.partnerActive({ status: 'left', acceptance: acc }), false);
});

check('F8 ҳамкор расми: фақат firebasestorage.googleapis.com (https); ташқи/http/бузуқ — рад', () => {
  assert.strictEqual(S.ownStorageUrl('https://firebasestorage.googleapis.com/v0/b/x/o/a.jpg?alt=media&token=t'), true);
  assert.strictEqual(S.ownStorageUrl('https://evil.example.com/a.jpg'), false);
  assert.strictEqual(S.ownStorageUrl('http://firebasestorage.googleapis.com/v0/b/x/o/a.jpg'), false);
  assert.strictEqual(S.ownStorageUrl('https://firebasestorage.googleapis.com.evil.com/a.jpg'), false);
  assert.strictEqual(S.ownStorageUrl('not a url'), false);
  assert.ok(S.OFFER_CONTENT_KEYS.includes('imageUrls') && !S.OFFER_CONTENT_KEYS.includes('price') && !S.OFFER_CONTENT_KEYS.includes('stock'),
    'нарх/миқдор ўзгариши қайта текширувга юбормайди');
});

check('F9 хабарлар: янги кодлар 3 тилда', () => {
  for (const code of ['GIFT_RECIPIENT_NOT_USER', 'DELIVERY_CODE_REQUIRED', 'DELIVERY_CODE_INVALID', 'DELIVERY_CODE_LOCKED',
    'SKU_EXISTS', 'PARTNER_HAS_ACTIVE_ORDERS', 'PARTNER_LEFT', 'IMAGE_URL_INVALID']) {
    const m = S.messagesOf(code);
    assert.ok(m.uz_Cyrl && m.uz_Latn && m.ru && m.uz_Cyrl !== S.messagesOf('INTERNAL').uz_Cyrl, code);
  }
});

check('F10 «В» (эга 2026-12-03): етишмовчилик белгиланган қатор — умуман ёки қисман — омборга қайтмайди; етишмовчиликсиз олиб ташлаш — қайтади', () => {
  const line = (avail) => ({ productId: 'milk', name: 'Сут', price: 10000, qty: 2, total: 20000, qtyStep: 1, shortage: { state: 'pending', availableQty: avail, substitutes: [] } });
  const other = { productId: 'bread', name: 'Нон', price: 3000, qty: 1, total: 3000, qtyStep: 1 };
  const base = { productId: 'milk', offerId: null, qty: null, offerData: null, feeBp: 200, hold: 10, actor: 'u', nowMs: 1 };
  const none = S.applyShortageChoice([line(0), other], { ...base, choice: 'remove' });
  assert.deepStrictEqual(none.stockDeltas, {});
  const some = S.applyShortageChoice([line(1), other], { ...base, choice: 'remove' });
  assert.deepStrictEqual(some.stockDeltas, {});
  const plain = S.applyShortageChoice([line(1), other], { ...base, choice: 'reduce', qty: 1 });
  assert.deepStrictEqual(plain.stockDeltas, {});
});

// ── Аудит «тузат» (эга 2026-12-03) ──
const prof = { companyName: 'Б ҳамкор', address: 'Гурлан, 1-уй', lat: 41.8, lng: 60.4, districtId: 'gurlan' };
const it = (productId, extra = {}) => ({ productId, name: productId, qty: 1, ...extra });

check('F11 бошқа ҳамкордан алмаштириш: бўлак + олиш нуқтаси + янги калит; эски бўлак «тугади» (алмаштирилган)', () => {
  const od = { status: 'accepted', smPartnerKeys: ['A'], smParts: [{ partnerKey: 'A', label: 'A', productIds: ['a1'], ready: false }] };
  const items = [it('b1', { substitutedFrom: { productId: 'a1' } })];
  const r = P.planPartsAfterAdjust(od, { items, pickups: [{ partnerKey: 'A', itemsCount: 1 }], added: [{ partnerKey: 'B', productId: 'b1', profile: prof }], autoReady: true });
  assert.deepStrictEqual(r.smPartnerKeys, ['A', 'B']);
  assert.deepStrictEqual(r.newKeys, ['B']);
  assert.strictEqual(r.smParts[1].ready, false);
  assert.deepStrictEqual(r.pickups.map((p) => [p.partnerKey, p.itemsCount]), [['A', 0], ['B', 1]]);
  assert.strictEqual(P.partDone(r.smParts[0], items), true, 'A нинг маҳсулоти алмаштирилган — A кутилмайди');
  assert.strictEqual(r.nextStatus, null, 'B ҳали тайёр эмас');
});

check('F12 тайёр бўлак ўз маҳсулотидан бошқасига алмаштирилса — қайта «тайёр эмас»; буюртма ready → accepted', () => {
  const od = { status: 'ready', smPartnerKeys: ['A'], smParts: [{ partnerKey: 'A', label: 'A', productIds: ['a1'], ready: true }] };
  const items = [it('a2', { substitutedFrom: { productId: 'a1' } })];
  const r = P.planPartsAfterAdjust(od, { items, added: [{ partnerKey: 'A', productId: 'a2', profile: prof }], autoReady: true });
  assert.strictEqual(r.smParts[0].ready, false);
  assert.deepStrictEqual(r.smParts[0].productIds, ['a1', 'a2']);
  assert.strictEqual(r.nextStatus, 'accepted');
  assert.deepStrictEqual(r.newKeys, ['A']);
});

check('F13 етишмовчиликдан кейин: қолган бўлаклар тайёр + бўлак маҳсулоти олинди → авто «ready»; тортиш/жавоб кутилса — йўқ', () => {
  const od = { status: 'accepted', smParts: [{ partnerKey: 'A', productIds: ['a1'], ready: true }, { partnerKey: 'B', productIds: ['b1'], ready: false }] };
  const items = [it('a1'), it('b1', { removed: { reason: 'shortage' } })];
  assert.strictEqual(P.planPartsAfterAdjust(od, { items, autoReady: true }).nextStatus, 'ready');
  assert.strictEqual(P.planPartsAfterAdjust(od, { items, autoReady: true, weighPending: true }).nextStatus, null);
  const manual = P.planPartsAfterAdjust(od, { items, autoReady: false });
  assert.strictEqual(manual.nextStatus, null);
  assert.strictEqual(manual.needsDispatcher, true, 'мануал — диспетчерга хабар');
  assert.strictEqual(P.planPartsAfterAdjust({ ...od, smAllPartsReady: true }, { items, autoReady: false }).needsDispatcher, false, 'бир марта');
});

check('F14 хизмат ҳудуди: бириктирилган туман — бошқа вилоят; текширув (номаълум, ўз вилояти — рад)', () => {
  const sr = P.serviceRegionsOf({ overrides: { gurlan: 'karakalpak', 'BAD ID': 'x' }, version: 2 });
  assert.deepStrictEqual(sr, { overrides: { gurlan: 'karakalpak' }, version: 2 });
  assert.strictEqual(P.serviceRegionOf('gurlan', 'xorazm', sr), 'karakalpak');
  assert.strictEqual(P.serviceRegionOf('urgench', 'xorazm', sr), 'xorazm');
  const known = { districts: { gurlan: 'xorazm', nukus: 'karakalpak' }, regions: ['xorazm', 'karakalpak'] };
  assert.strictEqual(P.validateServiceRegions({ gurlan: 'karakalpak' }, known).ok, true);
  assert.strictEqual(P.validateServiceRegions({ gurlan: 'xorazm' }, known).ok, false, 'ўз вилояти');
  assert.strictEqual(P.validateServiceRegions({ nowhere: 'xorazm' }, known).ok, false);
  assert.strictEqual(P.validateServiceRegions({ gurlan: 'mars' }, known).ok, false);
});

check('F15 эга 2026-12-03: завод/дўкон профилидан олдиндан тўлдириш; СТИР — фақат ҳамкорликда, МАЖБУРИЙ (9 рақам)', () => {
  const pre = P.prefillFromBusiness({ name: 'Гурлан Сут ЗАВОДИ', address: 'Гурлан, Саноат 5', lat: 41.8, lng: 60.4, regionId: 'xorazm', districtId: 'gurlan' });
  assert.deepStrictEqual([pre.companyName, pre.districtId, pre.lat, pre.ownerName], ['Гурлан Сут ЗАВОДИ', 'gurlan', 41.8, '']);
  const base = { legalStatus: 'legal_entity', companyName: 'Завод', ownerName: 'Али Валиев', regionId: 'xorazm', districtId: 'gurlan', address: 'Гурлан, 5-уй', lat: 41.8, lng: 60.4, directions: ['food'] };
  const ok = P.validateRegistration({ ...base, stir: '305 123 456', businessId: 'biz_1' }, { departmentIds: ['food'] });
  assert.deepStrictEqual([ok.ok, ok.value.stir, ok.value.businessId], [true, '305123456', 'biz_1']);
  assert.strictEqual(P.validateRegistration(base, { departmentIds: ['food'] }).ok, false, 'СТИРсиз — рад');
  assert.strictEqual(P.validateRegistration({ ...base, stir: '12345' }, { departmentIds: ['food'] }).ok, false);
});

const failed = results.filter((x) => !x).length;
console.log(`\n${results.length - failed} passed, ${failed} failed`);
process.exit(failed ? 1 : 0);
