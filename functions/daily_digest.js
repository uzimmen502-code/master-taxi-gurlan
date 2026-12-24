'use strict';
/**
 * «Бугун AVA'да» — кунлик дайжест СЕРВЕРИ (эга 2026-12-17, 8-кундан кейинги экран; матн — эга спецификацияси, 6 бўлим).
 *
 * Эга қарорлари (CONFIRMED, 2026-12-17): шахсий маълумот умумийдан олдин; ҳар куни янгиланади; янгилиги йўқ қатор
 * яширилади; қизиқиш = ♥ танланганлар + охирги қидирувлар + персона; тежов/савдо тушуми ҳисоблагичлари ЙЎҚ;
 * 5-бўлимда фақат сони > 0 йўналишлар (илова 2–3 тасини танлайди); 3–4-бўлим нархлари — sm_price_index (бу файлда эмас).
 * Сервер иши (бу файл): 2-бўлим (туман янгиликлари) ва 5-бўлим (имкониятлар) сонлари — жадвал; 1-бўлим
 * («Сизни кутаётганлар») — шахсий callable. UI йўқ. Пул/тариф коди йўқ.
 *
 * Манбалар рўйхати (коллекция/майдон/сўров, file:line) — docs/digest_sources_2026-12-17.md (ИНВЕНТАР). Майдон номлари
 * шу инвентардан; топилмагани — UNKNOWN, кодга киритилмаган (1-банд).
 *
 * ── A. Туман дайжести (жадвал `dailyDigestRun`, кунига 1 марта 04:17 Тошкент — эга 2026-12-17) ──
 * Нарх қоидаси (37-банд, вазифа шарти): туман × манба бўйича count сўрови ЙЎҚ. Ҳар МАНБА учун БИТТА сўров «охирги
 * ишдан бери яратилган» (`курсор соати <= created < жорий соат`, `select()` — фақат керакли майдонлар); натижа
 * хотирада СОАТ × ТУМАН бўйича гуруҳланади ва соатлик пақир ҳужжатларига ёзилади (`daily_digest_state/main/hours/{соат}`).
 * Туман ҳужжати = охирги 24 ТЎЛИҚ соат пақирлари йиғиндиси (пақирлар ≤ 23 ўқиш, ҳужжатлар эмас).
 * Ойна — [жорий соат − 24, жорий соат): иш бошланган (тугамаган) соат санамайди — уни кейинги иш ойна бошида санайди.
 * Шунда кунлик ишлар орасида узилиш ҳам, такрор ҳам йўқ (04:17 иши 04:00 гача; 04:00–04:17 — эртанги ишда).
 * Курсор (`cursorHour`) — олдинги иш санаган охирги тўлиқ соат. Кейинги иш шу соатдан бошлаб ҚАЙТА санайди (кеч
 * келган ёки модерациядан ўтган ҳужжат шу оралиқда тўғриланади; кунлик режимда бу соат ойнадан чиққан — тўлиқ ойна
 * саналади); пақир доим ТЎЛИҚ қайта ёзилади (`set`, increment эмас) — қайта иш икки марта санамайди (21-банд).
 * Чекланиш (ҳисоботда): ҳужжат «кўринадиган»лиги (масалан `status == 'active'`) соати қайта саналган пайтда
 * текширилади; кейинроқ (курсордан кейин) тасдиқланган/яширилган ҳужжат сонда акс этмайди — бу «янгиликлар сони»,
 * пул эмас; аниқлик етмаса — PROPOSED: манбани `publishedAt` бўйича санаш.
 * Фойдаланувчиси йўқ туман: алоҳида сўров КЕРАК ЭМАС — ҳужжат фақат 24 соатда янги нарсаси бор туманга ёзилади;
 * ҳаммаси 0 бўлган туман ҳужжати ўчирилади (илова: ҳужжат йўқ = «янгилик йўқ», қатор яширилади).
 * Ёзиш тежами: туман сонлари хеши ҳолат ҳужжатида; ўзгармаган туман қайта ёзилмайди.
 * Идемпотент (21-банд): бир даврда (`periodMinutes`, сукут 1440 = Тошкент куни) иккинчи иш — DONE (ёзувсиз). Устма-уст иш — lease (транзакция;
 * ҳолат ҳужжати), фақат бир ғолиб (22-банд). Узилиш (23-банд): курсор ва хешлар ёзишлардан КЕЙИН янгиланади —
 * кейинги иш эски курсордан қайта санайди; lease муддати тугаса кейинги тик давом этади.
 *
 * ── B. Шахсий қисм (callable `getMyDigest`) ──
 * Фақат чақирувчининг ўз маълумоти; телефон рақами ёки бошқа одамнинг ПИИ'си жавобда ЙЎҚ (махфийлик 2-қисм; 40-банд).
 * Охирги қидирувлар — илова юборади (≤ 3 сўз), серверда САҚЛАНМАЙДИ ва логга чиқмайди. Ўқиш бюджети — пастда.
 *
 * ── C. Ўз эълонини кўрганлар — «бугун» ва «жами» (эга 2026-12-17, CONFIRMED) ──
 * Ҳар кўришда қўшимча ёзув ЙЎҚ (вазифа шарти). Firestore sum() — ўрнатилган SDK'да ЙЎҚ (firebase-admin 11.11.1 /
 * @google-cloud/firestore 6.8.0 — фақат count(); SDK янгилаш — алоҳида қарор, PROPOSED). Шунинг учун «жами» кунлик
 * ишда йиғилади: шу lease ичида кечагача бўлган `shop_stats` кунлик ҳужжатлари (`day` бўйича битта оралиқ сўрови,
 * саҳифалаб) эга бўйича қўшилиб `shop_stats_total/{ownerPhone}`га ёзилади; умумий курсор — ҳолатдаги `viewsThroughDay`.
 * Ҳар эга ҳужжатида `throughDay` — шу кунгача қўшилган: узилган ишдан кейин қайта иш икки марта қўшмайди (21-банд).
 * Ҳисоб ўчирилса (эга 2026-12-17 «ҳа») кунлик ҳужжатлар ва жами ўчади (account_deletion_content `delete_view_stats`);
 * иш жамини транзакцияда фақат манба кунлик ҳужжат ҳали бор бўлса ёзади — ўчган ҳисобга жами қайта пайдо бўлмайди.
 * Биринчи иш (курсор йўқ) — бутун тарихни йиғади (≤ `viewRows` ҳужжат/иш, қолгани — кейинги ишда, кун чегарасида).
 * getMyDigest: жами = эга ҳужжати + оралиқ кун (кечаги ҳужжат 00:00–04:17 да ҳали йиғилмаган — ≤ 1 кун ўқилади) +
 * бугун. Курсор йўқ ёки иш 1 кундан кўп кечикса — «жами» берилмайди (лог `VIEWS_TOTAL_STALE`), «бугун» — ўзгаришсиз.
 *
 * Коллекциялар:
 *   settings/daily_digest           — {stage off|internal|pilot|public, internalPhones[], pilotDistrictIds[], periodMinutes,
 *                                      birthdayDays, version}. Ҳужжат йўқ = OFF. Ўқиш — фақат админ (internalPhones —
 *                                      телефонлар), ёзиш — мижоздан ҲЕЧ КИМ (консол/Admin SDK).
 *   district_digest/{districtId}    — {districtId, schema, windowHours, asOf, news{…}, opportunities{…}} — фақат сони > 0
 *                                      калитлар. Ўқиш — тизимга кирган ҳар ким (агрегат, ПИИ йўқ); ёзиш — фақат сервер.
 *   district_digest_meta/national   — туманга боғланмаган манбалар (бутун мамлакат), шу шакл + scope.
 *   daily_digest_state/main         — lease, курсор, пақирлар рўйхати, туман хешлари, viewsThroughDay, статистика (фақат сервер).
 *   daily_digest_state/main/hours/{h} — соатлик пақир {hour, schema, districts{id: {news, opportunities}}, national}.
 *   shop_stats_total/{ownerPhone}   — {ownerPhone, shopViews, productViews, throughDay 'yyyymmdd', updatedAt} — фақат
 *                                      сервер (мижозга ёпиқ; илова getMyDigest орқали олади).
 */

const crypto = require('crypto');
const sm = require('./supermarket');
const fnCaps = require('./function_caps'); // maxInstances чегаралари (эга 2026-12-06)
const { personKeyOf, stageAllows } = require('./family_links');
const holiday = require('./holiday');
const promo = require('./product_promo');
const mst = require('./market_search_tokens');
const shopStats = require('./shop_stats'); // shop_stats/{ownerPhone}_{yyyymmdd} (shop_stats.js:16; dayKey :57)

const MODULE = 'daily_digest';
const SETTINGS_DOC = Object.freeze(['settings', 'daily_digest']);
const DIGEST = 'district_digest';
const NATIONAL_DOC = Object.freeze(['district_digest_meta', 'national']);
const STATE_DOC = Object.freeze(['daily_digest_state', 'main']);
const HOURS_SUB = 'hours';
/** Кунлик кўришлар — shop_stats.js:16 (`shop_stats/{ownerPhone}_{yyyymmdd}`, майдонлар ownerPhone, day, shopViews, productViews). */
const VIEW_STATS = 'shop_stats';
const VIEW_TOTALS = 'shop_stats_total';
const DAY_KEY_RE = /^\d{8}$/;
const STAGES = sm.STAGES; // off · internal · pilot · public
const SCHEMA = 1;
const HOUR_MS = 3600000;
const WINDOW_HOURS = 24;
const WINDOW_MS = WINDOW_HOURS * HOUR_MS;
/** Тошкент вақти — UTC+5, ёзги вақт йўқ (shop_stats.dayKey билан бир хил). Давр чегаралари Тошкент ярим тунида. */
const TZ_OFFSET_MS = 5 * HOUR_MS;
/**
 * Жадвал (эга 2026-12-17, CONFIRMED): КУНИГА БИР МАРТА, эрталаб 04:17 Тошкент — «Хайрли тонг» янги сонлар билан
 * очилади; бошқа тунги ишлар (04:00 wallet_invariants, 04:40 bulk_images) билан бир дақиқага тушмайди. Давр
 * (`periodMinutes`, сукут 1440) — бир Тошкент кунида иккинчи иш (масалан, Scheduler'дан қўлда ишга тушириш ёки кечиккан
 * тик) ёзувсиз ўтказилади. Тез-тез янгилаш керак бўлса — жадвални ўзгартириш (deploy) ва `periodMinutes`.
 * Кунлик = 15 дақиқадан узун → scheduler_guard керак эмас (function_caps.js).
 */
const SCHEDULE = '17 4 * * *';
const PHONE_RE = /^998\d{9}$/;
const DISTRICT_RE = /^[a-z0-9_-]{2,40}$/;
const ID_RE = /^[A-Za-z0-9_-]{1,64}$/;
const LIMITS = Object.freeze({
  periodMin: 60, periodMax: 1440, periodDefault: 1440, // эга 2026-12-17: кунига 1 марта (созлама йўқ = кунлик)
  birthdayDaysMin: 1, birthdayDaysMax: 14, birthdayDaysDefault: 7,
  phones: 50, districts: 30,
  /** Бир манба сўрови чегараси (36-банд): ошса — лог + `capped` (сон «камида»). */
  perSource: 20000,
  writeChunk: 400,
  /** lease > функция тайм-аути (300 с), < тик оралиғи (кунига 1 марта; соатлик созламада ҳам < 3600 с). */
  leaseMs: 540000,
  // getMyDigest — ўқиш бюджети (37-банд): users 1 + ♥ 3 + маҳсулот 3 + қидирув 3 + кўришлар (бугун 1; бугун > 0 бўлса
  // + жами 1 + оралиқ кун ≤ 1 + курсор ≤ 1, instance кэши) + жўнатма 1+1 + туғилган кун 2 = 15 (сотувчи эмас) … ≤ 18.
  terms: 3, termMaxLen: 40, favorites: 3, parcels: 1, birthdays: 2,
  /** «Жами» кўришлар: getMyDigest ўқийдиган оралиқ кунлар чегараси; кунлик иш — саҳифа ва бир иш ҳажми (36-банд). */
  viewGapDays: 1, viewPage: 1000, viewRows: 20000,
});
/**
 * 2-бўлим ва 5-бўлим калитлари (илова матнни шулардан танлайди; калитсиз қатор = яширилади).
 * Эга 2026-12-17 (CONFIRMED): шаҳарлараро қатновлар, авиа/т.й. чипталари, бизнес ҳамкорлар ва «сармоясиз даромад» —
 * сервер САНАМАЙДИ (калит йўқ; илова — «Кун имконияти» маслаҳати ёки яширади, docs/digest_sources_2026-12-17.md).
 */
const NEWS_KEYS = Object.freeze(['ads', 'jobs', 'businesses', 'products', 'priceDrops', 'services']);
const OPPORTUNITY_KEYS = Object.freeze(['jobs', 'transport', 'suppliers', 'factories', 'wholesale']);

const isObj = sm.isPlainObject;
const intIn = (v, lo, hi) => Number.isInteger(v) && v >= lo && v <= hi;
const msOf = (v) => {
  if (v && typeof v.toMillis === 'function') return v.toMillis();
  if (typeof v === 'number' && Number.isFinite(v)) return v;
  return null;
};
const cmpStr = (a, b) => (a < b ? -1 : a > b ? 1 : 0);
const hourOf = (ms) => Math.floor(ms / HOUR_MS);

// ══════════════════════ СОЗЛАМА (соф) ══════════════════════

/**
 * Сақланган ҳужжат → самарали созлама (йўқ/бузуқ = OFF; нотўғри майдон — сукут, 26-банд). birthday_prompt.js
 * normalizeSettings билан бир хил шакл (internalPhones + pilotDistrictIds — family_links.stageAllows).
 */
function normalizeSettings(raw) {
  const r = isObj(raw) ? raw : {};
  const list = (v, re, max) => (Array.isArray(v) ? [...new Set(v.filter((x) => typeof x === 'string' && re.test(x)))].slice(0, max) : []);
  return {
    stage: STAGES.includes(r.stage) ? r.stage : 'off',
    internalPhones: list(r.internalPhones, PHONE_RE, LIMITS.phones),
    pilotDistrictIds: list(r.pilotDistrictIds, DISTRICT_RE, LIMITS.districts),
    periodMinutes: intIn(r.periodMinutes, LIMITS.periodMin, LIMITS.periodMax) ? r.periodMinutes : LIMITS.periodDefault,
    birthdayDays: intIn(r.birthdayDays, LIMITS.birthdayDaysMin, LIMITS.birthdayDaysMax) ? r.birthdayDays : LIMITS.birthdayDaysDefault,
    version: Number.isInteger(r.version) ? r.version : 0,
  };
}

/**
 * Давр калити: nowMs даврлари (periodMinutes) бўйича тартиб рақами, чегаралар Тошкент вақтида (1440 — Тошкент куни,
 * 00:00 да алмашади). UTC куни (05:00 Тошкент) олинмади: 04:17 тики 43 дақиқадан ортиқ кечикса эртанги давр калитини
 * олиб, эртанги ўз вақтидаги иш DONE бўлиб қоларди.
 */
function periodKeyOf(nowMs, periodMinutes) {
  return Math.floor((nowMs + TZ_OFFSET_MS) / (periodMinutes * 60000));
}

// ══════════════════════ МАНБАЛАР (инвентар асосида) ══════════════════════
// Ҳар манба — БИТТА коллекция сўрови. `created` — яратилиш майдони ва тури ('ts' — Firestore Timestamp, 'ms' — сон
// мс). `fields` — select() рўйхати (ҳисоб ўқийдиган ҳар майдон шу ерда — соф тест текширади). `districtOf` — туман id
// (йўқ/нотўғри — ташланади, `noDistrict` статистикаси); `national: true` манба — фақат мамлакат ҳужжатига.
// `bump(d, add)` — кўринадиган ҳужжат учун калитларни санайди (`add('news', 'ads')`). Манбалар — инвентар (docs).
// `probe` — шартнома тести учун намуна ҳужжатлар (daily_digest_pure.test.js DP10).
const ACTIVE = (d) => d.status === 'active';
/**
 * Тилла бозори эълони (лид қарори 2026-12-18, D3): «Маҳсулотлар» ва «Арзонлашганлар» қаторлари Аралашни очади, у ерда
 * тилла кўрсатилмайди — сон кўрингани билан бир хил бўлсин. Тилла қатори керак бўлса — алоҳида эга қарори.
 */
const IS_GOLD = (d) => d.market === 'gold';
const districtIdOf = (d) => d.districtId;
/** Нарх пасайдими (соф): product_promo — `priceHistory` охирги даври нархи жорий `priceTracked`дан қиммат. */
function priceDropped(d) {
  const h = Array.isArray(d.priceHistory) ? d.priceHistory : [];
  const last = h.length ? h[h.length - 1] : null;
  return isObj(last) && Number.isSafeInteger(last.price) && Number.isSafeInteger(d.priceTracked) && d.priceTracked > 0
    && d.priceTracked < last.price;
}
const SOURCES = Object.freeze([
  {
    // ads: submitJobAd (index.js:8822–8838) ва submitMarketAd (index.js:9656–9672) — createdAt serverTimestamp,
    // туман `districtId` (ownerGeoStamp index.js:1265 / vacancy туман / marketAdGeoStamp), `status` active|pending.
    key: 'ads', collection: 'ads', created: { field: 'createdAt', kind: 'ts' },
    fields: ['createdAt', 'status', 'type', 'districtId'],
    districtOf: districtIdOf,
    bump: (d, add) => {
      if (!ACTIVE(d)) return;
      if (d.type === 'work') { add('news', 'jobs'); add('opportunities', 'jobs'); return; }
      if (d.type === 'service') { add('news', 'services'); return; }
      if (d.type === 'ad' || d.type === 'cheap_product') add('news', 'ads');
    },
    probe: [{ status: 'active', type: 'work' }, { status: 'active', type: 'service' }, { status: 'active', type: 'ad' }, { status: 'active', type: 'cheap_product' }],
  },
  {
    // tv_shop_items (дўкон маҳсулоти/хизмати): createdAt — мижоз serverTimestamp, `kind` product|service (rules:932).
    key: 'shopItems', collection: 'tv_shop_items', created: { field: 'createdAt', kind: 'ts' },
    fields: ['createdAt', 'status', 'kind', 'districtId', 'market'],
    districtOf: districtIdOf,
    bump: (d, add) => {
      if (!ACTIVE(d) || IS_GOLD(d)) return;
      add('news', d.kind === 'service' ? 'services' : 'products');
    },
    probe: [{ status: 'active', kind: 'service' }, { status: 'active' }, { status: 'active', market: 'gold' }],
  },
  {
    // Арзонлашган маҳсулотлар: product_promo.js (21-қатор: priceTracked/priceSince/priceHistory — фақат сервер; 322–326:
    // нарх ўзгарса priceSince = ўзгариш вақти, эски давр priceHistory'га). Соат — нарх ўзгарган вақт.
    key: 'shopPriceDrops', collection: 'tv_shop_items', created: { field: 'priceSince', kind: 'ts' },
    fields: ['priceSince', 'status', 'priceTracked', 'priceHistory', 'districtId', 'market'],
    districtOf: districtIdOf,
    bump: (d, add) => { if (ACTIVE(d) && !IS_GOLD(d) && priceDropped(d)) add('news', 'priceDrops'); },
    probe: [{ status: 'active', priceTracked: 1, priceHistory: [{ price: 2 }] }],
  },
  {
    // businesses: upsertMyBusiness (business_directory.js:584) / админ (:820) — createdAt serverTimestamp, туман
    // `districtId` (geo_districts текширилади, :153–155), status active|blocked. Завод — category 'manufacturing'
    // (factories.js:89, 101) → 5-бўлим, бутун мамлакат (B2B). Эга 2026-12-17 (CONFIRMED): ҲАММА заводлар саналади —
    // «Тасдиқланган ишлаб чиқарувчи» (`producerVerification`) шарти ЙЎҚ; фақат кўринадиган (`status == 'active'`).
    key: 'businesses', collection: 'businesses', created: { field: 'createdAt', kind: 'ts' },
    fields: ['createdAt', 'status', 'category', 'districtId'],
    districtOf: districtIdOf,
    bump: (d, add) => {
      if (!ACTIVE(d)) return;
      add('news', 'businesses');
      if (d.category === 'manufacturing') add('opportunities', 'factories', 'national');
    },
    probe: [{ status: 'active', category: 'manufacturing' }, { status: 'active', category: 'retail' }],
  },
  {
    // wholesale_products (Улгуржи): илова ёзади, `publishedAt` — тасдиқланган пайт (авто: wholesale_product.dart:378;
    // админ: wholesale_products_repository.dart), илова рўйхати `status == active` + `publishedAt` бўйича (:168–185).
    // Хитой бозори (`market == 'china'`) — алоҳида модуль, саналмайди. Бутун мамлакат (Улгуржи — вилоят танлови).
    key: 'wholesaleProducts', collection: 'wholesale_products', national: true, created: { field: 'publishedAt', kind: 'ts' },
    fields: ['publishedAt', 'status', 'market'],
    districtOf: () => null,
    bump: (d, add) => { if (ACTIVE(d) && d.market !== 'china') add('opportunities', 'wholesale'); },
    probe: [{ status: 'active', market: 'wholesale' }],
  },
  {
    // wholesale_sellers (таъминотчилар): илова ёзади createdAt serverTimestamp (wholesale_seller.dart:242),
    // `approvalStatus` pending|approved|rejected, `sellingPaused`. Кейин тасдиқланган сотувчи — курсордан кейин
    // тасдиқланса саналмайди (чекланиш, docs).
    key: 'wholesaleSellers', collection: 'wholesale_sellers', national: true, created: { field: 'createdAt', kind: 'ts' },
    fields: ['createdAt', 'approvalStatus', 'sellingPaused'],
    districtOf: () => null,
    bump: (d, add) => { if (d.approvalStatus === 'approved' && d.sellingPaused !== true) add('opportunities', 'suppliers'); },
    probe: [{ approvalStatus: 'approved' }],
  },
  {
    // yuk_listings (шаҳарлараро юк биржаси): createdAt — мижоз Timestamp (yuk_listings_repository.dart:61), status
    // active (rules yukListingCreateOk), `from`/`to` — матн (туман id йўқ) → бутун мамлакат; илова ҳам рўйхатни
    // туман фильтрисиз кўрсатади (:26–27).
    key: 'yukListings', collection: 'yuk_listings', national: true, created: { field: 'createdAt', kind: 'ts' },
    fields: ['createdAt', 'status'],
    districtOf: () => null,
    bump: (d, add) => { if (ACTIVE(d)) add('opportunities', 'transport'); },
    probe: [{ status: 'active' }],
  },
]);

/** Манба сўрови учун «ойна боши» қиймати (тур бўйича). */
function sinceValueOf(source, sinceMs, Timestamp) {
  return source.created.kind === 'ms' ? sinceMs : Timestamp.fromMillis(sinceMs);
}

const emptyGroup = () => ({ districts: Object.create(null), national: { news: {}, opportunities: {} } });
const bumpInto = (target, adds) => {
  for (const [section, key] of adds) target[section][key] = (target[section][key] || 0) + 1;
};

/**
 * Гуруҳлаш (соф): {sourceKey: [docData…]} → { hours: {соат: {districts: {id: {news, opportunities}}, national}}, stats }.
 * Соат — ҳужжатнинг яратилиш вақтидан (`created.field`); фақат сони > 0 калитлар; бўш туман/соат — натижада йўқ.
 */
function groupByHour(docsBySource, sources = SOURCES) {
  const hours = Object.create(null);
  const stats = {};
  for (const src of sources) {
    const docs = Array.isArray(docsBySource[src.key]) ? docsBySource[src.key] : [];
    let counted = 0;
    let noDistrict = 0;
    for (const d of docs) {
      if (!isObj(d)) continue;
      const created = msOf(d[src.created.field]);
      if (created == null) continue;
      const local = [];
      const nat = [];
      // add(section, key, 'national') — шу калит туманга эмас, мамлакат ҳужжатига (масалан, завод — бутун мамлакат учун).
      src.bump(d, (section, key, scope) => (src.national || scope === 'national' ? nat : local).push([section, key]));
      if (!local.length && !nat.length) continue;
      const h = hourOf(created);
      let used = false;
      if (nat.length) {
        bumpInto((hours[h] || (hours[h] = emptyGroup())).national, nat);
        used = true;
      }
      if (local.length) {
        const dist = src.districtOf(d);
        if (typeof dist !== 'string' || !DISTRICT_RE.test(dist)) {
          noDistrict += 1;
        } else {
          const g = hours[h] || (hours[h] = emptyGroup());
          bumpInto(g.districts[dist] || (g.districts[dist] = { news: {}, opportunities: {} }), local);
          used = true;
        }
      }
      if (used) counted += 1;
    }
    stats[src.key] = { docs: docs.length, counted, noDistrict };
  }
  return { hours, stats };
}

/** Пақирлар йиғиндиси (соф): [{districts, national}…] → {districts, national}. Тартибдан қатъи назар бир хил. */
function sumBuckets(buckets) {
  const out = emptyGroup();
  const addMap = (to, from) => {
    for (const section of ['news', 'opportunities']) {
      const src = isObj(from && from[section]) ? from[section] : {};
      for (const k of Object.keys(src)) {
        const n = src[k];
        if (Number.isSafeInteger(n) && n > 0) to[section][k] = (to[section][k] || 0) + n;
      }
    }
  };
  for (const b of buckets) {
    if (!isObj(b)) continue;
    const ds = isObj(b.districts) ? b.districts : {};
    for (const id of Object.keys(ds)) {
      if (!DISTRICT_RE.test(id)) continue;
      addMap(out.districts[id] || (out.districts[id] = { news: {}, opportunities: {} }), ds[id]);
    }
    addMap(out.national, b.national);
  }
  return out;
}

/**
 * Қайта санаш боши (соф). endHour — жорий (тугамаган) соат, ойна — [endHour − 24, endHour − 1] тўлиқ соатлар.
 * Курсор (олдинги иш санаган охирги тўлиқ соат) — лекин ойна бошидан эски эмас ва охирги тўлиқ соатдан кейин эмас.
 * Курсор йўқ (биринчи иш) — тўлиқ ойна.
 */
function scanFromHour(cursorHour, endHour) {
  const windowStart = endHour - WINDOW_HOURS;
  const c = Number.isInteger(cursorHour) ? cursorHour : windowStart;
  return Math.min(endHour - 1, Math.max(windowStart, c));
}

/** Ҳужжат мазмуни хеши (соф, детерминистик): ўзгармаган туман қайта ёзилмасин. */
function hashOf(counts) {
  return crypto.createHash('sha1').update(sm.stableStringify(counts)).digest('hex').slice(0, 16);
}

/** Сонлар бўшми (ҳамма бўлимда калит йўқ). */
const emptyCounts = (c) => !c || (!Object.keys(c.news || {}).length && !Object.keys(c.opportunities || {}).length);

/**
 * Ёзиш режаси (соф). prevHashes — {districtId: hash} (ҳолатдан), next — {districtId: counts}.
 * Қайтаради { write: [districtId…], del: [districtId…], hashes } — тартибланган (детерминистик).
 */
function planWrites(prevHashes, next) {
  const prev = isObj(prevHashes) ? prevHashes : {};
  const hashes = {};
  const write = [];
  for (const id of Object.keys(next).sort(cmpStr)) {
    if (emptyCounts(next[id])) continue;
    const h = hashOf(next[id]);
    hashes[id] = h;
    if (prev[id] !== h) write.push(id);
  }
  const del = Object.keys(prev).filter((id) => !hashes[id]).sort(cmpStr);
  return { write, del, hashes };
}

// ══════════════════════ ШАХСИЙ ҚИСМ (соф) ══════════════════════

/**
 * Иловадан келган охирги қидирувлар (соф): ≤ 3 та, сатр, бўш/такрор ташланади, ҳар бири ≤ 40 белги. Ҳар сўз учун
 * сўров токени — market_search_tokens.words (илова AdSearchText билан бир хил нормализация) дан ЭНГ УЗУН сўз (битта
 * array-contains; энг аниқ сўз — PROPOSED). Сақланмайди (вазифа шарти).
 * Қайтаради [{term, token}] (term — тозаланган матн, илова кўрсатиши учун).
 */
function sanitizeTerms(raw) {
  const arr = Array.isArray(raw) ? raw.slice(0, 10) : [];
  const out = [];
  const seen = new Set();
  for (const x of arr) {
    if (out.length >= LIMITS.terms) break;
    if (typeof x !== 'string') continue;
    // eslint-disable-next-line no-control-regex
    const term = x.slice(0, 200).replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, LIMITS.termMaxLen).trim();
    if (!term) continue;
    const ws = mst.words(term);
    if (!ws.length) continue;
    const token = ws.reduce((a, b) => (b.length > a.length ? b : a));
    if (seen.has(token)) continue;
    seen.add(token);
    out.push({ term, token });
  }
  return out;
}

/**
 * Бугундан (Тошкент санаси) бошлаб `days` кун ичидаги туғилган кун 'MM-DD'лари ва қолган кунлар (соф). Кабиса бўлмаган
 * йилда 02-28 га 02-29 ҳам қўшилади — holiday.birthdayMdTargets (эслатмалар билан бир хил қоида).
 */
function birthdayTargets(todayKey, days) {
  const out = [];
  for (let i = 0; i <= days; i += 1) {
    for (const md of holiday.birthdayMdTargets(todayKey, i).mds) out.push({ md, daysLeft: i });
  }
  return out;
}

/**
 * ♥ танланган маҳсулот арзонлашдими (соф). fav — users/{uid}/favorites ҳужжати (price — сақлаш пайтидаги нарх
 * нусхаси, фақат кўрсатиш учун; rules), item — маҳсулот ҳужжати (null — йўқ). Нарх — product_promo.priceOf (tv —
 * `price`, ulgurji — энг кичик поғона; «−%» белгиси билан бир хил манба, 7-банд). Фақат кўринадиган маҳсулот
 * (`visible(collection, item)`). Қайтаради {oldPrice, newPrice, priceSinceMs?} ёки null.
 */
function favoriteDrop(fav, item, visible) {
  if (!isObj(fav) || !isObj(item) || !visible(fav.collection, item)) return null;
  const oldPrice = Number.isSafeInteger(fav.price) && fav.price > 0 ? fav.price : null;
  const newPrice = promo.priceOf(fav.collection, item);
  if (oldPrice == null || !Number.isSafeInteger(newPrice) || newPrice <= 0 || newPrice >= oldPrice) return null;
  const since = msOf(item.priceSince);
  return { oldPrice, newPrice, ...(since != null ? { priceSinceMs: since } : {}) };
}

// ── Кўришлар «жами» (соф) ──

/** 'yyyymmdd' (shop_stats.dayKey шакли) ± n кун — holiday.addDays орқали. */
function shiftDayKey(key, n) {
  return holiday.addDays(`${key.slice(0, 4)}-${key.slice(4, 6)}-${key.slice(6, 8)}`, n).replace(/-/g, '');
}
const viewN = (v) => (Number.isSafeInteger(v) && v > 0 ? v : 0);
/** Ҳужжатдан {shop, product} (йўқ/бузуқ — 0). */
const viewCountsOf = (d) => ({ shop: viewN(isObj(d) ? d.shopViews : 0), product: viewN(isObj(d) ? d.productViews : 0) });

/**
 * shop_stats қаторлари → эга бўйича кунлар (соф). Телефон/кун нотўғри, `through`дан кейинги ёки 0 кўришли қатор
 * ташланади. Қайтаради Map(ownerPhone → [{day, shop, product}]).
 */
function groupViewRows(rows, through) {
  const out = new Map();
  for (const r of Array.isArray(rows) ? rows : []) {
    if (!isObj(r) || typeof r.ownerPhone !== 'string' || !PHONE_RE.test(r.ownerPhone)) continue;
    if (typeof r.day !== 'string' || !DAY_KEY_RE.test(r.day) || r.day > through) continue;
    const c = viewCountsOf(r);
    if (!c.shop && !c.product) continue;
    if (!out.has(r.ownerPhone)) out.set(r.ownerPhone, []);
    out.get(r.ownerPhone).push({ day: r.day, ...c });
  }
  return out;
}

/**
 * Эга жамининг янги қиймати (соф). prev — shop_stats_total ҳужжати (йўқ — null), days — шу ишнинг кунлари.
 * Фақат prev.throughDay'дан КЕЙИНГИ кунлар қўшилади (қайта иш — икки марта эмас). Ўзгармаса — null.
 */
function nextViewTotal(prev, days, through) {
  const p = isObj(prev) ? prev : {};
  const after = typeof p.throughDay === 'string' && DAY_KEY_RE.test(p.throughDay) ? p.throughDay : '';
  if (after >= through) return null;
  let shopViews = viewN(p.shopViews);
  let productViews = viewN(p.productViews);
  let added = false;
  for (const d of days) {
    if (d.day <= after) continue;
    shopViews += d.shop;
    productViews += d.product;
    added = true;
  }
  return added ? { shopViews, productViews, throughDay: through } : null;
}

/**
 * getMyDigest: «жами»га қўшиладиган оралиқ кунлар (соф) — max(умумий курсор, эга throughDay) билан бугун ОРАСИДАГИ
 * кунлар. Курсор йўқ/бузуқ, бугундан кейин ёки оралиқ `viewGapDays`дан узун (иш тўхтаган) — null (жами берилмайди).
 */
function viewGapDays(cursor, ownerThrough, todayKey) {
  if (typeof cursor !== 'string' || !DAY_KEY_RE.test(cursor) || typeof todayKey !== 'string' || !DAY_KEY_RE.test(todayKey)) return null;
  const own = typeof ownerThrough === 'string' && DAY_KEY_RE.test(ownerThrough) ? ownerThrough : '';
  const after = own > cursor ? own : cursor;
  if (after >= todayKey) return null;
  const out = [];
  for (let d = shiftDayKey(after, 1); d < todayKey; d = shiftDayKey(d, 1)) {
    if (out.length >= LIMITS.viewGapDays) return null;
    out.push(d);
  }
  return out;
}

// ══════════════════════ КЎРИШЛАР «ЖАМИ» — ИШ ══════════════════════

/**
 * Кечагача (Тошкент) бўлган кунлик кўришларни эга жамига қўшади (runDistrictDigest lease'и ичида чақирилади —
 * бир вақтда битта иш). throughDay — умумий курсор (олдинги иш санаган охирги кун; йўқ — тарих боши).
 * Сўров: `day` бўйича битта оралиқ (бир майдонли авто индекс), `select` — 4 майдон, саҳифа `viewPage`; бир иш
 * ≤ `viewRows` қатор — ошса кун чегарасида тўхтайди (`capped`), қолгани кейинги ишда.
 * opts.page / opts.maxRows / opts.afterRead (ўқиш ва ёзиш орасида чақирилади) — фақат тест (сукут LIMITS.viewPage / viewRows).
 * Қайтаради {through, from, rows, owners, written, gone?, capped} — through ҳолатга `viewsThroughDay` бўлиб ёзилади;
 * `gone` — манба кунлик ҳужжати ўчиб кетгани учун ёзилмаган эгалар сони (ҳисоб ўчирилган; телефон логга чиқмайди).
 */
async function accumulateViewTotals(db, admin, opts = {}) {
  const FV = admin.firestore.FieldValue;
  const nowMs = Number.isFinite(opts.nowMs) ? opts.nowMs : Date.now();
  const page = Number.isInteger(opts.page) && opts.page > 0 ? opts.page : LIMITS.viewPage;
  const maxRows = Number.isInteger(opts.maxRows) && opts.maxRows > 0 ? opts.maxRows : LIMITS.viewRows;
  const yesterday = shiftDayKey(shopStats.dayKey(nowMs), -1);
  const prev = typeof opts.throughDay === 'string' && DAY_KEY_RE.test(opts.throughDay) ? opts.throughDay : null;
  const none = (through, from = null) => ({ through, from, rows: 0, owners: 0, written: 0, capped: false });
  if (prev && prev >= yesterday) return none(prev);
  const col = db.collection(VIEW_STATS);
  let from = prev ? shiftDayKey(prev, 1) : null;
  if (!from) {
    // Биринчи иш: тарих боши — энг эски кун (сатр `day` — оралиқ сатрлар орасида; 1 ўқиш).
    const first = await col.where('day', '<=', yesterday).orderBy('day').limit(1).select('day').get();
    if (first.empty) return none(yesterday);
    from = String(first.docs[0].get('day'));
    if (!DAY_KEY_RE.test(from)) return none(yesterday);
  }
  const rows = [];
  let to = yesterday;
  let capped = false;
  let last = null;
  for (;;) {
    let q = col.where('day', '>=', from).where('day', '<=', yesterday).orderBy('day')
      .select('ownerPhone', 'day', 'shopViews', 'productViews').limit(page);
    if (last) q = q.startAfter(last);
    const snap = await q.get();
    for (const s of snap.docs) rows.push(s.data());
    if (snap.size < page) break;
    last = snap.docs[snap.size - 1];
    const lastDay = String(last.get('day'));
    // Ҳажм ошди — охирги (тўлиқ ўқилмаган бўлиши мумкин) кундан олдин тўхтаймиз; битта кун ўзи катта бўлса — тугатамиз.
    if (rows.length >= maxRows && lastDay > from) { to = shiftDayKey(lastDay, -1); capped = true; break; }
  }
  const byOwner = groupViewRows(rows, to);
  const owners = [...byOwner.keys()].sort(cmpStr);
  if (typeof opts.afterRead === 'function') await opts.afterRead();
  let written = 0;
  let gone = 0;
  for (let i = 0; i < owners.length; i += LIMITS.writeChunk) {
    const part = owners.slice(i, i + LIMITS.writeChunk);
    const refs = part.map((o) => db.collection(VIEW_TOTALS).doc(o));
    // Манба текшируви (эга 2026-12-17, ҳисобни ўчириш): эганинг шу ишдаги охирги кунлик ҳужжати ҳали борми —
    // ТРАНЗАКЦИЯДА (ўқилган ҳужжат ёзувгача қулфланади). Ҳисоб ўчирилаётган/ўчирилган бўлса (account_deletion_content
    // `delete_view_stats`: аввал кунлик ҳужжатлар, кейин жами) — хотирадаги эски қаторлардан жами ҚАЙТА ЯРАТИЛМАЙДИ
    // ва янгиланмайди. Ҳужжат ID — `{ownerPhone}_{yyyymmdd}` (shop_stats.js:16; getMyDigest ҳам шундай ўқийди).
    const srcRefs = part.map((o) => {
      const lastDay = byOwner.get(o).reduce((m, d) => (d.day > m ? d.day : m), '');
      return db.collection(VIEW_STATS).doc(`${o}_${lastDay}`);
    });
    const r = await db.runTransaction(async (t) => {
      const snaps = await t.getAll(...refs);
      const srcs = await t.getAll(...srcRefs, { fieldMask: ['day'] });
      const out = { n: 0, gone: 0 };
      part.forEach((o, j) => {
        if (!srcs[j].exists) { out.gone += 1; return; }
        const next = nextViewTotal(snaps[j].exists ? snaps[j].data() : null, byOwner.get(o), to);
        if (!next) return;
        t.set(refs[j], { ownerPhone: o, ...next, updatedAt: FV.serverTimestamp() });
        out.n += 1;
      });
      return out;
    });
    written += r.n;
    gone += r.gone;
  }
  // `gone` — фақат > 0 бўлса (жавоб шакли аввалгидек).
  return { through: to, from, rows: rows.length, owners: owners.length, written, ...(gone ? { gone } : {}), capped };
}

// ══════════════════════ ТУМАН ДАЙЖЕСТИ — ИШ ══════════════════════

/**
 * Битта иш (жадвал ва CF тести шуни чақиради). opts: nowMs, log, force (давр тугамаган бўлса ҳам — фақат тест/консол),
 * sources (тест учун; сукут SOURCES). Қайтаради {result: 'ok'|'skip'|'error', reason?, …статистика}.
 *  1) созлама: stage off (ёки ҳужжат йўқ) — ҲЕЧ НАРСА ёзилмайди (ҳолат ҳужжати ҳам);
 *  2) lease (транзакция): бошқа иш давом этаётган бўлса — LEASED; шу давр бажарилган бўлса — DONE;
 *  3) ҳар манба — битта сўров `курсор соати <= created < жорий соат` (параллел), хотирада соат × туман гуруҳлаш;
 *  4) қайта саналган соатлар пақирлари тўлиқ ёзилади, ойнадан чиққанлари ўчирилади; қолган пақирлар (≤ 23) ўқилади;
 *  5) 24 соат йиғиндиси → ўзгарган туман ҳужжатлари ёзилади, бўшаганлари ўчирилади (≤ 400 талик пачкалар), мамлакат;
 *  6) кўришлар «жами» — accumulateViewTotals (хатоси 1–5 га таъсир қилмайди);
 *  7) ҳолат (курсор, пақирлар, хешлар, давр, viewsThroughDay) — ёзишлардан КЕЙИН; lease шу иш ўзиники бўлса бўшатилади.
 */
async function runDistrictDigest(db, admin, opts = {}) {
  const started = Date.now();
  const nowMs = Number.isFinite(opts.nowMs) ? opts.nowMs : Date.now();
  const log = typeof opts.log === 'function' ? opts.log : () => {};
  const sources = Array.isArray(opts.sources) ? opts.sources : SOURCES;
  const FV = admin.firestore.FieldValue;
  const Timestamp = admin.firestore.Timestamp;
  const cfgSnap = await db.collection(SETTINGS_DOC[0]).doc(SETTINGS_DOC[1]).get();
  const cfg = normalizeSettings(cfgSnap.exists ? cfgSnap.data() : null);
  if (cfg.stage === 'off') return { result: 'skip', reason: 'STAGE_OFF' };
  const periodKey = periodKeyOf(nowMs, cfg.periodMinutes);
  const stateRef = db.collection(STATE_DOC[0]).doc(STATE_DOC[1]);
  const hoursCol = stateRef.collection(HOURS_SUB);
  const runId = `${nowMs}_${crypto.randomBytes(4).toString('hex')}`;
  const lease = await db.runTransaction(async (t) => {
    const s = await t.get(stateRef);
    const st = s.exists ? (s.data() || {}) : {};
    if (!opts.force && st.lastPeriodKey === periodKey && st.lastPeriodMinutes === cfg.periodMinutes) return { ok: false, reason: 'DONE' };
    if ((msOf(st.leaseUntil) || 0) > nowMs) return { ok: false, reason: 'LEASED' };
    t.set(stateRef, { leaseUntil: Timestamp.fromMillis(nowMs + LIMITS.leaseMs), leaseRunId: runId, updatedAt: FV.serverTimestamp() }, { merge: true });
    return {
      ok: true,
      hashes: isObj(st.hashes) ? st.hashes : {},
      nationalHash: typeof st.nationalHash === 'string' ? st.nationalHash : null,
      cursorHour: Number.isInteger(st.cursorHour) ? st.cursorHour : null,
      hours: Array.isArray(st.hours) ? st.hours.filter((h) => Number.isInteger(h)) : [],
      viewsThroughDay: typeof st.viewsThroughDay === 'string' ? st.viewsThroughDay : null,
    };
  });
  if (!lease.ok) return { result: 'skip', reason: lease.reason, periodKey };

  const release = (extra) => db.runTransaction(async (t) => {
    const s = await t.get(stateRef);
    if (!s.exists || (s.data() || {}).leaseRunId !== runId) return false; // бошқа иш олиб қўйган — тегилмайди
    // update — `hashes` харитаси БУТУНЛАЙ алмашади (merge эски туман калитларини қолдирарди).
    t.update(stateRef, { ...extra, leaseUntil: FV.delete(), leaseRunId: FV.delete(), updatedAt: FV.serverTimestamp() });
    return true;
  });

  try {
    // endHour — жорий (тугамаган) соат: санамайди; ойна — [endHour − 24, endHour − 1] (24 тўлиқ соат).
    const endHour = hourOf(nowMs);
    const lastHour = endHour - 1;
    const windowStart = endHour - WINDOW_HOURS;
    const fromHour = scanFromHour(lease.cursorHour, endHour);
    const endMs = endHour * HOUR_MS;
    const capped = [];
    // Битта майдон бўйича оралиқ (>= ва <) — бир майдонли авто индекс етарли.
    const snaps = await Promise.all(sources.map((src) => db.collection(src.collection)
      .where(src.created.field, '>=', sinceValueOf(src, fromHour * HOUR_MS, Timestamp))
      .where(src.created.field, '<', sinceValueOf(src, endMs, Timestamp))
      .select(...src.fields).limit(LIMITS.perSource + 1).get()));
    const docsBySource = {};
    let scanned = 0;
    sources.forEach((src, i) => {
      let docs = snaps[i].docs;
      if (docs.length > LIMITS.perSource) { capped.push(src.key); docs = docs.slice(0, LIMITS.perSource); }
      scanned += docs.length;
      // Ойна охири — жорий соат боши (сўров чегараси; бу ерда ҳам текширилади — келажак санали ҳужжат санамайди).
      docsBySource[src.key] = docs.map((s) => s.data()).filter((d) => {
        const c = msOf(d && d[src.created.field]);
        return c != null && c < endMs;
      });
    });
    if (capped.length) log({ action: 'dailyDigest', result: 'capped', errorCode: 'DAILY_DIGEST_SOURCE_CAPPED', sources: capped, limit: LIMITS.perSource });
    const grouped = groupByHour(docsBySource, sources);

    // Пақирлар: [fromHour, lastHour] — янгидан; [windowStart, fromHour) — сақланганидан (фақат мавжудлари).
    const freshHours = [];
    for (let h = fromHour; h <= lastHour; h += 1) if (grouped.hours[h]) freshHours.push(h);
    const keepHours = lease.hours.filter((h) => h >= windowStart && h < fromHour).sort((a, b) => a - b);
    const kept = keepHours.length ? await db.getAll(...keepHours.map((h) => hoursCol.doc(String(h)))) : [];
    const keptBuckets = [];
    const keptHours = [];
    kept.forEach((s, i) => { if (s.exists) { keptBuckets.push(s.data() || {}); keptHours.push(keepHours[i]); } });
    const totals = sumBuckets([...keptBuckets, ...freshHours.map((h) => grouped.hours[h])]);
    const plan = planWrites(lease.hashes, totals.districts);
    const nationalHash = emptyCounts(totals.national) ? null : hashOf(totals.national);
    const asOf = Timestamp.fromMillis(nowMs);
    const extra = capped.length ? { capped } : {};
    const writes = [];
    for (const h of freshHours) {
      writes.push({ ref: hoursCol.doc(String(h)), data: { hour: h, schema: SCHEMA, districts: grouped.hours[h].districts,
        national: grouped.hours[h].national, ...extra } });
    }
    // Ўчириладиган пақирлар: ойнадан чиққанлар ва қайта саналиб бўш чиққанлар.
    const fresh = new Set(freshHours);
    for (const h of lease.hours) {
      if (h < windowStart || (h >= fromHour && !fresh.has(h))) writes.push({ ref: hoursCol.doc(String(h)), del: true });
    }
    const docOf = (c, ext) => ({ ...ext, schema: SCHEMA, windowHours: WINDOW_HOURS, asOf, news: c.news, opportunities: c.opportunities, ...extra });
    for (const id of plan.write) writes.push({ ref: db.collection(DIGEST).doc(id), data: docOf(totals.districts[id], { districtId: id }) });
    for (const id of plan.del) writes.push({ ref: db.collection(DIGEST).doc(id), del: true });
    const natRef = db.collection(NATIONAL_DOC[0]).doc(NATIONAL_DOC[1]);
    if (nationalHash !== lease.nationalHash) writes.push(nationalHash ? { ref: natRef, data: docOf(totals.national, { scope: 'national' }) } : { ref: natRef, del: true });
    for (let i = 0; i < writes.length; i += LIMITS.writeChunk) {
      const batch = db.batch();
      for (const w of writes.slice(i, i + LIMITS.writeChunk)) {
        if (w.del) batch.delete(w.ref); else batch.set(w.ref, w.data);
      }
      await batch.commit();
    }
    const hoursNow = [...new Set([...keptHours, ...freshHours])].sort((a, b) => a - b);
    const stats = { districts: Object.keys(plan.hashes).length, written: plan.write.length, deleted: plan.del.length, scanned,
      fromHour, toHour: lastHour, buckets: hoursNow.length, sources: grouped.stats };
    // Кўришлар «жами» (C бўлим) — шу lease ичида. Хатоси туман сонларига таъсир қилмайди: курсор силжимайди, кейинги
    // иш шу кундан давом этади (эга ҳужжатидаги throughDay икки марта қўшишдан сақлайди).
    let views = null;
    try {
      views = await accumulateViewTotals(db, admin, { nowMs, throughDay: lease.viewsThroughDay });
      if (views.capped) log({ action: 'dailyDigest', result: 'capped', errorCode: 'VIEW_TOTALS_CAPPED', through: views.through, rows: views.rows });
      if (views.gone) log({ action: 'dailyDigest', result: 'skipped', errorCode: 'VIEW_TOTALS_SOURCE_GONE', owners: views.gone });
    } catch (e) {
      log({ action: 'dailyDigest', result: 'error', errorCode: 'VIEW_TOTALS_FAILED', message: String((e && e.message) || e).slice(0, 300) });
    }
    const viewStats = views ? { through: views.through, rows: views.rows, owners: views.owners, written: views.written,
      ...(views.gone ? { gone: views.gone } : {}), capped: views.capped } : null;
    // Ҳолат — ёзишлардан КЕЙИН (узилса кейинги иш эски курсордан қайта санайди — ёзилмагани ёзилади).
    await release({ cursorHour: lastHour, hours: hoursNow, hashes: plan.hashes, nationalHash: nationalHash || FV.delete(),
      lastPeriodKey: periodKey, lastPeriodMinutes: cfg.periodMinutes, lastRunAt: asOf,
      ...(views ? { viewsThroughDay: views.through } : {}),
      lastStats: { districts: stats.districts, written: stats.written, deleted: stats.deleted, scanned, writes: writes.length,
        ...(viewStats ? { views: viewStats } : { views: { error: 'VIEW_TOTALS_FAILED' } }) } });
    return { result: 'ok', periodKey, stage: cfg.stage, writes: writes.length, ...stats, views: viewStats, durationMs: Date.now() - started };
  } catch (e) {
    await release({}).catch(() => {});
    log({ action: 'dailyDigest', result: 'error', errorCode: 'DAILY_DIGEST_FAILED', message: String((e && e.message) || e).slice(0, 300) });
    return { result: 'error', errorCode: 'DAILY_DIGEST_FAILED', periodKey };
  }
}

// ══════════════════════ ШАХСИЙ ҚИСМ — callable ══════════════════════

const MSG = Object.freeze({
  UNAUTHENTICATED: ['Илтимос, телефон рақамингиз билан киринг.', 'Iltimos, telefon raqamingiz bilan kiring.', 'Пожалуйста, войдите по номеру телефона.'],
  INVALID_REQUEST: ['Маълумот нотўғри.', "Ma'lumot noto'g'ri.", 'Неверные данные.'],
  INTERNAL: ['Маълумотни олиб бўлмади. Қайта уриниб кўринг.', "Ma'lumotni olib bo'lmadi. Qayta urinib ko'ring.", 'Не удалось получить данные. Попробуйте ещё раз.'],
});
const messagesOf = (code) => { const m = MSG[code] || MSG.INTERNAL; return { uz_Cyrl: m[0], uz_Latn: m[1], ru: m[2] }; };

/** ♥ танланганлардан нархи солиштириладиган коллекциялар (product_promo.priceOf — бутун сўм нарх). */
const FAVORITE_PRICE_COLLECTIONS = Object.freeze(['tv_shop_items', 'wholesale_products']);
/** Иккала коллекцияда оммага кўринадиган ҳолат — `status == 'active'`. */
const itemVisible = (collection, item) => FAVORITE_PRICE_COLLECTIONS.includes(collection) && isObj(item) && item.status === 'active';
const FAVORITE_ITEM_FIELDS = Object.freeze(['status', 'price', 'priceTiers', 'priceSince']);
/**
 * Жўнатмалар: ORDER ҳолати. Дайжестда фақат ҳали тугамаганлари (closed/cancelled/empty — йўқ). Қийматлар — инвентар.
 */
const PARCEL_ACTIVE = Object.freeze(['awaiting_payment', 'ready', 'in_transit', 'delivered', 'disputed', 'problem']);
const placeOf = (p) => {
  const x = isObj(p) ? p : {};
  const ok = (v) => (typeof v === 'string' && DISTRICT_RE.test(v) ? v : null);
  return { regionId: ok(x.regionId), districtId: ok(x.districtId) }; // манзил матни/координата — ЙЎҚ (40-банд)
};

/** Жўнатма қатори (соф): ORDER ҳужжатидан фақат ҳолат ва туман/вилоят id (телефон, исм, манзил — йўқ). */
function parcelRowOf(id, o, role) {
  const x = isObj(o) ? o : {};
  if (!PARCEL_ACTIVE.includes(x.status)) return null;
  return { orderId: id, role, status: x.status, from: placeOf(x.origin), to: placeOf(x.destination) };
}

function attachDailyDigest(exportsObj, deps) {
  const { functions, db, admin, callerPhone, canonicalUid } = deps;
  const HttpsError = functions.https.HttpsError;
  const now = () => (deps.nowMs ? deps.nowMs() : Date.now());
  const fail = (status, code, extra = {}) => new HttpsError(status, messagesOf(code).uz_Cyrl, { code, messages: messagesOf(code), ...extra });
  const log = (o) => console.log(JSON.stringify({ module: MODULE, ...o }));
  const tail = (p) => String(p || '').slice(-4);
  const Timestamp = admin.firestore.Timestamp;

  // Созлама кэши (instance'да 60 с): ҳар чақирувда ўқиш йўқ (37-банд). Жадвал ҳар ишда янгидан ўқийди.
  let cfgCache = null;
  async function settings() {
    const t = now();
    if (cfgCache && t - cfgCache.at < 60000) return cfgCache.cfg;
    const s = await db.collection(SETTINGS_DOC[0]).doc(SETTINGS_DOC[1]).get();
    cfgCache = { at: t, cfg: normalizeSettings(s.exists ? s.data() : null) };
    return cfgCache.cfg;
  }

  // Кўришлар умумий курсори (ҳолатдаги viewsThroughDay). Кэш фақат курсор = кеча бўлса (эртагача ўзгармайди — 04:17
  // дан кейин instance'га 1 ўқиш); эски курсор (00:00–04:17 ёки иш тўхтаган) — ҳар сафар янгидан (1 ўқиш).
  let viewsCursorCache = null;
  async function viewsCursor(todayKey) {
    const yesterday = shiftDayKey(todayKey, -1);
    if (viewsCursorCache === yesterday) return viewsCursorCache;
    const [s] = await db.getAll(db.collection(STATE_DOC[0]).doc(STATE_DOC[1]), { fieldMask: ['viewsThroughDay'] });
    const v = s.exists ? (s.data() || {}).viewsThroughDay : null;
    const through = typeof v === 'string' && DAY_KEY_RE.test(v) ? v : null;
    if (through === yesterday) viewsCursorCache = through;
    return through;
  }

  /** Фойдаланувчи ҳужжати: канон (998…) бўлса — у, йўқ бўлса — эски 9 хонали (кетма-кет: одатда 1 ўқиш). */
  async function userDocOf(key) {
    for (const id of [key, key.slice(3)]) {
      const s = await db.collection('users').doc(id).get();
      if (s.exists) return { id: s.id, data: s.data() || {} };
    }
    return null;
  }

  // Ном (эга 2026-12-17): аввалги `dailyDigestHourly` — ҳеч қачон deploy қилинмаган (фақат feat/digest-srv), кунлик
  // жадвалга ўтганда номи ўзгартирилди.
  exportsObj.dailyDigestRun = functions.runWith(fnCaps.scheduler({ timeoutSeconds: 300 }))
    .pubsub.schedule(SCHEDULE).timeZone('Asia/Tashkent')
    .onRun(async () => {
      const out = await runDistrictDigest(db, admin, { nowMs: now(), log });
      log({ action: 'dailyDigestRun', ...out });
      return null;
    });

  /**
   * getMyDigest({ terms?: string[] }) → 1-бўлим «Сизни кутаётганлар» (фақат чақирувчиники).
   * Ўқишлар (37-банд; илова натижани ~1 соат кэшлайди): созлама (кэш) + users 1 + ♥ ≤3 + маҳсулот ≤3 + қидирув ≤3
   * (count) + кўришлар 1 + жўнатмалар 1+1 + туғилган кун ≤2 = ≤ 15 (эски 9 хонали ҳужжат — +1). Бугун кўришлари > 0
   * бўлса — «жами» учун +1 (эга жами) + оралиқ кун ≤ 1 + курсор ≤ 1 (кэш) = ≤ 18.
   * Жавоб: waiting.views = null (бугун 0) | {today{shop,product}, total?{shop,product}} (total йўқ — курсор эскирган).
   */
  exportsObj.getMyDigest = functions.https.onCall(async (data, context) => {
    const started = Date.now();
    if (!context || !context.auth) throw fail('unauthenticated', 'UNAUTHENTICATED');
    const key = personKeyOf(canonicalUid(callerPhone(context) || ''));
    if (!key) throw fail('unauthenticated', 'UNAUTHENTICATED'); // аноним (телефонсиз) сессия — шахсий маълумот йўқ
    const d = isObj(data) ? data : {};
    if (d.terms !== undefined && d.terms !== null && !Array.isArray(d.terms)) throw fail('invalid-argument', 'INVALID_REQUEST', { errors: ['terms'] });
    const terms = sanitizeTerms(d.terms);
    try {
      const cfg = await settings();
      const user = await userDocOf(key);
      const districtId = user && typeof user.data.districtId === 'string' ? user.data.districtId : '';
      // S5 робот (эга 2026-12-24 §17а-8): «Бугун AVA'да» ва илова очилганда робот хабари — `family_robot_daily` 1 ўқиш.
      // Дайджест босқичидан мустақил (робот ўз босқичи билан режалайди); `waiting.birthdays` ўзгармайди (эски иловалар).
      const family = await require('./family_robot').familyDigestFor(db, key, now()).catch(() => null);
      if (!user || !stageAllows(cfg, key, districtId)) {
        log({ action: 'getMyDigest', result: 'disabled', userId: tail(key), stage: cfg.stage });
        return family ? { ok: true, enabled: false, family } : { ok: true, enabled: false };
      }
      const nowMs = now();
      const day = holiday.dateKeyOf(nowMs);
      const since = Timestamp.fromMillis(nowMs - WINDOW_MS);
      const uref = db.collection('users').doc(user.id);

      const favP = (async () => {
        const favs = (await uref.collection('favorites').orderBy('addedAt', 'desc').limit(LIMITS.favorites).get()).docs
          .map((s) => s.data() || {}).filter((f) => FAVORITE_PRICE_COLLECTIONS.includes(f.collection) && typeof f.itemId === 'string'
            && ID_RE.test(f.itemId) && Number.isSafeInteger(f.price) && f.price > 0);
        if (!favs.length) return [];
        const snaps = await db.getAll(...favs.map((f) => db.collection(f.collection).doc(f.itemId)), { fieldMask: [...FAVORITE_ITEM_FIELDS] });
        const out = [];
        favs.forEach((f, i) => {
          const drop = favoriteDrop(f, snaps[i].exists ? snaps[i].data() : null, itemVisible);
          if (drop) out.push({ collection: f.collection, itemId: f.itemId, ...drop });
        });
        return out;
      })();
      // Мавжуд композит индекс: tv_shop_items (status, searchTokens CONTAINS, createdAt DESC) — firestore.indexes.json.
      const searchP = Promise.all(terms.map(async (t) => {
        const c = await db.collection('tv_shop_items').where('status', '==', 'active').where('searchTokens', 'array-contains', t.token)
          .where('createdAt', '>=', since).orderBy('createdAt', 'desc').count().get();
        return { term: t.term, count: c.data().count };
      })).then((rows) => rows.filter((r) => r.count > 0));
      // Кўришлар (дўкон + маҳсулот, бир харидор × объект × кун = 1). Бугун 0 — қатор йўқ («жами» ҳам ўқилмайди: сотувчи
      // бўлмаган кўпчиликка 1 ўқиш). «Жами» (эга 2026-12-17) — C бўлим: эга жами + оралиқ кун + бугун.
      const viewsP = (async () => {
        const todayKey = shopStats.dayKey(nowMs);
        const s = await db.collection(VIEW_STATS).doc(`${key}_${todayKey}`).get();
        const today = viewCountsOf(s.exists ? s.data() : null);
        if (!today.shop && !today.product) return null;
        const [cursor, totSnap] = await Promise.all([viewsCursor(todayKey), db.collection(VIEW_TOTALS).doc(key).get()]);
        const tot = totSnap.exists ? (totSnap.data() || {}) : {};
        const gap = viewGapDays(cursor, tot.throughDay, todayKey);
        if (!gap) {
          log({ action: 'getMyDigest', result: 'partial', errorCode: 'VIEWS_TOTAL_STALE', userId: tail(key), cursor: cursor || null });
          return { today };
        }
        const gapSnaps = gap.length ? await db.getAll(...gap.map((d) => db.collection(VIEW_STATS).doc(`${key}_${d}`))) : [];
        const total = viewCountsOf(tot);
        for (const g of [...gapSnaps.map((x) => viewCountsOf(x.exists ? x.data() : null)), today]) {
          total.shop += g.shop;
          total.product += g.product;
        }
        return { today, total };
      })();
      const ordersCol = db.collection('logistics_orders');
      const sentP = ordersCol.where('ownerId', '==', key).orderBy('createdAt', 'desc').limit(LIMITS.parcels).get()
        .then((q) => q.docs.map((s) => parcelRowOf(s.id, s.data(), 'sent')).filter(Boolean));
      const incomingP = ordersCol.where('recipient.phone', '==', key).orderBy('createdAt', 'desc').limit(LIMITS.parcels).get()
        .then((q) => q.docs.filter((s) => (s.data() || {}).ownerId !== key).map((s) => parcelRowOf(s.id, s.data(), 'incoming')).filter(Boolean));
      const targets = birthdayTargets(day, cfg.birthdayDays);
      const leftOf = new Map();
      for (const t of targets) if (!leftOf.has(t.md)) leftOf.set(t.md, t.daysLeft);
      const bdP = db.collection(holiday.BD_INDEX).where('ownerId', '==', user.id).where('md', 'in', [...leftOf.keys()]).limit(LIMITS.birthdays).get()
        .then((q) => q.docs.map((s) => ({ personId: String((s.data() || {}).personId || ''), daysLeft: leftOf.get((s.data() || {}).md) }))
          .filter((x) => x.personId && Number.isInteger(x.daysLeft)).sort((a, b) => a.daysLeft - b.daysLeft || cmpStr(a.personId, b.personId)));

      const [favoriteDrops, searches, views, sent, incoming, birthdays] = await Promise.all([favP, searchP, viewsP, sentP, incomingP, bdP]);
      const out = {
        ok: true, enabled: true, schema: SCHEMA, day, districtId: districtId || null,
        waiting: { favoriteDrops, searches, views, parcels: [...sent, ...incoming], birthdays },
      };
      if (family) out.family = family;
      log({ action: 'getMyDigest', result: 'ok', userId: tail(key), terms: terms.length, rows: favoriteDrops.length + searches.length
        + (views ? 1 : 0) + sent.length + incoming.length + birthdays.length, duration: Date.now() - started });
      return out;
    } catch (e) {
      if (e instanceof HttpsError) throw e;
      log({ action: 'getMyDigest', result: 'error', errorCode: 'DIGEST_FAILED', userId: tail(key), message: String((e && e.message) || e).slice(0, 200) });
      throw fail('internal', 'INTERNAL');
    }
  });

  return { runDistrictDigest: (o) => runDistrictDigest(db, admin, { log, ...o }) };
}

module.exports = {
  MODULE, SETTINGS_DOC, DIGEST, NATIONAL_DOC, STATE_DOC, HOURS_SUB, SCHEMA, WINDOW_HOURS, SCHEDULE, LIMITS, SOURCES,
  NEWS_KEYS, OPPORTUNITY_KEYS, FAVORITE_PRICE_COLLECTIONS, PARCEL_ACTIVE, VIEW_STATS, VIEW_TOTALS,
  normalizeSettings, periodKeyOf, sinceValueOf, priceDropped, groupByHour, sumBuckets, scanFromHour, hashOf, planWrites, sanitizeTerms,
  birthdayTargets, favoriteDrop, parcelRowOf, msOf, hourOf, messagesOf, runDistrictDigest, attachDailyDigest,
  shiftDayKey, viewCountsOf, groupViewRows, nextViewTotal, viewGapDays, accumulateViewTotals,
};
