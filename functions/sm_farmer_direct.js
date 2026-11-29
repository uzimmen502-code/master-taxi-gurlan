'use strict';
/**
 * «Гуруч — деҳқондан тўғридан-тўғри» (эга 2026-11-29) — супермаркет ҳамкор модели устида, ЯНГИ ТИЗИМ ЭМАС (4-банд).
 *
 * CONFIRMED (эга 2026-11-29):
 *   - Алоҳида бўлим/баннер эмас: таксономиядаги гуруҳ (`rice`) ичида ҳар деҳқон таклифи алоҳида карточка.
 *   - Рўйхатда фақат AVA билан ҳамкорлик истаган ВА ШАРТНОМА тузган деҳқонлар (қайта сотувчи — алоҳида белги).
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
  if (!validDateKey(c.validUntil)) err('VALID_UNTIL_INVALID', 'validUntil');
  else if (validDateKey(c.signedAt) && c.validUntil < c.signedAt) err('VALID_UNTIL_BEFORE_SIGNED', 'validUntil');
  if (c.scanUrl != null && c.scanUrl !== '' && !(typeof c.scanUrl === 'string' && /^https:\/\//.test(c.scanUrl) && c.scanUrl.length <= 500)) err('SCAN_URL_INVALID', 'scanUrl');
  if (!Number.isInteger(c.committedKg) || c.committedKg < 1 || c.committedKg > 10000000) err('COMMITTED_KG_INVALID', 'committedKg');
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
  return !!c && c.status === 'active' && typeof c.signedAt === 'string' && typeof c.validUntil === 'string'
    && c.signedAt <= todayKey && todayKey <= c.validUntil;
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
 * products: {[id]: data}. Деҳқон гуруҳидаги ҳамкор таклифи бор бўлса — «деҳқон буюртмаси»: ҳамма қатор ШУ ҳамкорники ва
 * деҳқон гуруҳида бўлиши шарт (ҳар деҳқонга алоҳида буюртма: манзил, топшириш муддати алоҳида).
 * @returns {{farmer:false}|{farmer:true, partnerKey}|{error:'FARMER_ORDER_MIXED'}}
 */
function planFarmerOrder(items, products, settings) {
  const isF = (d) => !!d && !!d.smPartnerKey && isFarmerGroup(settings, d.smGroupId);
  const flags = items.map((it) => isF(products[it.productId]));
  if (!flags.some(Boolean)) return { farmer: false };
  if (!flags.every(Boolean)) return { error: 'FARMER_ORDER_MIXED' };
  const keys = new Set(items.map((it) => products[it.productId].smPartnerKey));
  if (keys.size !== 1) return { error: 'FARMER_ORDER_MIXED' };
  return { farmer: true, partnerKey: [...keys][0] };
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
};
