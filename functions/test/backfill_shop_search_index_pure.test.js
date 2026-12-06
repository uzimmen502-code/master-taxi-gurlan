/**
 * AVA-004 (аудит 2026-12-06, эга «тузат»): `tools/backfill_shop_search_index.js` `tv_shop_items.searchTokens`га
 * БЕГОНА қоида (`shop_search_index.shopItemTokens`) билан ёзмайди. Майдон эгаси — onShopItemSearchTokens
 * (`market_search_tokens`); маҳсулот токенлари — фақат `tools/backfill_search_tokens.js`.
 * Firestore керак эмас: режа/ёзиш/қайтариш сохта db (ёзувлар рўйхатга тушади) билан.
 *
 *   node functions/test/backfill_shop_search_index_pure.test.js
 *
 * Qulflanadi:
 *   U1 standart reja: tv_shop_items o'qilmaydi, rejada yo'q, searchTokens qadami yo'q (eski kod: bozor tokenli
 *      mahsulot ham «farqli» deb indeks qoidasi bilan qayta yozilardi)
 *   U2 applyPlan: faqat tv_shops/businesses `searchIndexedAt`
 *   U3 `only: ['tv_shop_items']` — bo'sh reja, o'qish yo'q
 *   U4 qo'lda tuzilgan tv_shop_items qadami — applyPlan rad etadi, hech narsa yozilmaydi
 *   U5 eski zaxiradan rollback: tv_shop_items qadami o'tkaziladi, tv_shops tiklanadi
 *   U6 `only: ['businesses']` va `before` (zaxira) qiymatlari avvalgidek
 */
'use strict';
const assert = require('assert');
const tool = require('../tools/backfill_shop_search_index');
const market = require('../market_search_tokens');

function fakeDb(data) {
  const reads = [];
  const updates = [];
  return {
    reads,
    updates,
    collection(name) {
      return {
        get: async () => {
          reads.push(name);
          return { docs: Object.entries(data[name] || {}).map(([id, d]) => ({ id, data: () => d })) };
        },
        doc: (id) => ({ col: name, id }),
      };
    },
    batch() {
      const ops = [];
      return {
        update: (ref, patch) => { ops.push({ col: ref.col, id: ref.id, patch }); },
        commit: async () => { updates.push(...ops); },
      };
    },
  };
}
const fakeAdmin = { firestore: { FieldValue: { serverTimestamp: () => '__ts__', delete: () => '__del__' } } };

const OWNER = '998914100001';
const ITEM = { ownerPhone: OWNER, title: 'Morozilnik', description: 'Artel kichik', status: 'active' };
const data = () => ({
  tv_shop_items: {
    // Эга триггери ёзган тўғри (бозор) токенлар — ҳеч ким қайта ёзмаслиги керак.
    good: { ...ITEM, searchTokens: market.shopItemTokens(ITEM) },
    missing: { ...ITEM, title: 'Eski non' },
  },
  tv_shops: { [OWNER]: { name: 'Sidabilla' } },
  businesses: { b1: { ownerId: OWNER, name: 'Kiyim', searchIndexedAt: 'T0' } },
});

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.message}`);
  }
};

async function main() {
  await check('U1 standart reja: tv_shop_items o\'qilmaydi va rejada yo\'q; searchTokens qadami yo\'q', async () => {
    const db = fakeDb(data());
    const steps = await tool.plan(db);
    assert.deepStrictEqual(steps.filter((s) => s.col === 'tv_shop_items').map((s) => s.id), [], 'mahsulot qadamlari');
    assert.ok(steps.every((s) => s.field === 'searchIndexedAt'), JSON.stringify(steps.map((s) => s.field)));
    assert.ok(!db.reads.includes('tv_shop_items'), `o'qilgan: ${db.reads.join(',')}`);
    assert.deepStrictEqual(steps.map((s) => `${s.col}/${s.id}`).sort(), [`businesses/b1`, `tv_shops/${OWNER}`]);
  });

  await check('U2 applyPlan: faqat tv_shops/businesses ga searchIndexedAt yoziladi', async () => {
    const db = fakeDb(data());
    const n = await tool.applyPlan(db, fakeAdmin, await tool.plan(db));
    assert.strictEqual(n, 2);
    assert.ok(db.updates.every((u) => ['tv_shops', 'businesses'].includes(u.col)), JSON.stringify(db.updates));
    assert.ok(db.updates.every((u) => JSON.stringify(Object.keys(u.patch)) === '["searchIndexedAt"]'), JSON.stringify(db.updates));
    assert.ok(db.updates.every((u) => u.patch.searchIndexedAt === '__ts__'));
  });

  await check('U3 only: [tv_shop_items] — bo\'sh reja, hech narsa o\'qilmaydi', async () => {
    const db = fakeDb(data());
    const steps = await tool.plan(db, { only: ['tv_shop_items'] });
    assert.deepStrictEqual(steps, []);
    assert.deepStrictEqual(db.reads, []);
  });

  await check('U4 qo\'lda tuzilgan tv_shop_items qadami — applyPlan rad etadi, hech narsa yozilmaydi', async () => {
    const db = fakeDb(data());
    const steps = [
      { col: 'tv_shops', id: OWNER, field: 'searchIndexedAt', before: null, value: '__server_time__' },
      { col: 'tv_shop_items', id: 'good', field: 'searchTokens', before: null, value: ['x'] },
    ];
    await assert.rejects(() => tool.applyPlan(db, fakeAdmin, steps), /tv_shop_items/);
    assert.deepStrictEqual(db.updates, []);
  });

  await check('U5 eski zaxiradan rollback: tv_shop_items o\'tkaziladi (sanog\'i bor), tv_shops tiklanadi', async () => {
    const backup = [
      { col: 'tv_shop_items', id: 'missing', field: 'searchTokens', before: null, value: ['eski', 'non'] },
      { col: 'tv_shops', id: OWNER, field: 'searchIndexedAt', before: null, value: '__server_time__' },
      { col: 'businesses', id: 'b1', field: 'searchIndexedAt', before: 'T0', value: '__server_time__' },
    ];
    const rb = tool.rollbackPlan(backup);
    assert.strictEqual(rb.skipped, 1);
    assert.deepStrictEqual(rb.steps.map((s) => s.col), ['tv_shops', 'businesses']);
    const db = fakeDb(data());
    assert.strictEqual(await tool.rollback(db, fakeAdmin, backup), 2);
    assert.deepStrictEqual(db.updates, [
      { col: 'tv_shops', id: OWNER, patch: { searchIndexedAt: '__del__' } },
      { col: 'businesses', id: 'b1', patch: { searchIndexedAt: 'T0' } },
    ]);
  });

  await check('U6 only: [businesses] va zaxira uchun before qiymatlari avvalgidek', async () => {
    const db = fakeDb(data());
    const steps = await tool.plan(db, { only: ['businesses'] });
    assert.deepStrictEqual(steps, [{ col: 'businesses', id: 'b1', field: 'searchIndexedAt', before: 'T0', value: '__server_time__' }]);
    assert.deepStrictEqual(db.reads, ['businesses']);
    const all = await tool.plan(fakeDb(data()));
    assert.strictEqual(all.find((s) => s.col === 'tv_shops').before, null);
  });

  const failed = results.filter((r) => !r).length;
  console.log(`\n${results.length - failed}/${results.length} passed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
