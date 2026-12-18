/**
 * «Тилла бозори» (эга 2026-12-18) — `gold_market.js` соф қоидалари ва market_moderation ёрдамчилари (эмуляторсиз).
 *   node test/gold_market_pure.test.js
 *
 * Ҳар қоида учун positive / negative / boundary: шакл текшируви (таксономия v7 таърифига қарши), кунлик чек ЙЎҚ
 * (эга 2026-12-18 «чеклов олиб ташлансин» — регрессия), такрор белгиси, «…сўмдан» статистикаси, созлама сукути,
 * рад матни (3 тил), planShopItemWrite (архивдан қайтариш), validateListingEdits (320/1600 px рўйхатлари),
 * buildGoldRejectPatch.
 */
'use strict';
const assert = require('assert');
const g = require('../gold_market');
const m = require('../market_moderation');

const DEF = g.bundledGoldDef();
let pass = 0;
let failCount = 0;
function check(name, fn) {
  try { fn(); pass += 1; console.log(`PASS - ${name}`); } catch (e) {
    failCount += 1; console.log(`FAIL - ${name} :: ${e.message}`);
  }
}
const fv = { ts: () => 'TS', del: () => 'DEL', at: (ms) => ({ at: ms }) };
const ts = (ms) => ({ toMillis: () => ms });
const NOW = Date.UTC(2026, 11, 18, 7, 0, 0);

/** Тўғри тилла эълони (шартнома бўйича). */
const ok = (extra = {}) => ({
  ownerPhone: '998901112233', title: 'Сирға 585', price: 4860000, priceUnit: '', market: 'gold', category: 'earrings',
  attrs: { weight_mg: 3240, purity: '585', stone: 'cubic_zirconia', gold_color: 'yellow', condition: 'new', has_docs: 'yes', bargain: 'no' },
  photoUrls: ['https://a/1.jpg', 'https://a/2.jpg'], photoThumbs: ['https://a/1t.jpg', 'https://a/2t.jpg'],
  photoZoom: ['https://a/1z.jpg', 'https://a/2z.jpg'], sellerName: 'Аҳмад', landmark: 'Марказий бозор ёнида', status: 'pending',
  ...extra,
});
const bad = (doc, code, field) => {
  const r = g.validateGoldListing(doc, DEF);
  assert.strictEqual(r.ok, false, `ok:false kutilgan (${code})`);
  assert.strictEqual(r.code, code, `kod ${r.code} (${JSON.stringify(r)})`);
  if (field !== undefined) assert.strictEqual(r.field, field);
};
const good = (doc) => assert.deepStrictEqual(g.validateGoldListing(doc, DEF), { ok: true });

// ── validateGoldListing ──
check('V1 тўғри эълон ўтади; minimal (фақат вазн, мўлжал ва 320/1600 px йўқ) ҳам ўтади', () => {
  good(ok());
  const min = ok({ attrs: { weight_mg: 1 } });
  delete min.landmark; delete min.photoThumbs; delete min.photoZoom;
  good(min);
  good(ok({ landmark: null, photoThumbs: null }));
});
check('V2 бўлим: 10 таси ўтади; бошқа / йўқ → GOLD_CATEGORY_INVALID', () => {
  for (const c of DEF.categories.map((x) => x.id)) good(ok({ category: c }));
  bad(ok({ category: 'fridges' }), 'GOLD_CATEGORY_INVALID', 'category');
  bad(ok({ category: undefined }), 'GOLD_CATEGORY_INVALID');
  bad(ok({ category: 5 }), 'GOLD_CATEGORY_INVALID');
});
check('V3 вазн МАЖБУРИЙ int 1..5 000 000: 1 ва 5 000 000 ўтади; 0, 5 000 001, 3.5, «3240», йўқ → хато', () => {
  good(ok({ attrs: { weight_mg: 1 } }));
  good(ok({ attrs: { weight_mg: 5000000 } }));
  bad(ok({ attrs: { weight_mg: 0 } }), 'GOLD_ATTR_INVALID', 'weight_mg');
  bad(ok({ attrs: { weight_mg: 5000001 } }), 'GOLD_ATTR_INVALID', 'weight_mg');
  bad(ok({ attrs: { weight_mg: 3.5 } }), 'GOLD_ATTR_INVALID', 'weight_mg');
  bad(ok({ attrs: { weight_mg: '3240' } }), 'GOLD_ATTR_INVALID', 'weight_mg');
  bad(ok({ attrs: { purity: '585' } }), 'GOLD_ATTR_REQUIRED', 'weight_mg');
  bad(ok({ attrs: undefined }), 'GOLD_ATTR_REQUIRED', 'weight_mg');
  bad(ok({ attrs: [] }), 'GOLD_ATTRS_INVALID', 'attrs');
});
check('V4 select вариантлари: purity/stone/gold_color/condition/has_docs/bargain — рўйхатдан ташқари → GOLD_ATTR_INVALID', () => {
  for (const p of ['375', '500', '583', '585', '750', '875', '916', '958', '999', 'unknown']) good(ok({ attrs: { weight_mg: 5, purity: p } }));
  bad(ok({ attrs: { weight_mg: 5, purity: '586' } }), 'GOLD_ATTR_INVALID', 'purity');
  bad(ok({ attrs: { weight_mg: 5, purity: 585 } }), 'GOLD_ATTR_INVALID', 'purity');
  bad(ok({ attrs: { weight_mg: 5, stone: 'glass' } }), 'GOLD_ATTR_INVALID', 'stone');
  bad(ok({ attrs: { weight_mg: 5, gold_color: 'red' } }), 'GOLD_ATTR_INVALID', 'gold_color');
  bad(ok({ attrs: { weight_mg: 5, condition: 'broken' } }), 'GOLD_ATTR_INVALID', 'condition');
  bad(ok({ attrs: { weight_mg: 5, has_docs: true } }), 'GOLD_ATTR_INVALID', 'has_docs');
  bad(ok({ attrs: { weight_mg: 5, bargain: 'maybe' } }), 'GOLD_ATTR_INVALID', 'bargain');
  bad(ok({ attrs: { weight_mg: 5, purity: null } }), 'GOLD_ATTR_INVALID', 'purity');
});
check('V5 номаълум калит → GOLD_ATTR_UNKNOWN; бўлимга тегишли бўлмаган майдон (сирғада ring_size / set_kind) ҳам', () => {
  bad(ok({ attrs: { weight_mg: 5, brand: 'x' } }), 'GOLD_ATTR_UNKNOWN', 'brand');
  bad(ok({ attrs: { weight_mg: 5, ring_size: '17' } }), 'GOLD_ATTR_UNKNOWN', 'ring_size');
  bad(ok({ attrs: { weight_mg: 5, set_kind: 'other' } }), 'GOLD_ATTR_UNKNOWN', 'set_kind');
  bad(ok({ attrs: { weight_mg: 5, chain_len_cm: 45 } }), 'GOLD_ATTR_UNKNOWN', 'chain_len_cm');
});
check('V6 узук ўлчами (rings, wedding_rings): «15», «15.5», «23» ўтади; «14.5», «23.5», «15,5», 17 → хато', () => {
  for (const c of ['rings', 'wedding_rings']) {
    for (const s of ['15', '15.5', '23']) good(ok({ category: c, attrs: { weight_mg: 5, ring_size: s } }));
    for (const s of ['14.5', '23.5', '15,5', 17]) bad(ok({ category: c, attrs: { weight_mg: 5, ring_size: s } }), 'GOLD_ATTR_INVALID', 'ring_size');
  }
});
check('V7 занжир узунлиги: бўйин 30..120 (29, 121 — хато), билак 14..30 (13, 31 — хато); каср — хато', () => {
  const n = (v) => ok({ category: 'neck_chains', attrs: { weight_mg: 5, chain_len_cm: v } });
  const b = (v) => ok({ category: 'bracelet_chains', attrs: { weight_mg: 5, chain_len_cm: v } });
  good(n(30)); good(n(120)); good(b(14)); good(b(30));
  bad(n(29), 'GOLD_ATTR_INVALID', 'chain_len_cm'); bad(n(121), 'GOLD_ATTR_INVALID', 'chain_len_cm');
  bad(b(13), 'GOLD_ATTR_INVALID', 'chain_len_cm'); bad(b(31), 'GOLD_ATTR_INVALID', 'chain_len_cm');
  bad(n(45.5), 'GOLD_ATTR_INVALID', 'chain_len_cm');
});
check('V8 комплект таркиби фақат sets: 4 вариант ўтади; бошқаси хато', () => {
  for (const k of ['ring_earrings', 'chain_pendant', 'ring_earrings_pendant', 'other']) good(ok({ category: 'sets', attrs: { weight_mg: 5, set_kind: k } }));
  bad(ok({ category: 'sets', attrs: { weight_mg: 5, set_kind: 'ring' } }), 'GOLD_ATTR_INVALID', 'set_kind');
});
check('V9 расмлар 1..7: 0 ва 8 → GOLD_PHOTOS_INVALID; 7 ўтади; 320/1600 px узунлиги photoUrls дан фарқли → GOLD_PHOTO_SIZES_INVALID', () => {
  const seven = Array.from({ length: 7 }, (_, i) => `https://a/${i}.jpg`);
  good(ok({ photoUrls: seven, photoThumbs: seven, photoZoom: seven }));
  bad(ok({ photoUrls: [], photoThumbs: [], photoZoom: [] }), 'GOLD_PHOTOS_INVALID', 'photoUrls');
  bad(ok({ photoUrls: [...seven, 'https://a/8.jpg'] }), 'GOLD_PHOTOS_INVALID', 'photoUrls');
  bad(ok({ photoUrls: ['https://a/1.jpg', ''] }), 'GOLD_PHOTOS_INVALID', 'photoUrls');
  bad(ok({ photoUrls: undefined }), 'GOLD_PHOTOS_INVALID', 'photoUrls');
  bad(ok({ photoThumbs: ['https://a/1t.jpg'] }), 'GOLD_PHOTO_SIZES_INVALID', 'photoThumbs');
  bad(ok({ photoZoom: ['https://a/1z.jpg', 'https://a/2z.jpg', 'https://a/3z.jpg'] }), 'GOLD_PHOTO_SIZES_INVALID', 'photoZoom');
  bad(ok({ photoZoom: 'https://a/1z.jpg' }), 'GOLD_PHOTO_SIZES_INVALID', 'photoZoom');
});
check('V10 сотувчи исми 1..60 (мажбурий, D7); мўлжал ≤120 (ихтиёрий, D6)', () => {
  good(ok({ sellerName: 'А' })); good(ok({ sellerName: 'я'.repeat(60) }));
  bad(ok({ sellerName: 'я'.repeat(61) }), 'GOLD_SELLER_NAME_INVALID', 'sellerName');
  bad(ok({ sellerName: '   ' }), 'GOLD_SELLER_NAME_INVALID');
  bad(ok({ sellerName: undefined }), 'GOLD_SELLER_NAME_INVALID');
  good(ok({ landmark: '' })); good(ok({ landmark: 'я'.repeat(120) }));
  bad(ok({ landmark: 'я'.repeat(121) }), 'GOLD_LANDMARK_INVALID', 'landmark');
  bad(ok({ landmark: 5 }), 'GOLD_LANDMARK_INVALID');
});
check('V11 нарх: >0 ўтади; 0 фақат negotiable билан (мавжуд «Келишилади»); манфий / каср / 1e9 → GOLD_PRICE_INVALID; бирлик рўйхатдан', () => {
  good(ok({ price: 1 })); good(ok({ price: 999999999 })); good(ok({ price: 0, priceUnit: 'negotiable' }));
  good(ok({ price: 5000, priceUnit: 'negotiable' }));
  const noUnit = ok({ price: 5000 }); delete noUnit.priceUnit; good(noUnit);
  bad(ok({ price: 0 }), 'GOLD_PRICE_INVALID', 'price');
  bad(ok({ price: -1 }), 'GOLD_PRICE_INVALID'); bad(ok({ price: 1.5 }), 'GOLD_PRICE_INVALID');
  bad(ok({ price: 1000000000 }), 'GOLD_PRICE_INVALID'); bad(ok({ price: '100' }), 'GOLD_PRICE_INVALID');
  bad(ok({ priceUnit: 'kg' }), 'GOLD_PRICE_UNIT_INVALID', 'priceUnit');
});
check('V12 ном 2..200: 1 белги ва 201 → GOLD_TITLE_INVALID', () => {
  good(ok({ title: 'аб' })); good(ok({ title: 'а'.repeat(200) }));
  bad(ok({ title: 'а' }), 'GOLD_TITLE_INVALID', 'title'); bad(ok({ title: 'а'.repeat(201) }), 'GOLD_TITLE_INVALID');
});
check('V13 таъриф жонли таксономиядан: янги вариант қўшилса — кодсиз ўтади (ягона манба)', () => {
  const live = JSON.parse(JSON.stringify(DEF));
  live.fields.find((f) => f.key === 'purity').options.push({ id: '600', names: { uz_Cyrl: '600', uz_Latn: '600', ru: '600' } });
  assert.strictEqual(g.validateGoldListing(ok({ attrs: { weight_mg: 5, purity: '600' } }), live).ok, true);
  assert.strictEqual(g.validateGoldListing(ok({ attrs: { weight_mg: 5, purity: '600' } }), DEF).ok, false);
  assert.strictEqual(g.goldDefFromTaxonomy({ markets: { gold: live } }), live);
  assert.strictEqual(g.goldDefFromTaxonomy({ markets: { meat: {} } }), null);
  assert.strictEqual(g.goldDefFromTaxonomy(null), null);
});

// ── Кунлик чек ЙЎҚ (эга 2026-12-18 «чеклов олиб ташлансин») ──
check('C1 кунлик чек олиб ташланди: чек ёрдамчилари / коллекцияси / рад матни йўқ (ўлик код қолмади)', () => {
  for (const k of ['decideDailySlot', 'capDocId', 'CAPS_COLLECTION', 'DEFAULT_DAILY_LIMIT', 'MAX_DAILY_LIMIT', 'dayKeyOf']) {
    assert.strictEqual(g[k], undefined, k);
  }
  assert.deepStrictEqual(Object.keys(g.REJECT_MESSAGES), ['invalid']);
});
check('C2 goldConfigOf: фақат тўлов босқичи (сукут off; off|internal|pilot|public); эски dailyListingLimit калити эътиборсиз', () => {
  assert.deepStrictEqual(g.goldConfigOf(null), { sellerFeeStage: 'off' });
  assert.deepStrictEqual(g.goldConfigOf({ dailyListingLimit: 1, sellerFeeStage: 'off' }), { sellerFeeStage: 'off' });
  for (const s of ['internal', 'pilot', 'public']) assert.strictEqual(g.goldConfigOf({ sellerFeeStage: s }).sellerFeeStage, s);
  assert.strictEqual(g.goldConfigOf({ sellerFeeStage: 'ON' }).sellerFeeStage, 'off');
});

// ── Такрор ──
check('D1 findDuplicateId: ўша ном (катта-кичик ҳарф, бўшлиқ фарқи) + ўша вазн → ID; ўзи / deleted / rejected / бошқа вазн — йўқ', () => {
  const me = ok({ title: '  Сирға   585 ' });
  const c = (id, extra) => ({ id, data: ok(extra) });
  assert.strictEqual(g.findDuplicateId('me', me, [c('x1', { title: 'сирға 585' })]), 'x1');
  assert.strictEqual(g.findDuplicateId('me', me, [c('me', {})]), null);
  assert.strictEqual(g.findDuplicateId('me', me, [c('x2', { status: 'deleted' }), c('x3', { status: 'rejected' })]), null);
  assert.strictEqual(g.findDuplicateId('me', me, [c('x4', { attrs: { weight_mg: 3241 } })]), null);
  assert.strictEqual(g.findDuplicateId('me', me, [c('x5', { title: 'Сирға 583' })]), null);
  assert.strictEqual(g.findDuplicateId('me', me, [c('x6', { market: 'appliances' })]), null);
  assert.strictEqual(g.findDuplicateId('me', ok({ attrs: {} }), [c('x7', {})]), null, 'вазнсиз — текширилмайди');
  assert.strictEqual(g.findDuplicateId('me', me, [c('x8', { status: 'sold' })]), 'x8', 'сотилган ҳам белги (фақат огоҳлантириш)');
  assert.strictEqual(g.normalizeTitle('O‘zbek  Oltin'), "o'zbek oltin");
});

// ── «…сўмдан» ──
check('S1 computeCategoryStats: бўлим бўйича энг кам нарх (>0) ва сон; 0 нарх — санаш бор, min эмас; нотўғри бўлим — ташланади', () => {
  const s = g.computeCategoryStats([
    { category: 'earrings', price: 4860000 }, { category: 'earrings', price: 3200000 }, { category: 'earrings', price: 0 },
    { category: 'rings', price: 0 }, { category: 'Bad Id', price: 1 }, { price: 5 }, null,
  ]);
  assert.deepStrictEqual(s, { count: 4, categories: { earrings: { minPrice: 3200000, count: 3 }, rings: { minPrice: 0, count: 1 } } });
  assert.deepStrictEqual(g.computeCategoryStats([]), { count: 0, categories: {} });
  const d1 = g.buildStatsDoc('gold', { count: 2, categories: { rings: { minPrice: 1, count: 1 }, earrings: { minPrice: 2, count: 1 } } });
  assert.deepStrictEqual(Object.keys(d1.categories), ['earrings', 'rings'], 'калит тартиби барқарор (хеш)');
  assert.deepStrictEqual(Object.keys(d1), ['v', 'market', 'count', 'categories']);
});

// ── Рад матни ──
check('R1 rejectMessage: 3 тил (ҳар шакл коди — бир матн); номаълум тил → uz_Cyrl', () => {
  for (const lang of ['uz_Cyrl', 'uz_Latn', 'ru']) {
    assert.strictEqual(g.rejectMessage('GOLD_ATTR_INVALID', lang), g.REJECT_MESSAGES.invalid[lang], lang);
    assert.ok(g.rejectMessage('GOLD_PHOTOS_INVALID', lang).length > 20, lang);
  }
  assert.strictEqual(g.rejectMessage('GOLD_TITLE_INVALID', 'en'), g.REJECT_MESSAGES.invalid.uz_Cyrl);
  assert.ok(!/[oOgG]['‘’ʻ`]|[sScC]h/.test(g.REJECT_MESSAGES.invalid.uz_Latn), 'янги лотин');
});

// ── market_moderation ёрдамчилари ──
check('M1 planShopItemWrite: archived → pending = unarchive_pending (эга ёзуви ҳам, renewMarketListing ҳам); бошқа ўтишлар — йўқ', () => {
  const b = { ownerPhone: '998901112233', market: 'gold', title: 'a', status: 'archived' };
  assert.deepStrictEqual(m.planShopItemWrite(b, { ...b, status: 'pending' }, NOW), { kind: 'unarchive_pending' });
  assert.deepStrictEqual(m.planShopItemWrite(b, { ...b, status: 'pending', moderationReason: 'unarchive', submittedAt: ts(1) }, NOW), { kind: 'unarchive_pending' });
  assert.strictEqual(m.planShopItemWrite({ ...b, status: 'active' }, { ...b, status: 'sold' }, NOW), null, 'sold');
  assert.strictEqual(m.planShopItemWrite({ ...b, status: 'active' }, { ...b, status: 'archived' }, NOW), null, 'archived');
  assert.strictEqual(m.planShopItemWrite({ ...b, status: 'sold' }, { ...b, status: 'sold', title: 'b' }, NOW), null, 'sold таҳрири');
  assert.strictEqual(m.planShopItemWrite({ ...b, status: 'archived' }, { ...b, status: 'archived', title: 'b' }, NOW), null);
  assert.strictEqual(m.planShopItemWrite({ ...b, status: 'pending' }, { ...b, status: 'pending', submittedAt: ts(2) }, NOW), null, 'ўз белгиси — цикл йўқ');
  assert.deepStrictEqual([...m.GOLD_PLANS], ['create_pending', 'edit_pending', 'renew_pending', 'unarchive_pending']);
});
check('M1b sellerName / landmark ўзгариши — контент (active → edit_pending, P1-rules сўрови); нарх-фақат — йўқ', () => {
  const b = { ownerPhone: '998901112233', market: 'gold', title: 'a', status: 'active', sellerName: 'А', landmark: 'x' };
  assert.deepStrictEqual(m.planShopItemWrite(b, { ...b, sellerName: 'Б' }, NOW), { kind: 'edit_pending', fromStatus: 'active' });
  assert.deepStrictEqual(m.planShopItemWrite(b, { ...b, landmark: 'y' }, NOW), { kind: 'edit_pending', fromStatus: 'active' });
  const noLm = { ...b }; delete noLm.landmark;
  assert.deepStrictEqual(m.planShopItemWrite(b, noLm, NOW), { kind: 'edit_pending', fromStatus: 'active' }, 'мўлжал ўчирилди');
  assert.strictEqual(m.planShopItemWrite(b, { ...b, price: 5 }, NOW), null);
  assert.ok(m.CONTENT_FIELDS.includes('sellerName') && m.CONTENT_FIELDS.includes('landmark'));
  assert.ok(m.CONTENT_FIELDS.includes('photoThumbs') && m.CONTENT_FIELDS.includes('photoZoom'));
});
check('M1c сервер кўчириши (tv_shop → tv_shop_u): 320/1600 px ҳам жуфтма-жуфт кўчса — қайта модерация ЭМАС; бошқа расм — контент', () => {
  const B = 'demo.firebasestorage.app';
  const u = (p) => `https://firebasestorage.googleapis.com/v0/b/${B}/o/${encodeURIComponent(p)}?alt=media`;
  const b = { ownerPhone: '998901112233', market: 'gold', title: 'a', status: 'active',
    photoUrls: [u('tv_shop/998901112233/a.jpg')], photoUrl: u('tv_shop/998901112233/a.jpg'),
    photoThumbs: [u('tv_shop/998901112233/a_320.jpg')], photoZoom: [u('tv_shop/998901112233/a_1600.jpg')] };
  const moved = { ...b, mediaRelocatedAt: ts(5),
    photoUrls: [u('tv_shop_u/Uid1/a.jpg')], photoUrl: u('tv_shop_u/Uid1/a.jpg'),
    photoThumbs: [u('tv_shop_u/Uid1/a_320.jpg')], photoZoom: [u('tv_shop_u/Uid1/a_1600.jpg')] };
  assert.strictEqual(m.shopItemMediaRelocated(b, moved), true);
  assert.strictEqual(m.planShopItemWrite(b, moved, NOW), null);
  const onlyMain = { ...moved, photoThumbs: b.photoThumbs, photoZoom: b.photoZoom };
  assert.strictEqual(m.shopItemMediaRelocated(b, onlyMain), true, 'фақат асосий кўчди — ҳам кўчириш');
  const swapped = { ...moved, photoThumbs: [u('tv_shop_u/Uid1/other_320.jpg')] };
  assert.strictEqual(m.shopItemMediaRelocated(b, swapped), false);
  assert.deepStrictEqual(m.planShopItemWrite(b, swapped, NOW), { kind: 'edit_pending', fromStatus: 'active' });
});
check('M2 buildGoldRejectPatch: rejected + rejectCode + матн + auto (moderationReason ҳар доим auto_invalid); submittedAt фақат яратишда', () => {
  const p = m.buildGoldRejectPatch({ code: 'GOLD_ATTR_INVALID', reason: 'r', fv, withSubmitted: true });
  assert.deepStrictEqual(p, {
    status: 'rejected', rejectReason: 'r', rejectCode: 'GOLD_ATTR_INVALID', rejectedAt: 'TS', moderatedAt: 'TS',
    moderatedBy: 'auto', moderationReason: 'auto_invalid', submittedAt: 'TS',
  });
  const q = m.buildGoldRejectPatch({ code: 'GOLD_PHOTOS_INVALID', reason: 'r', fv, withSubmitted: false });
  assert.strictEqual(q.moderationReason, 'auto_invalid'); assert.strictEqual(q.submittedAt, undefined);
  assert.strictEqual(m.buildModerationPatch('tv_shop_items', 'approve', { cur: {}, actor: 'A', nowMs: NOW, fv }).rejectCode, 'DEL', 'тасдиқ кодни олади');
});
check('M3 validateListingEdits: админ расмни олиб ташласа 320/1600 px рўйхатлари ҳам ўша тартибда; узунлиги мос келмаса — тегилмайди', () => {
  const cur = { market: 'gold', photoUrls: ['u1', 'u2', 'u3'], photoUrl: 'u1', photoThumbs: ['t1', 't2', 't3'], photoZoom: ['z1', 'z2', 'z3'] };
  const r = m.validateListingEdits('tv_shop_items', { photoUrls: ['u3', 'u1'] }, cur, ['']);
  assert.deepStrictEqual(r.patch, { photoUrls: ['u3', 'u1'], photoUrl: 'u3', photoThumbs: ['t3', 't1'], photoZoom: ['z3', 'z1'] });
  assert.deepStrictEqual(r.changes.map((c) => c.field), ['photoUrls', 'photoUrl', 'photoThumbs', 'photoZoom']);
  const odd = m.validateListingEdits('tv_shop_items', { photoUrls: ['u2'] }, { ...cur, photoThumbs: ['t1'] }, ['']);
  assert.deepStrictEqual(odd.patch.photoThumbs, undefined);
  assert.deepStrictEqual(odd.patch.photoZoom, ['z2']);
  const same = m.validateListingEdits('tv_shop_items', { photoUrls: ['u1', 'u2', 'u3'] }, cur, ['']);
  assert.deepStrictEqual(same.patch, {}, 'ўзгармаган — ёзилмайди');
});

// ── Админ: фаол тилла эълонини бозордан олиш / блоклаш (эга 2026-12-18, round 2) ──
const NOT_PENDING = { error: { status: 'failed-precondition', code: 'LISTING_NOT_PENDING' } };
const gdoc = (status) => ({ market: 'gold', status });
check('A1 planAdminModeration тилла reject: pending → rejected (listing_rejected), active → rejected (listing_removed); rejected — noop', () => {
  assert.deepStrictEqual(m.planAdminModeration('tv_shop_items', 'reject', gdoc('pending')),
    { noop: false, nextStatus: 'rejected', notifyKey: 'listing_rejected', dataType: 'listing_rejected' });
  assert.deepStrictEqual(m.planAdminModeration('tv_shop_items', 'reject', gdoc('active')),
    { noop: false, nextStatus: 'rejected', notifyKey: 'listing_removed', dataType: 'listing_rejected' });
  assert.deepStrictEqual(m.planAdminModeration('tv_shop_items', 'reject', gdoc('rejected')), { noop: true, nextStatus: 'rejected' });
  for (const s of ['blocked', 'expired', 'archived', 'sold', 'deleted', '', undefined]) {
    assert.deepStrictEqual(m.planAdminModeration('tv_shop_items', 'reject', gdoc(s)), NOT_PENDING, String(s));
  }
});
check('A2 planAdminModeration тилла block: 6 ҳолатдан → blocked (listing_blocked); blocked — noop; deleted/номаълум — рад', () => {
  for (const s of ['pending', 'active', 'rejected', 'expired', 'archived', 'sold']) {
    assert.deepStrictEqual(m.planAdminModeration('tv_shop_items', 'block', gdoc(s)),
      { noop: false, nextStatus: 'blocked', notifyKey: 'listing_blocked', dataType: 'listing_blocked' }, s);
  }
  assert.deepStrictEqual(m.planAdminModeration('tv_shop_items', 'block', gdoc('blocked')), { noop: true, nextStatus: 'blocked' });
  for (const s of ['deleted', 'draft', '']) assert.deepStrictEqual(m.planAdminModeration('tv_shop_items', 'block', gdoc(s)), NOT_PENDING, s);
  assert.deepStrictEqual([...m.GOLD_BLOCK_FROM], ['pending', 'active', 'rejected', 'expired', 'archived', 'sold']);
  assert.deepStrictEqual([...m.ADMIN_DECISIONS], ['approve', 'reject', 'block']);
});
check('A3 бошқа бозор / коллекция — аввалгидек: reject фақат pending; block йўқ; approve APPROVE_FROM; номаълум қарор', () => {
  const ns = { error: { status: 'failed-precondition', code: 'DECISION_NOT_SUPPORTED' } };
  const app = (status) => ({ market: 'appliances', status });
  assert.deepStrictEqual(m.planAdminModeration('tv_shop_items', 'reject', app('active')), NOT_PENDING, 'бошқа бозор active');
  assert.deepStrictEqual(m.planAdminModeration('tv_shop_items', 'reject', app('rejected')), NOT_PENDING, 'noop фақат тиллада');
  assert.strictEqual(m.planAdminModeration('tv_shop_items', 'reject', app('pending')).nextStatus, 'rejected');
  assert.deepStrictEqual(m.planAdminModeration('tv_shop_items', 'block', app('active')), ns);
  assert.deepStrictEqual(m.planAdminModeration('tv_shop_items', 'block', { status: 'active' }), ns, 'бозорсиз');
  assert.deepStrictEqual(m.planAdminModeration('realty_listings', 'block', gdoc('active')), ns, 'бошқа коллекция (market gold бўлса ҳам)');
  assert.strictEqual(m.planAdminModeration('realty_listings', 'reject', { status: 'pending' }).nextStatus, 'blocked');
  assert.deepStrictEqual(m.planAdminModeration('realty_listings', 'reject', { status: 'active' }), NOT_PENDING);
  assert.strictEqual(m.planAdminModeration('tv_shop_items', 'approve', gdoc('rejected')).nextStatus, 'active');
  assert.deepStrictEqual(m.planAdminModeration('tv_shop_items', 'approve', gdoc('blocked')), NOT_PENDING, 'блокдан тасдиқ йўқ');
  assert.deepStrictEqual(m.planAdminModeration('wholesale_products', 'approve', { status: 'rejected' }), NOT_PENDING);
  assert.strictEqual(m.planAdminModeration('tv_shop_items', 'delete', gdoc('active')).error.code, 'DECISION_INVALID');
});
check('A4 buildModerationPatch block → blocked + rejectReason/rejectedAt; tv_shop_items reject/block rejectCode олади; бошқаларда йўқ', () => {
  const args = { cur: {}, actor: 'A', reason: 'Сабаб', nowMs: NOW, fv };
  assert.deepStrictEqual(m.buildModerationPatch('tv_shop_items', 'block', args), {
    moderatedAt: 'TS', moderatedBy: 'A', status: 'blocked', rejectReason: 'Сабаб', rejectedAt: 'TS', rejectCode: 'DEL',
  });
  const rj = m.buildModerationPatch('tv_shop_items', 'reject', args);
  assert.strictEqual(rj.status, 'rejected'); assert.strictEqual(rj.rejectCode, 'DEL'); assert.strictEqual(rj.expiresAt, undefined);
  assert.strictEqual(m.buildModerationPatch('wholesale_products', 'reject', args).rejectCode, undefined);
});
check('A5 хабарлар listing_removed / listing_blocked: 3 тил, сабаб ва ном ўрнида; янги лотин', () => {
  for (const key of ['listing_removed', 'listing_blocked']) {
    for (const lang of ['uz_Cyrl', 'uz_Latn', 'ru']) {
      const r = m.renderMessage(key, lang, { title: 'Узук', reason: 'Сохта сурат' });
      assert.strictEqual(r.body, '«Узук»: Сохта сурат', `${key} ${lang}`);
      assert.ok(r.title.length > 5, `${key} ${lang}`);
    }
    assert.ok(!/[oOgG]['‘’ʻ`]|[sScC]h/.test(m.MESSAGES[key].uz_Latn.title.replace("E'lon", '')), `${key} янги лотин`);
  }
  assert.ok(m.renderMessage('listing_blocked', 'ru', {}).title.includes('заблокировано'));
  assert.ok(m.renderMessage('listing_removed', 'uz_Cyrl', {}).title.includes('бозордан олинди'));
});

console.log(`\n${pass} passed, ${failCount} failed`);
process.exit(failCount ? 1 : 0);
