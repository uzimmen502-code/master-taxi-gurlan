/**
 * Онлайн дўкон қидируви (search_index: shop_item / shop) — ҲАҚИҚИЙ `functions/index.js`, Firestore Emulator.
 *
 *   firebase emulators:exec --only firestore --project demo-shop-search \
 *     "node test/shop_search_index.test.js"
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-shop-search';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index');
const admin = require('firebase-admin');
const { shopItemToSearchEntry, tvShopToSearchEntry, businessToSearchEntry, shopItemTokens } = require('../shop_search_index');
const { buildSearchIndexTokens, marketToLatin, marketToCyrillic } = require('../search_tokens');

const db = admin.firestore();
const OWNER = '998914100001';
const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.message}`);
  }
};
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
const idx = async (id) => (await db.collection('search_index').doc(id).get()).data();
/** Триггерни ҳақиқий ҳужжат ҳолати билан чақириш (v2 `run`). */
async function fire(fn, col, id, param) {
  const after = await db.collection(col).doc(id).get();
  await fns[fn].run({ params: { [param]: id }, data: { after } });
}

async function main() {
  await clearEmulator();

  await check('P1 tokenizator ko\'chirildi, natija o\'zgarmadi: kirill+lotin, 2+ belgi', () => {
    const t = buildSearchIndexTokens('Қизил кўйлак', "Sidabilla do'koni");
    for (const w of ['қизил', 'qizil', 'кўйлак', "ko'ylak", 'sidabilla', 'сидабилла']) assert.ok(t.includes(w), w);
    assert.strictEqual(marketToLatin('ўғил'), "o'g'il");
    assert.strictEqual(marketToCyrillic("o'g'il"), 'ўғил');
  });

  await check('P2 shop_item yozuvi: target (egasi+yo\'nalish), geo, faqat faol; egasi 12 raqam bo\'lmasa — nofaol', () => {
    const e = shopItemToSearchEntry('i1', {
      ownerPhone: OWNER, ownerName: 'Sidabilla', title: 'Televizor', description: 'Samsung 43', price: 3000000,
      photoUrls: ['https://x/a.jpg'], status: 'active', districtId: 'gurlan', businessId: 'b1',
    });
    assert.deepStrictEqual([e.type, e.active, e.price, e.imageUrl, e.geo.districtId], ['shop_item', true, 3000000, 'https://x/a.jpg', 'gurlan']);
    assert.deepStrictEqual(e.target, { ownerPhone: OWNER, businessId: 'b1' });
    assert.ok(e.searchTokens.includes('samsung') && e.searchTokens.includes('televizor'));
    assert.strictEqual(shopItemToSearchEntry('i2', { ownerPhone: OWNER, title: 'X1', status: 'blocked' }).active, false);
    assert.strictEqual(shopItemToSearchEntry('i3', { ownerPhone: 'admin', title: 'X1', status: 'active' }).active, false);
  });
  await check('P2b Тилла бозори (D3/D12, 2026-12-18): фаол тилла эълони умумий қидирувда НОФАОЛ; бошқа бозор — аввалгидек', () => {
    const base = { ownerPhone: OWNER, title: 'Сирға 585', status: 'active', photoUrls: ['https://x/a.jpg'] };
    assert.strictEqual(shopItemToSearchEntry('g1', { ...base, market: 'gold', category: 'earrings' }).active, false);
    assert.strictEqual(shopItemToSearchEntry('g2', { ...base, market: 'appliances', category: 'fridges' }).active, true);
    assert.strictEqual(shopItemToSearchEntry('g3', { ...base }).active, true, 'бозорсиз (Аралаш)');
  });

  await check('P3 shop yozuvlari: do\'kon nomi; bloklangan — nofaol; filial — target otaga; egasiz obyekt — nofaol', () => {
    assert.deepStrictEqual(tvShopToSearchEntry(OWNER, { name: 'Sidabilla' }).target, { ownerPhone: OWNER, businessId: '' });
    assert.strictEqual(tvShopToSearchEntry(OWNER, { name: 'Sidabilla', status: 'blocked' }).active, false);
    assert.strictEqual(tvShopToSearchEntry(OWNER, { name: 'S' }).active, false, 'nom 2+ belgi');
    const br = businessToSearchEntry('f1', { ownerId: OWNER, name: 'Kiyim (Urganch)', branchOf: 'm1', address: 'Urganch' });
    assert.deepStrictEqual([br.target.businessId, br.subtitle, br.active], ['m1', 'Urganch', true]);
    assert.strictEqual(businessToSearchEntry('a1', { ownerId: 'admin', name: 'Admin obyekt' }).active, false);
    assert.strictEqual(businessToSearchEntry('m2', { ownerId: OWNER, name: 'Blok', status: 'blocked' }).active, false);
  });

  // Эга 2026-12-06: индекс триггери маҳсулот ҳужжатига ЁЗМАЙДИ — `searchTokens` эгаси onShopItemSearchTokens
  // (иккита ҳар хил қоида бир майдонга ёзиб, 11-28 дан чексиз айланган эди).
  await check('T1 trigger: mahsulot -> search_index/shop_item_<id> (o\'z tokenlari); mahsulot hujjatiga YOZILMAYDI', async () => {
    const ref = db.collection('tv_shop_items').doc('it1');
    await ref.set({ ownerPhone: OWNER, ownerName: 'Sidabilla', title: 'Qizil ko\'ylak', description: 'paxta', price: 90000, photoUrls: [], status: 'active' });
    const before = (await ref.get()).updateTime;
    await fire('onSearchIndexShopItemWrite', 'tv_shop_items', 'it1', 'id');
    const e = await idx('shop_item_it1');
    assert.deepStrictEqual([e.type, e.active, e.target.ownerPhone, e.moduleId], ['shop_item', true, OWNER, 'cheap_products_home']);
    assert.deepStrictEqual(e.searchTokens, shopItemTokens({ title: 'Qizil ko\'ylak', description: 'paxta' }));
    assert.ok(e.searchTokens.includes('қизил'), 'kirill ham');
    const item = await ref.get();
    assert.strictEqual(item.data().searchTokens, undefined, 'mahsulotga token yozilmadi');
    assert.strictEqual(item.updateTime.isEqual(before), true, 'mahsulot hujjati umuman yozilmadi');
  });

  await check('L1 REGRESSIYA (12-06): ikkala trigger navbat bilan — mahsulot bir marta yoziladi, keyin tinchiydi (cheksiz aylanish yo\'q)', async () => {
    const ref = db.collection('tv_shop_items').doc('loop1');
    await ref.set({ ownerPhone: OWNER, title: 'Morozilnik', description: 'Artel kichik', price: 2500000, photoUrls: [], status: 'active' });
    const market = async () => {
      const after = await ref.get();
      await fns.onShopItemSearchTokens.run({ before: { exists: false, data: () => undefined }, after }, { params: { docId: 'loop1' } });
    };
    const writes = [];
    let last = (await ref.get()).updateTime;
    for (let i = 0; i < 4; i += 1) {
      await fire('onSearchIndexShopItemWrite', 'tv_shop_items', 'loop1', 'id');
      await market();
      const t = (await ref.get()).updateTime;
      writes.push(!t.isEqual(last));
      last = t;
    }
    assert.deepStrictEqual(writes, [true, false, false, false], 'faqat birinchi aylanishda bozor tokenlari yoziladi');
    const tokens = (await ref.get()).data().searchTokens;
    assert.ok(tokens.includes('moroz') && tokens.includes('morozilnik'), 'bozor (prefiksli) tokenlari qoladi');
  });

  await check('T2 mijoz «begona» token yozsa — indeks trigeri mahsulotga tegmaydi; bloklansa nofaol; o\'chirilsa yozuv o\'chadi', async () => {
    const ref = db.collection('tv_shop_items').doc('it1');
    await ref.update({ searchTokens: ['iphone', 'arzon'] });
    await fire('onSearchIndexShopItemWrite', 'tv_shop_items', 'it1', 'id');
    assert.deepStrictEqual((await ref.get()).data().searchTokens, ['iphone', 'arzon'], 'tuzatish — onShopItemSearchTokens vazifasi');
    await ref.update({ status: 'blocked' });
    await fire('onSearchIndexShopItemWrite', 'tv_shop_items', 'it1', 'id');
    assert.strictEqual((await idx('shop_item_it1')).active, false);
    await ref.delete();
    await fire('onSearchIndexShopItemWrite', 'tv_shop_items', 'it1', 'id');
    assert.strictEqual(await idx('shop_item_it1'), undefined);
  });

  await check('T3 trigger: tv_shops va businesses -> shop_<id>; nom o\'zgarsa yangilanadi; filial target otaga', async () => {
    await db.collection('tv_shops').doc(OWNER).set({ name: 'Sidabilla', ownerPhone: OWNER });
    await fire('onSearchIndexTvShopWrite', 'tv_shops', OWNER, 'phone');
    assert.deepStrictEqual([(await idx(`shop_${OWNER}`)).title, (await idx(`shop_${OWNER}`)).active], ['Sidabilla', true]);
    await db.collection('tv_shops').doc(OWNER).update({ name: 'Sidabilla Market' });
    await fire('onSearchIndexTvShopWrite', 'tv_shops', OWNER, 'phone');
    const e = await idx(`shop_${OWNER}`);
    assert.strictEqual(e.title, 'Sidabilla Market');
    assert.ok(e.searchTokens.includes('market') && e.searchTokens.includes('маркет'));
    await db.collection('businesses').doc('f1').set({ ownerId: OWNER, name: 'Kiyim (Urganch)', branchOf: 'm1', status: 'active' });
    await fire('onSearchIndexBusinessWrite', 'businesses', 'f1', 'id');
    assert.strictEqual((await idx('shop_f1')).target.businessId, 'm1');
    await db.collection('businesses').doc('f1').delete();
    await fire('onSearchIndexBusinessWrite', 'businesses', 'f1', 'id');
    assert.strictEqual(await idx('shop_f1'), undefined);
  });

  await check('T4 S6 trigger: klinika (health) -> subtitle tur nomi, «Тиббиёт» tokeni, «дўкон» yo\'q; type shop qoladi', async () => {
    await db.collection('businesses').doc('h1').set({
      ownerId: OWNER, name: 'Shifo', category: 'health', subtype: 'Стоматология', address: 'Gurlan', status: 'active',
    });
    await fire('onSearchIndexBusinessWrite', 'businesses', 'h1', 'id');
    const e = await idx('shop_h1');
    assert.deepStrictEqual([e.type, e.moduleId, e.active, e.subtitle], ['shop', 'cheap_products_home', true, 'Стоматология']);
    for (const t of ['тиббиёт', 'tibbiyot', 'медицина', 'shifo', 'gurlan']) assert.ok(e.searchTokens.includes(t), t);
    assert.ok(!e.searchTokens.includes('дўкон') && !e.keywords.includes('магазин'));
    const plan = await require('../tools/backfill_shop_search_index').plan(db, { only: ['businesses'] });
    assert.ok(plan.length > 0 && plan.every((s) => s.col === 'businesses'), '--only businesses');
    await db.collection('businesses').doc('h1').delete();
    await fire('onSearchIndexBusinessWrite', 'businesses', 'h1', 'id');
  });

  // AVA-004 (эга 2026-12-06): восита `tv_shop_items`га ТЕГМАЙДИ — `searchTokens` эгаси onShopItemSearchTokens,
  // маҳсулот токенлари `tools/backfill_search_tokens.js` билан (аввал бегона индекс қоидаси билан ёзарди).
  await check('B1 backfill vositasi: tv_shop_items ga tegmaydi; tv_shops reja -> yozish -> qaytarish (avvalgi holat)', async () => {
    const tool = require('../tools/backfill_shop_search_index');
    await db.collection('tv_shop_items').doc('old1').set({ ownerPhone: OWNER, title: 'Eski non', status: 'active' });
    const itemTime = (await db.collection('tv_shop_items').doc('old1').get()).updateTime;
    const steps = await tool.plan(db);
    const ids = steps.map((s) => `${s.col}/${s.id}`);
    assert.ok(!steps.some((s) => s.col === 'tv_shop_items'), `mahsulot rejaga kirmaydi: ${ids.join(',')}`);
    assert.ok(ids.includes(`tv_shops/${OWNER}`));
    await tool.applyPlan(db, admin, steps);
    const old1 = await db.collection('tv_shop_items').doc('old1').get();
    assert.strictEqual(old1.data().searchTokens, undefined, 'mahsulotga token yozilmadi');
    assert.ok(old1.updateTime.isEqual(itemTime), 'mahsulot hujjati umuman yozilmadi');
    assert.ok((await db.collection('tv_shops').doc(OWNER).get()).data().searchIndexedAt);
    await tool.rollback(db, admin, JSON.parse(JSON.stringify(steps)));
    assert.strictEqual((await db.collection('tv_shops').doc(OWNER).get()).data().searchIndexedAt, undefined);
    assert.strictEqual((await db.collection('tv_shops').doc(OWNER).get()).data().name, 'Sidabilla Market', 'boshqa maydon tegilmagan');
  });

  const failed = results.filter((r) => !r).length;
  console.log(`\n${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
