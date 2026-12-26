/**
 * «Харажатлар ҳисоботи» — AVA SYSTEM GUARD 3.3, «минимал Guard» 4-банд (эга 2026-12-06;
 * docs/ava_system_guard_3_3_uz.md: қарорлар 4–5, §5.2, §7, §13).
 *
 * Уч функция (фақат ЯНГИ; мавжуд функцияларга тегмайди):
 *  1. `onBillingBudgetAlert` — Pub/Sub `billing-budget-alerts` мавзуси. Google Cloud Billing Budget
 *     ой бошидан бери сарфни (`costAmount`) кунига бир неча марта юборади. Budget яратиш ва уни
 *     шу мавзуга улаш — ФАҚАТ РАҲБАР (§2.1). Тарих: `ops_budget_events/{pubsubMessageId}`
 *     (идемпотент — шу ID бор бўлса ҳеч нарса ёзилмайди); жорий ҳолат:
 *     `ops_budget_state/{periodMonth}_{budgetId}` (кечикиб келган эски хабар уни ЭЗМАЙДИ).
 *  2. `opsCostReportDaily` — ҳар куни 09:00 Asia/Tashkent: «кеча» ҳисоботи
 *     `ops_daily_reports/{YYYY-MM-DD}`. Кун = ТОШКЕНТ календар куни (UTC+5, ёзги вақт йўқ):
 *     [D 00:00+05:00, D+1 00:00+05:00). Қайта ишга тушса ўша ҳужжат тўлиқ алмашади (идемпотент).
 *     Ёзилгач — эга рақамига push + «Хабарлар» банди (эга 2026-12-25 «мен талаб қиламан»): `notifyUserInApp`
 *     (admin_news `pushDirect: true` → `onAdminNewsCreate` push'ни ТАКРОРЛАМАЙДИ, фақат badge; цикл йўқ),
 *     детерминистик `admin_news/ops_cost_report_daily` (ҳар куни алмашади — ўсмайди). Кунига БИТТА push:
 *     ҳисобот ҳужжатидаги `notifiedAtMs` — қайта ишга тушса (retry) иккинчи push кетмайди. Ҳисобот тузилмаса —
 *     «тузилмади» push'и (эга билсин). Матн уч тилда (users.appLang; йўқ — uz_Cyrl). Push ва банд матни НЕЙТРАЛ
 *     («Ҳисобот тайёр», ҳолат/кўрсаткич ЙЎҚ — эга 2026-12-25 «тўлиқ маълумот ҳисобот бўлсин, босганда экран очилсин»):
 *     admin_news'ни rules бўйича admin/superadmin ҳам ўқийди; ҳисоботнинг ўзи — эга рақами ёки admin/superadmin
 *     (қуйида 3-банд), 09:00 push эса ФАҚАТ эга рақамига (эга 2026-12-25 «ҳа»).
 *     «Илова пульси» (эга 2026-12-25) — ҳисоботда `pulse`: кечаги янги фойдаланувчилар (users.createdAt), буюртмалар
 *     (order_index.createdAt — индексдаги барча модуллар), супермаркет буюртмалари (orders type=platform + subtype=
 *     supermarket, мавжуд (type, createdAt) индекси, select('subtype') — ЯНГИ индекс йўқ), фаол фойдаланувчилар —
 *     users.lastActiveAt ≥ кеча 00:00 (кеча ва бугун эрталаб фаоллар, ҳар бири бир марта; илова Тошкент кунига бир
 *     марта ёзади — lib/services/user_activity_ping.dart, APK 160 дан; эга 2026-12-25 «рухсат бошла»). Майдон ҳеч
 *     бир ҳужжатда йўқ (эски клиентлар) → NOT_TRACKED, 0 ЭМАС.
 *     Пульс ҳолатга (OK/HIGH/ANOMALY) таъсир қилмайди — маълумот.
 *     Манба — Cloud Monitoring REST (timeSeries.list, ALIGN_SUM + REDUCE_SUM), ADC токени
 *     firebase-admin орқали (янги пакет йўқ; `googleapis` катта — ҳар cold start'га юк бўлмасин).
 *     Маълумот йўқ ёки API хато — `value: null`, `status: 'UNKNOWN'` (ҲЕЧ ҚАЧОН 0 эмас).
 *  3. `getOpsCostReport` — callable: эга рақами (OPS_REPORT_OWNER_PHONES, токен телефони; роли қандай бўлса ҳам)
 *     ЁКИ `users.role` ∈ {superadmin, admin} (dispatcher/finance/user ЭМАС). Эга 2026-12-25: эрталаб «қатъий шу
 *     рақамга» деган эди, кечқурун «ҳисоботни админларга ҳам очишга рухсат бераман» + «ҳа» — шу ҳолат амалда.
 *     Охирги 14 кунлик ҳисобот + энг янги budget ҳолати.
 *     Бу коллекциялар клиентга ЁПИҚ (rules: read/write false).
 *
 * Меъёр (norm) ва чегаралар — `server_config/ops_cost_report` (rules'да match йўқ = клиентга ёпиқ;
 * ҳужжат йўқ бўлса — қуйидаги DEFAULT_CONFIG). DEFAULT_CONFIG.norms — раҳбар ўлчови (Cloud Monitoring,
 * 2026-12-06): нормал кунлар 2026-11-19..27 нинг кунлик ўртачаси. highFactor/anomalyFactor,
 * budget 75 %/100 % ва ойлик $25–35 — PROPOSED (раҳбар ўзгартириши мумкин).
 *
 * Пул: Budget хабаридаги сумма (масалан `140.321`) БУТУН минор бирликка (USD → цент) ўгирилади:
 * JSON'даги ўнли ёзув сатр сифатида кесилади ва минор бирликдан кейинги рақам бўйича ROUND_HALF_UP
 * (нолдан узоққа) яхлитланади — `x * 100` каби иккилик float хатоси йўқ (140.325 → 14033 цент).
 * Firestore'га float пул ёзилмайди.
 *
 * Builder: ҳар функция `functions.runWith({...})` ЯНГИ нусхасидан (firebase-functions v1 `runWith`
 * builder'ни mutate қилади — 4e17bb06 / f4b92f1f даги minInstances/timeout мероси такрорланмасин).
 * minInstances ЙЎҚ; timeoutSeconds/memory аниқ ёзилган.
 *
 * Telegram S0/S1 — бу вазифада ЙЎҚ (бот токенини раҳбар Secret Manager'га қўяди, §2.1). Кенгайтириш
 * нуқтаси: `attachOpsCostReport(..., { notifyReport })` — ҳисобот ёзилгандан (ва push'дан) кейин чақирилади.
 * `notifyUserInApp` deps'да бўлмаса (эски уланиш) — push йўқ, ҳисобот барибир ёзилади.
 */
'use strict';

const fnCaps = require('./function_caps'); // maxInstances чегаралари (эга 2026-12-06)
const i18n = require('./notif_i18n'); // фақат тил танлаш (users.appLang) — матн шу модулда (merge-conflict бўлмасин)

const MODULE = 'ops_cost_report';
const BUDGET_TOPIC = 'billing-budget-alerts';
const COL_EVENTS = 'ops_budget_events';
const COL_STATE = 'ops_budget_state';
const COL_REPORTS = 'ops_daily_reports';
const CONFIG_DOC = Object.freeze(['server_config', 'ops_cost_report']);
/**
 * Эга рақами (раҳбар 2026-12-06: «бу рақам меники, Фойдаланувчи ҳолатида ҳам кўришим мумкин бўлсин») —
 * роли `user` бўлса ҳам ҳисоботни кўради (users ўқилмайди). Бундан ташқари ALLOWED_ROLES (superadmin, admin) ҳам
 * кўради — эга 2026-12-25 «ҳа» (шу куни эрталабки «фақат шу рақамга» бекор). Фақат ТОКЕН телефони (Firebase Phone
 * Auth / custom token `phone_number`) билан солиштирилади, клиент юборган рақам/ролга ишонилмайди. Намуна:
 * assistant_chat.js `freeProPhones`. Клиентдаги нусха: lib/features/ops_report/ops_cost_report_entry.dart
 * `kOpsReportOwnerPhones` / `opsCostReportVisibleFor`. 09:00 push — фақат OPS_REPORT_OWNER_PHONES.
 */
const OPS_REPORT_OWNER_PHONES = Object.freeze(['998912778777']);
const ALLOWED_ROLES = Object.freeze(['superadmin', 'admin']);
/** admin_news ҳужжати (детерминистик — «Хабарлар»да фақат охирги ҳисобот; ўсмайди) ва манба/push тури. */
const NEWS_DOC_ID = 'ops_cost_report_daily';
const NEWS_SOURCE = 'ops_cost_report';
const PUSH_BODY_MAX = 120; // notifyUserInApp FCM body'ни 120 белгида кесади — матн шунга сиғсин
const SCHEDULE = '0 9 * * *';
const TIME_ZONE = 'Asia/Tashkent';
const DAY_BASIS = 'Asia/Tashkent';
const TASHKENT_OFFSET_MS = 5 * 3600 * 1000;
const DAY_MS = 24 * 3600 * 1000;
const REPORT_HISTORY_DAYS = 14;
const SCHEMA_VERSION = 1;
const MONITORING_BASE = 'https://monitoring.googleapis.com/v3';
const MONITORING_TIMEOUT_MS = 20000;
const MAX_PAGES = 10;
const RAW_DATA_MAX = 2000;
const MAX_ABS_AMOUNT = 1e12;

/** Ҳисоботдаги ресурс кўрсаткичлари (раҳбар 2026-12-06 да ўлчаган metric турлари). */
const METRICS = Object.freeze([
  Object.freeze({ key: 'firestoreReads', type: 'firestore.googleapis.com/document/read_count' }),
  Object.freeze({ key: 'firestoreWrites', type: 'firestore.googleapis.com/document/write_count' }),
  Object.freeze({ key: 'firestoreDeletes', type: 'firestore.googleapis.com/document/delete_count' }),
  Object.freeze({ key: 'gen1Executions', type: 'cloudfunctions.googleapis.com/function/execution_count' }),
  Object.freeze({ key: 'cloudRunRequests', type: 'run.googleapis.com/request_count' }),
  Object.freeze({ key: 'logBytes', type: 'logging.googleapis.com/byte_count' }),
]);
const METRIC_KEYS = Object.freeze(METRICS.map((m) => m.key));
const TOP_FUNCTIONS_TYPE = 'cloudfunctions.googleapis.com/function/execution_count';

// «Робот» банди (эга 2026-12-26: «харажатни ошиб кетишини назорат қилиш учун кунлик ҳисоботга қўшимча банд кирит»).
// Роботнинг сервер функциялари: чақирувлари топ рўйхат учун АЛЛАҚАЧОН олинган Monitoring жавобидан ажратилади —
// қўшимча Monitoring сўрови йўқ. Меъёр қатъий сон эмас (ўйлаб топилмайди) — олдинги кунлар ўртачаси.
// Номлар манбаси: daily_digest.js (getMyDigest, dailyDigestRun), robot_words.js (robotReportUnknown) — тест қулфлайди.
const ROBOT_FUNCTIONS = Object.freeze(['getMyDigest', 'robotReportUnknown', 'dailyDigestRun']);
const ROBOT_BASELINE_DAYS = 7; // PROPOSED: ўртача — шунча олдинги ҳисоботдан
const ROBOT_BASELINE_MIN_DAYS = 3; // PROPOSED: бундан кам бўлса меъёр йўқ → UNKNOWN / NO_NORM (сон кўрсатилади)

/**
 * Сукут конфиг. norms — кунлик ўртача (2026-11-19..27, раҳбар ўлчови 2026-12-06; CONFIRMED ўлчов).
 * logBytes: раҳбар «0.07 GB» деган — 0.07 × 10^9 байт олинди (GB/GiB фарқи ~7 %, 5× чегарада аҳамиятсиз;
 * қайси бирлик — UNKNOWN). Қолганлари PROPOSED.
 */
const DEFAULT_CONFIG = Object.freeze({
  norms: Object.freeze({
    firestoreReads: 85850,
    firestoreWrites: 270,
    firestoreDeletes: 4,
    gen1Executions: 18389,
    cloudRunRequests: 5,
    logBytes: 70000000,
  }),
  highFactor: 2, // PROPOSED: меъёрдан 2× дан кўп — «юқори» (сариқ)
  anomalyFactor: 5, // PROPOSED: меъёрдан 5× дан кўп — «аномалия» (қизил)
  budgetHighBp: 7500, // PROPOSED: бюджетнинг 75 % и (Guard §6.2 огоҳлантириш поғонаси)
  budgetAnomalyBp: 10000, // бюджетнинг 100 % и
  topFunctionsLimit: 10,
  // PROPOSED тахминий ойлик меъёр ($25–35) — фақат кўрсатиш учун, ҳеч нарсани бошқармайди.
  monthlyCostNorm: Object.freeze({ currencyCode: 'USD', minMinor: 2500, maxMinor: 3500, basis: 'PROPOSED' }),
});

/** Guard §7 кунлик ҳисобот бандларидан бу минимал версия ҚАМРАМАГАНЛАРИ — UI «UNKNOWN» кўрсатади. */
const NOT_COVERED = Object.freeze([
  'yesterdayCost', 'monthForecastAmount', 'activeIncidents', 'isolatedProcesses', 'backup', 'watchdog',
]);

const STATUS_RANK = Object.freeze({ OK: 0, UNKNOWN: 1, HIGH: 2, ANOMALY: 3 });
const MONITORING_ERROR_REASONS = Object.freeze(['PERMISSION_DENIED', 'API_ERROR', 'TIMEOUT', 'PROJECT_UNKNOWN', 'AUTH_ERROR']);

/** ISO 4217 минор бирлик даражаси (сукут 2). */
const CURRENCY_EXPONENT_0 = new Set(['BIF', 'CLP', 'DJF', 'GNF', 'ISK', 'JPY', 'KMF', 'KRW', 'PYG', 'RWF',
  'UGX', 'UYI', 'VND', 'VUV', 'XAF', 'XOF', 'XPF']);
const CURRENCY_EXPONENT_3 = new Set(['BHD', 'IQD', 'JOD', 'KWD', 'LYD', 'OMR', 'TND']);

const USER_TEXT = Object.freeze({
  UNAUTHENTICATED: ['Ҳисобга киринг.', 'Hisobga kiring.', 'Войдите в аккаунт.'],
  FORBIDDEN: ['Бу ҳисобот фақат админлар учун.', 'Bu hisobot faqat adminlar uçun.', 'Этот отчёт доступен только администраторам.'],
  INTERNAL: ['Ҳисоботни юклаб бўлмади. Қайта уриниб кўринг.', 'Hisobotni yuklab bölmadi. Qayta urinib köring.',
    'Не удалось загрузить отчёт. Повторите попытку.'],
});

function messagesOf(key) {
  const t = USER_TEXT[key] || USER_TEXT.INTERNAL;
  return { uz_Cyrl: t[0], uz_Latn: t[1], ru: t[2] };
}

/**
 * Эга push'и матни — уч тил (эга 2026-10-15 қоидаси), НЕЙТРАЛ: сана + «ҳисобот тайёр» (эга 2026-12-25: тўлиқ маълумот —
 * ҳисоботда, босилганда экран очилади). Ҳолат/кўрсаткичлар push'га ҳам, admin_news бандига ҳам ЁЗИЛМАЙДИ.
 */
const PUSH_TEXT = Object.freeze({
  title: ['📊 Кунлик харажат ҳисоботи — {date}', '📊 Kunlik xarajat hisoboti — {date}', '📊 Ежедневный отчёт о расходах — {date}'],
  body: ['Ҳисобот тайёр. Очиш учун босинг.', 'Hisobot tayyor. Oçiş uçun bosing.', 'Отчёт готов. Нажмите, чтобы открыть.'],
  failedTitle: ['⚠️ Харажат ҳисоботи тузилмади — {date}', '⚠️ Xarajat hisoboti tuzilmadi — {date}', '⚠️ Отчёт о расходах не сформирован — {date}'],
  failedBody: ['Сервер ҳисоботни туза олмади. Логларни текширинг.', 'Server hisobotni tuza olmadi. Loglarni tekşiring.', 'Сервер не смог сформировать отчёт. Проверьте логи.'],
});
const LANG_INDEX = Object.freeze({ uz_Cyrl: 0, uz_Latn: 1, ru: 2 });

function fillText(tpl, params) {
  return tpl.replace(/\{(\w+)\}/g, (_, k) => (params[k] === undefined ? `{${k}}` : String(params[k])));
}

/** Ҳисоботдан push матни (тоза): нейтрал body; `status` фақат FCM data учун (эга қурилмасига), матнда йўқ. */
function reportPushText(report, lang) {
  const li = LANG_INDEX[i18n.normalizeLang(lang)];
  const r = report || {};
  const status = STATUS_RANK[r.overallStatus] === undefined ? 'UNKNOWN' : r.overallStatus;
  return { title: fillText(PUSH_TEXT.title[li], { date: r.date || '' }), body: PUSH_TEXT.body[li], status };
}

/** Ҳисобот тузилмаганда (тоза). */
function reportFailedPushText(dateKey, lang) {
  const li = LANG_INDEX[i18n.normalizeLang(lang)];
  return { title: fillText(PUSH_TEXT.failedTitle[li], { date: dateKey || '' }), body: PUSH_TEXT.failedBody[li], status: 'FAILED' };
}

// ══════════════════════ ТОЗА ФУНКЦИЯЛАР ══════════════════════

function currencyExponent(code) {
  if (CURRENCY_EXPONENT_0.has(code)) return 0;
  if (CURRENCY_EXPONENT_3.has(code)) return 3;
  return 2;
}

/**
 * Ўнли сонни бутун сонга `10^exponent` масштабда ўгириш — ROUND_HALF_UP (нолдан узоққа).
 * JS сонининг энг қисқа ўнли ёзуви (JSON'дагиси билан бир хил) сатр сифатида кесилади, шунинг учун
 * 140.325 → 14033 (иккилик `140.325 * 100 = 14032.4999…` хатоси йўқ). Нотўғри қиймат → null.
 */
function decimalToScaledInt(amount, exponent) {
  if (typeof amount !== 'number' || !Number.isFinite(amount) || Math.abs(amount) > MAX_ABS_AMOUNT) return null;
  if (!Number.isInteger(exponent) || exponent < 0 || exponent > 6) return null;
  const neg = amount < 0;
  let s = String(Math.abs(amount));
  if (/e/i.test(s)) s = Math.abs(amount).toFixed(20); // жуда кичик сон (1e-7) — илмий ёзув
  const [ip, fpRaw = ''] = s.split('.');
  const fp = fpRaw.padEnd(exponent + 1, '0');
  let scaled = Number(ip) * (10 ** exponent) + Number(fp.slice(0, exponent) || '0');
  if (Number(fp[exponent]) >= 5) scaled += 1;
  if (!Number.isSafeInteger(scaled)) return null;
  return neg && scaled !== 0 ? -scaled : scaled;
}

/** Пул: валюта минор бирлигида бутун сон (USD → цент). */
function toMinorUnits(amount, currencyCode) {
  return decimalToScaledInt(amount, currencyExponent(currencyCode));
}

/** Тошкент календар санаси `YYYY-MM-DD`. */
function tashkentDate(ms) {
  return new Date(ms + TASHKENT_OFFSET_MS).toISOString().slice(0, 10);
}

/** «Кеча» (Тошкент) — ишга тушган пайтга нисбатан. */
function yesterdayKey(nowMs) {
  return tashkentDate(nowMs - DAY_MS);
}

const DATE_KEY_RE = /^\d{4}-\d{2}-\d{2}$/;

/** Тошкент куни ойнаси: [D 00:00+05:00, D+1 00:00+05:00). Нотўғри сана → null. */
function tashkentDayWindow(dateKey) {
  if (!DATE_KEY_RE.test(String(dateKey || ''))) return null;
  const startMs = Date.parse(`${dateKey}T00:00:00+05:00`);
  if (!Number.isFinite(startMs) || tashkentDate(startMs) !== dateKey) return null;
  const endMs = startMs + DAY_MS;
  return {
    dateKey, startMs, endMs, startIso: new Date(startMs).toISOString(), endIso: new Date(endMs).toISOString(),
  };
}

/**
 * Budget даври ойи. `costIntervalStart` — billing аккаунти минтақасидаги ой боши (масалан PST'да
 * `2021-02-01T08:00:00Z`). +14 соат: ҳар қандай минтақа (UTC−12…UTC+14) учун ой ичида қолади.
 */
function periodMonthOf(intervalStartMs) {
  return new Date(intervalStartMs + 14 * 3600 * 1000).toISOString().slice(0, 7);
}

function cleanId(v, fallback) {
  const s = String(v == null ? '' : v).trim();
  return /^[A-Za-z0-9_-]{1,64}$/.test(s) ? s : fallback;
}

function optionalThresholdBp(obj, field) {
  if (!Object.prototype.hasOwnProperty.call(obj, field) || obj[field] == null) return { ok: true, value: null };
  const v = obj[field];
  if (typeof v !== 'number' || !Number.isFinite(v) || v < 0 || v > 100) return { ok: false };
  return { ok: true, value: decimalToScaledInt(v, 4) };
}

/**
 * Budget Pub/Sub хабарини текшириш ва меъёрлаш (тоза функция).
 * Расмий формат: https://docs.cloud.google.com/billing/docs/how-to/budgets-programmatic-notifications
 * (2026-12-06 да ўқилди; саҳифада «Last updated» санаси кўрсатилмаган). Маълумот — base64 JSON:
 * budgetDisplayName, costAmount, costIntervalStart, budgetAmount, budgetAmountType, currencyCode,
 * alertThresholdExceeded / forecastThresholdExceeded (поғона ошмаган бўлса КАЛИТ ЙЎҚ). Атрибутлар:
 * billingAccountId, budgetId, schemaVersion. Етказиш — камида бир марта, тартиб кафолатсиз.
 *
 * @param {{data: string|object, attributes?: object}} message — `data` base64 сатр (Pub/Sub) ёки объект.
 * @returns {{ok: true, value: object} | {ok: false, errorCode: string}}
 */
function parseBudgetMessage(message) {
  const m = message || {};
  let obj = m.data;
  if (typeof obj === 'string') {
    let text;
    try {
      text = Buffer.from(obj, 'base64').toString('utf8');
      obj = JSON.parse(text);
    } catch (e) {
      return { ok: false, errorCode: 'BUDGET_DATA_NOT_JSON' };
    }
  }
  if (!obj || typeof obj !== 'object' || Array.isArray(obj)) return { ok: false, errorCode: 'BUDGET_DATA_NOT_OBJECT' };

  const currencyCode = typeof obj.currencyCode === 'string' ? obj.currencyCode.trim().toUpperCase() : '';
  if (!/^[A-Z]{3}$/.test(currencyCode)) return { ok: false, errorCode: 'BUDGET_CURRENCY_INVALID' };
  const costMinor = toMinorUnits(obj.costAmount, currencyCode);
  if (costMinor == null) return { ok: false, errorCode: 'BUDGET_COST_INVALID' };
  const budgetMinor = typeof obj.budgetAmount === 'number' && obj.budgetAmount >= 0
    ? toMinorUnits(obj.budgetAmount, currencyCode) : null;
  if (budgetMinor == null) return { ok: false, errorCode: 'BUDGET_AMOUNT_INVALID' };
  const intervalStartMs = typeof obj.costIntervalStart === 'string' ? Date.parse(obj.costIntervalStart) : NaN;
  if (!Number.isFinite(intervalStartMs)) return { ok: false, errorCode: 'BUDGET_INTERVAL_INVALID' };
  const alert = optionalThresholdBp(obj, 'alertThresholdExceeded');
  const forecast = optionalThresholdBp(obj, 'forecastThresholdExceeded');
  if (!alert.ok || !forecast.ok) return { ok: false, errorCode: 'BUDGET_THRESHOLD_INVALID' };

  const attrs = m.attributes && typeof m.attributes === 'object' ? m.attributes : {};
  const account = String(attrs.billingAccountId || '').replace(/[^A-Za-z0-9]/g, '');
  return {
    ok: true,
    value: {
      budgetId: cleanId(attrs.budgetId, 'unknown'),
      budgetDisplayName: typeof obj.budgetDisplayName === 'string' ? obj.budgetDisplayName.trim().slice(0, 200) : '',
      budgetAmountType: typeof obj.budgetAmountType === 'string' ? obj.budgetAmountType.trim().slice(0, 40) : '',
      currencyCode,
      currencyExponent: currencyExponent(currencyCode),
      costMinor,
      budgetMinor,
      alertThresholdBp: alert.value,
      forecastThresholdBp: forecast.value,
      costIntervalStartMs: intervalStartMs,
      periodMonth: periodMonthOf(intervalStartMs),
      schemaVersion: String(attrs.schemaVersion || '').slice(0, 10),
      // Ҳисоб рақами тўлиқ сақланмайди — фақат охирги 4 белги (қайси аккаунт эканини ажратиш учун).
      billingAccountTail: account ? account.slice(-4) : '',
    },
  };
}

/** Ҳолат ҳужжати ID'си: ой + budget (бир нечта budget аралашмасин). */
function stateDocId(v) {
  return `${v.periodMonth}_${v.budgetId}`;
}

/** Бюджет фойдаланилиши (basis points, пастга яхлитланади). Бюджет 0 → null. */
function usedBpOf(costMinor, budgetMinor) {
  if (!Number.isSafeInteger(costMinor) || !Number.isSafeInteger(budgetMinor) || budgetMinor <= 0) return null;
  return Math.floor((costMinor * 10000) / budgetMinor);
}

function finiteFactor(v, fallback) {
  return typeof v === 'number' && Number.isFinite(v) && v > 1 && v <= 1000 ? v : fallback;
}

function bpValue(v, fallback) {
  return Number.isSafeInteger(v) && v > 0 && v <= 100000 ? v : fallback;
}

/**
 * `server_config/ops_cost_report` → амалдаги конфиг. Нотўғри майдон — сукут қиймат + огоҳлантириш
 * (ҳисобот барибир чиқади; хато конфиг ҳисоботни ўчирмасин).
 */
function resolveConfig(raw) {
  const d = raw && typeof raw === 'object' ? raw : null;
  const warnings = [];
  const norms = {};
  const rawNorms = d && d.norms && typeof d.norms === 'object' ? d.norms : {};
  for (const key of METRIC_KEYS) {
    if (Object.prototype.hasOwnProperty.call(rawNorms, key)) {
      const v = rawNorms[key];
      if (Number.isSafeInteger(v) && v >= 0) {
        norms[key] = v;
        continue;
      }
      warnings.push(`NORM_INVALID:${key}`);
    }
    norms[key] = DEFAULT_CONFIG.norms[key];
  }
  const pick = (field, fn) => {
    if (!d || !Object.prototype.hasOwnProperty.call(d, field)) return DEFAULT_CONFIG[field];
    const v = fn(d[field], null);
    if (v == null) {
      warnings.push(`FIELD_INVALID:${field}`);
      return DEFAULT_CONFIG[field];
    }
    return v;
  };
  let highFactor = pick('highFactor', finiteFactor);
  const anomalyFactor = pick('anomalyFactor', finiteFactor);
  if (highFactor > anomalyFactor) {
    warnings.push('HIGH_ABOVE_ANOMALY');
    highFactor = anomalyFactor;
  }
  let budgetHighBp = pick('budgetHighBp', bpValue);
  const budgetAnomalyBp = pick('budgetAnomalyBp', bpValue);
  if (budgetHighBp > budgetAnomalyBp) {
    warnings.push('BUDGET_HIGH_ABOVE_ANOMALY');
    budgetHighBp = budgetAnomalyBp;
  }
  const topFunctionsLimit = pick('topFunctionsLimit',
    (v, f) => (Number.isSafeInteger(v) && v >= 1 && v <= 50 ? v : f));
  let monthlyCostNorm = DEFAULT_CONFIG.monthlyCostNorm;
  if (d && Object.prototype.hasOwnProperty.call(d, 'monthlyCostNorm')) {
    const n = d.monthlyCostNorm || {};
    if (/^[A-Z]{3}$/.test(String(n.currencyCode || '')) && Number.isSafeInteger(n.minMinor)
        && Number.isSafeInteger(n.maxMinor) && n.minMinor >= 0 && n.maxMinor >= n.minMinor) {
      monthlyCostNorm = {
        currencyCode: n.currencyCode, minMinor: n.minMinor, maxMinor: n.maxMinor,
        basis: typeof n.basis === 'string' ? n.basis.slice(0, 20) : 'CONFIG',
      };
    } else {
      warnings.push('FIELD_INVALID:monthlyCostNorm');
    }
  }
  return {
    source: d ? 'server_config' : 'defaults',
    warnings,
    norms,
    highFactor,
    anomalyFactor,
    budgetHighBp,
    budgetAnomalyBp,
    topFunctionsLimit,
    monthlyCostNorm: { ...monthlyCostNorm },
  };
}

/** Битта кўрсаткич: ҳақиқий қиймат ↔ меъёр. Қиймат йўқ → UNKNOWN (0 ЭМАС). */
function evaluateMetric(sample, norm, cfg) {
  const s = sample || {};
  const value = Number.isSafeInteger(s.value) && s.value >= 0 ? s.value : null;
  const n = Number.isSafeInteger(norm) && norm >= 0 ? norm : null;
  if (value == null) {
    return { value: null, norm: n, ratioPct: null, status: 'UNKNOWN', reason: s.reason || 'NO_DATA' };
  }
  if (n == null || n === 0) {
    return { value, norm: n, ratioPct: null, status: 'UNKNOWN', reason: 'NO_NORM' };
  }
  // Ҳолат аниқ бутун сонли солиштирувдан (value > norm × factor); ratioPct — фақат кўрсатиш учун.
  const ratioPct = Math.round((value * 100) / n);
  const exceeds = (factor) => value * 100 > n * Math.round(factor * 100);
  let status = 'OK';
  if (exceeds(cfg.anomalyFactor)) status = 'ANOMALY';
  else if (exceeds(cfg.highFactor)) status = 'HIGH';
  return { value, norm: n, ratioPct, status, reason: null };
}

function worst(statuses) {
  let w = 'OK';
  for (const s of statuses) if ((STATUS_RANK[s] || 0) > STATUS_RANK[w]) w = s;
  return w;
}

/** Budget ҳолатлари (Firestore `ops_budget_state` маълумоти) → ҳисобот бўлими. */
function evaluateBudgets(states, periodMonth, cfg) {
  const items = [];
  for (const st of Array.isArray(states) ? states : []) {
    if (!st || st.periodMonth !== periodMonth) continue;
    const usedBp = usedBpOf(st.costMinor, st.budgetMinor);
    let status;
    if (usedBp == null) status = 'UNKNOWN';
    else if (usedBp >= cfg.budgetAnomalyBp) status = 'ANOMALY';
    else if (usedBp >= cfg.budgetHighBp) status = 'HIGH';
    else status = 'OK';
    // Прогноз бюджетдан ошса (Google поғонаси ≥ 100 %) — камида «юқори».
    if (status === 'OK' && Number.isSafeInteger(st.forecastThresholdBp) && st.forecastThresholdBp >= 10000) {
      status = 'HIGH';
    }
    items.push({
      budgetId: String(st.budgetId || ''),
      budgetDisplayName: String(st.budgetDisplayName || ''),
      currencyCode: String(st.currencyCode || ''),
      currencyExponent: Number.isSafeInteger(st.currencyExponent) ? st.currencyExponent : 2,
      costMinor: Number.isSafeInteger(st.costMinor) ? st.costMinor : null,
      budgetMinor: Number.isSafeInteger(st.budgetMinor) ? st.budgetMinor : null,
      usedBp,
      alertThresholdBp: Number.isSafeInteger(st.alertThresholdBp) ? st.alertThresholdBp : null,
      forecastThresholdBp: Number.isSafeInteger(st.forecastThresholdBp) ? st.forecastThresholdBp : null,
      lastPublishTimeMs: Number.isSafeInteger(st.lastPublishTimeMs) ? st.lastPublishTimeMs : null,
      status,
    });
  }
  items.sort((a, b) => a.budgetId.localeCompare(b.budgetId));
  if (!items.length) return { status: 'UNKNOWN', reason: 'NO_BUDGET_DATA', periodMonth, items };
  return { status: worst(items.map((i) => i.status)), reason: null, periodMonth, items };
}

/**
 * Кунлик ҳисобот (тоза функция; Firestore'га шу объект + `generatedAt` ёзилади).
 * @param {object} p
 * @param {object} p.window — tashkentDayWindow() натижаси
 * @param {Object<string,{value:number|null, reason?:string}>} p.samples
 * @param {{items: Array<{name:string, executions:number}>|null, reason?: string}} p.top
 * @param {Array<object>} p.budgetStates
 * @param {object} p.config — resolveConfig() натижаси
 */
function buildDailyReport({ window, samples, top, budgetStates, config, generatedAtMs, pulse, robotHistory }) {
  const metrics = {};
  for (const key of METRIC_KEYS) metrics[key] = evaluateMetric((samples || {})[key], config.norms[key], config);
  const t = top || {};
  const topFunctions = Array.isArray(t.items)
    ? { status: 'OK', reason: null, items: t.items.slice(0, config.topFunctionsLimit) }
    : { status: 'UNKNOWN', reason: t.reason || 'NO_DATA', items: [] };
  const budget = evaluateBudgets(budgetStates, window.dateKey.slice(0, 7), config);
  const anomalies = METRIC_KEYS.filter((k) => metrics[k].status === 'ANOMALY');
  if (budget.status === 'ANOMALY') anomalies.push('budget');
  const reasons = [...METRIC_KEYS.map((k) => metrics[k].reason), topFunctions.reason];
  const monitoringStatus = reasons.some((r) => MONITORING_ERROR_REASONS.includes(r)) ? 'ERROR' : 'OK';
  const overallStatus = worst([...METRIC_KEYS.map((k) => metrics[k].status), budget.status]);
  const ownerActionRequired = overallStatus === 'ANOMALY' || overallStatus === 'HIGH'
    || monitoringStatus === 'ERROR' || budget.status === 'UNKNOWN';
  const pulseOut = normalizePulse(pulse);
  return {
    schemaVersion: SCHEMA_VERSION,
    date: window.dateKey,
    dayBasis: DAY_BASIS,
    windowStartMs: window.startMs,
    windowEndMs: window.endMs,
    windowStartIso: window.startIso,
    windowEndIso: window.endIso,
    metrics,
    topFunctions,
    budget,
    anomalies,
    overallStatus,
    monitoringStatus,
    ownerActionRequired,
    thresholds: {
      highFactor: config.highFactor,
      anomalyFactor: config.anomalyFactor,
      budgetHighBp: config.budgetHighBp,
      budgetAnomalyBp: config.budgetAnomalyBp,
      monthlyCostNorm: config.monthlyCostNorm,
    },
    configSource: config.source,
    configWarnings: config.warnings,
    notCovered: [...NOT_COVERED],
    pulse: pulseOut, // «Илова пульси» (эга 2026-12-25) — маълумот, ҳолатга таъсир қилмайди
    // «Робот» банди (эга 2026-12-26) — ўз ҳолати бор; умумий ҳолат/push'га таъсир ҚИЛМАЙДИ (умумий сигнал — gen1Executions).
    robot: evaluateRobot({
      top: t, history: robotHistory, gen1Executions: metrics.gen1Executions.value,
      activeUsers: pulseOut.activeUsers.value, config,
    }),
    generatedAtMs: Number.isSafeInteger(generatedAtMs) ? generatedAtMs : null,
  };
}

// ── Cloud Monitoring жавобини ўқиш (тоза) ──

function pointValue(p) {
  const v = (p && p.value) || {};
  if (v.int64Value != null) {
    const n = Number(v.int64Value);
    return Number.isFinite(n) ? n : null;
  }
  if (typeof v.doubleValue === 'number' && Number.isFinite(v.doubleValue)) return v.doubleValue;
  return null;
}

/** Нуқталар йиғиндиси: фақат тугаш вақти (start, end] ичида бўлганлари. Нуқта йўқ → null. */
function sumPoints(series, startMs, endMs) {
  let sum = 0;
  let count = 0;
  for (const s of Array.isArray(series) ? series : []) {
    for (const p of Array.isArray(s && s.points) ? s.points : []) {
      const endT = Date.parse((p.interval && p.interval.endTime) || '');
      const v = pointValue(p);
      if (!Number.isFinite(endT) || v == null || endT <= startMs || endT > endMs) continue;
      sum += v;
      count += 1;
    }
  }
  return count ? Math.round(sum) : null;
}

/** Функциялар бўйича гуруҳланган жавоб → ном → чақирувлар (тоза). */
function functionTotalsFrom(series, startMs, endMs) {
  const byName = new Map();
  for (const s of Array.isArray(series) ? series : []) {
    const name = String((s && s.resource && s.resource.labels && s.resource.labels.function_name) || '').slice(0, 100);
    if (!name) continue;
    const v = sumPoints([s], startMs, endMs);
    if (v == null) continue;
    byName.set(name, (byName.get(name) || 0) + v);
  }
  return byName;
}

/** Энг кўп чақирилган N та функция (цикл белгиси). */
function topFunctionsFrom(series, startMs, endMs, limit) {
  return [...functionTotalsFrom(series, startMs, endMs).entries()]
    .map(([name, executions]) => ({ name, executions }))
    .sort((a, b) => b.executions - a.executions || a.name.localeCompare(b.name))
    .slice(0, limit);
}

/**
 * Номлари берилган функциялар чақирувлари (тартиб — `names`). Жавобда қатори йўқ функция — 0 чақирув:
 * Monitoring чақирилмаган функция учун қатор қайтармайди (сўровнинг ўзи муваффақиятли бўлганда).
 */
function watchedFunctionsFrom(series, startMs, endMs, names) {
  const totals = functionTotalsFrom(series, startMs, endMs);
  return (Array.isArray(names) ? names : []).map((name) => ({ name, executions: totals.get(name) || 0 }));
}

// ── «Робот» банди (тоза) ──

/** Меъёр: олдинги кунлар (янгидан эскига) робот чақирувлари ўртачаси. Кун етмаса — `norm: null`. */
function robotBaseline(history) {
  const vals = (Array.isArray(history) ? history : [])
    .filter((v) => Number.isSafeInteger(v) && v >= 0)
    .slice(0, ROBOT_BASELINE_DAYS);
  if (vals.length < ROBOT_BASELINE_MIN_DAYS) return { norm: null, days: vals.length };
  return { norm: Math.round(vals.reduce((a, b) => a + b, 0) / vals.length), days: vals.length };
}

/**
 * Робот сервер чақирувлари ↔ меъёр (ҳолат қоидаси — умумий кўрсаткичлар билан БИР ХИЛ: highFactor / anomalyFactor).
 * Маълумот йўқ → UNKNOWN (0 ЭМАС). `shareBp` — барча gen1 чақирувларидаги улуш (1/10000), `perActiveUserX100` —
 * бир фаол фойдаланувчига чақирув × 100 (бутун сон; каср сақланмайди).
 */
function evaluateRobot({ top, history, gen1Executions, activeUsers, config }) {
  const t = top || {};
  const base = robotBaseline(history);
  const watched = Array.isArray(t.watched) ? t.watched : null;
  if (!watched) {
    return {
      status: 'UNKNOWN', reason: t.reason || 'NO_DATA', total: null, norm: base.norm, normDays: base.days,
      ratioPct: null, shareBp: null, perActiveUserX100: null, items: [],
    };
  }
  const items = watched
    .filter((w) => w && typeof w.name === 'string' && w.name && Number.isSafeInteger(w.executions) && w.executions >= 0)
    .map((w) => ({ name: w.name.slice(0, 100), executions: w.executions }));
  const total = items.reduce((a, b) => a + b.executions, 0);
  const m = evaluateMetric({ value: total }, base.norm, config);
  const all = Number.isSafeInteger(gen1Executions) && gen1Executions > 0 ? gen1Executions : null;
  const users = Number.isSafeInteger(activeUsers) && activeUsers > 0 ? activeUsers : null;
  return {
    status: m.status,
    reason: m.reason,
    total,
    norm: m.norm,
    normDays: base.days,
    ratioPct: m.ratioPct,
    shareBp: all == null ? null : Math.round((total * 10000) / all),
    perActiveUserX100: users == null ? null : Math.round((total * 100) / users),
    items,
  };
}

function monitoringReason(err) {
  const status = err && err.response && err.response.status;
  if (status === 401 || status === 403) return 'PERMISSION_DENIED';
  if (err && (err.code === 'ECONNABORTED' || err.code === 'ETIMEDOUT')) return 'TIMEOUT';
  if (err && err.code === 'AUTH_ERROR') return 'AUTH_ERROR';
  return 'API_ERROR';
}

/**
 * Monitoring REST мижози (ADC). Тестда `getAccessToken`/`httpGet` алмаштирилади.
 * Ўз харажати: кунига 7 та timeSeries.list чақируви (6 йиғинди + 1 «топ функциялар»).
 * Хато матнида ҳам, логда ҳам токен ЙЎҚ — фақат HTTP ҳолати/сабаб коди.
 */
function createMonitoringClient({ projectId, getAccessToken, httpGet, timeoutMs = MONITORING_TIMEOUT_MS }) {
  let tokenPromise = null;
  const token = () => {
    if (!tokenPromise) {
      tokenPromise = Promise.resolve().then(() => getAccessToken()).catch((e) => {
        tokenPromise = null;
        const err = new Error('ADC token unavailable');
        err.code = 'AUTH_ERROR';
        err.cause = e && e.code;
        throw err;
      });
    }
    return tokenPromise;
  };

  async function listAll(params) {
    const series = [];
    let pageToken = '';
    for (let page = 0; page < MAX_PAGES; page += 1) {
      const t = await token();
      const res = await httpGet(`${MONITORING_BASE}/projects/${encodeURIComponent(projectId)}/timeSeries`, {
        params: pageToken ? { ...params, pageToken } : params,
        headers: { Authorization: `Bearer ${t}` },
        timeout: timeoutMs,
      });
      const body = (res && res.data) || {};
      if (Array.isArray(body.timeSeries)) series.push(...body.timeSeries);
      pageToken = typeof body.nextPageToken === 'string' ? body.nextPageToken : '';
      if (!pageToken) break;
    }
    return series;
  }

  function baseParams(type, w) {
    return {
      filter: `metric.type = "${type}"`,
      'interval.startTime': w.startIso,
      'interval.endTime': w.endIso,
      'aggregation.alignmentPeriod': `${Math.round((w.endMs - w.startMs) / 1000)}s`,
      'aggregation.perSeriesAligner': 'ALIGN_SUM',
      'aggregation.crossSeriesReducer': 'REDUCE_SUM',
    };
  }

  return {
    /** Кун бўйи йиғинди. @returns {{value:number|null, reason:string|null}} */
    async sum(type, w) {
      if (!projectId) return { value: null, reason: 'PROJECT_UNKNOWN' };
      try {
        const series = await listAll(baseParams(type, w));
        const value = sumPoints(series, w.startMs, w.endMs);
        return value == null ? { value: null, reason: 'NO_DATA' } : { value, reason: null };
      } catch (e) {
        return { value: null, reason: monitoringReason(e), httpStatus: (e && e.response && e.response.status) || null };
      }
    },
    /** gen1 функциялари бўйича чақирувлар, камайиш тартибида. */
    async topFunctions(w, limit) {
      if (!projectId) return { items: null, reason: 'PROJECT_UNKNOWN' };
      try {
        const series = await listAll({
          ...baseParams(TOP_FUNCTIONS_TYPE, w),
          'aggregation.groupByFields': 'resource.label.function_name',
        });
        if (!series.length) return { items: null, reason: 'NO_DATA' };
        return {
          items: topFunctionsFrom(series, w.startMs, w.endMs, limit),
          watched: watchedFunctionsFrom(series, w.startMs, w.endMs, ROBOT_FUNCTIONS),
          reason: null,
        };
      } catch (e) {
        return { items: null, reason: monitoringReason(e), httpStatus: (e && e.response && e.response.status) || null };
      }
    },
  };
}

/** Firestore Timestamp → millis (callable жавоби JSON бўлсин). */
function toPlain(v) {
  if (v == null) return v;
  if (typeof v.toMillis === 'function') return v.toMillis();
  if (Array.isArray(v)) return v.map(toPlain);
  if (typeof v === 'object') {
    const out = {};
    for (const [k, x] of Object.entries(v)) out[k] = toPlain(x);
    return out;
  }
  return v;
}

/** Охирги ҳисобот қайси сана бўлиши керак (09:30 Тошкентгача — ўтган кунги ҳисобот ҳали бўлмаслиги мумкин). */
function expectedLatestDate(nowMs) {
  const t = new Date(nowMs + TASHKENT_OFFSET_MS);
  const minutes = t.getUTCHours() * 60 + t.getUTCMinutes();
  return tashkentDate(nowMs - (minutes < 9 * 60 + 30 ? 2 : 1) * DAY_MS);
}

// ══════════════════════ FIRESTORE ҚАТЛАМИ ══════════════════════

/**
 * Budget хабарини ёзиш — битта транзакцияда: тарих (`ops_budget_events/{messageId}`) + ҳолат.
 *  - шу messageId бор → 'duplicate', ҲЕЧ НАРСА ёзилмайди (Pub/Sub қайта етказиши);
 *  - хабар бузуқ → тарихга `valid: false` + хато коди (далил), ҳолат ўзгармайди;
 *  - эскироқ хабар (publishTime ҳолатдагидан кичик) → тарихга `applied: false`, ҳолат ўзгармайди.
 */
async function ingestBudgetMessage({ db, admin, message, messageId, publishTimeMs }) {
  const id = String(messageId || '');
  if (!id || id.includes('/') || id.length > 200) return { result: 'rejected', errorCode: 'BUDGET_MESSAGE_ID_INVALID' };
  const FV = admin.firestore.FieldValue;
  const pubMs = Number.isSafeInteger(publishTimeMs) ? publishTimeMs : Date.now();
  const parsed = parseBudgetMessage(message);
  const evRef = db.collection(COL_EVENTS).doc(id);
  return db.runTransaction(async (t) => {
    const ev = await t.get(evRef);
    if (ev.exists) return { result: 'duplicate' };
    if (!parsed.ok) {
      const raw = message && typeof message.data === 'string' ? message.data.slice(0, RAW_DATA_MAX) : '';
      t.create(evRef, {
        valid: false, applied: false, errorCode: parsed.errorCode, rawDataBase64: raw,
        publishTimeMs: pubMs, receivedAt: FV.serverTimestamp(),
      });
      return { result: 'rejected', errorCode: parsed.errorCode };
    }
    const v = parsed.value;
    const stRef = db.collection(COL_STATE).doc(stateDocId(v));
    const st = await t.get(stRef);
    const prevMs = st.exists ? Number((st.data() || {}).lastPublishTimeMs) || 0 : 0;
    const apply = pubMs >= prevMs;
    t.create(evRef, {
      ...v, valid: true, applied: apply, ...(apply ? {} : { skipReason: 'STALE' }),
      publishTimeMs: pubMs, receivedAt: FV.serverTimestamp(),
    });
    if (apply) {
      t.set(stRef, {
        ...v,
        usedBp: usedBpOf(v.costMinor, v.budgetMinor),
        lastMessageId: id,
        lastPublishTimeMs: pubMs,
        messagesApplied: FV.increment(1),
        updatedAt: FV.serverTimestamp(),
      }, { merge: true });
    }
    return { result: apply ? 'applied' : 'stale', stateId: stRef.id, periodMonth: v.periodMonth };
  });
}

/** «Илова пульси» калитлари (эга 2026-12-25) — илова `kOpsPulseKeys` билан бир хил тартиб. */
const PULSE_KEYS = Object.freeze(['newUsers', 'orders', 'smOrders', 'activeUsers']);
const COL_USERS = 'users';
const COL_ORDER_INDEX = 'order_index'; // барча модуллар индекси (order_index.js SOURCES + restaurant/business)
const COL_ORDERS = 'orders';
const SM_ORDER_TYPE = 'platform'; // supermarket.js placeSupermarketOrder: type 'platform' + subtype 'supermarket'
const SM_ORDER_SUBTYPE = 'supermarket';
const PULSE_SELECT_MAX = 5000; // platform буюртмалари/кун шундан ошса — ўқиш қимматлашади → TOO_MANY (сон эмас)

function pulseItem(value, reason) {
  return { value: Number.isSafeInteger(value) ? value : null, reason: reason || null };
}

/** Пульсни тўлиқ шаклга келтиради (тоза): йўқ калит → value null + NO_DATA (0 ЭМАС). */
function normalizePulse(raw) {
  const p = raw && typeof raw === 'object' ? raw : {};
  const out = {};
  for (const k of PULSE_KEYS) {
    const v = p[k] && typeof p[k] === 'object' ? p[k] : null;
    out[k] = v && Number.isSafeInteger(v.value) ? pulseItem(v.value, null) : pulseItem(null, (v && v.reason) || 'NO_DATA');
  }
  return out;
}

/**
 * «Илова пульси» — кечаги (Тошкент куни) сонлар. users/order_index: count() (1 ўқиш / 1000 индекс ёзуви, битта майдон
 * оралиғи — композит индекс керак эмас); супермаркет: orders type=platform + createdAt оралиғи (мавжуд индекс
 * (type, createdAt)), select('subtype') — N ўқиш (N = кечаги platform буюртмалари). Хато → null + reason, 0 ЭМАС.
 * activeUsers — users.lastActiveAt ≥ window.startMs, юқори чегарасиз (кеча фаол бўлиб бугун ҳам кирган — бугунги вақт
 * билан, бир марта саналади); count 0 бўлса битта тешув сўрови (майдон умуман борми): бор → 0, йўқ → NOT_TRACKED.
 */
async function loadPulse({ db, admin, window }) {
  const Ts = admin.firestore.Timestamp;
  const from = Ts.fromMillis(window.startMs);
  const to = Ts.fromMillis(window.endMs);
  const count = async (q) => {
    try {
      const s = await q.count().get();
      const n = s.data().count;
      return Number.isSafeInteger(n) ? pulseItem(n, null) : pulseItem(null, 'NO_DATA');
    } catch (e) {
      return pulseItem(null, 'QUERY_FAILED');
    }
  };
  const smOrders = async () => {
    try {
      const s = await db.collection(COL_ORDERS).where('type', '==', SM_ORDER_TYPE)
        .where('createdAt', '>=', from).where('createdAt', '<', to)
        .select('subtype').limit(PULSE_SELECT_MAX).get();
      if (s.size >= PULSE_SELECT_MAX) return pulseItem(null, 'TOO_MANY');
      return pulseItem(s.docs.filter((d) => (d.data() || {}).subtype === SM_ORDER_SUBTYPE).length, null);
    } catch (e) {
      return pulseItem(null, 'QUERY_FAILED');
    }
  };
  const activeUsers = async () => {
    try {
      const n = (await db.collection(COL_USERS).where('lastActiveAt', '>=', from).count().get()).data().count;
      if (!Number.isSafeInteger(n)) return pulseItem(null, 'NO_DATA');
      if (n > 0) return pulseItem(n, null);
      // 0 — ҳақиқийми ёки майдон ҳали ёзилмайдими (эски клиентлар)? Битта тешув ўқиш (фақат ҳужжат ID).
      const any = await db.collection(COL_USERS).where('lastActiveAt', '>', Ts.fromMillis(0)).select().limit(1).get();
      return any.size > 0 ? pulseItem(0, null) : pulseItem(null, 'NOT_TRACKED');
    } catch (e) {
      return pulseItem(null, 'QUERY_FAILED');
    }
  };
  const [newUsers, orders, sm, active] = await Promise.all([
    count(db.collection(COL_USERS).where('createdAt', '>=', from).where('createdAt', '<', to)),
    count(db.collection(COL_ORDER_INDEX).where('createdAt', '>=', from).where('createdAt', '<', to)),
    smOrders(),
    activeUsers(),
  ]);
  return { newUsers, orders, smOrders: sm, activeUsers: active };
}

async function loadConfig(db) {
  const snap = await db.collection(CONFIG_DOC[0]).doc(CONFIG_DOC[1]).get();
  return resolveConfig(snap.exists ? (snap.data() || {}) : null);
}

/**
 * «Робот» банди меъёри учун: шу кундан ОЛДИНГИ ҳисоботлардаги робот чақирувлари (янгидан эскига; банд йўқ эски
 * ҳисобот → null, ўртачага кирмайди). Ўқиш хатоси → [] (меъёр йўқ; ҳисобот тўхтамайди). Кунига ≤7 ўқиш.
 */
async function loadRobotHistory({ db, dateKey }) {
  try {
    const s = await db.collection(COL_REPORTS)
      .where('date', '<', dateKey).orderBy('date', 'desc').limit(ROBOT_BASELINE_DAYS).get();
    return s.docs.map((d) => {
      const r = (d.data() || {}).robot;
      return r && Number.isSafeInteger(r.total) ? r.total : null;
    });
  } catch (e) {
    return [];
  }
}

/**
 * Кунлик ҳисоботни тузиш ва ёзиш (`ops_daily_reports/{date}` — тўлиқ алмаштириш, идемпотент).
 * @param {object} p
 * @param {string} [p.dateKey] — сукут: «кеча» (Тошкент), `nowMs` га нисбатан
 */
async function runDailyReport({ db, admin, monitoring, nowMs = Date.now(), dateKey }) {
  const key = dateKey || yesterdayKey(nowMs);
  const window = tashkentDayWindow(key);
  if (!window) throw new Error(`DATE_KEY_INVALID:${key}`);
  const config = await loadConfig(db);
  const [sampleList, top, budgetSnap, pulse, robotHistory] = await Promise.all([
    Promise.all(METRICS.map((m) => monitoring.sum(m.type, window))),
    monitoring.topFunctions(window, config.topFunctionsLimit),
    db.collection(COL_STATE).where('periodMonth', '==', key.slice(0, 7)).limit(10).get(),
    loadPulse({ db, admin, window }),
    loadRobotHistory({ db, dateKey: key }),
  ]);
  const samples = {};
  METRICS.forEach((m, i) => { samples[m.key] = sampleList[i]; });
  const report = buildDailyReport({
    window, samples, top, budgetStates: budgetSnap.docs.map((d) => d.data() || {}), config, generatedAtMs: nowMs, pulse,
    robotHistory,
  });
  await db.collection(COL_REPORTS).doc(key).set({
    ...report, generatedAt: admin.firestore.FieldValue.serverTimestamp(),
  });
  return report;
}

// ══════════════════════ ULANISH ══════════════════════

function attachOpsCostReport(exportsObj, deps) {
  const { functions, db, admin, callerPhone, canonicalUid } = deps;
  const HttpsError = functions.https.HttpsError;
  const now = () => (deps.nowMs ? deps.nowMs() : Date.now());
  const log = (o) => console.log(JSON.stringify({ module: MODULE, ...o }));
  const fail = (status, key, code) => new HttpsError(status, messagesOf(key).uz_Cyrl, { code, messages: messagesOf(key) });
  /** Ҳар функцияга ЯНГИ builder (умумий builder объекти ЙЎҚ — minInstances/timeout мероси бўлмасин). */
  const fresh = (opts) => functions.runWith({ ...opts });

  const monitoringFactory = deps.monitoringFactory || (() => createMonitoringClient({
    projectId: process.env.GCLOUD_PROJECT || process.env.GCP_PROJECT
      || (admin.app().options && admin.app().options.projectId) || '',
    // ADC: Cloud Functions'да — metadata server (функциянинг runtime service account'и).
    getAccessToken: async () => {
      const tok = await admin.credential.applicationDefault().getAccessToken();
      return tok && tok.access_token;
    },
    // eslint-disable-next-line global-require
    httpGet: (url, cfg) => require('axios').get(url, cfg),
  }));

  /**
   * Ким: телефон ТОКЕНИ (канон 998…); рухсат: эга рақами (OPS_REPORT_OWNER_PHONES, ҳар қандай роль, `users`
   * ўқилмайди) ЁКИ `users/{uid}.role` ∈ ALLOWED_ROLES (superadmin, admin). dispatcher, finance, user, аноним — йўқ.
   * Эга 2026-12-25 «ҳа» (админларга ҳам очиш). Роль фақат users ҳужжатидан — клиент юборганига ишонилмайди.
   */
  async function requireOpsAdmin(context) {
    if (!context || !context.auth) throw fail('unauthenticated', 'UNAUTHENTICATED', 'AUTH_REQUIRED');
    const uid = canonicalUid(callerPhone(context));
    if (!uid || uid.length < 12) throw fail('unauthenticated', 'UNAUTHENTICATED', 'PHONE_TOKEN_REQUIRED');
    if (OPS_REPORT_OWNER_PHONES.includes(uid)) return { uid, role: 'owner_phone' };
    const snap = await db.collection('users').doc(uid).get();
    const role = String((snap.data() || {}).role || 'user').trim().toLowerCase();
    if (!ALLOWED_ROLES.includes(role)) throw fail('permission-denied', 'FORBIDDEN', 'OPS_REPORT_FORBIDDEN');
    return { uid, role };
  }

  // 1. Budget → Pub/Sub. Retry ЙЎҚ (failurePolicy берилмаган): Google ҳолатни кунига бир неча марта
  //    қайта юборади, йўқолган битта хабар зарарсиз; retry цикли хавфи йўқ.
  exportsObj.onBillingBudgetAlert = fresh({ timeoutSeconds: 60, memory: '256MB', maxInstances: 2 })
    .pubsub.topic(BUDGET_TOPIC)
    .onPublish(async (message, context) => {
      const started = Date.now();
      const messageId = (context && context.eventId) || '';
      try {
        const res = await ingestBudgetMessage({
          db, admin, message: { data: message && message.data, attributes: message && message.attributes },
          messageId, publishTimeMs: Date.parse((context && context.timestamp) || ''),
        });
        log({
          action: 'onBillingBudgetAlert', result: res.result, errorCode: res.errorCode || null,
          stateId: res.stateId || null, messageId, durationMs: Date.now() - started,
        });
      } catch (e) {
        log({
          action: 'onBillingBudgetAlert', result: 'error', errorCode: 'BUDGET_INGEST_FAILED',
          messageId, durationMs: Date.now() - started,
        });
      }
      return null;
    });

  // 2. Кунлик ҳисобот — 09:00 Тошкент, «кеча» (Тошкент куни).
  // Жадвал чегараси ягона манбадан (function_caps.js SCHEDULER = 1). Мавзу trigger'и (юқорида) 2 — ўз
  // қарори, TRIGGER чегарасидан паст.
  /**
   * Эга рақам(лар)ига push + «Хабарлар» банди (эга 2026-12-25). `notifyUserInApp` (index.js) admin_news'ни
   * `pushDirect: true` билан ёзади ва FCM'ни ўзи юборади — `onAdminNewsCreate` push'ни такрорламайди (цикл йўқ).
   * Детерминистик `NEWS_DOC_ID`: кечаги банд алмашади (коллекция ўсмайди). Тил — users.appLang (1 ўқиш).
   * Қайтаради: нечта юборилди (0 — notifier йўқ ёки хато; хато ҳисоботни ТЎХТАТМАЙДИ).
   */
  async function notifyOwners(textOf, dateKey) {
    if (typeof deps.notifyUserInApp !== 'function') {
      log({ action: 'opsCostReportDaily.notify', result: 'skipped', errorCode: 'NO_NOTIFIER', date: dateKey });
      return 0;
    }
    let sent = 0;
    for (const phone of OPS_REPORT_OWNER_PHONES) {
      try {
        const lang = await i18n.langOfPhone(db, phone);
        const txt = textOf(lang);
        await deps.notifyUserInApp({
          userId: phone, title: txt.title, body: txt.body, category: 'info',
          source: NEWS_SOURCE, dataType: NEWS_SOURCE, screen: NEWS_SOURCE,
          extraNews: { reportDate: dateKey }, // ҳолат ЙЎҚ: admin_news'ни админлар ҳам ўқийди (эга 2026-12-25)
          extraData: { date: dateKey, status: txt.status },
          newsDocId: NEWS_DOC_ID,
        });
        sent += 1;
      } catch (e) {
        log({ action: 'opsCostReportDaily.notify', result: 'error', errorCode: 'NOTIFY_FAILED', date: dateKey, user: phone.slice(-4) });
      }
    }
    log({ action: 'opsCostReportDaily.notify', result: 'ok', date: dateKey, sent, recipients: OPS_REPORT_OWNER_PHONES.length });
    return sent;
  }

  exportsObj.opsCostReportDaily = fresh(fnCaps.scheduler({ timeoutSeconds: 120, memory: '256MB' }))
    .pubsub.schedule(SCHEDULE)
    .timeZone(TIME_ZONE)
    .onRun(async () => {
      const started = Date.now();
      const dateKey = yesterdayKey(now());
      // Такрор-гард: шу кун учун push аллақачон кетган бўлса (retry/қайта ишга тушиш) — иккинчиси йўқ.
      // `runDailyReport` ҳужжатни ТЎЛИҚ алмаштиради (C7 шартномаси), шунинг учун белги ОЛДИН ўқилади ва
      // кейин қайта ёзилади (merge). Ўқиш хатоси — гард йўқ деб ҳисобланади (push муҳимроқ).
      let notifiedAtMs = null;
      try {
        const prev = await db.collection(COL_REPORTS).doc(dateKey).get();
        const v = prev.exists ? (prev.data() || {}).notifiedAtMs : null;
        if (Number.isSafeInteger(v) && v > 0) notifiedAtMs = v;
      } catch (e) {
        log({ action: 'opsCostReportDaily.notify', result: 'warn', errorCode: 'NOTIFY_GUARD_READ_FAILED', date: dateKey });
      }
      let report = null;
      try {
        report = await runDailyReport({ db, admin, monitoring: monitoringFactory(), nowMs: now() });
        log({
          action: 'opsCostReportDaily', result: 'ok', date: report.date, overallStatus: report.overallStatus,
          monitoringStatus: report.monitoringStatus, anomalies: report.anomalies,
          reasons: METRIC_KEYS.map((k) => report.metrics[k].reason).filter(Boolean),
          robotStatus: report.robot.status, robotTotal: report.robot.total,
          durationMs: Date.now() - started,
        });
      } catch (e) {
        log({
          action: 'opsCostReportDaily', result: 'error', errorCode: 'OPS_REPORT_BUILD_FAILED',
          durationMs: Date.now() - started,
        });
        // Эга билсин: ҳисобот тузилмади (гардсиз — ҳужжат йўқ; кунлик жадвалда retry йўқ, такрор камдан-кам).
        if (notifiedAtMs == null) await notifyOwners((lang) => reportFailedPushText(dateKey, lang), dateKey);
        return null;
      }
      try {
        if (notifiedAtMs == null) {
          const sent = await notifyOwners((lang) => reportPushText(report, lang), report.date);
          if (sent > 0) notifiedAtMs = now();
        } else {
          log({ action: 'opsCostReportDaily.notify', result: 'skipped', errorCode: 'ALREADY_NOTIFIED', date: report.date });
        }
        if (notifiedAtMs != null) {
          await db.collection(COL_REPORTS).doc(report.date).set({ notifiedAtMs }, { merge: true });
        }
      } catch (e) {
        log({ action: 'opsCostReportDaily.notify', result: 'error', errorCode: 'NOTIFY_MARK_FAILED', date: report.date });
      }
      try {
        if (typeof deps.notifyReport === 'function') {
          await deps.notifyReport(report);
        }
      } catch (e) {
        log({ action: 'opsCostReportDaily.notify', result: 'error', errorCode: 'NOTIFY_HOOK_FAILED' });
      }
      return null;
    });

  // 3. Ўқиш — эга рақами ёки admin/superadmin (Профил қатори ва админ панел бўлими; эга 2026-12-25 «ҳа»).
  exportsObj.getOpsCostReport = fresh({ timeoutSeconds: 30, memory: '256MB' })
    .https.onCall(async (data, context) => {
      const started = Date.now();
      const { uid, role } = await requireOpsAdmin(context);
      try {
        const [reportsSnap, budgetSnap, config] = await Promise.all([
          db.collection(COL_REPORTS).orderBy('date', 'desc').limit(REPORT_HISTORY_DAYS).get(),
          db.collection(COL_STATE).orderBy('lastPublishTimeMs', 'desc').limit(10).get(),
          loadConfig(db),
        ]);
        const reports = reportsSnap.docs.map((d) => toPlain(d.data() || {}));
        const states = budgetSnap.docs.map((d) => d.data() || {});
        const latestPeriod = states.length ? String(states[0].periodMonth || '') : '';
        const budgets = latestPeriod ? evaluateBudgets(states, latestPeriod, config).items : [];
        const nowMs = now();
        const expected = expectedLatestDate(nowMs);
        const latestDate = reports.length ? String(reports[0].date || '') : '';
        log({
          action: 'getOpsCostReport', result: 'ok', userId: `***${uid.slice(-4)}`, role,
          reports: reports.length, durationMs: Date.now() - started,
        });
        return {
          ok: true,
          canView: true,
          schemaVersion: SCHEMA_VERSION,
          dayBasis: DAY_BASIS,
          reports,
          budgets,
          budgetPeriodMonth: latestPeriod || null,
          expectedLatestDate: expected,
          reportStale: !latestDate || latestDate < expected,
          serverNowMs: nowMs,
        };
      } catch (e) {
        log({
          action: 'getOpsCostReport', result: 'error', errorCode: 'OPS_REPORT_READ_FAILED',
          userId: `***${uid.slice(-4)}`, durationMs: Date.now() - started,
        });
        throw fail('internal', 'INTERNAL', 'OPS_REPORT_READ_FAILED');
      }
    });

  return { requireOpsAdmin, runDailyReport: (o) => runDailyReport({ db, admin, ...o }) };
}

module.exports = {
  attachOpsCostReport,
  // тестлар ва tools учун
  MODULE, BUDGET_TOPIC, COL_EVENTS, COL_STATE, COL_REPORTS, CONFIG_DOC, OPS_REPORT_OWNER_PHONES, ALLOWED_ROLES,
  NEWS_DOC_ID, NEWS_SOURCE, PUSH_BODY_MAX, PUSH_TEXT, reportPushText, reportFailedPushText,
  PULSE_KEYS, SM_ORDER_TYPE, SM_ORDER_SUBTYPE, PULSE_SELECT_MAX, normalizePulse, loadPulse,
  SCHEDULE, TIME_ZONE,
  METRICS, METRIC_KEYS, DEFAULT_CONFIG, NOT_COVERED, REPORT_HISTORY_DAYS,
  currencyExponent, decimalToScaledInt, toMinorUnits, tashkentDate, yesterdayKey, tashkentDayWindow,
  periodMonthOf, parseBudgetMessage, stateDocId, usedBpOf, resolveConfig, evaluateMetric, evaluateBudgets,
  buildDailyReport, pointValue, sumPoints, topFunctionsFrom, createMonitoringClient, toPlain, expectedLatestDate,
  ROBOT_FUNCTIONS, ROBOT_BASELINE_DAYS, ROBOT_BASELINE_MIN_DAYS, functionTotalsFrom, watchedFunctionsFrom,
  robotBaseline, evaluateRobot, loadRobotHistory,
  ingestBudgetMessage, runDailyReport, messagesOf,
};
