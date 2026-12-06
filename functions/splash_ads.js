/**
 * «Splash реклама» — СЕРВЕР (эга 2026-11-28).
 *
 * Илова очилишидаги 2 сониялик реклама ўрни. Креатив (расм ва/ёки матн, ихтиёрий ҳавола, муддат, ҳудуд,
 * оғирлик) `splash_ads/{id}` да; мижоз фақат `visible == true` ни ўқийди (rules), креативларни олдиндан
 * кешлайди ва ҲАР очилишда навбатдагисини ОҒИРЛИК бўйича (smooth weighted round-robin) кўрсатади.
 *
 * ПУЛЛИК РЕКЛАМА (эга 2026-11-28): рекламачи иловада 1/3/5/7 кун, бошланиш санаси, ҳудуд (туман(лар) / вилоят /
 * республика), креатив танлайди → нарх СЕРВЕРДА (админ версияланган тарифи: кунлик нарх × [туманлар сони] ×
 * кун, бутун сўм, `tariffVersion` сақланади) → ҲАМЁНДАН тўлов (`bonusBalance` + `wallet_ledger` +
 * `settlement_ledger` — car_insurance билан бир хил механизм; `clientRequestId` бўйича идемпотент) →
 * модерация: админ тасдиқласа — `splash_ads/{orderId}` (оғирлик = бир туманга тушадиган кунлик тўлов,
 * `weightPerDistrict`, эга 2026-11-29), рад этса — ТЎЛИҚ
 * қайтариш + сабаб + хабар. Ҳолатлар: pending → approved | rejected (17-банд).
 *
 * НАМУНА (уй) реклама (эга 2026-11-28): `house: true` + тил бўйича `imageUrls` — мижоз ФАҚАТ ҳудудда бошқа
 * реклама йўқ бўлганда кўрсатади (пуллик улушга тегмайди). Яратиш: `tools/create_splash_house_ad.js`.
 *
 * Коллекциялар (ёзиш ФАҚАТ CF):
 *   splash_ads/{id}                — оммавий креатив (рекламачи телефони ЁЗИЛМАЙДИ, 40-банд)
 *   splash_ad_stats/{adId}_{day}   — кунлик кўрсатишлар {adId, day, impressions, devices} (админ ўқийди)
 *   splash_ad_imp_log/{key}_{day}  — идемпотентлик: бир қурилма/фойдаланувчи бир кунни бир марта юборади
 *   splash_ad_orders/{orderId}     — пуллик буюртма (эгаси ва админ ўқийди — rules)
 *   splash_ad_config/main          — {stage, internalPhones, pilotDistrictIds, activeTariffVersion, maxTariffVersion}
 *   splash_ad_tariffs/v{n}         — ўзгармас тариф {version, perDay{district, region, republic}, note}
 *   splash_ad_events/{auto}        — ўзгармас ҳодисалар журнали (paid/approved/rejected)
 *
 * Арзонлик (37-банд): кўрсатишлар кунлик йиғма (кунига ≤ 1 чақирув/қурилма); мижоз ҳудуд калити
 * (`areaKeys`) бўйича фақат ўзига тегишли рекламаларни ўқийди; муддати ўтганлари кунлик `visible=false`.
 */
'use strict';

const crypto = require('crypto');
const fnCaps = require('./function_caps'); // maxInstances чегаралари (эга 2026-12-06)
const settlementLedger = require('./settlement_ledger');
const { personKeyOf, stageAllows } = require('./family_links');
const { normalizeLang } = require('./notif_i18n');

const MODULE = 'splash_ads';
const ADS = 'splash_ads';
const STATS = 'splash_ad_stats';
const IMP_LOG = 'splash_ad_imp_log';
const ORDERS = 'splash_ad_orders';
const CONFIG = 'splash_ad_config';
const CONFIG_DOC = 'main';
const TARIFFS = 'splash_ad_tariffs';
const EVENTS = 'splash_ad_events';
/** Ягона жой календари: `splash_ad_slots/{placement}` = { days: { 'YYYY-MM-DD': orderId } } (ёзиш ФАҚАТ CF). */
const SLOTS = 'splash_ad_slots';
const ADMIN_AUDIT = 'admin_audit';
const ADMIN_ROLES = Object.freeze(['admin', 'superadmin']);
const LANGS = Object.freeze(['uz_Cyrl', 'uz_Latn', 'ru']);
const STAGES = Object.freeze(['off', 'internal', 'pilot', 'public']);
const AREA_LEVELS = Object.freeze(['district', 'region', 'republic']);
/** Эга 2026-11-28: 1 / 3 / 5 / 7 кун. */
const DURATIONS = Object.freeze([1, 3, 5, 7]);
const ORDER_TRANSITIONS = Object.freeze({ pending: ['approved', 'rejected'], approved: [], rejected: [] });
const AD_ID_RE = /^[A-Za-z0-9_-]{2,40}$/;
const GEO_RE = /^[a-z0-9_-]{2,40}$/;
const DISTRICT_RE = GEO_RE;
const DAY_RE = /^\d{4}-\d{2}-\d{2}$/;
const IDEM_RE = /^[A-Za-z0-9_-]{8,64}$/;
const PHONE_RE = /^998\d{9}$/;
const STORAGE_URL_PREFIX = 'https://firebasestorage.googleapis.com/';
const TZ_OFFSET_MS = 5 * 3600000; // Тошкент
const DAY_MS = 86400000;
/**
 * Ҳар очилишда реклама (эга 2026-11-28 — аввалги 3/кун чегараси олиб ташланди). Бу — фақат ҲИСОБОТ чегараси
 * (бир қурилма бир кунда кўпи билан шунча кўрсатиш юбора олади; сохта статистикага қарши).
 */
const MAX_IMPRESSIONS_PER_DAY = 200;
const MAX_PRICE_PER_DAY = 100000000;
const MAX_WEIGHT = 100000000;
const LIMITS = Object.freeze({
  title: 80, text: 140, imageUrl: 1000, linkUrl: 500, districts: 50, regionIds: 14, priorityMax: 100, reason: 300,
  maxDurationDays: 366, statsDays: 7, statsAdsPerDay: 30, logTtlDays: 30,
  purchaseDistricts: 10, startAheadDays: 60, myOrders: 30, phones: 100, note: 200, expireBatch: 300, expirePages: 20, autoRejectBatch: 100, autoRejectPages: 5, moderators: 20,
});
const AD_KEYS = Object.freeze(['title', 'text', 'imageUrl', 'imageUrls', 'linkUrl', 'startAtMs', 'endAtMs', 'districts', 'regionIds', 'priority', 'weight', 'active', 'house']);

/**
 * Пуллик реклама ЖОЙЛАРИ (эга 2026-11-29: «“Реклама бериш” маркази»; «Бош экран тепа банери» — «қўш»).
 * Битта харид/тўлов/модерация/қайтариш механизми (шу файл) — жой фақат ҚАЙСИ тариф, ҚАЙСИ креатив ва тасдиқда
 * ҚАЙСИ оммавий коллекцияга ёзилишини белгилайди (дубликат тўлов мантиғи йўқ, 7-банд).
 *   * `splash` — эски буюртмаларда `placement` майдони йўқ = splash (орқага мослик, 26-банд).
 *   * `home_top_ticker` — бош экран тепа банери (ҳамён/баннер жойи). Оммавий ҳужжат АЛОҲИДА коллекцияда
 *     (`home_ticker_paid`): `splash_ads` га ёзилса, ЭСКИ иловалар (placement фильтрисиз) уни splash сифатида
 *     кўрсатиб юборарди; `home_ticker_ads` га ёзилса — эски иловаларда «Реклама» белгисиз админ матни бўлиб
 *     чиқарди. Тариф — ўз версияли жадвали, созлама (босқич) — ўз ҳужжати (PROPOSED 2026-11-29).
 */
const PLACEMENT_SPLASH = 'splash';
const PLACEMENT_TICKER = 'home_top_ticker';
/**
 * «Бош экран банери» (эга 2026-11-29: «маъқул», «а) кунлик тариф», «б) фақат банер расми», «расм мажбурий»,
 * «AVA ичидаги дўкони ёки бизнес саҳифаси, бўлмаса ташқи ҳавола», «истаса видео ҳам — видео AVAGram'да, банер нархига
 * киради», «иккаласи ҳам» — банер босилса саҳифа, «▶ Видео» тугмаси — видео). Оммавий ҳужжат — `home_banner_paid`
 * (эски иловалар ўқимайди). Аввалги манба (AVAGram Home тарифи клиплари) бош экран каруселларидан ажратилди.
 */
const PLACEMENT_HOME_BANNER = 'home_banner';
/**
 * ЯГОНА ЖОЙ (эга 2026-12-01: «бу ерда фақат битта реклама жойлаштирилади», «бу жой фақат бутун республикага сотилсин»):
 * `exclusive` жойда бир кунга фақат БИТТА пуллик реклама — кунлар [SLOTS] календарида буюртмага банд қилинади
 * (тўлов билан бир транзакцияда; рад — бўшатилади). Банд кунга харид — пул ЕЧИЛМАЙДИ, сервер навбатдаги
 * бўш даврни (жадвал) таклиф қилади (`SLOT_TAKEN` + `proposal`). `republicOnly` — фақат `republic` ҳудуди.
 * Эга 2026-12-01 («б) вариант»: «реклама тизим белгилаган вақтдан чиқади, модерацияни муддатга алоқаси йўқ у параллел
 * қилинади»): `exclusive` жойда оммавий ҳужжат ТЎЛОВ пайтида банд кунлар учун ёзилади — реклама модерацияни кутмасдан
 * ўз вақтида чиқади; тасдиқ даврни ўзгартирмайди; рад — реклама дарҳол олиб ташланади ва пул ТЎЛИҚ қайтади;
 * муддатида кўрилмаган буюртма автоматик рад ЭТИЛМАЙДИ.
 */
const PLACEMENTS = Object.freeze({
  [PLACEMENT_SPLASH]: Object.freeze({
    configDoc: CONFIG_DOC, tariffs: TARIFFS, publicCol: ADS, imageDir: 'platform_images/splash_ads', auditPrefix: 'splash_ad',
    exclusive: true, republicOnly: true,
  }),
  [PLACEMENT_TICKER]: Object.freeze({
    configDoc: 'home_top_ticker', tariffs: 'home_ticker_ad_tariffs', publicCol: 'home_ticker_paid',
    imageDir: 'platform_images/home_ticker_ads', auditPrefix: 'home_ticker_ad',
  }),
  [PLACEMENT_HOME_BANNER]: Object.freeze({
    configDoc: 'home_banner', tariffs: 'home_banner_ad_tariffs', publicCol: 'home_banner_paid',
    imageDir: 'platform_images/home_banner_ads', auditPrefix: 'home_banner_ad',
  }),
});
/** Банер видеоси (AVAGram клипи) сарлавҳаси чегараси; клип ID си буюртмадан детерминистик (қайта тасдиқ — ўша клип). */
const HOME_BANNER_LIMITS = Object.freeze({ videoTitle: 80, ownerName: 60 });
const SHOP_PUBLIC_ID_RE = /^[A-Za-z0-9]{10}$/;
const bannerClipIdOf = (orderId) => `hb_${orderId}`;
/** Жой: бўш/йўқ — `splash` (эски мижоз); нотаниш — null. */
function placementOf(v) {
  if (v === undefined || v === null || v === '') return PLACEMENT_SPLASH;
  return typeof v === 'string' && Object.prototype.hasOwnProperty.call(PLACEMENTS, v) ? v : null;
}
/**
 * Тепа банер креативи чегаралари (баннер 86 px: сарлавҳа 2 қатор, изоҳ 2 қатор). CONFIRMED — эга 2026-11-29 «ҳа»:
 * сарлавҳа 40, изоҳ 80, логотип 256×256, 1/3/5/7 кун, туман/вилоят/республика; нархни фақат админ қўяди — тариф
 * қўйилмагунча харид ёпиқ (эга «ок»).
 */
// Эга 2026-11-29 («маъқул»): изоҳ 80 → 35 — банерда изоҳ 1 қатор, 80 белгининг кўпи кўринмас эди (аудит №3).
const TICKER_LIMITS = Object.freeze({ title: 40, caption: 35 });

/**
 * Тасдиқ муддати (эга 2026-11-29, 5b/5c; 24 соат — PROPOSED): танланган бошланишдан шунча вақт ичида тасдиқланмаса,
 * буюртма автоматик рад этилади ва пул тўлиқ қайтади.
 */
const APPROVAL_GRACE_MS = 24 * 3600000;
const AUTO_REJECT_REASON = 'Муддатида кўриб чиқилмади / Muddatida körib çiqilmadi / Не рассмотрено вовремя';

/** Тошкент санаси ва вақти `YYYY-MM-DD HH:MM` (хабар матни учун). */
function tashkentDateTime(ms) {
  return new Date(ms + TZ_OFFSET_MS).toISOString().slice(0, 16).replace('T', ' ');
}

/**
 * НАМУНА (уй) реклама (эга 2026-11-28: «экранда намуна учун чорловчи Реклама банери»): `house: true` —
 * AVA'нинг ўз «Реклама бериш»га чорловчи креативи. Мижоз уни ФАҚАТ шу ҳудудда пуллик/оддий реклама
 * бўлмаганда кўрсатади (пуллик рекламанинг улушини олмайди). `imageUrls` — тил бўйича расм
 * ({uz_Cyrl, uz_Latn, ru}); `imageUrl` — эски мижозлар учун сукут (мажбурий, агар `imageUrls` берилса).
 */
function cleanImageUrls(v) {
  if (v === undefined) return { ok: true, value: undefined };
  if (!isObj(v)) return { ok: false, value: undefined };
  const value = {};
  for (const k of Object.keys(v)) if (!LANGS.includes(k)) return { ok: false, value: undefined };
  for (const l of LANGS) {
    const u = str(v[l]);
    if (!u) continue;
    if (!u.startsWith(STORAGE_URL_PREFIX) || u.length > LIMITS.imageUrl) return { ok: false, value: undefined };
    value[l] = u;
  }
  return { ok: true, value };
}
/** Сақланган `imageUrls` ни солиштириш шаклига (LANGS тартиби). */
const normImageUrls = (v) => { const c = cleanImageUrls(isObj(v) ? v : {}); return c.ok ? c.value : {}; };

const MSG = Object.freeze({
  UNAUTHENTICATED: ['Илтимос, тизимга киринг.', 'Iltimos, tizimga kiring.', 'Пожалуйста, войдите в систему.'],
  PERMISSION_DENIED: ['Бу амал учун рухсат йўқ.', 'Bu amal uçun ruxsat yöq.', 'Нет доступа к этому действию.'],
  SPLASH_AD_INVALID: ['Реклама маълумоти нотўғри.', "Reklama ma'lumoti notöğri.", 'Неверные данные рекламы.'],
  SPLASH_AD_NOT_FOUND: ['Реклама топилмади.', 'Reklama topilmadi.', 'Реклама не найдена.'],
  SPLASH_AD_PAID_READONLY: ['Пуллик рекламани бу ерда таҳрирлаб бўлмайди.', "Pullik reklamani bu yerda tahrirlab bölmaydi.", 'Платную рекламу здесь редактировать нельзя.'],
  INVALID_REQUEST: ['Маълумот нотўғри. Қайта уриниб кўринг.', "Ma'lumot notöğri. Qayta urinib köring.", 'Неверные данные. Попробуйте ещё раз.'],
  NOT_AVAILABLE: ['Реклама сотиб олиш ҳозирча мавжуд эмас.', 'Reklama sotib oliş hozirça mavjud emas.', 'Покупка рекламы пока недоступна.'],
  AREA_INVALID: ['Ҳудуд нотўғри танланган.', 'Hudud notöğri tanlangan.', 'Неверно выбран регион.'],
  PRICE_CHANGED: ['Нарх ўзгарди. Янги нархни кўриб чиқинг.', "Narx özgardi. Yangi narxni körib çiqing.", 'Цена изменилась. Проверьте новую цену.'],
  INSUFFICIENT_BALANCE: ['Ҳамёнда маблағ етарли эмас. Ҳамённи тўлдиринг.', 'Hamyonda mablağ yetarli emas. Hamyonni töldiring.', 'Недостаточно средств в кошельке. Пополните кошелёк.'],
  ORDER_NOT_FOUND: ['Буюртма топилмади.', 'Buyurtma topilmadi.', 'Заказ не найден.'],
  INVALID_TRANSITION: ['Бу ҳолатда амал бажариб бўлмайди.', "Bu holatda amal bajarib bölmaydi.", 'В этом статусе действие невозможно.'],
  ORDER_EXPIRED: ['Реклама муддати ўтиб кетган — рад этинг (пул қайтади).', "Reklama muddati ötib ketgan — rad eting (pul qaytadi).", 'Срок рекламы прошёл — отклоните (деньги вернутся).'],
  REASON_REQUIRED: ['Сабабини ёзинг.', 'Sababini yozing.', 'Укажите причину.'],
  TARIFF_INVALID: ['Тариф нотўғри.', 'Tarif notöğri.', 'Неверный тариф.'],
  CONFIG_INVALID: ['Созлама нотўғри.', 'Sozlama notöğri.', 'Неверные настройки.'],
  TARGET_INVALID: ['Дўкон ёки бизнес саҳифаси топилмади.', 'Dökon yoki biznes sahifasi topilmadi.', 'Магазин или страница бизнеса не найдены.'],
  AREA_REPUBLIC_ONLY: [
    'Бу реклама жойи фақат бутун республикага сотилади.',
    'Bu reklama joyi faqat butun respublikaga sotiladi.',
    'Это рекламное место продаётся только на всю республику.',
  ],
  SLOT_TAKEN: [
    'Танланган кунлар банд. Рекламангиз учун навбатдаги бўш кунлар таклиф қилинди.',
    'Tanlangan kunlar band. Reklamangiz uçun navbatdagi böş kunlar taklif qilindi.',
    'Выбранные дни заняты. Для вашей рекламы предложены ближайшие свободные дни.',
  ],
  NO_FREE_SLOT: [
    'Яқин 60 кун ичида бўш кунлар йўқ. Кейинроқ уриниб кўринг.',
    'Yaqin 60 kun içida böş kunlar yöq. Keyinroq urinib köring.',
    'В ближайшие 60 дней свободных дней нет. Попробуйте позже.',
  ],
});
const messagesOf = (code) => { const m = MSG[code] || MSG.INVALID_REQUEST; return { uz_Cyrl: m[0], uz_Latn: m[1], ru: m[2] }; };

/** Рекламачига хабар (3 тил). */
const NOTICE = Object.freeze({
  approved: {
    uz_Cyrl: { title: 'Рекламангиз тасдиқланди', body: 'Реклама {start} дан {days} кун илова очилишида кўрсатилади.' },
    uz_Latn: { title: 'Reklamangiz tasdiqlandi', body: 'Reklama {start} dan {days} kun ilova oçilişida körsatiladi.' },
    ru: { title: 'Ваша реклама одобрена', body: 'Реклама будет показываться при запуске приложения {days} дн. с {start}.' },
  },
  rejected: {
    uz_Cyrl: { title: 'Реклама рад этилди', body: 'Сабаб: {reason}. {amount} сўм ҳамёнингизга қайтарилди.' },
    uz_Latn: { title: 'Reklama rad etildi', body: "Sabab: {reason}. {amount} söm hamyoningizga qaytarildi." },
    ru: { title: 'Реклама отклонена', body: 'Причина: {reason}. {amount} сум возвращены в кошелёк.' },
  },
  // Эга 2026-11-29 (5c): муддатида кўриб чиқилмаган буюртма — автоматик рад, пул тўлиқ қайтди.
  auto_rejected: {
    uz_Cyrl: { title: 'Реклама буюртмаси бекор қилинди', body: 'Буюртмангиз муддатида кўриб чиқилмади. {amount} сўм ҳамёнингизга тўлиқ қайтарилди.' },
    uz_Latn: { title: 'Reklama buyurtmasi bekor qilindi', body: "Buyurtmangiz muddatida körib çiqilmadi. {amount} söm hamyoningizga töliq qaytarildi." },
    ru: { title: 'Заказ рекламы отменён', body: 'Ваш заказ не был рассмотрен вовремя. {amount} сум полностью возвращены в кошелёк.' },
  },
  approved_home_banner: {
    uz_Cyrl: { title: 'Рекламангиз тасдиқланди', body: 'Банерингиз {start} дан {days} кун бош экран каруселларида кўрсатилади.' },
    uz_Latn: { title: 'Reklamangiz tasdiqlandi', body: 'Banneringiz {start} dan {days} kun boş ekran karusellarida körsatiladi.' },
    ru: { title: 'Ваша реклама одобрена', body: 'Ваш баннер будет показываться в каруселях главного экрана {days} дн. с {start}.' },
  },
  approved_home_top_ticker: {
    uz_Cyrl: { title: 'Рекламангиз тасдиқланди', body: 'Реклама {start} дан {days} кун бош экран тепа банерида кўрсатилади.' },
    uz_Latn: { title: 'Reklamangiz tasdiqlandi', body: 'Reklama {start} dan {days} kun boş ekran tepa bannerida körsatiladi.' },
    ru: { title: 'Ваша реклама одобрена', body: 'Реклама будет показываться в верхнем баннере главного экрана {days} дн. с {start}.' },
  },
});
const fill = (s, p) => String(s).replace(/\{(\w+)\}/g, (_, k) => (p[k] === undefined ? '' : String(p[k])));

const isObj = (v) => v !== null && typeof v === 'object' && !Array.isArray(v);
const str = (v) => (typeof v === 'string' ? v.trim() : '');
const isInt = (v, min, max) => Number.isSafeInteger(v) && v >= min && v <= max;

/** Тошкент санаси `YYYY-MM-DD`. */
function dayKeyOf(ms) {
  return new Date(ms + TZ_OFFSET_MS).toISOString().slice(0, 10);
}
/** `YYYY-MM-DD` (Тошкент) → шу кун 00:00 миллисекунд; нотўғри сана — null. */
function dayStartMs(day) {
  if (typeof day !== 'string' || !DAY_RE.test(day)) return null;
  const [y, m, d] = day.split('-').map(Number);
  const ms = Date.UTC(y, m - 1, d);
  if (dayKeyOf(ms - TZ_OFFSET_MS) !== day) return null;
  return ms - TZ_OFFSET_MS;
}

/** Ҳудуд калитлари (мижоз сўрови учун): иккала рўйхат бўш — 'all'; акс ҳолда 'd:{id}' / 'r:{id}'. */
function areaKeysOf(districts, regionIds) {
  const d = Array.isArray(districts) ? districts : [];
  const r = Array.isArray(regionIds) ? regionIds : [];
  if (!d.length && !r.length) return ['all'];
  return [...d.map((x) => `d:${x}`), ...r.map((x) => `r:${x}`)];
}

function cleanGeoList(v, max) {
  if (v === undefined) return { ok: true, list: [] };
  if (!Array.isArray(v) || v.length > max) return { ok: false, list: [] };
  const list = [...new Set(v.map(str))].sort();
  return { ok: list.every((x) => GEO_RE.test(x)), list };
}

/**
 * Админ киритган креативни текширади. Қайтаради: {ok, errors, clean}.
 * Вақт — миллисекунд (int). Расм — фақат Firebase Storage ҳаволаси; ҳавола — фақат https.
 * `weight` — айланишдаги улуш (сўм/кун эквиваленти; пуллик рекламада = кунига тўланган сумма).
 */
function validateAd(raw) {
  const errors = [];
  if (!isObj(raw)) return { ok: false, errors: ['ad'], clean: null };
  const title = str(raw.title);
  if (!title || title.length > LIMITS.title) errors.push('title');
  const textIn = isObj(raw.text) ? raw.text : {};
  const text = {};
  for (const l of LANGS) {
    const t = str(textIn[l]);
    if (t.length > LIMITS.text) errors.push(`text.${l}`);
    if (t) text[l] = t;
  }
  const imageUrl = str(raw.imageUrl);
  if (imageUrl && (!imageUrl.startsWith(STORAGE_URL_PREFIX) || imageUrl.length > LIMITS.imageUrl)) errors.push('imageUrl');
  if (!imageUrl && !text.uz_Cyrl) errors.push('content'); // расм ёки камида кирилл матн
  const linkUrl = str(raw.linkUrl);
  if (linkUrl && (!/^https:\/\/[^\s]+$/.test(linkUrl) || linkUrl.length > LIMITS.linkUrl)) errors.push('linkUrl');
  const startAtMs = raw.startAtMs;
  const endAtMs = raw.endAtMs;
  if (!Number.isSafeInteger(startAtMs) || startAtMs <= 0) errors.push('startAtMs');
  if (!Number.isSafeInteger(endAtMs) || endAtMs <= 0) errors.push('endAtMs');
  if (Number.isSafeInteger(startAtMs) && Number.isSafeInteger(endAtMs)
    && (endAtMs <= startAtMs || endAtMs - startAtMs > LIMITS.maxDurationDays * DAY_MS)) errors.push('window');
  const d = cleanGeoList(raw.districts, LIMITS.districts);
  if (!d.ok) errors.push('districts');
  const r = cleanGeoList(raw.regionIds, LIMITS.regionIds);
  if (!r.ok) errors.push('regionIds');
  const priority = raw.priority === undefined ? 0 : raw.priority;
  if (!Number.isInteger(priority) || priority < 0 || priority > LIMITS.priorityMax) errors.push('priority');
  const weight = raw.weight === undefined ? 1 : raw.weight;
  if (!isInt(weight, 1, MAX_WEIGHT)) errors.push('weight');
  if (typeof raw.active !== 'boolean') errors.push('active');
  // Ихтиёрий (эски админ формаси юбормайди — `undefined` = мавжуд қиймат сақланади, upsert'да).
  if (raw.house !== undefined && typeof raw.house !== 'boolean') errors.push('house');
  const iu = cleanImageUrls(raw.imageUrls);
  if (!iu.ok) errors.push('imageUrls');
  else if (iu.value && Object.keys(iu.value).length && !imageUrl) errors.push('imageUrl'); // эски мижоз учун сукут расм шарт
  if (errors.length) return { ok: false, errors: [...new Set(errors)], clean: null };
  return {
    ok: true, errors: [],
    clean: {
      title, text, imageUrl, imageUrls: iu.value, linkUrl, startAtMs, endAtMs, districts: d.list, regionIds: r.list, priority, weight,
      active: raw.active, house: raw.house,
    },
  };
}

/**
 * Админ (тўғридан-тўғри) реклама ҳужжатининг майдонлари — `adminUpsertSplashAd` ва
 * `tools/create_splash_house_ad.js` учун ЯГОНА шакл (7-банд). [clean] — `validateAd(...).clean`
 * (`house`/`imageUrls` аниқланган). `version`/`updatedAt`/`createdAt` ни чақирувчи қўшади.
 */
function adminAdFields(clean, TS) {
  return {
    title: clean.title, text: clean.text, imageUrl: clean.imageUrl, imageUrls: clean.imageUrls || {}, linkUrl: clean.linkUrl,
    startAt: TS.fromMillis(clean.startAtMs), endAt: TS.fromMillis(clean.endAtMs),
    districts: clean.districts, regionIds: clean.regionIds, areaKeys: areaKeysOf(clean.districts, clean.regionIds),
    priority: clean.priority, weight: clean.weight, source: 'admin', house: clean.house === true,
    active: clean.active, visible: clean.active,
  };
}

/**
 * Мижоз юборган кунлик кўрсатишларни тозалайди: охирги [statsDays] кун (бугун ҳам), кунига ≤ 30 реклама,
 * кунига жами ≤ [MAX_IMPRESSIONS_PER_DAY]. Қайтаради: [{day, ads: {adId: n}, total}].
 */
function sanitizeImpressions(days, nowMs) {
  if (!isObj(days)) return null;
  const today = dayKeyOf(nowMs);
  const oldest = dayKeyOf(nowMs - LIMITS.statsDays * DAY_MS);
  const out = [];
  for (const [day, ads] of Object.entries(days)) {
    if (!DAY_RE.test(day) || day > today || day < oldest || !isObj(ads)) continue;
    let left = MAX_IMPRESSIONS_PER_DAY;
    const clean = {};
    for (const [adId, n] of Object.entries(ads).slice(0, LIMITS.statsAdsPerDay)) {
      if (!AD_ID_RE.test(adId) || !Number.isInteger(n) || n <= 0 || left <= 0) continue;
      const take = Math.min(n, left);
      clean[adId] = take;
      left -= take;
    }
    const total = MAX_IMPRESSIONS_PER_DAY - left;
    if (total > 0) out.push({ day, ads: clean, total });
    if (out.length >= LIMITS.statsDays + 1) break;
  }
  return out;
}

/** `startDay` дан бошлаб [n] та кетма-кет кун калити (Тошкент). Нотўғри сана — []. */
function dayRange(startDay, n) {
  const s = dayStartMs(startDay);
  if (s === null || !Number.isSafeInteger(n) || n < 1) return [];
  return Array.from({ length: n }, (_, i) => dayKeyOf(s + i * DAY_MS));
}

/**
 * Ягона жой: [taken] (`{day: orderId}`) да [fromDay] дан кейинги ([lastStartDay] гача бошланадиган) [n] кунлик биринчи
 * БЎШ давр. Қайтаради: {startDay, endDay} ёки null (ойна ичида бўш давр йўқ).
 */
function nextFreeRange(taken, fromDay, n, lastStartDay) {
  const busy = isObj(taken) ? taken : {};
  let s = dayStartMs(fromDay);
  const last = dayStartMs(lastStartDay);
  if (s === null || last === null) return null;
  for (; s <= last; s += DAY_MS) {
    const days = dayRange(dayKeyOf(s), n);
    const clash = days.findIndex((d) => busy[d]);
    if (clash < 0) return { startDay: days[0], endDay: days[days.length - 1] };
    s += clash * DAY_MS; // банд кундан кейинги кунгача сакраймиз
  }
  return null;
}

/** Банд кунлар (саралган, [fromDay] дан бошлаб) — мижозга календарь учун (кимники экани берилмайди, 40-банд). */
function busyDaysFrom(taken, fromDay) {
  return Object.keys(isObj(taken) ? taken : {}).filter((d) => DAY_RE.test(d) && d >= fromDay && taken[d]).sort();
}

/** Тариф нархи (бутун сўм): кунлик нарх × (туман бўлса — туманлар сони) × кун. Нарх йўқ — null. */
function priceOf(perDay, areaLevel, districtCount, days) {
  const base = isObj(perDay) ? perDay[areaLevel] : null;
  if (!isInt(base, 1, MAX_PRICE_PER_DAY) || !DURATIONS.includes(days)) return null;
  const units = areaLevel === 'district' ? districtCount : 1;
  if (!isInt(units, 1, LIMITS.purchaseDistricts)) return null;
  const pricePerDay = base * units;
  return { pricePerDay, amount: pricePerDay * days };
}

/**
 * Айланишдаги оғирлик (эга 2026-11-29: «кўпроқ тўлаганга фоиз нисбатида устунлик берилсин») — БИТТА ТУМАНГА
 * тўғри келадиган кунлик тўлов (бутун сўм): `pricePerDay / [қамровдаги туманлар сони]`.
 *   * туман(лар): pricePerDay = туман нархи × N → оғирлик = туман нархи (10 туман олган рекламачи ҳар бир
 *     туманда 10 баробар улуш ОЛМАЙДИ — у 10 туманга пул тўлаган, ҳар туманга бир хил);
 *   * вилоят: вилоят нархи / вилоятдаги туманлар сони;
 *   * республика: республика нархи / барча туманлар сони.
 * Мижоз ҳар бир туманда ўша туманга тушадиган рекламаларни шу оғирлик нисбатида кўрсатади. [units] — 1 дан кичик
 * ёки нотўғри бўлса 1 (ҳисоблаб бўлмаса — тўлиқ кунлик нарх; камида 1).
 */
function weightPerDistrict(pricePerDay, units) {
  const u = Number.isSafeInteger(units) && units >= 1 ? units : 1;
  const w = Math.round(pricePerDay / u);
  return Math.min(MAX_WEIGHT, Math.max(1, Number.isFinite(w) ? w : 1));
}

/** Рекламачи файли фақат ЎЗ `{dir}/{телефон}/` папкасидан (Storage rules ҳам шуни талаб қилади). */
function storageOwnedBy(url, key, dir) {
  if (typeof url !== 'string' || !url.startsWith(STORAGE_URL_PREFIX) || url.length > LIMITS.imageUrl) return false;
  return [key, key.slice(3)].some((id) => url.includes(`/o/${dir}%2F${id}%2F`));
}
/** Рекламачи расми фақат ЎЗ `ads/{телефон}/` папкасидан. */
const imageOwnedBy = (url, key) => storageOwnedBy(url, key, 'ads');

/**
 * Бош экран банери креативи (эга 2026-11-29): расм МАЖБУРИЙ (ўз `ads/{телефон}/` папкасидан; илова 1120×400 га
 * кесади); босилганда — AVA ичидаги дўкон/бизнес саҳифаси (`publicId`, `shop_links.js` доимий ҳаволаси, телефонсиз)
 * ЁКИ ташқи https ҳавола — биттаси шарт (иккаласи бўлса — дўкон устун, ҳавола сақланмайди). Ихтиёрий видео
 * (`tv_clips/{телефон}/` — AVAGram юклаш йўли) — сарлавҳа билан; тасдиқда AVAGram'да оддий реклама клипи бўлади.
 * `publicId` эгалиги CF ичида (базадан) текширилади ([preparePurchase]).
 */
function validateHomeBannerCreative(c, key, errors) {
  const imageUrl = str(c.imageUrl);
  if (!imageUrl || !imageOwnedBy(imageUrl, key)) errors.push('imageUrl');
  const publicId = str(c.publicId);
  if (publicId && !SHOP_PUBLIC_ID_RE.test(publicId)) errors.push('publicId');
  const linkUrl = publicId ? '' : str(c.linkUrl);
  if (linkUrl && (!/^https:\/\/[^\s]+$/.test(linkUrl) || linkUrl.length > LIMITS.linkUrl)) errors.push('linkUrl');
  if (!publicId && !linkUrl) errors.push('target');
  let video = null;
  if (c.video !== undefined && c.video !== null) {
    const v = isObj(c.video) ? c.video : {};
    const videoUrl = str(v.videoUrl);
    const posterUrl = str(v.posterUrl);
    const title = str(v.title);
    // Кўрсатиладиган ном (AVAGram'даги каби мижоз беради — `publishTvAd` билан бир хил ишонч даражаси).
    const ownerName = str(v.ownerName).slice(0, HOME_BANNER_LIMITS.ownerName);
    if (!storageOwnedBy(videoUrl, key, 'tv_clips')) errors.push('video.videoUrl');
    if (posterUrl && !storageOwnedBy(posterUrl, key, 'tv_clips')) errors.push('video.posterUrl');
    if (!title || title.length > HOME_BANNER_LIMITS.videoTitle) errors.push('video.title');
    // Эга 2026-11-29: AVA ижтимоий тармоқларига — фақат рекламачи розилиги билан (сукут — йўқ).
    if (v.socialConsent !== undefined && typeof v.socialConsent !== 'boolean') errors.push('video.socialConsent');
    video = { videoUrl, posterUrl, title, ownerName, socialConsent: v.socialConsent === true };
  }
  return { imageUrl, publicId, linkUrl, video };
}

/**
 * Тепа банер креативи: сарлавҳа (мажбурий, ≤ 40), изоҳ (≤ 80), ихтиёрий кичик логотип (ўз `ads/{телефон}/`
 * папкасидан), ихтиёрий https ҳавола. Рекламачи матни барча тилда ўзи ёзгандек кўрсатилади (splash билан бир хил).
 */
function validateTickerCreative(c, key, errors) {
  const title = str(c.title);
  if (!title || title.length > TICKER_LIMITS.title) errors.push('title');
  const caption = str(c.caption);
  if (caption.length > TICKER_LIMITS.caption) errors.push('caption');
  const logoUrl = str(c.logoUrl);
  if (logoUrl && !imageOwnedBy(logoUrl, key)) errors.push('logoUrl');
  const linkUrl = str(c.linkUrl);
  if (linkUrl && (!/^https:\/\/[^\s]+$/.test(linkUrl) || linkUrl.length > LIMITS.linkUrl)) errors.push('linkUrl');
  return { title, caption, logoUrl, linkUrl };
}

/** Харид сўровини текширади (география базада — CF ичида). [placement] — `placementOf` натижаси. */
function validatePurchase(raw, key, nowMs, placement = PLACEMENT_SPLASH) {
  const errors = [];
  if (!isObj(raw)) return { ok: false, errors: ['request'], clean: null };
  if (!PLACEMENTS[placement]) return { ok: false, errors: ['placement'], clean: null };
  const days = raw.days;
  if (!DURATIONS.includes(days)) errors.push('days');
  const startDay = str(raw.startDay);
  const startAtMs = dayStartMs(startDay);
  const today = dayKeyOf(nowMs);
  const lastDay = dayKeyOf(nowMs + LIMITS.startAheadDays * DAY_MS);
  if (startAtMs === null || startDay < today || startDay > lastDay) errors.push('startDay');
  const areaLevel = str(raw.areaLevel);
  if (!AREA_LEVELS.includes(areaLevel)) errors.push('areaLevel');
  let districts = [];
  let regionId = '';
  if (areaLevel === 'district') {
    const d = cleanGeoList(raw.districts, LIMITS.purchaseDistricts);
    if (!d.ok || !d.list.length) errors.push('districts');
    districts = d.list;
  } else if (areaLevel === 'region') {
    regionId = str(raw.regionId);
    if (!GEO_RE.test(regionId)) errors.push('regionId');
  }
  const c = isObj(raw.creative) ? raw.creative : {};
  const base = { days, startDay, startAtMs, endAtMs: startAtMs + days * DAY_MS, areaLevel, districts, regionId, placement };
  if (placement === PLACEMENT_TICKER || placement === PLACEMENT_HOME_BANNER) {
    // Эга 2026-11-30: тепа банер ҳам пастдаги банерлар каби расмли карусел — бир хил креатив (расм, дўкон/ҳавола,
    // ихтиёрий видео); тарифи алоҳида (қимматроқ). Аввалги сарлавҳа/изоҳ/логотип креативи (validateTickerCreative)
    // янги харидда ишлатилмайди.
    const creative = validateHomeBannerCreative(c, key, errors);
    if (errors.length) return { ok: false, errors: [...new Set(errors)], clean: null };
    return { ok: true, errors: [], clean: { ...base, creative } };
  }
  const imageUrl = str(c.imageUrl);
  if (imageUrl && !imageOwnedBy(imageUrl, key)) errors.push('imageUrl');
  const t = str(c.text);
  if (t.length > LIMITS.text) errors.push('text');
  if (!imageUrl && !t) errors.push('content');
  const linkUrl = str(c.linkUrl);
  if (linkUrl && (!/^https:\/\/[^\s]+$/.test(linkUrl) || linkUrl.length > LIMITS.linkUrl)) errors.push('linkUrl');
  if (errors.length) return { ok: false, errors: [...new Set(errors)], clean: null };
  // Рекламачи матни қандай ёзилган бўлса, барча тилда шундай кўрсатилади.
  const text = t ? { uz_Cyrl: t, uz_Latn: t, ru: t } : {};
  return { ok: true, errors: [], clean: { ...base, creative: { imageUrl, text, linkUrl } } };
}

/** Пуллик буюртма ID — эгаси + clientRequestId дан детерминистик (идемпотент; `splash_ads` ID си ҳам шу). */
function orderIdOf(key, clientRequestId) {
  return `sa${crypto.createHash('sha256').update(`${key}:${clientRequestId}`).digest('hex').slice(0, 22)}`;
}

function validateTariff(perDay) {
  const errors = [];
  if (!isObj(perDay)) return { ok: false, errors: ['perDay'], value: null };
  const value = {};
  for (const l of AREA_LEVELS) {
    if (!isInt(perDay[l], 1, MAX_PRICE_PER_DAY)) errors.push(l);
    else value[l] = perDay[l];
  }
  return { ok: !errors.length, errors, value: errors.length ? null : value };
}

function validateConfig(raw) {
  const errors = [];
  if (!isObj(raw)) return { ok: false, errors: ['config'], value: null };
  if (!STAGES.includes(raw.stage)) errors.push('stage');
  const phones = Array.isArray(raw.internalPhones) ? [...new Set(raw.internalPhones.map((p) => personKeyOf(p)).filter(Boolean))] : null;
  if (!phones || phones.length > LIMITS.phones || (raw.internalPhones || []).some((p) => !personKeyOf(p))) errors.push('internalPhones');
  const pilot = cleanGeoList(raw.pilotDistrictIds === undefined ? [] : raw.pilotDistrictIds, LIMITS.districts);
  if (!pilot.ok) errors.push('pilotDistrictIds');
  if (errors.length) return { ok: false, errors, value: null };
  return { ok: true, errors, value: { stage: raw.stage, internalPhones: phones, pilotDistrictIds: pilot.list } };
}

/** Тест учун (эмуляторда Storage йўқ): 	estOverrides.storage = {copyCreative}. Production'да бўш. */
const testOverrides = {};

function attachSplashAds(exportsObj, deps) {
  const { functions, db, admin, callerPhone, canonicalUid, requireCallerRoles, notifyUserInApp } = deps;
  const HttpsError = functions.https.HttpsError;
  const FV = admin.firestore.FieldValue;
  const TS = admin.firestore.Timestamp;
  const ts = () => FV.serverTimestamp();
  const now = () => (deps.nowMs ? deps.nowMs() : Date.now());
  const fail = (status, code, extra = {}) => new HttpsError(status, messagesOf(code).uz_Cyrl, { code, messages: messagesOf(code), ...extra });
  const log = (o) => console.log(JSON.stringify({ module: MODULE, ...o }));
  const tail = (p) => String(p || '').slice(-4);
  const reasonOf = (data) => (typeof (data && data.reason) === 'string' ? data.reason.trim().slice(0, LIMITS.reason) : '');
  const msOf = (v) => (v && typeof v.toMillis === 'function' ? v.toMillis() : (Number.isSafeInteger(v) ? v : null));

  const requireAdmin = async (context) => {
    try {
      return await requireCallerRoles(context, ADMIN_ROLES, 'Admin role required');
    } catch (e) {
      if (e instanceof HttpsError) throw fail(e.code, e.code === 'unauthenticated' ? 'UNAUTHENTICATED' : 'PERMISSION_DENIED');
      throw e;
    }
  };
  /** Пуллик харид — фақат телефон билан кирган фойдаланувчи (аноним эмас). */
  function callerKey(context) {
    if (!context || !context.auth) throw fail('unauthenticated', 'UNAUTHENTICATED');
    const key = personKeyOf(canonicalUid(callerPhone(context) || ''));
    if (!key) throw fail('unauthenticated', 'UNAUTHENTICATED');
    return key;
  }
  /** Ҳисоб ҳужжати: канон (998…) бўлса — у, йўқ бўлса — эски 9 хонали. */
  async function userDoc(key) {
    for (const id of [key, key.slice(3)]) {
      const s = await db.collection('users').doc(id).get();
      if (s.exists) return { ref: s.ref, id: s.id, data: s.data() || {} };
    }
    return null;
  }
  const balanceOf = (d) => parseInt(String((d || {}).bonusBalance ?? 0), 10) || 0;
  const configRef = (placement = PLACEMENT_SPLASH) => db.collection(CONFIG).doc(PLACEMENTS[placement].configDoc);
  /** Сўровдаги жой (`data.placement`); нотаниш — хато. */
  const placementFrom = (data) => {
    const p = placementOf(data && data.placement);
    if (!p) throw fail('invalid-argument', 'INVALID_REQUEST', { errors: ['placement'] });
    return p;
  };
  async function loadConfig(placement = PLACEMENT_SPLASH) {
    const s = await configRef(placement).get();
    const d = s.exists ? (s.data() || {}) : {};
    return {
      stage: STAGES.includes(d.stage) ? d.stage : 'off',
      internalPhones: Array.isArray(d.internalPhones) ? d.internalPhones : [],
      pilotDistrictIds: Array.isArray(d.pilotDistrictIds) ? d.pilotDistrictIds : [],
      activeTariffVersion: Number.isSafeInteger(d.activeTariffVersion) ? d.activeTariffVersion : 0,
    };
  }
  async function loadTariff(version, placement = PLACEMENT_SPLASH) {
    if (!version) return null;
    const s = await db.collection(PLACEMENTS[placement].tariffs).doc(`v${version}`).get();
    return s.exists ? (s.data() || null) : null;
  }
  async function notify(userId, lang, kind, params, orderId, placement = PLACEMENT_SPLASH) {
    const k = NOTICE[`${kind}_${placement}`] ? `${kind}_${placement}` : kind;
    const t = NOTICE[k][normalizeLang(lang)] || NOTICE[k].uz_Cyrl;
    try {
      await notifyUserInApp({
        userId, title: t.title, body: fill(t.body, params), category: 'info',
        source: `splash_ad_${kind}`, dataType: `splash_ad_${kind}`, screen: 'splash_ads_my', extraData: { orderId },
      });
    } catch (e) { log({ action: 'notify', result: 'error', errorCode: 'NOTIFY_FAILED', kind }); }
  }
  /**
   * Янги `pending` буюртма — модераторларга (эга 2026-11-29, 5a): ҳар админга иловада хабар (мавжуд
   * `notifyUserInApp`) + админ Telegram гуруҳига (мавжуд `sendAdminTelegram`, wallet_invariants билан бир хил йўл).
   * Хабарда рекламачи телефони ЙЎҚ (40-банд). Best-effort: хато харидни бузмайди. Фақат янги буюртмада чақирилади
   * (такрорий харид чақируви `duplicate` йўлидан қайтади).
   */
  async function notifyModerators(orderId, placement, { amount, days, areaLevel }) {
    const where = placement === PLACEMENT_TICKER ? 'Тепа банер рекламаси'
      : placement === PLACEMENT_HOME_BANNER ? 'Бош экран банер рекламаси' : 'Splash реклама';
    const title = `Янги реклама буюртмаси — ${where}`;
    const body = `${amount} сўм · ${days} кун · ${areaLevel} · модерация кутмоқда`;
    let notified = 0;
    try {
      const snap = await db.collection('users').where('role', 'in', ADMIN_ROLES).limit(LIMITS.moderators).get();
      await Promise.all(snap.docs.map(async (d) => {
        try {
          await notifyUserInApp({
            userId: d.id, title, body, category: 'info', source: 'splash_ad_moderation', dataType: 'splash_ad_moderation',
            screen: 'news', extraData: { orderId, placement },
          });
          notified++;
        } catch (_) { /* best-effort */ }
      }));
    } catch (e) {
      log({ action: 'notifyModerators', result: 'error', errorCode: 'MODERATORS_QUERY_FAILED', orderId });
    }
    if (typeof deps.sendAdminTelegram === 'function') {
      try {
        await deps.sendAdminTelegram(`📣 <b>${title}</b>\n${body}\nID: <code>${orderId}</code>\nАдмин → ${where} → Модерация`);
      } catch (_) { /* best-effort */ }
    }
    log({ action: 'notifyModerators', result: 'ok', orderId, notified });
    return notified;
  }
  const event = (t, orderId, type, actor, extra = {}) => t.create(db.collection(EVENTS).doc(), { orderId, type, actor, at: ts(), ...extra });
  /**
   * Тасдиқда рекламачи расми `ads/{телефон}/…` дан `platform_images/splash_ads/{orderId}` га НУСХАЛАНАДИ —
   * оммавий `splash_ads` ҳужжатидаги ҳаволада телефон кўринмасин (40-банд). Манзил детерминистик (қайта
   * чақирув — устидан ёзади). Тестда алмаштирилади.
   */
  const defaultStorage = {
    async copyCreative(srcUrl, orderId, dir = PLACEMENTS[PLACEMENT_SPLASH].imageDir) {
      const m = /\/o\/([^?]+)/.exec(srcUrl);
      if (!m) throw new Error('bad url');
      const bucket = admin.storage().bucket();
      const dst = `${dir}/${orderId}`;
      const token = crypto.randomUUID();
      await bucket.file(decodeURIComponent(m[1])).copy(bucket.file(dst));
      await bucket.file(dst).setMetadata({ metadata: { firebaseStorageDownloadTokens: token } });
      return `${STORAGE_URL_PREFIX}v0/b/${bucket.name}/o/${encodeURIComponent(dst)}?alt=media&token=${token}`;
    },
  };

  /** Ҳужжатдаги майдонларни аудит/солиштириш шаклига келтиради. */
  const pick = (d) => {
    if (!d) return null;
    return {
      title: d.title || '', text: isObj(d.text) ? d.text : {}, imageUrl: d.imageUrl || '', imageUrls: normImageUrls(d.imageUrls),
      linkUrl: d.linkUrl || '',
      startAtMs: msOf(d.startAt), endAtMs: msOf(d.endAt), districts: Array.isArray(d.districts) ? d.districts : [],
      regionIds: Array.isArray(d.regionIds) ? d.regionIds : [],
      priority: Number.isInteger(d.priority) ? d.priority : 0, weight: Number.isInteger(d.weight) ? d.weight : 1, active: d.active === true,
      house: d.house === true,
    };
  };
  const same = (a, b) => JSON.stringify(AD_KEYS.map((k) => a[k])) === JSON.stringify(AD_KEYS.map((k) => b[k]));

  // ── 1. Админ: яратиш / таҳрирлаш (тўғридан-тўғри реклама) ──
  exportsObj.adminUpsertSplashAd = functions.https.onCall(async (data, context) => {
    const actor = await requireAdmin(context);
    const v = validateAd(data && data.ad);
    if (!v.ok) throw fail('invalid-argument', 'SPLASH_AD_INVALID', { errors: v.errors.slice(0, 30) });
    const rawId = str(data && data.ad && data.ad.id);
    if (rawId && !AD_ID_RE.test(rawId)) throw fail('invalid-argument', 'SPLASH_AD_INVALID', { errors: ['id'] });
    const ref = rawId ? db.collection(ADS).doc(rawId) : db.collection(ADS).doc();
    const reason = reasonOf(data);
    const out = await db.runTransaction(async (t) => {
      const snap = await t.get(ref);
      if (snap.exists && (snap.data() || {}).source === 'paid') throw fail('failed-precondition', 'SPLASH_AD_PAID_READONLY');
      const cur = snap.exists ? pick(snap.data() || {}) : null;
      // Ихтиёрий майдонлар юборилмаган бўлса (эски админ формаси) — мавжуди сақланади: `house` — ўзгармайди;
      // `imageUrls` — фақат асосий расм ўзгармаган бўлса (админ расмни алмаштирса, эски тил расмлари кўринмасин).
      const clean = {
        ...v.clean,
        house: v.clean.house !== undefined ? v.clean.house : (cur ? cur.house : false),
        imageUrls: v.clean.imageUrls !== undefined ? v.clean.imageUrls
          : (cur && cur.imageUrl === v.clean.imageUrl ? cur.imageUrls : {}),
      };
      if (cur && same(cur, clean)) return { changed: false, version: (snap.data() || {}).version || 1 };
      const version = (snap.exists && Number.isInteger((snap.data() || {}).version) ? snap.data().version : 0) + 1;
      // Оммавий ҳужжат: админ телефони ЁЗИЛМАЙДИ (40-банд) — ким ўзгартиргани `admin_audit`да.
      t.set(ref, {
        ...adminAdFields(clean, TS),
        version, updatedAt: ts(), ...(snap.exists ? {} : { createdAt: ts() }),
      });
      t.set(db.collection(ADMIN_AUDIT).doc(), {
        kind: 'splash_ad_set', actor, target: `${ADS}/${ref.id} v${version}`, before: cur, after: clean, reason, at: ts(),
      });
      return { changed: true, version };
    });
    log({ action: 'adminUpsertSplashAd', result: 'ok', userId: tail(actor), adId: ref.id, ...out });
    return { ok: true, adId: ref.id, ...out };
  });

  // ── 2. Админ: ўчириш (аудитда аввалги ҳолат сақланади) ──
  exportsObj.adminDeleteSplashAd = functions.https.onCall(async (data, context) => {
    const actor = await requireAdmin(context);
    const id = str(data && data.id);
    if (!AD_ID_RE.test(id)) throw fail('invalid-argument', 'SPLASH_AD_INVALID', { errors: ['id'] });
    const ref = db.collection(ADS).doc(id);
    const reason = reasonOf(data);
    const out = await db.runTransaction(async (t) => {
      const snap = await t.get(ref);
      if (!snap.exists) return { deleted: false }; // идемпотент: қайта чақирув — хато эмас
      t.delete(ref);
      t.set(db.collection(ADMIN_AUDIT).doc(), {
        kind: 'splash_ad_delete', actor, target: `${ADS}/${id}`, before: pick(snap.data() || {}), after: null, reason, at: ts(),
      });
      return { deleted: true };
    });
    log({ action: 'adminDeleteSplashAd', result: 'ok', userId: tail(actor), adId: id, ...out });
    return { ok: true, adId: id, ...out };
  });

  // ── 3. Мижоз: кунлик кўрсатишлар (йиғма, идемпотент) ──
  exportsObj.recordSplashImpressions = functions.https.onCall(async (data, context) => {
    if (!context || !context.auth) throw fail('unauthenticated', 'UNAUTHENTICATED');
    const phone = canonicalUid(callerPhone(context) || '');
    const key = phone && phone.length >= 9 ? phone : `a_${String(context.auth.uid || '').slice(0, 64)}`;
    if (key === 'a_') throw fail('unauthenticated', 'UNAUTHENTICATED');
    const days = sanitizeImpressions(data && data.days, now());
    if (days === null) throw fail('invalid-argument', 'INVALID_REQUEST');
    if (!days.length) return { ok: true, recorded: 0 };
    const out = await db.runTransaction(async (t) => {
      const logRefs = days.map((d) => db.collection(IMP_LOG).doc(`${key}_${d.day}`));
      const adIds = [...new Set(days.flatMap((d) => Object.keys(d.ads)))];
      const [logSnaps, adSnaps] = await Promise.all([
        Promise.all(logRefs.map((r) => t.get(r))),
        Promise.all(adIds.map((id) => t.get(db.collection(ADS).doc(id)))),
      ]);
      const known = new Set(adSnaps.filter((s) => s.exists).map((s) => s.id));
      let recorded = 0;
      days.forEach((d, i) => {
        if (logSnaps[i].exists) return; // бу кун аллақачон ҳисобланган (retry)
        const ads = Object.entries(d.ads).filter(([id]) => known.has(id));
        t.set(logRefs[i], {
          day: d.day, n: ads.reduce((s, [, n]) => s + n, 0), at: ts(),
          expireAt: TS.fromMillis(now() + LIMITS.logTtlDays * DAY_MS),
        });
        ads.forEach(([adId, n]) => {
          t.set(db.collection(STATS).doc(`${adId}_${d.day}`), {
            adId, day: d.day, impressions: FV.increment(n), devices: FV.increment(1), updatedAt: ts(),
          }, { merge: true });
          recorded += n;
        });
      });
      return { recorded };
    });
    log({ action: 'recordSplashImpressions', result: 'ok', userId: tail(key), days: days.length, ...out });
    return { ok: true, ...out };
  });

  // ══════════ ПУЛЛИК РЕКЛАМА ══════════

  /** Харид маълумоти: мавжудми, кунлик нархлар, муддатлар, ҳамён қолдиғи. */
  exportsObj.splashAdGetPurchaseInfo = functions.https.onCall(async (data, context) => {
    const key = callerKey(context);
    const placement = placementFrom(data);
    const [cfg, user] = await Promise.all([loadConfig(placement), userDoc(key)]);
    const tariff = await loadTariff(cfg.activeTariffVersion, placement);
    const available = !!user && !!tariff && stageAllows(cfg, key, user.data.districtId);
    const pc = PLACEMENTS[placement];
    const today = dayKeyOf(now());
    let slots = {};
    if (pc.exclusive) {
      // Ягона жой: банд кунлар ва ҳар муддат учун энг яқин бўш давр (эга 2026-12-01: «бўш саналарни таклиф қилади»).
      const taken = await loadSlotDays(placement);
      const last = dayKeyOf(now() + LIMITS.startAheadDays * DAY_MS);
      slots = {
        exclusive: true,
        busyDays: busyDaysFrom(taken, today),
        suggestions: Object.fromEntries(DURATIONS.map((n) => [String(n), nextFreeRange(taken, today, n, last)])),
      };
    }
    return {
      ok: true, placement, available, durations: DURATIONS, areaLevels: pc.republicOnly ? ['republic'] : AREA_LEVELS,
      perDay: available ? tariff.perDay : null, tariffVersion: available ? tariff.version : 0,
      balance: user ? balanceOf(user.data) : 0, maxDistricts: LIMITS.purchaseDistricts,
      maxStartAheadDays: LIMITS.startAheadDays, today, exclusive: false, ...slots,
    };
  });

  const slotsRef = (placement) => db.collection(SLOTS).doc(placement);
  async function loadSlotDays(placement) {
    const s = await slotsRef(placement).get();
    return s.exists && isObj((s.data() || {}).days) ? s.data().days : {};
  }

  /**
   * Ягона жой: танланган кунлар бўшми; банд бўлса — шу муддатдаги навбатдаги бўш давр (танланган кундан, ҳеч бўлмаса
   * бугундан). Қайтаради: {free, proposal|null, busyDays}.
   */
  function slotCheck(taken, c) {
    const today = dayKeyOf(now());
    const days = dayRange(c.startDay, c.days);
    const free = days.length > 0 && days.every((d) => !taken[d]);
    const last = dayKeyOf(now() + LIMITS.startAheadDays * DAY_MS);
    return {
      free,
      proposal: free ? null : nextFreeRange(taken, c.startDay > today ? c.startDay : today, c.days, last),
      busyDays: busyDaysFrom(taken, today),
    };
  }
  /** Банд кунларга харид: пул ечилмайди — жадвал (бўш давр) таклиф қилинади; ойнада бўш давр йўқ — NO_FREE_SLOT. */
  const slotTakenError = (chk) => (chk.proposal
    ? fail('failed-precondition', 'SLOT_TAKEN', { proposal: chk.proposal, busyDays: chk.busyDays })
    : fail('failed-precondition', 'NO_FREE_SLOT', { busyDays: chk.busyDays }));

  /** Харидни текшириб, сервер нархини ҳисоблайди (ёзмайди). */
  async function preparePurchase(data, key) {
    const placement = placementFrom(data);
    const v = validatePurchase(data, key, now(), placement);
    if (!v.ok) throw fail('invalid-argument', 'INVALID_REQUEST', { errors: v.errors });
    const c = v.clean;
    const [cfg, user] = await Promise.all([loadConfig(placement), userDoc(key)]);
    const tariff = await loadTariff(cfg.activeTariffVersion, placement);
    if (!user || !tariff || !stageAllows(cfg, key, user.data.districtId)) throw fail('failed-precondition', 'NOT_AVAILABLE');
    // Эга 2026-12-01: ягона жой фақат бутун республикага (эски иловалар туман/вилоят юборса — тушунарли рад).
    if (PLACEMENTS[c.placement].republicOnly && c.areaLevel !== 'republic') throw fail('invalid-argument', 'AREA_REPUBLIC_ONLY');
    if (c.areaLevel === 'district') {
      const snaps = await Promise.all(c.districts.map((id) => db.collection('geo_districts').doc(id).get()));
      if (snaps.some((s) => !s.exists || (s.data() || {}).active === false)) throw fail('invalid-argument', 'AREA_INVALID');
    } else if (c.areaLevel === 'region') {
      const s = await db.collection('geo_regions').doc(c.regionId).get();
      if (!s.exists || (s.data() || {}).active === false) throw fail('invalid-argument', 'AREA_INVALID');
    }
    // Бош экран банери: дўкон/бизнес ҳаволаси ЧАҚИРУВЧИНИКИ бўлиши шарт (18-банд — мижозга ишонилмайди): онлайн дўкон
    // ёки ўз йўналиши; блокланган/бегона/ресторан — рад (ресторан эгалиги бу ерда текширилмайди — PROPOSED).
    if ((c.placement === PLACEMENT_HOME_BANNER || c.placement === PLACEMENT_TICKER) && c.creative.publicId) {
      const r = await (deps.resolvePublicId || require('./shop_links').resolvePublicId)(db, c.creative.publicId);
      if (!r || !r.available || r.kind === 'restaurant' || r.ownerPhone !== key) throw fail('invalid-argument', 'TARGET_INVALID');
    }
    const price = priceOf(tariff.perDay, c.areaLevel, c.districts.length, c.days);
    if (!price) throw fail('failed-precondition', 'NOT_AVAILABLE');
    return { c, user, tariff, price };
  }

  /**
   * Қамровдаги туманлар сони (оғирлик учун, [weightPerDistrict]): туман даражасида — танланганлар; вилоят —
   * `geo_districts.regionId`; республика — барча `geo_districts` (count — 1 ўқиш ҳисоби). Хато ёки 0 — 1.
   */
  async function coverageUnits(c) {
    if (c.areaLevel === 'district') return c.districts.length;
    try {
      const q = c.areaLevel === 'region'
        ? db.collection('geo_districts').where('regionId', '==', c.regionId)
        : db.collection('geo_districts');
      const n = (await q.count().get()).data().count;
      return Number.isSafeInteger(n) && n >= 1 ? n : 1;
    } catch (e) {
      log({ action: 'coverageUnits', result: 'error', errorCode: 'GEO_COUNT_FAILED', areaLevel: c.areaLevel });
      return 1;
    }
  }

  /**
   * Банер видеоси (AVAGram клипи) ҳудуди — AVAGram'нинг мавжуд майдонларида (`publishTvAd` шакли, PROPOSED 2026-11-29):
   *   * туман(лар): `adScope: 'district'`, туман — танланганларнинг биринчиси (AVAGram клипида битта туман бўлади;
   *     қолганлари умумий лентада кўради);
   *   * вилоят: `adScope: 'region'` + танланган вилоят; республика: `adScope: 'national'`.
   * Вилоят/республикада клип тумани — рекламачининг ўз тумани (AVAGram'да ҳам шундай). Номи — `geo_districts.name`.
   */
  async function bannerClipGeo(o) {
    const scope = o.areaLevel === 'district' ? 'district' : o.areaLevel === 'region' ? 'region' : 'national';
    let districtId = scope === 'district' && Array.isArray(o.districts) && o.districts.length ? String(o.districts[0]) : '';
    try {
      if (!districtId) {
        const u = await userDoc(o.uid);
        districtId = u && typeof u.data.districtId === 'string' ? u.data.districtId : '';
      }
      const g = districtId ? await db.collection('geo_districts').doc(districtId).get() : null;
      const gd = g && g.exists ? (g.data() || {}) : {};
      return {
        adScope: scope, districtId, districtLabel: str(gd.name),
        regionId: scope === 'region' ? (o.regionId || '') : str(gd.regionId),
      };
    } catch (e) {
      log({ action: 'bannerClipGeo', result: 'error', errorCode: 'GEO_READ_FAILED' });
      return { adScope: scope, districtId, districtLabel: '', regionId: scope === 'region' ? (o.regionId || '') : '' };
    }
  }

  exportsObj.splashAdQuote = functions.https.onCall(async (data, context) => {
    const key = callerKey(context);
    const { c, user, tariff, price } = await preparePurchase(data, key);
    const balance = balanceOf(user.data);
    const slot = PLACEMENTS[c.placement].exclusive ? slotCheck(await loadSlotDays(c.placement), c) : null;
    return {
      ok: true, amount: price.amount, pricePerDay: price.pricePerDay, days: c.days, tariffVersion: tariff.version,
      balance, sufficient: price.amount <= balance,
      ...(slot ? { slotFree: slot.free, proposal: slot.proposal, busyDays: slot.busyDays } : {}),
    };
  });

  /** Тўлов: ҳамёндан ечиб, `pending` буюртма. `clientRequestId` бўйича идемпотент (қайта чақирув — қайта ечмайди). */
  exportsObj.splashAdPurchase = functions.https.onCall(async (data, context) => {
    const started = now();
    const key = callerKey(context);
    const crid = str(data && data.clientRequestId);
    if (!IDEM_RE.test(crid)) throw fail('invalid-argument', 'INVALID_REQUEST', { errors: ['clientRequestId'] });
    const placement = placementFrom(data);
    // splash — аввалгидек (эски буюртмалар ID си ўзгармайди); бошқа жой — ID га жой қўшилади (бир хил crid бошқа
    // жойнинг буюртмасини «дубликат» деб қайтармасин).
    const orderId = orderIdOf(key, placement === PLACEMENT_SPLASH ? crid : `${placement}:${crid}`);
    const orderRef = db.collection(ORDERS).doc(orderId);
    const dup = (o) => ({ ok: true, orderId, status: o.status, amount: o.amount, tariffVersion: o.tariffVersion, duplicate: true });
    const pre = await orderRef.get();
    if (pre.exists) {
      if (pre.data().uid !== key) throw fail('permission-denied', 'PERMISSION_DENIED');
      return dup(pre.data());
    }
    const { c, user, tariff, price } = await preparePurchase(data, key);
    if (data.expectedAmount !== undefined && data.expectedAmount !== price.amount) {
      throw fail('failed-precondition', 'PRICE_CHANGED', { amount: price.amount });
    }
    const weightUnits = await coverageUnits(c);
    const weight = weightPerDistrict(price.pricePerDay, weightUnits);
    const userRef = user.ref;
    // Ягона жой: реклама модерацияни кутмайди — расм ҳозир оммавий папкага кўчирилади (телефон ҳаволада бўлмасин,
    // 40-банд). Кўчириш муваффақиятсиз — пул ечилмайди.
    const liveOnPay = PLACEMENTS[c.placement].exclusive === true;
    let publicImageUrl = '';
    if (liveOnPay && c.creative.imageUrl) {
      try {
        publicImageUrl = await (deps.storage || testOverrides.storage || defaultStorage).copyCreative(c.creative.imageUrl, orderId, PLACEMENTS[c.placement].imageDir);
      } catch (e) {
        log({ action: 'splashAdPurchase', result: 'error', errorCode: 'IMAGE_COPY_FAILED', orderId });
        throw fail('internal', 'INVALID_REQUEST', { errorCode: 'IMAGE_COPY_FAILED' });
      }
    }
    const out = await db.runTransaction(async (t) => {
      // ── ЎҚИШ ──
      const os = await t.get(orderRef);
      if (os.exists) return { duplicate: true, o: os.data() };
      // Ягона жой: календарь ШУ транзакцияда ўқилади — икки харидор бир вақтда бир кунни ололмайди (22-банд).
      const exclusive = PLACEMENTS[c.placement].exclusive === true;
      const ss = exclusive ? await t.get(slotsRef(c.placement)) : null;
      const taken = ss && ss.exists && isObj((ss.data() || {}).days) ? ss.data().days : {};
      if (exclusive) {
        const chk = slotCheck(taken, c);
        if (!chk.free) {
          log({ action: 'splashAdPurchase', result: 'refused', errorCode: chk.proposal ? 'SLOT_TAKEN' : 'NO_FREE_SLOT', orderId });
          throw slotTakenError(chk);
        }
      }
      const us = await t.get(userRef);
      const bonusCtx = await settlementLedger.prepareBonusInTx(t, db, user.id, { idempotencyKey: `splash_pay_${orderId}` });
      const balance = balanceOf(us.exists ? us.data() : {});
      if (price.amount > balance) throw fail('failed-precondition', 'INSUFFICIENT_BALANCE', { amount: price.amount, balance });
      // Журнал бор, буюртма йўқ — аномалия (буюртма ўчирилган?): аввал bonusBalance журналсиз қайта ечиларди,
      // энди рад (на икки марта ечиш, на текин буюртма). Оддий йўлда бу ҳолат бўлмайди (бир транзакция).
      if (bonusCtx.jExists) {
        log({ action: 'splashAdPurchase', result: 'refused', errorCode: 'JOURNAL_EXISTS', orderId });
        throw fail('failed-precondition', 'INVALID_REQUEST', { errorCode: 'JOURNAL_EXISTS' });
      }
      // ── ЁЗИШ ── Ягона ёзиш йўли (W-1): журнал + bonusBalance (мутлақ, шу транзакцияда ўқилган) + wallet_ledger.
      settlementLedger.walletPost(t, bonusCtx, {
        delta: -price.amount, kind: 'purchase_debit', refType: 'splash_ad_order', refId: orderId,
        meta: { module: 'splash_ad' }, postedBy: key, postedRole: 'user',
        nextBalance: balance - price.amount,
        walletLedgerType: 'purchase_debit', walletLedgerId: `splash_pay_${orderId}`,
        walletLedger: {
          module: 'splash_ad', refType: 'splash_ad_order', refId: orderId,
          meta: { days: c.days, areaLevel: c.areaLevel, tariffVersion: tariff.version, placement: c.placement }, createdBy: key,
        },
      });
      t.create(orderRef, {
        uid: key, walletDocId: user.id, status: 'pending', clientRequestId: crid, placement: c.placement,
        days: c.days, startDay: c.startDay, startAt: TS.fromMillis(c.startAtMs), endAt: TS.fromMillis(c.endAtMs),
        areaLevel: c.areaLevel, districts: c.districts, regionId: c.regionId, creative: c.creative,
        // Оғирлик = бир туманга тушадиган кунлик тўлов (эга 2026-11-29, [weightPerDistrict]); weightUnits — изоҳ учун.
        tariffVersion: tariff.version, pricePerDay: price.pricePerDay, amount: price.amount, weight, weightUnits,
        ...(liveOnPay ? { adId: orderId, liveOnPay: true, publicImageUrl } : {}),
        createdAt: ts(), updatedAt: ts(),
      });
      if (liveOnPay) {
        // Банд кунлар учун оммавий ҳужжат (модерация параллел; рад — visible=false).
        t.set(db.collection(PLACEMENTS[c.placement].publicCol).doc(orderId), {
          title: `Пуллик · ${c.startDay} · ${c.days} кун`, text: c.creative.text || {}, imageUrl: publicImageUrl,
          linkUrl: c.creative.linkUrl || '', startAt: TS.fromMillis(c.startAtMs), endAt: TS.fromMillis(c.endAtMs),
          districts: [], regionIds: [], areaKeys: areaKeysOf([], []),
          priority: 0, weight, source: 'paid', orderId, moderation: 'pending',
          active: true, visible: true, version: 1, createdAt: ts(), updatedAt: ts(),
        });
      }
      if (exclusive) {
        // Кунларни банд қилиш + ўтиб кетган кунларни тозалаш (ҳужжат ўсиб кетмасин).
        const today = dayKeyOf(now());
        const days = {};
        for (const d of Object.keys(taken)) if (d < today) days[d] = FV.delete();
        for (const d of dayRange(c.startDay, c.days)) days[d] = orderId;
        t.set(slotsRef(c.placement), { days, updatedAt: ts() }, { merge: true });
      }
      event(t, orderId, 'paid', key, { amount: price.amount, tariffVersion: tariff.version });
      return { duplicate: false };
    });
    if (out.duplicate) return dup(out.o);
    log({ action: 'splashAdPurchase', result: 'paid', userId: tail(key), orderId, amount: price.amount, tariffVersion: tariff.version, durationMs: now() - started });
    await notifyModerators(orderId, c.placement, { amount: price.amount, days: c.days, areaLevel: c.areaLevel });
    return { ok: true, orderId, status: 'pending', amount: price.amount, tariffVersion: tariff.version, duplicate: false };
  });

  /** «Менинг рекламаларим»: ҳолат, саналар, кўрсатишлар (CF орқали — статистика ҳужжатлари ёпиқ). */
  exportsObj.splashAdListMyOrders = functions.https.onCall(async (data, context) => {
    const key = callerKey(context);
    const snap = await db.collection(ORDERS).where('uid', '==', key).limit(LIMITS.myOrders).get();
    const orders = snap.docs.map((d) => ({ id: d.id, ...d.data() }))
      .sort((a, b) => (msOf(b.createdAt) || 0) - (msOf(a.createdAt) || 0));
    const imp = {};
    // Кўрсатишлар статистикаси фақат splash'да бор (тепа банер — ҳисобланмайди, PROPOSED 2026-11-29).
    // Ягона жой (б вариант): модерацияда бўлса ҳам кўрсатилган — статистика ҳам.
    const approved = orders.filter((o) => (o.status === 'approved' || (o.status === 'pending' && o.liveOnPay === true)) && (placementOf(o.placement) || PLACEMENT_SPLASH) === PLACEMENT_SPLASH).map((o) => o.id);
    for (let i = 0; i < approved.length; i += 30) {
      const st = await db.collection(STATS).where('adId', 'in', approved.slice(i, i + 30)).get();
      st.docs.forEach((s) => { const x = s.data(); imp[x.adId] = (imp[x.adId] || 0) + (Number.isInteger(x.impressions) ? x.impressions : 0); });
    }
    return {
      ok: true,
      orders: orders.map((o) => {
        const placement = placementOf(o.placement) || PLACEMENT_SPLASH;
        const cr = o.creative || {};
        // Тепа банер ҳам расмли (эга 2026-11-30); эски сарлавҳали буюртмалар (logoUrl/title) — орқага мослик.
        const ticker = placement === PLACEMENT_TICKER && !cr.imageUrl;
        const banner = placement === PLACEMENT_HOME_BANNER || (placement === PLACEMENT_TICKER && !!cr.imageUrl);
        return {
          // Тасдиқланганда амалдаги давр (тасдиқ вақтидан, эга 2026-11-29 5b); акс ҳолда танланган кун.
          orderId: o.id, placement, status: o.status, days: o.days,
          startDay: o.status === 'approved' && msOf(o.startAt) ? dayKeyOf(msOf(o.startAt)) : o.startDay,
          endDay: dayKeyOf((msOf(o.endAt) || 0) - 1), areaLevel: o.areaLevel, districts: o.districts || [], regionId: o.regionId || '',
          amount: o.amount, tariffVersion: o.tariffVersion, impressions: imp[o.id] || 0,
          rejectReason: o.rejectReason || '', refund: o.refund || null, liveOnPay: o.liveOnPay === true,
          imageUrl: (ticker ? cr.logoUrl : cr.imageUrl) || '',
          text: ticker ? (cr.title || '') : banner ? ((cr.video && cr.video.title) || '') : ((cr.text || {}).uz_Cyrl || ''),
          caption: ticker ? (cr.caption || '') : '',
          ...(banner ? { hasVideo: !!cr.video } : {}),
        };
      }),
    };
  });

  /**
   * Рад этиш (ТЎЛИҚ қайтариш) — транзакция ичида, ЯГОНА йўл: админ рад этиши ҳам, муддатида кўрилмаган буюртмани
   * автоматик рад этиш ҳам (эга 2026-11-29, 5c) шу ердан ўтади. Ҳамёнга қайтариш — `walletPost` (журнал калити
   * `splash_refund_{orderId}` — қайта чақирилса икки марта қайтармайди). [o] — транзакцияда ўқилган буюртма.
   */
  async function rejectInTx(t, orderRef, o, { actor, role, reason, kind = 'reject' }) {
    const orderId = orderRef.id;
    const amount = Number.isSafeInteger(o.amount) ? o.amount : 0;
    const placement = placementOf(o.placement) || PLACEMENT_SPLASH;
    const audit = PLACEMENTS[placement].auditPrefix;
    // ── ЎҚИШ ──
    const userRef = db.collection('users').doc(o.walletDocId || o.uid);
    const us = amount > 0 ? await t.get(userRef) : null;
    const bonusCtx = amount > 0 ? await settlementLedger.prepareBonusInTx(t, db, o.walletDocId || o.uid, { idempotencyKey: `splash_refund_${orderId}` }) : null;
    // Ягона жой: шу буюртма банд қилган кунлар бўшатилади (фақат ҳали шу буюртманики бўлганлари).
    const ss = PLACEMENTS[placement].exclusive ? await t.get(db.collection(SLOTS).doc(placement)) : null;
    // Ягона жой (б вариант): тўловда чиққан реклама рад этилса — дарҳол олиб ташланади.
    const adRef = o.liveOnPay === true ? db.collection(PLACEMENTS[placement].publicCol).doc(orderId) : null;
    const as = adRef ? await t.get(adRef) : null;
    // ── ЁЗИШ ──
    if (as && as.exists) t.update(adRef, { visible: false, active: false, moderation: 'rejected', updatedAt: ts() });
    if (ss && ss.exists) {
      const taken = isObj((ss.data() || {}).days) ? ss.data().days : {};
      const days = {};
      for (const d of Object.keys(taken)) if (taken[d] === orderId) days[d] = FV.delete();
      if (Object.keys(days).length) t.set(ss.ref, { days, updatedAt: ts() }, { merge: true });
    }
    let walletRefund = 0;
    if (bonusCtx && !bonusCtx.jExists) {
      // Ягона ёзиш йўли (W-1).
      settlementLedger.walletPost(t, bonusCtx, {
        delta: amount, kind: 'splash_ad_reject_refund', refType: 'splash_ad_order', refId: orderId,
        meta: { module: 'splash_ad', auto: kind === 'auto_reject' }, postedBy: actor, postedRole: role,
        nextBalance: balanceOf(us && us.data()) + amount,
        walletLedgerType: 'splash_ad_reject_refund', walletLedgerId: `splash_refund_${orderId}`,
        walletLedger: { module: 'splash_ad', refType: 'splash_ad_order', refId: orderId, meta: { reason }, createdBy: actor },
      });
      walletRefund = amount;
    }
    const refund = { wallet: walletRefund };
    t.update(orderRef, {
      status: 'rejected', rejectReason: reason, refund, decidedAt: ts(), decidedBy: actor, updatedAt: ts(),
      ...(kind === 'auto_reject' ? { autoRejected: true } : {}),
    });
    event(t, orderId, kind === 'auto_reject' ? 'auto_rejected' : 'rejected', actor, { reason, refund, placement });
    t.create(db.collection(ADMIN_AUDIT).doc(), {
      kind: `${audit}_order_${kind === 'auto_reject' ? 'auto_reject' : 'reject'}`, actor, target: `${ORDERS}/${orderId}`, reason, refund, at: ts(),
    });
    return refund;
  }

  /**
   * Пуллик давр ТАСДИҚ вақтидан (эга 2026-11-29, 5b): бошланиш = max(тасдиқ вақти, танланган кун 00:00 Тошкент),
   * тугаш = бошланиш + кун × 24 соат — рекламачи тўлаган муддатни ТЎЛИҚ олади. Танланган бошланишдан
   * [APPROVAL_GRACE_MS] ўтгач тасдиқлаб бўлмайди (ORDER_EXPIRED — бундайлари автоматик рад этилади, 5c).
   * Қайтаради: {startAtMs, endAtMs} ёки null (кеч).
   */
  function approvalWindow(o, nowMs) {
    const chosen = msOf(o.startAt) || 0;
    if (nowMs >= chosen + APPROVAL_GRACE_MS) return null;
    const days = DURATIONS.includes(o.days) ? o.days : 1;
    const startAtMs = Math.max(nowMs, chosen);
    // Ягона жой (эга 2026-12-01): реклама ўз банд кунларидан чиқмайди — кейинги кунлар бошқа рекламачиники.
    // Кеч тасдиқда (≤ 24 соат) тугаш суриб юборилмайди (PROPOSED; эгага айтилган).
    const placement = placementOf(o.placement) || PLACEMENT_SPLASH;
    if (PLACEMENTS[placement].exclusive) return { startAtMs, endAtMs: chosen + days * DAY_MS };
    return { startAtMs, endAtMs: startAtMs + days * DAY_MS };
  }

  /** Модерация: { orderId, decision: 'approve'|'reject', reason }. Рад — ТЎЛИҚ қайтариш. Идемпотент. */
  exportsObj.adminModerateSplashAdOrder = functions.https.onCall(async (data, context) => {
    const started = now();
    const actor = await requireAdmin(context);
    const orderId = str(data && data.orderId);
    const decision = str(data && data.decision);
    const reason = reasonOf(data);
    if (!AD_ID_RE.test(orderId) || !['approve', 'reject'].includes(decision)) throw fail('invalid-argument', 'INVALID_REQUEST');
    if (decision === 'reject' && reason.length < 3) throw fail('invalid-argument', 'REASON_REQUIRED');
    const target = decision === 'approve' ? 'approved' : 'rejected';
    const orderRef = db.collection(ORDERS).doc(orderId);
    let publicImageUrl = '';
    let bannerGeo = null;
    if (decision === 'approve') {
      const pre = await orderRef.get();
      const pp = pre.exists ? (placementOf(pre.data().placement) || PLACEMENT_SPLASH) : PLACEMENT_SPLASH;
      const pc = pre.exists ? (pre.data().creative || {}) : {};
      const live = pre.exists && pre.data().liveOnPay === true; // ягона жой: расм тўловда кўчирилган
      const src = pre.exists && pre.data().status === 'pending' && !live ? ((pc.imageUrl || pc.logoUrl) || '') : '';
      if (src) {
        try {
          publicImageUrl = await (deps.storage || testOverrides.storage || defaultStorage).copyCreative(src, orderId, PLACEMENTS[pp].imageDir);
        } catch (e) {
          log({ action: 'adminModerateSplashAdOrder', result: 'error', errorCode: 'IMAGE_COPY_FAILED', orderId });
          throw fail('internal', 'INVALID_REQUEST', { errorCode: 'IMAGE_COPY_FAILED' });
        }
      }
      if ((pp === PLACEMENT_HOME_BANNER || pp === PLACEMENT_TICKER) && pc.video && pre.data().status === 'pending') bannerGeo = await bannerClipGeo(pre.data());
    }
    const res = await db.runTransaction(async (t) => {
      // ── ЎҚИШ ──
      const os = await t.get(orderRef);
      if (!os.exists) throw fail('not-found', 'ORDER_NOT_FOUND');
      const o = os.data();
      if (o.status === target) return { duplicate: true, o };
      if (!(ORDER_TRANSITIONS[o.status] || []).includes(target)) throw fail('failed-precondition', 'INVALID_TRANSITION');
      const amount = Number.isSafeInteger(o.amount) ? o.amount : 0;
      const placement = placementOf(o.placement) || PLACEMENT_SPLASH;
      const audit = PLACEMENTS[placement].auditPrefix;
      if (decision === 'approve' && o.liveOnPay === true) {
        // Ягона жой (б вариант): реклама банд кунларда аллақачон чиқмоқда — тасдиқ фақат ҳолат; давр ўзгармайди.
        const adRef = db.collection(PLACEMENTS[placement].publicCol).doc(orderId);
        const as = await t.get(adRef);
        const win = { startAtMs: msOf(o.startAt) || 0, endAtMs: msOf(o.endAt) || 0 };
        if (as.exists) t.update(adRef, { moderation: 'approved', updatedAt: ts() });
        t.update(orderRef, { status: 'approved', decidedAt: ts(), decidedBy: actor, decisionNote: reason, updatedAt: ts(), approvedAtMs: now() });
        event(t, orderId, 'approved', actor, { reason, placement, startAtMs: win.startAtMs, endAtMs: win.endAtMs, liveOnPay: true });
        t.create(db.collection(ADMIN_AUDIT).doc(), { kind: `${audit}_order_approve`, actor, target: `${ORDERS}/${orderId}`, reason, amount, at: ts() });
        return { duplicate: false, o, refund: null, win };
      }
      if (decision === 'approve') {
        const win = approvalWindow(o, now());
        if (!win) throw fail('failed-precondition', 'ORDER_EXPIRED');
        const startAt = TS.fromMillis(win.startAtMs);
        const endAt = TS.fromMillis(win.endAtMs);
        const districts = o.areaLevel === 'district' ? (o.districts || []) : [];
        const regionIds = o.areaLevel === 'region' && o.regionId ? [o.regionId] : [];
        const cr = o.creative || {};
        const weight = isInt(o.weight, 1, MAX_WEIGHT) ? o.weight : 1;
        // ── ЁЗИШ ── (оммавий ҳужжатда рекламачи телефони йўқ)
        if (placement === PLACEMENT_HOME_BANNER || (placement === PLACEMENT_TICKER && cr.imageUrl)) {
          // Бош экран банери ва тепа банер (эга 2026-11-30 — бир хил расмли креатив): оммавий ҳужжат ўз коллекциясида; дўкон — `publicId` (телефонсиз), ёки https ҳавола.
          // Видео бўлса — AVAGram'да ОДДИЙ реклама клипи (эга 2026-11-29 «а»: банер нархига киради, ўша муддат ва
          // ҳудуд; алоҳида тўлов йўқ). Бошланиш келажакда бўлса — `scheduled`, соатлик иш вақтида `active` қилади.
          const video = cr.video || null;
          const clipId = video ? bannerClipIdOf(orderId) : '';
          const live = win.startAtMs <= now();
          t.set(db.collection(PLACEMENTS[placement].publicCol).doc(orderId), {
            imageUrl: publicImageUrl, publicId: cr.publicId || '', linkUrl: cr.linkUrl || '',
            videoClipId: clipId, videoActive: !!video && live,
            startAt, endAt, districts, regionIds, areaKeys: areaKeysOf(districts, regionIds),
            weight, source: 'paid', orderId,
            active: true, visible: true, version: 1, createdAt: ts(), updatedAt: ts(),
          });
          if (video) {
            const g = bannerGeo || { districtId: '', districtLabel: '', regionId: '', adScope: 'district' };
            t.set(db.collection('tv_clips').doc(clipId), {
              videoUrl: video.videoUrl, posterUrl: video.posterUrl || '', title: video.title, price: 0,
              districtId: g.districtId, districtLabel: g.districtLabel, ...(g.regionId ? { regionId: g.regionId } : {}),
              ownerPhone: o.uid, ownerName: video.ownerName || '', category: 'ad', description: '',
              likeCount: 0, commentCount: 0, viewCount: 0,
              status: live ? 'active' : 'scheduled', activateAt: startAt, expiresAt: endAt,
              createdAt: ts(), adDurationDays: o.days, adTier: 'basic', adScope: g.adScope,
              // Телефон кўрсатилмайди (40-банд: рекламачи танламаган); манба — шу банер буюртмаси.
              showPhone: false, socialConsent: video.socialConsent === true, processingStatus: 'ready', bannerOrderId: orderId,
            });
          }
        } else if (placement === PLACEMENT_TICKER) {
          // Эски (2026-11-30 гача) сарлавҳали тепа банер буюртмаси — аввалги шаклда (орқага мослик; production'да 0 та).
          t.set(db.collection(PLACEMENTS[placement].publicCol).doc(orderId), {
            title: cr.title || '', caption: cr.caption || '', logoUrl: cr.logoUrl ? publicImageUrl : '', linkUrl: cr.linkUrl || '',
            startAt, endAt, districts, regionIds, areaKeys: areaKeysOf(districts, regionIds),
            weight, source: 'paid', orderId,
            active: true, visible: true, version: 1, createdAt: ts(), updatedAt: ts(),
          });
        } else {
          t.set(db.collection(ADS).doc(orderId), {
            title: `Пуллик · ${dayKeyOf(win.startAtMs)} · ${o.days} кун`, text: cr.text || {}, imageUrl: cr.imageUrl ? publicImageUrl : '', linkUrl: cr.linkUrl || '',
            startAt, endAt, districts, regionIds, areaKeys: areaKeysOf(districts, regionIds),
            priority: 0, weight, source: 'paid', orderId,
            active: true, visible: true, version: 1, createdAt: ts(), updatedAt: ts(),
          });
        }
        // Танланган сана/муддат сақланади (requested*), амалдаги давр — startAt/endAt (16-банд: тарих йўқолмасин).
        t.update(orderRef, {
          status: 'approved', adId: orderId, decidedAt: ts(), decidedBy: actor, decisionNote: reason, updatedAt: ts(),
          requestedStartAt: o.requestedStartAt || o.startAt, requestedEndAt: o.requestedEndAt || o.endAt,
          startAt, endAt, approvedAtMs: now(),
        });
        event(t, orderId, 'approved', actor, { reason, placement, startAtMs: win.startAtMs, endAtMs: win.endAtMs });
        t.create(db.collection(ADMIN_AUDIT).doc(), { kind: `${audit}_order_approve`, actor, target: `${ORDERS}/${orderId}`, reason, amount, at: ts() });
        return { duplicate: false, o, refund: null, win };
      }
      const refund = await rejectInTx(t, orderRef, o, { actor, role: 'admin', reason, kind: 'reject' });
      return { duplicate: false, o, refund };
    });
    log({ action: 'adminModerateSplashAdOrder', result: res.duplicate ? 'duplicate' : target, userId: tail(actor), orderId, durationMs: now() - started });
    if (!res.duplicate) {
      const user = await userDoc(res.o.uid);
      const lang = user && user.data.appLang;
      const np = placementOf(res.o.placement) || PLACEMENT_SPLASH;
      if (decision === 'approve') {
        await notify(user ? user.id : res.o.uid, lang, 'approved', { start: tashkentDateTime(res.win.startAtMs), days: res.o.days }, orderId, np);
      } else {
        await notify(user ? user.id : res.o.uid, lang, 'rejected', { reason, amount: res.refund.wallet }, orderId, np);
      }
    }
    return { ok: true, orderId, status: target, duplicate: res.duplicate, refund: res.refund || null };
  });

  /**
   * Муддатида кўриб чиқилмаган буюртмалар (эга 2026-11-29, 5c): танланган бошланишдан [APPROVAL_GRACE_MS] ўтиб ҳам
   * `pending` бўлса — автоматик рад, ТЎЛИҚ қайтариш (ўша [rejectInTx] йўли), рекламачига хабар. Идемпотент:
   * ҳар буюртма ўз транзакциясида қайта текширилади (админ шу пайт тасдиқлаган бўлса — тегилмайди).
   */
  async function runAutoReject(nowMs) {
    let scanned = 0;
    let rejected = 0;
    const cutoff = TS.fromMillis(nowMs - APPROVAL_GRACE_MS);
    let last = null; // курсор: ўтказиб юборилган (ягона жой) буюртмалар кейингиларини тўсмасин
    for (let page = 0; page < LIMITS.autoRejectPages; page++) {
      let q = db.collection(ORDERS)
        .where('status', '==', 'pending')
        .where('startAt', '<=', cutoff)
        .orderBy('startAt')
        .limit(LIMITS.autoRejectBatch);
      if (last) q = q.startAfter(last);
      const snap = await q.get();
      if (snap.size) last = snap.docs[snap.docs.length - 1];
      scanned += snap.size;
      let progressed = 0;
      for (const d of snap.docs) {
        try {
          const res = await db.runTransaction(async (t) => {
            const os = await t.get(d.ref);
            const o = os.exists ? os.data() : null;
            if (!o || o.status !== 'pending' || (msOf(o.startAt) || 0) > nowMs - APPROVAL_GRACE_MS) return null;
            if (o.liveOnPay === true) return { skipped: true }; // ягона жой: реклама модерациясиз ўз вақтида чиқади
            const refund = await rejectInTx(t, d.ref, o, { actor: 'system', role: 'system', reason: AUTO_REJECT_REASON, kind: 'auto_reject' });
            return { o, refund };
          });
          if (!res) continue;
          progressed++; // ўтказиб юборилганлар ҳам — кейинги саҳифа ўқилсин
          if (res.skipped) continue;
          rejected++;
          const user = await userDoc(res.o.uid);
          await notify(user ? user.id : res.o.uid, user && user.data.appLang, 'auto_rejected', { amount: res.refund.wallet }, d.id,
            placementOf(res.o.placement) || PLACEMENT_SPLASH);
          log({ action: 'splashAdAutoReject', result: 'rejected', orderId: d.id, amount: res.refund.wallet });
        } catch (e) {
          log({ action: 'splashAdAutoReject', result: 'error', errorCode: 'AUTO_REJECT_FAILED', orderId: d.id });
        }
      }
      if (snap.size < LIMITS.autoRejectBatch || !progressed) break;
    }
    return { scanned, rejected };
  }
  /**
   * Бош экран банери видеоси (эга 2026-11-29): бошланиши келажакда бўлган тасдиқланган банернинг AVAGram клипи
   * `scheduled` бўлиб туради — бошланиш вақти келгач `active` (банерда `videoActive: true` — «▶ Видео» тугмаси
   * шундан кейин чиқади). Сўров — муддат тугаш иши билан бир хил индекс (visible + endAt). Идемпотент: ҳар банер ўз
   * транзакциясида қайта текширилади; клип аллақачон `active`/`expired` бўлса — фақат банер белгиси.
   */
  async function runActivateBannerVideos(nowMs) {
    let activated = 0;
    let scanned = 0;
    // Эга 2026-11-30: тепа банер (home_ticker_paid) ҳам расмли + видео — иккала коллекция.
    const docs = [];
    for (const placement of [PLACEMENT_HOME_BANNER, PLACEMENT_TICKER]) {
      const snap = await db.collection(PLACEMENTS[placement].publicCol)
        .where('visible', '==', true)
        .where('endAt', '>', TS.fromMillis(nowMs))
        .orderBy('endAt')
        .limit(LIMITS.expireBatch)
        .get();
      scanned += snap.size;
      docs.push(...snap.docs);
    }
    for (const d of docs) {
      const x = d.data() || {};
      if (!x.videoClipId || x.videoActive === true || (msOf(x.startAt) || 0) > nowMs) continue;
      try {
        const done = await db.runTransaction(async (t) => {
          const bs = await t.get(d.ref);
          const b = bs.exists ? (bs.data() || {}) : null;
          if (!b || b.videoActive === true || !b.videoClipId) return false;
          const clipRef = db.collection('tv_clips').doc(b.videoClipId);
          const cs = await t.get(clipRef);
          if (cs.exists && (cs.data() || {}).status === 'scheduled') t.update(clipRef, { status: 'active', activatedAt: ts() });
          t.update(d.ref, { videoActive: cs.exists, updatedAt: ts() });
          return cs.exists;
        });
        if (done) activated++;
      } catch (e) {
        log({ action: 'activateBannerVideo', result: 'error', errorCode: 'BANNER_VIDEO_ACTIVATE_FAILED', orderId: d.id });
      }
    }
    return { scanned, activated };
  }

  exportsObj.splashAdsAutoRejectStale = functions.runWith(fnCaps.scheduler()).pubsub
    .schedule('every 60 minutes').timeZone('Asia/Tashkent')
    .onRun(async () => {
      const res = await runAutoReject(Date.now());
      // Бош экран банери видеолари — ўша соатлик иш (янги функция/жадвал йўқ, 37-банд).
      let videos = null;
      try { videos = await runActivateBannerVideos(Date.now()); } catch (e) {
        log({ action: 'activateBannerVideos', result: 'error', errorCode: 'BANNER_VIDEO_SCAN_FAILED' });
      }
      log({ action: 'splashAdsAutoRejectStale', result: 'ok', ...res, videos });
      return null;
    });

  // ── Админ: созлама ва тариф ──
  exportsObj.adminSplashAdGetSettings = functions.https.onCall(async (data, context) => {
    await requireAdmin(context);
    const placement = placementFrom(data);
    const cfg = await loadConfig(placement);
    const [tariff, list] = await Promise.all([
      loadTariff(cfg.activeTariffVersion, placement),
      db.collection(PLACEMENTS[placement].tariffs).orderBy('version', 'desc').limit(20).get(),
    ]);
    return {
      ok: true, placement, config: cfg, durations: DURATIONS, areaLevels: AREA_LEVELS,
      tariff: tariff ? { version: tariff.version, perDay: tariff.perDay, note: tariff.note || '' } : null,
      tariffVersions: list.docs.map((x) => ({ version: x.data().version, perDay: x.data().perDay, note: x.data().note || '' })),
    };
  });

  /** { config: {stage, internalPhones, pilotDistrictIds} } — activeTariffVersion ўзгармайди. */
  exportsObj.adminSplashAdSaveConfig = functions.https.onCall(async (data, context) => {
    const actor = await requireAdmin(context);
    const placement = placementFrom(data);
    const v = validateConfig(data && data.config);
    if (!v.ok) throw fail('invalid-argument', 'CONFIG_INVALID', { errors: v.errors });
    await db.runTransaction(async (t) => {
      const s = await t.get(configRef(placement));
      const prev = s.exists ? (s.data() || {}) : {};
      t.set(configRef(placement), { ...v.value, updatedAt: ts(), updatedBy: actor }, { merge: true });
      t.create(db.collection(ADMIN_AUDIT).doc(), {
        kind: `${PLACEMENTS[placement].auditPrefix}_config`, actor, target: `${CONFIG}/${PLACEMENTS[placement].configDoc}`,
        before: { stage: prev.stage || 'off', internalPhones: (prev.internalPhones || []).length }, after: { stage: v.value.stage, internalPhones: v.value.internalPhones.length }, at: ts(),
      });
    });
    return { ok: true };
  });

  /** { perDay: {district, region, republic}, note } → янги ўзгармас версия v{n} фаол бўлади. Эски буюртмалар ўз нархида. */
  exportsObj.adminSplashAdPublishTariff = functions.https.onCall(async (data, context) => {
    const actor = await requireAdmin(context);
    const placement = placementFrom(data);
    const P = PLACEMENTS[placement];
    const v = validateTariff(data && data.perDay);
    if (!v.ok) throw fail('invalid-argument', 'TARIFF_INVALID', { errors: v.errors });
    const note = str(data && data.note).slice(0, LIMITS.note);
    const version = await db.runTransaction(async (t) => {
      const s = await t.get(configRef(placement));
      const d = s.exists ? (s.data() || {}) : {};
      const prev = Number.isSafeInteger(d.activeTariffVersion) ? d.activeTariffVersion : 0;
      const next = (Number.isSafeInteger(d.maxTariffVersion) ? d.maxTariffVersion : prev) + 1;
      t.create(db.collection(P.tariffs).doc(`v${next}`), { version: next, placement, perDay: v.value, note, createdBy: actor, createdAt: ts() });
      t.set(configRef(placement), { activeTariffVersion: next, maxTariffVersion: next, updatedAt: ts(), updatedBy: actor }, { merge: true });
      t.create(db.collection(ADMIN_AUDIT).doc(), { kind: `${P.auditPrefix}_tariff_publish`, actor, target: `${P.tariffs}/v${next}`, before: prev, after: v.value, note, at: ts() });
      return next;
    });
    log({ action: 'adminSplashAdPublishTariff', result: 'ok', userId: tail(actor), placement, tariffVersion: version });
    return { ok: true, version };
  });

  /** Муддати ўтган рекламалар `visible=false` (мижоз сўрови кичик қолсин). Идемпотент. */
  /**
   * Эга 2026-11-29 («тузат»): сўров ФАҚАТ `visible == true` ва `endAt < ҳозир` (композит индекс visible+endAt) —
   * аввал `visible` фильтрсиз эди: 300 та эски (аллақачон ёпилган) ҳужжат йиғилгач, иш ҳар куни ўшаларни ўқиб,
   * янги тугаганларини ёпмай қўярди. Саҳифалаб: ёпилганлар сўровдан чиқиб кетади, кейинги саҳифа — қолганлари
   * ([LIMITS.expirePages] гача; ортиғи эртанги ишга).
   */
  async function runExpire(nowMs) {
    let scanned = 0;
    let expired = 0;
    let pages = 0;
    // Ҳар жойнинг оммавий коллекцияси (splash_ads, home_ticker_paid).
    for (const col of [...new Set(Object.values(PLACEMENTS).map((p) => p.publicCol))]) {
      for (let page = 0; page < LIMITS.expirePages; page++) {
        const snap = await db.collection(col)
          .where('visible', '==', true)
          .where('endAt', '<', TS.fromMillis(nowMs))
          .orderBy('endAt')
          .limit(LIMITS.expireBatch)
          .get();
        pages++;
        scanned += snap.size;
        if (!snap.size) break;
        const b = db.batch();
        snap.docs.forEach((d) => b.update(d.ref, { visible: false, updatedAt: ts() }));
        await b.commit();
        expired += snap.size;
        if (snap.size < LIMITS.expireBatch) break;
      }
    }
    return { scanned, expired, pages };
  }
  exportsObj.splashAdsExpireDaily = functions.runWith(fnCaps.scheduler()).pubsub
    .schedule('every day 00:20').timeZone('Asia/Tashkent')
    .onRun(async () => {
      const res = await runExpire(Date.now());
      log({ action: 'splashAdsExpireDaily', result: 'ok', ...res });
      return null;
    });

  return { validateAd, sanitizeImpressions, dayKeyOf, runExpire, runAutoReject, runActivateBannerVideos };
}

module.exports = {
  attachSplashAds, validateAd, adminAdFields, sanitizeImpressions, dayKeyOf, dayStartMs, areaKeysOf, priceOf, imageOwnedBy, weightPerDistrict,
  validatePurchase, validateTariff, validateConfig, orderIdOf, testOverrides, placementOf, APPROVAL_GRACE_MS, tashkentDateTime,
  MAX_IMPRESSIONS_PER_DAY, DURATIONS, ADS, STATS, IMP_LOG, ORDERS, PLACEMENTS, PLACEMENT_SPLASH, PLACEMENT_TICKER, TICKER_LIMITS,
  PLACEMENT_HOME_BANNER, HOME_BANNER_LIMITS, bannerClipIdOf, storageOwnedBy, dayRange, nextFreeRange, busyDaysFrom, SLOTS,
};
