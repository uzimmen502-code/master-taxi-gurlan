/**
 * AVA Logistics testlari uchun umumiy harness (FakeFirestore + seed + oqim).
 *
 * `logistics_api.test.js` va `logistics_parity.test.js` AYNI shu seed va
 * payload'ni ishlatadi — paritet fixturasi (`fixtures/logistics_parity.json`)
 * shu oqimdan yoziladi, shuning uchun server hujjat shakli bitta joyda.
 */
const path = require('path');
const fs = require('fs');
const { FakeFirestore } = require('../fake_firestore');
const api = require('../../api/logistics');
const kw = require('../../core/keywords');
const moduleGate = require('../../core/module_gate');
const taxonomy = require('../../core/seed/taxonomy_services.json');

const fixture = JSON.parse(fs.readFileSync(
  path.join(__dirname, '..', 'fixtures', 'logistics_tariff_test.json'), 'utf8',
));
const keywordIndex = kw.buildIndex(taxonomy);

const OWNER = '998901110001';
const K1 = '998902220002'; // kuryer, posilka oladi, Gurlan
const K2 = '998903330003'; // kuryer, posilka OLMAYDI
const F1 = '998904440004'; // yuk tashuvchi, Xorazm + Toshkent
const ADMIN = '998909990000';
const NOW = new Date('2026-10-06T21:30:00Z'); // Toshkent: 07.10 02:30
const ctx = (phone) => ({ auth: { token: { phone_number: `+${phone}` } } });

function makeDb(seedDocs) {
  // Modul darvozasi kesh'i (60 s, jarayon xotirasida) — har yangi baza o'z `config/module_defaults`ini o'qisin.
  moduleGate.resetCache();
  const db = new FakeFirestore(seedDocs);
  db.runTransaction = async (fn) => {
    const tx = {
      // Haqiqiy SDK kabi: yozuvdan keyin o'qish — xato (lenient fake
      // accountId bug'ini yashirgan edi, emulatorda topildi).
      get: (ref) => {
        if (tx._ops.length) throw new Error('Firestore transactions require all reads to be executed before all writes.');
        return ref.get();
      },
      set: (ref, data, opts) => { tx._ops.push(() => ref.set(data, opts)); },
      // Haqiqiy SDK kabi: hujjat bor bo'lsa butun tranzaksiya rad (ALREADY_EXISTS).
      create: (ref, data) => {
        tx._ops.push(async () => {
          if ((await ref.get()).exists) throw Object.assign(new Error('ALREADY_EXISTS'), { code: 6 });
          return ref.set(data);
        });
      },
      update: (ref, data) => { tx._ops.push(() => ref.update(data)); },
      delete: (ref) => { tx._ops.push(() => ref.delete()); },
      _ops: [],
    };
    const out = await fn(tx);
    for (const op of tx._ops) await op();
    return out;
  };
  return db;
}

function capDoc(uid, service, svc, status) {
  return {
    identity: { accountId: `acc${uid}`, primaryUid: uid },
    [service]: svc,
    status: { [service]: status },
  };
}

function seed(extra = {}) {
  return {
    'module_config/global': { enabled: true, matchingEnabled: true, pushEnabled: true },
    // Hududsiz konfig (`CONFIG_REGION = 'all'`): logistika hududlararo.
    // `stage: public` ATAYLAB: oqim testlari bosqichsiz ishlaydi; INTERNAL
    // bosqich — `logistics_stage.test.js` (standart `internal`, yopiq).
    'module_config/logistics_all': {
      enabled: true, matchingEnabled: true, pushEnabled: false, logistics: { stage: 'public' },
    },
    // «Ochiq hudud» (ega 2026-12-17): jo'natish VA qabul tumanida `logistics` moduli `enabled` bo'lishi shart.
    // Oqim testlari uchun global ochiq; yopiq tuman holatlari — `logistics_region_gate.test.js`.
    'config/module_defaults': { enforce: true, modules: { logistics: { status: 'enabled' } } },
    'geo_regions/xorazm': { name: 'Xorazm' },
    'geo_regions/toshkent_shahri': { name: 'Toshkent' },
    'geo_districts/gurlan': { regionId: 'xorazm' },
    'geo_districts/urganch_shahri': { regionId: 'xorazm' },
    'geo_districts/chilonzor': { regionId: 'toshkent_shahri' },
    'module_tariffs/logistics': { activeVersion: 7 },
    // declaredValue endi MAJBURIY (2026-10-16): barcha oqim testlari musbat qiymat
    // yuboradi. Narx testlari (kutilgan summalar) o'zgarmasin deb bu tarifda qiymat
    // haqi 0 — haqning O'ZI `tariff.test.js` va `logistics_loss.test.js` (asl fixture) da.
    'module_tariffs/logistics_v7': { ...fixture.tariff, declaredValue: { ...fixture.tariff.declaredValue, feeBps: 0 } },
    [`users/${OWNER}`]: { regionId: 'xorazm', districtId: 'gurlan' },
    [`users/${ADMIN}`]: { role: 'admin' },
    // Ijrochi -> accountId (acceptLeg capability'ni qayta tekshiradi, audit L6).
    [`users/${K1}`]: { accountId: `acc${K1}` },
    [`users/${K2}`]: { accountId: `acc${K2}` },
    [`users/${F1}`]: { accountId: `acc${F1}` },
    // K1 — «Туман» + тасдиқланган «Вилоят» (Gurlan → Urganch LEG вилоят тоифаси, 2026-10-31).
    [`provider_capabilities/acc${K1}`]: {
      ...capDoc(K1, 'courier', {
        active: true, regionIds: ['xorazm'], districtIds: ['gurlan'], acceptsParcels: true,
        scopes: ['district', 'region'],
      }, 'approved'),
      review: { courierScopes: { region: { status: 'approved' } } },
    },
    [`provider_capabilities/acc${K2}`]: capDoc(K2, 'courier', {
      active: true, regionIds: ['xorazm'], districtIds: ['gurlan'], acceptsParcels: false,
    }, 'approved'),
    [`provider_capabilities/acc${F1}`]: capDoc(F1, 'freight', {
      active: true, regionIds: ['xorazm', 'toshkent_shahri'], districtIds: [],
    }, 'enabled'),
    ...extra,
  };
}

/** Posilka qiymati (so'm) — majburiy (2026-10-16); yo'qolish testlarida G shu. */
const DECLARED_VALUE = 150000;

function orderPayload(over = {}) {
  return {
    clientRequestId: 'req-logistics-0001',
    origin: { regionId: 'xorazm', districtId: 'gurlan', lat: 41.84, lng: 60.39, addressText: 'Gurlan, Markaz 1' },
    destination: { regionId: 'xorazm', districtId: 'gurlan', lat: 41.85, lng: 60.40, addressText: 'Gurlan, Bog\'cha 5' },
    parcels: [{ actualWeightG: 800, lengthCm: 20, widthCm: 15, heightCm: 10, declaredValue: DECLARED_VALUE, description: 'Kitoblar' }],
    recipient: { name: 'Olim aka', phone: '+998905556677' },
    // APK 149 шакли: розилик белгиси + шартлар версияси (вақтни сервер ўзи қўяди).
    termsAcceptedAt: '2026-10-06T21:00:00Z',
    termsVersion: 'logistics_terms_v1_2026-12-17',
    ...over,
  };
}

/** Dalil rasmi bucket'i (audit S5): `deps.storageBucket` orqali PIN qilinadi. */
const BUCKET = 'demo-proof.firebasestorage.app';

function deps(db, now = NOW) {
  return { db, keywordIndex, notify: null, now: () => now, storageBucket: BUCKET };
}

/** Eskrouni default codebase yozadi — testda shu yozuv simulyatsiya qilinadi. */
async function fund(db, shipmentId) {
  const ref = db.collection('shipments').doc(shipmentId);
  const before = (await ref.get()).data();
  await ref.update({ paymentStatus: 'escrow_funded', status: 'ready', fundedAt: NOW });
  const after = (await ref.get()).data();
  return api.makeOnShipmentFunded(deps(db))(before, after, shipmentId);
}

/**
 * Haqiqiy `getDownloadURL` shakli: `logistics/{uploaderId}/{fayl}` (Flutter
 * `LogisticsPhotoStorage`). Server faqat CHAQIRUVCHINING o'z yo'lini qabul qiladi.
 */
const photoFor = (uploaderId, name = 'handover1.jpg', bucket = BUCKET) => [
  `https://firebasestorage.googleapis.com/v0/b/${bucket}/o/${encodeURIComponent(`logistics/${uploaderId}/${name}`)}?alt=media&token=t0k3n`,
];
const PHOTO = photoFor(K1);
const legOf = (db, shipmentId) => db.dump('shipments')[shipmentId].legIds;

module.exports = {
  fixture, keywordIndex, OWNER, K1, K2, F1, ADMIN, NOW, ctx, DECLARED_VALUE,
  makeDb, capDoc, seed, orderPayload, deps, fund, PHOTO, photoFor, BUCKET, legOf,
};
