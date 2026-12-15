/**
 * `tv_clip_media_path.js` — соф (Firestore/Storage керак эмас).
 *   node test/tv_clip_media_path.test.js
 */
'use strict';
const assert = require('assert');
const { tvClipOwnedStoragePath } = require('../tv_clip_media_path');

const u = (path) => `https://firebasestorage.googleapis.com/v0/b/master-taxi-gurlan.firebasestorage.app/o/${encodeURIComponent(path)}?alt=media&token=x`;

// Позитив: эганинг папкаси (тўлиқ рақам, 9 рақам, + билан, қисқа синов ID).
assert.strictEqual(tvClipOwnedStoragePath(u('tv_clips/998901234567/a.mp4'), '998901234567'), 'tv_clips/998901234567/a.mp4');
assert.strictEqual(tvClipOwnedStoragePath(u('tv_clips/901234567/a.mp4'), '+998901234567'), 'tv_clips/901234567/a.mp4');
assert.strictEqual(tvClipOwnedStoragePath(u('tv_clips/+998901234567/p.jpg'), '998901234567'), 'tv_clips/+998901234567/p.jpg');
assert.strictEqual(tvClipOwnedStoragePath(u('tv_clips/55021/a.mp4'), '55021'), 'tv_clips/55021/a.mp4');
// Негатив: бошқа эга, бошқа папка, ичкари папка, йўл ўтиш, URL эмас, эга йўқ.
assert.strictEqual(tvClipOwnedStoragePath(u('tv_clips/998911111111/a.mp4'), '998901234567'), null);
assert.strictEqual(tvClipOwnedStoragePath(u('restaurant_images/x/menu.jpg'), '998901234567'), null);
assert.strictEqual(tvClipOwnedStoragePath(u('tv_clips/998901234567/sub/a.mp4'), '998901234567'), null);
assert.strictEqual(tvClipOwnedStoragePath(u('tv_clips/998901234567/../x.mp4'), '998901234567'), null);
assert.strictEqual(tvClipOwnedStoragePath('https://cdn.example.com/a.mp4', '998901234567'), null);
assert.strictEqual(tvClipOwnedStoragePath(u('tv_clips/998901234567/a.mp4'), ''), null);
// Чегара: қисқа ID фақат АЙНАН тенг бўлса (бошқа қисқа ID — йўқ).
assert.strictEqual(tvClipOwnedStoragePath(u('tv_clips/55022/a.mp4'), '55021'), null);
assert.strictEqual(tvClipOwnedStoragePath(u('tv_clips/998901234567/a.mp4'), null), null);
// 2026-12-07 (аудит): «охирги 9 рақам» солиштируви йўқ — бошқа давлат рақами ўзбек папкасини олмайди ва аксинча.
assert.strictEqual(tvClipOwnedStoragePath(u('tv_clips/998901234567/a.mp4'), '+79901234567'), null);
assert.strictEqual(tvClipOwnedStoragePath(u('tv_clips/79901234567/a.mp4'), '998901234567'), null);
// Чегара: ўзбек бўлмаган рақам ўз папкасини (рақам / + шакли) олади; 9 рақамли эга — 12 рақамли папка.
assert.strictEqual(tvClipOwnedStoragePath(u('tv_clips/79901234567/a.mp4'), '+79901234567'), 'tv_clips/79901234567/a.mp4');
assert.strictEqual(tvClipOwnedStoragePath(u('tv_clips/998901234567/a.mp4'), '901234567'), 'tv_clips/998901234567/a.mp4');
console.log('tv_clip_media_path: 16/16 OK');

// ── Телефонсиз uid папкаси (эга 2026-12-15): `tv_clips_u/<Auth uid>/<файл>` — эга телефони → uid (Auth'дан) ──
const {
  uidOwnedStoragePath, tvClipOwnedStoragePathAsync, TV_UID_MEDIA_ROOTS, isMediaRelocationPair,
} = require('../tv_clip_media_path');
const UID = 'Xq7PzR2mK9bT4wLs8VnD3cYh1J0a';
const P = '998901234567';

(async () => {
  let n = 0;
  const lookups = [];
  const uidFor = async (phone) => {
    lookups.push(phone);
    return phone === P ? UID : 'Bv5NcE1rQ8tW3yUi6oPa2sDf7GhK';
  };
  const eq = async (a, b) => {
    assert.strictEqual(await a, b);
    n += 1;
  };
  // 2026-12-15 (махфийлик 2-қисм S1): дўкон расмлари uid папкаси ҳам эга ўчирилганда тозаланади.
  assert.deepStrictEqual([...TV_UID_MEDIA_ROOTS], ['tv_clips_u', 'tv_profile_u', 'tv_shop_u']);
  n += 1;
  // isMediaRelocationPair: айни ном, телефон ↔ uid илдизи (икки йўналиш); бошқа ном/илдиз/ичкари папка — йўқ.
  assert.strictEqual(isMediaRelocationPair(u(`tv_shop/${P}/item_1.jpg`), u(`tv_shop_u/${UID}/item_1.jpg`), 'tv_shop', 'tv_shop_u'), true);
  assert.strictEqual(isMediaRelocationPair(u(`tv_shop_u/${UID}/item_1.jpg`), u(`tv_shop/${P}/item_1.jpg`), 'tv_shop', 'tv_shop_u'), true);
  assert.strictEqual(isMediaRelocationPair(u(`tv_shop/${P}/item_1.jpg`), u(`tv_shop_u/${UID}/item_2.jpg`), 'tv_shop', 'tv_shop_u'), false);
  assert.strictEqual(isMediaRelocationPair(u(`tv_shop/${P}/item_1.jpg`), u(`tv_clips_u/${UID}/item_1.jpg`), 'tv_shop', 'tv_shop_u'), false);
  assert.strictEqual(isMediaRelocationPair(u(`tv_shop/${P}/item_1.jpg`), u(`tv_shop/${P}/item_1.jpg`), 'tv_shop', 'tv_shop_u'), false);
  assert.strictEqual(isMediaRelocationPair(u(`tv_shop/${P}/item_1.jpg`), u(`tv_shop_u/${UID}/x/item_1.jpg`), 'tv_shop', 'tv_shop_u'), false);
  assert.strictEqual(isMediaRelocationPair('https://evil.example/a.jpg', u(`tv_shop_u/${UID}/a.jpg`), 'tv_shop', 'tv_shop_u'), false);
  n += 7;
  // Позитив: эганинг uid папкаси; эски телефон папкаси — аввалгидек (Auth сўралмайди).
  await eq(tvClipOwnedStoragePathAsync(u(`tv_clips_u/${UID}/1_ab.mp4`), P, uidFor), `tv_clips_u/${UID}/1_ab.mp4`);
  lookups.length = 0;
  await eq(tvClipOwnedStoragePathAsync(u(`tv_clips/${P}/a.mp4`), P, uidFor), `tv_clips/${P}/a.mp4`);
  assert.deepStrictEqual(lookups, [], 'телефон папкаси — Auth сўровисиз');
  // Негатив: бегона uid, uid топилмади (''), Auth хатоси, ичкари папка, бошқа илдиз, функция йўқ.
  await eq(tvClipOwnedStoragePathAsync(u(`tv_clips_u/Bv5NcE1rQ8tW3yUi6oPa2sDf7GhK/a.mp4`), P, uidFor), null);
  await eq(tvClipOwnedStoragePathAsync(u(`tv_clips_u/${UID}/a.mp4`), P, async () => ''), null);
  await eq(tvClipOwnedStoragePathAsync(u(`tv_clips_u/${UID}/a.mp4`), P, async () => { throw new Error('auth'); }), null);
  await eq(tvClipOwnedStoragePathAsync(u(`tv_clips_u/${UID}/x/a.mp4`), P, uidFor), null);
  await eq(tvClipOwnedStoragePathAsync(u(`tv_profile_u/${UID}/a.jpg`), P, uidFor), null);
  await eq(tvClipOwnedStoragePathAsync(u(`tv_clips_u/${UID}/a.mp4`), P), null);
  // uidOwnedStoragePath: қатъий тенглик (рақамли алиас йўқ), яроқсиз uid — рад.
  assert.strictEqual(uidOwnedStoragePath(`tv_clips_u/${UID}/a.mp4`, 'tv_clips_u', UID), `tv_clips_u/${UID}/a.mp4`);
  assert.strictEqual(uidOwnedStoragePath('tv_clips_u/79/a.mp4', 'tv_clips_u', 'Xq7P79'), null);
  assert.strictEqual(uidOwnedStoragePath('tv_clips_u/a/b/a.mp4', 'tv_clips_u', 'a/b'), null);
  assert.strictEqual(uidOwnedStoragePath(`tv_clips_u/${UID}/..`, 'tv_clips_u', UID), null);
  assert.strictEqual(uidOwnedStoragePath(`tv_clips_u//a.mp4`, 'tv_clips_u', ''), null);
  n += 5;
  console.log(`tv_clip_media_path uid: ${n}/${n} OK`);
})().catch((e) => {
  console.error(e);
  process.exit(1);
});
