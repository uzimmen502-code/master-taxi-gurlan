/**
 * Маҳсулот видеоси ≤10 с (эга 2026-12-07, B-вариант) — сервер, ҲАҚИҚИЙ `functions/index.js`, Firestore Emulator.
 *
 *   firebase emulators:exec --only firestore --project demo-product-video "node test/product_video_cf.test.js"
 *
 *   C  белги синхронизацияси (10.0 с ок, 10.5 с рад, видеосиз — тегилмайди, бегона клип — рад, босқич, идемпотент)
 *   D  тозалаш (дўкон маҳсулоти ўчди, Улгуржи ўчди, SM таклиф ўчди, клип ўчди) — фақат маҳсулот видеолари
 *   A  getProductVideoAccess / adminSetProductVideoConfig (+ admin_audit)
 */
'use strict';
const assert = require('assert');
const crypto = require('crypto');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18451';
require('../../functions_demand/test/helpers/emulator_hooks').installEmulatorClosedTxRetry();
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-product-video';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index');
const admin = require('firebase-admin');
const functions = require('firebase-functions');
const { createProductVideoService } = require('../product_video');
const { seedSmPartner } = require('./helpers/sm_partner_seed');

const db = admin.firestore();
const svc = createProductVideoService({ db, admin });
const ADMIN = '998915000001';
const SELLER = '998913000001';
const OTHER = '998907778899';
const PILOT_USER = '998912000009';
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });
const call = (name, data, who) => fns[name].run(data, who ? ctxOf(who) : {});
const KEY = crypto.createHash('sha256').update(`sm_partner|${SELLER}`).digest('hex').slice(0, 16);
const OFFER = `ps_${KEY}_RICE1`;

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.message}`);
  }
};
async function expectCode(promise, code) {
  await assert.rejects(promise, (e) => {
    const got = (e.details && e.details.code) || e.code || e.message;
    assert.ok(String(got).includes(code) || String(e.message).includes(code), `kod ${got}: ${e.message}`);
    return true;
  });
}
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
const get = async (path) => (await db.doc(path).get()).data();
const exists = async (path) => (await db.doc(path).get()).exists;
const quiet = async (fn) => {
  const o = { log: console.log, warn: console.warn, error: console.error };
  console.log = () => {}; console.warn = () => {}; console.error = () => {};
  try { return await fn(); } finally { Object.assign(console, o); }
};
const readyClip = (extra = {}) => ({
  ownerPhone: SELLER, status: 'active', processingStatus: 'ready', category: 'product', productVideo: true,
  posterUrl: 'https://video.ava-uz.com/processed/x/poster.jpg', productVideoSeconds: 10.0, districtId: 'gurlan', ...extra,
});

async function seed(stage = 'public') {
  await clearEmulator();
  await db.doc(`users/${ADMIN}`).set({ role: 'admin', districtId: 'gurlan' });
  await db.doc(`users/${SELLER}`).set({ role: 'user', districtId: 'gurlan' });
  await db.doc(`users/${PILOT_USER}`).set({ role: 'user', districtId: 'xiva' });
  await db.doc('product_video_config/main').set({ stage, internalPhones: [SELLER], pilotDistrictIds: ['xiva'] });
  await db.doc('tv_shop_items/I1').set({ ownerPhone: SELLER, title: 'Телефон', status: 'active', clipIds: [] });
  await db.doc('tv_shop_items/I2').set({ ownerPhone: SELLER, title: 'Қопқоқ', status: 'active', clipIds: [] });
  await db.doc('wholesale_products/W1').set({ sellerId: SELLER, title: 'Ун', status: 'active', videoClipIds: [] });
  await db.doc(`platform_products/${OFFER}`).set({ name: 'Гуруч', smGroupId: 'rice', smPartnerKey: KEY, price: 15000, smStatus: 'active' });
  await db.doc(`platform_products/${OFFER}/private/partner`).set({ partnerKey: KEY, sellerId: SELLER });
}

async function main() {
  // ─── C. Белги ───
  await seed('public');
  await check('C1 дўкон маҳсулоти: 10.0 с, active + ready → `video` {clipId, posterUrl, seconds:10}', async () => {
    await db.doc('tv_clips/c1').set(readyClip({ shopItemId: 'I1' }));
    assert.strictEqual(await quiet(() => svc.syncForClip('c1')), 'set');
    const v = (await get('tv_shop_items/I1')).video;
    assert.strictEqual(v.clipId, 'c1');
    assert.strictEqual(v.seconds, 10);
    assert.ok(v.posterUrl.startsWith('https://video.ava-uz.com/'));
  });
  await check('C2 идемпотент: такрор чақирув — `same`, ёзув йўқ (at ўзгармайди)', async () => {
    const at1 = (await get('tv_shop_items/I1')).video.at.toMillis();
    assert.strictEqual(await quiet(() => svc.syncForClip('c1')), 'same');
    assert.strictEqual((await get('tv_shop_items/I1')).video.at.toMillis(), at1);
  });
  await check('C3 10.5 с (ўлчанган) — рад: белги ёзилмайди; шу клипнинг эски белгиси олиб ташланади', async () => {
    await db.doc('tv_clips/c1').update({ productVideoSeconds: 10.5 });
    assert.strictEqual(await quiet(() => svc.syncForClip('c1')), 'cleared');
    assert.strictEqual((await get('tv_shop_items/I1')).video, undefined);
    await db.doc('tv_clips/c3').set(readyClip({ shopItemId: 'I2', productVideoSeconds: 10.5 }));
    assert.strictEqual(await quiet(() => svc.syncForClip('c3')), 'skip:TOO_LONG');
    assert.strictEqual((await get('tv_shop_items/I2')).video, undefined);
  });
  await check('C4 видеосиз маҳсулот ва эски (белгисиз) клип — маҳсулотга тегилмайди', async () => {
    await db.doc('tv_clips/old').set({ ownerPhone: SELLER, status: 'active', processingStatus: 'ready', shopItemId: 'I2', category: 'product' });
    assert.strictEqual(await quiet(() => svc.syncForClip('old')), 'skip:no_target');
    const it = await get('tv_shop_items/I2');
    assert.strictEqual(it.video, undefined);
    assert.deepStrictEqual(it.clipIds, []);
  });
  await check('C5 бегона клип (эгаси бошқа) бировнинг маҳсулотига — рад, белги йўқ', async () => {
    await db.doc('tv_clips/f1').set(readyClip({ ownerPhone: OTHER, shopItemId: 'I2' }));
    assert.strictEqual(await quiet(() => svc.syncForClip('f1')), 'skip:PRODUCT_VIDEO_LINK_FORBIDDEN');
    await db.doc('tv_clips/f2').set(readyClip({ ownerPhone: OTHER, linkKind: 'sm_offer', linkId: OFFER }));
    assert.strictEqual(await quiet(() => svc.syncForClip('f2')), 'skip:PRODUCT_VIDEO_LINK_FORBIDDEN');
    await db.doc('tv_clips/f3').set(readyClip({ ownerPhone: OTHER, linkKind: 'wholesale_product', linkId: 'W1' }));
    assert.strictEqual(await quiet(() => svc.syncForClip('f3')), 'skip:PRODUCT_VIDEO_LINK_FORBIDDEN');
    assert.strictEqual((await get('tv_shop_items/I2')).video, undefined);
    assert.strictEqual((await get(`platform_products/${OFFER}`)).video, undefined);
    assert.strictEqual((await get('wholesale_products/W1')).video, undefined);
  });
  await check('C6 SM ҳамкор таклифи (sm_offer) ва Улгуржи — ўз маҳсулотига белги; ўлчанмаган — seconds 0', async () => {
    await db.doc('tv_clips/s1').set(readyClip({ linkKind: 'sm_offer', linkId: OFFER, productVideoSeconds: 7.4 }));
    assert.strictEqual(await quiet(() => svc.syncForClip('s1')), 'set');
    assert.strictEqual((await get(`platform_products/${OFFER}`)).video.seconds, 7);
    const w = readyClip({ linkKind: 'wholesale_product', linkId: 'W1' });
    delete w.productVideoSeconds;
    await db.doc('tv_clips/w1').set(w);
    assert.strictEqual(await quiet(() => svc.syncForClip('w1')), 'set');
    assert.strictEqual((await get('wholesale_products/W1')).video.seconds, 0);
  });
  await check('C7 ҳолат: pending / processing — белги йўқ; блокланса — олиб ташланади', async () => {
    await db.doc('tv_clips/p1').set(readyClip({ shopItemId: 'I2', status: 'pending' }));
    assert.strictEqual(await quiet(() => svc.syncForClip('p1')), 'skip:NOT_ACTIVE');
    await db.doc('tv_clips/p2').set(readyClip({ shopItemId: 'I2', processingStatus: 'processing' }));
    assert.strictEqual(await quiet(() => svc.syncForClip('p2')), 'skip:NOT_READY');
    await db.doc('tv_clips/s1').update({ status: 'blocked' });
    assert.strictEqual(await quiet(() => svc.syncForClip('s1')), 'cleared');
    assert.strictEqual((await get(`platform_products/${OFFER}`)).video, undefined);
  });
  await check('C8 ўчирилган SM таклифига белги ёзилмайди', async () => {
    await db.doc(`platform_products/${OFFER}`).update({ smDeleted: true });
    await db.doc('tv_clips/s2').set(readyClip({ linkKind: 'sm_offer', linkId: OFFER }));
    assert.strictEqual(await quiet(() => svc.syncForClip('s2')), 'skip:PRODUCT_VIDEO_LINK_FORBIDDEN');
    await db.doc(`platform_products/${OFFER}`).update({ smDeleted: admin.firestore.FieldValue.delete() });
  });
  await check('C9 onTvClipApproved (ҳақиқий триггер): pending → active ўтишида белги ёзилади', async () => {
    const ref = db.doc('tv_clips/p1');
    const before = await ref.get();
    await ref.update({ status: 'active' });
    const after = await ref.get();
    await quiet(() => fns.onTvClipApproved.run(new functions.Change(before, after), { params: { clipId: 'p1' } }));
    assert.strictEqual((await get('tv_shop_items/I2')).video.clipId, 'p1');
  });
  await check('C10 клип ўчирилса (clearForClip) — фақат ШУ клипнинг белгиси кетади', async () => {
    const snap = await db.doc('tv_clips/w1').get();
    await db.doc('tv_clips/w1').delete();
    assert.strictEqual(await quiet(() => svc.clearForClip('w1', snap.data())), 'cleared');
    assert.strictEqual((await get('wholesale_products/W1')).video, undefined);
    assert.strictEqual(await quiet(() => svc.clearForClip('zz', readyClip({ shopItemId: 'I2' }))), 'skip:not_mine');
    assert.strictEqual((await get('tv_shop_items/I2')).video.clipId, 'p1');
  });

  // ─── Босқич (CLAUDE.md 42) ───
  await seed('off');
  await check('C11 bosqich off — белги ёзилмайди; internal (рўйхатда) — ёзилади; рўйхатдан ташқари телефон — йўқ', async () => {
    await db.doc('tv_clips/c1').set(readyClip({ shopItemId: 'I1' }));
    assert.strictEqual(await quiet(() => svc.syncForClip('c1')), 'skip:STAGE_OFF');
    await db.doc('product_video_config/main').update({ stage: 'internal' });
    assert.strictEqual(await quiet(() => svc.syncForClip('c1')), 'set');
    await db.doc('tv_shop_items/I9').set({ ownerPhone: PILOT_USER, title: 'X', status: 'active', clipIds: [] });
    await db.doc('tv_clips/c9').set(readyClip({ ownerPhone: PILOT_USER, shopItemId: 'I9', districtId: 'gurlan' }));
    assert.strictEqual(await quiet(() => svc.syncForClip('c9')), 'skip:STAGE_OFF');
  });

  // ─── D. Тозалаш ───
  await seed('public');
  await check('D1 дўкон маҳсулоти юмшоқ ўчирилса (onShopItemModeration) — фақат унинг маҳсулот видеолари ўчади', async () => {
    await db.doc('tv_clips/a1').set(readyClip({ shopItemId: 'I1' }));
    await db.doc('tv_clips/a2').set(readyClip({ shopItemId: 'I1' }));
    await db.doc('tv_clips/legacy').set({ ownerPhone: SELLER, status: 'active', shopItemId: 'I1', category: 'product' });
    await db.doc('tv_clips/other').set(readyClip({ shopItemId: 'I2' }));
    const ref = db.doc('tv_shop_items/I1');
    const before = await ref.get();
    await ref.update({ status: 'deleted' });
    const after = await ref.get();
    await quiet(() => fns.onShopItemModeration.run(new functions.Change(before, after), { params: { itemId: 'I1' } }));
    assert.strictEqual(await exists('tv_clips/a1'), false);
    assert.strictEqual(await exists('tv_clips/a2'), false);
    assert.strictEqual(await exists('tv_clips/legacy'), true, 'eski klip tegilmaydi');
    assert.strictEqual(await exists('tv_clips/other'), true);
  });
  await check('D2 қайта ишга тушса (deleted → deleted) — ҳеч нарса қилмайди', async () => {
    await db.doc('tv_clips/a3').set(readyClip({ shopItemId: 'I1' }));
    const ref = db.doc('tv_shop_items/I1');
    const before = await ref.get();
    await ref.update({ title: 'x' });
    const after = await ref.get();
    await quiet(() => fns.onShopItemModeration.run(new functions.Change(before, after), { params: { itemId: 'I1' } }));
    assert.strictEqual(await exists('tv_clips/a3'), true);
  });
  await check('D3 Улгуржи маҳсулоти ўчирилса (onWholesaleProductDeleted) — маҳсулот видеолари ўчади', async () => {
    await db.doc('tv_clips/b1').set(readyClip({ linkKind: 'wholesale_product', linkId: 'W1' }));
    await db.doc('tv_clips/b2').set({ ownerPhone: SELLER, status: 'active', linkKind: 'wholesale_product', linkId: 'W1', category: 'product' });
    const snap = await db.doc('wholesale_products/W1').get();
    await db.doc('wholesale_products/W1').delete();
    await quiet(() => fns.onWholesaleProductDeleted.run(snap, { params: { id: 'W1' } }));
    assert.strictEqual(await exists('tv_clips/b1'), false);
    assert.strictEqual(await exists('tv_clips/b2'), true, 'eski (belgisiz) obzor tegilmaydi');
  });
  await check('D4 SM ҳамкор таклифини ўчирса (partnerDeleteSupermarketOffer) — белги ва sm_offer клип ўчади', async () => {
    await seedSmPartner(db, SELLER);
    await db.doc('tv_clips/s1').set(readyClip({ linkKind: 'sm_offer', linkId: OFFER }));
    await quiet(() => svc.syncForClip('s1'));
    assert.strictEqual((await get(`platform_products/${OFFER}`)).video.clipId, 's1');
    const r = await quiet(() => call('partnerDeleteSupermarketOffer', { sku: 'RICE1' }, SELLER));
    assert.strictEqual(r.ok, true);
    assert.strictEqual(r.videoDeleted, 1);
    const p = await get(`platform_products/${OFFER}`);
    assert.strictEqual(p.smDeleted, true);
    assert.strictEqual(p.video, undefined);
    assert.strictEqual(await exists('tv_clips/s1'), false);
    const again = await quiet(() => call('partnerDeleteSupermarketOffer', { sku: 'RICE1' }, SELLER));
    assert.strictEqual(again.already, true);
    assert.strictEqual(again.videoDeleted, 0);
  });

  // ─── A. Callable'лар ───
  await seed('off');
  await check('A1 getProductVideoAccess: off — enabled false; maxSeconds 10; логинсиз — рад', async () => {
    const r = await call('getProductVideoAccess', {}, SELLER);
    assert.deepStrictEqual(r, { ok: true, enabled: false, stage: 'off', maxSeconds: 10 });
    await expectCode(call('getProductVideoAccess', {}, null), 'UNAUTHENTICATED');
  });
  await check('A2 internal — рўйхатдаги ҳа, бошқа йўқ; pilot — туман бўйича; public — ҳамма', async () => {
    await db.doc('product_video_config/main').update({ stage: 'internal' });
    assert.strictEqual((await call('getProductVideoAccess', {}, SELLER)).enabled, true);
    assert.strictEqual((await call('getProductVideoAccess', {}, PILOT_USER)).enabled, false);
    await db.doc('product_video_config/main').update({ stage: 'pilot' });
    assert.strictEqual((await call('getProductVideoAccess', {}, PILOT_USER)).enabled, true);
    assert.strictEqual((await call('getProductVideoAccess', {}, OTHER)).enabled, false);
    await db.doc('product_video_config/main').update({ stage: 'public' });
    assert.strictEqual((await call('getProductVideoAccess', {}, OTHER)).enabled, true);
  });
  await check('A3 adminSetProductVideoConfig: админ эмас — рад; нотўғри — CONFIG_INVALID; тўғри — сақланади + admin_audit', async () => {
    await assert.rejects(call('adminSetProductVideoConfig', { stage: 'public' }, SELLER));
    await expectCode(call('adminSetProductVideoConfig', { stage: 'beta' }, ADMIN), 'CONFIG_INVALID');
    const r = await quiet(() => call('adminSetProductVideoConfig', { stage: 'internal', internalPhones: ['+998 91 300 00 01'], pilotDistrictIds: [] }, ADMIN));
    assert.strictEqual(r.ok, true);
    const cfg = await get('product_video_config/main');
    assert.strictEqual(cfg.stage, 'internal');
    assert.deepStrictEqual(cfg.internalPhones, [SELLER]);
    const audits = (await db.collection('admin_audit').where('kind', '==', 'product_video_config').get()).docs.map((d) => d.data());
    assert.strictEqual(audits.length, 1);
    assert.strictEqual(audits[0].after.stage, 'internal');
    const g = await call('adminGetProductVideoConfig', {}, ADMIN);
    assert.strictEqual(g.stage, 'internal');
    await assert.rejects(call('adminGetProductVideoConfig', {}, SELLER));
  });

  // ─── F. AVAGram лентасига рухсат (эга 2026-12-08) ───
  await seed('public');
  const tvFeed = require('../tv_feed');
  await check('F1 SM видео active: маҳсулотда белги (Супермаркет), лентада ЙЎҚ; рўйхатда pending', async () => {
    await db.doc('tv_clips/sf1').set(readyClip({ linkKind: 'sm_offer', linkId: OFFER, title: 'Гуруч' }));
    assert.strictEqual(await quiet(() => svc.syncForClip('sf1')), 'set');
    assert.strictEqual((await get(`platform_products/${OFFER}`)).video.clipId, 'sf1');
    assert.strictEqual(tvFeed.isFeedEligible(await get('tv_clips/sf1')), false);
    const l = await call('adminListSmFeedClips', {}, ADMIN);
    assert.deepStrictEqual([l.clips.map((c) => c.clipId), l.clips[0].feedApproval, l.clips[0].productId, l.nextCursor], [['sf1'], 'pending', OFFER, null]);
  });
  await check('F2 ҳуқуқ/текширув: сотувчи — рад; нотўғри қарор — INVALID_REQUEST; SM эмас клип — CLIP_NOT_SM_OFFER; йўқ — CLIP_NOT_FOUND', async () => {
    await assert.rejects(call('adminSetTvClipFeedApproval', { clipId: 'sf1', decision: 'approve' }, SELLER), (e) => e.code === 'permission-denied');
    await assert.rejects(call('adminListSmFeedClips', {}, SELLER), (e) => e.code === 'permission-denied');
    await expectCode(call('adminSetTvClipFeedApproval', { clipId: 'sf1', decision: 'ok' }, ADMIN), 'INVALID_REQUEST');
    await db.doc('tv_clips/plain').set(readyClip({ shopItemId: 'I1' }));
    await expectCode(call('adminSetTvClipFeedApproval', { clipId: 'plain', decision: 'approve' }, ADMIN), 'CLIP_NOT_SM_OFFER');
    await expectCode(call('adminSetTvClipFeedApproval', { clipId: 'nope', decision: 'approve' }, ADMIN), 'CLIP_NOT_FOUND');
    assert.strictEqual(tvFeed.isFeedEligible(await get('tv_clips/plain')), true, 'бошқа клип — аввалгидек лентада');
  });
  await check('F3 админ тасдиқлайди → лентада; қайта — changed:false, аудит 1 та; маҳсулот белгиси ўзгармайди', async () => {
    const r = await quiet(() => call('adminSetTvClipFeedApproval', { clipId: 'sf1', decision: 'approve' }, ADMIN));
    assert.deepStrictEqual([r.changed, r.feedApproval], [true, 'approved']);
    assert.strictEqual(tvFeed.isFeedEligible(await get('tv_clips/sf1')), true);
    const again = await quiet(() => call('adminSetTvClipFeedApproval', { clipId: 'sf1', decision: 'approve' }, ADMIN));
    assert.strictEqual(again.changed, false);
    const au = (await db.collection('admin_audit').where('kind', '==', 'tv_clip_feed_approval').get()).docs.map((d) => d.data());
    assert.deepStrictEqual(au.map((x) => [x.actor, x.before, x.after]), [[ADMIN, 'pending', 'approved']]);
    assert.strictEqual((await get(`platform_products/${OFFER}`)).video.clipId, 'sf1');
    assert.deepStrictEqual((await call('adminListSmFeedClips', { state: 'approved' }, ADMIN)).clips.map((c) => c.clipId), ['sf1']);
  });
  await check('F4 рад этилса — лентада йўқ, маҳсулотда видео қолади; сабаб сақланади', async () => {
    await quiet(() => call('adminSetTvClipFeedApproval', { clipId: 'sf1', decision: 'reject', reason: 'Сифат паст' }, ADMIN));
    const c = await get('tv_clips/sf1');
    assert.deepStrictEqual([c.feedApproval, c.feedApprovalReason, tvFeed.isFeedEligible(c)], ['rejected', 'Сифат паст', false]);
    assert.strictEqual(await quiet(() => svc.syncForClip('sf1')), 'same', 'белги ўзгармайди');
    assert.strictEqual((await get(`platform_products/${OFFER}`)).video.clipId, 'sf1');
    assert.strictEqual((await call('adminListSmFeedClips', {}, ADMIN)).clips.length, 0);
  });

  const failed = results.filter((r) => !r).length;
  console.log(`\n${results.length - failed}/${results.length} passed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
