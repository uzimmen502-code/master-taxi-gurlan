/**
 * AVAGram лентаси — олдиндан тайёрланган JSON (Phase 3).
 *
 * НИМА УЧУН. Ҳозир лента ҳар очилганда Firestore'дан ўқилади ва сўров
 * ҚАЙТАРГАН ҲАР ҲУЖЖАТ учун битта read ҳисобланади — саҳифада 20 та.
 * Шу билан бирга лента МАЗМУНИ барча томошабин учун бир хил, яъни ҳар
 * киши бир хил нарсани қайта-қайта ўқийди.
 *
 * Ечим: сервер лентани даврий равишда тайёрлаб, R2'га JSON қилиб
 * ёзади, клиент эса уни CDN'дан олади. Лента учун Firestore read → 0,
 * кечикиш эса ~200 мс дан ~50 мс га тушади
 * (`docs/video-architecture/cost_model.py`).
 *
 * БУ ФАЙЛДА фақат СОФ қарорлар бор (қайси ҳовуз, қайси майдонлар,
 * саҳифалаш) — Firestore ҳам, R2 ҳам йўқ. Шунинг учун уни ташқи
 * хизматларсиз тестлаш мумкин: `test/tv_feed.test.js`.
 */
'use strict';

const crypto = require('crypto');
const {
  timeMillis, clipInFeedTab, isFreshNonNews, clipActivatedMs, TV_NEWS_WINDOW_MS,
} = require('./tv_news_window');
const {stableStringify} = require('./market_taxonomy');

/** JSON схемаси версияси — йўлга киради, бузувчи ўзгаришда ошади. */
const FEED_VERSION = 'v1';

/**
 * Телефонсиз лента (эга 2026-12-15 «ҳа, қил»: оммавий AVAGram лентасида телефон рақами бўлмасин).
 * `v1` ЭСКИ иловалар учун ўзгаришсиз қолади (улар `ownerPhone`ни ўқийди — ўчириш эгага қўнғироқ,
 * канал, обуна ва «ўз клипи»ни бузарди); янги илова `v2`ни ўқийди ([clipToFeedJsonV2]).
 * `v1`ни ёпиш санаси — эга қарори (ҳисоботда).
 */
const FEED_VERSION_V2 = 'v2';

/** Builder ёзадиган барча версиялар (R2 тозалаш ҳам шу префикслар ичида). */
const FEED_VERSIONS = Object.freeze([FEED_VERSION, FEED_VERSION_V2]);

/** Бир саҳифадаги клип сони — клиентдаги `_pageSize` билан бир хил. */
const FEED_PAGE_SIZE = 20;

/** Бир ҳовузда сақланадиган энг кўп клип (эскилари лентада керак эмас). */
const FEED_MAX_CLIPS = 200;

/**
 * Таб → категориялар. Клиентдаги `_categoriesForTab` нинг жуфти
 * (`lib/features/tv_market/screens/tv_market_feed_screen.dart`).
 * `null` — фильтрсиз (AVAGram, ҳамма категория).
 * Ҳовуз ҚУРИШДА эса [clipsForFeedTab] ишлатилади (эга 2026-11-19: янги
 * товар/хизмат 24 соат `news`да, `all`да эмас) — бу рўйхат фақат
 * категория қисми.
 */
const FEED_TABS = {
  all: null,
  news: ['news'],
  // Эга 2026-11-19: «Реклама ва Эълонлар» — фақат пуллик реклама (аввал product/service/ad).
  market: ['ad'],
};

/**
 * Лентага чиқадиган майдонлар. Клип ҳужжатида булардан кўп нарса бор
 * (`socialPost`, `playbackStats`, `processedVideoUrl`, `variantRun` …) —
 * улар лентага КЕРАК ЭМАС ва JSON'ни бекорга катта қиларди.
 */
const FEED_FIELDS = [
  'videoUrl', 'hlsUrl', 'videoVariants', 'posterUrl',
  'title', 'price', 'category', 'status', 'processingStatus',
  'ownerPhone', 'ownerName', 'showPhone',
  'districtId', 'districtLabel', 'regionId', 'adScope', 'adTier',
  'viewCount', 'likeCount', 'commentCount',
  // K1 (эга 2026-12-07): сонлар `tv_clip_stats` дельтаси билан жамланган — янги илова яна
  // қўшмаслиги учун белги (`tv_clip_stats.js` → `withMergedCounts`).
  'statsMerged',
];

/**
 * Ҳовуз йўли: `feed/{version}/{districtId}/{tab}`.
 * @param {string} districtId туман id.
 * @param {string} tab [FEED_TABS] калити.
 * @param {string} [version] [FEED_VERSIONS] дан; берилмаса `v1`.
 * @return {string} R2 калит префикси.
 */
function feedPoolPrefix(districtId, tab, version = FEED_VERSION) {
  return `feed/${version}/${districtId}/${tab}`;
}

/**
 * @param {string} districtId туман id.
 * @param {string} tab таб калити.
 * @param {number} page 1 дан бошланади.
 * @param {string} [version] [FEED_VERSIONS] дан; берилмаса `v1`.
 * @return {string} саҳифа файлининг R2 калити.
 */
function feedPageKey(districtId, tab, page, version = FEED_VERSION) {
  return `${feedPoolPrefix(districtId, tab, version)}/p${page}.json`;
}

/**
 * Клип ҳужжатини лента JSON'ига ўгиради.
 *
 * `createdAt` — Firestore Timestamp'и JSON'да йўқ, шунинг учун epoch
 * миллисекунд. Клиент уни ўқиганда `DateTime.fromMillisecondsSinceEpoch`
 * билан тиклайди.
 * @param {string} id ҳужжат id.
 * @param {object} data ҳужжат маълумоти.
 * @return {object} лентага ёзиладиган қисқартирилган объект.
 */
function clipToFeedJson(id, data) {
  const d = data || {};
  const out = {id};
  for (const f of FEED_FIELDS) {
    if (d[f] !== undefined && d[f] !== null) out[f] = d[f];
  }
  const t = d.createdAt;
  if (t && typeof t.toMillis === 'function') {
    out.createdAtMs = t.toMillis();
  } else if (t instanceof Date) {
    out.createdAtMs = t.getTime();
  }
  // Фаоллашув вақти (эга 2026-11-19): клиент CDN саҳифаси эскирган
  // бўлса ҳам 24 соат чегарасини ўзи қайта текширади.
  const act = timeMillis(d.activatedAt);
  if (act !== null) out.activatedAtMs = act;
  return out;
}

/**
 * Битта туман клипларидан шу таб ҳовузини танлайди ва тартиблайди.
 *
 * Эга қарори 2026-11-19 (`tv_news_window.js`): янги товар/хизмат (24
 * соат, фаоллашувдан) `all`да йўқ, `news`да бор; `market` — фақат `ad` (эга 2026-11-19).
 * Тартиб: `news` — чиққан вақт (`activatedAt ?? createdAt`), қолганлари
 * аввалгидек `createdAt` бўйича, янгиси биринчи.
 * @param {Array<{id: string, data: object}>} items клиплар.
 * @param {string} tab [FEED_TABS] калити.
 * @param {number} nowMs қурилиш вақти.
 * @return {Array<object>} лента JSON объектлари.
 */
function clipsForFeedTab(items, tab, nowMs) {
  const key = (x) => (tab === 'news' ?
      (x.activatedAtMs || x.createdAtMs || 0) : (x.createdAtMs || 0));
  return (items || [])
      .filter((x) => clipInFeedTab(x.data, tab, nowMs))
      .map((x) => clipToFeedJson(x.id, x.data))
      .sort((a, b) => key(b) - key(a));
}

/**
 * Клип шу табга тушадими?
 * @param {object} clip клип маълумоти.
 * @param {Array|null} categories таб категориялари (`null` — ҳаммаси).
 * @return {boolean}
 */
function clipMatchesTab(clip, categories) {
  if (!categories) return true;
  return categories.includes(String((clip || {}).category || ''));
}

/**
 * Лентага чиқариладими?
 *
 * `processingStatus === 'error'` — transcode йиқилган клип; клиентдаги
 * `TvClip.isPlayable` ҳам айнан шуни чиқариб ташлайди. Майдон умуман
 * йўқ бўлса (эски клиплар) — чиқарилади.
 * @param {object} clip клип маълумоти.
 * @return {boolean}
 */
function isFeedPlayable(clip) {
  return String((clip || {}).processingStatus || '') !== 'error';
}

/**
 * Лентага тушадими (эга 2026-12-08): ўйналадиган ВА СМ таклиф видеоси бўлса — админ лентага рухсат берган
 * (`feedApproval == 'approved'`, `tv_clip_limits.feedHeld`). Бошқа клиплар — аввалгидек.
 * @param {object} clip клип маълумоти.
 * @return {boolean}
 */
function isFeedEligible(clip) {
  return isFeedPlayable(clip) && !require('./tv_clip_limits').feedHeld(clip);
}

// ─────────────────────────────────────────────────────────────────────
// ЭГА ВИЗИТКАСИ ЛЕНТАДА (эга 2026-12-15 «қил»).
//
// МУАММО: лента CDN'дан келгач, илова ҲАР томошабинда ҳар клип эгаси учун
// `tv_public_profiles/{эга}` (исм + расм) ва исм бўлмаса `tv_shops/{эга}` (дўкон
// номи) ни ўқирди (`tv_owner_name.dart` → `fetchCards`) — бир хил эгалар қайта-қайта.
// ЕЧИМ: builder ҚАЙТА ҚУРИШДА ҳар эгани бир марта ўқиб, клип объектига фақат
// ОММАВИЙ, кўрсатиладиган майдонларни қўяди ([FEED_OWNER_FIELDS]):
//   ownerPublicName — `tv_public_profiles.name` (четдаги бўшлиқсиз; профил йўқ /
//                     исм бўш — ''). Калит БОР = «сервер шу эгани ўқиди»;
//   ownerShopName   — ФАҚАТ профил исми бўш бўлса: `tv_shops.name` ('' — дўкон йўқ);
//   ownerPhotoUrl   — `tv_public_profiles.photoUrl` (бўш бўлса ёзилмайди).
// Иккала коллекция rules'да `allow read: if true` — янги нарса очилмайди. Профилнинг
// бошқа майдонлари (followerCount, totalViewCount, deletedViewCount …) ЁЗИЛМАЙДИ.
// Исм «ёлғонми» (`@nick`, «Фойдаланувчи») — бу қоида ЯГОНА жойда, иловада
// (`tvOwnerDisplayName`); сервер хом қийматни беради. Шунинг учун профил исми бўш
// бўлмасаю илова уни рад этса (камдан-кам) — `ownerShopName` йўқ ва илова аввалгидек
// ўзи ўқийди. Истисно — PII: телефонга ўхшаган исм (7+ рақам) лентага ЁЗИЛМАЙДИ, бўш
// ҳисобланади ([feedOwnerName]); илова ҳам уни рад этиб дўкон номини оларди — натижа айни.
// JSON `v1` қолади: майдонлар қўшимча, эски илова уларни эътиборсиз
// қолдиради (`TvClip.fromMap` фақат `ownerPhotoUrl`ни олади — гидрация натижаси айни).
// ─────────────────────────────────────────────────────────────────────

/** Эга профилидан (клип ҳужжатидан ЭМАС) лентага қўшиладиган майдонлар. */
const FEED_OWNER_FIELDS = Object.freeze(['ownerPublicName', 'ownerShopName', 'ownerPhotoUrl']);

/** Эга ҳужжатларини битта `getAll`да шунчадан ўқиш. */
const FEED_OWNER_READ_CHUNK = 100;

/**
 * Эга ҳужжати id'си: `index.js` → `canonicalUid` ва иловадаги `canonicalPhoneId` жуфти
 * (рақамлар; 9 хонали бўлса `998` қўшилади).
 * @param {*} ownerPhone клипдаги `ownerPhone`.
 * @return {string} id ёки '' (эга йўқ).
 */
function feedOwnerId(ownerPhone) {
  const d = String(ownerPhone || '').replace(/\D/g, '');
  return d.length === 9 ? `998${d}` : d;
}

/**
 * @param {*} v
 * @return {string} сатр бўлса — четдаги бўшлиқсиз, акс ҳолда ''.
 */
function feedOwnerText(v) {
  return typeof v === 'string' ? v.trim() : '';
}

/**
 * Лентага ёзиладиган исм. PII (эга 2026-12-15): телефонга ўхшагани (`+`, бўшлиқ, `-`, қавссиз 7+ рақам —
 * иловадаги `tvOwnerDisplayName` билан бир хил белги) — ''; илова уни барибир кўрсатмасди.
 * @param {*} v профил/дўкон исми.
 * @return {string}
 */
function feedOwnerName(v) {
  const s = feedOwnerText(v);
  return /^\d{7,}$/.test(s.replace(/[\s+\-()]/g, '')) ? '' : s;
}

/**
 * Профил исми бўшми — у ҳолда дўкон номи ҳам ўқилади (иловадаги `fetchCards` каби).
 * @param {object|null} profile `tv_public_profiles` маълумоти (`null` — ҳужжат йўқ).
 * @return {boolean}
 */
function feedOwnerNeedsShop(profile) {
  return feedOwnerName((profile || {}).name) === '';
}

/**
 * Эга визиткаси — фақат [FEED_OWNER_FIELDS].
 * @param {object|null} profile `tv_public_profiles` маълумоти (`null` — ҳужжат йўқ).
 * @param {object|null} [shop] `tv_shops` маълумоти; фақат [feedOwnerNeedsShop] бўлса ҳисобга олинади.
 * @return {object}
 */
function feedOwnerCard(profile, shop) {
  const p = profile || {};
  const card = {ownerPublicName: feedOwnerName(p.name)};
  if (card.ownerPublicName === '') card.ownerShopName = feedOwnerName((shop || {}).name);
  const photo = feedOwnerText(p.photoUrl);
  if (photo) card.ownerPhotoUrl = photo;
  return card;
}

/**
 * Клиплар эгалари — ҳар бири бир марта.
 * @param {Array<object>} clips лента JSON объектлари.
 * @return {Set<string>} эга id'лари.
 */
function feedOwnerIdsOf(clips) {
  const out = new Set();
  for (const c of clips || []) {
    const id = feedOwnerId((c || {}).ownerPhone);
    if (id) out.add(id);
  }
  return out;
}

/**
 * Клипга эга визиткасини қўяди. Визитка йўқ (ўқилмаган) бўлса — клип ўзгаришсиз,
 * илова эгани ўзи ўқийди.
 * @param {object} clip лента JSON объекти.
 * @param {Map<string, object>} cards эга id → [feedOwnerCard].
 * @return {object} янги объект ёки ўша клип.
 */
function withFeedOwner(clip, cards) {
  const card = cards && cards.get(feedOwnerId((clip || {}).ownerPhone));
  return card ? {...clip, ...card} : clip;
}

// ─────────────────────────────────────────────────────────────────────
// ТЕЛЕФОНСИЗ ЛЕНТА `v2` (эга 2026-12-15 «ҳа, қил»: оммавий AVAGram лентасида телефон рақами бўлмасин).
//
// МУАММО (коддан ва жонли `feed/v1` JSON'идан текширилди, 2026-12-15): ҳар клипда `ownerPhone`;
// `videoUrl`/`posterUrl` — Firebase Storage'даги `tv_clips/<телефон>/…` йўли (рақам URL ичида), эга расми —
// `tv_profile/<телефон>/…`. JSON CDN'да ОЧИҚ (кирмасдан ҳам): туман сотувчилари рақами бир файлда.
// ЕЧИМ: `v2` клипи `v1` клип объектидан ясалади ([clipToFeedJsonV2]):
//   • `ownerPhone` ЙЎҚ; ўрнига `ownerUid` — эганинг Firebase Auth uid'и (тасодифий, телефон эмас; мавжуд id,
//     янги махфий калит керак эмас). Илова «ўз клипи»ни `currentUser.uid` билан солиштиради; қўнғироқ, канал,
//     маҳсулот учун телефонни БОСИЛГАНДА `tv_clips/{id}` ҳужжатидан олади (мавжуд йўл: rules `allow read: if true`).
//   • URL: йўл/сўровида телефонга ўхшаган бўлак ([isPhonePathMediaUrl]) ёки эга рақами ([textHasOwnerPhone]) бор
//     URL ёзилмайди. Хом `videoUrl` HLS/вариант бор бўлса керак эмас (илова тартиби: HLS → вариант → хом).
//     Эски клипларнинг `posterUrl`/`ownerPhotoUrl` и кўчирилгунча тушади (`tools/migrate_tv_media_phone_free.js`).
//   • Ижро манбаи қолмаган ТАЙЁР клип (HLS, вариант, телефонсиз хом файл — ҳеч бири йўқ) `v2`га тушмайди.
//   • `ownerName`/визитка исмида телефон бўлса — ёзилмайди.
// `title` — эга ўзи ёзган матн, тегилмайди (эга қарори керак — ҳисобот, PROPOSED).
// ─────────────────────────────────────────────────────────────────────

/** Йўл/сўров бўлаги телефонга ўхшайди: 9–15 рақам (бошида `+` бўлиши мумкин). */
const PHONE_SEGMENT_RE = /^\+?\d{9,15}$/;

/** Firebase Auth uid (тасодифий): ҳарф/рақам/`_`/`-`, 128 гача. */
const OWNER_UID_RE = /^[A-Za-z0-9_-]{1,128}$/;

/**
 * URL'нинг (декодланган) йўл/сўров бўлакларидан бирортаси телефонга ўхшайдими. Firebase Storage URL'и
 * `…/o/tv_clips%2F998901234567%2Fx.mp4?…` декоддан кейин `…/o/tv_clips/998901234567/x.mp4?…`.
 * Декодлаб бўлмаса — ҳа (хавфсиз томон).
 * @param {*} url
 * @return {boolean}
 */
function isPhonePathMediaUrl(url) {
  let s;
  try {
    s = decodeURIComponent(String(url == null ? '' : url));
  } catch (_) {
    return true;
  }
  return s.split(/[/?&=#]/).some((seg) => PHONE_SEGMENT_RE.test(seg));
}

/**
 * @param {*} ownerPhone
 * @return {string} эга рақамининг охирги 9 рақами (миллий қисм); 9 тадан кам бўлса ''.
 */
function ownerNationalDigits(ownerPhone) {
  const d = String(ownerPhone == null ? '' : ownerPhone).replace(/\D/g, '');
  return d.length >= 9 ? d.slice(-9) : '';
}

/**
 * Матндаги (URL бўлса — декоддан кейин ҳам) 9+ рақамли кетма-кетликлардан бирортаси эга рақамини ўз ичига оладими.
 * @param {*} text
 * @param {*} ownerPhone
 * @return {boolean}
 */
function textHasOwnerPhone(text, ownerPhone) {
  const n = ownerNationalDigits(ownerPhone);
  if (!n) return false;
  const raw = String(text == null ? '' : text);
  let dec = raw;
  try {
    dec = decodeURIComponent(raw);
  } catch (_) {
    // хом матн текширилади
  }
  return [raw, dec].some((s) => (s.match(/\d{9,}/g) || []).some((run) => run.includes(n)));
}

/**
 * JSON қийматидаги барча сатр/сонларни кезиб, [phones] дан бирортасининг рақами учраган жойлар (`clips.0.posterUrl`
 * каби йўллар). Бўш рўйхат — тоза. Тестлар учун (лентанинг ўзи [clipToFeedJsonV2] билан тузилади).
 * @param {*} value
 * @param {Iterable<string>} phones
 * @return {string[]}
 */
function feedJsonPhoneLeaks(value, phones) {
  const list = [...(phones || [])].filter((p) => ownerNationalDigits(p));
  const out = [];
  const walk = (v, path) => {
    if (v === null || v === undefined) return;
    if (typeof v === 'string' || typeof v === 'number') {
      if (list.some((p) => textHasOwnerPhone(String(v), p))) out.push(path || '$');
      return;
    }
    if (Array.isArray(v)) {
      v.forEach((x, i) => walk(x, path ? `${path}.${i}` : String(i)));
      return;
    }
    if (typeof v === 'object') {
      for (const [k, x] of Object.entries(v)) {
        if (list.some((p) => textHasOwnerPhone(k, p))) out.push(path ? `${path}.${k}` : k);
        walk(x, path ? `${path}.${k}` : k);
      }
    }
  };
  walk(value, '');
  return out;
}

/**
 * `v1` лента клипидан (визиткаси қўйилган, [withFeedOwner]) телефонсиз `v2` клипи. `null` — `v2`га тушмайди
 * (ижро манбаи телефонли URL'дан бошқа йўқ ТАЙЁР клип).
 * @param {object} clip `v1` клип объекти.
 * @param {string} [ownerUid] эганинг Firebase Auth uid'и (топилмаса — ёзилмайди).
 * @return {object|null}
 */
function clipToFeedJsonV2(clip, ownerUid) {
  const c = clip || {};
  const phone = c.ownerPhone;
  const bad = (u) => typeof u !== 'string' || u.trim() === '' ||
    isPhonePathMediaUrl(u) || textHasOwnerPhone(u, phone);
  const out = {};
  for (const [k, v] of Object.entries(c)) {
    if (k !== 'ownerPhone') out[k] = v;
  }
  const uid = typeof ownerUid === 'string' ? ownerUid.trim() : '';
  if (OWNER_UID_RE.test(uid) && !PHONE_SEGMENT_RE.test(uid) && !textHasOwnerPhone(uid, phone)) {
    out.ownerUid = uid;
  }
  const variants = {};
  const raw = c.videoVariants && typeof c.videoVariants === 'object' ? c.videoVariants : {};
  for (const [q, u] of Object.entries(raw)) {
    if (!bad(u)) variants[q] = u;
  }
  if (Object.keys(variants).length > 0) out.videoVariants = variants;
  else delete out.videoVariants;
  if ('hlsUrl' in out && bad(out.hlsUrl)) delete out.hlsUrl;
  const hasStream = !!out.hlsUrl || Object.keys(variants).length > 0;
  if ('videoUrl' in out && (hasStream || bad(out.videoUrl))) delete out.videoUrl;
  for (const k of ['posterUrl', 'ownerPhotoUrl']) {
    if (k in out && bad(out[k])) delete out[k];
  }
  if ('ownerName' in out) {
    const n = feedOwnerName(out.ownerName);
    if (n === '' || textHasOwnerPhone(n, phone)) delete out.ownerName;
  }
  for (const k of ['ownerPublicName', 'ownerShopName']) {
    if (k in out && textHasOwnerPhone(out[k], phone)) out[k] = '';
  }
  const pending = ['processing', 'uploading'].includes(String(out.processingStatus || ''));
  if (!hasStream && !out.videoUrl && !pending) return null;
  return out;
}

/**
 * Клипларни саҳифаларга бўлади.
 * @param {Array} clips тартибланган клиплар (JSON шаклида).
 * @param {object} meta `{districtId, tab, builtAtMs, version?}` (`version` берилмаса — `v1`).
 * @param {number} perPage саҳифа ҳажми.
 * @return {Array<object>} ҳар бири ёзиладиган саҳифа объекти.
 */
function buildFeedPages(clips, meta, perPage = FEED_PAGE_SIZE) {
  const list = clips.slice(0, FEED_MAX_CLIPS);
  const pages = Math.max(1, Math.ceil(list.length / perPage));
  const out = [];
  for (let i = 0; i < pages; i++) {
    out.push({
      v: meta.version || FEED_VERSION,
      districtId: meta.districtId,
      tab: meta.tab,
      page: i + 1,
      pages,
      total: list.length,
      builtAtMs: meta.builtAtMs,
      clips: list.slice(i * perPage, (i + 1) * perPage),
    });
  }
  return out;
}

// ─────────────────────────────────────────────────────────────────────
// ЎЗГАРИШ ИМЗОСИ ВА САҲИФА ХЕШИ (1-тўлқин, эга 2026-12-14).
//
// МУАММО (ўлчов 2026-12-14): builder ҳар 5 дақиқада БАРЧА фаол клипларни
// (~230) ўқиб, 33 саҳифани R2'га қайта ёзарди — ҳеч нарса ўзгармаган бўлса
// ҳам. Бу кунига ≈66.5k read (барча read'ларнинг 75–80 %).
//
// ЛЕНТА JSON'ИГА ТАЪСИР ҚИЛАДИГАН КИРИШЛАР (коддан текширилди):
//   1. `tv_clips` (`status == 'active'`): FEED_FIELDS + `createdAt`,
//      `activatedAt` (тартиб/таб), `linkKind`/`feedApproval`
//      ([isFeedEligible]), `processingStatus`, `districtId`, `category`.
//      → ҳар ўзгариш `onTvClipSocialPublish` (onWrite) орқали
//      `server_config/tv_feed_dirty` белгисини оширади ([feedClipChangeRelevant]).
//   2. `tv_clip_stats` дельталари (кўриш/лайк/изоҳ) — триггерсиз коллекция,
//      кунда йиғилади; имзоси [feedStatsSignature]. A2-03 (эга 2026-12-19): фақат таъсир қила оладиган
//      юришда ўқилади — 60 дақиқа ўтгач ёки қайта қуришда ([decideFeedRunWithoutStats]); skip = 2 read.
//   3. ВАҚТ: ягона чегара — янги товар/хизматнинг 24 соатлик ойнаси
//      ([isFreshNonNews]: `news` → `all` га ўтади). Кейинги чегара
//      [nextFeedBoundaryMs]. Янгилик/реклама муддати тугаши эса ҳужжат
//      `status`ини ўзгартиради (`expireTvContent`) → 1-банд.
//   4. ЭГА ВИЗИТКАСИ (`tv_public_profiles`, `tv_shops`; эга 2026-12-15): триггер ЙЎҚ —
//      белги оширилмайди. Ҳар қайта қуришда (ҳар қандай сабаб) эгалар ўқилади, ўзгарган
//      исм/расм саҳифа хешини ўзгартиради; энг кечи — кунлик тўлиқ қуришда
//      (Тошкент 04:00, эга 2026-12-19). Skip/штамп юришида ўқилмайди.
//   `builtAtMs` — фақат метадата (клиент 6 соатдан эски саҳифани ташлайди),
//   хешга КИРМАЙДИ; уни янги тутиш учун ҳар [FEED_STAMP_EVERY_MS] да барча
//   саҳифалар R2'дан ўқилиб, фақат `builtAtMs` янгиланиб қайта ёзилади (штамп,
//   Firestore'сиз) ёки шу пайтдаги қайта қуришда мажбуран ёзилади.
// ─────────────────────────────────────────────────────────────────────

const HOUR_MS = 60 * 60 * 1000;
const DAY_MS = 24 * HOUR_MS;

/**
 * Эга 2026-12-19 («кўчир, бу мени талабим»): ТЎЛИҚ қайта қуриш (барча клиплар + stats + эгалар, барча
 * саҳифалар, R2 рўйхати) кунига БИР марта, Тошкент вақти билан шу соатда. Аввалги эга 2026-12-14 қоидаси
 * (1 соат + ҳар 1000 клипга 120 дақ, кўпи билан 5 соат) БЕКОР. 03:30 да `reconcileTvProfileViews` stats'ни
 * клипларга йиғади — 04:00 даги тўлиқ қуриш йиғилган сонлар билан.
 */
const FEED_DAILY_FULL_HOUR = 4;

/** Asia/Tashkent = UTC+5 (ёзги вақт йўқ). */
const FEED_TZ_OFFSET_MS = 5 * HOUR_MS;

/**
 * Илова (APK ≤ 151, `tv_feed_cdn.dart` `maxAge`) шундан эски `builtAtMs`ли саҳифани ташлайди ва Firestore'га
 * қайтади. Ўзгармас — илова билан бир хил бўлиши керак.
 */
const FEED_CLIENT_MAX_AGE_MS = 6 * HOUR_MS;

/**
 * Штамп оралиғи (эга 2026-12-19: тўлиқ қуришлар орасида ≤ 5 соатда): барча саҳифаларнинг `builtAtMs`и
 * Firestore'сиз янгиланади. 4 соат — R2 хатосида 2 соат захира (24 та 5 дақиқалик уриниш) [FEED_CLIENT_MAX_AGE_MS]
 * гача.
 */
const FEED_STAMP_EVERY_MS = 4 * HOUR_MS;

/**
 * Эга 2026-12-14 «60 дақиқа»: фақат статистика (кўриш/лайк/изоҳ сонлари) ўзгарса, лента охирги қуришдан
 * камида шунча ўтгач қайта қурилади. Тартибга таъсир қилмайди — фақат кўрсатиладиган сонлар кечикади.
 * Эга 2026-12-19: ҳозирча 60 дақиқа қолади (кунлик қилиш — алоҳида қарор). КУНЛИК қилиш учун ШУ қатор:
 * `= DAY_MS` — шунда сонлар кунлик тўлиқ қуришда (ёки клип ўзгарган қайта қуришда) янгиланади.
 */
const FEED_STATS_MIN_MS = 60 * 60 * 1000;

/**
 * Энг охирги кунлик тўлиқ қуриш лаҳзаси (Тошкент [FEED_DAILY_FULL_HOUR]:00), `nowMs` дан кеч эмас.
 * @param {number} nowMs вақт.
 * @return {number} мс (UTC epoch).
 */
function feedDailyFullBoundaryMs(nowMs) {
  const local = nowMs + FEED_TZ_OFFSET_MS;
  let b = Math.floor(local / DAY_MS) * DAY_MS + FEED_DAILY_FULL_HOUR * HOUR_MS - FEED_TZ_OFFSET_MS;
  if (b > nowMs) b -= DAY_MS;
  return b;
}

/**
 * Кунлик тўлиқ қуриш вақти келдими: охирги тўлиқ қуриш энг сўнгги 04:00 дан олдин (ёки йўқ/келажакда — бузуқ).
 * [fullEveryMs] — ФАҚАТ тестлар учун: берилса, ёшга қараб (аввалги каби).
 * @param {object} meta мета.
 * @param {number} nowMs вақт.
 * @param {number} [fullEveryMs] тест учун.
 * @return {{due: boolean, reason: string}}
 */
function feedFullDue(meta, nowMs, fullEveryMs) {
  const last = Number((meta || {}).lastFullAtMs) || 0;
  if (Number.isFinite(fullEveryMs) && fullEveryMs > 0) {
    const age = nowMs - last;
    return {due: !(age >= 0 && age < fullEveryMs), reason: 'safety_interval'};
  }
  if (last > nowMs) return {due: true, reason: 'safety_interval'};
  return {due: last < feedDailyFullBoundaryMs(nowMs), reason: 'daily_full'};
}

/**
 * Штамп вақти келдими: барча саҳифалар охирги марта ёзилганидан (`lastStampAtMs`; эски метада — `lastFullAtMs`)
 * [stampEveryMs] ўтган ёки вақт бузуқ. Инвариант: ҳар саҳифанинг `builtAtMs`и ≥ `lastStampAtMs`.
 * @param {object} meta мета.
 * @param {number} nowMs вақт.
 * @param {number} [stampEveryMs] берилмаса — [FEED_STAMP_EVERY_MS].
 * @return {boolean}
 */
function feedStampDue(meta, nowMs, stampEveryMs) {
  const m = meta || {};
  const every = Number.isFinite(stampEveryMs) && stampEveryMs > 0 ? stampEveryMs : FEED_STAMP_EVERY_MS;
  const last = Number(m.lastStampAtMs) || Number(m.lastFullAtMs) || 0;
  const since = nowMs - last;
  return !(since >= 0 && since < every);
}

/**
 * `server_config/tv_feed_meta` схемаси версияси (бошқача бўлса — тўлиқ қуриш).
 * 2 (эга 2026-12-15): `pages`да `v2` калитлари ҳам — deploy'дан кейинги биринчи юриш тўлиқ қуради ва `v2`ни
 * дарҳол ёзади (акс ҳолда ўзгариш бўлмаса навбатдаги тўлиқ қуришгача кутарди).
 * Кунлик тўлиқ қуриш + штамп (эга 2026-12-19) версияни ОШИРМАЙДИ: янги `lastStampAtMs` йўқ бўлса — `lastFullAtMs`.
 */
const FEED_META_VERSION = 2;

/** R2'га параллел ёзишлар сони. */
const FEED_PUT_CONCURRENCY = 6;

/**
 * Клип ҳужжатидаги лентага ТАЪСИР ҚИЛМАЙДИГАН майдонлар: фақат булар
 * ўзгарса белги ёзилмайди. Қолган ҲАР ҚАНДАЙ майдон (номаълум янгиси ҳам)
 * — ўзгариш деб ҳисобланади (хавфсиз томон).
 *   playbackStats — эски иловалар намунаси (FEED_FIELDS'да йўқ);
 *   socialPost / socialPostedAt / socialRetryAt — ижтимоий жойлаш ҳолати.
 */
const FEED_IRRELEVANT_KEYS = Object.freeze([
  'playbackStats', 'socialPost', 'socialPostedAt', 'socialRetryAt',
  // Махфийлик 2-қисм (эга 2026-12-15): `ownerUid` муҳри/backfill'и лентага кирмайди (v2 uid'ни Auth'дан олади) —
  // қайта қуриш белгиси бекорга ёзилмасин.
  'ownerUid',
]);

/**
 * @param {string} s матн.
 * @return {string} қисқа sha256 (20 hex = 80 бит).
 */
function shortHash(s) {
  return crypto.createHash('sha256').update(s).digest('hex').slice(0, 20);
}

/**
 * Икки қиймат бир хилми (Timestamp, map, массив ҳам). Сериализация
 * хатосида — «фарқли» (хавфсиз томон: белги ёзилади).
 * @param {*} a
 * @param {*} b
 * @return {boolean}
 */
function sameFeedValue(a, b) {
  try {
    return stableStringify(a) === stableStringify(b);
  } catch (_) {
    return false;
  }
}

/**
 * Клип ёзуви лентага таъсир қиладими (белги ёзиш керакми).
 * Олдин ҳам, кейин ҳам `active` эмас → йўқ (builder фақат фаолларни
 * ўқийди). Лентага кирди/чиқди (яратилди/ўчирилди ҳам) → ҳа. Иккаласи
 * `active` → [FEED_IRRELEVANT_KEYS] дан бошқа бирор майдон ўзгарган бўлса.
 * @param {object|null} before олдинги маълумот (`null` — ҳужжат йўқ эди).
 * @param {object|null} after кейинги маълумот (`null` — ўчирилди).
 * @return {boolean}
 */
function feedClipChangeRelevant(before, after) {
  const was = !!before && before.status === 'active';
  const is = !!after && after.status === 'active';
  if (!was && !is) return false;
  if (was !== is) return true;
  const keys = new Set([...Object.keys(before), ...Object.keys(after)]);
  for (const k of keys) {
    if (FEED_IRRELEVANT_KEYS.includes(k)) continue;
    if (!sameFeedValue(before[k], after[k])) return true;
  }
  return false;
}

/**
 * @param {*} v
 * @return {number} бутун сон; сон бўлмаса 0 (`tv_clip_stats.js` билан бир хил).
 */
function intOf(v) {
  const n = Math.trunc(Number(v));
  return Number.isFinite(n) ? n : 0;
}

/**
 * `tv_clip_stats` харитасининг имзоси (фақат лентага тушадиган сонлар).
 * @param {Map<string, object>} statsById clipId → stats.
 * @return {string} хеш.
 */
function feedStatsSignature(statsById) {
  const rows = [];
  for (const [id, s] of (statsById || new Map())) {
    const d = s || {};
    rows.push([String(id), intOf(d.viewCount), intOf(d.likeCount),
      intOf(d.commentCount)]);
  }
  rows.sort((a, b) => (a[0] < b[0] ? -1 : (a[0] > b[0] ? 1 : 0)));
  return shortHash(JSON.stringify(rows));
}

/**
 * Саҳифа мазмунининг хеши — `builtAtMs`СИЗ (у ҳар юришда ўзгаради).
 * @param {object} page [buildFeedPages] саҳифаси.
 * @return {string} хеш.
 */
function feedPageHash(page) {
  const rest = {...(page || {})};
  delete rest.builtAtMs;
  return shortHash(stableStringify(rest));
}

/**
 * Кейинги вақт чегараси: ҳовуздаги янги товар/хизматнинг 24 соати
 * тугайдиган энг яқин лаҳза (шунда клип `news` дан `all` га ўтади).
 * @param {Array<{id: string, data: object}>} items ҳовузга тушган клиплар.
 * @param {number} nowMs қурилиш вақти.
 * @return {number|null} мс ёки `null` (чегара йўқ).
 */
function nextFeedBoundaryMs(items, nowMs) {
  let next = null;
  for (const x of items || []) {
    const d = (x && x.data) || {};
    if (!isFreshNonNews(d, nowMs)) continue;
    const at = clipActivatedMs(d);
    if (at === null) continue;
    const b = at + TV_NEWS_WINDOW_MS;
    if (b > nowMs && (next === null || b < next)) next = b;
  }
  return next;
}

/**
 * Эганинг «60 дақиқа» қоидаси (эга 2026-12-14, [FEED_STATS_MIN_MS]) шу юришда ишлай оладими: охирги қуришдан
 * ВА охирги статистика текширувидан (`statsCheckedAtMs`, A2-03) [statsMinMs] ўтган (вақт бузуқ — хавфсиз томон:
 * ҳа). `false` бўлса `tv_clip_stats` имзоси қарорга ТАЪСИР ҚИЛМАЙДИ. [decideFeedRun] ва
 * [decideFeedRunWithoutStats] учун ЯГОНА шарт (7-банд).
 *
 * `statsCheckedAtMs` (A2-03, эга 2026-12-19): статистика ўқилиб, ўзгармаган бўлса builder шу вақтни ёзади —
 * аввал бундай ҳолатда кейинги ҲАР 5 дақиқалик юриш бутун коллекцияни қайта ўқирди (тунда, тинч пайтда ҳам).
 * Энди статистика соатига кўпи билан бир марта ўқилади; сон кечикиши аввалгидек ≤ 60 дақиқа (+1 тик).
 * Қайта қуришда мета бутун ёзилади — бу майдон тушиб қолади (`lastBuildAtMs` унинг ўрнини босади).
 * @param {object|null} meta `server_config/tv_feed_meta`.
 * @param {number} nowMs юриш вақти.
 * @param {number} [statsMinMs] берилмаса — [FEED_STATS_MIN_MS].
 * @return {boolean}
 */
function feedStatsDue(meta, nowMs, statsMinMs) {
  const m = meta || {};
  const minMs = Number.isFinite(statsMinMs) ? statsMinMs : FEED_STATS_MIN_MS;
  const since = (v) => nowMs - (Number(v) || 0);
  const ok = (d) => d >= 0 && d < minMs;
  const build = since(m.lastBuildAtMs);
  if (!ok(build)) {
    // Охирги қуришдан 60 дақ ўтган: охирги текширув ҳам 60 дақиқадан эски бўлса (ёки йўқ/бузуқ) — вақти келди.
    return m.statsCheckedAtMs === undefined || m.statsCheckedAtMs === null || !ok(since(m.statsCheckedAtMs));
  }
  return false;
}

/**
 * A2-03 (эга 2026-12-19 «розиман тузат»): `tv_clip_stats`ни ЎҚИМАСДАН қарор чиқариб бўладими.
 * Аввал ҳар 5 дақиқалик юриш «ўтказаман» қароридан ОЛДИН бутун `tv_clip_stats`ни ўқирди, ваҳоланки 60 дақиқа
 * ичида статистика қарорга таъсир қилмайди ([feedStatsDue] — йўқ). Шу ҳолатда мета имзоси билан чиқарилган
 * қарор ҳақиқий имзо билан чиқариладиганидан фарқ қилмайди → `skip` ёки `stamp` бўлса — шу қарор қайтади
 * (статистика ўқилмайди; штамп Firestore'дан фақат белги + мета). Акс ҳолда `null`: статистика ўқилади —
 * қайта қуришда сонлар учун ёки имзони солиштириш учун (хулқ айни).
 * @param {{meta: object|null, marker: string|null, nowMs: number,
 *   fullEveryMs?: number, statsMinMs?: number, stampEveryMs?: number}} o [decideFeedRun] кириши (`statsSig`сиз).
 * @return {{action: string, reason: string}|null}
 */
function decideFeedRunWithoutStats(o) {
  const meta = o.meta || null;
  if (!meta || meta.v !== FEED_META_VERSION) return null;
  if (feedStatsDue(meta, o.nowMs, o.statsMinMs)) return null;
  const d = decideFeedRun({...o, statsSig: meta.statsSig});
  return d.action === 'skip' || d.action === 'stamp' ? d : null;
}

/**
 * Шу юришда нима қилиш керак.
 *   full    — мета йўқ/эски версия ёки кунлик тўлиқ қуриш вақти келди ([feedFullDue], Тошкент 04:00, эга
 *             2026-12-19): барча клиплар ўқилади, барча саҳифалар ёзилади, R2 префикси рўйхатланиб эскилари
 *             ўчирилади;
 *   rebuild — белги ўзгарган, статистика ўзгарган ва охирги қуришдан
 *             [statsMinMs] ўтган, вақт чегараси ўтган ёки белги
 *             ҳужжати ҳали йўқ (триггер ҳали ёзмаган — ишонмаймиз):
 *             клиплар ўқилади, фақат хеши ўзгарган саҳифалар ёзилади;
 *             `stamp: true` — штамп вақти ҳам келган: БАРЧА саҳифалар ёзилади (алоҳида штамп керак эмас);
 *   stamp   — ўзгариш йўқ, лекин штамп вақти келди ([feedStampDue]): саҳифалар R2'дан ўқилиб, фақат
 *             `builtAtMs` янгиланиб қайта ёзилади (Firestore'дан клип/stats/эга ўқилмайди);
 *   skip    — ҳеч нарса ўзгармаган (ёки фақат статистика, [statsMinMs] ичида).
 * @param {{meta: object|null, marker: string|null, statsSig: string,
 *   nowMs: number, fullEveryMs?: number, statsMinMs?: number, stampEveryMs?: number}} o
 *   `fullEveryMs` — фақат тест учун ([feedFullDue]).
 * @return {{action: string, reason: string, stamp?: boolean}}
 */
function decideFeedRun(o) {
  const meta = o.meta || null;
  const nowMs = o.nowMs;
  if (!meta || meta.v !== FEED_META_VERSION) {
    return {action: 'full', reason: 'no_meta'};
  }
  const full = feedFullDue(meta, nowMs, o.fullEveryMs);
  if (full.due) return {action: 'full', reason: full.reason};
  const stamp = feedStampDue(meta, nowMs, o.stampEveryMs);
  if (o.marker === null || o.marker === undefined) {
    return {action: 'rebuild', reason: 'no_marker', stamp};
  }
  if (o.marker !== meta.marker) return {action: 'rebuild', reason: 'clips_changed', stamp};
  if (o.statsSig !== meta.statsSig && feedStatsDue(meta, nowMs, o.statsMinMs)) {
    return {action: 'rebuild', reason: 'stats_changed', stamp};
  }
  const nb = Number(meta.nextBoundaryMs);
  if (Number.isFinite(nb) && nb > 0 && nowMs >= nb) {
    return {action: 'rebuild', reason: 'time_boundary', stamp};
  }
  if (stamp) return {action: 'stamp', reason: 'stamp_due'};
  return {action: 'skip', reason: 'unchanged'};
}

/**
 * Қайси саҳифалар ёзилади/ўчирилади.
 * @param {Map<string, string>} next янги калит → хеш.
 * @param {object|null} prev олдинги ёзилганлари (мета `pages`: калит → хеш).
 * @param {{force?: boolean, existingKeys?: string[]|null}} [opts]
 *   `force` — ҳаммаси ёзилади; `existingKeys` — R2'даги мавжуд калитлар.
 * @return {{write: string[], unchanged: string[], remove: string[]}}
 */
function planFeedWrites(next, prev, opts) {
  const o = opts || {};
  const p = (prev && typeof prev === 'object') ? prev : {};
  const write = [];
  const unchanged = [];
  for (const [key, hash] of next) {
    if (o.force || p[key] !== hash) write.push(key);
    else unchanged.push(key);
  }
  // Бутун қуриш бўш бўлса (фаол клип умуман йўқ) — ҳеч нарса ўчирилмайди
  // (аввалги хулқ: бу ҳолатда R2'га тегилмасди).
  const remove = [];
  if (next.size > 0) {
    // Фақат builder версиялари префикси ичида (`v1`, `v2` — эга 2026-12-15); бошқа калитларга тегилмайди.
    const prefixes = FEED_VERSIONS.map((v) => `feed/${v}/`);
    const seen = new Set();
    for (const key of [...Object.keys(p), ...(o.existingKeys || [])]) {
      if (seen.has(key)) continue;
      seen.add(key);
      if (prefixes.some((x) => key.startsWith(x)) && !next.has(key)) remove.push(key);
    }
  }
  return {write, unchanged, remove};
}

module.exports = {
  FEED_VERSION,
  FEED_VERSION_V2,
  FEED_VERSIONS,
  isPhonePathMediaUrl,
  textHasOwnerPhone,
  feedJsonPhoneLeaks,
  clipToFeedJsonV2,
  FEED_PAGE_SIZE,
  FEED_MAX_CLIPS,
  FEED_TABS,
  FEED_FIELDS,
  FEED_OWNER_FIELDS,
  FEED_OWNER_READ_CHUNK,
  FEED_DAILY_FULL_HOUR,
  FEED_TZ_OFFSET_MS,
  FEED_CLIENT_MAX_AGE_MS,
  FEED_STAMP_EVERY_MS,
  FEED_STATS_MIN_MS,
  feedDailyFullBoundaryMs,
  feedFullDue,
  feedStampDue,
  FEED_META_VERSION,
  FEED_PUT_CONCURRENCY,
  FEED_IRRELEVANT_KEYS,
  feedPoolPrefix,
  feedPageKey,
  clipToFeedJson,
  feedOwnerId,
  feedOwnerName,
  feedOwnerNeedsShop,
  feedOwnerCard,
  feedOwnerIdsOf,
  withFeedOwner,
  clipMatchesTab,
  isFeedPlayable,
  isFeedEligible,
  buildFeedPages,
  clipsForFeedTab,
  feedClipChangeRelevant,
  feedStatsSignature,
  feedPageHash,
  nextFeedBoundaryMs,
  feedStatsDue,
  decideFeedRunWithoutStats,
  decideFeedRun,
  planFeedWrites,
};
