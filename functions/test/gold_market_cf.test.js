/**
 * «Тилла бозори» (эга 2026-12-18) — сервер: ҲАҚИҚИЙ `functions/index.js`, Firestore Emulator.
 *
 *   firebase emulators:exec --only firestore,auth --project demo-gold-market --config <abs json> \
 *     "node test/gold_market_cf.test.js"
 *
 * onShopItemModeration (тилла шакли, кунлик чек ЙЎҚ — 11-чи ва 25-чи эълон ўтади (эга 2026-12-18), такрор белгиси,
 * авто режим, архивдан қайтариш),
 * renewMarketListing (archived), adminModerateListing (нотўғри тилла тасдиқланмайди; тасдиқ rejectCode'ни олади;
 * round 2: фаол тиллани рад этиш / блоклаш — сабаб, аудит, хабар, такрор = changed:false, параллел — битта ёзув),
 * бошқа бозорлар — аввалгидек. showPhone ЙЎҚ (эга 2026-12-18).
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:20061';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-gold-market';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index');
const admin = require('firebase-admin');
const m = require('../market_moderation');
const { resetAutoApproveCache, resetGoldCaches } = m;
const gm = require('../gold_market');
const ml = require('../market_lists');

const db = admin.firestore();
const TS = admin.firestore.Timestamp;
const ADMIN = '998915000001';
const OWNER = '998901112233';
const OWNER2 = '998901112244';
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.stack || e.message}`);
  }
};
async function expectCode(promise, code, status) {
  await assert.rejects(promise, (e) => {
    const got = (e.details && e.details.code) || e.message;
    assert.strictEqual(got, code, `kod ${got}: ${e.message}`);
    if (status) assert.strictEqual(e.code, status, `status ${e.code}`);
    return true;
  });
}
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
const items = db.collection('tv_shop_items');
const news = async (uid) => (await db.collection('admin_news').where('targetUserId', '==', uid).get()).docs.map((d) => d.data());

async function writeAndTrigger(id, writeFn) {
  const ref = items.doc(id);
  const before = await ref.get();
  await writeFn(ref);
  const after = await ref.get();
  await fns.onShopItemModeration.run({ before, after }, { params: { itemId: id } });
  return { before, after, data: (await ref.get()).data() };
}
/** Тўғри тилла эълони (шартнома; ownerUid бор — Auth қидирилмайди). */
const goldItem = (extra = {}) => ({
  ownerPhone: OWNER, ownerUid: 'uidOwner1', ownerName: 'Дўкон', sellerName: 'Аҳмад', title: 'Сирға 585',
  description: 'd', price: 4860000, priceUnit: '', market: 'gold', category: 'earrings',
  attrs: { weight_mg: 3240, purity: '585', stone: 'cubic_zirconia' },
  photoUrls: ['https://x/1.jpg'], photoUrl: 'https://x/1.jpg', photoThumbs: ['https://x/1t.jpg'], photoZoom: ['https://x/1z.jpg'],
  clipIds: [], kind: 'product', status: 'pending', viewCount: 0, districtId: 'gurlan', regionId: 'xorazm',
  ...extra,
});
/** Эски кунлик чек ҳисоб коллекцияси (олиб ташланган) — ҳеч қачон ёзилмаслиги керак. */
const oldCapDocs = async () => (await db.collection('market_daily_caps').get()).size;
const setAuto = async (v) => {
  await db.collection('settings').doc('app').set({ shopItemAutoApprove: v });
  resetAutoApproveCache();
};
/** `server_config/gold_market`: эски `dailyListingLimit` калити қолган бўлса ҳам эътиборсиз (регрессия). */
const setGoldConfig = async (extra = {}) => {
  await db.doc('server_config/gold_market').set({ sellerFeeStage: 'off', ...extra });
  resetGoldCaches();
};
const moderate = (data, who = ADMIN) => fns.adminModerateListing.run(data, ctxOf(who));
const renew = (data, who = OWNER) => fns.renewMarketListing.run(data, ctxOf(who));

async function main() {
  await clearEmulator();
  await db.collection('users').doc(ADMIN).set({ role: 'admin' });
  await db.collection('users').doc(OWNER).set({ role: 'user', appLang: 'uz_Latn' });
  await db.collection('users').doc(OWNER2).set({ role: 'user', appLang: 'ru' });
  await setAuto(false);
  await setGoldConfig();

  await check('G1 тўғри тилла яратилди → pending (new); такрор триггер — ёзув йўқ; чек ҳужжати ёзилмайди', async () => {
    const r = await writeAndTrigger('g1', (ref) => ref.set(goldItem()));
    assert.strictEqual(r.data.status, 'pending');
    assert.strictEqual(r.data.moderationReason, 'new');
    assert.ok(r.data.submittedAt);
    assert.strictEqual(r.data.rejectCode, undefined);
    assert.strictEqual(r.data.duplicateOf, undefined);
    const snap = await items.doc('g1').get();
    await fns.onShopItemModeration.run({ before: r.before, after: r.after }, { params: { itemId: 'g1' } });
    await fns.onShopItemModeration.run({ before: r.after, after: snap }, { params: { itemId: 'g1' } });
    assert.strictEqual((await items.doc('g1').get()).updateTime.toMillis(), snap.updateTime.toMillis(), 'loop/такрор йўқ');
    assert.strictEqual(await oldCapDocs(), 0, 'market_daily_caps ёзилмайди');
  });

  await check('G2 нотўғри (вазнсиз) → rejected + rejectCode GOLD_ATTR_REQUIRED + эга тилида матн + хабар', async () => {
    const r = await writeAndTrigger('g2', (ref) => ref.set(goldItem({ attrs: { purity: '585' } })));
    assert.strictEqual(r.data.status, 'rejected');
    assert.strictEqual(r.data.rejectCode, 'GOLD_ATTR_REQUIRED');
    assert.strictEqual(r.data.rejectReason, gm.REJECT_MESSAGES.invalid.uz_Latn);
    assert.strictEqual(r.data.moderatedBy, 'auto');
    assert.strictEqual(r.data.moderationReason, 'auto_invalid');
    assert.ok(r.data.submittedAt && r.data.rejectedAt);
    const n1 = await news(OWNER);
    assert.ok(n1.some((x) => String(x.body || '').includes(gm.REJECT_MESSAGES.invalid.uz_Latn)), `рад хабари: ${JSON.stringify(n1.map((x) => x.title))}`);
    const snap = await items.doc('g2').get();
    await fns.onShopItemModeration.run({ before: r.before, after: r.after }, { params: { itemId: 'g2' } });
    assert.strictEqual((await items.doc('g2').get()).updateTime.toMillis(), snap.updateTime.toMillis(), 'такрор — ёзув йўқ');
    assert.strictEqual((await news(OWNER)).length, n1.length, 'иккинчи хабар йўқ');
  });

  await check('G3 бошқа нотўғри шакллар: бўлим, расмсиз, 320 px узунлиги, исмсиз, нарх 0 (fixed) — ҳар бири ўз коди', async () => {
    const cases = [
      ['g3a', { category: 'fridges' }, 'GOLD_CATEGORY_INVALID'],
      ['g3b', { photoUrls: [], photoUrl: '', photoThumbs: [], photoZoom: [] }, 'GOLD_PHOTOS_INVALID'],
      ['g3c', { photoThumbs: ['a', 'b'] }, 'GOLD_PHOTO_SIZES_INVALID'],
      ['g3d', { sellerName: '' }, 'GOLD_SELLER_NAME_INVALID'],
      ['g3e', { price: 0 }, 'GOLD_PRICE_INVALID'],
      ['g3f', { attrs: { weight_mg: 10, ring_size: '17' } }, 'GOLD_ATTR_UNKNOWN'],
    ];
    for (const [id, extra, code] of cases) {
      const r = await writeAndTrigger(id, (ref) => ref.set(goldItem(extra)));
      assert.strictEqual(r.data.status, 'rejected', id);
      assert.strictEqual(r.data.rejectCode, code, id);
    }
    const z = await writeAndTrigger('g3z', (ref) => ref.set(goldItem({ price: 0, priceUnit: 'negotiable', title: 'Узук келишилади' })));
    assert.strictEqual(z.data.status, 'pending', 'нарх 0 + negotiable — ўтади');
  });

  // Регрессия (эга 2026-12-18 «чеклов олиб ташлансин»): аввал 11-чи эълон GOLD_DAILY_LIMIT билан рад этиларди.
  // Эски `dailyListingLimit: 1` калити production'да қолиб кетган бўлса ҳам эътиборсиз.
  await check('G4 кунлик чек ЙЎҚ (қўлда режим): ўша сотувчи бир кунда 25 та тўғри тилла — 11-чи ва 25-чиси ҳам pending, рад йўқ', async () => {
    const P = '998901114444';
    await db.collection('users').doc(P).set({ role: 'user', appLang: 'ru' });
    await setGoldConfig({ dailyListingLimit: 1 });
    const st = [];
    for (let i = 1; i <= 25; i += 1) {
      const r = await writeAndTrigger(`g4_${i}`, (ref) => ref.set(goldItem({ ownerPhone: P, title: `Узук ${i}`, category: 'rings', attrs: { weight_mg: 1000 + i } })));
      st.push(r.data);
    }
    for (const n of [11, 25]) {
      assert.strictEqual(st[n - 1].status, 'pending', `#${n}`);
      assert.strictEqual(st[n - 1].moderationReason, 'new', `#${n}`);
      assert.strictEqual(st[n - 1].rejectCode, undefined, `#${n}`);
    }
    assert.strictEqual(st.filter((d) => d.status === 'pending').length, 25, JSON.stringify(st.map((d) => d.status)));
    assert.strictEqual((await news(P)).length, 0, 'рад хабари йўқ');
    assert.strictEqual(await oldCapDocs(), 0, 'market_daily_caps ёзилмайди');
    await setGoldConfig();
  });

  await check('G5 кунлик чек ЙЎҚ (авто режим, триггерлар параллел): 25 та — 11-чи ва 25-чиси ҳам active', async () => {
    const P = '998901119999';
    await db.collection('users').doc(P).set({ role: 'user' });
    await setGoldConfig({ dailyListingLimit: 1 });
    await setAuto(true);
    const snaps = [];
    for (let i = 1; i <= 25; i += 1) {
      const id = `g5_${i}`;
      const ref = items.doc(id);
      const before = await ref.get();
      await ref.set(goldItem({ ownerPhone: P, title: `Кулон ${i}`, category: 'pendants', attrs: { weight_mg: 2000 + i } }));
      snaps.push({ id, before, after: await ref.get() });
    }
    await Promise.all(snaps.map((s) => fns.onShopItemModeration.run({ before: s.before, after: s.after }, { params: { itemId: s.id } })));
    const st = await Promise.all(snaps.map(async (s) => (await items.doc(s.id).get()).data()));
    for (const n of [11, 25]) {
      assert.strictEqual(st[n - 1].status, 'active', `#${n}`);
      assert.strictEqual(st[n - 1].moderatedBy, 'auto', `#${n}`);
      assert.ok(st[n - 1].expiresAt, `#${n} муддат`);
    }
    assert.strictEqual(st.filter((d) => d.status === 'active').length, 25, JSON.stringify(st.map((d) => d.status)));
    assert.strictEqual(await oldCapDocs(), 0);
    await setAuto(false);
    await setGoldConfig();
  });

  await check('G6 такрор белгиси: ўша сотувчи, ўша ном (бошқа регистр) + ўша вазн → duplicateOf (блок эмас); бошқа вазн — йўқ', async () => {
    const a = await writeAndTrigger('g6a', (ref) => ref.set(goldItem({ title: 'Ажойиб кулон', category: 'pendants', attrs: { weight_mg: 2500 } })));
    assert.strictEqual(a.data.duplicateOf, undefined);
    const b = await writeAndTrigger('g6b', (ref) => ref.set(goldItem({ title: '  АЖОЙИБ   кулон ', category: 'pendants', attrs: { weight_mg: 2500 } })));
    assert.strictEqual(b.data.status, 'pending');
    assert.strictEqual(b.data.duplicateOf, 'g6a');
    const c = await writeAndTrigger('g6c', (ref) => ref.set(goldItem({ title: 'Ажойиб кулон', category: 'pendants', attrs: { weight_mg: 2501 } })));
    assert.strictEqual(c.data.duplicateOf, undefined);
    const o = await writeAndTrigger('g6o', (ref) => ref.set(goldItem({ ownerPhone: OWNER2, title: 'Ажойиб кулон', category: 'pendants', attrs: { weight_mg: 2500 } })));
    assert.strictEqual(o.data.duplicateOf, undefined, 'бошқа сотувчи');
  });

  await check('G7 авто режим: тўғри → active; active таҳрири (тўғри) — active, ёзув йўқ; нотўғри таҳрир → rejected', async () => {
    await setAuto(true);
    const r = await writeAndTrigger('g7', (ref) => ref.set(goldItem({ title: 'Билагузук', category: 'bangles', attrs: { weight_mg: 9000 } })));
    assert.strictEqual(r.data.status, 'active');
    assert.strictEqual(r.data.moderatedBy, 'auto');
    const e = await writeAndTrigger('g7', (ref) => ref.update({ title: 'Билагузук янги' }));
    assert.strictEqual(e.data.status, 'active');
    assert.strictEqual((await items.doc('g7').get()).updateTime.toMillis(), e.after.updateTime.toMillis(), 'ёзув йўқ');
    const bad = await writeAndTrigger('g7', (ref) => ref.update({ attrs: { weight_mg: 9000, purity: '123' } }));
    assert.strictEqual(bad.data.status, 'rejected');
    assert.strictEqual(bad.data.rejectCode, 'GOLD_ATTR_INVALID');
    assert.strictEqual(bad.data.submittedAt.toMillis(), r.data.submittedAt.toMillis(), 'таҳрирда submittedAt ўзгармайди');
    await setAuto(false);
  });

  await check('G8 қўлда режим: active тилла таҳрири → pending (owner_edit); нотўғри таҳрир → rejected', async () => {
    await items.doc('g8').set(goldItem({ status: 'active', expiresAt: TS.fromMillis(Date.now() + 5 * 86400000) }));
    const ok = await writeAndTrigger('g8', (ref) => ref.update({ title: 'Янги ном' }));
    assert.strictEqual(ok.data.status, 'pending'); assert.strictEqual(ok.data.moderationReason, 'owner_edit');
    await items.doc('g8b').set(goldItem({ status: 'active' }));
    const bad = await writeAndTrigger('g8b', (ref) => ref.update({ photoUrls: [], photoUrl: '' }));
    assert.strictEqual(bad.data.status, 'rejected'); assert.strictEqual(bad.data.rejectCode, 'GOLD_PHOTOS_INVALID');
    // P1-rules сўрови: сотувчи исми / мўлжал ўзгарса — қайта модерация.
    await items.doc('g8c').set(goldItem({ status: 'active' }));
    assert.strictEqual((await writeAndTrigger('g8c', (ref) => ref.update({ sellerName: 'Бошқа исм' }))).data.status, 'pending');
    await items.doc('g8d').set(goldItem({ status: 'active' }));
    assert.strictEqual((await writeAndTrigger('g8d', (ref) => ref.update({ landmark: 'Янги мўлжал' }))).data.status, 'pending');
  });

  await check('G9 архивдан қайтариш: renewMarketListing (archived → pending, unarchive), триггер — ёзув йўқ; эга ўзи ёзса — белги қўйилади', async () => {
    await items.doc('g9').set(goldItem({ status: 'archived' }));
    const before = await items.doc('g9').get();
    const res = await renew({ collection: 'tv_shop_items', id: 'g9' });
    assert.strictEqual(res.status, 'pending'); assert.strictEqual(res.unarchived, true);
    const after = await items.doc('g9').get();
    assert.strictEqual(after.data().moderationReason, 'unarchive');
    await fns.onShopItemModeration.run({ before, after }, { params: { itemId: 'g9' } });
    assert.strictEqual((await items.doc('g9').get()).updateTime.toMillis(), after.updateTime.toMillis(), 'callable белгилаган — ёзув йўқ');
    await items.doc('g9o').set(goldItem({ status: 'archived', moderationReason: 'auto' }));
    const o = await writeAndTrigger('g9o', (ref) => ref.update({ status: 'pending' }));
    assert.strictEqual(o.data.status, 'pending'); assert.strictEqual(o.data.moderationReason, 'unarchive'); assert.ok(o.data.submittedAt);
    const again = await renew({ collection: 'tv_shop_items', id: 'g9o' });
    assert.strictEqual(again.changed, false, 'pending — қайта чақирув ўзгаришсиз');
    // sold — қайтарилмайди.
    await items.doc('g9s').set(goldItem({ status: 'sold' }));
    await expectCode(renew({ collection: 'tv_shop_items', id: 'g9s' }), 'LISTING_NOT_EXPIRED', 'failed-precondition');
    await expectCode(renew({ collection: 'tv_shop_items', id: 'g9s' }, OWNER2), 'NOT_OWNER', 'permission-denied');
  });

  await check('G10 авто режимда архивдан қайтариш → active; нотўғри архив эълони → rejected', async () => {
    await setAuto(true);
    await items.doc('g10').set(goldItem({ status: 'archived' }));
    const r = await writeAndTrigger('g10', (ref) => ref.update({ status: 'pending' }));
    assert.strictEqual(r.data.status, 'active');
    await items.doc('g10b').set(goldItem({ status: 'archived', attrs: { purity: '585' } }));
    const b = await writeAndTrigger('g10b', (ref) => ref.update({ status: 'pending' }));
    assert.strictEqual(b.data.status, 'rejected'); assert.strictEqual(b.data.rejectCode, 'GOLD_ATTR_REQUIRED');
    await setAuto(false);
  });

  await check('G11 админ: нотўғри тилла (pending) тасдиқланмайди GOLD_LISTING_INVALID; сервер рад этганни тасдиқлайди — rejectCode олинади', async () => {
    await items.doc('g11').set(goldItem({ status: 'pending', attrs: { weight_mg: 5, stone: 'glass' } }));
    await expectCode(moderate({ collection: 'tv_shop_items', id: 'g11', decision: 'approve' }), 'GOLD_LISTING_INVALID', 'failed-precondition');
    assert.strictEqual((await items.doc('g11').get()).data().status, 'pending');
    // Админ тузатиб тасдиқлайди (attrs edits).
    const fixed = await moderate({ collection: 'tv_shop_items', id: 'g11', decision: 'approve', edits: { attrs: { weight_mg: 5, stone: 'none' } } });
    assert.strictEqual(fixed.status, 'active');
    await items.doc('g11b').set(goldItem({ status: 'rejected', rejectCode: 'GOLD_PRICE_INVALID', rejectReason: 'x' }));
    await moderate({ collection: 'tv_shop_items', id: 'g11b', decision: 'approve' });
    const d = (await items.doc('g11b').get()).data();
    assert.strictEqual(d.status, 'active'); assert.strictEqual(d.rejectCode, undefined); assert.strictEqual(d.rejectReason, undefined);
  });

  await check('G12 админ расмни олиб ташласа 320/1600 px рўйхатлари ҳам мос', async () => {
    await items.doc('g12').set(goldItem({
      photoUrls: ['https://x/a.jpg', 'https://x/b.jpg'], photoUrl: 'https://x/a.jpg',
      photoThumbs: ['https://x/at.jpg', 'https://x/bt.jpg'], photoZoom: ['https://x/az.jpg', 'https://x/bz.jpg'],
    }));
    await moderate({ collection: 'tv_shop_items', id: 'g12', decision: 'approve', edits: { photoUrls: ['https://x/b.jpg'] } });
    const d = (await items.doc('g12').get()).data();
    assert.deepStrictEqual([d.photoUrls, d.photoUrl, d.photoThumbs, d.photoZoom],
      [['https://x/b.jpg'], 'https://x/b.jpg', ['https://x/bt.jpg'], ['https://x/bz.jpg']]);
  });

  await check('G13 таъриф жонли taxonomy/markets дан (янги вариант кодсиз ўтади); ҳужжатда gold йўқ — v7 файл', async () => {
    const live = JSON.parse(JSON.stringify(gm.bundledGoldDef()));
    live.fields.find((f) => f.key === 'stone').options.push({ id: 'topaz', names: { uz_Cyrl: 'Топаз', uz_Latn: 'Topaz', ru: 'Топаз' } });
    await db.doc('taxonomy/markets').set({ version: 7, markets: { gold: live } });
    resetGoldCaches();
    const r = await writeAndTrigger('g13', (ref) => ref.set(goldItem({ title: 'Топазли узук', category: 'rings', attrs: { weight_mg: 4000, stone: 'topaz' } })));
    assert.strictEqual(r.data.status, 'pending');
    await db.doc('taxonomy/markets').set({ version: 6, markets: { meat: {} } });
    resetGoldCaches();
    const b = await writeAndTrigger('g13b', (ref) => ref.set(goldItem({ title: 'Топазли узук 2', category: 'rings', attrs: { weight_mg: 4001, stone: 'topaz' } })));
    assert.strictEqual(b.data.rejectCode, 'GOLD_ATTR_INVALID', 'v7 файлда topaz йўқ');
    await db.doc('taxonomy/markets').delete();
    resetGoldCaches();
  });

  await check('G14 бошқа бозорлар аввалгидек: appliances яратилди → pending, rejectCode йўқ', async () => {
    const r = await writeAndTrigger('g14', (ref) => ref.set({
      ownerPhone: '998901117777', ownerUid: 'uidX', title: 'Музлаткич', price: 0, photoUrls: ['p'], clipIds: [],
      kind: 'product', status: 'active', market: 'appliances', category: 'fridges', attrs: { brand: 'LG' },
    }));
    assert.strictEqual(r.data.status, 'pending');
    assert.strictEqual(r.data.rejectCode, undefined);
    assert.strictEqual(await oldCapDocs(), 0);
  });

  // ── Админ: ФАОЛ тилла эълонини бозордан олиш (reject) / блоклаш (block) — эга 2026-12-18, round 2 ──
  const audits = async (id) => (await db.collection('admin_audit').where('id', '==', id).get()).docs.map((d) => d.data());
  const dirtySeq = async () => (((await db.doc(`${ml.META_COLLECTION}/${ml.DIRTY_DOC}`).get()).data() || {}).seq || {}).gold || 0;
  const activeGold = (extra = {}) => goldItem({ status: 'active', expiresAt: TS.fromMillis(Date.now() + 20 * 86400000), ...extra });

  await check('G15 админ фаол тиллани рад этади: rejected + сабаб + аудит + «бозордан олинди» хабари; бозор рўйхатидан чиқади; такрор — changed:false', async () => {
    await items.doc('g15').set(activeGold({ title: 'Кулон 15', rejectCode: 'OLD' }));
    const before = await items.doc('g15').get();
    const n0 = (await news(OWNER)).length;
    const seq0 = await dirtySeq();
    const res = await moderate({ collection: 'tv_shop_items', id: 'g15', decision: 'reject', reason: '  Сурат бошқа сайтдан олинган  ' });
    assert.deepStrictEqual(res, { ok: true, collection: 'tv_shop_items', id: 'g15', status: 'rejected', changed: true, expiresAt: null, editedFields: [] });
    const after = await items.doc('g15').get();
    const d = after.data();
    assert.strictEqual(d.status, 'rejected');
    assert.strictEqual(d.rejectReason, 'Сурат бошқа сайтдан олинган', 'trim');
    assert.ok(d.rejectedAt && d.moderatedAt && d.moderatedBy);
    assert.notStrictEqual(d.moderatedBy, ADMIN, 'эълонда телефон эмас (S2 тахаллус)');
    assert.strictEqual(d.rejectCode, undefined, 'эски авто код олинди');
    const a = await audits('g15');
    assert.strictEqual(a.length, 1);
    assert.deepStrictEqual([a[0].kind, a[0].decision, a[0].actor, a[0].previousStatus, a[0].nextStatus, a[0].reason],
      ['listing_moderation', 'reject', ADMIN, 'active', 'rejected', 'Сурат бошқа сайтдан олинган']);
    const n1 = await news(OWNER);
    assert.strictEqual(n1.length, n0 + 1);
    const msg = n1.find((x) => String(x.body || '').includes('Сурат бошқа сайтдан олинган'));
    assert.ok(msg && msg.title === m.MESSAGES.listing_removed.uz_Latn.title, `хабар: ${JSON.stringify(n1.map((x) => x.title))}`);
    // Триггерлар: модерация — ёзув йўқ (цикл йўқ); бозор рўйхати — белги (фаол → нофаол).
    await fns.onShopItemModeration.run({ before, after }, { params: { itemId: 'g15' } });
    assert.strictEqual((await items.doc('g15').get()).updateTime.toMillis(), after.updateTime.toMillis(), 'триггер ёзмайди');
    await fns.onMarketListItemWrite.run({ before, after }, { params: { itemId: 'g15' } });
    assert.ok(await dirtySeq() > seq0, 'market_lists gold белгиси');
    // Такрор чақирув (retry / иккинчи босиш): ўзгаришсиз.
    const again = await moderate({ collection: 'tv_shop_items', id: 'g15', decision: 'reject', reason: 'бошқа' });
    assert.strictEqual(again.changed, false); assert.strictEqual(again.status, 'rejected');
    assert.strictEqual((await items.doc('g15').get()).updateTime.toMillis(), after.updateTime.toMillis(), 'ёзув йўқ');
    assert.strictEqual((await audits('g15')).length, 1, 'иккинчи аудит йўқ');
    assert.strictEqual((await news(OWNER)).length, n0 + 1, 'иккинчи хабар йўқ');
    // Админ кейин қайта тасдиқлаши мумкин (rejected → active, аввалгидек).
    assert.strictEqual((await moderate({ collection: 'tv_shop_items', id: 'g15', decision: 'approve' })).status, 'active');
  });

  await check('G16 админ блоклайди: active → blocked + «блокланди» хабари (ru) + аудит; такрор — changed:false; блокдан тасдиқ/рад йўқ', async () => {
    await items.doc('g16').set(activeGold({ ownerPhone: OWNER2, title: 'Узук 16' }));
    const res = await moderate({ collection: 'tv_shop_items', id: 'g16', decision: 'block', reason: 'Сохта тилла' });
    assert.strictEqual(res.status, 'blocked'); assert.strictEqual(res.changed, true);
    const d = (await items.doc('g16').get()).data();
    assert.deepStrictEqual([d.status, d.rejectReason], ['blocked', 'Сохта тилла']);
    assert.ok(d.rejectedAt && d.moderatedAt);
    const a = await audits('g16');
    assert.deepStrictEqual([a.length, a[0].decision, a[0].previousStatus, a[0].nextStatus, a[0].reason], [1, 'block', 'active', 'blocked', 'Сохта тилла']);
    const n = await news(OWNER2);
    assert.ok(n.some((x) => x.title === m.MESSAGES.listing_blocked.ru.title && String(x.body).includes('Сохта тилла')), JSON.stringify(n.map((x) => x.title)));
    const cnt = n.length;
    assert.strictEqual((await moderate({ collection: 'tv_shop_items', id: 'g16', decision: 'block', reason: 'x' })).changed, false);
    assert.strictEqual((await audits('g16')).length, 1);
    assert.strictEqual((await news(OWNER2)).length, cnt);
    await expectCode(moderate({ collection: 'tv_shop_items', id: 'g16', decision: 'reject', reason: 'x' }), 'LISTING_NOT_PENDING', 'failed-precondition');
    await expectCode(moderate({ collection: 'tv_shop_items', id: 'g16', decision: 'approve' }), 'LISTING_NOT_PENDING', 'failed-precondition');
    assert.strictEqual((await items.doc('g16').get()).data().status, 'blocked');
    // Бошқа ҳолатлардан ҳам блокланади; deleted — йўқ; эга renewMarketListing билан блокдан чиқа олмайди.
    for (const s of ['pending', 'rejected', 'expired', 'archived', 'sold']) {
      await items.doc(`g16_${s}`).set(goldItem({ status: s }));
      assert.strictEqual((await moderate({ collection: 'tv_shop_items', id: `g16_${s}`, decision: 'block', reason: 'r' })).status, 'blocked', s);
    }
    await items.doc('g16_del').set(goldItem({ status: 'deleted' }));
    await expectCode(moderate({ collection: 'tv_shop_items', id: 'g16_del', decision: 'block', reason: 'r' }), 'LISTING_NOT_PENDING', 'failed-precondition');
    await expectCode(renew({ collection: 'tv_shop_items', id: 'g16' }, OWNER2), 'LISTING_NOT_EXPIRED', 'failed-precondition');
  });

  await check('G17 текширувлар: сабабсиз; бошқа бозорни блоклаш; бошқа коллекция; edits; номаълум қарор; ҳужжат йўқ; админ эмас; бошқа бозор active рад — аввалгидек', async () => {
    await items.doc('g17').set(activeGold());
    await expectCode(moderate({ collection: 'tv_shop_items', id: 'g17', decision: 'reject' }), 'REASON_REQUIRED', 'invalid-argument');
    await expectCode(moderate({ collection: 'tv_shop_items', id: 'g17', decision: 'block', reason: '   ' }), 'REASON_REQUIRED', 'invalid-argument');
    await expectCode(moderate({ collection: 'tv_shop_items', id: 'g17', decision: 'block', reason: 'r', edits: { title: 'x' } }), 'EDITS_REQUIRE_APPROVE', 'invalid-argument');
    await expectCode(moderate({ collection: 'tv_shop_items', id: 'g17', decision: 'remove', reason: 'r' }), 'DECISION_INVALID', 'invalid-argument');
    await expectCode(moderate({ collection: 'realty_listings', id: 'g17', decision: 'block', reason: 'r' }), 'DECISION_NOT_SUPPORTED', 'invalid-argument');
    await expectCode(moderate({ collection: 'tv_shop_items', id: 'nope17', decision: 'block', reason: 'r' }), 'LISTING_NOT_FOUND', 'not-found');
    await assert.rejects(moderate({ collection: 'tv_shop_items', id: 'g17', decision: 'block', reason: 'r' }, OWNER), (e) => e.code === 'permission-denied');
    assert.strictEqual((await items.doc('g17').get()).data().status, 'active', 'ҳеч бири ёзмади');
    assert.strictEqual((await audits('g17')).length, 0);
    await items.doc('g17o').set({ ownerPhone: OWNER, ownerUid: 'uidOwner1', title: 'Музлаткич', status: 'active', market: 'appliances', category: 'fridges' });
    await expectCode(moderate({ collection: 'tv_shop_items', id: 'g17o', decision: 'block', reason: 'r' }), 'DECISION_NOT_SUPPORTED', 'failed-precondition');
    await expectCode(moderate({ collection: 'tv_shop_items', id: 'g17o', decision: 'reject', reason: 'r' }), 'LISTING_NOT_PENDING', 'failed-precondition');
    assert.strictEqual((await items.doc('g17o').get()).data().status, 'active');
  });

  await check('G18 икки админ бир вақтда (параллел reject × 3): битта ёзув, битта аудит, битта хабар', async () => {
    await items.doc('g18').set(activeGold({ title: 'Билагузук 18' }));
    const n0 = (await news(OWNER)).length;
    const rs = await Promise.all([1, 2, 3].map((i) => moderate({ collection: 'tv_shop_items', id: 'g18', decision: 'reject', reason: `сабаб ${i}` })));
    assert.strictEqual(rs.filter((r) => r.changed).length, 1, JSON.stringify(rs));
    assert.ok(rs.every((r) => r.status === 'rejected'));
    assert.strictEqual((await audits('g18')).length, 1);
    assert.strictEqual((await news(OWNER)).length, n0 + 1);
  });

  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed}/${results.length} gold market CF checks passed.`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
