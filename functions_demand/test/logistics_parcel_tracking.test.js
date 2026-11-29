/**
 * Posilka: qabul qiluvchini bog'lash, kuzatuv, eslatmalar, jo'natuvchi nuqtasi va kuryerga
 * oldindan marshrut (ega 2026-11-29) — FakeFirestore.
 *
 *   node functions_demand/test/logistics_parcel_tracking.test.js
 *
 * Ega so'zlari:
 *   1) «почта жўнатувчининг ўзи қўяди» + «ихтиёрий»;
 *   2) «Агар қабул қилувчи рўйхатдан ўтса, курьернинг ҳаракатини кузатиши мумкин. Бу ҳақда
 *      жўнатувчига АВАдан хабар-эслатма борсин»;
 *   3) «Жўнатувчи ўзининг ҳам жойлашув нуқтасини қўйса, тизим курьерга олдиндан жўнатма
 *      қаердан ва қаергача эканлигини кўрсатиб турсин».
 * Qulflanadi:
 *   - bog'lash: buyurtma paytida (users/{tel} bor) va LAZY (keyin ro'yxatdan o'tsa) —
 *     FAQAT `private/recipient_link`; shipment hujjatida telefon/`recipientId` YO'Q
 *   - jo'natuvchi eslatmasi: bitta neytral matn (ro'yxatdan o'tgan-o'tmaganiga qarab farqsiz),
 *     3 til (uz_Latn yangi alifbo), takrorsiz; javobda `recipientRegistered` YO'Q
 *   - qabul qiluvchi xabari: to'lovdan keyin, faqat bog'langanga, takrorsiz
 *   - listIncomingParcels: telefon yo'q; kuryer joyi FAQAT oxirgi LEG posilkani olganda va
 *     presence yangi bo'lsa; begona/jo'natuvchi — bo'sh; shipmentId rejimi
 *   - jo'natuvchi nuqtasi: yopiq qatlam, validatsiya, LEG-1 pickupLat
 *   - kuryerga oldindan marshrut: ketma-ket — faqat LEG-1; zanjir — qulfda hammaga, qulfgacha yo'q
 *   - getShipmentPins: jo'natuvchi/admin — ikkala; qabul qiluvchi — faqat o'ziniki; kuryer/begona — rad
 */
const assert = require('assert');
const api = require('../api/logistics');
const tariffCore = require('../core/tariff');
const config = require('../core/config');
const {
  OWNER, K1, F1, ADMIN, NOW, ctx, makeDb, seed, orderPayload, deps, fund, PHOTO, legOf,
} = require('./helpers/logistics_harness');

let passed = 0;
const tests = [];
function ok(name, fn) { tests.push({ name, fn }); }

const RCPT = '998905556677'; // orderPayload qabul qiluvchisi
const STRANGER = '998907770007';
const R_PIN = { lat: 41.8561234567, lng: 60.3912345678 };
const S_PIN = { lat: 41.8411, lng: 60.3855, accuracy: 12 };

function fresh(extra) {
  const db = makeDb(seed(extra)); config.clearCache(); tariffCore.clearCache();
  return db;
}
const registered = (extra = {}) => ({ [`users/${RCPT}`]: { name: 'Olim' }, ...extra });
const create = (db, over = {}, who = OWNER) => api.makeCreateLogisticsOrder(deps(db))(orderPayload(over), ctx(who));
const linkOf = (db, sid) => db.docs.get(`shipments/${sid}/private/recipient_link`);
const news = (db, id) => (db.dump('admin_news') || {})[id];
const list = (db, who, data = {}, now) => api.makeListIncomingParcels(deps(db, now))(data, ctx(who));

// ═══════════════════════════════════════════════════════════════════════
ok('bog\'lash (buyurtma paytida): ro\'yxatdan o\'tgan → private/recipient_link; shipment\'da telefon yo\'q; javobda flag yo\'q', async () => {
  const db = fresh(registered());
  const r = await create(db);
  const sid = r.shipmentIds[0];
  const link = linkOf(db, sid);
  assert.strictEqual(link.recipientId, RCPT);
  assert.strictEqual(link.via, 'order');
  const ship = db.dump('shipments')[sid];
  assert.strictEqual(ship.recipientId, undefined, 'shipment hujjatini kuryerlar o\'qiydi — recipientId u yerda YO\'Q');
  assert.ok(!JSON.stringify(ship).includes(RCPT), 'shipment hujjatida qabul qiluvchi telefoni yo\'q');
  assert.strictEqual(r.recipientRegistered, undefined, 'ro\'yxatdan o\'tganlik jo\'natuvchiga oshkor qilinmaydi');
  const leg = db.dump('demands')[ship.legIds[0]];
  assert.ok(!JSON.stringify(leg).includes(RCPT), 'LEG hujjatida telefon yo\'q');
});

ok('bog\'lash: ro\'yxatdan o\'tmagan / 9 xonali eski users hujjati / o\'zi o\'ziga', async () => {
  const db = fresh();
  const a = await create(db);
  assert.strictEqual(linkOf(db, a.shipmentIds[0]), undefined, 'users yo\'q → bog\'lanmaydi');
  // Eski 9 xonali hujjat ham tan olinadi (candidateIdsFor); yoziladigan ID — kanon 12 xonali.
  const db2 = fresh({ [`users/${RCPT.slice(3)}`]: { name: 'Eski' } });
  const b = await create(db2);
  assert.strictEqual(linkOf(db2, b.shipmentIds[0]).recipientId, RCPT);
  assert.strictEqual(await api.registeredUserIdOf(db2, OWNER, OWNER), null, 'jo\'natuvchining o\'zi — bog\'lanmaydi');
});

ok('jo\'natuvchi eslatmasi: bitta neytral matn (farqsiz), 3 til, uz_Latn yangi alifbo, takrorsiz', async () => {
  const dbReg = fresh(registered());
  const dbNo = fresh();
  const a = await create(dbReg);
  const b = await create(dbNo);
  const na = news(dbReg, `parcelTrackHint_${a.orderId}`);
  const nb = news(dbNo, `parcelTrackHint_${b.orderId}`);
  assert.ok(na && nb);
  const strip = (n) => JSON.stringify({ ...n.i18n, t: null }).replace(/\([^)]*\)/g, '');
  assert.strictEqual(strip(na), strip(nb), 'ro\'yxatdan o\'tgan/o\'tmagan — AYNI matn (tracking raqamisiz)');
  assert.strictEqual(na.targetUserId, OWNER);
  assert.strictEqual(na.audience, 'user');
  assert.strictEqual(na.dataType, 'logistics_recipient_tracking_hint');
  assert.deepStrictEqual(Object.keys(na.i18n).sort(), ['ru', 'uz_Cyrl', 'uz_Latn']);
  assert.ok(/[çşöğ]/i.test(na.i18n.uz_Latn.body), 'uz_Latn — yangi alifbo (Ç Ş Ö Ğ)');
  assert.ok(!/ch|sh|o'|oʻ/.test(na.i18n.uz_Latn.body), 'eski digraf yo\'q');
  assert.ok(na.i18n.uz_Cyrl.body.includes('рўйхатдан ўтган бўлса'));
  assert.ok(!JSON.stringify(na).includes(RCPT), 'eslatmada qabul qiluvchi telefoni yo\'q');
  // Qayta urinish (o'sha clientRequestId) — dublikat, yangi xabar yo'q.
  const again = await create(dbReg);
  assert.strictEqual(again.duplicate, true);
  assert.strictEqual(Object.keys(dbReg.dump('admin_news')).filter((k) => k.startsWith('parcelTrackHint_')).length, 1);
});

ok('qabul qiluvchi xabari: to\'lovdan keyin, faqat bog\'langanga, jo\'natuvchi ismi bilan, telefonsiz, takrorsiz', async () => {
  const db = fresh(registered({ [`users/${OWNER}`]: { regionId: 'xorazm', districtId: 'gurlan', name: 'Botir' } }));
  const r = await create(db);
  const sid = r.shipmentIds[0];
  const id = `parcelIncoming_${r.orderId}_${RCPT}`;
  assert.strictEqual(news(db, id), undefined, 'to\'lovgacha xabar yo\'q');
  await fund(db, sid);
  const n = news(db, id);
  assert.strictEqual(n.targetUserId, RCPT);
  assert.strictEqual(n.dataType, 'logistics_parcel_incoming');
  assert.ok(n.i18n.uz_Cyrl.body.startsWith('Botir сизга посилка жўнатди.'));
  assert.ok(n.i18n.uz_Cyrl.body.includes('«Жўнатма» → «Менга келаётган посилкалар»'));
  assert.ok(n.i18n.uz_Latn.body.includes('jönatdi'));
  assert.ok(!JSON.stringify(n).includes(OWNER), 'jo\'natuvchi telefoni yo\'q');
  const createdAt = n.createdAt;
  // Trigger takrori (openCashShipment + trigger) — xabar qayta yozilmaydi.
  const ref = db.collection('shipments').doc(sid);
  const cur = (await ref.get()).data();
  await api.makeOnShipmentFunded(deps(db, new Date(NOW.getTime() + 60000)))({ paymentStatus: 'pending' }, cur, sid);
  assert.strictEqual(new Date(news(db, id).createdAt).getTime(), new Date(createdAt).getTime());
  // Bog'lanmagan qabul qiluvchi — xabar yo'q.
  const db2 = fresh();
  const r2 = await create(db2);
  await fund(db2, r2.shipmentIds[0]);
  assert.deepStrictEqual(Object.keys(db2.dump('admin_news')).filter((k) => k.startsWith('parcelIncoming_')), []);
});

ok('LAZY bog\'lash: keyin ro\'yxatdan o\'tgan qabul qiluvchi ro\'yxatni ochadi → link `lazy`; telefonlar yo\'q', async () => {
  const db = fresh();
  const r = await create(db, { recipientLocation: undefined });
  const sid = r.shipmentIds[0];
  assert.strictEqual(linkOf(db, sid), undefined);
  // Endi ro'yxatdan o'tdi (users hujjati shart emas — kirgan telefon = qabul qiluvchi telefoni).
  const out = await list(db, RCPT);
  assert.strictEqual(out.parcels.length, 1);
  const p = out.parcels[0];
  assert.strictEqual(p.shipmentId, sid);
  assert.strictEqual(p.status, 'awaiting_payment');
  assert.strictEqual(p.inDelivery, false);
  assert.strictEqual(p.courier, null);
  assert.deepStrictEqual([p.fromDistrictId, p.toDistrictId], ['gurlan', 'gurlan']);
  const json = JSON.stringify(out);
  assert.ok(!json.includes(OWNER) && !json.includes(RCPT) && !json.includes(K1), 'javobda telefon yo\'q');
  assert.deepStrictEqual({ ...linkOf(db, sid), linkedAt: null }, { recipientId: RCPT, via: 'lazy', linkedAt: null });
  // Ikkinchi ochish — qayta yozilmaydi.
  const linkedAt = linkOf(db, sid).linkedAt;
  await list(db, RCPT, {}, new Date(NOW.getTime() + 5000));
  assert.strictEqual(linkOf(db, sid).linkedAt, linkedAt);
  // Begona va jo'natuvchining o'zi — bo'sh.
  assert.deepStrictEqual((await list(db, STRANGER)).parcels, []);
  assert.deepStrictEqual((await list(db, OWNER)).parcels, []);
  await assert.rejects(() => api.makeListIncomingParcels(deps(db))({}, {}), (e) => e.code === 'unauthenticated');
});

ok('listIncomingParcels: boshqa odamga bog\'langan, bekor qilingan jo\'natma — ko\'rinmaydi', async () => {
  const db = fresh(registered());
  const r = await create(db);
  const sid = r.shipmentIds[0];
  // Bog'lanish boshqa odamda (masalan qo'lda tuzatilgan) — ORDER telefoni mos bo'lsa ham chiqmaydi.
  db.docs.set(`shipments/${sid}/private/recipient_link`, { recipientId: STRANGER, via: 'order', linkedAt: NOW });
  assert.deepStrictEqual((await list(db, RCPT)).parcels, []);
  const r2 = await create(db, { clientRequestId: 'req-cancel-0002' });
  await api.makeCancelLogisticsOrder(deps(db))({ orderId: r2.orderId }, ctx(OWNER));
  assert.deepStrictEqual((await list(db, RCPT)).parcels, []);
});

ok('kuzatuv: kuryer joyi FAQAT oxirgi LEG posilkani olganda va presence yangi (≤15 daq) bo\'lsa', async () => {
  const db = fresh(registered());
  const d = deps(db);
  const r = await create(db, { recipient: { name: 'Olim aka', phone: '+998905556677', location: R_PIN } });
  const sid = r.shipmentIds[0];
  const legId = legOf(db, sid)[0];
  await fund(db, sid);
  await api.makeAcceptLeg(d)({ legId }, ctx(K1));
  db.docs.set(`provider_presence/${K1}`, { providerId: K1, isOnline: true, lat: 41.845, lng: 60.392, updatedAt: new Date(NOW.getTime() - 60000) });
  let p = (await list(db, RCPT)).parcels[0];
  assert.deepStrictEqual([p.status, p.inDelivery, p.courier], ['ready', false, null], 'olishdan oldin kuryer joyi yo\'q');
  const sec = await api.makeGetShipmentSecrets(d)({ shipmentId: sid }, ctx(OWNER));
  await api.makeScanHandover(d)({ legId, code: sec.handoverCode, photoUrls: PHOTO }, ctx(K1));
  p = (await list(db, RCPT)).parcels[0];
  assert.strictEqual(p.status, 'in_transit');
  assert.strictEqual(p.inDelivery, true);
  assert.deepStrictEqual({ lat: p.courier.lat, lng: p.courier.lng }, { lat: 41.845, lng: 60.392 });
  assert.ok(!JSON.stringify(p).includes(K1), 'kuryer telefoni/ID yo\'q');
  // Bitta posilka rejimi (ekran yangilashi).
  const one = await list(db, RCPT, { shipmentId: sid });
  assert.strictEqual(one.parcels.length, 1);
  assert.strictEqual(one.parcels[0].inDelivery, true);
  await assert.rejects(() => list(db, STRANGER, { shipmentId: sid }), (e) => e.code === 'permission-denied');
  await assert.rejects(() => list(db, STRANGER, { shipmentId: 'nope' }), (e) => e.code === 'permission-denied');
  // Eskirgan presence (20 daq) yoki offline — ko'rsatilmaydi.
  db.docs.set(`provider_presence/${K1}`, { providerId: K1, isOnline: true, lat: 41.845, lng: 60.392, updatedAt: new Date(NOW.getTime() - 20 * 60000) });
  assert.strictEqual((await list(db, RCPT)).parcels[0].courier, null);
  db.docs.set(`provider_presence/${K1}`, { providerId: K1, isOnline: false, lat: 41.845, lng: 60.392, updatedAt: NOW });
  assert.strictEqual((await list(db, RCPT)).parcels[0].courier, null);
  // Yetkazilgach — kuryer joyi yo'q.
  db.docs.set(`provider_presence/${K1}`, { providerId: K1, isOnline: true, lat: 41.845, lng: 60.392, updatedAt: NOW });
  await api.makeConfirmDelivery(d)({ legId, deliveryCode: sec.deliveryCode, photoUrls: PHOTO }, ctx(K1));
  p = (await list(db, RCPT)).parcels[0];
  assert.deepStrictEqual([p.status, p.inDelivery, p.courier], ['delivered', false, null]);
});

ok('jo\'natuvchi nuqtasi: ixtiyoriy, yopiq qatlam, validatsiya; ORDER/LEG/shipment\'da koordinata yo\'q', async () => {
  const db = fresh();
  const r = await create(db, { senderLocation: S_PIN });
  const sid = r.shipmentIds[0];
  const s = db.docs.get(`shipments/${sid}/private/sender_location`);
  assert.deepStrictEqual([s.lat, s.lng, s.accuracyM, s.setBy, s.setByRole, s.source], [41.8411, 60.3855, 12, OWNER, 'sender', 'map_pin']);
  const ship = db.dump('shipments')[sid];
  assert.strictEqual(ship.senderLocationMeta.set, true);
  assert.strictEqual(ship.recipientLocationMeta, undefined, 'qabul qiluvchi nuqtasi alohida');
  const json = (o) => JSON.stringify(o);
  assert.ok(!json(ship).includes('60.3855'));
  assert.ok(!json(db.dump('logistics_orders')[r.orderId]).includes('60.3855'));
  assert.ok(!json(db.dump('demands')[ship.legIds[0]]).includes('60.3855'));
  assert.strictEqual(ship.origin.lat, 41.84, 'origin o\'zgarmagan (narx/zona matritsadan)');
  // Nuqtasiz — hujjat ham, meta ham yo'q.
  const r2 = await create(db, { clientRequestId: 'req-nosender-01' });
  assert.strictEqual(db.docs.get(`shipments/${r2.shipmentIds[0]}/private/sender_location`), undefined);
  assert.strictEqual(db.dump('shipments')[r2.shipmentIds[0]].senderLocationMeta, undefined);
  // Noto'g'ri — buyurtma yo'q.
  const bad = (loc, reason) => assert.rejects(() => create(db, { clientRequestId: `req-bad-${reason}`, senderLocation: loc }),
    (e) => e.details.reason === reason);
  await bad({ lat: 55.75, lng: 37.62 }, 'sender_location_outside');
  await bad({ lat: 'x', lng: 60 }, 'sender_location_invalid');
  assert.strictEqual(Object.keys(db.dump('logistics_orders')).length, 2);
  assert.strictEqual(api.validateSenderLocation(null), null);
});

ok('kuryerga oldindan marshrut (ketma-ket, yagona LEG): olishda FROM→TO, pickupLat = jo\'natuvchi nuqtasi; telefon jadvali o\'zgarmagan', async () => {
  const db = fresh();
  const d = deps(db);
  const r = await create(db, { senderLocation: S_PIN, recipient: { name: 'Olim aka', phone: '+998905556677', location: R_PIN } });
  const sid = r.shipmentIds[0];
  const legId = legOf(db, sid)[0];
  await fund(db, sid);
  // Olishdan oldin (match `new`) — hech narsa yo'q.
  assert.ok(!JSON.stringify(db.dump('demand_matches')[`${legId}_${K1}`]).includes('60.3855'));
  await api.makeAcceptLeg(d)({ legId }, ctx(K1));
  const c = db.dump('demand_matches')[`${legId}_${K1}`].contactUnlocked;
  assert.deepStrictEqual(c.route, {
    from: { lat: 41.8411, lng: 60.3855 }, to: { lat: 41.856123, lng: 60.391235 }, source: 'map_pin',
  });
  assert.deepStrictEqual([c.pickupLat, c.pickupLng], [41.8411, 60.3855]);
  assert.strictEqual(c.ownerPhone, OWNER, '1-pog\'ona: jo\'natuvchi telefoni (avvalgidek)');
  assert.strictEqual(c.recipientPhone, undefined, 'qabul qiluvchi telefoni — faqat olgach');
  // Jo'natuvchi qabul qiluvchi nuqtasini o'zgartirdi — kuryerdagi marshrut yangilanadi.
  await api.makeSetRecipientLocation(d)({ orderId: r.orderId, location: { lat: 41.7, lng: 60.5 } }, ctx(OWNER));
  assert.deepStrictEqual(db.dump('demand_matches')[`${legId}_${K1}`].contactUnlocked.route.to, { lat: 41.7, lng: 60.5 });
  // Olgach ham marshrut qoladi (merge), 2-pog'ona maydonlari qo'shiladi.
  const sec = await api.makeGetShipmentSecrets(d)({ shipmentId: sid }, ctx(OWNER));
  await api.makeScanHandover(d)({ legId, code: sec.handoverCode, photoUrls: PHOTO }, ctx(K1));
  const c2 = db.dump('demand_matches')[`${legId}_${K1}`].contactUnlocked;
  assert.strictEqual(c2.stage, 2);
  assert.strictEqual(c2.route.from.lat, 41.8411);
  assert.strictEqual(c2.dropoffLat, 41.7);
});

ok('ketma-ket rejim, bir nechta LEG (qayta reja shakli): marshrut FAQAT LEG-1 kuryeriga', async () => {
  const db = fresh();
  const shipLike = { legIds: ['A', 'B', 'C'] };
  assert.deepStrictEqual(api.routeAudienceLegIds(shipLike), ['A']);
  assert.deepStrictEqual(api.routeAudienceLegIds({ ...shipLike, chain: { mode: 'assemble_all' } }), ['A', 'B', 'C']);
  assert.deepStrictEqual(api.routeAudienceLegIds({}), []);
  // refreshRouteInMatches: oraliq LEG match'iga yozmaydi.
  const r = await create(db, { senderLocation: S_PIN });
  const sid = r.shipmentIds[0];
  db.docs.set(`shipments/${sid}`, { ...db.dump('shipments')[sid], legIds: ['L1', 'L2'] });
  db.docs.set('demands/L1', { status: 'accepted', assignment: { providerId: K1 } });
  db.docs.set('demands/L2', { status: 'accepted', assignment: { providerId: F1 } });
  db.docs.set(`demand_matches/L1_${K1}`, { contactUnlocked: { stage: 1 } });
  db.docs.set(`demand_matches/L2_${F1}`, { contactUnlocked: { stage: 1 } });
  assert.strictEqual(await api.refreshRouteInMatches(db, sid), 1);
  assert.strictEqual(db.dump('demand_matches')[`L1_${K1}`].contactUnlocked.route.from.lat, 41.8411);
  assert.strictEqual(db.dump('demand_matches')[`L2_${F1}`].contactUnlocked.route, undefined, 'oraliq LEG — nuqtasiz');
});

ok('getShipmentPins: jo\'natuvchi/admin — ikkala; bog\'langan qabul qiluvchi — faqat o\'ziniki; kuryer/begona — rad', async () => {
  const db = fresh(registered());
  const d = deps(db);
  const r = await create(db, { senderLocation: S_PIN, recipient: { name: 'Olim aka', phone: '+998905556677', location: R_PIN } });
  const sid = r.shipmentIds[0];
  const get = api.makeGetShipmentPins(d);
  const both = { sender: { lat: 41.8411, lng: 60.3855 }, recipient: { lat: 41.856123, lng: 60.391235 } };
  assert.deepStrictEqual(await get({ shipmentId: sid }, ctx(OWNER)), both);
  assert.deepStrictEqual(await get({ shipmentId: sid }, ctx(ADMIN)), both);
  assert.deepStrictEqual(await get({ shipmentId: sid }, ctx(RCPT)), { sender: null, recipient: both.recipient });
  await fund(db, sid);
  await api.makeAcceptLeg(d)({ legId: legOf(db, sid)[0] }, ctx(K1));
  await assert.rejects(() => get({ shipmentId: sid }, ctx(K1)), (e) => e.code === 'permission-denied');
  await assert.rejects(() => get({ shipmentId: sid }, ctx(STRANGER)), (e) => e.code === 'permission-denied');
  await assert.rejects(() => get({ shipmentId: 'nope' }, ctx(OWNER)), (e) => e.code === 'not-found');
  await assert.rejects(() => get({}, ctx(OWNER)), (e) => e.code === 'invalid-argument');
  // Bog'langan qabul qiluvchi getRecipientLocation orqali ham o'qiydi, lekin o'zgartira olmaydi.
  assert.strictEqual((await api.makeGetRecipientLocation(d)({ shipmentId: sid }, ctx(RCPT))).set, true);
  await assert.rejects(() => api.makeSetRecipientLocation(d)({ shipmentId: sid, location: null }, ctx(RCPT)),
    (e) => e.code === 'permission-denied');
});

// ── Zanjir (assemble_all) ───────────────────────────────────────────────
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
const DEST = { regionId: 'toshkent_shahri', districtId: 'chilonzor', lat: 41.28, lng: 69.2, addressText: 'Chilonzor 9' };
const T_PIN = { lat: 41.2851, lng: 69.2042 };

ok('zanjir: qulfgacha marshrut YO\'Q; qulfda HAR LEG kuryeriga FROM→TO; LEG-2+ pickupLat jo\'natuvchi nuqtasi EMAS', async () => {
  const db = fresh({ 'module_config/logistics_all': CHAIN_CFG, 'geo_districts/yunusobod': { regionId: 'toshkent_shahri' } });
  const d = deps(db);
  const r = await api.makeCreateLogisticsOrder(d)(orderPayload({
    destination: DEST,
    parcels: [{ actualWeightG: 5000, lengthCm: 50, widthCm: 40, heightCm: 40, declaredValue: 150000 }],
    senderLocation: S_PIN,
    recipient: { name: 'Olim aka', phone: '+998905556677', location: T_PIN },
  }), ctx(OWNER));
  const sid = r.shipmentIds[0];
  const legIds = legOf(db, sid);
  assert.strictEqual(legIds.length, 3);
  await fund(db, sid);
  await api.makeAcceptLeg(d)({ legId: legIds[1] }, ctx(F1));
  assert.strictEqual(db.dump('demand_matches')[`${legIds[1]}_${F1}`].contactUnlocked, null, 'qulfgacha hech narsa');
  await api.makeAcceptLeg(d)({ legId: legIds[2] }, ctx(F1));
  await api.makeAcceptLeg(d)({ legId: legIds[0] }, ctx(K1));
  const route = { from: { lat: 41.8411, lng: 60.3855 }, to: { lat: 41.2851, lng: 69.2042 }, source: 'map_pin' };
  const m0 = db.dump('demand_matches')[`${legIds[0]}_${K1}`].contactUnlocked;
  const m1 = db.dump('demand_matches')[`${legIds[1]}_${F1}`].contactUnlocked;
  const m2 = db.dump('demand_matches')[`${legIds[2]}_${F1}`].contactUnlocked;
  for (const m of [m0, m1, m2]) assert.deepStrictEqual(m.route, route);
  assert.deepStrictEqual([m0.pickupLat, m0.pickupLng], [41.8411, 60.3855], 'LEG-1 olish nuqtasi = jo\'natuvchi nuqtasi');
  assert.notStrictEqual(m1.pickupLat, 41.8411);
  assert.notStrictEqual(m2.pickupLat, 41.8411);
  assert.notStrictEqual(m1.ownerPhone, OWNER, 'LEG-2 jo\'natuvchi telefonini olmaydi (avvalgidek)');
  assert.strictEqual(m2.recipientPhone, undefined, 'oxirgi LEG qabul qiluvchi telefoni — faqat olgach');
});

(async () => {
  for (const t of tests) {
    try {
      await t.fn();
      passed += 1;
      console.log(`  ok  ${t.name}`);
    } catch (e) {
      console.error(`FAIL  ${t.name}\n${e.stack}`);
      process.exitCode = 1;
    }
  }
  console.log(`\n${passed} test o'tdi.`);
})();
