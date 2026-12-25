/**
 * Админ ҳамкорга Супермаркетда сотиш ҳуқуқини беради (эга 2026-12-25) — callable'лар, ҲАҚИҚИЙ `functions/index.js`,
 * Firestore Emulator.
 *
 *   firebase emulators:exec --only firestore --project demo-smgrant "node test/sm_admin_grant_cf.test.js"
 */
'use strict';
const TEST_IMG = 'https://firebasestorage.googleapis.com/v0/b/demo.appspot.com/o/wholesale_products%2Foffer.jpg?alt=media&token=t';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18480';
require('../../functions_demand/test/helpers/emulator_hooks').installEmulatorClosedTxRetry();
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-smgrant';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index');
const admin = require('firebase-admin');
const TAX = require('../tools/data/supermarket_taxonomy_v1.json');
const moduleGate = require('../module_gate');
const P = require('../sm_partners');

const { PARTNER_OFFER_VERSION } = P;
const db = admin.firestore();
const ADMIN = '998915000001';
const PLAIN = '998912000001'; // оддий фойдаланувчи (админ эмас)
const G1 = '998913100001'; // «Ҳаммаси» берилади
const G2 = '998913100002'; // фақат «food»
const G3 = '998913100003'; // эски APK — тўлиқ шакл юборади
const W1 = '998913100009'; // Улгуржи ҳужжати 9 хонали id'да
const S1 = '998913100011'; // ўзи рўйхатдан ўтган, кейин админ рухсати
const S2 = '998913100012'; // ўзи рўйхатдан ўтган (рухсатсиз)
const L1 = '998913100021'; // чиқиб кетган → қайта рухсат
const NOUSER = '998913109999';
const PG0 = '998913100030'; // телефон дарвозаси: ўчиқ пайтида созлайди
const PG1 = '998913100031'; // дарвоза ёқилган, рақами тасдиқланмаган
const PG2 = '998913100032'; // дарвоза ёқилган, рақами тасдиқланган
const ALL = ['food', 'household_chem'];
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });
const call = (name, data, who) => fns[name].run(data, who ? ctxOf(who) : {});

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.message}`);
  }
};
async function expectCode(promise, code) {
  await assert.rejects(promise, (e) => {
    const got = (e.details && e.details.code) || e.message;
    assert.strictEqual(got, code, `kod ${got}: ${e.message}`);
    return true;
  });
}
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
const get = async (path) => (await db.doc(path).get()).data();
const exists = async (path) => (await db.doc(path).get()).exists;
const audits = async (kind) => (await db.collection('admin_audit').where('kind', '==', kind).get()).docs.map((d) => d.data());
const variety = (id, c) => ({ id, names: { uz_Cyrl: c, uz_Latn: c, ru: c } });
const REG = (x = {}) => ({
  legalStatus: 'farm', stir: '305123456', companyName: 'Олтин Шоли ф/х', ownerName: 'Алиев Вали', regionId: 'xorazm', districtId: 'gurlan',
  address: 'Навбаҳор МФЙ, 5-уй', lat: 41.84, lng: 60.39, directions: ['food'], ...x,
});
const register = (who, reg = REG()) => call('partnerRegisterSupermarket', { registration: reg, offerVersion: PARTNER_OFFER_VERSION, accept: true }, who);
const OFFER = (groupId, price = 6000) => ({ imageUrl: TEST_IMG, smGroupId: groupId, smVariety: variety('v1', 'Нав'), stock: 50, smStatus: 'active', price });
const upsert = (who, sku, groupId) => call('partnerUpsertSupermarketOffer', { sku, offer: OFFER(groupId) }, who);
const SETUP = (x = {}) => ({ companyName: 'Гулнора дўкони', regionId: 'xorazm', districtId: 'gurlan', address: 'Бозор кўчаси, 7-дўкон', lat: 41.84, lng: 60.39, ...x });
const setup = (who, x = {}, accept = { accept: true, offerVersion: PARTNER_OFFER_VERSION }) => call('partnerCompleteGrantSetup', { ...SETUP(x), ...accept }, who);
const grant = (phone, x = { directionsAll: true }, who = ADMIN) => call('adminGrantSmPartner', { phone, ...x }, who);

async function main() {
  await clearEmulator();
  await db.doc(`users/${ADMIN}`).set({ role: 'admin', districtId: 'gurlan' });
  await db.doc(`users/${PLAIN}`).set({ role: 'user', districtId: 'gurlan' });
  await db.doc(`users/${G1}`).set({ role: 'user', districtId: 'gurlan', name: 'Гулнора', address: 'сир', bonusBalance: 5 });
  for (const u of [G2, G3, W1, S1, S2, L1]) await db.doc(`users/${u}`).set({ role: 'user', districtId: 'gurlan' });
  await db.doc(`wholesale_sellers/${W1.slice(3)}`).set({ approvalStatus: 'approved', companyName: 'Эски дўкон', districtId: 'gurlan', regionId: 'xorazm' });
  await db.doc('geo_districts/gurlan').set({ regionId: 'xorazm', nameUz: 'Гурлан тумани' });
  await db.doc('geo_regions/xorazm').set({ nameUz: 'Хоразм вилояти' });
  await db.doc('geo_districts/chilonzor').set({ regionId: 'toshkent_sh' });
  await db.doc('settings/app').set({ platformDeliveryFeePercent: 2, platformDeliveryFeeVersion: 3 });
  await db.doc('config/module_defaults').set({ enforce: true, modules: { supermarket: 'enabled' } });
  moduleGate.resetCache();
  await call('adminSetSupermarketTaxonomy', { taxonomy: TAX, expectedVersion: 0 }, ADMIN);
  const cats = TAX.categories.map((c) => c.id);
  await db.doc('taxonomy/supermarket').update({
    departments: [
      { id: 'food', order: 1, names: { uz_Cyrl: 'Озиқ-овқат', uz_Latn: 'Oziq-ovqat', ru: 'Продукты' }, categoryIds: cats.filter((c) => c !== 'household') },
      { id: 'household_chem', order: 2, names: { uz_Cyrl: 'Тозалаш', uz_Latn: 'Tozalaş', ru: 'Чистящие' }, categoryIds: ['household'] },
    ],
  });

  await check('G0 соф: эски ҳужжат (grant йўқ) — byAdmin/needsSetup false; танлов текшируви; қисқа созлаш қоидалари рўйхатдан ўтишдагидек', async () => {
    assert.deepStrictEqual(P.grantView({ status: 'active', acceptance: { offerVersion: 'x' } }), { byAdmin: false, needsSetup: false });
    assert.deepStrictEqual(P.grantView(null), { byAdmin: false, needsSetup: false });
    assert.deepStrictEqual(P.grantView({ status: 'active', grant: { byAdmin: true }, setupDone: false }), { byAdmin: true, needsSetup: true });
    assert.deepStrictEqual(P.grantView({ status: 'suspended', grant: { byAdmin: true }, setupDone: false }), { byAdmin: true, needsSetup: false });
    assert.deepStrictEqual(P.validateDirectionChoice({ directionsAll: true }, { departmentIds: ALL }), { ok: true, directionsAll: true, directions: ALL });
    assert.deepStrictEqual(P.validateDirectionChoice({ directions: ['food', 'food'] }, { departmentIds: ALL }), { ok: true, directionsAll: false, directions: ['food'] });
    assert.strictEqual(P.validateDirectionChoice({ directions: [] }, { departmentIds: ALL }).code, 'DIRECTIONS_REQUIRED');
    assert.strictEqual(P.validateDirectionChoice({ directionsAll: 'yes', directions: ['food'] }, { departmentIds: ALL }).code, 'INVALID_REQUEST');
    assert.strictEqual(P.validateDirectionChoice({ directions: ['perfume'] }, { departmentIds: ALL }).code, 'DIRECTION_UNKNOWN');
    assert.strictEqual(P.sameDirectionChoice({ directions: ['a', 'b'] }, { directionsAll: false, directions: ['b', 'a'] }), true);
    assert.strictEqual(P.sameDirectionChoice({ directions: ['a'] }, { directionsAll: true, directions: ['a'] }), false);
    assert.strictEqual(P.validateGrantSetup(SETUP()).ok, true);
    assert.deepStrictEqual(P.validateGrantSetup(SETUP({ companyName: 'a', address: 'abc', lat: 10 })).errors, ['COMPANY_NAME_INVALID companyName', 'ADDRESS_INVALID address', 'LOCATION_REQUIRED lat']);
    assert.strictEqual(P.validateGrantSetup(SETUP({ address: 'x'.repeat(300) })).ok, true, 'чегара (boundary)');
    assert.strictEqual(P.validateGrantSetup(SETUP({ address: 'x'.repeat(301) })).ok, false);
  });

  await check('G1 админ эмас — рад (учала админ функцияси); кирмаган — UNAUTHENTICATED; ўзига ўзи рухсат бера олмайди; ҳеч нарса ёзилмайди', async () => {
    await expectCode(call('adminFindUserForSmGrant', { phone: G1 }, PLAIN), 'PERMISSION_DENIED');
    await expectCode(grant(G1, { directionsAll: true }, PLAIN), 'PERMISSION_DENIED');
    await expectCode(grant(G1, { directionsAll: true }, G1), 'PERMISSION_DENIED');
    await expectCode(call('adminSetSmPartnerDirections', { partnerId: G1, directionsAll: true }, PLAIN), 'PERMISSION_DENIED');
    await expectCode(call('adminFindUserForSmGrant', { phone: G1 }, null), 'UNAUTHENTICATED');
    await expectCode(grant(G1, { directionsAll: true }, null), 'UNAUTHENTICATED');
    await expectCode(call('adminSetSmPartnerDirections', { partnerId: G1, directionsAll: true }, null), 'UNAUTHENTICATED');
    await expectCode(call('partnerCompleteGrantSetup', { ...SETUP(), accept: true, offerVersion: PARTNER_OFFER_VERSION }, null), 'UNAUTHENTICATED');
    assert.strictEqual((await db.collection('sm_partners').get()).size, 0);
    assert.strictEqual((await db.collection('admin_audit').where('kind', 'in', ['sm_partner_granted', 'sm_partner_grant_lookup', 'sm_partner_directions_set']).get()).size, 0);
  });

  await check('G2 қидирув: топилмади; нотўғри рақам — INVALID_REQUEST; топилди — фақат uid/исм/туман (ортиқча маълумот йўқ), 9 хонали рақам ҳам; аудит', async () => {
    assert.deepStrictEqual(await call('adminFindUserForSmGrant', { phone: NOUSER }, ADMIN), { ok: true, found: false, user: null, partner: null });
    await expectCode(call('adminFindUserForSmGrant', { phone: '12345' }, ADMIN), 'INVALID_REQUEST');
    await expectCode(call('adminFindUserForSmGrant', {}, ADMIN), 'INVALID_REQUEST');
    const r = await call('adminFindUserForSmGrant', { phone: `+998 ${G1.slice(3)}` }, ADMIN);
    assert.deepStrictEqual(r, { ok: true, found: true, user: { uid: G1, name: 'Гулнора', districtId: 'gurlan', districtName: 'Гурлан тумани' }, partner: null });
    assert.strictEqual((await call('adminFindUserForSmGrant', { phone: G1.slice(3) }, ADMIN)).user.uid, G1);
    const a = await audits('sm_partner_grant_lookup');
    assert.deepStrictEqual([a.length, a.filter((x) => x.found).length, a.every((x) => x.actor === ADMIN), a.some((x) => JSON.stringify(x).includes(NOUSER))], [3, 2, true, false]);
  });

  await check('G3 рухсат: фойдаланувчи йўқ — USER_NOT_FOUND; номаълум йўналиш — DIRECTION_UNKNOWN; танлов йўқ — DIRECTIONS_REQUIRED; ёзилмайди', async () => {
    await expectCode(grant(NOUSER), 'USER_NOT_FOUND');
    await expectCode(grant(G1, { directions: ['perfume'] }), 'DIRECTION_UNKNOWN');
    await expectCode(grant(G1, { directions: [] }), 'DIRECTIONS_REQUIRED');
    await expectCode(grant(G1, {}), 'DIRECTIONS_REQUIRED');
    await expectCode(grant('abc'), 'INVALID_REQUEST');
    assert.strictEqual((await db.collection('sm_partners').get()).size, 0);
  });

  await check('G4 рухсат яратади: фаол, grant, «Ҳаммаси», setupDone:false, оферта қабули йўқ; тарих + аудит; ҳолат offer_update + needsSetup; Улгуржи id', async () => {
    const r = await grant(G1.slice(3), { directionsAll: true, note: '  Бозордан  ' });
    assert.deepStrictEqual(
      [r.ok, r.changed, r.created, r.partnerId, r.version, r.state, r.grantedByAdmin, r.directionsAll, r.directions, r.setupDone, r.needsSetup],
      [true, true, true, G1, 1, 'offer_update', true, true, ALL, false, true],
    );
    const d = await get(`sm_partners/${G1}`);
    assert.deepStrictEqual(
      [d.status, d.grant.byAdmin, d.grant.by, d.grant.note, typeof d.grant.atMs, d.directionsAll, d.directions, d.setupDone, d.phone, d.sellerId, d.version, 'acceptance' in d, typeof d.partnerKey],
      ['active', true, ADMIN, 'Бозордан', 'number', true, ALL, false, G1, G1, 1, false, 'string'],
    );
    assert.ok(await exists(`sm_partners/${G1}/history/v1`));
    const a = await audits('sm_partner_granted');
    assert.deepStrictEqual([a.length, a[0].actor, a[0].target, a[0].created, a[0].directionsAll, a[0].note], [1, ADMIN, `sm_partners/${G1}`, true, true, 'Бозордан']);
    const acc = await call('getSupermarketAccess', {}, G1);
    assert.deepStrictEqual([acc.partnerState, acc.grant], ['offer_update', { byAdmin: true, needsSetup: true }]);
    const g = await call('partnerGetSmRegistration', {}, G1);
    assert.deepStrictEqual([g.state, g.grant, g.partner.directions, g.partner.grantedByAdmin, g.partner.directionsAll, g.partner.setupDone, g.partner.grant], ['offer_update', { byAdmin: true, needsSetup: true }, ALL, true, true, false, undefined]);
    assert.ok(!JSON.stringify(g.partner).includes(ADMIN) && !JSON.stringify(g.partner).includes('Бозордан'), 'ҳамкорга ким бергани / изоҳ кўринмайди');
    const f = await call('adminFindUserForSmGrant', { phone: G1 }, ADMIN);
    assert.deepStrictEqual(f.partner, { state: 'offer_update', grantedByAdmin: true, directionsAll: true, directions: ALL });
    // Мавжуд қоида: ҳужжат id — ҳамкор id → Улгуржи id → uid.
    assert.strictEqual((await grant(W1, { directionsAll: true })).partnerId, W1.slice(3));
    assert.deepStrictEqual([(await get(`sm_partners/${W1.slice(3)}`)).phone, await exists(`sm_partners/${W1}`)], [W1, false]);
    assert.deepStrictEqual((await call('getSupermarketAccess', {}, W1)).grant, { byAdmin: true, needsSetup: true });
  });

  await check('G5 қайта рухсат (бир хил мазмун) — noop: версия, тарих, аудит ўзгармайди; мазмун ўзгарса — янги версия', async () => {
    const r = await grant(G1, { directionsAll: true, note: 'Бозордан' });
    assert.deepStrictEqual([r.changed, r.created, r.version, r.needsSetup], [false, false, 1, true]);
    assert.deepStrictEqual([await exists(`sm_partners/${G1}/history/v2`), (await audits('sm_partner_granted')).filter((x) => x.target === `sm_partners/${G1}`).length], [false, 1]);
    const r2 = await grant(G2, { directions: ['food'] });
    const again = await grant(G2, { directions: ['food', 'food'] });
    assert.deepStrictEqual([r2.version, r2.directionsAll, r2.directions, again.changed, again.version], [1, false, ['food'], false, 1]);
    const r3 = await grant(G2, { directions: ['food'], note: 'янги изоҳ' });
    assert.deepStrictEqual([r3.changed, r3.created, r3.version, (await get(`sm_partners/${G2}`)).setupDone], [true, false, 2, false]);
    assert.ok(await exists(`sm_partners/${G2}/history/v2`));
  });

  await check('G6 созлашгача сота олмайди: таклиф қўшиш / рўйхат — PARTNER_NOT_APPROVED (partnerActive ўзгармаган)', async () => {
    await expectCode(upsert(G1, 'k-1', 'potato'), 'PARTNER_NOT_APPROVED');
    await expectCode(call('partnerListSupermarketOffers', {}, G1), 'PARTNER_NOT_APPROVED');
  });

  await check('G7 созлаш текшируви: оферта қабулсиз / эски версия — OFFER_VERSION_CHANGED; манзил, жой, туман-вилоят — REGISTRATION_INVALID; рухсатсиз — GRANT_REQUIRED', async () => {
    await expectCode(setup(G1, {}, {}), 'OFFER_VERSION_CHANGED');
    await expectCode(setup(G1, {}, { accept: true, offerVersion: 'partner-offer-v0' }), 'OFFER_VERSION_CHANGED');
    await expectCode(setup(G1, {}, { accept: false, offerVersion: PARTNER_OFFER_VERSION }), 'OFFER_VERSION_CHANGED');
    await assert.rejects(setup(G1, { address: 'abc' }), (e) => e.details.code === 'REGISTRATION_INVALID' && e.details.errors.join() === 'ADDRESS_INVALID address');
    await expectCode(setup(G1, { companyName: 'a' }), 'REGISTRATION_INVALID');
    await expectCode(setup(G1, { lat: null, lng: null }), 'REGISTRATION_INVALID');
    await assert.rejects(setup(G1, { regionId: 'toshkent_sh' }), (e) => e.details.code === 'REGISTRATION_INVALID' && e.details.errors[0].startsWith('DISTRICT_REGION_MISMATCH'));
    await expectCode(setup(G1, { districtId: 'yoq_tuman' }), 'REGISTRATION_INVALID');
    await expectCode(setup(PLAIN), 'GRANT_REQUIRED');
    const d = await get(`sm_partners/${G1}`);
    assert.deepStrictEqual([d.setupDone, d.version, 'acceptance' in d, 'address' in d], [false, 1, false, false]);
    assert.strictEqual((await audits('sm_partner_setup')).length, 0);
  });

  await check('G8 қисқа созлаш: майдонлар + оферта (in_app_offer) + setupDone; СТИР/мақом йўқ; дарҳол фаол; қайта юбориш — noop; таҳрирда оферта сақланади', async () => {
    const r = await setup(G1);
    assert.deepStrictEqual([r.ok, r.changed, r.partnerId, r.state, r.version, r.offerAcceptedVersion, r.grant], [true, true, G1, 'active', 2, PARTNER_OFFER_VERSION, { byAdmin: true, needsSetup: false }]);
    const d = await get(`sm_partners/${G1}`);
    assert.deepStrictEqual(
      [d.companyName, d.regionId, d.districtId, d.address, d.lat, d.lng, d.setupDone, d.acceptance.method, d.acceptance.offerVersion, d.acceptance.acceptedBy, d.grant.by, d.directionsAll, 'stir' in d, 'legalStatus' in d, 'ownerName' in d],
      ['Гулнора дўкони', 'xorazm', 'gurlan', 'Бозор кўчаси, 7-дўкон', 41.84, 60.39, true, 'in_app_offer', PARTNER_OFFER_VERSION, G1, ADMIN, true, false, false, false],
    );
    assert.ok(await exists(`sm_partners/${G1}/history/v2`));
    const a = await audits('sm_partner_setup');
    assert.deepStrictEqual([a.length, a[0].actor, a[0].first, a[0].regionId], [1, G1, true, 'xorazm']);
    const acc = await call('getSupermarketAccess', {}, G1);
    assert.deepStrictEqual([acc.partnerState, acc.grant], ['active', { byAdmin: true, needsSetup: false }]);
    const again = await setup(G1);
    assert.deepStrictEqual([again.changed, again.version, (await audits('sm_partner_setup')).length], [false, 2, 1]);
    // Кейинги таҳрир — шу функция; оферта қайта сўралмайди, қабул вақти сақланади.
    const e = await setup(G1, { address: 'Янги бозор, 12-дўкон' }, {});
    const d2 = await get(`sm_partners/${G1}`);
    assert.deepStrictEqual([e.changed, e.version, d2.address, d2.acceptance.acceptedAtMs, (await audits('sm_partner_setup')).length], [true, 3, 'Янги бозор, 12-дўкон', d.acceptance.acceptedAtMs, 2]);
  });

  await check('G9 созлашдан кейин: «Ҳаммаси» — исталган йўналиш; танланган — бошқаси DIRECTION_NOT_SELECTED', async () => {
    assert.ok((await upsert(G1, 'kart-1', 'potato')).productId);
    assert.ok((await upsert(G1, 'soap-1', 'soap')).productId);
    assert.deepStrictEqual((await call('partnerGetSmRegistration', {}, G1)).partner.directions, ALL);
    await setup(G2);
    assert.ok((await upsert(G2, 'kart-1', 'potato')).productId);
    await expectCode(upsert(G2, 'soap-1', 'soap'), 'DIRECTION_NOT_SELECTED');
    assert.deepStrictEqual((await call('partnerGetSmRegistration', {}, G2)).partner.directions, ['food']);
  });

  await check('G10 adminSetSmPartnerDirections: топилмади / номаълум йўналиш — рад; ўзгартиради (тарих + аудит); бир хил — noop; «Ҳаммаси» — чеклов йўқ', async () => {
    await expectCode(call('adminSetSmPartnerDirections', { partnerId: '998000000000', directionsAll: true }, ADMIN), 'PARTNER_NOT_FOUND');
    await expectCode(call('adminSetSmPartnerDirections', { partnerId: 'x', directionsAll: true }, ADMIN), 'INVALID_REQUEST');
    await expectCode(call('adminSetSmPartnerDirections', { partnerId: G2, directions: ['perfume'] }, ADMIN), 'DIRECTION_UNKNOWN');
    const before = (await get(`sm_partners/${G2}`)).version;
    const r = await call('adminSetSmPartnerDirections', { partnerId: G2, directions: ['household_chem'] }, ADMIN);
    assert.deepStrictEqual([r.ok, r.changed, r.version, r.directionsAll, r.directions], [true, true, before + 1, false, ['household_chem']]);
    assert.ok(await exists(`sm_partners/${G2}/history/v${before + 1}`));
    const a = await audits('sm_partner_directions_set');
    assert.deepStrictEqual([a.length, a[0].actor, a[0].before.directions, a[0].after.directions], [1, ADMIN, ['food'], ['household_chem']]);
    assert.ok((await upsert(G2, 'soap-1', 'soap')).productId);
    await expectCode(upsert(G2, 'kart-2', 'potato'), 'DIRECTION_NOT_SELECTED');
    const same = await call('adminSetSmPartnerDirections', { partnerId: G2, directions: ['household_chem'] }, ADMIN);
    assert.deepStrictEqual([same.changed, same.version, (await audits('sm_partner_directions_set')).length], [false, before + 1, 1]);
    const all = await call('adminSetSmPartnerDirections', { partnerId: G2, directionsAll: true }, ADMIN);
    assert.deepStrictEqual([all.changed, all.directionsAll, all.directions], [true, true, ALL]);
    assert.ok((await upsert(G2, 'kart-2', 'potato')).productId);
    const d = await get(`sm_partners/${G2}`);
    assert.deepStrictEqual([d.grant.byAdmin, d.setupDone, d.companyName], [true, true, 'Гулнора дўкони'], 'рухсат ва маълумот ўчмайди');
  });

  await check('G11 тўхтатилган ҳамкор: рухсат — PARTNER_SUSPENDED (ёзилмайди); қисқа созлаш ҳам рад; фаоллаштирилгач — яна ишлайди', async () => {
    await call('adminSetSmPartnerStatus', { partnerId: G2, status: 'suspended', reason: 'текширув' }, ADMIN);
    const v = (await get(`sm_partners/${G2}`)).version;
    await expectCode(grant(G2, { directions: ['food'] }), 'PARTNER_SUSPENDED');
    await expectCode(setup(G2, { address: 'Бошқа манзил 1' }), 'PARTNER_SUSPENDED');
    const d = await get(`sm_partners/${G2}`);
    assert.deepStrictEqual([d.status, d.version, d.directionsAll], ['suspended', v, true]);
    await call('adminSetSmPartnerStatus', { partnerId: G2, status: 'active' }, ADMIN);
    assert.strictEqual((await grant(G2, { directions: ['food'] })).changed, true);
  });

  await check('G12 эски APK тўлиқ шакл юборса: рухсат ва АДМИН йўналишлари сақланади (шаклдагиси эътиборсиз), қолгани одатдагидек', async () => {
    await grant(G3, { directions: ['food'] });
    const r = await register(G3, REG({ directions: ['household_chem'] }));
    assert.strictEqual(r.state, 'active');
    const d = await get(`sm_partners/${G3}`);
    assert.deepStrictEqual(
      [d.directions, d.directionsAll, d.grant.byAdmin, d.grant.by, d.setupDone, d.legalStatus, d.stir, d.acceptance.offerVersion, d.version],
      [['food'], false, true, ADMIN, true, 'farm', '305123456', PARTNER_OFFER_VERSION, 2],
    );
    assert.deepStrictEqual((await call('getSupermarketAccess', {}, G3)).grant, { byAdmin: true, needsSetup: false });
    await expectCode(upsert(G3, 'soap-1', 'soap'), 'DIRECTION_NOT_SELECTED');
    assert.ok((await upsert(G3, 'kart-1', 'potato')).productId);
    // «Ҳаммаси» берилган (Улгуржи id'даги) ҳамкор ҳам: шаклда битта йўналиш — «Ҳаммаси» сақланади.
    await register(W1, REG({ directions: ['food'] }));
    assert.deepStrictEqual([(await get(`sm_partners/${W1.slice(3)}`)).directionsAll, !!(await upsert(W1, 'soap-1', 'soap')).productId], [true, true]);
  });

  await check('G13 ўзи рўйхатдан ўтиш ўзгармаган; аллақачон фаол ҳамкорга рухсат — маълумоти ўчмайди, созлаш сўралмайди', async () => {
    const r = await register(S2, REG({ directions: ['food'] }));
    const s2 = await get(`sm_partners/${S2}`);
    assert.deepStrictEqual([r.state, r.version, 'grant' in s2, 'directionsAll' in s2, 'setupDone' in s2], ['active', 1, false, false, false]);
    assert.deepStrictEqual((await call('getSupermarketAccess', {}, S2)).grant, { byAdmin: false, needsSetup: false });
    await expectCode(setup(S2), 'GRANT_REQUIRED');
    await register(S2, REG({ directions: ['household_chem'] }));
    assert.deepStrictEqual((await get(`sm_partners/${S2}`)).directions, ['household_chem'], 'рухсатсиз ҳамкор йўналишини ўзи бошқаради');
    await expectCode(register(S2, REG({ stir: '12' })), 'REGISTRATION_INVALID');

    await register(S1, REG({ directions: ['food'] }));
    const before = await get(`sm_partners/${S1}`);
    const g = await grant(S1, { directions: ['household_chem'], note: 'ишончли' });
    assert.deepStrictEqual([g.changed, g.created, g.state, g.setupDone, g.needsSetup, g.version], [true, false, 'active', true, false, 2]);
    const d = await get(`sm_partners/${S1}`);
    assert.deepStrictEqual(
      [d.companyName, d.stir, d.address, d.acceptance.acceptedAtMs, d.directions, d.grant.note, d.setupDone],
      [before.companyName, before.stir, before.address, before.acceptance.acceptedAtMs, ['household_chem'], 'ишончли', true],
    );
    assert.ok((await upsert(S1, 'soap-1', 'soap')).productId);
    assert.strictEqual((await setup(S1, { address: 'Таҳрир манзил 9' }, {})).changed, true, 'рухсат берилган ҳамкор маълумотини қисқа экранда таҳрирлайди');
  });

  await check('G14 чиқиб кетган ҳамкорга қайта рухсат: фаол, оферта қабули йўқ, созлаш кутилади; созлашдан кейин яширилган маҳсулоти тикланади', async () => {
    await register(L1, REG({ directions: ['food'] }));
    const pid = (await upsert(L1, 'kart-1', 'potato')).productId;
    await call('partnerLeaveSupermarket', {}, L1);
    assert.deepStrictEqual([(await get(`platform_products/${pid}`)).smPartnerLeft, (await call('getSupermarketAccess', {}, L1)).partnerState], [true, 'left']);
    const g = await grant(L1, { directionsAll: true });
    assert.deepStrictEqual([g.changed, g.created, g.state, g.needsSetup], [true, true, 'offer_update', true]);
    const d = await get(`sm_partners/${L1}`);
    assert.deepStrictEqual([d.status, 'acceptance' in d, d.setupDone, d.companyName, d.version], ['active', false, false, 'Олтин Шоли ф/х', 3]);
    assert.strictEqual((await get(`platform_products/${pid}`)).smPartnerLeft, true, 'созлашгача маҳсулот яширин');
    await expectCode(setup(L1, {}, {}), 'OFFER_VERSION_CHANGED');
    const s = await setup(L1);
    assert.deepStrictEqual([s.state, s.offersUpdated, (await get(`platform_products/${pid}`)).smPartnerLeft], ['active', 1, false]);
    // Рухсат берилган ҳамкор чиқиб кетса — қисқа созлаш PARTNER_LEFT.
    await call('partnerLeaveSupermarket', {}, L1);
    await expectCode(setup(L1), 'PARTNER_LEFT');
  });

  await check('G15 adminListSmPartners: grantedByAdmin, directionsAll, setupDone, grant (ким, қачон, изоҳ); рухсатсиз ҳамкорда grant null', async () => {
    const { partners } = await call('adminListSmPartners', {}, ADMIN);
    const of = (id) => partners.find((x) => x.partnerId === id);
    const g1 = of(G1);
    assert.deepStrictEqual([g1.grantedByAdmin, g1.directionsAll, g1.setupDone, g1.grant.by, g1.grant.note, typeof g1.grant.atMs, g1.directions, g1.directionNames.length], [true, true, true, ADMIN, 'Бозордан', 'number', ALL, 2]);
    const s2 = of(S2);
    assert.deepStrictEqual([s2.grantedByAdmin, s2.directionsAll, s2.setupDone, s2.grant, s2.state], [false, false, false, null, 'active']);
    await grant(PLAIN, { directions: ['food'] });
    const pl = (await call('adminListSmPartners', {}, ADMIN)).partners.find((x) => x.partnerId === PLAIN);
    assert.deepStrictEqual([pl.grantedByAdmin, pl.setupDone, pl.needsSetup, pl.state, pl.address], [true, false, true, 'offer_update', '']);
  });

  await check('G16 телефон дарвозаси (рўйхатдан ўтишдагидек): ўчиқ — созлаш ўтади; public + тасдиқланмаган рақам — PHONE_NOT_VERIFIED ва ҲЕЧ НАРСА ёзилмайди; тасдиқланган — ўтади', async () => {
    try {
      for (const u of [PG0, PG1, PG2]) {
        await db.doc(`users/${u}`).set({ role: 'user', districtId: 'gurlan' });
        await grant(u, { directions: ['food'] });
      }
      // Дарвоза ўчиқ: ҳужжат йўқ (= off) ва gateStage:'off' — тасдиқланмаган рақам ҳам созлайди / таҳрирлайди.
      assert.strictEqual(await exists('settings/phone_verification'), false);
      assert.deepStrictEqual([(await get(`users/${PG0}`)).phoneVerified, (await setup(PG0)).changed], [undefined, true]);
      await db.doc('settings/phone_verification').set({ gateStage: 'off' });
      assert.strictEqual((await setup(PG0, { address: 'Дарвоза ўчиқ, 1-уй' }, {})).changed, true);

      // Дарвоза ёқилган (public) + тасдиқланмаган: рад, ҳужжат / тарих / аудит ўзгармайди.
      await db.doc('settings/phone_verification').set({ gateStage: 'public' });
      const before = await get(`sm_partners/${PG1}`);
      const setupAudits = (await audits('sm_partner_setup')).length;
      const e = await setup(PG1).then(() => null, (x) => x);
      assert.deepStrictEqual([e && e.code, e && e.details && e.details.code], ['failed-precondition', 'PHONE_NOT_VERIFIED']);
      // Бошқа рақам тасдиқланган белги — етарли эмас (тасдиқланган рақам = ҳисоб рақами бўлиши шарт).
      await db.doc(`users/${PG1}`).set({ phoneVerified: true, phoneVerifiedPhone: PG2 }, { merge: true });
      await expectCode(setup(PG1), 'PHONE_NOT_VERIFIED');
      const after = await get(`sm_partners/${PG1}`);
      assert.deepStrictEqual(
        [after.version, after.setupDone, 'acceptance' in after, 'address' in after, 'companyName' in after, after.updatedBy, await exists(`sm_partners/${PG1}/history/v${before.version + 1}`)],
        [before.version, false, false, false, false, ADMIN, false],
      );
      assert.strictEqual((await audits('sm_partner_setup')).length, setupAudits);
      assert.deepStrictEqual((await call('getSupermarketAccess', {}, PG1)).grant, { byAdmin: true, needsSetup: true });
      await expectCode(upsert(PG1, 'k-1', 'potato'), 'PARTNER_NOT_APPROVED');
      // Аввал созлаган, тасдиқланмаган ҳамкорнинг таҳрири ҳам рад — манзил ўзгармайди.
      await expectCode(setup(PG0, { address: 'Дарвозадан кейин, 2-уй' }, {}), 'PHONE_NOT_VERIFIED');
      assert.strictEqual((await get(`sm_partners/${PG0}`)).address, 'Дарвоза ўчиқ, 1-уй');

      // Дарвоза ёқилган + тасдиқланган: ўтади.
      await db.doc(`users/${PG2}`).set({ phoneVerified: true, phoneVerifiedPhone: PG2, phoneVerifiedMethod: 'telegram_contact' }, { merge: true });
      const ok = await setup(PG2);
      const d = await get(`sm_partners/${PG2}`);
      assert.deepStrictEqual([ok.changed, ok.state, d.setupDone, d.acceptance.offerVersion, d.address], [true, 'active', true, PARTNER_OFFER_VERSION, 'Бозор кўчаси, 7-дўкон']);
      // Рад этилган ҳамкор ўз рақамини тасдиқлагач — у ҳам ўтади.
      await db.doc(`users/${PG1}`).set({ phoneVerified: true, phoneVerifiedPhone: PG1 }, { merge: true });
      assert.deepStrictEqual([(await setup(PG1)).changed, (await get(`sm_partners/${PG1}`)).version], [true, before.version + 1]);
    } finally {
      await db.doc('settings/phone_verification').delete();
    }
  });

  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
