'use strict';

/**
 * ОНЛАЙН ДЎКОН ҚИДИРУВИ (эга қарори 2026-10-25, 4-босқич): мавжуд глобал қидирув индекси `search_index`га
 * (янги тизим эмас, 4-банд) маҳсулот (`shop_item`) ва дўкон (`shop`: онлайн дўкон номи ва йўналишлар) ёзилади.
 *
 *  • `tv_shop_items/{id}` → `shop_item_<id>`; маҳсулотнинг ўзига ҳам `searchTokens` ёзилади — Аҳоли бозори
 *    қидируви охирги 80 та билан чекланмасин (`searchTokens array-contains`, автоматик индекс). Токенни сервер
 *    ҳисоблайди (18-банд): мижоз ёзиб қўйган «бегона» токен кейинги ёзувда тузатилади.
 *  • `tv_shops/{phone}` → `shop_<phone>` (номи); `businesses/{id}` → `shop_<id>` (йўналиш/филиал номи).
 *  • `target: {ownerPhone, businessId}` — натижа айнан шу онлайн дўконни ва йўналишни очади (филиал → отаси).
 *  • Блокланган/ўчирилган/номсиз — `active: false` (қидирувда чиқмайди); ҳужжат ўчирилса — индекс ёзуви ўчади.
 *
 * Алгоритм битта жойда: `search_tokens.js`.
 */

const { buildSearchIndexTokens } = require('./search_tokens');
const fnCaps = require('./function_caps'); // maxInstances чегаралари (эга 2026-12-06)
const { categoryOf } = require('./business_directory');
const { isPublicOwnerUid } = require('./owner_uid'); // махфийлик 2-қисм: `target.ownerUid` (эга 2026-12-15)
/**
 * Фаолият тури номлари (uz_Cyrl / uz_Latn / ru; `full` ва `short`) — СЕРВЕРДАГИ ягона манба (7-банд). Мижоз
 * `assets/lang/*.json` `business_cat_<wire>` / `business_cat_short_<wire>` билан бир хиллиги ва калитлари
 * `business_directory.js` CATEGORIES билан бир хиллиги тест билан қулфланган (test/shop_search_category.test.js).
 */
const CATEGORY_LABELS = require('./business_category_labels.json');

const SHOP_KEYWORDS = Object.freeze(['дўкон', 'dokon', "do'kon", 'магазин', 'бозор', 'bozor']);
const SERVICE_KEYWORDS = Object.freeze(['хизмат', 'xizmat', 'услуга']);
const LANGS = Object.freeze(['uz_Cyrl', 'uz_Latn', 'ru']);
/**
 * Қидирувда «дўкон/магазин/бозор» сўзлари бериладиган турлар (S6, 2026-11-03; PROPOSED — эга тасдиқлагунча):
 * савдо ва мода/кийим. Сартарош, клиника, юрист … «дўкон» эмас — улар ўз тури номи билан топилади.
 * Тури йўқ/нотаниш (эски ҳужжат) — аввалги хулқ сақланади (дўкон сўзлари).
 */
const SHOP_WORD_CATEGORIES = Object.freeze(new Set(['retail', 'fashion']));
const digits = (v) => String(v == null ? '' : v).replace(/\D/g, '');
const s = (v, max) => String(v == null ? '' : v).trim().slice(0, max);

function canonicalPhone(v) {
  const d = digits(v);
  if (d.length === 9) return `998${d}`;
  return d;
}

/** Маҳсулот токенлари (номи + тавсифи) — фақат `search_index` ёзуви учун (маҳсулот ҳужжатига ЁЗИЛМАЙДИ). */
function shopItemTokens(d) {
  return buildSearchIndexTokens(s(d.title, 200), s(d.description, 2000));
}

function shopItemToSearchEntry(id, d) {
  const title = s(d.title, 160);
  const photos = Array.isArray(d.photoUrls) ? d.photoUrls : [];
  const cover = s(photos[0] || d.photoUrl, 500);
  const owner = canonicalPhone(d.ownerPhone);
  // Хизмат (`kind: 'service'`, rules: product|service, стандарт product) — «дўкон» эмас; фақат матн (токенлар
  // номи+тавсифидан, ўзгармайди).
  const service = d.kind === 'service';
  return {
    type: 'shop_item',
    moduleId: 'cheap_products_home',
    sourceCollection: 'tv_shop_items',
    sourceId: id,
    title,
    subtitle: s(d.ownerName, 120) || (service ? 'Хизмат' : 'Онлайн дўкон'),
    price: Number.isInteger(d.price) && d.price > 0 ? d.price : null,
    imageUrl: cover,
    iconKey: 'shop',
    keywords: [...(service ? SERVICE_KEYWORDS : SHOP_KEYWORDS)],
    searchTokens: shopItemTokens(d),
    priorityBoost: 0,
    // Тилла бозори (эга 2026-12-18, D3/D12): тилла эълони ФАҚАТ ўз бозорида (ўз қидируви — market_search_tokens);
    // умумий қидирув модулни текширмайди — ёпиқ/пилот модул эълонлари ташқарига чиқмасин.
    active: d.status === 'active' && title.length > 0 && owner.length === 12 && d.market !== 'gold',
    ...(s(d.districtId, 64) ? { geo: { districtId: s(d.districtId, 64) } } : {}),
    // Махфийлик 2-қисм (эга 2026-12-15): янги илова дўконни `ownerUid` бўйича очади; `ownerPhone` — эски APK, cutoff'гача.
    target: { ownerPhone: owner, businessId: s(d.businessId, 128), ...ownerUidField(d.ownerUid, owner) },
  };
}

/** `target.ownerUid` (фақат оммага яроқли uid — owner_uid.js қоидаси); йўқ бўлса майдон ёзилмайди. */
function ownerUidField(uid, phone) {
  return isPublicOwnerUid(uid, phone) ? { ownerUid: uid } : {};
}

function tvShopToSearchEntry(phone, d, ownerUid) {
  const name = s(d.name, 160);
  return {
    type: 'shop',
    moduleId: 'cheap_products_home',
    sourceCollection: 'tv_shops',
    sourceId: phone,
    title: name,
    subtitle: 'Онлайн дўкон',
    imageUrl: '',
    iconKey: 'shop',
    keywords: [...SHOP_KEYWORDS],
    priorityBoost: 1,
    active: name.length >= 2 && d.status !== 'blocked' && canonicalPhone(phone).length === 12,
    target: { ownerPhone: canonicalPhone(phone), businessId: '', ...ownerUidField(ownerUid, canonicalPhone(phone)) },
  };
}

/** Тур номлари: аввал қисқа (uz_Cyrl, uz_Latn, ru), кейин тўлиқ; такрорсиз, тартиб барқарор. */
function categoryKeywords(category) {
  const l = category ? CATEGORY_LABELS[category] : null;
  if (!l) return [];
  return [...LANGS.map((k) => l.short[k]), ...LANGS.map((k) => l.full[k])];
}

/**
 * Бизнес объекти → `shop_<id>` (S6, 2026-11-03). `type: 'shop'` ва `moduleId` ЎЗГАРМАЙДИ (мижоз филтри
 * `search_index_repository.dart` `typeShop` + `targetOwner`). Матн тури бўйича:
 *  • keywords: аниқроқ тур (subtype) + тур номи 3 тилда (қисқа, тўлиқ) + фақат савдо/мода учун дўкон сўзлари;
 *  • subtitle: subtype → (онлайн савдо: «Онлайн дўкон») → тур номи (uz_Cyrl, «Бошқа» эмас) → манзил → охирги захира;
 *  • searchTokens: номи → subtitle → keywords → манзил (64 чегараси; номи ва тури биринчи ўринда).
 * iconKey 'shop' қолади: мижоз iconKey'ни кўрсатмайди (фақат моделда ўқилади).
 */
function businessToSearchEntry(id, d) {
  const name = s(d.name, 160);
  const owner = canonicalPhone(d.ownerId);
  const category = categoryOf(d.category);
  const shopLike = category === null || SHOP_WORD_CATEGORIES.has(category);
  const subtype = s(d.subtype, 60);
  const address = s(d.address, 200);
  const label = category ? CATEGORY_LABELS[category].short.uz_Cyrl : '';
  const subtitle = subtype
    || (d.online === true && shopLike ? 'Онлайн дўкон' : '')
    || (category && category !== 'other' ? label : '')
    || address
    || (shopLike ? 'Онлайн дўкон' : label);
  const keywords = [...new Set([subtype, ...categoryKeywords(category), ...(shopLike ? SHOP_KEYWORDS : [])]
    .map((k) => k.trim().toLowerCase()).filter(Boolean))];
  return {
    type: 'shop',
    moduleId: 'cheap_products_home',
    sourceCollection: 'businesses',
    sourceId: id,
    title: name,
    subtitle,
    imageUrl: '',
    iconKey: 'shop',
    keywords,
    searchTokens: buildSearchIndexTokens(name, subtitle, ...keywords, address),
    priorityBoost: 1,
    // Эгасиз (админ қўшган) объектнинг онлайн дўкони йўқ — қидирувдан дўкон очилмайди.
    active: name.length >= 2 && d.status !== 'blocked' && owner.length === 12,
    ...(s(d.districtId, 64) ? { geo: { districtId: s(d.districtId, 64) } } : {}),
    target: { ownerPhone: owner, businessId: s(d.branchOf, 128) || id },
  };
}

/**
 * КАФЕ-РЕСТОРАН / УЙ ОШПАЗИ (2026-10-25, Agent C): `restaurants/{rid}` → `restaurant_<rid>` (тур `restaurant`,
 * модул `restaurants`). Натижа очадиган ресторан — `sourceId` (манба ва очиладиган объект бир хил; дўкондаги каби
 * филиал→ота алмашинуви йўқ, шунинг учун `target` ёзилмайди — `upsertSearchIndexEntry` ўзгармайди).
 * Фақат `approved`, номли ва намуна ЭМАС (`isDemo` — намуна рўйхатда «бўш эмас» деб кўрсатилади, қидирувда эса
 * мижозни алдамасин, PROPOSED) ресторан фаол; тўхтатилса/ёпилса — `active: false`; ўчирилса — ёзув ўчади.
 * Манзил ва телефон индексга ЁЗИЛМАЙДИ (уй ошпазининг манзили — уйи, 40-банд).
 */
const RESTAURANT_KEYWORDS = Object.freeze(['кафе', 'kafe', 'ресторан', 'restoran', 'овқат', 'ovqat', 'таом', 'taom', 'меню', 'menyu']);
const HOME_COOK_KEYWORDS = Object.freeze(['уй овқати', 'uy ovqati', 'ошпаз', 'oshpaz', 'овқат', 'ovqat', 'таом', 'taom']);

function isHomeCookRestaurant(d) {
  if (['home', 'cafe', 'restaurant', 'chaikhana'].includes(d.venueType)) return d.venueType === 'home';
  return d.legalType === 'individual';
}

function restaurantToSearchEntry(id, d) {
  const name = s(d.name, 160);
  const home = isHomeCookRestaurant(d);
  const tags = Array.isArray(d.cuisineTags) ? d.cuisineTags.map((x) => s(x, 30)).filter(Boolean).slice(0, 3) : [];
  return {
    type: 'restaurant',
    moduleId: 'restaurants',
    sourceCollection: 'restaurants',
    sourceId: id,
    title: name,
    subtitle: home ? 'Уй ошпази' : 'Кафе-ресторан',
    imageUrl: s(d.logoUrl || d.coverUrl, 500),
    iconKey: 'restaurant',
    keywords: [...(home ? HOME_COOK_KEYWORDS : RESTAURANT_KEYWORDS), ...tags],
    priorityBoost: 1,
    active: d.status === 'approved' && d.isDemo !== true && name.length >= 2,
  };
}

/** Ресторан ҳужжатидан ИНДЕКСга таъсир қиладиган қисм (рейтинг, пауза, `publicId` ва ҳ.к. — кирмайди). */
function restaurantSearchFingerprint(d) {
  if (!d) return 'null';
  const ts = d.searchIndexedAt && typeof d.searchIndexedAt.toMillis === 'function' ? d.searchIndexedAt.toMillis() : null;
  return JSON.stringify([
    d.status || '', d.name || '', d.logoUrl || '', d.coverUrl || '', d.venueType || '', d.legalType || '',
    Array.isArray(d.cuisineTags) ? d.cuisineTags : [], d.isDemo === true, ts,
  ]);
}

/**
 * Битта ҳужжатни индекслаш (триггер ва бир марталик тўлдириш учун бир хил). [apply] `false` — фақат ҳисоблаш.
 * Эга 2026-12-06: маҳсулот ҳужжатига (`tv_shop_items.searchTokens`) ЁЗИЛМАЙДИ — бу майдоннинг ягона эгаси
 * onShopItemSearchTokens (market_search_tokens: префиксли бозор токенлари, мижоз бозор қидируви шу бўйича).
 * Бу ер бошқа қоида (buildSearchIndexTokens) билан қайтариб ёзгани учун иккала триггер бир-бирининг ёзувини
 * «фарқли» деб чексиз алмаштирарди: 11-28 дан ҳар бир триггер ~12 млн ижро, Firestore'га 24 млн ёзув, ойлик
 * тўлов чегараси 4,5 кунда тўлди. Индекс ёзуви ўз токенлари билан қолади (умумий қидирув `search_index`дан ўқийди).
 */
async function indexShopDoc(kind, id, data, deps, { apply = true } = {}) {
  const { upsertSearchIndexEntry, deleteSearchIndexEntry } = deps;
  if (kind === 'item') {
    if (!data) {
      if (apply) await deleteSearchIndexEntry('shop_item', id);
      return { entry: null, tokensUpdated: false };
    }
    const entry = shopItemToSearchEntry(id, data);
    if (apply) await upsertSearchIndexEntry(entry);
    return { entry, tokensUpdated: false };
  }
  if (kind === 'restaurant') {
    if (!data) {
      if (apply) await deleteSearchIndexEntry('restaurant', id);
      return { entry: null, tokensUpdated: false };
    }
    const entry = restaurantToSearchEntry(id, data);
    if (apply) await upsertSearchIndexEntry(entry);
    return { entry, tokensUpdated: false };
  }
  if (!data) {
    if (apply) await deleteSearchIndexEntry('shop', id);
    return { entry: null, tokensUpdated: false };
  }
  let ownerUid = '';
  if (kind === 'shop' && deps.ownerUidSvc) {
    try {
      ownerUid = await deps.ownerUidSvc.uidForPhone(id, { lookupAuth: false });
    } catch (_) {
      ownerUid = ''; // қидирув ёзуви uid'сиз ҳам тўғри (эски APK `ownerPhone` бўйича очади)
    }
  }
  const entry = kind === 'shop' ? tvShopToSearchEntry(id, data, ownerUid) : businessToSearchEntry(id, data);
  if (apply) await upsertSearchIndexEntry(entry);
  return { entry, tokensUpdated: false };
}

/** Триггерлар (v2, бошқа `search_index` триггерлари билан бир хил минтақа). */
function attachShopSearchIndex(exportsObj, deps) {
  const { onDocumentWritten } = deps;
  const log = (o) => console.log(JSON.stringify({ module: 'shop_search_index', ...o }));
  const handler = (kind, param) => async (event) => {
    const id = event.params[param];
    const after = event.data && event.data.after;
    const data = after && after.exists ? (after.data() || {}) : null;
    try {
      const out = await indexShopDoc(kind, id, data, deps);
      log({ action: `index_${kind}`, result: data ? (out.entry && out.entry.active ? 'active' : 'inactive') : 'deleted' });
    } catch (e) {
      console.error(JSON.stringify({
        module: 'shop_search_index', action: `index_${kind}`, result: 'error', errorCode: 'SHOP_SEARCH_INDEX_FAILED',
        message: String((e && e.message) || e).slice(0, 200),
      }));
    }
  };
  exportsObj.onSearchIndexShopItemWrite = onDocumentWritten(
    fnCaps.triggerV2({ document: 'tv_shop_items/{id}', region: 'europe-west1' }), handler('item', 'id'),
  );
  exportsObj.onSearchIndexTvShopWrite = onDocumentWritten(
    fnCaps.triggerV2({ document: 'tv_shops/{phone}', region: 'europe-west1' }), handler('shop', 'phone'),
  );
  exportsObj.onSearchIndexBusinessWrite = onDocumentWritten(
    fnCaps.triggerV2({ document: 'businesses/{id}', region: 'europe-west1' }), handler('business', 'id'),
  );
  // Ресторан: рейтинг/пауза/таймаут каби тез-тез ўзгарадиган майдонлар индексга таъсир қилмайди — фақат
  // индексга кирадиган қисм ўзгарганда ёзилади (36, 37-банд).
  const restaurantHandler = handler('restaurant', 'rid');
  exportsObj.onSearchIndexRestaurantWrite = onDocumentWritten(
    fnCaps.triggerV2({ document: 'restaurants/{rid}', region: 'europe-west1' }),
    async (event) => {
      const b = event.data && event.data.before;
      const a = event.data && event.data.after;
      const before = b && b.exists ? (b.data() || {}) : null;
      const after = a && a.exists ? (a.data() || {}) : null;
      if (b && restaurantSearchFingerprint(before) === restaurantSearchFingerprint(after)) {
        log({ action: 'index_restaurant', result: 'skipped' });
        return;
      }
      await restaurantHandler(event);
    },
  );
}

module.exports = {
  attachShopSearchIndex, indexShopDoc, shopItemToSearchEntry, tvShopToSearchEntry, businessToSearchEntry, shopItemTokens,
  restaurantToSearchEntry, restaurantSearchFingerprint,
};
