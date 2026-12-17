'use strict';

/**
 * ПОСИЛКА ҚАДАМЛАРИ — жўнатувчи ва қабул қилувчига хабар (эга 2026-12-17, CONFIRMED).
 *
 * Эга қарори: жўнатувчи ВА қабул қилувчи занжирнинг ҲАР бир курьер қадамида хабар олади —
 * курьер бириктирилди, посилкани олди, кейинги курьерга топширди, етказилди (НАҚД жўнатмада ҳам),
 * ҳамда курьер «Қайта топшираман»ни босганда («курьер алмашмоқда, янги курьер қидирилмоқда»).
 * Матнда курьер ИСМИ, МАШИНАСИ (модел, ранг), РАҚАМИ ва ТЕЛЕФОНИ — эга 2026-12-17: «хабарнома матнида
 * курьернинг маълумотлари қаторида телефон рақами ҳам кўринсин» (`phoneText`). Хабар фақат шу посилка
 * тарафларига (жўнатувчи, боғланган қабул қилувчи) кетади; бошқа ҳеч кимнинг телефони матнга тушмайди,
 * курьер ўзи ёзган исм/машина майдонларидаги телефонга ўхшаш рақам эса тозаланади. Логда рақам йўқ.
 *
 * Шакл — мавжуд шахсий inbox `admin_news` (`writeChainNews` / `writeRecipientIncomingNews` билан бир
 * хил: `audience: 'user'`, `targetUserId`, `source: 'logistics'`, `i18n` уч тилда). Push'ни default
 * codebase `onAdminNewsCreate` юборади (`logistics` манбаси ADMIN_NEWS_SKIP_PUSH_SOURCES да йўқ) —
 * фақат onCreate, яъни ҳужжат бир марта яратилса push ҳам бир марта.
 *
 * ИДЕМПОТЕНТ (21-банд): ҳужжат ID детерминистик (`parcelStep_{ҳодиса калити}_{uid}`) ва
 * `batch.create()` билан ёзилади — қайта чақирув/қайта уриниш иккинчи хабар ва push бермайди.
 *
 * ТИЛ: сарлавҳа/матн олувчининг `users/{id}.appLang` тилида (йўқ — uz_Cyrl; `wholesale_notify.langOf`
 * — ЯГОНА манба). `functions/notif_i18n.js` default codebase'да, бу ердан импорт қилиб бўлмайди
 * (`wholesale_notify.js` изоҳи билан бир хил) — посилка қадами матнлари ФАҚАТ шу файлда.
 * uz_Latn — янги алифбо (ç ş ö ğ), уч тил бирга ўзгаради. Матнлар PROPOSED (эга таҳрирлайди).
 *
 * Курьер маълумоти манбаи: исм — `users/{телефон}` `name || fullName || displayName` (репо намунаси,
 * `userDisplayNameOf`); машина — эга 2026-12-17: курьер профили `courier_documents/{uid12}`
 * (`vehicleType`, `carModel`, `carPlate`), у бўш бўлсагина `users` профил машинаси (`carModel`,
 * `carColor`, `carPlate` — илова `saveCarInfo`), `vehicleOf`. Бу майдонларни фойдаланувчи ЎЗИ ёзади
 * (админ тасдиқламаган) — шунинг учун ҳар бири тозаланади: телефонга ўхшаш 7+ рақамли кетма-кетлик
 * олиб ташланади ва узунлик чекланади.
 */

const { candidateIdsFor, toCanonicalId } = require('../core/ids');
const { langOf, LANGS, DEFAULT_LANG } = require('./wholesale_notify');

const NEWS = 'admin_news';
const NEWS_PREFIX = 'parcelStep_';

/** Калит → тил → { title, body }. `{tracking}`, `{who}`, `{courier}` — `render`да. */
const MESSAGES = {
  parcel_courier_assigned: {
    uz_Cyrl: { title: 'Курьер бириктирилди', body: 'Посилка {tracking} учун {who} топилди: {courier}.' },
    uz_Latn: { title: 'Kuryer biriktirildi', body: 'Posilka {tracking} uçun {who} topildi: {courier}.' },
    ru: { title: 'Курьер назначен', body: 'Для посылки {tracking} найден {who}: {courier}.' },
  },
  parcel_picked_up: {
    uz_Cyrl: { title: 'Курьер посилкани олди', body: 'Посилка {tracking} йўлга чиқди. Курьер: {courier}.' },
    uz_Latn: { title: 'Kuryer posilkani oldi', body: 'Posilka {tracking} yölga çiqdi. Kuryer: {courier}.' },
    ru: { title: 'Курьер забрал посылку', body: 'Посылка {tracking} в пути. Курьер: {courier}.' },
  },
  parcel_handed_over: {
    uz_Cyrl: { title: 'Посилка кейинги курьерга топширилди', body: 'Посилка {tracking}: {who} посилкани олди — {courier}.' },
    uz_Latn: { title: 'Posilka keyingi kuryerga topşirildi', body: 'Posilka {tracking}: {who} posilkani oldi — {courier}.' },
    ru: { title: 'Посылка передана следующему курьеру', body: 'Посылка {tracking}: её принял {who} — {courier}.' },
  },
  parcel_delivered_sender: {
    uz_Cyrl: { title: 'Посилка етказилди', body: 'Посилка {tracking} қабул қилувчига топширилди. Курьер: {courier}.' },
    uz_Latn: { title: 'Posilka yetkazildi', body: 'Posilka {tracking} qabul qiluvçiga topşirildi. Kuryer: {courier}.' },
    ru: { title: 'Посылка доставлена', body: 'Посылка {tracking} вручена получателю. Курьер: {courier}.' },
  },
  parcel_delivered_recipient: {
    uz_Cyrl: { title: 'Посилка топширилди', body: 'Посилка {tracking} сизга топширилди. Курьер: {courier}.' },
    uz_Latn: { title: 'Posilka topşirildi', body: 'Posilka {tracking} sizga topşirildi. Kuryer: {courier}.' },
    ru: { title: 'Посылка вручена', body: 'Посылка {tracking} вручена вам. Курьер: {courier}.' },
  },
  // Эга сўзи (2026-12-17): «курьер алмашмоқда, янги курьер қидирилмоқда».
  parcel_courier_changing: {
    uz_Cyrl: { title: 'Курьер алмашмоқда', body: 'Посилка {tracking}: курьер алмашмоқда, янги курьер қидирилмоқда.' },
    uz_Latn: { title: 'Kuryer almaşmoqda', body: 'Posilka {tracking}: kuryer almaşmoqda, yangi kuryer qidirilmoqda.' },
    ru: { title: 'Курьер меняется', body: 'Посылка {tracking}: курьер меняется, ищем нового курьера.' },
  },
};

/** Бўлаклар: занжирда нечанчи курьер (45-банд: «LEG» сўзи мижозга кўрсатилмайди) ва маълумот йўқ. */
const FRAGMENTS = {
  courier: { uz_Cyrl: 'курьер', uz_Latn: 'kuryer', ru: 'курьер' },
  courierNth: { uz_Cyrl: '{n}-курьер', uz_Latn: '{n}-kuryer', ru: 'курьер №{n}' },
  courierUnknown: { uz_Cyrl: 'маълумоти кўрсатилмаган', uz_Latn: 'ma\'lumoti körsatilmagan', ru: 'данные не указаны' },
  // Эга 2026-12-17: курьер маълумотлари қаторида телефон. Матн PROPOSED (эга таҳрирлайди).
  courierPhone: { uz_Cyrl: 'тел. {phone}', uz_Latn: 'tel. {phone}', ru: 'тел. {phone}' },
};

/** Ҳодиса → ҳар рол учун калит ва `dataType` (илова inbox'ида фарқлаш учун). */
const EVENTS = {
  assigned: { sender: 'parcel_courier_assigned', recipient: 'parcel_courier_assigned', dataType: 'logistics_courier_assigned' },
  picked_up: { sender: 'parcel_picked_up', recipient: 'parcel_picked_up', dataType: 'logistics_picked_up' },
  handed_over: { sender: 'parcel_handed_over', recipient: 'parcel_handed_over', dataType: 'logistics_handed_over' },
  delivered: { sender: 'parcel_delivered_sender', recipient: 'parcel_delivered_recipient', dataType: 'logistics_delivered' },
  courier_changing: { sender: 'parcel_courier_changing', recipient: 'parcel_courier_changing', dataType: 'logistics_courier_changing' },
};

/**
 * Телефонга ўхшаш кетма-кетлик: 7 ва ундан кўп рақам (бўшлиқ, чизиқча, қавс, нуқта ажратгич
 * билан). Ўзбекистон давлат рақами (масалан `01 A 123 BC`, `01 123 ABC`) кўпи билан 5 рақам —
 * тегилмайди.
 */
const PHONE_LIKE = /\+?\d(?:[\s\-().]*\d){6,}/g;

/** Фойдаланувчи ёзган матн → хабарга яроқли: телефонсиз, бир қатор, `max` белгигача. */
function noPhone(v, max) {
  return String(v == null ? '' : v)
    .replace(PHONE_LIKE, ' ')
    .replace(/\s+/g, ' ')
    .trim()
    .slice(0, max);
}

/** Курьер профили (эга 2026-12-17): `courier_documents/{uid12}` — машина/ҳужжат, калит фақат 12 хонали. */
const COURIER_DOCS = 'courier_documents';

/**
 * Машина маълумоти — эга қарори 2026-12-17 (CONFIRMED): манба КУРЬЕР ПРОФИЛИ `courier_documents/{uid12}`
 * (`vehicleType`, `carModel`, `carPlate` — илова `CourierScopesRepository.saveVehicle` ёзади, «Иш ҳудуди»
 * экрани). Ундаги машина майдонларининг ҲАММАСИ бўш (ёки ҳужжат йўқ) бўлсагина — `users/{телефон}`
 * профил машинаси (`carModel`, `carColor`, `carPlate`). Икки манба АРАЛАШТИРИЛМАЙДИ: профилда ранг
 * майдони йўқ, бошқа манбадаги ранг бошқа машинага тегишли бўлиши мумкин — `carColor` бўш.
 * Админ тасдиқлаган қиймат: rules фақат `verified`, `verifiedAt`, `verifiedBy`, `rejectReason`ни мижоздан
 * ёпади, тасдиқланган машина ҚИЙМАТИ майдони ва уни ёзувчи код репода йўқ (UNKNOWN) — қиймат курьер
 * ёзгани, шунинг учун ҳаммаси `noPhone` билан тозаланади.
 */
function vehicleOf(docs, user) {
  const d = docs || {};
  const fromDocs = {
    vehicleType: noPhone(d.vehicleType, 20),
    carModel: noPhone(d.carModel, 40),
    carColor: '',
    carPlate: noPhone(d.carPlate, 20),
  };
  if (fromDocs.vehicleType || fromDocs.carModel || fromDocs.carPlate) return fromDocs;
  const u = user || {};
  return {
    vehicleType: '',
    carModel: noPhone(u.carModel, 40),
    carColor: noPhone(u.carColor, 30),
    carPlate: noPhone(u.carPlate, 20),
  };
}

/**
 * Курьернинг ОЧИҚ маълумоти: исм — `users/{12|9 хонали}`; машина — `vehicleOf` (профил → users).
 * Телефон ҚАЙТАРИЛМАЙДИ (керак бўлса чақирувчи рухсатни текшириб ўзи қўшади). Ҳужжат йўқ — бўш
 * майдонлар (тахмин қилинмайди). Ўқиш: `courier_documents` 1 + `users` 1–2.
 */
async function courierPublicOf(db, providerId) {
  const uid = toCanonicalId(providerId || '');
  const empty = {
    name: '', vehicleType: '', carModel: '', carColor: '', carPlate: '',
  };
  if (!uid) return empty;
  const userOf = async () => {
    for (const id of candidateIdsFor(uid)) {
      const s = await db.collection('users').doc(id).get();
      if (s.exists) return s.data() || {};
    }
    return null;
  };
  const [user, docsSnap] = await Promise.all([userOf(), db.collection(COURIER_DOCS).doc(uid).get()]);
  const docs = docsSnap.exists ? (docsSnap.data() || {}) : null;
  if (!user && !docs) return empty;
  const u = user || {};
  return { name: noPhone(u.name || u.fullName || u.displayName, 60), ...vehicleOf(docs, user) };
}

const langKey = (lang) => (LANGS.includes(lang) ? lang : DEFAULT_LANG);

/**
 * Курьер телефони хабар матнида (эга 2026-12-17). Шакл — реподаги ягона «матн ичидаги телефон» намунаси:
 * илова `formatPhoneForCallHint` (`lib/features/intercity_taxi/intercity_driver_alert_text.dart`, шаҳарлараро
 * ҳайдовчи push'и) — `+998 90 123 45 67`. `functions/` ва `functions_demand/` да телефон форматлагичи
 * йўқ, шунинг учун ЎША шакл шу ерда. Канон бўлмаган ID — бўш сатр (рақам ўйлаб топилмайди).
 */
function phoneText(id) {
  const d = toCanonicalId(id || '');
  if (!d) return '';
  return `+${d.slice(0, 3)} ${d.slice(3, 5)} ${d.slice(5, 8)} ${d.slice(8, 10)} ${d.slice(10)}`;
}

/**
 * «Алишер, Cobalt оқ, 01A123BC, тел. +998 90 123 45 67» — бўш қисмлар тушиб қолади; ҳаммаси бўш —
 * «маълумоти кўрсатилмаган». `c.phone` — `phoneText` натижаси (фақат `notifyParcelStep` қўшади).
 */
function courierText(lang, c) {
  const x = c || {};
  const l = langKey(lang);
  const car = [x.carModel, x.carColor].filter(Boolean).join(' ');
  const phone = x.phone ? FRAGMENTS.courierPhone[l].replace('{phone}', x.phone) : '';
  const s = [x.name, car, x.carPlate, phone].filter(Boolean).join(', ');
  return s || FRAGMENTS.courierUnknown[l];
}

/** Битта LEG — «курьер»; занжирда — «2-курьер» / «курьер №2» (1 дан бошлаб). */
function whoText(lang, legIndex, legCount) {
  const l = langKey(lang);
  if (!(Number(legCount) > 1)) return FRAGMENTS.courier[l];
  return FRAGMENTS.courierNth[l].replace('{n}', String((Number(legIndex) || 0) + 1));
}

function render(key, lang, ctx) {
  const byLang = MESSAGES[key];
  if (!byLang) throw new Error(`parcel_notify: noma'lum kalit «${key}»`);
  const l = langKey(lang);
  const c = ctx || {};
  const params = {
    tracking: String(c.trackingNumber || ''),
    who: whoText(l, c.legIndex, c.legCount),
    courier: courierText(l, c.courier),
  };
  const fill = (s) => String(s).replace(/\{(\w+)\}/g, (_, k) => (params[k] === undefined ? '' : params[k]));
  return { title: fill(byLang[l].title), body: fill(byLang[l].body) };
}

/** Ҳужжат ID: `parcelStep_{калит}_{uid}` — калитда фақат ҳарф/рақам/`_`/`-` (Firestore ID чегараси). */
function newsIdFor(idKey, uid) {
  return `${NEWS_PREFIX}${String(idKey).replace(/[^A-Za-z0-9_-]/g, '-').slice(0, 300)}_${uid}`;
}

function isAlreadyExists(e) {
  return !!e && (e.code === 6 || e.code === 'already-exists' || /already exists|ALREADY_EXISTS/i.test(String(e.message)));
}

/**
 * Посилка қадами хабари — жўнатувчи ва (бор бўлса) боғланган қабул қилувчига.
 *
 * @param {object} db
 * @param {object} p
 * @param {'assigned'|'picked_up'|'handed_over'|'delivered'|'courier_changing'} p.event
 * @param {string} p.idKey ҳодисанинг детерминистик калити (custody eventId ёки `{shipment}_{leg}_..._r{n}`)
 * @param {string} p.shipmentId
 * @param {string} p.ownerId жўнатувчи (канон телефон)
 * @param {string} [p.recipientId] боғланган қабул қилувчи; йўқ — фақат жўнатувчи
 * @param {string} [p.courierId] курьер (матнга исм/машина/рақам/телефон кетади); ўзига хабар юборилмайди
 * @param {string} [p.trackingNumber]
 * @param {number} [p.legIndex]
 * @param {number} [p.legCount]
 * @param {Date} p.now
 * @returns {Promise<{sent: number, duplicate: number, targets: number}>}
 */
async function notifyParcelStep(db, p) {
  const ev = EVENTS[p.event];
  if (!ev) throw new Error(`parcel_notify: noma'lum hodisa «${p.event}»`);
  const courierId = toCanonicalId(p.courierId || '');
  const targets = [];
  const add = (uid, role) => {
    const id = toCanonicalId(uid || '');
    if (!id || id === courierId || targets.some((t) => t.uid === id)) return;
    targets.push({ uid: id, role });
  };
  add(p.ownerId, 'sender');
  add(p.recipientId, 'recipient');
  if (!targets.length) return { sent: 0, duplicate: 0, targets: 0 };

  // Курьер маълумотлари қаторида ТЕЛЕФОНИ ҳам (эга 2026-12-17); «курьер алмашмоқда»да курьер йўқ — рақамсиз.
  const courier = courierId ? { ...(await courierPublicOf(db, courierId)), phone: phoneText(courierId) } : null;
  const ctx = {
    trackingNumber: p.trackingNumber, legIndex: p.legIndex, legCount: p.legCount, courier,
  };
  let sent = 0;
  let duplicate = 0;
  for (const t of targets) {
    const key = ev[t.role];
    const lang = await langOf(db, t.uid);
    const i18n = {};
    for (const l of LANGS) i18n[l] = render(key, l, ctx);
    const own = i18n[langKey(lang)];
    const batch = db.batch();
    batch.create(db.collection(NEWS).doc(newsIdFor(p.idKey, t.uid)), {
      title: own.title,
      body: own.body,
      i18n,
      category: 'info',
      audience: 'user',
      targetUserId: t.uid,
      source: 'logistics',
      dataType: ev.dataType,
      shipmentId: String(p.shipmentId || ''),
      priority: 5,
      createdAt: p.now || new Date(),
    });
    try {
      await batch.commit();
      sent += 1;
    } catch (e) {
      if (!isAlreadyExists(e)) throw e;
      duplicate += 1;
    }
  }
  return { sent, duplicate, targets: targets.length };
}

module.exports = {
  MESSAGES, FRAGMENTS, EVENTS, NEWS_PREFIX, COURIER_DOCS, noPhone, phoneText, vehicleOf, courierPublicOf, courierText,
  whoText, render, newsIdFor, notifyParcelStep,
};
