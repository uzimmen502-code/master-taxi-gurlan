/**
 * «Нарх воситалари» 1-босқич (эга 2026-12-13) — sm_price_index.runPriceIndex, Firestore Emulator (ҳақиқий Admin SDK).
 * Вилоят/гуруҳ ҳужжатлари, кунлик нусха, кечаги/7 кунлик нарх, шубҳали нарх белгиси (админ қарори сақланади), қайта
 * ишга тушиш (идемпотент), эскирган гуруҳ ва тарих тозалаш, ўчирилган созлама, ҳақиқий index.js жадвал экспорти.
 *
 *   firebase emulators:exec --only firestore --project demo-sm-price-index "node test/sm_price_index_cf.test.js"
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
require('../../functions_demand/test/helpers/emulator_hooks').installEmulatorClosedTxRetry();
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-sm-price-index';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index');
const admin = require('firebase-admin');
const X = require('../sm_price_index');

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
const get = async (path) => {
  const s = await db.doc(path).get();
  return s.exists ? s.data() : null;
};
const strip = (d) => {
  if (!d) return d;
  const { computedAt, updatedAt, createdAt, ...rest } = d;
  return rest;
};
// 02:50 Тошкент (21:50 UTC олдинги кун) — тунги ишга тушиш вақти.
const at = (day) => Date.parse(`${day}T02:50:00+05:00`);
const D1 = '2026-12-14';
const D2 = '2026-12-15';
const TAX = { categories: [{ id: 'food', groups: [{ id: 'rice', unit: 'kg' }, { id: 'egg', unit: 'piece' }, { id: 'oil', unit: 'l' }] }] };
const OFFER = (x) => ({ smGroupId: 'rice', smStatus: 'active', price: 16000, stock: 50, smRegionId: 'xorazm', unit: 'kg', name: 'Гуруч',
  smPartnerKey: 'k1', ...x });
const logs = [];
const log = (f) => logs.push(f);

async function seed() {
  await clearEmulator();
  await db.doc('taxonomy/supermarket').set(TAX);
  const put = (id, x) => db.doc(`platform_products/${id}`).set(OFFER(x));
  await Promise.all([
    put('x_lazer1', { price: 16500, smVariety: { id: 'lazer' } }),
    put('x_lazer2', { price: 17000, smVariety: { id: 'lazer' } }),
    put('x_devz', { price: 18000, smVariety: { id: 'devzira' } }),
    put('x_bag', { price: 80000, unit: 'pack', packQty: 5, packUnit: 'kg' }), // 16000 / кг — энг арзон
    put('x_typo', { price: 1600 }), // медианадан 50 %дан ортиқ арзон → шубҳали
    put('x_sample', { price: 100, smSample: true }),
    put('x_oos', { price: 100, stock: 0 }),
    put('x_noregion', { price: 100, smRegionId: '' }),
    put('f_rice', { price: 15900, smRegionId: 'fargona' }),
    put('x_oil', { smGroupId: 'oil', unit: 'l', price: 9800, smBuyerPrice: 10300 }), // харидор нархи
  ]);
  // unit майдони ЙЎҚ таклиф — гуруҳ бирлиги (дона) олинади.
  const { unit, ...egg } = OFFER({ smGroupId: 'egg', price: 1350 });
  await db.doc('platform_products/x_egg').set(egg);
}

async function main() {
  await check('F1 1-кун: вилоят қаторлари — энг арзон (қоп 1 кг нархида), сон, нав қаторлари; намуна/қолдиқсиз/вилоятсиз — йўқ', async () => {
    await seed();
    const out = await X.runPriceIndex(db, admin, { nowMs: at(D1), log });
    assert.strictEqual(out.day, D1);
    assert.strictEqual(out.outliers, 1);
    assert.strictEqual(out.noRegion, 1);
    assert.strictEqual(out.regions, 2);
    const x = await get('sm_price_index/xorazm');
    assert.strictEqual(x.day, D1);
    assert.strictEqual(x.schema, 1);
    assert.strictEqual(x.lowDataBelow, 2);
    assert.ok(x.computedAt && typeof x.computedAt.toMillis === 'function');
    assert.deepStrictEqual(x.rows, [
      { g: 'egg', v: '', u: 'piece', p: 1350, n: 1, id: 'x_egg' },
      { g: 'oil', v: '', u: 'l', p: 10300, n: 1, id: 'x_oil' },
      { g: 'rice', v: '', u: 'kg', p: 16000, n: 4, id: 'x_bag' },
      { g: 'rice', v: 'devzira', u: 'kg', p: 18000, n: 1, id: 'x_devz' },
      { g: 'rice', v: 'lazer', u: 'kg', p: 16500, n: 2, id: 'x_lazer1' },
    ]);
    assert.deepStrictEqual((await get('sm_price_index/fargona')).rows, [{ g: 'rice', v: '', u: 'kg', p: 15900, n: 1, id: 'f_rice' }]);
  });

  await check('F2 гуруҳ ҳужжати — вилоятлар бўйича (битта ўқиш); кунлик нусха — id ва p1/p7 сиз', async () => {
    const g = await get('sm_price_index_groups/rice');
    assert.deepStrictEqual(g.rows, [
      { r: 'fargona', v: '', u: 'kg', p: 15900, n: 1, id: 'f_rice' },
      { r: 'xorazm', v: '', u: 'kg', p: 16000, n: 4, id: 'x_bag' },
      { r: 'xorazm', v: 'devzira', u: 'kg', p: 18000, n: 1, id: 'x_devz' },
      { r: 'xorazm', v: 'lazer', u: 'kg', p: 16500, n: 2, id: 'x_lazer1' },
    ]);
    const d = await get(`sm_price_index/xorazm/days/${D1}`);
    assert.strictEqual(d.day, D1);
    assert.deepStrictEqual(d.rows[2], { g: 'rice', v: '', u: 'kg', p: 16000, n: 4 });
  });

  await check('F3 шубҳали нарх: sm_price_flags — open, firstDay, медиана; таклиф ҳужжатига ТЕГИЛМАЙДИ (каталог белгиси ошмайди)', async () => {
    const f = await get('sm_price_flags/x_typo');
    assert.deepStrictEqual(strip(f), { productId: 'x_typo', groupId: 'rice', regionId: 'xorazm', unit: 'kg', varietyId: '', price: 1600,
      offerPrice: 1600, medianX2: 33000, offers: 5, outlierPct: 50, active: true, lastDay: D1, status: 'open', firstDay: D1, episodeDay: D1 });
    // Медиана (1600, 16000, 16500, 17000, 18000) = 16500 → 2× = 33000; чегара 8250 > 1600.
    const p = await get('platform_products/x_typo');
    assert.deepStrictEqual(Object.keys(p).sort(), Object.keys(OFFER({ price: 1600 })).sort());
  });

  await check('F4 идемпотент: шу кун қайта ишга тушса — натижа айнан бир хил, белги қайта яратилмайди (firstDay ўзгармайди)', async () => {
    const before = await Promise.all(['sm_price_index/xorazm', 'sm_price_index_groups/rice', `sm_price_index/xorazm/days/${D1}`].map(get));
    await X.runPriceIndex(db, admin, { nowMs: at(D1) + 3600000, log });
    const after = await Promise.all(['sm_price_index/xorazm', 'sm_price_index_groups/rice', `sm_price_index/xorazm/days/${D1}`].map(get));
    assert.deepStrictEqual(after.map(strip), before.map(strip));
    const f = await get('sm_price_flags/x_typo');
    assert.strictEqual(f.firstDay, D1);
    assert.strictEqual((await db.collection('sm_price_flags').get()).size, 1);
  });

  await check('F5 2-кун: кечаги нарх (p1); админ қарори (status) сақланади; тузатилган нарх — белги active:false (тарих ўчмайди)', async () => {
    await db.doc('sm_price_flags/x_typo').update({ status: 'ok', reviewedBy: '998909990001' });
    await db.doc('platform_products/x_lazer1').update({ price: 15500 }); // арзонлашди
    await X.runPriceIndex(db, admin, { nowMs: at(D2), log });
    let f = await get('sm_price_flags/x_typo');
    assert.strictEqual(f.status, 'ok');
    assert.strictEqual(f.reviewedBy, '998909990001');
    assert.strictEqual(f.lastDay, D2);
    assert.strictEqual(f.active, true);
    const x = await get('sm_price_index/xorazm');
    assert.deepStrictEqual(x.rows.find((r) => r.g === 'rice' && r.v === ''), { g: 'rice', v: '', u: 'kg', p: 15500, n: 4, id: 'x_lazer1', p1: 16000 });
    assert.deepStrictEqual(x.rows.find((r) => r.v === 'lazer'), { g: 'rice', v: 'lazer', u: 'kg', p: 15500, n: 2, id: 'x_lazer1', p1: 16500 });
    // Хато нарх тузатилди → эртасига белги active:false, clearedDay; ҳужжат ўчмайди.
    await db.doc('platform_products/x_typo').update({ price: 16200 });
    await X.runPriceIndex(db, admin, { nowMs: at('2026-12-16'), log });
    f = await get('sm_price_flags/x_typo');
    assert.strictEqual(f.active, false);
    assert.strictEqual(f.clearedDay, '2026-12-16');
    assert.strictEqual(f.status, 'ok');
  });

  await check('F6 7 кун олдинги нарх (p7) — тарихдан; эски кунлик нусха (historyDays) ўчирилади', async () => {
    await seed();
    const ref = db.collection('sm_price_index').doc('xorazm').collection('days');
    // Тарих фақат шу ҳисоб қоидаси (версия + outlierPct) билан ёзилган кундан олинади (K1 / F13).
    await ref.doc('2026-12-07').set({ day: '2026-12-07', rule: X.ruleKeyOf(X.configOf(null)), rows: [{ g: 'rice', v: '', u: 'kg', p: 17500, n: 3 }] });
    await ref.doc('2026-11-13').set({ day: '2026-11-13', rows: [] }); // 31 кун олдин → ўчади
    await ref.doc('2026-11-14').set({ day: '2026-11-14', rows: [] }); // айнан 30 кун → қолади
    await X.runPriceIndex(db, admin, { nowMs: at(D1), log });
    const x = await get('sm_price_index/xorazm');
    assert.strictEqual(x.rows.find((r) => r.g === 'rice' && r.v === '').p7, 17500);
    assert.strictEqual((await ref.doc('2026-11-13').get()).exists, false);
    assert.strictEqual((await ref.doc('2026-11-14').get()).exists, true);
  });

  await check('F7 таклифи қолмаган гуруҳ ҳужжати ўчирилади; таклифи қолмаган вилоят — бўш қатор (эскирган нарх кўринмайди)', async () => {
    await db.doc('platform_products/f_rice').update({ smStatus: 'hidden' });
    await db.doc('platform_products/x_oil').delete();
    await X.runPriceIndex(db, admin, { nowMs: at(D2), log });
    assert.strictEqual(await get('sm_price_index_groups/oil'), null);
    const f = await get('sm_price_index/fargona');
    assert.deepStrictEqual(f.rows, []);
    assert.strictEqual(f.day, D2);
    assert.deepStrictEqual((await get('sm_price_index_groups/rice')).rows.map((r) => r.r), ['xorazm', 'xorazm', 'xorazm']);
  });

  await check('F8 созлама: enabled:false — ҳеч нарса ёзилмайди; нотўғри чегара — 50 % + лог SM_PRICE_INDEX_CONFIG_INVALID', async () => {
    await seed();
    await db.doc('settings/sm_price_index').set({ enabled: false });
    const off = await X.runPriceIndex(db, admin, { nowMs: at(D1), log });
    assert.deepStrictEqual(off, { day: D1, skipped: 'disabled' });
    assert.strictEqual((await db.collection('sm_price_index').get()).size, 0);
    logs.length = 0;
    await db.doc('settings/sm_price_index').set({ outlierPct: 'fifty', lowDataBelow: 3 });
    const on = await X.runPriceIndex(db, admin, { nowMs: at(D1), log });
    assert.strictEqual(on.flags, 1);
    assert.strictEqual((await get('sm_price_index/xorazm')).lowDataBelow, 3);
    assert.deepStrictEqual(logs.map((l) => l.errorCode), ['SM_PRICE_INDEX_CONFIG_INVALID']);
    assert.deepStrictEqual(logs[0].fields, ['outlierPct']);
  });

  await check('F9 ҳақиқий index.js экспорти: smPriceIndexNightly — 02:50 Asia/Tashkent, maxInstances 1; ишга туширилса ёзади', async () => {
    const t = fns.smPriceIndexNightly.__trigger;
    assert.deepStrictEqual(t.schedule, { schedule: '50 2 * * *', timeZone: 'Asia/Tashkent' });
    assert.strictEqual(t.maxInstances, 1);
    await seed();
    await fns.smPriceIndexNightly.run({}, {});
    const x = await get('sm_price_index/xorazm');
    assert.ok(Array.isArray(x.rows) && x.rows.length === 5);
  });

  // ── Текширув тузатишлари (2026-12-14) ──
  const fresh = async (offers) => {
    await clearEmulator();
    await db.doc('taxonomy/supermarket').set(TAX);
    await Promise.all(Object.entries(offers).map(([id, x]) => db.doc(`platform_products/${id}`).set(OFFER(x))));
  };
  const D3 = '2026-12-16';

  await check('F10 якка қолган шубҳали нарх: белги ОЧИҚ, индексга кирмайди (сохта «▼93 %» йўқ); қўшни қайтса — қайта баҳоланади', async () => {
    // Регрессия (server-index-1): аввал 2-кун белги active:false бўлиб, қатор {p:1000, p1:16000} ёзиларди.
    await fresh({ t_typo: { price: 1000 }, t_b: { price: 16000 }, t_c: { price: 16500 } });
    await X.runPriceIndex(db, admin, { nowMs: at(D1), log });
    assert.strictEqual((await get('sm_price_flags/t_typo')).active, true);
    await Promise.all(['t_b', 't_c'].map((id) => db.doc(`platform_products/${id}`).update({ smStatus: 'out_of_stock' })));
    const out2 = await X.runPriceIndex(db, admin, { nowMs: at(D2), log });
    assert.strictEqual(out2.held, 1);
    let f = await get('sm_price_flags/t_typo');
    assert.strictEqual(f.active, true);
    assert.strictEqual(f.clearedDay, undefined);
    assert.strictEqual(f.lastDay, D1); // баҳоланмади — кузатув майдонлари ўзгармайди
    assert.deepStrictEqual((await get('sm_price_index/xorazm')).rows, []);
    assert.strictEqual(await get('sm_price_index_groups/rice'), null);
    // 3-кун: қўшни қайтди, хато нарх ўзгармаган — яна шубҳали; индексда қўшни нархи (кечаги бўш — p1 йўқ).
    await db.doc('platform_products/t_b').update({ smStatus: 'active' });
    await X.runPriceIndex(db, admin, { nowMs: at(D3), log });
    f = await get('sm_price_flags/t_typo');
    assert.deepStrictEqual([f.active, f.firstDay, f.lastDay, f.clearedDay], [true, D1, D3, undefined]);
    assert.deepStrictEqual((await get('sm_price_index/xorazm')).rows, [{ g: 'rice', v: '', u: 'kg', p: 16000, n: 1, id: 't_b' }]);
  });

  await check('F11 белги: таклиф ўчирилса (ҳужжат йўқ / smDeleted) — ёпилади (gone); сотувдан чиқса — очиқ қолади', async () => {
    await fresh({ t1: { price: 1000 }, t2: { price: 1200 }, t3: { price: 1300 }, b: { price: 16000 }, c: { price: 16500 }, d: { price: 17000 } });
    // Медиана (1000, 1200, 1300, 16000, 16500, 17000) = 8650 → чегара 4325 → учаласи шубҳали.
    const out1 = await X.runPriceIndex(db, admin, { nowMs: at(D1), log });
    assert.strictEqual(out1.flags, 3);
    await db.doc('platform_products/t1').delete();
    await db.doc('platform_products/t2').update({ smDeleted: true, smStatus: 'hidden' });
    await db.doc('platform_products/t3').update({ smStatus: 'hidden' });
    const out2 = await X.runPriceIndex(db, admin, { nowMs: at(D2), log });
    assert.deepStrictEqual([out2.cleared, out2.flags], [2, 0]);
    for (const id of ['t1', 't2']) {
      const f = await get(`sm_price_flags/${id}`);
      assert.deepStrictEqual([f.active, f.clearedDay, f.clearReason, f.status], [false, D2, 'gone', 'open'], id);
    }
    const f3 = await get('sm_price_flags/t3');
    assert.deepStrictEqual([f3.active, f3.clearedDay, f3.lastDay], [true, undefined, D1]);
  });

  await check('F12 тузатилиб ёпилган белги қайта шубҳали бўлса — янги давр: episodeDay, clearedDay/clearReason ўчади, firstDay сақланади', async () => {
    await fresh({ t_typo: { price: 1000 }, t_b: { price: 16000 }, t_c: { price: 16500 } });
    await X.runPriceIndex(db, admin, { nowMs: at(D1), log });
    await db.doc('platform_products/t_typo').update({ price: 16200 });
    await X.runPriceIndex(db, admin, { nowMs: at(D2), log });
    let f = await get('sm_price_flags/t_typo');
    assert.deepStrictEqual([f.active, f.clearedDay, f.clearReason], [false, D2, 'normal']);
    await db.doc('platform_products/t_typo').update({ price: 1000 });
    await X.runPriceIndex(db, admin, { nowMs: at(D3), log });
    f = await get('sm_price_flags/t_typo');
    assert.deepStrictEqual([f.active, f.firstDay, f.episodeDay, f.lastDay, f.clearedDay, f.clearReason, f.status],
      [true, D1, D3, D3, undefined, undefined, 'open']);
  });

  await check('F13 outlierPct ўзгарса — эртасига p1 ЙЎҚ (бошқа қоида билан солиштирилмайди, сохта ▼ йўқ); кейинги кун — бор', async () => {
    // Регрессия (критик 3): (5000, 9000, 10000, 11000): 30 % да 5000 чиқарилади (энг арзон 9000), 50 % да киради —
    // аввал эртасига {p:5000, p1:9000} → «▼44 %» нарх ўзгармасдан.
    await fresh({ a: { price: 5000 }, b: { price: 9000 }, c: { price: 10000 }, d: { price: 11000 } });
    await db.doc('settings/sm_price_index').set({ outlierPct: 30 });
    await X.runPriceIndex(db, admin, { nowMs: at(D1), log });
    const x1 = await get('sm_price_index/xorazm');
    assert.deepStrictEqual([x1.rows[0].p, x1.rule], [9000, X.ruleKeyOf(X.configOf({ outlierPct: 30 }))]);
    assert.strictEqual((await get(`sm_price_index/xorazm/days/${D1}`)).rule, x1.rule);
    await db.doc('settings/sm_price_index').set({ outlierPct: 50 });
    await X.runPriceIndex(db, admin, { nowMs: at(D2), log });
    assert.deepStrictEqual((await get('sm_price_index/xorazm')).rows, [{ g: 'rice', v: '', u: 'kg', p: 5000, n: 4, id: 'a' }]);
    await X.runPriceIndex(db, admin, { nowMs: at(D3), log });
    assert.deepStrictEqual((await get('sm_price_index/xorazm')).rows, [{ g: 'rice', v: '', u: 'kg', p: 5000, n: 4, id: 'a', p1: 5000 }]);
  });

  await check('F14 деҳқон созламаси ўқилади: stage internal — шартномали таклиф йўқ; public — бор; бузуқ созлама — оддий таклиф', async () => {
    const seller = { type: 'farmer', farmName: 'Хўжалик', regionId: 'xorazm', districtId: 'gurlan', contract: true, contractUntil: '' };
    await fresh({ shop: { price: 16000 }, farm: { price: 12000, smPartnerKey: 'p_farm', smSeller: seller } });
    const fs = { stage: 'internal', testerIds: [], groupIds: ['rice'], feeBps: 1000, priceGraceMin: 30, prepHours: 24, version: 2 };
    await db.doc('settings/sm_farmer_direct').set(fs);
    const out = await X.runPriceIndex(db, admin, { nowMs: at(D1), log });
    assert.strictEqual(out.farmerClosed, 1);
    assert.deepStrictEqual((await get('sm_price_index/xorazm')).rows, [{ g: 'rice', v: '', u: 'kg', p: 16000, n: 1, id: 'shop' }]);
    await db.doc('settings/sm_farmer_direct').set({ ...fs, stage: 'public' });
    await X.runPriceIndex(db, admin, { nowMs: at(D1), log });
    assert.deepStrictEqual((await get('sm_price_index/xorazm')).rows, [{ g: 'rice', v: '', u: 'kg', p: 12000, n: 2, id: 'farm' }]);
    await db.doc('settings/sm_farmer_direct').set({ ...fs, stage: 'bogus' });
    const bad = await X.runPriceIndex(db, admin, { nowMs: at(D1), log });
    assert.strictEqual(bad.farmerClosed, 0);
    assert.strictEqual((await get('sm_price_index/xorazm')).rows[0].id, 'farm');
  });

  await check('F15 каталог иловадаги 2000 чегарасидан ошса — огоҳлантириш логи (илова кўрмайдиган гуруҳлар бўлиши мумкин)', async () => {
    await fresh({ live: { price: 16000 } });
    const many = async (from, to) => {
      for (let i = from; i < to; i += 450) {
        const b = db.batch();
        for (let j = i; j < Math.min(to, i + 450); j += 1) b.set(db.doc(`platform_products/h${String(j).padStart(5, '0')}`), OFFER({ smStatus: 'hidden' }));
        await b.commit();
      }
    };
    await many(0, X.APP_CATALOG_LIMIT - 1); // жами айнан 2000 — огоҳлантириш йўқ
    logs.length = 0;
    const atLimit = await X.runPriceIndex(db, admin, { nowMs: at(D1), log });
    assert.strictEqual(atLimit.catalogDocs, X.APP_CATALOG_LIMIT);
    assert.deepStrictEqual(logs.filter((l) => l.errorCode === 'SM_PRICE_INDEX_CATALOG_OVER_APP_LIMIT'), []);
    await many(X.APP_CATALOG_LIMIT - 1, X.APP_CATALOG_LIMIT);
    const over = await X.runPriceIndex(db, admin, { nowMs: at(D1), log });
    assert.strictEqual(over.catalogDocs, X.APP_CATALOG_LIMIT + 1);
    const w = logs.filter((l) => l.errorCode === 'SM_PRICE_INDEX_CATALOG_OVER_APP_LIMIT');
    assert.deepStrictEqual(w.map((l) => [l.docs, l.limit]), [[X.APP_CATALOG_LIMIT + 1, X.APP_CATALOG_LIMIT]]);
    assert.deepStrictEqual((await get('sm_price_index/xorazm')).rows, [{ g: 'rice', v: '', u: 'kg', p: 16000, n: 1, id: 'live' }]);
  });

  const ok = results.filter(Boolean).length;
  console.log(`\n${ok} passed, ${results.length - ok} failed`);
  process.exit(ok === results.length ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
