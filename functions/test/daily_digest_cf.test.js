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
// 2026-12-17 10:17 Тошкент (05:17Z) — соатлик тик вақти.
const T0 = Date.UTC(2026, 11, 17, 5, 17);
let seq = 0;
const put = (ms, districtId, status = 'active', type = 'ad') => db.collection('dd_src').doc(`d${++seq}`)
  .set({ createdAt: TS.fromMillis(ms), status, districtId, type, title: 'x' });
const run = (nowMs, o = {}) => dd.runDistrictDigest(db, admin, { nowMs, sources: SOURCES, ...o });

async function main() {
  await clearEmulator();

  await check('C0 index.js: dailyDigestHourly ва getMyDigest уланган', async () => {
    assert.ok(fns.dailyDigestHourly, 'dailyDigestHourly');
    assert.ok(fns.getMyDigest, 'getMyDigest');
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

  await check('C2 биринчи иш: 24 соат тўлиқ, туман бўйича гуруҳлаш, кўринмайдиган/эски/келажак/тумансиз саналмайди', async () => {
    await db.doc('settings/daily_digest').set({ stage: 'internal', internalPhones: ['998901000001'] });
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
    assert.strictEqual(st.cursorHour, Math.floor(T0 / H));
    assert.ok(Array.isArray(st.hours) && st.hours.length >= 4);
    assert.strictEqual(st.leaseUntil, undefined);
    assert.strictEqual(st.lastStats.scanned, 8, 'xiva -25 соат ўқилмайди (сўров курсордан), келажак ўқилади-ю саналмайди');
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

  await check('C5 кейинги соат: фақат курсор соатидан бери ўқилади; кечикиб тасдиқланган (курсор соатида) саналади; фақат ўзгарган туман ёзилади', async () => {
    const T1 = T0 + H;
    await put(T1 - 10 * 60000, 'gurlan'); // 11:07 — янги
    // 10:30 да яратилган pending эди, 10:50 да тасдиқланди (курсор соати 10:00–11:00 қайта саналади).
    await db.collection('dd_src').doc('late').set({ createdAt: TS.fromMillis(T0 + 13 * 60000), status: 'active', districtId: 'urganch', type: 'ad' });
    const r = await run(T1);
    assert.strictEqual(r.result, 'ok', JSON.stringify(r));
    assert.strictEqual(r.fromHour, Math.floor(T0 / H));
    assert.strictEqual(r.scanned, 3, `scanned=${r.scanned} (келажак T0+2H + 2 янги)`);
    assert.deepStrictEqual((await get('district_digest/gurlan')).news, { ads: 3, jobs: 1 });
    assert.deepStrictEqual((await get('district_digest/urganch')).news, { ads: 2 });
    assert.strictEqual(r.written, 2);
  });

  await check('C6 ойна сурилади: 24 соатдан эски пақирлар ўчади, янгилиги қолмаган туман ҳужжати ўчирилади', async () => {
    const T2 = T0 + 26 * H;
    await put(T2 - 30 * 60000, 'xiva');
    const r = await run(T2);
    assert.strictEqual(r.result, 'ok', JSON.stringify(r));
    // Ойна — соатлар бўйича [соат(T2)−23, соат(T2)]: T0 атрофидаги ҳамма нарса чиқди; фақат янги xiva қолди.
    assert.deepStrictEqual(await ids('district_digest'), ['xiva']);
    assert.deepStrictEqual((await get('district_digest/xiva')).news, { ads: 1 });
    assert.strictEqual(await get('district_digest_meta/national'), null);
    const st = await get('daily_digest_state/main');
    const winStart = Math.floor(T2 / H) - 23;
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
    await db.doc(`shop_stats/${ME}_${today.replace(/-/g, '')}`).set({ shopViews: 24, productViews: 7 });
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
    assert.deepStrictEqual(r.waiting.views, { today: { shop: 24, product: 7 } });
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
