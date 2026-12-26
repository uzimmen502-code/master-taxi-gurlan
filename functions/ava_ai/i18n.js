'use strict';
/**
 * AVA AI агенти — сервер матнлари (эга 2026-12-15, С1–С10 / Қ1–Қ24).
 *
 * Карточка матни сўровдаги `lang`да (сукут uz_Cyrl). Ҳар тил — битта кичик жадвал (агент қоидаси).
 * Модул номлари — илованинг бош экран ёрлиқлари (`assets/lang/*.json`, калит изоҳда; wave2-base e481760a,
 * 12-15 ўқилди). Илова номни ўзгартирса — шу ер ҳам (паритет тести йўқ, ҳисоботда очиқ масала).
 */

const { LANGS } = require('./contract');

const DEFAULT_LANG = 'uz_Cyrl';

/** Сўровдаги `lang` → шартнома тили; нотаниш/йўқ → uz_Cyrl. */
function normLang(raw) {
  const s = String(raw == null ? '' : raw).trim();
  return LANGS.includes(s) ? s : DEFAULT_LANG;
}

/** Модул id → номи (3 тил). Фақат мижозга кўринадиган хизматлар (pay_*, ai_bubble, dating, tire, car_wash — йўқ). */
const MODULE_NAMES = Object.freeze({
  local_taxi: { uz_Cyrl: 'Маҳаллий такси', uz_Latn: 'Mahalliy taksi', ru: 'Местное такси' }, // home_lite_local_taxi_title
  intercity: { uz_Cyrl: 'Шаҳарлараро такси', uz_Latn: 'Şaharlararo taksi', ru: 'Междугороднее такси' }, // home_module_intercity
  marshrut: { uz_Cyrl: 'Маршрут такси', uz_Latn: 'Marşrut taksi', ru: 'Маршрутное такси' }, // home_lite_marshrut_title
  yuk_local: { uz_Cyrl: 'Юк ташиш — туман ичида', uz_Latn: 'Yuk taşiş — tuman içida', ru: 'Грузоперевозки — по району' }, // home_lite_yuk_local_title
  yuk_intercity: { uz_Cyrl: 'Юк ташиш — шаҳарлараро / халқаро', uz_Latn: 'Yuk taşiş — şaharlararo / xalqaro', ru: 'Грузоперевозки — межгород / международные' }, // home_lite_yuk_intercity_title
  supermarket: { uz_Cyrl: 'AVA Супермаркет', uz_Latn: 'AVA Supermarket', ru: 'AVA Супермаркет' }, // home_market_supermarket_title
  restaurants: { uz_Cyrl: 'Кафе-ресторанлар', uz_Latn: 'Kafe-restoranlar', ru: 'Кафе и рестораны' }, // home_lite_restaurants_title
  wholesale_market: { uz_Cyrl: 'Улгуржи бозор', uz_Latn: 'Ulgurji bozor', ru: 'Оптовый рынок' }, // home_module_wholesale
  china_market: { uz_Cyrl: 'Хитой товарлари бозори', uz_Latn: 'Xitoy tovarlari bozori', ru: 'Рынок китайских товаров' }, // home_market_china_title
  cheap_products_home: { uz_Cyrl: 'Аралаш бозор', uz_Latn: 'Aralaş bozor', ru: 'Смешанный рынок' }, // home_module_cheap_products
  electronics_market: { uz_Cyrl: 'Электроника бозори', uz_Latn: 'Elektronika bozori', ru: 'Рынок электроники' }, // home_module_electronics_market
  appliances_market: { uz_Cyrl: 'Маиший техника бозори', uz_Latn: 'Maişiy texnika bozori', ru: 'Рынок бытовой техники' }, // home_module_appliances_market
  farm_market: { uz_Cyrl: 'Деҳқон бозори', uz_Latn: 'Dehqon bozori', ru: 'Фермерский рынок' }, // home_module_farm_market
  meat_market: { uz_Cyrl: 'Гўшт бозори', uz_Latn: 'Göşt bozori', ru: 'Мясной рынок' }, // home_module_meat_market
  livestock_market: { uz_Cyrl: 'Мол бозори', uz_Latn: 'Mol bozori', ru: 'Рынок скота' }, // home_module_livestock_market
  auto_market: { uz_Cyrl: 'Мошина бозори', uz_Latn: 'Maşina bozori', ru: 'Авторынок' }, // home_module_auto_market
  // Тилла бозори (эга 2026-12-18): номи — таксономия v7 `markets.gold.names`; модул сукут ЁПИҚ (рўйхатга фақат очиқ бўлса).
  gold_market: { uz_Cyrl: 'Тилла бозори', uz_Latn: 'Tilla bozori', ru: 'Рынок золота' }, // taxonomy v7 gold.names
  realty: { uz_Cyrl: 'Уй-жой бозори', uz_Latn: 'Uy-joy bozori', ru: 'Недвижимость' }, // home_module_realty
  jobs: { uz_Cyrl: 'Эълонлар, хизматлар ва вакансиялар', uz_Latn: 'E’lonlar, xizmatlar va vakansiyalar', ru: 'Объявления, услуги и вакансии' }, // home_section_ads + home_market_services_title + vac_title
  tutors: { uz_Cyrl: 'Ўқув марказлари ва репетиторлар', uz_Latn: 'Öquv markazlari va repetitorlar', ru: 'Учебные центры и репетиторы' }, // tutor_section_title
  car_insurance: { uz_Cyrl: 'Машина суғуртаси', uz_Latn: 'Maşina suğurtasi', ru: 'Автострахование' }, // ins_home_title (қисқартирилган)
  railway_tickets: { uz_Cyrl: 'Поезд чипталари', uz_Latn: 'Poyezd çiptalari', ru: 'Билеты на поезд' }, // home_lite_railway_title
  air_tickets: { uz_Cyrl: 'Авиа билетлар', uz_Latn: 'Avia biletlar', ru: 'Авиабилеты' }, // home_lite_air_title
  logistics: { uz_Cyrl: 'Почта жўнатиш', uz_Latn: 'Poçta jönatiş', ru: 'Отправка посылок' }, // home_lite_post_title
  demand_intent: { uz_Cyrl: 'Уста чақириш', uz_Latn: 'Usta çaqiriş', ru: 'Вызвать мастера' }, // request_call_master
  bread: { uz_Cyrl: 'Нон ёпиш', uz_Latn: 'Non yopiş', ru: 'Лепёшки' }, // home_module_bread
  carpet_wash: { uz_Cyrl: 'Гилам ювиш', uz_Latn: 'Gilam yuviş', ru: 'Стирка ковров' }, // home_module_carpet
  milk: { uz_Cyrl: 'Сут қабул', uz_Latn: 'Sut qabul', ru: 'Приём молока' }, // milk_short_label
  oil_change: { uz_Cyrl: 'Мой алмаштириш', uz_Latn: 'Moy almaştiriş', ru: 'Замена масла' }, // home_module_oil_change
  // Эга 2026-12-26: бўлим номи ҳамма жойда битта — «Яқинларим — Оила шажараси» (илова `home_module_relatives` билан бир хил).
  circles: { uz_Cyrl: 'Яқинларим — Оила шажараси', uz_Latn: 'Yaqinlarim — Oila şajarasi', ru: 'Мои близкие — Семейное древо' }, // home_module_relatives
  ev_charging: { uz_Cyrl: 'EV зарядлаш станциялари', uz_Latn: 'EV zaryadlaş stansiyalari', ru: 'Зарядные станции EV' }, // home_module_ev_charging
  tv_market: { uz_Cyrl: 'AVAGRAM', uz_Latn: 'AVAGRAM', ru: 'AVAGRAM' }, // home_module_tv_market
  business_map: { uz_Cyrl: 'Заводлар, фабрикалар, цехлар', uz_Latn: 'Zavodlar, fabrikalar, sexlar', ru: 'Заводы, фабрики, цеха' }, // factory_title
});

/** Сервер ёзадиган бошқа матнлар. */
const STRINGS = Object.freeze({
  uz_Cyrl: Object.freeze({
    wallet_title: 'Ҳамён', // wlt_title
    wallet_main: 'Ҳамён баланси',
    wallet_bonus: 'AVA бонуси', // incentive_bonus_label
    currency: 'сўм', // currency_sum
    orders_title: 'Буюртмаларим',
    price_search_title: 'Нарх қидириш',
    reply_cards_fallback: 'Керакли бўлимни қуйида тайёрладим.',
  }),
  uz_Latn: Object.freeze({
    wallet_title: 'Hamyon',
    wallet_main: 'Hamyon balansi',
    wallet_bonus: 'AVA bonusi',
    currency: 'söm',
    orders_title: 'Buyurtmalarim',
    price_search_title: 'Narx qidiriş',
    reply_cards_fallback: 'Kerakli bölimni quyida tayyorladim.',
  }),
  ru: Object.freeze({
    wallet_title: 'Кошелёк',
    wallet_main: 'Баланс кошелька',
    wallet_bonus: 'Бонус AVA',
    currency: 'сум',
    orders_title: 'Мои заказы',
    price_search_title: 'Поиск цен',
    reply_cards_fallback: 'Нужный раздел — ниже.',
  }),
});

function t(lang, key) {
  const table = STRINGS[normLang(lang)];
  return (table && table[key]) || STRINGS[DEFAULT_LANG][key] || key;
}

/** Модул номи `lang`да; жадвалда йўқ — null. */
function moduleName(moduleId, lang) {
  const row = MODULE_NAMES[String(moduleId || '')];
  if (!row) return null;
  return row[normLang(lang)] || row[DEFAULT_LANG];
}

/** Бутун сўмни ўқиладиган қилиш: 1250000 → «1 250 000». */
function formatAmount(n) {
  const v = Number.isSafeInteger(n) ? n : 0;
  return String(v).replace(/\B(?=(\d{3})+(?!\d))/g, ' ');
}

module.exports = {
  DEFAULT_LANG,
  MODULE_NAMES,
  STRINGS,
  normLang,
  t,
  moduleName,
  formatAmount,
};
