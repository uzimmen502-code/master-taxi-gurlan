/**
 * Махфийлик 2-қисм (эга 2026-12-15) — соф функциялар ва сохта db/auth билан хизматлар (эмуляторсиз).
 *   node test/privacy2_pure.test.js
 */
'use strict';
const assert = require('assert');
const ownerUid = require('../owner_uid');
const mirrors = require('../privacy_mirrors');
const contact = require('../privacy_contact');
const alias = require('../actor_alias');
const testers = require('../restaurant_testers');
const searchIdx = require('../shop_search_index');
const tvFeed = require('../tv_feed');

const P = '998901234567';
const UID = 'Xq7PzR2mK9bT4wLs8VnD3cYh1J0a';
let pass = 0;
let fail = 0;
async function check(name, fn) {
  try { await fn(); pass += 1; console.log(`PASS - ${name}`); } catch (e) { fail += 1; console.log(`FAIL - ${name} :: ${e.stack || e.message}`); }
}

/** Сохта Firestore: фақат users/{id} get/update ва settings. */
function fakeDb(seed = {}) {
  const docs = new Map(Object.entries(seed));
  const writes = [];
  const reads = [];
  const ref = (col, id) => ({
    path: `${col}/${id}`,
    async get() { reads.push(`${col}/${id}`); const d = docs.get(`${col}/${id}`); return { exists: !!d, data: () => d, id }; },
    async update(patch) {
      if (!docs.has(`${col}/${id}`)) { const e = new Error('nf'); e.code = 5; throw e; }
      writes.push({ path: `${col}/${id}`, patch });
      docs.set(`${col}/${id}`, { ...docs.get(`${col}/${id}`), ...patch });
    },
  });
  return {
    docs, writes, reads,
    collection: (col) => ({ doc: (id) => ref(col, id) }),
    async runTransaction(fn) {
      const t = {
        get: (r) => r.get(),
        update: (r, patch) => { r.update(patch); },
      };
      return fn(t);
    },
  };
}
function fakeAuth(map) {
  const calls = { byPhone: 0, byUid: 0 };
  return {
    calls,
    async getUserByPhoneNumber(e164) {
      calls.byPhone += 1;
      const uid = map[e164.replace('+', '')];
      if (!uid) { const e = new Error('nf'); e.code = 'auth/user-not-found'; throw e; }
      return { uid, phoneNumber: e164 };
    },
    async getUser(uid) {
      calls.byUid += 1;
      const phone = Object.keys(map).find((k) => map[k] === uid);
      if (!phone) { const e = new Error('nf'); e.code = 'auth/user-not-found'; throw e; }
      return { uid, phoneNumber: `+${phone}` };
    },
  };
}

async function main() {
  // ── owner_uid ──
  await check('O1 phone12: 9/12 xonali → 998…; boshqasi — bo‘sh', () => {
    assert.strictEqual(ownerUid.phone12('901234567'), P);
    assert.strictEqual(ownerUid.phone12('+998 90 123 45 67'), P);
    assert.strictEqual(ownerUid.phone12('12345'), '');
    assert.strictEqual(ownerUid.phone12('79001234567'), '');
  });
  await check('O2 isPublicOwnerUid: tasodifiy uid — ha; telefonga o‘xshagan/egasining raqamli uid — yo‘q (lenta v2 qoidasi)', () => {
    assert.ok(ownerUid.isPublicOwnerUid(UID, P));
    assert.ok(!ownerUid.isPublicOwnerUid('998901234567', P));
    assert.ok(!ownerUid.isPublicOwnerUid(`u${P.slice(3)}x`, P));
    assert.ok(!ownerUid.isPublicOwnerUid('a/b', P));
    assert.ok(!ownerUid.isPublicOwnerUid('', P));
  });
  await check('O3 uidForPhone: users.authUid bo‘lsa — Auth chaqirilmaydi; kesh', async () => {
    const db = fakeDb({ [`users/${P}`]: { authUid: UID } });
    const auth = fakeAuth({});
    const s = ownerUid.createOwnerUid({ db, auth });
    assert.strictEqual(await s.uidForPhone(P), UID);
    assert.strictEqual(await s.uidForPhone('901234567'), UID);
    assert.strictEqual(auth.calls.byPhone, 0);
    assert.strictEqual(db.reads.length, 1, 'ikkinchisi keshdan');
  });
  await check('O4 uidForPhone: authUid yo‘q → Auth; users hujjati BOR — yoziladi; YO‘Q — yaratilmaydi', async () => {
    const db = fakeDb({ [`users/${P}`]: { role: 'user' } });
    const s = ownerUid.createOwnerUid({ db, auth: fakeAuth({ [P]: UID, '998901111111': 'Zz9Yy8Xx7Ww6Vv5Uu4Tt3Ss2Rr1Q' }) });
    assert.strictEqual(await s.uidForPhone(P), UID);
    assert.deepStrictEqual(db.writes, [{ path: `users/${P}`, patch: { authUid: UID } }]);
    assert.strictEqual(await s.uidForPhone('998901111111'), 'Zz9Yy8Xx7Ww6Vv5Uu4Tt3Ss2Rr1Q');
    assert.strictEqual(db.writes.length, 1, 'yo‘q users hujjati yaratilmadi');
  });
  await check('O5 uidForPhone: record:false — yozuv yo‘q; Auth’da yo‘q — bo‘sh (keshlanadi)', async () => {
    const db = fakeDb({ [`users/${P}`]: {} });
    const auth = fakeAuth({ [P]: UID });
    const s = ownerUid.createOwnerUid({ db, auth });
    assert.strictEqual(await s.uidForPhone(P, { record: false }), UID);
    assert.strictEqual(db.writes.length, 0);
    assert.strictEqual(await s.uidForPhone('998909999999'), '');
    assert.strictEqual(await s.uidForPhone('998909999999'), '');
    assert.strictEqual(auth.calls.byPhone, 2, 'topilmagan ham keshlanadi');
  });
  await check('O6 recordAuthUid: o‘chirilgan qobiq / bir xil qiymat / telefonli uid — yozilmaydi', async () => {
    const db = fakeDb({ 'users/998900000001': { deleted: true }, [`users/${P}`]: { authUid: UID } });
    const s = ownerUid.createOwnerUid({ db, auth: fakeAuth({}) });
    assert.strictEqual(await s.recordAuthUid('998900000001', UID), false);
    assert.strictEqual(await s.recordAuthUid(P, UID), false);
    assert.strictEqual(await s.recordAuthUid(P, P), false);
    assert.strictEqual(db.writes.length, 0);
  });
  await check('O7 phoneForUid: Auth getUser → 998…; topilmasa/anonim — bo‘sh', async () => {
    const s = ownerUid.createOwnerUid({ db: fakeDb(), auth: fakeAuth({ [P]: UID }) });
    assert.strictEqual(await s.phoneForUid(UID), P);
    assert.strictEqual(await s.phoneForUid('NoSuchUid123'), '');
    assert.strictEqual(await s.phoneForUid('bad/uid'), '');
  });

  // ── privacy_mirrors ──
  await check('M1 profileMirrorOf: telefonli ism/URL tushmaydi; hisoblagichlar butun son', () => {
    const m = mirrors.profileMirrorOf({ name: '+998 90 123 45 67', photoUrl: `https://x/o/tv_profile%2F${P}%2Fa.jpg?a`,
      totalViewCount: 5, followerCount: -1, ownerPhone: P }, P);
    assert.deepStrictEqual(m, { name: '', photoUrl: '', totalViewCount: 5, followerCount: 0 });
    const ok = mirrors.profileMirrorOf({ name: 'Ali savdo', photoUrl: `https://x/o/tv_profile_u%2F${UID}%2Fa.jpg?a` }, P);
    assert.strictEqual(ok.name, 'Ali savdo');
    assert.ok(ok.photoUrl.includes('tv_profile_u'));
  });
  await check('M2 shopMirrorOf: ownerPhone/blocked*/pickup YO‘Q; publicId faqat yaroqli', () => {
    const m = mirrors.shopMirrorOf({ name: 'Dokon', ownerPhone: P, status: 'blocked', blockedBy: P, blockReason: 'x',
      publicId: 'AbCdEfGh23', areaLat: 41.5, areaLng: 60.6, pickupLat: 1, pickupAddress: 'uy' }, P);
    assert.deepStrictEqual(Object.keys(m).sort(), ['areaLat', 'areaLng', 'createdAt', 'name', 'publicId', 'showExactLocation', 'status']);
    assert.strictEqual(m.status, 'blocked');
    assert.strictEqual(mirrors.shopMirrorOf({ publicId: 'bad id' }, P).publicId, '');
    assert.ok(tvFeed.feedJsonPhoneLeaks(m, [P]).length === 0);
  });
  await check('M3 sameMirror / needsOwnerUidStamp', () => {
    assert.ok(mirrors.sameMirror({ a: 1, b: 'x' }, { b: 'x', a: 1 }));
    assert.ok(!mirrors.sameMirror({ a: 1 }, { a: 2 }));
    assert.ok(mirrors.needsOwnerUidStamp(null, { ownerPhone: P }));
    assert.ok(!mirrors.needsOwnerUidStamp({}, { ownerPhone: P }), 'faqat yaratilish');
    assert.ok(!mirrors.needsOwnerUidStamp(null, { ownerPhone: P, ownerUid: UID }));
    assert.ok(!mirrors.needsOwnerUidStamp(null, { title: 'x' }));
  });

  // ── privacy_contact ──
  const NOW = Date.UTC(2026, 11, 15, 10, 0, 0);
  const ts = (ms) => ({ toMillis: () => ms });
  await check('R1 contactOf clip: faol/ko‘rsatilgan — telefon; showPhone:false — CONTACT_HIDDEN; muddati o‘tgan — INACTIVE', () => {
    assert.deepStrictEqual(contact.contactOf('clip', { status: 'active', ownerPhone: '901234567' }, NOW), { phone: P });
    assert.deepStrictEqual(contact.contactOf('clip', { status: 'active', ownerPhone: P, showPhone: false }, NOW), { error: 'CONTACT_HIDDEN' });
    assert.deepStrictEqual(contact.contactOf('clip', { status: 'pending', ownerPhone: P }, NOW), { error: 'TARGET_INACTIVE' });
    assert.deepStrictEqual(contact.contactOf('clip', { status: 'active', ownerPhone: P, expiresAt: ts(NOW - 1) }, NOW), { error: 'TARGET_INACTIVE' });
    assert.deepStrictEqual(contact.contactOf('clip', null, NOW), { error: 'TARGET_NOT_FOUND' });
  });
  await check('R2 contactOf shop_item / shop / ad (phone → ownerId → authorPhone)', () => {
    assert.deepStrictEqual(contact.contactOf('shop_item', { status: 'active', ownerPhone: P }, NOW), { phone: P });
    assert.deepStrictEqual(contact.contactOf('shop_item', { status: 'pending', ownerPhone: P }, NOW), { error: 'TARGET_INACTIVE' });
    assert.deepStrictEqual(contact.contactOf('shop', { status: 'blocked' }, NOW), { error: 'TARGET_INACTIVE' });
    assert.deepStrictEqual(contact.contactOf('ad', { status: 'active', phone: '+998 90 111 22 33', ownerId: P }, NOW), { phone: '998901112233' });
    assert.deepStrictEqual(contact.contactOf('ad', { status: 'active', phone: '12', ownerId: P }, NOW), { phone: P });
    assert.deepStrictEqual(contact.contactOf('ad', { status: 'active', authorPhone: P }, NOW), { phone: P });
    assert.deepStrictEqual(contact.contactOf('ad', { status: 'active' }, NOW), { error: 'CONTACT_HIDDEN' });
  });
  await check('R3 channelContactOf (PROPOSED): faol klip yo‘q — INACTIVE; hammasi showPhone:false — HIDDEN', () => {
    assert.deepStrictEqual(contact.channelContactOf([], NOW), { error: 'TARGET_INACTIVE' });
    assert.deepStrictEqual(contact.channelContactOf([{ status: 'active', showPhone: false }], NOW), { error: 'CONTACT_HIDDEN' });
    assert.deepStrictEqual(contact.channelContactOf([{ status: 'active', showPhone: false }, { status: 'active' }], NOW), { ok: true });
  });
  await check('R4 dailyLimitOf: sukut 50 (эга 2026-12-18; avval 30, 2026-12-15); 1..1000 butun; resetAtMsOf — keyingi Toshkent 00:00', () => {
    assert.strictEqual(contact.DEFAULT_DAILY_LIMIT, 50);
    assert.strictEqual(contact.dailyLimitOf(null), 50);
    assert.strictEqual(contact.dailyLimitOf({}), 50);
    assert.strictEqual(contact.dailyLimitOf({ revealDailyLimit: 5 }), 5);
    assert.strictEqual(contact.dailyLimitOf({ revealDailyLimit: 30 }), 30);
    assert.strictEqual(contact.dailyLimitOf({ revealDailyLimit: 1 }), 1);
    assert.strictEqual(contact.dailyLimitOf({ revealDailyLimit: 1000 }), 1000);
    assert.strictEqual(contact.dailyLimitOf({ revealDailyLimit: 0 }), 50);
    assert.strictEqual(contact.dailyLimitOf({ revealDailyLimit: 2.5 }), 50);
    assert.strictEqual(contact.dailyLimitOf({ revealDailyLimit: 1001 }), 50);
    assert.strictEqual(contact.dailyLimitOf({ revealDailyLimit: 5000 }), 50);
    assert.strictEqual(contact.resetAtMsOf(NOW), Date.UTC(2026, 11, 15, 19, 0, 0));
    assert.strictEqual(contact.resetAtMsOf(Date.UTC(2026, 11, 15, 19, 30)), Date.UTC(2026, 11, 16, 19, 0, 0));
  });
  await check('R5 markIdOf — telefon/uid ochiq emas, deterministik', () => {
    const a = contact.markIdOf(UID, 'clip', 'c1');
    assert.strictEqual(a, contact.markIdOf(UID, 'clip', 'c1'));
    assert.notStrictEqual(a, contact.markIdOf(UID, 'clip', 'c2'));
    assert.ok(/^[0-9a-f]{32}$/.test(a) && !a.includes(UID));
  });
  await check('R6 marshrutPushNoPhone (эга 2026-12-15 «ҳа»): сукут TRUE; faqat aniq false — avariya kaliti; o‘qish xatosi — TRUE; 60 s kesh', async () => {
    let n = 0;
    let doc = { marshrutPushNoPhone: false };
    const db = { collection: () => ({ doc: () => ({ get: async () => { n += 1; return { exists: true, data: () => doc }; } }) }) };
    let now = 1000;
    const s = contact.createPrivacySettings({ db, now: () => now });
    assert.strictEqual(await s.marshrutPushNoPhone(), false, 'avariya kaliti');
    doc = {};
    assert.strictEqual(await s.marshrutPushNoPhone(), false, 'kesh');
    now += 61 * 1000;
    assert.strictEqual(await s.marshrutPushNoPhone(), true, 'maydon yo‘q — sukut TRUE');
    doc = { marshrutPushNoPhone: 'no' };
    now += 61 * 1000;
    assert.strictEqual(await s.marshrutPushNoPhone(), true, 'faqat aniq false');
    assert.strictEqual(n, 3);
    const missingDoc = contact.createPrivacySettings({ db: { collection: () => ({ doc: () => ({ get: async () => ({ exists: false }) }) }) } });
    assert.strictEqual(await missingDoc.marshrutPushNoPhone(), true, 'hujjat yo‘q');
    const bad = contact.createPrivacySettings({ db: { collection: () => ({ doc: () => ({ get: async () => { throw new Error('x'); } }) }) } });
    assert.strictEqual(await bad.marshrutPushNoPhone(), true);
  });

  // ── actor_alias ──
  await check('A1 isPhoneActor: telefon — ha; auto/system/script/tahallus — yo‘q', () => {
    assert.ok(alias.isPhoneActor(P));
    assert.ok(alias.isPhoneActor('+998901234567'));
    for (const v of ['auto', 'system', 'script:x', 'adm_0123456789ab', '', null, 12]) assert.ok(!alias.isPhoneActor(v), String(v));
  });
  await check('A2 aliasOf: bir marta yaratiladi (users), keyin o‘sha; telefon emas — o‘zgarishsiz; users yo‘q — adm_unknown', async () => {
    const db = fakeDb({ [`users/${P}`]: { role: 'admin' } });
    const s = alias.createActorAlias({ db });
    const a1 = await s.aliasOf(P);
    assert.ok(alias.ALIAS_RE.test(a1));
    assert.strictEqual(await s.aliasOf(P), a1);
    s.clearCache();
    assert.strictEqual(await s.aliasOf('901234567'), a1, 'users’dan o‘qiladi');
    assert.strictEqual(db.writes.length, 1);
    assert.strictEqual(await s.aliasOf('auto'), 'auto');
    assert.strictEqual(await s.aliasOf('998909999999'), 'adm_unknown');
  });

  // ── restaurant_testers ──
  await check('T1 publicTesterIds: internal bo‘lsa — to‘liq, aks holda []', () => {
    assert.deepStrictEqual(testers.publicTesterIds('bookings', { stage: 'internal' }, [P]), [P]);
    assert.deepStrictEqual(testers.publicTesterIds('bookings', { stage: 'public' }, [P]), []);
    assert.deepStrictEqual(testers.publicTesterIds('sections', { sections: { cheap: 'internal', new: 'public' } }, [P]), [P]);
    assert.deepStrictEqual(testers.publicTesterIds('sections', { sections: { cheap: 'public' } }, [P]), []);
  });
  await check('T2 testersOf: maxfiy hujjat ustun; yo‘q bo‘lsa — eski ommaviy maydon', () => {
    assert.deepStrictEqual(testers.testersOf('bookings', { bookings: ['1'] }, { testerIds: ['2'] }), ['1']);
    assert.deepStrictEqual(testers.testersOf('bookings', { sections: ['1'] }, { testerIds: ['2'] }), ['2']);
    assert.deepStrictEqual(testers.testersOf('sections', null, null), []);
  });
  await check('T3 featureAccessOf: public — hammaga; internal — faqat sinovchi (maxfiy ro‘yxatdan); off — hech kim', () => {
    const base = { bookingsDoc: { stage: 'internal', testerIds: [] }, sectionsDoc: { sections: { cheap: 'public', fast: 'internal', office: 'off' } },
      privateDoc: { bookings: [P], sections: [P] }, canon: (x) => x };
    assert.deepStrictEqual(testers.featureAccessOf({ ...base, uid: P }), { bookings: true, sections: ['cheap', 'fast'] });
    assert.deepStrictEqual(testers.featureAccessOf({ ...base, uid: '998900000000' }), { bookings: false, sections: ['cheap'] });
    assert.deepStrictEqual(testers.featureAccessOf({ bookingsDoc: null, sectionsDoc: null, privateDoc: null, uid: P }), { bookings: false, sections: [] });
  });

  // ── shop_search_index ──
  await check('S1 shop_item yozuvi: target.ownerUid — maqsulotda bo‘lsa; telefonli uid — yozilmaydi', () => {
    const e = searchIdx.shopItemToSearchEntry('i1', { title: 'Olma', status: 'active', ownerPhone: P, ownerUid: UID });
    assert.deepStrictEqual(e.target, { ownerPhone: P, businessId: '', ownerUid: UID });
    const e2 = searchIdx.shopItemToSearchEntry('i1', { title: 'Olma', status: 'active', ownerPhone: P, ownerUid: P });
    assert.ok(!('ownerUid' in e2.target));
  });
  await check('S2 indexShopDoc(shop): uid users.authUid’dan (Auth chaqirilmaydi)', async () => {
    let opts = null;
    const deps = { upsertSearchIndexEntry: async () => {}, ownerUidSvc: { uidForPhone: async (p, o) => { opts = o; return UID; } } };
    const out = await searchIdx.indexShopDoc('shop', P, { name: 'Dokon' }, deps, { apply: false });
    assert.strictEqual(out.entry.target.ownerUid, UID);
    assert.deepStrictEqual(opts, { lookupAuth: false });
    const none = await searchIdx.indexShopDoc('shop', P, { name: 'Dokon' }, { upsertSearchIndexEntry: async () => {} }, { apply: false });
    assert.ok(!('ownerUid' in none.entry.target));
  });

  // ── tv_feed ──
  await check('F1 FEED_IRRELEVANT_KEYS: ownerUid muhri lentani qayta qurishga belgi qo‘ymaydi', () => {
    const before = { status: 'active', title: 't', ownerPhone: P };
    assert.strictEqual(tvFeed.feedClipChangeRelevant(before, { ...before, ownerUid: UID }), false);
    assert.strictEqual(tvFeed.feedClipChangeRelevant(before, { ...before, title: 'u' }), true);
  });

  console.log(`\n${pass}/${pass + fail} privacy2 pure checks passed.`);
  process.exit(fail ? 1 : 0);
}

main();
