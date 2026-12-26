/**
 * «AVA оилавий бонус» — ягона версияли конфиг ва бериш/сарф қоидалари (эга 2026-12-24, DECISIONS D1–D7, SPEC §14а —
 * 17 саволнинг ҳаммасига тавсия этилган жавоб).
 *
 *   • Рўйхат бонуси (D1): 50 000, 17–58 ёш (РЎЙХАТ ПАЙТИДАГИ ёш — Q4), умрда бир марта, Telegram тасдиғи (Q1), women_100k
 *     олган — йўқ (Q2), фақат ёқилган кундан кейин рўйхатдан ўтган (Q3), битта қурилма — битта шахс (Q5).
 *   • Қариндош бонуси (D2/D3): поғонали (сукут 1–5 → 10 000, 6+ → 5 000), сон чекловсиз; ИККАЛА томон AVA'да,
 *     Telegram тасдиқли ва 17–58 (грант пайтида); жуфтликка бир марта; ким олдин келгани аҳамиятсиз; олдинги қариндош
 *     бонуслари санаққа қўшилади (Q7); бир томон тасдиқламаган/туғилган санаси йўқ — `waiting` (retryDays, сукут 30 — Q17).
 *   • Машина бонуси (D4): тасдиқланган машинага (сервис маркази ҳисоботидаги рақам — Q9/Q10) бир марта, оилада ҳам битта;
 *     эски машина бонусини олган рақам — йўқ (Q11).
 *   • Сарф (D5): буюртма товарларининг ≤ maxOrderSharePct (сукут 50%) — БУЮРТМА бўйича барча грантлар бирга; етказиш ҳақи
 *     эмас; энг кам буюртма — конфигдан (сарф пайтида, Q6).
 *   • Бюджет (D6): автоматик тўхтамайди — фақат ҳисоблагич; «Тўхтатиш» (grantsPaused) фақат ЯНГИ грантни тўхтатади, тўхтаган
 *     даврдаги ҳодисалар кейин берилмайди (Q13).
 *   • Админ (D7, Q14): таҳрир фақат superadmin; ҳар ўзгариш — version+1, ўзгармас нусха `incentive_program_versions`,
 *     admin_audit (before/after). Аввал берилган грантлар ўзгармайди (грантда amount/expiresAt/buckets/configVersion муҳри).
 *
 * Коллекциялар (ҳаммаси client-write ЁПИҚ, rules ўзгармайди — SPEC §8):
 *   incentive_programs/ava_family_bonus           — конфиг (сервер; counters — фақат эски нол қийматлар)
 *   incentive_program_counters/ava_family_bonus_s{0..15} — ҳисоблагич shard'лари (M2, сервер; match йўқ = ёпиқ)
 *   family_bonus_retries/{rel_<pairKey>|reg_<personKey>} — йиқилган грант қайта уринишлари (M9, сервер; match йўқ = ёпиқ)
 *   incentive_program_versions/ava_family_bonus_v{n} — ўзгармас нусхалар (rules match йўқ = ёпиқ)
 *   car_bonus_plates/{plateKey}                    — машина рақамини биринчи киритган (match йўқ = ёпиқ)
 *   incentive_program_counters/ava_family_bonus_d{YYYYMMDD}_s{0..15} — КУНЛИК ҳисоблагич (ҳисобот; сервер, match йўқ = ёпиқ)
 *   family_bonus_flags/{id}                        — «шубҳали» белгилар (ФАҚАТ маълумот — грантни тўхтатмайди; сервер,
 *                                                    match йўқ = ёпиқ)
 *   incentive_profiles/{personKey}.familyBonus     — бир кишига берилган жами (тур бўйича) — «энг кўп олганлар» рўйхати
 *   incentive_grants / incentive_ledger / incentive_device_claims / incentive_profiles — мавжуд (incentives.js)
 *
 * Пул — бутун сўм (§8). Логда телефон тўлиқ чиқмайди (§24, §40).
 */
'use strict';

const inc = require('./incentives');
const deviceKeys = require('./device_binding_keys');
const { normalizePlate } = require('./car_insurance');

const CONFIG_ID = 'ava_family_bonus';
const PROGRAMS = 'incentive_programs';
const VERSIONS = 'incentive_program_versions';
const GRANTS = 'incentive_grants';
const LEDGER = 'incentive_ledger';
const PROFILES = 'incentive_profiles';
const DEVICE_CLAIMS = 'incentive_device_claims';
const CAR_PLATES = 'car_bonus_plates';
const STATE = 'family_link_state';
const ADMIN_AUDIT = 'admin_audit';
/**
 * M9/M2 (REVIEW_pre_C): грант транзакцияси йиқилса (масалан ABORTED/вақтинча хато) — бонус йўқолмасин: шу ерда қайта уриниш
 * ҳужжати (сервер, rules match йўқ = ёпиқ). `treeClaimJanitor` (15 дақ.) муддати етганларини қайта юритади; грант id'лари
 * детерминистик + t.create — иккинчи грант бўлмайди. [FAMILY_BONUS_RETRY_MAX] уринишдан кейин `gave_up` (лог).
 */
const RETRIES = 'family_bonus_retries';
const FAMILY_BONUS_RETRY_MAX = 8;
const FAMILY_BONUS_RETRY_DELAY_MS = 10 * 60000;
const FAMILY_BONUS_RETRY_BATCH = 20;
// H1 (эга 2026-12-25): ички синов/пилот ойнаси ОЛИБ ТАШЛАНДИ — ойнада рўйхатда йўқлар бонусни жимгина йўқотарди
// (NOT_IN_STAGE). Оилавий бонус фақат ON (`public`, ҳамма учун) ёки OFF (`off`, эски двигател); янги грантни тўхтатиш —
// админ «Тўхтатиш» (`grantsPaused`). Эски `internal`/`pilot` қиймати (ҳужжатда бўлса) — ўчиқ деб олинади.
const STAGES = Object.freeze(['off', 'public']);
const KINDS = Object.freeze(['registration', 'relative', 'car']);
const ALL_RELATIONS = Object.freeze(['spouse', 'father', 'mother', 'brother', 'sister', 'son', 'daughter',
  'grandfather', 'grandmother', 'grandson', 'granddaughter']);
const CAR_CATEGORIES = Object.freeze(['battery', 'oil', 'tire']);
/** Кейин ўзи тузаладиган сабаблар — қариндош бонуси `waiting` (рақам тасдиғи / туғилган сана). */
const WAIT_CODES = Object.freeze(['PHONE_NOT_VERIFIED', 'AGE_UNKNOWN']);
const BUCKET_SM = 'supermarket';
const MAX_AMOUNT = 10000000;
const MAX_BUDGET_REF = 10000000000000;
const DAY_MS = 86400000;
const TZ_OFFSET_MS = 5 * 3600000;
/**
 * Админ бошқарувлари (эга 2026-12-25): «шубҳали» белгилар — AVA_DECIDED (эга 2026-12-25: «белгилар маъқул»), ФАҚАТ админга маълумот. Ҳеч бири грантни
 * тўхтатмайди/ўзгартирмайди; ёзув грант транзакциясидан КЕЙИН (хатоси — фақат лог). Чегаралар — шу константалар.
 *   DEVICE_SHARED    — қурилма бошқа шахснинг шу турдаги бонусига боғланган (грант рад: DEVICE_TAKEN); жуфтликнинг иккинчи
 *                      томони бўлса `detail.samePair`
 *   FRESH_PAIR       — жуфтликнинг ИККАЛА ҳисоби ҳам [FRESH_PAIR_WINDOW_HOURS] соат ичида рўйхатдан ўтган
 *   RELATIVE_BURST   — бир кишига бир Тошкент кунида ≥ [RELATIVE_BURST_PER_DAY] та қариндош бонуси
 *   AGE_GAP_REJECTED — жуфтлик ёш фарқи текширувидан ўтмади (бонус берилмади)
 *   PLATE_CONTESTED  — машина рақами бошқа шахс томонидан банд (иккинчи шахс ҳам шу рақамни киритди)
 */
const FLAGS = 'family_bonus_flags';
const FLAG_SIGNALS = Object.freeze(['DEVICE_SHARED', 'FRESH_PAIR', 'RELATIVE_BURST', 'AGE_GAP_REJECTED', 'PLATE_CONTESTED']);
const RELATIVE_BURST_PER_DAY = 5;
const FRESH_PAIR_WINDOW_HOURS = 24;
const REPORT_PARTS = Object.freeze(['top', 'daily', 'flags', 'expiry']);
const REPORT_TOP_LIMIT = 50;
const REPORT_DAYS = 30;
const REPORT_FLAGS_LIMIT_DEFAULT = 50;
const REPORT_FLAGS_LIMIT_MAX = 100;
const FLAG_ID_RE = /^[A-Za-z0-9_]{1,200}$/;
const REG_PREFIX = 'ava_reg';
const CAR_PREFIX = 'ava_car';
const REL_PROGRAM = 'relative_link';
const SPOUSE_PROGRAM = 'spouse_link';
const WOMEN_PROGRAM = 'women_100k';
const FP_RE = /^[a-f0-9]{64}$/;
/** Ёш фарқи СУКУТ қийматлари (M3). Амалдаги қиймат — конфигда `relative.ageGap` (йўқ бўлса шу сукут). */
const AGE_GAP_YEARS = Object.freeze({ parent: 15, grandparent: 30 });
const AGE_GAP_MIN = 1;
const AGE_GAP_MAX = 100;

// ══════════════════════ СОФ ФУНКЦИЯЛАР ══════════════════════

const isObj = (v) => v !== null && typeof v === 'object' && !Array.isArray(v);
const isInt = (v, min, max) => Number.isSafeInteger(v) && v >= min && v <= max;

function vErr(path) {
  const e = new Error(`VALIDATION_${path}`);
  e.code = `VALIDATION_${path}`;
  return e;
}

/** Тошкент кунининг боши (ms). */
function tashkentDayStartMs(ms) {
  const d = new Date(ms + TZ_OFFSET_MS);
  return Date.UTC(d.getUTCFullYear(), d.getUTCMonth(), d.getUTCDate()) - TZ_OFFSET_MS;
}

/** Сукут қийматлари (эга D1–D7). registeredSinceMs — [nowMs] кунининг боши (ёқилган кундан — Q3). */
function defaultConfig(nowMs) {
  return {
    stage: 'off', ageMin: 17, ageMax: 58,
    registration: { enabled: true, amount: 50000, registeredSinceMs: tashkentDayStartMs(nowMs) },
    relative: {
      enabled: true, tiers: [{ count: 5, amount: 10000 }], restAmount: 5000, unlimited: true, maxCount: null,
      relations: [...ALL_RELATIONS], retryDays: 30,
      // Ёш фарқи (M3; эга 2026-12-25: админ ўзгартиради): ота/она ва бобо/буви камида шунча йил катта.
      ageGap: { parentYears: AGE_GAP_YEARS.parent, grandparentYears: AGE_GAP_YEARS.grandparent },
    },
    // onePerPerson (M1; эга 2026-12-25: ўчириб-ёқиладиган): true — бир кишига умрда битта машина бонуси.
    car: { enabled: true, amount: 20000, categories: [...CAR_CATEGORIES], onePerPerson: true },
    spend: { validityDays: 365, minOrderAmount: 0, maxOrderSharePct: 50 },
    budgetReference: 200000000000,
  };
}

function onlyKeys(o, keys, path) {
  if (!isObj(o)) throw vErr(path);
  for (const k of Object.keys(o)) if (!keys.includes(k)) throw vErr(path ? `${path}.${k}` : k);
}
function bool(v, path) {
  if (typeof v !== 'boolean') throw vErr(path);
  return v;
}
function int(v, min, max, path) {
  if (!isInt(v, min, max)) throw vErr(path);
  return v;
}
function subset(v, allowed, path, { min = 1 } = {}) {
  if (!Array.isArray(v) || v.length < min || v.length > allowed.length) throw vErr(path);
  const out = [];
  for (const x of v) {
    if (typeof x !== 'string' || !allowed.includes(x) || out.includes(x)) throw vErr(path);
    out.push(x);
  }
  return allowed.filter((x) => out.includes(x)); // барқарор тартиб (тарих/таққослаш учун)
}

/**
 * Админ киритган конфигни текшириш (соф). Номаълум калит, float, манфий, чегарадан ташқари — `VALIDATION_<йўл>`.
 * → тоза конфиг (defaultConfig шакли).
 */
function validateFamilyBonusConfig(input) {
  const c = input;
  onlyKeys(c, ['stage', 'ageMin', 'ageMax', 'registration', 'relative', 'car', 'spend', 'budgetReference'], '');
  if (!STAGES.includes(c.stage)) throw vErr('stage');
  const ageMin = int(c.ageMin, 0, 120, 'ageMin');
  const ageMax = int(c.ageMax, ageMin, 120, 'ageMax');

  const r = c.registration;
  onlyKeys(r, ['enabled', 'amount', 'registeredSinceMs'], 'registration');
  const registration = {
    enabled: bool(r.enabled, 'registration.enabled'),
    amount: int(r.amount, 1, MAX_AMOUNT, 'registration.amount'),
    registeredSinceMs: int(r.registeredSinceMs, 0, 8640000000000000, 'registration.registeredSinceMs'),
  };

  const q = c.relative;
  onlyKeys(q, ['enabled', 'tiers', 'restAmount', 'unlimited', 'maxCount', 'relations', 'retryDays', 'ageGap'], 'relative');
  // Ихтиёрий (эски админ бандли юбормайди): йўқ — сукут 15/30. Берилса — иккаласи ҳам бутун 1…100.
  let ageGap = { parentYears: AGE_GAP_YEARS.parent, grandparentYears: AGE_GAP_YEARS.grandparent };
  if (q.ageGap !== undefined) {
    onlyKeys(q.ageGap, ['parentYears', 'grandparentYears'], 'relative.ageGap');
    ageGap = {
      parentYears: int(q.ageGap.parentYears, AGE_GAP_MIN, AGE_GAP_MAX, 'relative.ageGap.parentYears'),
      grandparentYears: int(q.ageGap.grandparentYears, AGE_GAP_MIN, AGE_GAP_MAX, 'relative.ageGap.grandparentYears'),
    };
  }
  if (!Array.isArray(q.tiers) || q.tiers.length < 1 || q.tiers.length > 10) throw vErr('relative.tiers');
  let prev = 0;
  const tiers = q.tiers.map((t) => {
    onlyKeys(t, ['count', 'amount'], 'relative.tiers');
    if (!isInt(t.count, 1, 1000) || t.count <= prev) throw vErr('relative.tiers');
    if (!isInt(t.amount, 1, MAX_AMOUNT)) throw vErr('relative.tiers');
    prev = t.count;
    return { count: t.count, amount: t.amount };
  });
  const unlimited = bool(q.unlimited, 'relative.unlimited');
  let maxCount = null;
  if (!unlimited) maxCount = int(q.maxCount, Math.max(1, prev), 10000, 'relative.maxCount');
  else if (q.maxCount !== null && q.maxCount !== undefined) throw vErr('relative.maxCount');
  const relative = {
    enabled: bool(q.enabled, 'relative.enabled'), tiers,
    restAmount: int(q.restAmount, 0, MAX_AMOUNT, 'relative.restAmount'), unlimited, maxCount,
    relations: subset(q.relations, ALL_RELATIONS, 'relative.relations'),
    retryDays: int(q.retryDays, 1, 365, 'relative.retryDays'), ageGap,
  };

  const k = c.car;
  onlyKeys(k, ['enabled', 'amount', 'categories', 'onePerPerson'], 'car');
  const car = {
    enabled: bool(k.enabled, 'car.enabled'), amount: int(k.amount, 1, MAX_AMOUNT, 'car.amount'),
    categories: subset(k.categories, CAR_CATEGORIES, 'car.categories'),
    onePerPerson: k.onePerPerson === undefined ? true : bool(k.onePerPerson, 'car.onePerPerson'),
  };

  const s = c.spend;
  onlyKeys(s, ['validityDays', 'minOrderAmount', 'maxOrderSharePct'], 'spend');
  const spend = {
    validityDays: int(s.validityDays, 1, 3650, 'spend.validityDays'),
    minOrderAmount: int(s.minOrderAmount, 0, 100000000, 'spend.minOrderAmount'),
    maxOrderSharePct: int(s.maxOrderSharePct, 1, 100, 'spend.maxOrderSharePct'),
  };
  const budgetReference = int(c.budgetReference, 0, MAX_BUDGET_REF, 'budgetReference');
  return { stage: c.stage, ageMin, ageMax, registration, relative, car, spend, budgetReference };
}

/** Сақланган ҳужжат → таҳрирланадиган конфиг (registeredSince Timestamp → ms). Йўқ/бузуқ майдон — сукутдан. */
function editableOf(doc, nowMs) {
  const d = doc || {};
  const def = defaultConfig(nowMs);
  const rs = d.registration || {};
  const sinceMs = rs.registeredSince && typeof rs.registeredSince.toMillis === 'function'
    ? rs.registeredSince.toMillis() : (isInt(rs.registeredSinceMs, 0, 8640000000000000) ? rs.registeredSinceMs : def.registration.registeredSinceMs);
  return {
    stage: STAGES.includes(d.stage) ? d.stage : def.stage,
    ageMin: isInt(d.ageMin, 0, 120) ? d.ageMin : def.ageMin,
    ageMax: isInt(d.ageMax, 0, 120) ? d.ageMax : def.ageMax,
    registration: { ...def.registration, ...pick(rs, ['enabled', 'amount']), registeredSinceMs: sinceMs },
    relative: { ...def.relative, ...pick(d.relative, ['enabled', 'tiers', 'restAmount', 'unlimited', 'maxCount', 'relations', 'retryDays']),
      ageGap: ageGapOf(d.relative) },
    // onePerPerson: эски ҳужжатда йўқ — true (M1 хулқи); фақат аниқ `false` ўчиради.
    car: { ...def.car, ...pick(d.car, ['enabled', 'amount', 'categories']), onePerPerson: !(isObj(d.car) && d.car.onePerPerson === false) },
    spend: { ...def.spend, ...pick(d.spend, ['validityDays', 'minOrderAmount', 'maxOrderSharePct']) },
    budgetReference: isInt(d.budgetReference, 0, MAX_BUDGET_REF) ? d.budgetReference : def.budgetReference,
  };
}
/** Сақланган `relative.ageGap` → {parentYears, grandparentYears}; йўқ/бузуқ майдон — сукут 15/30 (эски ҳужжат ва версиялар). */
function ageGapOf(rel) {
  const g = isObj(rel) && isObj(rel.ageGap) ? rel.ageGap : {};
  return {
    parentYears: isInt(g.parentYears, AGE_GAP_MIN, AGE_GAP_MAX) ? g.parentYears : AGE_GAP_YEARS.parent,
    grandparentYears: isInt(g.grandparentYears, AGE_GAP_MIN, AGE_GAP_MAX) ? g.grandparentYears : AGE_GAP_YEARS.grandparent,
  };
}
/**
 * Эски админ бандли (янги майдонларни билмайди) сақласа — жорий қиймат сукутга ҚАЙТМАСИН: киришда `relative.ageGap` /
 * `car.onePerPerson` йўқ бўлса, жорий сақланган қиймат қўйилади (соф; кириш ўзгартирилмайди). [before] — editableOf натижаси.
 */
function keepOptional(input, before) {
  if (!isObj(input) || !before) return input;
  const out = { ...input };
  if (isObj(input.relative) && input.relative.ageGap === undefined) out.relative = { ...input.relative, ageGap: { ...before.relative.ageGap } };
  if (isObj(input.car) && input.car.onePerPerson === undefined) out.car = { ...input.car, onePerPerson: before.car.onePerPerson };
  return out;
}
function pick(o, keys) {
  const out = {};
  if (!isObj(o)) return out;
  for (const k of keys) if (o[k] !== undefined) out[k] = o[k];
  return out;
}

/** Барқарор JSON (калитлар тартибланган) — таққослаш ва тарих учун. */
function stable(v) {
  if (Array.isArray(v)) return `[${v.map(stable).join(',')}]`;
  if (isObj(v)) return `{${Object.keys(v).sort().map((k) => `${JSON.stringify(k)}:${stable(v[k])}`).join(',')}}`;
  return JSON.stringify(v === undefined ? null : v);
}
/** Ўзгарган йўллар (`relative.tiers`, `stage`, ...). */
function changedKeys(before, after) {
  const out = [];
  const walk = (a, b, path) => {
    if (isObj(a) && isObj(b)) {
      for (const k of [...new Set([...Object.keys(a), ...Object.keys(b)])].sort()) walk(a[k], b[k], path ? `${path}.${k}` : k);
      return;
    }
    if (stable(a) !== stable(b)) out.push(path);
  };
  walk(before || {}, after || {}, '');
  return out;
}

/**
 * n-чи қариндош гранти суммаси (n — олувчининг тартиб рақами, 1 дан). tiers.count — КУМУЛЯТИВ юқори чегара («N-гача»);
 * ошса — restAmount; unlimited:false ва n > maxCount → 0 (грант йўқ, COUNT_CAP).
 */
function tierAmount(n, rel) {
  const r = rel || {};
  if (!isInt(n, 1, Number.MAX_SAFE_INTEGER)) return 0;
  for (const t of Array.isArray(r.tiers) ? r.tiers : []) {
    if (t && isInt(t.count, 1, 1000000) && n <= t.count) return isInt(t.amount, 0, MAX_AMOUNT) ? t.amount : 0;
  }
  if (r.unlimited === false && !(isInt(r.maxCount, 1, 1000000) && n <= r.maxCount)) return 0;
  return isInt(r.restAmount, 0, MAX_AMOUNT) ? r.restAmount : 0;
}

/** Ёш шарти (Тошкент куни): [birthRaw] — 'YYYY-MM-DD' | 'D.M.YYYY'; [atMs] — қайси пайтдаги ёш. */
function ageCheck(birthRaw, atMs, cfg) {
  const birth = inc.parseBirthDate(birthRaw);
  if (!birth) return { ok: false, code: 'AGE_UNKNOWN' };
  const age = inc.ageAt(birth, atMs);
  const c = cfg || {};
  if (age < c.ageMin || age > c.ageMax) return { ok: false, code: 'AGE_OUT_OF_RANGE', age };
  return { ok: true, age };
}

/**
 * M3 (эга 2026-12-25): ёш фарқи — ота/она фарзандидан камида 15 йил, бобо/буви набирасидан камида 30 йил катта бўлиши
 * керак (жуфтликнинг иккала йўналиши). Бўлмаса — бонус йўқ (боғланиш қолади). Ака-ука, опа-сингил, турмуш ўртоғи —
 * текширилмайди. [rel] — [selfBirthRaw] эгаси учун иккинчи одам ким. Сана йўқ — `AGE_UNKNOWN` (17–58 текширувидагидек кутилади).
 * [gapYears] — конфигдан (`relative.ageGap`: {parentYears, grandparentYears}; эга 2026-12-25 — админ ўзгартиради); берилмаса
 * ёки бузуқ бўлса — сукут 15/30. Аввал берилган грантлар қайта баҳоланмайди.
 */
const OLDER_REL = Object.freeze({ father: 'parent', mother: 'parent', grandfather: 'grandparent', grandmother: 'grandparent' });
const YOUNGER_REL = Object.freeze({ son: 'parent', daughter: 'parent', grandson: 'grandparent', granddaughter: 'grandparent' });
function ageGapCheck(rel, selfBirthRaw, otherBirthRaw, gapYears) {
  const need = ageGapOf({ ageGap: gapYears });
  const kind = OLDER_REL[rel] || YOUNGER_REL[rel];
  if (!kind) return { ok: true };
  const self = inc.parseBirthDate(selfBirthRaw);
  const other = inc.parseBirthDate(otherBirthRaw);
  if (!self || !other) return { ok: false, code: 'AGE_UNKNOWN' };
  const [older, younger] = OLDER_REL[rel] ? [other, self] : [self, other];
  const youngerBornMs = Date.UTC(younger.y, younger.m - 1, younger.d) - TZ_OFFSET_MS; // Тошкент куни боши
  const gap = inc.ageAt(older, youngerBornMs);
  const needYears = kind === 'parent' ? need.parentYears : need.grandparentYears;
  if (gap < needYears) return { ok: false, code: 'AGE_GAP_IMPLAUSIBLE', gap, needYears };
  return { ok: true, gap };
}

/** Конфиг ёқилганми (ҳужжат бор, kind тўғри, stage = public). Эски internal/pilot — ўчиқ (H1). */
function engineActive(cfg) {
  return !!cfg && cfg.kind === CONFIG_ID && cfg.stage === 'public';
}
/**
 * H1 (эга 2026-12-25): босқич рўйхати йўқ — ёқилган бўлса ҲАММА учун. Имзо (personKey, districtId) сақланди — чақирувчилар
 * ўзгармайди; бу параметрлар энди ишлатилмайди.
 */
function stageAllows(cfg, personKey, districtId) { // eslint-disable-line no-unused-vars
  return engineActive(cfg);
}
function personKeyOf(id) {
  const d = String(id || '').replace(/\D/g, '');
  if (d.length === 9) return `998${d}`;
  if (d.length === 12 && d.startsWith('998')) return d;
  return null;
}

/**
 * Буюртма сарф қоидаси (соф) — сарфнинг ЯГОНА дарвозаси (SM, AVA дўкони, олдиндан ҳисоб шу орқали):
 *   • конфиг ёқилган → { pct, minOrderAmount }; ўчиқ → null (эски хулқ — ҳар грант ўз чегараси билан);
 *   • сарф тўхтатилган (`spendPaused`, эга 2026-12-25 «тўхтатиш тугмаси») ёки тўхташ тарихи бор → қоидага
 *     `spendPaused` ва `pause` (incentives.spendPauseOf) қўшилади — дастур ўчиқ бўлса ҳам (`pct: null` — эски улуш қолади).
 * Тўхташ майдонлари йўқ (эски ҳужжат) — натижа аввалгидек айнан { pct, minOrderAmount }.
 */
function spendRulesOf(cfg, personKey, districtId) {
  const pause = cfg && cfg.kind === CONFIG_ID ? inc.spendPauseOf(cfg) : null;
  const withPause = (r) => (pause && (pause.paused || pause.intervals.length) ? { ...r, spendPaused: pause.paused, pause } : r);
  if (!stageAllows(cfg, personKey, districtId)) {
    const r = withPause(null);
    return r ? { pct: null, minOrderAmount: 0, ...r } : null;
  }
  const s = editableOf(cfg, 0).spend;
  return withPause({ pct: s.maxOrderSharePct, minOrderAmount: s.minOrderAmount });
}
/**
 * Грантларни буюртма қоидасига мослаш (соф): оилавий бонус грантлари энг кам буюртмадан паст бўлса — чиқарилади; ҳар
 * грантининг улуши 100% деб олинади (чегара — буюртма бўйича [orderCapOf], админ ўзгартирса дарҳол — Q6); эски грантлар
 * ўз чегараси билан қолади. rules == null — ўзгаришсиз.
 * Сарф тўхтатилган (`rules.spendPaused`) — оилавий бонус грантлари (3 тур ҳам) режага КИРМАЙДИ: буюртма фойдаланувчининг ўз
 * пули билан ўтади; олдиндан ҳисоб ҳам шу функциядан — кўрсатилган ва ечилган сумма бир хил. `rules.pause` бўлса — оилавий
 * грант муддати АМАЛДАГИ қийматга келтирилади (тўхтаган кунлар қайтарилган; incentives.effectiveExpiry).
 */
function applySpendRules(grants, rules, goods, nowMs) {
  if (!rules) return grants;
  const on = rules.pct != null;
  const at = Number.isFinite(nowMs) ? nowMs : Date.now();
  return (grants || [])
    .filter((g) => g.programId !== CONFIG_ID || (rules.spendPaused !== true && (!on || goods >= rules.minOrderAmount)))
    .map((g) => {
      if (g.programId !== CONFIG_ID) return g;
      const out = on ? { ...g, maxOrderSharePct: 100 } : { ...g };
      if (rules.pause) out.expiresAtMs = inc.effectiveExpiry(g, rules.pause, at).ms;
      return out;
    });
}
/** Буюртма бўйича умумий чегара: floor(товарлар × pct / 100). rules == null ёки дастур ўчиқ (pct йўқ) → undefined (эскидек). */
function orderCapOf(goods, rules) {
  if (!rules || rules.pct == null) return undefined;
  const g = Math.max(0, Math.trunc(Number(goods) || 0));
  return Math.floor((g * rules.pct) / 100);
}

/**
 * Буюртма функциялари учун (транзакция ичида ёки ташқарида): [get] — `(ref) => t.get(ref)` ёки `(ref) => ref.get()`.
 * Конфиг + фойдаланувчи тумани (pilot) ўқилади → spendRulesOf.
 */
async function readSpendRules(get, db, userDocId, userData) {
  const s = await get(db.collection(PROGRAMS).doc(CONFIG_ID));
  return spendRulesOf(s.exists ? s.data() : null, personKeyOf(userDocId), (userData || {}).districtId);
}
/** Режа (сарф қоидаси билан): ягона йўл — SM, AVA дўкони, олдиндан ҳисоб. */
function planWithRules(grants, lines, nowMs, rules, goods) {
  return inc.computeIncentivePlan(applySpendRules(grants, rules, goods, nowMs), lines, nowMs, { orderCapAmount: orderCapOf(goods, rules) });
}

/** Бакет калити: туркумлардан (incentives.comboBucketOf — саралланган, '+'). */
function carBucketOf(categories) {
  return inc.comboBucketOf(categories);
}

const NOTICE = Object.freeze({
  granted: {
    uz_Cyrl: { title: 'Табриклаймиз!', body: 'Ҳисобингизга {amount} сўм AVA бонуси тушди — Супермаркет, Food City ва Байрам саватчасида ишлатинг, {days} кун амал қилади.' },
    uz_Latn: { title: 'Tabriklaymiz!', body: "Hisobingizga {amount} söm AVA bonusi tuşdi — Supermarket, Food City va Bayram savatçasida işlating, {days} kun amal qiladi." },
    ru: { title: 'Поздравляем!', body: 'На ваш счёт зачислен бонус AVA {amount} сум — используйте в Супермаркете, Food City и Праздничной корзине, действует {days} дней.' },
  },
  car: {
    uz_Cyrl: { title: 'Машинангиз учун бонус!', body: 'Ҳисобингизга {amount} сўм AVA бонуси тушди — AVA дўконида мой, шина ва аккумуляторга ишлатинг, {days} кун амал қилади.' },
    uz_Latn: { title: 'Maşinangiz uçun bonus!', body: "Hisobingizga {amount} söm AVA bonusi tuşdi — AVA dökonida moy, şina va akkumulyatorga işlating, {days} kun amal qiladi." },
    ru: { title: 'Бонус за ваш автомобиль!', body: 'На ваш счёт зачислен бонус AVA {amount} сум — используйте в магазине AVA на масло, шины и аккумуляторы, действует {days} дней.' },
  },
});
const ERROR_TEXT = Object.freeze({
  PERMISSION_DENIED: ['Рухсат йўқ.', "Ruxsat yöq.", 'Нет доступа.'],
  CONFIG_VERSION_CONFLICT: ['Созламалар бошқа админ томонидан ўзгартирилди. Қайта юкланг.', "Sozlamalar boşqa admin tomonidan özgartirildi. Qayta yuklang.", 'Настройки изменены другим админом. Обновите страницу.'],
  CONFIG_NOT_FOUND: ['Аввал созламаларни сақланг.', "Avval sozlamalarni saqlang.", 'Сначала сохраните настройки.'],
  VALIDATION: ['Маълумот нотўғри.', "Ma'lumot notöğri.", 'Неверные данные.'],
  'VALIDATION_relative.ageGap': ['Ёш фарқи нотўғри киритилган.', "Yoş farqi notöğri kiritilgan.", 'Разница в возрасте указана неверно.'],
  'VALIDATION_relative.ageGap.parentYears': ['Ота-она учун ёш фарқи 1 дан 100 гача бутун сон бўлсин.', "Ota-ona uçun yoş farqi 1 dan 100 gaça butun son bölsin.", 'Разница в возрасте для родителей — целое число от 1 до 100.'],
  'VALIDATION_relative.ageGap.grandparentYears': ['Бобо-буви учун ёш фарқи 1 дан 100 гача бутун сон бўлсин.', "Bobo-buvi uçun yoş farqi 1 dan 100 gaça butun son bölsin.", 'Разница в возрасте для бабушек и дедушек — целое число от 1 до 100.'],
  'VALIDATION_car.onePerPerson': ['«Бир кишига битта машина бонуси» созламаси нотўғри.', "«Bir kişiga bitta maşina bonusi» sozlamasi notöğri.", 'Неверная настройка «один бонус за машину на человека».'],
  VALIDATION_reason: ['Сабабни ёзинг (3–300 белги).', "Sababni yozing (3–300 belgi).", 'Укажите причину (3–300 символов).'],
});
function errorMessages(code) {
  const t = (Object.prototype.hasOwnProperty.call(ERROR_TEXT, code) && ERROR_TEXT[code])
    || ERROR_TEXT[String(code || '').startsWith('VALIDATION') ? 'VALIDATION' : 'PERMISSION_DENIED'];
  return { uz_Cyrl: t[0], uz_Latn: t[1], ru: t[2] };
}
const fill = (s, p) => String(s).replace(/\{(\w+)\}/g, (m, k) => (p[k] == null ? m : String(p[k])));
const money = (n) => Number(n || 0).toLocaleString('ru-RU').replace(/\s/g, ' ');

// ══════════════════════ ҲИСОБ ЎЧИРИЛГАНДА (D5) ══════════════════════

/**
 * Ҳисоб ўчирилганда фаол рағбат грантлари куяди (барча дастурлар): `forfeited`, remaining 0, ledger
 * `forfeit_acct_<grantId>` (t.create — идемпотент), users.incentiveBalance камаяди, дастур counters.forfeitedAmount.
 * → { grants, amount }.
 */
async function forfeitActiveIncentiveGrants(db, admin, userDocIds, deletionRef) {
  const FV = admin.firestore.FieldValue;
  const ts = () => FV.serverTimestamp();
  let grants = 0; let amount = 0;
  for (const id of [...new Set(userDocIds || [])].filter(Boolean)) {
    const snap = await db.collection(GRANTS).where('uid', '==', String(id)).where('status', '==', 'active').get();
    for (const d of snap.docs) {
      const ledgerRef = db.collection(LEDGER).doc(`forfeit_acct_${d.id}`);
      const userRef = db.collection('users').doc(String(id));
      const rem = await db.runTransaction(async (t) => {
        const [g, l, u] = await Promise.all([t.get(d.ref), t.get(ledgerRef), t.get(userRef)]);
        if (!g.exists || l.exists) return -1;
        const gd = g.data() || {};
        if (gd.status !== 'active') return -1;
        const progRef = gd.programId ? db.collection(PROGRAMS).doc(String(gd.programId)) : null;
        // M2: оилавий бонус — shard (ўқиш шарт эмас); эски дастурлар — ҳужжат бор бўлса (аввалгидек).
        const sharded = String(gd.programId || '') === CONFIG_ID;
        const prog = progRef && !sharded ? await t.get(progRef) : null;
        const r = Number.isSafeInteger(gd.remaining) && gd.remaining > 0 ? gd.remaining : 0;
        const zero = {};
        Object.keys(gd.buckets || {}).forEach((k) => { zero[k] = 0; });
        t.update(d.ref, { status: 'forfeited', remaining: 0, buckets: zero, forfeitReason: 'account_deleted', updatedAt: ts() });
        if (r > 0 && u.exists) t.update(userRef, { incentiveBalance: FV.increment(-r), incentiveUpdatedAt: ts() });
        if (r > 0 && (sharded || (prog && prog.exists))) inc.programCounterIncInTx(t, db, FV, gd.programId, { forfeitedAmount: r }, { seed: d.id });
        t.create(ledgerRef, {
          type: 'forfeit_account', uid: String(id), programId: gd.programId || '', grantId: d.id, amount: r,
          actor: 'system:account_deletion', ref: String(deletionRef || ''), at: ts(),
        });
        return r;
      });
      if (rem >= 0) { grants += 1; amount += rem; }
    }
  }
  return { grants, amount };
}

/** M2: ҳисоблагичлар (shard'лар + эски ҳужжат) — админ ва тестлар учун. */
async function readFamilyBonusCounters(db) {
  const s = await db.collection(PROGRAMS).doc(CONFIG_ID).get();
  return inc.readProgramCounters(db, CONFIG_ID, s.exists ? s.data() : null);
}

/**
 * M1/L13: ҳисоб ўчганда шу одамнинг ФАОЛЛАШМАГАН машина рақами даъволари бўшайди (`released`, account_deleted) — рақам
 * қайта берилса ёки ҳақиқий эгаси киритса банд бўлиб қолмасин. Фаоллашган даъво (машинага бонус берилган) — тегилмайди.
 * Идемпотент. → бўшатилганлар сони.
 */
async function releaseCarPlateClaimsForPerson(db, admin, personKeyRaw) {
  const personKey = personKeyOf(personKeyRaw);
  if (!personKey) return 0;
  const FV = admin.firestore.FieldValue;
  const snap = await db.collection(CAR_PLATES).where('personKey', '==', personKey).where('status', '==', 'claimed').limit(50).get();
  let n = 0;
  for (const d of snap.docs) {
    const ok = await db.runTransaction(async (t) => {
      const s = await t.get(d.ref);
      const x = s.exists ? (s.data() || {}) : {};
      if (x.status !== 'claimed' || x.personKey !== personKey) return false;
      t.update(d.ref, { status: 'released', releasedReason: 'account_deleted', releasedAt: FV.serverTimestamp(), updatedAt: FV.serverTimestamp() });
      return true;
    });
    if (ok) n += 1;
  }
  return n;
}

// ══════════════════════ УМУМИЙ ЁРДАМЧИЛАР (family_bonus + invite_bonus) ══════════════════════

/**
 * Шахс калити (998…) бўйича users ҳужжати: янги (12 хонали) ёки эски (9 хонали) id. [get] — `(ref) => ref.get()` ёки
 * транзакцияда `(ref) => t.get(ref)`. → { ref, id, data } | null.
 */
async function findUserDocByKey(get, db, key) {
  for (const id of [key, key.slice(3)]) {
    const s = await get(db.collection('users').doc(id));
    if (s.exists) return { ref: s.ref, id: s.id, data: s.data() || {} };
  }
  return null;
}
/** Рўйхатдан ўтган вақт — Firebase Auth (сервер манбаси; телефондан ўзгармайди). Олиб бўлмаса — null ([onError] — лог). */
async function authRegisteredMsOfPhone(admin, personKey, onError) {
  try {
    const rec = await admin.auth().getUserByPhoneNumber(`+${personKey}`);
    const t = Date.parse(rec.metadata && rec.metadata.creationTime);
    return Number.isFinite(t) ? t : null;
  } catch (e) {
    if (typeof onError === 'function') onError(e);
    return null;
  }
}
/**
 * Қурилма даъвоси (family_links қоидаси; транзакция ичида, ЎҚИШ босқичи): алиас → калит; эски хом даъво ҳам текширилади.
 * → { code: 'NO_DEVICE' } | { code: 'DEVICE_TAKEN', takenBy, key } | { ref, key } (key — қурилманинг канон калити).
 */
async function readDeviceClaimInTx(t, db, personKey, prefix) {
  const as = await t.get(db.collection('device_aliases').doc(personKey));
  const ad = as.exists ? (as.data() || {}) : {};
  const devRef = deviceKeys.refFromStored(ad.deviceFingerprintHash, ad.keyVersion);
  if (!devRef || !FP_RE.test(devRef.key)) return { code: 'NO_DEVICE' };
  const ref = db.collection(DEVICE_CLAIMS).doc(`${prefix}_${devRef.key}`);
  const snaps = [await t.get(ref)];
  if (devRef.legacy) snaps.push(await t.get(db.collection(DEVICE_CLAIMS).doc(`${prefix}_${String(ad.deviceFingerprintHash).trim().toLowerCase()}`)));
  const other = snaps.find((s) => s.exists && (s.data() || {}).personKey !== personKey);
  if (other) return { code: 'DEVICE_TAKEN', takenBy: String((other.data() || {}).personKey || ''), key: devRef.key };
  return { ref, key: devRef.key };
}

// ══════════════════════ CLOUD ҚИСМИ ══════════════════════

/**
 * deps: { functions, db, admin, requireCallerRole, notifyUserInApp, isPhoneVerified, nowMs?, registeredMsOfPhone? }.
 * Қайтаради: API (grantRegistration, grantRelativePair, relativeConfig, claimCarPlate, activateCarBonus, spendRulesFor,
 * readConfig) ва exportsObj'га admin callable'лар.
 */
function attachFamilyBonus(exportsObj, deps) {
  const { functions, db, admin, requireCallerRole, notifyUserInApp, isPhoneVerified } = deps;
  const HttpsError = functions.https.HttpsError;
  const FV = admin.firestore.FieldValue;
  const TS = admin.firestore.Timestamp;
  const ts = () => FV.serverTimestamp();
  const now = () => (deps.nowMs ? deps.nowMs() : Date.now());
  const log = (o) => console.log(JSON.stringify({ module: 'family_bonus', ...o }));
  const tail = (p) => `***${String(p || '').slice(-4)}`;
  const fail = (status, code, extra = {}) => new HttpsError(status, errorMessages(code).uz_Cyrl, { code, messages: errorMessages(code), ...extra });
  const cfgRef = db.collection(PROGRAMS).doc(CONFIG_ID);

  async function readConfig() {
    const s = await cfgRef.get();
    return s.exists ? (s.data() || null) : null;
  }
  const userDocByKey = (key) => findUserDocByKey((ref) => ref.get(), db, key);
  /** Рўйхатдан ўтган вақт — Firebase Auth (сервер манбаси; телефондан ўзгармайди). Олиб бўлмаса — null. */
  async function registeredMsOf(personKey) {
    if (deps.registeredMsOfPhone) return deps.registeredMsOfPhone(personKey);
    return authRegisteredMsOfPhone(admin, personKey, (e) => log({ action: 'registeredMs', result: 'error',
      errorCode: (e && e.code) || 'AUTH_LOOKUP_FAILED', userId: tail(personKey) }));
  }
  /** Муҳрланган туғилган сана билан фойдаланувчи (incentive_profiles — incentives.js қоидаси). */
  function frozenView(userData, profSnap) {
    const frozen = profSnap && profSnap.exists ? (profSnap.data() || {}) : {};
    const patch = inc.frozenPatch(userData, frozen);
    return { view: inc.withFrozen(userData, { ...frozen, ...patch }), patch };
  }
  async function notify(user, kind, params) {
    if (!user || typeof notifyUserInApp !== 'function') return;
    const lang = ['uz_Cyrl', 'uz_Latn', 'ru'].includes(user.data.appLang) ? user.data.appLang : 'uz_Cyrl';
    const t = NOTICE[kind][lang];
    try {
      await notifyUserInApp({ userId: user.id, title: t.title, body: fill(t.body, params), category: 'info',
        source: 'family_bonus', dataType: 'family_bonus', screen: kind === 'car' ? 'ava_store' : 'supermarket' });
    } catch (e) { log({ action: 'notify', result: 'error', errorCode: 'NOTIFY_FAILED', kind }); }
  }
  const deviceClaimInTx = (t, personKey, prefix) => readDeviceClaimInTx(t, db, personKey, prefix);
  /** Ягона грант ёзиши (транзакция ичида, барча ЎҚИШлардан КЕЙИН). */
  function writeGrantInTx(t, g) {
    const { cfg, rb, grantRef, user, personKey, kind, amount, buckets, extra, actor } = g;
    const validityDays = editableOf(cfg, 0).spend.validityDays;
    const expiresAt = TS.fromMillis(now() + validityDays * DAY_MS);
    inc.applyRegionGrantInTx(t, rb, amount, FV); // фақат ҳисоблагич (D6 — тўхтатмайди)
    t.create(grantRef, {
      uid: user.id, personKey, programId: CONFIG_ID, programKey: CONFIG_ID, bonusKind: kind, amount, remaining: amount, buckets,
      maxOrderSharePct: editableOf(cfg, 0).spend.maxOrderSharePct, scope: Object.keys(buckets)[0], status: 'active', expiresAt,
      configVersion: Number.isSafeInteger(cfg.version) ? cfg.version : 0, ...extra, createdAt: ts(), updatedAt: ts(),
    });
    t.update(user.ref, { incentiveBalance: FV.increment(amount), incentiveUpdatedAt: ts() });
    // M2: ҳисоблагич — shard'да (конфиг ҳужжати буюртма транзакцияларида ўқилади — уни ёзмаймиз). Кунлик ҳисоблагич ҳам
    // шу ерда (Тошкент куни; ҳисобот «кунлик ўсиш»).
    const at = now();
    inc.programCounterIncInTx(t, db, FV, CONFIG_ID, {
      grantedAmount: amount, grantedCount: 1, [`${kind}.grantedAmount`]: amount, [`${kind}.grantedCount`]: 1,
    }, { seed: grantRef.id, nowMs: at });
    // Бир кишига берилган жами (ҳисобот «энг кўп олганлар» — скансиз, индексли сўров): мавжуд сервер-only профил ҳужжати.
    // Берилган сумма (брутто) — бекор қилиш/куйиш бу сонни камайтирмайди. registeredAtMs — FRESH_PAIR белгиси учун.
    t.set(db.collection(PROFILES).doc(personKey), {
      uid: personKey,
      familyBonus: {
        grantedAmount: FV.increment(amount), grantedCount: FV.increment(1), lastGrantAtMs: at,
        [kind]: { grantedAmount: FV.increment(amount), grantedCount: FV.increment(1) },
        ...(kind === 'registration' && extra && Number.isSafeInteger(extra.registeredAtMs) ? { registeredAtMs: extra.registeredAtMs } : {}),
      },
      updatedAt: ts(),
    }, { merge: true });
    t.create(db.collection(LEDGER).doc(`grant_${grantRef.id}`), {
      type: 'grant', uid: user.id, programId: CONFIG_ID, bonusKind: kind, grantId: grantRef.id, amount, buckets,
      configVersion: Number.isSafeInteger(cfg.version) ? cfg.version : 0, actor, at: ts(),
    });
    return { validityDays };
  }
  /**
   * «Шубҳали» белги (ФАҚАТ маълумот; грантдан КЕЙИН, грантга таъсир қилмайди — хатоси фақат лог). Детерминистик id: бир
   * ҳодиса қайта баҳоланса янги ҳужжат эмас — `count`+1 ва `lastAtMs`. Логда телефон тўлиқ чиқмайди.
   */
  async function flag(id, signal, data) {
    try {
      const ref = db.collection(FLAGS).doc(id);
      const at = now();
      const base = { personKey: '', otherKey: '', pairKey: '', plateKey: '', bonusKind: '', detail: {}, ...data };
      try {
        await ref.create({ signal, ...base, count: 1, firstAtMs: at, lastAtMs: at, createdAt: ts(), updatedAt: ts() });
      } catch (e) {
        if (!(e && (e.code === 6 || /ALREADY_EXISTS/i.test(String(e.message))))) throw e;
        await ref.update({ count: FV.increment(1), lastAtMs: at, detail: base.detail, updatedAt: ts() });
      }
      log({ action: 'flag', result: 'ok', signal, bonusKind: base.bonusKind, userId: tail(base.personKey) });
    } catch (e) {
      log({ action: 'flag', result: 'error', errorCode: 'FAMILY_BONUS_FLAG_WRITE_FAILED', signal });
    }
  }
  /** Умумий рад: конфиг, тур, тўхтатиш. */
  function commonGate(cfg, kind) {
    if (!engineActive(cfg)) return 'PROGRAM_OFF';
    if (!editableOf(cfg, 0)[kind].enabled) return 'KIND_OFF';
    if (cfg.grantsPaused === true) return 'GRANTS_PAUSED';
    return null;
  }

  /** Қайта уриниш ҳужжати (бор бўлса — фақат охирги хато коди; gave_up — тегилмайди). Хатоси — фақат лог. */
  async function recordRetry(id, data, errorCode) {
    const ref = db.collection(RETRIES).doc(id);
    try {
      await ref.create({ ...data, attempts: 0, state: 'pending', nextAtMs: now() + FAMILY_BONUS_RETRY_DELAY_MS, lastErrorCode: errorCode,
        createdAt: ts(), updatedAt: ts() });
      log({ action: 'retryRecorded', result: 'pending', errorCode, kind: data.kind });
    } catch (e) {
      if (e && (e.code === 6 || /ALREADY_EXISTS/i.test(String(e.message)))) {
        await ref.update({ lastErrorCode: errorCode, updatedAt: ts() }).catch(() => {});
      } else {
        log({ action: 'retryRecorded', result: 'error', errorCode: 'FAMILY_BONUS_RETRY_WRITE_FAILED', kind: data.kind });
      }
    }
  }
  const errCodeOf = (e) => String((e && (e.details && e.details.code)) || (e && e.code) || 'GRANT_FAILED').slice(0, 60);

  /**
   * Муддати етган қайта уринишлар (treeClaimJanitor'дан). Ҳар бир ҳужжат транзакцияда «ижарага» олинади (attempts+1,
   * nextAtMs олдинга) — устма-уст тиклар бир ҳужжатни икки марта юритмайди. Муваффақият (хато йўқ) → ҳужжат ўчади.
   */
  async function runRetries({ nowMs = now(), limit = FAMILY_BONUS_RETRY_BATCH } = {}) {
    const stat = { due: 0, done: 0, failed: 0, gaveUp: 0 };
    const snap = await db.collection(RETRIES).where('nextAtMs', '<=', nowMs).orderBy('nextAtMs').limit(limit).get();
    for (const d of snap.docs) {
      stat.due += 1;
      const lease = await db.runTransaction(async (t) => {
        const s = await t.get(d.ref);
        const x = s.exists ? (s.data() || {}) : null;
        if (!x || x.state !== 'pending' || !(Number(x.nextAtMs) <= nowMs)) return null;
        const attempts = Number.isSafeInteger(x.attempts) ? x.attempts : 0;
        if (attempts >= FAMILY_BONUS_RETRY_MAX) {
          t.update(d.ref, { state: 'gave_up', nextAtMs: Number.MAX_SAFE_INTEGER, gaveUpAt: ts(), updatedAt: ts() });
          return { gaveUp: true, x, attempts };
        }
        t.update(d.ref, { attempts: attempts + 1, nextAtMs: nowMs + FAMILY_BONUS_RETRY_DELAY_MS, updatedAt: ts() });
        return { x, attempts: attempts + 1 };
      });
      if (!lease) continue;
      if (lease.gaveUp) {
        stat.gaveUp += 1;
        console.error(JSON.stringify({ module: 'family_bonus', action: 'runRetries', result: 'gave_up', errorCode: 'FAMILY_BONUS_RETRY_GAVE_UP',
          kind: lease.x.kind, attempts: lease.attempts, lastErrorCode: lease.x.lastErrorCode || '' }));
        continue;
      }
      let ok = false;
      try {
        if (lease.x.kind === 'relative') {
          const r = await grantRelativePair({ sides: lease.x.sides || [], pairKey: lease.x.pairKey });
          ok = !Object.values(r.results || {}).includes('error');
        } else if (lease.x.kind === 'registration') {
          await grantRegistration(lease.x.userDocId);
          ok = true;
        }
      } catch (e) { ok = false; }
      if (ok) {
        await d.ref.delete();
        stat.done += 1;
      } else stat.failed += 1;
    }
    if (stat.due) log({ action: 'runRetries', result: 'ok', ...stat });
    return stat;
  }

  // ── 3.1 Рўйхат бонуси ──
  /** [userDocId] — users ҳужжати id'си (998… ёки эски 9 хонали). → { result, code? }. */
  async function grantRegistration(userDocId) {
    const started = now();
    const personKey = personKeyOf(userDocId);
    if (!personKey) return { result: 'skip', code: 'INVALID_USER' };
    const done = (o) => {
      log({ action: 'grantRegistration', bonusKind: 'registration', result: o.result, errorCode: o.code, userId: tail(personKey), durationMs: now() - started });
      return o;
    };
    const cfg0 = await readConfig();
    const gate0 = commonGate(cfg0, 'registration');
    if (gate0) return done({ result: 'skip', code: gate0 });
    const grantRef = db.collection(GRANTS).doc(`${REG_PREFIX}_${personKey}`);
    if ((await grantRef.get()).exists) return done({ result: 'duplicate' });
    const registeredMs = await registeredMsOf(personKey);
    const userRef = db.collection('users').doc(String(userDocId));
    const profRef = db.collection(PROFILES).doc(personKey);
    const oldRefs = [...new Set([personKey, personKey.slice(3)])].map((id) => db.collection(GRANTS).doc(inc.grantIdOf(WOMEN_PROGRAM, id)));
    const registrationTx = () => db.runTransaction(async (t) => {
      const [cs, gs, us, ps, ...olds] = await Promise.all([t.get(cfgRef), t.get(grantRef), t.get(userRef), t.get(profRef),
        ...oldRefs.map((r) => t.get(r))]);
      if (gs.exists) return { result: 'duplicate' };
      const cfg = cs.exists ? (cs.data() || {}) : null;
      const gate = commonGate(cfg, 'registration');
      if (gate) return { result: 'skip', code: gate };
      if (!us.exists) return { result: 'skip', code: 'NOT_ON_AVA' };
      const ud = us.data() || {};
      if (olds.some((s) => s.exists)) return { result: 'skip', code: 'ALREADY_HAD_WELCOME' };
      const c = editableOf(cfg, 0);
      if (registeredMs == null || registeredMs < c.registration.registeredSinceMs) return { result: 'skip', code: 'NOT_NEW_USER' };
      if (!isPhoneVerified(ud, personKey)) return { result: 'skip', code: 'PHONE_NOT_VERIFIED' };
      const { view, patch } = frozenView(ud, ps);
      const age = ageCheck(view.birthDate, registeredMs, c); // рўйхат пайтидаги ёш (Q4)
      const dev = await deviceClaimInTx(t, personKey, REG_PREFIX);
      const rb = await inc.readRegionBudgetInTx(t, db, ud);
      if (Object.keys(patch).length) t.set(profRef, { uid: personKey, ...patch, updatedAt: ts() }, { merge: true });
      if (!age.ok) return { result: 'skip', code: age.code };
      if (dev.code) return { result: 'skip', code: dev.code, takenBy: dev.takenBy };
      t.set(dev.ref, { programId: REG_PREFIX, personKey, keyVersion: deviceKeys.KEY_VERSION, updatedAt: ts() }, { merge: true });
      const amount = c.registration.amount;
      const w = writeGrantInTx(t, {
        cfg, rb, grantRef, user: { ref: userRef, id: us.id }, personKey, kind: 'registration', amount,
        buckets: { [BUCKET_SM]: amount }, extra: { registeredAtMs: registeredMs }, actor: 'system:family_bonus',
      });
      return { result: 'granted', amount, validityDays: w.validityDays };
    });
    let out;
    try {
      out = await registrationTx();
    } catch (e) {
      await recordRetry(`reg_${personKey}`, { kind: 'registration', userDocId: String(userDocId), personKey }, errCodeOf(e));
      throw e;
    }
    if (out.code === 'DEVICE_TAKEN') {
      await flag(`dev_registration_${personKey}`, 'DEVICE_SHARED', { personKey, otherKey: out.takenBy || '', bonusKind: 'registration' });
    }
    delete out.takenBy; // ички маълумот (бошқа шахс рақами) — чақирувчига қайтмайди
    if (out.result === 'granted') {
      await notify({ id: String(userDocId), data: (await userRef.get()).data() || {} }, 'granted', { amount: money(out.amount), days: out.validityDays });
    }
    return done(out);
  }

  // ── 3.2 Қариндош бонуси ──
  /** Янги двигател ёқилганми (қариндош йўли учун). → конфиг ёки null. */
  async function relativeConfig() {
    const cfg = await readConfig();
    return engineActive(cfg) ? cfg : null;
  }

  /**
   * Жуфтлик бонуси (иккала томонга бир қоида). sides: [{key, rel}] — rel: «бу одам учун иккинчиси ким».
   * → { results:{[key]: granted|duplicate|skip|waiting|error}, codes:{[key]: code}, pairCode?, waiting:bool }.
   */
  async function grantRelativePair({ sides, pairKey }) {
    const started = now();
    const cfg = await readConfig();
    const res = { results: {}, codes: {}, waiting: false };
    const all = (result, code) => {
      for (const s of sides) { res.results[s.key] = result; if (code) res.codes[s.key] = code; }
      if (code) res.pairCode = code;
      return res;
    };
    const finish = () => {
      log({ action: 'grantRelativePair', bonusKind: 'relative', result: res.waiting ? 'waiting' : 'done', errorCode: res.pairCode,
        results: Object.fromEntries(Object.entries(res.results).map(([k, v]) => [tail(k), v])), durationMs: now() - started });
      return res;
    };
    const gate = commonGate(cfg, 'relative');
    if (gate) return finish(all('skip', gate));
    const c = editableOf(cfg, 0);
    // Жуфтлик шарти (D2/D3): битта томон ўтмаса — иккаласига ҳам йўқ. Аввал қатъий сабаблар, кейин кутиладиганлар.
    const views = [];
    for (const s of sides) {
      const user = await userDocByKey(s.key);
      const prof = await db.collection(PROFILES).doc(s.key).get();
      views.push({ ...s, user, prof });
    }
    const hard = [];
    const soft = [];
    let gapFail = null;
    for (const v of views) {
      if (!v.user) { hard.push('NOT_ON_AVA'); continue; }
      if (!c.relative.relations.includes(v.rel)) hard.push('RELATION_NOT_ELIGIBLE');
      if (!isPhoneVerified(v.user.data, v.key)) soft.push('PHONE_NOT_VERIFIED');
      v.birthDate = frozenView(v.user.data, v.prof).view.birthDate;
      const a = ageCheck(v.birthDate, now(), c);
      if (!a.ok) (a.code === 'AGE_UNKNOWN' ? soft : hard).push(a.code);
    }
    // M3: ёш фарқи (иккала томон санаси маълум бўлса; йўқ бўлса — юқоридаги AGE_UNKNOWN кутиш).
    if (!hard.length && !soft.length && views.length === 2) {
      for (const [self, other] of [[views[0], views[1]], [views[1], views[0]]]) {
        const g = ageGapCheck(self.rel, self.birthDate, other.birthDate, c.relative.ageGap);
        if (!g.ok && g.code === 'AGE_GAP_IMPLAUSIBLE') {
          hard.push(g.code);
          gapFail = { personKey: self.key, otherKey: other.key, relation: self.rel, gapYears: g.gap, needYears: g.needYears };
          break;
        }
      }
    }
    if (gapFail && hard[0] === 'AGE_GAP_IMPLAUSIBLE') {
      // Аввал (олдинги чегара билан) бонус олган жуфтлик қайта баҳоланса — белги ёзилмайди (берилган грант ўзгармайди).
      const had = await db.collection(GRANTS).doc(inc.grantIdOf(REL_PROGRAM, `${gapFail.personKey}_${pairKey}`)).get();
      if (!had.exists) {
        await flag(`gap_${pairKey}`, 'AGE_GAP_REJECTED', { personKey: gapFail.personKey, otherKey: gapFail.otherKey, pairKey, bonusKind: 'relative',
          detail: { relation: gapFail.relation, gapYears: gapFail.gapYears, needYears: gapFail.needYears } });
      }
    }
    if (hard.length) return finish(all('skip', hard[0]));
    if (soft.length) { res.waiting = true; return finish(all('waiting', soft[0])); }
    for (const v of views) {
      try {
        const g = await grantRelativeSide(v, pairKey);
        res.results[v.key] = g.result;
        if (g.code) res.codes[v.key] = g.code;
      } catch (e) {
        res.results[v.key] = 'error';
        res.errorCode = errCodeOf(e);
        log({ action: 'grantRelativeSide', result: 'error', errorCode: 'GRANT_FAILED', userId: tail(v.key), msg: String((e && e.message) || e).slice(0, 160) });
      }
    }
    // FRESH_PAIR (фақат маълумот): бонус берилди ва ИККАЛА ҳисоб ҳам яқинда рўйхатдан ўтган (рўйхат бонуси пайтида
    // профилга ёзилган registeredAtMs — қўшимча ўқишсиз, юқорида ўқилган профиллардан).
    if (views.length === 2 && Object.values(res.results).includes('granted')) {
      const regMs = views.map((v) => {
        const f = v.prof && v.prof.exists ? ((v.prof.data() || {}).familyBonus || {}) : {};
        return Number.isSafeInteger(f.registeredAtMs) ? f.registeredAtMs : null;
      });
      const at = now();
      const windowMs = FRESH_PAIR_WINDOW_HOURS * 3600000;
      if (regMs.every((m) => m != null && at - m >= 0 && at - m <= windowMs)) {
        await flag(`fresh_${pairKey}`, 'FRESH_PAIR', { personKey: views[0].key, otherKey: views[1].key, pairKey, bonusKind: 'relative',
          detail: { hoursSinceRegistration: regMs.map((m) => Math.floor((at - m) / 3600000)), windowHours: FRESH_PAIR_WINDOW_HOURS } });
      }
    }
    // M9: бир томон хатоси — қайта уриниш (иккала томон қайта юритилади: олган томон — duplicate, иккинчи грант йўқ).
    if (Object.values(res.results).includes('error')) {
      await recordRetry(`rel_${pairKey}`, { kind: 'relative', pairKey, sides: sides.map((s) => ({ key: s.key, rel: s.rel })) }, res.errorCode);
      res.retry = true;
    }
    delete res.errorCode;
    return finish();
  }

  async function grantRelativeSide(v, pairKey) {
    const personKey = v.key;
    const grantRef = db.collection(GRANTS).doc(inc.grantIdOf(REL_PROGRAM, `${personKey}_${pairKey}`)); // id схемаси сақланади
    const spouseRef = db.collection(GRANTS).doc(inc.grantIdOf(SPOUSE_PROGRAM, personKey));
    const stateRef = db.collection(STATE).doc(personKey);
    const profRef = db.collection(PROFILES).doc(personKey);
    const out = await db.runTransaction(async (t) => {
      const [cs, gs, sp, ss, us, ps] = await Promise.all([t.get(cfgRef), t.get(grantRef), t.get(spouseRef), t.get(stateRef),
        t.get(v.user.ref), t.get(profRef)]);
      if (gs.exists) return { result: 'duplicate' };
      if (v.rel === 'spouse' && sp.exists && (sp.data() || {}).pairKey === pairKey) return { result: 'duplicate' };
      const cfg = cs.exists ? (cs.data() || {}) : null;
      const gate = commonGate(cfg, 'relative');
      if (gate) return { result: 'skip', code: gate };
      if (!us.exists) return { result: 'skip', code: 'NOT_ON_AVA' };
      const ud = us.data() || {};
      const c = editableOf(cfg, 0);
      const used = ss.exists && Number.isInteger((ss.data() || {}).relBonusCount) ? ss.data().relBonusCount : 0;
      const n = used + 1; // олдинги қариндош бонуслари санаққа қўшилади (Q7)
      const amount = tierAmount(n, c.relative);
      const dev = await deviceClaimInTx(t, personKey, REL_PROGRAM);
      const rb = await inc.readRegionBudgetInTx(t, db, ud);
      const { patch } = frozenView(ud, ps);
      if (Object.keys(patch).length) t.set(profRef, { uid: personKey, ...patch, updatedAt: ts() }, { merge: true });
      if (amount <= 0) return { result: 'skip', code: 'COUNT_CAP' };
      if (dev.code) return { result: 'skip', code: dev.code, takenBy: dev.takenBy };
      // Бир Тошкент кунидаги қариндош бонуслари сони (RELATIVE_BURST белгиси учун; шу транзакцияда ўқилган ҳужжат).
      const day = inc.tashkentDayKey(now());
      const sd = ss.exists ? (ss.data() || {}) : {};
      const dayCount = (sd.relBonusDay === day && Number.isInteger(sd.relBonusDayCount) ? sd.relBonusDayCount : 0) + 1;
      t.set(stateRef, { relBonusCount: FV.increment(1), relBonusDay: day, relBonusDayCount: dayCount, updatedAt: ts() }, { merge: true });
      t.set(dev.ref, { programId: REL_PROGRAM, personKey, keyVersion: deviceKeys.KEY_VERSION, updatedAt: ts() }, { merge: true });
      const w = writeGrantInTx(t, {
        cfg, rb, grantRef, user: { ref: v.user.ref, id: us.id }, personKey, kind: 'relative', amount,
        buckets: { [BUCKET_SM]: amount }, extra: { ordinal: n, pairKey, relation: v.rel }, actor: 'system:family_bonus',
      });
      return { result: 'granted', amount, validityDays: w.validityDays, day, dayCount };
    });
    if (out.result === 'granted') await notify(v.user, 'granted', { amount: money(out.amount), days: out.validityDays });
    if (out.code === 'DEVICE_TAKEN') {
      const otherSide = String(pairKey || '').split('_').find((k) => k && k !== personKey) || '';
      await flag(`dev_relative_${personKey}`, 'DEVICE_SHARED', { personKey, otherKey: out.takenBy || '', pairKey, bonusKind: 'relative',
        detail: { samePair: !!out.takenBy && out.takenBy === otherSide } });
    }
    if (out.result === 'granted' && out.dayCount >= RELATIVE_BURST_PER_DAY) {
      await flag(`burst_${personKey}_${out.day}`, 'RELATIVE_BURST', { personKey, bonusKind: 'relative',
        detail: { day: out.day, dayCount: out.dayCount, threshold: RELATIVE_BURST_PER_DAY } });
    }
    delete out.takenBy;
    return out;
  }

  // ── 3.3 Машина бонуси ──
  // M1 (эга 2026-12-25): бир кишига умрда БИТТА машина бонуси (грант id `ava_car_<personKey>`); бир машинага ҳам битта
  // (`car_bonus_plates/{plateKey}.status = activated`). Пул фақат мавжуд оқимда — AVA сервис ходими
  // (insuranceSubmitServiceReport: admin/superadmin ёки reporterPhones'даги staff/finance) ҳисоботида рақам келганда.
  // `car.onePerPerson` (эга 2026-12-25: «ўчириб ёқиш қўй»; сукут true = юқоридаги M1 хулқи). ЎЧИҚ (false) бўлганда:
  //   • фақат «бир машинага битта» қоидаси қолади (даъво `activated` — транзакцияда); бир одам бир нечта тасдиқланган
  //     машинаси учун бир нечта бонус олиши мумкин;
  //   • «эски даъво бўшайди» ИККАЛА режимда бир хил: бир киши бир вақтда битта ФАОЛЛАШМАГАН рақамни банд қилади (рақам
  //     алмашса олдингиси `released`); фаоллашган даъво тегилмайди;
  //   • грант id: одамнинг БИРИНЧИ машина гранти доим `ava_car_<personKey>`; кейингилари `ava_car_<plateKey>_<personKey>`.
  //     Шунинг учун қайта ЁҚИЛГАНДА ўчиқ даврда олганлар ҳам «олган» ҳисобланади (ava_car_<personKey> бор) — янги бонус йўқ;
  //     берилган грантлар ўзгармайди.
  /**
   * Машина рақами даъвоси: биринчи киритган ютади. Шу одамнинг олдинги ФАОЛЛАШМАГАН даъволари бўшатилади (`released`) —
   * бир киши бир вақтда битта рақамни банд қилади. Машина бонусини олган одам — янги даъво йўқ. Пул ҳали берилмайди.
   */
  async function claimCarPlate(userDocId, userData) {
    const personKey = personKeyOf(userDocId);
    const plateKey = normalizePlate((userData || {}).carPlate);
    if (!personKey || !plateKey) return { result: 'skip', code: 'NO_PLATE' };
    const cfg = await readConfig();
    if (!engineActive(cfg) || !editableOf(cfg, 0).car.enabled) return { result: 'skip', code: 'PROGRAM_OFF' };
    const onePerPerson = editableOf(cfg, 0).car.onePerPerson;
    const ref = db.collection(CAR_PLATES).doc(plateKey);
    const personGrantRef = db.collection(GRANTS).doc(`${CAR_PREFIX}_${personKey}`);
    const mineQ = db.collection(CAR_PLATES).where('personKey', '==', personKey).where('status', '==', 'claimed').limit(10);
    const r = await db.runTransaction(async (t) => {
      const [s, pg, mine] = await Promise.all([t.get(ref), t.get(personGrantRef), t.get(mineQ)]);
      if (onePerPerson && pg.exists) return { result: 'skip', code: 'ALREADY_HAD_CAR_BONUS' };
      const x = s.exists ? (s.data() || {}) : null;
      const free = !x || x.status === 'released';
      if (!free && x.personKey !== personKey) return { result: 'taken', takenBy: String(x.personKey || '') };
      let released = 0;
      for (const d of mine.docs) {
        if (d.id === plateKey) continue;
        t.update(d.ref, { status: 'released', releasedReason: 'plate_changed', releasedAt: ts(), updatedAt: ts() });
        released += 1;
      }
      if (!free) return { result: 'own', released };
      t.set(ref, { plateKey, personKey, uid: String(userDocId), status: 'claimed', createdAt: ts(), updatedAt: ts() });
      inc.programCounterIncInTx(t, db, FV, CONFIG_ID, { 'car.claimedCount': 1 }, { seed: `${CAR_PLATES}_${plateKey}` });
      return { result: 'claimed', released };
    });
    log({ action: 'claimCarPlate', bonusKind: 'car', result: r.result, errorCode: r.code, released: r.released || 0, userId: tail(personKey) });
    if (r.result === 'taken') {
      await flag(`plate_${plateKey}_${personKey}`, 'PLATE_CONTESTED', { personKey, otherKey: r.takenBy || '', plateKey, bonusKind: 'car' });
    }
    delete r.takenBy;
    return r;
  }

  /**
   * Фаоллашув — AVA сервис маркази ҳисоботида рақам (Q9/Q10). → { result: granted|no_claim|duplicate|not_eligible|skip, code? }.
   */
  async function activateCarBonus({ plateKey, reportId, centerId, date }) {
    const started = now();
    const done = (o) => {
      log({ action: 'activateCarBonus', bonusKind: 'car', result: o.result, errorCode: o.code, durationMs: now() - started });
      return o;
    };
    if (!plateKey) return done({ result: 'skip', code: 'NO_PLATE' });
    const cfg0 = await readConfig();
    const gate0 = commonGate(cfg0, 'car');
    if (gate0) return done({ result: 'skip', code: gate0 });
    const claimRef = db.collection(CAR_PLATES).doc(plateKey);
    const claim = await claimRef.get();
    const c0 = claim.exists ? (claim.data() || {}) : null;
    if (c0 && c0.status === 'activated') return done({ result: 'duplicate' });
    if (!c0 || c0.status !== 'claimed') return done({ result: 'no_claim' });
    // Эски машина бонусини олган рақам (суғурта «bonus» варианти) — 20 000 йўқ (Q11).
    const old = await db.collection('insurance_enrollments').where('plateKey', '==', plateKey).where('option', '==', 'bonus').limit(1).get();
    if (!old.empty) return done({ result: 'not_eligible', code: 'OLD_CAR_BONUS' });
    const personKey = String(c0.personKey || '');
    const user = personKeyOf(personKey) ? await userDocByKey(personKey) : null;
    if (!user) return done({ result: 'not_eligible', code: 'NOT_ON_AVA' });
    const personGrantRef = db.collection(GRANTS).doc(`${CAR_PREFIX}_${personKey}`);
    const plateGrantRef = db.collection(GRANTS).doc(`${CAR_PREFIX}_${plateKey}_${personKey}`);
    const profRef = db.collection(PROFILES).doc(personKey);
    const out = await db.runTransaction(async (t) => {
      const [cs, gs, cl, us, ps, pgs] = await Promise.all([t.get(cfgRef), t.get(personGrantRef), t.get(claimRef), t.get(user.ref), t.get(profRef),
        t.get(plateGrantRef)]);
      const cd = cl.exists ? (cl.data() || {}) : {};
      if (cd.status === 'activated') return { result: 'duplicate' };
      const cfg = cs.exists ? (cs.data() || {}) : null;
      // M1: умрда битта — фақат `car.onePerPerson` ёқиқ бўлса (сукут; конфиг ўқилмаса ҳам ёқиқ деб олинади).
      const onePerPerson = !cfg || editableOf(cfg, 0).car.onePerPerson;
      if (gs.exists && onePerPerson) return { result: 'not_eligible', code: 'ALREADY_HAD_CAR_BONUS' };
      if (gs.exists && pgs.exists) return { result: 'duplicate' };
      // Ўчиқ: одамнинг биринчи машина гранти — ava_car_<personKey>; кейингилари — ava_car_<plateKey>_<personKey>.
      const grantRef = gs.exists ? plateGrantRef : personGrantRef;
      const gate = commonGate(cfg, 'car');
      if (gate) return { result: 'skip', code: gate };
      if (!cl.exists || cd.status !== 'claimed' || cd.personKey !== personKey || !us.exists) return { result: 'no_claim' };
      const ud = us.data() || {};
      const c = editableOf(cfg, 0);
      if (!isPhoneVerified(ud, personKey)) return { result: 'not_eligible', code: 'PHONE_NOT_VERIFIED' };
      const age = ageCheck(frozenView(ud, ps).view.birthDate, now(), c);
      if (!age.ok) return { result: 'not_eligible', code: age.code };
      const rb = await inc.readRegionBudgetInTx(t, db, ud);
      const amount = c.car.amount;
      const w = writeGrantInTx(t, {
        cfg, rb, grantRef, user: { ref: user.ref, id: us.id }, personKey, kind: 'car', amount,
        buckets: { [carBucketOf(c.car.categories)]: amount }, extra: { plateKey, activation: { reportId: reportId || '', centerId: centerId || '', date: date || '' } },
        actor: 'system:family_bonus',
      });
      t.update(claimRef, { status: 'activated', grantId: grantRef.id, activatedAt: ts(), updatedAt: ts() });
      return { result: 'granted', amount, validityDays: w.validityDays };
    });
    if (out.result === 'granted') await notify(user, 'car', { amount: money(out.amount), days: out.validityDays });
    return done(out);
  }

  /** Буюртма сарфи учун қоида (null — эски хулқ). */
  async function spendRulesFor(personKey, districtId) {
    return spendRulesOf(await readConfig(), personKeyOf(personKey) || String(personKey || ''), districtId);
  }

  // ── Админ callable'лар (D7, Q14) ──
  async function requireRole(context, roles) {
    try {
      return await requireCallerRole(context, roles, 'PERMISSION_DENIED');
    } catch (e) {
      if (e instanceof HttpsError) throw fail(e.code, 'PERMISSION_DENIED');
      throw e;
    }
  }
  const countersOf = (d) => {
    const c = (d && d.counters) || {};
    const n = (v) => (Number.isSafeInteger(v) ? v : 0);
    const kind = (k) => ({ grantedAmount: n((c[k] || {}).grantedAmount), grantedCount: n((c[k] || {}).grantedCount),
      ...(k === 'car' ? { claimedCount: n((c.car || {}).claimedCount) } : {}) });
    return {
      grantedAmount: n(c.grantedAmount), grantedCount: n(c.grantedCount), spentAmount: n(c.spentAmount), expiredAmount: n(c.expiredAmount),
      revokedAmount: n(c.revokedAmount), forfeitedAmount: n(c.forfeitedAmount),
      registration: kind('registration'), relative: kind('relative'), car: kind('car'),
    };
  };
  const toStored = (clean) => {
    const { registration, ...rest } = clean;
    return { ...rest, registration: { enabled: registration.enabled, amount: registration.amount,
      registeredSince: TS.fromMillis(registration.registeredSinceMs) } };
  };

  /** Сарф тўхташи ҳолати (админ кўриниши): ҳозирги ҳолат, қачондан, ёпилган оралиқлар (эскидан янгига, ≤ 200). */
  const pauseViewOf = (d) => {
    const p = inc.spendPauseOf(d && d.kind === CONFIG_ID ? d : null);
    return { spendPaused: p.paused, spendPausedAtMs: p.sinceMs, spendPauses: p.intervals };
  };

  exportsObj.adminGetFamilyBonusConfig = functions.https.onCall(async (data, context) => {
    const who = await requireRole(context, ['admin', 'superadmin']);
    const d = await readConfig();
    const counters = countersOf({ counters: await inc.readProgramCounters(db, CONFIG_ID, d) });
    const active = Math.max(0, counters.grantedAmount - counters.spentAmount - counters.expiredAmount - counters.revokedAmount - counters.forfeitedAmount);
    return {
      ok: true, exists: !!d, canEdit: who.role === 'superadmin', version: d && Number.isSafeInteger(d.version) ? d.version : 0,
      grantsPaused: !!(d && d.grantsPaused === true), ...pauseViewOf(d), config: editableOf(d, now()), defaults: defaultConfig(now()), counters,
      activeAmount: active, updatedAtMs: d && d.updatedAt && d.updatedAt.toMillis ? d.updatedAt.toMillis() : null,
      updatedBy: d && d.updatedBy ? tail(d.updatedBy) : '',
    };
  });

  function reasonOf(data) {
    const r = typeof (data && data.reason) === 'string' ? data.reason.trim() : '';
    if (r.length < 3 || r.length > 300) throw fail('invalid-argument', 'VALIDATION_reason');
    return r;
  }
  function baseVersionOk(data, cur) {
    const b = data && data.baseVersion;
    if (b === undefined || b === null) return;
    const curV = cur && Number.isSafeInteger(cur.version) ? cur.version : 0;
    if (!Number.isSafeInteger(b) || b !== curV) throw fail('failed-precondition', 'CONFIG_VERSION_CONFLICT', { version: curV });
  }

  exportsObj.adminSetFamilyBonusConfig = functions.https.onCall(async (data, context) => {
    const who = await requireRole(context, ['superadmin']);
    const validated = (input) => {
      try {
        return validateFamilyBonusConfig(input);
      } catch (e) {
        throw fail('invalid-argument', e.code || 'VALIDATION');
      }
    };
    validated(data && data.config); // хато кириш — транзакциясиз рад
    const reason = reasonOf(data);
    const out = await db.runTransaction(async (t) => {
      const s = await t.get(cfgRef);
      const cur = s.exists ? (s.data() || {}) : null;
      if (cur && cur.kind !== CONFIG_ID) throw fail('failed-precondition', 'CONFIG_NOT_FOUND');
      baseVersionOk(data, cur);
      const before = cur ? editableOf(cur, now()) : null;
      // Ихтиёрий майдонлар (relative.ageGap, car.onePerPerson) юборилмаса — жорий сақланган қиймат қолади (эски админ
      // бандли уларни сукутга қайтариб юбормасин).
      const clean = validated(keepOptional(data.config, before));
      if (before && stable(before) === stable(clean)) return { changed: false, version: cur.version || 0 };
      const version = (cur && Number.isSafeInteger(cur.version) ? cur.version : 0) + 1;
      const keys = changedKeys(before, clean);
      const grantsPaused = !!(cur && cur.grantsPaused === true);
      const stored = toStored(clean);
      t.set(cfgRef, {
        ...stored, kind: CONFIG_ID, key: CONFIG_ID, version, grantsPaused, updatedAt: ts(), updatedBy: who.uid,
        ...(cur ? {} : { createdAt: ts(), createdBy: who.uid, counters: { grantedAmount: 0, grantedCount: 0, spentAmount: 0, expiredAmount: 0, revokedAmount: 0, forfeitedAmount: 0 } }),
      }, { merge: true });
      t.create(db.collection(VERSIONS).doc(`${CONFIG_ID}_v${version}`), {
        key: CONFIG_ID, version, kind: 'config', config: stored, grantsPaused, spendPaused: !!(cur && cur.spendPaused === true),
        reason, changedKeys: keys, actor: who.uid, at: ts(),
      });
      t.create(db.collection(ADMIN_AUDIT).doc(), {
        kind: 'family_bonus_config', action: 'familyBonusConfig', actor: who.uid, target: `${PROGRAMS}/${CONFIG_ID}`, version,
        before, after: clean, changedKeys: keys, reason, at: ts(),
      });
      return { changed: true, version, keys };
    });
    log({ action: 'adminSetFamilyBonusConfig', actor: tail(who.uid), result: out.changed ? 'changed' : 'unchanged', version: out.version, changedKeys: out.keys });
    return { ok: true, changed: out.changed, version: out.version };
  });

  exportsObj.adminSetFamilyBonusPaused = functions.https.onCall(async (data, context) => {
    const who = await requireRole(context, ['superadmin']);
    if (typeof (data && data.paused) !== 'boolean') throw fail('invalid-argument', 'VALIDATION_paused');
    const paused = data.paused;
    const reason = reasonOf(data);
    const out = await db.runTransaction(async (t) => {
      const s = await t.get(cfgRef);
      const cur = s.exists ? (s.data() || {}) : null;
      if (!cur || cur.kind !== CONFIG_ID) throw fail('failed-precondition', 'CONFIG_NOT_FOUND');
      baseVersionOk(data, cur);
      if ((cur.grantsPaused === true) === paused) return { changed: false, version: cur.version || 0 };
      const version = (Number.isSafeInteger(cur.version) ? cur.version : 0) + 1;
      t.update(cfgRef, { grantsPaused: paused, version, updatedAt: ts(), updatedBy: who.uid });
      t.create(db.collection(VERSIONS).doc(`${CONFIG_ID}_v${version}`), {
        key: CONFIG_ID, version, kind: 'pause', config: toStored(editableOf(cur, now())),
        grantsPaused: paused, spendPaused: cur.spendPaused === true, reason, changedKeys: ['grantsPaused'], actor: who.uid, at: ts(),
      });
      t.create(db.collection(ADMIN_AUDIT).doc(), {
        kind: 'family_bonus_pause', action: 'familyBonusPause', actor: who.uid, target: `${PROGRAMS}/${CONFIG_ID}`, version,
        before: { grantsPaused: cur.grantsPaused === true }, after: { grantsPaused: paused }, changedKeys: ['grantsPaused'], reason, at: ts(),
      });
      return { changed: true, version };
    });
    log({ action: 'adminSetFamilyBonusPaused', actor: tail(who.uid), paused, result: out.changed ? 'changed' : 'unchanged', version: out.version });
    return { ok: true, changed: out.changed, version: out.version };
  });

  /**
   * САРФНИ тўхтатиш / давом эттириш (эга 2026-12-25 «тўхтатиш тугмаси»; янги бонус беришни тўхтатиш — алоҳида
   * adminSetFamilyBonusPaused). data: { paused: bool, reason: 3…300, baseVersion?: int } → { ok, changed, version }.
   * Фақат superadmin. Тўхтаганда оилавий бонус (3 тур) буюртмаларга қўлланмайди (ягона дарвоза — spendRulesOf); берилган
   * грантлар, қайтариш/бекор қилиш — ўзгармайди. «Тўхтатилган кунлар қайтарилсин»: давом эттирилганда оралиқ
   * `spendPauses`га ёзилади — грант муддати ўқиш пайтида шунча сурилади (incentives.effectiveExpiry); грантлар оммавий
   * ЯНГИЛАНМАЙДИ. Икки марта босиш — ўзгаришсиз (changed:false). Конфиг ҳужжатига ёзув — фақат шу тугма (hotspot эмас).
   * Оралиқлар ≤ SPEND_PAUSE_INTERVALS_MAX: ошса энг яқин икки қўшни оралиқ бирлаштирилади (орасидаги вақт ҳам тўхтаган
   * деб олинади — фойдаланувчи фойдасига; error даражасида лог).
   */
  exportsObj.adminSetFamilyBonusSpendPaused = functions.https.onCall(async (data, context) => {
    const who = await requireRole(context, ['superadmin']);
    if (typeof (data && data.paused) !== 'boolean') throw fail('invalid-argument', 'VALIDATION_paused');
    const paused = data.paused;
    const reason = reasonOf(data);
    const out = await db.runTransaction(async (t) => {
      const s = await t.get(cfgRef);
      const cur = s.exists ? (s.data() || {}) : null;
      if (!cur || cur.kind !== CONFIG_ID) throw fail('failed-precondition', 'CONFIG_NOT_FOUND');
      baseVersionOk(data, cur);
      if ((cur.spendPaused === true) === paused) return { changed: false, version: cur.version || 0 };
      const version = (Number.isSafeInteger(cur.version) ? cur.version : 0) + 1;
      const at = now();
      const patch = { spendPaused: paused, version, updatedAt: ts(), updatedBy: who.uid };
      let interval = null;
      let merged = 0;
      if (paused) {
        patch.spendPausedAtMs = at;
      } else {
        patch.spendPausedAtMs = null;
        const startMs = Number.isSafeInteger(cur.spendPausedAtMs) ? cur.spendPausedAtMs : null; // йўқ (қўлда бузилган) — оралиқ ёзилмайди
        if (startMs != null) {
          interval = { startMs, endMs: Math.max(at, startMs + 1) };
          const list = [...inc.spendPauseOf(cur).intervals, interval].sort((a, b) => a.startMs - b.startMs);
          while (list.length > inc.SPEND_PAUSE_INTERVALS_MAX) {
            let k = 0;
            for (let i = 1; i < list.length - 1; i++) {
              if (list[i + 1].startMs - list[i].endMs < list[k + 1].startMs - list[k].endMs) k = i;
            }
            list.splice(k, 2, { startMs: list[k].startMs, endMs: Math.max(list[k].endMs, list[k + 1].endMs) });
            merged += 1;
          }
          patch.spendPauses = list;
        }
      }
      t.update(cfgRef, patch);
      t.create(db.collection(VERSIONS).doc(`${CONFIG_ID}_v${version}`), {
        key: CONFIG_ID, version, kind: 'spend_pause', config: toStored(editableOf(cur, now())),
        grantsPaused: cur.grantsPaused === true, spendPaused: paused, reason, changedKeys: ['spendPaused'], actor: who.uid, at: ts(),
        atMs: at, ...(interval ? { interval, pausedMs: interval.endMs - interval.startMs } : {}),
      });
      t.create(db.collection(ADMIN_AUDIT).doc(), {
        kind: 'family_bonus_spend_pause', action: 'familyBonusSpendPause', actor: who.uid, target: `${PROGRAMS}/${CONFIG_ID}`, version,
        before: { spendPaused: cur.spendPaused === true }, after: { spendPaused: paused }, changedKeys: ['spendPaused'], reason,
        ...(interval ? { interval } : {}), at: ts(),
      });
      return { changed: true, version, merged, pausedMs: interval ? interval.endMs - interval.startMs : null };
    });
    log({ action: 'adminSetFamilyBonusSpendPaused', actor: tail(who.uid), paused, result: out.changed ? 'changed' : 'unchanged',
      version: out.version, pausedMs: out.pausedMs });
    if (out.merged) {
      console.error(JSON.stringify({ module: 'family_bonus', action: 'adminSetFamilyBonusSpendPaused', result: 'intervals_merged',
        errorCode: 'FAMILY_BONUS_SPEND_PAUSE_INTERVALS_MERGED', merged: out.merged }));
    }
    return { ok: true, changed: out.changed, version: out.version };
  });

  /**
   * Рўйхат ва ҳисоботлар (эга 2026-12-25). Ўқиш ЧЕКЛАНГАН — скан/N+1 йўқ (1 000 000 фойдаланувчи):
   *   top    — `incentive_profiles` битта индексли сўров (familyBonus.grantedAmount desc, limit 50); берилган сумма (брутто);
   *   daily  — охирги 30 Тошкент куни: кунлик ҳисоблагич ҳужжатлари id бўйича (30 × 16);
   *   flags  — «шубҳали» белгилар (ФАҚАТ маълумот), lastAtMs desc, саҳифалаб (limit ≤ 100, cursor {atMs,id});
   *   expiry — битта фойдаланувчининг оилавий бонус грантлари АМАЛДАГИ муддати билан (тўхтаган кунлар қайтарилган).
   * admin + superadmin (ўқиш). Йиғмалар ёзилган пайтдан бошланади (backfill йўқ).
   */
  const numOf = (v) => (Number.isSafeInteger(v) ? v : 0);
  const kindSums = (o) => {
    const x = isObj(o) ? o : {};
    return { grantedAmount: numOf(x.grantedAmount), grantedCount: numOf(x.grantedCount) };
  };
  async function reportTop() {
    const snap = await db.collection(PROFILES).orderBy('familyBonus.grantedAmount', 'desc').limit(REPORT_TOP_LIMIT).get();
    return snap.docs.map((d) => {
      const f = (d.data() || {}).familyBonus || {};
      return {
        phone: d.id, ...kindSums(f), registration: kindSums(f.registration), relative: kindSums(f.relative), car: kindSums(f.car),
        lastGrantAtMs: Number.isSafeInteger(f.lastGrantAtMs) ? f.lastGrantAtMs : null,
      };
    }).filter((r) => r.grantedAmount > 0);
  }
  async function reportDaily() {
    const at = now();
    const days = Array.from({ length: REPORT_DAYS }, (_, i) => inc.tashkentDayKey(at - i * DAY_MS));
    const by = await inc.readProgramDayCounters(db, CONFIG_ID, days);
    return days.map((day) => {
      const c = by[day] || {};
      return {
        day, ...kindSums(c), registration: kindSums(c.registration), relative: kindSums(c.relative), car: kindSums(c.car),
        spentAmount: numOf(c.spentAmount), refundedAmount: numOf(c.refundedAmount), expiredAmount: numOf(c.expiredAmount),
      };
    });
  }
  async function reportFlags(data) {
    const limit = data.limit === undefined || data.limit === null ? REPORT_FLAGS_LIMIT_DEFAULT : data.limit;
    if (!isInt(limit, 1, REPORT_FLAGS_LIMIT_MAX)) throw fail('invalid-argument', 'VALIDATION_limit');
    let q = db.collection(FLAGS);
    if (data.signal !== undefined && data.signal !== null) {
      if (!FLAG_SIGNALS.includes(data.signal)) throw fail('invalid-argument', 'VALIDATION_signal');
      q = q.where('signal', '==', data.signal);
    }
    q = q.orderBy('lastAtMs', 'desc').orderBy(admin.firestore.FieldPath.documentId(), 'desc');
    if (data.cursor !== undefined && data.cursor !== null) {
      const c = data.cursor;
      if (!isObj(c) || !Number.isSafeInteger(c.atMs) || typeof c.id !== 'string' || !FLAG_ID_RE.test(c.id)) throw fail('invalid-argument', 'VALIDATION_cursor');
      q = q.startAfter(c.atMs, c.id);
    }
    const docs = (await q.limit(limit + 1).get()).docs;
    const page = docs.slice(0, limit);
    const flags = page.map((d) => {
      const x = d.data() || {};
      return {
        id: d.id, signal: String(x.signal || ''), phone: String(x.personKey || ''), otherPhone: String(x.otherKey || ''),
        plateKey: String(x.plateKey || ''), pairKey: String(x.pairKey || ''), bonusKind: String(x.bonusKind || ''),
        count: numOf(x.count), firstAtMs: Number.isSafeInteger(x.firstAtMs) ? x.firstAtMs : null,
        lastAtMs: Number.isSafeInteger(x.lastAtMs) ? x.lastAtMs : null, detail: isObj(x.detail) ? x.detail : {},
      };
    });
    const last = page[page.length - 1];
    const nextCursor = docs.length > limit && last ? { atMs: numOf((last.data() || {}).lastAtMs), id: last.id } : null;
    return { flags, nextCursor, signals: [...FLAG_SIGNALS] };
  }
  async function reportExpiry(data) {
    const key = personKeyOf(data.phone);
    if (!key) throw fail('invalid-argument', 'VALIDATION_phone');
    const [cfg, view] = await Promise.all([readConfig(), inc.readGrantExpiryView(db, [key, key.slice(3)], now())]);
    return {
      spendPaused: pauseViewOf(cfg).spendPaused,
      grants: view.grants.filter((g) => g.programId === CONFIG_ID).map((g) => ({
        grantId: g.grantId, bonusKind: g.bonusKind, status: g.status, expiresAtMs: g.expiresAtMs, baseExpiresAtMs: g.baseExpiresAtMs,
        extraDays: g.extraDays, frozen: g.frozen,
      })),
    };
  }
  exportsObj.adminGetFamilyBonusReport = functions.https.onCall(async (data, context) => {
    const who = await requireRole(context, ['admin', 'superadmin']);
    const started = now();
    const input = isObj(data) ? data : {};
    const part = input.part;
    if (!REPORT_PARTS.includes(part)) throw fail('invalid-argument', 'VALIDATION_part');
    let out;
    if (part === 'top') out = { top: await reportTop() };
    else if (part === 'daily') out = { days: await reportDaily() };
    else if (part === 'flags') out = await reportFlags(input);
    else out = await reportExpiry(input);
    const rows = (out.top || out.days || out.flags || out.grants || []).length;
    log({ action: 'adminGetFamilyBonusReport', actor: tail(who.uid), part, result: 'ok', rows, durationMs: now() - started });
    return { ok: true, part, ...out };
  });

  exportsObj.adminListFamilyBonusVersions = functions.https.onCall(async (data, context) => {
    await requireRole(context, ['admin', 'superadmin']);
    const limit = isInt(data && data.limit, 1, 100) ? data.limit : 50;
    const d = await readConfig();
    const top = d && Number.isSafeInteger(d.version) ? d.version : 0;
    const ids = [];
    for (let v = top; v >= 1 && ids.length < limit; v--) ids.push(`${CONFIG_ID}_v${v}`);
    const snaps = ids.length ? await db.getAll(...ids.map((id) => db.collection(VERSIONS).doc(id))) : [];
    const versions = snaps.filter((s) => s.exists).map((s) => {
      const x = s.data() || {};
      return {
        version: x.version, atMs: x.at && x.at.toMillis ? x.at.toMillis() : null, by: tail(x.actor), reason: x.reason || '',
        changedKeys: Array.isArray(x.changedKeys) ? x.changedKeys : [], kind: ['pause', 'spend_pause'].includes(x.kind) ? x.kind : 'config',
        stage: (x.config && x.config.stage) || (d && d.stage) || 'off', grantsPaused: x.grantsPaused === true,
        spendPaused: x.spendPaused === true,
      };
    });
    return { ok: true, versions };
  });

  return { readConfig, relativeConfig, grantRegistration, grantRelativePair, claimCarPlate, activateCarBonus, spendRulesFor, runRetries };
}

module.exports = {
  attachFamilyBonus, forfeitActiveIncentiveGrants, readFamilyBonusCounters, releaseCarPlateClaimsForPerson,
  validateFamilyBonusConfig, defaultConfig, editableOf, ageGapOf, keepOptional, changedKeys, tierAmount, ageCheck, ageGapCheck, AGE_GAP_YEARS,
  AGE_GAP_MIN, AGE_GAP_MAX, engineActive, stageAllows,
  FLAGS, FLAG_SIGNALS, RELATIVE_BURST_PER_DAY, FRESH_PAIR_WINDOW_HOURS, REPORT_PARTS, REPORT_TOP_LIMIT, REPORT_DAYS,
  REPORT_FLAGS_LIMIT_DEFAULT, REPORT_FLAGS_LIMIT_MAX,
  spendRulesOf, applySpendRules, orderCapOf, readSpendRules, planWithRules, carBucketOf, personKeyOf, tashkentDayStartMs, errorMessages,
  findUserDocByKey, authRegisteredMsOfPhone, readDeviceClaimInTx, stable, fill, money, DEVICE_CLAIMS, ADMIN_AUDIT,
  CONFIG_ID, VERSIONS, CAR_PLATES, STAGES, KINDS, RETRIES, FAMILY_BONUS_RETRY_MAX, ALL_RELATIONS, CAR_CATEGORIES, WAIT_CODES, REG_PREFIX, CAR_PREFIX, NOTICE,
};
