'use strict';
/**
 * «AVA ҳамкори» (эга 2026-12-03) — супермаркетдаги барча маҳсулот ҳамкорларники; AVA воситачи. Мавжуд ҳамкор модели
 * (supermarket.js requirePartner, таклифлар, импорт) устида — ЯНГИ ПАРАЛЛЕЛ ТИЗИМ ЭМАС (4-банд). Соф функциялар.
 *
 * CONFIRMED (эга 2026-12-03):
 *   - Ҳуқуқий мақом — 5 та: юридик шахс, ЯТТ, фермер хўжалиги, деҳқон хўжалиги, ўзини ўзи банд қилган шахс.
 *   - Ариза йўқ: супермаркет бош экранидаги «AVA ҳамкори бўлинг!» → рўйхатдан ўтиш → ДАРҲОЛ ФАОЛ (админ тўхтата олади).
 *   - Шартнома — иловада қабул қилинадиган, версияли оферта (етарли).
 *   - Маҳсулот манзили харитада мажбурий.
 *   - Тасдиқланган Улгуржи сотувчилар ҳам мақомни ЯНГИДАН танлаб офертани қабул қилади.
 *   - Ҳақни сотувчи тўлайди; тақсимлаш улуши веб админда киритилади; пулни тақсимлаш — КЕЙИН (тўлов билан).
 *   - СТИР/ЖШШИР, банк, ҳужжатлар, юридик модель — КЕЙИН (тўлов билан).
 * PROPOSED: ставка даражалари ҳамкор > гуруҳ > категория > йўналиш > умумий (энг аниқ ютади).
 *
 * Сақлаш: `sm_partners/{sellerId}` + `history/v{n}` (ўзгармас), ставкалар `settings/sm_commission` + `sm_commission_history/v{n}`.
 * Ёзиш ва ўқиш фақат CF (rules'да match йўқ = клиентга рад; 20-банд).
 */

const PARTNERS = 'sm_partners';
const COMMISSION_DOC = Object.freeze(['settings', 'sm_commission']);
const COMMISSION_HISTORY = 'sm_commission_history';
const LEGAL_STATUSES = Object.freeze(['legal_entity', 'yatt', 'farm', 'dehqon', 'self_employed']);
const PARTNER_STATUSES = Object.freeze(['active', 'suspended']);
const DISTRICT_RE = /^[a-z0-9_-]{2,40}$/;
const DIRECTION_RE = /^[a-z][a-z0-9_]{1,39}$/;
const RATE_KEY_RE = /^[A-Za-z0-9_-]{1,64}$/;
const DIRECTIONS_MAX = 20;
const RATE_MAX_BPS = 5000; // 50 % — юқори чегара (PROPOSED: хато киритишдан ҳимоя)
const RATE_ENTRIES_MAX = 500;
const RATE_LEVELS = Object.freeze(['partners', 'groups', 'categories', 'departments']);
const LEVEL_NAME = Object.freeze({ partners: 'partner', groups: 'group', categories: 'category', departments: 'department' });
// Ўзбекистон чегараси (rules wholesaleSellerLocationRequiredOk билан бир хил).
const LAT_MIN = 36;
const LAT_MAX = 46;
const LNG_MIN = 55;
const LNG_MAX = 74;

const isPlainObject = (v) => v != null && typeof v === 'object' && !Array.isArray(v);
const str = (v) => (typeof v === 'string' ? v.trim() : '');

// ══════════════════════ ОФЕРТА ══════════════════════
// Матн — ШУ ЕРДА ягона манба (клиент сервердан олади, 7-банд); версия ўзгарса — қабул қилган ҳамкор ТЎСИЛМАЙДИ,
// фақат `newerOfferAvailable` хабари (эга 2026-12-08: оферта бир марта қабул қилинади).
// Юридик матнни юрист кўриб чиқади (эга 2026-12-03: юридик модель кейин, тўлов билан) — бу умумий шартлар.
// v2 (эга 2026-12-14, «Нарх воситалари» 6-савол): 10-банд — ҳамкор нархи AVA нарх воситаларида бошқа вилоятлар
// фойдаланувчиларига ҳам кўрсатилиши мумкин (исмсиз), кескин паст нарх текширувга тушиши мумкин (sm_price_index.js).
const PARTNER_OFFER_VERSION = 'partner-offer-v2';
const PARTNER_OFFER_TEXT = Object.freeze({
  uz_Cyrl: [
    'AVA Супермаркетда сотувчи бўлиш (AVA ҳамкори) оммавий офертаси. «Ҳамкор бўлиш» тугмасини босиш билан сиз ушбу шартларни қабул қиласиз. Шартнома ADANA МЧЖ ҚК номидан тузилади.',
    '1. Сиз маҳсулотларингизни AVA платформаси орқали сотасиз; харидорга етказишни AVA курьери бажаради.',
    '2. Нархни ўзингиз белгилайсиз. Иловадаги нарх, миқдор ва маълумот тўғри ва долзарб бўлиши шарт.',
    '3. Маҳсулот сифати, яроқлилик муддати ва кафолати учун сиз жавоб берасиз; маҳсулот тавсиф ва суратга мос бўлиши керак.',
    '4. Буюртма тушгач, маҳсулотни белгиланган вақтда тайёрлаб курьерга топширасиз.',
    '5. AVA амалга оширилган савдодан воситачилик ҳақини олади. Ставка AVA админи томонидан белгиланади ва кабинетингизда кўрсатилади. Ставка ўзгарса, аввал қабул қилинган буюртмаларга эски ставка қўлланади.',
    '6. Тўловни қабул қилиш, ўзаро ҳисоб-китоб муддатлари, фискал чек ва солиқ тартиби алоҳида эълон қилинади ва шу офертанинг янги версиясида белгиланади.',
    '7. Товарни қайтариш: маҳсулот сифатсиз ёки тавсифга мос бўлмаса, харидорга пул қайтарилади.',
    '8. Харидор телефони ва манзилидан фақат шу буюртма учун фойдаланасиз.',
    '9. Шартларни бузсангиз, AVA ҳамкорликни вақтинча тўхтатиши мумкин. Ҳамкорликни истаган вақтда тугатиш мумкин; бажарилмаган буюртмалар охирига етказилади.',
    '10. Сиз белгилаган нарх AVA нарх воситаларида (масалан, «Вилоятларда нарх», «Бугун арзонлашди») бошқа вилоятлар фойдаланувчиларига ҳам кўрсатилиши мумкин. Бунда номингиз, телефонингиз ва манзилингиз кўрсатилмайди. Одатдагидан кескин паст нарх текширувга тушиши мумкин.',
  ],
  uz_Latn: [
    "AVA Supermarketda sotuvçi böliş (AVA hamkori) ommaviy ofertasi. «Hamkor böliş» tugmasini bosiş bilan siz uşbu şartlarni qabul qilasiz. Şartnoma ADANA MÇJ QK nomidan tuziladi.",
    "1. Siz mahsulotlaringizni AVA platformasi orqali sotasiz; xaridorga yetkazişni AVA kuryeri bajaradi.",
    "2. Narxni özingiz belgilaysiz. Ilovadagi narx, miqdor va ma'lumot töğri va dolzarb bölişi şart.",
    "3. Mahsulot sifati, yaroqlilik muddati va kafolati uçun siz javob berasiz; mahsulot tavsif va suratga mos bölişi kerak.",
    "4. Buyurtma tuşgaç, mahsulotni belgilangan vaqtda tayyorlab kuryerga topşirasiz.",
    "5. AVA amalga oşirilgan savdodan vositaçilik haqini oladi. Stavka AVA admini tomonidan belgilanadi va kabinetingizda körsatiladi. Stavka özgarsa, avval qabul qilingan buyurtmalarga eski stavka qöllanadi.",
    "6. Tölovni qabul qiliş, özaro hisob-kitob muddatlari, fiskal çek va soliq tartibi alohida e'lon qilinadi va şu ofertaning yangi versiyasida belgilanadi.",
    "7. Tovarni qaytariş: mahsulot sifatsiz yoki tavsifga mos bölmasa, xaridorga pul qaytariladi.",
    "8. Xaridor telefoni va manzilidan faqat şu buyurtma uçun foydalanasiz.",
    "9. Şartlarni buzsangiz, AVA hamkorlikni vaqtinça töxtatişi mumkin. Hamkorlikni istagan vaqtda tugatiş mumkin; bajarilmagan buyurtmalar oxiriga yetkaziladi.",
    "10. Siz belgilagan narx AVA narx vositalarida (masalan, «Viloyatlarda narx», «Bugun arzonlaşdi») boşqa viloyatlar foydalanuvçilariga ham körsatilişi mumkin. Bunda nomingiz, telefoningiz va manzilingiz körsatilmaydi. Odatdagidan keskin past narx tekşiruvga tuşişi mumkin.",
  ],
  ru: [
    'Публичная оферта для продавцов AVA Супермаркета (партнёр AVA). Нажимая «Стать партнёром», вы принимаете эти условия. Договор заключается от имени ООО СП «ADANA».',
    '1. Вы продаёте свои товары через платформу AVA; доставку покупателю выполняет курьер AVA.',
    '2. Цену устанавливаете вы. Цена, количество и сведения в приложении должны быть верными и актуальными.',
    '3. Вы отвечаете за качество, срок годности и гарантию товара; товар должен соответствовать описанию и фото.',
    '4. После заказа вы готовите товар и передаёте курьеру в установленный срок.',
    '5. AVA удерживает посредническое вознаграждение с совершённой продажи. Ставку устанавливает администратор AVA, она видна в вашем кабинете. При изменении ставки к ранее принятым заказам применяется прежняя ставка.',
    '6. Порядок приёма платежей, сроки взаиморасчётов, фискальные чеки и налоги будут объявлены отдельно и закреплены в новой версии этой оферты.',
    '7. Возврат: если товар некачественный или не соответствует описанию, покупателю возвращаются деньги.',
    '8. Телефон и адрес покупателя используются только для этого заказа.',
    '9. При нарушении условий AVA может временно приостановить партнёрство. Партнёрство можно прекратить в любое время; принятые заказы выполняются до конца.',
    '10. Установленная вами цена может показываться в ценовых инструментах AVA (например, «Цены по областям», «Сегодня подешевело») пользователям других областей. Ваше имя, телефон и адрес при этом не показываются. Резко заниженная цена может быть отправлена на проверку.',
  ],
});

// ══════════════════════ РЎЙХАТДАН ЎТИШ ══════════════════════
const REG_KEYS = ['legalStatus', 'companyName', 'ownerName', 'regionId', 'districtId', 'address', 'lat', 'lng', 'directions', 'stir', 'businessId'];

/**
 * Дўкон номи ва жойи (вилоят, туман, манзил, харитадаги нуқта) — ЯГОНА қоида (эга 2026-12-25): ўзи рўйхатдан ўтиш
 * (validateRegistration) ва админ рухсатидан кейинги қисқа созлаш (validateGrantSetup) бир хил текширади.
 */
function companyNameOf(d, err) {
  const companyName = str(d.companyName);
  if (companyName.length < 2 || companyName.length > 120) err('COMPANY_NAME_INVALID', 'companyName');
  return companyName;
}
function placeFieldsOf(d, err) {
  const regionId = str(d.regionId);
  if (!DISTRICT_RE.test(regionId)) err('REGION_INVALID', 'regionId');
  const districtId = str(d.districtId);
  if (!DISTRICT_RE.test(districtId)) err('DISTRICT_INVALID', 'districtId');
  const address = str(d.address);
  if (address.length < 5 || address.length > 300) err('ADDRESS_INVALID', 'address');
  const { lat, lng } = d;
  if (typeof lat !== 'number' || typeof lng !== 'number' || !Number.isFinite(lat) || !Number.isFinite(lng)
      || lat < LAT_MIN || lat > LAT_MAX || lng < LNG_MIN || lng > LNG_MAX) err('LOCATION_REQUIRED', 'lat');
  return { regionId, districtId, address, lat, lng };
}

/**
 * Рўйхатдан ўтиш маълумоти (соф). departmentIds — таксономиядаги йўналишлар (бўш — текширилмайди эмас: рад).
 * @returns {{ok:boolean, errors:string[], value?:object}}
 */
function validateRegistration(d, { departmentIds = [] } = {}) {
  if (!isPlainObject(d)) return { ok: false, errors: ['REG_NOT_OBJECT'] };
  const errors = [];
  const err = (code, p) => { if (errors.length < 30) errors.push(p ? `${code} ${p}` : code); };
  for (const k of Object.keys(d)) if (!REG_KEYS.includes(k)) err('UNKNOWN_KEY', k);
  if (!LEGAL_STATUSES.includes(d.legalStatus)) err('LEGAL_STATUS_INVALID', 'legalStatus');
  const companyName = companyNameOf(d, err);
  const ownerName = str(d.ownerName);
  if (ownerName.length < 3 || ownerName.length > 120) err('OWNER_NAME_INVALID', 'ownerName');
  const { regionId, districtId, address, lat, lng } = placeFieldsOf(d, err);
  const dirs = Array.isArray(d.directions) ? d.directions.map(str) : null;
  if (!dirs || dirs.length < 1 || dirs.length > DIRECTIONS_MAX) err('DIRECTIONS_REQUIRED', 'directions');
  else {
    if (new Set(dirs).size !== dirs.length) err('DIRECTIONS_DUPLICATE', 'directions');
    for (const x of dirs) if (!DIRECTION_RE.test(x) || !departmentIds.includes(x)) err('DIRECTION_UNKNOWN', `directions ${x}`.slice(0, 80));
  }
  // СТИР (эга 2026-12-03: «Супермаркетга ҳамкорлик қилишда талаб қилинсин фақат»): 9 рақам, МАЖБУРИЙ — фақат шу ерда.
  const stir = str(d.stir).replace(/\s/g, '');
  if (!STIR_RE.test(stir)) err('STIR_INVALID', 'stir');
  // Ҳамкор қайси бизнес объектидан (завод/дўкон) келди — ихтиёрий боғланиш (эгалиги серверда текширилади).
  const businessId = str(d.businessId);
  if (businessId && !/^[A-Za-z0-9_-]{1,128}$/.test(businessId)) err('BUSINESS_INVALID', 'businessId');
  if (errors.length) return { ok: false, errors };
  return {
    ok: true,
    errors,
    value: {
      legalStatus: d.legalStatus, companyName, ownerName, regionId, districtId, address, lat, lng, directions: [...dirs], stir,
      ...(businessId ? { businessId } : {}),
    },
  };
}

const STIR_RE = /^\d{9}$/;

// ══════════════════════ АДМИН РУХСАТИ (эга 2026-12-25) ══════════════════════
/** Қисқа созлаш майдонлари (админ рухсат берган ҳамкор): СТИР, ҳуқуқий мақом, эга исми СЎРАЛМАЙДИ. */
const GRANT_SETUP_KEYS = Object.freeze(['companyName', 'regionId', 'districtId', 'address', 'lat', 'lng']);

/**
 * Қисқа созлаш маълумоти (соф) — қоидалар рўйхатдан ўтишдагидек (companyNameOf / placeFieldsOf).
 * @returns {{ok:boolean, errors:string[], value?:object}}
 */
function validateGrantSetup(d) {
  if (!isPlainObject(d)) return { ok: false, errors: ['REG_NOT_OBJECT'] };
  const errors = [];
  const err = (code, p) => { if (errors.length < 30) errors.push(p ? `${code} ${p}` : code); };
  const companyName = companyNameOf(d, err);
  const place = placeFieldsOf(d, err);
  if (errors.length) return { ok: false, errors };
  return { ok: true, errors, value: { companyName, ...place } };
}

/**
 * Админ танлови (соф): { directionsAll, directions[] } → текширилган танлов. «Ҳаммаси» — рўйхат шарт эмас; ҳужжатга
 * ўша пайтдаги барча йўналишлар нусхаси ёзилади (код орқага қайтарилса ҳам ҳамкор тўсилиб қолмасин), ҳисоб-китобда эса
 * directionsAll устун. Такрор id'лар бирлаштирилади.
 * @returns {{ok:true, directionsAll:boolean, directions:string[]}|{ok:false, code:string, direction?:string}}
 */
function validateDirectionChoice(d, { departmentIds = [] } = {}) {
  const x = isPlainObject(d) ? d : {};
  if (x.directionsAll === true) return { ok: true, directionsAll: true, directions: [...departmentIds] };
  if (x.directionsAll != null && x.directionsAll !== false) return { ok: false, code: 'INVALID_REQUEST' };
  const dirs = Array.isArray(x.directions) ? [...new Set(x.directions.map(str))] : null;
  if (!dirs || dirs.length < 1 || dirs.length > DIRECTIONS_MAX) return { ok: false, code: 'DIRECTIONS_REQUIRED' };
  const bad = dirs.find((v) => !DIRECTION_RE.test(v) || !departmentIds.includes(v));
  if (bad !== undefined) return { ok: false, code: 'DIRECTION_UNKNOWN', direction: bad.slice(0, 40) };
  return { ok: true, directionsAll: false, directions: dirs };
}

/** Ҳужжатдаги танлов янги танлов билан бир хилми (тартиб муҳим эмас; «Ҳаммаси»да нусха солиштирилмайди). */
function sameDirectionChoice(p, choice) {
  const x = p || {};
  if ((x.directionsAll === true) !== (choice.directionsAll === true)) return false;
  if (choice.directionsAll === true) return true;
  const a = Array.isArray(x.directions) ? x.directions : [];
  return a.length === choice.directions.length && choice.directions.every((v) => a.includes(v));
}

/** Кўринишдаги йўналишлар: «Ҳаммаси» ва жорий рўйхат берилган бўлса — жорий барча id'лар; акс ҳолда ҳужжатдагиси. */
function directionsOf(p, allDirectionIds) {
  const x = p || {};
  if (x.directionsAll === true && Array.isArray(allDirectionIds)) return [...allDirectionIds];
  return Array.isArray(x.directions) ? x.directions : [];
}

/**
 * Админ рухсати ҳолати клиентга: { byAdmin, needsSetup }. Эски ҳужжатларда grant йўқ → иккаласи false.
 * needsSetup — админ рухсат берган ФАОЛ ҳамкор қисқа созлашни (манзил + оферта) ҳали тугатмаган.
 */
function grantView(p) {
  const byAdmin = !!p && isPlainObject(p.grant) && p.grant.byAdmin === true;
  return { byAdmin, needsSetup: byAdmin && p.status === 'active' && !(p.setupDone === true && offerAccepted(p)) };
}

/**
 * Бизнес объекти (завод/дўкон, `businesses/{id}`) → рўйхатдан ўтиш формасига олдиндан тўлдириш (соф). Эга 2026-12-03
 * «барча узилишлар тузатилсин»: ном, манзил, туман, харитадаги жой иккинчи марта ёзилмасин (мақом ва СТИР — формада).
 */
function prefillFromBusiness(b) {
  const x = b || {};
  const num = (v) => (typeof v === 'number' && Number.isFinite(v) ? v : null);
  return {
    companyName: str(x.name).slice(0, 120),
    ownerName: '',
    regionId: str(x.regionId),
    districtId: str(x.districtId),
    address: str(x.address).slice(0, 300),
    lat: num(x.lat),
    lng: num(x.lng),
  };
}

/**
 * Оферта бир марта қабул қилинадими (эга 2026-12-08, CONFIRMED): сотувчи ИСТАЛГАН версияни қабул қилган бўлса — етарли;
 * янги версия уни тўсмайди (қайта қабул мажбурий эмас), қабул қилинган версия сақланади. Илгари: жорий версия шарт эди.
 */
function offerAccepted(p) {
  return !!p && !!p.acceptance && typeof p.acceptance.offerVersion === 'string' && p.acceptance.offerVersion !== '';
}

/** Янги оферта версияси бор, лекин сотувчи эскисини қабул қилган — клиент фақат ХАБАР кўрсатади (тўсмайди). */
function newerOfferAvailable(p) {
  return offerAccepted(p) && p.acceptance.offerVersion !== PARTNER_OFFER_VERSION;
}

/** Ҳамкор ҳозир сота оладими (фаол + офертани бир марта қабул қилган; эга 2026-12-08). */
function partnerActive(p) {
  return !!p && p.status === 'active' && offerAccepted(p);
}

/** Ҳамкор ҳолати клиентга (getSupermarketAccess): 'none' | 'active' | 'suspended' | 'offer_update' (оферта қабул қилинмаган). */
function partnerAccessState(p) {
  if (!p || p.status === 'deleted') return 'none';
  if (p.status === 'suspended') return 'suspended';
  // Ҳамкорликни ўзи тугатган (эга 2026-12-03) — қайта рўйхатдан ўтиши мумкин.
  if (p.status === 'left') return 'left';
  return partnerActive(p) ? 'active' : 'offer_update';
}

/** Эски Улгуржи профилидан формага олдиндан тўлдириш (мақом ЭМАС — эга: янгидан танланади). */
function prefillFromWholesale(s) {
  const x = s || {};
  const num = (v) => (typeof v === 'number' && Number.isFinite(v) ? v : null);
  return {
    companyName: str(x.companyName).slice(0, 120),
    ownerName: str(x.ownerName).slice(0, 120),
    regionId: str(x.regionId),
    districtId: str(x.districtId),
    address: str(x.address).slice(0, 300),
    lat: num(x.lat),
    lng: num(x.lng),
  };
}

/**
 * Деҳқон офертаси учун профиль кўриниши (sm_farmer_direct.offerDetailsFromProfile кутадиган шакл).
 * INFERRED: фермер ва деҳқон хўжалиги → «деҳқон», қолганлари → «қайта сотувчи» (админ шартномада ўзгартира олади).
 */
function farmerProfileView(p) {
  return {
    companyName: p.companyName, ownerName: p.ownerName, address: p.address, districtId: p.districtId, regionId: p.regionId,
    lat: p.lat, lng: p.lng, sellerType: ['farm', 'dehqon'].includes(p.legalStatus) ? '' : 'wholesaler',
  };
}

/** Таклифнинг йўналиши ҳамкор танлаганлар ичидами (категория → йўналиш таксономиядан). Йўналиши йўқ категория — рухсат. */
function directionAllowed(taxonomy, categoryId, directions) {
  const deps = Array.isArray(taxonomy && taxonomy.departments) ? taxonomy.departments : [];
  const dep = deps.find((x) => Array.isArray(x.categoryIds) && x.categoryIds.includes(categoryId));
  if (!dep) return { ok: true, departmentId: null };
  return { ok: Array.isArray(directions) && directions.includes(dep.id), departmentId: dep.id };
}

// ══════════════════════ ВОСИТАЧИЛИК ҲАҚИ (ставкалар) ══════════════════════
const RATES_KEYS = ['defaultBps', ...RATE_LEVELS];
const bpsOk = (v) => Number.isInteger(v) && v >= 0 && v <= RATE_MAX_BPS;

/**
 * Ставкалар (бутун bps, 1 % = 100): { defaultBps|null, departments{}, categories{}, groups{}, partners{} }.
 * known: { departments:[], categories:[], groups:[], partners:[] } — мавжуд id'лар (йўқ id — рад).
 */
function validateCommissionRates(r, known = {}) {
  if (!isPlainObject(r)) return { ok: false, errors: ['RATES_NOT_OBJECT'] };
  const errors = [];
  const err = (code, p) => { if (errors.length < 50) errors.push(p ? `${code} ${p}` : code); };
  for (const k of Object.keys(r)) if (!RATES_KEYS.includes(k)) err('UNKNOWN_KEY', k);
  if (r.defaultBps !== null && !bpsOk(r.defaultBps)) err('RATE_INVALID', 'defaultBps');
  for (const lvl of RATE_LEVELS) {
    const m = r[lvl];
    if (!isPlainObject(m)) { err('LEVEL_NOT_OBJECT', lvl); continue; }
    const keys = Object.keys(m);
    if (keys.length > RATE_ENTRIES_MAX) err('LEVEL_TOO_MANY', lvl);
    const ids = Array.isArray(known[lvl]) ? known[lvl] : [];
    for (const id of keys) {
      if (!RATE_KEY_RE.test(id)) { err('KEY_INVALID', `${lvl}.${id}`.slice(0, 80)); continue; }
      if (!ids.includes(id)) err('KEY_UNKNOWN', `${lvl}.${id}`.slice(0, 80));
      if (!bpsOk(m[id])) err('RATE_INVALID', `${lvl}.${id}`.slice(0, 80));
    }
  }
  return { ok: errors.length === 0, errors };
}

/** Сақланган ҳужжат → тоза ставкалар (йўқ — бўш). */
function commissionRatesOf(doc) {
  const d = isPlainObject(doc) ? doc : {};
  const out = { defaultBps: bpsOk(d.defaultBps) ? d.defaultBps : null, version: Number.isInteger(d.version) ? d.version : 0 };
  for (const lvl of RATE_LEVELS) {
    out[lvl] = {};
    if (isPlainObject(d[lvl])) for (const [k, v] of Object.entries(d[lvl])) if (bpsOk(v)) out[lvl][k] = v;
  }
  return out;
}

/**
 * Қатор учун ставка (соф): ҳамкор > гуруҳ > категория > йўналиш > умумий. Ҳеч бири йўқ → {bps:null, level:'none'}.
 */
function resolveCommission(rates, { partnerId, groupId, categoryId, departmentId }) {
  const r = rates || {};
  const pick = [
    ['partners', partnerId], ['groups', groupId], ['categories', categoryId], ['departments', departmentId],
  ];
  for (const [lvl, id] of pick) {
    if (id && r[lvl] && bpsOk(r[lvl][id])) return { bps: r[lvl][id], level: LEVEL_NAME[lvl] };
  }
  if (bpsOk(r.defaultBps)) return { bps: r.defaultBps, level: 'default' };
  return { bps: null, level: 'none' };
}

/** Ҳамкорга кўрсатиладиган ставкалар (фақат унга тегишлилари): ҳамкор махсуси + умумий + даражалар. */
function partnerRatesView(rates, partnerId) {
  const r = rates || {};
  return {
    version: r.version || 0,
    partnerBps: partnerId && r.partners && bpsOk(r.partners[partnerId]) ? r.partners[partnerId] : null,
    defaultBps: bpsOk(r.defaultBps) ? r.defaultBps : null,
    departments: { ...(r.departments || {}) },
    categories: { ...(r.categories || {}) },
    groups: { ...(r.groups || {}) },
  };
}

// ══════════════════════ БУЮРТМАДАГИ ҲАМКОР БЎЛАКЛАРИ (2-босқич, эга 2026-12-03) ══════════════════════
// Вариант (а): ҳар ҳамкор ўз бўлагини «Тайёр» қилади; ҳаммаси тайёр бўлса — буюртма АВТОМАТИК «Тайёр» (курьерларга чиқади).
// Диспетчер мавжуд админ доскасида қўлда ҳам чиқара олади.

const num6 = (v) => (typeof v === 'number' && Number.isFinite(v) ? v : null);

/**
 * Буюртма майдонлари (соф): smPartnerKeys[] (ҳамкор ўз буюртмаларини топиши учун; калит — шаффоф хеш), smParts[]
 * (ҳамкор бўлаги: номи, маҳсулотлари, ready), smPickups[] (курьерга олиш жойлари; мавжуд деҳқон нуқтаси сақланади).
 * Ҳамкор телефони/ички id — оммавий буюртма ҳужжатига ЁЗИЛМАЙДИ (sellerId — private/partner_lines да).
 */
function buildPartnerParts({ partnerLines, profiles = {}, existingPickups = [] }) {
  const keys = [];
  const byKey = {};
  for (const l of partnerLines || []) {
    if (!l || !l.partnerKey) continue;
    if (!byKey[l.partnerKey]) { byKey[l.partnerKey] = []; keys.push(l.partnerKey); }
    if (!byKey[l.partnerKey].includes(l.productId)) byKey[l.partnerKey].push(l.productId);
  }
  const pickups = [...existingPickups];
  const parts = keys.map((key) => {
    const p = profiles[key] || {};
    const label = str(p.companyName || p.ownerName).slice(0, 120);
    const lat = num6(p.lat);
    const lng = num6(p.lng);
    const address = str(p.address).slice(0, 300);
    const has = pickups.find((x) => x && x.partnerKey === key);
    const pointOk = lat != null && lng != null && !(lat === 0 && lng === 0) && address.length >= 3;
    if (has) has.itemsCount = byKey[key].length;
    else if (pointOk) pickups.push({ partnerKey: key, label, address, districtId: str(p.districtId), lat, lng, itemsCount: byKey[key].length });
    return { partnerKey: key, label, productIds: byKey[key], ready: false, readyAtMs: null, pickupMissing: !has && !pointOk };
  });
  return { smPartnerKeys: keys, smParts: parts, smPartsReady: 0, ...(pickups.length ? { smPickups: pickups } : {}) };
}

/** Буюртма ҳамкор «Тайёр» қила оладиган ҳолатдами (курьерга чиқмаган, бекор қилинмаган). */
const PART_READY_ORDER_STATUSES = Object.freeze(['new', 'accepted']);

/**
 * Ҳамкор бўлагини «Тайёр» қилиш режаси (соф). → { ok:false, code } | { ok:true, already, parts, readyCount, nextStatus|null }.
 * nextStatus: биринчи бўлак → 'accepted' (харидорга «тайёрланмоқда»); ҳаммаси тайёр ва тортиш кутилмаса → 'ready' (авто).
 * Тортиладиган маҳсулот вазни ҳали аниқланмаган бўлса (smWeighPending) — авто «Тайёр» ЙЎҚ: диспетчер тортиб чиқаради.
 */
// Авто/мануал (эга 2026-12-03): ҳамма ҳамкор тайёр бўлганда буюртма курьерга ЎЗИ чиқадими (авто) ёки диспетчер чиқарадими
// (мануал). Ҳужжат йўқ ёки autoReady ≠ false — АВТО (эга: «авто ҳам қўшилсин», «авто/мануал бўлсин»). Ёзиш — фақат CF.
const FLOW_DOC = Object.freeze(['settings', 'sm_partner_flow']);
// Қолдиқ огоҳлантириши (эга 2026-12-03 «масалан 20 % қолганда»): ҳамкор охирги киритган миқдорнинг шу фоизи. Админ ўзгартиради.
const LOW_STOCK_PCT_DEFAULT = 20;
const lowPctOk = (v) => Number.isInteger(v) && v >= 1 && v <= 90;
function partnerFlowOf(doc) {
  const d = doc && typeof doc === 'object' ? doc : {};
  return {
    autoReady: d.autoReady !== false,
    lowStockPct: lowPctOk(d.lowStockPct) ? d.lowStockPct : LOW_STOCK_PCT_DEFAULT,
    version: Number.isInteger(d.version) ? d.version : 0,
  };
}

// ══════════════════════ ҚОЛДИҚ ЎЗГАРИШИ (эга 2026-12-03) ══════════════════════
const milliOf = (v) => (typeof v === 'number' && Number.isFinite(v) ? Math.round(v * 1000) : null);

/**
 * Таклиф ҳужжати ўзгариши (соф) → нима қилиш керак:
 *  - backInStock: тугаган (stock ≤ 0 ёки out_of_stock) → яна сотувда (active, stock > 0) — навбатдаги харидорларга хабар;
 *  - lowStock: ҳамкор таклифи, база (охирги киритилган миқдор) бор, қолдиқ фоиз чегарасидан ПАСТГА ЎТДИ, ҳали огоҳлантирилмаган;
 *  - outOfStock: ҳамкор таклифи қолдиғи 0 га тушди (буюртмалар туфайли).
 * Пул эмас — миқдор; мили бирликда бутун ҳисоб.
 */
function stockTransition(before, after, pct = LOW_STOCK_PCT_DEFAULT) {
  const b = before || {};
  const a = after || {};
  const bs = milliOf(b.stock);
  const as = milliOf(a.stock);
  const out = { backInStock: false, lowStock: false, outOfStock: false };
  if (!a.smGroupId || as == null) return out;
  const wasOut = (bs != null && bs <= 0) || b.smStatus === 'out_of_stock';
  out.backInStock = wasOut && as > 0 && a.smStatus === 'active' && a.smSample !== true;
  if (a.smPartnerKey) {
    const base = milliOf(a.smStockBase);
    const limit = base != null && base > 0 ? Math.floor((base * pct) / 100) : null;
    out.lowStock = limit != null && as > 0 && as <= limit && bs != null && bs > limit && a.smLowStockAlerted !== true;
    out.outOfStock = bs != null && bs > 0 && as <= 0;
  }
  return out;
}

function planPartReady(order, partnerKey, nowMs, { autoReady = true } = {}) {
  const od = order || {};
  if (!PART_READY_ORDER_STATUSES.includes(String(od.status || ''))) return { ok: false, code: 'ORDER_STATE_LOCKED' };
  const parts = Array.isArray(od.smParts) ? od.smParts.map((x) => ({ ...x })) : [];
  const i = parts.findIndex((x) => x && x.partnerKey === partnerKey);
  if (i < 0) return { ok: false, code: 'ORDER_NOT_FOUND' };
  if (parts[i].ready === true) return { ok: true, already: true, parts, readyCount: parts.filter((x) => x.ready === true).length, nextStatus: null };
  // Ўз қаторлари (эга 2026-12-03): етишмовчилик жавоби кутилса — «Тайёр» йўқ; тортиладигани тортилмаган бўлса — вазн керак.
  const ownIds = Array.isArray(parts[i].productIds) ? parts[i].productIds : [];
  const own = (Array.isArray(od.items) ? od.items : []).filter((l) => l && ownIds.includes(l.productId) && !l.removed);
  if (own.some((l) => l.shortage && l.shortage.state === 'pending')) return { ok: false, code: 'LINE_SHORTAGE_PENDING' };
  if (own.some((l) => l.weighed === true && l.actualQty == null)) return { ok: false, code: 'WEIGHTS_REQUIRED' };
  parts[i] = { ...parts[i], ready: true, readyAtMs: nowMs };
  const readyCount = parts.filter((x) => x.ready === true).length;
  const all = parts.every((p) => partDone(p, od.items));
  let nextStatus = null;
  // Эга 2026-12-03: тортиладиган маҳсулот ҳам авто — ҳамкор вазнни киритади (smWeighPending ўша транзакциядан олдин
  // ҳисобланади); фақат бошқа сабаб (эски, диспетчер тортиши керак бўлган) қолса — диспетчер.
  if (all && autoReady && od.smWeighPending !== true && od.smShortagePending !== true) nextStatus = 'ready';
  else if (String(od.status) === 'new') nextStatus = 'accepted';
  // Диспетчер чиқариши керак: ҳаммаси тайёр, лекин авто ўчиқ ёки тортиш кутилмоқда.
  const needsDispatcher = all && nextStatus !== 'ready';
  return { ok: true, already: false, parts, readyCount, allReady: all, nextStatus, needsDispatcher };
}

/**
 * Бўлак тугадими (соф): «Тайёр» босилган ёки унинг фаол (олинмаган) қатори қолмаган — етишмовчиликда олиб ташланган ёки
 * бошқа маҳсулотга алмаштирилган (эга 2026-12-03 аудит «тузат»: алмаштирилган бўлак буюртмани тўхтатиб турмасин).
 */
function partDone(p, items) {
  if (!p) return false;
  if (p.ready === true) return true;
  const ids = Array.isArray(p.productIds) ? p.productIds : [];
  const list = Array.isArray(items) ? items : [];
  const removed = new Set(list.filter((l) => l && l.removed).map((l) => l.productId));
  const swapped = new Set(list.filter((l) => l && !l.removed && l.substitutedFrom).map((l) => l.substitutedFrom.productId));
  const active = new Set(list.filter((l) => l && !l.removed).map((l) => l.productId));
  // Ҳар маҳсулоти: олиб ташланган ёки бошқасига алмаштирилган (ва ўзи фаол қаторда йўқ).
  return ids.length > 0 && ids.every((id) => !active.has(id) && (removed.has(id) || swapped.has(id)));
}

/**
 * Қаторлар ўзгаргач (алмаштириш/етишмовчилик/олиб ташлаш) бўлаклар ва буюртма ҳолати (соф, эга 2026-12-03 аудит «тузат»).
 *  - added: [{partnerKey, productId, profile}] — бошқа (ёки ўша) ҳамкордан алмаштирилган янги қатор: бўлакка қўшилади,
 *    тайёр деган бўлак қайта «тайёр эмас» (янги маҳсулотни тайёрлаши керак), курьерга олиш нуқтаси қўшилади;
 *  - ҳаммаси тугаган бўлса — авто «Тайёр» (ёки диспетчерга хабар); янги бўлак тайёр эмас, буюртма «ready» бўлса — «accepted».
 * → { smPartnerKeys, smParts, smPartsReady, pickups, nextStatus|null, needsDispatcher, newKeys[] }
 */
function planPartsAfterAdjust(od, { items, pickups = [], added = [], autoReady = true, weighPending, shortagePending }) {
  const parts = Array.isArray(od.smParts) ? od.smParts.map((x) => ({ ...x, productIds: [...(x.productIds || [])] })) : [];
  const keys = Array.isArray(od.smPartnerKeys) ? [...od.smPartnerKeys] : [];
  const nextPickups = (Array.isArray(pickups) ? pickups : []).map((x) => ({ ...x }));
  const newKeys = [];
  for (const a of added) {
    if (!a || !a.partnerKey || !a.productId) continue;
    let part = parts.find((x) => x.partnerKey === a.partnerKey);
    if (!part) {
      const p = a.profile || {};
      const lat = num6(p.lat);
      const lng = num6(p.lng);
      const address = str(p.address).slice(0, 300);
      const pointOk = lat != null && lng != null && !(lat === 0 && lng === 0) && address.length >= 3;
      const label = str(p.companyName || p.ownerName).slice(0, 120);
      part = { partnerKey: a.partnerKey, label, productIds: [], ready: false, readyAtMs: null, pickupMissing: !pointOk };
      parts.push(part);
      if (!keys.includes(a.partnerKey)) keys.push(a.partnerKey);
      newKeys.push(a.partnerKey);
      if (pointOk && !nextPickups.some((x) => x && x.partnerKey === a.partnerKey)) {
        nextPickups.push({ partnerKey: a.partnerKey, label, address, districtId: str(p.districtId), lat, lng, itemsCount: 0 });
      }
    } else if (part.ready === true) {
      Object.assign(part, { ready: false, readyAtMs: null });
      if (!newKeys.includes(a.partnerKey)) newKeys.push(a.partnerKey);
    }
    if (!part.productIds.includes(a.productId)) part.productIds.push(a.productId);
  }
  // Олиш нуқтасидаги маҳсулот сони — фаол қаторлар бўйича (курьер рўйхати).
  const active = (Array.isArray(items) ? items : []).filter((l) => l && !l.removed);
  for (const pk of nextPickups) {
    const part = parts.find((x) => x.partnerKey === pk.partnerKey);
    if (part) pk.itemsCount = active.filter((l) => part.productIds.includes(l.productId)).length;
  }
  const readyCount = parts.filter((x) => x.ready === true).length;
  const all = parts.length > 0 && parts.every((p) => partDone(p, items));
  const status = String(od.status || '');
  let nextStatus = null;
  if (PART_READY_ORDER_STATUSES.includes(status)) {
    if (all && autoReady && !weighPending && !shortagePending) nextStatus = 'ready';
  } else if (status === 'ready' && !all) {
    nextStatus = 'accepted'; // янги бўлак тайёр эмас — курьерларга чиқиб турмасин
  }
  const wasAll = od.smAllPartsReady === true;
  const needsDispatcher = all && nextStatus !== 'ready' && status !== 'ready' && !wasAll;
  return { smPartnerKeys: keys, smParts: parts, smPartsReady: readyCount, allReady: all, pickups: nextPickups, nextStatus, needsDispatcher, newKeys };
}

// ══════════════════════ ХИЗМАТ ҲУДУДИ (эга 2026-12-03) ══════════════════════
// Ҳудуд — бутун вилоят: вилоят ичидаги барча туманларга шу вилоят ҳамкорлари маҳсулоти кўрсатилади. Қўшни вилоятнинг
// айрим туманлари ўз марказидан узоқ, бошқа вилоят марказига яқин бўлса — админ уларни ўша вилоятга бириктиради.
const SERVICE_REGIONS_DOC = Object.freeze(['settings', 'sm_service_regions']);
const SERVICE_REGION_OVERRIDES_MAX = 300;

/** Сақланган ҳужжат → {overrides: {districtId: regionId}, version}. */
function serviceRegionsOf(doc) {
  const d = isPlainObject(doc) ? doc : {};
  const overrides = {};
  if (isPlainObject(d.overrides)) {
    for (const [k, v] of Object.entries(d.overrides)) if (DISTRICT_RE.test(k) && typeof v === 'string' && DISTRICT_RE.test(v)) overrides[k] = v;
  }
  return { overrides, version: Number.isInteger(d.version) ? d.version : 0 };
}

/** Туманнинг хизмат вилояти: админ бириктирган бўлса — ўша, акс ҳолда — туманнинг ўз вилояти. */
function serviceRegionOf(districtId, geoRegionId, sr) {
  const o = sr && sr.overrides ? sr.overrides : {};
  return (districtId && o[districtId]) || String(geoRegionId || '');
}

/**
 * Админ киритган бириктиришлар: { districtId: regionId }. districts — {districtId: geoRegionId} (мавжудлари), regions — [id].
 * Туманни ўз вилоятига бириктириш маъносиз — рад (рўйхат тоза бўлсин).
 */
function validateServiceRegions(overrides, { districts = {}, regions = [] } = {}) {
  if (!isPlainObject(overrides)) return { ok: false, errors: ['OVERRIDES_NOT_OBJECT'] };
  const errors = [];
  const keys = Object.keys(overrides);
  if (keys.length > SERVICE_REGION_OVERRIDES_MAX) errors.push('TOO_MANY');
  for (const k of keys) {
    const v = overrides[k];
    if (!DISTRICT_RE.test(k) || !(k in districts)) { errors.push(`DISTRICT_UNKNOWN ${k}`.slice(0, 80)); continue; }
    if (typeof v !== 'string' || !regions.includes(v)) { errors.push(`REGION_UNKNOWN ${k}`.slice(0, 80)); continue; }
    if (districts[k] === v) errors.push(`SAME_REGION ${k}`.slice(0, 80));
  }
  return { ok: errors.length === 0, errors };
}

/**
 * Ҳамкорга кўринадиган буюртма (соф): фақат ЎЗ қаторлари; харидор телефони/манзили ЙЎҚ (40-банд — ҳамкор етказмайди).
 */
function partnerOrderView(orderId, od, partnerKey, msOf) {
  const part = (Array.isArray(od.smParts) ? od.smParts : []).find((x) => x && x.partnerKey === partnerKey) || null;
  if (!part) return null;
  const ids = Array.isArray(part.productIds) ? part.productIds : [];
  const holdBps = Number.isInteger(od.weighHoldBps) ? od.weighHoldBps : 0;
  const lines = (Array.isArray(od.items) ? od.items : []).filter((l) => l && ids.includes(l.productId)).map((l) => {
    const q = typeof l.qty === 'number' ? l.qty : null;
    // Тортишда рухсат этилган энг кўп вазн (сервер applyWeights билан бир хил: floor(q × (10000 + bps) / 10000), мили бирликда).
    const maxQty = l.weighed === true && q != null ? Math.floor((Math.round(q * 1000) * (10000 + holdBps)) / 10000) / 1000 : null;
    return {
      productId: l.productId, name: str(l.name), qty: q, unit: str(l.unit), smUnit: str(l.smUnit),
      packLabel: str(l.packLabel), weighed: l.weighed === true, removed: l.removed === true,
      qtyStep: typeof l.qtyStep === 'number' ? l.qtyStep : null, actualQty: typeof l.actualQty === 'number' ? l.actualQty : null, maxQty,
      shortage: l.shortage && l.shortage.state ? str(l.shortage.state) : null,
    };
  });
  return {
    orderId, no: orderId.slice(-6).toUpperCase(), status: str(od.status), fulfillmentStatus: str(od.fulfillmentStatus),
    createdAtMs: msOf(od.createdAt), deliveryDate: str(od.deliveryDate), ready: part.ready === true, readyAtMs: part.readyAtMs || null,
    partsTotal: Array.isArray(od.smParts) ? od.smParts.length : 1, partsReady: Number.isInteger(od.smPartsReady) ? od.smPartsReady : 0,
    weighPending: od.smWeighPending === true, allReady: od.smAllPartsReady === true, lines,
  };
}

/**
 * Ҳамкор тўлови ёзуви (private/partner_lines) — буюртма қаторлари ўзгаргач (тортиш, етишмовчилик, олиб ташлаш, алмаштириш)
 * ЯКУНИЙ миқдор/суммани акс эттирсин (эга 2026-12-03 «тузат»: кейинги тақсимлаш нотўғри бўлмасин). Соф.
 * Асл qty/total ЎЗГАРМАЙДИ (тарих); қўшилади: finalQty, finalTotal, removed?, substitutedBy?.
 * Алмаштирилган янги қатор бу ерда ҚЎШИЛМАЙДИ (сотувчи/ставка керак) — чақирувчи [newLines] билан қўшади.
 */
function syncPartnerLines(plLines, orderLines) {
  const order = Array.isArray(orderLines) ? orderLines : [];
  return (Array.isArray(plLines) ? plLines : []).map((pl) => {
    const l = order.find((x) => x && x.productId === pl.productId);
    if (!l) {
      const sub = order.find((x) => x && x.substitutedFrom && x.substitutedFrom.productId === pl.productId);
      return { ...pl, finalQty: 0, finalTotal: 0, ...(sub ? { substitutedBy: sub.productId } : { removed: true }) };
    }
    if (l.removed) return { ...pl, finalQty: 0, finalTotal: 0, removed: true };
    const finalQty = typeof l.actualQty === 'number' ? l.actualQty : (typeof l.qty === 'number' ? l.qty : pl.qty);
    let finalTotal = Number.isInteger(l.finalTotal) ? l.finalTotal : (Number.isInteger(l.total) ? l.total : pl.total);
    // «AVA устамаси» (эга 2026-12-07): харидор қатори нархи ≠ ҳамкор нархи — ҳамкор суммаси ҲАМКОР нархидан
    // (supermarket.lineTotalOf билан бир хил: round_half_up(price × qMilli / 1000)). Устамасиз — айнан эски.
    if (Number.isInteger(pl.partnerPrice) && Number.isInteger(l.price) && pl.partnerPrice !== l.price && typeof finalQty === 'number') {
      finalTotal = Math.floor((pl.partnerPrice * Math.round(finalQty * 1000) + 500) / 1000);
    }
    const out = { ...pl, finalQty, finalTotal };
    delete out.removed;
    return out;
  });
}

module.exports = {
  syncPartnerLines,
  buildPartnerParts, planPartReady, partnerOrderView, PART_READY_ORDER_STATUSES, FLOW_DOC, partnerFlowOf,
  partDone, planPartsAfterAdjust,
  SERVICE_REGIONS_DOC, SERVICE_REGION_OVERRIDES_MAX, serviceRegionsOf, serviceRegionOf, validateServiceRegions,
  LOW_STOCK_PCT_DEFAULT, stockTransition,
  PARTNERS, COMMISSION_DOC, COMMISSION_HISTORY, LEGAL_STATUSES, PARTNER_STATUSES, RATE_LEVELS, RATE_MAX_BPS,
  PARTNER_OFFER_VERSION, PARTNER_OFFER_TEXT,
  validateRegistration, partnerActive, offerAccepted, newerOfferAvailable, partnerAccessState, prefillFromWholesale, prefillFromBusiness, farmerProfileView, directionAllowed,
  STIR_RE,
  GRANT_SETUP_KEYS, validateGrantSetup, validateDirectionChoice, sameDirectionChoice, directionsOf, grantView,
  validateCommissionRates, commissionRatesOf, resolveCommission, partnerRatesView,
};
