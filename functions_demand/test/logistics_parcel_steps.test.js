/**
 * Посилка қадамлари (эга 2026-12-17, CONFIRMED) — FakeFirestore (қатъий транзакция: ёзувдан кейин
 * ўқиш — хато).
 *
 *   node functions_demand/test/logistics_parcel_steps.test.js
 *
 * Қулфланади:
 *   1) хабарлар: жўнатувчи ВА боғланган қабул қилувчи — курьер бириктирилди / олди / кейинги
 *      курьерга топширди / етказилди (нақдда ҳам); матнда исм, машина, рақам; телефон ЙЎҚ; 3 тил
 *      (uz_Latn янги алифбо); ҳар ҳодиса БИР марта (қайта чақирув — такрорсиз); биринчи уриниш
 *      йиқилса — такрорий чақирув ёзади; қабул қилувчи AVA'да йўқ — фақат жўнатувчи, ҳеч нарса бузилмайди.
 */
const assert = require('assert');
const api = require('../api/logistics');
const parcelNotify = require('../notify/parcel_notify');
const tariffCore = require('../core/tariff');
const config = require('../core/config');
const L = require('../core/logistics');
const {
  OWNER, K1, F1, NOW, ctx, makeDb, seed, orderPayload, deps, fund, PHOTO, photoFor, legOf,
} = require('./helpers/logistics_harness');

let passed = 0;
const tests = [];
function ok(name, fn) { tests.push({ name, fn }); }

const RCPT = '998905556677'; // orderPayload қабул қилувчиси
const ADMIN_U = '998909990000'; // harness seed: role admin
const COURIER_USER = {
  accountId: `acc${K1}`, name: 'Алишер 90 123 45 67', carModel: 'Cobalt', carColor: 'оқ', carPlate: '01 A 123 BC',
};

function fresh(extra) {
  const db = makeDb(seed(extra)); config.clearCache(); tariffCore.clearCache();
  return db;
}
const create = (db, over = {}) => api.makeCreateLogisticsOrder(deps(db))(orderPayload(over), ctx(OWNER));
const accept = (db, legId, p, now) => api.makeAcceptLeg(deps(db, now))({ legId }, ctx(p));
const steps = (db) => Object.fromEntries(Object.entries(db.dump('admin_news') || {})
  .filter(([k]) => k.startsWith(parcelNotify.NEWS_PREFIX)));
const reason = (code) => (e) => (e.details || {}).reason === code;
/**
 * Хабар матнларида телефонга ўхшаш 7+ рақам фақат `allowed` (курьер телефони, `phoneText` шакли, эга
 * 2026-12-17) — бошқа ҳеч қандай рақам йўқ (сервер берган кузатув рақами `AVA-…` бундан мустасно).
 */
function assertNoPhoneInTexts(n, label, allowed = []) {
  const texts = [n.title, n.body, ...Object.values(n.i18n || {}).flatMap((x) => [x.title, x.body])];
  for (const t of texts) {
    let s = String(t).replace(new RegExp(L.TRACKING_RE.source.replace(/^\^|\$$/g, ''), 'g'), '');
    for (const a of allowed) s = s.split(a).join('');
    assert.ok(!/\d(?:[\s\-().]*\d){6,}/.test(s), `${label}: telefonga o'xshash raqam: «${t}»`);
  }
}
/** Курьер телефони хабар матнида (`+998 90 222 00 02` — илова `formatPhoneForCallHint` шакли). */
const PH_K1 = '+998 90 222 00 02';
const PH_F1 = '+998 90 444 00 04';

const CHAIN_CFG = {
  enabled: true,
  matchingEnabled: true,
  pushEnabled: false,
  logistics: {
    stage: 'public',
    chainMode: 'assemble_all',
    chainAssemblyHours: 48,
    transferPoints: { regions: { toshkent_shahri: { districtId: 'yunusobod', addressText: 'Yunusobod bekat' } } },
  },
};
const CHAIN_DEST = { regionId: 'toshkent_shahri', districtId: 'chilonzor', lat: 41.28, lng: 69.2, addressText: 'Chilonzor 9' };
const CHAIN_PARCELS = [{ actualWeightG: 5000, lengthCm: 50, widthCm: 40, heightCm: 40, declaredValue: 150000 }];
/** Учинчи курьер (K1 билан бир хил ҳуқуқ: Гурлан, «Туман» + тасдиқланган «Вилоят»). */
const K3 = '998906660303';
function k3Docs() {
  return {
    [`users/${K3}`]: { accountId: `acc${K3}`, name: 'Bekzod', carModel: 'Damas', carColor: 'oq', carPlate: '90 C 321 AB' },
    [`provider_capabilities/acc${K3}`]: {
      identity: { accountId: `acc${K3}`, primaryUid: K3 },
      courier: {
        active: true, regionIds: ['xorazm'], districtIds: ['gurlan'], acceptsParcels: true, scopes: ['district', 'region'],
      },
      status: { courier: 'approved' },
      review: { courierScopes: { region: { status: 'approved' } } },
    },
  };
}
function chainFresh(extra = {}) {
  return fresh({ 'module_config/logistics_all': CHAIN_CFG, 'geo_districts/yunusobod': { regionId: 'toshkent_shahri' }, ...extra });
}
async function newChain(db) {
  const r = await create(db, { destination: CHAIN_DEST, parcels: CHAIN_PARCELS });
  const sid = r.shipmentIds[0];
  return { sid, legIds: legOf(db, sid) };
}
const release = (db, legId, p, now) => api.makeReleaseLogisticsLeg(deps(db, now))({ legId }, ctx(p));

/** Битта LEG (Gurlan → Gurlan), тўланган; қайтаради {sid, legId, sec}. */
async function oneLeg(db, over = {}) {
  const r = await create(db, over);
  const sid = r.shipmentIds[0];
  const legId = legOf(db, sid)[0];
  await fund(db, sid);
  return { r, sid, legId };
}

// ═══════════════════════════════════════════════════════════════════════
// 1) ХАБАРЛАР
// ═══════════════════════════════════════════════════════════════════════
ok('хабар: бириктирилди → олди → етказилди; жўнатувчи + қабул қилувчи, ўз тилида, исм/машина/рақам/курьер телефони (бошқа рақамсиз); такрорсиз', async () => {
  const db = fresh({
    [`users/${RCPT}`]: { name: 'Olim', appLang: 'ru' },
    [`users/${OWNER}`]: { regionId: 'xorazm', districtId: 'gurlan', appLang: 'uz_Latn' },
    [`users/${K1}`]: COURIER_USER,
  });
  const d = deps(db);
  const { sid, legId } = await oneLeg(db);
  await accept(db, legId, K1);
  const a = `parcelStep_${sid}_${legId}_assigned_r0_`;
  let s = steps(db);
  assert.deepStrictEqual(Object.keys(s).sort(), [`${a}${OWNER}`, `${a}${RCPT}`].sort());
  const nO = s[`${a}${OWNER}`];
  const nR = s[`${a}${RCPT}`];
  assert.strictEqual(nO.title, 'Kuryer biriktirildi', 'jo\'natuvchi tili — uz_Latn');
  assert.strictEqual(nR.title, 'Курьер назначен', 'qabul qiluvchi tili — ru');
  assert.strictEqual(nO.body, `Posilka ${db.dump('shipments')[sid].trackingNumber} uçun kuryer topildi: Алишер, Cobalt оқ, 01 A 123 BC, tel. ${PH_K1}.`);
  assert.deepStrictEqual(Object.keys(nO.i18n).sort(), ['ru', 'uz_Cyrl', 'uz_Latn']);
  assert.ok(nO.i18n.uz_Cyrl.body.includes(`учун курьер топилди: Алишер, Cobalt оқ, 01 A 123 BC, тел. ${PH_K1}.`), nO.i18n.uz_Cyrl.body);
  assert.ok(nR.body.endsWith(`найден курьер: Алишер, Cobalt оқ, 01 A 123 BC, тел. ${PH_K1}.`), nR.body);
  assert.ok(!/ch|sh|o'|oʻ/.test(nO.i18n.uz_Latn.title + nO.i18n.uz_Latn.body), 'uz_Latn — yangi alifbo');
  for (const [k, v] of [['targetUserId', OWNER], ['audience', 'user'], ['source', 'logistics'], ['dataType', 'logistics_courier_assigned'], ['shipmentId', sid], ['category', 'info']]) {
    assert.strictEqual(nO[k], v, k);
  }
  assert.strictEqual(nO.pushDirect, undefined, 'push — onAdminNewsCreate (bir marta, faqat onCreate)');
  for (const [k, n] of Object.entries(s)) {
    // Исмдаги «90 123 45 67» тозаланган; матнда фақат курьернинг ўз телефони (сервер ID'сидан).
    assertNoPhoneInTexts(n, k, [PH_K1]);
    for (const l of ['uz_Cyrl', 'uz_Latn', 'ru']) assert.ok(n.i18n[l].body.includes(PH_K1), `${k}/${l}: kuryer telefoni`);
    for (const p of [OWNER, RCPT, OWNER.slice(3), RCPT.slice(3), '90 123 45 67']) {
      assert.ok(!JSON.stringify({ t: n.title, b: n.body, i: n.i18n }).includes(p), `${k}: telefon ${p}`);
    }
  }

  const sec = await api.makeGetShipmentSecrets(d)({ shipmentId: sid }, ctx(OWNER));
  await api.makeScanHandover(d)({ legId, code: sec.handoverCode, photoUrls: PHOTO }, ctx(K1));
  const p = `parcelStep_${sid}_${legId}_pickup_`;
  s = steps(db);
  assert.strictEqual(s[`${p}${OWNER}`].dataType, 'logistics_picked_up');
  assert.strictEqual(s[`${p}${RCPT}`].title, 'Курьер забрал посылку');
  const createdAt = s[`${p}${OWNER}`].createdAt;
  // Қайта чақирув (тармоқ узилди — илова қайта юборди): idempotent, янги хабар йўқ.
  const again = await api.makeScanHandover(deps(db, new Date(NOW.getTime() + 60000)))({ legId, code: sec.handoverCode, photoUrls: PHOTO }, ctx(K1));
  assert.strictEqual(again.idempotent, true);
  assert.strictEqual(Object.keys(steps(db)).length, 4);
  assert.strictEqual(new Date(steps(db)[`${p}${OWNER}`].createdAt).getTime(), new Date(createdAt).getTime());

  await api.makeConfirmDelivery(d)({ legId, deliveryCode: sec.deliveryCode, photoUrls: PHOTO }, ctx(K1));
  const dv = `parcelStep_${sid}_${legId}_delivery_`;
  s = steps(db);
  assert.strictEqual(s[`${dv}${OWNER}`].title, 'Posilka yetkazildi');
  assert.ok(s[`${dv}${OWNER}`].body.includes(`qabul qiluvçiga topşirildi. Kuryer: Алишер, Cobalt оқ, 01 A 123 BC, tel. ${PH_K1}.`));
  assert.strictEqual(s[`${dv}${RCPT}`].title, 'Посылка вручена');
  assert.ok(s[`${dv}${RCPT}`].body.includes('вручена вам'));
  assert.strictEqual(s[`${dv}${RCPT}`].dataType, 'logistics_delivered');
  const c2 = await api.makeConfirmDelivery(d)({ legId, deliveryCode: sec.deliveryCode, photoUrls: PHOTO }, ctx(K1));
  assert.strictEqual(c2.idempotent, true);
  assert.strictEqual(Object.keys(steps(db)).length, 6, '3 hodisa × 2 kishi — takrorsiz');
});

ok('хабар: қабул қилувчи AVA\'да йўқ — фақат жўнатувчи; курьер профили бўш — фақат телефони; оқим бузилмайди', async () => {
  const db = fresh();
  const d = deps(db);
  const { sid, legId } = await oneLeg(db);
  await accept(db, legId, K1);
  const sec = await api.makeGetShipmentSecrets(d)({ shipmentId: sid }, ctx(OWNER));
  await api.makeScanHandover(d)({ legId, code: sec.handoverCode, photoUrls: PHOTO }, ctx(K1));
  const c = await api.makeConfirmDelivery(d)({ legId, deliveryCode: sec.deliveryCode, photoUrls: PHOTO }, ctx(K1));
  assert.strictEqual(c.shipmentStatus, 'delivered');
  const s = steps(db);
  assert.deepStrictEqual(Object.values(s).map((n) => n.targetUserId), [OWNER, OWNER, OWNER]);
  const n = s[`parcelStep_${sid}_${legId}_assigned_r0_${OWNER}`];
  assert.strictEqual(n.title, 'Курьер бириктирилди', 'appLang yo\'q — uz_Cyrl');
  assert.ok(n.body.endsWith(`учун курьер топилди: тел. ${PH_K1}.`), n.body);
  // Чегара: курьер маълумоти ҳам, телефони ҳам йўқ — «маълумоти кўрсатилмаган» (3 тил).
  assert.strictEqual(parcelNotify.courierText('uz_Cyrl', { name: '', carModel: '', carPlate: '', phone: '' }), 'маълумоти кўрсатилмаган');
  assert.strictEqual(parcelNotify.courierText('ru', null), 'данные не указаны');
});

ok('хабар: биринчи уриниш йиқилди → callable муваффақиятли; такрорий чақирув хабарни ёзади (бир марта)', async () => {
  const db = fresh({ [`users/${RCPT}`]: { name: 'Olim' } });
  const d = deps(db);
  const { sid, legId } = await oneLeg(db);
  await accept(db, legId, K1);
  const sec = await api.makeGetShipmentSecrets(d)({ shipmentId: sid }, ctx(OWNER));
  const realBatch = db.batch.bind(db);
  let broken = true;
  db.batch = () => {
    const b = realBatch();
    const commit = b.commit.bind(b);
    b.commit = async () => { if (broken) throw new Error('UNAVAILABLE: tarmoq'); return commit(); };
    return b;
  };
  const origErr = console.error; console.error = () => {};
  try {
    const r1 = await api.makeScanHandover(d)({ legId, code: sec.handoverCode, photoUrls: PHOTO }, ctx(K1));
    assert.strictEqual(r1.idempotent, false, 'custody yozildi');
  } finally { console.error = origErr; }
  assert.strictEqual(steps(db)[`parcelStep_${sid}_${legId}_pickup_${OWNER}`], undefined);
  broken = false;
  // Бегона қайта чақирса — хабар ёзилмайди (фақат ҳодисани ёзган курьер).
  await api.makeScanHandover(d)({ legId, code: sec.handoverCode, photoUrls: photoFor(F1) }, ctx(F1));
  assert.strictEqual(steps(db)[`parcelStep_${sid}_${legId}_pickup_${OWNER}`], undefined);
  await api.makeScanHandover(d)({ legId, code: sec.handoverCode, photoUrls: PHOTO }, ctx(K1));
  assert.ok(steps(db)[`parcelStep_${sid}_${legId}_pickup_${OWNER}`]);
  assert.ok(steps(db)[`parcelStep_${sid}_${legId}_pickup_${RCPT}`]);
  await api.makeScanHandover(d)({ legId, code: sec.handoverCode, photoUrls: PHOTO }, ctx(K1));
  assert.strictEqual(Object.keys(steps(db)).filter((k) => k.includes('_pickup_')).length, 2);
});

ok('хабар: НАҚД (Улгуржи) — етказилди сотувчига ва харидорга; курьер ўзига хабар олмайди', async () => {
  const db = fresh();
  const SELLER = OWNER;
  const BUYER = RCPT;
  const ORIGIN = { regionId: 'xorazm', districtId: 'gurlan', lat: 41.84, lng: 60.39, addressText: 'Gurlan, Markaz 1' };
  const DEST = { regionId: 'xorazm', districtId: 'gurlan', lat: 41.85, lng: 60.40, addressText: 'Gurlan, Xaridor' };
  const rq = await api.quoteParcelForPoints(db, ORIGIN, DEST, { actualWeightG: 5000, declaredValue: 150000 }, { dimsOptional: true });
  const r = await api.createShipmentInternal(deps(db), {
    idempotencyKey: 'wholesale_ship_WO1',
    ownerId: SELLER,
    recipientId: BUYER,
    recipient: { name: 'Xaridor' },
    origin: rq.origin,
    destination: rq.destination,
    parcel: { actualWeightG: 5000, lengthCm: null, widthCm: null, heightCm: null, declaredValue: 150000, description: 'Un', fragile: false },
    priceSnapshot: rq.quote,
    pricedAt: NOW,
    source: 'wholesale',
    extra: { wholesaleOrderId: 'WO1' },
    deliveryPaymentMethod: 'cash',
  });
  const sid = r.shipmentId;
  const legId = db.dump('shipments')[sid].legIds[0];
  await api.openCashShipment(deps(db), sid);
  await accept(db, legId, K1);
  const secret = db.docs.get(`shipments/${sid}/private/secrets`).qrSecret;
  const d = deps(db);
  await api.makeScanHandover(d)({ legId, code: L.handoverCodeFor(sid, secret), photoUrls: PHOTO }, ctx(K1));
  const c = await api.makeConfirmDelivery(d)({
    legId, deliveryCode: L.deliveryCodeFor(sid, secret), photoUrls: PHOTO, cashCollected: true,
  }, ctx(K1));
  assert.ok(c.cashCollected > 0);
  const s = steps(db);
  const dv = `parcelStep_${sid}_${legId}_delivery_`;
  assert.strictEqual(s[`${dv}${SELLER}`].dataType, 'logistics_delivered');
  assert.strictEqual(s[`${dv}${SELLER}`].title, 'Посилка етказилди');
  assert.strictEqual(s[`${dv}${BUYER}`].title, 'Посилка топширилди');
  assert.ok(!Object.values(s).some((n) => n.targetUserId === K1), 'kuryerga o\'zi haqida xabar yo\'q');
  assert.strictEqual(Object.keys(s).length, 6);
});

ok('хабар: занжир (3 бўлак) — ҳар курьер бириктирилиши «N-курьер»; топшириш — кейинги курьер; ўша курьер ўзидан-ўзига — хабарсиз', async () => {
  const db = fresh({
    'module_config/logistics_all': CHAIN_CFG,
    'geo_districts/yunusobod': { regionId: 'toshkent_shahri' },
    [`users/${RCPT}`]: { name: 'Olim' },
    [`users/${F1}`]: { accountId: `acc${F1}`, name: 'Farrux', carModel: 'Isuzu', carPlate: '90 B 777 CA' },
  });
  const r = await create(db, {
    destination: { regionId: 'toshkent_shahri', districtId: 'chilonzor', lat: 41.28, lng: 69.2, addressText: 'Chilonzor 9' },
    parcels: [{ actualWeightG: 5000, lengthCm: 50, widthCm: 40, heightCm: 40, declaredValue: 150000 }],
  });
  const sid = r.shipmentIds[0];
  const legIds = legOf(db, sid);
  await fund(db, sid);
  await accept(db, legIds[1], F1);
  await accept(db, legIds[2], F1);
  await accept(db, legIds[0], K1);
  let s = steps(db);
  assert.strictEqual(Object.keys(s).filter((k) => k.includes('_assigned_r0_')).length, 6, '3 kuryer × 2 kishi');
  const a2 = s[`parcelStep_${sid}_${legIds[1]}_assigned_r0_${OWNER}`];
  assert.ok(a2.body.includes(`учун 2-курьер топилди: Farrux, Isuzu, 90 B 777 CA, тел. ${PH_F1}.`), a2.body);
  assert.ok(a2.i18n.ru.body.includes('найден курьер №2'));
  const secret = db.docs.get(`shipments/${sid}/private/secrets`).qrSecret;
  const d = deps(db);
  const scan = api.makeScanHandover(d);
  await scan({ legId: legIds[0], code: L.handoverCodeFor(sid, secret), photoUrls: PHOTO }, ctx(K1));
  await scan({ legId: legIds[1], code: L.handoverCodeFor(sid, secret), photoUrls: photoFor(F1) }, ctx(F1));
  s = steps(db);
  assert.strictEqual(s[`parcelStep_${sid}_${legIds[0]}_pickup_${OWNER}`].dataType, 'logistics_picked_up');
  const h = s[`parcelStep_${sid}_${legIds[1]}_pickup_${RCPT}`];
  assert.strictEqual(h.dataType, 'logistics_handed_over');
  assert.ok(h.body.includes(`: 2-курьер посилкани олди — Farrux, Isuzu, 90 B 777 CA, тел. ${PH_F1}.`), h.body);
  // Ҳар хабарда фақат ўша қадам курьерининг телефони (бошқа курьер/тарафлар рақами йўқ).
  assertNoPhoneInTexts(h, 'handed_over', [PH_F1]);
  assertNoPhoneInTexts(s[`parcelStep_${sid}_${legIds[0]}_pickup_${OWNER}`], 'pickup', [PH_K1]);
  assert.ok(!JSON.stringify(h.i18n).includes(PH_K1), 'oldingi kuryer telefoni yo\'q');
  // LEG-3 ҳам F1 — ўзидан-ўзига (selfTransfer): курьер алмашмади, хабар йўқ.
  await scan({ legId: legIds[2], selfTransfer: true }, ctx(F1));
  assert.strictEqual(steps(db)[`parcelStep_${sid}_${legIds[2]}_pickup_${OWNER}`], undefined);
});

// ═══════════════════════════════════════════════════════════════════════
// 2) «ҚАЙТА ТОПШИРАМАН» (releaseLogisticsLeg)
// ═══════════════════════════════════════════════════════════════════════
ok('қайта топшириш (кетма-кет): олишдан олдин — LEG қайта очилади, излар тозаланади, жазо йўқ, хабар; такрор — idempotent; янги курьер олади', async () => {
  const db = fresh({ [`users/${RCPT}`]: { name: 'Olim' }, ...k3Docs() });
  const { sid, legId } = await oneLeg(db);
  await accept(db, legId, K1);
  await assert.rejects(() => release(db, legId, K3), (e) => e.code === 'permission-denied' && reason('not_assigned')(e), 'boshqa kuryer — rad');
  await assert.rejects(() => api.makeReleaseLogisticsLeg(deps(db))({ legId }, {}), (e) => e.code === 'unauthenticated');
  await assert.rejects(() => release(db, '', K1), (e) => e.code === 'invalid-argument');
  const r = await release(db, legId, K1);
  assert.deepStrictEqual([r.ok, r.idempotent, r.mode, r.shipmentId], [true, false, 'reopen', sid]);
  const leg = db.dump('demands')[legId];
  assert.strictEqual(leg.status, 'active');
  assert.strictEqual(leg.assignment.providerId, null);
  assert.strictEqual(leg.reopenCount, 1);
  assert.strictEqual(leg.reopenReason, 'courier_release');
  assert.ok(!JSON.stringify(leg).includes(K1), 'LEG hujjatida (jo\'natuvchi o\'qiydi) qaytargan kuryer telefoni qolmaydi');
  const ship = db.dump('shipments')[sid];
  assert.ok(!(ship.assignedProviderIds || []).includes(K1));
  assert.strictEqual((ship.legAssignments || {})[legId], undefined);
  assert.strictEqual(db.dump('demand_matches')[`${legId}_${K1}`].contactUnlocked, null, 'kuryer kontakti yopildi');
  const audit = db.dump('logistics_audit')[`leg_release_${legId}_1`];
  assert.deepStrictEqual([audit.kind, audit.mode, audit.by, audit.byRole, audit.legIndex], ['leg_release', 'reopen', K1, 'courier', 0]);
  assert.deepStrictEqual(db.dump('trust_events'), {}, 'jarima yo\'q (trust hodisasi yozilmaydi)');
  const ch = steps(db);
  const nO = ch[`parcelStep_${sid}_${legId}_changing_r1_${OWNER}`];
  assert.strictEqual(nO.title, 'Курьер алмашмоқда');
  assert.ok(nO.body.endsWith('курьер алмашмоқда, янги курьер қидирилмоқда.'));
  assert.strictEqual(nO.dataType, 'logistics_courier_changing');
  assert.ok(ch[`parcelStep_${sid}_${legId}_changing_r1_${RCPT}`]);
  assert.strictEqual(db.dump('demand_matches')[`${legId}_${K3}`].status, 'new', 'mavjud matcher — boshqa kuryerlarga qayta');
  // Такрор (тармоқ) — idempotent: иккинчи аудит/хабар йўқ.
  const again = await release(db, legId, K1, new Date(NOW.getTime() + 5000));
  assert.deepStrictEqual([again.ok, again.idempotent, again.mode], [true, true, 'reopen']);
  assert.strictEqual(Object.keys(db.dump('logistics_audit')).filter((k) => k.startsWith('leg_release_')).length, 1);
  assert.strictEqual(Object.keys(steps(db)).filter((k) => k.includes('_changing_')).length, 2);
  // Янги курьер олади → «Курьер бириктирилди» (янги калит r1).
  await accept(db, legId, K3);
  assert.strictEqual(db.dump('demands')[legId].assignment.providerId, K3);
  const n3 = steps(db)[`parcelStep_${sid}_${legId}_assigned_r1_${OWNER}`];
  assert.ok(n3.body.includes('Bekzod, Damas oq, 90 C 321 AB'), n3.body);
  // Эски курьернинг такрори — ҳали ҳам idempotent; K3 ни бўшатмайди.
  assert.strictEqual((await release(db, legId, K1)).idempotent, true);
  assert.strictEqual(db.dump('demands')[legId].assignment.providerId, K3);
});

ok('қайта топшириш: посилкани олгач — РАД (leg_picked_up), ҳеч нарса ўзгармайди', async () => {
  const db = fresh();
  const d = deps(db);
  const { sid, legId } = await oneLeg(db);
  await accept(db, legId, K1);
  const sec = await api.makeGetShipmentSecrets(d)({ shipmentId: sid }, ctx(OWNER));
  await api.makeScanHandover(d)({ legId, code: sec.handoverCode, photoUrls: PHOTO }, ctx(K1));
  const before = JSON.stringify(db.dump('demands')[legId]);
  await assert.rejects(() => release(db, legId, K1), (e) => e.code === 'failed-precondition' && reason('leg_picked_up')(e));
  assert.strictEqual(JSON.stringify(db.dump('demands')[legId]), before);
  assert.strictEqual(Object.keys(db.dump('logistics_audit') || {}).filter((k) => k.startsWith('leg_release_')).length, 0);
  await api.makeConfirmDelivery(d)({ legId, deliveryCode: sec.deliveryCode, photoUrls: PHOTO }, ctx(K1));
  await assert.rejects(() => release(db, legId, K1), reason('leg_picked_up'), 'yetkazilgach ham rad');
});

ok('қайта топшириш (ҚУЛФЛАНГАН занжир): админ мантиқи билан айни — қулф сақланади, қўшни контакт тозаланади; янги курьер олгач занжир тўлиқ', async () => {
  const db = chainFresh({ [`users/${RCPT}`]: { name: 'Olim' }, ...k3Docs() });
  const { sid, legIds } = await newChain(db);
  await fund(db, sid);
  await accept(db, legIds[1], F1);
  await accept(db, legIds[2], F1);
  await accept(db, legIds[0], K1);
  assert.strictEqual(db.dump('shipments')[sid].chain.state, 'locked');
  assert.strictEqual(db.dump('demand_matches')[`${legIds[1]}_${F1}`].contactUnlocked.ownerPhone, K1);
  const r = await release(db, legIds[0], K1);
  assert.deepStrictEqual([r.idempotent, r.mode], [false, 'chain_locked']);
  const leg = db.dump('demands')[legIds[0]];
  assert.deepStrictEqual([leg.status, leg.assignment.providerId, leg.reopenReason, leg.reopenCount], ['active', null, 'courier_release', 1]);
  assert.ok(leg.chainReopenedAt, 'qulf holatida faqat shu LEG olinadi');
  const ship = db.dump('shipments')[sid];
  assert.deepStrictEqual([ship.chain.state, ship.chain.claimed], ['locked', 2]);
  assert.ok(!ship.assignedProviderIds.includes(K1));
  assert.strictEqual(db.dump('demand_matches')[`${legIds[1]}_${F1}`].contactUnlocked.ownerPhone, null, 'qo\'shnida qaytargan kuryer telefoni qolmaydi');
  assert.strictEqual(db.dump('demand_matches')[`${legIds[0]}_${K1}`].contactUnlocked, null);
  const audit = db.dump('logistics_audit')[`leg_release_${legIds[0]}_1`];
  assert.deepStrictEqual([audit.mode, audit.by, audit.droppedProviderId, audit.legIndex], ['chain_locked', K1, K1, 0]);
  assert.ok(steps(db)[`parcelStep_${sid}_${legIds[0]}_changing_r1_${OWNER}`]);
  // Қайтарган курьер энди олиб кетолмайди; янги курьер олади → занжир тўлиқ, контактлар янгиланади.
  const sec = await api.makeGetShipmentSecrets(deps(db))({ shipmentId: sid }, ctx(OWNER));
  await assert.rejects(() => api.makeScanHandover(deps(db))({ legId: legIds[0], code: sec.handoverCode, photoUrls: PHOTO }, ctx(K1)),
    reason('not_assigned'));
  const acc = await accept(db, legIds[0], K3);
  assert.deepStrictEqual(acc.chain, { state: 'locked', claimed: 3, legCount: 3 });
  assert.strictEqual(db.dump('demand_matches')[`${legIds[1]}_${F1}`].contactUnlocked.ownerPhone, K3);
  assert.strictEqual(db.dump('demand_matches')[`${legIds[0]}_${K3}`].contactUnlocked.ownerPhone, OWNER, 'LEG-1 olish — jo\'natuvchi (avvalgidek)');
  assert.ok(steps(db)[`parcelStep_${sid}_${legIds[0]}_assigned_r1_${RCPT}`].body.includes('1-курьер'));
});

ok('қайта топшириш (йиғилаётган занжир): `reopen`, claimed камаяди, жазо йўқ; админ мантиқи ўзгармаган (audit chain_reopen_)', async () => {
  const db = chainFresh();
  const { sid, legIds } = await newChain(db);
  await fund(db, sid);
  await accept(db, legIds[0], K1);
  assert.strictEqual(db.dump('shipments')[sid].chain.claimed, 1);
  const r = await release(db, legIds[0], K1);
  assert.strictEqual(r.mode, 'reopen');
  assert.strictEqual(db.dump('shipments')[sid].chain.claimed, 0);
  assert.strictEqual(db.dump('shipments')[sid].chain.state, 'assembling');
  assert.deepStrictEqual(db.dump('trust_events'), {});
  // Админ йўли (умумий ядро) — ўша натижа шакли.
  await accept(db, legIds[0], K1);
  await accept(db, legIds[1], F1);
  await accept(db, legIds[2], F1);
  const ar = await api.makeAdminReopenChainLeg(deps(db))({ shipmentId: sid, legId: legIds[1], reason: 'kuryer kasal' }, ctx('998909990000'));
  assert.deepStrictEqual([ar.idempotent, ar.claimed], [false, 2]);
  const aa = db.dump('logistics_audit')[`chain_reopen_${legIds[1]}_1`];
  assert.deepStrictEqual(Object.keys(aa).sort(), ['at', 'by', 'droppedProviderId', 'kind', 'legId', 'legIndex', 'reason', 'shipmentId']);
  assert.strictEqual(db.dump('demand_matches')[`${legIds[1]}_${F1}`].status, 'new', 'qayta matching (F1 hali mos)');
});

// ═══════════════════════════════════════════════════════════════════════
// 2b) АДМИН курьерни олиб ташлади (adminReopenChainLeg) — «курьер алмашмоқда» (эга 2026-12-17)
// ═══════════════════════════════════════════════════════════════════════
const adminReopen = (db, sid, legId, now) => api.makeAdminReopenChainLeg(deps(db, now))(
  { shipmentId: sid, legId, reason: 'kuryer kasal' }, ctx(ADMIN_U));
const changingOf = (db, sid, legId) => Object.entries(steps(db))
  .filter(([k]) => k.startsWith(`parcelStep_${sid}_${legId}_changing_`));

/** Қулфланган занжир: LEG-2 ва LEG-3 — F1, LEG-1 — K1. */
async function lockedChain(db) {
  const { sid, legIds } = await newChain(db);
  await fund(db, sid);
  await accept(db, legIds[1], F1);
  await accept(db, legIds[2], F1);
  await accept(db, legIds[0], K1);
  assert.strictEqual(db.dump('shipments')[sid].chain.state, 'locked');
  return { sid, legIds };
}

ok('админ қайта очди: жўнатувчи + қабул қилувчига «курьер алмашмоқда» (ўз тилида), олиб ташланган курьерга эмас; такрор — хабарсиз; яна олинса ва яна очилса — янги ҳодиса (r2)', async () => {
  const db = chainFresh({ [`users/${RCPT}`]: { name: 'Olim', appLang: 'ru' } });
  const { sid, legIds } = await lockedChain(db);
  const r = await adminReopen(db, sid, legIds[1]);
  assert.deepStrictEqual([r.ok, r.idempotent, r.claimed], [true, false, 2]);
  const ch = Object.fromEntries(changingOf(db, sid, legIds[1]));
  const key = `parcelStep_${sid}_${legIds[1]}_changing_r1_`;
  assert.deepStrictEqual(Object.keys(ch).sort(), [`${key}${OWNER}`, `${key}${RCPT}`].sort());
  const nO = ch[`${key}${OWNER}`];
  assert.strictEqual(nO.title, 'Курьер алмашмоқда');
  assert.strictEqual(nO.body, `Посилка ${db.dump('shipments')[sid].trackingNumber}: курьер алмашмоқда, янги курьер қидирилмоқда.`);
  assert.deepStrictEqual([nO.dataType, nO.targetUserId, nO.source, nO.audience], ['logistics_courier_changing', OWNER, 'logistics', 'user']);
  assert.strictEqual(ch[`${key}${RCPT}`].title, 'Курьер меняется', 'qabul qiluvchi tili — ru');
  assert.ok(!Object.values(steps(db)).some((n) => n.targetUserId === F1 && n.dataType === 'logistics_courier_changing'), 'olib tashlangan kuryerga emas');
  for (const n of Object.values(ch)) {
    assertNoPhoneInTexts(n, 'changing');
    for (const p of [F1, F1.slice(3), OWNER, RCPT]) assert.ok(!JSON.stringify(n.i18n).includes(p), `telefon ${p}`);
  }
  // Админ такрор босди — idempotent, иккинчи хабар йўқ.
  const again = await adminReopen(db, sid, legIds[1], new Date(NOW.getTime() + 5000));
  assert.strictEqual(again.idempotent, true);
  assert.strictEqual(changingOf(db, sid, legIds[1]).length, 2);
  // Ўша курьер (F1) қайта олди, админ яна олиб ташлади — бу ЯНГИ ҳодиса: r2, яна бир марта.
  await accept(db, legIds[1], F1);
  assert.strictEqual(db.dump('demands')[legIds[1]].assignment.providerId, F1);
  await adminReopen(db, sid, legIds[1]);
  await adminReopen(db, sid, legIds[1]);
  const all = changingOf(db, sid, legIds[1]).map(([k]) => k);
  assert.strictEqual(all.length, 4);
  assert.ok(all.includes(`parcelStep_${sid}_${legIds[1]}_changing_r2_${OWNER}`));
  assert.ok(all.includes(`parcelStep_${sid}_${legIds[1]}_changing_r2_${RCPT}`));
});

ok('админ қайта очиш РАД этилди (йиғилаётган занжир / посилка олинган / админ эмас) — хабар йўқ; қабул қилувчи боғланмаган — фақат жўнатувчи', async () => {
  const db = chainFresh();
  const { sid, legIds } = await newChain(db);
  await fund(db, sid);
  await accept(db, legIds[0], K1);
  await assert.rejects(() => adminReopen(db, sid, legIds[0]), reason(L.CHAIN_ERROR.NOT_LOCKED));
  await accept(db, legIds[1], F1);
  await accept(db, legIds[2], F1);
  const secret = db.docs.get(`shipments/${sid}/private/secrets`).qrSecret;
  await api.makeScanHandover(deps(db))({ legId: legIds[0], code: L.handoverCodeFor(sid, secret), photoUrls: PHOTO }, ctx(K1));
  await assert.rejects(() => adminReopen(db, sid, legIds[0]), reason('leg_not_reopenable'), 'posilka kuryerda — rad');
  await assert.rejects(() => api.makeAdminReopenChainLeg(deps(db))({ shipmentId: sid, legId: legIds[1], reason: 'xxx' }, ctx(OWNER)),
    (e) => e.code === 'permission-denied', 'admin emas');
  assert.deepStrictEqual(changingOf(db, sid, legIds[0]), []);
  assert.deepStrictEqual(changingOf(db, sid, legIds[1]), []);
  // Чегара: қабул қилувчи AVA'да йўқ (боғланмаган) — фақат жўнатувчи, оқим бузилмайди.
  const r = await adminReopen(db, sid, legIds[2]);
  assert.strictEqual(r.idempotent, false);
  assert.deepStrictEqual(changingOf(db, sid, legIds[2]).map(([, n]) => n.targetUserId), [OWNER]);
});

ok('админ қайта очиш: хабар ёзиш йиқилди → қайта очиш бажарилди; админ такрор босса — хабар БИР марта ёзилади', async () => {
  const db = chainFresh({ [`users/${RCPT}`]: { name: 'Olim' } });
  const { sid, legIds } = await lockedChain(db);
  const realBatch = db.batch.bind(db);
  let broken = true;
  db.batch = () => {
    const b = realBatch();
    const commit = b.commit.bind(b);
    b.commit = async () => { if (broken) throw new Error('UNAVAILABLE: tarmoq'); return commit(); };
    return b;
  };
  const origErr = console.error; console.error = () => {};
  try {
    const r1 = await adminReopen(db, sid, legIds[1]);
    assert.strictEqual(r1.idempotent, false);
  } finally { console.error = origErr; }
  assert.strictEqual(db.dump('demands')[legIds[1]].status, 'active', 'qayta ochish bajarildi');
  assert.deepStrictEqual(changingOf(db, sid, legIds[1]), []);
  broken = false;
  assert.strictEqual((await adminReopen(db, sid, legIds[1])).idempotent, true);
  assert.strictEqual(changingOf(db, sid, legIds[1]).length, 2);
  await adminReopen(db, sid, legIds[1]);
  assert.strictEqual(changingOf(db, sid, legIds[1]).length, 2, 'takrorsiz');
});

// ═══════════════════════════════════════════════════════════════════════
// 2c) МАШИНА МАНБАИ — курьер профили `courier_documents/{uid12}` (эга 2026-12-17)
// ═══════════════════════════════════════════════════════════════════════
const K1_DOCS = {
  vehicleType: 'car', carModel: 'Nexia 3', carPlate: '40 A 555 AA', driverLicenseNo: 'AB 7654321', updatedAt: NOW,
};

ok('машина: курьер профили (courier_documents) users машинасидан УСТУН — хабар ва кузатувда; ранг аралаштирилмайди; гувоҳнома рақами чиқмайди', async () => {
  const db = fresh({
    [`users/${RCPT}`]: { name: 'Olim' },
    [`users/${K1}`]: COURIER_USER,
    [`courier_documents/${K1}`]: K1_DOCS,
  });
  const { sid, legId } = await oneLeg(db);
  await accept(db, legId, K1);
  const n = steps(db)[`parcelStep_${sid}_${legId}_assigned_r0_${OWNER}`];
  assert.ok(n.body.includes('учун курьер топилди: Алишер, Nexia 3, 40 A 555 AA'), n.body);
  assert.ok(!/Cobalt|оқ|01 A 123 BC/.test(JSON.stringify(n.i18n)), 'users mashinasi aralashmaydi');
  const t = await api.makeGetShipmentTracking(deps(db))({ shipmentId: sid }, ctx(OWNER));
  const c = t.legs[0].courier;
  assert.deepStrictEqual([c.name, c.vehicleType, c.carModel, c.carColor, c.carPlate], ['Алишер', 'car', 'Nexia 3', '', '40 A 555 AA']);
  for (const json of [JSON.stringify(t), JSON.stringify(steps(db))]) {
    assert.ok(!json.includes('7654321') && !json.includes('driverLicenseNo'), 'guvohnoma chiqmaydi');
  }
});

ok('машина: профилда машина майдонлари йўқ (фақат гувоҳнома) ёки ҳужжат йўқ — users машинаси; профилда фақат vehicleType — users\'га ўтилмайди', async () => {
  const db = makeDb({
    [`users/${K1}`]: COURIER_USER,
    [`courier_documents/${K1}`]: { driverLicenseNo: 'AB 7654321', carModel: '  ', updatedAt: NOW },
    [`users/${F1}`]: { name: 'Farrux', carModel: 'Isuzu', carPlate: '90 B 777 CA' },
    [`users/${K3}`]: { name: 'Bekzod', carModel: 'Damas', carColor: 'oq', carPlate: '90 C 321 AB' },
    [`courier_documents/${K3}`]: { vehicleType: 'bike' },
  });
  assert.deepStrictEqual(await parcelNotify.courierPublicOf(db, K1), {
    name: 'Алишер', vehicleType: '', carModel: 'Cobalt', carColor: 'оқ', carPlate: '01 A 123 BC',
  }, 'faqat guvohnoma — users fallback');
  assert.deepStrictEqual(await parcelNotify.courierPublicOf(db, F1), {
    name: 'Farrux', vehicleType: '', carModel: 'Isuzu', carColor: '', carPlate: '90 B 777 CA',
  }, 'hujjat yo\'q — users fallback');
  assert.deepStrictEqual(await parcelNotify.courierPublicOf(db, K3), {
    name: 'Bekzod', vehicleType: 'bike', carModel: '', carColor: '', carPlate: '',
  }, 'profil bo\'sh emas — users mashinasi olinmaydi');
});

ok('машина (чегара): 9 хонали ID → 12 хонали профил калити; users йўқ, профил бор — исмсиз машина; профилдаги телефон тозаланади; ҳеч нарса йўқ — бўш', async () => {
  const db = makeDb({
    [`courier_documents/${K1}`]: { vehicleType: 'car', carModel: 'Gentra +998 90 123 45 67', carPlate: '40A555AA 901234567' },
  });
  assert.deepStrictEqual(await parcelNotify.courierPublicOf(db, K1.slice(3)), {
    name: '', vehicleType: 'car', carModel: 'Gentra', carColor: '', carPlate: '40A555AA',
  });
  const empty = {
    name: '', vehicleType: '', carModel: '', carColor: '', carPlate: '',
  };
  assert.deepStrictEqual(await parcelNotify.courierPublicOf(db, F1), empty);
  assert.deepStrictEqual(await parcelNotify.courierPublicOf(db, ''), empty);
  assert.deepStrictEqual(await parcelNotify.courierPublicOf(db, 'abc'), empty);
  assert.strictEqual(parcelNotify.courierText('uz_Cyrl', await parcelNotify.courierPublicOf(db, K1)), 'Gentra, 40A555AA');
});

// ═══════════════════════════════════════════════════════════════════════
// 3) КУЗАТУВ ЗАНЖИРИ ВА КУРЬЕР ТЕЛЕФОНИ (эга 2026-12-17: «телефон кўрсатилади»)
// ═══════════════════════════════════════════════════════════════════════
/** console.log'ни ушлаб, чақирув логларини қайтаради (логда рақам йўқлигини текшириш учун). */
async function withLogs(fn) {
  const out = [];
  const orig = console.log;
  console.log = (...a) => { out.push(a.map(String).join(' ')); };
  try { return { result: await fn(), logs: out.join('\n') }; } finally { console.log = orig; }
}

ok('кузатув: getShipmentTracking (жўнатувчи/қабул қилувчи/админ) ва listIncomingParcels({shipmentId}).legs — тартиб, қадам, исм/машина/рақам, вақт, LEG курьери ТЕЛЕФОНИ', async () => {
  const db = chainFresh({
    [`users/${RCPT}`]: { name: 'Olim' },
    [`users/${K1}`]: COURIER_USER,
    [`users/${F1}`]: { accountId: `acc${F1}`, name: 'Farrux', carModel: 'Isuzu', carPlate: '90 B 777 CA' },
  });
  const { sid, legIds } = await newChain(db);
  const track = (who) => api.makeGetShipmentTracking(deps(db))({ shipmentId: sid }, ctx(who));
  let t = await track(OWNER);
  assert.deepStrictEqual(t.legs.map((l) => [l.step, l.phone]), [['waiting', null], ['waiting', null], ['waiting', null]], 'to\'lovgacha — draft, kuryer yo\'q');
  await fund(db, sid);
  await accept(db, legIds[1], F1);
  t = await track(OWNER);
  assert.deepStrictEqual(t.legs.map((l) => [l.legIndex, l.step, l.canCall, l.phone]),
    [[0, 'searching', false, null], [1, 'assigned', true, F1], [2, 'searching', false, null]]);
  assert.deepStrictEqual(t.legs[1].courier, {
    name: 'Farrux', vehicleType: '', carModel: 'Isuzu', carColor: '', carPlate: '90 B 777 CA',
  });
  assert.strictEqual(t.legs[1].assignedAt, NOW.toISOString());
  assert.strictEqual(t.legs[0].courier, null);
  await accept(db, legIds[2], F1);
  await accept(db, legIds[0], K1);
  const secret = db.docs.get(`shipments/${sid}/private/secrets`).qrSecret;
  const scan = api.makeScanHandover(deps(db));
  await scan({ legId: legIds[0], code: L.handoverCodeFor(sid, secret), photoUrls: PHOTO }, ctx(K1));
  await scan({ legId: legIds[1], code: L.handoverCodeFor(sid, secret), photoUrls: photoFor(F1) }, ctx(F1));
  const { result, logs } = await withLogs(() => track(OWNER));
  t = result;
  assert.deepStrictEqual([t.shipmentId, t.status, t.legCount, t.trackingNumber], [sid, 'in_transit', 3, db.dump('shipments')[sid].trackingNumber]);
  // Телефон — ҳар LEG'нинг ЎЗ курьери; топширган (done) LEG курьери ҳам кўринади (кунлик чегара йўқ).
  assert.deepStrictEqual(t.legs.map((l) => [l.step, l.canCall, l.isLast, l.phone]),
    [['done', false, false, K1], ['picked_up', true, false, F1], ['assigned', true, true, F1]]);
  assert.strictEqual(t.legs[0].courier.name, 'Алишер', 'ismdagi telefonga o\'xshash qism tozalangan');
  assert.ok(t.legs[0].completedAt && t.legs[0].pickedUpAt, 'topshirish va olish vaqti');
  for (const p of [K1, F1, K1.slice(3), F1.slice(3), OWNER]) assert.ok(!logs.includes(p), `logda telefon ${p}`);
  // Қабул қилувчи ва админ — ўша маълумот (телефон билан).
  const tr = await track(RCPT);
  assert.deepStrictEqual(tr.legs, t.legs);
  assert.deepStrictEqual((await track(ADMIN_U)).legs.map((l) => l.phone), [K1, F1, F1]);
  // Қабул қилувчи экрани: битта посилка режимида `legs` (телефон билан) — АЙНИ шакл; рўйхат режимида — йўқ.
  const one = await withLogs(() => api.makeListIncomingParcels(deps(db))({ shipmentId: sid }, ctx(RCPT)));
  assert.deepStrictEqual(one.result.parcels[0].legs, t.legs);
  for (const p of [K1, F1, K1.slice(3), F1.slice(3)]) assert.ok(!one.logs.includes(p), `logda telefon ${p}`);
  const all = await api.makeListIncomingParcels(deps(db))({}, ctx(RCPT));
  assert.strictEqual(all.parcels[0].legs, undefined);
  for (const p of [K1, F1, K1.slice(3), F1.slice(3)]) assert.ok(!JSON.stringify(all).includes(p), `ro'yxat rejimida telefon ${p}`);
  // Жўнатувчи/қабул қилувчи рақамлари жавобда йўқ — фақат курьерларники.
  for (const json of [JSON.stringify(t), JSON.stringify(one.result)]) {
    for (const p of [OWNER, RCPT, OWNER.slice(3), RCPT.slice(3)]) assert.ok(!json.includes(p), `telefon ${p}`);
  }
});

ok('кузатув телефони РАД: бегона, курьер (ўзи ҳам), кирмаган, боғланмаган қабул қилувчи, бошқа одамнинг посилкаси — рақам берилмайди', async () => {
  const db = fresh();
  const { sid, legId } = await oneLeg(db);
  await accept(db, legId, K1);
  const track = (who, id = sid) => api.makeGetShipmentTracking(deps(db))({ shipmentId: id }, ctx(who));
  for (const who of ['998907770007', K1, F1, RCPT]) {
    await assert.rejects(() => track(who), (e) => e.code === 'permission-denied', `rad: ${who}`);
  }
  await assert.rejects(() => api.makeGetShipmentTracking(deps(db))({ shipmentId: sid }, {}), (e) => e.code === 'unauthenticated');
  await assert.rejects(() => track(OWNER, 'nope'), (e) => e.code === 'not-found');
  await assert.rejects(() => track(OWNER, ''), (e) => e.code === 'invalid-argument');
  await assert.rejects(() => api.makeListIncomingParcels(deps(db))({ shipmentId: sid }, ctx('998907770007')),
    (e) => e.code === 'permission-denied', 'begona — listIncomingParcels ham rad');
  // Алоҳида «Қўнғироқ» callable'и олиб ташланган (7-банд: рақам ЯГОНА йўлдан).
  assert.strictEqual(api.makeGetParcelCourierPhone, undefined);
  const indexSrc = require('fs').readFileSync(require('path').join(__dirname, '..', 'index.js'), 'utf8');
  assert.ok(!/exports\.getParcelCourierPhone\b/.test(indexSrc), 'index.js eksporti yo\'q');
});

ok('кузатув телефони (чегара): «Қайта топшираман»дан кейин — рақам йўқ (null), янги курьер олса — янги рақам; рухсатсиз шакл (`shipmentChainView` опциясиз) — `phone` калити умуман йўқ', async () => {
  const db = fresh({ [`users/${RCPT}`]: { name: 'Olim' }, ...k3Docs() });
  const { sid, legId } = await oneLeg(db);
  const track = (who) => api.makeGetShipmentTracking(deps(db))({ shipmentId: sid }, ctx(who));
  assert.strictEqual((await track(OWNER)).legs[0].phone, null, 'kuryer hali yo\'q');
  await accept(db, legId, K1);
  assert.strictEqual((await track(RCPT)).legs[0].phone, K1);
  await release(db, legId, K1);
  const afterRelease = await track(OWNER);
  assert.deepStrictEqual([afterRelease.legs[0].phone, afterRelease.legs[0].courier, afterRelease.legs[0].step], [null, null, 'searching']);
  assert.ok(!JSON.stringify(afterRelease).includes(K1), 'qaytargan kuryer telefoni qolmaydi');
  await accept(db, legId, K3);
  assert.strictEqual((await track(OWNER)).legs[0].phone, K3);
  const raw = await api.shipmentChainView(db, db.dump('shipments')[sid]);
  assert.ok(!('phone' in raw[0]), 'opsiyasiz — phone kaliti yo\'q');
  assert.ok(!JSON.stringify(raw).includes(K3));
  const withPhone = await api.shipmentChainView(db, db.dump('shipments')[sid], { withCourierPhone: true });
  assert.strictEqual(withPhone[0].phone, K3);
});

ok('хабар телефони: `phoneText` — илова `formatPhoneForCallHint` шакли; 9 хонали → канон; нотўғри ID — бўш; «курьер алмашмоқда»да рақам йўқ', async () => {
  assert.strictEqual(parcelNotify.phoneText(K1), PH_K1);
  assert.strictEqual(parcelNotify.phoneText(K1.slice(3)), PH_K1);
  assert.strictEqual(parcelNotify.phoneText('+998 (90) 222-00-02'), PH_K1);
  for (const bad of ['', null, undefined, '12345', '997902220002', '9989022200021']) assert.strictEqual(parcelNotify.phoneText(bad), '', String(bad));
  const db = makeDb({ [`users/${K1}`]: COURIER_USER });
  await parcelNotify.notifyParcelStep(db, {
    event: 'courier_changing', idKey: 'x_r1', shipmentId: 'S1', ownerId: OWNER, recipientId: RCPT, courierId: null, trackingNumber: 'AVA-1', now: NOW,
  });
  await parcelNotify.notifyParcelStep(db, {
    event: 'assigned', idKey: 'x_a0', shipmentId: 'S1', ownerId: OWNER, recipientId: RCPT, courierId: K1, trackingNumber: 'AVA-1', now: NOW,
  });
  const news = db.dump('admin_news');
  const ch = news[parcelNotify.newsIdFor('x_r1', OWNER)];
  assertNoPhoneInTexts(ch, 'changing');
  const as = news[parcelNotify.newsIdFor('x_a0', RCPT)];
  assert.strictEqual(as.i18n.uz_Cyrl.body, `Посилка AVA-1 учун курьер топилди: Алишер, Cobalt оқ, 01 A 123 BC, тел. ${PH_K1}.`);
  assert.strictEqual(as.i18n.uz_Latn.body, `Posilka AVA-1 uçun kuryer topildi: Алишер, Cobalt оқ, 01 A 123 BC, tel. ${PH_K1}.`);
  assert.strictEqual(as.i18n.ru.body, `Для посылки AVA-1 найден курьер: Алишер, Cobalt оқ, 01 A 123 BC, тел. ${PH_K1}.`);
  assert.ok(!Object.keys(news).some((k) => k.endsWith(`_${K1}`)), 'kuryerning o\'ziga xabar yo\'q');
});

ok('parcel_notify: телефон тозалагич давлат рақамига тегмайди; номаълум калит/ҳодиса — хато', async () => {
  assert.strictEqual(parcelNotify.noPhone('Ali +998 (90) 123-45-67 aka', 60), 'Ali aka');
  assert.strictEqual(parcelNotify.noPhone('01 A 123 BC', 20), '01 A 123 BC');
  assert.strictEqual(parcelNotify.noPhone('01 123 ABC', 20), '01 123 ABC');
  assert.strictEqual(parcelNotify.noPhone('901234567', 20), '');
  assert.strictEqual(parcelNotify.whoText('ru', 0, 1), 'курьер');
  assert.strictEqual(parcelNotify.whoText('uz_Latn', 2, 3), '3-kuryer');
  assert.throws(() => parcelNotify.render('nope', 'ru', {}));
  await assert.rejects(() => parcelNotify.notifyParcelStep(makeDb({}), { event: 'nope' }));
  // Учала калит учала тилда ва бир хил ўринбосарлар билан.
  for (const [key, byLang] of Object.entries(parcelNotify.MESSAGES)) {
    assert.deepStrictEqual(Object.keys(byLang).sort(), ['ru', 'uz_Cyrl', 'uz_Latn'], key);
    const ph = (s) => (s.match(/\{\w+\}/g) || []).sort().join();
    assert.strictEqual(ph(byLang.uz_Latn.body), ph(byLang.uz_Cyrl.body), key);
    assert.strictEqual(ph(byLang.ru.body), ph(byLang.uz_Cyrl.body), key);
    assert.ok(!/ch|sh|o'|oʻ/.test(byLang.uz_Latn.title + byLang.uz_Latn.body), `${key}: uz_Latn yangi alifbo`);
  }
});

(async () => {
  for (const t of tests) {
    try {
      await t.fn();
      passed += 1;
      console.log(`  ok  ${t.name}`);
    } catch (e) {
      console.error(`  XATO ${t.name}\n${e.stack}`);
      process.exitCode = 1;
    }
  }
  console.log(`\n${passed} test o'tdi.`);
})();
