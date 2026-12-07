/**
 * Муддати ўтган Аралаш эълони — 3 ойдан кейин расм тозалаш (эга 2026-12-07): `expired_photo_purge.js` + ҲАҚИҚИЙ
 * `index.js` (renewMarketListing PHOTOS_REQUIRED, onShopItemModeration қулфи, marketListingsExpirySweep муддат белгиси),
 * Firestore Emulator. Storage ўчириш — сохта (ёзиб олинади).
 *
 *   firebase emulators:exec --only firestore --project demo-photo-purge "node test/expired_photo_purge_cf.test.js"
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-photo-purge';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index');
const admin = require('firebase-admin');
const purge = require('../expired_photo_purge');

const db = admin.firestore();
const TS = admin.firestore.Timestamp;
const DAY = 24 * 60 * 60 * 1000;
const BUCKET = 'demo-photo-purge.appspot.com';
const OWNER = '998901112233';
const OTHER = '998907776655';
const NOW = Date.UTC(2027, 3, 1, 9, 0, 0);
const url = (p) => `https://firebasestorage.googleapis.com/v0/b/${BUCKET}/o/${encodeURIComponent(p)}?alt=media&token=t`;
const ctxOf = (ph) => ({ auth: { uid: `uid_${ph}`, token: { phone_number: `+${ph}` } } });
const canon = (v) => { const d = String(v || '').replace(/\D/g, ''); return d.length === 9 ? `998${d}` : d; };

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
const get = async (col, id) => (await db.collection(col).doc(id).get()).data();

let deleted = [];
let failPaths = new Set();
const svc = (nowMs = NOW) => purge.createExpiredPhotoPurge({
  db, admin, canon, buckets: [BUCKET], now: () => nowMs, log: () => {},
  deleteObject: async (o) => {
    if (failPaths.has(o.path)) throw new Error('storage down');
    deleted.push(o.path);
  },
});
const tvItem = (daysAgo, extra = {}) => ({
  ownerPhone: OWNER, title: 'Tovar', status: 'expired', kind: 'product', price: 100,
  photoUrls: [url(`tv_shop/${OWNER}/a.jpg`), url(`tv_shop/${OWNER}/b.jpg`)], photoUrl: url(`tv_shop/${OWNER}/a.jpg`),
  expiredAt: TS.fromMillis(NOW - daysAgo * DAY), [purge.DUE]: TS.fromMillis(NOW - daysAgo * DAY + 90 * DAY), ...extra,
});

async function main() {
  await clearEmulator();
  await db.collection('users').doc(OWNER).set({ role: 'user', appLang: 'uz_Latn' });

  await check('X1 marketListingsExpirySweep: Аралаш active ўтган → expired + photoPurgeDueAt ≈ now + 90 кун; бозор маҳсулоти — белгисиз', async () => {
    const past = TS.fromMillis(Date.now() - 60 * 1000);
    await db.collection('tv_shop_items').doc('sw1').set({ ownerPhone: OWNER, title: 'A', status: 'active', photoUrls: ['x'], expiresAt: past });
    await db.collection('tv_shop_items').doc('sw2').set({ ownerPhone: OWNER, title: 'B', status: 'active', market: 'meat', photoUrls: ['x'], expiresAt: past });
    const t0 = Date.now();
    await fns.marketListingsExpirySweep.run({}, {});
    const a = await get('tv_shop_items', 'sw1');
    assert.strictEqual(a.status, 'expired');
    const due = a[purge.DUE].toMillis();
    assert.ok(due >= t0 + 90 * DAY - 5000 && due <= Date.now() + 90 * DAY + 5000, `due ${due}`);
    assert.deepStrictEqual(a.photoUrls, ['x'], 'rasm darhol tegildi');
    const b = await get('tv_shop_items', 'sw2');
    assert.strictEqual(b.status, 'expired');
    assert.ok(!(purge.DUE in b));
  });

  await clearEmulator();
  await db.collection('users').doc(OWNER).set({ role: 'user', appLang: 'uz_Latn' });
  await db.collection('tv_shop_items').doc('d89').set(tvItem(89));
  await db.collection('tv_shop_items').doc('d91').set(tvItem(91, {
    photoUrls: [url(`tv_shop/${OWNER}/a91.jpg`), url(`tv_shop/${OWNER}/b91.jpg`)], photoUrl: url(`tv_shop/${OWNER}/a91.jpg`),
  }));
  await db.collection('tv_shop_items').doc('reopened').set(tvItem(120, { status: 'pending', moderationReason: 'renew' }));
  await db.collection('tv_shop_items').doc('active').set(tvItem(120, { status: 'active' }));
  await db.collection('tv_shop_items').doc('market').set(tvItem(120, { market: 'livestock' }));
  await db.collection('tv_shop_items').doc('biz').set(tvItem(120, { businessId: 'b1' }));
  await db.collection('tv_shop_items').doc('unk_future').set(tvItem(0, { expiredAt: null, [purge.DUE]: TS.fromMillis(NOW + 30 * DAY) }));
  await db.collection('tv_shop_items').doc('unk_due').set(tvItem(0, {
    expiredAt: null, [purge.DUE]: TS.fromMillis(NOW - DAY),
    photoUrls: [url(`tv_shop/${OWNER}/u.jpg`)], photoUrl: null,
  }));
  // Бошқа ҳужжат ишлатаётган расм ва бегона папка
  await db.collection('tv_shop_items').doc('shared').set(tvItem(100, {
    photoUrls: [url(`tv_shop/${OWNER}/s.jpg`), url(`tv_shop/${OTHER}/v.jpg`), 'https://example.com/x.jpg'], photoUrl: null,
  }));
  await db.collection('tv_shop_items').doc('user_of_s').set({ ownerPhone: OWNER, status: 'active', photoUrls: [url(`tv_shop/${OWNER}/s.jpg`)] });
  // Эски Аралаш эълони (ads)
  const ad = (extra) => ({
    type: 'cheap_product', ownerId: OWNER, status: 'inactive', title: 'Eski', imageUrls: [url(`ads/${OWNER}/1.jpg`)],
    autoExpiredAt: TS.fromMillis(NOW - 91 * DAY), [purge.DUE]: TS.fromMillis(NOW - DAY), ...extra,
  });
  await db.collection('ads').doc('ad91').set(ad({}));
  await db.collection('ads').doc('adRejected').set(ad({ adminRejected: true, imageUrls: [url(`ads/${OWNER}/2.jpg`)] }));

  let stats;
  await check('X2 супуриш: 91 кун — расмлар ўчди (Storage + ҳужжат), photosPurgedAt, DUE олинди; 89 кун — тегилмади', async () => {
    deleted = [];
    stats = await svc().runPhotoPurgeSweep();
    const d91 = await get('tv_shop_items', 'd91');
    assert.deepStrictEqual(d91.photoUrls, []);
    assert.ok(!('photoUrl' in d91));
    assert.ok(d91[purge.PURGED], 'photosPurgedAt');
    assert.ok(!(purge.DUE in d91) && !(purge.PENDING in d91));
    assert.strictEqual(d91.status, 'expired', 'holat o\'zgarmasligi kerak');
    assert.strictEqual(d91.title, 'Tovar');
    assert.ok(deleted.includes(`tv_shop/${OWNER}/a91.jpg`) && deleted.includes(`tv_shop/${OWNER}/b91.jpg`), deleted.join(','));
    assert.ok(!deleted.includes(`tv_shop/${OWNER}/a.jpg`), 'boshqa e\'lonlar ishlatayotgan rasm o\'chdi');
    const d89 = await get('tv_shop_items', 'd89');
    assert.strictEqual(d89.photoUrls.length, 2, '89 kunlik rasm o\'chdi');
    assert.ok(d89[purge.DUE]);
  });
  await check('X3 қайта очилган (pending) ва фаол эълон — расм тегилмади, эскирган DUE олинди', async () => {
    for (const id of ['reopened', 'active']) {
      const d = await get('tv_shop_items', id);
      assert.strictEqual(d.photoUrls.length, 2, `${id} rasmi o'chdi`);
      assert.ok(!(purge.DUE in d), `${id} DUE qoldi`);
      assert.ok(!(purge.PURGED in d));
    }
  });
  await check('X4 бошқа бозор / бизнес каталоги — қамровда эмас: расм тегилмади', async () => {
    for (const id of ['market', 'biz']) assert.strictEqual((await get('tv_shop_items', id)).photoUrls.length, 2, id);
  });
  await check('X5 тугаш вақти номаълум: DUE келмаган — тегилмади; DUE келган — тозаланди', async () => {
    assert.strictEqual((await get('tv_shop_items', 'unk_future')).photoUrls.length, 2);
    assert.deepStrictEqual((await get('tv_shop_items', 'unk_due')).photoUrls, []);
    assert.ok(deleted.includes(`tv_shop/${OWNER}/u.jpg`));
  });
  await check('X6 бошқа ҳужжат ишлатаётган расм ва бегона папка/ташқи URL — Storage\'дан ЎЧМАДИ (ҳужжатдан олинди)', async () => {
    const s = await get('tv_shop_items', 'shared');
    assert.deepStrictEqual(s.photoUrls, []);
    for (const p of [`tv_shop/${OWNER}/s.jpg`, `tv_shop/${OTHER}/v.jpg`]) assert.ok(!deleted.includes(p), `${p} o'chib ketdi`);
    assert.strictEqual((await get('tv_shop_items', 'user_of_s')).photoUrls.length, 1);
  });
  await check('X7 ads: авто-муддати 91 кун — imageUrls тозаланди, файл ўчди; админ рад этгани — тегилмади', async () => {
    const a = await get('ads', 'ad91');
    assert.deepStrictEqual(a.imageUrls, []);
    assert.ok(a[purge.PURGED]);
    assert.ok(deleted.includes(`ads/${OWNER}/1.jpg`));
    const r = await get('ads', 'adRejected');
    assert.strictEqual(r.imageUrls.length, 1);
    assert.ok(!deleted.includes(`ads/${OWNER}/2.jpg`));
  });
  await check('X8 қайта юриш — идемпотент: ўчириш 0, сўровга тушадигани йўқ (89 кунлик — ҳали кутади)', async () => {
    deleted = [];
    const again = await svc().runPhotoPurgeSweep();
    assert.strictEqual(again.purged, 0);
    assert.strictEqual(again.scanned, 0, JSON.stringify(again));
    assert.strictEqual(deleted.length, 0);
    assert.ok(stats.purged >= 4, JSON.stringify(stats));
  });
  await check('X9 89 кунлик эълон 2 кундан кейин (91 кун) — тозаланади', async () => {
    deleted = [];
    const r = await svc(NOW + 2 * DAY).runPhotoPurgeSweep();
    assert.strictEqual(r.purged, 1, JSON.stringify(r));
    assert.deepStrictEqual((await get('tv_shop_items', 'd89')).photoUrls, []);
  });
  await check('X10 Storage хатоси: ҳужжат тозаланади, PENDING қолади; кейинги юриш (finish) файлни ўчиради ва DUE олади', async () => {
    await db.collection('tv_shop_items').doc('flaky').set(tvItem(95, { photoUrls: [url(`tv_shop/${OWNER}/f.jpg`)], photoUrl: null }));
    failPaths = new Set([`tv_shop/${OWNER}/f.jpg`]);
    deleted = [];
    const r1 = await svc().purgeOne('tv_shop_items', 'flaky');
    assert.strictEqual(r1.result, 'files_failed');
    let d = await get('tv_shop_items', 'flaky');
    assert.deepStrictEqual(d.photoUrls, []);
    assert.strictEqual(d[purge.PENDING].length, 1);
    assert.ok(d[purge.DUE]);
    failPaths = new Set();
    const r2 = await svc().runPhotoPurgeSweep();
    assert.strictEqual(r2.finish, 1, JSON.stringify(r2));
    d = await get('tv_shop_items', 'flaky');
    assert.ok(!(purge.PENDING in d) && !(purge.DUE in d));
    assert.ok(deleted.includes(`tv_shop/${OWNER}/f.jpg`));
  });
  await check('X11 renewMarketListing: тозаланган эълон расмсиз — PHOTOS_REQUIRED (3 тил), ҳолат expired қолади', async () => {
    await assert.rejects(fns.renewMarketListing.run({ collection: 'tv_shop_items', id: 'd91' }, ctxOf(OWNER)), (e) => {
      assert.strictEqual(e.details && e.details.code, 'PHOTOS_REQUIRED', e.message);
      assert.strictEqual(e.code, 'failed-precondition');
      assert.ok(e.details.messages.uz_Cyrl && e.details.messages.uz_Latn && e.details.messages.ru);
      return true;
    });
    assert.strictEqual((await get('tv_shop_items', 'd91')).status, 'expired');
  });
  await check('X12 расм қайта қўшилгач renew ўтади (pending); тозаланмаган expired — аввалгидек', async () => {
    await db.collection('tv_shop_items').doc('d91').update({ photoUrls: ['https://e.test/new.jpg'] });
    const r = await fns.renewMarketListing.run({ collection: 'tv_shop_items', id: 'd91' }, ctxOf(OWNER));
    assert.strictEqual(r.status, 'pending');
    await db.collection('tv_shop_items').doc('plain').set(tvItem(5, { photoUrls: ['p'] }));
    assert.strictEqual((await fns.renewMarketListing.run({ collection: 'tv_shop_items', id: 'plain' }, ctxOf(OWNER))).status, 'pending');
  });
  await check('X13 onShopItemModeration: тозаланган expired эълонда расмсиз таҳрир — expired қолади; расм билан — pending', async () => {
    const ref = db.collection('tv_shop_items').doc('unk_due');
    const trig = async (patch) => {
      const before = await ref.get();
      await ref.update(patch);
      const after = await ref.get();
      await fns.onShopItemModeration.run({ before, after }, { params: { itemId: 'unk_due' } });
      return (await ref.get()).data();
    };
    assert.strictEqual((await trig({ title: 'Yangi nom' })).status, 'expired');
    const d = await trig({ photoUrls: ['https://e.test/n.jpg'] });
    assert.strictEqual(d.status, 'pending', JSON.stringify(d.status));
  });
}

main().then(() => {
  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed}/${results.length} passed`);
  process.exit(failed ? 1 : 0);
}).catch((e) => { console.error(e); process.exit(1); });
