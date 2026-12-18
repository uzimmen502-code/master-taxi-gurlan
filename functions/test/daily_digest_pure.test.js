/**
 * «Бугун AVA'да» (эга 2026-12-17) — functions/daily_digest.js соф қисмлари: созлама, соат × туман гуруҳлаш, пақирлар
 * йиғиндиси, курсор, ёзиш режаси, қидирув сўзлари тозалаш, туғилган кун саналари, ♥ арзонлашиш, жўнатма қатори (ПИИ'сиз),
 * манбалар шартномаси.
 *
 *   node test/daily_digest_pure.test.js
 */
'use strict';
const assert = require('assert');
const dd = require('../daily_digest');

const results = [];
const check = (name, fn) => {
  try { fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) { results.push(false); console.log(`FAIL - ${name} :: ${e.stack || e.message}`); }
};
const H = 3600000;
const ts = (ms) => ({ toMillis: () => ms });
// Тест манбалари (ҳақиқий SOURCES шартномаси — DP10).
const SRC_A = {
  key: 'a', collection: 'col_a', created: { field: 'createdAt', kind: 'ts' }, fields: ['createdAt', 'status', 'districtId', 'type'],
  districtOf: (d) => d.districtId,
  bump: (d, add) => {
    if (d.status !== 'active') return;
    add('news', d.type === 'work' ? 'jobs' : 'ads');
    if (d.type === 'work') add('opportunities', 'jobs');
  },
};
const SRC_N = {
  key: 'n', collection: 'col_n', national: true, created: { field: 'at', kind: 'ms' }, fields: ['at', 'ok'],
  districtOf: () => null,
  bump: (d, add) => { if (d.ok === true) add('opportunities', 'wholesale'); },
};

check('DP1 созлама: ҳужжат йўқ/бузуқ = OFF; давр ва кунлар чегарада, телефон/туман рўйхати тозаланади', () => {
  assert.strictEqual(dd.normalizeSettings(null).stage, 'off');
  assert.strictEqual(dd.normalizeSettings({ stage: 'PUBLIC' }).stage, 'off');
  assert.strictEqual(dd.normalizeSettings({ stage: 'pilot' }).stage, 'pilot');
  const s = dd.normalizeSettings({ stage: 'internal', periodMinutes: 30, birthdayDays: 99, internalPhones: ['998901234567', '901234567', 5, '998901234567'],
    pilotDistrictIds: ['gurlan', 'Bad Id', 'gurlan'] });
  // Эга 2026-12-17: кунига 1 марта — нотўғри/йўқ давр = 1440 (кунлик).
  assert.strictEqual(s.periodMinutes, 1440);
  assert.strictEqual(dd.normalizeSettings({ stage: 'public' }).periodMinutes, 1440);
  assert.strictEqual(dd.LIMITS.periodDefault, 1440);
  assert.strictEqual(s.birthdayDays, 7);
  assert.deepStrictEqual(s.internalPhones, ['998901234567']);
  assert.deepStrictEqual(s.pilotDistrictIds, ['gurlan']);
  assert.strictEqual(dd.normalizeSettings({ stage: 'public', periodMinutes: 60 }).periodMinutes, 60);
  assert.strictEqual(dd.normalizeSettings({ stage: 'public', periodMinutes: 1441 }).periodMinutes, 1440);
  // Соатлик давр чегараси — соат боши (Тошкент силжиши соатни ўзгартирмайди).
  assert.strictEqual(dd.periodKeyOf(2 * H, 60) - dd.periodKeyOf(2 * H - 1, 60), 1);
  assert.strictEqual(dd.periodKeyOf(2 * H, 60), dd.periodKeyOf(3 * H - 1, 60));
});

check('DP13 кунлик давр ва жадвал: 04:17 Тошкент, давр Тошкент ярим тунида алмашади; кечиккан тик — шу кун', () => {
  assert.strictEqual(dd.SCHEDULE, '17 4 * * *');
  const tash = (y, m, d, hh, mm) => Date.UTC(y, m - 1, d, hh - 5, mm); // Тошкент = UTC+5
  const k = dd.periodKeyOf(tash(2026, 12, 17, 4, 17), 1440);
  assert.strictEqual(dd.periodKeyOf(tash(2026, 12, 17, 0, 0), 1440), k);
  assert.strictEqual(dd.periodKeyOf(tash(2026, 12, 17, 5, 20), 1440), k, 'UTC куни (05:00 Тошкент) чегара эмас');
  assert.strictEqual(dd.periodKeyOf(tash(2026, 12, 17, 23, 59), 1440), k);
  assert.strictEqual(dd.periodKeyOf(tash(2026, 12, 18, 0, 0), 1440), k + 1);
  assert.strictEqual(dd.periodKeyOf(tash(2026, 12, 18, 4, 17), 1440), k + 1);
  assert.strictEqual(dd.periodKeyOf(tash(2026, 12, 16, 23, 59), 1440), k - 1);
});

check('DP2 гуруҳлаш: соат × туман, кўринмайдиган ва тумансиз ҳужжат саналмайди, мамлакат манбаси алоҳида', () => {
  const t0 = 1000 * H;
  const g = dd.groupByHour({
    a: [
      { createdAt: ts(t0 + 5), status: 'active', districtId: 'gurlan', type: 'ad' },
      { createdAt: ts(t0 + 10), status: 'active', districtId: 'gurlan', type: 'work' },
      { createdAt: ts(t0 + H + 1), status: 'active', districtId: 'urganch', type: 'ad' },
      { createdAt: ts(t0 + 7), status: 'pending', districtId: 'gurlan', type: 'ad' },
      { createdAt: ts(t0 + 8), status: 'active', type: 'ad' },
      { createdAt: ts(t0 + 9), status: 'active', districtId: 'Not Valid!', type: 'ad' },
      { status: 'active', districtId: 'gurlan', type: 'ad' },
      null,
    ],
    n: [{ at: t0 + 3, ok: true }, { at: t0 + 4, ok: false }],
  }, [SRC_A, SRC_N]);
  assert.deepStrictEqual(Object.keys(g.hours).sort(), ['1000', '1001']);
  assert.deepStrictEqual(JSON.parse(JSON.stringify(g.hours[1000].districts)), { gurlan: { news: { ads: 1, jobs: 1 }, opportunities: { jobs: 1 } } });
  assert.deepStrictEqual(g.hours[1000].national, { news: {}, opportunities: { wholesale: 1 } });
  assert.deepStrictEqual(JSON.parse(JSON.stringify(g.hours[1001].districts)), { urganch: { news: { ads: 1 }, opportunities: {} } });
  assert.deepStrictEqual(g.stats.a, { docs: 8, counted: 3, noDistrict: 2 });
  assert.deepStrictEqual(g.stats.n, { docs: 2, counted: 1, noDistrict: 0 });
});

check('DP3 пақирлар йиғиндиси: туман бўйича қўшилади, бузуқ қиймат/калит ташланади, бўш — туман йўқ', () => {
  const s = dd.sumBuckets([
    { districts: { gurlan: { news: { ads: 2 }, opportunities: {} } }, national: { news: {}, opportunities: { wholesale: 1 } } },
    { districts: { gurlan: { news: { ads: 1, jobs: 3 }, opportunities: { jobs: 3 } }, xiva: { news: { ads: -1, products: 1.5 } } },
      national: { opportunities: { wholesale: 2 } } },
    { districts: { 'Bad Id': { news: { ads: 5 } } } },
    null,
  ]);
  assert.deepStrictEqual(JSON.parse(JSON.stringify(s.districts)), {
    gurlan: { news: { ads: 3, jobs: 3 }, opportunities: { jobs: 3 } },
    xiva: { news: {}, opportunities: {} },
  });
  assert.deepStrictEqual(s.national, { news: {}, opportunities: { wholesale: 3 } });
  assert.deepStrictEqual(Object.keys(dd.sumBuckets([]).districts), []);
});

check('DP4 ёзиш режаси: ўзгармаган — ёзилмайди, бўшаган — ўчирилади, бўш туман — ёзилмайди, тартиб детерминистик', () => {
  const a = { news: { ads: 1 }, opportunities: {} };
  const p1 = dd.planWrites({}, { urganch: a, gurlan: a, xiva: { news: {}, opportunities: {} } });
  assert.deepStrictEqual(p1.write, ['gurlan', 'urganch']);
  assert.deepStrictEqual(p1.del, []);
  const p2 = dd.planWrites(p1.hashes, { gurlan: a, urganch: { news: { ads: 2 }, opportunities: {} } });
  assert.deepStrictEqual(p2.write, ['urganch']);
  const p3 = dd.planWrites(p2.hashes, { gurlan: a });
  assert.deepStrictEqual(p3.write, []);
  assert.deepStrictEqual(p3.del, ['urganch']);
  // Калит тартиби хешга таъсир қилмайди.
  assert.strictEqual(dd.hashOf({ news: { a: 1, b: 2 }, opportunities: {} }), dd.hashOf({ opportunities: {}, news: { b: 2, a: 1 } }));
});

check('DP5 курсор: ойна — 24 тўлиқ соат [жорий−24, жорий−1]; йўқ — тўлиқ ойна; эски — ойна бошига; келажак — охирги тўлиқ соатга', () => {
  assert.strictEqual(dd.scanFromHour(null, 1000), 976);
  assert.strictEqual(dd.scanFromHour(999, 1000), 999);
  assert.strictEqual(dd.scanFromHour(998, 1000), 998);
  assert.strictEqual(dd.scanFromHour(1000, 1000), 999, 'жорий (тугамаган) соат санамайди');
  assert.strictEqual(dd.scanFromHour(10, 1000), 976);
  assert.strictEqual(dd.scanFromHour(1005, 1000), 999);
  assert.strictEqual(dd.scanFromHour('999', 1000), 976);
  // Кунлик режим: кечаги иш курсори (кеча 03:00 соати) ойнадан чиққан — тўлиқ ойна (узилиш/такрор йўқ).
  assert.strictEqual(dd.scanFromHour(1000 - 25, 1000), 976);
  assert.strictEqual(dd.hourOf(1000 * H + H - 1), 1000);
});

check('DP6 қидирув сўзлари: ≤ 3, сатр эмас/бўш ташланади, бошқарув белгилари, ≤ 40 белги, бир хил токен — бир марта', () => {
  assert.deepStrictEqual(dd.sanitizeTerms(undefined), []);
  assert.deepStrictEqual(dd.sanitizeTerms('шакар'), []);
  const out = dd.sanitizeTerms(['  Chevrolet\u0000  Cobalt ', 5, '', '   ', 'COBALT chevrolet', 'шакар', 'тилла сирға', 'ун']);
  assert.strictEqual(out.length, 3);
  assert.deepStrictEqual(out[0], { term: 'Chevrolet Cobalt', token: 'chevrolet' });
  assert.strictEqual(out[1].term, 'шакар');
  assert.strictEqual(out[2].term, 'тилла сирға');
  const long = dd.sanitizeTerms(['а'.repeat(500)]);
  assert.ok(long.length <= 1 && (!long.length || long[0].term.length <= 40));
  for (const r of out) assert.ok(r.token.length >= 1 && r.term.length <= 40);
});

check('DP7 туғилган кун саналари: 0..N кун, 02-28 (кабиса эмас) → 02-29 ҳам', () => {
  const t = dd.birthdayTargets('2026-12-17', 3);
  assert.deepStrictEqual(t, [{ md: '12-17', daysLeft: 0 }, { md: '12-18', daysLeft: 1 }, { md: '12-19', daysLeft: 2 }, { md: '12-20', daysLeft: 3 }]);
  const f = dd.birthdayTargets('2027-02-27', 1);
  assert.deepStrictEqual(f.map((x) => x.md), ['02-27', '02-28', '02-29']);
});

check('DP8 ♥ арзонлашиш: фақат кўринадиган маҳсулот, нарх пасайган бўлса; тенг/қиммат/нархсиз — йўқ', () => {
  const vis = (c, i) => i.status === 'active';
  const fav = { collection: 'tv_shop_items', itemId: 'p1', price: 14000 };
  assert.deepStrictEqual(dd.favoriteDrop(fav, { status: 'active', price: 12500, priceSince: ts(5) }, vis), { oldPrice: 14000, newPrice: 12500, priceSinceMs: 5 });
  assert.strictEqual(dd.favoriteDrop(fav, { status: 'active', price: 14000 }, vis), null);
  assert.strictEqual(dd.favoriteDrop(fav, { status: 'active', price: 15000 }, vis), null);
  assert.strictEqual(dd.favoriteDrop(fav, { status: 'blocked', price: 100 }, vis), null);
  assert.strictEqual(dd.favoriteDrop(fav, null, vis), null);
  assert.strictEqual(dd.favoriteDrop({ ...fav, price: undefined }, { status: 'active', price: 100 }, vis), null);
  assert.strictEqual(dd.favoriteDrop({ ...fav, price: 14000.5 }, { status: 'active', price: 100 }, vis), null);
});

check('DP9 жўнатма қатори: фақат id/ҳолат/туман — телефон, исм, манзил ЙЎҚ; ёпилган — йўқ', () => {
  const o = { status: 'in_transit', ownerId: '998901111111', recipient: { phone: '998902222222', name: 'Ali' },
    origin: { regionId: 'xorazm', districtId: 'gurlan', address: 'кўча 1', lat: 41 }, destination: { regionId: 'toshkent_sh', districtId: 'chilonzor' } };
  const r = dd.parcelRowOf('o1', o, 'sent');
  assert.deepStrictEqual(r, { orderId: 'o1', role: 'sent', status: 'in_transit', from: { regionId: 'xorazm', districtId: 'gurlan' },
    to: { regionId: 'toshkent_sh', districtId: 'chilonzor' } });
  assert.ok(!/9989|Ali|кўча/.test(JSON.stringify(r)));
  assert.strictEqual(dd.parcelRowOf('o2', { ...o, status: 'closed' }, 'sent'), null);
  assert.strictEqual(dd.parcelRowOf('o3', { ...o, status: 'cancelled' }, 'sent'), null);
});

check('DP10 манбалар шартномаси: калит ноёб, created майдони select()да, bump калитлари рўйхатда', () => {
  const keys = new Set();
  for (const src of dd.SOURCES) {
    assert.ok(/^[a-zA-Z0-9_]+$/.test(src.key) && !keys.has(src.key), `key ${src.key}`);
    keys.add(src.key);
    assert.ok(typeof src.collection === 'string' && src.collection.length > 0);
    assert.ok(['ts', 'ms'].includes(src.created.kind));
    assert.ok(src.fields.includes(src.created.field), `${src.key}: created майдони select()да йўқ`);
    assert.strictEqual(typeof src.bump, 'function');
    assert.strictEqual(typeof src.districtOf, 'function');
    // Ҳар манба bump'и фақат рўйхатдаги калитлар.
    const seen = [];
    const probe = src.probe || [];
    for (const d of probe) src.bump(d, (s, k) => seen.push([s, k]));
    for (const [s, k] of seen) {
      assert.ok(s === 'news' ? dd.NEWS_KEYS.includes(k) : s === 'opportunities' && dd.OPPORTUNITY_KEYS.includes(k), `${src.key}: ${s}.${k}`);
      // Эга 2026-12-17: бу йўналишлар сервер сонларида ЙЎҚ.
      assert.ok(!['noCapital', 'intercity', 'tickets', 'partners'].includes(k), `${src.key}: ${s}.${k}`);
    }
  }
  assert.deepStrictEqual([...dd.OPPORTUNITY_KEYS].sort(), ['factories', 'jobs', 'suppliers', 'transport', 'wholesale']);
});

check('DP11 ҳақиқий манбалар: ads турлари, дўкон маҳсулот/хизмат, нарх пасайиши; кўринмайдиган — саналмайди', () => {
  const src = Object.fromEntries(dd.SOURCES.map((s) => [s.key, s]));
  const keysOf = (s, d) => { const out = []; s.bump(d, (a, b) => out.push(`${a}.${b}`)); return out; };
  assert.deepStrictEqual(keysOf(src.ads, { status: 'active', type: 'work' }), ['news.jobs', 'opportunities.jobs']);
  assert.deepStrictEqual(keysOf(src.ads, { status: 'active', type: 'service' }), ['news.services']);
  assert.deepStrictEqual(keysOf(src.ads, { status: 'active', type: 'ad' }), ['news.ads']);
  assert.deepStrictEqual(keysOf(src.ads, { status: 'pending', type: 'ad' }), []);
  assert.deepStrictEqual(keysOf(src.ads, { status: 'active', type: 'unknown' }), []);
  assert.deepStrictEqual(keysOf(src.shopItems, { status: 'active', kind: 'service' }), ['news.services']);
  assert.deepStrictEqual(keysOf(src.shopItems, { status: 'active' }), ['news.products']);
  assert.deepStrictEqual(keysOf(src.shopItems, { status: 'blocked' }), []);
  assert.strictEqual(dd.priceDropped({ priceTracked: 12500, priceHistory: [{ price: 20000 }, { price: 14000 }] }), true);
  assert.strictEqual(dd.priceDropped({ priceTracked: 15000, priceHistory: [{ price: 14000 }] }), false);
  assert.strictEqual(dd.priceDropped({ priceTracked: 14000, priceHistory: [{ price: 14000 }] }), false);
  assert.strictEqual(dd.priceDropped({ priceTracked: 14000 }), false, 'биринчи кузатув (тарих йўқ) — пасайиш эмас');
  assert.strictEqual(dd.priceDropped({ priceTracked: 0, priceHistory: [{ price: 5 }] }), false);
  assert.deepStrictEqual(keysOf(src.shopPriceDrops, { status: 'active', priceTracked: 1, priceHistory: [{ price: 2 }] }), ['news.priceDrops']);
  assert.deepStrictEqual(keysOf(src.shopPriceDrops, { status: 'pending', priceTracked: 1, priceHistory: [{ price: 2 }] }), []);
  // Тилла бозори (лид қарори 2026-12-18, D3): Аралашни очадиган «маҳсулотлар» / «арзонлашганлар»да саналмайди; бошқа
  // бозорлар — аввалгидек; `market` select() рўйхатида (акс ҳолда ҳисоб уни кўрмайди).
  assert.deepStrictEqual(keysOf(src.shopItems, { status: 'active', market: 'gold' }), []);
  assert.deepStrictEqual(keysOf(src.shopItems, { status: 'active', market: 'appliances' }), ['news.products']);
  assert.deepStrictEqual(keysOf(src.shopPriceDrops, { status: 'active', market: 'gold', priceTracked: 1, priceHistory: [{ price: 2 }] }), []);
  assert.deepStrictEqual(keysOf(src.shopPriceDrops, { status: 'active', market: 'farm', priceTracked: 1, priceHistory: [{ price: 2 }] }), ['news.priceDrops']);
  assert.ok(src.shopItems.fields.includes('market') && src.shopPriceDrops.fields.includes('market'));
  assert.deepStrictEqual(keysOf(src.businesses, { status: 'active', category: 'manufacturing' }), ['news.businesses', 'opportunities.factories']);
  assert.deepStrictEqual(keysOf(src.businesses, { status: 'blocked', category: 'manufacturing' }), []);
  // Эга 2026-12-17: ҳамма заводлар — «тасдиқланган ишлаб чиқарувчи» шарти йўқ (pending/rejected/йўқ — ҳам саналади).
  for (const pv of [undefined, { status: 'pending' }, { status: 'rejected' }, { status: 'approved' }]) {
    assert.deepStrictEqual(keysOf(src.businesses, { status: 'active', category: 'manufacturing', producerVerification: pv }),
      ['news.businesses', 'opportunities.factories'], JSON.stringify(pv));
  }
  assert.deepStrictEqual(keysOf(src.wholesaleProducts, { status: 'active', market: 'china' }), []);
  assert.deepStrictEqual(keysOf(src.wholesaleProducts, { status: 'active' }), ['opportunities.wholesale']);
  assert.deepStrictEqual(keysOf(src.wholesaleSellers, { approvalStatus: 'approved', sellingPaused: true }), []);
  assert.deepStrictEqual(keysOf(src.wholesaleSellers, { approvalStatus: 'pending' }), []);
  assert.deepStrictEqual(keysOf(src.yukListings, { status: 'closed' }), []);
  assert.deepStrictEqual(Object.keys(src).sort(), ['ads', 'businesses', 'shopItems', 'shopPriceDrops', 'wholesaleProducts', 'wholesaleSellers', 'yukListings']);
});

check('DP12 аралаш доира: завод — мамлакатга (тумансиз ҳам), бизнес — туманга; тумансиз туман калити ташланади', () => {
  const src = dd.SOURCES.find((s) => s.key === 'businesses');
  const t = 2000 * H;
  const g = dd.groupByHour({ businesses: [
    { createdAt: ts(t), status: 'active', category: 'manufacturing', districtId: 'gurlan' },
    { createdAt: ts(t), status: 'active', category: 'manufacturing' },
    { createdAt: ts(t), status: 'active', category: 'retail' },
  ] }, [src]);
  assert.deepStrictEqual(JSON.parse(JSON.stringify(g.hours[2000].districts)), { gurlan: { news: { businesses: 1 }, opportunities: {} } });
  assert.deepStrictEqual(g.hours[2000].national, { news: {}, opportunities: { factories: 2 } });
  assert.deepStrictEqual(g.stats.businesses, { docs: 3, counted: 2, noDistrict: 2 });
});

check('DP14 кўришлар «жами» (эга 2026-12-17): кун калити, эга бўйича гуруҳлаш, throughDay — икки марта қўшилмайди', () => {
  assert.strictEqual(dd.shiftDayKey('20261231', 1), '20270101');
  assert.strictEqual(dd.shiftDayKey('20280301', -1), '20280229');
  assert.strictEqual(dd.shiftDayKey('20261217', -1), '20261216');
  const A = '998901000001';
  const B = '998902000002';
  const g = dd.groupViewRows([
    { ownerPhone: A, day: '20261215', shopViews: 3, productViews: 1 },
    { ownerPhone: A, day: '20261216', shopViews: 2 },
    { ownerPhone: B, day: '20261216', shopViews: 0, productViews: 0 }, // 0 — ташланади
    { ownerPhone: B, day: '20261217', shopViews: 5 }, // through'дан кейин — ташланади
    { ownerPhone: '901000001', day: '20261216', shopViews: 1 }, // канон эмас
    { ownerPhone: A, day: '2026-12-16', shopViews: 1 }, // бузуқ кун
    { ownerPhone: A, day: '20261214', shopViews: -4, productViews: 1.5 }, // бузуқ сон — 0
    null,
  ], '20261216');
  assert.deepStrictEqual([...g.keys()], [A]);
  assert.deepStrictEqual(g.get(A), [{ day: '20261215', shop: 3, product: 1 }, { day: '20261216', shop: 2, product: 0 }]);
  const days = g.get(A);
  // Янги эга — ҳаммаси қўшилади.
  assert.deepStrictEqual(dd.nextViewTotal(null, days, '20261216'), { shopViews: 5, productViews: 1, throughDay: '20261216' });
  // Олдин 15-кунгача қўшилган — фақат 16-кун.
  assert.deepStrictEqual(dd.nextViewTotal({ shopViews: 100, productViews: 9, throughDay: '20261215' }, days, '20261216'),
    { shopViews: 102, productViews: 9, throughDay: '20261216' });
  // Қайта иш (узилишдан кейин) — шу кунгача қўшилган: ўзгариш йўқ.
  assert.strictEqual(dd.nextViewTotal({ shopViews: 105, productViews: 10, throughDay: '20261216' }, days, '20261216'), null);
  assert.strictEqual(dd.nextViewTotal({ throughDay: '20261220' }, days, '20261216'), null);
  // Бузуқ олдинги қиймат — 0 дан.
  assert.deepStrictEqual(dd.nextViewTotal({ shopViews: 'x', throughDay: 5 }, days, '20261216'), { shopViews: 5, productViews: 1, throughDay: '20261216' });
});

check('DP15 getMyDigest «жами» оралиғи: курсор = кеча — 0 кун; 00:00–04:17 — 1 кун; иш кечикса/курсор йўқ — null', () => {
  const today = '20261217';
  assert.deepStrictEqual(dd.viewGapDays('20261216', null, today), []);
  assert.deepStrictEqual(dd.viewGapDays('20261215', null, today), ['20261216']);
  assert.deepStrictEqual(dd.viewGapDays('20261215', '20261216', today), [], 'эга ҳужжати курсордан олдинда (узилган иш)');
  assert.deepStrictEqual(dd.viewGapDays('20261215', '20261201', today), ['20261216'], 'эски эга ҳужжати — курсор бўйича');
  assert.strictEqual(dd.viewGapDays('20261214', null, today), null, `оралиқ > ${dd.LIMITS.viewGapDays} кун`);
  assert.strictEqual(dd.viewGapDays(null, '20261216', today), null, 'курсор йўқ (иш ҳали ишламаган)');
  assert.strictEqual(dd.viewGapDays('20261217', null, today), null, 'курсор бугун/келажак — номувофиқ');
  assert.strictEqual(dd.viewGapDays('2026-12-16', null, today), null);
  assert.deepStrictEqual(dd.viewCountsOf({ shopViews: 4, productViews: -1 }), { shop: 4, product: 0 });
  assert.deepStrictEqual(dd.viewCountsOf(null), { shop: 0, product: 0 });
});

const ok = results.filter(Boolean).length;
console.log(`\n${ok} passed, ${results.length - ok} failed`);
process.exit(ok === results.length ? 0 : 1);
