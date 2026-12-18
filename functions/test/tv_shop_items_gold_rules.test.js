/**
 * «Тилла бозори» (эга 2026-12-18, D1–D16) — tv_shop_items `market: 'gold'` ҳужжатлари, market_stats ва ❤ қоидалари.
 *
 *   firebase emulators:exec --only firestore --project demo-gold-rules \
 *     "node test/tv_shop_items_gold_rules.test.js"
 *   (бошқа қоида матнини синаш: RULES_FILE=<йўл>)
 *
 * Шартнома: .claude/agent_specs/gold_market_B.md «Field contract». Gold яратиш — фақат `pending`, рухсат этилган калитлар
 * (hasOnly; `showPhone` йўқ — эга 2026-12-18), бўлим 10 ID'дан бири, attrs (weight_mg int 1..5 000 000 мажбурий, рўйхат
 * қийматлари, ring_size/chain_len_cm/set_kind фақат ўз бўлимида), photoThumbs/photoZoom ≤ 7, sellerName 1..60,
 * landmark ≤ 120, нарх бирлиги '' | negotiable (0 — фақат negotiable). Эга ҳолатлари: sold / archived / archived → pending / deleted; active/rejected/blocked/expired — йўқ.
 * Бошқа бозорлар аввалгидек (регрессия бўлими).
 */
'use strict';
const path = require('path');
const fs = require('fs');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');
const { serverTimestamp, Timestamp, deleteField, arrayUnion } = require('firebase/firestore');

const RULES_PATH = process.env.RULES_FILE
  ? path.resolve(process.env.RULES_FILE)
  : path.join(__dirname, '..', '..', 'firestore.rules');
const [HOST, PORT] = (process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080').split(':');

const OWNER = '998901112233';
const ADMIN = '998901110000';
const OTHER = '998912000001';
const CATEGORIES = ['earrings', 'rings', 'neck_chains', 'sets', 'bracelet_chains', 'bangles', 'wedding_rings', 'pendants',
  'necklaces', 'other_gold'];
const PURITIES = ['375', '500', '583', '585', '750', '875', '916', '958', '999', 'unknown'];
const STONES = ['none', 'diamond', 'cubic_zirconia', 'ruby', 'sapphire', 'emerald', 'pearl', 'other', 'unknown'];
const RING_SIZES = ['15', '15.5', '16', '16.5', '17', '17.5', '18', '18.5', '19', '19.5', '20', '20.5', '21', '21.5', '22',
  '22.5', '23'];
const url = (n, s = 960) => `https://e.test/item_${n}_${s}.jpg`;
const urls = (k, s) => Array.from({ length: k }, (_, i) => url(i, s));

async function main() {
  const testEnv = await initializeTestEnvironment({
    projectId: 'demo-gold-rules',
    firestore: { rules: fs.readFileSync(RULES_PATH, 'utf8'), host: HOST, port: Number(PORT) },
  });
  const results = [];
  const check = async (name, fn) => {
    try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
      results.push(false); console.log(`FAIL - ${name} :: ${e.message}`);
    }
  };
  const as = (phone) => testEnv.authenticatedContext(`uid_${phone}`, { phone_number: `+${phone}` }).firestore();
  const unauth = () => testEnv.unauthenticatedContext().firestore();
  const items = (phone = OWNER) => as(phone).collection('tv_shop_items');
  const seed = (fn) => testEnv.withSecurityRulesDisabled((ctx) => fn(ctx.firestore()));
  // Янги илова ёзадиган тўлиқ gold ҳужжати (TvShopItem.toMap + gold майдонлари).
  const gold = (extra = {}) => ({
    ownerPhone: OWNER, ownerUid: `uid_${OWNER}`, ownerName: 'Mening do\'konim', sellerName: 'Aziza',
    title: 'Tilla sirg\'a', description: 'Yangi, qutisi bor', price: 4500000,
    photoUrl: url(0), photoUrls: urls(2), photoThumbs: urls(2, 320), photoZoom: urls(2, 1600),
    kind: 'product', market: 'gold', category: 'earrings',
    attrs: { condition: 'new', purity: '585', gold_color: 'yellow', stone: 'cubic_zirconia', weight_mg: 3240, has_docs: 'yes', bargain: 'no' },
    regionId: 'xorazm', taxonomyVersion: 7, districtId: 'gurlan', districtLabel: 'Gurlan', landmark: 'Dehqon bozori yonida',
    clipIds: [], viewCount: 0, socialConsent: false, status: 'pending', createdAt: serverTimestamp(),
    ...extra,
  });
  const goldAttrs = (category, attrs) => gold({ category, attrs: { weight_mg: 5000, ...attrs } });
  const legacy = (extra = {}) => ({
    ownerPhone: OWNER, title: 'Muzlatgich', description: '', price: 3500000, photoUrls: [], clipIds: [],
    kind: 'product', status: 'active', viewCount: 0, ...extra,
  });
  // Сервер ёзган ҳолатдаги gold ҳужжати (модерация майдонлари билан).
  const seededGold = (status, extra = {}) => ({
    ...gold({ status, createdAt: Timestamp.fromMillis(1) }), moderatedBy: 'A', expiresAt: Timestamp.fromMillis(Date.now() + 1e9),
    submittedAt: Timestamp.fromMillis(1), ...extra,
  });
  const STATUSES = ['active', 'pending', 'expired', 'rejected', 'blocked', 'sold', 'archived', 'deleted'];
  let n = 0;
  const reseed = async (status, extra = {}) => {
    n += 1;
    const id = `g_${status}_${n}`;
    await seed((db) => db.collection('tv_shop_items').doc(id).set(seededGold(status, extra)));
    return id;
  };

  await testEnv.clearFirestore();
  await seed(async (db) => {
    await db.collection('users').doc(ADMIN).set({ role: 'admin' });
    await db.collection('users').doc(OWNER).set({ role: 'user' });
    await db.collection('users').doc(OTHER).set({ role: 'user' });
    await db.collection('market_stats').doc('gold').set({
      categories: { earrings: { minPrice: 1200000, count: 3 } }, updatedAt: Timestamp.fromMillis(1),
    });
  });

  // ── Яратиш: ижобий ва чегара ──
  await check('G1 тўлиқ gold эълони (pending) — яратилади; минимал (фақат вазн, ихтиёрийларсиз) — яратилади', async () => {
    await assertSucceeds(items().doc('g_full').set(gold()));
    const min = gold({ attrs: { weight_mg: 1 } });
    for (const k of ['sellerName', 'landmark', 'photoThumbs', 'photoZoom', 'ownerUid', 'regionId', 'taxonomyVersion']) delete min[k];
    await assertSucceeds(items().doc('g_min').set(min));
  });
  await check('G2 10 бўлимнинг ҳар бири — ўтади; рўйхатда йўқ / бўш / йўқ бўлим — рад', async () => {
    for (const c of CATEGORIES) await assertSucceeds(items().doc(`g_cat_${c}`).set(gold({ category: c })));
    await assertFails(items().doc('gx_c1').set(gold({ category: 'phones' })));
    await assertFails(items().doc('gx_c2').set(gold({ category: 'Earrings' })));
    await assertFails(items().doc('gx_c3').set(gold({ category: '' })));
    const noCat = gold(); delete noCat.category;
    await assertFails(items().doc('gx_c4').set(noCat));
  });
  await check('G3 ҳолат: фақат pending; active / йўқ / sold / archived / expired билан яратиш — рад', async () => {
    for (const st of ['active', 'sold', 'archived', 'expired', 'rejected', 'blocked', 'deleted']) {
      await assertFails(items().doc(`gx_st_${st}`).set(gold({ status: st })));
    }
    const noStatus = gold(); delete noStatus.status;
    await assertFails(items().doc('gx_st_none').set(noStatus));
  });
  await check('G4 weight_mg: 1 ва 5 000 000 — ўтади (чегара); 0 / 5 000 001 / каср / сатр / манфий / йўқ — рад', async () => {
    await assertSucceeds(items().doc('g_w1').set(goldAttrs('rings', { weight_mg: 1 })));
    await assertSucceeds(items().doc('g_w5m').set(goldAttrs('rings', { weight_mg: 5000000 })));
    for (const [i, w] of [0, 5000001, 3.24, '3240', -5, null].entries()) {
      await assertFails(items().doc(`gx_w${i}`).set(goldAttrs('rings', { weight_mg: w })));
    }
    await assertFails(items().doc('gx_w_none').set(gold({ attrs: { purity: '585' } })));
    const noAttrs = gold(); delete noAttrs.attrs;
    await assertFails(items().doc('gx_noattrs').set(noAttrs));
    await assertFails(items().doc('gx_attrs_list').set(gold({ attrs: [3240] })));
  });
  await check('G5 attrs рўйхатлари: ҳар бир проба/тош — ўтади; нотўғри қиймат ёки тур — рад', async () => {
    for (const p of PURITIES) await assertSucceeds(items().doc(`g_p_${p}`).set(goldAttrs('pendants', { purity: p })));
    for (const s of STONES) await assertSucceeds(items().doc(`g_s_${s}`).set(goldAttrs('pendants', { stone: s })));
    for (const c of ['yellow', 'white', 'rose', 'mixed']) await assertSucceeds(items().doc(`g_gc_${c}`).set(goldAttrs('bangles', { gold_color: c })));
    await assertSucceeds(items().doc('g_used').set(goldAttrs('bangles', { condition: 'used', has_docs: 'no', bargain: 'yes' })));
    const bad = [
      { purity: '586' }, { purity: 585 }, { purity: '' }, { stone: 'gold' }, { stone: 'Diamond' }, { condition: 'broken' },
      { gold_color: 'green' }, { has_docs: true }, { has_docs: 'maybe' }, { bargain: 'maybe' }, { bargain: false },
      { condition: null },
    ];
    for (const [i, a] of bad.entries()) await assertFails(items().doc(`gx_enum${i}`).set(goldAttrs('pendants', a)));
  });
  await check('G6 attrs: бегона калит (brand, weight_g, 11 калит) — рад', async () => {
    await assertFails(items().doc('gx_k1').set(goldAttrs('rings', { brand: 'X' })));
    await assertFails(items().doc('gx_k2').set(goldAttrs('rings', { weight_g: 3 })));
    await assertFails(items().doc('gx_k3').set(goldAttrs('rings', { showPhone: 'yes' })));
  });
  await check('G7 ring_size: узук/никоҳ узуги 15..23 (0,5 қадам) — ўтади; бошқа бўлим / 14.5 / 23.5 / 17.25 / сон — рад', async () => {
    for (const s of RING_SIZES) await assertSucceeds(items().doc(`g_rs_${s}`).set(goldAttrs('rings', { ring_size: s })));
    await assertSucceeds(items().doc('g_rs_w').set(goldAttrs('wedding_rings', { ring_size: '23' })));
    await assertFails(items().doc('gx_rs1').set(goldAttrs('earrings', { ring_size: '17' })));
    await assertFails(items().doc('gx_rs2').set(goldAttrs('sets', { ring_size: '17' })));
    for (const [i, s] of ['14.5', '23.5', '17.25', 17, '17,5', ''].entries()) {
      await assertFails(items().doc(`gx_rs_v${i}`).set(goldAttrs('rings', { ring_size: s })));
    }
  });
  await check('G8 chain_len_cm: бўйин 30..120, билак 14..30 (чегаралар) — ўтади; чегарадан ташқари / бошқа бўлим / сатр — рад', async () => {
    await assertSucceeds(items().doc('g_cl1').set(goldAttrs('neck_chains', { chain_len_cm: 30 })));
    await assertSucceeds(items().doc('g_cl2').set(goldAttrs('neck_chains', { chain_len_cm: 120 })));
    await assertSucceeds(items().doc('g_cl3').set(goldAttrs('bracelet_chains', { chain_len_cm: 14 })));
    await assertSucceeds(items().doc('g_cl4').set(goldAttrs('bracelet_chains', { chain_len_cm: 30 })));
    await assertFails(items().doc('gx_cl1').set(goldAttrs('neck_chains', { chain_len_cm: 29 })));
    await assertFails(items().doc('gx_cl2').set(goldAttrs('neck_chains', { chain_len_cm: 121 })));
    await assertFails(items().doc('gx_cl3').set(goldAttrs('bracelet_chains', { chain_len_cm: 13 })));
    await assertFails(items().doc('gx_cl4').set(goldAttrs('bracelet_chains', { chain_len_cm: 31 })));
    await assertFails(items().doc('gx_cl5').set(goldAttrs('earrings', { chain_len_cm: 45 })));
    await assertFails(items().doc('gx_cl6').set(goldAttrs('neck_chains', { chain_len_cm: '45' })));
    await assertFails(items().doc('gx_cl7').set(goldAttrs('neck_chains', { chain_len_cm: 45.5 })));
  });
  await check('G9 set_kind: фақат комплектда, рўйхатдан — ўтади; бошқа бўлим / нотўғри — рад', async () => {
    for (const k of ['ring_earrings', 'chain_pendant', 'ring_earrings_pendant', 'other']) {
      await assertSucceeds(items().doc(`g_sk_${k}`).set(goldAttrs('sets', { set_kind: k })));
    }
    await assertFails(items().doc('gx_sk1').set(goldAttrs('rings', { set_kind: 'chain_pendant' })));
    await assertFails(items().doc('gx_sk2').set(goldAttrs('sets', { set_kind: 'bad' })));
  });
  await check('G10 photoThumbs / photoZoom: 7 — ўтади; 8 / рўйхат эмас — рад', async () => {
    await assertSucceeds(items().doc('g_ph7').set(gold({ photoUrls: urls(7), photoThumbs: urls(7, 320), photoZoom: urls(7, 1600) })));
    await assertFails(items().doc('gx_ph1').set(gold({ photoThumbs: urls(8, 320) })));
    await assertFails(items().doc('gx_ph2').set(gold({ photoZoom: urls(8, 1600) })));
    await assertFails(items().doc('gx_ph3').set(gold({ photoThumbs: url(0, 320) })));
    await assertFails(items().doc('gx_ph4').set(gold({ photoZoom: { a: 1 } })));
    await assertFails(items().doc('gx_ph5').set(gold({ photoUrls: urls(8) })));
  });
  await check('G11 sellerName 1..60, landmark 0..120 (чегаралар) — ўтади; бўш исм / 61 / 121 / сатр эмас — рад', async () => {
    await assertSucceeds(items().doc('g_sn1').set(gold({ sellerName: 'A' })));
    await assertSucceeds(items().doc('g_sn60').set(gold({ sellerName: 'a'.repeat(60), landmark: 'm'.repeat(120) })));
    await assertSucceeds(items().doc('g_lm0').set(gold({ landmark: '' })));
    await assertFails(items().doc('gx_sn0').set(gold({ sellerName: '' })));
    await assertFails(items().doc('gx_sn61').set(gold({ sellerName: 'a'.repeat(61) })));
    await assertFails(items().doc('gx_sn2').set(gold({ sellerName: 5 })));
    await assertFails(items().doc('gx_lm121').set(gold({ landmark: 'm'.repeat(121) })));
    await assertFails(items().doc('gx_lm2').set(gold({ landmark: ['x'] })));
  });
  await check('G12 бегона / сервер калити билан яратиш — рад (showPhone эга 2026-12-18 олиб ташланди, imported, verified, searchTokens, video)', async () => {
    const extras = [
      { showPhone: true }, { showPhone: false }, { imported: false }, { verified: true }, { searchTokens: ['tilla'] },
      { video: { clipId: 'c' } }, { boostUntil: Timestamp.fromMillis(Date.now() + 1e9) }, { promo: { kind: 'x' } },
      { expiresAt: Timestamp.fromMillis(Date.now() + 1e9) }, { moderatedBy: 'me' },
    ];
    for (const [i, e] of extras.entries()) await assertFails(items().doc(`gx_extra${i}`).set(gold(e)));
  });
  await check('G13 бегона телефон / кирмаган / бегона ownerUid — рад; нарх 0 (келишилади) — ўтади, манфий — рад', async () => {
    await assertFails(items(OTHER).doc('gx_o1').set(gold()));
    await assertFails(unauth().collection('tv_shop_items').doc('gx_o2').set(gold()));
    await assertFails(items().doc('gx_o3').set(gold({ ownerUid: 'someone_else' })));
    await assertSucceeds(items().doc('g_p0').set(gold({ price: 0, priceUnit: 'negotiable' })));
    await assertFails(items().doc('gx_pneg').set(gold({ price: -1 })));
  });
  await check('G14 нарх (сервер/таксономия v7 билан бир хил): 1 сўм — ўтади; 0 бирликсиз / kg, from бирлиги / нархсиз — рад', async () => {
    await assertSucceeds(items().doc('g_p1').set(gold({ price: 1 })));
    await assertSucceeds(items().doc('g_pneg2').set(gold({ price: 4500000, priceUnit: 'negotiable' })));
    await assertFails(items().doc('gx_p0').set(gold({ price: 0 })));
    await assertFails(items().doc('gx_p0e').set(gold({ price: 0, priceUnit: '' })));
    await assertFails(items().doc('gx_pkg').set(gold({ priceUnit: 'kg' })));
    await assertFails(items().doc('gx_pfrom').set(gold({ priceUnit: 'from' })));
    const noPrice = gold(); delete noPrice.price;
    await assertFails(items().doc('gx_pnone').set(noPrice));
  });

  // ── Эга таҳрири ──
  await check('U1 эга контентни таҳрирлайди (active/pending/expired/rejected/sold/archived) — ўтади', async () => {
    for (const st of ['active', 'pending', 'expired', 'rejected', 'sold', 'archived']) {
      const id = await reseed(st);
      await assertSucceeds(items().doc(id).update({
        title: `Yangi ${st}`, price: 4700000, description: 'x', sellerName: 'Aziza opa', landmark: 'Markaz',
        attrs: { weight_mg: 3300, purity: '750', stone: 'none' },
      }));
    }
  });
  await check('U2 бўлим + attrs бирга ўзгаради — ўтади; ўз бўлимига мос келмайдиган attrs қолса — рад', async () => {
    const id = await reseed('active', { category: 'rings', attrs: { weight_mg: 2000, ring_size: '17' } });
    await assertFails(items().doc(id).update({ category: 'earrings' }));
    await assertSucceeds(items().doc(id).update({ category: 'earrings', attrs: { weight_mg: 2000 } }));
  });
  await check('U3 нотўғри таҳрир: weight_mg 0, бўлим рўйхатда йўқ, attrs/category/sellerName ўчириш — рад', async () => {
    const id = await reseed('active');
    await assertFails(items().doc(id).update({ attrs: { weight_mg: 0 } }));
    await assertFails(items().doc(id).update({ category: 'phones' }));
    await assertFails(items().doc(id).update({ attrs: deleteField() }));
    await assertFails(items().doc(id).update({ category: deleteField() }));
    await assertFails(items().doc(id).update({ sellerName: '' }));
    await assertFails(items().doc(id).update({ landmark: 'm'.repeat(121) }));
    await assertSucceeds(items().doc(id).update({ landmark: deleteField() }));
    await assertSucceeds(items().doc(id).update({ sellerName: deleteField() }));
  });
  await check('U4 бегона калит / showPhone / сервер калити таҳрирда — рад', async () => {
    const id = await reseed('active');
    for (const p of [{ showPhone: true }, { verified: true }, { imported: true }, { searchTokens: ['a'] }, { expiresAt: Timestamp.fromMillis(1) }]) {
      await assertFails(items().doc(id).update(p));
    }
  });
  await check('U5 320/1600 расмлар фақат photoUrls билан бирга ўзгаради — ёлғиз ўзгариши рад; 8 та — рад', async () => {
    const id = await reseed('active');
    await assertFails(items().doc(id).update({ photoThumbs: urls(2, 321) }));
    await assertFails(items().doc(id).update({ photoZoom: urls(1, 1600) }));
    await assertSucceeds(items().doc(id).update({
      photoUrl: url(5), photoUrls: [url(5), url(0)], photoThumbs: [url(5, 320), url(0, 320)], photoZoom: [url(5, 1600), url(0, 1600)],
    }));
    await assertFails(items().doc(id).update({ photoUrls: urls(7), photoThumbs: urls(8, 320) }));
  });
  await check('U6 видео боғлаш (clipIds arrayUnion), promoRequest — ўтади (мавжуд оқимлар)', async () => {
    const id = await reseed('active');
    await assertSucceeds(items().doc(id).update({ clipIds: arrayUnion('clip_1') }));
    await assertSucceeds(items().doc(id).update({
      promoRequest: { kind: 'promo', until: Timestamp.fromMillis(Date.now() + 7 * 86400000), requestedAt: serverTimestamp() },
    }));
  });
  await check('U7 бозор қулфи: gold → бошқа бозор ва бошқа бозор → gold — рад', async () => {
    const id = await reseed('active');
    await assertFails(items().doc(id).update({ market: 'appliances', category: 'large', attrs: { brand: 'Artel' } }));
    await seed((db) => db.collection('tv_shop_items').doc('l_app').set(legacy({ market: 'appliances', category: 'large' })));
    await assertFails(items().doc('l_app').update({ market: 'gold', category: 'rings', attrs: { weight_mg: 2000 } }));
    await seed((db) => db.collection('tv_shop_items').doc('l_plain').set(legacy()));
    await assertFails(items().doc('l_plain').update({ market: 'gold', category: 'rings', attrs: { weight_mg: 2000 } }));
  });
  await check('U8 нарх таҳрири: 0 бирликсиз — рад; 0 + negotiable — ўтади; кейин бирликни ўчириш (0 қолса) — рад; нарх + ўчириш — ўтади', async () => {
    const id = await reseed('active');
    await assertFails(items().doc(id).update({ price: 0 }));
    await assertFails(items().doc(id).update({ priceUnit: 'piece' }));
    await assertSucceeds(items().doc(id).update({ price: 0, priceUnit: 'negotiable' }));
    await assertFails(items().doc(id).update({ priceUnit: deleteField() }));
    await assertSucceeds(items().doc(id).update({ price: 5000000, priceUnit: deleteField() }));
  });

  // ── Ҳолат ўтишлари ──
  const allowed = {
    sold: ['active', 'pending', 'expired', 'archived'],
    archived: ['active', 'pending', 'expired', 'sold'],
    pending: ['archived'],
    deleted: STATUSES.filter((s) => s !== 'deleted'),
  };
  await check('S1 рухсат этилган ўтишлар: → sold, → archived, archived → pending, ҳар қандайдан → deleted — ўтади', async () => {
    for (const [to, froms] of Object.entries(allowed)) {
      for (const from of froms) {
        const id = await reseed(from);
        await assertSucceeds(items().doc(id).update({ status: to }));
      }
    }
  });
  await check('S2 қолган ҳамма ўтиш (active/rejected/blocked/expired га, rejected/blocked → sold/archived, sold → pending ...) — рад', async () => {
    for (const to of STATUSES) {
      for (const from of STATUSES) {
        if (from === to || (allowed[to] || []).includes(from)) continue;
        const id = await reseed(from);
        try {
          await assertFails(items().doc(id).update({ status: to }));
        } catch (e) {
          throw new Error(`${from} → ${to} ўтди: ${e.message}`);
        }
      }
    }
  });
  await check('S3 ҳолатни ўчириш / сатр эмас — рад', async () => {
    const id = await reseed('active');
    await assertFails(items().doc(id).update({ status: deleteField() }));
    await assertFails(items().doc(id).update({ status: 1 }));
  });
  await check('S4 ҳолат + контент бир ёзувда (sold + title, archived + photoUrls, pending + price) — рад', async () => {
    const a = await reseed('active');
    await assertFails(items().doc(a).update({ status: 'sold', title: 'Boshqa' }));
    await assertFails(items().doc(a).update({ status: 'archived', photoUrls: [url(9)] }));
    const b = await reseed('archived');
    await assertFails(items().doc(b).update({ status: 'pending', price: 1 }));
  });
  await check('S5 бегона ҳолатни ўзгартира олмайди; админ active қила олади (мавжуд isAdmin шохи)', async () => {
    const a = await reseed('active');
    await assertFails(items(OTHER).doc(a).update({ status: 'sold' }));
    await assertFails(items(OTHER).doc(a).update({ status: 'deleted' }));
    const p = await reseed('pending');
    await assertSucceeds(as(ADMIN).collection('tv_shop_items').doc(p).update({ status: 'active' }));
  });
  await check('S6 gold ҳужжатини эга бутунлай ўчира олмайди (фақат status deleted); админ — ўчиради; бегона — рад', async () => {
    const a = await reseed('active');
    await assertFails(items().doc(a).delete());
    await assertFails(items(OTHER).doc(a).delete());
    await assertSucceeds(as(ADMIN).collection('tv_shop_items').doc(a).delete());
  });
  await check('S7 ҳамма gold эълонни ўқийди (аввалгидек read: true)', async () => {
    const a = await reseed('active');
    await assertSucceeds(unauth().collection('tv_shop_items').doc(a).get());
    await assertSucceeds(as(OTHER).collection('tv_shop_items').where('market', '==', 'gold').where('status', '==', 'active').get());
  });

  // ── Бошқа бозорлар — аввалгидек (регрессия) ──
  await check('R1 appliances/livestock: active ва pending яратиш, таҳрир, бозор алмаштириш (gold эмас) — аввалгидек ўтади', async () => {
    await assertSucceeds(items().doc('r_app').set(legacy({ market: 'appliances', category: 'large', attrs: { brand: 'Artel' } })));
    await assertSucceeds(items().doc('r_app_p').set(legacy({ market: 'appliances', category: 'large', status: 'pending' })));
    await assertSucceeds(items().doc('r_app').update({ title: 'Kir yuvish mashinasi', attrs: { brand: 'LG', condition: 'used' } }));
    await assertSucceeds(items().doc('r_lv').set(legacy({ market: 'livestock', category: 'cattle' })));
    await assertSucceeds(items().doc('r_lv').update({ market: 'farm', category: 'grain' }));
  });
  await check('R2 бошқа бозор: sold / archived / pending — аввалгидек рад; deleted — ўтади; эга бутунлай ўчиради — ўтади', async () => {
    await assertSucceeds(items().doc('r_st').set(legacy({ market: 'appliances', category: 'large' })));
    for (const st of ['sold', 'archived', 'pending', 'expired']) await assertFails(items().doc('r_st').update({ status: st }));
    await assertSucceeds(items().doc('r_st').update({ status: 'deleted' }));
    await assertSucceeds(items().doc('r_st').delete());
  });
  await check('R3 бошқа бозор: hasOnly йўқ — қўшимча калит (photoThumbs, sellerName) аввалгидек ўтади; status ҳам контент билан', async () => {
    await assertSucceeds(items().doc('r_x').set(legacy({ market: 'electronics', category: 'phones', photoThumbs: urls(9, 320), sellerName: '' })));
    await assertSucceeds(items().doc('r_x').update({ status: 'deleted', title: 'x' }));
  });

  // ── market_stats ──
  await check('M1 market_stats/gold: меҳмон ва фойдаланувчи ID бўйича ўқийди; рўйхат — фақат админ', async () => {
    await assertSucceeds(unauth().collection('market_stats').doc('gold').get());
    await assertSucceeds(as(OTHER).collection('market_stats').doc('gold').get());
    await assertSucceeds(as(OTHER).collection('market_stats').doc('none').get());
    await assertFails(as(OTHER).collection('market_stats').get());
    await assertFails(unauth().collection('market_stats').get());
    await assertSucceeds(as(ADMIN).collection('market_stats').get());
  });
  await check('M2 market_stats: ҳеч ким ёзмайди (админ ҳам) — set/update/delete', async () => {
    await assertFails(as(ADMIN).collection('market_stats').doc('gold').set({ categories: {} }));
    await assertFails(as(ADMIN).collection('market_stats').doc('gold').update({ updatedAt: serverTimestamp() }));
    await assertFails(as(ADMIN).collection('market_stats').doc('gold').delete());
    await assertFails(as(OWNER).collection('market_stats').doc('gold').set({ categories: { rings: { minPrice: 1, count: 1 } } }));
    await assertFails(unauth().collection('market_stats').doc('x').set({ a: 1 }));
  });

  // ── ❤ (D10: мавжуд Танланганлар) ──
  await check('F1 gold эълонига ❤ — мавжуд қоида билан ўтади (market: gold); бегона рўйхатга — рад', async () => {
    const fav = {
      collection: 'tv_shop_items', itemId: 'g_full', title: 'Tilla sirg\'a', photoUrl: url(0, 320), price: 4500000,
      market: 'gold', addedAt: serverTimestamp(),
    };
    await assertSucceeds(as(OTHER).doc(`users/${OTHER}/favorites/tv_shop_items_g_full`).set(fav));
    await assertSucceeds(as(OTHER).doc(`users/${OTHER}/favorites/tv_shop_items_g_full`).get());
    await assertFails(as(OTHER).doc(`users/${OWNER}/favorites/tv_shop_items_g_full`).set(fav));
  });

  const failed = results.filter((r) => !r).length;
  console.log(`\n${results.length - failed} passed, ${failed} failed`);
  await testEnv.cleanup();
  process.exit(failed ? 1 : 0);
}
main().catch((e) => { console.error(e); process.exit(2); });
