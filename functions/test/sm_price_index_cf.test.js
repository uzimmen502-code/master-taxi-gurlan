/**
 * «Нарх воситалари» 1-босқич (эга 2026-12-13) — sm_price_index.runPriceIndex, Firestore Emulator (ҳақиқий Admin SDK).
 * Вилоят/гуруҳ ҳужжатлари, кунлик нусха, кечаги/7 кунлик нарх, шубҳали нарх белгиси (админ қарори сақланади), қайта
 * ишга тушиш (идемпотент), эскирган гуруҳ ва тарих тозалаш, ўчирилган созлама, ҳақиқий index.js жадвал экспорти.
 * Эга қарорлари 2026-12-14 (F23–F29): медиана сотувчи бўйича, нав тўплами, гуруҳнинг ягона бирлиги, фақат модул очиқ
 * вилоятлар, чиқарилган гуруҳлар, админ қарори ва белги тарихи, янги созламалар ва ҳисоб қоидаси калити.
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
const sm = require('../supermarket');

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
// Ҳар таклиф — АЛОҲИДА сотувчи (smPartnerKey `k_<id>`), бошқача берилмаса: эга 2026-12-14 (1-савол) медиана сотувчи
// бўйича ва камида 2 сотувчи шарти билан. Аввал ҳаммаси 'k1' эди — энди бу битта сотувчи, текширув умуман йўқ бўларди.
const OFFER = (id, x) => ({ smGroupId: 'rice', smStatus: 'active', price: 16000, stock: 50, smRegionId: 'xorazm', unit: 'kg', name: 'Гуруч',
  smPartnerKey: `k_${id}`, ...x });
const logs = [];
const log = (f) => logs.push(f);

async function seed() {
  await clearEmulator();
  await db.doc('taxonomy/supermarket').set(TAX);
  const put = (id, x) => db.doc(`platform_products/${id}`).set(OFFER(id, x));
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
  const { unit, ...egg } = OFFER('x_egg', { smGroupId: 'egg', price: 1350 });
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
    assert.strictEqual(x.minSellers, 2); // SRV-Q1-LOWDATA: илова `s < minSellers` ни кўриши учун (PROPOSED)
    assert.ok(x.computedAt && typeof x.computedAt.toMillis === 'function');
    assert.deepStrictEqual(x.rows, [
      { g: 'egg', v: '', u: 'piece', p: 1350, n: 1, s: 1, id: 'x_egg' },
      { g: 'oil', v: '', u: 'l', p: 10300, n: 1, s: 1, id: 'x_oil' },
      { g: 'rice', v: '', u: 'kg', p: 16000, n: 4, s: 4, id: 'x_bag' },
      { g: 'rice', v: 'devzira', u: 'kg', p: 18000, n: 1, s: 1, id: 'x_devz' },
      { g: 'rice', v: 'lazer', u: 'kg', p: 16500, n: 2, s: 2, id: 'x_lazer1' },
    ]);
    assert.deepStrictEqual((await get('sm_price_index/fargona')).rows, [{ g: 'rice', v: '', u: 'kg', p: 15900, n: 1, s: 1, id: 'f_rice' }]);
  });

  await check('F2 гуруҳ ҳужжати — вилоятлар бўйича (битта ўқиш); кунлик нусха — id ва p1/p7 сиз', async () => {
    const g = await get('sm_price_index_groups/rice');
    assert.deepStrictEqual(g.rows, [
      { r: 'fargona', v: '', u: 'kg', p: 15900, n: 1, s: 1, id: 'f_rice' },
      { r: 'xorazm', v: '', u: 'kg', p: 16000, n: 4, s: 4, id: 'x_bag' },
      { r: 'xorazm', v: 'devzira', u: 'kg', p: 18000, n: 1, s: 1, id: 'x_devz' },
      { r: 'xorazm', v: 'lazer', u: 'kg', p: 16500, n: 2, s: 2, id: 'x_lazer1' },
    ]);
    const d = await get(`sm_price_index/xorazm/days/${D1}`);
    assert.strictEqual(d.day, D1);
    assert.deepStrictEqual(d.rows[2], { g: 'rice', v: '', u: 'kg', p: 16000, n: 4 });
  });

  await check('F3 шубҳали нарх: sm_price_flags — open, firstDay, медиана; таклиф ҳужжатига ТЕГИЛМАЙДИ (каталог белгиси ошмайди)', async () => {
    const f = await get('sm_price_flags/x_typo');
    // 2026-12-14: sellers/basis (1- ва 5-савол) ва history (8-савол) қўшилди.
    assert.deepStrictEqual(strip(f), { productId: 'x_typo', groupId: 'rice', regionId: 'xorazm', unit: 'kg', varietyId: '', price: 1600,
      offerPrice: 1600, medianX2: 33000, offers: 5, sellers: 5, basis: 'group', outlierPct: 50, active: true, lastDay: D1, status: 'open',
      firstDay: D1, episodeDay: D1, history: [{ day: D1, event: 'flagged', price: 1600 }] });
    // Медиана (1600, 16000, 16500, 17000, 18000) = 16500 → 2× = 33000; чегара 8250 > 1600.
    const p = await get('platform_products/x_typo');
    assert.deepStrictEqual(Object.keys(p).sort(), Object.keys(OFFER('x_typo', { price: 1600 })).sort());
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
    assert.deepStrictEqual(x.rows.find((r) => r.g === 'rice' && r.v === ''), { g: 'rice', v: '', u: 'kg', p: 15500, n: 4, s: 4, id: 'x_lazer1', p1: 16000 });
    assert.deepStrictEqual(x.rows.find((r) => r.v === 'lazer'), { g: 'rice', v: 'lazer', u: 'kg', p: 15500, n: 2, s: 2, id: 'x_lazer1', p1: 16500 });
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
    // config/module_defaults йўқ (3-савол) — фильтрсиз ҳисоб, огоҳлантириш логи.
    assert.deepStrictEqual(logs.map((l) => l.errorCode), ['SM_PRICE_INDEX_CONFIG_INVALID', 'SM_PRICE_INDEX_MODULE_CONFIG_MISSING']);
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
    await Promise.all(Object.entries(offers).map(([id, x]) => db.doc(`platform_products/${id}`).set(OFFER(id, x))));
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
    assert.deepStrictEqual((await get('sm_price_index/xorazm')).rows, [{ g: 'rice', v: '', u: 'kg', p: 16000, n: 1, s: 1, id: 't_b' }]);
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
    assert.deepStrictEqual((await get('sm_price_index/xorazm')).rows, [{ g: 'rice', v: '', u: 'kg', p: 5000, n: 4, s: 4, id: 'a' }]);
    await X.runPriceIndex(db, admin, { nowMs: at(D3), log });
    assert.deepStrictEqual((await get('sm_price_index/xorazm')).rows, [{ g: 'rice', v: '', u: 'kg', p: 5000, n: 4, s: 4, id: 'a', p1: 5000 }]);
  });

  await check('F14 деҳқон: шартнома жонли ўқилади (sm_farmer_contracts → contractActive): internal — кучдаги шартномали таклиф йўқ; public — бор; бузуқ созлама — оддий; signedAt келажакда — шу кундан ёпиқ', async () => {
    // SRV-FARMER-1 (2026-12-14): аввал таклифдаги smSeller нусхаси ишлатиларди — у ёзилган пайтда ҳисобланади, signedAt
    // келажакда бўлса contract:false бўлиб қолади, сервер эса шу кундан FARMER_DIRECT_CLOSED билан рад этади.
    const sellerId = 'farmer_uid_1';
    const key = sm.partnerKeyOf(sellerId);
    const stale = { type: 'farmer', farmName: 'Хўжалик', regionId: 'xorazm', districtId: 'gurlan', contract: false, contractUntil: '' };
    await fresh({ shop: { price: 16000 }, farm: { price: 12000, smPartnerKey: key, smSeller: stale } });
    await db.doc(`sm_farmer_contracts/${sellerId}`).set({ status: 'active', signedAt: D2, validUntil: '', farmName: 'Хўжалик', partnerKey: key });
    await db.doc('sm_farmer_contracts/other_uid').set({ status: 'active', signedAt: D1, validUntil: '' }); // бошқа сотувчи — таъсирсиз
    const fs = { stage: 'internal', testerIds: [], groupIds: ['rice'], feeBps: 1000, priceGraceMin: 30, prepHours: 24, version: 2 };
    await db.doc('settings/sm_farmer_direct').set(fs);
    // D1: шартнома ҳали кучда эмас (signedAt D2) — сервер оддий таклиф деб сотади: индексда, энг арзон.
    let out = await X.runPriceIndex(db, admin, { nowMs: at(D1), log });
    assert.strictEqual(out.farmerClosed, 0);
    assert.deepStrictEqual((await get('sm_price_index/xorazm')).rows, [{ g: 'rice', v: '', u: 'kg', p: 12000, n: 2, s: 2, id: 'farm' }]);
    // D2: шартнома кучга кирди (нусха эса эски — contract:false) — оддий харидорга ёпиқ: индексда йўқ.
    out = await X.runPriceIndex(db, admin, { nowMs: at(D2), log });
    assert.strictEqual(out.farmerClosed, 1);
    assert.deepStrictEqual((await get('sm_price_index/xorazm')).rows, [{ g: 'rice', v: '', u: 'kg', p: 16000, n: 1, s: 1, id: 'shop', p1: 12000 }]);
    // public — ҳамма учун очиқ.
    await db.doc('settings/sm_farmer_direct').set({ ...fs, stage: 'public' });
    out = await X.runPriceIndex(db, admin, { nowMs: at(D2), log });
    assert.strictEqual(out.farmerClosed, 0);
    assert.strictEqual((await get('sm_price_index/xorazm')).rows[0].id, 'farm');
    // Бузуқ созлама — деҳқон режими йўқ (сервер ҳам оддий деб сотади).
    await db.doc('settings/sm_farmer_direct').set({ ...fs, stage: 'bogus' });
    out = await X.runPriceIndex(db, admin, { nowMs: at(D2), log });
    assert.strictEqual(out.farmerClosed, 0);
    // Шартнома тўхтатилган — оддий таклиф (эга 2026-12-07 «гуруч ҳам оддий маҳсулот»).
    await db.doc('settings/sm_farmer_direct').set(fs);
    await db.doc(`sm_farmer_contracts/${sellerId}`).update({ status: 'suspended' });
    out = await X.runPriceIndex(db, admin, { nowMs: at(D2), log });
    assert.strictEqual(out.farmerClosed, 0);
    assert.strictEqual((await get('sm_price_index/xorazm')).rows[0].id, 'farm');
  });
  await check('F15 каталог иловадаги 2000 чегарасидан ошса — огоҳлантириш логи (илова кўрмайдиган гуруҳлар бўлиши мумкин)', async () => {
    await fresh({ live: { price: 16000 } });
    const many = async (from, to) => {
      for (let i = from; i < to; i += 450) {
        const b = db.batch();
        for (let j = i; j < Math.min(to, i + 450); j += 1) b.set(db.doc(`platform_products/h${String(j).padStart(5, '0')}`), OFFER(`h${j}`, { smStatus: 'hidden' }));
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
    assert.deepStrictEqual((await get('sm_price_index/xorazm')).rows, [{ g: 'rice', v: '', u: 'kg', p: 16000, n: 1, s: 1, id: 'live' }]);
  });

  await check('F16 ёлғиз қолган белгили таклиф нархи тузатилса — белги қўйилган кундаги медианага солиштирилади: индексга қайтади, белги ёпилади (normal)', async () => {
    // Регрессия (SRV-HELD-1, 2026-12-14): f2297120 да бундай таклиф ҳар кеча ушланарди — вилоятда қатор йўқ, белги абадий
    // очиқ (sm_price_flags'ни бошқа ҳеч ким ёзмайди). Хато нарх ўзгармаса — F10 (ушланади).
    await fresh({ t_typo: { price: 1000 }, t_b: { price: 16000 }, t_c: { price: 16500 } });
    await X.runPriceIndex(db, admin, { nowMs: at(D1), log });
    const f1 = await get('sm_price_flags/t_typo');
    assert.deepStrictEqual([f1.active, f1.medianX2, f1.unit, f1.groupId, f1.regionId], [true, 32000, 'kg', 'rice', 'xorazm']);
    await Promise.all(['t_b', 't_c'].map((id) => db.doc(`platform_products/${id}`).update({ smStatus: 'out_of_stock' })));
    await db.doc('platform_products/t_typo').update({ price: 16200 });
    const out2 = await X.runPriceIndex(db, admin, { nowMs: at(D2), log });
    assert.deepStrictEqual([out2.held, out2.outliers, out2.cleared], [0, 0, 1]);
    const f = await get('sm_price_flags/t_typo');
    assert.deepStrictEqual([f.active, f.clearedDay, f.clearReason, f.firstDay], [false, D2, 'normal', D1]);
    assert.deepStrictEqual((await get('sm_price_index/xorazm')).rows, [{ g: 'rice', v: '', u: 'kg', p: 16200, n: 1, s: 1, id: 't_typo', p1: 16000 }]);
    assert.deepStrictEqual((await get('sm_price_index_groups/rice')).rows, [{ r: 'xorazm', v: '', u: 'kg', p: 16200, n: 1, s: 1, id: 't_typo' }]);
  });

  await check('F17 буюртма қилиб бўладиган қолдиқ — ҳақиқий select() орқали: qtyStep ва smMinQty ўқилади (SRV-TEST-1)', async () => {
    // Соф I6 тўлиқ маълумот билан ишлайди; бу тест PRODUCT_FIELDS орқали ўқишни текширади (майдон рўйхатдан тушса — йиқилади).
    await fresh({
      half: { price: 12000, stock: 0.5, qtyStep: 1 }, // 0.5 < 1 — йўқ
      minq: { price: 11000, stock: 3, smMinQty: 5 }, // ҳамкор (OFFER smPartnerKey): минимум 5 > 3 — йўқ
      fine: { price: 13500, stock: 0.5, qtyStep: 0.5 }, // қадам 0.5 — бор, энг арзон
      plain: { price: 14000 },
    });
    const out = await X.runPriceIndex(db, admin, { nowMs: at(D1), log });
    assert.strictEqual(out.sellable, 2);
    assert.deepStrictEqual((await get('sm_price_index/xorazm')).rows, [{ g: 'rice', v: '', u: 'kg', p: 13500, n: 2, s: 2, id: 'fine' }]);
  });

  await check('F18 белгилилар ячейкаси: шу кун қайта ишга тушса натижа айнан бир хил, эртасига нарх ўзгармаса сохта «▼» йўқ (SRV-HELD-2)', async () => {
    // Регрессия (SRV-HELD-2, 2026-12-14): f7dbb5e9 да 2-кун 1-ишда қатор {a 6000, n 1} эди, a нинг белгиси ёпиларди;
    // 2-ишда (ўша кун, нарх ўзгармаган) a «белгисиз» бўлиб, b жорий медиана билан қайта баҳоланар — қатор {b 4000, n 2},
    // b белгиси ёпиларди; эртасига эса сохта «▼33 %» (p1 6000). Энди биринчи ишдаёқ кейингиси берадиган натижа.
    await fresh({ a: { price: 4000 }, b: { price: 4000 }, c: { price: 10000 }, d: { price: 10000 }, e: { price: 10000 } });
    await X.runPriceIndex(db, admin, { nowMs: at(D1), log });
    for (const id of ['a', 'b']) {
      const f = await get(`sm_price_flags/${id}`);
      assert.deepStrictEqual([f.active, f.medianX2], [true, 20000], id);
    }
    await Promise.all(['c', 'd', 'e'].map((id) => db.doc(`platform_products/${id}`).update({ smStatus: 'out_of_stock' })));
    await db.doc('platform_products/a').update({ price: 6000 });
    const paths = ['sm_price_index/xorazm', 'sm_price_index_groups/rice', `sm_price_index/xorazm/days/${D2}`, 'sm_price_flags/a', 'sm_price_flags/b'];
    const snapshot = async () => (await Promise.all(paths.map(get))).map(strip);
    await X.runPriceIndex(db, admin, { nowMs: at(D2), log });
    const first = await snapshot();
    assert.deepStrictEqual(first[0].rows, [{ g: 'rice', v: '', u: 'kg', p: 4000, n: 2, s: 2, id: 'b', p1: 10000 }]);
    for (const f of first.slice(3)) assert.deepStrictEqual([f.active, f.clearedDay, f.clearReason], [false, D2, 'normal']);
    await X.runPriceIndex(db, admin, { nowMs: at(D2) + 3600000, log });
    assert.deepStrictEqual(await snapshot(), first);
    await X.runPriceIndex(db, admin, { nowMs: at(D3), log });
    assert.deepStrictEqual((await get('sm_price_index/xorazm')).rows, [{ g: 'rice', v: '', u: 'kg', p: 4000, n: 2, s: 2, id: 'b', p1: 4000 }]);
  });

  await check('F19 иш ёзишлар орасида узилса (ҳар қандай нуқтада) — кейинги иш тўлиқ иш натижасига келади (SRV-HELD-3)', async () => {
    // Регрессия (SRV-HELD-3, 2026-12-14): b37f5307 да x белгисининг қайта ёзилиши (янги асос 4000) y/z белгиларини
    // ёпишдан ('normal') олдин навбатда эди. Улар орасида узилса (вақт тугаши, тармоқ; жадвал қайта уринмайди) кейинги
    // ишда x ҳам, y/z ҳам ўз асосига кўра шубҳали — ячейка доимий ушланади, вилоятда гуруч қатори йўқ. Ҳақиқий пачка
    // атомар; бу тест ундан ҳам майдароқ — ҳар бир ёзишдан кейин узади.
    const scenario = async () => {
      // D1: y, z белгиланади (медиана 5000, асос 10000). D2: y, z сотувда йўқ; x=100 янги — белги (медиана 1000, асос
      // 2000). D3: бошқалар чиқди, y, z қайтди (2000), x тузатилди (600) — ячейка тўлиқ белгили, x ўз асосига кўра нормал.
      await fresh({ y: { price: 2000 }, z: { price: 2000 }, u1: { price: 5000 }, u2: { price: 5000 }, u3: { price: 5000 } });
      await X.runPriceIndex(db, admin, { nowMs: at(D1), log });
      const upd = (ids, x) => Promise.all(ids.map((id) => db.doc(`platform_products/${id}`).update(x)));
      await upd(['y', 'z'], { smStatus: 'out_of_stock' });
      await upd(['u1', 'u2', 'u3'], { price: 1000 });
      await db.doc('platform_products/x').set(OFFER('x', { price: 100 }));
      await X.runPriceIndex(db, admin, { nowMs: at(D2), log });
      await upd(['u1', 'u2', 'u3'], { smStatus: 'out_of_stock' });
      await upd(['y', 'z'], { smStatus: 'active' });
      await upd(['x'], { price: 600 });
    };
    const state = async () => {
      const flags = {};
      for (const id of ['x', 'y', 'z']) {
        const f = await get(`sm_price_flags/${id}`);
        flags[id] = [f.active, f.medianX2, f.clearReason || null];
      }
      const g = await get('sm_price_index_groups/rice');
      return { rows: (await get('sm_price_index/xorazm')).rows, groups: g ? g.rows : null, flags };
    };
    // Ҳақиқий db, лекин ёзишлар бирма-бир ва k тасидан кейин узилади.
    const cutAfter = (k) => {
      let left = k;
      return new Proxy(db, {
        get(target, prop) {
          if (prop !== 'batch') {
            const v = Reflect.get(target, prop, target);
            return typeof v === 'function' ? v.bind(target) : v;
          }
          return () => {
            const ops = [];
            const b = {
              set: (ref, data, opts) => { ops.push(() => (opts ? ref.set(data, opts) : ref.set(data))); return b; },
              delete: (ref) => { ops.push(() => ref.delete()); return b; },
              commit: async () => {
                for (const op of ops) {
                  if (left <= 0) throw new Error('INJECTED_CUT');
                  left -= 1;
                  await op();
                }
              },
            };
            return b;
          };
        },
      });
    };
    await scenario();
    const full = await X.runPriceIndex(db, admin, { nowMs: at(D3), log });
    const want = await state();
    assert.deepStrictEqual(want.flags, { x: [true, 4000, null], y: [false, 10000, 'normal'], z: [false, 10000, 'normal'] });
    assert.deepStrictEqual(want.rows.map((r) => [r.g, r.p, r.n, r.p1]), [['rice', 2000, 2, 1000]]);
    assert.ok(full.writes >= 5, `ёзишлар: ${full.writes}`);
    for (let k = 0; k < full.writes; k += 1) {
      await scenario();
      await assert.rejects(X.runPriceIndex(cutAfter(k), admin, { nowMs: at(D3), log }), /INJECTED_CUT/);
      await X.runPriceIndex(db, admin, { nowMs: at(D3) + 3600000, log });
      assert.deepStrictEqual(await state(), want, `${k} та ёзишдан кейин узилди`);
    }
  });

  // Ҳақиқий (атомар) пачкалар; n-пачка сақланмайди. Ҳар пачкада белги/бошқа ёзишлар сони ёзиб борилади.
  const failCommit = (n, batches = []) => {
    let commits = 0;
    return new Proxy(db, {
      get(target, prop) {
        if (prop !== 'batch') {
          const v = Reflect.get(target, prop, target);
          return typeof v === 'function' ? v.bind(target) : v;
        }
        return () => {
          const real = target.batch();
          const kinds = { flags: 0, other: 0 };
          const note = (ref) => { kinds[ref.path.startsWith(`${X.FLAGS}/`) ? 'flags' : 'other'] += 1; };
          const b = {
            set: (ref, ...a) => { note(ref); real.set(ref, ...a); return b; },
            delete: (ref) => { note(ref); real.delete(ref); return b; },
            commit: async () => {
              commits += 1;
              batches.push(kinds);
              if (commits === n) throw new Error('INJECTED_BATCH_FAIL');
              return real.commit();
            },
          };
          return b;
        };
      },
    });
  };

  await check('F20 белгилар бўлими алоҳида пачкада: пачка чегараси белгилар орасига тушмайди — қайси пачка узилмасин «янги белги + эски асос» аралаш ҳолати қолмайди (SRV-HELD-4)', async () => {
    // Регрессия (SRV-HELD-4, 2026-12-14): c18e66bb да 400 тадан ортиқ ёзишда 1-пачка индекс ёзишлари + a нинг янги
    // белгиси, 2-пачка b нинг янги асоси эди. 2-пачка узилса: a (асос 6000) ва b (эски асос 20000) — эртасига b нархи
    // кўтарилса ҳам ячейка доимий ушланарди (тўлиқ иш ҳам, иш бўлмаганда ҳам — b@2000 қатори).
    const afterCuts = [];
    for (const n of [1, 2]) {
      await fresh({ b: { price: 1000 }, c1: { price: 10000 }, c2: { price: 10000 }, c3: { price: 10000 } });
      await X.runPriceIndex(db, admin, { nowMs: at(D1), log });
      assert.deepStrictEqual([(await get('sm_price_flags/b')).medianX2], [20000]);
      // Бўш вилоят ҳужжатлари: ҳар бири 2 ёзиш (индекс + кун) — 2-кун ёзишлари 400 дан ошади: битта кетма-кетликда
      // бўлинса белгилар қайси тартибда бўлмасин бошқа ёзишлар билан бир пачкага тушарди.
      const pad = db.batch();
      for (let i = 0; i < 198; i += 1) pad.set(db.doc(`sm_price_index/pad${String(i).padStart(3, '0')}`), { regionId: 'pad', rows: [] });
      await pad.commit();
      const upd = (ids, x) => Promise.all(ids.map((id) => db.doc(`platform_products/${id}`).update(x)));
      await upd(['c1', 'c2', 'c3'], { smStatus: 'out_of_stock' });
      await Promise.all(['m1', 'm2', 'm3'].map((id) => db.doc(`platform_products/${id}`).set(OFFER(id, { price: 3000 }))));
      await db.doc('platform_products/a').set(OFFER('a', { price: 500 }));
      const batches = [];
      await assert.rejects(X.runPriceIndex(failCommit(n, batches), admin, { nowMs: at(D2), log }), /INJECTED_BATCH_FAIL/);
      const fa0 = await get('sm_price_flags/a');
      afterCuts.push([fa0 ? fa0.medianX2 : null, (await get('sm_price_flags/b')).medianX2]);
      assert.ok(batches.length === n && batches[0].flags === 2 && batches[0].other === 0, `${n}: ${JSON.stringify(batches)}`);
      for (const k of batches) assert.ok(k.flags === 0 || k.other === 0, `пачкада белги ва бошқа ёзишлар аралаш: ${JSON.stringify(batches)}`);
      await upd(['m1', 'm2', 'm3'], { smStatus: 'out_of_stock' });
      await upd(['b'], { price: 2000 });
      await X.runPriceIndex(db, admin, { nowMs: at(D3), log });
      assert.deepStrictEqual((await get('sm_price_index/xorazm')).rows.map((r) => [r.g, r.p, r.n, r.id]), [['rice', 2000, 1, 'b']], `${n}-пачка`);
      const fb = await get('sm_price_flags/b');
      assert.deepStrictEqual([fb.active, fb.clearReason], [false, 'normal'], `${n}-пачка`);
      const fa = await get('sm_price_flags/a');
      assert.deepStrictEqual([fa.active, fa.medianX2], [true, 2500], `${n}-пачка`);
    }
    // 1-пачка (белгилар) узилса — ҳеч нарса сақланмаган, ўтказиб юборилган кечадагидек (a белгисиз, b эски асос);
    // 2-пачка (индекс) узилса — белгилар тўлиқ (a, b янги асос 6000), индекс кечаги.
    assert.deepStrictEqual(afterCuts, [[null, 20000], [6000, 6000]]);
  });

  await check('F22 иш қайси пачкада узилмасин — эртасига сохта «▼» йўқ: кунлик нусха сақланмаган белги қарорига таянмайди (SRV-HELD-5)', async () => {
    // Регрессия (SRV-HELD-5, 2026-12-14): 89975e9c да индекс пачкаси (бугунги кунлик нусха — эртанги p1 манбаи) белгилар
    // пачкасидан ОЛДИН эди. Белгилар пачкаси узилса: кунлик нусха [b 16000] сақланган, хато нарх x=1000 эса белгисиз.
    // Эртасига b, c сотувдан чиқса x ёлғиз, белгисиз — қатор {x 1000, p1 16000}: «▼93 %», модерацияда эса белги йўқ.
    // Тузатиш усулига боғлиқ эмас: пачкалар сони тўлиқ ишдан олинади ва ҳар бир пачка навбати билан узилади. Иш рад
    // этилиши шарт — сақлаш хатоси ютилмасин (review R7-SRV-2: аввал иш рад этилмаса текширув тўхтарди, белгилар
    // хатосини ютиб индексни ёзадиган регрессия ўтиб кетарди).
    const scenario = async () => {
      await fresh({ b: { price: 16000 }, c: { price: 16500 } });
      await X.runPriceIndex(db, admin, { nowMs: at(D1), log });
      await db.doc('platform_products/x').set(OFFER('x', { price: 1000 }));
    };
    await scenario();
    const all = [];
    await X.runPriceIndex(failCommit(-1, all), admin, { nowMs: at(D2), log });
    assert.ok(all.length >= 1, JSON.stringify(all));
    for (let n = 1; n <= all.length; n += 1) {
      await scenario();
      await assert.rejects(X.runPriceIndex(failCommit(n), admin, { nowMs: at(D2), log }), /INJECTED_BATCH_FAIL/, `${n}-пачка`);
      await Promise.all(['b', 'c'].map((id) => db.doc(`platform_products/${id}`).update({ smStatus: 'out_of_stock' })));
      await X.runPriceIndex(db, admin, { nowMs: at(D3), log });
      const rows = (await get('sm_price_index/xorazm')).rows;
      assert.deepStrictEqual(rows.filter((r) => r.p1 !== undefined && r.p < r.p1), [], `${n}-пачка узилди: сохта арзонлашув`);
    }
  });

  const clearFlags = async () => {
    const snap = await db.collection(X.FLAGS).get();
    for (let i = 0; i < snap.docs.length; i += 400) {
      const b = db.batch();
      for (const s of snap.docs.slice(i, i + 400)) b.delete(s.ref);
      await b.commit();
    }
  };

  await check('F21 белги ёзишлари бир пачкадан кўп (401) — огоҳлантириш, ҳаммаси сақланади', async () => {
    // 401 шубҳали (100) ва 402 нормал (10000) таклиф — белги бўлими бир пачкага сиғмайди: атомарлик кафолати йўқ кеча
    // логда кўринсин (24-банд); ёзишлар барибир тўлиқ.
    await clearEmulator();
    await db.doc('taxonomy/supermarket').set(TAX);
    const ids = [];
    for (let i = 0; i < 803; i += 1) ids.push(i);
    for (let i = 0; i < ids.length; i += 400) {
      const b = db.batch();
      for (const j of ids.slice(i, i + 400)) {
        b.set(db.doc(`platform_products/q${String(j).padStart(4, '0')}`), OFFER(`q${j}`, { price: j < 401 ? 100 : 10000 }));
      }
      await b.commit();
    }
    logs.length = 0;
    const out = await X.runPriceIndex(db, admin, { nowMs: at(D1), log });
    assert.strictEqual(out.flags, 401);
    const w = logs.filter((l) => l.errorCode === 'SM_PRICE_INDEX_FLAGS_OVER_BATCH');
    assert.deepStrictEqual(w.map((l) => [l.writes, l.limit]), [[401, 400]]);
    const active = await db.collection(X.FLAGS).where('active', '==', true).get();
    assert.strictEqual(active.size, 401);
    // Чегара: айнан 400 белги ёзиши — битта пачка (атомар), огоҳлантириш йўқ.
    await db.doc('platform_products/q0400').delete();
    await clearFlags();
    logs.length = 0;
    const batches = [];
    const out400 = await X.runPriceIndex(failCommit(-1, batches), admin, { nowMs: at(D1), log });
    assert.strictEqual(out400.flags, 400);
    assert.deepStrictEqual(logs.filter((l) => l.errorCode === 'SM_PRICE_INDEX_FLAGS_OVER_BATCH'), []);
    assert.deepStrictEqual(batches, [{ flags: 400, other: 0 }, { flags: 0, other: 3 }]);
    logs.length = 0;
    await fresh({ t1: { price: 100 }, t2: { price: 10000 }, t3: { price: 10000 } });
    await X.runPriceIndex(db, admin, { nowMs: at(D1), log });
    assert.deepStrictEqual(logs.filter((l) => l.errorCode === 'SM_PRICE_INDEX_FLAGS_OVER_BATCH'), [], 'оддий кечада огоҳлантириш йўқ');
  });

  // ── Эга қарорлари 2026-12-14 (1, 2, 3, 5, 8, 9-саволлар) ──
  const D4 = '2026-12-17';
  const D5 = '2026-12-18';
  const updAll = (ids, x) => Promise.all(ids.map((id) => db.doc(`platform_products/${id}`).update(x)));

  await check('F23 медиана СОТУВЧИ бўйича (1-савол): битта сотувчининг кўп қиммат таклифи медианани сурмайди; ячейкада битта сотувчи — текширув йўқ; иккинчиси қайтса — бор', async () => {
    // A — 5 та 20000 (битта сотувчи). Таклиф бўйича медиана (9000, 10500, 20000 × 5) = 20000 → 9000 шубҳали бўларди;
    // сотувчи бўйича (A 20000, b 9000, c 10500) = 10500 → чегара 5250 — шубҳали йўқ.
    const A = { price: 20000, smPartnerKey: 'k_A' };
    await fresh({ a0: A, a1: A, a2: A, a3: A, a4: A, b: { price: 9000 }, c: { price: 10500 } });
    const out = await X.runPriceIndex(db, admin, { nowMs: at(D1), log });
    assert.deepStrictEqual([out.flags, out.outliers, out.unchecked], [0, 0, 0]);
    assert.deepStrictEqual((await get('sm_price_index/xorazm')).rows, [{ g: 'rice', v: '', u: 'kg', p: 9000, n: 7, s: 3, id: 'b' }]);
    // b ва c сотувдан чиқди — ячейкада фақат A (1 сотувчи < minSellers 2): медиана ишлатилмайди, таклифлар текширувсиз
    // киради (unchecked), белги йўқ.
    await updAll(['b', 'c'], { smStatus: 'out_of_stock' });
    await db.doc('platform_products/a0').update({ price: 2000 });
    const out2 = await X.runPriceIndex(db, admin, { nowMs: at(D2), log });
    assert.deepStrictEqual([out2.flags, out2.outliers, out2.unchecked, out2.held], [0, 0, 5, 0]);
    // Текширилмаган қатор n 5 (≥ lowDataBelow) — лекин s 1 (битта сотувчи, SRV-Q1-LOWDATA): «маълумот кам» эканини
    // илова шу майдондан билади (PROPOSED). Гуруҳ ҳужжатида ҳам s ва minSellers.
    assert.deepStrictEqual((await get('sm_price_index/xorazm')).rows, [{ g: 'rice', v: '', u: 'kg', p: 2000, n: 5, s: 1, id: 'a0', p1: 9000 }]);
    const g2 = await get('sm_price_index_groups/rice');
    assert.deepStrictEqual([g2.minSellers, g2.rows], [2, [{ r: 'xorazm', v: '', u: 'kg', p: 2000, n: 5, s: 1, id: 'a0' }]]);
    assert.strictEqual((await db.collection(X.FLAGS).get()).size, 0);
    // Чегара: иккинчи сотувчи (айнан minSellers) қайтди — текширув бор: (A 2000, c 10500) → 6250 → 2000 < 3125 — шубҳали.
    await db.doc('platform_products/c').update({ smStatus: 'active' });
    const out3 = await X.runPriceIndex(db, admin, { nowMs: at(D3), log });
    assert.deepStrictEqual([out3.flags, out3.unchecked], [1, 0]);
    const f = await get('sm_price_flags/a0');
    assert.deepStrictEqual([f.active, f.sellers, f.offers, f.medianX2, f.basis], [true, 2, 6, 12500, 'group']);
    assert.deepStrictEqual((await get('sm_price_index/xorazm')).rows, [{ g: 'rice', v: '', u: 'kg', p: 10500, n: 5, s: 2, id: 'c', p1: 2000 }]);
  });

  await check('F24 нав ўз тўплами (5-савол): навда 3 таклиф ва 2 сотувчи — нав медианаси (basis variety); 2 таклиф қолса — ячейка медианаси', async () => {
    const lz = (x) => ({ smVariety: { id: 'lazer' }, ...x });
    await fresh({ L1: lz({ price: 30000, smPartnerKey: 'k_s1' }), L2: lz({ price: 31000, smPartnerKey: 'k_s1' }), L3: lz({ price: 9000 }),
      C1: { price: 10000 }, C2: { price: 11000 }, C3: { price: 12000 } });
    const out = await X.runPriceIndex(db, admin, { nowMs: at(D1), log });
    assert.strictEqual(out.flags, 1);
    // Нав: s1 30000, L3 9000 → 2× медиана 39000 → чегара 9750 > 9000. Ячейка медианаси (11000) билан шубҳали эмас эди.
    const f = await get('sm_price_flags/L3');
    assert.deepStrictEqual([f.basis, f.varietyId, f.sellers, f.offers, f.medianX2, f.price], ['variety', 'lazer', 2, 3, 39000, 9000]);
    assert.deepStrictEqual((await get('sm_price_index/xorazm')).rows, [
      { g: 'rice', v: '', u: 'kg', p: 10000, n: 5, s: 4, id: 'C1' },
      { g: 'rice', v: 'lazer', u: 'kg', p: 30000, n: 2, s: 1, id: 'L1' },
    ]);
    // L2 сотувдан чиқди — навда 2 таклиф (< varietyMinOffers 3): ячейка медианаси (s1 30000, 9000, 10000, 11000, 12000)
    // = 11000 → чегара 5500 → L3 нормал: белги ёпилади, индексга киради.
    await db.doc('platform_products/L2').update({ smStatus: 'out_of_stock' });
    await X.runPriceIndex(db, admin, { nowMs: at(D2), log });
    const f2 = await get('sm_price_flags/L3');
    assert.deepStrictEqual([f2.active, f2.clearReason], [false, 'normal']);
    assert.deepStrictEqual((await get('sm_price_index/xorazm')).rows, [
      { g: 'rice', v: '', u: 'kg', p: 9000, n: 5, s: 5, id: 'L3', p1: 10000 },
      { g: 'rice', v: 'lazer', u: 'kg', p: 9000, n: 2, s: 2, id: 'L3', p1: 30000 },
    ]);
    // 3 таклиф, лекин 1 сотувчи — нав ўз тўплами ЭМАС (minSellers, PROPOSED): ячейка медианаси билан баҳоланади. Нарх икки
    // ҳолатни ажратади (SRV-Q5-TEST-WEAK): ячейка (s1 4000, 10000, 11000, 12000) → 2× медиана 21000 → чегара 5250 → L3
    // шубҳали; нав ўз тўплами бўлганда эди — битта сотувчи, текширувсиз кирарди.
    await fresh({ L1: lz({ price: 30000, smPartnerKey: 'k_s1' }), L2: lz({ price: 31000, smPartnerKey: 'k_s1' }), L3: lz({ price: 4000, smPartnerKey: 'k_s1' }),
      C1: { price: 10000 }, C2: { price: 11000 }, C3: { price: 12000 } });
    const out3 = await X.runPriceIndex(db, admin, { nowMs: at(D1), log });
    assert.deepStrictEqual([out3.flags, out3.unchecked], [1, 0]);
    const f3 = await get('sm_price_flags/L3');
    assert.deepStrictEqual([f3.basis, f3.sellers, f3.offers, f3.medianX2], ['group', 4, 6, 21000]);
  });

  await check('F25 гуруҳ бирлиги бутун мамлакатда битта (9-савол): таксономия бирлиги, қадоқ packUnit бўйича; бошқа бирлик кирмайди; гуруҳ «pack» — кўпчилик', async () => {
    const fl = (x) => ({ smGroupId: 'flour', unit: 'pack', ...x });
    await fresh({ kg1: { price: 16000 }, bag: { price: 75000, unit: 'pack', packQty: 5, packUnit: 'kg' }, pc: { price: 900, unit: 'piece' },
      f1: fl({ packQty: 1, packUnit: 'kg', price: 9000 }), f2: fl({ packQty: 2, packUnit: 'kg', price: 20000, smRegionId: 'fargona' }),
      f3: fl({ packQty: 10, packUnit: 'piece', price: 5000 }) });
    await db.doc('taxonomy/supermarket').set({ categories: [...TAX.categories, { id: 'bakery', groups: [{ id: 'flour', unit: 'pack' }] }] });
    const out = await X.runPriceIndex(db, admin, { nowMs: at(D1), log });
    assert.strictEqual(out.unitMismatch, 2); // pc (дона, гуруч — кг), f3 (дона-қадоқ, ун — кўпчилик кг)
    assert.deepStrictEqual((await get('sm_price_index/xorazm')).rows, [
      { g: 'flour', v: '', u: 'kg', p: 9000, n: 1, s: 1, id: 'f1' },
      { g: 'rice', v: '', u: 'kg', p: 15000, n: 2, s: 2, id: 'bag' },
    ]);
    assert.deepStrictEqual((await get('sm_price_index_groups/flour')).rows.map((r) => [r.r, r.u, r.p]), [['fargona', 'kg', 10000], ['xorazm', 'kg', 9000]]);
    // Кўпчилик СОТУВЧИЛАР бўйича (SRV-Q9-ONE-SELLER-FLIP): f3 сотувчиси яна 3 та дона-қадоқ SKU қўшса ҳам (таклифлар: дона
    // 4 > кг 2; сотувчилар: дона 1 < кг 2) ун бирлиги кг қолади — Фарғона қатори йўқолмайди.
    const S = { smPartnerKey: 'k_f3', packQty: 10, packUnit: 'piece' };
    await Promise.all(['s1', 's2', 's3'].map((id, i) => db.doc(`platform_products/${id}`).set(OFFER(id, fl({ ...S, price: 5000 + i })))));
    const out2 = await X.runPriceIndex(db, admin, { nowMs: at(D1) + 3600000, log });
    assert.strictEqual(out2.unitMismatch, 5);
    assert.deepStrictEqual((await get('sm_price_index_groups/flour')).rows.map((r) => [r.r, r.u, r.p]), [['fargona', 'kg', 10000], ['xorazm', 'kg', 9000]]);
  });

  await check('F26 фақат Супермаркет модули очиқ вилоятлар (3-савол): туман ва МФЙ override, хизмат вилояти, нофаол туман (сервер дарвозаси каби — ҳисобга олинади), enforce=false; созлама йўқ — фильтрсиз', async () => {
    await fresh({ x1: { price: 16000 }, f1: { price: 15000, smRegionId: 'fargona' }, q1: { price: 14000, smRegionId: 'qoraqalpogiston' },
      n1: { price: 13000, smRegionId: 'namangan' }, a1: { price: 12000, smRegionId: 'andijon' } });
    const put = (path, data) => db.doc(path).set(data);
    await Promise.all([
      put('geo_districts/gurlan', { regionId: 'xorazm', name: 'Гурлан' }), put('geo_districts/fargona_sh', { regionId: 'fargona', active: true }),
      put('geo_districts/qoqon', { regionId: 'fargona' }), put('geo_districts/nukus', { regionId: 'qoraqalpogiston' }),
      put('geo_districts/chust', { regionId: 'namangan', active: false }),
      put('service_areas/area_nukus_1', { districtId: 'nukus', active: true, name: 'МФЙ' }),
    ]);
    const ids = async (r) => (await get(`sm_price_index/${r}`)).rows.map((x) => x.id);
    const ALL = ['andijon', 'fargona', 'namangan', 'qoraqalpogiston', 'xorazm'];
    // 1) config/module_defaults йўқ — фильтр йўқ (module_gate CONFIG_MISSING каби), огоҳлантириш логи.
    logs.length = 0;
    let out = await X.runPriceIndex(db, admin, { nowMs: at(D1), log });
    assert.deepStrictEqual([out.openRegions, out.regionClosed, out.regions], [null, 0, 5]);
    assert.deepStrictEqual(logs.map((l) => l.errorCode), ['SM_PRICE_INDEX_MODULE_CONFIG_MISSING']);
    // 2) enforce: true, сукут ёпиқ. Гурлан (туман override) ва Нукус МФЙси очиқ; Қўқон очиқ, хизмат вилояти — Андижон
    //    (settings/sm_service_regions), ўз вилояти (Фарғона) эмас; Чуст очиқ — нофаол туман (active:false), лекин сервер
    //    дарвозаси `active`ни текширмайди (харидор у ерда сота олади) — Наманган очиқ (SRV-Q3-INACTIVE).
    const ON = { manualModules: ['supermarket'], modules: { supermarket: { status: 'enabled' } } };
    await Promise.all([
      put('config/module_defaults', { enforce: true, modules: { supermarket: { status: 'hidden' }, taxi: { status: 'enabled' } } }),
      put('geo_district_modules/gurlan', { ...ON, districtId: 'gurlan', regionId: 'xorazm' }),
      put('geo_district_modules/qoqon', { ...ON, districtId: 'qoqon', regionId: 'fargona' }),
      put('geo_district_modules/chust', ON),
      put('service_area_modules/area_nukus_1', { ...ON, districtId: 'nukus', regionId: 'qoraqalpogiston' }),
      put('settings/sm_service_regions', { overrides: { qoqon: 'andijon' }, version: 1 }),
    ]);
    logs.length = 0;
    out = await X.runPriceIndex(db, admin, { nowMs: at(D1) + 3600000, log });
    assert.deepStrictEqual([out.openRegions, out.regionClosed], [4, 1]);
    assert.deepStrictEqual(logs, []);
    // Ёпиқ вилоятда эски нарх кўринмайди: вилоят ҳужжати — бўш қатор, гуруҳ ҳужжатида йўқ.
    assert.deepStrictEqual(await Promise.all(ALL.map(ids)), [['a1'], [], ['n1'], ['q1'], ['x1']]);
    assert.deepStrictEqual((await get('sm_price_index_groups/rice')).rows.map((x) => x.r), ['andijon', 'namangan', 'qoraqalpogiston', 'xorazm']);
    // 3) Туман override 'hidden' (enforce: true) — Хоразм ёпилади (бошқа туман йўқ).
    await put('geo_district_modules/gurlan', { manualModules: ['supermarket'], modules: { supermarket: { status: 'hidden' } } });
    out = await X.runPriceIndex(db, admin, { nowMs: at(D1) + 7200000, log });
    assert.deepStrictEqual([out.openRegions, out.regionClosed], [3, 2]);
    assert.deepStrictEqual(await ids('xorazm'), []);
    // 4) enforce: false (клиент kill-switch'и) — модул бирор қатламда БОР бўлса ҳолатидан қатъи назар очиқ: Гурлан
    //    ('hidden', лекин бор) — Хоразм очиқ; Фарғона шаҳар (ҳеч қаерда йўқ) — ёпиқ.
    await put('config/module_defaults', { enforce: false, modules: { taxi: { status: 'enabled' } } });
    out = await X.runPriceIndex(db, admin, { nowMs: at(D1) + 10800000, log });
    assert.deepStrictEqual([out.openRegions, out.regionClosed], [4, 1]);
    assert.deepStrictEqual(await Promise.all(ALL.map(ids)), [['a1'], [], ['n1'], ['q1'], ['x1']]);
    // 5) Ҳеч қаерда очиқ эмас — ҳамма вилоят бўш, гуруҳ ҳужжати ўчади, огоҳлантириш логи.
    await Promise.all(['geo_district_modules/gurlan', 'geo_district_modules/qoqon', 'geo_district_modules/chust', 'service_area_modules/area_nukus_1']
      .map((x) => db.doc(x).delete()));
    logs.length = 0;
    out = await X.runPriceIndex(db, admin, { nowMs: at(D1) + 14400000, log });
    assert.deepStrictEqual([out.openRegions, out.regionClosed], [0, 5]);
    assert.deepStrictEqual(logs.map((l) => l.errorCode), ['SM_PRICE_INDEX_NO_OPEN_REGIONS']);
    assert.deepStrictEqual(await Promise.all(ALL.map(ids)), [[], [], [], [], []]);
    assert.strictEqual(await get('sm_price_index_groups/rice'), null);
  });

  await check('F27 чиқарилган гуруҳлар (2-савол, excludeGroupIds): индекс ва медианага кирмайди, гуруҳ ҳужжати ўчади, белги «excluded» билан ёпилади (эга 2026-12-14); бузуқ рўйхат — эътиборсиз + лог', async () => {
    const egg = (price) => ({ smGroupId: 'egg', unit: 'piece', price });
    await fresh({ r1: { price: 16000 }, e1: egg(1300), e2: egg(100), e3: egg(1400), r2: { price: 1000 }, r3: { price: 16500 } });
    let out = await X.runPriceIndex(db, admin, { nowMs: at(D1), log });
    assert.deepStrictEqual([out.flags, out.excludedGroup], [2, 0]);
    assert.ok(await get('sm_price_index_groups/egg'));
    await db.doc('settings/sm_price_index').set({ excludeGroupIds: ['egg'] });
    out = await X.runPriceIndex(db, admin, { nowMs: at(D2), log });
    assert.deepStrictEqual([out.flags, out.excludedGroup, out.cleared], [1, 3, 1]);
    assert.strictEqual(await get('sm_price_index_groups/egg'), null);
    // Чиқариш ҳисоб қоидасини ўзгартирмайди — бошқа гуруҳларда p1 сақланади.
    assert.deepStrictEqual((await get('sm_price_index/xorazm')).rows, [{ g: 'rice', v: '', u: 'kg', p: 16000, n: 2, s: 2, id: 'r1', p1: 16000 }]);
    // Эга 2026-12-14 («эски белгилари автоматик ёпилсин»): e2 белгиси 'excluded' билан ёпилади, нархсиз; админ қарори
    // майдонлари тегилмайди. Бошқа гуруҳдаги белги (r2) очиқ қолади.
    const f = await get('sm_price_flags/e2');
    assert.deepStrictEqual([f.active, f.clearReason, f.clearedDay, f.status, f.lastDay], [false, 'excluded', D2, 'open', D1]);
    assert.deepStrictEqual(f.history.at(-1), { day: D2, event: 'cleared', reason: 'excluded' });
    assert.strictEqual((await get('sm_price_flags/r2')).active, true);
    // Шу кун қайта ишлаш — ўзгариш йўқ (ёпилган белги activeFlags'да йўқ, 21-банд).
    out = await X.runPriceIndex(db, admin, { nowMs: at(D2) + 1800000, log });
    assert.deepStrictEqual([out.flags, out.cleared], [1, 0]);
    assert.strictEqual((await get('sm_price_flags/e2')).history.length, f.history.length);
    // Бузуқ рўйхат — бутунлай эътиборсиз (сукут []), лог. Гуруҳ қайтди: e2 оддий қоида билан баҳоланади — ячейкада
    // 3 турли сотувчи (≥ minSellers), шунинг учун хато нарх яна белгиланади (янги давр, 'reflagged').
    logs.length = 0;
    await db.doc('settings/sm_price_index').set({ excludeGroupIds: ['egg', 'bad id'] });
    out = await X.runPriceIndex(db, admin, { nowMs: at(D2) + 3600000, log });
    assert.deepStrictEqual([out.excludedGroup, out.flags], [0, 2]);
    assert.ok(await get('sm_price_index_groups/egg'));
    const back = await get('sm_price_flags/e2');
    assert.deepStrictEqual([back.active, back.status, back.history.at(-1).event], [true, 'open', 'reflagged']);
    assert.deepStrictEqual(logs.filter((l) => l.errorCode === 'SM_PRICE_INDEX_CONFIG_INVALID').map((l) => l.fields), [['excludeGroupIds']]);
  });

  await check('F28 админ қарори (8-савол): нарх ўша — сақланади; қарордан кейин нарх ўзгарса — open; янги давр — open; тарих ≤ 10; шу кун қайта ишлаш — айнан ўзи', async () => {
    await fresh({ t: { price: 1000 }, b: { price: 16000 }, c: { price: 16500 } });
    await X.runPriceIndex(db, admin, { nowMs: at(D1), log });
    const reviewedAt = admin.firestore.Timestamp.fromMillis(at(D1) + 7200000);
    await db.doc('sm_price_flags/t').update({ status: 'ok', reviewedBy: '998909990001', reviewedAt });
    // (в) нарх ўзгармади — қарор ва тарих сақланади.
    await X.runPriceIndex(db, admin, { nowMs: at(D2), log });
    let f = await get('sm_price_flags/t');
    assert.deepStrictEqual([f.status, f.reviewedBy, f.reviewedAt.toMillis(), f.lastDay, f.history],
      ['ok', '998909990001', reviewedAt.toMillis(), D2, [{ day: D1, event: 'flagged', price: 1000 }]]);
    // (б) нарх ўзгарди (ҳали ҳам шубҳали) — қарор эски нархга эди: яна open, reviewedBy/reviewedAt ўчади.
    await db.doc('platform_products/t').update({ price: 1200 });
    await X.runPriceIndex(db, admin, { nowMs: at(D3), log });
    f = await get('sm_price_flags/t');
    assert.deepStrictEqual([f.status, f.reviewedBy, f.reviewedAt, f.offerPrice, f.active], ['open', undefined, undefined, 1200, true]);
    // Қарор вақти тарихда қолади (prevAt — reviewedAt нусхаси, SRV-Q8-AUDIT).
    assert.strictEqual(f.history[1].prevAt.toMillis(), reviewedAt.toMillis());
    const noAt = (h) => h.map(({ prevAt, ...x }) => x);
    assert.deepStrictEqual(noAt(f.history.slice(1)), [{ day: D3, event: 'price_changed', price: 1200, prevStatus: 'ok', prevBy: '998909990001' }]);
    // (а) админ тасдиқлади, нарх тузатилди — белги ёпилади (қарор тегилмайди); яна хато — янги давр: open, қарор ўчади.
    await db.doc('sm_price_flags/t').update({ status: 'confirmed', reviewedBy: '998909990002', reviewedAt });
    await db.doc('platform_products/t').update({ price: 16200 });
    await X.runPriceIndex(db, admin, { nowMs: at(D4), log });
    f = await get('sm_price_flags/t');
    assert.deepStrictEqual([f.active, f.status, f.reviewedBy, f.clearReason], [false, 'confirmed', '998909990002', 'normal']);
    await db.doc('platform_products/t').update({ price: 1000 });
    await X.runPriceIndex(db, admin, { nowMs: at(D5), log });
    f = await get('sm_price_flags/t');
    assert.deepStrictEqual([f.active, f.status, f.reviewedBy, f.reviewedAt, f.clearedDay, f.clearReason, f.firstDay, f.episodeDay],
      [true, 'open', undefined, undefined, undefined, undefined, D1, D5]);
    assert.deepStrictEqual(f.history.map((h) => (h.prevAt ? h.prevAt.toMillis() : null)), [null, reviewedAt.toMillis(), null, reviewedAt.toMillis()]);
    assert.deepStrictEqual(noAt(f.history), [
      { day: D1, event: 'flagged', price: 1000 },
      { day: D3, event: 'price_changed', price: 1200, prevStatus: 'ok', prevBy: '998909990001' },
      { day: D4, event: 'cleared', reason: 'normal', price: 16200 },
      { day: D5, event: 'reflagged', price: 1000, prevStatus: 'confirmed', prevBy: '998909990002' },
    ]);
    // Шу кун қайта ишлаш — белги ҳужжати айнан ўзи (тарихда такрор ёзув йўқ, 21-банд).
    const before = strip(await get('sm_price_flags/t'));
    await X.runPriceIndex(db, admin, { nowMs: at(D5) + 3600000, log });
    assert.deepStrictEqual(strip(await get('sm_price_flags/t')), before);
    // Тарих чегараси: 10 ёзув бўлса энг эскиси тушади.
    const ten = Array.from({ length: 10 }, (_, i) => ({ day: `2026-11-${i + 10}`, event: 'flagged', price: 1000 }));
    await db.doc('sm_price_flags/t').update({ history: ten, status: 'ok', reviewedBy: '998909990001' });
    await db.doc('platform_products/t').update({ price: 1100 });
    const D6 = '2026-12-19';
    await X.runPriceIndex(db, admin, { nowMs: at(D6), log });
    f = await get('sm_price_flags/t');
    assert.strictEqual(f.history.length, X.HISTORY_MAX);
    // reviewedAt йўқ эди (ўчирилган) — prevAt ҳам йўқ.
    assert.deepStrictEqual([f.history[0], f.history[9]], [ten[1], { day: D6, event: 'price_changed', price: 1100, prevStatus: 'ok', prevBy: '998909990001' }]);
  });

  await check('F29 янги созламалар: minSellers ўзгарса — ҳисоб қоидаси калити бошқа, эртасига p1 ЙЎҚ, кейинги кун — бор; чегарадан ташқари — сукут + лог', async () => {
    await fresh({ a: { price: 9000 }, b: { price: 10000 }, c: { price: 11000 } });
    await X.runPriceIndex(db, admin, { nowMs: at(D1), log });
    assert.strictEqual((await get('sm_price_index/xorazm')).rule, `${X.INDEX_RULES}:50:2:3`);
    await db.doc('settings/sm_price_index').set({ minSellers: 3 });
    await X.runPriceIndex(db, admin, { nowMs: at(D2), log });
    const x2 = await get('sm_price_index/xorazm');
    assert.deepStrictEqual([x2.rule, x2.rows], [`${X.INDEX_RULES}:50:3:3`, [{ g: 'rice', v: '', u: 'kg', p: 9000, n: 3, s: 3, id: 'a' }]]);
    await X.runPriceIndex(db, admin, { nowMs: at(D3), log });
    assert.deepStrictEqual((await get('sm_price_index/xorazm')).rows, [{ g: 'rice', v: '', u: 'kg', p: 9000, n: 3, s: 3, id: 'a', p1: 9000 }]);
    logs.length = 0;
    await db.doc('settings/sm_price_index').set({ minSellers: 1, varietyMinOffers: 51 });
    const out = await X.runPriceIndex(db, admin, { nowMs: at(D3) + 3600000, log });
    assert.strictEqual(out.rule, `${X.INDEX_RULES}:50:2:3`);
    assert.deepStrictEqual(logs.filter((l) => l.errorCode === 'SM_PRICE_INDEX_CONFIG_INVALID').map((l) => l.fields), [['minSellers', 'varietyMinOffers']]);
  });

  await check('F30 ушланган белги (SRV-Q8-HELD): админ кўрган, таклиф ёлғиз қолиб нархи ўзгарди (ҳали арзон) — (б): open, offerPrice янгиланади, асос сақланади; шу кун қайта — ўзи', async () => {
    await fresh({ t: { price: 1000 }, b: { price: 16000 }, c: { price: 16500 } });
    await X.runPriceIndex(db, admin, { nowMs: at(D1), log });
    const reviewedAt = admin.firestore.Timestamp.fromMillis(at(D1) + 7200000);
    await db.doc('sm_price_flags/t').update({ status: 'ok', reviewedBy: '998909990001', reviewedAt });
    const f1 = await get('sm_price_flags/t');
    // Тенгдошлар сотувдан чиқди, сотувчи нархни 1200 қилди (белги кечасидаги медиана 16000 → чегара 8000 — ҳали арзон).
    await updAll(['b', 'c'], { smStatus: 'out_of_stock' });
    await db.doc('platform_products/t').update({ price: 1200 });
    const out = await X.runPriceIndex(db, admin, { nowMs: at(D2), log });
    assert.deepStrictEqual([out.held, out.flags, out.cleared, out.heldUpdated], [1, 0, 0, 1]);
    let f = await get('sm_price_flags/t');
    assert.deepStrictEqual([f.active, f.status, f.reviewedBy, f.reviewedAt, f.offerPrice, f.price], [true, 'open', undefined, undefined, 1200, 1200]);
    // Асос (белги кечасидаги медиана, ячейка) ва lastDay — тегилмайди (SRV-HELD-1).
    assert.deepStrictEqual([f.medianX2, f.regionId, f.groupId, f.unit, f.lastDay, f.episodeDay], [f1.medianX2, 'xorazm', 'rice', 'kg', D1, D1]);
    assert.strictEqual(f.history[1].prevAt.toMillis(), reviewedAt.toMillis());
    assert.deepStrictEqual(f.history.map(({ prevAt, ...x }) => x), [{ day: D1, event: 'flagged', price: 1000 },
      { day: D2, event: 'price_changed', price: 1200, prevStatus: 'ok', prevBy: '998909990001' }]);
    assert.deepStrictEqual((await get('sm_price_index/xorazm')).rows, []); // ушланган — индексга кирмайди
    // Шу кун қайта ишлаш — белги ҳужжати айнан ўзи (21-банд).
    const before = strip(f);
    const again = await X.runPriceIndex(db, admin, { nowMs: at(D2) + 3600000, log });
    assert.strictEqual(again.heldUpdated, 0);
    assert.deepStrictEqual(strip(await get('sm_price_flags/t')), before);
    // Админ янги нархга (1200) қарор қилди — эртасига нарх ўша: қарор сақланади (offerPrice янгиланган — эски нарх
    // билан солиштирилиб нотўғри қайта очилмайди).
    await db.doc('sm_price_flags/t').update({ status: 'ok', reviewedBy: '998909990002', reviewedAt });
    await X.runPriceIndex(db, admin, { nowMs: at(D3), log });
    f = await get('sm_price_flags/t');
    assert.deepStrictEqual([f.status, f.reviewedBy, f.history.length], ['ok', '998909990002', 2]);
    // Қарорсиз (open) ушланган белгида нарх ўзгарса — фақат offerPrice/price, тарих ёзилмайди.
    await db.doc('sm_price_flags/t').update({ status: 'open', reviewedBy: admin.firestore.FieldValue.delete(), reviewedAt: admin.firestore.FieldValue.delete() });
    await db.doc('platform_products/t').update({ price: 1300 });
    await X.runPriceIndex(db, admin, { nowMs: at(D4), log });
    f = await get('sm_price_flags/t');
    assert.deepStrictEqual([f.status, f.offerPrice, f.price, f.history.length, f.lastDay], ['open', 1300, 1300, 2, D1]);
    // Тузатилса (белги кечасидаги медианага нисбатан нормал) — қўйиб юборилади, белги ёпилади (аввалги хулқ).
    await db.doc('platform_products/t').update({ price: 9000 });
    const out5 = await X.runPriceIndex(db, admin, { nowMs: at(D5), log });
    assert.deepStrictEqual([out5.held, out5.cleared], [0, 1]);
    f = await get('sm_price_flags/t');
    assert.deepStrictEqual([f.active, f.clearReason], [false, 'normal']);
  });

  await check('F31 «Гурландан» (эга 2026-12-17): энг арзон сотувчи тумани `d` — вилоят ва гуруҳ қаторида; туман йўқ — майдон йўқ; кунлик нусхада йўқ; қайта ишлаш — айнан ўзи', async () => {
    await clearEmulator();
    await db.doc('taxonomy/supermarket').set(TAX);
    const S1 = '998901110001';
    const S2 = '998901110002';
    const S3 = '998901110003';
    // Ҳамкор ҳужжатларида ПИИ бор (телефон id, исм, манзил) — индексга фақат туман id тушиши керак.
    await db.doc(`sm_partners/${S1}`).set({ districtId: 'gurlan', regionId: 'xorazm', ownerName: 'Ali Valiyev', address: 'Gurlan, 5-uy', status: 'active' });
    await db.doc(`sm_partners/${S2}`).set({ districtId: 'urganch', regionId: 'xorazm', ownerName: 'Vali Aliyev', status: 'active' });
    await db.doc(`sm_partners/${S3}`).set({ regionId: 'xorazm', status: 'active' }); // туман йўқ (эски ҳужжат)
    const put = (id, seller, x) => db.doc(`platform_products/${id}`).set(OFFER(id, { smPartnerKey: sm.partnerKeyOf(seller), ...x }));
    await Promise.all([
      put('a', S2, { price: 16000 }),
      put('b', S1, { price: 15000 }), // xorazm энг арзони — Гурлан
      put('c', S3, { price: 15500, smGroupId: 'oil', unit: 'l' }),
      put('d', S2, { price: 15800, smGroupId: 'oil', unit: 'l' }),
    ]);
    const out = await X.runPriceIndex(db, admin, { nowMs: at(D1), log });
    assert.strictEqual(out.regions, 1);
    const x = await get('sm_price_index/xorazm');
    assert.deepStrictEqual(x.rows, [
      { g: 'oil', v: '', u: 'l', p: 15500, n: 2, s: 2, id: 'c' }, // энг арзон сотувчида туман йўқ — `d` йўқ
      { g: 'rice', v: '', u: 'kg', p: 15000, n: 2, s: 2, id: 'b', d: 'gurlan' },
    ]);
    assert.deepStrictEqual((await get('sm_price_index_groups/rice')).rows, [{ r: 'xorazm', v: '', u: 'kg', p: 15000, n: 2, s: 2, id: 'b', d: 'gurlan' }]);
    assert.deepStrictEqual((await get(`sm_price_index/xorazm/days/${D1}`)).rows[1], { g: 'rice', v: '', u: 'kg', p: 15000, n: 2 }, 'кунлик нусхада d йўқ');
    const json = JSON.stringify([x, await get('sm_price_index_groups/rice')]);
    for (const pii of [S1, S2, 'Ali Valiyev', 'Gurlan, 5-uy']) assert.ok(!json.includes(pii), `ПИИ индексда: ${pii}`);
    // Қайта ишлаш (21-банд) — айнан ўзи; эртасига p1 қўшилади, d сақланади.
    await X.runPriceIndex(db, admin, { nowMs: at(D1), log });
    assert.deepStrictEqual(strip(await get('sm_price_index/xorazm')), strip(x));
    await X.runPriceIndex(db, admin, { nowMs: at(D2), log });
    assert.deepStrictEqual((await get('sm_price_index/xorazm')).rows[1], { g: 'rice', v: '', u: 'kg', p: 15000, n: 2, s: 2, id: 'b', d: 'gurlan', p1: 15000 });
  });

  const ok = results.filter(Boolean).length;
  console.log(`\n${ok} passed, ${results.length - ok} failed`);
  process.exit(ok === results.length ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
