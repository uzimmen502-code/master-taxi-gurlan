/**
 * Ўчирилган маҳсулот абадий қолмасин (эга 2026-12-03) — `onShopItemDeletedPurge` триггери ва
 * `tools/purge_deleted_shop_items.js` воситаси, Firestore Emulator. Storage ЧАҚИРИЛМАЙДИ: ўчириш `deleteStorageObject`
 * орқали алмаштирилади (index.js уланишида фақат ташқи URL'лар — ўтказиб юборилади); эҳтиёт учун Storage хости ўлик портга.
 *
 *   firebase emulators:exec --only firestore --project demo-shop-purge "node test/shop_item_purge_cf.test.js"
 *
 * Қулфланади: расм йўли (ўз bucket + эганинг `tv_shop/{эга}/`), бошқа ҳужжат ишлатаётган расм қолади, ҳужжат
 * транзакцияда ўчади + admin_audit (URL'сиз), идемпотент, фақат `→ deleted` ўтишида, расм хатосида ҳужжат қолади,
 * орада қайта яратилган ҳужжатга тегилмайди; восита: dry-run ёзмайди, --apply заҳирасиз рад, заҳира мавжуд бўлса рад,
 * --backup + --apply — тозалайди ва текширади.
 */
'use strict';
const assert = require('assert');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { spawnSync } = require('child_process');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
require('../../functions_demand/test/helpers/emulator_hooks').installEmulatorClosedTxRetry();
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-shop-purge';
process.env.FUNCTIONS_EMULATOR = 'true';
process.env.STORAGE_EMULATOR_HOST = 'http://127.0.0.1:1';
process.env.FIREBASE_STORAGE_EMULATOR_HOST = '127.0.0.1:1';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index');
const functions = require('firebase-functions');
const admin = require('firebase-admin');
const purge = require('../shop_item_purge');
const tool = require('../tools/purge_deleted_shop_items');

const db = admin.firestore();
const TS = admin.firestore.Timestamp;
const OWNER = '998911000001';
const OTHER = '998914000001';
const B = `${process.env.GCLOUD_PROJECT}.firebasestorage.app`;
const url = (p, bucket = B) => `https://firebasestorage.googleapis.com/v0/b/${bucket}/o/${encodeURIComponent(p)}?alt=media&token=t`;
const canon = (v) => { const d = String(v || '').replace(/\D/g, ''); return d.length === 9 ? `998${d}` : d; };

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.stack || e.message}`);
  }
};
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${
    process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
const get = async (p) => { const s = await db.doc(p).get(); return s.exists ? s.data() : null; };
const purgeAudits = async () => (await db.collection('admin_audit').where('kind', '==', 'shop_item_purge').get()).docs.map((d) => d.data());
const snapOf = (data) => ({ exists: !!data, data: () => data });
const changeOf = (before, after) => ({ before: snapOf(before), after: snapOf(after) });

/** Алмаштирилган Storage: ўчирилган йўллар рўйхати; `failPaths` — хато берадиганлари. */
function fakeStorage({ failPaths = [], onDelete } = {}) {
  const deleted = [];
  const fn = async (o) => {
    if (onDelete) await onDelete(o);
    if (failPaths.includes(o.path)) throw new Error('storage down');
    deleted.push(`${o.bucket}/${o.path}`);
  };
  return { fn, deleted };
}

function item(over = {}) {
  return { ownerPhone: OWNER, ownerName: 'Do\'kon', title: 'Olma', price: 12000, status: 'active', photoUrls: [], photoUrl: '', ...over };
}

async function main() {
  await clearEmulator();

  await check('P1 соф: photoUrlsOf (такрорсиз, importImages) ва ownShopPhotoObjectOf йўл/bucket/эга чегаралари', async () => {
    const a = url(`tv_shop/${OWNER}/a.jpg`);
    assert.deepStrictEqual(purge.photoUrlsOf({ photoUrls: [a, a, 7, ''], photoUrl: a, importImages: [{ url: 'x' }, null] }), [a, 'x']);
    assert.deepStrictEqual(purge.photoUrlsOf(null), []);
    const own = (u, o = OWNER, buckets = [B]) => purge.ownShopPhotoObjectOf(u, o, canon, buckets);
    assert.deepStrictEqual(own(a), { bucket: B, path: `tv_shop/${OWNER}/a.jpg` });
    assert.strictEqual(own(url('tv_shop/911000001/b.jpg')).path, 'tv_shop/911000001/b.jpg'); // 9 хонали папка = шу эга
    assert.strictEqual(own(url(`tv_shop/${OTHER}/a.jpg`)), null); // бегона эга папкаси
    assert.strictEqual(own(url(`tv_shop/${OWNER}/a.jpg`, 'evil.appspot.com')), null); // бегона bucket
    assert.strictEqual(own(a, OWNER, []), null); // bucket рўйхати бўш — ўчирилмайди
    assert.strictEqual(own(url(`tv_shop/${OWNER}/sub/a.jpg`)), null); // ички папка
    assert.strictEqual(own(url(`tv_shop/${OWNER}/..`)), null);
    assert.strictEqual(own(url(`ads/${OWNER}/a.jpg`)), null); // бошқа папка
    assert.strictEqual(own(`https://example.com/v0/b/${B}/o/tv_shop%2F${OWNER}%2Fa.jpg`), null); // бегона хост
    assert.strictEqual(own(`http://firebasestorage.googleapis.com/v0/b/${B}/o/tv_shop%2F${OWNER}%2Fa.jpg`), null);
    assert.strictEqual(own('not a url'), null);
    assert.strictEqual(own(a, ''), null);
  });

  const st = fakeStorage();
  const ex = {};
  purge.attachShopItemPurge(ex, { functions, db, admin, canonicalUid: canon, deleteStorageObject: st.fn });
  const trig = ex.onShopItemDeletedPurge;
  const fire = (id, before, after) => trig.run(changeOf(before, after), { params: { itemId: id } });

  const P_OWN1 = url(`tv_shop/${OWNER}/own1.jpg`);
  const P_OWN2 = url(`tv_shop/${OWNER}/own2.jpg`);
  const P_SHARED_ITEM = url(`tv_shop/${OWNER}/shared_item.jpg`);
  const P_SHARED_SM = url(`tv_shop/${OWNER}/shared_sm.jpg`);
  const P_SHARED_DELETED = url(`tv_shop/${OWNER}/shared_deleted.jpg`);
  const P_FOREIGN = url(`tv_shop/${OWNER}/x.jpg`, 'other-bucket.appspot.com');

  await check('P2 триггер: эганинг ўз расмлари ўчади, бошқа ҳужжат ишлатаётгани (фаол маҳсулот, SM таклифи) қолади, бегона bucket — ўтказилади; ҳужжат ўчади, audit URL\'сиз', async () => {
    const data = item({
      status: 'deleted', businessId: 'biz1', photoUrl: P_OWN1,
      photoUrls: [P_OWN1, P_OWN2, P_SHARED_ITEM, P_SHARED_SM, P_SHARED_DELETED, P_FOREIGN],
    });
    await db.doc('tv_shop_items/it1').set(data);
    await db.doc('tv_shop_items/it_other').set(item({ photoUrls: [P_SHARED_ITEM], photoUrl: P_SHARED_ITEM }));
    await db.doc('platform_products/ps_1').set({ name: 'SM', imageUrls: [P_SHARED_SM], imageUrl: P_SHARED_SM });
    await db.doc('tv_shop_items/it_del2').set(item({ status: 'deleted', photoUrls: [P_SHARED_DELETED] }));
    await fire('it1', { ...data, status: 'active' }, data);
    assert.strictEqual(await get('tv_shop_items/it1'), null);
    assert.deepStrictEqual(st.deleted.sort(), [
      `${B}/tv_shop/${OWNER}/own1.jpg`, `${B}/tv_shop/${OWNER}/own2.jpg`, `${B}/tv_shop/${OWNER}/shared_deleted.jpg`,
    ]);
    assert.ok(await get('tv_shop_items/it_other'), 'boshqa mahsulot tegilmaydi');
    assert.ok(await get('platform_products/ps_1'));
    const a = await purgeAudits();
    assert.strictEqual(a.length, 1);
    assert.deepStrictEqual([a[0].target, a[0].ownerPhone, a[0].title, a[0].price, a[0].businessId, a[0].via],
      ['tv_shop_items/it1', OWNER, 'Olma', 12000, 'biz1', 'trigger']);
    assert.deepStrictEqual(a[0].photos, { deleted: 3, kept: 2, skipped: 1, failed: 0 });
    assert.ok(!JSON.stringify(a[0]).includes('firebasestorage'), 'auditda URL yo\'q');
  });

  await check('P3 идемпотент: қайта етказилса — ҳужжат йўқ, Storage ва audit такрорланмайди', async () => {
    const n = st.deleted.length;
    const data = item({ status: 'deleted', photoUrls: [P_OWN1] });
    await fire('it1', { ...data, status: 'active' }, data);
    const r = await purge.purgeDeletedShopItem({ db, admin, canon, buckets: [B], deleteObject: st.fn, actor: 't', via: 'test' }, 'it1');
    assert.strictEqual(r.result, 'gone');
    assert.strictEqual(st.deleted.length, n);
    assert.strictEqual((await purgeAudits()).length, 1);
  });

  await check('P4 фақат `→ deleted` ўтишида: аввал ҳам deleted — тегилмайди (қолдиқ — восита); active → active — тегилмайди', async () => {
    const data = item({ status: 'deleted', photoUrls: [P_OWN1] });
    await db.doc('tv_shop_items/it4').set(data);
    await fire('it4', data, { ...data, viewCount: 1 });
    assert.ok(await get('tv_shop_items/it4'));
    await db.doc('tv_shop_items/it4b').set(item());
    await fire('it4b', item(), item({ title: 'Nok' }));
    assert.ok(await get('tv_shop_items/it4b'));
  });

  await check('P5 расм ўчмаса — ҳужжат ҚОЛАДИ (deleted), audit йўқ; кейин восита тозалайди', async () => {
    const bad = fakeStorage({ failPaths: [`tv_shop/${OWNER}/p5.jpg`] });
    const ex2 = {};
    purge.attachShopItemPurge(ex2, { functions, db, admin, canonicalUid: canon, deleteStorageObject: bad.fn });
    const data = item({ status: 'deleted', photoUrls: [url(`tv_shop/${OWNER}/p5.jpg`)] });
    await db.doc('tv_shop_items/it5').set(data);
    const before = (await purgeAudits()).length;
    await ex2.onShopItemDeletedPurge.run(changeOf({ ...data, status: 'active' }, data), { params: { itemId: 'it5' } });
    assert.strictEqual((await get('tv_shop_items/it5')).status, 'deleted');
    assert.strictEqual((await purgeAudits()).length, before);
    // Қайта уриниш (восита шу функцияни чақиради): Storage тузалгач — тозаланади.
    const r = await purge.purgeDeletedShopItem({ db, admin, canon, buckets: [B], deleteObject: st.fn, actor: 'tool:t', via: 'tool' }, 'it5');
    assert.deepStrictEqual([r.result, r.photos.deleted], ['purged', 1]);
    assert.strictEqual(await get('tv_shop_items/it5'), null);
  });

  await check('P6 орада қайта яратилган (импорт ўша ID, pending) — ҳужжат ўчмайди; аввалдан фаол ҳужжат — not_deleted', async () => {
    const data = item({ status: 'deleted', photoUrls: [url(`tv_shop/${OWNER}/p6.jpg`)] });
    await db.doc('tv_shop_items/it6').set(data);
    const racer = fakeStorage({ onDelete: async () => { await db.doc('tv_shop_items/it6').set(item({ status: 'pending', title: 'Yangi' })); } });
    const r = await purge.purgeDeletedShopItem({ db, admin, canon, buckets: [B], deleteObject: racer.fn, actor: 't', via: 'test' }, 'it6');
    assert.strictEqual(r.result, 'not_deleted');
    assert.strictEqual((await get('tv_shop_items/it6')).status, 'pending');
    const r2 = await purge.purgeDeletedShopItem({ db, admin, canon, buckets: [B], deleteObject: st.fn, actor: 't', via: 'test' }, 'it4b');
    assert.strictEqual(r2.result, 'not_deleted');
    assert.ok(await get('tv_shop_items/it4b'));
  });

  await check('P7 index.js уланиши: `onShopItemDeletedPurge` экспорти; ташқи URL\'ли маҳсулот — Storage\'га тегмай ўчади', async () => {
    assert.strictEqual(typeof fns.onShopItemDeletedPurge.run, 'function');
    const data = item({ status: 'deleted', photoUrls: [P_FOREIGN, 'https://example.com/a.jpg'] });
    await db.doc('tv_shop_items/it7').set(data);
    await fns.onShopItemDeletedPurge.run(changeOf({ ...data, status: 'active' }, data), { params: { itemId: 'it7' } });
    assert.strictEqual(await get('tv_shop_items/it7'), null);
  });

  // ── 2026-12-18: 320/1600 px, tv_shop_u, таҳрирда олиб ташланган, бутунлай ўчирилган ──────────────
  const UID = 'AuthUidOwner01';
  const uidSvc = { uidForPhone: async (p) => (canon(p) === OWNER ? UID : ''), calls: 0 };
  const st2 = fakeStorage();
  const ex3 = {};
  purge.attachShopItemPurge(ex3, { functions, db, admin, canonicalUid: canon, deleteStorageObject: st2.fn, ownerUidSvc: uidSvc });
  const fireUpd = (id, before, after) => ex3.onShopItemDeletedPurge.run(changeOf(before, after), { params: { itemId: id } });
  const fireDel = (id, data) => ex3.onShopItemHardDeletedPurge.run(snapOf(data), { params: { itemId: id } });
  const U = (name, uid = UID) => url(`tv_shop_u/${uid}/${name}`);
  const L = (name) => url(`tv_shop/${OWNER}/${name}`);

  await check('Q1 соф: photoEntriesOf — асосий + 320/1600 px (майдони билан), такрорсиз; MAX_URLS 30 (7×3 + муқова сиғади)', async () => {
    const e = purge.photoEntriesOf({ photoUrls: [L('a'), L('b')], photoUrl: L('a'), photoThumbs: [L('at'), L('a')], photoZoom: [L('az')] });
    assert.deepStrictEqual(e, [{ url: L('a'), field: 'main' }, { url: L('b'), field: 'main' }, { url: L('at'), field: 'photoThumbs' }, { url: L('az'), field: 'photoZoom' }]);
    const seven = (s) => Array.from({ length: 7 }, (_, i) => L(`${s}${i}`));
    assert.strictEqual(purge.photoUrlsOf({ photoUrls: seven('m'), photoThumbs: seven('t'), photoZoom: seven('z') }).length, 21);
    assert.ok(purge.MAX_URLS >= 22);
  });
  await check('Q2 соф: uidShopPhotoObjectOf — фақат АЙНАН ўша uid папкаси; бошқа uid / илдиз / bucket — null', async () => {
    assert.deepStrictEqual(purge.uidShopPhotoObjectOf(U('x.jpg'), UID, [B]), { bucket: B, path: `tv_shop_u/${UID}/x.jpg` });
    assert.strictEqual(purge.uidShopPhotoObjectOf(U('x.jpg', 'OtherUid'), UID, [B]), null);
    assert.strictEqual(purge.uidShopPhotoObjectOf(url(`tv_clips_u/${UID}/x.jpg`), UID, [B]), null);
    assert.strictEqual(purge.uidShopPhotoObjectOf(U('x.jpg'), UID, ['other']), null);
    assert.strictEqual(purge.uidShopPhotoObjectOf(U('x.jpg'), '', [B]), null);
  });
  await check('Q3 соф: planRemovedPhotos — олиб ташланганлар; кўчириш (mediaRelocatedAt / жуфт), 3 ойлик тозалаш, deleted — бўш', async () => {
    const b = { status: 'active', photoUrls: [L('a'), L('b')], photoThumbs: [L('at'), L('bt')], photoZoom: [L('az'), L('bz')] };
    const a = { ...b, photoUrls: [L('a')], photoThumbs: [L('at')], photoZoom: [L('az')] };
    assert.deepStrictEqual(purge.planRemovedPhotos(b, a).map((x) => x.url), [L('b'), L('bt'), L('bz')]);
    assert.deepStrictEqual(purge.planRemovedPhotos(b, b), []);
    assert.deepStrictEqual(purge.planRemovedPhotos(b, { ...a, mediaRelocatedAt: { toMillis: () => 5 } }), []);
    assert.deepStrictEqual(purge.planRemovedPhotos(b, { ...a, photosPurgedAt: { toMillis: () => 5 } }), []);
    assert.deepStrictEqual(purge.planRemovedPhotos(b, { ...a, photoPurgePaths: ['x'] }), []);
    assert.deepStrictEqual(purge.planRemovedPhotos(b, { ...a, status: 'deleted' }), []);
    // Кўчириш жуфти (tv_shop → tv_shop_u, ўша ном) — олиб ташланган ҳисобланмайди.
    const moved = { ...b, photoUrls: [U('a'), L('b')] };
    assert.deepStrictEqual(purge.planRemovedPhotos({ ...b, photoUrls: [L('a'), L('b')] }, moved).map((x) => x.url), []);
  });
  await check('Q4 триггер (таҳрир): олиб ташланган расм + унинг 320/1600 px ўчади; бошқа ҳужжат 320 px ини ишлатса — қолади; ҳужжатга ёзув йўқ', async () => {
    await db.doc('tv_shop_items/q4other').set(item({ photoUrls: [L('keep.jpg')], photoThumbs: [L('bt.jpg')] }));
    const before = item({ market: 'gold', photoUrls: [L('a.jpg'), L('b.jpg')], photoUrl: L('a.jpg'), photoThumbs: [L('at.jpg'), L('bt.jpg')], photoZoom: [L('az.jpg'), L('bz.jpg')] });
    const after = { ...before, photoUrls: [L('a.jpg')], photoThumbs: [L('at.jpg')], photoZoom: [L('az.jpg')] };
    await db.doc('tv_shop_items/q4').set(after);
    const t0 = (await db.doc('tv_shop_items/q4').get()).updateTime.toMillis();
    await fireUpd('q4', before, after);
    assert.deepStrictEqual(st2.deleted.sort(), [`${B}/tv_shop/${OWNER}/b.jpg`, `${B}/tv_shop/${OWNER}/bz.jpg`]);
    assert.strictEqual((await db.doc('tv_shop_items/q4').get()).updateTime.toMillis(), t0, 'ҳужжатга ёзув йўқ (цикл йўқ)');
    const n = st2.deleted.length;
    await fireUpd('q4', after, { ...after, viewCount: 5 });
    assert.strictEqual(st2.deleted.length, n, 'расм ўзгармаган таҳрир — ҳеч нарса');
  });
  await check('Q5 триггер (таҳрир): tv_shop_u/<uid> — эга uid\'и сервердан (stub), бегона uid папкаси — тегилмайди; кўчириш ёзуви — тегилмайди', async () => {
    const before = item({ photoUrls: [U('m1.jpg'), U('m2.jpg', 'Intruder'), L('m3.jpg')] });
    const after = { ...before, photoUrls: [] };
    st2.deleted.length = 0;
    await fireUpd('q5', before, after);
    assert.deepStrictEqual(st2.deleted.sort(), [`${B}/tv_shop/${OWNER}/m3.jpg`, `${B}/tv_shop_u/${UID}/m1.jpg`]);
    st2.deleted.length = 0;
    await fireUpd('q5b', { ...before, photoUrls: [L('r1.jpg')] }, { ...before, photoUrls: [U('r1.jpg')], mediaRelocatedAt: TS.now() });
    assert.deepStrictEqual(st2.deleted, [], 'сервер кўчириши — эски файлга тегилмайди');
  });
  await check('Q6 onDelete: active ҳужжат бутунлай ўчирилди — расмлар (3 ўлчам, tv_shop_u) ўчади; deleted ҳолатидаги (purge ўзи ўчирган) — ўтказилади', async () => {
    st2.deleted.length = 0;
    await fireDel('q6', item({ status: 'active', photoUrls: [U('d1.jpg')], photoThumbs: [U('d1t.jpg')], photoZoom: [U('d1z.jpg')] }));
    assert.deepStrictEqual(st2.deleted.sort(), [`${B}/tv_shop_u/${UID}/d1.jpg`, `${B}/tv_shop_u/${UID}/d1t.jpg`, `${B}/tv_shop_u/${UID}/d1z.jpg`]);
    st2.deleted.length = 0;
    await fireDel('q6b', item({ status: 'deleted', photoUrls: [L('x1.jpg')] }));
    assert.deepStrictEqual(st2.deleted, []);
    await fireDel('q6c', item({ status: 'active', photoUrls: [] }));
    assert.deepStrictEqual(st2.deleted, []);
    assert.strictEqual(typeof fns.onShopItemHardDeletedPurge.run, 'function', 'index.js экспорти');
  });
  await check('Q7 тўлиқ тозалаш (status deleted): 320/1600 px ҳам ўчади, audit саноғида; uidForPhone йўқ (восита) — tv_shop_u қолади', async () => {
    st2.deleted.length = 0;
    const data = item({ status: 'deleted', photoUrls: [L('g1.jpg')], photoThumbs: [L('g1t.jpg')], photoZoom: [U('g1z.jpg')] });
    await db.doc('tv_shop_items/q7').set(data);
    await fireUpd('q7', { ...data, status: 'active' }, data);
    assert.strictEqual(await get('tv_shop_items/q7'), null);
    assert.deepStrictEqual(st2.deleted.sort(), [`${B}/tv_shop/${OWNER}/g1.jpg`, `${B}/tv_shop/${OWNER}/g1t.jpg`, `${B}/tv_shop_u/${UID}/g1z.jpg`]);
    await db.doc('tv_shop_items/q7b').set({ ...data });
    const r = await purge.purgeDeletedShopItem({ db, admin, canon, buckets: [B], deleteObject: st2.fn, actor: 't', via: 'test' }, 'q7b');
    assert.deepStrictEqual(r.photos, { deleted: 2, kept: 0, skipped: 1, failed: 0 }, 'uidForPhone сиз tv_shop_u — skipped');
  });

  // ── Восита (қолдиқ) ───────────────────────────────────────────────
  await clearEmulator();
  const tmp = fs.mkdtempSync(path.join(process.env.TEMP || os.tmpdir(), 'purge-shop-'));
  const tst = fakeStorage();
  const deps = { db, admin, canon, buckets: [B], deleteObject: tst.fn, log: () => {} };
  const seedBacklog = async () => {
    for (let i = 0; i < 7; i += 1) {
      await db.doc(`tv_shop_items/old_${i}`).set(item({ status: 'deleted', title: `Eski ${i}`, photoUrls: [url(`tv_shop/${OWNER}/old_${i}.jpg`)] }));
    }
    await db.doc('tv_shop_items/live_1').set(item({ status: 'active', photoUrls: [url(`tv_shop/${OWNER}/live.jpg`)] }));
  };
  await seedBacklog();

  await check('T1 dry-run: сон ва намуна, ҳеч нарса ёзилмайди; --project шарт', async () => {
    assert.strictEqual((await tool.run({ project: '' }, deps)).refused, 'PROJECT_REQUIRED');
    const r = await tool.run({ project: 'demo-x' }, deps);
    assert.deepStrictEqual([r.mode, r.total, r.photoTotal, r.ownPhotos], ['dry-run', 7, 7, 7]);
    assert.strictEqual(r.sample.length, 7);
    assert.strictEqual((await db.collection('tv_shop_items').get()).size, 8);
    assert.strictEqual(tst.deleted.length, 0);
  });

  await check('T2 --apply заҳирасиз — рад (BACKUP_REQUIRED), ёзув йўқ; CLI ҳам exit 2', async () => {
    assert.strictEqual((await tool.run({ project: 'demo-x', apply: true }, deps)).refused, 'BACKUP_REQUIRED');
    assert.strictEqual((await db.collection('tv_shop_items').get()).size, 8);
    const cli = spawnSync(process.execPath, [path.join(__dirname, '..', 'tools', 'purge_deleted_shop_items.js'), '--project', 'demo-x', '--apply'], {
      env: process.env, encoding: 'utf8',
    });
    assert.strictEqual(cli.status, 2, cli.stdout + cli.stderr);
    const dry = spawnSync(process.execPath, [path.join(__dirname, '..', 'tools', 'purge_deleted_shop_items.js'), '--project', process.env.GCLOUD_PROJECT], {
      env: process.env, encoding: 'utf8',
    });
    assert.strictEqual(dry.status, 0, dry.stdout + dry.stderr);
    assert.ok(/status=deleted: 7/.test(dry.stdout), dry.stdout);
  });

  const backup = path.join(tmp, 'backup.json');
  await check('T3 --backup (apply\'сиз): JSON (маълумот + расм URL) ёзилади, ҳеч нарса ўчмайди; мавжуд файл — рад', async () => {
    const r = await tool.run({ project: 'demo-x', backup }, deps);
    assert.deepStrictEqual([r.mode, r.total, r.backupFile], ['backup', 7, backup]);
    const j = JSON.parse(fs.readFileSync(backup, 'utf8'));
    assert.deepStrictEqual([j.kind, j.count, j.docs.length], ['purge_deleted_shop_items', 7, 7]);
    assert.strictEqual(j.docs[0].photoUrls.length, 1);
    assert.strictEqual(j.docs[0].data.status, 'deleted');
    assert.strictEqual((await db.collection('tv_shop_items').get()).size, 8);
    assert.strictEqual((await tool.run({ project: 'demo-x', backup, apply: true }, deps)).refused, 'BACKUP_EXISTS');
    assert.strictEqual((await db.collection('tv_shop_items').get()).size, 8);
  });

  await check('T4 --backup + --apply: заҳира ёзилади, кейин тозаланади; фаол маҳсулот қолади; текширув 0; audit via tool', async () => {
    const b2 = path.join(tmp, 'backup2.json');
    const r = await tool.run({ project: 'demo-x', backup: b2, apply: true }, deps);
    assert.ok(fs.existsSync(b2));
    assert.deepStrictEqual([r.mode, r.total, r.summary.purged, r.summary.photosDeleted, r.remainingDeleted, r.notPurged.length],
      ['apply', 7, 7, 7, 0, 0]);
    assert.ok(await get('tv_shop_items/live_1'));
    assert.strictEqual(tst.deleted.length, 7);
    const a = await purgeAudits();
    assert.strictEqual(a.filter((x) => x.via === 'tool' && x.actor === 'tool:purge_deleted_shop_items').length, 7);
    // Қайта ишга тушириш — нишон йўқ.
    const again = await tool.run({ project: 'demo-x', backup: path.join(tmp, 'backup3.json'), apply: true }, deps);
    assert.deepStrictEqual([again.total, again.summary.purged], [0, 0]);
  });

  fs.rmSync(tmp, { recursive: true, force: true });
  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed}/${results.length} passed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
