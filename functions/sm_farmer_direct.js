'use strict';
/**
 * «Гуруч — деҳқондан тўғридан-тўғри» (эга 2026-11-29) — супермаркет ҳамкор модели устида, ЯНГИ ТИЗИМ ЭМАС (4-банд).
 *
 * CONFIRMED (эга 2026-11-29):
 *   - Алоҳида бўлим/баннер эмас: таксономиядаги гуруҳ (`rice`) ичида ҳар деҳқон таклифи алоҳида карточка.
 *   - Рўйхатда фақат AVA билан ҳамкорлик истаган ВА ШАРТНОМА тузган деҳқонлар (қайта сотувчи — алоҳида белги).
 *   - Эга 2026-12-07: гуруч ҳам ОДДИЙ маҳсулот — исталган ҳамкор шартномасиз жойлайди ва сотади (оддий қоидалар);
 *     шартнома ихтиёрий: кучдаги шартномали ҳамкор таклифигина деҳқон шартлари билан (planFarmerOrder contractedKeys).
 *   - Нархни ҳар деҳқон ўзи белгилайди. Тартиб: харидор вилоятига етказиладиган + мавжуд → нав → 1 кг нархи ўсиши.
 *   - Вилоят ичида етказиш — AVA курьери. AVA хизмат ҳақи 10 % (етказиш билан бирга), ХАРИДОРГА қўшилади
 *     (деҳқон ўз нархини тўлиқ олади) — мавжуд «etkazish haqi %» механизми (computeCharge) буюртма даражасида.
 *   - Шартнома мажбурияти 4: нарх ўзгартирилмасдан буюртма тушса — эски нархда. Кафолат муддати 30 дақиқа.
 *   - Шартнома мажбурияти 7: тайёрлаб курьерга топшириш муддати (масалан 24 соат).
 *   - «АВА махсус таклифи» белгиси: сотувчи, нарх, ҳажм, муддат очиқ.
 * Созламалар — `settings/sm_farmer_direct` (ёзиш фақат adminSetSmFarmerDirectSettings, версия + аудит). Ҳужжат йўқ → OFF.
 * Шартнома — `sm_farmer_contracts/{sellerId}` (ёзиш фақат CF; клиент ўқиш/ёзиш йўқ — rules'да match йўқ = рад).
 */

const STAGES = Object.freeze(['off', 'internal', 'public']);
const SELLER_TYPES = Object.freeze(['farmer', 'reseller']);
const CONTRACT_STATUSES = Object.freeze(['active', 'suspended', 'ended']);
const OBLIGATIONS_VERSION = 'rice-v1'; // эга 2026-11-29: 8 банд (ҳажм, манзил, нарх, эски нарх, сифат −15 %, қолдиқ, топшириш муддати, махфийлик)
const TARIFF_VERSION = 'sm-farmer-v1'; // формула: деҳқон нархи × миқдор + feeBps (AVA хизмат ҳақи, етказиш билан)
const SETTINGS_DOC = Object.freeze(['settings', 'sm_farmer_direct']);
const CONTRACTS = 'sm_farmer_contracts';
const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;
const DISTRICT_RE = /^[a-z0-9_-]{2,40}$/;
const GROUP_ID_RE = /^[a-z][a-z0-9_]{1,39}$/;
const TESTER_RE = /^998\d{9}$/;
const SETTINGS_KEYS = ['stage', 'testerIds', 'groupIds', 'feeBps', 'priceGraceMin', 'prepHours'];
const CONTRACT_KEYS = ['sellerType', 'farmName', 'contractNo', 'signedAt', 'validUntil', 'scanUrl', 'committedKg', 'grownArea', 'pickup', 'status', 'note'];
const PICKUP_KEYS = ['districtId', 'address', 'lat', 'lng'];
const EXTRA_KEYS = ['smHarvestYear', 'smPacks', 'smMinQty'];
const PACKS_MAX = 6;
const ADMIN_ROLES = Object.freeze(['admin', 'superadmin']);

const isPlainObject = (v) => v != null && typeof v === 'object' && !Array.isArray(v);
const str = (v) => (typeof v === 'string' ? v.trim() : '');

function validDateKey(s) {
  if (typeof s !== 'string' || !DATE_RE.test(s)) return false;
  const d = new Date(`${s}T00:00:00Z`);
  return !Number.isNaN(d.getTime()) && d.toISOString().slice(0, 10) === s;
}

/** 3 хонагача каср → бутун мили; нотўғри → null (supermarket.toMilli билан бир хил қоида). */
function toMilli(v) {
  if (typeof v !== 'number' || !Number.isFinite(v)) return null;
  const m = Math.round(v * 1000);
  return Math.abs(m - v * 1000) < 1e-6 ? m : null;
}

// ══════════════════════ СОЗЛАМАЛАР ══════════════════════

/** settings/sm_farmer_direct → {ok, errors}. */
function validateFarmerSettings(o) {
  const errors = [];
  const err = (c, p) => { if (errors.length < 50) errors.push(p ? `${c} ${p}` : c); };
  if (!isPlainObject(o)) return { ok: false, errors: ['SETTINGS_NOT_OBJECT'] };
  for (const k of Object.keys(o)) if (!SETTINGS_KEYS.includes(k)) err('UNKNOWN_KEY', k);
  if (!STAGES.includes(o.stage)) err('STAGE_INVALID', 'stage');
  if (!Array.isArray(o.testerIds) || o.testerIds.length > 200 || !o.testerIds.every((t) => typeof t === 'string' && TESTER_RE.test(t))) err('TESTERS_INVALID', 'testerIds');
  if (!Array.isArray(o.groupIds) || o.groupIds.length < 1 || o.groupIds.length > 20
      || !o.groupIds.every((g) => typeof g === 'string' && GROUP_ID_RE.test(g)) || new Set(o.groupIds).size !== o.groupIds.length) err('GROUPS_INVALID', 'groupIds');
  if (!Number.isInteger(o.feeBps) || o.feeBps < 0 || o.feeBps > 5000) err('FEE_INVALID', 'feeBps');
  if (!Number.isInteger(o.priceGraceMin) || o.priceGraceMin < 0 || o.priceGraceMin > 240) err('GRACE_INVALID', 'priceGraceMin');
  if (!Number.isInteger(o.prepHours) || o.prepHours < 1 || o.prepHours > 168) err('PREP_INVALID', 'prepHours');
  return { ok: errors.length === 0, errors };
}

/** Ҳужжат → нормал созлама ёки null (йўқ/бузуқ = OFF; тахмин қилинмайди). */
function farmerSettingsOf(data) {
  if (!isPlainObject(data)) return null;
  const { version, updatedAt, updatedBy, ...rest } = data;
  if (!validateFarmerSettings(rest).ok) return null;
  return { ...rest, version: Number.isInteger(version) ? version : 0 };
}

/** Шу фойдаланувчи учун очиқми: public — ҳамма; internal — admin/superadmin ёки тестер. */
function farmerDirectOpen(settings, { uid, role } = {}) {
  if (!settings || settings.stage === 'off') return false;
  if (settings.stage === 'public') return true;
  return ADMIN_ROLES.includes(String(role || '')) || (Array.isArray(settings.testerIds) && settings.testerIds.includes(String(uid || '')));
}

const isFarmerGroup = (settings, groupId) => !!settings && Array.isArray(settings.groupIds) && settings.groupIds.includes(String(groupId || ''));

// ══════════════════════ ШАРТНОМА ══════════════════════

/** Админ киритган шартнома (adminUpsertSmFarmerContract `contract`) → {ok, errors}. */
function validateContract(c) {
  const errors = [];
  const err = (code, p) => { if (errors.length < 50) errors.push(p ? `${code} ${p}` : code); };
  if (!isPlainObject(c)) return { ok: false, errors: ['CONTRACT_NOT_OBJECT'] };
  for (const k of Object.keys(c)) if (!CONTRACT_KEYS.includes(k)) err('UNKNOWN_KEY', k);
  if (!SELLER_TYPES.includes(c.sellerType)) err('SELLER_TYPE_INVALID', 'sellerType');
  const farm = str(c.farmName);
  if (farm.length < 2 || farm.length > 120) err('FARM_NAME_INVALID', 'farmName');
  const no = str(c.contractNo);
  if (no.length < 1 || no.length > 40) err('CONTRACT_NO_INVALID', 'contractNo');
  if (!validDateKey(c.signedAt)) err('SIGNED_AT_INVALID', 'signedAt');
  // Оммавий оферта (эга 2026-11-29): муддатсиз бўлиши мумкин — бекор қилингунча (status) кучда.
  if (c.validUntil != null && c.validUntil !== '') {
    if (!validDateKey(c.validUntil)) err('VALID_UNTIL_INVALID', 'validUntil');
    else if (validDateKey(c.signedAt) && c.validUntil < c.signedAt) err('VALID_UNTIL_BEFORE_SIGNED', 'validUntil');
  }
  if (c.scanUrl != null && c.scanUrl !== '' && !(typeof c.scanUrl === 'string' && /^https:\/\//.test(c.scanUrl) && c.scanUrl.length <= 500)) err('SCAN_URL_INVALID', 'scanUrl');
  // Ҳажм ихтиёрий (эга 2026-11-29: маълумот профилдан — профилда ҳажм йўқ; амалда деҳқон кўрсатган қолдиқ).
  if (c.committedKg != null && (!Number.isInteger(c.committedKg) || c.committedKg < 1 || c.committedKg > 10000000)) err('COMMITTED_KG_INVALID', 'committedKg');
  if (c.grownArea != null && (typeof c.grownArea !== 'string' || c.grownArea.length > 120)) err('GROWN_AREA_INVALID', 'grownArea');
  if (c.note != null && (typeof c.note !== 'string' || c.note.length > 500)) err('NOTE_INVALID', 'note');
  if (!CONTRACT_STATUSES.includes(c.status)) err('STATUS_INVALID', 'status');
  const p = c.pickup;
  if (!isPlainObject(p)) err('PICKUP_INVALID', 'pickup');
  else {
    for (const k of Object.keys(p)) if (!PICKUP_KEYS.includes(k)) err('UNKNOWN_KEY', `pickup.${k}`);
    if (typeof p.districtId !== 'string' || !DISTRICT_RE.test(p.districtId)) err('PICKUP_DISTRICT_INVALID', 'pickup.districtId');
    const a = str(p.address);
    if (a.length < 5 || a.length > 300) err('PICKUP_ADDRESS_INVALID', 'pickup.address');
    // Мажбурият 2 (аниқ манзил, курьер шу ердан олади) — харита нуқтаси ШАРТ.
    const lat = p.lat;
    const lng = p.lng;
    if (typeof lat !== 'number' || typeof lng !== 'number' || !Number.isFinite(lat) || !Number.isFinite(lng)
        || Math.abs(lat) > 90 || Math.abs(lng) > 180 || (lat === 0 && lng === 0)) err('PICKUP_POINT_INVALID', 'pickup.lat');
  }
  return { ok: errors.length === 0, errors };
}

/** Шартнома шу кун (Тошкент YYYY-MM-DD) учун кучдами. */
function contractActive(c, todayKey) {
  if (!c || c.status !== 'active' || typeof c.signedAt !== 'string' || c.signedAt > todayKey) return false;
  const until = typeof c.validUntil === 'string' ? c.validUntil : '';
  return until === '' || todayKey <= until;
}

// ══════════════════════ ОММАВИЙ ОФЕРТА (эга 2026-11-29) ══════════════════════
// Деҳқон иловада офертани тасдиқлаш билан шартнома тузади (имзо — тасдиқ). Матн — ШУ ЕРДА ягона манба (клиент сервердан
// олади, 7-банд); версия ўзгарса — қайта тасдиқ. Юридик матнни юрист кўриб чиқиши керак (UNKNOWN: қонуний талаблар).
// −15 % жарима — фақат огоҳлантириш (эга 2026-11-29: «амалда қилинмайди»); тизим ушламайди.
const OFFER_VERSION = 'rice-offer-v1';
const OFFER_TEXT = Object.freeze({
  uz_Cyrl: [
    'AVA орқали гуруч сотиш оммавий офертаси. Тасдиқлаш тугмасини босиш билан сиз шу шартларни қабул қиласиз:',
    '1. Келишилган (кўрсатилган) ҳажмдаги гуручни етказиб бериш.',
    '2. Аниқ манзилни кўрсатиш — курьер гуручни шу ердан олади.',
    '3. Бозорда нарх ўзгарса, иловадаги нархни дарҳол ўзгартириш.',
    '4. Нарх ўзгартирилмасдан буюртма тушса, гуручни шу эски нархда сотиш.',
    '5. Сифат тавсиф ва суратга мос бўлиши (нав, ҳосил йили, саралаш, синган дон улуши). Мос келмаса — харидорга пул қайтарилади ва сотилган суммадан 15 % жарима қўлланиши мумкин.',
    '6. Қолдиқни тўғри кўрсатиш: тугаса — дарҳол «тугади»; қолдиқ бор деб турган ҳолда буюртмани рад этмаслик.',
    '7. Буюртма тушгач, белгиланган вақт ичида гуручни курьерга топшириш.',
    '8. Харидор телефони ва манзилидан фақат шу буюртма учун фойдаланиш.',
    'Нархни ўзингиз белгилайсиз. Вилоят ичида етказишни AVA курьери бажаради; AVA хизмат ҳақи харидор тўловига қўшилади.',
  ],
  uz_Latn: [
    'AVA orqali guruç sotiş ommaviy ofertasi. Tasdiqlaş tugmasini bosiş bilan siz şu şartlarni qabul qilasiz:',
    "1. Kelişilgan (körsatilgan) hajmdagi guruçni yetkazib beriş.",
    "2. Aniq manzilni körsatiş — kuryer guruçni şu yerdan oladi.",
    "3. Bozorda narx özgarsa, ilovadagi narxni darhol özgartiriş.",
    "4. Narx özgartirilmasdan buyurtma tuşsa, guruçni şu eski narxda sotiş.",
    "5. Sifat tavsif va suratga mos bölişi (nav, hosil yili, saralaş, singan don uluşi). Mos kelmasa — xaridorga pul qaytariladi va sotilgan summadan 15 % jarima qöllanişi mumkin.",
    "6. Qoldiqni töğri körsatiş: tugasa — darhol «tugadi»; qoldiq bor deb turgan holda buyurtmani rad etmaslik.",
    "7. Buyurtma tuşgaç, belgilangan vaqt içida guruçni kuryerga topşiriş.",
    "8. Xaridor telefoni va manzilidan faqat şu buyurtma uçun foydalaniş.",
    "Narxni özingiz belgilaysiz. Viloyat içida yetkazişni AVA kuryeri bajaradi; AVA xizmat haqi xaridor töloviga qöşiladi.",
  ],
  ru: [
    'Публичная оферта на продажу риса через AVA. Нажимая «Подтвердить», вы принимаете условия:',
    '1. Поставлять рис в согласованном (указанном) объёме.',
    '2. Указать точный адрес — курьер забирает рис оттуда.',
    '3. При изменении рыночной цены сразу обновлять цену в приложении.',
    '4. Если заказ поступил до изменения цены — продать по прежней цене.',
    '5. Качество должно соответствовать описанию и фото (сорт, год урожая, сортировка, доля дроблёного зерна). При несоответствии покупателю возвращаются деньги и может применяться штраф 15 % от суммы продажи.',
    '6. Правильно указывать остаток: закончился — сразу «нет в наличии»; не отказывать в заказе при указанном остатке.',
    '7. После заказа передать рис курьеру в установленный срок.',
    '8. Использовать телефон и адрес покупателя только для этого заказа.',
    'Цену вы устанавливаете сами. Доставку по области выполняет курьер AVA; сервисный сбор AVA добавляется к оплате покупателя.',
  ],
});
const OFFER_DETAIL_KEYS = ['sellerType', 'farmName', 'grownArea', 'committedKg', 'pickup'];

/** Ҳамкор офертани қабул қилганда киритадиган маълумот (соф). */
function validateOfferDetails(d) {
  if (!isPlainObject(d)) return { ok: false, errors: ['DETAILS_NOT_OBJECT'] };
  const extra = Object.keys(d).filter((k) => !OFFER_DETAIL_KEYS.includes(k)).map((k) => `UNKNOWN_KEY ${k}`);
  const probe = { ...d, contractNo: 'OFFER', signedAt: '2026-01-01', status: 'active' };
  const r = validateContract(probe);
  const errors = [...extra, ...r.errors];
  if (typeof d.grownArea !== 'string' || str(d.grownArea).length < 3) errors.push('GROWN_AREA_INVALID grownArea');
  return { ok: errors.length === 0, errors };
}

/**
 * Эга 2026-11-29: оферта маълумоти фойдаланувчи ПРОФИЛИДАН (wholesale_sellers + geo) — деҳқон фақат имзолайди (соф).
 * Мақом (INFERRED): профил sellerType 'wholesaler' (Оптовик) → қайта сотувчи; бошқаси (ишлаб чиқарувчи, ЯТТ, бўш) → деҳқон;
 * админ реестрда ўзгартира олади. Етишмаса — missing (клиент «профилни тўлдиринг» дейди).
 * @returns {{details, missing:string[]}}
 */
function offerDetailsFromProfile(seller, district, region) {
  const s = seller || {};
  const nm = (g) => str(g && (g.nameUz || g.name));
  const lat = typeof s.lat === 'number' ? s.lat : NaN;
  const lng = typeof s.lng === 'number' ? s.lng : NaN;
  const pointOk = Number.isFinite(lat) && Number.isFinite(lng) && Math.abs(lat) <= 90 && Math.abs(lng) <= 180 && !(lat === 0 && lng === 0);
  const farmName = (str(s.companyName) || str(s.ownerName)).slice(0, 120);
  const address = str(s.address).slice(0, 300);
  const districtId = str(s.districtId);
  const missing = [];
  if (farmName.length < 2) missing.push('name');
  if (address.length < 5) missing.push('address');
  if (!DISTRICT_RE.test(districtId) || !district) missing.push('district');
  if (!pointOk) missing.push('location');
  const grownArea = [nm(district), nm(region)].filter(Boolean).join(', ').slice(0, 120);
  return {
    missing,
    details: {
      sellerType: s.sellerType === 'wholesaler' ? 'reseller' : 'farmer',
      farmName,
      grownArea,
      pickup: { districtId, address, lat, lng },
    },
  };
}

/** Оферта рақами — сотувчи калитидан детерминистик (такрор тасдиқ янги рақам ясамайди). */
const offerContractNo = (partnerKey) => `OF-${String(partnerKey || '').slice(0, 8).toUpperCase()}`;

// ══════════════════════ ТОПШИРИШ МУДДАТИ (мажбурият 7, эга 2026-11-29 «тузат») ══════════════════════
const PREP_STATES = Object.freeze(['waiting', 'overdue', 'handed', 'cancelled']);
const HANDED_STATUSES = new Set(['in_delivery', 'delivered', 'completed']);
const HANDED_FS = new Set(['courier_picked', 'arrived', 'completed']);
const PREP_REMIND_BEFORE_MS = 2 * 3600000; // муддатдан 2 соат олдин деҳқонга эслатма (PROPOSED)

/**
 * Деҳқон буюртмаси топшириш ҳолати бўйича навбатдаги амал (соф):
 *   'handed' — курьер олди; 'cancelled' — бекор; 'overdue' — муддат ўтди (бир марта); 'remind' — 2 соат қолди (бир марта); null.
 */
function prepAction(od, nowMs) {
  const st = String(od.smPrepState || '');
  if (st !== 'waiting' && st !== 'overdue') return null;
  const s = String(od.status || '');
  const fs = String(od.fulfillmentStatus || '').toLowerCase();
  if (s === 'cancelled' || s === 'rejected' || fs === 'cancelled') return 'cancelled';
  if (HANDED_STATUSES.has(s) || HANDED_FS.has(fs)) return 'handed';
  const dl = od.smPrepDeadline && typeof od.smPrepDeadline.toMillis === 'function' ? od.smPrepDeadline.toMillis() : NaN;
  if (!Number.isFinite(dl)) return null;
  if (st === 'waiting' && nowMs > dl) return 'overdue';
  if (st === 'waiting' && od.smPrepReminded !== true && dl - nowMs <= PREP_REMIND_BEFORE_MS) return 'remind';
  return null;
}

/**
 * Таклифга ёзиладиган ОММАВИЙ сотувчи нусхаси (смартфонда карточка учун). Шартнома рақами, скан, телефон,
 * аниқ манзил — ЙЎҚ (40-банд); фақат хўжалик номи, ҳудуд ва шартнома муддати.
 */
function sellerSnapshot(c, todayKey) {
  if (!c) return null;
  return {
    type: SELLER_TYPES.includes(c.sellerType) ? c.sellerType : 'reseller',
    farmName: str(c.farmName).slice(0, 120),
    regionId: str(c.pickup && c.pickup.regionId),
    districtId: str(c.pickup && c.pickup.districtId),
    grownArea: str(c.grownArea).slice(0, 120),
    contractUntil: str(c.validUntil),
    contract: contractActive(c, todayKey),
  };
}

// ══════════════════════ ТАКЛИФ ҚЎШИМЧАЛАРИ ══════════════════════

/** Ихтиёрий: smHarvestYear (бутун), smPacks (1..6 ўсувчи сон, бирлик — таклиф unit), smMinQty. */
function validateOfferExtras(o, { stepMilli } = {}) {
  const errors = [];
  const err = (code, p) => errors.push(p ? `${code} ${p}` : code);
  if (o.smHarvestYear != null && (!Number.isInteger(o.smHarvestYear) || o.smHarvestYear < 2000 || o.smHarvestYear > 2100)) err('HARVEST_YEAR_INVALID', 'offer.smHarvestYear');
  if (o.smPacks != null) {
    const ms = Array.isArray(o.smPacks) ? o.smPacks.map(toMilli) : null;
    if (!ms || ms.length < 1 || ms.length > PACKS_MAX || ms.some((m) => m == null || m <= 0 || m > 1000000 * 1000)
        || ms.some((m, i) => i > 0 && m <= ms[i - 1]) || (stepMilli && ms.some((m) => m % stepMilli !== 0))) err('PACKS_INVALID', 'offer.smPacks');
  }
  if (o.smMinQty != null) {
    const m = toMilli(o.smMinQty);
    if (m == null || m <= 0 || m > 1000000 * 1000 || (stepMilli && m % stepMilli !== 0)) err('MIN_QTY_INVALID', 'offer.smMinQty');
  }
  return errors;
}

// ══════════════════════ НАРХ КАФОЛАТИ (мажбурият 4) ══════════════════════

/**
 * Харидор кўрган нарх (seen) билан жорий нарх ўртасида қарор (соф):
 *   - seen йўқ ёки = жорий → жорий;
 *   - seen > жорий (арзонлашган) → жорий (харидор фойдасига);
 *   - seen < жорий, seen = олдинги нарх (smPrevPrice) ва ўзгариш graceMin ичида → seen (деҳқон эски нархда сотади);
 *   - акс ҳолда PRICE_CHANGED (клиент янги нархни кўрсатади).
 * Ўзбошимча seen қабул қилинмайди: фақат жорий ёки серверда сақланган олдинги нарх.
 */
function resolveSeenPrice({ current, prev, changedAtMs, seen, nowMs, graceMin }) {
  if (seen == null || seen === current) return { ok: true, price: current, honoredOld: false };
  if (!Number.isInteger(seen) || seen <= 0) return { ok: false, code: 'PRICE_CHANGED', price: current };
  if (seen > current) return { ok: true, price: current, honoredOld: false };
  const inGrace = Number.isFinite(changedAtMs) && nowMs - changedAtMs >= 0 && nowMs - changedAtMs <= graceMin * 60000;
  if (seen === prev && inGrace) return { ok: true, price: seen, honoredOld: true };
  return { ok: false, code: 'PRICE_CHANGED', price: current };
}

// ══════════════════════ БУЮРТМА РЕЖАСИ ══════════════════════

/**
 * products: {[id]: data}. Эга 2026-11-29: сават БЎЛИНМАЙДИ — битта буюртмада оддий қаторлар ва бир нечта деҳқон
 * қаторлари бўлиши мумкин. Деҳқон қатори = деҳқон гуруҳидаги ҳамкор таклифи.
 * Эга 2026-12-07 («гуруч ҳам оддий маҳсулот»): шартнома ИХТИЁРИЙ — [contractedKeys] берилса, фақат кучдаги шартномали
 * ҳамкорлар қатори деҳқон қатори (10 %, топшириш муддати, нарх кафолати); қолганлари — оддий қатор (мавжуд қоидалар).
 * `contractedKeys` йўқ (null) — гуруҳ бўйича номзодлар (шартномаларни ўқиш учун).
 * @returns {{farmer:boolean, partnerKeys:string[], farmerIds:Set<string>}}
 */
function planFarmerOrder(items, products, settings, contractedKeys = null) {
  const isF = (d) => !!d && !!d.smPartnerKey && isFarmerGroup(settings, d.smGroupId)
    && (contractedKeys == null || contractedKeys.has(d.smPartnerKey));
  const farmerIds = new Set(items.filter((it) => isF(products[it.productId])).map((it) => it.productId));
  const partnerKeys = [...new Set(items.filter((it) => farmerIds.has(it.productId)).map((it) => products[it.productId].smPartnerKey))];
  return { farmer: farmerIds.size > 0, partnerKeys, farmerIds };
}

/** Энг кам миқдор: qMilli < smMinQty → хато коди. */
function minQtyProblem(d, qMilli) {
  const m = toMilli(d && d.smMinQty);
  return m != null && m > 0 && qMilli < m ? { code: 'MIN_QTY', min: m / 1000 } : null;
}

/** «АВА махсус таклифи» ҳозир кучдами. */
function specialActive(special, nowMs) {
  return isPlainObject(special) && Number.isFinite(special.untilMs) && special.untilMs > nowMs;
}

module.exports = {
  STAGES, SELLER_TYPES, CONTRACT_STATUSES, OBLIGATIONS_VERSION, TARIFF_VERSION, SETTINGS_DOC, CONTRACTS, EXTRA_KEYS, PACKS_MAX,
  validDateKey, validateFarmerSettings, farmerSettingsOf, farmerDirectOpen, isFarmerGroup,
  validateContract, contractActive, sellerSnapshot, validateOfferExtras, resolveSeenPrice, planFarmerOrder, minQtyProblem, specialActive,
  OFFER_VERSION, OFFER_TEXT, validateOfferDetails, offerDetailsFromProfile, offerContractNo, PREP_STATES, PREP_REMIND_BEFORE_MS, prepAction,
};
