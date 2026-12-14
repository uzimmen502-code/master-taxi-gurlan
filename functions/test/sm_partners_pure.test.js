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
  legalStatus: 'farm', stir: '305123456', companyName: 'Олтин Шоли ф/х', ownerName: 'Алиев Вали', regionId: 'xorazm', districtId: 'gurlan',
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

check('P6 ҳолат: йўқ → none; фаол+жорий оферта → active; эски оферта → ҳам active (эга 2026-12-08); тўхтатилган → suspended', () => {
  const acc = { offerVersion: P.PARTNER_OFFER_VERSION };
  assert.strictEqual(P.partnerAccessState(null), 'none');
  assert.strictEqual(P.partnerAccessState({ status: 'active', acceptance: acc }), 'active');
  assert.strictEqual(P.partnerAccessState({ status: 'active', acceptance: { offerVersion: 'partner-offer-v0' } }), 'active');
  assert.strictEqual(P.partnerAccessState({ status: 'suspended', acceptance: acc }), 'suspended');
  assert.strictEqual(P.partnerActive({ status: 'suspended', acceptance: acc }), false);
});

check('P6b оферта бир марта (эга 2026-12-08): исталган версия етарли, янги версия — фақат хабар; қабул йўқ/бўш — тўсилади', () => {
  const old = { status: 'active', acceptance: { offerVersion: 'partner-offer-v0' } };
  const cur = { status: 'active', acceptance: { offerVersion: P.PARTNER_OFFER_VERSION } };
  assert.deepStrictEqual([P.partnerActive(old), P.newerOfferAvailable(old)], [true, true]);
  assert.deepStrictEqual([P.partnerActive(cur), P.newerOfferAvailable(cur)], [true, false]);
  for (const bad of [{ status: 'active' }, { status: 'active', acceptance: {} }, { status: 'active', acceptance: { offerVersion: '' } }, { status: 'active', acceptance: { offerVersion: 1 } }]) {
    assert.deepStrictEqual([P.partnerActive(bad), P.partnerAccessState(bad), P.newerOfferAvailable(bad)], [false, 'offer_update', false], JSON.stringify(bad));
  }
  assert.strictEqual(P.newerOfferAvailable(null), false);
  assert.strictEqual(P.partnerActive({ status: 'left', acceptance: { offerVersion: 'partner-offer-v0' } }), false, 'тугатган — сотмайди');
});

check('P7 оферта матни 3 тилда, бандлар сони бир хил; ADANA номи бор', () => {
  const t = P.PARTNER_OFFER_TEXT;
  assert.ok(t.uz_Cyrl.length >= 5);
  assert.strictEqual(t.uz_Latn.length, t.uz_Cyrl.length);
  assert.strictEqual(t.ru.length, t.uz_Cyrl.length);
  assert.ok(t.uz_Cyrl[0].includes('ADANA'));
});

check('P7b оферта v2 (эга 2026-12-14, нарх воситалари 6-савол): 10-банд 3 тилда — нарх бошқа вилоятларда кўрсатилиши, исмсиз, текширув', () => {
  const t = P.PARTNER_OFFER_TEXT;
  assert.strictEqual(P.PARTNER_OFFER_VERSION, 'partner-offer-v2');
  // Кириш + 1–10 бандлар; аввалги бандлар ўз ўрнида (рақамлар кетма-кет — банд тушиб қолмаган, такрорланмаган).
  for (const lang of ['uz_Cyrl', 'uz_Latn', 'ru']) {
    assert.strictEqual(t[lang].length, 11, lang);
    t[lang].slice(1).forEach((line, i) => assert.ok(line.startsWith(`${i + 1}. `), `${lang} ${i + 1}`));
  }
  assert.strictEqual(t.uz_Cyrl[10], '10. Сиз белгилаган нарх AVA нарх воситаларида (масалан, «Вилоятларда нарх», «Бугун арзонлашди») бошқа вилоятлар фойдаланувчиларига ҳам кўрсатилиши мумкин. Бунда номингиз, телефонингиз ва манзилингиз кўрсатилмайди. Одатдагидан кескин паст нарх текширувга тушиши мумкин.');
  assert.strictEqual(t.uz_Latn[10], '10. Siz belgilagan narx AVA narx vositalarida (masalan, «Viloyatlarda narx», «Bugun arzonlaşdi») boşqa viloyatlar foydalanuvçilariga ham körsatilişi mumkin. Bunda nomingiz, telefoningiz va manzilingiz körsatilmaydi. Odatdagidan keskin past narx tekşiruvga tuşişi mumkin.');
  assert.strictEqual(t.ru[10], '10. Установленная вами цена может показываться в ценовых инструментах AVA (например, «Цены по областям», «Сегодня подешевело») пользователям других областей. Ваше имя, телефон и адрес при этом не показываются. Резко заниженная цена может быть отправлена на проверку.');
  // Лотин матнида кирилл ҳарфи йўқ (аралаш ёзув бўлмасин).
  assert.deepStrictEqual(t.uz_Latn.filter((x) => /[\u0400-\u04FF]/.test(x)), []);
  // v1 ни қабул қилган ҳамкор тўсилмайди — фақат «янги оферта» хабари (эга 2026-12-08).
  const v1 = { status: 'active', acceptance: { offerVersion: 'partner-offer-v1' } };
  assert.deepStrictEqual([P.partnerActive(v1), P.partnerAccessState(v1), P.newerOfferAvailable(v1)], [true, 'active', true]);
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

const LINES = [
  { productId: 'ps_a_1', partnerKey: 'ka' }, { productId: 'ps_a_2', partnerKey: 'ka' }, { productId: 'ps_b_1', partnerKey: 'kb' },
];
const PROFILES = {
  ka: { companyName: 'Ферма А', address: 'Навбаҳор МФЙ, 5-уй', districtId: 'gurlan', lat: 41.84, lng: 60.39, phone: '998913000001' },
  kb: { companyName: 'Дўкон Б' }, // манзилсиз эски сотувчи
};

check('P14 бўлаклар: ҳар ҳамкорга ўз маҳсулотлари; олиш нуқтаси манзили борларга; манзилсиз — pickupMissing; телефон ёзилмайди', () => {
  const r = P.buildPartnerParts({ partnerLines: LINES, profiles: PROFILES });
  assert.deepStrictEqual(r.smPartnerKeys, ['ka', 'kb']);
  assert.deepStrictEqual(r.smParts.map((p) => [p.partnerKey, p.productIds, p.ready, p.pickupMissing]), [['ka', ['ps_a_1', 'ps_a_2'], false, false], ['kb', ['ps_b_1'], false, true]]);
  assert.deepStrictEqual(r.smPickups.map((p) => [p.partnerKey, p.label, p.itemsCount]), [['ka', 'Ферма А', 2]]);
  assert.strictEqual(JSON.stringify(r).includes('998913000001'), false, '40-банд');
  assert.strictEqual(r.smPartsReady, 0);
});

check('P15 мавжуд деҳқон олиш нуқтаси сақланади (такрор қўшилмайди), маҳсулот сони қўшилади', () => {
  const r = P.buildPartnerParts({ partnerLines: LINES, profiles: PROFILES, existingPickups: [{ partnerKey: 'ka', label: 'Деҳқон', address: 'Омбор', lat: 41.85, lng: 60.4 }] });
  assert.deepStrictEqual(r.smPickups.map((p) => [p.label, p.itemsCount]), [['Деҳқон', 2]]);
});

const ORDER = (x = {}) => ({ status: 'new', smParts: [{ partnerKey: 'ka', productIds: ['ps_a_1'], ready: false }, { partnerKey: 'kb', productIds: ['ps_b_1'], ready: false }], items: [], ...x });

check('P16 «Тайёр»: биринчиси → accepted; иккинчиси (ҳаммаси) → ready (авто); такрор — already; бегона/ҳолат — рад', () => {
  const a = P.planPartReady(ORDER(), 'ka', 1000);
  assert.deepStrictEqual([a.ok, a.nextStatus, a.readyCount, a.parts[0].readyAtMs], [true, 'accepted', 1, 1000]);
  const b = P.planPartReady(ORDER({ status: 'accepted', smParts: a.parts }), 'kb', 2000);
  assert.deepStrictEqual([b.nextStatus, b.readyCount, b.allReady], ['ready', 2, true]);
  assert.strictEqual(P.planPartReady(ORDER({ smParts: a.parts }), 'ka', 3000).already, true);
  assert.deepStrictEqual(P.planPartReady(ORDER(), 'kx', 1).code, 'ORDER_NOT_FOUND');
  for (const s of ['ready', 'in_delivery', 'delivered', 'rejected', 'cancelled']) assert.strictEqual(P.planPartReady(ORDER({ status: s }), 'ka', 1).code, 'ORDER_STATE_LOCKED', s);
});

check('P17 ягона ҳамкор — дарҳол ready; тортиш кутилса — авто ready ЙЎҚ (accepted); олинган маҳсулот бўлаги кутилмайди', () => {
  assert.strictEqual(P.planPartReady({ status: 'new', smParts: [{ partnerKey: 'ka', productIds: ['x'] }] }, 'ka', 1).nextStatus, 'ready');
  assert.strictEqual(P.planPartReady({ status: 'new', smWeighPending: true, smParts: [{ partnerKey: 'ka', productIds: ['x'] }] }, 'ka', 1).nextStatus, 'accepted');
  const r = P.planPartReady(ORDER({ items: [{ productId: 'ps_b_1', removed: true }] }), 'ka', 1);
  assert.strictEqual(r.nextStatus, 'ready', 'Б нинг ягона маҳсулоти олинган');
});

check('P18 ҳамкорга кўриниш: фақат ўз қаторлари, харидор телефони/манзили йўқ', () => {
  const od = { ...ORDER(), userPhone: '998912000001', address: 'Мустақиллик 12', items: [{ productId: 'ps_a_1', name: 'Гуруч', qty: 5, unit: 'кг' }, { productId: 'ps_b_1', name: 'Совун', qty: 1 }] };
  const v = P.partnerOrderView('ord_ABCDEF123', od, 'ka', () => 5);
  assert.deepStrictEqual([v.no, v.lines.length, v.lines[0].name, v.ready, v.partsTotal], ['DEF123', 1, 'Гуруч', false, 2]);
  assert.strictEqual(JSON.stringify(v).includes('998912000001') || JSON.stringify(v).includes('Мустақиллик'), false);
  assert.strictEqual(P.partnerOrderView('o', od, 'kx', () => 0), null);
});

check('P19 авто/мануал: сукут — авто; мануалда ҳаммаси тайёр — ready ЭМАС, needsDispatcher', () => {
  assert.deepStrictEqual(P.partnerFlowOf(null), { autoReady: true, lowStockPct: 20, version: 0 });
  assert.deepStrictEqual(P.partnerFlowOf({ autoReady: false, version: 3, lowStockPct: 30 }), { autoReady: false, lowStockPct: 30, version: 3 });
  assert.strictEqual(P.partnerFlowOf({ autoReady: 'false' }).autoReady, true, 'фақат аниқ false ўчиради');
  const one = { status: 'new', smParts: [{ partnerKey: 'ka', productIds: ['x'] }] };
  const m = P.planPartReady(one, 'ka', 1, { autoReady: false });
  assert.deepStrictEqual([m.nextStatus, m.allReady, m.needsDispatcher], ['accepted', true, true]);
  const a = P.planPartReady(one, 'ka', 1, { autoReady: true });
  assert.deepStrictEqual([a.nextStatus, a.needsDispatcher], ['ready', false]);
});

check('P20 ўз қатори: етишмовчилик кутилса — LINE_SHORTAGE_PENDING; тортилмаган — WEIGHTS_REQUIRED; тортилгач — ready; кўринишда энг кўп вазн', () => {
  const base = { status: 'new', weighHoldBps: 1000, smParts: [{ partnerKey: 'ka', productIds: ['w1'] }] };
  assert.strictEqual(P.planPartReady({ ...base, items: [{ productId: 'w1', shortage: { state: 'pending' } }] }, 'ka', 1).code, 'LINE_SHORTAGE_PENDING');
  assert.strictEqual(P.planPartReady({ ...base, items: [{ productId: 'w1', weighed: true, qty: 1 }] }, 'ka', 1).code, 'WEIGHTS_REQUIRED');
  assert.strictEqual(P.planPartReady({ ...base, items: [{ productId: 'w1', weighed: true, qty: 1, actualQty: 0.9 }] }, 'ka', 1).nextStatus, 'ready');
  assert.strictEqual(P.planPartReady({ ...base, smShortagePending: true, items: [] }, 'ka', 1).nextStatus, 'accepted', 'бошқа қаторда етишмовчилик — авто йўқ');
  const v = P.partnerOrderView('o1', { ...base, items: [{ productId: 'w1', name: 'Картошка', weighed: true, qty: 2, qtyStep: 0.5 }] }, 'ka', () => 0);
  assert.deepStrictEqual([v.lines[0].maxQty, v.lines[0].actualQty, v.lines[0].shortage], [2.2, null, null]);
});

check('P21 қолдиқ ўзгариши: 20 % чегарадан пастга ўтди — lowStock (бир марта); 0 — outOfStock; 0 → бор — backInStock; намуна/тўхтатилган — йўқ', () => {
  const p = { smGroupId: 'rice', smPartnerKey: 'ka', smStatus: 'active', smStockBase: 100 };
  assert.strictEqual(P.stockTransition({ ...p, stock: 30 }, { ...p, stock: 20 }).lowStock, true, 'чегара (=20) — киради');
  assert.strictEqual(P.stockTransition({ ...p, stock: 20 }, { ...p, stock: 15 }).lowStock, false, 'аллақачон пастда — такрорламайди');
  assert.strictEqual(P.stockTransition({ ...p, stock: 30 }, { ...p, stock: 15, smLowStockAlerted: true }).lowStock, false);
  assert.strictEqual(P.stockTransition({ ...p, stock: 30 }, { ...p, stock: 25 }).lowStock, false, '25 % — ҳали эмас');
  assert.strictEqual(P.stockTransition({ ...p, stock: 60 }, { ...p, stock: 40 }, 50).lowStock, true, 'админ фоизи');
  assert.strictEqual(P.stockTransition({ ...p, stock: 2 }, { ...p, stock: 0, smStatus: 'out_of_stock' }).outOfStock, true);
  assert.strictEqual(P.stockTransition({ ...p, stock: 0, smStatus: 'out_of_stock' }, { ...p, stock: 50 }).backInStock, true);
  assert.strictEqual(P.stockTransition({ ...p, stock: 0 }, { ...p, stock: 50, smStatus: 'hidden' }).backInStock, false);
  assert.strictEqual(P.stockTransition({ ...p, stock: 0 }, { ...p, stock: 50, smSample: true }).backInStock, false);
  assert.deepStrictEqual(P.stockTransition({ ...p, stock: 30 }, { ...p, stock: 30 }), { backInStock: false, lowStock: false, outOfStock: false });
  assert.strictEqual(P.partnerFlowOf({ lowStockPct: 0 }).lowStockPct, 20, 'нотўғри фоиз — сукут');
});

const failed = results.filter((x) => !x).length;
console.log(`\n${results.length - failed} passed, ${failed} failed`);
process.exit(failed ? 1 : 0);
