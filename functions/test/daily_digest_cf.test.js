/**
 * «Бугун AVA'да» (эга 2026-12-17) — functions/daily_digest.js Firestore Emulator'да: туман дайжести жадвали (курсор,
 * соатлик пақирлар, идемпотентлик, lease, босқич OFF) ва шахсий callable `getMyDigest` (ҲАҚИҚИЙ index.js экспорти:
 * авторизация, фақат ўз маълумоти, ПИИ'сиз жавоб, қидирув сўзлари сақланмайди).
 *
 *   firebase emulators:exec --only firestore --project demo-daily-digest "node test/daily_digest_cf.test.js"
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:19311';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-daily-digest';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index');
const admin = require('firebase-admin');
const dd = require('../daily_digest');
const h = require('../holiday');

const db = admin.firestore();
const TS = admin.firestore.Timestamp;
const H = 3600000;
const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) { results.push(false); console.log(`FAIL - ${name} :: ${e.stack || e.message}`); }
};
async function expectCode(promise, code) {
  await assert.rejects(promise, (e) => { assert.strictEqual((e.details && e.details.code) || e.message, code); return true; });
}
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
const get = async (p) => { const s = await db.doc(p).get(); return s.exists ? s.data() : null; };
const ids = async (c) => (await db.collection(c).get()).docs.map((d) => d.id).sort();
const plain = (x) => JSON.parse(JSON.stringify(x));

// Тест манбаси (ҳақиқий SOURCES шартномаси билан бир хил шакл): `status == 'active'` санайди.
const SRC = {
  key: 't', collection: 'dd_src', created: { field: 'createdAt', kind: 'ts' }, fields: ['createdAt', 'status', 'districtId', 'type'],
  districtOf: (d) => d.districtId,
  bump: (d, add) => {
    if (d.status !== 'active') return;
    add('news', d.type === 'work' ? 'jobs' : 'ads');
    if (d.type === 'work') add('opportunities', 'jobs');
  },
};
const SRC_N = {
  key: 'w', collection: 'dd_src_nat', national: true, created: { field: 'createdAt', kind: 'ms' }, fields: ['createdAt', 'status'],
  districtOf: () => null,
  bump: (d, add) => { if (d.status === 'active') add('opportunities', 'wholesale'); },
};
const SOURCES = [SRC, SRC_N];
// 2026-12-17 10:17 Тошкент (05:17Z). C2–C8 — соатлик созлама (`periodMinutes: 60`) билан курсор/пақир мантиғи;
// кунлик (сукут) режим — C10.
const T0 = Date.UTC(2026, 11, 17, 5, 17);
let seq = 0;
const put = (ms, districtId, status = 'active', type = 'ad') => db.collection('dd_src').doc(`d${++seq}`)
  .set({ createdAt: TS.fromMillis(ms), status, districtId, type, title: 'x' });
const run = (nowMs, o = {}) => dd.runDistrictDigest(db, admin, { nowMs, sources: SOURCES, ...o });

async function main() {
  await clearEmulator();

  await check('C0 index.js: dailyDigestRun (кунлик 04:17 Тошкент) ва getMyDigest уланган; эски соатлик ном йўқ', async () => {
    assert.ok(fns.dailyDigestRun, 'dailyDigestRun');
    assert.strictEqual(fns.dailyDigestHourly, undefined);
    assert.ok(fns.getMyDigest, 'getMyDigest');
    const ep = fns.dailyDigestRun.__endpoint || {};
    const st = ep.scheduleTrigger || {};
    assert.strictEqual(st.schedule, '17 4 * * *', JSON.stringify(ep));
    assert.strictEqual(st.timeZone, 'Asia/Tashkent');
  });

  await check('C1 босқич OFF (созлама ҳужжати йўқ ва stage off): ҲЕЧ НАРСА ёзилмайди, манба ўқилмайди', async () => {
    await put(T0 - H, 'gurlan');
    const r1 = await run(T0);
    assert.deepStrictEqual(r1, { result: 'skip', reason: 'STAGE_OFF' });
    await db.doc('settings/daily_digest').set({ stage: 'off' });
    const r2 = await run(T0, { force: true });
    assert.strictEqual(r2.reason, 'STAGE_OFF');
    assert.deepStrictEqual(await ids('district_digest'), []);
    assert.deepStrictEqual(await ids('district_digest_meta'), []);
    assert.deepStrictEqual(await ids('daily_digest_state'), []);
  });

  await check('C2 биринчи иш: 24 тўлиқ соат, туман бўйича гуруҳлаш, кўринмайдиган/эски/келажак/тумансиз саналмайди', async () => {
    await db.doc('settings/daily_digest').set({ stage: 'internal', internalPhones: ['998901000001'], periodMinutes: 60 });
    await put(T0 - 2 * H, 'gurlan');
    await put(T0 - 3 * H, 'gurlan', 'active', 'work');
    await put(T0 - 5 * H, 'urganch');
    await put(T0 - 6 * H, 'urganch', 'pending');
    await put(T0 - 25 * H, 'xiva'); // ойнадан ташқари
    await put(T0 + 2 * H, 'xiva'); // келажак (мижоз соати хатоси)
    await put(T0 - 1 * H, ''); // тумансиз
    await db.collection('dd_src_nat').doc('n1').set({ createdAt: T0 - 4 * H, status: 'active' });
    const r = await run(T0);
    assert.strictEqual(r.result, 'ok', JSON.stringify(r));
    assert.deepStrictEqual(await ids('district_digest'), ['gurlan', 'urganch']);
    const g = await get('district_digest/gurlan');
    assert.deepStrictEqual(g.news, { ads: 2, jobs: 1 });
    assert.deepStrictEqual(g.opportunities, { jobs: 1 });
    assert.strictEqual(g.districtId, 'gurlan');
    assert.strictEqual(g.windowHours, 24);
    assert.strictEqual(g.asOf.toMillis(), T0);
    assert.deepStrictEqual((await get('district_digest/urganch')).news, { ads: 1 });
    assert.deepStrictEqual((await get('district_digest_meta/national')).opportunities, { wholesale: 1 });
    const st = await get('daily_digest_state/main');
    assert.strictEqual(st.cursorHour, Math.floor(T0 / H) - 1, 'курсор — охирги тўлиқ соат');
    assert.ok(Array.isArray(st.hours) && st.hours.length >= 4);
    assert.strictEqual(st.leaseUntil, undefined);
    assert.strictEqual(st.lastStats.scanned, 7, 'xiva −25 соат ва келажак (T0+2H) сўровга тушмайди (ойна [−24 соат, жорий соат))');
  });

  await check('C3 шу даврда қайта иш — DONE, ёзув йўқ', async () => {
    const before = (await get('daily_digest_state/main')).updatedAt.toMillis();
    const r = await run(T0 + 10 * 60000);
    assert.deepStrictEqual(r, { result: 'skip', reason: 'DONE', periodKey: dd.periodKeyOf(T0, 60) });
    assert.strictEqual((await get('daily_digest_state/main')).updatedAt.toMillis(), before);
  });

  await check('C4 мажбурий қайта иш (force) — икки марта санамайди, ўзгармаган туман қайта ёзилмайди', async () => {
    const r = await run(T0 + 60000, { force: true });
    assert.strictEqual(r.result, 'ok');
    assert.strictEqual(r.written, 0);
    assert.deepStrictEqual((await get('district_digest/gurlan')).news, { ads: 2, jobs: 1 });
    assert.strictEqual((await get('district_digest/gurlan')).asOf.toMillis(), T0, 'asOf ўзгармади = ёзилмади');
  });

  await check('C5 кейинги соат: фақат курсор соатидан бери ўқилади; кечикиб тасдиқланган саналади; жорий соат — йўқ; фақат ўзгарган туман ёзилади', async () => {
    const T1 = T0 + H; // 11:17
    await put(T1 - 20 * 60000, 'gurlan'); // 10:57 — янги (тўлиқ соат 10:00–11:00)
    await put(T1 - 5 * 60000, 'xiva'); // 11:12 — жорий (тугамаган) соат: бу ишда санамайди
    // 10:30 да яратилган pending эди, кейин тасдиқланди (10:00–11:00 соати биринчи марта тўлиқ саналади).
    await db.collection('dd_src').doc('late').set({ createdAt: TS.fromMillis(T0 + 13 * 60000), status: 'active', districtId: 'urganch', type: 'ad' });
    const r = await run(T1);
    assert.strictEqual(r.result, 'ok', JSON.stringify(r));
    assert.strictEqual(r.fromHour, Math.floor(T0 / H) - 1, 'курсор соати (09:00) қайта саналади');
    assert.strictEqual(r.toHour, Math.floor(T0 / H));
    assert.strictEqual(r.scanned, 4, `scanned=${r.scanned} (09:17 даги 2 та қайта + 2 янги; 11:12 ва келажак T0+2H — йўқ)`);
    assert.strictEqual(await get('district_digest/xiva'), null);
    assert.deepStrictEqual((await get('district_digest/gurlan')).news, { ads: 3, jobs: 1 });
    assert.deepStrictEqual((await get('district_digest/urganch')).news, { ads: 2 });
    assert.strictEqual(r.written, 2);
  });

  await check('C6 ойна сурилади: 24 соатдан эски пақирлар ўчади, янгилиги қолмаган туман ҳужжати ўчирилади', async () => {
    const T2 = T0 + 26 * H;
    await put(T2 - 30 * 60000, 'xiva');
    const r = await run(T2);
    assert.strictEqual(r.result, 'ok', JSON.stringify(r));
    // Ойна — соатлар бўйича [соат(T2)−24, соат(T2)−1]: T0 атрофидаги ҳамма нарса чиқди; xiva — C5 даги 11:12 эмас
    // (ойнадан чиқди), фақат янги (T2 − 30 дақ, охирги тўлиқ соат) қолди.
    // C2 даги «келажак» ҳужжат (T0+2H = 12:17) энди ўтмишда ва ойна ичида — саналади (2 та).
    assert.deepStrictEqual(await ids('district_digest'), ['xiva']);
    assert.deepStrictEqual((await get('district_digest/xiva')).news, { ads: 2 });
    assert.strictEqual(await get('district_digest_meta/national'), null);
    const st = await get('daily_digest_state/main');
    const winStart = Math.floor(T2 / H) - 24;
    assert.ok(st.hours.every((x) => x >= winStart), JSON.stringify(st.hours));
    const left = (await db.collection('daily_digest_state/main/hours').get()).docs.map((d) => Number(d.id));
    assert.deepStrictEqual(left.sort(), [...st.hours].sort());
  });

  await check('C7 lease: бошқа иш давом этаётган бўлса — LEASED, ёзув йўқ; бир вақтдаги иккита иш — битта ғолиб', async () => {
    const T3 = T0 + 30 * H;
    await db.doc('daily_digest_state/main').update({ leaseUntil: TS.fromMillis(T3 + 60000), leaseRunId: 'other' });
    const r = await run(T3);
    assert.strictEqual(r.reason, 'LEASED');
    assert.strictEqual((await get('daily_digest_state/main')).leaseRunId, 'other');
    await db.doc('daily_digest_state/main').update({ leaseUntil: admin.firestore.FieldValue.delete(), leaseRunId: admin.firestore.FieldValue.delete() });
    const both = await Promise.all([run(T3 + H), run(T3 + H)]);
    const oks = both.filter((x) => x.result === 'ok').length;
    assert.strictEqual(oks, 1, JSON.stringify(both));
    assert.ok(both.some((x) => x.reason === 'LEASED' || x.reason === 'DONE'), JSON.stringify(both));
  });

  await check('C8 узилиш: ёзиш хатосидан кейин lease бўшайди, курсор силжимайди — кейинги иш қайта санайди', async () => {
    const T4 = T0 + 40 * H;
    const st0 = await get('daily_digest_state/main');
    const bad = { ...SRC, collection: 'dd_src/x' }; // нотўғри йўл — сўров ташлайди
    const r = await dd.runDistrictDigest(db, admin, { nowMs: T4, sources: [bad] });
    assert.strictEqual(r.result, 'error');
    const st1 = await get('daily_digest_state/main');
    assert.strictEqual(st1.leaseUntil, undefined);
    assert.strictEqual(st1.cursorHour, st0.cursorHour);
    const r2 = await run(T4 + 60000);
    assert.strictEqual(r2.result, 'ok');
  });

  // ── Ҳақиқий манбалар (SOURCES) — тутун тести ──
  await check('C9 ҳақиқий SOURCES: ҳар манба бир сўров, туман ва мамлакат ҳужжатлари калитлари тўғри', async () => {
    const TN = T0 + 50 * H;
    const at = (hAgo) => TS.fromMillis(TN - hAgo * H);
    // Эски тест ҳужжатлари ҳалақит бермасин: ҳолатни нолдан бошлаймиз.
    await clearEmulator();
    await db.doc('settings/daily_digest').set({ stage: 'public' });
    const w = [
      ['ads/a1', { type: 'ad', status: 'active', districtId: 'gurlan', createdAt: at(1) }],
      ['ads/a2', { type: 'work', status: 'active', districtId: 'gurlan', createdAt: at(2), vacancy: { position: 'x' } }],
      ['ads/a3', { type: 'service', status: 'pending', districtId: 'gurlan', createdAt: at(2) }],
      ['ads/a4', { type: 'cheap_product', status: 'active', districtId: 'xiva', createdAt: at(3) }],
      ['tv_shop_items/s1', { status: 'active', kind: 'product', districtId: 'gurlan', createdAt: at(1), priceTracked: 5, priceSince: at(40) }],
      ['tv_shop_items/s2', { status: 'active', kind: 'service', districtId: 'gurlan', createdAt: at(30), priceTracked: 9000,
        priceSince: at(4), priceHistory: [{ price: 10000 }] }],
      // Тилла бозори (лид қарори 2026-12-18, D3): янги + арзонлашган тилла эълони — сонларга КИРМАЙДИ (select'да market).
      ['tv_shop_items/gold1', { status: 'active', kind: 'product', market: 'gold', districtId: 'gurlan', createdAt: at(1),
        priceTracked: 4000000, priceSince: at(4), priceHistory: [{ price: 4500000 }] }],
      ['businesses/b1', { status: 'active', category: 'manufacturing', districtId: 'xiva', createdAt: at(5) }],
      ['businesses/b2', { status: 'active', category: 'retail', districtId: 'gurlan', createdAt: at(5) }],
      ['wholesale_products/w1', { status: 'active', market: 'wholesale', publishedAt: at(6), createdAt: at(30) }],
      ['wholesale_products/w2', { status: 'active', market: 'china', publishedAt: at(6) }],
      ['wholesale_sellers/998901111111', { approvalStatus: 'approved', createdAt: at(7) }],
      ['yuk_listings/y1', { status: 'active', from: 'Гурлан', to: 'Тошкент', createdAt: at(8) }],
    ];
    for (const [p, d] of w) await db.doc(p).set(d);
    const r = await dd.runDistrictDigest(db, admin, { nowMs: TN });
    assert.strictEqual(r.result, 'ok', JSON.stringify(r));
    for (const src of dd.SOURCES) assert.ok(r.sources[src.key], src.key);
    const g = await get('district_digest/gurlan');
    assert.deepStrictEqual(g.news, { ads: 1, jobs: 1, products: 1, priceDrops: 1, businesses: 1 });
    assert.deepStrictEqual(g.opportunities, { jobs: 1 });
    assert.deepStrictEqual((await get('district_digest/xiva')).news, { ads: 1, businesses: 1 });
    assert.deepStrictEqual((await get('district_digest_meta/national')).opportunities, { factories: 1, wholesale: 1, suppliers: 1, transport: 1 });
    // ПИИ йўқ: ҳужжатларда фақат сонлар.
    assert.ok(!JSON.stringify(g).includes('998'));
  });

  await check('C10 кунлик режим (сукут, эга 2026-12-17): 04:17 ишлари 24 соатни узилишсиз ва такрорсиз қоплайди; шу кун қайта/кечиккан тик — DONE', async () => {
    await clearEmulator();
    await db.doc('settings/daily_digest').set({ stage: 'public' }); // periodMinutes йўқ = 1440
    const tash = (d, hh, mm) => Date.UTC(2026, 11, d, hh - 5, mm); // Тошкент = UTC+5
    const D1 = tash(17, 4, 17);
    const D2 = tash(18, 4, 17);
    const doc = (id, ms, districtId) => db.collection('dd_src').doc(id)
      .set({ createdAt: TS.fromMillis(ms), status: 'active', districtId, type: 'ad' });
    await doc('k1', tash(16, 3, 59), 'qadim'); // D1 ойнасидан олдин (олдинги кун иши санаган)
    await doc('k2', tash(16, 4, 7), 'gurlan'); // D1 ойнаси боши [16-кун 04:00
    await doc('k3', tash(17, 3, 57), 'xiva'); // D1 ойнаси охири …17-кун 04:00)
    await doc('k4', tash(17, 4, 12), 'urganch'); // D1 пайтида жорий соат — D2 да
    await doc('k5', tash(17, 15, 0), 'urganch'); // D2
    await doc('k6', tash(18, 4, 5), 'bogot'); // D2 пайтида жорий соат — D3 да
    const r1 = await run(D1);
    assert.strictEqual(r1.result, 'ok', JSON.stringify(r1));
    assert.deepStrictEqual(await ids('district_digest'), ['gurlan', 'xiva']);
    assert.strictEqual((await run(D1 + 30 * 60000)).reason, 'DONE');
    assert.strictEqual((await run(tash(17, 5, 20))).reason, 'DONE', 'кечиккан тик (05:20) — шу Тошкент куни');
    assert.strictEqual((await run(tash(17, 23, 59))).reason, 'DONE');
    const r2 = await run(D2);
    assert.strictEqual(r2.result, 'ok', JSON.stringify(r2));
    assert.deepStrictEqual(await ids('district_digest'), ['urganch']);
    assert.deepStrictEqual((await get('district_digest/urganch')).news, { ads: 2 });
    const st = await get('daily_digest_state/main');
    assert.strictEqual(st.lastPeriodMinutes, 1440);
    assert.strictEqual(st.lastPeriodKey, dd.periodKeyOf(D2, 1440));
    assert.strictEqual(st.lastPeriodKey, dd.periodKeyOf(D1, 1440) + 1);
    const left = (await db.collection('daily_digest_state/main/hours').get()).docs.map((d) => Number(d.id)).sort((a, b) => a - b);
    assert.deepStrictEqual(left, [Math.floor(tash(17, 4, 12) / H), Math.floor(tash(17, 15, 0) / H)], 'D1 пақирлари ўчди');
  });

  // ── Кўришлар «жами» (эга 2026-12-17) ──
  const VA = '998901000011';
  const VB = '998902000022';
  const sst = (owner, day, d) => db.doc(`shop_stats/${owner}_${day}`).set({ ownerPhone: owner, day, ...d });
  const tot = async (owner) => { const x = await get(`shop_stats_total/${owner}`); return x && { s: x.shopViews, p: x.productViews, t: x.throughDay }; };

  await check('C11 «жами» кунлик ишда: биринчи иш тарихни йиғади (бугун — йўқ), қайта/узилган иш икки марта қўшмайди, эртаси — фақат кеча', async () => {
    await clearEmulator();
    await db.doc('settings/daily_digest').set({ stage: 'public' });
    const tash = (d, hh, mm) => Date.UTC(2026, 11, d, hh - 5, mm);
    await sst(VA, '20261214', { shopViews: 3, productViews: 1 });
    await sst(VA, '20261215', { shopViews: 2 });
    await sst(VA, '20261216', { productViews: 4 });
    await sst(VA, '20261217', { shopViews: 9 }); // D1 пайтида «бугун» — йиғилмайди
    await sst(VB, '20261216', { shopViews: 1 });
    await db.doc('shop_stats/x_20261216').set({ ownerPhone: '901', day: '20261216', shopViews: 50 }); // бузуқ эга — ташланади
    const D1 = tash(17, 4, 17);
    const r1 = await run(D1);
    assert.strictEqual(r1.result, 'ok', JSON.stringify(r1));
    assert.deepStrictEqual(r1.views, { through: '20261216', rows: 5, owners: 2, written: 2, capped: false });
    assert.deepStrictEqual(await tot(VA), { s: 5, p: 5, t: '20261216' });
    assert.deepStrictEqual(await tot(VB), { s: 1, p: 0, t: '20261216' });
    assert.strictEqual((await get('daily_digest_state/main')).viewsThroughDay, '20261216');
    assert.deepStrictEqual(await ids('shop_stats_total'), [VA, VB]);
    // Мажбурий қайта иш шу куни — курсор кеча: ўқиш ҳам, ёзиш ҳам йўқ.
    const r2 = await run(D1 + 60000, { force: true });
    assert.deepStrictEqual(r2.views, { through: '20261216', rows: 0, owners: 0, written: 0, capped: false });
    // Узилиш: эга ҳужжатлари ёзилган, умумий курсор сақланмаган (эски) — қайта иш ҳеч кимга икки марта қўшмайди.
    await db.doc('daily_digest_state/main').update({ viewsThroughDay: '20261213' });
    const r3 = await run(D1 + 120000, { force: true });
    assert.strictEqual(r3.views.written, 0, JSON.stringify(r3.views));
    assert.strictEqual(r3.views.rows, 5);
    assert.deepStrictEqual(await tot(VA), { s: 5, p: 5, t: '20261216' });
    assert.deepStrictEqual(await tot(VB), { s: 1, p: 0, t: '20261216' });
    assert.strictEqual((await get('daily_digest_state/main')).viewsThroughDay, '20261216');
    // Эртаси 04:17: фақат 17-кун қўшилади; кўриши бўлмаган эга ҳужжати тегилмайди.
    await sst(VA, '20261218', { shopViews: 70 }); // D2 пайтида «бугун»
    const r4 = await run(tash(18, 4, 17));
    assert.deepStrictEqual(r4.views, { through: '20261217', rows: 1, owners: 1, written: 1, capped: false });
    assert.deepStrictEqual(await tot(VA), { s: 14, p: 5, t: '20261217' });
    assert.deepStrictEqual(await tot(VB), { s: 1, p: 0, t: '20261216' });
    assert.strictEqual((await get('daily_digest_state/main')).viewsThroughDay, '20261217');
  });

  await check('C12 «жами» ҳажм чегараси: саҳифалаб ўқийди, чегара ошса кун чегарасида тўхтайди, кейинги ишлар давом этади; тарих бўш — кечагача', async () => {
    await clearEmulator();
    const N = Date.UTC(2026, 11, 20, 4 - 5, 17); // 20-кун 04:17 Тошкент → кеча = 19-кун
    const days = ['20261216', '20261217', '20261218'];
    for (const d of days) { await sst(VA, d, { shopViews: 1 }); await sst(VB, d, { productViews: 2 }); }
    const acc = (throughDay) => dd.accumulateViewTotals(db, admin, { nowMs: N, throughDay, page: 2, maxRows: 3 });
    const a1 = await acc(null);
    assert.deepStrictEqual(a1, { through: '20261216', from: '20261216', rows: 4, owners: 2, written: 2, capped: true });
    const a2 = await acc(a1.through);
    assert.deepStrictEqual(a2, { through: '20261217', from: '20261217', rows: 4, owners: 2, written: 2, capped: true });
    const a3 = await acc(a2.through);
    assert.deepStrictEqual(a3, { through: '20261219', from: '20261218', rows: 2, owners: 2, written: 2, capped: false });
    assert.deepStrictEqual(await tot(VA), { s: 3, p: 0, t: '20261219' });
    assert.deepStrictEqual(await tot(VB), { s: 0, p: 6, t: '20261219' });
    assert.deepStrictEqual(await acc(a3.through), { through: '20261219', from: null, rows: 0, owners: 0, written: 0, capped: false });
    await clearEmulator();
    assert.deepStrictEqual(await acc(null), { through: '20261219', from: null, rows: 0, owners: 0, written: 0, capped: false });
  });

  await check('C13 ҳисоб ўчирилди (эга 2026-12-17 «ҳа»): ўқиш ва ёзиш орасида манба кунлик ҳужжатлари ўчса — жами ҚАЙТА ЯРАТИЛМАЙДИ ва янгиланмайди; бошқа эга — одатдагидек', async () => {
    await clearEmulator();
    const N = Date.UTC(2026, 11, 17, 4 - 5, 17); // 17-кун 04:17 Тошкент → кеча = 16-кун
    const acc = (afterRead) => dd.accumulateViewTotals(db, admin, { nowMs: N, throughDay: '20261214', afterRead });
    const wipe = async (owner) => { // account_deletion_content `delete_view_stats` тартиби: аввал кунлик ҳужжатлар
      const s = await db.collection('shop_stats').where('ownerPhone', '==', owner).get();
      for (const d of s.docs) await d.ref.delete();
    };
    // 1) Жами ҳали йўқ — иш қаторларни ўқиган, ҳисоб шу орада ўчди: VA учун жами яратилмайди.
    await sst(VA, '20261215', { shopViews: 3 });
    await sst(VA, '20261216', { productViews: 2 });
    await sst(VB, '20261216', { shopViews: 1 });
    const a1 = await acc(() => wipe(VA));
    assert.deepStrictEqual(a1, { through: '20261216', from: '20261215', rows: 3, owners: 2, written: 1, gone: 1, capped: false });
    assert.strictEqual(await tot(VA), null, 'ўчган ҳисобга жами яратилди');
    assert.deepStrictEqual(await tot(VB), { s: 1, p: 0, t: '20261216' });
    // 2) Жами бор, кунлик ҳужжатлар ўчди (жамини ўчириш қадами ҳали етиб келмаган) — жами ЯНГИЛАНМАЙДИ.
    await clearEmulator();
    await db.doc(`shop_stats_total/${VA}`).set({ ownerPhone: VA, shopViews: 100, productViews: 7, throughDay: '20261214' });
    await sst(VA, '20261215', { shopViews: 3 });
    await sst(VA, '20261216', { productViews: 2 });
    const a2 = await acc(() => wipe(VA));
    assert.deepStrictEqual(a2, { through: '20261216', from: '20261215', rows: 2, owners: 1, written: 0, gone: 1, capped: false });
    assert.deepStrictEqual(await tot(VA), { s: 100, p: 7, t: '20261214' });
    // 3) Фақат энг эски кун ўчган (ўчириш ярмида) — охирги кун бор: жами ёзилади; ўчириш қадами кейин жамини ҳам ўчиради.
    await db.doc(`shop_stats/${VA}_20261215`).set({ ownerPhone: VA, day: '20261215', shopViews: 3 });
    await db.doc(`shop_stats/${VA}_20261216`).set({ ownerPhone: VA, day: '20261216', productViews: 2 });
    const a3 = await acc(() => db.doc(`shop_stats/${VA}_20261215`).delete());
    assert.deepStrictEqual(a3, { through: '20261216', from: '20261215', rows: 2, owners: 1, written: 1, capped: false });
    assert.deepStrictEqual(await tot(VA), { s: 103, p: 9, t: '20261216' });
  });

  // ── getMyDigest ──
  const ME = '998901000001';
  const OTHER = '998902000002';
  const STRANGER = '998903000003'; // тестер эмас
  const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });
  const call = (data, ctx) => fns.getMyDigest.run(data, ctx);
  const now = Date.now();
  const today = h.dateKeyOf(now);

  await check('G1 авторизация: кирмаган ва аноним (телефонсиз) — UNAUTHENTICATED; terms массив эмас — INVALID_REQUEST', async () => {
    await expectCode(call({}, {}), 'UNAUTHENTICATED');
    await expectCode(call({}, { auth: { uid: 'anon1', token: { firebase: { sign_in_provider: 'anonymous' } } } }), 'UNAUTHENTICATED');
    await expectCode(call({ terms: 'шакар' }, ctxOf(ME)), 'INVALID_REQUEST');
  });

  await check('G2 босқич: тестер эмас / профилсиз — enabled:false (маълумот йўқ)', async () => {
    await db.doc('settings/daily_digest').set({ stage: 'internal', internalPhones: [ME] });
    await db.doc(`users/${STRANGER}`).set({ districtId: 'gurlan' });
    assert.deepStrictEqual(await call({}, ctxOf(STRANGER)), { ok: true, enabled: false });
    assert.deepStrictEqual(await call({}, ctxOf('998904000004')), { ok: true, enabled: false });
  });

  // Кўришлар кун калитлари (shop_stats.dayKey шакли — yyyymmdd).
  const tKey = today.replace(/-/g, '');
  const yKey = dd.shiftDayKey(tKey, -1);
  const dbyKey = dd.shiftDayKey(tKey, -2);

  await check('G2b кўришлар «жами» (эга 2026-12-17): бугун 0 — қатор йўқ; курсор йўқ ёки эскирган — фақат «бугун»; 00:00–04:17 (курсор — кечадан олдин) — кеча ҳужжати қўшилади', async () => {
    await db.doc(`users/${ME}`).set({ districtId: 'gurlan', regionId: 'xorazm' });
    // Бугун кўриш йўқ — «жами» бўлса ҳам қатор йўқ (жами ўқилмайди).
    await db.doc(`shop_stats_total/${ME}`).set({ ownerPhone: ME, shopViews: 100, productViews: 20, throughDay: dbyKey });
    assert.strictEqual((await call({}, ctxOf(ME))).waiting.views, null);
    await db.doc(`shop_stats/${ME}_${tKey}`).set({ ownerPhone: ME, day: tKey, shopViews: 24, productViews: 7 });
    await db.doc(`shop_stats/${ME}_${yKey}`).set({ ownerPhone: ME, day: yKey, shopViews: 5, productViews: 1 });
    // Курсор йўқ (кунлик иш ҳали ишламаган) — фақат «бугун».
    await db.doc('daily_digest_state/main').set({ hashes: {} });
    assert.deepStrictEqual((await call({}, ctxOf(ME))).waiting.views, { today: { shop: 24, product: 7 } });
    // Курсор — кечадан олдинги кун (бугунги иш ҳали ишламаган): жами = 100 + кеча 5 + бугун 24; 20 + 1 + 7.
    await db.doc('daily_digest_state/main').set({ viewsThroughDay: dbyKey }, { merge: true });
    assert.deepStrictEqual((await call({}, ctxOf(ME))).waiting.views, { today: { shop: 24, product: 7 }, total: { shop: 129, product: 28 } });
    // Узилган иш: эга ҳужжати курсордан олдинда (throughDay = кечадан олдинги кун) — оралиқ эга ҳужжатидан ҳисобланади.
    await db.doc('daily_digest_state/main').set({ viewsThroughDay: dd.shiftDayKey(tKey, -3) }, { merge: true });
    assert.deepStrictEqual((await call({}, ctxOf(ME))).waiting.views, { today: { shop: 24, product: 7 }, total: { shop: 129, product: 28 } });
    // Иш 2 кун ишламаган (курсор ва эга ҳужжати — 3 кун олдин) — жами берилмайди (нотўғри сон йўқ), «бугун» — ўзгаришсиз.
    await db.doc(`shop_stats_total/${ME}`).update({ throughDay: dd.shiftDayKey(tKey, -3) });
    assert.deepStrictEqual((await call({}, ctxOf(ME))).waiting.views, { today: { shop: 24, product: 7 } });
    // Бошқанинг жами — ҳеч қачон аралашмайди.
    await db.doc(`shop_stats_total/${OTHER}`).set({ ownerPhone: OTHER, shopViews: 9999, productViews: 9999, throughDay: yKey });
  });

  await check('G3 фақат ўз маълумоти: ♥ арзонлашган, қидирув сони, жўнатмалар, туғилган кун — бошқа одам телефони/исми йўқ', async () => {
    await db.doc(`users/${ME}`).set({ districtId: 'gurlan', regionId: 'xorazm' });
    await db.doc(`users/${OTHER}`).set({ districtId: 'gurlan' });
    const fav = (uid, item, price, at) => db.doc(`users/${uid}/favorites/tv_shop_items_${item}`)
      .set({ collection: 'tv_shop_items', itemId: item, title: 't', price, addedAt: TS.fromMillis(at) });
    await db.doc('tv_shop_items/p1').set({ status: 'active', price: 12500, ownerPhone: OTHER, createdAt: TS.fromMillis(now - 48 * H) });
    await db.doc('tv_shop_items/p2').set({ status: 'active', price: 30000, ownerPhone: OTHER, createdAt: TS.fromMillis(now - 48 * H) });
    await db.doc('tv_shop_items/p3').set({ status: 'blocked', price: 100, ownerPhone: OTHER, createdAt: TS.fromMillis(now - 48 * H) });
    await fav(ME, 'p1', 14000, now - 3 * H);
    await fav(ME, 'p2', 30000, now - 2 * H);
    await fav(ME, 'p3', 14000, now - 1 * H);
    await fav(OTHER, 'p2', 99000, now - 1 * H); // бошқанинг ♥ — кўринмаслиги керак
    for (const [id, tok, ago] of [['c1', 'cobalt', 2], ['c2', 'cobalt', 5], ['c3', 'cobalt', 30], ['c4', 'nexia', 1]]) {
      await db.doc(`tv_shop_items/${id}`).set({ status: 'active', price: 1, ownerPhone: OTHER, searchTokens: [tok, 'chevrolet'],
        createdAt: TS.fromMillis(now - ago * H) });
    }
    await db.doc(`shop_stats/${ME}_${tKey}`).set({ ownerPhone: ME, day: tKey, shopViews: 24, productViews: 7 });
    // Курсор = кеча (бугунги 04:17 иши ўтган): жами = эга ҳужжати (кечагача) + бугун; кеча ҳужжати қайта ўқилмайди.
    await db.doc('daily_digest_state/main').set({ viewsThroughDay: yKey }, { merge: true });
    await db.doc(`shop_stats_total/${ME}`).set({ ownerPhone: ME, shopViews: 105, productViews: 21, throughDay: yKey });
    await db.doc('logistics_orders/o1').set({ ownerId: ME, status: 'in_transit', createdAt: TS.fromMillis(now - H),
      recipient: { phone: OTHER, name: 'Vali' }, origin: { regionId: 'xorazm', districtId: 'gurlan', address: 'кўча 1' },
      destination: { regionId: 'toshkent_sh', districtId: 'chilonzor', address: 'уй 2' } });
    await db.doc('logistics_orders/o2').set({ ownerId: OTHER, status: 'ready', createdAt: TS.fromMillis(now - H),
      recipient: { phone: ME, name: 'Me' }, origin: { regionId: 'toshkent_sh', districtId: 'chilonzor' }, destination: { regionId: 'xorazm', districtId: 'gurlan' } });
    await db.doc('logistics_orders/o3').set({ ownerId: OTHER, status: 'in_transit', createdAt: TS.fromMillis(now - H),
      recipient: { phone: '998905000005' }, origin: {}, destination: {} });
    const md3 = h.birthdayMdTargets(today, 3).mds[0];
    await db.doc(`${h.BD_INDEX}/${ME}_rel1`).set({ ownerId: ME, personId: 'rel1', md: md3 });
    await db.doc(`${h.BD_INDEX}/${OTHER}_rel9`).set({ ownerId: OTHER, personId: 'rel9', md: md3 });

    const r = await call({ terms: ['Chevrolet Cobalt', 'Nexia 3', 'Nexia'] }, ctxOf(ME));
    assert.strictEqual(r.enabled, true);
    assert.strictEqual(r.districtId, 'gurlan');
    assert.deepStrictEqual(r.waiting.favoriteDrops.map((x) => [x.itemId, x.oldPrice, x.newPrice]), [['p1', 14000, 12500]]);
    // «chevrolet» токени: c1, c2, c4 (24 соатда), c3 — 30 соат олдин (саналмайди). «Nexia 3» → «nexia»: c4.
    const byTerm = Object.fromEntries(r.waiting.searches.map((x) => [x.term, x.count]));
    assert.deepStrictEqual(byTerm, { 'Chevrolet Cobalt': 3, 'Nexia 3': 1 });
    assert.deepStrictEqual(r.waiting.views, { today: { shop: 24, product: 7 }, total: { shop: 129, product: 28 } });
    assert.deepStrictEqual(plain(r.waiting.parcels).map((p) => [p.orderId, p.role, p.status]), [['o1', 'sent', 'in_transit'], ['o2', 'incoming', 'ready']]);
    assert.deepStrictEqual(r.waiting.birthdays, [{ personId: 'rel1', daysLeft: 3 }]);
    const json = JSON.stringify(r);
    for (const pii of [OTHER, '998905000005', 'Vali', 'кўча', 'уй 2', ME]) assert.ok(!json.includes(pii), `жавобда ПИИ: ${pii}`);
  });

  await check('G4 қидирув сўзлари сақланмайди: callable ҳеч қандай ҳужжат ёзмайди', async () => {
    const cols = async () => (await db.listCollections()).map((c) => c.id).sort();
    const before = await cols();
    const snapBefore = (await db.collection(`users/${ME}/favorites`).get()).size;
    await call({ terms: ['махфий қидирув сўзи'] }, ctxOf(ME));
    assert.deepStrictEqual(await cols(), before);
    assert.strictEqual((await db.collection(`users/${ME}/favorites`).get()).size, snapBefore);
    const u = await get(`users/${ME}`);
    assert.ok(!JSON.stringify(u).includes('махфий'));
  });

  const ok = results.filter(Boolean).length;
  console.log(`\n${ok} passed, ${results.length - ok} failed`);
  process.exit(ok === results.length ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
