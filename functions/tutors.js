/**
 * «Ўқув марказлари ва репетиторлар» (эга қарорлари 2026-11-28).
 *
 * Оқим: бош саҳифа → фанлар → шу фан ўқитувчилари карточкалари → Telegram (ҳавола бўлмаса — қисқа маълумот,
 * «Telegram канали ҳали қўшилмаган» ва ихтиёрий телефон). Ўқитувчи кабинетида маълумотини ўзи киритади ва янгилайди.
 *
 * Эга қарорлари (2026-11-28): модуль дарҳол PUBLIC (ёқиш/ўчириш — админ «Ҳудудлар ва хизматлар», `tutors`);
 * Telegram эгалиги текширилмайди; шахсий профил/гуруҳ ҳаволаси ҳам мумкин, обуначилар сони фақат очиқ канал/гуруҳда
 * (Bot API, ҳар 15 кунда; олинмаса «0» кўрсатилмайди); бепул давр карточка БИРИНЧИ очилган кундан 3 календарь ой,
 * телефон рақамига БИР МАРТА; кейин ойига 25 000 сўм — тўлов қисми КЕЙИНГИ босқичда (бу ерда фақат майдонлар,
 * `tutor_config/main.billingEnforced` сукут false — яшириш ишламайди). Админ ФАҚАТ карточкани фаоллаштиради ёки
 * вақтинча яширади (`adminTutorSetState`, admin_audit); маълумотни таҳрирлаш/ўчириш/тартиблаш/фанлар рўйхати — ЙЎҚ.
 *
 * Коллекциялар (ёзиш ФАҚАТ CF — rules):
 *   tutor_profiles/{phone}   — тўлиқ маълумот + ҳолат + давр (эгаси ва админ ўқийди)
 *   tutor_cards/{phone}      — ОММАВИЙ проекция; фақат кўринадиган карточка учун мавжуд (ҳамма ўқийди). Сўров:
 *                              `listKeys array-contains-any [...]` (бир майдон — композит индекс керак эмас)
 *   tutor_contacts/{phone}   — ихтиёрий телефон (фақат кирган фойдаланувчи, карточка мавжуд бўлса; 40-банд)
 *   tutor_stats/{phone}      — {views, tgClicks, phoneClicks} (эгаси ва админ)
 *   tutor_stat_marks/{…}     — кунлик такрорсиз ҳисоб қулфи (ёпиқ)
 *   tutor_events/{auto}      — ўзгармас ҳодисалар (ёпиқ; PII қийматлари йўқ, фақат майдон номлари)
 *   tutor_config/main        — {billingEnforced, tgRefreshDays} (ёпиқ)
 *
 * Фанлар ва унвонлар рўйхати — шу файлда (ягона сервер манбаи); илова `lib/features/tutors/tutor_catalog.dart`
 * ўша ID'ларни кўрсатади (суғурта `VEHICLE_TYPES` каби). Пул — бутун сўм (8-банд). Логда телефон тўлиқ чиқмайди.
 */
'use strict';

const sellerTg = require('./seller_tg_channel');
const fnCaps = require('./function_caps'); // maxInstances чегаралари (эга 2026-12-06)
const { personKeyOf, dayKeyOf } = require('./family_links');

const MODULE = 'tutors';
const PROFILES = 'tutor_profiles';
const CARDS = 'tutor_cards';
const CONTACTS = 'tutor_contacts';
const STATS = 'tutor_stats';
const MARKS = 'tutor_stat_marks';
const EVENTS = 'tutor_events';
const CONFIG = 'tutor_config';
const CONFIG_DOC = 'main';
const ADMIN_AUDIT = 'admin_audit';
// Махфийлик S4 (эга 2026-12-15, docs/privacy2_contract.md §7): оммавий карточка ID'си телефон эмас — тасодифий
// `cardId` (профилда, бир марта). Эски APK (≤147) учун `tutor_cards/{телефон}` + `tutor_contacts/{телефон}` cutoff'гача
// ҳам ёзилади (dual); янги илова — `tutor_cards_v2/{cardId}` + `tutor_contacts_v2/{cardId}` (карточкада tutorId = cardId).
const CARDS_V2 = 'tutor_cards_v2';
const CONTACTS_V2 = 'tutor_contacts_v2';
const CARD_ID_RE = /^tc_[0-9a-f]{24}$/;
const newCardId = () => `tc_${require('crypto').randomBytes(12).toString('hex')}`;

/** Фанлар (эга рўйхати 2026-11-28 + «Абитуриентларни тайёрлаш»). Тартиб — илова кўрсатиш тартиби. */
const SUBJECTS = Object.freeze([
  'math', 'english', 'russian', 'native_lit', 'physics', 'chemistry',
  'biology', 'history', 'geography', 'informatics', 'abiturient',
]);
/** Илмий унвон/даража/тоифа (PROPOSED рўйхат, эга «қўшиламан» 2026-11-28): тайёр рўйхат, эркин матн эмас. */
const TITLES = Object.freeze([
  'higher_category', 'first_category', 'second_category', 'master', 'phd', 'dsc', 'docent', 'professor', 'intl_cert',
]);
const MAX_TITLES = 3;

/**
 * Фан бўйича сертификат/даража (эга 2026-11-29: «бўлса кирит», фақат карточкада кўрсатилади; фильтр йўқ).
 * Ҳар фанга энг кўпи битта: {subject, type, level}. Рўйхат — тайёр (эркин матн йўқ). AVA текширмайди — «ўқитувчи маълумоти».
 * Миллий сертификат даражалари (A+ … C) — Ўзбекистон миллий сертификат тизими (INFERRED: умумий маълумот, эга тасдиқлайди).
 */
const range = (from, to, step, fmt) => {
  const out = [];
  for (let v = from; v <= to + 1e-9; v += step) out.push(fmt(v));
  return Object.freeze(out);
};
const NATIONAL_LEVELS = Object.freeze(['A+', 'A', 'B+', 'B', 'C+', 'C']);
const CEFR_LEVELS = Object.freeze(['B1', 'B2', 'C1', 'C2']);
const CERTS = Object.freeze({
  english: Object.freeze({
    ielts: range(5, 9, 0.5, (v) => v.toFixed(1)),
    cefr: CEFR_LEVELS,
    toefl: range(40, 120, 1, (v) => String(v)),
  }),
  russian: Object.freeze({ torfl: Object.freeze(['1', '2', '3', '4']), cefr: CEFR_LEVELS }),
  math: Object.freeze({ national: NATIONAL_LEVELS }),
  native_lit: Object.freeze({ national: NATIONAL_LEVELS }),
  history: Object.freeze({ national: NATIONAL_LEVELS }),
  physics: Object.freeze({ national: NATIONAL_LEVELS }),
  chemistry: Object.freeze({ national: NATIONAL_LEVELS }),
  biology: Object.freeze({ national: NATIONAL_LEVELS }),
  geography: Object.freeze({ national: NATIONAL_LEVELS }),
});

/** Сертификатларни тозалаш (соф): фақат танланган фанлар, каталогдаги тур/даража, фанга битта, фан тартибида. */
function normalizeCertificates(raw, subjects) {
  const out = [];
  for (const c of Array.isArray(raw) ? raw : []) {
    if (!c || typeof c !== 'object') continue;
    const subject = String(c.subject || '');
    const type = String(c.type || '');
    const level = String(c.level == null ? '' : c.level);
    const types = CERTS[subject];
    if (!subjects.includes(subject) || !types || !types[type] || !types[type].includes(level)) continue;
    if (out.some((x) => x.subject === subject)) continue;
    out.push({ subject, type, level });
  }
  return out.sort((a, b) => subjects.indexOf(a.subject) - subjects.indexOf(b.subject));
}
const CENTER_KINDS = Object.freeze(['independent', 'center']);
/** Хизмат кўрсатиш кенглиги — ўқитувчи танлайди. */
const SCOPES = Object.freeze(['district', 'region', 'republic']);
const MODES = Object.freeze(['online', 'offline', 'both']);
/** Бир соатлик (60 дақиқа) дарс нархи; гуруҳ — бир ўқувчи учун. 0 = кўрсатилмаган. */
const PRICE_KEYS = Object.freeze(['individualOnline', 'individualOffline', 'groupOnline', 'groupOffline']);
const MIN_PRICE = 10000; // эга 2026-11-29: энг ками 10 000 сўм (хато киритишдан ҳимоя)
const MAX_PRICE = 10000000;
const FREE_MONTHS = 3; // эга 2026-11-28
const DEFAULT_TG_REFRESH_DAYS = 15; // эга таклифи, техник созлама
const TG_RETRY_MS = 24 * 3600000; // вақтинча хато — эртага қайта
const TG_SAVE_COOLDOWN_MS = 60000; // сақлашда Telegram'га тез-тез бормаслик
const TG_TIMEOUT_MS = 8000;
const REFRESH_BATCH = 200;
const STAT_KINDS = Object.freeze({ view: 'views', tg: 'tgClicks', phone: 'phoneClicks' });
const STATES = Object.freeze(['active', 'hidden']);
/**
 * Эганинг ўз ҳолати (`ownerState`, эга 2026-12-03): active | hidden (вақтинча яширди) | deleted (ўчирди — юмшоқ:
 * профил ҳужжати қолади, чунки бепул давр телефон рақамига БИР МАРТА). `adminState`дан алоҳида — эга админ
 * яширганини очолмайди. `deleted` профилни эга қайта сақласа (`tutorSaveProfile`) — қайта `active`.
 */
const OWNER_STATES = Object.freeze(['active', 'hidden']);
const ADMIN_ROLES = Object.freeze(['admin', 'superadmin']);
const DAY_MS = 86400000;
const TZ_OFFSET_MS = 5 * 3600000;
const GEO_RE = /^[a-z0-9_-]{2,40}$/;
const PHONE_RE = /^998\d{9}$/;
const INVITE_RE = /^[A-Za-z0-9_-]{8,64}$/;

const TEXT = Object.freeze({
  INVALID_REQUEST: ['Маълумот нотўғри.', "Ma'lumot notöğri.", 'Неверные данные.'],
  UNAUTHENTICATED: ['Ҳисобга киринг.', 'Hisobga kiring.', 'Войдите в аккаунт.'],
  PERMISSION_DENIED: ['Рухсат йўқ.', 'Ruxsat yöq.', 'Нет доступа.'],
  NAME_INVALID: ['Исми шарифни тўлиқ ёзинг.', 'Ismi şarifni töliq yozing.', 'Укажите полное имя.'],
  PHOTO_INVALID: ['Суратни қайта юкланг.', 'Suratni qayta yuklang.', 'Загрузите фото заново.'],
  SUBJECTS_REQUIRED: ['Камида битта фанни танланг.', 'Kamida bitta fanni tanlang.', 'Выберите хотя бы один предмет.'],
  CENTER_NAME_REQUIRED: ['Ўқув маркази номини ёзинг.', "Öquv markazi nomini yozing.", 'Укажите название учебного центра.'],
  AREA_REQUIRED: ['Ҳудудни танланг.', 'Hududni tanlang.', 'Выберите район.'],
  PRICE_REQUIRED: ['Камида битта дарс нархини киритинг.', 'Kamida bitta dars narxini kiriting.', 'Укажите хотя бы одну цену урока.'],
  PRICE_INVALID: ['Дарс нархи 10 000 дан 10 000 000 сўмгача бўлиши керак.', "Dars narxi 10 000 dan 10 000 000 sömgaça bölişi kerak.", 'Цена урока — от 10 000 до 10 000 000 сум.'],
  TELEGRAM_INVALID: ['Telegram ҳаволаси нотўғри. Масалан: t.me/kanal_nomi', "Telegram havolasi notöğri. Masalan: t.me/kanal_nomi", 'Неверная ссылка Telegram. Например: t.me/kanal_nomi'],
  PHONE_INVALID: ['Телефон рақами нотўғри.', "Telefon raqami notöğri.", 'Неверный номер телефона.'],
  TUTOR_NOT_FOUND: ['Ўқитувчи топилмади.', "Öqituvçi topilmadi.", 'Преподаватель не найден.'],
  REASON_REQUIRED: ['Сабабни ёзинг.', 'Sababni yozing.', 'Укажите причину.'],
});
function messagesOf(code) {
  const t = TEXT[code] || TEXT.INVALID_REQUEST;
  return { uz_Cyrl: t[0], uz_Latn: t[1], ru: t[2] };
}

// ══════════════════════ ТОЗА ФУНКЦИЯЛАР ══════════════════════

const isObj = (v) => v !== null && typeof v === 'object' && !Array.isArray(v);
const str = (v, max) => String(v == null ? '' : v).replace(/\s+/g, ' ').trim().slice(0, max);

/** 'YYYY-MM-DD' + n календарь ой (ой охири қисқа бўлса — охирги кун: 30.11 + 3 → 28.02/29.02). */
function addMonthsKey(key, n) {
  const [y, m, d] = String(key).split('-').map(Number);
  const total = (m - 1) + n;
  const ny = y + Math.floor(total / 12);
  const nm = ((total % 12) + 12) % 12;
  const last = new Date(Date.UTC(ny, nm + 1, 0)).getUTCDate();
  return `${ny}-${String(nm + 1).padStart(2, '0')}-${String(Math.min(d, last)).padStart(2, '0')}`;
}
/** Тошкент кунининг бошланиши (мс). */
function tashkentDayStartMs(key) {
  const [y, m, d] = String(key).split('-').map(Number);
  return Date.UTC(y, m - 1, d) - TZ_OFFSET_MS;
}
/**
 * Бепул давр: фаоллаштирилган Тошкент кунидан [months] календарь ой; тугаш санаси (ўша кун 00:00 — шу кундан пуллик).
 * 2026-11-28 → 2027-02-28 00:00 (Тошкент) гача бепул.
 */
function freePeriodOf(activatedMs, months = FREE_MONTHS) {
  const startKey = dayKeyOf(activatedMs);
  const endKey = addMonthsKey(startKey, months);
  return { startKey, endKey, freeUntilMs: tashkentDayStartMs(endKey) };
}

/**
 * Telegram ҳаволаси: `@name`, `name`, `t.me/name`, `https://t.me/name` → очиқ (канал/гуруҳ/шахсий профил);
 * `t.me/+КОД`, `t.me/joinchat/КОД` → ёпиқ таклиф ҳаволаси (обуначилар сони олинмайди).
 * Бўш → `{ empty: true }`; яроқсиз → `{ invalid: true }`.
 */
function parseTelegram(raw) {
  const s = String(raw == null ? '' : raw).trim();
  if (!s) return { empty: true };
  const bare = s.replace(/^https?:\/\//i, '').replace(/^(www\.)?(t|telegram)\.me\//i, '');
  const inv = /^(?:\+|joinchat\/)([^/?#\s]+)/i.exec(bare);
  if (inv) {
    return INVITE_RE.test(inv[1]) ? { kind: 'private', username: '', url: `https://t.me/+${inv[1]}` } : { invalid: true };
  }
  const p = sellerTg.parseChannelInput(s);
  if (p.private) return { invalid: true };
  if (!p.username) return { invalid: true };
  return { kind: 'public', username: p.username, url: `https://t.me/${p.username}` };
}

/** Телефон: '' (йўқ) | '998XXXXXXXXX' | null (яроқсиз). `+998 90 123-45-67`, `901234567` ҳам қабул. */
function normalizePhone(raw) {
  const d = String(raw == null ? '' : raw).replace(/\D/g, '');
  if (!d) return '';
  const p = d.length === 9 ? `998${d}` : d;
  return PHONE_RE.test(p) ? p : null;
}

/** Сурат — фақат ЎЗ Storage'имиздаги `profiles/{ўз рақами}/…` (storage.rules: эгаси ёзади, 8 МБ, image/*). */
function isOwnProfilePhoto(url, key, buckets) {
  let u;
  try {
    u = new URL(String(url));
  } catch (_) {
    return false;
  }
  if (u.protocol !== 'https:' || u.hostname !== 'firebasestorage.googleapis.com') return false;
  const m = /^\/v0\/b\/([^/]+)\/o\/(.+)$/.exec(u.pathname);
  if (!m) return false;
  if (buckets && buckets.length && !buckets.includes(m[1])) return false;
  let object;
  try {
    object = decodeURIComponent(m[2]);
  } catch (_) {
    return false;
  }
  const parts = object.split('/');
  return parts.length === 3 && parts[0] === 'profiles' && personKeyOf(parts[1]) === key && parts[2] !== '' && !parts[2].includes('..');
}

const offersOnline = (mode) => mode === 'online' || mode === 'both';
const offersOffline = (mode) => mode === 'offline' || mode === 'both';

/**
 * Профилни текшириш ва тозалаш. [key] — ўқитувчи рақами (998…), [buckets] — Storage bucket'лари.
 * Қайтаради: `{ ok: true, clean }` ёки `{ ok: false, code }` (биринчи хато; хабар — [messagesOf]).
 */
function normalizeProfile(input, { key, buckets } = {}) {
  const d = isObj(input) ? input : {};
  const fullName = str(d.fullName, 80);
  if (fullName.length < 3 || !/\p{L}/u.test(fullName)) return { ok: false, code: 'NAME_INVALID' };
  const photoUrl = String(d.photoUrl || '').trim();
  if (photoUrl && !isOwnProfilePhoto(photoUrl, key, buckets)) return { ok: false, code: 'PHOTO_INVALID' };

  const subjects = [];
  for (const s of Array.isArray(d.subjects) ? d.subjects : []) {
    if (SUBJECTS.includes(s) && !subjects.includes(s)) subjects.push(s);
  }
  if (!subjects.length) return { ok: false, code: 'SUBJECTS_REQUIRED' };
  subjects.sort((a, b) => SUBJECTS.indexOf(a) - SUBJECTS.indexOf(b));
  const titles = [];
  for (const t of Array.isArray(d.titles) ? d.titles : []) {
    if (TITLES.includes(t) && !titles.includes(t) && titles.length < MAX_TITLES) titles.push(t);
  }

  const centerKind = CENTER_KINDS.includes(d.centerKind) ? d.centerKind : null;
  if (!centerKind) return { ok: false, code: 'INVALID_REQUEST' };
  const centerName = centerKind === 'center' ? str(d.centerName, 80) : '';
  if (centerKind === 'center' && centerName.length < 2) return { ok: false, code: 'CENTER_NAME_REQUIRED' };

  const scope = SCOPES.includes(d.scope) ? d.scope : null;
  if (!scope) return { ok: false, code: 'INVALID_REQUEST' };
  const districtId = String(d.districtId || '').trim();
  if (!GEO_RE.test(districtId)) return { ok: false, code: 'AREA_REQUIRED' };
  const lessonMode = MODES.includes(d.lessonMode) ? d.lessonMode : null;
  if (!lessonMode) return { ok: false, code: 'INVALID_REQUEST' };

  const rawPrices = isObj(d.prices) ? d.prices : {};
  const prices = {};
  let any = false;
  for (const k of PRICE_KEYS) {
    const allowed = k.endsWith('Online') ? offersOnline(lessonMode) : offersOffline(lessonMode);
    const v = rawPrices[k];
    if (!allowed || v == null || v === 0 || v === '') { prices[k] = 0; continue; }
    if (!Number.isSafeInteger(v) || v < MIN_PRICE || v > MAX_PRICE) return { ok: false, code: 'PRICE_INVALID' };
    prices[k] = v;
    any = true;
  }
  if (!any) return { ok: false, code: 'PRICE_REQUIRED' };

  const tg = parseTelegram(d.telegram);
  if (tg.invalid) return { ok: false, code: 'TELEGRAM_INVALID' };
  const telegram = tg.empty ? null : { kind: tg.kind, username: tg.username, url: tg.url };
  const phone = normalizePhone(d.phone);
  if (phone === null) return { ok: false, code: 'PHONE_INVALID' };

  return {
    ok: true,
    clean: {
      fullName, photoUrl, subjects, titles, centerKind, centerName, scope, districtId, lessonMode, prices, telegram, phone,
      certificates: normalizeCertificates(d.certificates, subjects),
    },
  };
}

/** Энг паст мусбат нарх (саралаш учун) ёки 0. */
function minPriceOf(prices) {
  const vals = PRICE_KEYS.map((k) => (prices && prices[k]) || 0).filter((v) => v > 0);
  return vals.length ? Math.min(...vals) : 0;
}

/**
 * Қидирув калитлари (оммавий карточкада): ҳар фан учун
 *   `{fan}|all` — Республика бўйлаб кўриш; `{fan}|d:{туман}` / `{fan}|r:{вилоят}` / `{fan}|uz` — хизмат кенглиги;
 *   `{fan}|on` — онлайн дарс (бошқа ҳудудлардан ҳам топилади, эга 2026-11-28).
 * Фойдаланувчи сўрови: [queryKeysFor].
 */
function listKeysOf(p) {
  const out = [];
  for (const s of p.subjects || []) {
    out.push(`${s}|all`);
    if (p.scope === 'district') out.push(`${s}|d:${p.districtId}`);
    else if (p.scope === 'region' && p.regionId) out.push(`${s}|r:${p.regionId}`);
    else out.push(`${s}|uz`);
    if (offersOnline(p.lessonMode)) out.push(`${s}|on`);
  }
  return out;
}
/** Фойдаланувчи ҳудуди учун сўров калитлари (≤ 30 — array-contains-any чегараси). */
function queryKeysFor(subject, districtId, regionId) {
  const keys = [];
  if (districtId) keys.push(`${subject}|d:${districtId}`);
  if (regionId) keys.push(`${subject}|r:${regionId}`);
  keys.push(`${subject}|uz`, `${subject}|on`);
  return keys;
}

const toMs = (v) => {
  if (!v) return 0;
  if (typeof v.toMillis === 'function') return v.toMillis();
  if (typeof v === 'number') return v;
  return 0;
};

/**
 * Карточка кўринадими: админ яширмаган ВА (тўлов талаби ўчиқ ЁКИ бепул/пуллик давр тугамаган).
 * Тўлов талаби (`billingEnforced`) — кейинги босқич; ҳозир сукут false (эга 2026-11-28: тўлов кейин).
 */
function computeListed(profile, cfg, nowMs) {
  if (!profile || profile.adminState === 'hidden') return false;
  // Эганинг ўз танлови (эга 2026-12-03): `ownerState` hidden/deleted — кўринмайди; майдон йўқ (эски) = active.
  if (profile.ownerState === 'hidden' || profile.ownerState === 'deleted') return false;
  if (!(cfg && cfg.billingEnforced)) return true;
  return nowMs < Math.max(toMs(profile.freeUntil), toMs(profile.paidUntil));
}

/** Оммавий проекция (тўлов/давр/админ майдонлари ва телефон ЙЎҚ). */
function cardOf(id, p) {
  const tg = isObj(p.tg) ? p.tg : {};
  return {
    tutorId: id,
    fullName: p.fullName, photoUrl: p.photoUrl || '', subjects: p.subjects, titles: p.titles || [],
    certificates: Array.isArray(p.certificates) ? p.certificates : [],
    centerKind: p.centerKind, centerName: p.centerName || '', scope: p.scope, districtId: p.districtId,
    regionId: p.regionId || '', lessonMode: p.lessonMode, prices: p.prices, minPrice: minPriceOf(p.prices),
    telegram: p.telegram || null,
    tg: { subscribers: Number.isSafeInteger(tg.subscribers) ? tg.subscribers : null, checkedAt: tg.checkedAt || null },
    hasPhone: !!p.phone,
    listKeys: listKeysOf(p),
  };
}

/**
 * Telegram обуначилари (Bot API): `getChat` → тур; канал/гуруҳ бўлса `getChatMemberCount`.
 * Натижа: `{status:'ok', chatType, subscribers}` | `{status:'not_found'}` (шахсий профил ёки йўқ канал) |
 * `{status:'unavailable'}` (рўйхат ёпиқ) | `{status:'error'}` (вақтинча: 429/5xx/тармоқ — аввалги сон қолади).
 */
async function fetchTgStats(call, token, username) {
  if (!token) return { status: 'error', errorCode: 'TG_BOT_UNAVAILABLE' };
  const chatId = `@${username}`;
  const classify = (e) => {
    const code = (e && e.tgCode) || 0;
    if (code === 429 || code >= 500 || code === 0) return { status: 'error', errorCode: 'TG_TRY_LATER' };
    if (/chat not found|username_invalid|USERNAME_NOT_OCCUPIED/i.test(String(e && e.description))) return { status: 'not_found' };
    return { status: 'unavailable' };
  };
  let chat;
  try {
    chat = await call(token, 'getChat', { chat_id: chatId }, TG_TIMEOUT_MS);
  } catch (e) {
    return classify(e);
  }
  const chatType = String((chat && chat.type) || '');
  if (!['channel', 'supergroup', 'group'].includes(chatType)) return { status: 'not_found', chatType };
  try {
    const n = await call(token, 'getChatMemberCount', { chat_id: chatId }, TG_TIMEOUT_MS);
    if (!Number.isSafeInteger(n) || n < 0) return { status: 'unavailable', chatType };
    return { status: 'ok', chatType, subscribers: n };
  } catch (e) {
    return { ...classify(e), chatType };
  }
}

/**
 * Telegram натижасини профилнинг `tg` майдонига қўшиш (соф). Вақтинча хато — аввалги сон ва текширув вақти
 * ЎЗГАРМАЙДИ (эга: «Янгилаш вақтинча ишламаса, аввалги сон текширилган вақти билан қолади»).
 */
function mergeTg(prev, res, nowMs, refreshDays) {
  const p = isObj(prev) ? prev : {};
  const base = {
    subscribers: Number.isSafeInteger(p.subscribers) ? p.subscribers : null,
    checkedAtMs: toMs(p.checkedAt) || 0,
    chatType: p.chatType || '',
  };
  if (res.status === 'ok') {
    return { status: 'ok', chatType: res.chatType, subscribers: res.subscribers, checkedAtMs: nowMs, nextCheckMs: nowMs + refreshDays * DAY_MS };
  }
  if (res.status === 'error') {
    return { ...base, status: base.subscribers == null ? 'pending' : 'ok', nextCheckMs: nowMs + TG_RETRY_MS, errorCode: res.errorCode || 'TG_TRY_LATER' };
  }
  // not_found / unavailable — сон йўқ (канал эмас ёки рўйхат ёпиқ), кейинги текширув одатий оралиқда.
  return { status: res.status, chatType: res.chatType || '', subscribers: null, checkedAtMs: 0, nextCheckMs: nowMs + refreshDays * DAY_MS };
}

/**
 * Калит тартибига боғлиқ бўлмаган JSON (Firestore map калитларини алифбо тартибида қайтаради — оддий
 * `JSON.stringify` билан ҳар сақлашда «ўзгарди» чиқарди ва Telegram сони қайта-қайта тозаланарди).
 */
function stableJson(v) {
  if (Array.isArray(v)) return `[${v.map(stableJson).join(',')}]`;
  if (isObj(v)) return `{${Object.keys(v).sort().map((k) => `${JSON.stringify(k)}:${stableJson(v[k])}`).join(',')}}`;
  return JSON.stringify(v === undefined ? null : v);
}
const sameValue = (a, b) => stableJson(a) === stableJson(b);

/** Профил майдонларидан қайси бирлари ўзгарди (ҳодиса журнали учун — фақат номлар). */
function changedFields(prev, next) {
  const keys = ['fullName', 'photoUrl', 'subjects', 'titles', 'certificates', 'centerKind', 'centerName', 'scope', 'districtId', 'lessonMode', 'prices', 'telegram', 'phone'];
  return keys.filter((k) => !sameValue(prev ? prev[k] : undefined, next[k]));
}

// ══════════════════════ CALLABLE / SCHEDULER ══════════════════════

function attachTutors(exportsObj, deps) {
  const { functions, db, admin, callerPhone, canonicalUid, requireCallerRoles } = deps;
  const HttpsError = functions.https.HttpsError;
  const FV = admin.firestore.FieldValue;
  const TS = admin.firestore.Timestamp;
  const ts = () => FV.serverTimestamp();
  const now = () => (deps.nowMs ? deps.nowMs() : Date.now());
  const fail = (status, code, extra = {}) => new HttpsError(status, messagesOf(code).uz_Cyrl, { code, messages: messagesOf(code), ...extra });
  const log = (o) => console.log(JSON.stringify({ module: MODULE, ...o }));
  const tail = (p) => `***${String(p || '').slice(-4)}`;
  /** Telegram чақируви (тестда алмаштирилади). */
  const tgCall = deps.tgCall || sellerTg.tgCall;
  const buckets = deps.buckets || (() => {
    const project = process.env.GCLOUD_PROJECT || process.env.GCP_PROJECT || '';
    return project ? [`${project}.firebasestorage.app`, `${project}.appspot.com`] : [];
  })();

  function callerKey(context) {
    if (!context || !context.auth) throw fail('unauthenticated', 'UNAUTHENTICATED');
    const key = personKeyOf(canonicalUid(callerPhone(context)));
    if (!key) throw fail('unauthenticated', 'UNAUTHENTICATED');
    return key;
  }
  async function requireAdmin(context) {
    try {
      return await requireCallerRoles(context, ADMIN_ROLES, 'Role required');
    } catch (e) {
      if (e instanceof HttpsError) throw fail(e.code, e.code === 'unauthenticated' ? 'UNAUTHENTICATED' : 'PERMISSION_DENIED');
      throw e;
    }
  }
  async function loadConfig() {
    const s = await db.collection(CONFIG).doc(CONFIG_DOC).get();
    const d = s.exists ? (s.data() || {}) : {};
    const days = Number.isSafeInteger(d.tgRefreshDays) && d.tgRefreshDays >= 1 && d.tgRefreshDays <= 90
      ? d.tgRefreshDays : DEFAULT_TG_REFRESH_DAYS;
    return { billingEnforced: d.billingEnforced === true, tgRefreshDays: days };
  }
  async function regionOf(districtId) {
    const s = await db.collection('geo_districts').doc(districtId).get();
    return s.exists ? String((s.data() || {}).regionId || '') : null;
  }
  async function botToken() {
    const s = await db.collection('settings').doc('tv_social').get();
    return sellerTg.telegramBotFromSettings(s.exists ? s.data() : {}).token;
  }
  const tgFields = (m) => ({
    status: m.status, chatType: m.chatType || '', subscribers: m.subscribers,
    checkedAt: m.checkedAtMs ? TS.fromMillis(m.checkedAtMs) : null,
    nextCheckAt: TS.fromMillis(m.nextCheckMs), lastAttemptAt: ts(),
    ...(m.errorCode ? { errorCode: m.errorCode } : {}),
  });

  /**
   * Карточка ҳолатини профилга мослаш (транзакция ичида): кўринса — set, йўқса — delete; контакт ҳам.
   * S4 (эга 2026-12-15): ўша иш `cardId` калитли v2 нусхада ҳам. Қайтаради: профилга ёзиладиган `{cardId}` (янги
   * берилган бўлса) ёки `{}` — чақирувчи уни профил патчига қўшади (бир транзакция, ID бир марта).
   */
  function syncPublic(t, id, profile, listed) {
    const cardRef = db.collection(CARDS).doc(id);
    const contactRef = db.collection(CONTACTS).doc(id);
    const known = CARD_ID_RE.test(String(profile.cardId || '')) ? profile.cardId : '';
    const cardId = known || (listed ? newCardId() : '');
    const v2 = cardId ? [db.collection(CARDS_V2).doc(cardId), db.collection(CONTACTS_V2).doc(cardId)] : null;
    if (listed) {
      t.set(cardRef, { ...cardOf(id, profile), updatedAt: ts() });
      t.set(v2[0], { ...cardOf(cardId, profile), updatedAt: ts() });
      if (profile.phone) {
        t.set(contactRef, { phone: profile.phone, updatedAt: ts() });
        t.set(v2[1], { phone: profile.phone, updatedAt: ts() });
      } else {
        t.delete(contactRef);
        t.delete(v2[1]);
      }
    } else {
      t.delete(cardRef);
      t.delete(contactRef);
      if (v2) {
        t.delete(v2[0]);
        t.delete(v2[1]);
      }
    }
    return cardId && !known ? { cardId } : {};
  }

  /** Telegram сонини янгилаш ва профил/карточкага ёзиш (сақлашда ва жадвалда). Карточка йўқ бўлса — фақат профил. */
  async function refreshTg(id, token, cfg, expectUsername) {
    const res = await fetchTgStats(tgCall, token, expectUsername);
    const ref = db.collection(PROFILES).doc(id);
    const card = db.collection(CARDS).doc(id);
    return db.runTransaction(async (t) => {
      const [snap, cs] = await Promise.all([t.get(ref), t.get(card)]);
      if (!snap.exists) return null;
      const p = snap.data() || {};
      // S4 (эга 2026-12-15): v2 карточка ҳам (ўқиш — ёзувлардан олдин).
      const v2Ref = CARD_ID_RE.test(String(p.cardId || '')) ? db.collection(CARDS_V2).doc(p.cardId) : null;
      const cs2 = v2Ref ? await t.get(v2Ref) : null;
      // Шу орада ҳавола алмашган бўлса — эски натижа ёзилмайди.
      if (!p.telegram || p.telegram.kind !== 'public' || p.telegram.username !== expectUsername) return null;
      const m = mergeTg(p.tg, res, now(), cfg.tgRefreshDays);
      const tg = tgFields(m);
      t.update(ref, { tg, tgNextCheckAt: tg.nextCheckAt });
      if (cs.exists) t.update(card, { tg: { subscribers: tg.subscribers, checkedAt: tg.checkedAt } });
      if (cs2 && cs2.exists) t.update(v2Ref, { tg: { subscribers: tg.subscribers, checkedAt: tg.checkedAt } });
      return { status: m.status, subscribers: m.subscribers };
    });
  }

  // ── 1. Ўқитувчи: профилни сақлаш (яратиш ёки янгилаш) ──
  exportsObj.tutorSaveProfile = functions.https.onCall(async (data, context) => {
    const started = now();
    const key = callerKey(context);
    const v = normalizeProfile(data && data.profile, { key, buckets });
    if (!v.ok) throw fail('invalid-argument', v.code);
    const regionId = await regionOf(v.clean.districtId);
    if (regionId === null) throw fail('invalid-argument', 'AREA_REQUIRED');
    const cfg = await loadConfig();
    const ref = db.collection(PROFILES).doc(key);

    const out = await db.runTransaction(async (t) => {
      const snap = await t.get(ref);
      const prev = snap.exists ? (snap.data() || {}) : null;
      const nowMs = now();
      const next = { ...v.clean, regionId };
      const linkChanged = !sameValue(prev ? prev.telegram : null, next.telegram);
      const patch = { ...next, updatedAt: ts() };
      if (!prev) {
        // Бепул давр — карточка БИРИНЧИ очилган кундан, телефон рақамига бир марта (ҳужжат ўчирилмайди).
        const fp = freePeriodOf(nowMs);
        Object.assign(patch, {
          tutorId: key, adminState: 'active', createdAt: ts(), activatedAt: TS.fromMillis(nowMs),
          freeMonths: FREE_MONTHS, freeUntil: TS.fromMillis(fp.freeUntilMs), freeEndsOn: fp.endKey, paidUntil: null,
        });
      } else if (prev.ownerState === 'deleted') {
        // Ўчирган ўқитувчи қайта рўйхатдан ўтди — карточка яна очилади (бепул давр ЯНГИЛАНМАЙДИ).
        Object.assign(patch, { ownerState: 'active', ownerStateAt: ts() });
      }
      if (linkChanged) {
        patch.tg = next.telegram && next.telegram.kind === 'public'
          ? { status: 'pending', subscribers: null, checkedAt: null, chatType: '' }
          : null;
        patch.tgNextCheckAt = next.telegram && next.telegram.kind === 'public' ? TS.fromMillis(nowMs) : null;
      }
      const merged = { ...(prev || {}), ...patch };
      if (linkChanged) merged.tg = patch.tg;
      const listed = computeListed(merged, cfg, nowMs);
      // S4: v2 карточка ID'си (биринчи кўринишда берилса) — шу профил ёзувининг ўзида.
      const extra = syncPublic(t, key, merged, listed);
      t.set(ref, { ...patch, listed, ...extra }, { merge: true });
      const fields = changedFields(prev, next);
      if (!prev || fields.length) {
        t.create(db.collection(EVENTS).doc(), { tutorId: key, type: prev ? 'updated' : 'created', fields, actor: key, at: ts() });
      }
      const lastAttemptMs = toMs(prev && prev.tg && prev.tg.lastAttemptAt);
      return {
        created: !prev, listed, fields,
        needTg: !!(next.telegram && next.telegram.kind === 'public'
          && (linkChanged || (prev && prev.tg && prev.tg.status === 'pending' && nowMs - lastAttemptMs > TG_SAVE_COOLDOWN_MS))),
        username: next.telegram && next.telegram.kind === 'public' ? next.telegram.username : '',
        freeEndsOn: (prev && prev.freeEndsOn) || patch.freeEndsOn || '',
      };
    });

    let tg = null;
    if (out.needTg) {
      try {
        tg = await refreshTg(key, await botToken(), cfg, out.username);
      } catch (e) {
        log({ action: 'tutorSaveProfile', userId: tail(key), result: 'tg_error', errorCode: 'TG_REFRESH_FAILED' });
      }
    }
    log({ action: 'tutorSaveProfile', userId: tail(key), result: out.created ? 'created' : 'updated', listed: out.listed, fields: out.fields, tg: tg && tg.status, durationMs: now() - started });
    return { ok: true, created: out.created, listed: out.listed, tg };
  });

  // ── 2. Статистика: кўриш / Telegram'га ўтиш / телефон (кунига бир фойдаланувчидан бир марта) ──
  exportsObj.tutorTrack = functions.https.onCall(async (data, context) => {
    const field = STAT_KINDS[data && data.kind];
    // S4 (эга 2026-12-15): эски APK телефон ID юборади, янгиси — `tc_…` cardId (сервер профилдан телефонни топади).
    const rawId = String((data && data.tutorId) || '');
    const cardId = CARD_ID_RE.test(rawId) ? rawId : '';
    if (!field || (!cardId && !personKeyOf(rawId))) throw fail('invalid-argument', 'INVALID_REQUEST');
    // Меҳмон (телефонсиз) — ҳисобланмайди, хато ҳам эмас.
    const viewer = context && context.auth ? personKeyOf(canonicalUid(callerPhone(context))) : null;
    if (!viewer) return { ok: true, counted: false };
    let tutorId = personKeyOf(rawId);
    if (cardId) {
      const q = await db.collection(PROFILES).where('cardId', '==', cardId).limit(1).get();
      tutorId = q.empty ? null : q.docs[0].id;
      if (!tutorId) return { ok: true, counted: false };
    }
    if (viewer === tutorId) return { ok: true, counted: false };
    const mark = db.collection(MARKS).doc(`${tutorId}_${data.kind}_${viewer}_${dayKeyOf(now())}`);
    const card = cardId ? db.collection(CARDS_V2).doc(cardId) : db.collection(CARDS).doc(tutorId);
    const counted = await db.runTransaction(async (t) => {
      const [m, c] = await Promise.all([t.get(mark), t.get(card)]);
      if (m.exists || !c.exists) return false;
      t.create(mark, { at: ts(), expireAt: TS.fromMillis(now() + 3 * DAY_MS) });
      t.set(db.collection(STATS).doc(tutorId), { [field]: FV.increment(1), updatedAt: ts() }, { merge: true });
      return true;
    });
    return { ok: true, counted };
  });

  // ── 3. Админ: ФАҚАТ фаоллаштириш / вақтинча яшириш (хизмат ҳақи тўловига қараб; эга 2026-11-28) ──
  exportsObj.adminTutorSetState = functions.https.onCall(async (data, context) => {
    const actor = await requireAdmin(context);
    const tutorId = personKeyOf(data && data.tutorId);
    const state = data && data.state;
    const reason = str(data && data.reason, 300);
    if (!tutorId || !STATES.includes(state)) throw fail('invalid-argument', 'INVALID_REQUEST');
    if (state === 'hidden' && reason.length < 3) throw fail('invalid-argument', 'REASON_REQUIRED');
    const cfg = await loadConfig();
    const ref = db.collection(PROFILES).doc(tutorId);
    const out = await db.runTransaction(async (t) => {
      const snap = await t.get(ref);
      if (!snap.exists) throw fail('not-found', 'TUTOR_NOT_FOUND');
      const p = snap.data() || {};
      const before = p.adminState === 'hidden' ? 'hidden' : 'active';
      if (before === state) return { changed: false, listed: p.listed === true };
      const merged = { ...p, adminState: state };
      const listed = computeListed(merged, cfg, now());
      const extra = syncPublic(t, tutorId, merged, listed);
      t.update(ref, { adminState: state, listed, adminStateAt: ts(), adminStateBy: actor, updatedAt: ts(), ...extra });
      t.create(db.collection(EVENTS).doc(), { tutorId, type: `admin_${state}`, actor, reason, at: ts() });
      t.set(db.collection(ADMIN_AUDIT).doc(), {
        kind: 'tutor_state_set', actor, target: `${PROFILES}/${tutorId}`, before, after: state, reason, at: ts(),
      });
      return { changed: true, listed };
    });
    log({ action: 'adminTutorSetState', actor: tail(actor), userId: tail(tutorId), state, result: out.changed ? 'changed' : 'same' });
    return { ok: true, ...out };
  });

  /**
   * Эга ўз карточкасини ўзгартиради (транзакция, эгалик = ҳужжат id = чақирувчи рақами). `deleted` профил —
   * TUTOR_NOT_FOUND (аввал қайта рўйхатдан ўтади). Ҳолат ўзгармаса — `changed: false`, audit ёзилмайди (21-банд).
   */
  async function setOwnerState(key, next, action) {
    const cfg = await loadConfig();
    const ref = db.collection(PROFILES).doc(key);
    const out = await db.runTransaction(async (t) => {
      const snap = await t.get(ref);
      const p = snap.exists ? (snap.data() || {}) : null;
      if (!p || p.ownerState === 'deleted') throw fail('not-found', 'TUTOR_NOT_FOUND');
      const before = p.ownerState === 'hidden' ? 'hidden' : 'active';
      if (before === next) return { changed: false, listed: p.listed === true };
      const merged = { ...p, ownerState: next };
      const listed = computeListed(merged, cfg, now());
      const extra = syncPublic(t, key, merged, listed);
      t.update(ref, { ownerState: next, ownerStateAt: ts(), listed, updatedAt: ts(), ...extra });
      t.create(db.collection(EVENTS).doc(), { tutorId: key, type: `owner_${next}`, actor: key, at: ts() });
      t.set(db.collection(ADMIN_AUDIT).doc(), {
        kind: 'tutor_owner_state', actor: key, target: `${PROFILES}/${key}`, before, after: next, at: ts(),
      });
      return { changed: true, listed };
    });
    log({ action, userId: tail(key), state: next, result: out.changed ? 'changed' : 'same' });
    return out;
  }

  // ── 3а. Ўқитувчи: карточкани яшириш / қайта кўрсатиш (эга 2026-12-03) ──
  exportsObj.tutorSetMyProfileState = functions.https.onCall(async (data, context) => {
    const key = callerKey(context);
    const state = data && data.state;
    if (!OWNER_STATES.includes(state)) throw fail('invalid-argument', 'INVALID_REQUEST');
    const out = await setOwnerState(key, state, 'tutorSetMyProfileState');
    return { ok: true, ...out };
  });

  // ── 3б. Ўқитувчи: профилни ўчириш (юмшоқ — `ownerState: deleted`, карточка ва телефон ёзуви олинади) ──
  exportsObj.tutorDeleteMyProfile = functions.https.onCall(async (data, context) => {
    const key = callerKey(context);
    const ref = db.collection(PROFILES).doc(key);
    const out = await db.runTransaction(async (t) => {
      const snap = await t.get(ref);
      if (!snap.exists) throw fail('not-found', 'TUTOR_NOT_FOUND');
      const p = snap.data() || {};
      if (p.ownerState === 'deleted') return { changed: false };
      const before = p.ownerState === 'hidden' ? 'hidden' : 'active';
      t.update(ref, { ownerState: 'deleted', ownerStateAt: ts(), listed: false, updatedAt: ts() });
      syncPublic(t, key, { ...p, ownerState: 'deleted' }, false);
      t.create(db.collection(EVENTS).doc(), { tutorId: key, type: 'owner_deleted', actor: key, at: ts() });
      t.set(db.collection(ADMIN_AUDIT).doc(), {
        kind: 'tutor_owner_delete', actor: key, target: `${PROFILES}/${key}`, before, after: 'deleted', at: ts(),
      });
      return { changed: true };
    });
    log({ action: 'tutorDeleteMyProfile', userId: tail(key), result: out.changed ? 'deleted' : 'same' });
    return { ok: true, ...out };
  });

  // ── 4. Жадвал: Telegram обуначилари (муддати келганлар; ҳар 15 кунда, хатода — эртага) ──
  async function runTgRefresh(nowMs, limit = REFRESH_BATCH) {
    const snap = await db.collection(PROFILES).where('tgNextCheckAt', '<=', TS.fromMillis(nowMs)).limit(limit).get();
    if (snap.empty) return { due: 0, ok: 0, failed: 0 };
    const [cfg, token] = await Promise.all([loadConfig(), botToken()]);
    let ok = 0;
    let failed = 0;
    for (const d of snap.docs) {
      const p = d.data() || {};
      const u = p.telegram && p.telegram.kind === 'public' ? p.telegram.username : '';
      if (!u) {
        await d.ref.update({ tgNextCheckAt: null });
        continue;
      }
      try {
        const r = await refreshTg(d.id, token, cfg, u);
        if (r && r.status === 'ok') ok += 1; else failed += 1;
      } catch (e) {
        failed += 1;
      }
    }
    return { due: snap.size, ok, failed };
  }
  exportsObj.tutorsTgRefresh = functions.runWith(fnCaps.scheduler()).pubsub
    .schedule('every day 04:30').timeZone('Asia/Tashkent')
    .onRun(async () => {
      const started = Date.now();
      const res = await runTgRefresh(Date.now());
      log({ action: 'tutorsTgRefresh', ...res, durationMs: Date.now() - started });
      return null;
    });

  return { runTgRefresh, refreshTg, loadConfig };
}

module.exports = {
  attachTutors,
  SUBJECTS, TITLES, CERTS, normalizeCertificates, CENTER_KINDS, SCOPES, MODES, PRICE_KEYS, MIN_PRICE, MAX_PRICE, FREE_MONTHS, MAX_TITLES,
  PROFILES, CARDS, CONTACTS, STATS, MARKS, EVENTS, CONFIG, CARDS_V2, CONTACTS_V2, CARD_ID_RE,
  addMonthsKey, freePeriodOf, parseTelegram, normalizePhone, isOwnProfilePhoto, normalizeProfile,
  minPriceOf, listKeysOf, queryKeysFor, computeListed, cardOf, fetchTgStats, mergeTg, changedFields, sameValue, messagesOf,
};
