'use strict';
/**
 * «Нарх воситалари» 1-босқич (эга 2026-12-13): кунлик «энг арзон нарх» индекси — гуруҳ × нав × вилоят × бирлик.
 *
 * Эга қарорлари (docs/proposals/2026-12-12-ava-ai-bubble-va-sm-tezlik.md, «Эга қарорлари — 2026-12-13»):
 *  - вилоятлар бўйича ЭНГ АРЗОН нарх (ўртача эмас) — CONFIRMED;
 *  - ҳар рақам ёнида таклифлар сони; кам бўлса «маълумот кам» — CONFIRMED; чегара `lowDataBelow` 2 (1 таклиф —
 *    «маълумот кам») — CONFIRMED (эга 2026-12-14, 7-савол);
 *  - гуруҳ × вилоят медианасидан 50 %дан ортиқ арзон таклиф индексга КИРМАЙДИ ва модерацияга тушади — CONFIRMED;
 *    чегара кодда эмас, созламада (`settings/sm_price_index.outlierPct`, йўқ бўлса 50) — PROPOSED.
 * Эга қарорлари 2026-12-14 (ўша ҳужжатдаги «Эга учун саволлар»га жавоблар):
 *  - 1 (сотувчи бўйича медиана) — CONFIRMED: ҳар сотувчи медианада БИР марта, энг арзон нархи билан; шубҳали арзон
 *    қоидаси солиштириш тўпламида камида `minSellers` (2; эга таклиф қилинган 3 ни 2 га ўзгартирди) турли сотувчи
 *    бўлсагина ишлайди. Сотувчи калити — `smPartnerKey`; калитсиз (админ/эски) таклифлар БИТТА сотувчи ('') — INFERRED
 *    (supermarket.js ҳамкор модели: «AVA'нинг ўз маҳсулоти ЙЎҚ» — калитсиз таклиф битта манбадан деб ҳисобланади).
 *  - 2 (аралаш «Бошқалар» гуруҳлари) — INFERRED (эга жавоби икки маъноли): нарх воситаларидан чиқарилади. Таксономияда
 *    бундай гуруҳ БЕЛГИСИ ЙЎҚ (`mixed` — категория байроғи, бошқа маъно: «категория таклифлари битта рўйхатда»;
 *    `<categoryId>_other` — фақат озиқ-овқат қайта тузиш асбобидаги ном одати, белги эмас: масалан `other_poultry` —
 *    оддий гуруҳ). Гуруҳ id тахмин қилинмайди (1-банд): рўйхат созламада — `excludeGroupIds` (сукут бўш — админ
 *    тўлдирмагунча ўзгариш йўқ).
 *  - 3 (фақат Супермаркет модули очиқ вилоятлар) — CONFIRMED; ҳисоб мантиғи — пастда, `openRegionsOf`.
 *  - 5 (нав медианаси) — CONFIRMED: нав ячейкада камида 3 таклифли бўлса (`varietyMinOffers`) — нав медианаси, акс
 *    ҳолда гуруҳ медианаси. Навда яна камида `minSellers` турли сотувчи шарти — CONFIRMED (эга 2026-12-14: «ҳа»; 1-қоида
 *    нав даражасида ҳам ишлайди).
 *  - 7 («маълумот кам» чегараси 2 ва ҳисоб вақти 02:50) — CONFIRMED.
 *  - 8 (админ кўрган белги қайта пайдо бўлса) — CONFIRMED: пастда, «sm_price_flags».
 *  - 9 (бир гуруҳ — бутун мамлакатда БИТТА бирлик) — CONFIRMED; бирлик танлови — пастда.
 *  (6 — ҳамкор офертасидаги 10-банд, sm_partners.js; 4 ва 10 — бу файлда эмас.)
 *
 * Манба (CONFIRMED, коддан): `platform_products`, `smGroupId > ''` (илова каталоги сўрови билан бир хил). Сотувдаги
 * таклиф — ОДДИЙ харидор ҳозир буюртма қила оладигани (текширув 2026-12-14, 7-банд — буюртма йўли билан бир хил):
 * supermarket.offerSellable (active, нарх > 0) + қолдиқ ≥ энг кичик рухсат этилган миқдор (қадам — stepMilliOf; ҳамкор
 * таклифида smMinQty — farmerDirect.minQtyProblem), намуна эмас (`smSample`), ва шартномали деҳқон таклифи деҳқон
 * режими ҳамма учун очиқ бўлмаса (stage ≠ public) — КИРМАЙДИ (сервер FARMER_DIRECT_CLOSED; шартнома жонли ўқилади —
 * sm_farmer_contracts → contractActive, буюртма йўли каби, таклифдаги smSeller нусхаси эмас).
 * Нарх — ХАРИДОР нархи
 * (supermarket.buyerPriceOf: smBuyerPrice → price; «AVA ҳақи билан»). Вилоят — таклифнинг `smRegionId` (харидорга фақат
 * ўз вилоятидагилари кўринади, supermarket.js OFFER_REGION_MISMATCH); вилояти йўқ таклиф индексга КИРМАЙДИ (санаб,
 * логга ёзилади — қаерга тегишлилигини тахмин қилмаймиз, 1-банд).
 * Модул ёпиқ вилоят (эга 2026-12-14, 3-савол): таклиф вилояти Супермаркет модули очиқ хизмат вилояти бўлмаса — КИРМАЙДИ
 * (`regionClosed`); аввал индексда бўлган бундай вилоят ҳужжати — бўш қатор (бошқа таклифсиз қолган вилоятлар каби).
 * `config/module_defaults` йўқ — фильтр йўқ (module_gate CONFIG_MISSING каби fail-open) + лог
 * SM_PRICE_INDEX_MODULE_CONFIG_MISSING. Чиқарилган гуруҳ (`excludeGroupIds`, 2-савол) таклифи ҳам КИРМАЙДИ (`excludedGroup`).
 *
 * Солиштириш асоси (`u`): қадоқ (unit 'pack' + packQty > 0 + packUnit kg|l|piece) — 1 packUnit нархи, иловадаги
 * `SmOffer.unitPriceOfPack` билан БИР ХИЛ формула: round_half_up(price × 1000 / packQtyMilli). Бошқалар — ўз бирлиги
 * (unit йўқ — гуруҳ бирлиги, holiday.js каби). Ўлчамсиз қадоқ ва номаълум бирлик солиштирилмайди. Ҳар хил бирлик
 * бир-бирига солиштирилмайди (кг нархи дона нархи билан аралашмайди).
 * Гуруҳнинг ягона бирлиги (эга 2026-12-14, 9-савол — CONFIRMED): ҳар гуруҳ БУТУН МАМЛАКАТДА битта бирликда — вилоятлар
 * бир-бирига солиштирилади. Бирлик — таксономиядаги гуруҳ бирлиги (маълум ва 'pack' эмас бўлса); гуруҳ бирлиги 'pack',
 * йўқ ёки номаълум бўлса — шу гуруҳнинг индексга кира оладиган таклифлари орасида энг кўп СОТУВЧИ сотадиган асос бирлиги
 * (тенгда — таклифлари кўпи, кейин алифбо бўйича биринчиси) — CONFIRMED (эга 2026-12-14: «ҳа»; сотувчи бўйича —
 * SRV-Q9-ONE-SELLER-FLIP). Кечаги бирликни сақлаш механизми йўқ — эга 2026-12-14: «ҳозир шарт эмас» (бирлик алмашиб
 * турса — кейин). Асос бирлиги бошқа таклиф индексга ҳам, медианага
 * ҳам КИРМАЙДИ (`unitMismatch`); packUnit'и гуруҳ бирлигига тенг қадоқ — киради (1 packUnit нархида).
 *
 * Шубҳали арзон (outlier) — ячейка (вилоят × гуруҳ × бирлик) ичида, СОТУВЧИ бўйича (эга 2026-12-14, 1 ва 5-саволлар):
 *  - Солиштириш тўплами B: таклифнинг нави ячейкада «ўз тўплами» бўлса (камида `varietyMinOffers` таклиф ВА камида
 *    `minSellers` турли сотувчи) — шу нав таклифлари ('variety'); акс ҳолда — бутун ячейка ('group'). Навсиз таклиф —
 *    доим ячейка. Ячейка тўплами медиана ва ишонч учун ячейканинг БАРЧА таклифларини (навлиларини ҳам) олади, лекин
 *    фақат нав тўпламига кирмаганларни баҳолайди.
 *  - Медиана M — B даги ҳар сотувчининг ЭНГ АРЗОН нархи бўйича (сотувчи бир марта; битта сотувчининг кўп қиммат таклифи
 *    медианани сурмайди). Нарх p < M × (100 − pct) / 100 бўлса (айнан чегарада — шубҳали ЭМАС, «50 %дан ортиқ»
 *    талқини) — индексга кирмайди ва `sm_price_flags`'га ёзилади. Бутун арифметика: p × 200 < M2 × (100 − pct), бу ерда
 *    M2 = 2 × медиана (жуфт сонда икки ўртанинг йиғиндиси).
 *  - B ишончли ⇔ камида `minSellers` турли сотувчи ВА B да белгисиз таклиф бор ёки белгили таклифлардан бири белги
 *    қўйилган кечадаги медианага (белги ҳужжатидаги medianX2, шу ячейка: вилоят, гуруҳ, бирлик тенг бўлса) нисбатан
 *    нормал (нарх тузатилган, SRV-HELD-1). Ишончли B — ундан баҳоланадиган ҳар таклиф жорий медиана билан баҳоланади.
 *  - Ишончсиз B: белгисиз таклиф — ТЕКШИРУВСИЗ киради (бу фақат сотувчилар < minSellers бўлганда бўлади, 1-савол; бундай
 *    қатор `s` < minSellers — пастда);
 *    белгили таклиф — ўз белгиси кечасидаги медианага солиштирилади (server-index-1 ҳимояси: тенгдошлари йўқолган якка
 *    хато нарх ўз медианаси билан «нормал» чиқмайди): нормал бўлса — индексга қайтади, белги ёпилади; бўлмаса ёки асоси
 *    бошқа ячейка — индексга кирмайди, белги очиқ қолади.
 *  Белги ёпилади: баҳоланиб нормал чиқса (`clearReason: 'normal'`), таклиф ўчирилса (`'gone'`) ёки гуруҳи чиқарилса
 *  (`'excluded'` — эга 2026-12-14, SRV-Q2-STALE-FLAGS); сотувдан вақтинча чиқса, вилояти ёпилса ёки бирлиги мос келмаса
 *  (баҳоланмади) — йўқ.
 *
 * Ҳисоб қоидаси калити (`rule` = INDEX_RULES:outlierPct:minSellers:varietyMinOffers) кунлик нусхага ёзилади; p1/p7 фақат
 * шу калит тенг кундан олинади — созлама ёки код қоидаси ўзгарса, нарх ўзгармасдан сохта «арзонлашди» чиқмайди (9-банд
 * ўхшаши). `excludeGroupIds` ва модул очиқ вилоятлар калитда ЙЎҚ: улар бутун гуруҳ/вилоят қаторини олиб ташлайди (қолган
 * қатор ҳисоби ўзгармайди), қайтганда кечаги қатор йўқ — p1 йўқ.
 *
 * Ёзади (ҳар кеча; детерминистик — бир кунда қайта ишга тушса ўша натижа, 21-банд):
 *   sm_price_index/{regionId}            — вилоят: бугунги қаторлар [{g, v, u, p, n, s, id, p1?, p7?, d?}] (d — пастда)
 *                                          (v '' — гуруҳнинг барча навлари; n — таклифлар, s — улардаги турли сотувчилар;
 *                                          p1 — кечаги, p7 — 7 кун олдинги энг арзон); lowDataBelow, minSellers.
 *   sm_price_index/{regionId}/days/{day} — кунлик нусха [{g, v, u, p, n}] — тарих (historyDays кун сақланади).
 *   sm_price_index_groups/{groupId}      — гуруҳ: вилоятлар бўйича қаторлар [{r, v, u, p, n, s, id, d?}] — «қаерда арзон» учун
 *                                          битта ўқиш.
 *   `s` ва ҳужжатдаги `minSellers` (текширув 2026-12-14, SRV-Q1-LOWDATA): 1-савол бўйича сотувчилар < minSellers тўплами
 *   текширилмайди, лекин битта сотувчининг 2+ таклифи n ≥ lowDataBelow — қатор «маълумот кам» эмас эди ва хато нарх
 *   «Бугун арзонлашди»га чиқиши мумкин эди. Илова `s < minSellers` ни ҳам «маълумот кам» деб кўрсатади — CONFIRMED
 *   (эга 2026-12-14: «ҳа»); сервер фақат маълумотни беради (қўшимча майдон, эски илова эътиборсиз қолдиради). Кунлик
 *   нусхада `s` йўқ (тарих солиштирмаси ўзгармайди).
 *   sm_price_flags/{productId}           — шубҳали арзон таклиф (фақат админ ўқийди). Тунги иш таклиф ҳужжатига
 *                                          ТЕГИЛМАЙДИ: platform_products'га ёзиш каталог белгисини оширади
 *                                          (sm_catalog_version) ва барча илова каталогни қайта ўқийди. Таклифни сотувдан
 *                                          олиш — фақат админ қарори «Таклифни яшириш» (эга 2026-12-14 — CONFIRMED;
 *                                          sm_price_admin.js: таклиф модерацияга қайтади — smModeration 'pending',
 *                                          smPriceHold; сотувда бўлмаган таклиф баҳоланмайди — белги очиқ қолади).
 *                                          `basis` ('variety'|'group'), `sellers`, `offers`, `medianX2` — шу тўпламники.
 *     Админ қарори (эга 2026-12-14, 8-савол — CONFIRMED): `status` 'open' — кўрилмаган; бошқа ҳар қиймат — админ қарори
 *     (`status`, `reviewedBy`, `reviewedAt` — 2-босқич админ экрани ёзади). Белги ёзилганда: (а) ёпилган белги қайта
 *     шубҳали (янги давр) — status 'open', аввал қарор бўлса reviewedBy/reviewedAt ўчади; (б) очиқ белгида қарор бор ва
 *     таклиф нархи (offerPrice) ўзгарган — status 'open', reviewedBy/reviewedAt ўчади; (в) қолган ҳолда қарор сақланади.
 *     Ушланган (баҳоланмаган) очиқ белгида ҳам (б) ишлайди — нарх ўзгарса offerPrice янгиланади, қарор бўлса 'open'
 *     (planHeldFlagWrite, SRV-Q8-HELD); белги кечасидаги асос тегилмайди.
 *     Қисқа тарих `history` (энг кўпи 10, эскиси тушади; ёзув {day, event, price, prevStatus?, prevBy?, prevAt?}, event —
 *     'flagged' | 'cleared' (+ reason) | 'reflagged' | 'price_changed') — CONFIRMED (эга 2026-12-14: 10 ёзув — «ҳа»). Ёзув фақат ҳолат ўзгарганда
 *     қўшилади — шу кун қайта ишга тушиш тарихни такрорламайди. ПИИ йўқ: фақат reviewedBy'даги админ id.
 *     Админ қарори ёзуви (эга 2026-12-14, «Нарх назорати» — sm_price_admin.js adminReviewSmPriceFlag): {day, event:
 *     'reviewed', decision: 'ok' | 'hide', by (админ id), price?} — status 'ok' | 'hidden', reviewedBy/reviewedAt билан
 *     бирга, транзакцияда, admin_audit ёзуви билан; бир хил қарор такрори ёзилмайди.
 * Rules: индекс — тизимга кирган фойдаланувчи ўқийди; flags — фақат админ; ёзиш — фақат сервер (Admin SDK).
 * Сотувчи телефони/манзили ЙЎҚ (40-банд): фақат гуруҳ, нав, нарх, сон, таклиф id ва (пастда) сотувчи ТУМАНИ id'си.
 *
 * «Гурландан» белгиси (эга 2026-12-17 — CONFIRMED: вилоятдаги энг арзон нарх ёнида, энг арзон сотувчи фойдаланувчи
 * туманида бўлса, туман номи): вилоят ва гуруҳ қаторларига ИХТИЁРИЙ `d` — шу қатор `id` таклифи сотувчисининг тумани
 * (`sm_partners/{sellerId}.districtId`, рўйхатдан ўтишда мажбурий — sm_partners.validateRegistration). Калит —
 * supermarket.partnerKeyOf(ҳамкор ҳужжати id) = таклифдаги `smPartnerKey` (деҳқон шартномалари каби, юқоридаги
 * `contracted`). Тенг нархда — `id` танлови (кичик таклиф id) сотувчисиники: белги қатор очадиган таклифга мос
 * (INFERRED). Калитсиз таклиф (админ/эски), ҳамкор ҳужжати йўқ ёки туман id'си нотўғри — `d` ЙЎҚ (тахмин йўқ, 1-банд).
 * Орқага мослик: янги ихтиёрий майдон; эски илова қаторни калитлар бўйича ўқийди (sm_price_index.dart) — эътиборсиз.
 * Кунлик нусхада `d` йўқ (тарих солиштирмаси ўзгармайди); индексга кириш қоидаси ўзгармайди — INDEX_RULES ошмайди.
 * Махфийлик: туман — манзил эмас (оферта 10-банди: исм, телефон, манзил кўрсатилмайди); ҳамкор id (телефон) чиқмайди.
 */

const sm = require('./supermarket');
const farmerDirect = require('./sm_farmer_direct');
const moduleGate = require('./module_gate');
const smPartners = require('./sm_partners');

const MODULE = 'sm_price_index';
const PRODUCTS = 'platform_products';
const INDEX = 'sm_price_index';
const DAYS = 'days';
const GROUPS = 'sm_price_index_groups';
const FLAGS = 'sm_price_flags';
const CONFIG_DOC = Object.freeze(['settings', 'sm_price_index']);
const TAXONOMY_DOC = Object.freeze(['taxonomy', 'supermarket']);
/**
 * Модул дарвозаси қатламлари (module_gate.js, «Ҳудудлар ва хизматлар»): config/module_defaults → geo_district_modules →
 * service_area_modules. Модул id — supermarket.js supermarketGate (`moduleOpenFor(db, 'supermarket', …)`) билан бир хил.
 */
const MODULE_DEFAULTS_DOC = Object.freeze(['config', 'module_defaults']);
const SM_MODULE_ID = 'supermarket';
const SCHEMA = 1;
/**
 * Индексга кириш қоидалари версияси: қайси таклиф киришини ўзгартирадиган ҳар код ўзгаришида ОШИРИЛАДИ (тарих
 * солиштирмаси шу билан — ruleKeyOf). 1 — дастлабки (2026-12-13); 2 — буюртма қилиб бўладиган қолдиқ, деҳқон
 * режими, очиқ белгили таклиф (текширув 2026-12-14); 3 — ёлғиз белгили таклиф белги кечасидаги медианага, деҳқон
 * шартномаси жонли (иккинчи текширув 2026-12-14); 4 — белгилилар ячейкаси: бири ўз асосига кўра нормал бўлса бутун
 * ячейка жорий медиана билан (кўзғалмас нуқта, SRV-HELD-2; учинчи текширув 2026-12-14); 5 — эга қарорлари 2026-12-14:
 * медиана сотувчи бўйича ва камида minSellers сотувчи (1), нав медианаси (5), гуруҳда ягона бирлик (9), фақат модул
 * очиқ вилоятлар (3), чиқарилган гуруҳлар (2). 5 ичида (ҳали deploy қилинмаган — 5 билан ҳисобланган кун йўқ, шунинг
 * учун 6 керак эмас): текширув 2026-12-14 тузатишлари — бирлик кўпчилиги сотувчилар бўйича, нофаол туман фильтри йўқ.
 */
const INDEX_RULES = 5;
/** Илова каталоги сўрови чегараси (supermarket_repository.dart `limit(2000)`): ошса илова баъзи гуруҳларни кўрмайди — лог. */
const APP_CATALOG_LIMIT = 2000;
/**
 * Кунлик жадвал (Тошкент): 02:50 — бошқа тунги ишлар (00:10, 03:30, 04:20, 04:40) билан устма-уст тушмайди.
 * CONFIRMED (эга 2026-12-14, 7-савол).
 */
const SCHEDULE = '50 2 * * *';
const DAY_MS = 86400000;
/** Битта ҳужжатдаги қаторлар чегараси (1 MiB дан узоқ; каталог ≤ 2000 таклиф). Ошса — тартиб бўйича кесилади + лог. */
const MAX_ROWS = 6000;
const WRITE_CHUNK = 400;
/** Белги тарихи узунлиги (8-савол; CONFIRMED эга 2026-12-14): энг кўпи 10 ёзув, эскиси тушади — ҳужжат ўсиб кетмайди. */
const HISTORY_MAX = 10;
/** `excludeGroupIds` узунлиги чегараси (2-савол): таксономиядаги гуруҳлар сонидан катта, ҳужжат кичик қолади. */
const EXCLUDE_GROUPS_MAX = 200;

/**
 * Сукут. lowDataBelow 2 — CONFIRMED (эга 2026-12-14, 7-савол); outlierPct 50 — CONFIRMED (эга 2026-12-13);
 * minSellers 2 — CONFIRMED (эга 2026-12-14, 1-савол); varietyMinOffers 3 — CONFIRMED (эга 2026-12-14, 5-савол);
 * excludeGroupIds бўш — INFERRED (2-савол: админ тўлдирмагунча ўзгариш йўқ).
 */
const DEFAULTS = Object.freeze({
  enabled: true, outlierPct: 50, lowDataBelow: 2, historyDays: 30, minSellers: 2, varietyMinOffers: 3, excludeGroupIds: Object.freeze([]),
});
const PACK_UNITS = Object.freeze(['kg', 'l', 'piece']);
const ID_RE = /^[A-Za-z0-9_-]{1,64}$/;
/** Ҳужжат id сифатида ишлатиладиган вилоят/гуруҳ id: ID_RE ва Firestore заҳираси эмас (`__…__` — ёзишда хато). */
const docIdOk = (s) => typeof s === 'string' && ID_RE.test(s) && !/^__.*__$/.test(s);
/**
 * Таклифдан фақат шу майдонлар ўқилади (`select`) — тармоқ ва хотира тежами. Ҳисоб ўқийдиган ҳар майдон шу ерда бўлиши
 * ШАРТ (йўқ бўлса production'да undefined — қоида жимгина бузилади): соф тест PF1 ўқилган майдонларни ёзиб солиштиради.
 */
const PRODUCT_FIELDS = Object.freeze(['smGroupId', 'smVariety', 'price', 'smBuyerPrice', 'unit', 'packQty', 'packUnit', 'smStatus',
  'stock', 'smSample', 'smRegionId', 'smDeleted', 'qtyStep', 'smMinQty', 'smPartnerKey']);

const isPlainObject = (v) => v !== null && typeof v === 'object' && !Array.isArray(v);
const intIn = (v, lo, hi) => Number.isInteger(v) && v >= lo && v <= hi;
/** Фақат ўз майдони (прототип калити — 'constructor' ва ҳ.к. — эмас). */
const own = (o, k) => (o != null && Object.prototype.hasOwnProperty.call(o, k) ? o[k] : undefined);

/**
 * Созлама (соф): нотўғри/йўқ қиймат — DEFAULTS (сабаблари `problems` да, логга). `excludeGroupIds` — бутунлай тўғри
 * рўйхат ёки сукут (бўш): массив, ≤ EXCLUDE_GROUPS_MAX, ҳар id — индекс гуруҳ id'си каби (docIdOk); битта хато id —
 * бутун рўйхат сукутга (бошқа майдонлар каби; логда кўринади).
 */
function configOf(raw) {
  const d = isPlainObject(raw) ? raw : {};
  const problems = [];
  const pick = (key, ok) => {
    if (d[key] === undefined) return DEFAULTS[key];
    if (ok(d[key])) return d[key];
    problems.push(key);
    return DEFAULTS[key];
  };
  return {
    enabled: pick('enabled', (v) => typeof v === 'boolean'),
    outlierPct: pick('outlierPct', (v) => intIn(v, 1, 90)),
    lowDataBelow: pick('lowDataBelow', (v) => intIn(v, 1, 20)),
    historyDays: pick('historyDays', (v) => intIn(v, 8, 90)),
    minSellers: pick('minSellers', (v) => intIn(v, 2, 20)),
    varietyMinOffers: pick('varietyMinOffers', (v) => intIn(v, 2, 50)),
    excludeGroupIds: [...pick('excludeGroupIds', (v) => Array.isArray(v) && v.length <= EXCLUDE_GROUPS_MAX && v.every(docIdOk))],
    problems,
  };
}

/** Тошкент санаси (YYYY-MM-DD). */
function dayKeyOf(nowMs) {
  return sm.tashkentParts(nowMs).dateKey;
}

/** YYYY-MM-DD ± n кун (календар, UTC асосида — вақт минтақасига боғлиқ эмас). */
function addDays(dayKey, n) {
  const [y, m, d] = dayKey.split('-').map(Number);
  const t = new Date(Date.UTC(y, m - 1, d) + n * DAY_MS);
  const pad = (x) => String(x).padStart(2, '0');
  return `${t.getUTCFullYear()}-${pad(t.getUTCMonth() + 1)}-${pad(t.getUTCDate())}`;
}

/** Таксономия → {groupId: unit}. */
function groupUnitsOf(taxonomy) {
  const out = {};
  const cats = taxonomy && Array.isArray(taxonomy.categories) ? taxonomy.categories : [];
  for (const c of cats) {
    for (const g of (c && Array.isArray(c.groups) ? c.groups : [])) {
      if (g && typeof g.id === 'string' && g.id) out[g.id] = typeof g.unit === 'string' ? g.unit : '';
    }
  }
  return out;
}

/**
 * Солиштириш асоси ва нархи (соф). `price` — харидор нархи (бутун). Қайтаради {u, p} ёки {skip: сабаб}.
 * Қадоқ формуласи иловадаги SmOffer.unitPriceOfPack билан бир хил (паритет — sm_price_index_pure.test.js P-вектори
 * ва test/features/supermarket/sm_price_index_test.dart).
 */
function basisOf(d, groupUnit, price) {
  const raw = typeof d.unit === 'string' ? d.unit.trim() : '';
  const unit = raw || (typeof groupUnit === 'string' ? groupUnit : '');
  if (!unit) return { skip: 'NO_UNIT' };
  if (!sm.UNITS.includes(unit)) return { skip: 'UNKNOWN_UNIT' };
  if (unit !== 'pack') return { u: unit, p: price };
  // Фақат сон (сатр/boolean эмас): сервер текшируви (supermarket.js PACK_QTY_INVALID) ва илова (`packQty is num`) билан бир хил.
  const q = sm.toMilli(d.packQty);
  const pu = typeof d.packUnit === 'string' ? d.packUnit.trim() : '';
  if (q == null || q <= 0 || !PACK_UNITS.includes(pu)) return { skip: 'PACK_WITHOUT_SIZE' };
  return { u: pu, p: Math.floor((price * 1000 + Math.floor(q / 2)) / q) };
}

/** 2 × медиана (бутун; рўйхат ўсувчи тартибда, бўш эмас). */
function medianX2(sorted) {
  const n = sorted.length;
  const mid = Math.floor(n / 2);
  return n % 2 === 1 ? 2 * sorted[mid] : sorted[mid - 1] + sorted[mid];
}

/** Шубҳали арзонми: p < M × (100 − pct)/100, яъни p × 200 < M2 × (100 − pct). Айнан чегарада — йўқ. */
function isOutlier(p, mX2, pct) {
  return p * 200 < mX2 * (100 - pct);
}

/** Таклифнинг нав id'си (бўш — навсиз). */
function varietyIdOf(d) {
  const v = d && d.smVariety;
  const id = isPlainObject(v) && typeof v.id === 'string' ? v.id.trim() : '';
  return ID_RE.test(id) ? id : '';
}

/**
 * Сотувчи калити (1-савол): ҳамкор таклифида шаффоф `smPartnerKey` (supermarket.partnerKeyOf — сотувчи бўйича битта).
 * Калитсиз таклифлар (админ/эски) — БИТТА сотувчи (''), INFERRED: AVA'нинг ўз маҳсулоти йўқ (supermarket.js ҳамкор
 * модели), калитсизлар битта манба деб саналади — улар бир-бирининг медианасини ҳам, «сотувчилар сони»ни ҳам оширмайди.
 */
function sellerKeyOf(d) {
  return d && typeof d.smPartnerKey === 'string' ? d.smPartnerKey.trim() : '';
}

/**
 * Гуруҳнинг ягона солиштириш бирлиги (соф, 9-савол). groupUnit — таксономиядаги бирлик; counts — Map(асос бирлиги →
 * {sellers, offers}: турли сотувчилар ва таклифлар сони) шу гуруҳнинг индексга кира оладиган таклифлари бўйича (бутун
 * мамлакат, модул очиқ вилоятлар). Таксономия бирлиги маълум ва 'pack' эмас — ўша (таклифи бўлмаса ҳам); акс ҳолда
 * энг кўп СОТУВЧИ сотадигани, тенгда — таклифлари кўпи, у ҳам тенг — алифбода биринчиси (PROPOSED). Сотувчи бўйича —
 * 1-савол тамойили (сотувчи бир марта): битта сотувчи бошқа бирликдаги кўп SKU билан бутун мамлакатда гуруҳ бирлигини
 * алмаштириб, бошқа вилоятлар қаторларини йўқ қилмасин (SRV-Q9-ONE-SELLER-FLIP, текширув 2026-12-14). Кечаги бирликни
 * ушлаб туриш (гистерезис) йўқ — PROPOSED, эга қарори керак. Таклиф йўқ — ''.
 */
function canonicalUnitOf(groupUnit, counts) {
  if (typeof groupUnit === 'string' && groupUnit !== 'pack' && sm.UNITS.includes(groupUnit)) return groupUnit;
  let best = '';
  let bestS = 0;
  let bestN = 0;
  const entries = counts instanceof Map ? [...counts] : [];
  for (const [u, c] of entries.sort(([a], [b]) => cmpStr(a, b))) {
    const sellers = c && Number.isInteger(c.sellers) ? c.sellers : 0;
    const offers = c && Number.isInteger(c.offers) ? c.offers : 0;
    if (sellers > bestS || (sellers === bestS && offers > bestN)) { best = u; bestS = sellers; bestN = offers; }
  }
  return best;
}

/**
 * Энг кичик рухсат этилган буюртма миқдори (мили) — буюртма йўли билан БИР ХИЛ: қадам (supermarket.stepMilliOf, айнан
 * priceSupermarketOrder ифодаси) ва ҳамкор таклифида smMinQty (supermarket.js MIN_QTY — farmerDirect.minQtyProblem фақат
 * smPartnerKey бор таклифда); миқдор қадамга каррали бўлиши шарт. Илова кўзгуси — SmOffer.minOrderMilli.
 */
function minOrderMilliOf(d) {
  const step = sm.stepMilliOf(d);
  const m = d && d.smPartnerKey ? sm.toMilli(d.smMinQty) : null;
  return m != null && m > step ? Math.ceil(m / step) * step : step;
}

/**
 * Оддий харидор ҲОЗИР буюртма қила оладими (миқдор/қолдиқ томондан): сотувда (offerSellable) ВА қолдиқ ≥ энг кичик
 * миқдор. Аввал фақат stock > 0 эди — 0.5 кг қолдиқли (қадам 1 кг) таклиф индексда «энг арзон» бўлиб, буюртмада
 * OUT_OF_STOCK / QTY_STEP_INVALID (текширув 2026-12-14). Илова SmOffer.available (stock ≥ step) билан ҳам мос.
 */
function orderableNow(d) {
  if (!sm.offerSellable(d)) return false;
  const stock = sm.toMilli(Number(d.stock));
  return stock != null && stock >= minOrderMilliOf(d);
}

/**
 * Таклиф ОДДИЙ харидорга ҳозир буюртма қилинадими (деҳқон режимисиз қисм): объект, намуна эмас (`smSample`), ўчирилмаган
 * (`smDeleted`) ва orderableNow. ЯГОНА предикат (7-банд): buildIndex ва нарх қидируви (price_search.js, эга 2026-12-18).
 * Деҳқон режими — алоҳида farmerClosedFor (шартномалар жонли ўқилади).
 */
function orderableOffer(d) {
  return isPlainObject(d) && d.smSample !== true && d.smDeleted !== true && orderableNow(d);
}

/**
 * Шартномали деҳқон таклифи ОДДИЙ харидорга ёпиқми — буюртма йўли кўзгуси (supermarket.js placeSupermarketOrder:
 * farmerDirect.planFarmerOrder → sm_farmer_contracts/{sellerId} contractActive → farmerDirectOpen): ҳамкор таклифи
 * (smPartnerKey), деҳқон гуруҳида, сотувчисининг шартномаси БУГУН кучда (`contracted` — partnerKey'лар, жонли
 * шартномалардан) ва режим ҳамма учун очиқ эмас (stage off — ҳеч кимга, internal — фақат админ/тестер; бу индекс эса
 * ҳаммага). Таклифдаги smSeller нусхаси ИШЛАТИЛМАЙДИ: у ёзилган пайтда ҳисобланади — signedAt келажакда бўлса
 * contract:false бўлиб қолади, сервер эса шу кундан рад этади (SRV-FARMER-1). Созлама йўқ/бузуқ (`fs` null) — деҳқон
 * режими йўқ: сервер бундай таклифни оддий деб сотади.
 */
function farmerClosedFor(d, fs, contracted) {
  if (!fs || fs.stage === 'public' || !contracted) return false;
  return !!d.smPartnerKey && farmerDirect.isFarmerGroup(fs, d.smGroupId) && contracted.has(d.smPartnerKey);
}

/**
 * Белгили таклиф ўз асосига кўра нормалми (SRV-HELD-1): асос (белги ҳужжатидаги medianX2 — белги қўйилган кечадаги
 * медиана) ШУ ячейкадан бўлса (вилоят, гуруҳ, бирлик тенг; таклиф кўчирилган бўлса — эски ячейка медианаси асос эмас) ва
 * нарх жорий outlierPct бўйича шубҳали бўлмаса. Асос йўқ ёки бузуқ — `false` (аввалги қарор, белги очиқ).
 */
function heldRefOk(ref, r, g, u, p, pct) {
  return !!ref && ref.r === r && ref.g === g && ref.u === u && !isOutlier(p, ref.mX2, pct);
}

/**
 * Тарих солиштирмаси калити: қоидалар версияси + қайси таклиф индексга киришини ўзгартирадиган созламалар (outlierPct,
 * minSellers, varietyMinOffers) — бошқа қоида билан ҳисобланган кун билан солиштирилмайди.
 */
const ruleKeyOf = (cfg) => `${INDEX_RULES}:${cfg.outlierPct}:${cfg.minSellers}:${cfg.varietyMinOffers}`;

const cmpStr = (a, b) => (a < b ? -1 : a > b ? 1 : 0);
/** Энг арзон танлови: нарх, тенгда таклиф id (барқарор). */
const better = (a, b) => a.p < b.p || (a.p === b.p && a.id < b.id);

/**
 * Супермаркет модули очиқ хизмат вилоятлари (соф, эга 2026-12-14, 3-савол). Модул ҳолати — module_gate.js нинг ЎЗ соф
 * функциялари (configFromMap, overrideFromDoc, computeModuleStatus — клиент ServiceConfig нусхаси; бу ерда такрорланмайди),
 * вилоят — sm_partners.serviceRegionOf (geo_districts.regionId + админ бириктириши, таклиф smRegionId'си шу қоидадан).
 *
 * Хизмат вилояти R очиқ ⇔ serviceRegionOf(d) === R бўлган бирор туман d да модул 'enabled' — туман даражасида ёки
 * унинг бирор МФЙ (service_area) даражасида (фойдаланувчи ҳудуди туман ёки МФЙ бўлади — module_gate moduleOpenFor).
 * МФЙ override'и бўлмаса унинг ҳолати туманникига тенг — шунинг учун фақат шу модулни override қилган МФЙлар керак.
 * Туман/МФЙ `active` майдони ТЕКШИРИЛМАЙДИ — сервер дарвозаси билан бир хил (SRV-Q3-INACTIVE, текширув 2026-12-14):
 * module_gate.moduleOpenFor, supermarket.serviceRegionOfDistrict ва getSupermarketAccess уни ўқимайди — сақланган тумани
 * нофаол харидор модул очиқ бўлса у ерда сота олади; бундай вилоят нарх воситаларида ҳам кўринсин. Ягона конвенция
 * клиентда ва у ҳам бир хил эмас (танлов рўйхатлари `active == true` сўрови, модел сукути `active ?? true`) — сервер
 * учун ҳужжатли конвенция йўқ, спецификация бўйича фильтр йўқ. Нофаол туманни ёпиш керак бўлса — дарвоза билан бирга
 * (эга қарори).
 * Вилояти (`regionId`) йўқ туман ҳисобга олинмайди — supermarket.serviceRegionOfDistrict каби (у бундай туманга
 * хизмат вилояти бириктирилган бўлса ҳам '' қайтаради: таклифи вилоятсиз, индексга кирмайди).
 *
 * @param {object} p
 * @param {object|null} p.defaultsDoc — config/module_defaults маълумоти; null (ҳужжат йўқ) → null: фильтр йўқ
 *   (module_gate CONFIG_MISSING — fail-open). Бўш ҳужжат ({}) — ҳақиқий созлама (ҳаммаси ёпиқ бўлиши мумкин).
 * @param {object} p.serviceRegions — sm_partners.serviceRegionsOf(settings/sm_service_regions).
 * @param {Array<{id:string, regionId?:string}>} p.districts — geo_districts.
 * @param {object} p.districtModules — {districtId: geo_district_modules маълумоти}.
 * @param {Array<{districtId?:string, data:object}>} p.areas — service_area_modules маълумоти (`data`) + service_areas/{id}
 *   дан districtId.
 * @returns {Set<string>|null}
 */
function openRegionsOf({ defaultsDoc, serviceRegions, districts = [], districtModules = {}, areas = [] }) {
  if (defaultsDoc == null) return null;
  const defaults = moduleGate.configFromMap(defaultsDoc);
  const enforce = isPlainObject(defaultsDoc) && defaultsDoc.enforce === true;
  const open = (district, area) => moduleGate.computeModuleStatus({ defaults, enforce, district, area }, SM_MODULE_ID) === 'enabled';
  /** districtId → [МФЙ override] (фақат шу модулни override қилганлари). */
  const areasOf = new Map();
  for (const a of Array.isArray(areas) ? areas : []) {
    if (!a) continue;
    const dId = typeof a.districtId === 'string' ? a.districtId.trim() : '';
    const ov = moduleGate.overrideFromDoc(a.data);
    if (!dId || !Object.prototype.hasOwnProperty.call(ov, SM_MODULE_ID)) continue;
    if (!areasOf.has(dId)) areasOf.set(dId, []);
    areasOf.get(dId).push(ov);
  }
  const out = new Set();
  const list = (Array.isArray(districts) ? districts : []).filter((d) => d && typeof d.id === 'string' && d.id);
  for (const d of list.sort((a, b) => cmpStr(a.id, b.id))) {
    const geo = typeof d.regionId === 'string' ? d.regionId : '';
    if (!geo) continue;
    const r = smPartners.serviceRegionOf(d.id, geo, serviceRegions);
    if (typeof r !== 'string' || !r || out.has(r)) continue;
    const dov = moduleGate.overrideFromDoc(own(districtModules, d.id));
    if (open(dov, {}) || (areasOf.get(d.id) || []).some((aov) => open(dov, aov))) out.add(r);
  }
  return out;
}

/** Белги тарихига ёзув қўшиш (соф, 8-савол): энг кўпи HISTORY_MAX, эскиси тушади; бузуқ (объект эмас) ёзувлар ташланади. */
function appendHistory(prev, entry) {
  const list = Array.isArray(prev) ? prev.filter(isPlainObject) : [];
  return [...list, entry].slice(-HISTORY_MAX);
}

/** Бекор бўлаётган админ қарорини тарих ёзувига қўшиш: prevStatus, prevBy (админ id), prevAt (reviewedAt нусхаси). */
function withPrevDecision(e, prev) {
  if (typeof prev.status === 'string') e.prevStatus = prev.status;
  if (typeof prev.reviewedBy === 'string' && prev.reviewedBy) e.prevBy = prev.reviewedBy;
  if (prev.reviewedAt != null) e.prevAt = prev.reviewedAt;
  return e;
}

/**
 * Шубҳали белги ёзуви режаси (соф, эга 2026-12-14, 8-савол — CONFIRMED). prev — мавжуд ҳужжат маълумоти (йўқ — null),
 * f — buildIndex белгиси, day — бугун. Қайтаради { set, del, create }: set — merge билан ёзиладиган майдонлар (вақт
 * белгиларисиз), del — ўчириладиган майдонлар, create — янги ҳужжат.
 *  - янги — status 'open', firstDay/episodeDay, тарих 'flagged';
 *  - (а) ёпилган белги қайта шубҳали (active !== true) — янги давр: episodeDay, clearedDay/clearReason ўчади, status
 *    'open'; аввалги status 'open' бўлмаса (админ қарори) — reviewedBy/reviewedAt ўчади; тарих 'reflagged';
 *  - (б) очиқ белги, админ қарори бор (status !== 'open') ва таклиф нархи сақланган offerPrice'дан бошқа (йўқ ёки
 *    бузуқ ҳам — қарор эски нархга эди) — status 'open', reviewedBy/reviewedAt ўчади; тарих 'price_changed';
 *  - (в) қолган ҳолда — админ қарори (status, reviewedBy, reviewedAt) ва тарих ўзгармайди.
 * Тарих ёзувида аввалги қарор (prevStatus, prevBy, prevAt — reviewedAt нусхаси) — фақат қарор бекор бўлганда: reviewedAt
 * ўчирилади, қарор вақти тарихда қолсин (SRV-Q8-AUDIT, текширув 2026-12-14). Тарих қисқа (≤ 10) — тўлиқ модерация изи
 * эмас: 2-босқич админ экрани ҳар қарорни алоҳида admin_audit ёзуви билан (транзакцияда) сақлаши керак (41-банд).
 */
function planFlagWrite(prev, f, day) {
  const set = { ...f, active: true, lastDay: day };
  const del = [];
  const entry = (event) => ({ day, event, price: f.offerPrice });
  if (!isPlainObject(prev)) {
    Object.assign(set, { status: 'open', firstDay: day, episodeDay: day, history: appendHistory(null, entry('flagged')) });
    return { set, del, create: true };
  }
  const reviewed = prev.status !== 'open';
  const reopen = (event) => {
    const e = entry(event);
    if (reviewed) {
      withPrevDecision(e, prev);
      del.push('reviewedBy', 'reviewedAt');
    }
    set.status = 'open';
    set.history = appendHistory(prev.history, e);
  };
  if (prev.active !== true) {
    set.episodeDay = day;
    del.push('clearedDay', 'clearReason');
    reopen('reflagged');
  } else if (reviewed && prev.offerPrice !== f.offerPrice) {
    reopen('price_changed');
  }
  return { set, del, create: false };
}

/**
 * Белгини ёпиш режаси (соф): merge билан ёзиладиган майдонлар. reason — 'normal' | 'gone' | 'excluded'; price —
 * таклифнинг ҳозирги харидор нархи (фақат 'normal' да). Админ қарори (status…) ўзгармайди.
 */
function planFlagClear(prev, reason, day, price) {
  const e = { day, event: 'cleared', reason };
  if (Number.isInteger(price)) e.price = price;
  return { active: false, clearedDay: day, clearReason: reason, history: appendHistory(prev && prev.history, e) };
}

/**
 * Ушланган (баҳоланмаган) очиқ белги ёзуви (соф, SRV-Q8-HELD, текширув 2026-12-14). Ушланган таклиф buildIndex'да
 * баҳоланмайди — planFlagWrite чақирилмайди; аммо сотувчи нархни ўзгартирса 8-савол (б) шу ерда ҳам ишлаши керак, акс
 * ҳолда эски нархга қилинган админ қарори ушланиш давомида (чексиз бўлиши мумкин) сақланиб қоларди.
 * prev — белги ҳужжати (active true), h — buildIndex.heldOffers ёзуви. Қайтаради { set, del } ёки null (ёзиш керак эмас).
 *  - offerPrice ўзгармаган — null (шу кун қайта ишлаш ҳеч нарса ёзмайди, 21-банд);
 *  - ўзгарган — offerPrice (ва таклиф шу белги ячейкасида бўлса `price` — бирлик нархи; бошқа ячейкада бўлса бирлиги
 *    бошқа, `price` тегилмайди); қарор бор (status !== 'open') — status 'open', reviewedBy/reviewedAt ўчади, тарих
 *    'price_changed' (prevStatus/prevBy/prevAt). Қарорсиз очиқ белгида тарих ёзилмайди (planFlagWrite (в) каби).
 * Белги кечасидаги асос (medianX2, regionId, groupId, unit) ТЕГИЛМАЙДИ — ушлаш ва ишонч ўша асосга таянади (SRV-HELD-1),
 * шунинг учун кўзғалмас нуқта (SRV-HELD-2) ўзгармайди. lastDay ҳам тегилмайди — у «баҳоланиб шубҳали чиққан охирги кун».
 */
function planHeldFlagWrite(prev, h, day) {
  if (!isPlainObject(prev) || prev.active !== true || !h || prev.offerPrice === h.offerPrice) return null;
  const set = { offerPrice: h.offerPrice };
  const del = [];
  if (prev.regionId === h.regionId && prev.groupId === h.groupId && prev.unit === h.unit) set.price = h.price;
  if (prev.status !== 'open') {
    const e = withPrevDecision({ day, event: 'price_changed', price: h.offerPrice }, prev);
    set.status = 'open';
    set.history = appendHistory(prev.history, e);
    del.push('reviewedBy', 'reviewedAt');
  }
  return { set, del };
}

/** Туман id шакли — sm_partners.js рўйхатдан ўтиш текширувидаги DISTRICT_RE билан бир хил. */
const DISTRICT_ID_RE = /^[a-z0-9_-]{2,40}$/;

/**
 * Ҳамкор ҳужжатлари → Map(smPartnerKey → туман id) (соф, «Гурландан» белгиси). partners — [{id, districtId}]
 * (sm_partners ҳужжат id ва туман). Туман id'си нотўғри/йўқ — киритилмайди.
 */
function sellerDistrictsOf(partners) {
  const out = new Map();
  for (const p of Array.isArray(partners) ? partners : []) {
    const id = p && typeof p.id === 'string' ? p.id : '';
    const d = p && typeof p.districtId === 'string' ? p.districtId.trim() : '';
    if (id && DISTRICT_ID_RE.test(d)) out.set(sm.partnerKeyOf(id), d);
  }
  return out;
}

/** Қатор `d` майдони (соф): энг арзон таклиф сотувчисининг тумани; калитсиз ёки маълумотсиз — {} (майдон йўқ). */
function districtFieldOf(sellerDistricts, sellerKey) {
  if (!sellerKey || !(sellerDistricts instanceof Map)) return {};
  const d = sellerDistricts.get(sellerKey);
  return typeof d === 'string' && DISTRICT_ID_RE.test(d) ? { d } : {};
}

/** Тўпламдаги ҳар сотувчининг энг арзон нархи (1-савол): Map сотувчи → p. */
function sellerMinsOf(list) {
  const mins = new Map();
  for (const x of list) {
    const m = mins.get(x.s);
    if (m === undefined || x.p < m) mins.set(x.s, x.p);
  }
  return mins;
}

/**
 * Индексни ҳисоблаш (соф). offers — [{id, data}], groupUnits — {groupId: unit}, cfg — configOf(), held — белгиси очиқ
 * таклиф id'лари (Set), heldRefs — уларнинг белги кечасидаги асоси (Map id → {r, g, u, mX2}; йўқ — ушланади), farmer —
 * farmerDirect.farmerSettingsOf() ёки null, contracted — шартномаси бугун кучдаги ҳамкор калитлари (Set), openRegions —
 * модул очиқ хизмат вилоятлари (openRegionsOf; null — фильтр йўқ), sellerDistricts — sellerDistrictsOf() (йўқ — `d` ёзилмайди).
 * Қайтаради: { regions: {r: rows}, groups: {g: rows}, flags: [...], heldOffers: [...], judged: Set, stats } (regions/groups —
 * прототипсиз объект: id 'constructor' бўлса ҳам хавфсиз). judged — бугун қарори чиққан таклифлар (индексга кирди ёки
 * белгиланди; ушланганлардан бошқаси) — runPriceIndex очиқ белгини шулар учун 'normal' билан ёпади. heldOffers —
 * ушланганлар {productId, regionId, groupId, unit, price, offerPrice} (ҳозирги ячейка ва нарх) — planHeldFlagWrite учун.
 * Region rows: {g, v, u, p, n, s, id, d?} (v '' — барча навлар); group rows: {r, v, u, p, n, s, id, d?}. n — таклифлар, s — шу
 * қатор таклифларидаги турли сотувчилар (sellerKeyOf), d — `id` таклифи сотувчисининг тумани («Гурландан»). Тартиб — детерминистик.
 * stats: кирмаганлар биринчи сабаби бўйича бир марта саналади — noRegion, notComparable (гуруҳ id/асос), excludedGroup,
 * regionClosed, unitMismatch; outliers — бугун белгиланган, held — ушланган, unchecked — текширувсиз кирган (тўпламда
 * сотувчилар < minSellers).
 */
function buildIndex({ offers, groupUnits, cfg, held = new Set(), heldRefs = new Map(), farmer = null, contracted = new Set(), openRegions = null,
  sellerDistricts = null }) {
  const stats = { offers: 0, sellable: 0, noRegion: 0, notComparable: 0, excludedGroup: 0, regionClosed: 0, unitMismatch: 0,
    outliers: 0, held: 0, unchecked: 0, farmerClosed: 0, rows: 0, truncated: 0 };
  const excluded = new Set(Array.isArray(cfg.excludeGroupIds) ? cfg.excludeGroupIds : []);
  const pct = cfg.outlierPct;
  /** Индексга кира оладиган таклифлар (бирлик танловидан олдин): {id, r, g, u, v, s, p, price}. */
  const comparable = [];
  for (const o of offers) {
    stats.offers += 1;
    const d = o && o.data;
    const id = o && typeof o.id === 'string' ? o.id : '';
    if (!id || !orderableOffer(d)) continue;
    const price = sm.buyerPriceOf(d);
    if (!Number.isInteger(price) || price <= 0) continue;
    if (farmerClosedFor(d, farmer, contracted)) { stats.farmerClosed += 1; continue; }
    stats.sellable += 1;
    const r = typeof d.smRegionId === 'string' ? d.smRegionId.trim() : '';
    if (!docIdOk(r)) { stats.noRegion += 1; continue; }
    const g = d.smGroupId;
    if (!docIdOk(g)) { stats.notComparable += 1; continue; }
    if (excluded.has(g)) { stats.excludedGroup += 1; continue; }
    if (openRegions && !openRegions.has(r)) { stats.regionClosed += 1; continue; }
    const b = basisOf(d, own(groupUnits, g), price);
    if (b.skip) { stats.notComparable += 1; continue; }
    comparable.push({ id, r, g, u: b.u, v: varietyIdOf(d), s: sellerKeyOf(d), p: b.p, price });
  }

  // Гуруҳнинг ягона бирлиги (9-савол): бирлиги бошқа таклиф медианага ҳам, индексга ҳам кирмайди. Кўпчилик — сотувчилар
  // бўйича (canonicalUnitOf).
  const unitCounts = new Map();
  for (const x of comparable) {
    if (!unitCounts.has(x.g)) unitCounts.set(x.g, new Map());
    const m = unitCounts.get(x.g);
    if (!m.has(x.u)) m.set(x.u, { sellers: new Set(), offers: 0 });
    const c = m.get(x.u);
    c.sellers.add(x.s);
    c.offers += 1;
  }
  const unitOfGroup = new Map();
  for (const [g, m] of unitCounts) {
    const counts = new Map([...m].map(([u, c]) => [u, { sellers: c.sellers.size, offers: c.offers }]));
    unitOfGroup.set(g, canonicalUnitOf(own(groupUnits, g), counts));
  }
  /** cell `${r}\u0000${g}\u0000${u}` → [{id, v, s, p, price}] */
  const cells = new Map();
  for (const x of comparable) {
    if (x.u !== unitOfGroup.get(x.g)) { stats.unitMismatch += 1; continue; }
    const key = `${x.r}\u0000${x.g}\u0000${x.u}`;
    if (!cells.has(key)) cells.set(key, []);
    cells.get(key).push(x);
  }

  const regions = Object.create(null);
  const groups = Object.create(null);
  const flags = [];
  const heldOffers = [];
  const judged = new Set();
  const keys = [...cells.keys()].sort(cmpStr);
  for (const key of keys) {
    const [r, g, u] = key.split('\u0000');
    const list = cells.get(key);
    // Солиштириш тўпламлари (5-савол): ўз тўплами бўладиган навлар (камида varietyMinOffers таклиф ва minSellers
    // сотувчи) — ҳар бири ўзини баҳолайди; ячейка тўплами — медиана ва ишонч учун БАРЧА таклифлар, баҳолайди эса
    // навга кирмаганларни.
    const byVariety = new Map();
    for (const x of list) {
      if (!x.v) continue;
      if (!byVariety.has(x.v)) byVariety.set(x.v, []);
      byVariety.get(x.v).push(x);
    }
    const bases = [];
    const inVariety = new Set();
    for (const v of [...byVariety.keys()].sort(cmpStr)) {
      const arr = byVariety.get(v);
      if (arr.length < cfg.varietyMinOffers || sellerMinsOf(arr).size < cfg.minSellers) continue;
      bases.push({ basis: 'variety', members: arr, judge: arr });
      for (const x of arr) inVariety.add(x);
    }
    const rest = list.filter((x) => !inVariety.has(x));
    if (rest.length) bases.push({ basis: 'group', members: list, judge: rest });
    const kept = [];
    // Тўплам ишончли — камида minSellers сотувчи (1-савол) ВА белгисиз таклиф бор ёки белгили таклифлардан бири белги
    // қўйилган кечадаги медианага нисбатан нормал (нархи тузатилган, SRV-HELD-1). Ишончсиз тўпламда медиана ишлатилмайди:
    // белгисиз — текширувсиз (сотувчилар кам), белгили — ўз белги кечасидаги медианаси билан (якка хато нарх ўз
    // медианаси билан «нормал» чиқмасин, server-index-1).
    //
    // Кўзғалмас нуқта (SRV-HELD-2; 21-банд) — тўплам бўйича ишонч билан ҳам сақланадиган ҲОЛАТ (индекс қаторлари ва
    // белгилар) учун: шу кун қайта ишласа ёки эртасига нарх ўзгармаса, натижа бир хил. Исбот: тўпламлар ва медианалар
    // фақат таклифлардан тузилади (белгидан эмас) — кейинги ишда ҳам ўша. (1) Нав тўплами ўзини тўлиқ баҳолайди: энг
    // юқори «сотувчи энг арзони» медианадан арзон эмас — у нормал, белгисиз қолади ва тўпламни кейин ҳам ишончли қилади
    // (аввалги исбот). (2) Ишончсиз тўплам (сотувчилар ≥ minSellers) — ҳаммаси белгили ва асоси нормал эмас; уларнинг
    // ҳеч бири бу ишда ўзгармайди (нав аъзоси ўз ишончсиз нав тўпламида), демак кейин ҳам ишончсиз. (3) Сотувчилар
    // < minSellers — ҳеч қачон ишончли эмас: қўйиб юборилган белгили таклиф кейинги ишда белгисиз ва текширувсиз киради
    // — қатор ўша. (4) Ячейка тўплами фақат навга кирмаганларни баҳолайди: гувоҳи фақат улардан бўлиб ҳаммаси шубҳали
    // чиқса ва нав аъзолари ўз асоси билан ушланган бўлса, кейинги ишда тўплам ишончсиз — улар «белгиланди» ўрнига
    // «ушланди» бўлади. Иккаласида ҳам индексга кирмайди; белги ҳужжатини биринчи иш ёзган, кейингиси ёзмайди — сақланган
    // ҳолат ўша (I12). Тест: I10/I11 (ҳар бир иш бир хил), I12, I13 (сотувчи ва навлар билан тасодифий — сақланадиган ҳолат).
    for (const { basis, members, judge } of bases) {
      const mins = sellerMinsOf(members);
      const mX2 = medianX2([...mins.values()].sort((a, b) => a - b));
      const refOk = (x) => held.has(x.id) && heldRefOk(heldRefs.get(x.id), r, g, u, x.p, pct);
      const trusted = mins.size >= cfg.minSellers && members.some((x) => !held.has(x.id) || refOk(x));
      for (const x of judge) {
        if (trusted) {
          judged.add(x.id);
          if (isOutlier(x.p, mX2, pct)) {
            stats.outliers += 1;
            flags.push({ productId: x.id, groupId: g, regionId: r, unit: u, varietyId: x.v, price: x.p, offerPrice: x.price,
              medianX2: mX2, offers: members.length, sellers: mins.size, basis, outlierPct: pct });
          } else {
            kept.push(x);
          }
        } else if (!held.has(x.id)) {
          stats.unchecked += 1;
          judged.add(x.id);
          kept.push(x);
        } else if (refOk(x)) {
          judged.add(x.id);
          kept.push(x);
        } else {
          stats.held += 1;
          heldOffers.push({ productId: x.id, regionId: r, groupId: g, unit: u, price: x.p, offerPrice: x.price });
        }
      }
    }
    if (!kept.length) continue;
    // v '' — барча навлар; кейин ҳар нав алоҳида (навсиз таклиф фақат умумий қаторда).
    const byV = new Map([['', kept]]);
    for (const x of kept) {
      if (!x.v) continue;
      if (!byV.has(x.v)) byV.set(x.v, []);
      byV.get(x.v).push(x);
    }
    for (const v of [...byV.keys()].sort(cmpStr)) {
      const arr = byV.get(v);
      let best = arr[0];
      for (const x of arr) if (better(x, best)) best = x;
      const sellers = new Set(arr.map((x) => x.s)).size;
      const dist = districtFieldOf(sellerDistricts, best.s);
      (regions[r] = regions[r] || []).push({ g, v, u, p: best.p, n: arr.length, s: sellers, id: best.id, ...dist });
      (groups[g] = groups[g] || []).push({ r, v, u, p: best.p, n: arr.length, s: sellers, id: best.id, ...dist });
    }
  }
  const order = (a, b, first) => cmpStr(a[first], b[first]) || cmpStr(a.v, b.v) || cmpStr(a.u, b.u);
  for (const r of Object.keys(regions)) {
    regions[r].sort((a, b) => order(a, b, 'g'));
    if (regions[r].length > MAX_ROWS) { stats.truncated += regions[r].length - MAX_ROWS; regions[r] = regions[r].slice(0, MAX_ROWS); }
    stats.rows += regions[r].length;
  }
  for (const g of Object.keys(groups)) {
    groups[g].sort((a, b) => order(a, b, 'r'));
    if (groups[g].length > MAX_ROWS) groups[g] = groups[g].slice(0, MAX_ROWS);
  }
  flags.sort((a, b) => cmpStr(a.productId, b.productId));
  heldOffers.sort((a, b) => cmpStr(a.productId, b.productId));
  return { regions, groups, flags, heldOffers, judged, stats };
}

/** Кечаги ва 7 кун олдинги энг арзон нархни қаторларга қўшиш (соф). prevRows/prev7Rows — кунлик нусха қаторлари. */
function withHistory(rows, prevRows, prev7Rows) {
  const mapOf = (list) => {
    const m = new Map();
    for (const x of Array.isArray(list) ? list : []) {
      if (x && typeof x.g === 'string' && typeof x.u === 'string' && Number.isInteger(x.p)) m.set(`${x.g}\u0000${x.v || ''}\u0000${x.u}`, x.p);
    }
    return m;
  };
  const p1 = mapOf(prevRows);
  const p7 = mapOf(prev7Rows);
  return rows.map((x) => {
    const k = `${x.g}\u0000${x.v}\u0000${x.u}`;
    const out = { ...x };
    if (p1.has(k)) out.p1 = p1.get(k);
    if (p7.has(k)) out.p7 = p7.get(k);
    return out;
  });
}

/** Кунлик нусха қатори (тарих учун: id ва p1/p7 йўқ). */
const dayRowOf = (x) => ({ g: x.g, v: x.v, u: x.u, p: x.p, n: x.n });

/**
 * Модул очиқ вилоятлар учун ўқишлар (3-савол; defaultsDoc — config/module_defaults маълумоти, мавжуд). Чегараланган ва
 * арзон (37-банд): geo_districts — фақат regionId (туманлар сони), override ҳужжатлари — фақат `supermarket`ни
 * manualModules'да сақлаганлари (overrideFromDoc фақат шу калитларни олади; ёзувчи adminSaveModuleConfig id'ни
 * MODULE_ID_RE билан — бўш жойсиз — ёзади), service_areas — фақат шу МФЙлар (districtId). Ҳисоб — openRegionsOf.
 */
async function loadOpenRegions(db, defaultsDoc) {
  const overrides = (col) => db.collection(col).where('manualModules', 'array-contains', SM_MODULE_ID)
    .select('modules', 'manualModules', SM_MODULE_ID).get();
  const [srSnap, dSnap, dmSnap, amSnap] = await Promise.all([
    db.collection(smPartners.SERVICE_REGIONS_DOC[0]).doc(smPartners.SERVICE_REGIONS_DOC[1]).get(),
    db.collection('geo_districts').select('regionId').get(),
    overrides('geo_district_modules'),
    overrides('service_area_modules'),
  ]);
  const areaRefs = amSnap.docs.map((s) => db.collection('service_areas').doc(s.id));
  const areaSnaps = areaRefs.length ? await db.getAll(...areaRefs, { fieldMask: ['districtId'] }) : [];
  return openRegionsOf({
    defaultsDoc,
    serviceRegions: smPartners.serviceRegionsOf(srSnap.exists ? srSnap.data() : null),
    districts: dSnap.docs.map((s) => ({ id: s.id, regionId: s.get('regionId') })),
    districtModules: Object.fromEntries(dmSnap.docs.map((s) => [s.id, s.data()])),
    areas: amSnap.docs.map((s, i) => {
      const a = areaSnaps[i];
      return a && a.exists ? { districtId: a.get('districtId'), data: s.data() } : null;
    }),
  });
}

/**
 * Битта ҳисоб (жадвал ва CF тести шуни чақиради). Қайтаради статистика. Ёзишлар ≤ WRITE_CHUNK пачкаларда: аввал
 * белгилар бўлими (ёпиш ва қайта ёзиш) алоҳида пачкада, кейин индекс (вилоят, кунлик нусха, гуруҳ).
 */
async function runPriceIndex(db, admin, { nowMs = Date.now(), log = () => {} } = {}) {
  const t0 = Date.now();
  const FV = admin.firestore.FieldValue;
  const cfgSnap = await db.collection(CONFIG_DOC[0]).doc(CONFIG_DOC[1]).get();
  const cfg = configOf(cfgSnap.exists ? cfgSnap.data() : null);
  if (cfg.problems.length) log({ action: 'config', result: 'invalid_fields_defaulted', errorCode: 'SM_PRICE_INDEX_CONFIG_INVALID', fields: cfg.problems });
  const day = dayKeyOf(nowMs);
  if (!cfg.enabled) return { day, skipped: 'disabled' };
  const rule = ruleKeyOf(cfg);

  const flagCol = db.collection(FLAGS);
  const [taxSnap, farmerSnap, activeFlags, defaultsSnap] = await Promise.all([
    db.collection(TAXONOMY_DOC[0]).doc(TAXONOMY_DOC[1]).get(),
    db.collection(farmerDirect.SETTINGS_DOC[0]).doc(farmerDirect.SETTINGS_DOC[1]).get(),
    flagCol.where('active', '==', true).get(),
    db.collection(MODULE_DEFAULTS_DOC[0]).doc(MODULE_DEFAULTS_DOC[1]).get(),
  ]);
  // Модул очиқ вилоятлар (3-савол). Созлама йўқ — фильтр йўқ (module_gate CONFIG_MISSING каби fail-open; prod'да ҳужжат
  // бор). Ўқиш хатоси — бутун иш хатоси (бошқа ўқишлар каби; индекс кечагидек қолади, лог SM_PRICE_INDEX_FAILED).
  let openRegions = null;
  if (defaultsSnap.exists) {
    openRegions = await loadOpenRegions(db, defaultsSnap.data() || {});
    if (!openRegions.size) log({ action: 'regions', result: 'none_open', errorCode: 'SM_PRICE_INDEX_NO_OPEN_REGIONS' });
  } else {
    log({ action: 'regions', result: 'module_config_missing_no_filter', errorCode: 'SM_PRICE_INDEX_MODULE_CONFIG_MISSING' });
  }
  const groupUnits = groupUnitsOf(taxSnap.exists ? taxSnap.data() : null);
  const farmer = farmerDirect.farmerSettingsOf(farmerSnap.exists ? farmerSnap.data() : null);
  const held = new Set(activeFlags.docs.map((s) => s.id));
  // Белги кечасидаги асос (ёлғиз қолган белгили таклиф учун, SRV-HELD-1): бузуқ/эски ҳужжат — асоссиз (ушланади).
  const heldRefs = new Map();
  for (const s of activeFlags.docs) {
    const [r, g, u, mX2] = ['regionId', 'groupId', 'unit', 'medianX2'].map((k) => s.get(k));
    if (typeof r === 'string' && typeof g === 'string' && typeof u === 'string' && Number.isInteger(mX2) && mX2 > 0) {
      heldRefs.set(s.id, { r, g, u, mX2 });
    }
  }
  // Кучдаги деҳқон шартномалари — фақат режим ҳамма учун очиқ бўлмаса керак. Буюртма йўли каби жонли (SRV-FARMER-1):
  // ҳужжат id — сотувчи id, калит — supermarket.partnerKeyOf (ҳамкор таклифидаги smPartnerKey). Фақат муддат майдонлари
  // ўқилади (деҳқон ПИИ'си эмас, 40-банд).
  const contracted = new Set();
  if (farmer && farmer.stage !== 'public') {
    const cSnap = await db.collection(farmerDirect.CONTRACTS).select('status', 'signedAt', 'validUntil').get();
    for (const s of cSnap.docs) if (farmerDirect.contractActive(s.data(), day)) contracted.add(sm.partnerKeyOf(s.id));
  }
  // «Гурландан» (эга 2026-12-17): ҳамкорлар тумани — фақат `districtId` (ПИИ эмас; телефон/манзил ўқилмайди, 40-банд).
  // Ҳамкорлар сони таклифлардан кам — кечасига бир марта, бутун коллекция (37-банд).
  const partnerSnap = await db.collection(smPartners.PARTNERS).select('districtId').get();
  const sellerDistricts = sellerDistrictsOf(partnerSnap.docs.map((s) => ({ id: s.id, districtId: s.get('districtId') })));
  const prodSnap = await db.collection(PRODUCTS).where('smGroupId', '>', '').select(...PRODUCT_FIELDS).get();
  // Илова каталоги битта сўров, limit(2000): ошса илова баъзи гуруҳ таклифларини юкламайди, индекс эса уларни кўрсатади
  // (contract-parity-4) — олдиндан кўриниши учун огоҳлантириш.
  if (prodSnap.size > APP_CATALOG_LIMIT) {
    log({ action: 'catalog', result: 'over_app_limit', errorCode: 'SM_PRICE_INDEX_CATALOG_OVER_APP_LIMIT', docs: prodSnap.size, limit: APP_CATALOG_LIMIT });
  }
  const built = buildIndex({ offers: prodSnap.docs.map((s) => ({ id: s.id, data: s.data() })), groupUnits, cfg, held, heldRefs, farmer, contracted, openRegions,
    sellerDistricts });

  const writes = [];
  const indexCol = db.collection(INDEX);
  const yesterday = addDays(day, -1);
  const weekAgo = addDays(day, -7);
  const cutoff = addDays(day, -cfg.historyDays);

  // Вилоятлар: бугунги + аввал индексда бўлган (бугун таклифи қолмагани — бўш қатор, «маълумот йўқ»).
  const existingRegions = (await indexCol.select().get()).docs.map((s) => s.id);
  const regionIds = [...new Set([...Object.keys(built.regions), ...existingRegions])].filter(docIdOk).sort(cmpStr);
  for (const r of regionIds) {
    const ref = indexCol.doc(r);
    const [p1Snap, p7Snap] = await Promise.all([ref.collection(DAYS).doc(yesterday).get(), ref.collection(DAYS).doc(weekAgo).get()]);
    const today = built.regions[r] || [];
    // Тарих фақат шу қоида билан ҳисобланган кундан (калит йўқ/бошқа — солиштирилмайди, p1/p7 йўқ).
    const hist = (snap) => (snap.exists && snap.get('rule') === rule ? snap.get('rows') : []);
    const rows = withHistory(today, hist(p1Snap), hist(p7Snap));
    writes.push({ ref, data: { regionId: r, day, schema: SCHEMA, rule, rows, lowDataBelow: cfg.lowDataBelow, minSellers: cfg.minSellers, computedAt: FV.serverTimestamp() } });
    writes.push({ ref: ref.collection(DAYS).doc(day), data: { regionId: r, day, schema: SCHEMA, rule, rows: today.map(dayRowOf), computedAt: FV.serverTimestamp() } });
    const old = await ref.collection(DAYS).where('day', '<', cutoff).limit(50).get();
    for (const s of old.docs) writes.push({ ref: s.ref, del: true });
  }

  // Гуруҳлар: бугунгилари ёзилади; бугун таклифи қолмаган эски гуруҳ ҳужжати — ўчирилади (эскирган нарх кўринмасин).
  const groupCol = db.collection(GROUPS);
  for (const g of Object.keys(built.groups).sort(cmpStr)) {
    writes.push({ ref: groupCol.doc(g), data: { groupId: g, day, schema: SCHEMA, rows: built.groups[g], lowDataBelow: cfg.lowDataBelow, minSellers: cfg.minSellers, computedAt: FV.serverTimestamp() } });
  }
  for (const s of (await groupCol.select().get()).docs) if (!built.groups[s.id]) writes.push({ ref: s.ref, del: true });

  // Шубҳали нархлар: янгиси — status 'open'; мавжудида админ қарори (status, reviewedBy, reviewedAt) planFlagWrite
  // қоидаси бўйича (8-савол): (а) янги давр ёки (б) қарордан кейин нарх ўзгарса — яна 'open', акс ҳолда сақланади;
  // кузатув майдонлари янгиланади. Ёпилган белги қайта шубҳали бўлса — янги давр (episodeDay; аввалги даврнинг
  // clearedDay/clearReason'и ўчади; firstDay — биринчи марта); даврлар ва қарорлар изи — қисқа `history` (≤ 10).
  // Очиқ белги ёпилади: бугун қарори чиқиб нормал бўлса ('normal'), таклиф ўчирилган бўлса ('gone') ёки таклиф гуруҳи
  // excludeGroupIds'да бўлса ('excluded' — эга 2026-12-14, SRV-Q2-STALE-FLAGS: «эски белгилари автоматик ёпилсин»);
  // бошқа баҳоланмаганлар (ушланган, вақтинча сотувда эмас, вилояти ёпиқ, бирлиги мос эмас) — очиқ қолади.
  // 'excluded' ёпилиши белги кечасидаги асосни ҳам йўқотади: гуруҳ рўйхатдан чиқарилса, таклиф оддий қоида билан
  // баҳоланади — ячейкада камида minSellers сотувчи бўлса шубҳали нарх яна белгиланади; ундан кам бўлса текширувсиз
  // киради, лекин қатор `s` < minSellers — илова «маълумот кам» деб кўрсатади ва «Бугун арзонлашди»га чиқармайди
  // (эга 2026-12-14). Вилояти доим ёпиқ белги (модул ёпиқ) — очиқ қолади (эга бу ҳақда қарор бермаган).
  // Ҳужжат ўчирилмайди. Чегара (очиқ, паст): белгини ўқиш (getAll) ва ёзиш орасида админ қарор ёзса ва шу кеча (а)/(б)
  // бўлса, қарор 'open' билан алмашади — тарихда prevStatus эски ўқилгани; 2-босқич админ экрани транзакция билан ёзсин.
  // Ёпишлар қайта ёзишлардан ОЛДИН навбатда (SRV-HELD-3): иш пачкалар орасида узилса (вақт тугаши, тармоқ; жадвал қайта
  // уринмайди) кейинги иш шу натижага келади. Баҳоланган ячейкада нормал таклиф доим бор (энг қиммати шубҳали бўлмайди):
  // унинг белгиси ёпилгач, у ячейкани ишончли қилади, ячейка эса жорий медиана билан худди шундай баҳоланади. Аксинча
  // тартибда янги асос ёзилиб, ёпишлар қолиб кетса, белгилилар ячейкаси абадий ушланарди.
  // Белгилар бўлими алоҳида пачкада (SRV-HELD-4): ≤ WRITE_CHUNK бўлса белги ҳолати бир пачкада, атомар ўзгаради —
  // «янги белги + эски асос» аралаш ҳолати қолмайди. Ундан кўп бўлса (жуда кўп шубҳали нарх) — огоҳлантириш: атомарлик
  // йўқ, фақат ёпишлар олдинлиги. Белгилар индексдан ОЛДИН сақланади (SRV-HELD-5): шу иш сақлаган индекс/кунлик
  // нусха ҳужжатлари шу ишнинг сақланган белги қарорларига таянади. Иш белгилардан кейин узилса — белгилар бугунги
  // (шу кун қайта ишласа ўша натижа, SRV-HELD-2), индекснинг сақланмаган қисми аввалги ҳолатда; бугун кунлик нусхаси
  // ёзилмаган вилоятда эртасига p1 йўқ — «арзонлашди» белгиси чиқмайди. Аксинча тартибда белгилар узилса, кунлик нусха
  // сақланиб, белгиланиши керак бўлган хато нарх белгисиз қоларди — эртасига сохта «▼» ва модерацияда белги йўқ.
  // Чегара (R7-SRV-1, очиқ, паст): шу куни аввалроқ иш бўлган бўлса, унинг кунлик нусхаси (ўша иш қарорлари билан)
  // қолади; кейинги иш белгилардан кейин узилиб, орада нархлар ўзгарган бўлса, эртанги p1 эскирган бўлиши мумкин.
  // Шундай узилишдан кейин (лог SM_PRICE_INDEX_FAILED) иш шу куннинг ўзида яна тўлиқ ишга туширилсин.
  const flagStart = writes.length;
  const flagged = new Set(built.flags.map((f) => f.productId));
  const productById = new Map(prodSnap.docs.map((s) => [s.id, s]));
  const present = new Set(prodSnap.docs.filter((s) => s.get('smDeleted') !== true).map((s) => s.id));
  // Эга 2026-12-14 (SRV-Q2-STALE-FLAGS — CONFIRMED «гуруҳ қўшилганда унинг эски белгилари автоматик ёпилсин»):
  // таклифнинг ҲОЗИРГИ гуруҳи excludeGroupIds'да — белги 'excluded' билан ёпилади (модерация навбатида қотиб қолмайди).
  const excluded = new Set(cfg.excludeGroupIds);
  const excludedNow = (id) => excluded.has(productById.get(id).get('smGroupId'));
  let cleared = 0;
  for (const s of activeFlags.docs) {
    if (flagged.has(s.id)) continue;
    const reason = built.judged.has(s.id) ? 'normal' : (!present.has(s.id) ? 'gone' : (excludedNow(s.id) ? 'excluded' : null));
    if (!reason) continue;
    cleared += 1;
    const price = reason === 'normal' ? sm.buyerPriceOf(productById.get(s.id).data()) : undefined;
    writes.push({ ref: s.ref, data: { ...planFlagClear(s.data(), reason, day, price), updatedAt: FV.serverTimestamp() }, merge: true });
  }
  const flagRefs = built.flags.map((f) => flagCol.doc(f.productId));
  const flagSnaps = flagRefs.length ? await db.getAll(...flagRefs) : [];
  built.flags.forEach((f, i) => {
    const snap = flagSnaps[i];
    const plan = planFlagWrite(snap && snap.exists ? (snap.data() || {}) : null, f, day);
    const data = { ...plan.set, updatedAt: FV.serverTimestamp() };
    if (plan.create) data.createdAt = FV.serverTimestamp();
    for (const k of plan.del) data[k] = FV.delete();
    writes.push({ ref: flagRefs[i], data, merge: true });
  });
  // Ушланган белгилар (SRV-Q8-HELD): баҳоланмаган, лекин нархи ўзгарган бўлса — offerPrice ва (б) қоидаси
  // (planHeldFlagWrite). Асос (medianX2…) тегилмайди. Белги ҳужжати activeFlags'да бор — қўшимча ўқиш йўқ.
  const activeById = new Map(activeFlags.docs.map((s) => [s.id, s]));
  let heldUpdated = 0;
  for (const h of built.heldOffers) {
    const s = activeById.get(h.productId);
    const plan = s ? planHeldFlagWrite(s.data(), h, day) : null;
    if (!plan) continue;
    heldUpdated += 1;
    const data = { ...plan.set, updatedAt: FV.serverTimestamp() };
    for (const k of plan.del) data[k] = FV.delete();
    writes.push({ ref: s.ref, data, merge: true });
  }

  const flagWrites = writes.length - flagStart;
  if (flagWrites > WRITE_CHUNK) {
    log({ action: 'flags', result: 'over_one_batch', errorCode: 'SM_PRICE_INDEX_FLAGS_OVER_BATCH', writes: flagWrites, limit: WRITE_CHUNK });
  }
  for (const [from, to] of [[flagStart, writes.length], [0, flagStart]]) {
    for (let i = from; i < to; i += WRITE_CHUNK) {
      const batch = db.batch();
      for (const w of writes.slice(i, Math.min(i + WRITE_CHUNK, to))) {
        if (w.del) batch.delete(w.ref);
        else if (w.merge) batch.set(w.ref, w.data, { merge: true });
        else batch.set(w.ref, w.data);
      }
      await batch.commit();
    }
  }
  return { day, rule, catalogDocs: prodSnap.size, ...built.stats, openRegions: openRegions ? openRegions.size : null, regions: regionIds.length,
    groups: Object.keys(built.groups).length, flags: built.flags.length, cleared, heldUpdated, writes: writes.length, durationMs: Date.now() - t0 };
}

function attachSmPriceIndex(exportsObj, { functions, db, admin }) {
  const fnCaps = require('./function_caps');
  const log = (fields) => console.log(JSON.stringify({ module: MODULE, ...fields }));
  exportsObj.smPriceIndexNightly = functions.runWith(fnCaps.scheduler({ timeoutSeconds: 300 }))
    .pubsub.schedule(SCHEDULE).timeZone('Asia/Tashkent')
    .onRun(async () => {
      try {
        const out = await runPriceIndex(db, admin, { log });
        log({ action: 'smPriceIndexNightly', result: out.skipped ? 'skipped' : 'ok', ...out });
      } catch (e) {
        log({ action: 'smPriceIndexNightly', result: 'error', errorCode: 'SM_PRICE_INDEX_FAILED', message: String(e && e.message || e).slice(0, 300) });
        throw e;
      }
      return null;
    });
}

module.exports = {
  MODULE, INDEX, DAYS, GROUPS, FLAGS, CONFIG_DOC, SCHEDULE, SCHEMA, DEFAULTS, MAX_ROWS, INDEX_RULES, APP_CATALOG_LIMIT, PRODUCT_FIELDS,
  MODULE_DEFAULTS_DOC, SM_MODULE_ID, HISTORY_MAX, EXCLUDE_GROUPS_MAX,
  configOf, dayKeyOf, addDays, groupUnitsOf, basisOf, medianX2, isOutlier, varietyIdOf, sellerKeyOf, canonicalUnitOf, minOrderMilliOf,
  orderableNow, orderableOffer, farmerClosedFor, ruleKeyOf, openRegionsOf, appendHistory, planFlagWrite, planFlagClear, planHeldFlagWrite, buildIndex, withHistory,
  loadOpenRegions, runPriceIndex, attachSmPriceIndex, sellerDistrictsOf, districtFieldOf, DISTRICT_ID_RE,
};
