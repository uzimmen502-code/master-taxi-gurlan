/**
 * «AVA ҳамкори» соф қоидалари (эга 2026-12-03): рўйхатдан ўтиш, ҳолат, йўналиш, ставкалар.
 *   node test/sm_partners_pure.test.js
 */
'use strict';
const assert = require('assert');
const P = require('../sm_partners');

const results = [];
const check = (name, fn) => {
  try { fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.message}`);
  }
};

const DEPS = ['food', 'household_chem'];
const REG = () => ({
  legalStatus: 'farm', companyName: 'Олтин Шоли ф/х', ownerName: 'Алиев Вали', regionId: 'xorazm', districtId: 'gurlan',
  address: 'Навбаҳор МФЙ, 5-уй', lat: 41.84, lng: 60.39, directions: ['food'],
});

check('P1 рўйхатдан ўтиш: тўғри маълумот — ok, бўшлиқлар кесилади', () => {
  const r = P.validateRegistration({ ...REG(), companyName: '  Олтин Шоли ф/х ' }, { departmentIds: DEPS });
  assert.strictEqual(r.ok, true, r.errors.join(','));
  assert.strictEqual(r.value.companyName, 'Олтин Шоли ф/х');
  assert.deepStrictEqual(r.value.directions, ['food']);
});

check('P2 мақом — фақат 5 та (эга): нотўғри мақом рад', () => {
  assert.deepStrictEqual([...P.LEGAL_STATUSES], ['legal_entity', 'yatt', 'farm', 'dehqon', 'self_employed']);
  for (const s of P.LEGAL_STATUSES) assert.strictEqual(P.validateRegistration({ ...REG(), legalStatus: s }, { departmentIds: DEPS }).ok, true, s);
  const r = P.validateRegistration({ ...REG(), legalStatus: 'wholesaler' }, { departmentIds: DEPS });
  assert.ok(r.errors.some((e) => e.startsWith('LEGAL_STATUS_INVALID')));
});

check('P3 харитадаги жой мажбурий (эга): йўқ, 0/0, Ўзбекистондан ташқари — LOCATION_REQUIRED; чегара ичида — ok', () => {
  for (const loc of [{ lat: undefined, lng: undefined }, { lat: 0, lng: 0 }, { lat: 55.75, lng: 37.6 }, { lat: '41', lng: '60' }]) {
    const r = P.validateRegistration({ ...REG(), ...loc }, { departmentIds: DEPS });
    assert.ok(r.errors.some((e) => e.startsWith('LOCATION_REQUIRED')), JSON.stringify(loc));
  }
  assert.strictEqual(P.validateRegistration({ ...REG(), lat: 36, lng: 74 }, { departmentIds: DEPS }).ok, true, 'чегара (boundary)');
});

check('P4 йўналишлар: камида 1, такрорсиз, фақат таксономиядагилар; бир нечтаси — ok', () => {
  const e = (d) => P.validateRegistration({ ...REG(), directions: d }, { departmentIds: DEPS }).errors;
  assert.ok(e([]).some((x) => x.startsWith('DIRECTIONS_REQUIRED')));
  assert.ok(e(['food', 'food']).some((x) => x.startsWith('DIRECTIONS_DUPLICATE')));
  assert.ok(e(['perfume']).some((x) => x.startsWith('DIRECTION_UNKNOWN')));
  assert.deepStrictEqual(e(['food', 'household_chem']), []);
});

check('P5 ном, Ф.И.Ш., манзил мажбурий; номаълум калит — рад', () => {
  const e = (x) => P.validateRegistration({ ...REG(), ...x }, { departmentIds: DEPS }).errors;
  assert.ok(e({ companyName: 'A' }).some((x) => x.startsWith('COMPANY_NAME_INVALID')));
  assert.ok(e({ ownerName: 'Ва' }).some((x) => x.startsWith('OWNER_NAME_INVALID')));
  assert.ok(e({ address: 'кўча' }).some((x) => x.startsWith('ADDRESS_INVALID')));
  assert.ok(e({ phone: '998901112233' }).some((x) => x.startsWith('UNKNOWN_KEY phone')), 'телефон клиентдан олинмайди');
});

check('P6 ҳолат: йўқ → none; фаол+жорий оферта → active; эски оферта → offer_update; тўхтатилган → suspended', () => {
  const acc = { offerVersion: P.PARTNER_OFFER_VERSION };
  assert.strictEqual(P.partnerAccessState(null), 'none');
  assert.strictEqual(P.partnerAccessState({ status: 'active', acceptance: acc }), 'active');
  assert.strictEqual(P.partnerAccessState({ status: 'active', acceptance: { offerVersion: 'partner-offer-v0' } }), 'offer_update');
  assert.strictEqual(P.partnerAccessState({ status: 'suspended', acceptance: acc }), 'suspended');
  assert.strictEqual(P.partnerActive({ status: 'suspended', acceptance: acc }), false);
});

check('P7 оферта матни 3 тилда, бандлар сони бир хил; ADANA номи бор', () => {
  const t = P.PARTNER_OFFER_TEXT;
  assert.ok(t.uz_Cyrl.length >= 5);
  assert.strictEqual(t.uz_Latn.length, t.uz_Cyrl.length);
  assert.strictEqual(t.ru.length, t.uz_Cyrl.length);
  assert.ok(t.uz_Cyrl[0].includes('ADANA'));
});

check('P8 Улгуржи профилидан олдиндан тўлдириш — мақомсиз (эга: янгидан танланади)', () => {
  const p = P.prefillFromWholesale({ companyName: ' Ферма ', ownerName: 'Вали', sellerType: 'yatt', districtId: 'gurlan', lat: 41.8, lng: 'x' });
  assert.deepStrictEqual(p, { companyName: 'Ферма', ownerName: 'Вали', regionId: '', districtId: 'gurlan', address: '', lat: 41.8, lng: null });
  assert.strictEqual('legalStatus' in p, false);
});

check('P9 йўналиш текшируви: категория йўналиши танланган — ok; танланмаган — рад; йўналишсиз категория — ok', () => {
  const tax = { departments: [{ id: 'food', categoryIds: ['veg', 'grain'] }, { id: 'household_chem', categoryIds: ['cleaning'] }] };
  assert.deepStrictEqual(P.directionAllowed(tax, 'grain', ['food']), { ok: true, departmentId: 'food' });
  assert.deepStrictEqual(P.directionAllowed(tax, 'cleaning', ['food']), { ok: false, departmentId: 'household_chem' });
  assert.deepStrictEqual(P.directionAllowed(tax, 'other', ['food']), { ok: true, departmentId: null });
  assert.deepStrictEqual(P.directionAllowed({}, 'veg', []), { ok: true, departmentId: null });
});

const KNOWN = { departments: ['food'], categories: ['grain'], groups: ['rice'], partners: ['998913000001'] };
const RATES = () => ({ defaultBps: 1000, departments: { food: 800 }, categories: {}, groups: { rice: 200 }, partners: { 998913000001: 500 } });

check('P10 ставкалар: тўғри — ok; бутун bps 0..5000; номаълум id ва калит — рад; defaultBps null — ok', () => {
  assert.strictEqual(P.validateCommissionRates(RATES(), KNOWN).ok, true);
  assert.strictEqual(P.validateCommissionRates({ ...RATES(), defaultBps: null }, KNOWN).ok, true);
  const e = (r) => P.validateCommissionRates(r, KNOWN).errors;
  assert.ok(e({ ...RATES(), defaultBps: 10.5 }).some((x) => x.startsWith('RATE_INVALID')), 'каср (float) рад — 8-банд');
  assert.ok(e({ ...RATES(), defaultBps: 5001 }).some((x) => x.startsWith('RATE_INVALID')));
  assert.deepStrictEqual(e({ ...RATES(), defaultBps: 5000 }), [], 'чегара 50 %');
  assert.deepStrictEqual(e({ ...RATES(), defaultBps: 0 }), [], '0 % — рухсат');
  assert.ok(e({ ...RATES(), groups: { wheat: 100 } }).some((x) => x.startsWith('KEY_UNKNOWN')));
  assert.ok(e({ ...RATES(), extra: 1 }).some((x) => x.startsWith('UNKNOWN_KEY')));
  assert.ok(e({ ...RATES(), categories: null }).some((x) => x.startsWith('LEVEL_NOT_OBJECT')));
});

check('P11 ставка танлаш: ҳамкор > гуруҳ > категория > йўналиш > умумий; ҳеч бири — none', () => {
  const r = P.commissionRatesOf({ ...RATES(), categories: { grain: 300 }, version: 4 });
  const ctx = { partnerId: '998913000001', groupId: 'rice', categoryId: 'grain', departmentId: 'food' };
  assert.deepStrictEqual(P.resolveCommission(r, ctx), { bps: 500, level: 'partner' });
  assert.deepStrictEqual(P.resolveCommission(r, { ...ctx, partnerId: 'x' }), { bps: 200, level: 'group' });
  assert.deepStrictEqual(P.resolveCommission(r, { ...ctx, partnerId: 'x', groupId: 'flour' }), { bps: 300, level: 'category' });
  assert.deepStrictEqual(P.resolveCommission(r, { ...ctx, partnerId: 'x', groupId: 'flour', categoryId: 'veg' }), { bps: 800, level: 'department' });
  assert.deepStrictEqual(P.resolveCommission(r, { partnerId: 'x', groupId: 'g', categoryId: 'c', departmentId: null }), { bps: 1000, level: 'default' });
  assert.deepStrictEqual(P.resolveCommission(P.commissionRatesOf(null), ctx), { bps: null, level: 'none' });
  assert.strictEqual(r.version, 4);
});

check('P12 ҳамкорга кўриниш: фақат ўз махсус ставкаси (бошқа ҳамкорларники йўқ)', () => {
  const r = P.commissionRatesOf({ ...RATES(), partners: { 998913000001: 500, 998913000009: 100 } });
  const v = P.partnerRatesView(r, '998913000001');
  assert.strictEqual(v.partnerBps, 500);
  assert.strictEqual(JSON.stringify(v).includes('998913000009'), false);
  assert.strictEqual(P.partnerRatesView(r, '998913000002').partnerBps, null);
});

check('P13 деҳқон офертаси профили: фермер/деҳқон хўжалиги → деҳқон, бошқаси → қайта сотувчи', () => {
  assert.strictEqual(P.farmerProfileView({ legalStatus: 'farm' }).sellerType, '');
  assert.strictEqual(P.farmerProfileView({ legalStatus: 'dehqon' }).sellerType, '');
  assert.strictEqual(P.farmerProfileView({ legalStatus: 'legal_entity' }).sellerType, 'wholesaler');
});

const failed = results.filter((x) => !x).length;
console.log(`\n${results.length - failed} passed, ${failed} failed`);
process.exit(failed ? 1 : 0);
