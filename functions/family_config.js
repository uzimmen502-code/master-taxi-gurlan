/**
 * «AVA оилавий тармоғи» S5 — оилавий хабарлар, альбомлар ва робот эслатмаларининг ЯГОНА созламаси ва соф қоидалари
 * (спец S5 §4, §9; эга жавоблари 2026-12-24 §17а/§17б — CONFIRMED).
 *
 * `settings/family_network` (ҳужжат йўқ = ҳамма босқич OFF; ёзиш ФАҚАТ `adminSetFamilyNetworkSettings`, admin_audit §41):
 *   stages{messages, albums, robotBirthdays, robotCeremonies}: off|internal|pilot|public · internalPhones[] · pilotDistrictIds[]
 *   limits{photosPerMessage:300, photosPerPerson:50} (эга: «бир альбомга кўпи билан 300 та расм, бир кишидан 50 тагача»)
 *   levelOffsets{"1":[7,3,1,0],"2":[3,0],"3":[1,0],"4":[0]} · level4Push:false · ceremonyOffsets:[3,1,0]
 *   pushHour:9 · summaryMinuteOfDay:1170 (19:30) · closeMaxLevel:2 · replaceHolidayBirthdayPush:true · version, updatedBy
 * Олувчилар сони бўйича БИЗНЕС-ЛИМИТ ЙЎҚ (эга 2026-12-24 §17а-2: «чегара олиб ташлансин») — фақат мавжуд function_caps
 * техник ҳимояси ва Firestore ҳужжат ҳажми (техник чегара `TECH.recipientsMax`). Хабар СОНИ: битта юборувчидан Тошкент
 * куни бўйича ≤ `limits.messagesPerDayMax` та ЯНГИ хабар (сукут 50; эга 2026-12-25 §17в — скрипт билан ≤5000 олувчига
 * оммавий тарқатишдан харажат ҳимояси; таҳрир/бекор/альбом санамайди).
 *
 * `family_settings/{uid}` — фойдаланувчи созламаси (ҳужжат йўқ = сукут): bdMode auto|close|all|off, bdDayOf, ceremonyMode
 * auto|off, msgPush (оилавий хабар push'и; бекор қилиш push'и барибир боради — §17а-4), pinnedNodeIds ≤ 50 («муҳим»).
 *
 * Бу модулда I/O фақат `attachFamilyConfig` ичида; қолгани соф (family_pure.test.js).
 */
'use strict';

const sm = require('./supermarket');
const holiday = require('./holiday');

const SETTINGS_DOC = Object.freeze(['settings', 'family_network']);
const USER_SETTINGS = 'family_settings';
const ADMIN_AUDIT = 'admin_audit';
const ADMIN_ROLES = Object.freeze(['admin', 'superadmin']);
const STAGES = sm.STAGES; // off · internal · pilot · public
const STAGE_KEYS = Object.freeze(['messages', 'albums', 'robotBirthdays', 'robotCeremonies']);
const PHONE_RE = /^998\d{9}$/;
const DISTRICT_RE = /^[a-z0-9_-]{2,40}$/;
const NODE_ID_RE = /^[A-Za-z0-9_-]{1,128}$/;
const TZ_OFFSET_MS = 5 * 3600000;
const DAY_MS = 86400000;

/** Хабар турлари (концепция §9, C1). */
const MESSAGE_TYPES = Object.freeze(['wedding', 'circumcision', 'birth', 'birthday', 'gathering', 'hajj_umrah', 'condolence',
  'album', 'other']);
/** Робот маросим эслатмаси турлари (§9.1; таъзия — эга §17а-10 «албатта»). birth/other — фақат `eventAt` берилса. */
const REMIND_TYPES = Object.freeze(new Set(['wedding', 'circumcision', 'gathering', 'birthday', 'hajj_umrah', 'condolence']));
/** Хотиржам оҳанг (эга §17а-10): табрик сўзи ва тугмаси йўқ. */
const CALM_TYPES = Object.freeze(new Set(['condolence']));

/** Техник чегаралар (бизнес-лимит эмас): ҳужжат ҳажми ва батч. */
const TECH = Object.freeze({
  recipientsMax: 5000, // job ҳужжатидаги режа ≤ ~200 KB; ундан катта — FAMILY_MSG_TOO_MANY (лог)
  titleMax: 120,
  textMax: 2000,
  placeMax: 200,
  reasonMax: 300,
  pinnedMax: 50,
  filesPerCall: 20,
  captionMax: 200,
  fileBytesMax: 8 * 1024 * 1024,
});

const DEFAULTS = Object.freeze({
  // messagesPerDayMax — эга 2026-12-25 §17в (CONFIRMED, 50): юборувчига Тошкент кунида янги оилавий хабарлар чегараси.
  limits: Object.freeze({ photosPerMessage: 300, photosPerPerson: 50, messagesPerDayMax: 50 }),
  levelOffsets: Object.freeze({ 1: Object.freeze([7, 3, 1, 0]), 2: Object.freeze([3, 0]), 3: Object.freeze([1, 0]), 4: Object.freeze([0]) }),
  level4Push: false,
  ceremonyOffsets: Object.freeze([3, 1, 0]),
  pushHour: 9,
  summaryMinuteOfDay: 19 * 60 + 30, // эга 2026-12-24 §17б: «вақти соат 19:30 да»
  closeMaxLevel: 2,
  replaceHolidayBirthdayPush: true,
});

/** `limits` чегаралари [энг кам, энг кўп] — ЯГОНА манба: текширув, нормаллаш ва админ экрани (adminGetFamilyNetworkSettings). */
const LIMIT_BOUNDS = Object.freeze({
  photosPerMessage: Object.freeze([1, 2000]), photosPerPerson: Object.freeze([1, 2000]), messagesPerDayMax: Object.freeze([1, 1000]),
});

const USER_DEFAULTS = Object.freeze({ bdMode: 'auto', bdDayOf: true, ceremonyMode: 'auto', msgPush: true, pinnedNodeIds: Object.freeze([]) });
const BD_MODES = Object.freeze(['auto', 'close', 'all', 'off']);
const CEREMONY_MODES = Object.freeze(['auto', 'off']);

// ═══════════════════════════════ Хато кодлари (§6, 3 тилда; uz_Latn — ö/ğ/ş/ç) ═══════════════════════════════

const ERRORS = Object.freeze({
  FAMILY_FEATURE_OFF: ['failed-precondition', 'Бу имконият ҳозирча ёқилмаган.', 'Bu imkoniyat hozirça yoqilmagan.',
    'Эта функция пока не включена.'],
  FAMILY_MSG_INVALID: ['invalid-argument', 'Маълумот нотўғри. Текшириб, қайта юборинг.', 'Maʼlumot notöğri. Tekşirib, qayta yuboring.',
    'Неверные данные. Проверьте и отправьте снова.'],
  FAMILY_MSG_NO_RECIPIENTS: ['failed-precondition', 'Танланган қариндошлар орасида AVA\'дан фойдаланувчи йўқ.',
    'Tanlangan qarindoşlar orasida AVA\'dan foydalanuvçi yöq.', 'Среди выбранных родственников нет пользователей AVA.'],
  FAMILY_MSG_TOO_MANY: ['failed-precondition', 'Олувчилар жуда кўп. Йўналишларни камайтириб, қайта юборинг.',
    'Oluvçilar juda köp. Yönalişlarni kamaytirib, qayta yuboring.', 'Слишком много получателей. Уменьшите направления и повторите.'],
  FAMILY_MSG_NOT_FOUND: ['not-found', 'Хабар топилмади.', 'Xabar topilmadi.', 'Сообщение не найдено.'],
  FAMILY_MSG_NOT_AUTHOR: ['permission-denied', 'Хабарни фақат муаллифи ўзгартиради.', 'Xabarni faqat muallifi özgartiradi.',
    'Изменять сообщение может только автор.'],
  FAMILY_MSG_NOT_RECIPIENT: ['permission-denied', 'Бу хабар сизга юборилмаган.', 'Bu xabar sizga yuborilmagan.',
    'Это сообщение отправлено не вам.'],
  FAMILY_MSG_STALE: ['aborted', 'Хабар янгиланган. Саҳифани янгилаб, қайта уриниб кўринг.',
    'Xabar yangilangan. Sahifani yangilab, qayta urinib köring.', 'Сообщение обновилось. Обновите и повторите.'],
  FAMILY_MSG_CANCELLED: ['failed-precondition', 'Маросим бекор қилинган.', 'Marosim bekor qilingan.', 'Мероприятие отменено.'],
  FAMILY_MSG_DAILY_LIMIT: ['resource-exhausted', 'Бугунги оилавий хабарлар чегарасига етдингиз. Эртага қайта юборинг.',
    'Bugungi oilaviy xabarlar çegarasiga yetdingiz. Ertaga qayta yuboring.',
    'Достигнут дневной лимит семейных сообщений. Отправьте завтра.'],
  FAMILY_ALBUM_LIMIT: ['resource-exhausted', 'Расмлар чегарасига етдингиз.', 'Rasmlar çegarasiga yetdingiz.',
    'Достигнут лимит фотографий.'],
  FAMILY_ALBUM_FILE_INVALID: ['invalid-argument', 'Расмни юклаб бўлмади. Қайта уриниб кўринг.',
    'Rasmni yuklab bölmadi. Qayta urinib köring.', 'Не удалось загрузить фото. Повторите.'],
  FAMILY_SETTINGS_INVALID: ['invalid-argument', 'Созлама нотўғри.', 'Sozlama notöğri.', 'Неверные настройки.'],
  FAMILY_VERSION_CONFLICT: ['failed-precondition', 'Созлама бошқа админ томонидан ўзгартирилган. Янгилаб, қайта уриниб кўринг.',
    'Sozlama boşqa admin tomonidan özgartirilgan. Yangilab, qayta urinib köring.', 'Настройки изменил другой админ. Обновите и повторите.'],
  FAMILY_UNAUTHENTICATED: ['unauthenticated', 'Тизимга киринг.', 'Tizimga kiring.', 'Войдите в систему.'],
  FAMILY_PERMISSION_DENIED: ['permission-denied', 'Рухсат йўқ.', 'Ruxsat yöq.', 'Нет доступа.'],
});
const messagesOf = (code) => { const e = ERRORS[code] || ERRORS.FAMILY_MSG_INVALID; return { uz_Cyrl: e[1], uz_Latn: e[2], ru: e[3] }; };

function familyError(functions, code, extra = {}) {
  const known = !!ERRORS[code];
  const e = known ? ERRORS[code] : ERRORS.FAMILY_MSG_INVALID;
  return new functions.https.HttpsError(e[0], e[1], { code: known ? code : 'FAMILY_MSG_INVALID', messages: messagesOf(code), ...extra });
}

// ═══════════════════════════════ Соф қоидалар ═══════════════════════════════

const isInt = (v, a, b) => Number.isInteger(v) && v >= a && v <= b;
const isObj = (v) => !!v && typeof v === 'object' && !Array.isArray(v);

/** Тошкент санаси 'YYYY-MM-DD'. */
const dayKeyOf = (ms) => holiday.dateKeyOf(ms);
/** Тошкент кунидаги дақиқа (0…1439). */
function minuteOfDay(ms) {
  const t = new Date(ms + TZ_OFFSET_MS);
  return t.getUTCHours() * 60 + t.getUTCMinutes();
}

/**
 * Ички даража (S1 §22б: `min(degree, 4)`; турмуш ўртоғи 1, қуда-андалар 3 — жадвал даражалари билан мос). Ядрода `level`
 * ҳали йўқ — ўтиш даврида `row.level ?? min(degree, 4)` (§9.1; ядро `level` қайтарса, шу устун).
 */
function levelOf(row) {
  if (row && isInt(row.level, 1, 4)) return row.level;
  const d = row ? Number(row.degree) : NaN;
  if (!Number.isFinite(d) || d < 1) return 4;
  return Math.min(Math.round(d), 4);
}

/** Босқич фойдаланувчига очиқми (holiday.bonusStageAllows — ягона манба). */
function stageAllows(cfg, key, uid, districtId) {
  const stage = cfg && cfg.stages ? cfg.stages[key] : 'off';
  return holiday.bonusStageAllows({ stage, internalPhones: cfg ? cfg.internalPhones : [], pilotDistrictIds: cfg ? cfg.pilotDistrictIds : [] },
    uid, districtId);
}

function offsetsList(v, max) {
  if (!Array.isArray(v) || !v.length || v.length > 10) return null;
  if (!v.every((x) => isInt(x, 0, max))) return null;
  const s = [...new Set(v)].sort((a, b) => b - a);
  return s.length === v.length ? s : null;
}

const limitOk = (key, v) => isInt(v, LIMIT_BOUNDS[key][0], LIMIT_BOUNDS[key][1]);

/** Админ киритган созламани текшириш (бутун ҳужжат; номаълум калит — хато). */
function validateSettings(s) {
  const errors = [];
  if (!isObj(s)) return { ok: false, errors: ['SETTINGS_NOT_OBJECT'] };
  const allowed = new Set(['stages', 'internalPhones', 'pilotDistrictIds', 'limits', 'levelOffsets', 'level4Push', 'ceremonyOffsets',
    'pushHour', 'summaryMinuteOfDay', 'closeMaxLevel', 'replaceHolidayBirthdayPush']);
  for (const k of Object.keys(s)) if (!allowed.has(k)) errors.push(`UNKNOWN_KEY ${k}`);
  if (!isObj(s.stages)) errors.push('STAGES_INVALID stages');
  else {
    for (const k of Object.keys(s.stages)) if (!STAGE_KEYS.includes(k)) errors.push(`UNKNOWN_STAGE ${k}`);
    for (const k of STAGE_KEYS) if (!STAGES.includes(s.stages[k])) errors.push(`STAGE_INVALID stages.${k}`);
  }
  const list = (v, re) => Array.isArray(v) && v.length <= 500 && v.every((x) => typeof x === 'string' && re.test(x)) && new Set(v).size === v.length;
  if (!list(s.internalPhones, PHONE_RE)) errors.push('INTERNAL_PHONES_INVALID internalPhones');
  if (!list(s.pilotDistrictIds, DISTRICT_RE)) errors.push('PILOT_DISTRICTS_INVALID pilotDistrictIds');
  if (s.limits !== undefined) {
    if (!isObj(s.limits) || !limitOk('photosPerMessage', s.limits.photosPerMessage) || !limitOk('photosPerPerson', s.limits.photosPerPerson)
      || (s.limits.messagesPerDayMax !== undefined && !limitOk('messagesPerDayMax', s.limits.messagesPerDayMax))
      || Object.keys(s.limits).some((k) => !Object.keys(LIMIT_BOUNDS).includes(k))) errors.push('LIMITS_INVALID limits');
  }
  if (s.levelOffsets !== undefined) {
    if (!isObj(s.levelOffsets) || !['1', '2', '3', '4'].every((k) => offsetsList(s.levelOffsets[k], 30))
      || Object.keys(s.levelOffsets).some((k) => !['1', '2', '3', '4'].includes(k))) errors.push('LEVEL_OFFSETS_INVALID levelOffsets');
  }
  if (s.ceremonyOffsets !== undefined && !offsetsList(s.ceremonyOffsets, 30)) errors.push('CEREMONY_OFFSETS_INVALID ceremonyOffsets');
  for (const k of ['level4Push', 'replaceHolidayBirthdayPush']) if (s[k] !== undefined && typeof s[k] !== 'boolean') errors.push(`BOOL_INVALID ${k}`);
  if (s.pushHour !== undefined && !isInt(s.pushHour, 6, 11)) errors.push('PUSH_HOUR_INVALID pushHour');
  if (s.summaryMinuteOfDay !== undefined && !isInt(s.summaryMinuteOfDay, 19 * 60, 21 * 60 + 30)) errors.push('SUMMARY_TIME_INVALID summaryMinuteOfDay');
  if (s.closeMaxLevel !== undefined && !isInt(s.closeMaxLevel, 1, 3)) errors.push('CLOSE_MAX_LEVEL_INVALID closeMaxLevel');
  return { ok: errors.length === 0, errors };
}

/** Ҳужжат → ишчи созлама (йўқ/бузуқ майдон — сукут; ҳужжат йўқ = ҳамма босқич OFF). */
function normalizeSettings(raw) {
  const r = isObj(raw) ? raw : {};
  const stages = {};
  for (const k of STAGE_KEYS) stages[k] = isObj(r.stages) && STAGES.includes(r.stages[k]) ? r.stages[k] : 'off';
  const list = (v, re) => (Array.isArray(v) ? v.filter((x) => typeof x === 'string' && re.test(x)).slice(0, 500) : []);
  const lo = {};
  for (const k of ['1', '2', '3', '4']) {
    lo[k] = (isObj(r.levelOffsets) && offsetsList(r.levelOffsets[k], 30)) || [...DEFAULTS.levelOffsets[k]];
  }
  const lim = isObj(r.limits) ? r.limits : {};
  return {
    stages,
    internalPhones: list(r.internalPhones, PHONE_RE),
    pilotDistrictIds: list(r.pilotDistrictIds, DISTRICT_RE),
    limits: {
      photosPerMessage: limitOk('photosPerMessage', lim.photosPerMessage) ? lim.photosPerMessage : DEFAULTS.limits.photosPerMessage,
      photosPerPerson: limitOk('photosPerPerson', lim.photosPerPerson) ? lim.photosPerPerson : DEFAULTS.limits.photosPerPerson,
      messagesPerDayMax: limitOk('messagesPerDayMax', lim.messagesPerDayMax) ? lim.messagesPerDayMax : DEFAULTS.limits.messagesPerDayMax,
    },
    levelOffsets: lo,
    level4Push: r.level4Push === true,
    ceremonyOffsets: offsetsList(r.ceremonyOffsets, 30) || [...DEFAULTS.ceremonyOffsets],
    pushHour: isInt(r.pushHour, 6, 11) ? r.pushHour : DEFAULTS.pushHour,
    summaryMinuteOfDay: isInt(r.summaryMinuteOfDay, 19 * 60, 21 * 60 + 30) ? r.summaryMinuteOfDay : DEFAULTS.summaryMinuteOfDay,
    closeMaxLevel: isInt(r.closeMaxLevel, 1, 3) ? r.closeMaxLevel : DEFAULTS.closeMaxLevel,
    replaceHolidayBirthdayPush: r.replaceHolidayBirthdayPush !== false,
    version: Number.isInteger(r.version) ? r.version : 0,
  };
}

/** Фойдаланувчи созламаси (ҳужжат йўқ/бузуқ майдон — сукут). */
function normalizeUserSettings(raw) {
  const r = isObj(raw) ? raw : {};
  return {
    bdMode: BD_MODES.includes(r.bdMode) ? r.bdMode : USER_DEFAULTS.bdMode,
    bdDayOf: r.bdDayOf !== false,
    ceremonyMode: CEREMONY_MODES.includes(r.ceremonyMode) ? r.ceremonyMode : USER_DEFAULTS.ceremonyMode,
    msgPush: r.msgPush !== false,
    pinnedNodeIds: Array.isArray(r.pinnedNodeIds)
      ? [...new Set(r.pinnedNodeIds.filter((x) => typeof x === 'string' && NODE_ID_RE.test(x)))].slice(0, TECH.pinnedMax) : [],
  };
}

/**
 * `setFamilySettings` callable маълумотидан патч объектини олади. Илова `{patch}` (жорий ва эски
 * ўрнатилган версиялар) ёки `{settings}` юборади — иккаласи қабул қилинади (`settings` устун).
 * Иккаласи ҳам бўлмаса — undefined (validateUserPatch → NOT_OBJECT).
 */
function userPatchInput(data) {
  if (!data || typeof data !== 'object') return undefined;
  return data.settings ?? data.patch;
}

/** `setFamilySettings` кириши: фақат берилган калитлар, қатъий текширув. → {ok, patch, errors}. */
function validateUserPatch(p) {
  const errors = [];
  const patch = {};
  if (!isObj(p)) return { ok: false, errors: ['NOT_OBJECT'], patch };
  for (const k of Object.keys(p)) {
    const v = p[k];
    if (k === 'bdMode') { if (BD_MODES.includes(v)) patch.bdMode = v; else errors.push('bdMode'); }
    else if (k === 'ceremonyMode') { if (CEREMONY_MODES.includes(v)) patch.ceremonyMode = v; else errors.push('ceremonyMode'); }
    else if (k === 'bdDayOf' || k === 'msgPush') { if (typeof v === 'boolean') patch[k] = v; else errors.push(k); }
    else if (k === 'pinnedNodeIds') {
      if (Array.isArray(v) && v.length <= TECH.pinnedMax && v.every((x) => typeof x === 'string' && NODE_ID_RE.test(x))) patch.pinnedNodeIds = [...new Set(v)];
      else errors.push('pinnedNodeIds');
    } else errors.push(`UNKNOWN ${k}`);
  }
  if (!Object.keys(patch).length && !errors.length) errors.push('EMPTY');
  return { ok: errors.length === 0, errors, patch };
}

/**
 * Туғилган кун эслатмаси қарори (§9.1, эга §17а-7/8): R учун P'нинг туғилган кунига `daysLeft` қолган.
 * → null (бу кун карточка ҳам йўқ) | {level, push: bool}. Қоидалар:
 *  - pinned («муҳим») → level 1 (C11); offsets = levelOffsets[level]; daysLeft ∉ offsets → null;
 *  - level 4: сукут push йўқ (фақат «Бугун AVA'да» карточкаси); `level4Push` ёки bdMode 'all' → D0 push;
 *  - bdMode 'close' → level > closeMaxLevel push'сиз (карточка қолади); 'off' → push йўқ (эга: аниқ «ўчиқ» тўхтатади);
 *  - bdDayOf:false → D0 push'сиз (карточка қолади).
 */
function birthdayDecision({ level, pinned, daysLeft, cfg, user }) {
  const c = cfg || normalizeSettings(null);
  const u = user || normalizeUserSettings(null);
  const lv = pinned ? 1 : (isInt(level, 1, 4) ? level : 4);
  const offs = c.levelOffsets[String(lv)] || [];
  if (!offs.includes(daysLeft)) return null;
  let push = true;
  if (lv === 4) push = daysLeft === 0 && (c.level4Push || u.bdMode === 'all');
  if (u.bdMode === 'off') push = false;
  if (u.bdMode === 'close' && lv > c.closeMaxLevel) push = false;
  if (daysLeft === 0 && !u.bdDayOf) push = false;
  return { level: lv, push };
}

/** Маросим эслатмаси (эга §17а-11: ҳамма олувчига 3/1/0) — `ceremonyMode:'off'` → йўқ. → null | {push:true}. */
function ceremonyDecision({ daysLeft, cfg, user }) {
  const c = cfg || normalizeSettings(null);
  const u = user || normalizeUserSettings(null);
  if (!c.ceremonyOffsets.includes(daysLeft)) return null;
  if (u.ceremonyMode === 'off') return null;
  return { push: true };
}

/** Хабар робот маросим эслатмасига кирадими (§9.1): турлари + birth/other фақат `eventAt` берилса; album — йўқ. */
function remindOf(type, hasEventAt) {
  if (!hasEventAt) return false;
  if (REMIND_TYPES.has(type)) return true;
  return type === 'birth' || type === 'other';
}

/**
 * Таҳрир синфи (§7, эга §17а-5): сана/вақт/манзил ўзгарса — push (`normal`), матн/сарлавҳа/муқова — push йўқ.
 * `changes` — [{field, before, after}] (фақат ҳақиқатан ўзгарганлар).
 */
const PUSH_FIELDS = Object.freeze(new Set(['eventAt', 'timeKnown', 'place']));
function editPushClass(changes) {
  return (changes || []).some((c) => PUSH_FIELDS.has(c.field)) ? 'normal' : 'none';
}

/**
 * Олувчига юбориладиган хабар тури (§6 fan-out): job `kind` + олувчининг аввалги `notifiedV`.
 *  → 'new' | 'changed' | 'cancelled' | null (юборилмайди).
 *  - new/recipients_add → 'new'; update + notifiedV 0 (аввал хабар олмаган) → 'new'; update → 'changed';
 *  - cancel + notifiedV 0 → null (бекор қилинган маросим ҳақида биринчи хабар юборилмайди).
 */
function notifyKindFor(jobKind, notifiedV) {
  const seen = Number(notifiedV) > 0;
  if (jobKind === 'new' || jobKind === 'recipients_add') return 'new';
  if (jobKind === 'update') return seen ? 'changed' : 'new';
  if (jobKind === 'cancel') return seen ? 'cancelled' : null;
  return null;
}

/** Олувчи push олами (эга §17а-4): msgPush:false → «Хабарлар»да туради, push йўқ; бекор қилиш — барибир push. */
function pushAllowed(notifyKind, user) {
  if (notifyKind === 'cancelled') return true;
  return normalizeUserSettings(user).msgPush;
}

/**
 * Тасдиқ хулосаси куни (эга §17б: юборувчига кунига БИТТА хулоса, 19:30): шу вақтгача келган тасдиқ — бугунги,
 * ундан кейин — эртанги хулосага.
 */
function summaryDayFor(nowMs, cfg) {
  const c = cfg || normalizeSettings(null);
  const day = dayKeyOf(nowMs);
  return minuteOfDay(nowMs) < c.summaryMinuteOfDay ? day : holiday.addDays(day, 1);
}

/** Робот push ойнаси: pushHour:00 … 11:59 (§9.2 B); хулоса ойнаси: summaryMinuteOfDay … 21:59. */
function inRobotPushWindow(nowMs, cfg) {
  const m = minuteOfDay(nowMs);
  return m >= cfg.pushHour * 60 && m < 12 * 60;
}
function inSummaryWindow(nowMs, cfg) {
  const m = minuteOfDay(nowMs);
  return m >= cfg.summaryMinuteOfDay && m < 22 * 60;
}

// ═══════════════════════════════ attach: созлама ўқиш/ёзиш ═══════════════════════════════

/**
 * deps: functions, db, admin, requireCallerRoles, callerUid(context) → uid (canonical; аноним рад).
 * Қайтаради: { loadSettings(), userSettingsMany(uids) → Map, settingsRef }.
 */
function attachFamilyConfig(exportsObj, deps) {
  const { functions, db, admin, requireCallerRoles } = deps;
  const FV = admin.firestore.FieldValue;
  const HttpsError = functions.https.HttpsError;
  const fail = (code, extra) => familyError(functions, code, extra);
  const log = (o) => console.log(JSON.stringify({ module: 'family_cfg', ...o }));
  const settingsRef = () => db.collection(SETTINGS_DOC[0]).doc(SETTINGS_DOC[1]);

  async function loadSettings() {
    const s = await settingsRef().get();
    return normalizeSettings(s.exists ? s.data() : null);
  }
  /** `family_settings` getAll (≤ 100 лик бўлаклар) → Map uid → normalized. */
  async function userSettingsMany(uids) {
    const out = new Map();
    const list = [...new Set(uids)];
    for (let i = 0; i < list.length; i += 100) {
      const part = list.slice(i, i + 100);
      const snaps = await db.getAll(...part.map((u) => db.collection(USER_SETTINGS).doc(u)));
      snaps.forEach((s, j) => out.set(part[j], normalizeUserSettings(s.exists ? s.data() : null)));
    }
    return out;
  }

  const requireAdmin = async (context) => {
    try {
      return await requireCallerRoles(context, ADMIN_ROLES, 'Admin role required');
    } catch (e) {
      if (e instanceof HttpsError) throw fail(e.code === 'unauthenticated' ? 'FAMILY_UNAUTHENTICATED' : 'FAMILY_PERMISSION_DENIED');
      throw e;
    }
  };
  const pickClean = (raw) => { const n = { ...normalizeSettings(raw) }; delete n.version; return n; };

  /**
   * Админ: жорий созлама (ЎҚИШ; админ экрани «Оила тармоғи: чегаралар» — эга 2026-12-25). 1 ўқиш, ёзув йўқ.
   * → { ok, exists, version, settings (нормалланган, `version`сиз — айнан `adminSetFamilyNetworkSettings` қабул қиладиган
   * шакл: экран фақат `limits`ни алмаштириб, қолганини шу ҳолича қайтаради), defaults{limits}, bounds, updatedAtMs, updatedBy }.
   */
  exportsObj.adminGetFamilyNetworkSettings = functions.https.onCall(async (data, context) => {
    const actor = await requireAdmin(context);
    const snap = await settingsRef().get();
    const raw = snap.exists ? (snap.data() || {}) : null;
    const version = raw && Number.isInteger(raw.version) ? raw.version : 0;
    log({ action: 'adminGetFamilyNetworkSettings', result: 'ok', user: String(actor).slice(-4), version });
    return {
      ok: true, exists: snap.exists, version, settings: pickClean(raw),
      defaults: { limits: { ...DEFAULTS.limits } },
      bounds: Object.fromEntries(Object.entries(LIMIT_BOUNDS).map(([k, b]) => [k, [...b]])),
      updatedAtMs: raw && raw.updatedAt && typeof raw.updatedAt.toMillis === 'function' ? raw.updatedAt.toMillis() : null,
      updatedBy: raw && raw.updatedBy ? `***${String(raw.updatedBy).slice(-4)}` : '',
    };
  });

  /** Админ: бутун созлама (ЯГОНА ёзиш йўли), версия CAS, admin_audit (§41). */
  exportsObj.adminSetFamilyNetworkSettings = functions.https.onCall(async (data, context) => {
    const actor = await requireAdmin(context);
    const s = sm.trimDeep(data && data.settings);
    const v = validateSettings(s);
    if (!v.ok) throw fail('FAMILY_SETTINGS_INVALID', { errors: v.errors.slice(0, 20) });
    const expected = data && Number.isInteger(data.expectedVersion) ? data.expectedVersion : null;
    const reason = typeof (data && data.reason) === 'string' ? data.reason.trim().slice(0, TECH.reasonMax) : '';
    const clean = pickClean(s);
    const out = await db.runTransaction(async (t) => {
      const snap = await t.get(settingsRef());
      const cur = snap.exists ? (snap.data() || {}) : null;
      const curVersion = cur && Number.isInteger(cur.version) ? cur.version : 0;
      if (expected != null && expected !== curVersion) throw fail('FAMILY_VERSION_CONFLICT', { version: curVersion });
      const before = cur ? pickClean(cur) : null;
      if (before && sm.stableStringify(before) === sm.stableStringify(clean)) return { changed: false, version: curVersion };
      const version = curVersion + 1;
      t.set(settingsRef(), { ...clean, version, updatedAt: FV.serverTimestamp(), updatedBy: actor });
      t.set(db.collection(ADMIN_AUDIT).doc(), {
        kind: 'family_network_settings', actor, target: `${SETTINGS_DOC.join('/')} v${version}`, before, after: clean, reason,
        at: FV.serverTimestamp(),
      });
      return { changed: true, version };
    });
    log({ action: 'adminSetFamilyNetworkSettings', result: 'ok', user: String(actor).slice(-4), ...out });
    return { ok: true, ...out };
  });

  /** Ўз созламаси + шу фойдаланувчи учун очиқ босқичлар (§9.4). 3 ўқиш. */
  exportsObj.getFamilySettings = functions.https.onCall(async (data, context) => {
    const uid = deps.callerUid(context);
    const [cfg, us, u] = await Promise.all([loadSettings(), db.collection(USER_SETTINGS).doc(uid).get(), db.collection('users').doc(uid).get()]);
    const districtId = u.exists ? String((u.data() || {}).districtId || '') : '';
    const features = Object.fromEntries(STAGE_KEYS.map((k) => [k, stageAllows(cfg, k, uid, districtId)]));
    return { ok: true, settings: normalizeUserSettings(us.exists ? us.data() : null), features };
  });

  /** Ўз созламасини ўзгартириш (фақат берилган калитлар). Бир хил қиймат қайта — натижа бир хил. */
  exportsObj.setFamilySettings = functions.https.onCall(async (data, context) => {
    const uid = deps.callerUid(context);
    const v = validateUserPatch(userPatchInput(data));
    if (!v.ok) throw fail('FAMILY_SETTINGS_INVALID', { errors: v.errors.slice(0, 10) });
    const ref = db.collection(USER_SETTINGS).doc(uid);
    const settings = await db.runTransaction(async (t) => {
      const s = await t.get(ref);
      const next = normalizeUserSettings({ ...(s.exists ? s.data() : {}), ...v.patch });
      t.set(ref, { ...next, updatedAt: FV.serverTimestamp() });
      return next;
    });
    log({ action: 'setFamilySettings', result: 'ok', user: uid.slice(-4), keys: Object.keys(v.patch) });
    return { ok: true, settings };
  });

  return { loadSettings, userSettingsMany, settingsRef };
}

module.exports = {
  attachFamilyConfig, familyError, messagesOf,
  // соф (тестлар)
  levelOf, stageAllows, validateSettings, normalizeSettings, normalizeUserSettings, validateUserPatch, userPatchInput, birthdayDecision,
  ceremonyDecision, remindOf, editPushClass, notifyKindFor, pushAllowed, summaryDayFor, inRobotPushWindow, inSummaryWindow,
  minuteOfDay, dayKeyOf,
  SETTINGS_DOC, USER_SETTINGS, STAGE_KEYS, MESSAGE_TYPES, REMIND_TYPES, CALM_TYPES, TECH, DEFAULTS, LIMIT_BOUNDS, USER_DEFAULTS, ERRORS, DAY_MS,
};
