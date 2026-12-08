/**
 * Маҳсулот видеоси ≤10 с (эга 2026-12-07, B-вариант) — firestore.rules.
 *
 *   firebase emulators:exec --only firestore --project demo-product-video-rules "node test/product_video_rules.test.js"
 *
 *   P  `productVideo` — фақат яратишда ва фақат true; кейин қўшиб/олиб ташлаб бўлмайди
 *   S  `sm_offer` — фақат шу таклифнинг ҳамкори, фақат productVideo билан, ўчирилган таклифга эмас, кўчириб бўлмайди
 *   M  `productVideoSeconds` — фақат сервер
 *   B  маҳсулотдаги `video` белгисини клиент ёза олмайди (tv_shop_items, platform_products, wholesale_products)
 *   O  эски йўллар ўзгармаган (оддий клип, дўкон маҳсулоти таҳрири)
 */
'use strict';
const path = require('path');
const fs = require('fs');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');
const { serverTimestamp, deleteField } = require('firebase/firestore');

const RULES_PATH = process.env.RULES_FILE || path.join(__dirname, '..', '..', 'firestore.rules');
const EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8080';
const [HOST, PORT] = EMULATOR_HOST.split(':');

const PARTNER = '998913000001';
const OTHER = '998907778899'; // админ (B3/B5)
const STRANGER = '998907770000'; // оддий бегона фойдаланувчи
const OFFER = 'ps_abcdef0123456789_RICE1';
const OFFER_DEL = 'ps_abcdef0123456789_OLD';

async function main() {
  const testEnv = await initializeTestEnvironment({
    projectId: 'demo-product-video-rules',
    firestore: { rules: fs.readFileSync(RULES_PATH, 'utf8'), host: HOST, port: Number(PORT) },
  });
  const results = [];
  async function check(name, fn) {
    try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
      results.push(false); console.log(`FAIL - ${name} :: ${e.message}`);
    }
  }
  const as = (p) => testEnv.authenticatedContext(`u${p}`, { phone_number: `+${p}` }).firestore();
  const ownUrl = (p) => 'https://firebasestorage.googleapis.com/v0/b/master-taxi-gurlan.firebasestorage.app/o/tv_clips%2F'
    + p + '%2Fv.mp4?alt=media&token=t';
  const clip = (owner, extra = {}) => ({
    ownerPhone: owner, ownerName: 'Али', title: 'Гуруч', videoUrl: ownUrl(owner),
    category: 'product', status: 'pending', createdAt: serverTimestamp(), ...extra,
  });

  async function reset() {
    await testEnv.clearFirestore();
    await testEnv.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      await db.doc('settings/app').set({ tvAutoApprove: false });
      await db.doc(`platform_products/${OFFER}`).set({ name: 'Гуруч', smGroupId: 'rice', smPartnerKey: 'abcdef0123456789', price: 15000 });
      await db.doc(`platform_products/${OFFER}/private/partner`).set({ partnerKey: 'abcdef0123456789', sellerId: PARTNER });
      await db.doc(`platform_products/${OFFER_DEL}`).set({ name: 'Эски', smGroupId: 'rice', smPartnerKey: 'abcdef0123456789', smDeleted: true });
      await db.doc(`platform_products/${OFFER_DEL}/private/partner`).set({ partnerKey: 'abcdef0123456789', sellerId: PARTNER });
      await db.doc('tv_clips/old').set({ ownerPhone: PARTNER, status: 'active', category: 'product', linkKind: 'ad', linkId: 'A1' });
      await db.doc('tv_clips/pv').set({ ownerPhone: PARTNER, status: 'active', category: 'product', productVideo: true, shopItemId: 'I1' });
      await db.doc('tv_clips/smv').set({ ownerPhone: PARTNER, status: 'active', category: 'product', productVideo: true, linkKind: 'sm_offer', linkId: OFFER });
      await db.doc('tv_shop_items/I1').set({
        ownerPhone: PARTNER, ownerName: 'Ali', title: 'Телефон', price: 5000, photoUrl: 'https://x/a.jpg',
        photoUrls: ['https://x/a.jpg'], kind: 'product', districtId: 'gurlan', districtLabel: '', description: 'Янги',
        clipIds: [], viewCount: 0, socialConsent: false, status: 'active', createdAt: new Date('2026-12-01T00:00:00Z'),
      });
      await db.doc('wholesale_products/W1').set({ sellerId: PARTNER, title: 'Ун', status: 'active', videoClipIds: [] });
      await db.doc(`users/${OTHER}`).set({ role: 'admin' });
    });
  }

  await reset();
  // ─── P ───
  await check('P1 маҳсулот видеоси (productVideo: true, дўкон маҳсулоти) — яратилади', () =>
    assertSucceeds(as(PARTNER).collection('tv_clips').doc('p1').set(clip(PARTNER, { productVideo: true, shopItemId: 'I1' }))));
  await check('P2 productVideo: false / "true" / 1 — рад (фақат true)', async () => {
    for (const v of [false, 'true', 1]) {
      await assertFails(as(PARTNER).collection('tv_clips').doc(`p2_${String(v)}`).set(clip(PARTNER, { productVideo: v })));
    }
  });
  await check('P3 видеосиз (productVideo йўқ) оддий клип — аввалгидек яратилади', () =>
    assertSucceeds(as(PARTNER).collection('tv_clips').doc('p3').set(clip(PARTNER))));
  await check('P4 эски клипга productVideo қўшиб бўлмайди (чегарадан қочиш/белгига айлантириш)', () =>
    assertFails(as(PARTNER).doc('tv_clips/old').update({ productVideo: true })));
  await check('P5 маҳсулот видеосидан productVideo олиб ташлаб бўлмайди (10 с чегарадан қочиш)', async () => {
    await assertFails(as(PARTNER).doc('tv_clips/pv').update({ productVideo: deleteField() }));
    await assertFails(as(PARTNER).doc('tv_clips/pv').update({ productVideo: false }));
  });
  await check('P6 маҳсулот видеосида сарлавҳа таҳрири — рухсат (бошқа майдонлар аввалгидек)', () =>
    assertSucceeds(as(PARTNER).doc('tv_clips/pv').update({ title: 'Янги ном' })));

  // ─── S ───
  await check('S1 ҳамкор ўз таклифига sm_offer видео — яратилади', () =>
    assertSucceeds(as(PARTNER).collection('tv_clips').doc('s1').set(clip(PARTNER, { productVideo: true, linkKind: 'sm_offer', linkId: OFFER }))));
  await check('S2 бегона фойдаланувчи бировнинг таклифига — рад (foreign link)', () =>
    assertFails(as(STRANGER).collection('tv_clips').doc('s2').set(clip(STRANGER, { productVideo: true, linkKind: 'sm_offer', linkId: OFFER }))));
  await check('S3 sm_offer productVideo белгисиз — рад', () =>
    assertFails(as(PARTNER).collection('tv_clips').doc('s3').set(clip(PARTNER, { linkKind: 'sm_offer', linkId: OFFER }))));
  await check('S4 ўчирилган таклифга — рад', () =>
    assertFails(as(PARTNER).collection('tv_clips').doc('s4').set(clip(PARTNER, { productVideo: true, linkKind: 'sm_offer', linkId: OFFER_DEL }))));
  await check('S5 мавжуд бўлмаган / нотўғри шаклдаги id — рад', async () => {
    await assertFails(as(PARTNER).collection('tv_clips').doc('s5a').set(clip(PARTNER, { productVideo: true, linkKind: 'sm_offer', linkId: 'ps_none_X' })));
    await assertFails(as(PARTNER).collection('tv_clips').doc('s5b').set(clip(PARTNER, { productVideo: true, linkKind: 'sm_offer', linkId: 'smp_rice' })));
    await assertFails(as(PARTNER).collection('tv_clips').doc('s5c').set(clip(PARTNER, { productVideo: true, linkKind: 'sm_offer', linkId: `${OFFER}/private/partner` })));
  });
  await check('S6 мавжуд клипни sm_offer га кўчириб бўлмайди (ўз таклифига ҳам)', async () => {
    await assertFails(as(PARTNER).doc('tv_clips/old').update({ linkKind: 'sm_offer', linkId: OFFER }));
    await assertFails(as(PARTNER).doc('tv_clips/pv').update({ linkKind: 'sm_offer', linkId: OFFER }));
  });
  await check('S7 sm_offer клипни бошқа таклифга кўчириб бўлмайди; бошқа таҳрир — рухсат', async () => {
    await assertFails(as(PARTNER).doc('tv_clips/smv').update({ linkId: OFFER_DEL }));
    await assertSucceeds(as(PARTNER).doc('tv_clips/smv').update({ title: 'Гуруч 5 кг' }));
  });

  // ─── S8–S10 (эга 2026-12-08): СМ маҳсулот видеоси алоҳида модерациясиз — tvAutoApprove ўчиқ бўлса ҳам `active` ───
  await check('S8 tvAutoApprove ўчиқ: ҳамкор ўз таклифига sm_offer видеони дарҳол active яратади', () =>
    assertSucceeds(as(PARTNER).collection('tv_clips').doc('s8').set(clip(PARTNER, { status: 'active', productVideo: true, linkKind: 'sm_offer', linkId: OFFER }))));
  await check('S9 tvAutoApprove ўчиқ: бошқа маҳсулот видеоси / оддий клип active — рад (аввалгидек модерацияда)', async () => {
    await assertFails(as(PARTNER).collection('tv_clips').doc('s9a').set(clip(PARTNER, { status: 'active', productVideo: true, shopItemId: 'I1' })));
    await assertFails(as(PARTNER).collection('tv_clips').doc('s9b').set(clip(PARTNER, { status: 'active' })));
    await assertFails(as(PARTNER).collection('tv_clips').doc('s9c').set(clip(PARTNER, { status: 'active', linkKind: 'sm_offer', linkId: OFFER })));
  });
  await check('S10 active sm_offer — бегона/ўчирилган таклифга рад; мавжуд pending клипни ўзи active қила олмайди', async () => {
    await assertFails(as(STRANGER).collection('tv_clips').doc('s10a').set(clip(STRANGER, { status: 'active', productVideo: true, linkKind: 'sm_offer', linkId: OFFER })));
    await assertFails(as(PARTNER).collection('tv_clips').doc('s10b').set(clip(PARTNER, { status: 'active', productVideo: true, linkKind: 'sm_offer', linkId: OFFER_DEL })));
    await assertFails(as(PARTNER).doc('tv_clips/s1').update({ status: 'active' }));
  });

  await check('S11 feedApproval* — эга яратишда ҳам, таҳрирда ҳам ёза олмайди (лентага ўзи чиқмасин)', async () => {
    for (const [k, v] of [['feedApproval', 'approved'], ['feedApprovalBy', PARTNER], ['feedApprovalReason', ''], ['feedApprovalAt', serverTimestamp()]]) {
      await assertFails(as(PARTNER).collection('tv_clips').doc(`s11_${k}`).set(clip(PARTNER, { status: 'active', productVideo: true, linkKind: 'sm_offer', linkId: OFFER, [k]: v })));
      await assertFails(as(PARTNER).doc('tv_clips/smv').update({ [k]: v }));
      await assertFails(as(PARTNER).doc('tv_clips/old').update({ [k]: v }));
    }
  });

  // ─── H: оғир ижобий шакл (таом + ҳамкор + ижтимоий розилик + productVideo) — 1000 ифода чегарасидан ошмасин ───
  await check('H1 таом видеоси (restaurant_item) productVideo + socialConsent билан — яратилади', async () => {
    await testEnv.withSecurityRulesDisabled(async (ctx) => {
      await ctx.firestore().doc(`restaurants/r1/members/${PARTNER}`).set({ role: 'owner' });
      await ctx.firestore().doc('restaurants/r1/menu_items/osh').set({ name: 'Ош' });
    });
    await assertSucceeds(as(PARTNER).collection('tv_clips').doc('h1').set(clip(PARTNER, {
      productVideo: true, linkKind: 'restaurant_item', linkId: 'r1', linkItemId: 'osh',
      socialConsent: true, socialNetworks: ['instagram', 'telegram'], socialConsentAt: serverTimestamp(), socialConsentVersion: 1,
      searchTokens: ['ош', 'палов'], showPhone: true, description: 'Иссиқ ош', price: 25000,
    })));
  });

  // ─── M ───
  await check('M1 productVideoSeconds — яратишда ҳам, таҳрирда ҳам клиентга рад', async () => {
    await assertFails(as(PARTNER).collection('tv_clips').doc('m1').set(clip(PARTNER, { productVideo: true, shopItemId: 'I1', productVideoSeconds: 9.5 })));
    await assertFails(as(PARTNER).doc('tv_clips/pv').update({ productVideoSeconds: 3 }));
  });

  // ─── B ───
  const badge = { clipId: 'pv', posterUrl: 'https://x/p.jpg', seconds: 10 };
  // Айнан `TvShopItem.toMap()` шакли (tv_shop_items_rules.test.js `appItem`).
  const appItem = (extra = {}) => ({
    ownerPhone: PARTNER, ownerName: 'Ali', title: 'Non', price: 5000, photoUrl: 'https://x/a.jpg',
    photoUrls: ['https://x/a.jpg'], kind: 'product', districtId: 'gurlan', districtLabel: '', description: 'Issiq non',
    clipIds: [], viewCount: 0, socialConsent: false, status: 'active', createdAt: serverTimestamp(), ...extra,
  });
  await check('B1 tv_shop_items: эгаси `video` ёза олмайди; яратишда ҳам (белгисиз худди шу шакл — ўтади)', async () => {
    await assertFails(as(PARTNER).doc('tv_shop_items/I1').update({ video: badge }));
    await assertSucceeds(as(PARTNER).collection('tv_shop_items').doc('I2').set(appItem()));
    await assertFails(as(PARTNER).collection('tv_shop_items').doc('I3').set(appItem({ video: badge })));
  });
  await check('B2 tv_shop_items: эгасининг оддий таҳрири (сарлавҳа) — аввалгидек рухсат', () =>
    assertSucceeds(as(PARTNER).doc('tv_shop_items/I1').update({ title: 'Телефон 2' })));
  await check('B3 platform_products: админ ҳам клиентдан `video` ёза олмайди (фақат CF)', () =>
    assertFails(as(OTHER).doc(`platform_products/${OFFER}`).update({ video: badge })));
  await check('B4 wholesale_products: эгаси `video` ёза олмайди (видео боғлаш йўли ҳам)', async () => {
    await assertFails(as(PARTNER).doc('wholesale_products/W1').update({ video: badge }));
    await assertFails(as(PARTNER).doc('wholesale_products/W1').update({ videoClipIds: ['pv'], video: badge }));
  });
  await check('B5 product_video_config — клиент ўқий ҳам, ёза ҳам олмайди (админ ҳам — фақат CF)', async () => {
    await assertFails(as(PARTNER).doc('product_video_config/main').get());
    await assertFails(as(OTHER).doc('product_video_config/main').set({ stage: 'public' }));
  });

  // ─── Диагностика (ўзгаришдан мустақил): ilova TvClip.toMap() доим `processingStatus` юборади ───
  await check('D1 [диагностика] processingStatus билан яратиш — рад (HIGH-3, эски қоида)', () =>
    assertFails(as(PARTNER).collection('tv_clips').doc('d1').set(clip(PARTNER, { processingStatus: 'ready' }))));

  await testEnv.cleanup();
  const failed = results.filter((r) => !r).length;
  console.log(`\n${results.length - failed}/${results.length} passed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
