/**
 * «Таклиф бонуси» — шахсий ҳавола орқали келган ҳар бир ЯНГИ фойдаланувчи учун таклиф қилувчига AVA бонуси
 * (эга 2026-12-26: «1-вариант» — «шахсий ҳавола орқали келиб рўйхатдан ўтган ҳар бир янги одам учун»; бир кишига чеклов
 * ва умумий бюджет — «админ ҳал қилсин»). Сервер қисми; илова тугмалари — алоҳида.
 *
 *   • Конфиг — `incentive_programs/ava_invite_bonus` (версияли, admin_audit before/after; таҳрир фақат superadmin).
 *     Сукут: stage `off`; `amount`, `maxPerInviter`, `budgetTotal`, `budgetDaily` — СУКУТ ЙЎҚ (админ киритмагунча тўлов йўқ).
 *   • Ҳавола — `<publicBase>/r/<code>`; код тасодифий (телефон/uid'дан ҳосил қилинмайди), бир марта яратилади.
 *   • `claimInvite` — ТАКЛИФ ҚИЛИНГАН одамнинг иловаси рўйхатдан кейин чақиради. Қоидалар (ҳаммаси серверда):
 *       код мавжуд · ўзини ўзи эмас · ҳисоб янги (Auth яратилган вақт ≤ newUserWindowHours ва код яратилганидан КЕЙИН) ·
 *       бир одам — умрда битта даъво (ҳужжат id = шахс калити) · бир қурилма — битта даъво (мавжуд
 *       `incentive_device_claims` механизми), қурилма таклиф қилувчиники ёки эски ҳисобга боғланган бўлса — ҳисобга ўтмайди ·
 *       босқич ТАКЛИФ ҚИЛУВЧИга рухсат бериши керак (бўлмаса — рад, ҳеч нарса ёзилмайди).
 *     Бонус ИККАЛА рақам ҳам Telegram орқали тасдиқланганда берилади; акс ҳолда даъво `pending` — кейинги `claimInvite`
 *     чақирувида ёки рақам тасдиқланганда (мавжуд users trigger'и, `onPhoneVerified`) берилади.
 *   • Грант — мавжуд рағбат двигатели (incentive_grants / incentive_ledger / users.incentiveBalance), битта транзакцияда:
 *     бир кишига чеклов, умумий ва кунлик бюджет, тўхтатиш. Такрор/параллел чақирув — битта грант.
 *
 * Коллекциялар (ҳаммаси мижоз учун ЁПИҚ — firestore.rules):
 *   invite_bonus_codes/{code}            — код → эгаси (ownerKey, ownerAuthUid, createdAtMs)
 *   invite_bonus_owners/{personKey}      — эгаси → код + ҳисоблагич (rewardedCount, rewardedAmount)
 *   invite_bonus_claims/{inviteeKey}     — даъво (create-only id = таклиф қилинганнинг шахс калити): pending | granted
 *   incentive_device_claims/ava_invite_{deviceKey} — қурилма даъвоси (мавжуд коллекция)
 *   incentive_grants/ava_invite_{15 тасодифий рақам} — грант (uid = ТАКЛИФ ҚИЛУВЧИ; id ва майдонларда таклиф
 *     қилинганнинг рақами ЙЎҚ — грантни эгаси ўқий олади, §40); incentive_ledger/grant_{grantId}
 *   incentive_budget_days/ava_invite_bonus_{YYYYMMDD} — кунлик бюджет (мавжуд схема, Тошкент куни)
 *   incentive_program_versions/ava_invite_bonus_v{n}, admin_audit — конфиг тарихи
 *
 * Пул — бутун сўм (§8). Логда телефон тўлиқ чиқмайди (§24, §40).
 */
'use strict';

const crypto = require('crypto');
const inc = require('./incentives');
const fb = require('./family_bonus');
const deviceKeys = require('./device_binding_keys');
const tree = require('./tree_family');

const CONFIG_ID = inc.INVITE_BONUS_ID;
/** Грант ва қурилма даъвоси id префикси (`ava_invite_…`). */
const GRANT_PREFIX = 'ava_invite';
const CODES = 'invite_bonus_codes';
const OWNERS = 'invite_bonus_owners';
const CLAIMS = 'invite_bonus_claims';
const DEVICE_BINDINGS = 'device_bindings';
const STAGES = inc.STAGES;
/** Сарф доираси — оилавий рўйхат бонуси билан бир хил (Супермаркет бакети). */
const BUCKET = 'supermarket';
const BONUS_KIND = 'invite';

// Код: 10 белги, Crockford base32 (i, l, o, u йўқ) — 32^10 ≈ 1.1e15; телефон/uid билан боғлиқ эмас.
const CODE_ALPHABET = '0123456789abcdefghjkmnpqrstvwxyz';
const CODE_LEN = 10;
const CODE_RE = /^[0-9a-hjkmnp-tv-z]{10}$/;
const CODE_ATTEMPTS = 5;
const REFERRER_KEY = 'ava_ref';
const PAGE_PATH = '/r';

const PERSON_RE = /^998\d{9}$/;
const DISTRICT_RE = /^[A-Za-z0-9_-]{2,60}$/; // incentives.js ID_RE (pilotDistrictIds)
const LIST_MAX = 50; // incentives.js validateProgram (internalPhones / pilotDistrictIds)
const MAX_AMOUNT = 10000000; // incentives.js MAX_AMOUNT
const MAX_BUDGET = 100000000000; // incentives.js validateProgram (budgetTotal)
const MAX_PER_INVITER = 1000000;
const MAX_WINDOW_HOURS = 8760;
const HOUR_MS = 3600000;
const DAY_MS = 86400000;
/** Рақам тасдиқланганда бир йўла қайта кўриладиган кутаётган даъволар (trigger вақтини чеклаш). */
const HOOK_BATCH = 50;

/** Қайта уриниш фойдасиз бўлган радлар (илова сақланган кодни ўчиради). */
const FINAL_CODES = Object.freeze(['INVALID_CODE', 'SELF_INVITE', 'ALREADY_CLAIMED', 'NOT_NEW_USER', 'REGISTERED_BEFORE_INVITE',
  'SAME_DEVICE_AS_INVITER', 'DEVICE_TAKEN', 'DEVICE_NOT_NEW', 'INVITER_NOT_FOUND']);
/** Даъво ёзилган, лекин бонус ҳали берилмаган сабаблар (`pendingReason`). */
const PENDING_REASONS = Object.freeze(['INVITEE_NOT_VERIFIED', 'INVITER_NOT_VERIFIED', 'INVITER_CAP_REACHED', 'BUDGET_EXHAUSTED',
  'DAILY_BUDGET_EXHAUSTED', 'PROGRAM_OFF', 'NOT_IN_STAGE', 'PROGRAM_NOT_CONFIGURED', 'GRANTS_PAUSED', 'INVITER_NOT_FOUND']);

// ══════════════════════ СОФ ФУНКЦИЯЛАР ══════════════════════

const isObj = (v) => v !== null && typeof v === 'object' && !Array.isArray(v);
const isInt = (v, min, max) => Number.isSafeInteger(v) && v >= min && v <= max;

function vErr(path) {
  const e = new Error(`VALIDATION_${path}`);
  e.code = `VALIDATION_${path}`;
  return e;
}

/** Сукут қийматлари. Пул майдонлари — null (сукут ЙЎҚ); муддат ва буюртма улуши — оилавий бонус сукути (ягона манба). */
function defaultConfig() {
  const spend = fb.defaultConfig(0).spend;
  return {
    stage: 'off', amount: null, maxPerInviter: null, budgetTotal: null, budgetDaily: null,
    validityDays: spend.validityDays, maxOrderSharePct: spend.maxOrderSharePct, newUserWindowHours: 72,
    testerIds: [], pilotDistrictIds: [], paused: false,
  };
}

const CONFIG_KEYS = Object.freeze(Object.keys(defaultConfig()));

function cleanList(v, re, path, norm) {
  if (v === undefined) return [];
  if (!Array.isArray(v) || v.length > LIST_MAX) throw vErr(path);
  const out = [];
  for (const raw of v) {
    if (typeof raw !== 'string') throw vErr(path);
    const x = norm ? norm(raw) : raw.trim();
    if (!x || !re.test(x)) throw vErr(path);
    if (!out.includes(x)) out.push(x);
  }
  return out.sort();
}

/**
 * Админ киритган конфигни текшириш (соф). Номаълум калит, float, манфий, чегарадан ташқари — `VALIDATION_<майдон>`.
 * Мажбурий: stage, amount, maxPerInviter, budgetTotal, budgetDaily (0 — кунлик чекловсиз; акс ҳолда amount…budgetTotal —
 * incentives.js validateProgram қоидаси). Ихтиёрий (йўқ бўлса сукут): validityDays, maxOrderSharePct, newUserWindowHours,
 * testerIds, pilotDistrictIds, paused. → тоза конфиг.
 */
function validateInviteBonusConfig(input) {
  const c = input;
  if (!isObj(c)) throw vErr('config');
  for (const k of Object.keys(c)) if (!CONFIG_KEYS.includes(k)) throw vErr(k);
  const def = defaultConfig();
  if (typeof c.stage !== 'string' || !STAGES.includes(c.stage)) throw vErr('stage');
  if (!isInt(c.amount, 1, MAX_AMOUNT)) throw vErr('amount');
  if (!isInt(c.maxPerInviter, 1, MAX_PER_INVITER)) throw vErr('maxPerInviter');
  if (!isInt(c.budgetTotal, c.amount, MAX_BUDGET)) throw vErr('budgetTotal');
  if (!isInt(c.budgetDaily, 0, MAX_BUDGET)) throw vErr('budgetDaily');
  if (c.budgetDaily !== 0 && (c.budgetDaily < c.amount || c.budgetDaily > c.budgetTotal)) throw vErr('budgetDaily');
  const opt = (k, min, max) => {
    if (c[k] === undefined) return def[k];
    if (!isInt(c[k], min, max)) throw vErr(k);
    return c[k];
  };
  if (c.paused !== undefined && typeof c.paused !== 'boolean') throw vErr('paused');
  return {
    stage: c.stage, amount: c.amount, maxPerInviter: c.maxPerInviter, budgetTotal: c.budgetTotal, budgetDaily: c.budgetDaily,
    validityDays: opt('validityDays', 1, 3650), maxOrderSharePct: opt('maxOrderSharePct', 1, 100),
    newUserWindowHours: opt('newUserWindowHours', 1, MAX_WINDOW_HOURS),
    testerIds: cleanList(c.testerIds, PERSON_RE, 'testerIds', (x) => fb.personKeyOf(x) || ''),
    pilotDistrictIds: cleanList(c.pilotDistrictIds, DISTRICT_RE, 'pilotDistrictIds'),
    paused: c.paused === true,
  };
}

/** Сақланган ҳужжат → таҳрирланадиган конфиг. Йўқ/бузуқ ихтиёрий майдон — сукут; йўқ/бузуқ пул майдони — null. */
function editableOf(doc) {
  const d = isObj(doc) ? doc : {};
  const def = defaultConfig();
  const intOr = (v, min, max, dflt) => (isInt(v, min, max) ? v : dflt);
  const list = (v, re) => (Array.isArray(v) ? [...new Set(v.filter((x) => typeof x === 'string' && re.test(x)))].sort() : []);
  return {
    stage: STAGES.includes(d.stage) ? d.stage : def.stage,
    amount: intOr(d.amount, 1, MAX_AMOUNT, null),
    maxPerInviter: intOr(d.maxPerInviter, 1, MAX_PER_INVITER, null),
    budgetTotal: intOr(d.budgetTotal, 1, MAX_BUDGET, null),
    budgetDaily: intOr(d.budgetDaily, 0, MAX_BUDGET, null),
    validityDays: intOr(d.validityDays, 1, 3650, def.validityDays),
    maxOrderSharePct: intOr(d.maxOrderSharePct, 1, 100, def.maxOrderSharePct),
    newUserWindowHours: intOr(d.newUserWindowHours, 1, MAX_WINDOW_HOURS, def.newUserWindowHours),
    testerIds: list(d.testerIds, PERSON_RE), pilotDistrictIds: list(d.pilotDistrictIds, DISTRICT_RE),
    paused: d.paused === true,
  };
}

/** Тўлов учун созланганми: тўртта пул майдони ҳам киритилган ва ўзаро мос. */
function payable(c) {
  return !!c && c.amount != null && c.maxPerInviter != null && c.budgetTotal != null && c.budgetDaily != null
    && c.budgetTotal >= c.amount && (c.budgetDaily === 0 || c.budgetDaily >= c.amount);
}

/**
 * Дастур ТАКЛИФ ҚИЛУВЧИ учун очиқми (соф). Босқич — incentives.stageGate (ягона манба): internal — фақат `testerIds`;
 * pilot — `testerIds` ёки таклиф қилувчининг тумани `pilotDistrictIds`да; public — ҳамма.
 * → null (очиқ) ёки PROGRAM_OFF | NOT_IN_STAGE | PROGRAM_NOT_CONFIGURED | GRANTS_PAUSED.
 */
function gateOf(cfgDoc, inviterKey, inviterData) {
  if (!isObj(cfgDoc) || cfgDoc.kind !== CONFIG_ID || !STAGES.includes(cfgDoc.stage)) return 'PROGRAM_OFF';
  const c = editableOf(cfgDoc);
  const stage = inc.stageGate({ stage: c.stage, internalPhones: c.testerIds, pilotDistrictIds: c.pilotDistrictIds },
    inviterData || {}, { uid: inviterKey });
  if (stage) return stage;
  if (!payable(c)) return 'PROGRAM_NOT_CONFIGURED';
  if (c.paused) return 'GRANTS_PAUSED';
  return null;
}

/** Кирган код → канон (кичик ҳарф) ёки '' (нотўғри шакл). */
function normCode(raw) {
  const s = String(raw == null ? '' : raw).trim().toLowerCase();
  return CODE_RE.test(s) ? s : '';
}
function newCode() {
  const bytes = crypto.randomBytes(CODE_LEN);
  let out = '';
  for (let i = 0; i < CODE_LEN; i++) out += CODE_ALPHABET[bytes[i] & 31];
  return out;
}
/** Грант id суффикси: 15 тасодифий рақам (adminRevokeIncentiveGrant id қолипи `…_\d{9,15}` билан мос; рақам эмас). */
function newGrantSuffix() {
  let out = '';
  for (let i = 0; i < 15; i++) out += String(crypto.randomInt(0, 10));
  return out;
}

/** Ҳавола ва Play URL (Install Referrer `ava_ref=<code>`, URL-кодланган). Код нотўғри — оддий URL. */
function inviteUrlOf(publicBase, code) {
  const c = normCode(code);
  const base = String(publicBase == null ? '' : publicBase).replace(/\/+$/, '');
  return c ? `${base}${PAGE_PATH}/${c}` : base;
}
function playUrlWithCode(playUrl, code) {
  const c = normCode(code);
  return c ? tree.playUrlWithReferrer(playUrl, `${REFERRER_KEY}=${c}`) : String(playUrl == null ? '' : playUrl).trim();
}

const PAGE_TEXTS = Object.freeze({
  uz: {
    title: 'AVA иловасига таклиф',
    body: 'AVA иловасини ўрнатинг ва рўйхатдан ўтинг — кундалик хизматлар битта иловада.',
  },
  ru: {
    title: 'Приглашение в приложение AVA',
    body: 'Установите приложение AVA и зарегистрируйтесь — повседневные услуги в одном приложении.',
  },
});

/**
 * `/r/<code>` саҳифаси (соф): умумий OG preview — таклиф қилувчи ҳақида ҲЕЧ НАРСА йўқ. Код базадан текширилмайди: шакли
 * тўғри ҳар қандай код (мавжуд ё йўқ) учун саҳифа айнан бир хил (код мавжудлигини билиб бўлмайди); шакли нотўғри —
 * referrer'сиз умумий саҳифа. Қобиқ ва тугма ёзувлари — tree_family (ягона манба).
 */
function buildInvitePageHtml({ code = '', lang = 'uz', playUrl = '', apkUrl = '', publicBase = '' }) {
  const l = lang === 'ru' ? 'ru' : 'uz';
  const t = PAGE_TEXTS[l];
  const labels = tree.INVITE_PAGE_TEXTS[l];
  return tree.buildLandingPageHtml({
    lang: l, title: t.title, body: t.body, openLabel: labels.open, apkLabel: labels.apk,
    appUrl: playUrlWithCode(playUrl, code), altUrl: String(apkUrl || ''), pageUrl: inviteUrlOf(publicBase, code),
  });
}

const NOTICE = Object.freeze({
  granted: {
    uz_Cyrl: { title: 'Таклифингиз учун бонус!', lead: 'Сиз улашган ҳавола орқали янги фойдаланувчи рўйхатдан ўтди.' },
    uz_Latn: { title: 'Taklifingiz uçun bonus!', lead: 'Siz ulaşgan havola orqali yangi foydalanuvçi röyxatdan ötdi.' },
    ru: { title: 'Бонус за приглашение!', lead: 'По вашей ссылке зарегистрировался новый пользователь.' },
  },
});

const TEXT_INELIGIBLE = Object.freeze({
  uz_Cyrl: 'Бу таклиф ҳаволаси сизнинг ҳисобингиз учун амал қилмайди.',
  uz_Latn: 'Bu taklif havolasi sizning hisobingiz uçun amal qilmaydi.',
  ru: 'Эта ссылка-приглашение не действует для вашего аккаунта.',
});
const TEXT_UNAVAILABLE = Object.freeze({
  uz_Cyrl: 'Таклиф дастури ҳозир ишламаяпти.',
  uz_Latn: 'Taklif dasturi hozir işlamayapti.',
  ru: 'Программа приглашений сейчас недоступна.',
});
const TEXT_TRY_LATER = Object.freeze({
  uz_Cyrl: 'Ҳозир текшириб бўлмади. Бироздан сўнг қайта уриниб кўринг.',
  uz_Latn: 'Hozir tekşirib bölmadi. Birozdan söng qayta urinib köring.',
  ru: 'Сейчас не удалось проверить. Попробуйте чуть позже.',
});
const ERROR_TEXT = Object.freeze({
  PHONE_REQUIRED: {
    uz_Cyrl: 'Аввал телефон рақамингиз билан киринг.',
    uz_Latn: 'Avval telefon raqamingiz bilan kiring.',
    ru: 'Сначала войдите по номеру телефона.',
  },
  INVALID_CODE: {
    uz_Cyrl: 'Таклиф ҳаволаси яроқсиз.',
    uz_Latn: 'Taklif havolasi yaroqsiz.',
    ru: 'Ссылка-приглашение недействительна.',
  },
  SELF_INVITE: {
    uz_Cyrl: 'Ўз ҳаволангиздан ўзингиз фойдалана олмайсиз.',
    uz_Latn: 'Öz havolangizdan özingiz foydalana olmaysiz.',
    ru: 'Нельзя использовать собственную ссылку.',
  },
  ALREADY_CLAIMED: {
    uz_Cyrl: 'Сиз аввал бошқа таклиф ҳаволаси орқали рўйхатдан ўтгансиз.',
    uz_Latn: 'Siz avval boşqa taklif havolasi orqali röyxatdan ötgansiz.',
    ru: 'Вы уже зарегистрированы по другой ссылке-приглашению.',
  },
  NOT_NEW_USER: {
    uz_Cyrl: 'Таклиф ҳаволаси фақат янги фойдаланувчилар учун.',
    uz_Latn: 'Taklif havolasi faqat yangi foydalanuvçilar uçun.',
    ru: 'Ссылка-приглашение действует только для новых пользователей.',
  },
  ACCOUNT_AGE_UNKNOWN: TEXT_TRY_LATER,
  INVITE_CODE_COLLISION: TEXT_TRY_LATER,
  REGISTERED_BEFORE_INVITE: TEXT_INELIGIBLE,
  SAME_DEVICE_AS_INVITER: TEXT_INELIGIBLE,
  DEVICE_TAKEN: TEXT_INELIGIBLE,
  DEVICE_NOT_NEW: TEXT_INELIGIBLE,
  NO_DEVICE: TEXT_INELIGIBLE,
  PROGRAM_OFF: TEXT_UNAVAILABLE,
  NOT_IN_STAGE: TEXT_UNAVAILABLE,
  PROGRAM_NOT_CONFIGURED: TEXT_UNAVAILABLE,
  GRANTS_PAUSED: TEXT_UNAVAILABLE,
  INVITER_NOT_FOUND: TEXT_UNAVAILABLE,
});
/** Фойдаланувчи матни (3 тил). Ўз кодлари — шу ерда; админ кодлари (рухсат, версия, VALIDATION) — family_bonus (ягона манба). */
function errorMessages(code) {
  if (Object.prototype.hasOwnProperty.call(ERROR_TEXT, code)) return { ...ERROR_TEXT[code] };
  return fb.errorMessages(code);
}
/** Ички код → callable статуси. */
function statusOf(code) {
  if (code === 'PHONE_REQUIRED') return 'unauthenticated';
  if (code === 'INVALID_CODE') return 'invalid-argument';
  if (code === 'ACCOUNT_AGE_UNKNOWN' || code === 'INVITE_CODE_COLLISION') return 'unavailable';
  return 'failed-precondition';
}

// ══════════════════════ CLOUD ҚИСМИ ══════════════════════

/**
 * deps: { functions, db, admin, fnCaps, callerPhone, requireCallerRole, notifyUserInApp, isPhoneVerified, publicBase,
 *         playUrl, apkUrl, nowMs?, registeredMsOfPhone?, newCode? }.
 * exportsObj'га: getMyInviteLink, claimInvite, adminGetInviteBonusConfig, adminSetInviteBonusConfig, inviteBonusPage.
 * Қайтаради: { onPhoneVerified, settleClaim, handleInvitePage }.
 */
function attachInviteBonus(exportsObj, deps) {
  const { functions, db, admin, requireCallerRole, notifyUserInApp, isPhoneVerified, callerPhone } = deps;
  const HttpsError = functions.https.HttpsError;
  const FV = admin.firestore.FieldValue;
  const TS = admin.firestore.Timestamp;
  const ts = () => FV.serverTimestamp();
  const now = () => (deps.nowMs ? deps.nowMs() : Date.now());
  const log = (o) => console.log(JSON.stringify({ module: 'invite_bonus', ...o }));
  const tail = (p) => `***${String(p || '').slice(-4)}`;
  const fail = (status, code, extra = {}) => new HttpsError(status, errorMessages(code).uz_Cyrl,
    { code, messages: errorMessages(code), ...extra });
  const cfgRef = db.collection(inc.PROGRAMS).doc(CONFIG_ID);
  const toMs = (v) => (v && typeof v.toMillis === 'function' ? v.toMillis() : (Number.isFinite(v) ? v : null));

  /** Телефон токени шарт (аноним сессия — рад). → шахс калити (998…). */
  function requireUser(context) {
    const key = context && context.auth ? fb.personKeyOf(callerPhone(context)) : null;
    if (!key) throw fail('unauthenticated', 'PHONE_REQUIRED');
    return key;
  }
  async function requireRole(context, roles) {
    try {
      return await requireCallerRole(context, roles, 'PERMISSION_DENIED');
    } catch (e) {
      if (e instanceof HttpsError) throw fail(e.code, 'PERMISSION_DENIED');
      throw e;
    }
  }
  /** Рўйхатдан ўтган вақт — Firebase Auth (family_bonus билан бир йўл). Олиб бўлмаса — null. */
  async function registeredMsOf(personKey) {
    if (deps.registeredMsOfPhone) return deps.registeredMsOfPhone(personKey);
    return fb.authRegisteredMsOfPhone(admin, personKey, (e) => log({ action: 'registeredMs', result: 'error',
      errorCode: (e && e.code) || 'AUTH_LOOKUP_FAILED', userId: tail(personKey) }));
  }
  async function notifyGranted(inviter, amount, days) {
    if (!inviter || typeof notifyUserInApp !== 'function') return;
    const lang = ['uz_Cyrl', 'uz_Latn', 'ru'].includes(inviter.appLang) ? inviter.appLang : 'uz_Cyrl';
    const t = NOTICE.granted[lang];
    try {
      await notifyUserInApp({
        userId: inviter.id, title: t.title,
        body: `${t.lead} ${fb.fill(fb.NOTICE.granted[lang].body, { amount: fb.money(amount), days })}`,
        category: 'info', source: 'invite_bonus', dataType: 'invite_bonus', screen: 'supermarket',
      });
    } catch (e) { log({ action: 'notify', result: 'error', errorCode: 'NOTIFY_FAILED' }); }
  }

  // ── Ҳавола ──
  /** Код яратиш (бир марта; транзакция): эгаси ҳужжати бор бўлса — ўшаниси қайтади; код банд бўлса — янги код билан қайта. */
  async function ensureOwner(personKey, authUid) {
    const ownerRef = db.collection(OWNERS).doc(personKey);
    for (let i = 0; i < CODE_ATTEMPTS; i++) {
      const code = normCode((deps.newCode || newCode)());
      if (!code) continue;
      const codeRef = db.collection(CODES).doc(code);
      const out = await db.runTransaction(async (t) => {
        const [os, cs] = await Promise.all([t.get(ownerRef), t.get(codeRef)]);
        const od = os.exists ? (os.data() || {}) : null;
        if (od && normCode(od.code)) return { owner: od, created: false };
        if (cs.exists) return null;
        const at = now();
        t.create(codeRef, { code, ownerKey: personKey, ownerAuthUid: String(authUid || ''), createdAtMs: at, createdAt: ts() });
        t.set(ownerRef, { personKey, code, createdAtMs: at, createdAt: ts(), rewardedCount: 0, rewardedAmount: 0, updatedAt: ts() },
          { merge: true });
        return { owner: { personKey, code, createdAtMs: at, rewardedCount: 0, rewardedAmount: 0 }, created: true };
      });
      if (out) return out;
    }
    log({ action: 'ensureOwner', result: 'error', errorCode: 'INVITE_CODE_COLLISION', userId: tail(personKey) });
    throw fail(statusOf('INVITE_CODE_COLLISION'), 'INVITE_CODE_COLLISION');
  }

  /**
   * Менинг таклиф ҳаволам. data: {} → { ok, code, url, enabled, amount, maxPerInviter, rewardedCount }.
   * Ҳавола дастур ўчиқ бўлса ҳам берилади (улашиш тугмаси ишлайди); `enabled` — бонус ШУ чақирувчи учун ёқилганми;
   * `amount`/`maxPerInviter` фақат ёқилган бўлса (ички синов созламаси бошқаларга кўринмайди).
   */
  exportsObj.getMyInviteLink = functions.https.onCall(async (data, context) => {
    const started = now();
    const personKey = requireUser(context);
    const ownerSnap = await db.collection(OWNERS).doc(personKey).get();
    let owner = ownerSnap.exists ? (ownerSnap.data() || {}) : null;
    let created = false;
    if (!owner || !normCode(owner.code)) {
      const r = await ensureOwner(personKey, context.auth.uid);
      owner = r.owner;
      created = r.created;
    }
    const [cfgSnap, user] = await Promise.all([cfgRef.get(), fb.findUserDocByKey((ref) => ref.get(), db, personKey)]);
    const cfgDoc = cfgSnap.exists ? (cfgSnap.data() || {}) : null;
    const gate = gateOf(cfgDoc, personKey, user ? user.data : {});
    const c = editableOf(cfgDoc);
    const code = normCode(owner.code);
    log({ action: 'getMyInviteLink', result: created ? 'created' : 'ok', enabled: !gate, errorCode: gate || undefined,
      userId: tail(personKey), durationMs: now() - started });
    return {
      ok: true, code, url: inviteUrlOf(deps.publicBase, code), enabled: !gate,
      amount: gate ? null : c.amount, maxPerInviter: gate ? null : c.maxPerInviter,
      rewardedCount: isInt(owner.rewardedCount, 0, Number.MAX_SAFE_INTEGER) ? owner.rewardedCount : 0,
    };
  });

  // ── Саҳифа ──
  /** `/r/<code>` (hosting rewrite — илова репосида). 0 ўқиш: код базадан текширилмайди (buildInvitePageHtml изоҳи). */
  async function handleInvitePage(req, res) {
    const lang = /^\s*ru\b/i.test(String((req.get && req.get('accept-language')) || '')) ? 'ru' : 'uz';
    const code = normCode(String(req.path || '').replace(/^\/+|\/+$/g, '').split('/').filter(Boolean).pop() || '');
    res.set('Cache-Control', 'private, no-store');
    res.set('X-Robots-Tag', 'noindex');
    res.status(200).send(buildInvitePageHtml({ code, lang, playUrl: deps.playUrl, apkUrl: deps.apkUrl, publicBase: deps.publicBase }));
    log({ action: 'inviteBonusPage', result: code ? 'ok' : 'bad_code' });
  }
  exportsObj.inviteBonusPage = functions
    .runWith(deps.fnCaps.http({ memory: '256MB', timeoutSeconds: 30 }))
    .https.onRequest(handleInvitePage);

  // ── Даъво ва грант ──
  /**
   * Қурилма «янги»ми (эски ҳисобга боғланмаган): ҳозир шу ҳисобга боғланган; AVA'да биринчи рўйхат вақти
   * (`device_bindings.firstRegisteredAt` — қурилма бошқа рақамга ўтса ҳам сақланади) код яратилганидан КЕЙИН ва шу ҳисоб
   * яратилишидан кўпи билан «янги ҳисоб» ойнасича олдин. Ҳужжат/вақт йўқ (эски ёзув) — янги эмас.
   */
  async function deviceNewInTx(t, deviceKey, inviteeKey, codeCreatedAtMs, windowMs, registeredMs) {
    const s = await t.get(db.collection(DEVICE_BINDINGS).doc(deviceKey));
    const b = s.exists ? (s.data() || {}) : null;
    if (!b || fb.personKeyOf(b.phone) !== inviteeKey) return false;
    const firstMs = toMs(b.firstRegisteredAt);
    return firstMs != null && firstMs > codeCreatedAtMs && registeredMs - firstMs <= windowMs;
  }

  /**
   * Ягона транзакция: (янги бўлса) даъвони текшириб ёзиш + шартлар бажарилса грант. [code] берилмаса — фақат мавжуд
   * кутаётган даъво қайта кўрилади (trigger йўли). Барча ЎҚИШлар ёзишдан олдин.
   * → { reject } | { status: 'granted'|'pending', reason?, fresh?, amount?, validityDays?, inviter?, inviterKey }.
   */
  function claimTx(inviteeKey, { code, authUid, registeredMs }) {
    const claimRef = db.collection(CLAIMS).doc(inviteeKey);
    return db.runTransaction(async (t) => {
      const at = now();
      const [cfgSnap, claimSnap] = await Promise.all([t.get(cfgRef), t.get(claimRef)]);
      const cfgDoc = cfgSnap.exists ? (cfgSnap.data() || {}) : null;
      const c = editableOf(cfgDoc);
      const claim = claimSnap.exists ? (claimSnap.data() || {}) : null;
      let inviterKey;
      let codeCreatedAtMs = null;
      if (claim) {
        if (code && claim.code !== code) return { reject: 'ALREADY_CLAIMED' };
        if (claim.status === 'granted') return { status: 'granted', fresh: false };
        inviterKey = fb.personKeyOf(claim.inviterKey);
      } else {
        if (!code) return { reject: 'INVALID_CODE' };
        const cs = await t.get(db.collection(CODES).doc(code));
        const cd = cs.exists ? (cs.data() || {}) : null;
        inviterKey = cd ? fb.personKeyOf(cd.ownerKey) : null;
        if (!inviterKey) return { reject: 'INVALID_CODE' };
        if (inviterKey === inviteeKey || (cd.ownerAuthUid && authUid && cd.ownerAuthUid === authUid)) return { reject: 'SELF_INVITE' };
        codeCreatedAtMs = cd.createdAtMs;
        if (!isInt(codeCreatedAtMs, 1, Number.MAX_SAFE_INTEGER)) return { reject: 'INVALID_CODE' };
      }
      const inviter = inviterKey ? await fb.findUserDocByKey((r) => t.get(r), db, inviterKey) : null;
      const invitee = await fb.findUserDocByKey((r) => t.get(r), db, inviteeKey);
      const gate = gateOf(cfgDoc, inviterKey, inviter ? inviter.data : {});

      let dev = null;
      if (!claim) {
        // Янги даъво: рад бўлса — ҲЕЧ НАРСА ёзилмайди.
        if (!inviter) return { reject: 'INVITER_NOT_FOUND' };
        if (invitee && invitee.id === inviter.id) return { reject: 'SELF_INVITE' };
        if (gate) return { reject: gate };
        if (!Number.isFinite(registeredMs)) return { reject: 'ACCOUNT_AGE_UNKNOWN' };
        const windowMs = c.newUserWindowHours * HOUR_MS;
        if (at - registeredMs > windowMs) return { reject: 'NOT_NEW_USER' };
        if (registeredMs <= codeCreatedAtMs) return { reject: 'REGISTERED_BEFORE_INVITE' };
        dev = await fb.readDeviceClaimInTx(t, db, inviteeKey, GRANT_PREFIX);
        if (dev.code === 'NO_DEVICE') return { reject: 'NO_DEVICE' };
        if (dev.code) return { reject: 'DEVICE_TAKEN' };
        const inviterDev = await fb.readDeviceClaimInTx(t, db, inviterKey, GRANT_PREFIX);
        if (inviterDev.key && inviterDev.key === dev.key) return { reject: 'SAME_DEVICE_AS_INVITER' };
        // Шу қурилмада бошқа шахс рўйхат бонусини олган — қурилма эски ҳисобга боғланган.
        const regDev = await fb.readDeviceClaimInTx(t, db, inviteeKey, fb.REG_PREFIX);
        if (regDev.code === 'DEVICE_TAKEN') return { reject: 'DEVICE_NOT_NEW' };
        if (!(await deviceNewInTx(t, dev.key, inviteeKey, codeCreatedAtMs, windowMs, registeredMs))) return { reject: 'DEVICE_NOT_NEW' };
      }

      const ownerRef = db.collection(OWNERS).doc(inviterKey || '_');
      const day = inc.tashkentDayKey(at);
      const dayRef = db.collection(inc.DAYS).doc(`${CONFIG_ID}_${day}`);
      const [ownerSnap, daySnap] = await Promise.all([t.get(ownerRef), t.get(dayRef)]);
      const rb = inviter ? await inc.readRegionBudgetInTx(t, db, inviter.data) : null;

      // Грант шартлари (тартиб муҳим: аввал дастур ҳолати, кейин тасдиқ, кейин чекловлар).
      let blocker = gate;
      if (!blocker && !inviter) blocker = 'INVITER_NOT_FOUND';
      if (!blocker && !(invitee && isPhoneVerified(invitee.data, inviteeKey))) blocker = 'INVITEE_NOT_VERIFIED';
      if (!blocker && !isPhoneVerified(inviter.data, inviterKey)) blocker = 'INVITER_NOT_VERIFIED';
      if (!blocker) {
        const od = ownerSnap.exists ? (ownerSnap.data() || {}) : {};
        const rewarded = isInt(od.rewardedCount, 0, Number.MAX_SAFE_INTEGER) ? od.rewardedCount : 0;
        const counters = cfgDoc.counters || {};
        const granted = isInt(counters.grantedAmount, 0, Number.MAX_SAFE_INTEGER) ? counters.grantedAmount : 0;
        const dd = daySnap.exists ? (daySnap.data() || {}) : {};
        const dayUsed = isInt(dd.grantedAmount, 0, Number.MAX_SAFE_INTEGER) ? dd.grantedAmount : 0;
        if (rewarded >= c.maxPerInviter) blocker = 'INVITER_CAP_REACHED';
        else if (granted + c.amount > c.budgetTotal) blocker = 'BUDGET_EXHAUSTED';
        else if (c.budgetDaily > 0 && dayUsed + c.amount > c.budgetDaily) blocker = 'DAILY_BUDGET_EXHAUSTED';
      }

      // ── ЁЗИШ ──
      const version = cfgDoc && Number.isSafeInteger(cfgDoc.version) ? cfgDoc.version : 0;
      const grantId = claim && typeof claim.grantId === 'string' && claim.grantId ? claim.grantId : `${GRANT_PREFIX}_${newGrantSuffix()}`;
      const base = claim ? null : {
        inviteeKey, inviterKey, code, grantId, deviceKey: dev.key, inviteeRegisteredAtMs: registeredMs, codeCreatedAtMs,
        configVersionAtClaim: version, createdAtMs: at, createdAt: ts(), updatedAt: ts(),
      };
      if (!claim) {
        t.set(dev.ref, { programId: GRANT_PREFIX, personKey: inviteeKey, keyVersion: deviceKeys.KEY_VERSION, updatedAt: ts() },
          { merge: true });
      }
      if (blocker) {
        if (!claim) t.create(claimRef, { ...base, status: 'pending', pendingReason: blocker });
        else if (claim.pendingReason !== blocker) t.update(claimRef, { pendingReason: blocker, updatedAt: ts() });
        return { status: 'pending', reason: blocker, inviterKey };
      }
      const amount = c.amount;
      const buckets = { [BUCKET]: amount };
      inc.applyRegionGrantInTx(t, rb, amount, FV); // фақат ҳисоблагич (оилавий бонус D6 каби — тўхтатмайди)
      t.create(db.collection(inc.GRANTS).doc(grantId), {
        uid: inviter.id, personKey: inviterKey, programId: CONFIG_ID, programKey: CONFIG_ID, bonusKind: BONUS_KIND, amount,
        remaining: amount, buckets, maxOrderSharePct: c.maxOrderSharePct, scope: BUCKET, status: 'active',
        expiresAt: TS.fromMillis(at + c.validityDays * DAY_MS), configVersion: version, createdAt: ts(), updatedAt: ts(),
      });
      t.update(inviter.ref, { incentiveBalance: FV.increment(amount), incentiveUpdatedAt: ts() });
      inc.programCounterIncInTx(t, db, FV, CONFIG_ID, { grantedAmount: amount, grantedCount: 1 }, { seed: grantId });
      t.set(dayRef, { programId: CONFIG_ID, day, grantedAmount: FV.increment(amount), updatedAt: ts() }, { merge: true });
      t.set(ownerRef, { personKey: inviterKey, rewardedCount: FV.increment(1), rewardedAmount: FV.increment(amount),
        lastRewardAtMs: at, updatedAt: ts() }, { merge: true });
      t.create(db.collection(inc.LEDGER).doc(`grant_${grantId}`), {
        type: 'grant', uid: inviter.id, programId: CONFIG_ID, bonusKind: BONUS_KIND, grantId, amount, buckets,
        configVersion: version, actor: 'system:invite_bonus', at: ts(),
      });
      const done = { status: 'granted', amount, configVersion: version, grantedAtMs: at };
      if (!claim) t.create(claimRef, { ...base, ...done });
      else t.update(claimRef, { ...done, pendingReason: FV.delete(), updatedAt: ts() });
      return { status: 'granted', fresh: true, amount, validityDays: c.validityDays, inviterKey,
        inviter: { id: inviter.id, appLang: inviter.data.appLang } };
    });
  }

  /** Транзакция + лог + хабарнома. → { status, reason? } ёки { reject }. */
  async function runClaim(action, inviteeKey, args) {
    const started = now();
    const out = await claimTx(inviteeKey, args);
    log({ action, result: out.reject ? 'rejected' : out.status, errorCode: out.reject || out.reason || undefined,
      duplicate: out.status === 'granted' && !out.fresh ? true : undefined, amount: out.fresh ? out.amount : undefined,
      userId: tail(inviteeKey), inviterId: out.inviterKey ? tail(out.inviterKey) : undefined, durationMs: now() - started });
    if (out.fresh) await notifyGranted(out.inviter, out.amount, out.validityDays);
    return out;
  }

  /**
   * Таклиф даъвоси (таклиф қилинган одамнинг иловаси, рўйхатдан кейин). data: { code } (қурилма — сервердаги
   * `device_aliases`дан; мижоз юборган қурилма майдонлари ишлатилмайди) → { ok, status: 'granted'|'pending', reason? }.
   * Рад — HttpsError, details: { code, messages{uz_Cyrl,uz_Latn,ru}, final }. Идемпотент: такрор чақирув — ўша натижа.
   */
  exportsObj.claimInvite = functions.https.onCall(async (data, context) => {
    const inviteeKey = requireUser(context);
    const code = normCode(data && data.code);
    if (!code) throw fail(statusOf('INVALID_CODE'), 'INVALID_CODE', { final: true });
    const registeredMs = await registeredMsOf(inviteeKey);
    const out = await runClaim('claimInvite', inviteeKey, { code, authUid: context.auth.uid, registeredMs });
    if (out.reject) throw fail(statusOf(out.reject), out.reject, { final: FINAL_CODES.includes(out.reject) });
    return { ok: true, status: out.status, ...(out.reason ? { reason: out.reason } : {}) };
  });

  /** Мавжуд кутаётган даъвони қайта кўриш (код сўралмайди). → { status, reason? } | { reject }. */
  async function settleClaim(inviteeKey) {
    const key = fb.personKeyOf(inviteeKey);
    if (!key) return { reject: 'INVALID_CODE' };
    return runClaim('settleClaim', key, {});
  }

  /**
   * Рақам Telegram орқали тасдиқланганда (мавжуд users trigger'идан, фақат шу ЎТИШда): шу одамнинг ўз кутаётган даъвоси
   * (таклиф қилинган сифатида) ва у таклиф қилганларнинг кутаётган даъволари (≤ HOOK_BATCH) қайта кўрилади. Хато —
   * фақат лог (кейинги claimInvite чақируви тузатади). Грант таклиф қилувчининг `incentiveBalance`ини ёзади — бу
   * «тасдиқланди» ўтиши ЭМАС, цикл йўқ.
   */
  async function onPhoneVerified(userDocId) {
    const key = fb.personKeyOf(userDocId);
    const stat = { checked: 0, granted: 0, failed: 0 };
    if (!key) return stat;
    const ids = [];
    const own = await db.collection(CLAIMS).doc(key).get();
    if (own.exists && (own.data() || {}).status === 'pending') ids.push(key);
    const snap = await db.collection(CLAIMS).where('inviterKey', '==', key).where('status', '==', 'pending').limit(HOOK_BATCH).get();
    for (const d of snap.docs) if (!ids.includes(d.id)) ids.push(d.id);
    for (const id of ids) {
      stat.checked += 1;
      try {
        const r = await settleClaim(id);
        if (r.status === 'granted') stat.granted += 1;
      } catch (e) {
        stat.failed += 1;
        log({ action: 'onPhoneVerified', result: 'error', errorCode: String((e && e.code) || 'INVITE_SETTLE_FAILED').slice(0, 60), userId: tail(id) });
      }
    }
    if (stat.checked) log({ action: 'onPhoneVerified', result: 'ok', userId: tail(key), ...stat });
    return stat;
  }

  // ── Админ ──
  const zeroCounters = () => ({ grantedAmount: 0, grantedCount: 0, spentAmount: 0, expiredAmount: 0, revokedAmount: 0, forfeitedAmount: 0 });

  /**
   * Конфиг ва оддий жамлар (admin, superadmin). → { ok, exists, canEdit, version, config, defaults, totals, updatedAtMs,
   * updatedBy }. totals: rewardedInvitees, grantedAmount, pendingClaims, todayGrantedAmount, spent/expired/revoked/forfeited.
   */
  exportsObj.adminGetInviteBonusConfig = functions.https.onCall(async (data, context) => {
    const who = await requireRole(context, ['admin', 'superadmin']);
    const dayRef = db.collection(inc.DAYS).doc(`${CONFIG_ID}_${inc.tashkentDayKey(now())}`);
    const [cfgSnap, pendingSnap, daySnap] = await Promise.all([
      cfgRef.get(), db.collection(CLAIMS).where('status', '==', 'pending').count().get(), dayRef.get(),
    ]);
    const d = cfgSnap.exists ? (cfgSnap.data() || {}) : null;
    const n = (v) => (Number.isSafeInteger(v) ? v : 0);
    const c = (d && d.counters) || {};
    return {
      ok: true, exists: !!d, canEdit: who.role === 'superadmin', version: d && Number.isSafeInteger(d.version) ? d.version : 0,
      config: editableOf(d), defaults: defaultConfig(),
      totals: {
        rewardedInvitees: n(c.grantedCount), grantedAmount: n(c.grantedAmount), pendingClaims: n(pendingSnap.data().count),
        todayGrantedAmount: daySnap.exists ? n((daySnap.data() || {}).grantedAmount) : 0,
        spentAmount: n(c.spentAmount), expiredAmount: n(c.expiredAmount), revokedAmount: n(c.revokedAmount), forfeitedAmount: n(c.forfeitedAmount),
      },
      updatedAtMs: d && Number.isSafeInteger(d.configUpdatedAtMs) ? d.configUpdatedAtMs : null,
      updatedBy: d && d.updatedBy ? tail(d.updatedBy) : '',
    };
  });

  /**
   * Конфигни сақлаш (фақат superadmin). data: { config, reason: 3…300, baseVersion?: int } → { ok, changed, version }.
   * Ҳар ўзгариш — version+1, ўзгармас нусха (incentive_program_versions) ва admin_audit (before/after). Ўзгаришсиз —
   * changed:false. Аввал берилган грантлар ўзгармайди (грантда сумма/муддат/улуш/configVersion муҳри).
   */
  exportsObj.adminSetInviteBonusConfig = functions.https.onCall(async (data, context) => {
    const who = await requireRole(context, ['superadmin']);
    let clean;
    try {
      clean = validateInviteBonusConfig(data && data.config);
    } catch (e) {
      throw fail('invalid-argument', e.code || 'VALIDATION');
    }
    const reason = typeof (data && data.reason) === 'string' ? data.reason.trim() : '';
    if (reason.length < 3 || reason.length > 300) throw fail('invalid-argument', 'VALIDATION_reason');
    const out = await db.runTransaction(async (t) => {
      const s = await t.get(cfgRef);
      const cur = s.exists ? (s.data() || {}) : null;
      if (cur && cur.kind !== CONFIG_ID) throw fail('failed-precondition', 'CONFIG_NOT_FOUND');
      const curV = cur && Number.isSafeInteger(cur.version) ? cur.version : 0;
      const b = data && data.baseVersion;
      if (b !== undefined && b !== null && b !== curV) throw fail('failed-precondition', 'CONFIG_VERSION_CONFLICT', { version: curV });
      const before = cur ? editableOf(cur) : null;
      if (before && fb.stable(before) === fb.stable(clean)) return { changed: false, version: curV };
      const version = curV + 1;
      const keys = fb.changedKeys(before, clean);
      t.set(cfgRef, {
        ...clean, kind: CONFIG_ID, key: CONFIG_ID, version, configUpdatedAtMs: now(), updatedAt: ts(), updatedBy: who.uid,
        ...(cur ? {} : { createdAt: ts(), createdBy: who.uid, counters: zeroCounters() }),
      }, { merge: true });
      t.create(db.collection(fb.VERSIONS).doc(`${CONFIG_ID}_v${version}`), {
        key: CONFIG_ID, version, kind: 'config', config: clean, reason, changedKeys: keys, actor: who.uid, at: ts(),
      });
      t.create(db.collection(fb.ADMIN_AUDIT).doc(), {
        kind: 'invite_bonus_config', action: 'inviteBonusConfig', actor: who.uid, target: `${inc.PROGRAMS}/${CONFIG_ID}`, version,
        before, after: clean, changedKeys: keys, reason, at: ts(),
      });
      return { changed: true, version, keys };
    });
    log({ action: 'adminSetInviteBonusConfig', actor: tail(who.uid), result: out.changed ? 'changed' : 'unchanged', version: out.version,
      changedKeys: out.keys });
    return { ok: true, changed: out.changed, version: out.version };
  });

  return { onPhoneVerified, settleClaim, handleInvitePage };
}

module.exports = {
  attachInviteBonus, validateInviteBonusConfig, defaultConfig, editableOf, payable, gateOf, normCode, newCode, newGrantSuffix,
  inviteUrlOf, playUrlWithCode, buildInvitePageHtml, errorMessages, statusOf,
  CONFIG_ID, GRANT_PREFIX, CODES, OWNERS, CLAIMS, CODE_RE, REFERRER_KEY, PAGE_PATH, FINAL_CODES, PENDING_REASONS, HOOK_BATCH, NOTICE,
};
